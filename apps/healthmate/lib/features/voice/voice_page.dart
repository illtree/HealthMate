import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/database/providers.dart';
import '../../core/models/health_record.dart';

/// 记一笔页面（文字 / 输入法语音输入）
class QuickNotePage extends ConsumerStatefulWidget {
  const QuickNotePage({super.key});

  @override
  ConsumerState<QuickNotePage> createState() => _QuickNotePageState();
}

class _QuickNotePageState extends ConsumerState<QuickNotePage> {
  final _textController = TextEditingController();
  RecordType _selectedType = RecordType.symptom;
  bool _isSaving = false;

  @override
  void dispose() {
    _textController.dispose();
    super.dispose();
  }

  Future<void> _saveRecord() async {
    final text = _textController.text.trim();
    if (text.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请先输入内容，或使用输入法语音输入')),
      );
      return;
    }

    setState(() => _isSaving = true);
    try {
      final profileId = ref.read(currentProfileIdProvider);
      if (profileId == null) {
        throw Exception('未选择健康档案');
      }

      final record = HealthRecord.create(
        profileId: profileId,
        source: RecordSource.text,
        type: _selectedType,
        content: text,
      );

      await ref.read(recordDaoProvider).insert(record);
      ref.read(timelineProvider.notifier).prependRecord(record);

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('✅ 已保存到记录'),
            backgroundColor: Color(0xFF1A7A6E),
          ),
        );
        Navigator.of(context).pop();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('保存失败：$e'), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('记一笔'),
        actions: [
          TextButton(
            onPressed: _isSaving ? null : _saveRecord,
            child: _isSaving
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('保存', style: TextStyle(fontSize: 18)),
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: const Color(0xFF1A7A6E).withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Row(
                children: [
                  Icon(Icons.keyboard_voice, color: Color(0xFF1A7A6E)),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '提示：点击输入法键盘上的话筒图标，即可直接语音输入',
                      style: TextStyle(fontSize: 15, color: Color(0xFF1A7A6E)),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            const Text('记录类型', style: TextStyle(fontSize: 16, color: Colors.grey)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 10,
              children: [
                RecordType.symptom,
                RecordType.medication,
                RecordType.other,
              ].map((type) {
                final selected = type == _selectedType;
                return ChoiceChip(
                  label: Text(
                    _typeName(type),
                    style: TextStyle(
                      fontSize: 17,
                      color: selected ? Colors.white : Colors.black87,
                    ),
                  ),
                  selected: selected,
                  selectedColor: const Color(0xFF1A7A6E),
                  onSelected: (_) => setState(() => _selectedType = type),
                );
              }).toList(),
            ),
            const SizedBox(height: 16),
            Expanded(
              child: TextField(
                controller: _textController,
                autofocus: true,
                maxLines: null,
                expands: true,
                textAlignVertical: TextAlignVertical.top,
                style: const TextStyle(fontSize: 20, height: 1.5),
                decoration: const InputDecoration(
                  hintText: '例如：今天早起有点头晕，血压 145/90…',
                  border: OutlineInputBorder(),
                  alignLabelWithHint: true,
                ),
              ),
            ),
            const SizedBox(height: 16),
            ElevatedButton.icon(
              onPressed: _isSaving ? null : _saveRecord,
              icon: const Icon(Icons.check, size: 26),
              label: const Text('保存记录', style: TextStyle(fontSize: 20)),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF1A7A6E),
                foregroundColor: Colors.white,
                minimumSize: const Size(double.infinity, 60),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _typeName(RecordType type) => switch (type) {
        RecordType.symptom => '🤒 症状感受',
        RecordType.medication => '💊 用药记录',
        _ => '📝 其他',
      };
}
