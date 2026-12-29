import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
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
import '../capture/capture_page.dart';
import 'record_detail_page.dart';

enum _DateFilter { all, days90, year1, custom }

class TimelinePage extends ConsumerStatefulWidget {
  const TimelinePage({super.key});

  @override
  ConsumerState<TimelinePage> createState() => _TimelinePageState();
}

class _TimelinePageState extends ConsumerState<TimelinePage>
    with WidgetsBindingObserver {
  final _searchController = TextEditingController();
  final _scrollController = ScrollController();

  _DateFilter _dateFilter = _DateFilter.all;
  DateTime? _customStart;
  DateTime? _customEnd;

  bool _isBatchOrganizing = false;
  bool _isImportingClipboard = false;
  String? _detectedClipboardReply;
  String _lastCheckedClipboard = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scrollController.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkClipboard());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _searchController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _checkClipboard();
      // Android 10+ 窗口焦点获取晚于 onResume，延迟补检一次避免漏读剪贴板
      Future.delayed(const Duration(milliseconds: 450), () {
        if (mounted) _checkClipboard();
      });
    }
  }

  void _onScroll() {
    if (_scrollController.position.pixels >=
        _scrollController.position.maxScrollExtent - 200) {
      ref.read(timelineProvider.notifier).loadMore();
    }
  }

  Future<void> _checkClipboard() async {
    if (_isImportingClipboard) return;
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final raw = data?.text?.trim() ?? '';
      if (raw.isEmpty ||
          raw == _lastCheckedClipboard ||
          raw == ref.read(lastImportedClipboardProvider)) {
        return;
      }
      _lastCheckedClipboard = raw;

      final looksLikeImport = raw.contains('HEALTHMATE_IMPORT') ||
          raw.contains('【报告校对') ||
          (raw.contains('{') && raw.contains('"reports"'));
      if (!looksLikeImport) return;

      final parsed = AiExportFormatter.parseExternalAiResponse(raw);
      if (parsed.hasReports && mounted) {
        setState(() => _detectedClipboardReply = raw);
      }
    } catch (_) {}
  }

  Future<void> _applyDateFilter(_DateFilter filter) async {
    if (filter == _DateFilter.custom) {
      final now = DateTime.now();
      final picked = await showDateRangePicker(
        context: context,
        firstDate: DateTime(1990),
        lastDate: DateTime(now.year, now.month, now.day),
        initialDateRange: _customStart != null && _customEnd != null
            ? DateTimeRange(start: _customStart!, end: _customEnd!)
            : DateTimeRange(
                start: now.subtract(const Duration(days: 90)),
                end: now,
              ),
      );
      if (picked == null || !mounted) return;
      setState(() {
        _dateFilter = _DateFilter.custom;
        _customStart = picked.start;
        _customEnd = picked.end;
      });
      await ref.read(timelineProvider.notifier).setSearchFilters(
            keyword: _searchController.text,
            startDate: picked.start,
            endDate: picked.end,
          );
      return;
    }

    setState(() => _dateFilter = filter);
    final now = DateTime.now();
    DateTime? start;
    if (filter == _DateFilter.days90) {
      start = now.subtract(const Duration(days: 90));
    } else if (filter == _DateFilter.year1) {
      start = DateTime(now.year - 1, now.month, now.day);
    }
    await ref.read(timelineProvider.notifier).setSearchFilters(
          keyword: _searchController.text,
          startDate: start,
          endDate: null,
        );
  }

  Future<void> _resetFilters() async {
    _searchController.clear();
    setState(() {
      _dateFilter = _DateFilter.all;
      _customStart = null;
      _customEnd = null;
    });
    await ref.read(timelineProvider.notifier).resetFilters();
  }

  Future<void> _batchOrganizePendingWithApi(
    List<HealthRecord> pendingRecords,
    AiConfig aiConfig,
    AppStrings s,
  ) async {
    if (_isBatchOrganizing) return;
    final profileId = await ensureActiveProfileId(context, ref);
    if (profileId == null || !mounted) return;

    final photoPaths = <String>[];
    for (final rec in pendingRecords) {
      for (final path in rec.photoPaths) {
        if (File(path).existsSync() && !photoPaths.contains(path)) {
          photoPaths.add(path);
        }
      }
    }
    if (photoPaths.isEmpty) return;

    setState(() => _isBatchOrganizing = true);
    try {
      final jpegPhotos = <Uint8List>[];
      final analyzedPaths = <String>[];
      for (var i = 0; i < photoPaths.length; i++) {
        final bytes = await PrivacyScrubber.resizePhotoForAiIsolate(
          photoPaths[i],
          indexBadge: photoPaths.length > 1 ? jpegPhotos.length : null,
        );
        if (bytes != null) {
          jpegPhotos.add(bytes);
          analyzedPaths.add(photoPaths[i]);
        }
      }
      if (jpegPhotos.isEmpty) {
        throw Exception(s.isEnglish ? 'No readable photos' : '未能读取照片');
      }

      final profile = ref.read(currentProfileProvider).valueOrNull;
      final result = await AiVisionService().analyzeMedicalPhotos(
        config: aiConfig,
        jpegPhotos: jpegPhotos,
        patientName: profile?.name,
        isEnglish: s.isEnglish,
      );

      final dao = ref.read(recordDaoProvider);
      final ignoreIds = pendingRecords.map((e) => e.id).toSet();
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
        final usedHashes = await PrivacyScrubber.computeFilesSha256(usedPaths);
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
          ignoreRecordIds: ignoreIds,
        );

        candidates.add((
          record: HealthRecord.create(
            profileId: profileId,
            source: usedPaths.isNotEmpty ? RecordSource.photo : RecordSource.text,
            type: r.type,
            content: finalContent,
            eventTime: eventDate,
            rawFilePath: usedPaths.isNotEmpty ? usedPaths.first : null,
            structured: structured,
          ),
          title: title,
          duplicate: dup,
        ));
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

      for (final rec in pendingRecords) {
        await dao.softDelete(rec.id);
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
                ? 'Saved $savedCount record(s), skipped $skippedCount duplicate(s)'
                : '已完成整理：新增 $savedCount 条，跳过 $skippedCount 条重复报告')
            : (s.isEnglish
                ? 'AI organized $savedCount record(s)'
                : 'AI 已完成补全，生成 $savedCount 条记录');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(msg),
            backgroundColor: const Color(0xFF1A7A6E),
          ),
        );
        if (savedCount > 0 && mergedSuggestions.isNotEmpty && profile != null) {
          await _promptApplySuggestions(profile, mergedSuggestions, s);
        }
      }
    } catch (e) {
      if (mounted) {
        final useExternal = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(s.isEnglish ? 'AI Organize Failed' : 'AI 整理失败'),
            content: Text(
              s.isEnglish
                  ? 'Error: $e\n\nPlease check your AI model (e.g. deepseek-flash for vision), quota, or network. You can also send these photos to an external AI.'
                  : '原因：$e\n\n请检查模型名（DeepSeek 识图请用 deepseek-flash）、余额或网络，也可直接改发给外部 AI 处理。',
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
                  minimumSize: const Size(0, 40),
                ),
                child: Text(s.isEnglish ? 'Use External AI' : '改发给外部 AI'),
              ),
            ],
          ),
        );
        if (useExternal == true && mounted) {
          await _sendPendingToExternalAi(pendingRecords, s);
        }
      }
    } finally {
      if (mounted) setState(() => _isBatchOrganizing = false);
    }
  }

  Future<void> _sendPendingToExternalAi(
    List<HealthRecord> pendingRecords,
    AppStrings s,
  ) async {
    final photoPaths = <String>[];
    for (final rec in pendingRecords) {
      for (final path in rec.photoPaths) {
        if (File(path).existsSync() && !photoPaths.contains(path)) {
          photoPaths.add(path);
        }
      }
    }
    if (photoPaths.isEmpty) return;
    final profile = ref.read(currentProfileProvider).valueOrNull;
    final activeProfileId = ref.read(currentProfileIdProvider);
    if (activeProfileId != null) {
      ref.read(lastExternalShareBatchProvider.notifier).state = PendingShareBatch(
        profileId: activeProfileId,
        pendingRecordIds:
            pendingRecords.map((e) => e.id).toList(growable: false),
        photoPaths: List<String>.from(photoPaths),
      );
    }
    final prompt = AiExportFormatter.buildBatchCapturePrompt(
      photoCount: photoPaths.length,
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
                  ? 'Send ${photoPaths.length} Photo(s) to AI'
                  : '发送 ${photoPaths.length} 张照片给外部 AI',
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  s.isEnglish
                      ? 'Prompt copied. Tapping "Share Photos" sends the photos to your AI app.\nSome AI apps drop attached text when receiving photos—if only photos appear, paste the prompt into the chat box.'
                      : '提示词已复制到剪贴板，点「去分享照片」会把照片一并发给外部 AI。\n部分 AI 客户端收图时会丢掉附带文字，如只收到图片，在对话框长按「粘贴」即可。',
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
      var sharePaths = photoPaths;
      if (photoPaths.length > 1) {
        final tempDir = await getTemporaryDirectory();
        sharePaths = await PrivacyScrubber.prepareIndexedShareFilesIsolate(
          photoPaths,
          tempDirPath: tempDir.path,
        );
      }
      await ExternalShareService.shareFiles(
        filePaths: sharePaths,
        text: prompt,
        chooserTitle: s.isEnglish ? 'Share to AI' : '分享给外部 AI',
      );
    }
  }

  Future<void> _manualImportFromClipboard(
    List<HealthRecord> pendingRecords,
    AppStrings s,
  ) async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final rawText = data?.text?.trim() ?? '';
    if (rawText.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(s.clipboardEmptyHint)),
        );
      }
      return;
    }

    final parsed = AiExportFormatter.parseExternalAiResponse(rawText);
    if (!parsed.hasReports) {
      if (!mounted) return;
      final photoPaths = <String>[];
      for (final rec in pendingRecords) {
        for (final path in rec.photoPaths) {
          if (File(path).existsSync() && !photoPaths.contains(path)) {
            photoPaths.add(path);
          }
        }
      }
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(
            s.isEnglish ? 'AI Reply Not Structured' : '未识别到结构化病历格式',
          ),
          content: Text(
            s.isEnglish
                ? 'Your clipboard text does not contain a 【HEALTHMATE_IMPORT】 JSON block. This usually happens when the AI app received the photos without the organizing prompt.\n\nTap "Copy Prompt" below and paste it into the same AI conversation so it outputs the importable format.'
                : '剪贴板里是普通文字，没有包含 【HEALTHMATE_IMPORT】 结构化数据。通常是因为千问/豆包收图时丢掉了提问词，只按普通聊天回复了。\n\n点击下方「复制提问词」，切回刚才那个 AI 对话框直接粘贴发送（不用重发照片），等它按格式回复后再全选复制回来即可。',
            style: const TextStyle(fontSize: 15, height: 1.5),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(s.cancel),
            ),
            if (photoPaths.isNotEmpty)
              ElevatedButton(
                onPressed: () async {
                  final profile = ref.read(currentProfileProvider).valueOrNull;
                  final prompt = AiExportFormatter.buildBatchCapturePrompt(
                    photoCount: photoPaths.length,
                    patientName: profile?.name,
                    isEnglish: s.isEnglish,
                  );
                  await Clipboard.setData(ClipboardData(text: prompt));
                  if (ctx.mounted) Navigator.pop(ctx);
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(s.isEnglish
                            ? 'Prompt copied! Paste it into your AI chat.'
                            : '提问词已复制，请直接粘贴发到千问/豆包刚才的对话里'),
                        backgroundColor: const Color(0xFF1A7A6E),
                      ),
                    );
                  }
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF1A7A6E),
                  foregroundColor: Colors.white,
                  minimumSize: const Size(0, 40),
                ),
                child: Text(s.isEnglish ? 'Copy Prompt' : '复制提问词'),
              ),
          ],
        ),
      );
      return;
    }

    await _importFromClipboard(rawText, pendingRecords, s);
  }

  Future<void> _importFromClipboard(
    String rawText,
    List<HealthRecord> pendingRecords,
    AppStrings s,
  ) async {
    if (_isImportingClipboard) return;
    _isImportingClipboard = true;
    if (mounted) {
      setState(() => _detectedClipboardReply = null);
    }
    try {
      final profileId = await ensureActiveProfileId(context, ref);
      if (profileId == null || !mounted) return;
      final profile = ref.read(currentProfileProvider).valueOrNull ??
          await ref.read(profileDaoProvider).getProfileById(profileId);
      final parsed = AiExportFormatter.parseExternalAiResponse(rawText);
      if (!parsed.hasReports) return;

      ref.read(lastImportedClipboardProvider.notifier).state = rawText;

      final dao = ref.read(recordDaoProvider);
      final existingRecords = await dao.exportAll(profileId);
      final activeRecordById = <String, HealthRecord>{
        for (final r in existingRecords)
          if (!r.isDeleted) r.id: r,
      };
      final lastBatch = ref.read(lastExternalShareBatchProvider);
      final useLastBatch = lastBatch != null &&
          lastBatch.profileId == profileId &&
          lastBatch.photoPaths.isNotEmpty &&
          lastBatch.pendingRecordIds.isNotEmpty &&
          lastBatch.pendingRecordIds.every(activeRecordById.containsKey);

      final targetPendingRecords = useLastBatch
          ? lastBatch.pendingRecordIds
              .map((id) => activeRecordById[id])
              .whereType<HealthRecord>()
              .toList(growable: false)
          : pendingRecords;

      final pendingPhotos = <String>[];
      if (useLastBatch) {
        for (final path in lastBatch.photoPaths) {
          if (File(path).existsSync() && !pendingPhotos.contains(path)) {
            pendingPhotos.add(path);
          }
        }
      } else {
        for (final rec in targetPendingRecords) {
          for (final path in rec.photoPaths) {
            if (File(path).existsSync() && !pendingPhotos.contains(path)) {
              pendingPhotos.add(path);
            }
          }
        }
      }

      final normalizedReports = AiExportFormatter.normalizeBatchReportIndices(
        parsed.reports,
        pendingPhotos.length,
      );

      final ignoreIds = targetPendingRecords.map((r) => r.id).toSet();
      final coveredIndices = <int>{};
      final candidates = <({
        HealthRecord record,
        String title,
        HealthRecord? duplicate,
      })>[];

      for (final item in normalizedReports) {
        final validIdx = item.photoIndices
            .where((i) => i >= 0 && i < pendingPhotos.length)
            .toList(growable: false);
        coveredIndices.addAll(validIdx);
        final mappedPaths = validIdx
            .map((i) => pendingPhotos[i])
            .toList(growable: false);
        final usedPaths = mappedPaths.isNotEmpty
            ? mappedPaths
            : (normalizedReports.length == 1 && pendingPhotos.length == 1
                ? <String>[pendingPhotos.first]
                : <String>[]);
        if (mappedPaths.isEmpty &&
            normalizedReports.length == 1 &&
            pendingPhotos.length == 1) {
          coveredIndices.add(0);
        }

        final structured = <String, dynamic>{};
        if (usedPaths.length > 1) {
          structured[HealthRecord.kStructuredPhotoPathsKey] = usedPaths;
        }
        final usedHashes = await PrivacyScrubber.computeFilesSha256(usedPaths);
        if (usedHashes.isNotEmpty) {
          structured[HealthRecord.kStructuredPhotoHashesKey] = usedHashes;
        }
        final title = item.title.trim();
        if (title.isNotEmpty) {
          structured[HealthRecord.kStructuredCustomTitleKey] = title;
        }
        final scrubbed = PrivacyScrubber.stripIrrelevantReportFields(
          item.correctedContent,
          patientName: profile?.name,
        );
        final finalContent =
            scrubbed.isEmpty ? item.correctedContent : scrubbed;
        final targetDate = MedicalTextExtractor.normalizeCapturedRecordDate(
          parsedDate: item.parsedDate,
          title: title,
          content: finalContent,
        );
        final recType = item.type ??
            MedicalTextExtractor.inferRecordType(item.correctedContent);
        final normContent = AiExportFormatter.normalizeForDedup(finalContent);
        final exactDup = existingRecords.where((e) =>
            !ignoreIds.contains(e.id) &&
            !e.isDeleted &&
            !e.isPendingAi &&
            e.eventTime.year == targetDate.year &&
            e.eventTime.month == targetDate.month &&
            e.eventTime.day == targetDate.day &&
            AiExportFormatter.normalizeForDedup(e.content) == normContent);
        if (exactDup.isNotEmpty) continue;

        final fuzzyDup = MedicalTextExtractor.findDuplicateRecord(
          existingRecords: existingRecords,
          eventDate: targetDate,
          type: recType,
          title: title,
          content: finalContent,
          ignoreRecordIds: ignoreIds,
        );

        final rec = HealthRecord.create(
          profileId: profileId,
          source: usedPaths.isNotEmpty ? RecordSource.photo : RecordSource.text,
          type: recType,
          content: finalContent,
          eventTime: targetDate,
          rawFilePath: usedPaths.isNotEmpty ? usedPaths.first : null,
          structured: structured,
        );
        candidates.add((record: rec, title: title, duplicate: fuzzyDup));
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

      if (targetPendingRecords.isNotEmpty) {
        for (final rec in targetPendingRecords) {
          await dao.softDelete(rec.id);
        }
      }
      if (useLastBatch) {
        ref.read(lastExternalShareBatchProvider.notifier).state = null;
      }

      var insertedReports = 0;
      for (final item in candidates) {
        if (skipDuplicates && item.duplicate != null) continue;
        await dao.insert(item.record);
        existingRecords.add(item.record);
        insertedReports++;
      }

      // 兜底：若外部 AI 漏标了某张待整理照片的序号，单独保留该照片避免丢失
      final uncoveredPaths = <String>[];
      for (var i = 0; i < pendingPhotos.length; i++) {
        if (!coveredIndices.contains(i)) {
          uncoveredPaths.add(pendingPhotos[i]);
        }
      }
      if (uncoveredPaths.isNotEmpty) {
        final uncoveredHashes =
            await PrivacyScrubber.computeFilesSha256(uncoveredPaths);
        await dao.insert(HealthRecord.create(
          profileId: profileId,
          source: RecordSource.photo,
          type: RecordType.other,
          content: s.isEnglish
              ? 'Photo saved (unmatched by AI index).'
              : '照片已保留（外部 AI 回复未标注该页序号）。',
          rawFilePath: uncoveredPaths.first,
          structured: {
            if (uncoveredPaths.length > 1)
              HealthRecord.kStructuredPhotoPathsKey: uncoveredPaths,
            if (uncoveredHashes.isNotEmpty)
              HealthRecord.kStructuredPhotoHashesKey: uncoveredHashes,
            HealthRecord.kStructuredCustomTitleKey:
                s.isEnglish ? 'Additional Photo' : '补充照片',
          },
        ));
      }

      if (parsed.hasAdvice) {
        final normAdvice =
            AiExportFormatter.normalizeForDedup(parsed.remainingAdvice);
        final adviceDup = existingRecords.any((e) =>
            e.type == RecordType.aiReply &&
            AiExportFormatter.normalizeForDedup(e.content) == normAdvice);
        if (!adviceDup && normAdvice.isNotEmpty) {
          final adviceRec = HealthRecord.create(
            profileId: profileId,
            source: RecordSource.aiResponse,
            type: RecordType.aiReply,
            content: parsed.remainingAdvice,
          );
          await dao.insert(adviceRec);
          existingRecords.add(adviceRec);
        }
      }

      await ref.read(timelineProvider.notifier).refresh();
      invalidateRecordQueries(ref);

      final mergedSuggestions = AiExportFormatter.mergeProfileSuggestions(
        fromAi: parsed.profileSuggestions,
        parsedReports: parsed.reports,
      );

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              insertedReports == 0
                  ? (s.isEnglish
                      ? 'Already imported earlier (skipped duplicates)'
                      : '这些记录已导入过，未重复添加')
                  : (s.isEnglish
                      ? 'Imported $insertedReports organized report(s)'
                      : '已导入 AI 整理好的 $insertedReports 条记录'),
            ),
            backgroundColor: const Color(0xFF1A7A6E),
          ),
        );
        if (mergedSuggestions.isNotEmpty && profile != null) {
          await _promptApplySuggestions(profile, mergedSuggestions, s);
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('${s.importFailed}: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isImportingClipboard = false);
      } else {
        _isImportingClipboard = false;
      }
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

  Future<void> _showQuickNoteDialog(AppStrings s) async {
    final profileId = await ensureActiveProfileId(context, ref);
    if (profileId == null || !mounted) return;
    final ctrl = TextEditingController();

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.quickNote),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLines: 5,
          decoration: InputDecoration(
            hintText: s.isEnglish
                ? 'Write symptoms, blood pressure, or doctor advice...'
                : '记录体感症状、血压血糖数值或医生嘱咐…',
            border: const OutlineInputBorder(),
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
    final text = ctrl.text.trim();
    if (ok != true || text.isEmpty) return;

    final type = MedicalTextExtractor.inferRecordType(text);
    final rec = HealthRecord.create(
      profileId: profileId,
      source: RecordSource.text,
      type: type == RecordType.other ? RecordType.symptom : type,
      content: text,
      eventTime: MedicalTextExtractor.extractEventTime(text) ?? DateTime.now(),
    );
    await ref.read(recordDaoProvider).insert(rec);
    await ref.read(timelineProvider.notifier).refresh();
    invalidateRecordQueries(ref);
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(appStringsProvider);
    final aiConfig = ref.watch(aiConfigProvider);
    final timelineAsync = ref.watch(timelineProvider);
    final notifier = ref.read(timelineProvider.notifier);
    final colorScheme = Theme.of(context).colorScheme;
    final isDark = colorScheme.brightness == Brightness.dark;

    final allItems = timelineAsync.valueOrNull ?? const <HealthRecord>[];
    final pendingRecords =
        allItems.where((r) => r.isPendingAi).toList(growable: false);

    return Scaffold(
      appBar: AppBar(
        title: Text(s.recordsTab),
        actions: const [ProfileSwitcherButton()],
      ),
      body: Column(
        children: [
          // 搜索与日期筛选
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: _searchController,
                  decoration: InputDecoration(
                    hintText: s.searchHint,
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: _searchController.text.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.clear),
                            onPressed: () {
                              _searchController.clear();
                              notifier.setSearchFilters(keyword: '');
                            },
                          )
                        : null,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                    isDense: true,
                  ),
                  onChanged: (v) {
                    setState(() {});
                    notifier.setSearchFilters(
                      keyword: v,
                      startDate: notifier.searchStartDate,
                      endDate: notifier.searchEndDate,
                    );
                  },
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: _FilterChip(
                        label: s.allTime,
                        selected: _dateFilter == _DateFilter.all,
                        onTap: () => _applyDateFilter(_DateFilter.all),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: _FilterChip(
                        label: s.last90Days,
                        selected: _dateFilter == _DateFilter.days90,
                        onTap: () => _applyDateFilter(_DateFilter.days90),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: _FilterChip(
                        label: s.last1Year,
                        selected: _dateFilter == _DateFilter.year1,
                        onTap: () => _applyDateFilter(_DateFilter.year1),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: _FilterChip(
                        label: s.customRange,
                        selected: _dateFilter == _DateFilter.custom,
                        onTap: () => _applyDateFilter(_DateFilter.custom),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          // 剪贴板 AI 回流导入条
          if (_detectedClipboardReply != null &&
              ref.watch(lastImportedClipboardProvider) !=
                  _detectedClipboardReply)
            Container(
              margin: const EdgeInsets.fromLTRB(16, 6, 16, 4),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: const Color(0xFFE8F5F3),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: const Color(0xFF1A7A6E).withValues(alpha: 0.35),
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.assignment_turned_in_outlined,
                        color: Color(0xFF1A7A6E),
                        size: 18,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          s.isEnglish
                              ? 'AI reply detected in clipboard. Import organized records?'
                              : '检测到剪贴板中有 AI 整理好的病历结果，可一键导入',
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: _isImportingClipboard
                              ? null
                              : () => setState(
                                  () => _detectedClipboardReply = null),
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(0, 36),
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                          ),
                          child: Text(s.skip),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: ElevatedButton(
                          onPressed: _isImportingClipboard
                              ? null
                              : () => _importFromClipboard(
                                    _detectedClipboardReply!,
                                    pendingRecords,
                                    s,
                                  ),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF1A7A6E),
                            foregroundColor: Colors.white,
                            minimumSize: const Size(0, 36),
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                          ),
                          child: Text(s.applyNow),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),

          // 待 AI 整理提醒条
          if (pendingRecords.isNotEmpty)
            Container(
              margin: const EdgeInsets.fromLTRB(16, 6, 16, 4),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF2A2214) : Colors.amber.shade50,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: isDark
                      ? const Color(0xFF6B5322)
                      : Colors.amber.shade200,
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.hourglass_top,
                        color: isDark
                            ? Colors.amber.shade200
                            : Colors.orange,
                        size: 18,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          s.isEnglish
                              ? '${pendingRecords.length} photo record(s) awaiting AI'
                              : '有 ${pendingRecords.length} 条照片记录待 AI 整理',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                            color: isDark
                                ? Colors.amber.shade100
                                : Colors.black87,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (aiConfig.isConfigured) ...[
                    ElevatedButton(
                      onPressed: _isBatchOrganizing
                          ? null
                          : () => _batchOrganizePendingWithApi(
                              pendingRecords, aiConfig, s),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF1A7A6E),
                        foregroundColor: Colors.white,
                        minimumSize: const Size(0, 36),
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                      ),
                      child: Text(
                        _isBatchOrganizing
                            ? s.aiThinking
                            : (s.isEnglish ? 'Analyze Now' : '立即 AI 整理'),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton(
                          onPressed: _isBatchOrganizing
                              ? null
                              : () =>
                                  _sendPendingToExternalAi(pendingRecords, s),
                          style: TextButton.styleFrom(
                            minimumSize: const Size(0, 28),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 2),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          child: Text(
                            s.isEnglish ? 'Use External AI' : '改发给外部 AI',
                            style: const TextStyle(fontSize: 13),
                          ),
                        ),
                        const SizedBox(width: 6),
                        TextButton(
                          onPressed: _isBatchOrganizing
                              ? null
                              : () =>
                                  _manualImportFromClipboard(pendingRecords, s),
                          style: TextButton.styleFrom(
                            minimumSize: const Size(0, 28),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 2),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          child: Text(
                            s.isEnglish ? 'Import Reply' : '导入 AI 回复',
                            style: const TextStyle(fontSize: 13),
                          ),
                        ),
                      ],
                    ),
                  ]
                  else
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () =>
                                _sendPendingToExternalAi(pendingRecords, s),
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(0, 36),
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 10),
                            ),
                            icon: const Icon(Icons.ios_share, size: 16),
                            label: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                s.isEnglish ? 'Send to AI' : '发给 AI',
                                maxLines: 1,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: ElevatedButton.icon(
                            onPressed: () =>
                                _manualImportFromClipboard(pendingRecords, s),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF1A7A6E),
                              foregroundColor: Colors.white,
                              minimumSize: const Size(0, 36),
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 10),
                            ),
                            icon: const Icon(Icons.content_paste_go, size: 16),
                            label: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                s.isEnglish ? 'Import Reply' : '导入 AI 回复',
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

          // 时间轴列表
          Expanded(
            child: timelineAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('${s.loadFailed}: $e'),
                    const SizedBox(height: 8),
                    ElevatedButton(
                      onPressed: () => notifier.refresh(),
                      child: Text(s.retry),
                    ),
                  ],
                ),
              ),
              data: (records) {
                if (records.isEmpty) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            notifier.hasActiveFilters
                                ? Icons.search_off
                                : Icons.folder_open_outlined,
                            size: 68,
                            color: Colors.grey[400],
                          ),
                          const SizedBox(height: 12),
                          Text(
                            notifier.hasActiveFilters
                                ? s.noMatchTitle
                                : s.noRecordsTitle,
                            style: const TextStyle(fontSize: 20),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            notifier.hasActiveFilters
                                ? s.noMatchHint
                                : s.noRecordsHint,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 15,
                              color: Colors.grey,
                            ),
                          ),
                          if (notifier.hasActiveFilters) ...[
                            const SizedBox(height: 14),
                            OutlinedButton(
                              onPressed: _resetFilters,
                              child: Text(s.resetFilters),
                            ),
                          ],
                        ],
                      ),
                    ),
                  );
                }

                return RefreshIndicator(
                  onRefresh: () => notifier.refresh(),
                  child: ListView.builder(
                    controller: _scrollController,
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
                    itemCount: records.length + 1,
                    itemBuilder: (_, i) {
                      if (i == records.length) {
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          child: Center(
                            child: notifier.hasMore
                                ? const CircularProgressIndicator()
                                : Text(
                                    s.allLoaded,
                                    style: const TextStyle(
                                      fontSize: 13,
                                      color: Colors.grey,
                                    ),
                                  ),
                          ),
                        );
                      }
                      final r = records[i];
                      final title = MedicalTextExtractor.buildTimelineTitle(
                        r,
                        isEnglish: s.isEnglish,
                      );
                      final dateText =
                          '${r.eventTime.year}-${r.eventTime.month.toString().padLeft(2, '0')}-${r.eventTime.day.toString().padLeft(2, '0')}';

                      return Card(
                        margin: const EdgeInsets.only(bottom: 10),
                        elevation: 0.5,
                        color: isDark ? colorScheme.surface : null,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                          side: BorderSide(
                            color: isDark
                                ? colorScheme.outlineVariant
                                : Colors.grey.shade200,
                          ),
                        ),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(14),
                          onTap: () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => RecordDetailPage(record: r),
                            ),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(14),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (r.photoPaths.isNotEmpty &&
                                    File(r.photoPaths.first).existsSync()) ...[
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(8),
                                    child: Image.file(
                                      File(r.photoPaths.first),
                                      width: 56,
                                      height: 56,
                                      fit: BoxFit.cover,
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                ],
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              title,
                                              style: const TextStyle(
                                                fontSize: 17,
                                                fontWeight: FontWeight.w600,
                                              ),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Text(
                                            dateText,
                                            style: const TextStyle(
                                              fontSize: 13,
                                              color: Colors.grey,
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 6),
                                      Text(
                                        r.summary,
                                        style: TextStyle(
                                          fontSize: 15,
                                          color: isDark
                                              ? colorScheme.onSurface
                                              : Colors.black87,
                                          height: 1.4,
                                        ),
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                      if (r.photoCount > 1) ...[
                                        const SizedBox(height: 4),
                                        Text(
                                          s.isEnglish
                                              ? '${r.photoCount} pages'
                                              : '共 ${r.photoCount} 页照片',
                                          style: const TextStyle(
                                            fontSize: 12,
                                            color: Color(0xFF1A7A6E),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                );
              },
            ),
          ),
        ],
      ),
      floatingActionButton: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          FloatingActionButton(
            heroTag: 'quick_note_fab',
            tooltip: s.quickNote,
            backgroundColor: Colors.white,
            foregroundColor: const Color(0xFF1A7A6E),
            onPressed: () => _showQuickNoteDialog(s),
            child: const Icon(Icons.keyboard_alt_outlined, size: 28),
          ),
          const SizedBox(width: 12),
          FloatingActionButton(
            heroTag: 'take_photo_fab',
            tooltip: s.takePhoto,
            backgroundColor: const Color(0xFF1A7A6E),
            foregroundColor: Colors.white,
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const CapturePage()),
            ),
            child: const Icon(Icons.camera_alt, size: 28),
          ),
        ],
      ),
    );
  }
}

class _FilterChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _FilterChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? const Color(0xFF1A7A6E) : const Color(0xFFF3F8F7),
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected
                  ? const Color(0xFF1A7A6E)
                  : Colors.grey.shade300,
            ),
          ),
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                label,
                maxLines: 1,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: selected ? Colors.white : Colors.black87,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
