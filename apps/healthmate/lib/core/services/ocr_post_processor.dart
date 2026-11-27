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

  static final _noisyPairRegex = RegExp(
    r'(?:患者姓名|姓名|性别|年龄|患者类型|病人号|门诊号|住院号|病历号|就诊号|检查号|样本号|条码号|流水号|标本编号|标本类型|床号|状态|申请医师|申请医生|送检医师|送检医生|检查技师|检验者|审核者|操作者|报告医师|设备型号|收费类别|费别)'
    r'\s*[:：]\s*(?:(?!(?:[\u4e00-\u9fa5A-Za-z]{2,6}\s*[:：])).)*',
  );

  static final _secondaryTimePairRegex = RegExp(
    r'(?:采样|接收|核收|申请|打印)\s*(?:日期|时间)'
    r'\s*[:：]\s*(?:(?!(?:[\u4e00-\u9fa5A-Za-z]{2,6}\s*[:：])).)*',
  );

  static final _hospitalPhraseRegex = RegExp(
    r'[（(]?[\u4e00-\u9fa5]{2,16}(?:附属|中心|人民|第[一二三四]|中医|妇幼|儿童|口腔|肿瘤)?(?:医院|卫生院|医学中心)[）)]?',
  );

  static final _englishHeaderRegex = RegExp(
    r'^(?=.*(?:Hospital|University|Medical\s+Center|Municipal)).*$',
    caseSensitive: false,
  );

  static final _footerBoilerplateRegex = RegExp(
    r'(?:标本保留[^\s，。,；;]*|扫码看影像|仅供临床参考|本报告仅对[^\n]*负责|此报告仅对[^\n]*负责|[^\s]*检查结果互认单位|[全国辽京沪粤浙苏鲁川鄂湘闽皖赣冀晋蒙桂琼渝贵云藏陕甘青宁]{1,2}HR\b)',
  );

  /// 去除报告中的医院抬头、患者个人隐私/编号、医生签名与页脚废话，
  /// 仅保留检查名称、科室/诊断、核心检查结果与报告时间（原图另行完整保存）。
  static String stripIrrelevantReportFields(String rawText) {
    if (rawText.trim().isEmpty) return rawText;

    final hasPrimaryReportTime = RegExp(
      r'(?:报告|检查|就诊|诊断)\s*(?:日期|时间)',
    ).hasMatch(rawText);

    final keptLines = <String>[];
    for (final rawLine in rawText.split(RegExp(r'[\r\n]+'))) {
      var line = rawLine.trim();
      if (line.isEmpty) continue;
      if (_englishHeaderRegex.hasMatch(line)) continue;
      if (RegExp(r'^[A-Za-z]{2,8}/[A-Za-z0-9\-/]{3,}$').hasMatch(line)) {
        continue;
      }

      line = line
          .replaceAll(_noisyPairRegex, ' ')
          .replaceAll(_hospitalPhraseRegex, ' ')
          .replaceAll(_footerBoilerplateRegex, ' ');

      if (hasPrimaryReportTime) {
        line = line.replaceAll(_secondaryTimePairRegex, ' ');
      }

      line = line
          .replaceAll(RegExp(r'\s+(?:门诊|住院|急诊)$'), '')
          .replaceAll(RegExp(r'^(?:门诊|住院|急诊)$'), '')
          .replaceAll(RegExp(r'[ \t]{2,}'), ' ')
          .trim();

      if (line.isEmpty || RegExp(r'^[()（）\s·、:：\-]+$').hasMatch(line)) {
        continue;
      }
      keptLines.add(line);
    }

    final result = keptLines.join('\n').trim();
    return result.isEmpty ? rawText.trim() : result;
  }
}
