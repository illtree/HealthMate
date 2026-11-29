import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// 单行 OCR 文本及其图像像素坐标（用于跨栏/乱序行重排与分块去重）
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
  double get width => math.max(1.0, right - left);
  double get height => math.max(1.0, bottom - top);
}

/// 竖向重叠分块图像（防止整张 A4 纸被识别引擎过度缩图而失真）
class OcrTile {
  final String path;
  final double offsetY;

  const OcrTile({
    required this.path,
    required this.offsetY,
  });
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
    ('表达尚町', '表达尚可'),
    ('表达尚川', '表达尚可'),
    ('语言交流尚町', '语言交流尚可'),
    ('有逻辑件', '有逻辑性'),
    ('逻辑件', '逻辑性'),
    ('上诉:', '主诉:'),
    ('上诉：', '主诉：'),
    ('出现驾人', '出现骂人'),
    ('主诉:驾人', '主诉:骂人'),
    ('主诉：驾人', '主诉：骂人'),
    ('语言美次', '语言每次'),
    ('美次还有', '每次还有'),
    ('无肢休', '无肢体'),
    ('肢休麻木', '肢体麻木'),
    ('肢休', '肢体'),
    ('无有视', '无复视'),
    ('只服', '口服'),
    ('曰1次', '日1次'),
    ('曰2次', '日2次'),
    ('曰3次', '日3次'),
    ('高胆固醉', '高胆固醇'),
    ('半脱氨酸', '半胱氨酸'),
    ('退行性改交', '退行性改变'),
    ('還行性改变', '退行性改变'),
    ('可疑骨拆', '可疑骨折'),
    ('可疑骨护', '可疑骨折'),
    ('脑模塞', '脑梗塞'),
    ('24小时不高人', '24小时不离人'),
  ];

  /// 在后台 Isolate 对拍摄图片做方向校正与局部光照均衡增强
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

  /// 对大图做均光去阴影后，按高度拆分为 1~3 个带重叠区的横向条带文件，
  /// 让离线识别引擎看清密排 A4 纸上的小字
  static Future<List<OcrTile>> prepareOcrTiles(String sourcePath) async {
    try {
      final tempDir = await getTemporaryDirectory();
      final stamp = DateTime.now().millisecondsSinceEpoch;
      final rawResults = await Isolate.run(
        () => _prepareTilesSync(sourcePath, tempDir.path, stamp),
      );
      return rawResults
          .map((e) => OcrTile(path: e.$1, offsetY: e.$2))
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  static img.Image _buildEnhancedGrayscale(img.Image decoded) {
    var working = img.bakeOrientation(decoded);
    final maxSide = math.max(working.width, working.height);
    if (maxSide > 2800) {
      if (working.width >= working.height) {
        working = img.copyResize(working, width: 2800);
      } else {
        working = img.copyResize(working, height: 2800);
      }
    }

    final gray = img.grayscale(working);
    final w = gray.width;
    final h = gray.height;

    final smallW = math.max(24, (w / 24).round());
    final smallH = math.max(24, (h / 24).round());
    final downsampled = img.copyResize(
      gray,
      width: smallW,
      height: smallH,
      interpolation: img.Interpolation.linear,
    );
    final blurredBg = img.gaussianBlur(downsampled, radius: 2);
    final bgFull = img.copyResize(
      blurredBg,
      width: w,
      height: h,
      interpolation: img.Interpolation.linear,
    );

    final out = img.Image(width: w, height: h);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final fg = gray.getPixel(x, y).r.toDouble();
        final bgVal = bgFull.getPixel(x, y).r.toDouble();
        final ratio = fg / math.max(32.0, bgVal);
        int mapped;
        if (ratio >= 0.92) {
          mapped = 255;
        } else if (ratio <= 0.35) {
          mapped = 0;
        } else {
          mapped = (((ratio - 0.35) / 0.57) * 255.0).round().clamp(0, 255);
        }
        out.setPixelRgb(x, y, mapped, mapped, mapped);
      }
    }
    return out;
  }

  static bool _processImageSync(String sourcePath, String outPath) {
    final bytes = File(sourcePath).readAsBytesSync();
    final decoded = img.decodeImage(bytes);
    if (decoded == null) return false;

    final enhanced = _buildEnhancedGrayscale(decoded);
    final encoded = img.encodeJpg(enhanced, quality: 95);
    File(outPath).writeAsBytesSync(encoded, flush: true);
    return true;
  }

  static List<(String, double)> _prepareTilesSync(
    String sourcePath,
    String tempDirPath,
    int stamp,
  ) {
    final bytes = File(sourcePath).readAsBytesSync();
    final decoded = img.decodeImage(bytes);
    if (decoded == null) return const [];

    final enhanced = _buildEnhancedGrayscale(decoded);
    final w = enhanced.width;
    final h = enhanced.height;

    final bands = <(int, int)>[];
    if (h <= 1500) {
      bands.add((0, h));
    } else if (h <= 2200) {
      final h1 = (h * 0.56).round();
      final y2 = (h * 0.44).round();
      bands.add((0, h1));
      bands.add((y2, h - y2));
    } else {
      final h1 = (h * 0.42).round();
      final y2 = (h * 0.34).round();
      final h2 = (h * 0.38).round();
      final y3 = (h * 0.64).round();
      bands.add((0, h1));
      bands.add((y2, math.min(h2, h - y2)));
      bands.add((y3, h - y3));
    }

    final tiles = <(String, double)>[];
    for (var i = 0; i < bands.length; i++) {
      final (y, cropH) = bands[i];
      final tileImg = bands.length == 1
          ? enhanced
          : img.copyCrop(enhanced, x: 0, y: y, width: w, height: cropH);
      final tilePath = p.join(tempDirPath, 'ocr_tile_${stamp}_$i.jpg');
      File(tilePath).writeAsBytesSync(
        img.encodeJpg(tileImg, quality: 95),
        flush: true,
      );
      tiles.add((tilePath, y.toDouble()));
    }
    return tiles;
  }

  /// 对重叠分块识别得到的文本行按空间重叠关系去重（同栏重叠保留更完整的一行，不误合并左右多栏）
  static List<OcrTextLine> deduplicateLines(List<OcrTextLine> lines) {
    final valid = lines
        .where((l) => l.text.trim().isNotEmpty)
        .toList(growable: false);
    if (valid.length <= 1) return valid;

    final kept = <OcrTextLine>[];
    for (final candidate in valid) {
      var merged = false;
      for (var i = 0; i < kept.length; i++) {
        final existing = kept[i];
        final yTolerance = math.max(existing.height, candidate.height) * 0.65;
        if ((existing.centerY - candidate.centerY).abs() > yTolerance) {
          continue;
        }

        final overlapLeft = math.max(existing.left, candidate.left);
        final overlapRight = math.min(existing.right, candidate.right);
        final horizOverlap = overlapRight - overlapLeft;
        final minWidth = math.min(existing.width, candidate.width);
        if (horizOverlap <= minWidth * 0.35) {
          continue;
        }

        final candText = candidate.text.trim();
        final existText = existing.text.trim();
        if (candText.length > existText.length) {
          kept[i] = candidate;
        }
        merged = true;
        break;
      }
      if (!merged) {
        kept.add(candidate);
      }
    }
    return kept;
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
          RegExp(r'科\s+室\s*([:：])'),
          (m) => '科室${m.group(1)}',
        )
        .replaceAllMapped(
          RegExp(r'([:：])\s*\n(?=\s*[^\n]{1,24}(?:\n|$))'),
          (m) => '${m.group(1)} ',
        )
        .replaceAll(RegExp(r'[ \t]{2,}'), ' ');
    return text.trim();
  }

  static final _noisyPairRegex = RegExp(
    r'(?:患者姓名|患者性别|姓\s*名|性\s*别|年\s*龄|患者类型|病人号|门诊号|住院号|病历号|就诊号|检查号|样本号|条码号|流水号|标本编号|标本类型|床号|状态|现\s*住\s*址|家庭住址|通讯地址|住\s*址|工作\s*单位|单位名称?|邮\s*编|职\s*业|民\s*族|婚\s*姻|婚\s*况|籍\s*贯|联系电话|电\s*话|手\s*机|手机号|身份证号|医保卡号|医保类型|就诊卡号|卡号|联系人|申请医师|申请医生|送检医师|送检医生|检查技师|检验者|审核者|操作者|报告医师|设备型号|收费类别|费别)'
    r'\s*[:：]\s*(?:(?!(?:[\u4e00-\u9fa5A-Za-z]{2,8}\s*[:：])).)*',
  );

  static final _emptyNoisyLabelRegex = RegExp(
    r'(?:^|\s+)(?:现\s*住\s*址|家庭住址|通讯地址|住\s*址|工作\s*单位|单位名称|联系电话|电\s*话|手\s*机|性\s*别|姓\s*名|年\s*龄)\s*[:：]?(?=\s|$)',
  );

  static final _secondaryTimePairRegex = RegExp(
    r'(?:采样|接收|核收|申请|打印)\s*(?:日期|时间)'
    r'\s*[:：]\s*(?:(?!(?:[\u4e00-\u9fa5A-Za-z]{2,8}\s*[:：])).)*',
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

  static final _appointmentBlockStartRegex = RegExp(
    r'(?:^|\s)预约(?:挂号)?方式\s*[:：]?',
  );

  static final _appointmentChannelRegex = RegExp(
    r'(?:官网|114|手机\s*APP|微信平台|自助机|电话|挂号)预约?|^(?:\d+[、.)]?\s*)?(?:预约|8\d{6,}|\d{3,4}-\d{7,8})',
  );

  static final _promoFooterLineRegex = RegExp(
    r'(?:公众号|生活号|(?:支付|付)宝生活|中医洗言网|医院(?:官|洗)网|健康大连|微信平台预约|(?:官网|114|手机\s*APP|电话|自助机)预约)',
  );

  /// 去除报告中的医院抬头、患者个人隐私/编号、医生签名与预约/公众号页脚废话，
  /// 仅保留检查名称、科室/诊断、核心检查结果与报告时间（原图另行完整保存）。
  static String stripIrrelevantReportFields(String rawText) {
    if (rawText.trim().isEmpty) return rawText;

    final normalizedInput = normalizeMedicalText(rawText);
    final hasPrimaryReportTime = RegExp(
      r'(?:报告|检查|就诊|诊断)\s*(?:日期|时间)',
    ).hasMatch(normalizedInput);

    final keptLines = <String>[];
    var inAppointmentBlock = false;
    for (final rawLine in normalizedInput.split(RegExp(r'[\r\n]+'))) {
      var line = rawLine.trim();
      if (line.isEmpty) continue;
      final apptMatch = _appointmentBlockStartRegex.firstMatch(line);
      if (apptMatch != null) {
        inAppointmentBlock = true;
        final prefix = line.substring(0, apptMatch.start).trim();
        if (prefix.isEmpty) continue;
        line = prefix;
      } else if (inAppointmentBlock) {
        if (_appointmentChannelRegex.hasMatch(line) ||
            RegExp(r'^[\d、.\s/]+$').hasMatch(line)) {
          continue;
        }
        inAppointmentBlock = false;
      }
      if (_promoFooterLineRegex.hasMatch(line)) continue;
      if (_englishHeaderRegex.hasMatch(line)) continue;
      if (RegExp(r'^[A-Za-z]{2,8}/[A-Za-z0-9\-/]{3,}$').hasMatch(line)) {
        continue;
      }

      line = line
          .replaceAll(_noisyPairRegex, ' ')
          .replaceAll(_emptyNoisyLabelRegex, ' ')
          .replaceAll(_hospitalPhraseRegex, ' ')
          .replaceAll(_footerBoilerplateRegex, ' ');

      if (hasPrimaryReportTime) {
        line = line.replaceAll(_secondaryTimePairRegex, ' ');
      }

      line = line
          .replaceAll(RegExp(r'\s+(?:门诊|住院)病历(?=\s|$)'), '')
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
    return result.isEmpty ? normalizedInput.trim() : result;
  }
}
