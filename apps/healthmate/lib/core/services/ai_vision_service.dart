import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import '../models/health_record.dart';

enum AiProviderPreset {
  openai,
  gemini,
  claude,
  qwen,
  deepseek,
  custom,
}

extension AiProviderPresetX on AiProviderPreset {
  String displayName(bool isEnglish) {
    switch (this) {
      case AiProviderPreset.openai:
        return 'OpenAI';
      case AiProviderPreset.gemini:
        return 'Gemini';
      case AiProviderPreset.claude:
        return 'Claude';
      case AiProviderPreset.qwen:
        return isEnglish ? 'Qwen (Alibaba)' : '通义千问';
      case AiProviderPreset.deepseek:
        return 'DeepSeek';
      case AiProviderPreset.custom:
        return isEnglish ? 'Custom (OpenAI-compat)' : '自定义接口';
    }
  }

  String get defaultBaseUrl {
    switch (this) {
      case AiProviderPreset.openai:
        return 'https://api.openai.com/v1';
      case AiProviderPreset.gemini:
        return 'https://generativelanguage.googleapis.com/v1beta';
      case AiProviderPreset.claude:
        return 'https://api.anthropic.com/v1';
      case AiProviderPreset.qwen:
        return 'https://dashscope.aliyuncs.com/compatible-mode/v1';
      case AiProviderPreset.deepseek:
        return 'https://api.deepseek.com/v1';
      case AiProviderPreset.custom:
        return 'https://api.openai.com/v1';
    }
  }

  String get defaultModel {
    switch (this) {
      case AiProviderPreset.openai:
        return 'gpt-4o-mini';
      case AiProviderPreset.gemini:
        return 'gemini-2.5-flash';
      case AiProviderPreset.claude:
        return 'claude-sonnet-4-20250514';
      case AiProviderPreset.qwen:
        return 'qwen-vl-plus';
      case AiProviderPreset.deepseek:
        return 'deepseek-flash';
      case AiProviderPreset.custom:
        return 'gpt-4o-mini';
    }
  }
}

class AiConfig {
  static const String tokenPrefix = 'HMAI1:';

  final AiProviderPreset preset;
  final String baseUrl;
  final String model;
  final String apiKey;

  const AiConfig({
    required this.preset,
    required this.baseUrl,
    required this.model,
    required this.apiKey,
  });

  factory AiConfig.empty() => const AiConfig(
        preset: AiProviderPreset.openai,
        baseUrl: 'https://api.openai.com/v1',
        model: 'gpt-4o-mini',
        apiKey: '',
      );

  bool get isConfigured =>
      apiKey.trim().isNotEmpty &&
      baseUrl.trim().isNotEmpty &&
      model.trim().isNotEmpty;

  String toJsonString() => jsonEncode({
        'preset': preset.name,
        'baseUrl': baseUrl.trim(),
        'model': model.trim(),
        'apiKey': apiKey.trim(),
      });

  factory AiConfig.fromJsonString(String raw) {
    final map = jsonDecode(raw) as Map<String, dynamic>;
    final presetName = map['preset']?.toString() ?? 'openai';
    final preset = AiProviderPreset.values.firstWhere(
      (e) => e.name == presetName,
      orElse: () => AiProviderPreset.custom,
    );
    return AiConfig(
      preset: preset,
      baseUrl: map['baseUrl']?.toString().trim() ?? preset.defaultBaseUrl,
      model: map['model']?.toString().trim() ?? preset.defaultModel,
      apiKey: map['apiKey']?.toString().trim() ?? '',
    );
  }

  String encodeShareToken() {
    final bytes = utf8.encode(toJsonString());
    return '$tokenPrefix${base64UrlEncode(bytes)}';
  }

  factory AiConfig.decodeShareToken(String raw) {
    final trimmed = raw.trim();
    if (!trimmed.startsWith(tokenPrefix)) {
      throw const FormatException('Invalid HMAI1 token');
    }
    final payload = trimmed.substring(tokenPrefix.length).trim();
    final jsonStr = utf8.decode(base64Url.decode(payload));
    final cfg = AiConfig.fromJsonString(jsonStr);
    if (!cfg.isConfigured) {
      throw const FormatException('Incomplete AI config in token');
    }
    return cfg;
  }
}

typedef AiHttpTransport = Future<String> Function(
  Uri uri,
  Map<String, String> headers,
  String body,
);

class AiAnalyzedReport {
  final DateTime? eventDate;
  final RecordType type;
  final String title;
  final List<int> photoIndices;
  final String content;

  const AiAnalyzedReport({
    this.eventDate,
    required this.type,
    required this.title,
    required this.photoIndices,
    required this.content,
  });
}

class AiProfileSuggestions {
  final List<String> allergies;
  final List<String> conditions;
  final List<String> medications;

  const AiProfileSuggestions({
    this.allergies = const [],
    this.conditions = const [],
    this.medications = const [],
  });

  bool get isEmpty =>
      allergies.isEmpty && conditions.isEmpty && medications.isEmpty;

  bool get isNotEmpty => !isEmpty;
}

class AiBatchAnalysisResult {
  final List<AiAnalyzedReport> reports;
  final AiProfileSuggestions profileSuggestions;

  const AiBatchAnalysisResult({
    required this.reports,
    required this.profileSuggestions,
  });
}

class AiChatTurn {
  final bool isUser;
  final String text;

  const AiChatTurn({required this.isUser, required this.text});
}

class AiVisionService {
  final AiHttpTransport _transport;

  AiVisionService({AiHttpTransport? transport})
      : _transport = transport ?? _defaultHttpPost;

  static Future<String> _defaultHttpPost(
    Uri uri,
    Map<String, String> headers,
    String body,
  ) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
    try {
      final request = await client.postUrl(uri);
      headers.forEach((k, v) => request.headers.set(k, v));
      if (request.headers.contentType == null ||
          request.headers.contentType?.charset == null) {
        request.headers.contentType = ContentType('application', 'json', charset: 'utf-8');
      }
      final bodyBytes = utf8.encode(body);
      request.contentLength = bodyBytes.length;
      request.add(bodyBytes);
      final response =
          await request.close().timeout(const Duration(seconds: 120));
      final respBody = await response
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 120));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException(
          'HTTP ${response.statusCode}: ${respBody.length > 260 ? respBody.substring(0, 260) : respBody}',
          uri: uri,
        );
      }
      return respBody;
    } finally {
      client.close(force: true);
    }
  }

  static RecordType parseRecordType(String? raw) {
    final v = (raw ?? '').trim().toLowerCase();
    switch (v) {
      case 'report':
      case 'lab':
      case 'imaging':
        return RecordType.report;
      case 'prescription':
      case 'rx':
        return RecordType.prescription;
      case 'medicalnote':
      case 'medical_note':
      case 'note':
      case 'clinic':
        return RecordType.medicalNote;
      case 'symptom':
        return RecordType.symptom;
      case 'medication':
        return RecordType.medication;
      case 'aireply':
      case 'ai_reply':
        return RecordType.aiReply;
      default:
        return RecordType.other;
    }
  }

  static List<String> _readStringList(dynamic raw) {
    if (raw is! List) return const [];
    return raw
        .map((e) => e?.toString().trim() ?? '')
        .where((e) => e.isNotEmpty)
        .toList(growable: false);
  }

  static String _stripReasoningAndFences(String raw) {
    var s = raw
        .replaceAll(RegExp(r'<think>[\s\S]*?</think>', caseSensitive: false), '')
        .trim();
    if (s.startsWith('```')) {
      final firstNewline = s.indexOf('\n');
      if (firstNewline >= 0) {
        s = s.substring(firstNewline + 1);
      }
      if (s.endsWith('```')) {
        s = s.substring(0, s.length - 3);
      }
    }
    return s.trim();
  }

  static String _extractJsonSlice(String rawText) {
    final withoutThink = rawText
        .replaceAll(RegExp(r'<think>[\s\S]*?</think>', caseSensitive: false), '')
        .trim();

    final fenceMatches = RegExp(
      r'```(?:json)?\s*([\s\S]*?)```',
      caseSensitive: false,
    ).allMatches(withoutThink);
    for (final m in fenceMatches) {
      final candidate = (m.group(1) ?? '').trim();
      if (candidate.startsWith('{') && candidate.contains('"reports"')) {
        return candidate;
      }
    }

    final cleaned = _stripReasoningAndFences(withoutThink);
    String? firstValidObj;
    var i = 0;
    while (i < cleaned.length) {
      if (cleaned[i] != '{') {
        i++;
        continue;
      }
      var depth = 0;
      var inString = false;
      var escaped = false;
      var endIdx = -1;
      for (var j = i; j < cleaned.length; j++) {
        final ch = cleaned[j];
        if (inString) {
          if (escaped) {
            escaped = false;
          } else if (ch == '\\') {
            escaped = true;
          } else if (ch == '"') {
            inString = false;
          }
          continue;
        }
        if (ch == '"') {
          inString = true;
        } else if (ch == '{') {
          depth++;
        } else if (ch == '}') {
          depth--;
          if (depth == 0) {
            endIdx = j;
            break;
          }
        }
      }
      if (endIdx > i) {
        final slice = cleaned.substring(i, endIdx + 1);
        try {
          final parsed = jsonDecode(slice);
          if (parsed is Map<String, dynamic>) {
            if (parsed.containsKey('reports')) {
              return slice;
            }
            firstValidObj ??= slice;
          }
        } catch (_) {}
        i = endIdx + 1;
      } else {
        break;
      }
    }
    if (firstValidObj != null) return firstValidObj;

    final startObj = cleaned.indexOf('{');
    final endObj = cleaned.lastIndexOf('}');
    return (startObj >= 0 && endObj > startObj)
        ? cleaned.substring(startObj, endObj + 1)
        : cleaned;
  }

  /// 解析 AI 批量图片识别 JSON；严格校验 photo_indices 并为漏标照片安全兜底建条，绝不丢图
  static AiBatchAnalysisResult parseBatchAnalysisJson(
    String rawText, {
    required int photoCount,
  }) {
    final jsonSlice = _extractJsonSlice(rawText);

    final dynamic decoded = jsonDecode(jsonSlice);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('AI JSON root must be an object');
    }

    final rawReports = decoded['reports'];
    final allRawIndices = <int>[];
    if (rawReports is List) {
      for (final item in rawReports) {
        if (item is! Map) continue;
        final rawIdx = item['photo_indices'];
        if (rawIdx is List) {
          for (final entry in rawIdx) {
            final idx = entry is int ? entry : int.tryParse(entry.toString());
            if (idx != null) allRawIndices.add(idx);
          }
        }
      }
    }
    final isOneBased = photoCount > 0 &&
        allRawIndices.isNotEmpty &&
        !allRawIndices.contains(0) &&
        allRawIndices.every((idx) => idx >= 1 && idx <= photoCount) &&
        allRawIndices.contains(photoCount);

    final reports = <AiAnalyzedReport>[];
    final coveredIndices = <int>{};

    if (rawReports is List) {
      for (final item in rawReports) {
        if (item is! Map) continue;
        final dateStr = item['date']?.toString().trim() ?? '';
        final eventDate = dateStr.isNotEmpty ? DateTime.tryParse(dateStr) : null;
        final type = parseRecordType(item['type']?.toString());
        final title = (item['title']?.toString() ?? '').trim();
        final content = (item['content']?.toString() ?? '').trim();

        final rawIdx = item['photo_indices'];
        final validIdx = <int>[];
        if (rawIdx is List) {
          for (final entry in rawIdx) {
            var idx = entry is int ? entry : int.tryParse(entry.toString());
            if (idx != null && isOneBased) idx = idx - 1;
            if (idx != null &&
                (photoCount <= 0 || (idx >= 0 && idx < photoCount)) &&
                !validIdx.contains(idx)) {
              validIdx.add(idx);
              coveredIndices.add(idx);
            }
          }
        }

        if (title.isEmpty && content.isEmpty && validIdx.isEmpty) continue;
        reports.add(AiAnalyzedReport(
          eventDate: eventDate,
          type: type,
          title: title.isNotEmpty ? title : 'Medical Record',
          photoIndices: validIdx,
          content: content,
        ));
      }
    }

    // 兜底：任何未被 AI 在 photo_indices 中提及的照片，单独保留建条，确保永不丢失原图
    if (photoCount > 0) {
      final uncovered = <int>[];
      for (var i = 0; i < photoCount; i++) {
        if (!coveredIndices.contains(i)) {
          uncovered.add(i);
        }
      }
      if (uncovered.isNotEmpty) {
        reports.add(AiAnalyzedReport(
          eventDate: null,
          type: RecordType.other,
          title: 'Additional Photo',
          photoIndices: uncovered,
          content: 'Photo saved (unmatched by AI index).',
        ));
      }
    }

    final rawSug = decoded['profile_suggestions'];
    final suggestions = rawSug is Map
        ? AiProfileSuggestions(
            allergies: _readStringList(rawSug['allergies']),
            conditions: _readStringList(rawSug['conditions']),
            medications: _readStringList(rawSug['medications']),
          )
        : const AiProfileSuggestions();

    return AiBatchAnalysisResult(
      reports: reports,
      profileSuggestions: suggestions,
    );
  }

  Future<AiBatchAnalysisResult> analyzeMedicalPhotos({
    required AiConfig config,
    required List<Uint8List> jpegPhotos,
    String? patientName,
    bool isEnglish = false,
    DateTime? referenceDate,
  }) async {
    final now = referenceDate ?? DateTime.now();
    final todayStr =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    final cleanName = patientName?.trim() ?? '';
    final indexRuleEn = jpegPhotos.length > 1
        ? 'Each attached photo is labeled with an index tag (Photo index 0..${jpegPhotos.length - 1} / corner badge P0..P${jpegPhotos.length - 1}). "photo_indices" MUST strictly match those exact 0-based P numbers from the photos (never start at 1). '
        : '';
    final indexRuleZh = jpegPhotos.length > 1
        ? '每张照片前都附带编号（Photo index 0..${jpegPhotos.length - 1}）且左上角印有 P0..P${jpegPhotos.length - 1} 角标，photo_indices 中的数字必须严格填写对应照片上的 0 起始 P 编号（切勿从 1 开始或错位）。'
        : '';
    final systemInstruction = isEnglish
        ? 'You are a medical records organizer. Today is $todayStr. Analyze all attached photos (0-indexed from 0 to ${jpegPhotos.length - 1}). $indexRuleEn'
            'Split distinct medical documents into separate items in "reports" and order multi-page photos of the same document in "photo_indices". '
            'Extract YYYY-MM-DD date, type ("report" | "medicalNote" | "prescription" | "other"), concise title, and privacy-scrubbed clinical content (remove patient name${cleanName.isNotEmpty ? " ($cleanName)" : ""}, phone, address, ID numbers, and hospital ads/headers). '
            'Strict accuracy rule: If text on curved bottles, folded paper, or upside-down/blurry labels cannot be read with certainty, NEVER guess or invent drug names, dosages, or values—write "[unclear]" for uncertain portions. '
            'Date rule: Use the printed date for formal hospital reports/prescriptions; however, for photos of home device screens (BP monitor, glucometer, thermometer, oximeter) or documents showing only MM-DD without a year, device clocks are often uncalibrated or outdated—ALWAYS use today ($todayStr) as "date". '
            'Also extract any explicitly confirmed allergies, chronic conditions/diagnoses (exclude negated/suspected/family history), and current prescribed medications into "profile_suggestions" (leave [] if none; put clean drug names only without parenthetical status tags like "(planned)"). '
            'Return STRICT JSON only: {"reports":[{"date":"YYYY-MM-DD","type":"report","title":"...","photo_indices":[0],"content":"..."}],"profile_suggestions":{"allergies":[],"conditions":[],"medications":[]}}.'
        : '你是专业的个人病历整理助手。今天是 $todayStr。请查看全部附带照片（按 0 到 ${jpegPhotos.length - 1} 编号）。$indexRuleZh'
            '1) 若照片属于不同日期或不同项目，请拆分成多条 reports；若同一份报告有正反面或多页，请在 photo_indices 中按第1页、第2页顺序合并排列。'
            '2) 准确提取日期 (YYYY-MM-DD)、类型 ("report"|"medicalNote"|"prescription"|"other")、简明标题，以及剔除患者姓名${cleanName.isNotEmpty ? "（$cleanName）" : ""}、电话、住址、卡号与医院广告页脚后的干净正文。'
            '严禁幻觉：若输液瓶弧面、反光、倒置或模糊导致药名/剂量无法看清，严禁猜测或臆造未见药名，务必原样标注“[模糊/待核实]”。'
            '日期注意：若是医院纸质报告/处方且明确印有完整年月日，以纸面日期为准；若是家用仪器屏幕照片（血压计、血糖仪、体温计、血氧仪等）或只显示“月-日”缺少清晰年份的记录，仪器内部年份常未校准，请一律按今天（$todayStr）填写 date！'
            '3) 若病历或处方中明确出现过敏史、确诊慢性病/诊断（排除否认/待排/家族史）及当前医嘱用药，请务必提取填入 profile_suggestions（allergies、conditions、medications），没有则留空 []；medications 仅填写干净药名，勿带“（拟调整）”“（拟加用）”或前缀动词“予”。'
            '4) 仅输出纯 JSON，格式如下：{"reports":[{"date":"YYYY-MM-DD","type":"report","title":"...","photo_indices":[0],"content":"..."}],"profile_suggestions":{"allergies":[],"conditions":[],"medications":[]}}。';

    final reply = await _invokeModel(
      config: config,
      systemPrompt: systemInstruction,
      turns: [
        AiChatTurn(
          isUser: true,
          text: isEnglish
              ? 'Please organize these ${jpegPhotos.length} medical photos into JSON.'
              : '请帮我把这 ${jpegPhotos.length} 张病历/报告照片整理为结构化 JSON。',
        ),
      ],
      attachedPhotos: jpegPhotos,
    );

    return parseBatchAnalysisJson(reply, photoCount: jpegPhotos.length);
  }

  Future<void> testConnection(
    AiConfig config, {
    bool isEnglish = false,
  }) async {
    final reply = await _invokeModel(
      config: config,
      systemPrompt: isEnglish ? 'Reply briefly with OK.' : '请简短回复 OK。',
      turns: [
        AiChatTurn(isUser: true, text: isEnglish ? 'ping' : '测试连接'),
      ],
    );
    if (reply.trim().isEmpty) {
      throw FormatException(isEnglish ? 'Empty AI response' : '接口返回为空');
    }
  }

  Future<String> chatWithContext({
    required AiConfig config,
    required String contextPrompt,
    required List<AiChatTurn> history,
    required String userMessage,
    List<Uint8List> attachedPhotos = const [],
    bool isEnglish = false,
  }) async {
    final systemPrompt = isEnglish
        ? 'You are a careful, compassionate medical reference assistant helping the user understand their anonymized personal health summary below. Never invent lab values; remind users to consult their physician for diagnosis.\n\n$contextPrompt'
        : '你是一位严谨、耐心的健康咨询参考助手。以下是用户已脱敏的个人健康档案与近期病历摘要，请结合上下文用通俗易懂的语言回答问题（不替代医生面诊）：\n\n$contextPrompt';

    final turns = [
      ...history,
      AiChatTurn(isUser: true, text: userMessage),
    ];

    return _invokeModel(
      config: config,
      systemPrompt: systemPrompt,
      turns: turns,
      attachedPhotos: attachedPhotos,
    );
  }

  Future<String> _invokeModel({
    required AiConfig config,
    required String systemPrompt,
    required List<AiChatTurn> turns,
    List<Uint8List> attachedPhotos = const [],
  }) async {
    final base = config.baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final model = config.model.trim();
    final key = config.apiKey.trim();

    if (config.preset == AiProviderPreset.gemini) {
      final uri = Uri.parse('$base/models/$model:generateContent');
      final contents = <Map<String, dynamic>>[];
      for (var i = 0; i < turns.length; i++) {
        final t = turns[i];
        final isLastUser = i == turns.length - 1 && t.isUser;
        final parts = <Map<String, dynamic>>[
          {'text': t.text},
          if (isLastUser)
            for (var pIdx = 0; pIdx < attachedPhotos.length; pIdx++) ...[
              if (attachedPhotos.length > 1)
                {'text': '[Photo index $pIdx / P$pIdx]'},
              {
                'inline_data': {
                  'mime_type': 'image/jpeg',
                  'data': base64Encode(attachedPhotos[pIdx]),
                },
              },
            ],
        ];
        contents.add({
          'role': t.isUser ? 'user' : 'model',
          'parts': parts,
        });
      }
      final body = jsonEncode({
        'systemInstruction': {
          'parts': [
            {'text': systemPrompt}
          ],
        },
        'contents': contents,
      });
      final raw = await _transport(
        uri,
        {
          'Content-Type': 'application/json; charset=utf-8',
          'x-goog-api-key': key,
        },
        body,
      );
      final map = jsonDecode(raw) as Map<String, dynamic>;
      final candidates = map['candidates'] as List? ?? const [];
      if (candidates.isEmpty) throw const FormatException('No Gemini candidates');
      final parts =
          ((candidates.first as Map)['content'] as Map)['parts'] as List? ??
              const [];
      return parts
          .whereType<Map>()
          .map((p) => p['text']?.toString() ?? '')
          .join()
          .trim();
    }

    if (config.preset == AiProviderPreset.claude) {
      final claudeBase = base.replaceAll(RegExp(r'/messages$'), '');
      final uri = Uri.parse('$claudeBase/messages');
      final messages = <Map<String, dynamic>>[];
      for (var i = 0; i < turns.length; i++) {
        final t = turns[i];
        final isLastUser = i == turns.length - 1 && t.isUser;
        if (isLastUser && attachedPhotos.isNotEmpty) {
          messages.add({
            'role': 'user',
            'content': [
              for (var pIdx = 0; pIdx < attachedPhotos.length; pIdx++) ...[
                if (attachedPhotos.length > 1)
                  {'type': 'text', 'text': '[Photo index $pIdx / P$pIdx]'},
                {
                  'type': 'image',
                  'source': {
                    'type': 'base64',
                    'media_type': 'image/jpeg',
                    'data': base64Encode(attachedPhotos[pIdx]),
                  },
                },
              ],
              {'type': 'text', 'text': t.text},
            ],
          });
        } else {
          messages.add({
            'role': t.isUser ? 'user' : 'assistant',
            'content': t.text,
          });
        }
      }
      final body = jsonEncode({
        'model': model,
        'max_tokens': 4096,
        'system': systemPrompt,
        'messages': messages,
      });
      final raw = await _transport(
        uri,
        {
          'Content-Type': 'application/json; charset=utf-8',
          'x-api-key': key,
          'anthropic-version': '2023-06-01',
        },
        body,
      );
      final map = jsonDecode(raw) as Map<String, dynamic>;
      final contentList = map['content'] as List? ?? const [];
      return contentList
          .whereType<Map>()
          .map((c) => c['text']?.toString() ?? '')
          .join()
          .trim();
    }

    // OpenAI & compatible (OpenAI / Qwen / DeepSeek / Custom)
    final openaiBase = base.replaceAll(RegExp(r'/chat/completions$'), '');
    final uri = Uri.parse('$openaiBase/chat/completions');
    final messages = <Map<String, dynamic>>[
      {'role': 'system', 'content': systemPrompt},
    ];
    for (var i = 0; i < turns.length; i++) {
      final t = turns[i];
      final isLastUser = i == turns.length - 1 && t.isUser;
      if (isLastUser && attachedPhotos.isNotEmpty) {
        messages.add({
          'role': 'user',
          'content': [
            {'type': 'text', 'text': t.text},
            for (var pIdx = 0; pIdx < attachedPhotos.length; pIdx++) ...[
              if (attachedPhotos.length > 1)
                {'type': 'text', 'text': '[Photo index $pIdx / P$pIdx]'},
              {
                'type': 'image_url',
                'image_url': {
                  'url': 'data:image/jpeg;base64,${base64Encode(attachedPhotos[pIdx])}',
                },
              },
            ],
          ],
        });
      } else {
        messages.add({
          'role': t.isUser ? 'user' : 'assistant',
          'content': t.text,
        });
      }
    }
    final body = jsonEncode({
      'model': model,
      'messages': messages,
    });
    final raw = await _transport(
      uri,
      {
        'Content-Type': 'application/json; charset=utf-8',
        'Authorization': 'Bearer $key',
      },
      body,
    );
    final map = jsonDecode(raw) as Map<String, dynamic>;
    final choices = map['choices'] as List? ?? const [];
    if (choices.isEmpty) throw const FormatException('No OpenAI choices');
    final msg = (choices.first as Map)['message'] as Map?;
    return msg?['content']?.toString().trim() ?? '';
  }
}
