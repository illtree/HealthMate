import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// AI 问询页 - 一键复制健康上下文
class AiExportPage extends StatefulWidget {
  const AiExportPage({super.key});

  @override
  State<AiExportPage> createState() => _AiExportPageState();
}

class _AiExportPageState extends State<AiExportPage> {
  int _recentDays = 30;
  bool _includeBasicInfo = true;
  bool _includeMedications = true;
  bool _includeAllergies = true;
  bool _includeImplants = true;
  bool _includeRecentSymptoms = true;
  bool _copied = false;

  String _buildPrompt() {
    // TODO: 从数据库读取真实数据，目前用示例
    final buffer = StringBuffer();
    buffer.writeln('📋 我的健康档案（供AI参考）：');
    buffer.writeln('━' * 25);
    if (_includeBasicInfo) {
      buffer.writeln('基本信息：68岁，血型A型');
    }
    if (_includeAllergies) {
      buffer.writeln('⚠️ 过敏：青霉素');
    }
    if (_includeImplants) {
      buffer.writeln('🔩 植入设备：（无）');
    }
    if (_includeMedications) {
      buffer.writeln('当前用药：');
      buffer.writeln('  · 拜阿司匹林 100mg 每日一次');
    }
    if (_includeRecentSymptoms) {
      buffer.writeln('近${_recentDays}天记录：');
      buffer.writeln('  · （暂无记录）');
    }
    buffer.writeln('━' * 25);
    buffer.writeln('我的问题是：');
    buffer.writeln();
    buffer.writeln('⚠️ 以上仅供AI参考，所有建议请遵照医嘱。');
    return buffer.toString();
  }

  Future<void> _copyToClipboard() async {
    await Clipboard.setData(ClipboardData(text: _buildPrompt()));
    setState(() => _copied = true);
    await Future.delayed(const Duration(seconds: 3));
    if (mounted) setState(() => _copied = false);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('问AI')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // 说明卡
          Card(
            color: const Color(0xFFE8F5E9),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                '📱 把健康档案复制到 ChatGPT、文心一言、Kimi 等AI助手，让AI更了解你的情况。',
                style: Theme.of(context).textTheme.bodyLarge,
              ),
            ),
          ),
          const SizedBox(height: 16),

          // 内容选择
          Text('选择包含的内容：', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 8),
          _CheckRow('基本信息（年龄、血型）', _includeBasicInfo,
              (v) => setState(() => _includeBasicInfo = v)),
          _CheckRow('过敏史', _includeAllergies,
              (v) => setState(() => _includeAllergies = v)),
          _CheckRow('植入设备', _includeImplants,
              (v) => setState(() => _includeImplants = v)),
          _CheckRow('当前用药', _includeMedications,
              (v) => setState(() => _includeMedications = v)),
          _CheckRow('近期症状记录', _includeRecentSymptoms,
              (v) => setState(() => _includeRecentSymptoms = v)),

          if (_includeRecentSymptoms) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                const Text('包含最近：'),
                const SizedBox(width: 8),
                ChoiceChip(label: const Text('7天'),  selected: _recentDays == 7,  onSelected: (_) => setState(() => _recentDays = 7)),
                const SizedBox(width: 8),
                ChoiceChip(label: const Text('30天'), selected: _recentDays == 30, onSelected: (_) => setState(() => _recentDays = 30)),
                const SizedBox(width: 8),
                ChoiceChip(label: const Text('90天'), selected: _recentDays == 90, onSelected: (_) => setState(() => _recentDays = 90)),
              ],
            ),
          ],

          const SizedBox(height: 24),

          // 预览
          Text('预览：', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.grey[100],
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.grey[300]!),
            ),
            child: Text(_buildPrompt(), style: const TextStyle(fontSize: 14, height: 1.6)),
          ),

          const SizedBox(height: 24),

          // 复制按钮
          ElevatedButton.icon(
            onPressed: _copyToClipboard,
            icon: Icon(_copied ? Icons.check : Icons.copy),
            label: Text(_copied ? '已复制！去粘贴给AI吧' : '一键复制', style: const TextStyle(fontSize: 20)),
            style: ElevatedButton.styleFrom(
              backgroundColor: _copied ? Colors.green : const Color(0xFF1A7A6E),
              foregroundColor: Colors.white,
              minimumSize: const Size(double.infinity, 68),
            ),
          ),

          const SizedBox(height: 16),

          // 粘贴AI回复
          OutlinedButton.icon(
            onPressed: () {
              // TODO: 跳转到文字录入，来源标记为 ai_response
            },
            icon: const Icon(Icons.paste),
            label: const Text('粘贴AI回复（存入记录）', style: TextStyle(fontSize: 18)),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(double.infinity, 60),
            ),
          ),
        ],
      ),
    );
  }
}

Widget _CheckRow(String label, bool value, ValueChanged<bool> onChanged) {
  return CheckboxListTile(
    title: Text(label, style: const TextStyle(fontSize: 18)),
    value: value,
    onChanged: (v) => onChanged(v ?? false),
    controlAffinity: ListTileControlAffinity.leading,
    contentPadding: EdgeInsets.zero,
  );
}
