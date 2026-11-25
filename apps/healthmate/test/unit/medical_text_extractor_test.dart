import 'package:flutter_test/flutter_test.dart';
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
  });
}
