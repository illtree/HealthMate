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
}
