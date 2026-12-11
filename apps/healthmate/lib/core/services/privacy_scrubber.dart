import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import '../models/health_record.dart';

/// 医疗文本隐私脱敏与图片后台安全缩放（无离线 OCR）
class PrivacyScrubber {
  static final _noisyPairRegex = RegExp(
    r'(?:患者姓名|患者性别|Patient\s*Name|Name|姓\s*名|性\s*别|年\s*龄|患者类型|病人号|门诊号|住院号|病历号|就诊号|检查号|样本号|条码号|流水号|标本编号|床号|现\s*住\s*址|家庭住址|通讯地址|住\s*址|工作\s*单位|单位名称?|邮\s*编|联系电话|电\s*话|手\s*机|手机号|Phone|Tel|Address|ID\s*No|身份证号|医保卡号|就诊卡号|卡号|申请医师|申请医生|送检医师|送检医生|检查技师|检验者|审核者|操作者|报告医师|Physician|Doctor|打印时间|Print\s*Time|预约方式)'
    r'\s*[:：]\s*(?:(?!(?:[\u4e00-\u9fa5A-Za-z]{2,10}\s*[:：]|[；;，,。\r\n])).)*',
    caseSensitive: false,
  );

  static final _hospitalPhraseRegex = RegExp(
    r'[（(]?[\u4e00-\u9fa5]{2,16}(?:附属|中心|人民|第[一二三四]|中医|妇幼|儿童|口腔|肿瘤)?(?:医院|卫生院|医学中心)[）)]?',
  );

  static final _phoneRegex = RegExp(r'\b1[3-9]\d{9}\b');

  static final _promoLineRegex = RegExp(
    r'(?:公众号|生活号|微信关注|官网预约|自助机预约|扫码看影像|仅供临床参考|本报告仅对|此报告仅对|预约方式\s*[:：])',
  );

  /// 剔除患者姓名、电话、住址、卡号、医生签名与医院广告页脚，保留核心检验/检查/诊断正文
  static String stripIrrelevantReportFields(
    String rawText, {
    String? patientName,
  }) {
    if (rawText.trim().isEmpty) return '';
    var text = rawText
        .replaceAll(r'\n', '\n')
        .replaceAllMapped(
          RegExp(r'([。；;，,：:])\s*n([\u4e00-\u9fa5])'),
          (m) => '${m.group(1)}\n${m.group(2)}',
        )
        .replaceAllMapped(
          RegExp(r'(\d(?:\.\d+)?)(10\^(?:9|12)/[lL])'),
          (m) => '${m.group(1)}×${m.group(2)}',
        );

    final cleanName = patientName?.trim() ?? '';
    if (cleanName.length >= 2 &&
        cleanName != '本人' &&
        cleanName.toLowerCase() != 'me') {
      text = text.replaceAll(cleanName, '');
    }

    final kept = <String>[];
    for (final rawLine in text.split(RegExp(r'[\r\n]+'))) {
      var line = rawLine.trim();
      if (line.isEmpty) continue;
      if (_promoLineRegex.hasMatch(line)) continue;

      line = line
          .replaceAll(_noisyPairRegex, ' ')
          .replaceAll(_phoneRegex, ' ')
          .replaceAll(_hospitalPhraseRegex, ' ')
          .replaceAllMapped(
            RegExp(r'([；;，,])\s*[；;，,]+'),
            (m) => m.group(1)!,
          )
          .replaceAll(RegExp(r'^[；;，,。、\s]+'), '')
          .replaceAll(RegExp(r'[ \t]{2,}'), ' ')
          .trim();

      if (line.isEmpty ||
          RegExp(r'^[()（）\s·、:：；;,，。\-]+$').hasMatch(line)) {
        continue;
      }
      kept.add(line);
    }

    return kept.join('\n').trim();
  }

  /// 同步压缩图片字节至最长边 <= 1600px JPEG；多图发送给 AI 时可选择在临时副本左上角绘制 P0/P1 编号角标
  static Uint8List? compressImageBytesSync(
    Uint8List bytes, {
    int? indexBadge,
  }) {
    final decoded = img.decodeImage(bytes);
    if (decoded == null) return null;
    var oriented = img.bakeOrientation(decoded);
    final maxSide = math.max(oriented.width, oriented.height);
    if (maxSide > 1600) {
      if (oriented.width >= oriented.height) {
        oriented = img.copyResize(
          oriented,
          width: 1600,
          interpolation: img.Interpolation.linear,
        );
      } else {
        oriented = img.copyResize(
          oriented,
          height: 1600,
          interpolation: img.Interpolation.linear,
        );
      }
    }
    if (indexBadge != null &&
        indexBadge >= 0 &&
        oriented.width >= 160 &&
        oriented.height >= 120) {
      final label = 'P$indexBadge';
      final badgeW = math.min(oriented.width - 24, label.length * 32 + 28);
      final badgeH = math.min(oriented.height - 24, 68);
      img.fillRect(
        oriented,
        x1: 12,
        y1: 12,
        x2: 12 + badgeW,
        y2: 12 + badgeH,
        color: img.ColorRgb8(17, 24, 39),
      );
      img.drawString(
        oriented,
        label,
        font: img.arial48,
        x: 22,
        y: 20,
        color: img.ColorRgb8(255, 255, 255),
      );
    }
    return Uint8List.fromList(img.encodeJpg(oriented, quality: 85));
  }

  /// 在后台 Isolate 读取并压缩单张照片，避免阻塞 UI 主线程
  static Future<Uint8List?> resizePhotoForAiIsolate(
    String filePath, {
    int? indexBadge,
  }) async {
    try {
      return await Isolate.run(() {
        final file = File(filePath);
        if (!file.existsSync()) return null;
        final bytes = file.readAsBytesSync();
        return compressImageBytesSync(bytes, indexBadge: indexBadge);
      });
    } catch (_) {
      return null;
    }
  }

  /// 顺时针旋转图片字节 90 度（先烘焙 EXIF 方向），返回新编码 JPEG
  static Uint8List? rotateImageBytes90CwSync(Uint8List bytes) {
    final decoded = img.decodeImage(bytes);
    if (decoded == null) return null;
    final oriented = img.bakeOrientation(decoded);
    final rotated = img.copyRotate(oriented, angle: 90);
    return Uint8List.fromList(img.encodeJpg(rotated, quality: 90));
  }

  /// 在后台 Isolate 将照片顺时针旋转 90° 并写入新的文件路径（不覆盖原路径，避免 Image.file 缓存不刷新）
  static Future<bool> rotatePhotoToNewFileIsolate(
    String srcPath,
    String destPath,
  ) async {
    try {
      return await Isolate.run(() {
        final src = File(srcPath);
        if (!src.existsSync()) return false;
        final rotated = rotateImageBytes90CwSync(src.readAsBytesSync());
        if (rotated == null || rotated.isEmpty) return false;
        final dest = File(destPath);
        if (!dest.parent.existsSync()) {
          dest.parent.createSync(recursive: true);
        }
        dest.writeAsBytesSync(rotated, flush: true);
        return true;
      });
    } catch (_) {
      return false;
    }
  }

  /// 多图发给外部 AI 前，在临时目录生成带 P0/P1... 左上角编号的压缩副本（绝不改动档案原图）
  static Future<List<String>> prepareIndexedShareFilesIsolate(
    List<String> filePaths, {
    required String tempDirPath,
  }) async {
    if (filePaths.length <= 1) return filePaths;
    try {
      return await Isolate.run(() {
        final ts = DateTime.now().millisecondsSinceEpoch;
        final shareDir = Directory(p.join(tempDirPath, 'hm_share_$ts'));
        if (!shareDir.existsSync()) {
          shareDir.createSync(recursive: true);
        }
        final out = <String>[];
        for (var i = 0; i < filePaths.length; i++) {
          final srcPath = filePaths[i];
          try {
            final srcFile = File(srcPath);
            if (!srcFile.existsSync()) {
              out.add(srcPath);
              continue;
            }
            final compressed = compressImageBytesSync(
              srcFile.readAsBytesSync(),
              indexBadge: i,
            );
            if (compressed == null) {
              out.add(srcPath);
              continue;
            }
            final dest = File(
              p.join(shareDir.path, 'P${i.toString().padLeft(2, '0')}.jpg'),
            );
            dest.writeAsBytesSync(compressed);
            out.add(dest.path);
          } catch (_) {
            out.add(srcPath);
          }
        }
        return out;
      });
    } catch (_) {
      return filePaths;
    }
  }

  /// 计算原始图片字节的 SHA-256 哈希，用于识图前零消耗拦重
  static String computeBytesSha256(Uint8List bytes) {
    return sha256.convert(bytes).toString();
  }

  /// 异步计算单个本地图片文件的 SHA-256 哈希
  static Future<String?> computeFileSha256(String filePath) async {
    try {
      final file = File(filePath);
      if (!await file.exists()) return null;
      final bytes = await file.readAsBytes();
      return sha256.convert(bytes).toString();
    } catch (_) {
      return null;
    }
  }

  /// 批量计算文件列表的 SHA-256（去重保序）
  static Future<List<String>> computeFilesSha256(List<String> filePaths) async {
    final hashes = <String>[];
    final seen = <String>{};
    for (final path in filePaths) {
      final h = await computeFileSha256(path);
      if (h != null && seen.add(h)) {
        hashes.add(h);
      }
    }
    return hashes;
  }

  /// 收集已有非删除记录中的原图 SHA-256 集合（优先读取缓存哈希，旧记录回算现存文件）
  static Future<Set<String>> collectArchivedPhotoHashes(
    List<HealthRecord> records, {
    Set<String> ignoreRecordIds = const {},
  }) async {
    final hashes = <String>{};
    for (final r in records) {
      if (r.isDeleted || ignoreRecordIds.contains(r.id)) continue;
      final stored = r.photoHashes;
      if (stored.isNotEmpty) {
        hashes.addAll(stored);
      } else {
        for (final path in r.photoPaths) {
          final h = await computeFileSha256(path);
          if (h != null) hashes.add(h);
        }
      }
    }
    return hashes;
  }
}
