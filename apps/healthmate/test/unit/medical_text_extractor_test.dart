import 'package:flutter_test/flutter_test.dart';
import 'package:healthmate/core/models/health_record.dart';
import 'package:healthmate/core/services/medical_text_extractor.dart';

void main() {
  group('MedicalTextExtractor.parseIdCardOcr', () {
    test('从二代身份证 OCR 原文提取姓名和出生日期', () {
      const ocr = '''
姓名 张建国
性别 男 民族 汉
出生 1958 年 6 月 15 日
住址 北京市朝阳区...
公民身份号码 11010519580615321X
''';
      final result = MedicalTextExtractor.parseIdCardOcr(ocr);

      expect(result.name, equals('张建国'));
      expect(result.birthDate, equals(DateTime(1958, 6, 15)));
    });

    test('支持身份证号中带空格的情况', () {
      const ocr = '姓名: 李秀英\n号码 310101 19621108 4521';
      final result = MedicalTextExtractor.parseIdCardOcr(ocr);

      expect(result.name, equals('李秀英'));
      expect(result.birthDate, equals(DateTime(1962, 11, 8)));
    });

    test('空文本返回空结果', () {
      final result = MedicalTextExtractor.parseIdCardOcr('   ');
      expect(result.hasAny, isFalse);
    });
  });

  group('MedicalTextExtractor.extractMedicalInfo', () {
    test('提取过敏史、慢性病和处方用药', () {
      const report = '''
门诊病历
临床诊断：高血压、2型糖尿病
过敏史：青霉素、磺胺类
既往否认冠心病。

Rp:
1. 阿司匹林肠溶片 100mg 每日一次
2. 二甲双胍缓释片 500mg 每日两次
空腹血糖结果 6.8 mmol/L 参考范围 3.9-6.1
''';
      final info = MedicalTextExtractor.extractMedicalInfo(report);

      expect(info.allergies, containsAll(['青霉素', '磺胺类']));
      expect(info.conditions.map((c) => c.name), containsAll(['高血压', '2型糖尿病']));
      expect(info.conditions.map((c) => c.name), isNot(contains('冠心病')));
      expect(info.conditions.map((c) => c.name), isNot(contains('糖尿病')));

      expect(info.medications.length, equals(2));
      expect(info.medications[0].name, equals('阿司匹林肠溶片'));
      expect(info.medications[0].dosage, equals('100mg'));
      expect(info.medications[0].frequency, equals('每日一次'));
      expect(info.medications[1].name, equals('二甲双胍缓释片'));
    });

    test('过滤否定描述的过敏和慢病', () {
      const report = '过敏史：无。对海鲜不过敏？否认高血压、无糖尿病。';
      final info = MedicalTextExtractor.extractMedicalInfo(report);

      expect(info.allergies, isEmpty);
      expect(info.conditions, isEmpty);
    });

    test('从 CT 诊断报告中提取确诊年份和诊断意见备注', () {
      const ctReport = '''
ZXYY/CX-11-JL-27
头颅CT诊断报告单
检查日期：2024-08-12
诊断意见：左侧基底节区脑梗死，建议神经内科随诊。
''';
      final info = MedicalTextExtractor.extractMedicalInfo(ctReport);
      expect(info.conditions.length, equals(1));
      expect(info.conditions.first.name, equals('脑梗死'));
      expect(info.conditions.first.diagnosedYear, equals('2024'));
      expect(info.conditions.first.notes, contains('左侧基底节区脑梗死'));
    });
  });

  group('MedicalTextExtractor.extractEventTime', () {
    test('提取带标签的检查/报告日期与时间', () {
      const text = 'ZXYY/CX-11-JL-27\n报告时间：2024年8月12日 14:30\n姓名：蓝玉平';
      final dt = MedicalTextExtractor.extractEventTime(text);
      expect(dt, equals(DateTime(2024, 8, 12, 14, 30)));
    });

    test('无标签时提取前5行独立日期', () {
      const text = '中心医院检验科\n2025/03/05\n血常规检验报告';
      final dt = MedicalTextExtractor.extractEventTime(text);
      expect(dt, equals(DateTime(2025, 3, 5)));
    });

    test('忽略无效日期（如2月31日）', () {
      const text = '检查日期：2024-02-31\n报告日期：2024-03-01';
      final dt = MedicalTextExtractor.extractEventTime(text);
      expect(dt, equals(DateTime(2024, 3, 1)));
    });
  });

  group('MedicalTextExtractor.buildTimelineTitle', () {
    test('拍照记录优先显示检查类型与单据编号，忽略表头姓名等噪音', () {
      final ct = HealthRecord.create(
        profileId: 'p1',
        source: RecordSource.photo,
        type: RecordType.report,
        content: 'ZXYY/CX-11-JL-27\n患者类型:门诊\nCT诊断报告\n门诊号:HCO8343363\n姓名:蓝玉平',
      );
      expect(
        MedicalTextExtractor.buildTimelineTitle(ct),
        equals('CT诊断报告 · HCO8343363'),
      );

      final blood = HealthRecord.create(
        profileId: 'p1',
        source: RecordSource.photo,
        type: RecordType.report,
        content: '姓名:蓝玉平 性别:男\n血常规检验报告单',
      );
      expect(MedicalTextExtractor.buildTimelineTitle(blood), equals('血常规'));
    });
  });
}
