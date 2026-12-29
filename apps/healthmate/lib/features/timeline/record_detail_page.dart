import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../../core/database/providers.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/models/health_record.dart';
import '../../core/services/ai_export_formatter.dart';
import '../../core/services/ai_vision_service.dart';
import '../../core/services/external_share_service.dart';
import '../../core/services/medical_text_extractor.dart';
import '../../core/services/privacy_scrubber.dart';
import '../settings/settings_page.dart';

class RecordDetailPage extends ConsumerStatefulWidget {
  final HealthRecord record;

  const RecordDetailPage({super.key, required this.record});

  @override
  ConsumerState<RecordDetailPage> createState() => _RecordDetailPageState();
}

class _RecordDetailPageState extends ConsumerState<RecordDetailPage>
    with WidgetsBindingObserver {
  late HealthRecord _record;
  final FlutterTts _tts = FlutterTts();
  bool _isSpeaking = false;
  int _activePhotoIndex = 0;
  bool _isRotatingPhoto = false;
  bool _isReanalyzing = false;
  bool _awaitingExternalReanalyze = false;
  String _lastCheckedClipboard = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _record = widget.record;
    _tts.setCompletionHandler(() {
      if (mounted) setState(() => _isSpeaking = false);
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _tts.stop();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _awaitingExternalReanalyze) {
      _checkExternalReanalyzeClipboard();
      Future.delayed(const Duration(milliseconds: 450), () {
        if (mounted && _awaitingExternalReanalyze) {
          _checkExternalReanalyzeClipboard();
        }
      });
    }
  }

  Future<void> _toggleSpeech(AppStrings s) async {
    if (_isSpeaking) {
      await _tts.stop();
      setState(() => _isSpeaking = false);
      return;
    }
    try {
      final rate = ref.read(speechRateProvider);
      await _tts.setLanguage(s.isEnglish ? 'en-US' : 'zh-CN');
      await _tts.setSpeechRate(rate);
      setState(() => _isSpeaking = true);
      await _tts.speak(_record.content);
    } catch (e) {
      setState(() => _isSpeaking = false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${s.speakFailed}: $e')),
        );
      }
    }
  }

  Future<void> _editDate(AppStrings s) async {
    final now = DateTime.now();
    final first = DateTime(1980);
    final last = DateTime(now.year, now.month, now.day);
    var init = DateTime(
      _record.eventTime.year,
      _record.eventTime.month,
      _record.eventTime.day,
    );
    if (init.isAfter(last)) init = last;
    if (init.isBefore(first)) init = first;

    final picked = await showDatePicker(
      context: context,
      initialDate: init,
      firstDate: first,
      lastDate: last,
      helpText: s.pickRecordDate,
    );
    if (picked == null || !mounted) return;

    final updatedTime = DateTime(
      picked.year,
      picked.month,
      picked.day,
      _record.eventTime.hour,
      _record.eventTime.minute,
    );
    final updated = _record.copyWith(eventTime: updatedTime);
    await ref.read(recordDaoProvider).update(updated);
    await ref.read(timelineProvider.notifier).refresh();
    invalidateRecordQueries(ref);
    if (mounted) {
      setState(() => _record = updated);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(s.saved)),
      );
    }
  }

  Future<void> _editTitleAndContent(AppStrings s) async {
    final titleCtrl = TextEditingController(
      text: _record.customTitle ??
          MedicalTextExtractor.buildTimelineTitle(
            _record,
            isEnglish: s.isEnglish,
          ),
    );
    final contentCtrl = TextEditingController(text: _record.content);

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.edit),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: titleCtrl,
                decoration: InputDecoration(
                  labelText: s.titleLabel,
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: contentCtrl,
                maxLines: 8,
                decoration: InputDecoration(
                  labelText: s.recordContent,
                  border: const OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(s.cancel),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(s.save),
          ),
        ],
      ),
    );

    if (ok != true) return;
    final newContent = contentCtrl.text.trim();
    if (newContent.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(s.contentCannotBeEmpty)),
        );
      }
      return;
    }

    final structured = Map<String, dynamic>.from(_record.structured);
    final newTitle = titleCtrl.text.trim();
    if (newTitle.isNotEmpty) {
      structured[HealthRecord.kStructuredCustomTitleKey] = newTitle;
    }
    structured.remove(HealthRecord.kStructuredPendingAiKey);

    final updated = _record.copyWith(
      content: newContent,
      structured: structured,
    );
    await ref.read(recordDaoProvider).update(updated);
    await ref.read(timelineProvider.notifier).refresh();
    invalidateRecordQueries(ref);
    if (mounted) {
      setState(() => _record = updated);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(s.saved)),
      );
    }
  }

  Future<void> _confirmDelete(AppStrings s) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.moveToTrashTitle),
        content: Text(s.moveToTrashDesc),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(s.cancel),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              s.delete,
              style: const TextStyle(color: Colors.white),
            ),
          ),
        ],
      ),
    );
    if (ok != true) return;

    await ref.read(recordDaoProvider).softDelete(_record.id);
    ref.read(timelineProvider.notifier).removeRecord(_record.id);
    invalidateRecordQueries(ref);
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _shareToExternalAiForVerify(
    AppStrings s,
    List<String> photos,
  ) async {
    final profile = ref.read(currentProfileProvider).valueOrNull;
    final gender = ref.read(currentProfileGenderProvider).valueOrNull;

    final String fullText;
    if (_record.isPendingAi && photos.isNotEmpty) {
      fullText = AiExportFormatter.buildBatchCapturePrompt(
        photoCount: photos.length,
        patientName: profile?.name,
        isEnglish: s.isEnglish,
      );
    } else {
      final base = AiExportFormatter.buildSingleRecordPrompt(
        record: _record,
        profile: profile,
        gender: gender,
        isEnglish: s.isEnglish,
      );
      final ask = s.isEnglish
          ? '\n\nPlease double-check and explain the key findings, abnormal values, and any precautions in plain language.'
          : '\n\n请结合以上已脱敏记录，帮我交叉核实并通俗解读其中的关键指标、异常项与注意事项。';
      fullText = '$base$ask';
    }

    await Clipboard.setData(ClipboardData(text: fullText));
    if (!mounted) return;

    var shouldShare = true;
    final skipGuide = ref.read(skipExternalAiGuideProvider);
    if (photos.isNotEmpty && !skipGuide) {
      var dontShowAgain = false;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            title: Text(
              s.isEnglish
                  ? 'Verify with External AI'
                  : '发给其他 AI 核实（含 ${photos.length} 张照片）',
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  s.isEnglish
                      ? 'Text & prompt copied to clipboard. Some AI apps drop attached text when receiving photos—if only photos appear, paste the text into the chat box.'
                      : '脱敏记录与提问词已复制到剪贴板。部分 AI 客户端收图时会丢掉附带文字，如只收到图片，在对话框长按「粘贴」即可。',
                  style: const TextStyle(fontSize: 15, height: 1.5),
                ),
                const SizedBox(height: 8),
                CheckboxListTile(
                  value: dontShowAgain,
                  onChanged: (v) =>
                      setDialogState(() => dontShowAgain = v == true),
                  controlAffinity: ListTileControlAffinity.leading,
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: Text(
                    s.isEnglish ? "Don't show again" : '不再提示',
                    style: const TextStyle(fontSize: 14),
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(s.cancel),
              ),
              ElevatedButton(
                onPressed: () => Navigator.pop(ctx, true),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF1A7A6E),
                  foregroundColor: Colors.white,
                  minimumSize: const Size(0, 40),
                ),
                child: Text(s.isEnglish ? 'Share Now' : '去分享'),
              ),
            ],
          ),
        ),
      );
      if (dontShowAgain && confirmed != null) {
        await ref.read(skipExternalAiGuideProvider.notifier).setSkip(true);
      }
      shouldShare = confirmed == true;
    }

    if (!shouldShare) return;
    var sharePaths = photos;
    if (_record.isPendingAi && photos.isNotEmpty) {
      ref.read(lastExternalShareBatchProvider.notifier).state = PendingShareBatch(
        profileId: _record.profileId,
        pendingRecordIds: [_record.id],
        photoPaths: List<String>.from(photos),
      );
    }
    if (photos.length > 1) {
      final tempDir = await getTemporaryDirectory();
      sharePaths = await PrivacyScrubber.prepareIndexedShareFilesIsolate(
        photos,
        tempDirPath: tempDir.path,
      );
    }
    await ExternalShareService.shareFiles(
      filePaths: sharePaths,
      text: fullText,
      chooserTitle: s.isEnglish ? 'Verify with AI' : '发给其他 AI 核实',
    );
  }

  Future<void> _rotateActivePhoto(AppStrings s, List<String> photos) async {
    if (_isRotatingPhoto || _isReanalyzing || photos.isEmpty) return;
    final idx = _activePhotoIndex.clamp(0, photos.length - 1);
    final srcPath = photos[idx];

    setState(() => _isRotatingPhoto = true);
    try {
      final appDir = await getApplicationDocumentsDirectory();
      final imgDir = Directory(p.join(appDir.path, 'photos'));
      if (!await imgDir.exists()) {
        await imgDir.create(recursive: true);
      }
      final ts = DateTime.now().millisecondsSinceEpoch;
      final destPath = p.join(imgDir.path, 'photo_rot_${ts}_$idx.jpg');
      final ok = await PrivacyScrubber.rotatePhotoToNewFileIsolate(
        srcPath,
        destPath,
      );
      if (!mounted) return;
      if (!ok) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(s.isEnglish ? 'Failed to rotate photo' : '旋转照片失败'),
          ),
        );
        return;
      }

      final updatedPaths = List<String>.from(photos);
      updatedPaths[idx] = destPath;
      final updatedHashes =
          await PrivacyScrubber.computeFilesSha256(updatedPaths);

      final newStructured = Map<String, dynamic>.from(_record.structured);
      if (updatedPaths.length > 1) {
        newStructured[HealthRecord.kStructuredPhotoPathsKey] = updatedPaths;
      } else {
        newStructured.remove(HealthRecord.kStructuredPhotoPathsKey);
      }
      if (updatedHashes.isNotEmpty) {
        newStructured[HealthRecord.kStructuredPhotoHashesKey] = updatedHashes;
      }

      final updated = HealthRecord(
        id: _record.id,
        profileId: _record.profileId,
        eventTime: _record.eventTime,
        uploadTime: _record.uploadTime,
        source: _record.source,
        type: _record.type,
        content: _record.content,
        rawFilePath: updatedPaths.first,
        structured: newStructured,
        tags: _record.tags,
        isArchived: _record.isArchived,
        isDeleted: _record.isDeleted,
        deletedAt: _record.deletedAt,
      );

      final dao = ref.read(recordDaoProvider);
      await dao.update(updated);
      await ref.read(timelineProvider.notifier).refresh();
      invalidateRecordQueries(ref);

      if (p.basename(srcPath).startsWith('photo_rot_')) {
        try {
          final all = await dao.exportAll(_record.profileId);
          final stillReferenced = all.any(
            (r) => !r.isDeleted && r.photoPaths.contains(srcPath),
          );
          if (!stillReferenced) {
            File(srcPath).deleteSync();
          }
        } catch (_) {}
      }

      if (mounted) {
        setState(() {
          _record = updated;
          _activePhotoIndex = idx;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              s.isEnglish
                  ? 'Photo rotated 90°. Tap "Re-analyze Photos" below if needed.'
                  : '照片已顺时针旋转 90°，可点击下方「重新识别照片」刷新正文',
            ),
            backgroundColor: const Color(0xFF1A7A6E),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isRotatingPhoto = false);
    }
  }

  Future<void> _reanalyzePhotos(AppStrings s, List<String> photos) async {
    if (photos.isEmpty || _isReanalyzing || _isRotatingPhoto) return;
    await ref.read(aiConfigProvider.notifier).ensureLoaded();
    if (!mounted) return;
    final aiConfig = ref.read(aiConfigProvider);
    final profile = ref.read(currentProfileProvider).valueOrNull ??
        await ref.read(profileDaoProvider).getProfileById(_record.profileId);

    if (!aiConfig.isConfigured) {
      await _startExternalReanalyze(s, photos, profile?.name);
      return;
    }

    setState(() => _isReanalyzing = true);
    try {
      final jpegPhotos = <Uint8List>[];
      final analyzedPaths = <String>[];
      for (final path in photos) {
        final bytes = await PrivacyScrubber.resizePhotoForAiIsolate(
          path,
          indexBadge: photos.length > 1 ? jpegPhotos.length : null,
        );
        if (bytes != null) {
          jpegPhotos.add(bytes);
          analyzedPaths.add(path);
        }
      }
      if (jpegPhotos.isEmpty) {
        throw Exception(s.isEnglish ? 'Failed to read photos' : '照片读取失败');
      }

      final result = await AiVisionService().analyzeMedicalPhotos(
        config: aiConfig,
        jpegPhotos: jpegPhotos,
        patientName: profile?.name,
        isEnglish: s.isEnglish,
      );
      if (!mounted) return;
      if (result.reports.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              s.isEnglish
                  ? 'AI returned no structured report'
                  : 'AI 未返回有效结构化内容',
            ),
          ),
        );
        return;
      }

      final primaryReport = result.reports.first;
      final primaryTitle = primaryReport.title.trim();
      final primaryScrubbed = PrivacyScrubber.stripIrrelevantReportFields(
        primaryReport.content,
        patientName: profile?.name,
      );
      final primaryContent =
          primaryScrubbed.isEmpty ? primaryReport.content : primaryScrubbed;
      final primaryDate = MedicalTextExtractor.normalizeCapturedRecordDate(
        parsedDate: primaryReport.eventDate,
        title: primaryTitle,
        content: primaryContent,
      );
      final dateLabel =
          '${primaryDate.year}-${primaryDate.month.toString().padLeft(2, '0')}-${primaryDate.day.toString().padLeft(2, '0')}';

      final apply = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(
            s.isEnglish ? 'Confirm Re-analysis Result' : '确认替换当前记录内容？',
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$primaryTitle ($dateLabel)',
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 15,
                  ),
                ),
                if (result.reports.length > 1) ...[
                  const SizedBox(height: 4),
                  Text(
                    s.isEnglish
                        ? 'AI also split ${result.reports.length - 1} additional item(s) which will be added.'
                        : '本次另拆出 ${result.reports.length - 1} 条独立记录，确认后将一并保存。',
                    style: const TextStyle(
                      fontSize: 13,
                      color: Color(0xFF1A7A6E),
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                Text(
                  primaryContent,
                  style: const TextStyle(fontSize: 14, height: 1.5),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(s.cancel),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF1A7A6E),
                foregroundColor: Colors.white,
              ),
              child: Text(s.isEnglish ? 'Overwrite Record' : '确认覆盖'),
            ),
          ],
        ),
      );
      if (apply != true || !mounted) return;

      final dao = ref.read(recordDaoProvider);
      final updated = await _applyReanalyzedReportItems(
        dao: dao,
        items: result.reports
            .map((r) => (
                  eventDate: r.eventDate,
                  type: r.type,
                  title: r.title,
                  photoIndices: r.photoIndices,
                  content: r.content,
                ))
            .toList(growable: false),
        sourcePhotos: analyzedPaths,
        patientName: profile?.name,
      );
      await ref.read(timelineProvider.notifier).refresh();
      invalidateRecordQueries(ref);
      if (mounted) {
        setState(() {
          _record = updated;
          _awaitingExternalReanalyze = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              s.isEnglish ? 'Record updated from re-analysis' : '已按新识别结果覆盖更新',
            ),
            backgroundColor: const Color(0xFF1A7A6E),
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      final fallbackExternal = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(s.isEnglish ? 'Re-analysis Failed' : '内置 AI 重识失败'),
          content: Text(
            s.isEnglish
                ? 'Error: $e\n\nSwitch to External AI with the current rotated photo(s)?'
                : '原因：$e\n\n是否改用外部 AI 重新识别当前照片？',
            style: const TextStyle(fontSize: 14, height: 1.5),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(s.cancel),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF1A7A6E),
                foregroundColor: Colors.white,
              ),
              child: Text(s.isEnglish ? 'Use External AI' : '发给外部 AI 重识'),
            ),
          ],
        ),
      );
      if (fallbackExternal == true && mounted) {
        await _startExternalReanalyze(s, photos, profile?.name);
      }
    } finally {
      if (mounted) setState(() => _isReanalyzing = false);
    }
  }

  Future<HealthRecord> _applyReanalyzedReportItems({
    required dynamic dao,
    required List<({
      DateTime? eventDate,
      RecordType? type,
      String title,
      List<int> photoIndices,
      String content,
    })> items,
    required List<String> sourcePhotos,
    String? patientName,
  }) async {
    HealthRecord? primaryUpdated;
    for (var idx = 0; idx < items.length; idx++) {
      final item = items[idx];
      final mappedPaths = item.photoIndices
          .where((i) => i >= 0 && i < sourcePhotos.length)
          .map((i) => sourcePhotos[i])
          .toList(growable: false);
      final usedPaths = mappedPaths.isNotEmpty
          ? mappedPaths
          : (idx == 0 ? List<String>.from(sourcePhotos) : const <String>[]);
      final usedHashes = await PrivacyScrubber.computeFilesSha256(usedPaths);
      final scrubbed = PrivacyScrubber.stripIrrelevantReportFields(
        item.content,
        patientName: patientName,
      );
      final finalContent = scrubbed.isEmpty ? item.content : scrubbed;
      final title = item.title.trim();
      final eventDate = MedicalTextExtractor.normalizeCapturedRecordDate(
        parsedDate: item.eventDate,
        title: title,
        content: finalContent,
      );
      final recType =
          item.type ?? MedicalTextExtractor.inferRecordType(finalContent);

      if (idx == 0) {
        final newStructured = Map<String, dynamic>.from(_record.structured);
        newStructured.remove(HealthRecord.kStructuredPendingAiKey);
        if (title.isNotEmpty) {
          newStructured[HealthRecord.kStructuredCustomTitleKey] = title;
        }
        if (usedPaths.length > 1) {
          newStructured[HealthRecord.kStructuredPhotoPathsKey] = usedPaths;
        } else {
          newStructured.remove(HealthRecord.kStructuredPhotoPathsKey);
        }
        if (usedHashes.isNotEmpty) {
          newStructured[HealthRecord.kStructuredPhotoHashesKey] = usedHashes;
        }
        primaryUpdated = HealthRecord(
          id: _record.id,
          profileId: _record.profileId,
          eventTime: eventDate,
          uploadTime: _record.uploadTime,
          source: usedPaths.isNotEmpty ? RecordSource.photo : _record.source,
          type: recType,
          content: finalContent,
          rawFilePath: usedPaths.isNotEmpty ? usedPaths.first : null,
          structured: newStructured,
          tags: _record.tags,
          isArchived: _record.isArchived,
          isDeleted: _record.isDeleted,
          deletedAt: _record.deletedAt,
        );
        await dao.update(primaryUpdated);
      } else {
        final extraStructured = <String, dynamic>{};
        if (title.isNotEmpty) {
          extraStructured[HealthRecord.kStructuredCustomTitleKey] = title;
        }
        if (usedPaths.length > 1) {
          extraStructured[HealthRecord.kStructuredPhotoPathsKey] = usedPaths;
        }
        if (usedHashes.isNotEmpty) {
          extraStructured[HealthRecord.kStructuredPhotoHashesKey] = usedHashes;
        }
        await dao.insert(HealthRecord.create(
          profileId: _record.profileId,
          source: usedPaths.isNotEmpty ? RecordSource.photo : RecordSource.text,
          type: recType,
          content: finalContent,
          eventTime: eventDate,
          rawFilePath: usedPaths.isNotEmpty ? usedPaths.first : null,
          structured: extraStructured,
        ));
      }
    }
    return primaryUpdated ?? _record;
  }

  Future<void> _startExternalReanalyze(
    AppStrings s,
    List<String> photos,
    String? patientName,
  ) async {
    final prompt = AiExportFormatter.buildBatchCapturePrompt(
      photoCount: photos.length,
      patientName: patientName,
      isEnglish: s.isEnglish,
    );
    await Clipboard.setData(ClipboardData(text: prompt));
    if (!mounted) return;

    ref.read(lastExternalShareBatchProvider.notifier).state = PendingShareBatch(
      profileId: _record.profileId,
      pendingRecordIds: [_record.id],
      photoPaths: List<String>.from(photos),
    );
    setState(() {
      _awaitingExternalReanalyze = true;
      _lastCheckedClipboard = prompt;
    });

    var sharePaths = photos;
    if (photos.length > 1) {
      final tempDir = await getTemporaryDirectory();
      sharePaths = await PrivacyScrubber.prepareIndexedShareFilesIsolate(
        photos,
        tempDirPath: tempDir.path,
      );
    }
    await ExternalShareService.shareFiles(
      filePaths: sharePaths,
      text: prompt,
      chooserTitle: s.isEnglish ? 'Re-analyze with AI' : '发给外部 AI 重新识别',
    );
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            s.isEnglish
                ? 'Prompt copied. Copy AI reply back and tap Import below.'
                : '重识提问词已复制；外部 AI 回复后复制回来即可覆盖更新本条记录',
          ),
          backgroundColor: const Color(0xFF1A7A6E),
        ),
      );
    }
  }

  Future<void> _checkExternalReanalyzeClipboard({bool manual = false}) async {
    if (_isReanalyzing) return;
    final s = ref.read(appStringsProvider);
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final raw = data?.text?.trim() ?? '';
    if (raw.isEmpty) {
      if (manual && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(s.clipboardEmptyHint)),
        );
      }
      return;
    }
    if (!manual &&
        (raw == _lastCheckedClipboard ||
            raw == ref.read(lastImportedClipboardProvider))) {
      return;
    }
    _lastCheckedClipboard = raw;

    final parsed = AiExportFormatter.parseExternalAiResponse(raw);
    if (!parsed.hasReports) {
      if (manual && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              s.isEnglish
                  ? 'No 【HEALTHMATE_IMPORT】 block found in clipboard'
                  : '剪贴板里未检测到 【HEALTHMATE_IMPORT】 结构化重识结果',
            ),
          ),
        );
      }
      return;
    }
    if (!mounted) return;

    final photos = _record.photoPaths
        .where((path) => File(path).existsSync())
        .toList(growable: false);
    final normalizedReports = AiExportFormatter.normalizeBatchReportIndices(
      parsed.reports,
      photos.length,
    );
    final first = normalizedReports.first;
    final previewDate = first.parsedDate != null
        ? '${first.parsedDate!.year}-${first.parsedDate!.month.toString().padLeft(2, '0')}-${first.parsedDate!.day.toString().padLeft(2, '0')}'
        : '';

    final apply = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          s.isEnglish ? 'Apply Re-analyzed Result?' : '检测到重识结果，是否覆盖本条记录？',
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                previewDate.isNotEmpty
                    ? '${first.title} ($previewDate)'
                    : first.title,
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 15,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                first.correctedContent,
                style: const TextStyle(fontSize: 14, height: 1.5),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(s.cancel),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF1A7A6E),
              foregroundColor: Colors.white,
            ),
            child: Text(s.isEnglish ? 'Overwrite Record' : '确认覆盖'),
          ),
        ],
      ),
    );
    if (apply != true || !mounted) return;

    final profile = ref.read(currentProfileProvider).valueOrNull ??
        await ref.read(profileDaoProvider).getProfileById(_record.profileId);
    final updated = await _applyReanalyzedReportItems(
      dao: ref.read(recordDaoProvider),
      items: normalizedReports
          .map((r) => (
                eventDate: r.parsedDate,
                type: r.type,
                title: r.title,
                photoIndices: r.photoIndices,
                content: r.correctedContent,
              ))
          .toList(growable: false),
      sourcePhotos: photos,
      patientName: profile?.name,
    );
    ref.read(lastImportedClipboardProvider.notifier).state = raw;
    ref.read(lastExternalShareBatchProvider.notifier).state = null;
    await ref.read(timelineProvider.notifier).refresh();
    invalidateRecordQueries(ref);
    if (mounted) {
      setState(() {
        _record = updated;
        _awaitingExternalReanalyze = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            s.isEnglish ? 'Record overwritten cleanly' : '已按外部 AI 重识结果覆盖本条记录',
          ),
          backgroundColor: const Color(0xFF1A7A6E),
        ),
      );
    }
  }

  Future<void> _editLinkedPhotos(AppStrings s) async {
    final allRecords =
        await ref.read(recordDaoProvider).exportAll(_record.profileId);
    if (!mounted) return;

    final currentPaths = _record.photoPaths
        .where((path) => File(path).existsSync())
        .toList();
    final selected = List<String>.from(currentPaths);

    final pool = <({String path, String label})>[];
    final seen = <String>{};
    void addCandidate(String path, String label) {
      if (path.trim().isEmpty || !File(path).existsSync()) return;
      if (seen.add(path)) {
        pool.add((path: path, label: label));
      }
    }

    for (final path in currentPaths) {
      addCandidate(
        path,
        s.isEnglish ? 'Currently linked' : '当前关联照片',
      );
    }
    for (final r in allRecords) {
      if (r.isDeleted) continue;
      final t = r.eventTime;
      final rDate =
          '${t.year}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';
      final rTitle = MedicalTextExtractor.buildTimelineTitle(
        r,
        isEnglish: s.isEnglish,
      );
      for (final path in r.photoPaths) {
        addCandidate(path, '$rDate · $rTitle');
      }
    }

    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        s.isEnglish
                            ? 'Adjust Linked Photos (${selected.length})'
                            : '调整关联照片（已选 ${selected.length} 张）',
                        style: Theme.of(ctx).textTheme.titleMedium,
                      ),
                    ),
                    TextButton.icon(
                      onPressed: () async {
                        final picked = await ImagePicker().pickMultiImage();
                        if (picked.isEmpty) return;
                        final appDir =
                            await getApplicationDocumentsDirectory();
                        final imgDir =
                            Directory(p.join(appDir.path, 'photos'));
                        if (!await imgDir.exists()) {
                          await imgDir.create(recursive: true);
                        }
                        final ts = DateTime.now().millisecondsSinceEpoch;
                        final added = <String>[];
                        for (var i = 0; i < picked.length; i++) {
                          final dest = File(
                            p.join(imgDir.path, 'photo_adj_${ts}_$i.jpg'),
                          );
                          await File(picked[i].path).copy(dest.path);
                          added.add(dest.path);
                        }
                        if (!ctx.mounted) return;
                        setSheetState(() {
                          for (final path in added) {
                            addCandidate(
                              path,
                              s.isEnglish ? 'From gallery' : '相册新选',
                            );
                            if (!selected.contains(path)) {
                              selected.add(path);
                            }
                          }
                        });
                      },
                      icon: const Icon(Icons.add_photo_alternate_outlined, size: 18),
                      label: Text(s.isEnglish ? 'Gallery' : '相册选图'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (pool.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 24),
                    child: Center(
                      child: Text(
                        s.isEnglish
                            ? 'No photos saved in this profile yet'
                            : '当前档案暂无已保存照片',
                        style: const TextStyle(color: Colors.grey),
                      ),
                    ),
                  )
                else
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 360),
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: pool.length,
                      itemBuilder: (_, idx) {
                        final item = pool[idx];
                        final checked = selected.contains(item.path);
                        final order = selected.indexOf(item.path);
                        return CheckboxListTile(
                          value: checked,
                          contentPadding: EdgeInsets.zero,
                          secondary: ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: Image.file(
                              File(item.path),
                              width: 52,
                              height: 52,
                              fit: BoxFit.cover,
                            ),
                          ),
                          title: Text(
                            item.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 15),
                          ),
                          subtitle: checked
                              ? Text(
                                  s.isEnglish
                                      ? 'Page ${order + 1}'
                                      : '第 ${order + 1} 页',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: Color(0xFF1A7A6E),
                                  ),
                                )
                              : null,
                          onChanged: (v) => setSheetState(() {
                            if (v == true) {
                              if (!selected.contains(item.path)) {
                                selected.add(item.path);
                              }
                            } else {
                              selected.remove(item.path);
                            }
                          }),
                        );
                      },
                    ),
                  ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => Navigator.pop(ctx, false),
                        child: Text(s.cancel),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: ElevatedButton(
                        onPressed: () => Navigator.pop(ctx, true),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF1A7A6E),
                          foregroundColor: Colors.white,
                        ),
                        child: Text(s.save),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );

    if (saved != true || !mounted) return;
    final newStructured = Map<String, dynamic>.from(_record.structured);
    if (selected.length > 1) {
      newStructured[HealthRecord.kStructuredPhotoPathsKey] = selected;
    } else {
      newStructured.remove(HealthRecord.kStructuredPhotoPathsKey);
    }
    final updated = HealthRecord(
      id: _record.id,
      profileId: _record.profileId,
      eventTime: _record.eventTime,
      uploadTime: _record.uploadTime,
      source: selected.isNotEmpty ? RecordSource.photo : _record.source,
      type: _record.type,
      content: _record.content,
      rawFilePath: selected.isNotEmpty ? selected.first : null,
      structured: newStructured,
      tags: _record.tags,
      isArchived: _record.isArchived,
      isDeleted: _record.isDeleted,
      deletedAt: _record.deletedAt,
    );
    await ref.read(recordDaoProvider).update(updated);
    await ref.read(timelineProvider.notifier).refresh();
    invalidateRecordQueries(ref);
    if (mounted) {
      setState(() {
        _record = updated;
        _activePhotoIndex = 0;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(s.saved)),
      );
    }
  }

  void _openFullScreenPhotos(List<String> paths, int initialIndex, AppStrings s) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _FullScreenPhotoPage(
          paths: paths,
          initialIndex: initialIndex,
          title: MedicalTextExtractor.buildTimelineTitle(
            _record,
            isEnglish: s.isEnglish,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(appStringsProvider);
    final colorScheme = Theme.of(context).colorScheme;
    final isDark = colorScheme.brightness == Brightness.dark;
    final title = MedicalTextExtractor.buildTimelineTitle(
      _record,
      isEnglish: s.isEnglish,
    );
    final photos = _record.photoPaths
        .where((path) => File(path).existsSync())
        .toList(growable: false);
    final t = _record.eventTime;
    final dateStr =
        '${t.year}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}'
        '${(t.hour != 0 || t.minute != 0) ? ' ${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}' : ''}';

    return Scaffold(
      appBar: AppBar(
        title: Text(title, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            icon: Icon(_isSpeaking ? Icons.stop_circle : Icons.volume_up),
            tooltip: _isSpeaking ? s.stopSpeaking : s.readAloud,
            onPressed: () => _toggleSpeech(s),
          ),
          IconButton(
            icon: const Icon(Icons.delete_outline),
            tooltip: s.delete,
            onPressed: () => _confirmDelete(s),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: const Color(0xFFE8F5F3),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  _record.isPendingAi
                      ? s.pendingAiLabel
                      : _record.localizedTypeLabel(s.isEnglish),
                  style: const TextStyle(
                    fontSize: 14,
                    color: Color(0xFF1A7A6E),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Text(
                dateStr,
                style: const TextStyle(fontSize: 16, color: Colors.grey),
              ),
              TextButton.icon(
                onPressed: () => _editDate(s),
                icon: const Icon(Icons.event, size: 18),
                label: Text(s.changeDate),
              ),
            ],
          ),
          const SizedBox(height: 12),

          if (photos.isNotEmpty) ...[
            GestureDetector(
              onTap: () => _openFullScreenPhotos(photos, _activePhotoIndex, s),
              child: Stack(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(14),
                    child: Container(
                      height: 280,
                      width: double.infinity,
                      color: Colors.grey.shade100,
                      child: PageView.builder(
                        itemCount: photos.length,
                        onPageChanged: (i) =>
                            setState(() => _activePhotoIndex = i),
                        itemBuilder: (_, i) => Image.file(
                          File(photos[i]),
                          key: ValueKey(photos[i]),
                          fit: BoxFit.cover,
                        ),
                      ),
                    ),
                  ),
                  if (photos.length > 1)
                    Positioned(
                      top: 10,
                      right: 10,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black54,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          '${_activePhotoIndex + 1} / ${photos.length}',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    s.tapPhotoToZoom,
                    style: const TextStyle(fontSize: 13, color: Colors.grey),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                TextButton.icon(
                  onPressed: (_isRotatingPhoto || _isReanalyzing)
                      ? null
                      : () => _rotateActivePhoto(s, photos),
                  icon: _isRotatingPhoto
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.rotate_right, size: 16),
                  label: Text(
                    s.isEnglish ? 'Rotate 90°' : '旋转',
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
                TextButton.icon(
                  onPressed: () => _editLinkedPhotos(s),
                  icon: const Icon(Icons.photo_library_outlined, size: 16),
                  label: Text(
                    s.isEnglish ? 'Adjust Photos' : '调整照片',
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
          ] else if (_record.type != RecordType.aiReply) ...[
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => _editLinkedPhotos(s),
                icon: const Icon(Icons.add_photo_alternate_outlined, size: 18),
                label: Text(s.isEnglish ? 'Link Photos' : '关联照片'),
              ),
            ),
            const SizedBox(height: 8),
          ],

          Card(
            elevation: 0,
            color: isDark ? colorScheme.surface : Colors.grey.shade50,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(
                color: isDark
                    ? colorScheme.outlineVariant
                    : Colors.grey.shade200,
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          s.recordContent,
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: isDark
                                ? const Color(0xFF4FB3A7)
                                : const Color(0xFF1A7A6E),
                          ),
                        ),
                      ),
                      TextButton.icon(
                        onPressed: () async {
                          await Clipboard.setData(
                            ClipboardData(text: _record.content),
                          );
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text(s.copiedText)),
                            );
                          }
                        },
                        icon: const Icon(Icons.copy, size: 16),
                        label: Text(s.copy),
                      ),
                      TextButton.icon(
                        onPressed: () => _editTitleAndContent(s),
                        icon: const Icon(Icons.edit_outlined, size: 16),
                        label: Text(s.edit),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  SelectableText(
                    _record.content,
                    style: TextStyle(
                      fontSize: 17,
                      height: 1.6,
                      color: isDark ? colorScheme.onSurface : Colors.black87,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          if (photos.isNotEmpty) ...[
            ElevatedButton.icon(
              onPressed: (_isReanalyzing || _isRotatingPhoto)
                  ? null
                  : () => _reanalyzePhotos(s, photos),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF1A7A6E),
                foregroundColor: Colors.white,
                minimumSize: const Size(double.infinity, 50),
              ),
              icon: _isReanalyzing
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.auto_fix_high_outlined),
              label: Text(
                _isReanalyzing
                    ? (s.isEnglish ? 'Re-analyzing...' : '重新识别中…')
                    : (s.isEnglish ? 'Re-analyze Photos' : '重新识别照片（纠正误差）'),
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
              ),
            ),
            if (_awaitingExternalReanalyze) ...[
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: _isReanalyzing
                    ? null
                    : () => _checkExternalReanalyzeClipboard(manual: true),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(double.infinity, 48),
                  foregroundColor: const Color(0xFF1A7A6E),
                  side: const BorderSide(color: Color(0xFF1A7A6E)),
                ),
                icon: const Icon(Icons.content_paste_go),
                label: Text(
                  s.isEnglish
                      ? 'Import Re-analysis from Clipboard'
                      : '从剪贴板导入重识结果',
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                ),
              ),
            ],
            const SizedBox(height: 10),
          ],
          OutlinedButton.icon(
            onPressed: () => _shareToExternalAiForVerify(s, photos),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(double.infinity, 50),
            ),
            icon: const Icon(Icons.ios_share),
            label: Text(
              _record.isPendingAi
                  ? (s.isEnglish ? 'Send to External AI' : '发给外部 AI 整理')
                  : (s.isEnglish ? 'Verify with Other AI' : '发给其他 AI 核实 / 解读'),
              style: const TextStyle(fontSize: 16),
            ),
          ),
        ],
      ),
    );
  }
}

class _FullScreenPhotoPage extends StatefulWidget {
  final List<String> paths;
  final int initialIndex;
  final String title;

  const _FullScreenPhotoPage({
    required this.paths,
    required this.initialIndex,
    required this.title,
  });

  @override
  State<_FullScreenPhotoPage> createState() => _FullScreenPhotoPageState();
}

class _FullScreenPhotoPageState extends State<_FullScreenPhotoPage> {
  late int _index;
  late PageController _controller;

  @override
  void initState() {
    super.initState();
    _index = widget.initialIndex;
    _controller = PageController(initialPage: widget.initialIndex);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        iconTheme: const IconThemeData(color: Colors.white),
        titleTextStyle: const TextStyle(
          color: Colors.white,
          fontSize: 18,
          fontWeight: FontWeight.w600,
        ),
        title: Text(
          widget.paths.length > 1
              ? '${widget.title} (${_index + 1}/${widget.paths.length})'
              : widget.title,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      body: PageView.builder(
        controller: _controller,
        itemCount: widget.paths.length,
        onPageChanged: (i) => setState(() => _index = i),
        itemBuilder: (_, i) => InteractiveViewer(
          minScale: 0.8,
          maxScale: 4.5,
          child: Center(
            child: Image.file(
              File(widget.paths[i]),
              key: ValueKey(widget.paths[i]),
              fit: BoxFit.contain,
            ),
          ),
        ),
      ),
    );
  }
}
