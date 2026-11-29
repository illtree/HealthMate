import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';
import '../../core/database/providers.dart';
import '../../core/models/health_profile.dart';
import '../../core/models/health_record.dart';
import '../../core/services/ai_export_formatter.dart';
import '../../core/services/family_share_service.dart';
import '../../shared/widgets/profile_switcher_button.dart';

enum _RecordRangeMode { days90, all, custom }

/// 分享页 — 复制健康上下文给外部 AI 窗口，或打包导出/导入健康档案
class AiExportPage extends ConsumerStatefulWidget {
  const AiExportPage({super.key});

  @override
  ConsumerState<AiExportPage> createState() => _AiExportPageState();
}

class _AiExportPageState extends ConsumerState<AiExportPage> {
  _RecordRangeMode _rangeMode = _RecordRangeMode.days90;
  DateTimeRange? _customRange;
  bool _includeBasicInfo = true;
  bool _includeAllergies = true;
  bool _includeImplants = true;
  bool _includeConditions = true;
  bool _includeMedications = true;
  bool _includeRecentSymptoms = true;
  bool _attachOriginalPhotos = false;
  bool _showPreview = false;
  bool _copied = false;
  bool _isSharingWithPhotos = false;

  bool _includePhotosInShare = true;
  bool _isExportingShare = false;
  bool _isImportingShare = false;

  RecordRangeQuery _currentRangeQuery() {
    switch (_rangeMode) {
      case _RecordRangeMode.days90:
        return const RecordRangeQuery.days(90);
      case _RecordRangeMode.all:
        return const RecordRangeQuery.all();
      case _RecordRangeMode.custom:
        final now = DateTime.now();
        final range = _customRange ??
            DateTimeRange(
              start: now.subtract(const Duration(days: 90)),
              end: now,
            );
        return RecordRangeQuery.custom(range.start, range.end);
    }
  }

  String _formatShortDate(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  Future<void> _pickCustomRange() async {
    final now = DateTime.now();
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: now,
      initialDateRange: _customRange ??
          DateTimeRange(
            start: now.subtract(const Duration(days: 90)),
            end: now,
          ),
      helpText: '选择记录日期范围',
      saveText: '确定',
    );
    if (picked != null && mounted) {
      setState(() {
        _customRange = picked;
        _rangeMode = _RecordRangeMode.custom;
      });
    }
  }

  String _buildHeading(List<HealthRecord> records) {
    return switch (_rangeMode) {
      _RecordRangeMode.days90 => '近3个月记录：',
      _RecordRangeMode.all => '全部健康记录（共${records.length}条）：',
      _RecordRangeMode.custom => () {
          final r = _customRange;
          if (r == null) return '所选时间段记录：';
          return '${_formatShortDate(r.start)} 至 ${_formatShortDate(r.end)} 记录：';
        }(),
    };
  }

  String _buildPrompt(
    HealthProfile profile,
    List<HealthRecord> records,
    String? gender,
  ) {
    final maxRecords = _rangeMode == _RecordRangeMode.days90 ? 20 : 30;
    return AiExportFormatter.buildFullPrompt(
      profile: profile,
      records: records,
      gender: gender,
      includeBasicInfo: _includeBasicInfo,
      includeAllergies: _includeAllergies,
      includeImplants: _includeImplants,
      includeConditions: _includeConditions,
      includeMedications: _includeMedications,
      includeRecords: _includeRecentSymptoms,
      includeFullContent: true,
      rangeHeading: _buildHeading(records),
      maxRecords: maxRecords,
    );
  }

  Future<void> _handlePrimaryCopyOrShare(
    String prompt,
    List<String> photoPaths,
  ) async {
    await Clipboard.setData(ClipboardData(text: prompt));
    if (mounted) {
      setState(() => _copied = true);
      Future.delayed(const Duration(seconds: 3), () {
        if (mounted) setState(() => _copied = false);
      });
    }

    if (_attachOriginalPhotos && photoPaths.isNotEmpty) {
      if (_isSharingWithPhotos) return;
      setState(() => _isSharingWithPhotos = true);
      try {
        await SharePlus.instance.share(
          ShareParams(
            files: photoPaths.map(XFile.new).toList(),
            text: prompt,
            subject: '健康档案与检查原图',
          ),
        );
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('分享原图失败：$e'), backgroundColor: Colors.red),
          );
        }
      } finally {
        if (mounted) setState(() => _isSharingWithPhotos = false);
      }
    }
  }

  Future<void> _pasteAiResponse() async {
    final text = (await Clipboard.getData('text/plain'))?.text ?? '';
    if (!mounted || text.isEmpty) return;
    final profileId = ref.read(currentProfileIdProvider);
    if (profileId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请先建立档案后再存入记录')),
      );
      return;
    }

    final record = HealthRecord.create(
      profileId: profileId,
      source: RecordSource.aiResponse,
      type: RecordType.aiReply,
      content: text,
    );
    await ref.read(recordDaoProvider).insert(record);
    ref.read(timelineProvider.notifier).prependRecord(record);
    invalidateRecordQueries(ref);

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('✅ AI回复已存入记录'),
          backgroundColor: Color(0xFF1A7A6E),
        ),
      );
    }
  }

  Future<void> _exportArchive(HealthProfile profile, String? gender) async {
    if (_isExportingShare || _isImportingShare) return;
    setState(() => _isExportingShare = true);
    try {
      final file = await FamilyShareService.exportProfileToFile(
        profile: profile,
        recordDao: ref.read(recordDaoProvider),
        gender: gender,
        includePhotos: _includePhotosInShare,
      );
      if (!mounted) return;
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path)],
          subject: '${profile.name}的健康档案',
          text:
              '健康助手档案分享包（${profile.name}）。收到文件后打开“健康助手 -> 分享 -> 分享档案 -> 导入收到的档案”即可在本地直接重建。',
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('打包分享失败：$e'), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) setState(() => _isExportingShare = false);
    }
  }

  Future<void> _importArchive() async {
    if (_isExportingShare || _isImportingShare) return;
    setState(() => _isImportingShare = true);
    try {
      final picked = await FilePicker.platform.pickFiles(
        type: FileType.any,
        withData: true,
      );
      if (picked == null || picked.files.isEmpty) return;

      final file = picked.files.single;
      final bytes = file.bytes ??
          (file.path != null ? await File(file.path!).readAsBytes() : null);
      if (bytes == null || bytes.isEmpty) {
        throw const FormatException('无法读取所选文件内容');
      }

      final bundle = await FamilyShareService.parseBundleInIsolate(bytes);
      if (!mounted) return;

      final existingProfiles = await ref.read(profileDaoProvider).getAllProfiles();
      if (!mounted) return;

      final sameNameTarget = existingProfiles.cast<HealthProfile?>().firstWhere(
            (p) => p?.name.trim() == bundle.profile.name.trim(),
            orElse: () => null,
          );

      ProfileDiffSummary? diffSummary;
      if (sameNameTarget != null) {
        final localGender = await ref
            .read(profileDaoProvider)
            .getProfileGender(sameNameTarget.id);
        final existingRecords = await ref
            .read(recordDaoProvider)
            .exportAll(sameNameTarget.id);
        if (!mounted) return;
        diffSummary = FamilyShareService.analyzeMergeDiff(
          local: sameNameTarget,
          localGender: localGender,
          existingRecords: existingRecords,
          bundle: bundle,
        );
      }

      final decision = await _showImportConfirmDialog(
        bundle,
        sameNameTarget,
        diffSummary,
      );
      if (decision == null || !mounted) return;

      final result = await FamilyShareService.importBundleToDatabase(
        bundle: bundle,
        profileDao: ref.read(profileDaoProvider),
        recordDao: ref.read(recordDaoProvider),
        mergeTarget:
            decision.mode == _ImportMode.merge ? sameNameTarget : null,
        conflictStrategy: decision.strategy,
        customNewName:
            (decision.mode == _ImportMode.createNew && sameNameTarget != null)
                ? '${bundle.profile.name}（导入）'
                : null,
      );

      invalidateProfileQueries(ref);
      await switchActiveProfile(ref, result.profileId);

      if (mounted) {
        final actionLabel = result.mergedIntoExisting ? '已合并更新' : '已导入建立';
        final skipHint = result.skippedDuplicates > 0
            ? '，跳过 ${result.skippedDuplicates} 条已有记录'
            : '';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '✅ $actionLabel「${result.profileName}」（新增 ${result.importedRecords} 条记录$skipHint）',
            ),
            backgroundColor: const Color(0xFF1A7A6E),
            duration: const Duration(seconds: 4),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('导入失败：$e'), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) setState(() => _isImportingShare = false);
    }
  }

  Future<_ImportDecision?> _showImportConfirmDialog(
    SharedProfileBundle bundle,
    HealthProfile? sameNameTarget,
    ProfileDiffSummary? diff,
  ) {
    final p = bundle.profile;
    var strategy = ProfileConflictStrategy.keepLocal;
    return showDialog<_ImportDecision>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('确认导入档案'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '档案名称：${p.name}',
                  style: const TextStyle(
                      fontSize: 17, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 8),
                Text(
                  '• 慢性病：${p.conditions.length} 项\n'
                  '• 当前用药：${p.currentMedications.length} 项\n'
                  '• 过敏史：${p.allergies.length} 项 / 植入设备：${p.implants.length} 项\n'
                  '• 健康记录：${bundle.records.length} 条（含 ${bundle.photoCount} 张照片）',
                  style: const TextStyle(fontSize: 15, height: 1.5),
                ),
                if (sameNameTarget != null && diff != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFF8E1),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFFFFE082)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '检测到本机已有同名档案「${sameNameTarget.name}」：',
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF795548),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '• 新增记录 ${diff.newRecordsCount} 条（自动跳过 ${diff.duplicateRecordsCount} 条相同记录）'
                          '${diff.basicDiffs.isNotEmpty ? '\n• ${diff.basicDiffs.join('；')}' : ''}'
                          '${diff.updatedMedicationsCount > 0 ? '\n• 有 ${diff.updatedMedicationsCount} 项同名用药剂量或状态不同' : ''}'
                          '${diff.updatedConditionsCount > 0 ? '\n• 有 ${diff.updatedConditionsCount} 项同名慢病备注不同' : ''}'
                          '\n• 病历记录均只增不删，不会丢失旧记录',
                          style: const TextStyle(
                              fontSize: 13, height: 1.45, color: Color(0xFF5D4037)),
                        ),
                      ],
                    ),
                  ),
                  if (diff.hasConflicts) ...[
                    const SizedBox(height: 10),
                    const Text(
                      '合并遇到不同内容时：',
                      style:
                          TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                    ),
                    RadioListTile<ProfileConflictStrategy>(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      value: ProfileConflictStrategy.keepLocal,
                      groupValue: strategy,
                      onChanged: (v) =>
                          setDialogState(() => strategy = v!),
                      title: const Text('保留本机为主（仅补充缺失项）',
                          style: TextStyle(fontSize: 14)),
                    ),
                    RadioListTile<ProfileConflictStrategy>(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      value: ProfileConflictStrategy.overwriteWithIncoming,
                      groupValue: strategy,
                      onChanged: (v) =>
                          setDialogState(() => strategy = v!),
                      title: const Text('以收到档案更新同名差异项',
                          style: TextStyle(fontSize: 14)),
                    ),
                  ],
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            if (sameNameTarget != null) ...[
              OutlinedButton(
                onPressed: () => Navigator.pop(
                  ctx,
                  _ImportDecision(_ImportMode.createNew, strategy),
                ),
                child: const Text('新建独立档案'),
              ),
              ElevatedButton(
                onPressed: () => Navigator.pop(
                  ctx,
                  _ImportDecision(_ImportMode.merge, strategy),
                ),
                child: const Text('合并到现有档案'),
              ),
            ] else
              ElevatedButton(
                onPressed: () => Navigator.pop(
                  ctx,
                  _ImportDecision(_ImportMode.createNew, strategy),
                ),
                child: const Text('导入到本机'),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final profileAsync = ref.watch(currentProfileProvider);
    final gender = ref.watch(currentProfileGenderProvider).valueOrNull;
    final query = _currentRangeQuery();
    final rangeAsync = ref.watch(rangeRecordsProvider(query));

    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('分享'),
          actions: const [ProfileSwitcherButton()],
          bottom: TabBar(
            labelColor: const Color(0xFF1A7A6E),
            unselectedLabelColor: Colors.grey[700],
            indicatorColor: const Color(0xFF1A7A6E),
            labelStyle:
                const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            tabs: const [
              Tab(icon: Icon(Icons.copy_all), text: '复制给 AI'),
              Tab(icon: Icon(Icons.folder_shared_outlined), text: '分享档案'),
            ],
          ),
        ),
        body: profileAsync.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => Center(child: Text('加载失败：$e')),
          data: (profile) {
            final records = rangeAsync.valueOrNull ?? [];
            final maxRecords = _rangeMode == _RecordRangeMode.days90 ? 20 : 30;
            final photoPaths = _includeRecentSymptoms
                ? AiExportFormatter.collectExistingPhotoPaths(
                    records.take(maxRecords),
                  )
                : const <String>[];
            return TabBarView(
              children: [
                profile == null
                    ? _buildNoProfileCopyTab(context)
                    : _buildCopyToAiTab(
                        context,
                        _buildPrompt(profile, records, gender),
                        photoPaths,
                      ),
                _buildArchiveShareTab(context, profile, gender),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildNoProfileCopyTab(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.copy_all_outlined,
              size: 68,
              color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.45),
            ),
            const SizedBox(height: 16),
            Text('当前尚未建档', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            const Text(
              '建立档案后即可一键生成脱敏记录复制给外部 AI；如需导入他人传来的档案，请切换到“分享档案”。',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 15, color: Colors.grey),
            ),
            const SizedBox(height: 24),
            ElevatedButton.icon(
              onPressed: () => showCreateProfileDialog(context, ref),
              icon: const Icon(Icons.person_add_alt_1),
              label: const Text('新建档案', style: TextStyle(fontSize: 18)),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF1A7A6E),
                foregroundColor: Colors.white,
                minimumSize: const Size(200, 52),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCopyToAiTab(
    BuildContext context,
    String prompt,
    List<String> photoPaths,
  ) {
    final willShareWithPhotos = _attachOriginalPhotos && photoPaths.isNotEmpty;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text('选择包含的内容：', style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 4),
        CheckboxListTile(
          title: const Text('基本信息（性别、年龄、血型）', style: TextStyle(fontSize: 18)),
          value: _includeBasicInfo,
          onChanged: (v) => setState(() => _includeBasicInfo = v!),
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
        ),
        CheckboxListTile(
          title: const Text('过敏史', style: TextStyle(fontSize: 18)),
          value: _includeAllergies,
          onChanged: (v) => setState(() => _includeAllergies = v!),
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
        ),
        CheckboxListTile(
          title: const Text('植入设备', style: TextStyle(fontSize: 18)),
          value: _includeImplants,
          onChanged: (v) => setState(() => _includeImplants = v!),
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
        ),
        CheckboxListTile(
          title: const Text('慢性病', style: TextStyle(fontSize: 18)),
          value: _includeConditions,
          onChanged: (v) => setState(() => _includeConditions = v!),
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
        ),
        CheckboxListTile(
          title: const Text('当前用药', style: TextStyle(fontSize: 18)),
          value: _includeMedications,
          onChanged: (v) => setState(() => _includeMedications = v!),
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
        ),
        CheckboxListTile(
          title: const Text('健康记录（类型、时间、具体内容）', style: TextStyle(fontSize: 18)),
          value: _includeRecentSymptoms,
          onChanged: (v) => setState(() => _includeRecentSymptoms = v!),
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
        ),
        if (_includeRecentSymptoms) ...[
          const SizedBox(height: 6),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 6,
            children: [
              const Text('记录范围：', style: TextStyle(fontSize: 16)),
              ChoiceChip(
                label: const Text('近3个月'),
                selected: _rangeMode == _RecordRangeMode.days90,
                onSelected: (_) =>
                    setState(() => _rangeMode = _RecordRangeMode.days90),
              ),
              ChoiceChip(
                label: const Text('全部'),
                selected: _rangeMode == _RecordRangeMode.all,
                onSelected: (_) =>
                    setState(() => _rangeMode = _RecordRangeMode.all),
              ),
              ChoiceChip(
                label: const Text('自定义'),
                selected: _rangeMode == _RecordRangeMode.custom,
                onSelected: (_) => _pickCustomRange(),
              ),
            ],
          ),
          if (_rangeMode == _RecordRangeMode.custom && _customRange != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: InkWell(
                onTap: _pickCustomRange,
                child: Text(
                  '已选日期：${_formatShortDate(_customRange!.start)} 至 ${_formatShortDate(_customRange!.end)}（点击修改）',
                  style: const TextStyle(
                    fontSize: 14,
                    color: Color(0xFF1A7A6E),
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ),
          const SizedBox(height: 6),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(
              photoPaths.isNotEmpty
                  ? '同时附带记录原照片（${photoPaths.length} 张）'
                  : '同时附带记录原照片',
              style: const TextStyle(fontSize: 17),
            ),
            subtitle: Text(
              photoPaths.isNotEmpty
                  ? '开启后点击下方按钮会复制文字并附带原图分享'
                  : '当前所选记录暂无原照片',
              style: const TextStyle(fontSize: 13),
            ),
            value: willShareWithPhotos,
            onChanged: photoPaths.isEmpty
                ? null
                : (v) => setState(() => _attachOriginalPhotos = v),
          ),
        ],
        const SizedBox(height: 16),
        Container(
          decoration: BoxDecoration(
            color: Colors.grey[100],
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.grey[300]!),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => setState(() => _showPreview = !_showPreview),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 14,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '预览内容（约 ${prompt.length} 字）',
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                      ),
                      Text(
                        _showPreview ? '收起' : '点击展开',
                        style: const TextStyle(
                          color: Color(0xFF1A7A6E),
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(width: 4),
                      Icon(
                        _showPreview ? Icons.expand_less : Icons.expand_more,
                        color: const Color(0xFF1A7A6E),
                      ),
                    ],
                  ),
                ),
              ),
              if (_showPreview) ...[
                Divider(height: 1, color: Colors.grey[300]),
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    prompt,
                    style: const TextStyle(fontSize: 14, height: 1.6),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 20),
        ElevatedButton.icon(
          onPressed: _isSharingWithPhotos
              ? null
              : () => _handlePrimaryCopyOrShare(prompt, photoPaths),
          icon: _isSharingWithPhotos
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : Icon(
                  willShareWithPhotos
                      ? Icons.ios_share
                      : (_copied ? Icons.check : Icons.copy),
                ),
          label: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              willShareWithPhotos
                  ? '复制文字并带原图分享（${photoPaths.length} 张）'
                  : (_copied ? '已复制！去粘贴给AI吧 👍' : '一键复制文字'),
              style: const TextStyle(fontSize: 19),
            ),
          ),
          style: ElevatedButton.styleFrom(
            backgroundColor: (_copied && !willShareWithPhotos)
                ? Colors.green
                : const Color(0xFF1A7A6E),
            foregroundColor: Colors.white,
            minimumSize: const Size(double.infinity, 64),
          ),
        ),
        const SizedBox(height: 14),
        OutlinedButton.icon(
          onPressed: _pasteAiResponse,
          icon: const Icon(Icons.paste, size: 24),
          label:
              const Text('粘贴AI回复（存入记录）', style: TextStyle(fontSize: 18)),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(double.infinity, 58),
          ),
        ),
      ],
    );
  }

  Widget _buildArchiveShareTab(
    BuildContext context,
    HealthProfile? profile,
    String? gender,
  ) {
    final activeMedCount = profile == null
        ? 0
        : profile.currentMedications.where((m) => m.isActive).length;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          color: const Color(0xFFE3F2FD),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              '可将当前档案与病历记录打包发送给他人（或传到另一台手机）；接收方在本页点击“导入收到的档案”，即可在本地直接重建同样数据。',
              style: Theme.of(context).textTheme.bodyLarge,
            ),
          ),
        ),
        const SizedBox(height: 16),
        if (profile != null) ...[
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '当前准备分享的档案：${profile.name}',
                    style: const TextStyle(
                        fontSize: 18, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '慢性病 ${profile.conditions.length} 项 · 当前用药 $activeMedCount 项 · 过敏史 ${profile.allergies.length} 项',
                    style: const TextStyle(fontSize: 15, color: Colors.grey),
                  ),
                  const Divider(height: 24),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('同时打包病历/报告原图',
                        style: TextStyle(fontSize: 17)),
                    subtitle: const Text('关闭后仅传文字与档案，体积更小、发送更快',
                        style: TextStyle(fontSize: 13)),
                    value: _includePhotosInShare,
                    onChanged: (v) =>
                        setState(() => _includePhotosInShare = v),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 20),
          ElevatedButton.icon(
            onPressed: (_isExportingShare || _isImportingShare)
                ? null
                : () => _exportArchive(profile, gender),
            icon: _isExportingShare
                ? const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Colors.white),
                  )
                : const Icon(Icons.ios_share),
            label: Text(
              _isExportingShare ? '正在打包分享文件...' : '打包并分享档案',
              style: const TextStyle(fontSize: 20),
            ),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF1A7A6E),
              foregroundColor: Colors.white,
              minimumSize: const Size(double.infinity, 68),
            ),
          ),
        ] else
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  const Icon(Icons.info_outline, color: Colors.grey),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Text(
                      '当前尚无本地档案可导出；您可以直接点击下方按钮导入收到的档案。',
                      style: TextStyle(fontSize: 15, color: Colors.grey),
                    ),
                  ),
                ],
              ),
            ),
          ),
        const SizedBox(height: 16),
        OutlinedButton.icon(
          onPressed: (_isExportingShare || _isImportingShare)
              ? null
              : _importArchive,
          icon: _isImportingShare
              ? const SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.file_download_outlined, size: 26),
          label: Text(
            _isImportingShare ? '正在读取档案...' : '导入收到的档案',
            style: const TextStyle(fontSize: 18),
          ),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(double.infinity, 62),
          ),
        ),
        const SizedBox(height: 12),
        const Text(
          '收到文件后请先“下载/保存到手机”，再点上方“导入收到的档案”选中该 .hmshare.json 文件即可。',
          style: TextStyle(fontSize: 14, color: Colors.grey, height: 1.5),
          textAlign: TextAlign.center,
        ),
      ],
    );
  }
}

enum _ImportMode { createNew, merge }

class _ImportDecision {
  final _ImportMode mode;
  final ProfileConflictStrategy strategy;
  const _ImportDecision(this.mode, this.strategy);
}
