import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/database/providers.dart';
import '../../core/models/health_profile.dart';
import '../../core/models/health_record.dart';

/// AI 问询页 — 生成结构化健康上下文，一键复制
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

  @override
  Widget build(BuildContext context) {
    final profileAsync = ref.watch(currentProfileProvider);
    final recentAsync = ref.watch(recentRecordsProvider(_recentDays));

    return Scaffold(
      appBar: AppBar(title: const Text('问AI')),
      body: profileAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('加载失败：$e')),
        data: (profile) {
          if (profile == null) {
            return const Center(child: Text('请先建立健康档案'));
          }
          final recentRecords = recentAsync.valueOrNull ?? [];
          final prompt = _buildPrompt(profile, recentRecords);

          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              // 说明卡
              Card(
                color: const Color(0xFFE8F5E9),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    '📱 复制健康档案，粘贴到 ChatGPT、文心一言、Kimi 等AI助手对话框，让AI更了解你的情况。',
                    style: Theme.of(context).textTheme.bodyLarge,
                  ),
                ),
              ),
              const SizedBox(height: 16),

              // 内容开关
              Text('选择包含的内容：',
                  style: Theme.of(context).textTheme.titleSmall),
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

              // 预览（默认收起，点击展开）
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
                              _showPreview
                                  ? Icons.expand_less
                                  : Icons.expand_more,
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

              // 一键复制按钮
              ElevatedButton.icon(
                onPressed: () => _copyToClipboard(prompt),
                icon: Icon(_copied ? Icons.check : Icons.copy),
                label: Text(
                  _copied ? '已复制！去粘贴给AI吧 👍' : '一键复制',
                  style: const TextStyle(fontSize: 20),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor:
                      _copied ? Colors.green : const Color(0xFF1A7A6E),
                  foregroundColor: Colors.white,
                  minimumSize: const Size(double.infinity, 68),
                ),
              ),
              const SizedBox(height: 16),

              // 粘贴AI回复
              OutlinedButton.icon(
                onPressed: _pasteAiResponse,
                icon: const Icon(Icons.paste, size: 24),
                label: const Text('粘贴AI回复（存入记录）',
                    style: TextStyle(fontSize: 18)),
                style: OutlinedButton.styleFrom(
                    minimumSize: const Size(double.infinity, 60)),
              ),
              const SizedBox(height: 8),
              const Text(
                '从AI助手复制回复后，点击上方按钮存入健康记录，方便日后查阅。',
                style: TextStyle(fontSize: 14, color: Colors.grey),
                textAlign: TextAlign.center,
              ),
            ],
          );
        },
      ),
    );
  }
}
