import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:healthmate/core/models/health_record.dart';
import 'package:healthmate/core/services/ai_vision_service.dart';

void main() {
  group('AiConfig share token', () {
    test('encodes and decodes HMAI1 token cleanly', () {
      const cfg = AiConfig(
        preset: AiProviderPreset.gemini,
        baseUrl: 'https://generativelanguage.googleapis.com/v1beta',
        model: 'gemini-2.5-flash',
        apiKey: 'AIzaSyTest12345',
      );
      final token = cfg.encodeShareToken();
      expect(token.startsWith('HMAI1:'), isTrue);

      final decoded = AiConfig.decodeShareToken(token);
      expect(decoded.preset, equals(AiProviderPreset.gemini));
      expect(decoded.model, equals('gemini-2.5-flash'));
      expect(decoded.apiKey, equals('AIzaSyTest12345'));
    });

    test('throws FormatException for invalid token', () {
      expect(
        () => AiConfig.decodeShareToken('INVALID:abc'),
        throwsFormatException,
      );
    });
  });

  group('AiVisionService.parseBatchAnalysisJson', () {
    test('splits reports, respects photo_indices order, and adds fallback for uncovered index', () {
      const rawJson = '''
```json
{
  "reports": [
    {
      "date": "2026-10-12",
      "type": "report",
      "title": "Blood Routine",
      "photo_indices": [1, 0],
      "content": "WBC 10.8, CRP 15mg/L"
    },
    {
      "date": "2026-10-15",
      "type": "prescription",
      "title": "Outpatient Rx",
      "photo_indices": [2],
      "content": "Amoxicillin 500mg TID"
    }
  ],
  "profile_suggestions": {
    "allergies": ["Sulfa"],
    "conditions": ["Hypertension"],
    "medications": ["Amoxicillin"]
  }
}
```
''';
      final parsed = AiVisionService.parseBatchAnalysisJson(
        rawJson,
        photoCount: 4,
      );
      expect(parsed.reports.length, equals(3));
      expect(parsed.reports[0].photoIndices, equals([1, 0]));
      expect(parsed.reports[0].type, equals(RecordType.report));
      expect(parsed.reports[1].type, equals(RecordType.prescription));
      expect(parsed.reports[2].photoIndices, equals([3]));
      expect(parsed.profileSuggestions.allergies, contains('Sulfa'));
      expect(parsed.profileSuggestions.conditions, contains('Hypertension'));
    });

    test('handles <think> reasoning block and trailing braces outside JSON', () {
      const rawReply = '''
<think>Analyzing images...</think>
Here is the structured result:
{
  "reports": [
    {
      "date": "2026-11-20",
      "type": "report",
      "title": "肝功能检查",
      "photo_indices": [0],
      "content": "ALT 25 U/L; AST 22 U/L"
    }
  ],
  "profile_suggestions": {
    "allergies": [],
    "conditions": [],
    "medications": []
  }
}
Note: {this trailing brace should be ignored}.
''';
      final parsed = AiVisionService.parseBatchAnalysisJson(
        rawReply,
        photoCount: 1,
      );
      expect(parsed.reports.length, equals(1));
      expect(parsed.reports.first.title, equals('肝功能检查'));
    });

    test('normalizes 1-based photo_indices ([1..6]) to 0-based without dropping last page', () {
      const oneBasedReply = '''
{
  "reports": [
    {
      "date": "2026-10-26",
      "type": "report",
      "title": "血常规检验报告",
      "photo_indices": [1],
      "content": "白细胞计数 5.19×10^9/L"
    },
    {
      "date": "2026-10-26",
      "type": "medicalNote",
      "title": "神经内科量表",
      "photo_indices": [2, 3, 4],
      "content": "汉密尔顿焦虑量表 14 分"
    },
    {
      "date": "2026-10-26",
      "type": "report",
      "title": "生化检验报告",
      "photo_indices": [5, 6],
      "content": "ALT 25 U/L"
    }
  ],
  "profile_suggestions": {"allergies": [], "conditions": [], "medications": []}
}
''';
      final parsed = AiVisionService.parseBatchAnalysisJson(
        oneBasedReply,
        photoCount: 6,
      );
      expect(parsed.reports.length, equals(3));
      expect(parsed.reports[0].photoIndices, equals([0]));
      expect(parsed.reports[1].photoIndices, equals([1, 2, 3]));
      expect(parsed.reports[2].photoIndices, equals([4, 5]));
    });
  });

  group('AiVisionService multi-provider transport adapters', () {
    test('routes OpenAI preset to /chat/completions', () async {
      late Uri capturedUri;
      final svc = AiVisionService(
        transport: (uri, headers, body) async {
          capturedUri = uri;
          expect(headers['Authorization'], equals('Bearer sk-test'));
          return jsonEncode({
            'choices': [
              {
                'message': {'content': 'OpenAI OK'}
              }
            ]
          });
        },
      );
      final reply = await svc.chatWithContext(
        config: const AiConfig(
          preset: AiProviderPreset.openai,
          baseUrl: 'https://api.openai.com/v1',
          model: 'gpt-4o-mini',
          apiKey: 'sk-test',
        ),
        contextPrompt: 'Summary',
        history: const [],
        userMessage: 'Hello',
        attachedPhotos: [Uint8List.fromList([1, 2, 3])],
      );
      expect(capturedUri.path, endsWith('/chat/completions'));
      expect(reply, equals('OpenAI OK'));
    });

    test('routes Gemini preset to :generateContent', () async {
      late Uri capturedUri;
      final svc = AiVisionService(
        transport: (uri, headers, body) async {
          capturedUri = uri;
          expect(headers['x-goog-api-key'], equals('gem-key'));
          return jsonEncode({
            'candidates': [
              {
                'content': {
                  'parts': [
                    {'text': 'Gemini OK'}
                  ]
                }
              }
            ]
          });
        },
      );
      final reply = await svc.chatWithContext(
        config: const AiConfig(
          preset: AiProviderPreset.gemini,
          baseUrl: 'https://generativelanguage.googleapis.com/v1beta',
          model: 'gemini-2.5-flash',
          apiKey: 'gem-key',
        ),
        contextPrompt: 'Summary',
        history: const [],
        userMessage: 'Hello',
      );
      expect(capturedUri.path, endsWith('/models/gemini-2.5-flash:generateContent'));
      expect(reply, equals('Gemini OK'));
    });

    test('routes Claude preset to /messages', () async {
      late Uri capturedUri;
      final svc = AiVisionService(
        transport: (uri, headers, body) async {
          capturedUri = uri;
          expect(headers['x-api-key'], equals('ant-key'));
          return jsonEncode({
            'content': [
              {'type': 'text', 'text': 'Claude OK'}
            ]
          });
        },
      );
      final reply = await svc.chatWithContext(
        config: const AiConfig(
          preset: AiProviderPreset.claude,
          baseUrl: 'https://api.anthropic.com/v1',
          model: 'claude-sonnet-4-20250514',
          apiKey: 'ant-key',
        ),
        contextPrompt: 'Summary',
        history: const [],
        userMessage: 'Hello',
      );
      expect(capturedUri.path, endsWith('/messages'));
      expect(reply, equals('Claude OK'));
    });

    test('routes DeepSeek Chinese vision analysis cleanly and strips duplicate /chat/completions', () async {
      late Uri capturedUri;
      late Map<String, String> capturedHeaders;
      late String capturedBody;
      final svc = AiVisionService(
        transport: (uri, headers, body) async {
          capturedUri = uri;
          capturedHeaders = headers;
          capturedBody = body;
          return jsonEncode({
            'choices': [
              {
                'message': {
                  'content': jsonEncode({
                    'reports': [
                      {
                        'date': '2026-12-01',
                        'type': 'report',
                        'title': '血常规',
                        'photo_indices': [0],
                        'content': '白细胞正常',
                      }
                    ],
                    'profile_suggestions': {
                      'allergies': [],
                      'conditions': [],
                      'medications': [],
                    },
                  })
                }
              }
            ]
          });
        },
      );
      final result = await svc.analyzeMedicalPhotos(
        config: const AiConfig(
          preset: AiProviderPreset.deepseek,
          baseUrl: 'https://api.deepseek.com/v1/chat/completions',
          model: 'deepseek-flash',
          apiKey: 'ds-key',
        ),
        jpegPhotos: [Uint8List.fromList([1, 2, 3])],
        patientName: '蓝爸',
        isEnglish: false,
      );
      expect(capturedUri.toString(), equals('https://api.deepseek.com/v1/chat/completions'));
      expect(capturedHeaders['Content-Type'], contains('charset=utf-8'));
      expect(capturedBody.contains('病历'), isTrue);
      expect(capturedBody.contains('模糊/待核实'), isTrue);
      expect(result.reports.length, equals(1));
      expect(result.reports.first.title, equals('血常规'));
    });
  });
}
