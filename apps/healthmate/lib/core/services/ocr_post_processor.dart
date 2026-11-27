import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// 单行 OCR 文本及其图像像素坐标（用于跨栏/乱序行重排）
class OcrTextLine {
  final String text;
  final double left;
  final double top;
  final double right;
  final double bottom;

  const OcrTextLine({
    required this.text,
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
  });

  double get centerY => (top + bottom) / 2;
  double get height => math.max(1.0, bottom - top);
}

/// 离线 OCR 预处理与后处理服务（纯本地运行，不依赖网络）
class OcrPostProcessor {
  static const List<(String, String)> _medicalTypoMap = [
    ('诊断薏见', '诊断意见'),
    ('诊断竟见', '诊断意见'),
    ('诊新意见', '诊断意见'),
    ('料别', '科别'),
    ('平打', '平扫'),
    ('轻廣', '轻度'),
    ('伴教化灶', '伴软化灶'),
    ('无備移', '无偏移'),
    ('无偏私', '无偏移'),
    ('脑治', '脑沟'),
    ('检査', '检查'),
    ('报告吋间', '报告时间'),
    ('检查吋间', '检查时间'),
    ('1.0Cm', '1.0cm'),
  ];

  /// 在后台 Isolate 对拍摄图片做方向校正、去阴影归一化与对比度拉升
  /// 返回临时增强文件路径（调用方识别后负责删除；原图保持不动）
  static Future<String?> preprocessForOcr(String sourcePath) async {
    try {
      final tempDir = await getTemporaryDirectory();
      final outPath = p.join(
        tempDir.path,
        'ocr_prep_${DateTime.now().millisecondsSinceEpoch}.jpg',
      );
      final ok = await Isolate.run(
        () => _processImageSync(sourcePath, outPath),
      );
      return ok ? outPath : null;
    } catch (_) {
      return null;
    }
  }

  static bool _processImageSync(String sourcePath, String outPath) {
    final bytes = File(sourcePath).readAsBytesSync();
    final decoded = img.decodeImage(bytes);
    if (decoded == null) return false;

    var working = img.bakeOrientation(decoded);
    final maxSide = math.max(working.width, working.height);
    if (maxSide > 2400) {
      if (working.width >= working.height) {
        working = img.copyResize(working, width: 2400);
      } else {
        working = img.copyResize(working, height: 2400);
      }
    }

    final gray = img.grayscale(working);
    final normalized = img.normalize(gray, min: 0, max: 255);
    final enhanced = img.contrast(normalized, contrast: 135);
    final encoded = img.encodeJpg(enhanced, quality: 95);
    File(outPath).writeAsBytesSync(encoded, flush: true);
    return true;
  }

  /// 按空间坐标将散乱的 OCR 行重排为“从上到下、同行从左到右”的自然阅读顺序
  static String composeLines(List<OcrTextLine> lines) {
    final valid = lines
        .where((l) => l.text.trim().isNotEmpty)
        .toList(growable: false);
    if (valid.isEmpty) return '';

    final sorted = List<OcrTextLine>.from(valid)
      ..sort((a, b) {
        final cyCmp = a.centerY.compareTo(b.centerY);
        if (cyCmp != 0) return cyCmp;
        return a.left.compareTo(b.left);
      });

    final rows = <List<OcrTextLine>>[];
    for (final line in sorted) {
      if (rows.isEmpty) {
        rows.add([line]);
        continue;
      }

      final currentRow = rows.last;
      final avgCenterY =
          currentRow.map((e) => e.centerY).reduce((a, b) => a + b) /
              currentRow.length;
      final avgHeight =
          currentRow.map((e) => e.height).reduce((a, b) => a + b) /
              currentRow.length;
      final tolerance = math.max(avgHeight, line.height) * 0.55;

      if ((line.centerY - avgCenterY).abs() <= tolerance) {
        currentRow.add(line);
      } else {
        rows.add([line]);
      }
    }

    final buffer = StringBuffer();
    for (var i = 0; i < rows.length; i++) {
      final row = rows[i]..sort((a, b) => a.left.compareTo(b.left));
      final lineBuffer = StringBuffer();
      for (var j = 0; j < row.length; j++) {
        final seg = row[j].text.trim();
        if (seg.isEmpty) continue;
        if (j > 0) {
          final prev = row[j - 1];
          final gap = row[j].left - prev.right;
          final refHeight = math.max(prev.height, row[j].height);
          lineBuffer.write(gap > refHeight * 0.35 ? ' ' : '');
        }
        lineBuffer.write(seg);
      }
      final rowText = lineBuffer.toString().trim();
      if (rowText.isNotEmpty) {
        if (buffer.isNotEmpty) buffer.writeln();
        buffer.write(rowText);
      }
    }

    return buffer.toString();
  }

  /// 修正医疗报告中高频出现的中文 OCR 错别字与格式噪音
  static String normalizeMedicalText(String rawText) {
    if (rawText.trim().isEmpty) return rawText;
    var text = rawText;
    for (final (wrong, right) in _medicalTypoMap) {
      text = text.replaceAll(wrong, right);
    }
    text = text
        .replaceAllMapped(
          RegExp(r'([:：])\s*\n(?=\s*[^\n]{1,24}(?:\n|$))'),
          (m) => '${m.group(1)} ',
        )
        .replaceAll(RegExp(r'[ \t]{2,}'), ' ');
    return text.trim();
  }
}
