import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/database/providers.dart';
import '../../core/models/health_record.dart';
import '../../core/services/medical_text_extractor.dart';
import '../settings/settings_page.dart';
import '../voice/voice_service.dart';

/// 记录详情页（查看完整文字内容、原图、朗读、修改报告日期）
class RecordDetailPage extends ConsumerStatefulWidget {
  final HealthRecord record;

  const RecordDetailPage({super.key, required this.record});

  @override
  ConsumerState<RecordDetailPage> createState() => _RecordDetailPageState();
}

class _RecordDetailPageState extends ConsumerState<RecordDetailPage> {
  late HealthRecord _record;
  bool _isSpeaking = false;
  bool _isUpdatingDate = false;

  @override
  void initState() {
    super.initState();
    _record = widget.record;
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
      ref.invalidate(recentRecordsProvider);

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
          Row(
            children: [
              Chip(
                label: Text(r.typeLabel, style: const TextStyle(fontSize: 14)),
                backgroundColor: const Color(0xFFE0F2F1),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  timeStr,
                  style: const TextStyle(fontSize: 15, color: Colors.grey),
                ),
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
                      _FullScreenPhotoPage(filePath: r.rawFilePath!),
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
                '点击图片可放大查看',
                style: TextStyle(fontSize: 13, color: Colors.grey),
              ),
            ),
            const SizedBox(height: 16),
          ],
          Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: SelectableText(
                r.content,
                style: const TextStyle(fontSize: 18, height: 1.6),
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
  const _FullScreenPhotoPage({required this.filePath});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: const Text('原图查看'),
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
