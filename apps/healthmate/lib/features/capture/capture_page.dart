import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../../core/database/providers.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/models/health_profile.dart';
import '../../core/models/health_record.dart';
import '../../core/services/ai_export_formatter.dart';
import '../../core/services/ai_vision_service.dart';
import '../../core/services/external_share_service.dart';
import '../../core/services/medical_text_extractor.dart';
import '../../core/services/privacy_scrubber.dart';
import '../../shared/widgets/profile_switcher_button.dart';

/// 极简拍照录入页：支持多图预览/删除/调整顺序，无离线 OCR，无类型/标题繁琐选项
class CapturePage extends ConsumerStatefulWidget {
  const CapturePage({super.key});

  @override
  ConsumerState<CapturePage> createState() => _CapturePageState();
}

class _CapturePageState extends ConsumerState<CapturePage> {
  final List<File> _photos = [];
  int _activeIndex = 0;
  bool _isWorking = false;
  final _pageController = PageController();

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  Future<void> _pickFromCamera({required bool append}) async {
    final picker = ImagePicker();
    final xFile = await picker.pickImage(
      source: ImageSource.camera,
      preferredCameraDevice: CameraDevice.rear,
    );
    if (xFile == null || !mounted) return;
    await _addFiles([File(xFile.path)], append: append);
  }

  Future<void> _retakeActivePhoto() async {
    final picker = ImagePicker();
    final xFile = await picker.pickImage(
      source: ImageSource.camera,
      preferredCameraDevice: CameraDevice.rear,
    );
    if (xFile == null || !mounted) return;
    setState(() {
      if (_photos.isEmpty) {
        _photos.add(File(xFile.path));
        _activeIndex = 0;
      } else {
        final idx = _activeIndex.clamp(0, _photos.length - 1);
        _photos[idx] = File(xFile.path);
        _activeIndex = idx;
      }
    });
  }

  Future<void> _rotateActivePhoto() async {
    if (_photos.isEmpty || _isWorking) return;
    final idx = _activeIndex.clamp(0, _photos.length - 1);
    final s = ref.read(appStringsProvider);
    setState(() => _isWorking = true);
    try {
      final tempDir = await getTemporaryDirectory();
      final ts = DateTime.now().millisecondsSinceEpoch;
      final destPath = p.join(tempDir.path, 'hm_rot_${ts}_$idx.jpg');
      final ok = await PrivacyScrubber.rotatePhotoToNewFileIsolate(
        _photos[idx].path,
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
      final oldPath = _photos[idx].path;
      setState(() {
        _photos[idx] = File(destPath);
      });
      if (p.basename(oldPath).startsWith('hm_rot_')) {
        try {
          File(oldPath).deleteSync();
        } catch (_) {}
      }
    } finally {
      if (mounted) setState(() => _isWorking = false);
    }
  }

  Future<void> _pickFromGallery({required bool append}) async {
    final picker = ImagePicker();
    final xFiles = await picker.pickMultiImage();
    if (xFiles.isEmpty || !mounted) return;
    await _addFiles(
      xFiles.map((x) => File(x.path)).toList(growable: false),
      append: append,
    );
  }

  Future<void> _addFiles(List<File> files, {required bool append}) async {
    if (files.isEmpty) return;
    final seenHashes = <String>{};
    if (append) {
      for (final existing in _photos) {
        final h = await PrivacyScrubber.computeFileSha256(existing.path);
        if (h != null) seenHashes.add(h);
      }
    }
    final uniqueFiles = <File>[];
    var skipped = 0;
    for (final f in files) {
      final h = await PrivacyScrubber.computeFileSha256(f.path);
      if (h != null && !seenHashes.add(h)) {
        skipped++;
        continue;
      }
      uniqueFiles.add(f);
    }
    if (!mounted) return;
    if (skipped > 0) {
      final s = ref.read(appStringsProvider);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(s.isEnglish
              ? 'Skipped $skipped duplicate photo(s) already in queue'
              : '已自动跳过 $skipped 张重复选取的相同照片'),
        ),
      );
    }
    if (uniqueFiles.isEmpty) return;

    setState(() {
      if (!append) {
        _photos.clear();
        _activeIndex = 0;
      }
      final start = _photos.length;
      _photos.addAll(uniqueFiles);
      _activeIndex = append ? start : 0;
    });
    if (_pageController.hasClients) {
      _pageController.jumpToPage(_activeIndex);
    }
  }

  void _removeAt(int idx) {
    if (idx < 0 || idx >= _photos.length) return;
    setState(() {
      _photos.removeAt(idx);
      if (_photos.isEmpty) {
        _activeIndex = 0;
      } else if (_activeIndex >= _photos.length) {
        _activeIndex = _photos.length - 1;
      }
    });
    if (_photos.isNotEmpty && _pageController.hasClients) {
      _pageController.jumpToPage(_activeIndex);
    }
  }

  void _moveLeft(int idx) {
    if (idx <= 0 || idx >= _photos.length) return;
    setState(() {
      final item = _photos.removeAt(idx);
      _photos.insert(idx - 1, item);
      _activeIndex = idx - 1;
    });
    if (_pageController.hasClients) {
      _pageController.jumpToPage(_activeIndex);
    }
  }

  void _moveRight(int idx) {
    if (idx < 0 || idx >= _photos.length - 1) return;
    setState(() {
      final item = _photos.removeAt(idx);
      _photos.insert(idx + 1, item);
      _activeIndex = idx + 1;
    });
    if (_pageController.hasClients) {
      _pageController.jumpToPage(_activeIndex);
    }
  }

  Future<List<File>?> _filterArchivedDuplicatePhotos(
    String profileId,
    AppStrings s,
  ) async {
    final dao = ref.read(recordDaoProvider);
    final existingRecords = await dao.exportAll(profileId);
    final archivedHashes = await PrivacyScrubber.collectArchivedPhotoHashes(
      existingRecords,
    );
    if (archivedHashes.isEmpty) return List<File>.from(_photos);

    final dupIndices = <int>[];
    for (var i = 0; i < _photos.length; i++) {
      final h = await PrivacyScrubber.computeFileSha256(_photos[i].path);
      if (h != null && archivedHashes.contains(h)) {
        dupIndices.add(i);
      }
    }
    if (dupIndices.isEmpty || !mounted) return List<File>.from(_photos);

    final allDup = dupIndices.length == _photos.length;
    final labels = dupIndices.map((i) => 'P$i').join('、');
    final remain = _photos.length - dupIndices.length;

    final skipDupPhotos = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          s.isEnglish
              ? 'Photo(s) Already Archived (${dupIndices.length})'
              : '发现 ${dupIndices.length} 张原图此前已入库',
        ),
        content: Text(
          allDup
              ? (s.isEnglish
                  ? 'All selected photos are identical to existing records. Skipping AI recognition saves API tokens and avoids duplicate reports.'
                  : '这 ${_photos.length} 张照片原图与档案中已收录的记录完全一致，无需再次发给 AI 识别，直接取消可节省额度并避免重复。')
              : (s.isEnglish
                  ? 'Photos $labels match existing records. Skip them and analyze only the remaining $remain new photo(s) to save AI tokens?'
                  : '照片 $labels 的原图此前已录入档案，跳过它们、仅识别其余 $remain 张新图可节省 AI 额度。'),
          style: const TextStyle(fontSize: 15, height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(s.isEnglish ? 'Analyze Anyway' : '仍然全部识别'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF1A7A6E),
              foregroundColor: Colors.white,
              minimumSize: const Size(0, 40),
            ),
            child: Text(
              allDup
                  ? (s.isEnglish ? 'Cancel (Save Tokens)' : '跳过（不调用 AI）')
                  : (s.isEnglish ? 'Analyze $remain New' : '仅识别 $remain 张新图'),
            ),
          ),
        ],
      ),
    );

    if (skipDupPhotos == false) {
      return List<File>.from(_photos);
    }
    if (allDup) return null;

    final dupSet = dupIndices.toSet();
    return [
      for (var i = 0; i < _photos.length; i++)
        if (!dupSet.contains(i)) _photos[i],
    ];
  }

  Future<({List<String> paths, List<String> hashes})> _savePermanentPhotos(
    List<File> sourcePhotos,
  ) async {
    final appDir = await getApplicationDocumentsDirectory();
    final imgDir = Directory(p.join(appDir.path, 'photos'));
    if (!await imgDir.exists()) await imgDir.create(recursive: true);
    final ts = DateTime.now().millisecondsSinceEpoch;
    final out = <String>[];
    final hashes = <String>[];
    for (var i = 0; i < sourcePhotos.length; i++) {
      final bytes = await sourcePhotos[i].readAsBytes();
      hashes.add(PrivacyScrubber.computeBytesSha256(bytes));
      final dest = File(p.join(imgDir.path, 'photo_${ts}_$i.jpg'));
      await dest.writeAsBytes(bytes, flush: true);
      out.add(dest.path);
    }
    return (paths: out, hashes: hashes);
  }

  Future<String> _saveAsPendingRecord(
    String profileId,
    List<String> savedPaths,
    List<String> savedHashes,
    AppStrings s,
  ) async {
    final dao = ref.read(recordDaoProvider);
    final pending = HealthRecord.create(
      profileId: profileId,
      source: RecordSource.photo,
      type: RecordType.other,
      content: s.isEnglish
          ? 'Photos saved (${savedPaths.length}). Send to AI or analyze later.'
          : '已保存 ${savedPaths.length} 张报告照片，待 AI 识别整理。',
      rawFilePath: savedPaths.first,
      structured: {
        if (savedPaths.length > 1)
          HealthRecord.kStructuredPhotoPathsKey: savedPaths,
        if (savedHashes.isNotEmpty)
          HealthRecord.kStructuredPhotoHashesKey: savedHashes,
        HealthRecord.kStructuredPendingAiKey: true,
      },
    );
    await dao.insert(pending);
    await ref.read(timelineProvider.notifier).refresh();
    invalidateRecordQueries(ref);
    return pending.id;
  }

  Future<void> _submitPrimaryAction() async {
    if (_photos.isEmpty || _isWorking) return;
    final profileId = await ensureActiveProfileId(context, ref);
    if (profileId == null || !mounted) return;

    await ref.read(aiConfigProvider.notifier).ensureLoaded();
    if (!mounted) return;
    final s = ref.read(appStringsProvider);
    final aiConfig = ref.read(aiConfigProvider);

    setState(() => _isWorking = true);
    try {
      final filteredPhotos = await _filterArchivedDuplicatePhotos(profileId, s);
      if (filteredPhotos == null || filteredPhotos.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(s.isEnglish
                  ? 'Skipped duplicate photo upload (AI tokens saved)'
                  : '已跳过重复原图，未消耗 AI 额度'),
            ),
          );
          Navigator.of(context).pop();
        }
        return;
      }

      final saved = await _savePermanentPhotos(filteredPhotos);
      if (aiConfig.isConfigured) {
        await _runBuiltInAiFlow(
          profileId,
          saved.paths,
          saved.hashes,
          aiConfig,
          s,
        );
      } else {
        await _runExternalAiFlow(profileId, saved.paths, saved.hashes, s);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('${s.saveFailed}: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isWorking = false);
    }
  }

  Future<void> _submitExternalAiFallback() async {
    if (_photos.isEmpty || _isWorking) return;
    final profileId = await ensureActiveProfileId(context, ref);
    if (profileId == null || !mounted) return;
    final s = ref.read(appStringsProvider);

    setState(() => _isWorking = true);
    try {
      final filteredPhotos = await _filterArchivedDuplicatePhotos(profileId, s);
      if (filteredPhotos == null || filteredPhotos.isEmpty) {
        if (mounted) Navigator.of(context).pop();
        return;
      }
      final saved = await _savePermanentPhotos(filteredPhotos);
      await _runExternalAiFlow(profileId, saved.paths, saved.hashes, s);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('${s.saveFailed}: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isWorking = false);
    }
  }

  Future<void> _runBuiltInAiFlow(
    String profileId,
    List<String> savedPaths,
    List<String> savedHashes,
    AiConfig aiConfig,
    AppStrings s,
  ) async {
    final profile = ref.read(currentProfileProvider).valueOrNull ??
        await ref.read(profileDaoProvider).getProfileById(profileId);
    final hashByPath = <String, String>{
      for (var i = 0; i < savedPaths.length && i < savedHashes.length; i++)
        savedPaths[i]: savedHashes[i],
    };
    String? pendingId;
    try {
      final jpegPhotos = <Uint8List>[];
      final analyzedPaths = <String>[];
      for (var i = 0; i < savedPaths.length; i++) {
        final compressed = await PrivacyScrubber.resizePhotoForAiIsolate(
          savedPaths[i],
          indexBadge: savedPaths.length > 1 ? jpegPhotos.length : null,
        );
        if (compressed != null) {
          jpegPhotos.add(compressed);
          analyzedPaths.add(savedPaths[i]);
        }
      }
      if (jpegPhotos.isEmpty) {
        throw Exception(s.isEnglish ? 'Failed to load images' : '图片读取失败');
      }

      final result = await AiVisionService().analyzeMedicalPhotos(
        config: aiConfig,
        jpegPhotos: jpegPhotos,
        patientName: profile?.name,
        isEnglish: s.isEnglish,
      );

      final dao = ref.read(recordDaoProvider);
      final existingRecords = await dao.exportAll(profileId);
      final candidates = <({
        HealthRecord record,
        String title,
        HealthRecord? duplicate,
      })>[];

      for (final r in result.reports) {
        final paths = r.photoIndices
            .where((i) => i >= 0 && i < analyzedPaths.length)
            .map((i) => analyzedPaths[i])
            .toList(growable: false);
        final usedPaths = paths.isNotEmpty
            ? paths
            : (result.reports.length == 1 && analyzedPaths.isNotEmpty
                ? <String>[analyzedPaths.first]
                : <String>[]);

        final structured = <String, dynamic>{};
        if (usedPaths.length > 1) {
          structured[HealthRecord.kStructuredPhotoPathsKey] = usedPaths;
        }
        final usedHashes = usedPaths
            .map((path) => hashByPath[path])
            .whereType<String>()
            .toList(growable: false);
        if (usedHashes.isNotEmpty) {
          structured[HealthRecord.kStructuredPhotoHashesKey] = usedHashes;
        }
        final title = r.title.trim();
        if (title.isNotEmpty) {
          structured[HealthRecord.kStructuredCustomTitleKey] = title;
        }
        final scrubbed = PrivacyScrubber.stripIrrelevantReportFields(
          r.content,
          patientName: profile?.name,
        );
        final finalContent = scrubbed.isEmpty ? r.content : scrubbed;
        final eventDate = MedicalTextExtractor.normalizeCapturedRecordDate(
          parsedDate: r.eventDate,
          title: title,
          content: finalContent,
        );
        final dup = MedicalTextExtractor.findDuplicateRecord(
          existingRecords: existingRecords,
          eventDate: eventDate,
          type: r.type,
          title: title,
          content: finalContent,
        );

        final rec = HealthRecord.create(
          profileId: profileId,
          source: usedPaths.isNotEmpty ? RecordSource.photo : RecordSource.text,
          type: r.type,
          content: finalContent,
          eventTime: eventDate,
          rawFilePath: usedPaths.isNotEmpty ? usedPaths.first : null,
          structured: structured,
        );
        candidates.add((record: rec, title: title, duplicate: dup));
      }

      var skipDuplicates = false;
      final dupItems =
          candidates.where((c) => c.duplicate != null).toList(growable: false);
      if (dupItems.isNotEmpty && mounted) {
        final summaryLines = dupItems
            .take(5)
            .map((c) {
              final d = c.record.eventTime;
              final dStr =
                  '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
              final label = c.title.isNotEmpty
                  ? c.title
                  : c.record.localizedTypeLabel(s.isEnglish);
              return '• $label ($dStr)';
            })
            .join('\n');
        final choice = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(
              s.isEnglish
                  ? 'Duplicate Report(s) Found (${dupItems.length})'
                  : '发现 ${dupItems.length} 份疑似重复报告',
            ),
            content: Text(
              s.isEnglish
                  ? 'Your archive already has very similar records on the same date:\n\n$summaryLines\n\nSkip duplicates to avoid saving the same report twice?'
                  : '记录中已有同日高度相似的内容：\n\n$summaryLines\n\n是否跳过重复项，避免同一份报告重复收录？',
              style: const TextStyle(fontSize: 15, height: 1.5),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(s.isEnglish ? 'Keep Anyway' : '仍然全部保存'),
              ),
              ElevatedButton(
                onPressed: () => Navigator.pop(ctx, true),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF1A7A6E),
                  foregroundColor: Colors.white,
                  minimumSize: const Size(0, 40),
                ),
                child: Text(s.isEnglish ? 'Skip Duplicates' : '跳过重复项'),
              ),
            ],
          ),
        );
        skipDuplicates = choice != false;
      }

      var savedCount = 0;
      var skippedCount = 0;
      for (final item in candidates) {
        if (skipDuplicates && item.duplicate != null) {
          skippedCount++;
          continue;
        }
        await dao.insert(item.record);
        savedCount++;
      }

      await ref.read(timelineProvider.notifier).refresh();
      invalidateRecordQueries(ref);

      final mergedSuggestions = AiExportFormatter.mergeProfileSuggestions(
        fromAi: result.profileSuggestions,
        visionReports: result.reports,
      );

      if (mounted) {
        final msg = skippedCount > 0
            ? (s.isEnglish
                ? 'Saved $savedCount new record(s), skipped $skippedCount duplicate(s)'
                : '已保存 $savedCount 条新记录，跳过 $skippedCount 条重复报告')
            : (s.isEnglish
                ? 'AI organized $savedCount record(s)'
                : 'AI 已自动识别并整理为 $savedCount 条记录');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(msg),
            backgroundColor: const Color(0xFF1A7A6E),
          ),
        );
        if (savedCount > 0 && mergedSuggestions.isNotEmpty && profile != null) {
          await _promptApplySuggestions(profile, mergedSuggestions, s);
        }
        if (mounted) Navigator.of(context).pop();
      }
    } catch (e) {
      pendingId =
          await _saveAsPendingRecord(profileId, savedPaths, savedHashes, s);
      if (!mounted) return;
      final useExternal = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(
            s.isEnglish
                ? 'AI Recognition Failed (Photos Saved)'
                : 'AI 识别未成功（照片已保存）',
          ),
          content: Text(
            s.isEnglish
                ? 'Your photos were safely saved as Pending AI.\n\nError: $e\n\nPlease check your AI model (e.g. deepseek-flash for vision), network, or switch to External AI.'
                : '照片已安全保存为「待 AI 整理」，不会丢失。\n\n原因：$e\n\n请检查设置里的模型名（DeepSeek 识图请用 deepseek-flash）、余额或网络，也可直接改发给外部 AI 处理。',
            style: const TextStyle(fontSize: 14, height: 1.5),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(s.isEnglish ? 'Keep Pending' : '先存为待整理'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF1A7A6E),
                foregroundColor: Colors.white,
                minimumSize: const Size(0, 40),
              ),
              child: Text(s.isEnglish ? 'Use External AI' : '改发给外部 AI'),
            ),
          ],
        ),
      );
      if (!mounted) return;
      if (useExternal == true) {
        await _runExternalAiFlow(
          profileId,
          savedPaths,
          savedHashes,
          s,
          existingPendingId: pendingId,
        );
      } else {
        Navigator.of(context).pop();
      }
    }
  }

  Future<void> _runExternalAiFlow(
    String profileId,
    List<String> savedPaths,
    List<String> savedHashes,
    AppStrings s, {
    String? existingPendingId,
  }) async {
    final profile = ref.read(currentProfileProvider).valueOrNull ??
        await ref.read(profileDaoProvider).getProfileById(profileId);
    final pendingId = existingPendingId ??
        await _saveAsPendingRecord(profileId, savedPaths, savedHashes, s);
    ref.read(lastExternalShareBatchProvider.notifier).state = PendingShareBatch(
      profileId: profileId,
      pendingRecordIds: [pendingId],
      photoPaths: List<String>.from(savedPaths),
    );

    final prompt = AiExportFormatter.buildBatchCapturePrompt(
      photoCount: savedPaths.length,
      patientName: profile?.name,
      isEnglish: s.isEnglish,
    );
    await Clipboard.setData(ClipboardData(text: prompt));
    if (!mounted) return;

    bool? shouldShare = true;
    final skipGuide = ref.read(skipExternalAiGuideProvider);
    if (!skipGuide) {
      var dontShowAgain = false;
      shouldShare = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            title: Text(
              s.isEnglish
                  ? 'Send ${savedPaths.length} Photo(s) to AI'
                  : '发送 ${savedPaths.length} 张照片给外部 AI',
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  s.isEnglish
                      ? 'Prompt copied. Tapping "Share Photos" sends the photos to your AI app.\nSome AI apps drop attached text when receiving photos—if only photos appear, paste the prompt into the chat box.'
                      : '提示词已复制到剪贴板，点「去分享照片」会把照片一并发给外部 AI。\n部分 AI 客户端收图时会丢掉附带文字，如只收到图片，在对话框长按「粘贴」提示词即可。',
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
                child: Text(s.isEnglish ? 'Share Photos' : '去分享照片'),
              ),
            ],
          ),
        ),
      );
      if (dontShowAgain && shouldShare != null) {
        await ref.read(skipExternalAiGuideProvider.notifier).setSkip(true);
      }
    }

    if (shouldShare == true) {
      var sharePaths = savedPaths;
      if (savedPaths.length > 1) {
        final tempDir = await getTemporaryDirectory();
        sharePaths = await PrivacyScrubber.prepareIndexedShareFilesIsolate(
          savedPaths,
          tempDirPath: tempDir.path,
        );
      }
      await ExternalShareService.shareFiles(
        filePaths: sharePaths,
        text: prompt,
        chooserTitle: s.isEnglish ? 'Share to AI' : '分享给外部 AI',
      );
    }

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            shouldShare == true
                ? (s.isEnglish
                    ? 'Prompt copied. Paste it into the AI chat, then copy the reply back.'
                    : '照片已保存、提问词已复制；记得在千问/豆包里粘贴发送提问词')
                : (s.isEnglish
                    ? 'Photos saved as Pending AI (prompt copied).'
                    : '照片已保存为“待 AI 整理”（提问词已复制）'),
          ),
          backgroundColor: const Color(0xFF1A7A6E),
        ),
      );
      Navigator.of(context).pop();
    }
  }

  Future<void> _savePhotosOnly() async {
    if (_photos.isEmpty || _isWorking) return;
    final profileId = await ensureActiveProfileId(context, ref);
    if (profileId == null || !mounted) return;
    final s = ref.read(appStringsProvider);

    setState(() => _isWorking = true);
    try {
      final saved = await _savePermanentPhotos(_photos);
      await _saveAsPendingRecord(profileId, saved.paths, saved.hashes, s);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(s.savedToTimeline),
            backgroundColor: const Color(0xFF1A7A6E),
          ),
        );
        Navigator.of(context).pop();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${s.saveFailed}: $e'), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) setState(() => _isWorking = false);
    }
  }

  Future<void> _promptApplySuggestions(
    HealthProfile profile,
    AiProfileSuggestions suggestions,
    AppStrings s,
  ) async {
    final newAllergies = suggestions.allergies
        .where((a) => !profile.allergies
            .any((e) => e.trim().toLowerCase() == a.trim().toLowerCase()))
        .toList();
    final newConditions = suggestions.conditions
        .where((c) => !profile.conditions
            .any((e) => e.name.trim().toLowerCase() == c.trim().toLowerCase()))
        .toList();
    final newMeds = suggestions.medications
        .map(MedicalTextExtractor.normalizeMedicationName)
        .where((m) => m.isNotEmpty)
        .where((m) => !profile.currentMedications
            .any((e) => MedicalTextExtractor.isSameMedicationName(e.name, m)))
        .toList();

    if (newAllergies.isEmpty && newConditions.isEmpty && newMeds.isEmpty) {
      return;
    }

    final selAllergies = Set<String>.from(newAllergies);
    final selConditions = Set<String>.from(newConditions);
    final selMeds = Set<String>.from(newMeds);

    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  s.isEnglish
                      ? 'Sync to "${profile.name}" Profile?'
                      : '发现可加入「${profile.name}」档案的信息',
                  style: Theme.of(ctx).textTheme.titleMedium,
                ),
                const SizedBox(height: 10),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 280),
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      ...newAllergies.map((a) => CheckboxListTile(
                            value: selAllergies.contains(a),
                            title: Text('⚠️ ${s.allergies}: $a'),
                            onChanged: (v) => setSheetState(() {
                              if (v == true) {
                                selAllergies.add(a);
                              } else {
                                selAllergies.remove(a);
                              }
                            }),
                          )),
                      ...newConditions.map((c) => CheckboxListTile(
                            value: selConditions.contains(c),
                            title: Text('🩺 ${s.conditions}: $c'),
                            onChanged: (v) => setSheetState(() {
                              if (v == true) {
                                selConditions.add(c);
                              } else {
                                selConditions.remove(c);
                              }
                            }),
                          )),
                      ...newMeds.map((m) => CheckboxListTile(
                            value: selMeds.contains(m),
                            title: Text('💊 ${s.medications}: $m'),
                            onChanged: (v) => setSheetState(() {
                              if (v == true) {
                                selMeds.add(m);
                              } else {
                                selMeds.remove(m);
                              }
                            }),
                          )),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => Navigator.pop(ctx, false),
                        child: Text(s.skip),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: ElevatedButton(
                        onPressed: () => Navigator.pop(ctx, true),
                        child: Text(s.applyNow),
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

    if (ok != true) return;
    if (selAllergies.isEmpty && selConditions.isEmpty && selMeds.isEmpty) {
      return;
    }

    try {
      final dao = ref.read(profileDaoProvider);
      final latest = await dao.getProfileById(profile.id) ?? profile;
      final mergedAllergies = [...latest.allergies];
      for (final a in selAllergies) {
        if (!mergedAllergies
            .any((e) => e.trim().toLowerCase() == a.trim().toLowerCase())) {
          mergedAllergies.add(a);
        }
      }
      final mergedConditions = [...latest.conditions];
      for (final c in selConditions) {
        if (!mergedConditions
            .any((e) => e.name.trim().toLowerCase() == c.trim().toLowerCase())) {
          mergedConditions.add(ChronicCondition(name: c));
        }
      }
      final mergedMeds = List<Medication>.from(
        MedicalTextExtractor.deduplicateMedications(latest.currentMedications),
      );
      for (final m in selMeds) {
        final clean = MedicalTextExtractor.normalizeMedicationName(m);
        if (clean.isEmpty) continue;
        if (!mergedMeds.any(
            (e) => MedicalTextExtractor.isSameMedicationName(e.name, clean))) {
          mergedMeds.add(Medication.create(name: clean));
        }
      }

      final updated = HealthProfile(
        id: latest.id,
        name: latest.name,
        avatarPath: latest.avatarPath,
        birthDate: latest.birthDate,
        bloodType: latest.bloodType,
        allergies: mergedAllergies,
        conditions: mergedConditions,
        currentMedications: mergedMeds,
        implants: latest.implants,
        emergencyContacts: latest.emergencyContacts,
        createdAt: latest.createdAt,
        updatedAt: DateTime.now(),
      );
      await dao.updateProfile(updated);
      invalidateProfileQueries(ref);
      final addedCount =
          selAllergies.length + selConditions.length + selMeds.length;
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(s.isEnglish
                ? 'Synced $addedCount item(s) to "${latest.name}"'
                : '已同步 $addedCount 项到「${latest.name}」档案'),
            backgroundColor: const Color(0xFF1A7A6E),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('${s.saveFailed}: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(appStringsProvider);
    final aiConfig = ref.watch(aiConfigProvider);

    return Scaffold(
      appBar: AppBar(title: Text(s.takePhoto)),
      body: _photos.isEmpty
          ? _EmptyCapture(
              s: s,
              onCamera: () => _pickFromCamera(append: false),
              onGallery: () => _pickFromGallery(append: false),
            )
          : Column(
              children: [
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      Stack(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(14),
                            child: Container(
                              height: 300,
                              width: double.infinity,
                              color: Colors.black,
                              child: PageView.builder(
                                controller: _pageController,
                                itemCount: _photos.length,
                                onPageChanged: (i) =>
                                    setState(() => _activeIndex = i),
                                itemBuilder: (_, i) => Image.file(
                                  _photos[i],
                                  key: ValueKey(_photos[i].path),
                                  fit: BoxFit.contain,
                                ),
                              ),
                            ),
                          ),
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
                                '${_activeIndex + 1} / ${_photos.length}',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      SizedBox(
                        height: 76,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          itemCount: _photos.length,
                          separatorBuilder: (_, __) => const SizedBox(width: 8),
                          itemBuilder: (_, i) {
                            final selected = i == _activeIndex;
                            return GestureDetector(
                              onTap: () {
                                setState(() => _activeIndex = i);
                                if (_pageController.hasClients) {
                                  _pageController.animateToPage(
                                    i,
                                    duration: const Duration(milliseconds: 200),
                                    curve: Curves.easeOut,
                                  );
                                }
                              },
                              child: Stack(
                                clipBehavior: Clip.none,
                                children: [
                                  Container(
                                    width: 64,
                                    height: 76,
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(8),
                                      border: Border.all(
                                        color: selected
                                            ? const Color(0xFF1A7A6E)
                                            : Colors.grey.shade300,
                                        width: selected ? 2.5 : 1,
                                      ),
                                    ),
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.circular(6),
                                      child: Image.file(
                                        _photos[i],
                                        fit: BoxFit.cover,
                                      ),
                                    ),
                                  ),
                                  Positioned(
                                    top: -6,
                                    right: -6,
                                    child: GestureDetector(
                                      onTap: () => _removeAt(i),
                                      child: Container(
                                        padding: const EdgeInsets.all(2),
                                        decoration: const BoxDecoration(
                                          color: Colors.black87,
                                          shape: BoxShape.circle,
                                        ),
                                        child: const Icon(
                                          Icons.close,
                                          size: 14,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                      if (_photos.length > 1) ...[
                        const SizedBox(height: 6),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            IconButton(
                              onPressed: _activeIndex > 0
                                  ? () => _moveLeft(_activeIndex)
                                  : null,
                              icon: const Icon(Icons.arrow_back_ios, size: 16),
                              tooltip: s.isEnglish ? 'Move left' : '左移一页',
                            ),
                            Text(
                              s.isEnglish
                                  ? 'AI will automatically split & order reports'
                                  : '混拍多份报告也没关系，AI 会自动拆分与排序',
                              style: const TextStyle(
                                fontSize: 13,
                                color: Colors.grey,
                              ),
                            ),
                            IconButton(
                              onPressed: _activeIndex < _photos.length - 1
                                  ? () => _moveRight(_activeIndex)
                                  : null,
                              icon:
                                  const Icon(Icons.arrow_forward_ios, size: 16),
                              tooltip: s.isEnglish ? 'Move right' : '右移一页',
                            ),
                          ],
                        ),
                      ],
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed:
                                  _isWorking ? null : _retakeActivePhoto,
                              style: OutlinedButton.styleFrom(
                                padding: const EdgeInsets.symmetric(horizontal: 6),
                              ),
                              icon: const Icon(Icons.replay_outlined, size: 18),
                              label: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  s.isEnglish ? 'Retake' : '重拍',
                                  maxLines: 1,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed:
                                  _isWorking ? null : _rotateActivePhoto,
                              style: OutlinedButton.styleFrom(
                                padding: const EdgeInsets.symmetric(horizontal: 6),
                              ),
                              icon: const Icon(Icons.rotate_right, size: 18),
                              label: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  s.isEnglish ? 'Rotate' : '旋转',
                                  maxLines: 1,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: _isWorking
                                  ? null
                                  : () => _pickFromCamera(append: true),
                              style: OutlinedButton.styleFrom(
                                padding: const EdgeInsets.symmetric(horizontal: 6),
                              ),
                              icon: const Icon(Icons.add_a_photo_outlined, size: 18),
                              label: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  s.isEnglish ? 'Next Photo' : '拍下一张',
                                  maxLines: 1,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        ElevatedButton.icon(
                          onPressed: _isWorking ? null : _submitPrimaryAction,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF1A7A6E),
                            foregroundColor: Colors.white,
                            minimumSize: const Size(double.infinity, 56),
                          ),
                          icon: _isWorking
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2.5,
                                    color: Colors.white,
                                  ),
                                )
                              : Icon(
                                  aiConfig.isConfigured
                                      ? Icons.auto_awesome
                                      : Icons.ios_share,
                                ),
                          label: Text(
                            _isWorking
                                ? (aiConfig.isConfigured
                                    ? (s.isEnglish
                                        ? 'Analyzing with AI...'
                                        : 'AI 识别整理中…')
                                    : (s.isEnglish
                                        ? 'Preparing...'
                                        : '准备发送中…'))
                                : (aiConfig.isConfigured
                                    ? (s.isEnglish
                                        ? 'Save & Analyze with AI'
                                        : '保存并 AI 智能识别')
                                    : (s.isEnglish
                                        ? 'Save & Send to AI'
                                        : '保存并发送到 AI')),
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const SizedBox(height: 6),
                        if (aiConfig.isConfigured)
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                            children: [
                              TextButton(
                                onPressed:
                                    _isWorking ? null : _submitExternalAiFallback,
                                child: Text(
                                  s.isEnglish
                                      ? 'Send to External AI'
                                      : '改发给外部 AI',
                                  style: const TextStyle(
                                    fontSize: 15,
                                    color: Color(0xFF1A7A6E),
                                  ),
                                ),
                              ),
                              TextButton(
                                onPressed: _isWorking ? null : _savePhotosOnly,
                                child: Text(
                                  s.isEnglish ? 'Save Only' : '仅保存照片',
                                  style: const TextStyle(
                                    fontSize: 15,
                                    color: Colors.grey,
                                  ),
                                ),
                              ),
                            ],
                          )
                        else
                          TextButton(
                            onPressed: _isWorking ? null : _savePhotosOnly,
                            child: Text(
                              s.isEnglish
                                  ? 'Save photos only'
                                  : '仅保存照片（稍后再整理）',
                              style: const TextStyle(
                                fontSize: 15,
                                color: Colors.grey,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}

class _EmptyCapture extends StatelessWidget {
  final AppStrings s;
  final VoidCallback onCamera;
  final VoidCallback onGallery;
  const _EmptyCapture({
    required this.s,
    required this.onCamera,
    required this.onGallery,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.document_scanner_outlined,
            size: 80,
            color: Colors.grey[400],
          ),
          const SizedBox(height: 24),
          Text(
            s.isEnglish
                ? 'Capture Reports, Prescriptions & Notes'
                : '拍照保存医院报告、处方、病历',
            style: const TextStyle(fontSize: 20),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          Text(
            s.isEnglish
                ? 'Take or select any number of clear photos. AI will automatically sort pages, dates, and remove personal info.'
                : '保证画面清晰完整即可，AI 会自动归类日期、排好页序并去除姓名隐私',
            style: const TextStyle(fontSize: 14, color: Colors.grey),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 36),
          ElevatedButton.icon(
            onPressed: onCamera,
            icon: const Icon(Icons.camera_alt, size: 28),
            label: Text(
              s.isEnglish ? 'Take Photo' : '拍 照',
              style: const TextStyle(fontSize: 22),
            ),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF1A7A6E),
              foregroundColor: Colors.white,
              minimumSize: const Size(double.infinity, 68),
            ),
          ),
          const SizedBox(height: 16),
          OutlinedButton.icon(
            onPressed: onGallery,
            icon: const Icon(Icons.photo_library, size: 28),
            label: Text(
              s.isEnglish ? 'Choose from Gallery' : '从相册选择（可多选）',
              style: const TextStyle(fontSize: 19),
            ),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(double.infinity, 60),
            ),
          ),
        ],
      ),
    );
  }
}
