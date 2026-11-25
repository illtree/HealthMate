import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/database/providers.dart';
import '../../core/models/health_record.dart';
import 'voice_service.dart';

/// 语音服务全局 Provider（单例，App 生命周期内存活）
final voiceServiceProvider = Provider<VoiceService>((ref) {
  final service = VoiceService();
  // 预热 STT 引擎（后台执行，不阻塞）
  service.warmUpStt();
  ref.onDispose(service.dispose);
  return service;
});

/// 语音录入页
/// 用户按住大按钮说话，松开后确认文字，存入时间轴
class VoicePage extends ConsumerStatefulWidget {
  const VoicePage({super.key});

  @override
  ConsumerState<VoicePage> createState() => _VoicePageState();
}

class _VoicePageState extends ConsumerState<VoicePage>
    with SingleTickerProviderStateMixin {
  String _transcript = '';
  bool _isListening = false;
  bool _isSaving = false;
  RecordType _selectedType = RecordType.symptom;
  late AnimationController _pulseController;
  late Animation<double> _pulseAnim;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 800),
    )..repeat(reverse: true);
    _pulseAnim = Tween(begin: 1.0, end: 1.15).animate(
      CurvedAnimation(parent: _pulseController, curve: Curves.easeInOut),
    );
    _pulseController.stop();
  }

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }

  Future<void> _startRecording() async {
    final voice = ref.read(voiceServiceProvider);
    final result = await voice.startListening();

    switch (result) {
      case VoiceStartResult.started:
        setState(() {
          _isListening = true;
          _transcript = '';
        });
        _pulseController.repeat(reverse: true);

        // 实时显示转录内容
        voice.transcriptStream.listen((text) {
          if (mounted) setState(() => _transcript = text);
        });

      case VoiceStartResult.notAvailable:
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('无法使用语音识别，请检查麦克风权限'),
              backgroundColor: Colors.orange,
            ),
          );
        }

      case VoiceStartResult.alreadyListening:
        break;
    }
  }

  Future<void> _stopRecording() async {
    final voice = ref.read(voiceServiceProvider);
    final finalText = await voice.stopListening();
    _pulseController.stop();
    setState(() {
      _isListening = false;
      if (finalText.isNotEmpty) _transcript = finalText;
    });
  }

  Future<void> _saveRecord() async {
    if (_transcript.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('没有录到内容，请重新录音')),
      );
      return;
    }

    setState(() => _isSaving = true);
    try {
      final profileId = ref.read(currentProfileIdProvider);
      if (profileId == null) return;

      final record = HealthRecord.create(
        profileId: profileId,
        source: RecordSource.voice,
        type: _selectedType,
        content: _transcript.trim(),
        // rawFilePath: TODO 保存音频文件路径
      );

      final dao = ref.read(recordDaoProvider);
      await dao.insert(record);

      // 乐观更新时间轴（立即显示，不等刷新）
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
        title: const Text('语音记录'),
        actions: [
          if (_transcript.isNotEmpty && !_isListening)
            TextButton(
              onPressed: _isSaving ? null : _saveRecord,
              child: _isSaving
                  ? const SizedBox(
                      width: 20, height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : const Text('保存', style: TextStyle(fontSize: 18)),
            ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          children: [
            // 类型选择
            _TypeSelector(
              selected: _selectedType,
              onChanged: (t) => setState(() => _selectedType = t),
            ),
            const SizedBox(height: 32),

            // 转录结果显示区
            Expanded(
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: Colors.grey[50],
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: _isListening
                        ? const Color(0xFF1A7A6E)
                        : Colors.grey[300]!,
                    width: _isListening ? 2 : 1,
                  ),
                ),
                child: _transcript.isEmpty
                    ? Center(
                        child: Text(
                          _isListening ? '正在聆听...' : '按住下方按钮开始说话',
                          style: TextStyle(
                            fontSize: 20,
                            color: Colors.grey[500],
                          ),
                          textAlign: TextAlign.center,
                        ),
                      )
                    : SingleChildScrollView(
                        child: Text(
                          _transcript,
                          style: const TextStyle(fontSize: 22, height: 1.6),
                        ),
                      ),
              ),
            ),
            const SizedBox(height: 32),

            // 录音大按钮
            _MicButton(
              isListening: _isListening,
              pulseAnim: _pulseAnim,
              onTapDown: (_) => _startRecording(),
              onTapUp: (_) => _stopRecording(),
              onTapCancel: _stopRecording,
            ),
            const SizedBox(height: 16),
            Text(
              _isListening ? '松开停止录音' : '按住说话',
              style: const TextStyle(fontSize: 18, color: Colors.grey),
            ),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }
}

/// 录音类型选择器
class _TypeSelector extends StatelessWidget {
  final RecordType selected;
  final ValueChanged<RecordType> onChanged;

  const _TypeSelector({required this.selected, required this.onChanged});

  static const _options = [
    (RecordType.symptom, '体感日记'),
    (RecordType.medication, '用药记录'),
    (RecordType.other, '其他'),
  ];

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: _options.map((opt) {
        final (type, label) = opt;
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: ChoiceChip(
            label: Text(label, style: const TextStyle(fontSize: 16)),
            selected: selected == type,
            onSelected: (_) => onChanged(type),
            selectedColor: const Color(0xFF1A7A6E),
            labelStyle: TextStyle(
              color: selected == type ? Colors.white : null,
            ),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          ),
        );
      }).toList(),
    );
  }
}

/// 录音大按钮（带脉冲动画）
class _MicButton extends StatelessWidget {
  final bool isListening;
  final Animation<double> pulseAnim;
  final GestureTapDownCallback onTapDown;
  final GestureTapUpCallback onTapUp;
  final VoidCallback onTapCancel;

  const _MicButton({
    required this.isListening,
    required this.pulseAnim,
    required this.onTapDown,
    required this.onTapUp,
    required this.onTapCancel,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTapDown: onTapDown,
      onTapUp: onTapUp,
      onTapCancel: onTapCancel,
      child: AnimatedBuilder(
        animation: pulseAnim,
        builder: (_, child) => Transform.scale(
          scale: isListening ? pulseAnim.value : 1.0,
          child: child,
        ),
        child: Container(
          width: 120,
          height: 120,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: isListening ? Colors.red : const Color(0xFF1A7A6E),
            boxShadow: [
              BoxShadow(
                color: (isListening ? Colors.red : const Color(0xFF1A7A6E))
                    .withValues(alpha: 0.4),
                blurRadius: 20,
                spreadRadius: isListening ? 8 : 4,
              ),
            ],
          ),
          child: Icon(
            isListening ? Icons.mic : Icons.mic_none,
            size: 56,
            color: Colors.white,
          ),
        ),
      ),
    );
  }
}
