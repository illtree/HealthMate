import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_tts/flutter_tts.dart';

/// 全局 TTS 语音朗读服务 Provider
final voiceServiceProvider = Provider<VoiceService>((ref) {
  final service = VoiceService();
  ref.onDispose(() => service.dispose());
  return service;
});

/// 语音朗读服务（TTS）
///
/// 说明：录音输入已统一交由系统/第三方输入法语音完成，
/// 本服务专注于把健康记录与紧急医疗卡大声朗读给老年用户听。
class VoiceService {
  final FlutterTts _tts = FlutterTts();
  bool _ttsInitialized = false;
  bool _isSpeaking = false;
  VoidCallback? _onComplete;

  bool get isSpeaking => _isSpeaking;

  Future<void> _initTts() async {
    if (_ttsInitialized) return;
    await _tts.setLanguage('zh-CN');
    await _tts.setSpeechRate(0.5);
    await _tts.setVolume(1.0);
    await _tts.setPitch(1.0);
    _tts.setCompletionHandler(() {
      _isSpeaking = false;
      _onComplete?.call();
    });
    _tts.setCancelHandler(() {
      _isSpeaking = false;
      _onComplete?.call();
    });
    _tts.setErrorHandler((_) {
      _isSpeaking = false;
      _onComplete?.call();
    });
    _ttsInitialized = true;
  }

  /// 朗读文字（记录详情 / 紧急医疗卡）
  Future<void> speak(
    String text, {
    double? speechRate,
    VoidCallback? onComplete,
  }) async {
    await _initTts();
    if (_isSpeaking) await stopSpeaking();
    if (speechRate != null) {
      await _tts.setSpeechRate(speechRate.clamp(0.1, 1.0));
    }
    _onComplete = onComplete;
    _isSpeaking = true;
    final res = await _tts.speak(text);
    if (res != 1) {
      _isSpeaking = false;
      _onComplete?.call();
      throw Exception('系统语音引擎未就绪，请检查手机「文字转语音(TTS)」设置');
    }
  }

  /// 停止朗读
  Future<void> stopSpeaking() async {
    _isSpeaking = false;
    await _tts.stop();
  }

  /// 调整语速（0.1 极慢 ~ 1.0 极快，默认 0.5）
  Future<void> setSpeechRate(double rate) async {
    await _initTts();
    await _tts.setSpeechRate(rate.clamp(0.1, 1.0));
  }

  void dispose() {
    _tts.stop();
  }
}
