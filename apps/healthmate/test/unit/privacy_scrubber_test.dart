import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:healthmate/core/services/privacy_scrubber.dart';
import 'package:image/image.dart' as img;

void main() {
  group('PrivacyScrubber.stripIrrelevantReportFields', () {
    test('removes patient name, phone, address, hospital header and promo footer', () {
      const raw = '''
某某人民医院检验科报告单
患者姓名：张三 性别：男 年龄：62岁
联系电话：13800138000 现住址：北京市朝阳区xx路1号
白细胞计数 WBC 11.5 x10^9/L ↑
淋巴细胞百分比 18.2% ↓
微信关注公众号扫码看影像，本报告仅对本次标本负责
''';
      final cleaned = PrivacyScrubber.stripIrrelevantReportFields(
        raw,
        patientName: '张三',
      );
      expect(cleaned.contains('张三'), isFalse);
      expect(cleaned.contains('13800138000'), isFalse);
      expect(cleaned.contains('朝阳区'), isFalse);
      expect(cleaned.contains('公众号'), isFalse);
      expect(cleaned.contains('WBC 11.5'), isTrue);
      expect(cleaned.contains('淋巴细胞百分比 18.2%'), isTrue);
    });

    test('fixes literal or corrupted newline artifacts after Chinese punctuation', () {
      const raw = '检验目的：PSA。n结果：TPSA 4.000\\n参考值：<4.0';
      final cleaned = PrivacyScrubber.stripIrrelevantReportFields(raw);
      expect(cleaned.contains('PSA。n结果'), isFalse);
      expect(cleaned.contains(r'\n'), isFalse);
      expect(cleaned.contains('结果：TPSA 4.000'), isTrue);
    });
  });

  group('PrivacyScrubber.compressImageBytesSync', () {
    test('resizes 2400x1200 image to 1600x800 JPEG', () {
      final large = img.Image(width: 2400, height: 1200);
      img.fill(large, color: img.ColorRgb8(240, 240, 240));
      final jpgBytes = Uint8List.fromList(img.encodeJpg(large, quality: 90));

      final compressed = PrivacyScrubber.compressImageBytesSync(jpgBytes);
      expect(compressed, isNotNull);

      final decoded = img.decodeImage(compressed!);
      expect(decoded, isNotNull);
      expect(decoded!.width, equals(1600));
      expect(decoded.height, equals(800));
    });

    test('draws high-contrast corner index badge without breaking dimensions', () {
      final imgSrc = img.Image(width: 800, height: 600);
      img.fill(imgSrc, color: img.ColorRgb8(245, 245, 245));
      final jpgBytes = Uint8List.fromList(img.encodeJpg(imgSrc, quality: 90));

      final stamped = PrivacyScrubber.compressImageBytesSync(
        jpgBytes,
        indexBadge: 3,
      );
      expect(stamped, isNotNull);

      final decoded = img.decodeImage(stamped!);
      expect(decoded, isNotNull);
      expect(decoded!.width, equals(800));
      expect(decoded.height, equals(600));
      final badgePixel = decoded.getPixel(18, 18);
      expect(badgePixel.r.toInt(), lessThan(80));
    });

    test('fixes missing multiplication sign before 10^9/L and 10^12/L units', () {
      const raw = '白细胞计数5.1910^9/L；红细胞计数4.5210^12/L';
      final cleaned = PrivacyScrubber.stripIrrelevantReportFields(raw);
      expect(cleaned, contains('5.19×10^9/L'));
      expect(cleaned, contains('4.52×10^12/L'));
    });

    test('preserves semicolon- and comma-separated lab values after patient name pair', () {
      const rawSemi = '患者姓名：张三；白细胞计数5.1910^9/L；中性粒细胞百分比64.3%';
      final cleanedSemi = PrivacyScrubber.stripIrrelevantReportFields(
        rawSemi,
        patientName: '张三',
      );
      expect(cleanedSemi.contains('张三'), isFalse);
      expect(cleanedSemi.contains('患者姓名'), isFalse);
      expect(cleanedSemi, contains('5.19×10^9/L'));
      expect(cleanedSemi, contains('64.3%'));

      const rawComma = '患者姓名：张三，WBC 5.19×10^9/L，CRP 12mg/L';
      final cleanedComma = PrivacyScrubber.stripIrrelevantReportFields(
        rawComma,
        patientName: '张三',
      );
      expect(cleanedComma, contains('WBC 5.19×10^9/L'));
      expect(cleanedComma, contains('CRP 12mg/L'));
    });

    test('computes deterministic SHA-256 bytes hash for duplicate photo interception', () {
      final bytesA = Uint8List.fromList([10, 20, 30, 40]);
      final bytesB = Uint8List.fromList([10, 20, 30, 40]);
      final bytesC = Uint8List.fromList([10, 20, 30, 41]);
      expect(
        PrivacyScrubber.computeBytesSha256(bytesA),
        equals(PrivacyScrubber.computeBytesSha256(bytesB)),
      );
      expect(
        PrivacyScrubber.computeBytesSha256(bytesA),
        isNot(equals(PrivacyScrubber.computeBytesSha256(bytesC))),
      );
    });
  });

  group('PrivacyScrubber.rotateImageBytes90CwSync', () {
    test('rotates 120x80 JPEG clockwise by 90 degrees to 80x120', () {
      final landscape = img.Image(width: 120, height: 80);
      img.fill(landscape, color: img.ColorRgb8(210, 220, 230));
      final jpgBytes = Uint8List.fromList(img.encodeJpg(landscape, quality: 90));

      final rotated = PrivacyScrubber.rotateImageBytes90CwSync(jpgBytes);
      expect(rotated, isNotNull);

      final decoded = img.decodeImage(rotated!);
      expect(decoded, isNotNull);
      expect(decoded!.width, equals(80));
      expect(decoded.height, equals(120));
    });
  });
}
