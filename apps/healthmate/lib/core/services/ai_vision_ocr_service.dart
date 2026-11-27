import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:image/image.dart' as img;

/// 多模态 AI 服务商预设
class AiProviderPreset {
  final String id;
  final String label;
  final String baseUrl;
  final String defaultModel;
  final String hint;

  const AiProviderPreset({
    required this.id,
    required this.label,
    required this.baseUrl,
    required this.defaultModel,
    required this.hint,
  });
}

/// 当前保存的 AI 接口配置
class AiVisionConfig {
  final String apiKey;
  final String baseUrl;
  final String model;

  const AiVisionConfig({
    required this.apiKey,
    required this.baseUrl,
    required this.model,
  });

  bool get hasApiKey => apiKey.trim().isNotEmpty;
}

class AiVisionException implements Exception {
  final String message;
  const AiVisionException(this.message);

  @override
  String toString() => message;
}

/// 基于用户自带 API Key 的医疗报告图像精准识别服务（仅用户主动点击时触发）
class AiVisionOcrService {
  static const _storage = FlutterSecureStorage();
  static const apiKeyStorageKey = 'openai_api_key';
  static const baseUrlStorageKey = 'ai_base_url';
  static const modelStorageKey = 'ai_model';

  static const presets = <AiProviderPreset>[
    AiProviderPreset(
      id: 'zhipu',
      label: '智谱 GLM（免费推荐）',
      baseUrl: 'https://open.bigmodel.cn/api/paas/v4',
      defaultModel: 'glm-4v-flash',
      hint: '国内直连，glm-4v-flash 目前免费可用',
    ),
    AiProviderPreset(
      id: 'qwen',
      label: '阿里云通义千问 VL',
      baseUrl: 'https://dashscope.aliyuncs.com/compatible-mode/v1',
      defaultModel: 'qwen-vl-plus',
      hint: '国内直连，医学中文印刷体识别准确率极高',
    ),
    AiProviderPreset(
      id: 'openai',
      label: 'OpenAI',
      baseUrl: 'https://api.openai.com/v1',
      defaultModel: 'gpt-4o-mini',
      hint: '需海外网络环境',
    ),
    AiProviderPreset(
      id: 'custom',
      label: '自定义（OpenAI 兼容）',
      baseUrl: '',
      defaultModel: '',
      hint: '支持硅基流动、OneAPI、本地 Ollama 等兼容接口',
    ),
  ];

  /// 读取加密存储的 API 配置
  static Future<AiVisionConfig> loadConfig() async {
    final key = (await _storage.read(key: apiKeyStorageKey))?.trim() ?? '';
    final savedUrl =
        (await _storage.read(key: baseUrlStorageKey))?.trim() ?? '';
    final savedModel =
        (await _storage.read(key: modelStorageKey))?.trim() ?? '';

    return AiVisionConfig(
      apiKey: key,
      baseUrl: savedUrl.isNotEmpty ? savedUrl : presets.first.baseUrl,
      model: savedModel.isNotEmpty ? savedModel : presets.first.defaultModel,
    );
  }

  /// 保存或清除加密配置
  static Future<void> saveConfig({
    required String apiKey,
    required String baseUrl,
    required String model,
  }) async {
    final cleanKey = apiKey.trim();
    if (cleanKey.isEmpty) {
      await _storage.delete(key: apiKeyStorageKey);
    } else {
      await _storage.write(key: apiKeyStorageKey, value: cleanKey);
    }

    final cleanUrl = baseUrl.trim();
    if (cleanUrl.isEmpty) {
      await _storage.delete(key: baseUrlStorageKey);
    } else {
      await _storage.write(key: baseUrlStorageKey, value: cleanUrl);
    }

    final cleanModel = model.trim();
    if (cleanModel.isEmpty) {
      await _storage.delete(key: modelStorageKey);
    } else {
      await _storage.write(key: modelStorageKey, value: cleanModel);
    }
  }

  /// 调用多模态模型精准提取报告图片中的全部文字
  static Future<String> recognizeImage(String imagePath) async {
    final config = await loadConfig();
    if (!config.hasApiKey) {
      throw const AiVisionException('尚未配置 API Key，请先填写后再使用 AI 精准识图');
    }
    if (config.baseUrl.isEmpty || config.model.isEmpty) {
      throw const AiVisionException('AI 接口地址或模型名称为空，请检查配置');
    }

    final base64Jpeg = await Isolate.run(() => _encodeImageForAi(imagePath));
    final normalizedBase = config.baseUrl.endsWith('/')
        ? config.baseUrl.substring(0, config.baseUrl.length - 1)
        : config.baseUrl;
    final endpoint = normalizedBase.endsWith('/chat/completions')
        ? normalizedBase
        : '$normalizedBase/chat/completions';

    final uri = Uri.tryParse(endpoint);
    if (uri == null || !uri.hasScheme) {
      throw const AiVisionException('AI 接口地址格式无效，请检查是否以 https:// 开头');
    }

    final payload = jsonEncode({
      'model': config.model,
      'temperature': 0.1,
      'messages': [
        {
          'role': 'user',
          'content': [
            {
              'type': 'text',
              'text':
                  '你是严谨的医疗报告文字整理助手。请从图片中精准提取核心医疗内容并过滤无关表头表尾：'
                  '【必须保留】1) 报告/检查名称、科室、临床诊断、检查部位/检验目的；'
                  '2) 全部检查描述、诊断意见、化验项目名称、结果数值、单位、异常箭头(↑/↓)及参考区间；'
                  '3) 报告日期或检查时间（放在末尾，格式如“报告时间：2026-10-26 10:19”）。'
                  '【过滤删除（不要输出）】医院中英文名称、患者姓名/性别/年龄、病人号/门诊号/住院号/条码号/样本号/床号、'
                  '申请医生/检验者/审核者签名、设备型号、互认标志、扫码提示、“标本保留三天”等页脚声明。'
                  '要求：只输出整理后的医疗正文，保持清晰换行；看不清的数字或字如实标 [?]，严禁编造或添加医疗建议。',
            },
            {
              'type': 'image_url',
              'image_url': {
                'url': 'data:image/jpeg;base64,$base64Jpeg',
              },
            },
          ],
        },
      ],
    });

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
    try {
      final request = await client.postUrl(uri);
      request.headers.set(HttpHeaders.contentTypeHeader, 'application/json; charset=utf-8');
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer ${config.apiKey}');
      request.add(utf8.encode(payload));

      final response = await request.close().timeout(const Duration(seconds: 45));
      final body = await response.transform(utf8.decoder).join();

      if (response.statusCode < 200 || response.statusCode >= 300) {
        if (response.statusCode == 401 || response.statusCode == 403) {
          throw const AiVisionException('API Key 无效或无权限，请检查密钥是否正确');
        }
        if (response.statusCode == 429) {
          throw const AiVisionException('请求过于频繁或额度不足（429），请稍后再试');
        }
        throw AiVisionException('AI 服务返回错误（${response.statusCode}）：${_extractErrorMsg(body)}');
      }

      final decoded = jsonDecode(body);
      final text = _extractMessageText(decoded).trim();
      if (text.isEmpty) {
        throw const AiVisionException('AI 未返回识别内容，请重试或改用离线识别');
      }
      return text;
    } on AiVisionException {
      rethrow;
    } on SocketException {
      throw const AiVisionException('网络连接失败，请检查手机网络或代理设置');
    } catch (e) {
      throw AiVisionException('AI 识图失败：$e');
    } finally {
      client.close(force: true);
    }
  }

  static String _encodeImageForAi(String imagePath) {
    final bytes = File(imagePath).readAsBytesSync();
    final decoded = img.decodeImage(bytes);
    if (decoded == null) {
      return base64Encode(bytes);
    }
    var oriented = img.bakeOrientation(decoded);
    final maxSide = math.max(oriented.width, oriented.height);
    if (maxSide > 1600) {
      if (oriented.width >= oriented.height) {
        oriented = img.copyResize(oriented, width: 1600);
      } else {
        oriented = img.copyResize(oriented, height: 1600);
      }
    }
    final jpg = img.encodeJpg(oriented, quality: 88);
    return base64Encode(jpg);
  }

  static String _extractMessageText(dynamic json) {
    if (json is! Map) return '';
    final choices = json['choices'];
    if (choices is! List || choices.isEmpty) return '';
    final first = choices.first;
    if (first is! Map) return '';
    final message = first['message'];
    if (message is! Map) return '';
    final content = message['content'];
    if (content is String) return content;
    if (content is List) {
      return content
          .whereType<Map>()
          .map((part) => part['text']?.toString() ?? '')
          .where((s) => s.isNotEmpty)
          .join('\n');
    }
    return '';
  }

  static String _extractErrorMsg(String body) {
    try {
      final parsed = jsonDecode(body);
      if (parsed is Map && parsed['error'] is Map) {
        final msg = parsed['error']['message']?.toString();
        if (msg != null && msg.isNotEmpty) return msg;
      }
    } catch (_) {}
    return body.length > 120 ? '${body.substring(0, 120)}…' : body;
  }
}
