import 'package:flutter_test/flutter_test.dart';
import 'package:healthmate/core/models/health_record.dart';
import 'package:healthmate/core/services/medical_text_extractor.dart';

void main() {
  group('MedicalTextExtractor.extractMedicalInfo', () {
    test('ignores negated, family-history, and suspected conditions', () {
      const text = '''
既往史：否认高血压、糖尿病史，无冠心病。
家族史：父亲有糖尿病，母亲有高血压。
初步印象：脑动脉粥样硬化待排？
''';
      final info = MedicalTextExtractor.extractMedicalInfo(text);
      expect(info.conditions, isEmpty);
    });

    test('extracts confirmed conditions and allergies', () {
      const text = '确诊高血压10年，良性前列腺增生，青霉素过敏。';
      final info = MedicalTextExtractor.extractMedicalInfo(text);
      expect(info.allergies, contains('青霉素'));
      expect(info.conditions.map((c) => c.name), contains('高血压'));
      expect(info.conditions.map((c) => c.name), contains('良性前列腺增生'));
    });

    test('extracts medications from prescriptions without false positives on imaging or allergies', () {
      const rxText = '门诊处方：1. 盐酸坦索罗辛缓释胶囊 0.2mg 每晚1次；2. 非那雄胺片 5mg 每日1次。';
      final rxInfo = MedicalTextExtractor.extractMedicalInfo(
        rxText,
        recordType: RecordType.prescription,
      );
      expect(
        rxInfo.medications.map((m) => m.name),
        containsAll(['盐酸坦索罗辛缓释胶囊', '非那雄胺片']),
      );

      const imagingText = '胸部正位片提示未见异常，青霉素过敏。';
      final imgInfo = MedicalTextExtractor.extractMedicalInfo(imagingText);
      expect(imgInfo.medications, isEmpty);
      expect(imgInfo.allergies, contains('青霉素'));
    });
  });

  group('MedicalTextExtractor type, date, and title helpers', () {
    test('extracts English Report Date with time', () {
      const text = 'Lab Report\nReport Date: 2026-10-26 10:52\nWBC 9.2';
      final dt = MedicalTextExtractor.extractEventTime(text);
      expect(dt, equals(DateTime(2026, 10, 26, 10, 52)));
      expect(MedicalTextExtractor.inferRecordType(text), equals(RecordType.report));
    });

    test('buildTimelineTitle prioritizes pendingAi and customTitle', () {
      final pending = HealthRecord.create(
        profileId: 'p1',
        source: RecordSource.photo,
        type: RecordType.other,
        content: 'raw',
        structured: const {HealthRecord.kStructuredPendingAiKey: true},
      );
      expect(
        MedicalTextExtractor.buildTimelineTitle(pending, isEnglish: false),
        equals('待 AI 整理'),
      );
      expect(
        MedicalTextExtractor.buildTimelineTitle(pending, isEnglish: true),
        equals('Pending AI'),
      );

      final titled = HealthRecord.create(
        profileId: 'p1',
        source: RecordSource.photo,
        type: RecordType.report,
        content: 'LDL 3.2',
        structured: const {HealthRecord.kStructuredCustomTitleKey: 'Lipid Panel'},
      );
      expect(
        MedicalTextExtractor.buildTimelineTitle(titled, isEnglish: true),
        equals('Lipid Panel'),
      );
    });
  });
}
