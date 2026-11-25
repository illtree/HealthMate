import '../models/health_record.dart';

/// 重复记录检测结果
class DuplicateMatch {
  final HealthRecord existing;
  final String reason;

  const DuplicateMatch({required this.existing, required this.reason});
}

/// 拍照/OCR 记录重复检测器（纯本地计算）
class DuplicateDetector {
  static final _docIdRegex = RegExp(
    r'(?:门诊号|住院号|病历号|处方号|检验号|报告单号|检查号|条码号)\s*[:：]?\s*([A-Za-z0-9\-]{5,24})',
  );

  /// 在已有记录中查找疑似重复项（匹配相同单据号，或文字相似度 >= 70%）
  static DuplicateMatch? findDuplicate(
    String newContent,
    List<HealthRecord> existingRecords,
  ) {
    final normalizedNew = _normalize(newContent);
    if (normalizedNew.length < 6) return null;

    final newDocIds = _extractDocIds(newContent);

    for (final record in existingRecords) {
      if (record.isDeleted) continue;

      // 1. 单据号匹配（如门诊号 HCO8343363）
      if (newDocIds.isNotEmpty) {
        final oldDocIds = _extractDocIds(record.content);
        final shared = newDocIds.intersection(oldDocIds);
        if (shared.isNotEmpty) {
          return DuplicateMatch(
            existing: record,
            reason: '检测到相同的单据号：${shared.first}',
          );
        }
      }

      // 2. 文本 2-gram 相似度匹配
      final normalizedOld = _normalize(record.content);
      if (normalizedOld.length < 6) continue;
      final sim = _diceSimilarity(normalizedNew, normalizedOld);
      if (sim >= 0.70) {
        final pct = (sim * 100).round();
        return DuplicateMatch(
          existing: record,
          reason: '与已有记录文字内容高度相似（约 $pct%）',
        );
      }
    }

    return null;
  }

  static Set<String> _extractDocIds(String text) {
    final compact = text.replaceAll(RegExp(r'[\r\n]+'), '');
    return _docIdRegex
        .allMatches(compact)
        .map((m) => m.group(1)!.toUpperCase())
        .toSet();
  }

  static String _normalize(String text) {
    return text
        .replaceAll(RegExp(r'[\s\p{P}\p{S}]+', unicode: true), '')
        .toLowerCase();
  }

  /// Sorensen-Dice 2-gram 相似度（0.0 ~ 1.0）
  static double _diceSimilarity(String a, String b) {
    if (a == b) return 1.0;
    if (a.length < 2 || b.length < 2) return 0.0;

    final bigramsA = <String>{};
    for (int i = 0; i < a.length - 1; i++) {
      bigramsA.add(a.substring(i, i + 2));
    }
    final bigramsB = <String>{};
    for (int i = 0; i < b.length - 1; i++) {
      bigramsB.add(b.substring(i, i + 2));
    }

    final intersection = bigramsA.intersection(bigramsB).length;
    return (2.0 * intersection) / (bigramsA.length + bigramsB.length);
  }
}
