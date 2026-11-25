import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:speech_to_text/speech_to_text.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:path/path.dart' as p;

/// 语音服务：统一管理 STT（语音转文字）和 TTS（文字转语音）
///
/// 性能设计：
/// - STT 引擎在 App 启动后预热（提前初始化），
///   用户按下录音按钮时 < 50ms 即可开始录音。
/// - TTS 引擎懒初始化（首次朗读时初始化一次）。
class VoiceService {
  // ── STT ──
  final SpeechToText _stt = SpeechToText();
  bool _sttInitialized = false;
  bool _isListening = false;

  // ── TTS ──
  final FlutterTts _tts = FlutterTts();
  bool _ttsInitialized = false;

  // ── 状态回调 ──
  final _transcriptController = StreamController<String>.broadcast();
  final _listeningController  = StreamController<bool>.broadcast();
  final _ttsController        = StreamController<TtsState>.broadcast();

  /// 实时转录文字流（供 UI 实时显示）
  Stream<String> get transcriptStream => _transcriptController.stream;

  /// 录音状态流（true = 正在录音）
  Stream<bool> get listeningStream => _listeningController.stream;

  /// TTS 状态流
  Stream<TtsState> get ttsStateStream => _ttsController.stream;

  bool get isListening => _isListening;

  // ─────────────────── STT 初始化（提前预热）───────────────────

  /// App 启动时调用，预热 STT 引擎
  /// 这样用户按下录音按钮时可以立即开始，< 50ms 响应
  Future<bool> warmUpStt() async {
    if (_sttInitialized) return true;
    try {
      _sttInitialized = await _stt.initialize(
        onError: (error) {
          debugPrint('STT 错误: $error');
          _isListening = false;
          _listeningController.add(false);
        },
        onStatus: (status) {
          debugPrint('STT 状态: $status');
          if (status == 'done' || status == 'notListening') {
            _isListening = false;
            _listeningController.add(false);
          }
        },
      );
      return _sttInitialized;
    } catch (e) {
      debugPrint('STT 初始化失败: $e');
      return false;
    }
  }

  // ─────────────────── 录音控制 ───────────────────

  /// 开始录音（< 50ms 响应，因为引擎已预热）
  Future<VoiceStartResult> startListening() async {
    if (_isListening) return VoiceStartResult.alreadyListening;

    if (!_sttInitialized) {
      final ok = await warmUpStt();
      if (!ok) return VoiceStartResult.notAvailable;
    }

    if (!_stt.isAvailable) return VoiceStartResult.notAvailable;

    _isListening = true;
    _listeningController.add(true);

    await _stt.listen(
      onResult: (result) {
        _transcriptController.add(result.recognizedWords);
      },
      localeId: 'zh_CN',
      listenOptions: SpeechListenOptions(
        cancelOnError: false,
        partialResults: true,
        listenMode: ListenMode.dictation,
      ),
    );

    return VoiceStartResult.started;
  }

  /// 停止录音，返回最终识别结果
  Future<String> stopListening() async {
    if (!_isListening) return '';

    final completer = Completer<String>();

    // 最后一次结果
    late StreamSubscription sub;
    sub = transcriptStream.listen((text) {
      if (!completer.isCompleted) {
        completer.complete(text);
        sub.cancel();
      }
    });

    await _stt.stop();
    _isListening = false;
    _listeningController.add(false);

    // 等待最终结果，最多 1 秒
    return completer.future.timeout(
      const Duration(seconds: 1),
      onTimeout: () => _stt.lastRecognizedWords,
    );
  }

  /// 取消录音（不保存结果）
  Future<void> cancelListening() async {
    await _stt.cancel();
    _isListening = false;
    _listeningController.add(false);
  }

  // ─────────────────── TTS ───────────────────

  Future<void> _ensureTtsInitialized() async {
    if (_ttsInitialized) return;
    await _tts.setLanguage('zh-CN');
    await _tts.setSpeechRate(0.5);   // 语速：比默认慢（老年人友好）
    await _tts.setVolume(1.0);
    await _tts.setPitch(1.0);

    _tts.setStartHandler(() => _ttsController.add(TtsState.playing));
    _tts.setCompletionHandler(() => _ttsController.add(TtsState.stopped));
    _tts.setErrorHandler((msg) => _ttsController.add(TtsState.stopped));

    _ttsInitialized = true;
  }

  /// 朗读文字
  Future<void> speak(String text) async {
    if (text.isEmpty) return;
    await _ensureTtsInitialized();
    await _tts.stop(); // 停止上一段朗读
    await _tts.speak(text);
  }

  /// 停止朗读
  Future<void> stopSpeaking() async {
    await _tts.stop();
  }

  /// 调整语速（0.1 ~ 1.0，默认 0.5）
  Future<void> setSpeechRate(double rate) async {
    await _ensureTtsInitialized();
    await _tts.setSpeechRate(rate.clamp(0.1, 1.0));
  }

  // ─────────────────── 音频文件保存 ───────────────────

  /// 生成音频文件保存路径
  /// 注意：speech_to_text 本身不保存音频，
  /// 实际录音文件需通过 record 包录制。
  /// 此方法生成标准路径，供录音包使用。
  static Future<String> generateAudioPath() async {
    final dir = await getApplicationDocumentsDirectory();
    final audioDir = p.join(dir.path, 'audio');
    // 目录由调用方创建
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    return p.join(audioDir, 'voice_$timestamp.m4a');
  }

  void dispose() {
    _transcriptController.close();
    _listeningController.close();
    _ttsController.close();
    _tts.stop();
  }
}

enum VoiceStartResult { started, alreadyListening, notAvailable }

enum TtsState { playing, stopped }
