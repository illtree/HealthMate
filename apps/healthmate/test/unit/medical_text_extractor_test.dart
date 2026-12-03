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

    test('extracts aspirin prescriptions as medications rather than false allergies', () {
      const note = '临床诊断：脑血管病；长期口服阿司匹林肠溶片 100mg qd。';
      final noteInfo = MedicalTextExtractor.extractMedicalInfo(note);
      expect(noteInfo.allergies, isEmpty);
      expect(noteInfo.conditions.map((c) => c.name), contains('脑血管病'));
      expect(noteInfo.medications.map((m) => m.name), contains('阿司匹林肠溶片'));

      const suffixlessRx = '处方：阿司匹林 100mg 每日1次，阿托伐他汀 20mg 每晚1次。';
      final rxInfo = MedicalTextExtractor.extractMedicalInfo(
        suffixlessRx,
        recordType: RecordType.prescription,
      );
      expect(rxInfo.allergies, isEmpty);
      expect(
        rxInfo.medications.map((m) => m.name),
        containsAll(['阿司匹林', '阿托伐他汀']),
      );

      const trueAllergy = '既往有阿司匹林过敏史（皮疹），禁用。';
      final allergyInfo = MedicalTextExtractor.extractMedicalInfo(trueAllergy);
      expect(allergyInfo.allergies, contains('阿司匹林'));
      expect(allergyInfo.medications, isEmpty);

      const mixedLine = '过敏史：青霉素，目前用药：氯吡格雷 75mg qd。';
      final mixedInfo = MedicalTextExtractor.extractMedicalInfo(mixedLine);
      expect(mixedInfo.allergies, equals(['青霉素']));
      expect(mixedInfo.medications.map((m) => m.name), contains('氯吡格雷'));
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
