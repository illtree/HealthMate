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

  group('OcrPostProcessor.deduplicateLines', () {
    test('合并跨分块重叠行并保留较完整版本，同时不误合并同行不同栏', () {
      const lines = [
        OcrTextLine(text: '现病史:1年前出现骂', left: 40, top: 800, right: 360, bottom: 830),
        OcrTextLine(text: '现病史:1年前出现骂人，表达尚可', left: 42, top: 804, right: 540, bottom: 834),
        OcrTextLine(text: '性别:男', left: 580, top: 802, right: 690, bottom: 830),
      ];

      final deduped = OcrPostProcessor.deduplicateLines(lines);
      expect(deduped.length, equals(2));
      expect(deduped.any((l) => l.text == '现病史:1年前出现骂人，表达尚可'), isTrue);
      expect(deduped.any((l) => l.text == '性别:男'), isTrue);
    });
  });

  group('OcrPostProcessor.normalizeMedicalText', () {
    test('修正常见中文医疗 OCR 错别字', () {
      const messy =
          '料别：门神经内科\n诊断薏见：脑内多发腔隙性脑梗死伴教化灶，轻廣缺血性脑白质病变。\n'
          '上诉:驾人。出现驾人，表达尚町，有逻辑件，语言美次还有逻辑性，无肢休麻木，无有视。阿司匹林 100mg 曰1次只服';
      final cleaned = OcrPostProcessor.normalizeMedicalText(messy);

      expect(cleaned, contains('科别：门神经内科'));
      expect(cleaned, contains('诊断意见：'));
      expect(cleaned, contains('伴软化灶'));
      expect(cleaned, contains('轻度缺血性脑白质病变'));
      expect(cleaned, contains('主诉:骂人'));
      expect(cleaned, contains('出现骂人'));
      expect(cleaned, contains('表达尚可'));
      expect(cleaned, contains('有逻辑性'));
      expect(cleaned, contains('语言每次还有逻辑性'));
      expect(cleaned, contains('无肢体麻木'));
      expect(cleaned, contains('无复视'));
      expect(cleaned, contains('日1次口服'));
    });
  });

  group('OcrPostProcessor.stripIrrelevantReportFields', () {
    test('去除医院抬头、姓名编号、现住址和页脚废话，保留诊断、检验结果与报告时间', () {
      const labReport = '''
大连理工大学附属中心医院
Central Hospital of Dalian University of Technology
大连市中心医院 检验科报告单 门诊
电话: 性别:男
住址: 工作单位:
就诊时间:2026-10-26 08:26:16 现住址:大连市沙河口区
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
      expect(cleaned, contains('就诊时间:2026-10-26 08:26:16'));
      expect(cleaned, contains('科室:神经内科(专家)'));
      expect(cleaned, contains('诊断:沮丧和情感淡漠'));
      expect(cleaned, contains('检验目的:PSA'));
      expect(cleaned, contains('总前列腺特异性抗原 4.000 ng/mL'));
      expect(cleaned, contains('报告时间:2026-10-26 10:19'));

      expect(cleaned, isNot(contains('电话')));
      expect(cleaned, isNot(contains('性别')));
      expect(cleaned, isNot(contains('工作单位')));
      expect(cleaned, isNot(contains('现住址')));
      expect(cleaned, isNot(contains('沙河口区')));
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

    test('过滤门诊病历底部医院官网、公众号、支付宝生活号与多行预约方式噪声', () {
      const noteWithFooter = '''
门诊病历
处理意见:24小时不高人,加强照顾
阿司匹林 100mg 日1次只服(晚饭半小时)
中医洗言网
中心许湾前公众号 付宝生活业
预约方式:1、官网预约4、114预约
84440555/84442555 2、手机APP
预约 3、健康大连微信平台预约
5、电话预约 6、自助机预约
''';

      final normalized = OcrPostProcessor.normalizeMedicalText(noteWithFooter);
      final cleaned = OcrPostProcessor.stripIrrelevantReportFields(normalized);

      expect(cleaned, contains('24小时不离人'));
      expect(cleaned, contains('阿司匹林 100mg 日1次口服'));
      expect(cleaned, isNot(contains('洗言网')));
      expect(cleaned, isNot(contains('公众号')));
      expect(cleaned, isNot(contains('付宝生活')));
      expect(cleaned, isNot(contains('预约方式')));
      expect(cleaned, isNot(contains('114预约')));
      expect(cleaned, isNot(contains('自助机预约')));
      expect(cleaned, isNot(contains('84440555')));
    });

    test('去除无值空字段粘连（如 住址: 工作单位:、就诊时间后紧跟现住址: 与尾部 门诊病历）', () {
      const sticky = '''
电话: 性别:男
科 室:门神经内科 门诊病历
住址: 工作单位:
就诊时间:2026-10-26 08:26:16 现住址:
主诉:头晕1天
''';
      final cleaned = OcrPostProcessor.stripIrrelevantReportFields(sticky);
      expect(cleaned, contains('科室:门神经内科'));
      expect(cleaned, contains('就诊时间:2026-10-26 08:26:16'));
      expect(cleaned, contains('主诉:头晕1天'));
      expect(cleaned, isNot(contains('电话')));
      expect(cleaned, isNot(contains('性别')));
      expect(cleaned, isNot(contains('住址')));
      expect(cleaned, isNot(contains('工作单位')));
      expect(cleaned, isNot(contains('门诊病历')));
    });
  });
}
