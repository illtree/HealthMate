import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/models/health_record.dart';
import '../../core/services/medical_text_extractor.dart';
import '../settings/settings_page.dart';
import '../voice/voice_service.dart';

/// 记录详情页（查看完整文字内容、原图、朗读）
class RecordDetailPage extends ConsumerStatefulWidget {
  final HealthRecord record;

  const RecordDetailPage({super.key, required this.record});

  @override
  ConsumerState<RecordDetailPage> createState() => _RecordDetailPageState();
}

class _RecordDetailPageState extends ConsumerState<RecordDetailPage> {
  bool _isSpeaking = false;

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
        widget.record.content,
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

  @override
  Widget build(BuildContext context) {
    final r = widget.record;
    final title = MedicalTextExtractor.buildTimelineTitle(r);
    final hasImage =
        r.rawFilePath != null && File(r.rawFilePath!).existsSync();
    final dt = r.eventTime;
    final timeStr =
        '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')} '
        '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';

    return Scaffold(
      appBar: AppBar(
        title: Text(title, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            icon: Icon(
              _isSpeaking ? Icons.stop_circle_outlined : Icons.volume_up_outlined,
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
              Text(
                timeStr,
                style: const TextStyle(fontSize: 15, color: Colors.grey),
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (hasImage) ...[
            GestureDetector(
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => _FullScreenPhotoPage(filePath: r.rawFilePath!),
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
