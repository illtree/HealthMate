import 'package:flutter_test/flutter_test.dart';
import 'package:healthmate/core/models/health_profile.dart';
import 'package:healthmate/core/models/health_record.dart';
import 'package:healthmate/core/services/ai_export_formatter.dart';
import 'package:healthmate/core/services/ai_vision_service.dart';

void main() {
  final now = DateTime(2026, 11, 1);
  final profile = HealthProfile(
    id: 'p1',
    name: '李明',
    birthDate: DateTime(1970, 1, 1),
    bloodType: 'B+',
    allergies: const ['Penicillin'],
    createdAt: now,
    updatedAt: now,
  );
  final record = HealthRecord.create(
    profileId: 'p1',
    source: RecordSource.photo,
    type: RecordType.report,
    content: '患者姓名：李明 联系电话：13912345678\n空腹血糖 7.8 mmol/L',
    eventTime: now,
  );

  test('buildFullPrompt scrubs name/phone and supports ZH & EN', () {
    final zh = AiExportFormatter.buildFullPrompt(
      profile: profile,
      records: [record],
      gender: '男',
      isEnglish: false,
    );
    expect(zh.contains('李明'), isFalse);
    expect(zh.contains('13912345678'), isFalse);
    expect(zh.contains('性别男'), isTrue);
    expect(zh.contains('空腹血糖 7.8'), isTrue);

    final en = AiExportFormatter.buildFullPrompt(
      profile: profile,
      records: [record],
      gender: '男',
      isEnglish: true,
    );
    expect(en.contains('李明'), isFalse);
    expect(en.contains('Male'), isTrue);
    expect(en.contains('Allergies: Penicillin'), isTrue);
  });

  test('buildBatchCapturePrompt embeds HEALTHMATE_IMPORT schema', () {
    final enPrompt = AiExportFormatter.buildBatchCapturePrompt(
      photoCount: 3,
      isEnglish: true,
    );
    expect(enPrompt.contains('HEALTHMATE_IMPORT'), isTrue);
    expect(enPrompt.contains('3 attached medical photos'), isTrue);
  });

  test('parseExternalAiResponse parses HEALTHMATE_IMPORT and separates advice', () {
    const reply = '''
【HEALTHMATE_IMPORT】
{
  "reports": [
    {
      "date": "2026-10-20",
      "type": "report",
      "title": "Fasting Glucose",
      "photo_indices": [0],
      "content": "FPG 7.8 mmol/L"
    }
  ],
  "profile_suggestions": {
    "allergies": [],
    "conditions": ["Diabetes"],
    "medications": []
  }
}
【/HEALTHMATE_IMPORT】

Please follow up with endocrinology in 2 weeks.
''';
    final parsed = AiExportFormatter.parseExternalAiResponse(reply);
    expect(parsed.reports.length, equals(1));
    expect(parsed.reports.first.title, equals('Fasting Glucose'));
    expect(parsed.reports.first.parsedDate, equals(DateTime(2026, 10, 20)));
    expect(parsed.profileSuggestions.conditions, contains('Diabetes'));
    expect(parsed.remainingAdvice, contains('endocrinology'));
  });

  test('parseExternalAiResponse remains compatible with legacy 报告校对 blocks', () {
    const legacy = '''
【报告校对：2026-09-10 血常规】
WBC 12.1 ↑
【/报告校对】

建议复查血象。
''';
    final parsed = AiExportFormatter.parseExternalAiResponse(legacy);
    expect(parsed.reports.length, equals(1));
    expect(parsed.reports.first.title, equals('血常规'));
    expect(parsed.reports.first.correctedContent, equals('WBC 12.1 ↑'));
    expect(parsed.remainingAdvice, equals('建议复查血象。'));
  });

  test('parseExternalAiResponse ignores unedited prompt template and selects real reply block', () {
    final promptOnly = AiExportFormatter.buildBatchCapturePrompt(photoCount: 2);
    expect(AiExportFormatter.parseExternalAiResponse(promptOnly).hasReports, isFalse);

    const realReply = '''
【HEALTHMATE_IMPORT】
{
  "reports": [
    {
      "date": "2026-11-12",
      "type": "report",
      "title": "血常规",
      "photo_indices": [0, 1],
      "content": "白细胞 6.2，血红蛋白 138。"
    }
  ],
  "profile_suggestions": {"allergies": [], "conditions": [], "medications": []}
}
【/HEALTHMATE_IMPORT】
''';
    final combined = '$promptOnly\n\n$realReply';
    final parsed = AiExportFormatter.parseExternalAiResponse(combined);
    expect(parsed.reports.length, equals(1));
    expect(parsed.reports.first.title, equals('血常规'));
    expect(parsed.reports.first.parsedDate, equals(DateTime(2026, 11, 12)));
  });

  test('parseExternalAiResponse supports fenced json code block when outer tags are omitted', () {
    const fencedReply = '''
已为您整理好本次化验单：

```json
{
  "reports": [
    {
      "date": "2026-10-26",
      "type": "report",
      "title": "肿瘤标志物检查",
      "photo_indices": [0],
      "content": "TPSA 4.000 ng/ml, fPSA 1.060 ng/ml"
    }
  ],
  "profile_suggestions": {"allergies": [], "conditions": [], "medications": []}
}
```

建议定期复查并结合临床。
''';
    final parsed = AiExportFormatter.parseExternalAiResponse(fencedReply);
    expect(parsed.reports.length, equals(1));
    expect(parsed.reports.first.title, equals('肿瘤标志物检查'));
    expect(parsed.remainingAdvice, contains('建议定期复查'));
  });

  test('mergeProfileSuggestions falls back to MedicalTextExtractor when AI leaves profile_suggestions empty', () {
    const item = ParsedAiReportItem(
      type: RecordType.prescription,
      title: '门诊处方（用药医嘱）',
      correctedContent: '临床诊断：良性前列腺增生。用药：非那雄胺片 5mg 每日一次。',
    );
    final merged = AiExportFormatter.mergeProfileSuggestions(
      parsedReports: const [item],
    );
    expect(merged.conditions, contains('良性前列腺增生'));
    expect(merged.medications, contains('非那雄胺片'));
  });

  test('normalizeBatchReportIndices shifts 1-based external AI indices [1..N] to [0..N-1]', () {
    const reports = [
      ParsedAiReportItem(
        type: RecordType.report,
        title: '血常规',
        photoIndices: [1],
        correctedContent: 'WBC 5.19×10^9/L',
      ),
      ParsedAiReportItem(
        type: RecordType.medicalNote,
        title: '量表评估',
        photoIndices: [2, 3, 4],
        correctedContent: 'HAMA 14',
      ),
      ParsedAiReportItem(
        type: RecordType.report,
        title: '肝肾功能',
        photoIndices: [5, 6],
        correctedContent: 'ALT 24 U/L',
      ),
    ];
    final normalized = AiExportFormatter.normalizeBatchReportIndices(reports, 6);
    expect(normalized[0].photoIndices, equals([0]));
    expect(normalized[1].photoIndices, equals([1, 2, 3]));
    expect(normalized[2].photoIndices, equals([4, 5]));
  });

  test('buildBatchCapturePrompt embeds real reference date and anti-hallucination guard', () {
    final promptZh = AiExportFormatter.buildBatchCapturePrompt(
      photoCount: 2,
      referenceDate: DateTime(2026, 12, 4),
    );
    expect(promptZh, contains('2026-12-04'));
    expect(promptZh, contains('血压计'));
    expect(promptZh, contains('模糊/待核实'));

    final promptEn = AiExportFormatter.buildBatchCapturePrompt(
      photoCount: 2,
      isEnglish: true,
      referenceDate: DateTime(2026, 12, 4),
    );
    expect(promptEn, contains('[unclear]'));
  });

  test('mergeProfileSuggestions normalizes and deduplicates medication names', () {
    final merged = AiExportFormatter.mergeProfileSuggestions(
      parsedReports: const [],
      fromAi: const AiProfileSuggestions(
        medications: [
          '布瑞派唑（拟调整）',
          '布瑞派唑',
          '多奈哌齐（拟加用）',
          '多奈哌齐',
          '予奥氮平半片',
        ],
      ),
    );
    expect(
      merged.medications,
      equals(['布瑞派唑', '多奈哌齐', '奥氮平半片']),
    );
  });
}
