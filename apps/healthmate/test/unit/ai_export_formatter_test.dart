import 'package:flutter_test/flutter_test.dart';
import 'package:healthmate/core/models/health_profile.dart';
import 'package:healthmate/core/models/health_record.dart';
import 'package:healthmate/core/services/ai_export_formatter.dart';

void main() {
  final sampleProfile = HealthProfile(
    id: 'p1',
    name: '本人',
    birthDate: DateTime(1955, 4, 1),
    bloodType: 'O+',
    allergies: const ['青霉素'],
    conditions: const [ChronicCondition(name: '高血压')],
    currentMedications: [
      Medication.create(name: '氨氯地平', dosage: '5mg', frequency: '每日一次'),
    ],
    createdAt: DateTime(2026, 1, 1),
    updatedAt: DateTime(2026, 1, 1),
  );

  final longRecord = HealthRecord.create(
    profileId: 'p1',
    source: RecordSource.photo,
    type: RecordType.report,
    eventTime: DateTime(2026, 10, 26, 10, 19),
    content:
        '电话: 性别:男\n住址: 工作单位:\n血常规检验报告\n白细胞计数 6.2 10^9/L\n血小板计数 119\n初步诊断: 多发腔隙性脑梗死\n中医洗言网\n预约方式:1、官网预约',
  );

  group('AiExportFormatter', () {
    test('includeFullContent 为 true 时带出性别、完整年月日、干净正文且无多余拍照提示', () {
      final prompt = AiExportFormatter.buildFullPrompt(
        profile: sampleProfile,
        records: [longRecord],
        gender: '男',
        includeFullContent: true,
        rangeHeading: '近3个月记录：',
      );

      expect(prompt, contains('性别男'));
      expect(prompt, contains('2026-10-26 检查报告'));
      expect(prompt, contains('血小板计数 119'));
      expect(prompt, contains('初步诊断: 多发腔隙性脑梗死'));
      expect(prompt, contains('过敏：青霉素'));
      expect(prompt, contains('氨氯地平（5mg 每日一次）'));
      expect(prompt, isNot(contains('工作单位')));
      expect(prompt, isNot(contains('预约方式')));
      expect(prompt, isNot(contains('原始拍照记录')));
    });

    test('includeFullContent 为 false 时仅输出精简摘要', () {
      final prompt = AiExportFormatter.buildFullPrompt(
        profile: sampleProfile,
        records: [longRecord],
        includeFullContent: false,
      );

      expect(prompt, contains(longRecord.summary));
    });

    test('buildSingleRecordPrompt 能带出性别、干净记录正文与关键档案提醒', () {
      final single = AiExportFormatter.buildSingleRecordPrompt(
        longRecord,
        profile: sampleProfile,
        gender: '女',
      );

      expect(single, contains('2026-10-26 10:19'));
      expect(single, contains('性别女'));
      expect(single, contains('血小板计数 119'));
      expect(single, contains('过敏：青霉素'));
      expect(single, contains('既往慢性病：高血压'));
      expect(single, isNot(contains('工作单位')));
    });

    test('collectExistingPhotoPaths 自动忽略不存在路径', () {
      final ghost = HealthRecord.create(
        profileId: 'p1',
        source: RecordSource.photo,
        type: RecordType.report,
        content: '测试',
        rawFilePath: 'D:/non_existent_path_123456.jpg',
      );
      expect(AiExportFormatter.collectExistingPhotoPaths([ghost]), isEmpty);
    });
  });
}
