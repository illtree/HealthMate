import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';
import '../../core/database/providers.dart';
import '../../core/models/health_record.dart';
import '../../core/services/medical_text_extractor.dart';
import '../settings/settings_page.dart';
import '../voice/voice_service.dart';

/// 记录详情页（查看与修改正文、复制正文、原图查看与转发、朗读、修改报告日期）
class RecordDetailPage extends ConsumerStatefulWidget {
  final HealthRecord record;

  const RecordDetailPage({super.key, required this.record});

  @override
  ConsumerState<RecordDetailPage> createState() => _RecordDetailPageState();
}

class _RecordDetailPageState extends ConsumerState<RecordDetailPage> {
  late HealthRecord _record;
  late TextEditingController _contentController;
  bool _isSpeaking = false;
  bool _isUpdatingDate = false;
  bool _isEditingContent = false;
  bool _isSavingContent = false;

  @override
  void initState() {
    super.initState();
    _record = widget.record;
    _contentController = TextEditingController(text: _record.content);
  }

  @override
  void dispose() {
    _contentController.dispose();
    super.dispose();
  }

  Future<void> _toggleSpeak() async {
    final voice = ref.read(voiceServiceProvider);
    if (_isSpeaking) {
      await voice.stopSpeaking();
      if (mounted) setState(() => _isSpeaking = false);
      return;
    }

    final rate = ref.read(speechRateProvider);
    setState(() => _isSpeaking = true);
    try {
      await voice.speak(
        _record.content,
        speechRate: rate,
        onComplete: () {
          if (mounted) setState(() => _isSpeaking = false);
        },
      );
    } catch (e) {
      if (mounted) {
        setState(() => _isSpeaking = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('朗读失败：$e'), backgroundColor: Colors.orange),
        );
      }
    }
  }

  Future<void> _pickEventDate() async {
    final now = DateTime.now();
    final lastDate = DateTime(now.year, now.month, now.day);
    final firstDate = DateTime(1990);
    var initialDate = DateTime(
      _record.eventTime.year,
      _record.eventTime.month,
      _record.eventTime.day,
    );
    if (initialDate.isAfter(lastDate)) initialDate = lastDate;
    if (initialDate.isBefore(firstDate)) initialDate = firstDate;

    final picked = await showDatePicker(
      context: context,
      initialDate: initialDate,
      firstDate: firstDate,
      lastDate: lastDate,
      helpText: '选择报告/检查产生日期',
    );
    if (picked == null || !mounted) return;

    await _updateEventTime(DateTime(picked.year, picked.month, picked.day));
  }

  Future<void> _updateEventTime(DateTime newTime) async {
    if (_isUpdatingDate) return;
    setState(() => _isUpdatingDate = true);
    try {
      final updated = _record.copyWith(eventTime: newTime);
      await ref.read(recordDaoProvider).update(updated);
      await ref.read(timelineProvider.notifier).refresh();
      invalidateRecordQueries(ref);

      if (mounted) {
        setState(() => _record = updated);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '✅ 记录日期已更新为 ${newTime.year}年${newTime.month}月${newTime.day}日',
            ),
            backgroundColor: const Color(0xFF1A7A6E),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('更新日期失败：$e'), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) setState(() => _isUpdatingDate = false);
    }
  }

  Future<void> _saveContentEdit() async {
    if (_isSavingContent) return;
    final trimmed = _contentController.text.trim();
    if (trimmed.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('记录内容不能为空')),
      );
      return;
    }

    setState(() => _isSavingContent = true);
    try {
      final map = _record.toMap();
      map['content'] = trimmed;
      final updated = HealthRecord.fromMap(map);
      await ref.read(recordDaoProvider).update(updated);
      await ref.read(timelineProvider.notifier).refresh();
      invalidateRecordQueries(ref);

      if (mounted) {
        setState(() {
          _record = updated;
          _isEditingContent = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('✅ 记录文字已更新'),
            backgroundColor: Color(0xFF1A7A6E),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('保存失败：$e'), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) setState(() => _isSavingContent = false);
    }
  }

  Future<void> _copyPlainContent() async {
    await Clipboard.setData(ClipboardData(text: _record.content));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('✅ 已复制记录正文'),
          backgroundColor: Color(0xFF1A7A6E),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = _record;
    final title = MedicalTextExtractor.buildTimelineTitle(r);
    final hasImage =
        r.rawFilePath != null && File(r.rawFilePath!).existsSync();
    final dt = r.eventTime;
    final hasClock = dt.hour != 0 || dt.minute != 0;
    final timeStr =
        '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}'
        '${hasClock ? ' ${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}' : ''}';

    final detectedDate = MedicalTextExtractor.extractEventTime(r.content);

    return Scaffold(
      appBar: AppBar(
        title: Text(title, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            icon: Icon(
              _isSpeaking
                  ? Icons.stop_circle_outlined
                  : Icons.volume_up_outlined,
              size: 28,
              color: _isSpeaking ? const Color(0xFF1A7A6E) : null,
            ),
            tooltip: _isSpeaking ? '停止朗读' : '朗读全文',
            onPressed: _toggleSpeak,
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Chip(
                label: Text(r.typeLabel, style: const TextStyle(fontSize: 14)),
                backgroundColor: const Color(0xFFE0F2F1),
              ),
              Text(
                timeStr,
                style: const TextStyle(fontSize: 15, color: Colors.grey),
              ),
              TextButton.icon(
                onPressed: _isUpdatingDate ? null : _pickEventDate,
                icon: const Icon(Icons.edit_calendar_outlined, size: 20),
                label: const Text('修改日期', style: TextStyle(fontSize: 15)),
              ),
            ],
          ),
          if (detectedDate != null &&
              (detectedDate.year != dt.year ||
                  detectedDate.month != dt.month ||
                  detectedDate.day != dt.day)) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0xFFE0F2F1),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  const Icon(Icons.auto_awesome,
                      size: 18, color: Color(0xFF1A7A6E)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '检测到报告日期：${detectedDate.year}年${detectedDate.month}月${detectedDate.day}日',
                      style: const TextStyle(
                        fontSize: 14,
                        color: Color(0xFF005046),
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: _isUpdatingDate
                        ? null
                        : () => _updateEventTime(detectedDate),
                    child: const Text('一键应用'),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 16),
          if (hasImage) ...[
            GestureDetector(
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) =>
                      _FullScreenPhotoPage(filePath: r.rawFilePath!, title: title),
                ),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 280),
                  child: Image.file(
                    File(r.rawFilePath!),
                    fit: BoxFit.cover,
                    width: double.infinity,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 6),
            const Center(
              child: Text(
                '点击图片可放大查看或转发原图',
                style: TextStyle(fontSize: 13, color: Colors.grey),
              ),
            ),
            const SizedBox(height: 16),
          ],
          Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      const Text(
                        '记录正文',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF1A7A6E),
                        ),
                      ),
                      if (!_isEditingContent)
                        Wrap(
                          spacing: 4,
                          children: [
                            TextButton.icon(
                              onPressed: _copyPlainContent,
                              icon: const Icon(Icons.copy_outlined, size: 18),
                              label: const Text('复制正文', style: TextStyle(fontSize: 15)),
                            ),
                            TextButton.icon(
                              onPressed: () {
                                _contentController.text = _record.content;
                                setState(() => _isEditingContent = true);
                              },
                              icon: const Icon(Icons.edit_outlined, size: 18),
                              label: const Text('修改错字', style: TextStyle(fontSize: 15)),
                            ),
                          ],
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (_isEditingContent) ...[
                    TextField(
                      controller: _contentController,
                      maxLines: null,
                      minLines: 7,
                      style: const TextStyle(fontSize: 17, height: 1.5),
                      decoration: const InputDecoration(
                        border: OutlineInputBorder(),
                        hintText: '可直接修正 OCR 错别字或补充关键数值',
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: _isSavingContent
                                ? null
                                : () => setState(() => _isEditingContent = false),
                            child: const Text('取消', style: TextStyle(fontSize: 16)),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: ElevatedButton.icon(
                            onPressed: _isSavingContent ? null : _saveContentEdit,
                            icon: _isSavingContent
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : const Icon(Icons.check, size: 18),
                            label: const Text('保存修改', style: TextStyle(fontSize: 16)),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF1A7A6E),
                              foregroundColor: Colors.white,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ] else
                    SelectableText(
                      r.content,
                      style: const TextStyle(fontSize: 18, height: 1.6),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 32),
        ],
      ),
    );
  }
}

class _FullScreenPhotoPage extends StatelessWidget {
  final String filePath;
  final String title;
  const _FullScreenPhotoPage({required this.filePath, required this.title});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: const Text('原图查看'),
        actions: [
          IconButton(
            icon: const Icon(Icons.ios_share),
            tooltip: '转发原图',
            onPressed: () {
              SharePlus.instance.share(
                ShareParams(files: [XFile(filePath)], subject: title),
              );
            },
          ),
        ],
      ),
      body: Center(
        child: InteractiveViewer(
          minScale: 0.5,
          maxScale: 5.0,
          child: Image.file(File(filePath)),
        ),
      ),
    );
  }
}
