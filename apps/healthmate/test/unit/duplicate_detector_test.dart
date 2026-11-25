import 'package:flutter_test/flutter_test.dart';
import 'package:healthmate/core/models/health_record.dart';
import 'package:healthmate/core/services/duplicate_detector.dart';

void main() {
  group('DuplicateDetector', () {
    test('相同门诊号判定为疑似重复', () {
      final existing = [
        HealthRecord.create(
          profileId: 'p1',
          source: RecordSource.photo,
          type: RecordType.report,
          content: '门诊号:HCO8343363\n姓名:蓝玉平\n诊断:高血压',
        ),
      ];

      final match = DuplicateDetector.findDuplicate(
        '门诊\n号:HCO8343363\n处方:氨氯地平',
        existing,
      );

      expect(match, isNotNull);
      expect(match!.reason, contains('HCO8343363'));
    });

    test('无单据号但文字高度相似时判定为疑似重复', () {
      final existing = [
        HealthRecord.create(
          profileId: 'p1',
          source: RecordSource.photo,
          type: RecordType.report,
          content: '姓名:蓝玉平 性别:男 年龄:68岁 血常规白细胞正常',
        ),
      ];

      final match = DuplicateDetector.findDuplicate(
        '姓名：蓝玉平 性别：男 年龄：68岁 血常规白细胞正常。',
        existing,
      );

      expect(match, isNotNull);
      expect(match!.reason, contains('相似'));
    });

    test('不同检查报告不误判为重复', () {
      final existing = [
        HealthRecord.create(
          profileId: 'p1',
          source: RecordSource.photo,
          type: RecordType.report,
          content: '门诊号:HCO8343363 血常规检验报告 白细胞 6.2',
        ),
      ];

      final match = DuplicateDetector.findDuplicate(
        '门诊号:HCO9991112 肝功能检查 转氨酶正常',
        existing,
      );

      expect(match, isNull);
    });
  });
}
