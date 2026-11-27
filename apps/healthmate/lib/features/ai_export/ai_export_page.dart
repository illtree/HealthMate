import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';
import '../../core/database/providers.dart';
import '../../core/models/health_profile.dart';
import '../../core/models/health_record.dart';
import '../../core/services/family_share_service.dart';

/// 分享页 — 复制健康上下文给外部 AI 窗口，或导出/导入档案给家人接力陪诊
class AiExportPage extends ConsumerStatefulWidget {
  const AiExportPage({super.key});

  @override
  ConsumerState<AiExportPage> createState() => _AiExportPageState();
}

class _AiExportPageState extends ConsumerState<AiExportPage> {
  int _recentDays = 30;
  bool _includeBasicInfo = true;
  bool _includeMedications = true;
  bool _includeAllergies = true;
  bool _includeImplants = true;
  bool _includeRecentSymptoms = true;
  bool _showPreview = false;
  bool _copied = false;

  bool _includePhotosInShare = true;
  bool _isExportingFamily = false;
  bool _isImportingFamily = false;

  String _buildPrompt(HealthProfile profile, List<HealthRecord> recentRecords) {
    final buffer = StringBuffer();
    buffer.writeln('📋 我的健康档案（供AI参考）：');
    buffer.writeln('━' * 25);

    if (_includeBasicInfo) {
      final ageStr = profile.age != null ? '${profile.age}岁' : '年龄未知';
      buffer.writeln('基本信息：$ageStr，血型${profile.bloodType ?? '未填写'}');
    }

    if (_includeAllergies && profile.allergies.isNotEmpty) {
      buffer.writeln('⚠️ 过敏：${profile.allergies.join('、')}');
    }

    if (_includeImplants && profile.implants.isNotEmpty) {
      buffer.writeln(
        '🔩 植入设备：${profile.implants.map((e) => e.name).join('、')}',
      );
    }

    if (profile.conditions.isNotEmpty) {
      buffer.writeln('慢性病：${profile.conditions.map((e) => e.name).join('、')}');
    }

    if (_includeMedications) {
      final activeMeds =
          profile.currentMedications.where((m) => m.isActive).toList();
      if (activeMeds.isNotEmpty) {
        buffer.writeln('当前用药：');
        for (final med in activeMeds) {
          final detail = [med.dosage, med.frequency]
              .whereType<String>()
              .where((s) => s.trim().isNotEmpty)
              .join(' ');
          buffer.writeln(
            '  · ${med.name}${detail.isNotEmpty ? '（$detail）' : ''}',
          );
        }
      }
    }

    if (_includeRecentSymptoms && recentRecords.isNotEmpty) {
      buffer.writeln('近${_recentDays}天记录：');
      for (final r in recentRecords.take(8)) {
        final date = '${r.eventTime.month}月${r.eventTime.day}日';
        buffer.writeln('  · $date ${r.typeLabel}：${r.summary}');
      }
    }

    buffer.writeln('━' * 25);
    buffer.writeln('我的问题是：');
    buffer.writeln();
    buffer.writeln('⚠️ 以上仅供AI参考，所有建议请遵照医嘱。');
    return buffer.toString();
  }

  Future<void> _copyToClipboard(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    setState(() => _copied = true);
    await Future.delayed(const Duration(seconds: 3));
    if (mounted) setState(() => _copied = false);
  }

  Future<void> _pasteAiResponse() async {
    final text = (await Clipboard.getData('text/plain'))?.text ?? '';
    if (!mounted || text.isEmpty) return;
    final profileId = ref.read(currentProfileIdProvider);
    if (profileId == null) return;

    final record = HealthRecord.create(
      profileId: profileId,
      source: RecordSource.aiResponse,
      type: RecordType.aiReply,
      content: text,
    );
    await ref.read(recordDaoProvider).insert(record);
    ref.read(timelineProvider.notifier).prependRecord(record);

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('✅ AI回复已存入记录'),
          backgroundColor: Color(0xFF1A7A6E),
        ),
      );
    }
  }

  Future<void> _exportForFamily(HealthProfile profile) async {
    if (_isExportingFamily || _isImportingFamily) return;
    setState(() => _isExportingFamily = true);
    try {
      final file = await FamilyShareService.exportProfileToFile(
        profile: profile,
        recordDao: ref.read(recordDaoProvider),
        includePhotos: _includePhotosInShare,
      );
      if (!mounted) return;
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path)],
          subject: '${profile.name}的健康档案',
          text:
              '健康助手档案分享包（${profile.name}）。收到文件后打开“健康助手 -> 分享 -> 分享给家人 -> 导入家人发来的档案”即可在本地直接重建。',
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('打包分享失败：$e'), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) setState(() => _isExportingFamily = false);
    }
  }

  Future<void> _importFromFamily() async {
    if (_isExportingFamily || _isImportingFamily) return;
    setState(() => _isImportingFamily = true);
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

      final choice = await _showImportConfirmDialog(bundle, sameNameTarget);
      if (choice == null || !mounted) return;

      final result = await FamilyShareService.importBundleToDatabase(
        bundle: bundle,
        profileDao: ref.read(profileDaoProvider),
        recordDao: ref.read(recordDaoProvider),
        mergeTarget: choice == _ImportMode.merge ? sameNameTarget : null,
        customNewName: (choice == _ImportMode.createNew && sameNameTarget != null)
            ? '${bundle.profile.name}（共享）'
            : null,
      );

      ref.invalidate(allProfilesProvider);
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
      if (mounted) setState(() => _isImportingFamily = false);
    }
  }

  Future<_ImportMode?> _showImportConfirmDialog(
    SharedProfileBundle bundle,
    HealthProfile? sameNameTarget,
  ) {
    final p = bundle.profile;
    return showDialog<_ImportMode>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('确认导入家人档案'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('档案名称：${p.name}',
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            Text(
              '• 慢性病：${p.conditions.length} 项\n'
              '• 当前用药：${p.currentMedications.length} 项\n'
              '• 过敏史：${p.allergies.length} 项 / 植入设备：${p.implants.length} 项\n'
              '• 健康记录：${bundle.records.length} 条（含 ${bundle.photoCount} 张照片）',
              style: const TextStyle(fontSize: 15, height: 1.5),
            ),
            if (sameNameTarget != null) ...[
              const SizedBox(height: 12),
              Text(
                '检测到本机已有「${sameNameTarget.name}」档案：可选择直接合并增量更新，或单独新建一份档案。',
                style: const TextStyle(fontSize: 14, color: Color(0xFF1A7A6E)),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          if (sameNameTarget != null) ...[
            OutlinedButton(
              onPressed: () => Navigator.pop(ctx, _ImportMode.createNew),
              child: const Text('新建独立档案'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, _ImportMode.merge),
              child: const Text('合并到现有档案'),
            ),
          ] else
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, _ImportMode.createNew),
              child: const Text('导入到本机'),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final profileAsync = ref.watch(currentProfileProvider);
    final recentAsync = ref.watch(recentRecordsProvider(_recentDays));

    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('分享'),
          bottom: TabBar(
            labelColor: const Color(0xFF1A7A6E),
            unselectedLabelColor: Colors.grey[700],
            indicatorColor: const Color(0xFF1A7A6E),
            labelStyle:
                const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            tabs: const [
              Tab(icon: Icon(Icons.copy_all), text: '复制给 AI'),
              Tab(icon: Icon(Icons.family_restroom), text: '分享给家人'),
            ],
          ),
        ),
        body: profileAsync.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => Center(child: Text('加载失败：$e')),
          data: (profile) {
            if (profile == null) {
              return const Center(child: Text('请先建立健康档案'));
            }
            final recentRecords = recentAsync.valueOrNull ?? [];
            final prompt = _buildPrompt(profile, recentRecords);

            return TabBarView(
              children: [
                _buildCopyToAiTab(context, prompt),
                _buildFamilyShareTab(context, profile),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildCopyToAiTab(BuildContext context, String prompt) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          color: const Color(0xFFE8F5E9),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              '📱 复制脱敏后的健康档案，直接粘贴到豆包、Kimi、ChatGPT 等 AI 对话框即可咨询。',
              style: Theme.of(context).textTheme.bodyLarge,
            ),
          ),
        ),
        const SizedBox(height: 16),
        Text('选择包含的内容：', style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 4),
        CheckboxListTile(
          title: const Text('基本信息（年龄、血型）', style: TextStyle(fontSize: 18)),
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
          title: const Text('当前用药', style: TextStyle(fontSize: 18)),
          value: _includeMedications,
          onChanged: (v) => setState(() => _includeMedications = v!),
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
        ),
        CheckboxListTile(
          title: const Text('近期症状记录', style: TextStyle(fontSize: 18)),
          value: _includeRecentSymptoms,
          onChanged: (v) => setState(() => _includeRecentSymptoms = v!),
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
        ),
        if (_includeRecentSymptoms) ...[
          const SizedBox(height: 4),
          Row(
            children: [
              const Text('包含最近：', style: TextStyle(fontSize: 16)),
              const SizedBox(width: 8),
              for (final d in [7, 30, 90])
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text('${d}天'),
                    selected: _recentDays == d,
                    onSelected: (_) => setState(() => _recentDays = d),
                  ),
                ),
            ],
          ),
        ],
        const SizedBox(height: 20),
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
                      Text(
                        '预览内容',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      const Spacer(),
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
          onPressed: () => _copyToClipboard(prompt),
          icon: Icon(_copied ? Icons.check : Icons.copy),
          label: Text(
            _copied ? '已复制！去粘贴给AI吧 👍' : '一键复制',
            style: const TextStyle(fontSize: 20),
          ),
          style: ElevatedButton.styleFrom(
            backgroundColor: _copied ? Colors.green : const Color(0xFF1A7A6E),
            foregroundColor: Colors.white,
            minimumSize: const Size(double.infinity, 68),
          ),
        ),
        const SizedBox(height: 16),
        OutlinedButton.icon(
          onPressed: _pasteAiResponse,
          icon: const Icon(Icons.paste, size: 24),
          label:
              const Text('粘贴AI回复（存入记录）', style: TextStyle(fontSize: 18)),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(double.infinity, 60),
          ),
        ),
        const SizedBox(height: 8),
        const Text(
          '从AI助手复制回复后，点击上方按钮存入健康记录，方便日后查阅。',
          style: TextStyle(fontSize: 14, color: Colors.grey),
          textAlign: TextAlign.center,
        ),
      ],
    );
  }

  Widget _buildFamilyShareTab(BuildContext context, HealthProfile profile) {
    final activeMedCount =
        profile.currentMedications.where((m) => m.isActive).length;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          color: const Color(0xFFE3F2FD),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              '👨‍👩‍👧‍👦 家人接力陪诊：把当前长辈的档案与病历打包发微信给另一位家人；对方在本页点击“导入家人发来的档案”，即可在自己手机本地重建同样数据。',
              style: Theme.of(context).textTheme.bodyLarge,
            ),
          ),
        ),
        const SizedBox(height: 16),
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
          onPressed:
              (_isExportingFamily || _isImportingFamily) ? null : () => _exportForFamily(profile),
          icon: _isExportingFamily
              ? const SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: Colors.white),
                )
              : const Icon(Icons.ios_share),
          label: Text(
            _isExportingFamily ? '正在打包分享文件...' : '打包并分享给家人',
            style: const TextStyle(fontSize: 20),
          ),
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFF1A7A6E),
            foregroundColor: Colors.white,
            minimumSize: const Size(double.infinity, 68),
          ),
        ),
        const SizedBox(height: 16),
        OutlinedButton.icon(
          onPressed:
              (_isExportingFamily || _isImportingFamily) ? null : _importFromFamily,
          icon: _isImportingFamily
              ? const SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.file_download_outlined, size: 26),
          label: Text(
            _isImportingFamily ? '正在读取档案...' : '导入家人发来的档案',
            style: const TextStyle(fontSize: 18),
          ),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(double.infinity, 62),
          ),
        ),
        const SizedBox(height: 12),
        const Text(
          '收到微信文件后请先“下载/保存到手机”，再点上方“导入家人发来的档案”选中该 .hmshare.json 文件即可。',
          style: TextStyle(fontSize: 14, color: Colors.grey, height: 1.5),
          textAlign: TextAlign.center,
        ),
      ],
    );
  }
}

enum _ImportMode { createNew, merge }
