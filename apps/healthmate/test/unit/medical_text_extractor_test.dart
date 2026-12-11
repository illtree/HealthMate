import 'package:flutter_test/flutter_test.dart';
import 'package:healthmate/core/models/health_profile.dart';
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

    test('normalizeCapturedRecordDate fixes uncalibrated monitor year while preserving historical hospital reports', () {
      final refDate = DateTime(2026, 12, 4, 13, 15);
      final bpFixed = MedicalTextExtractor.normalizeCapturedRecordDate(
        parsedDate: DateTime(2024, 12, 4),
        title: '血压检测记录',
        content: '设备显示年份：2024年；高压（收缩压）：132 mmHg；低压：90 mmHg',
        referenceDate: refDate,
      );
      expect(bpFixed.year, equals(2026));
      expect(bpFixed.month, equals(12));
      expect(bpFixed.day, equals(4));

      final glucoseFixed = MedicalTextExtractor.normalizeCapturedRecordDate(
        parsedDate: DateTime(2024, 12, 4),
        title: '血糖检测记录',
        content: '检测时间：12月04日 5:13；血糖：9.9 mmol/L',
        referenceDate: refDate,
      );
      expect(glucoseFixed.year, equals(2026));

      final labKept = MedicalTextExtractor.normalizeCapturedRecordDate(
        parsedDate: DateTime(2024, 10, 26),
        title: '凝血检验报告单',
        content: '某人民医院检验科报告单 凝血酶原时间活动度84%',
        referenceDate: refDate,
      );
      expect(labKept, equals(DateTime(2024, 10, 26)));

      final futureClamped = MedicalTextExtractor.normalizeCapturedRecordDate(
        parsedDate: DateTime(2028, 12, 4),
        title: '凝血检验报告单',
        content: '某人民医院检验科报告单 凝血酶原时间活动度84%',
        referenceDate: refDate,
      );
      expect(futureClamped.year, equals(2026));
      expect(futureClamped.month, equals(12));
      expect(futureClamped.day, equals(4));
    });

    test('findDuplicateRecord catches same-day duplicate reports without false positives on distinct BP readings', () {
      final existingLab = HealthRecord.create(
        profileId: 'p1',
        source: RecordSource.photo,
        type: RecordType.report,
        eventTime: DateTime(2026, 10, 26),
        content: '凝血酶原时间活动度84%；凝血酶原时间13.4s；INR 1.12；纤维蛋白原 3.21 g/L',
        structured: const {HealthRecord.kStructuredCustomTitleKey: '凝血检验报告单'},
      );
      final existingBp = HealthRecord.create(
        profileId: 'p1',
        source: RecordSource.photo,
        type: RecordType.other,
        eventTime: DateTime(2026, 12, 4, 8, 0),
        content: '高压（收缩压）：132 mmHg；低压：90 mmHg；脉搏：74',
        structured: const {HealthRecord.kStructuredCustomTitleKey: '血压检测记录'},
      );

      final dupLab = MedicalTextExtractor.findDuplicateRecord(
        existingRecords: [existingLab, existingBp],
        eventDate: DateTime(2026, 10, 26),
        type: RecordType.report,
        title: '凝血检验报告',
        content: '凝血酶原活动度 84%，PT 13.4s，INR 1.12，纤维蛋白原3.21g/L',
      );
      expect(dupLab?.id, equals(existingLab.id));

      final distinctBp = MedicalTextExtractor.findDuplicateRecord(
        existingRecords: [existingLab, existingBp],
        eventDate: DateTime(2026, 12, 4, 19, 30),
        type: RecordType.other,
        title: '血压检测记录',
        content: '高压（收缩压）：118 mmHg；低压：76 mmHg；脉搏：68',
      );
      expect(distinctBp, isNull);
    });
  });

  group('MedicalTextExtractor medication normalization & deduplication', () {
    test('strips planned parentheticals and leading verbs and deduplicates dirty entries', () {
      expect(
        MedicalTextExtractor.normalizeMedicationName('布瑞派唑（拟调整）'),
        equals('布瑞派唑'),
      );
      expect(
        MedicalTextExtractor.normalizeMedicationName('予奥氮平半片'),
        equals('奥氮平半片'),
      );
      expect(
        MedicalTextExtractor.normalizeMedicationName('枸橼酸莫沙必利片 5mg'),
        equals('枸橼酸莫沙必利片 5mg'),
      );

      expect(
        MedicalTextExtractor.isSameMedicationName('布瑞派唑（拟调整）', '布瑞派唑'),
        isTrue,
      );
      expect(
        MedicalTextExtractor.isSameMedicationName('维生素B1', '维生素B12'),
        isFalse,
      );

      final deduped = MedicalTextExtractor.deduplicateMedications([
        Medication.create(name: '布瑞派唑（拟调整）'),
        Medication.create(name: '多奈哌齐（拟加用）'),
        Medication.create(name: '胞磷胆碱（拟加用）'),
        Medication.create(name: '予奥氮平半片'),
        Medication.create(name: '布瑞派唑', dosage: '2mg', frequency: '每日1次'),
        Medication.create(name: '多奈哌齐'),
        Medication.create(name: '胞磷胆碱'),
        Medication.create(name: '维生素B1'),
        Medication.create(name: '维生素B12'),
      ]);

      expect(
        deduped.map((m) => m.name).toList(),
        equals(['布瑞派唑', '多奈哌齐', '胞磷胆碱', '奥氮平半片', '维生素B1', '维生素B12']),
      );
      expect(deduped.first.dosage, equals('2mg'));
      expect(deduped.first.frequency, equals('每日1次'));
    });
  });
}
