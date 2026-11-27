import 'package:flutter_test/flutter_test.dart';
import 'package:healthmate/core/services/medical_text_extractor.dart';
import 'package:healthmate/core/services/ocr_post_processor.dart';

void main() {
  group('OcrPostProcessor.composeLines', () {
    test('将乱序的多栏医疗报告行按从上到下、从左到右还原', () {
      const scrambled = [
        OcrTextLine(text: '2026-10-26 10:52:26', left: 320, top: 820, right: 560, bottom: 848),
        OcrTextLine(text: '蓝玉平', left: 160, top: 140, right: 240, bottom: 168),
        OcrTextLine(text: '报告时间：', left: 210, top: 822, right: 310, bottom: 849),
        OcrTextLine(text: '性别：男', left: 320, top: 142, right: 410, bottom: 168),
        OcrTextLine(text: '姓名：', left: 60, top: 138, right: 120, bottom: 166),
        OcrTextLine(text: 'CT诊断报告单', left: 220, top: 60, right: 380, bottom: 92),
      ];

      final composed = OcrPostProcessor.composeLines(scrambled);
      final lines = composed.split('\n');

      expect(lines.length, equals(3));
      expect(lines[0], equals('CT诊断报告单'));
      expect(lines[1], contains('姓名： 蓝玉平'));
      expect(lines[1], contains('性别：男'));
      expect(lines[2], equals('报告时间： 2026-10-26 10:52:26'));

      final extracted = MedicalTextExtractor.extractEventTime(composed);
      expect(extracted, equals(DateTime(2026, 10, 26, 10, 52)));
    });
  });

  group('OcrPostProcessor.normalizeMedicalText', () {
    test('修正常见中文医疗 OCR 错别字', () {
      const messy = '料别：门神经内科\n诊断薏见：脑内多发腔隙性脑梗死伴教化灶，轻廣缺血性脑白质病变。';
      final cleaned = OcrPostProcessor.normalizeMedicalText(messy);

      expect(cleaned, contains('科别：门神经内科'));
      expect(cleaned, contains('诊断意见：'));
      expect(cleaned, contains('伴软化灶'));
      expect(cleaned, contains('轻度缺血性脑白质病变'));
    });
  });

  group('OcrPostProcessor.stripIrrelevantReportFields', () {
    test('去除医院抬头、姓名编号、签名和页脚废话，保留诊断、检验结果与报告时间', () {
      const labReport = '''
大连理工大学附属中心医院
Central Hospital of Dalian University of Technology
大连市中心医院 检验科报告单 门诊
姓名:蓝玉平 病人号:HC08343363 标本类型:静脉血清 样本号:202
性别:男 科室:神经内科(专家) 诊断:沮丧和情感淡漠 条码号:426102635654
年龄:81岁 床号: 状态:正常 申请医生:王翠
检验目的:PSA
1 TPSA 总前列腺特异性抗原 4.000 ng/mL 0.000--4.000 全国HR 电化学发
2 fPSA 游离前列腺特异性抗原 1.060 ↑ ng/mL 0.000-0.930 全国HR 电化学发
采样时间:2026-10-26 09:27 接收时间:2026-10-26 09:36 报告时间:2026-10-26 10:19
标本保留三天 检验者:张某 审核者:李某
''';

      final cleaned = OcrPostProcessor.stripIrrelevantReportFields(labReport);

      expect(cleaned, contains('检验科报告单'));
      expect(cleaned, contains('科室:神经内科(专家)'));
      expect(cleaned, contains('诊断:沮丧和情感淡漠'));
      expect(cleaned, contains('检验目的:PSA'));
      expect(cleaned, contains('总前列腺特异性抗原 4.000 ng/mL'));
      expect(cleaned, contains('报告时间:2026-10-26 10:19'));

      expect(cleaned, isNot(contains('蓝玉平')));
      expect(cleaned, isNot(contains('HC08343363')));
      expect(cleaned, isNot(contains('王翠')));
      expect(cleaned, isNot(contains('大连市中心医院')));
      expect(cleaned, isNot(contains('Central Hospital')));
      expect(cleaned, isNot(contains('标本保留三天')));
      expect(cleaned, isNot(contains('接收时间')));
      expect(cleaned, isNot(contains('全国HR')));

      expect(
        MedicalTextExtractor.extractEventTime(cleaned),
        equals(DateTime(2026, 10, 26, 10, 19)),
      );
    });
  });
}
