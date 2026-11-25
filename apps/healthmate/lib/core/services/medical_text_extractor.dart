import '../models/health_profile.dart';

/// 证件（身份证/医保卡）OCR 解析结果
/// 注意：出于隐私与脱敏原则，绝不返回或存储身份证号原文
class IdCardParseResult {
  final String? name;
  final DateTime? birthDate;

  const IdCardParseResult({this.name, this.birthDate});

  bool get hasAny => name != null || birthDate != null;
}

/// 报告/医嘱/处方自动提取结果
class ExtractedMedicalInfo {
  final List<String> allergies;
  final List<ChronicCondition> conditions;
  final List<Medication> medications;

  const ExtractedMedicalInfo({
    this.allergies = const [],
    this.conditions = const [],
    this.medications = const [],
  });

  bool get isEmpty =>
      allergies.isEmpty && conditions.isEmpty && medications.isEmpty;

  bool get isNotEmpty => !isEmpty;
}

/// 本地医疗与证件文本解析器（纯离线，无网络请求）
class MedicalTextExtractor {
  static final _idNumberRegex = RegExp(
    r'[1-9]\d{5}(19\d{2}|20\d{2})(0[1-9]|1[0-2])(0[1-9]|[12]\d|3[01])\d{3}[\dXx]',
  );

  static const _knownConditions = [
    '高血压',
    '2型糖尿病',
    '1型糖尿病',
    '糖尿病',
    '冠心病',
    '高脂血症',
    '高血脂',
    '高尿酸血症',
    '痛风',
    '慢性支气管炎',
    '支气管哮喘',
    '哮喘',
    '慢阻肺',
    '骨质疏松',
    '脑梗死',
    '脑卒中',
    '慢性肾病',
    '慢性胃炎',
    '心房颤动',
    '房颤',
    '心力衰竭',
    '甲状腺功能减退',
    '甲减',
    '甲亢',
    '脂肪肝',
    '类风湿关节炎',
    '帕金森病',
    '阿尔茨海默病',
  ];

  static const _negations = ['无', '否认', '未见', '不详', '无明显', '排除', '非'];

  /// 从证件 OCR 原文中提取姓名和出生日期（不保留身份证号）
  static IdCardParseResult parseIdCardOcr(String rawText) {
    if (rawText.trim().isEmpty) return const IdCardParseResult();

    // 1. 尝试提取 18 位身份证号中的出生日期（先去除空格/换行干扰）
    DateTime? birthDate;
    final compact = rawText.replaceAll(RegExp(r'[\s\-]'), '');
    final idMatch = _idNumberRegex.firstMatch(compact);
    if (idMatch != null) {
      final year = int.tryParse(idMatch.group(1)!);
      final month = int.tryParse(idMatch.group(2)!);
      final day = int.tryParse(idMatch.group(3)!);
      if (year != null && month != null && day != null) {
        birthDate = DateTime(year, month, day);
      }
    } else {
      // 兜底：匹配“出生 1958年6月15日”或“1958-06-15”
      final birthMatch = RegExp(
        r'(19\d{2}|20\d{2})\s*[年\-/\.]\s*(\d{1,2})\s*[月\-/\.]\s*(\d{1,2})\s*日?',
      ).firstMatch(rawText);
      if (birthMatch != null) {
        final year = int.tryParse(birthMatch.group(1)!);
        final month = int.tryParse(birthMatch.group(2)!);
        final day = int.tryParse(birthMatch.group(3)!);
        if (year != null &&
            month != null &&
            day != null &&
            month >= 1 &&
            month <= 12 &&
            day >= 1 &&
            day <= 31) {
          birthDate = DateTime(year, month, day);
        }
      }
    }

    // 2. 提取姓名
    String? name;
    final nameMatch = RegExp(
      r'姓\s*名\s*[:：]?\s*([\u4e00-\u9fa5·]{2,8})',
    ).firstMatch(rawText);
    if (nameMatch != null) {
      final candidate = nameMatch.group(1)!.trim();
      if (candidate != '性别' && candidate != '民族') {
        name = candidate;
      }
    }

    return IdCardParseResult(name: name, birthDate: birthDate);
  }

  /// 从化验单、病历、处方单 OCR 文本中提取过敏史、慢性病与当前用药
  static ExtractedMedicalInfo extractMedicalInfo(String rawText) {
    if (rawText.trim().isEmpty) return const ExtractedMedicalInfo();

    final allergies = _extractAllergies(rawText);
    final conditions = _extractConditions(rawText);
    final medications = _extractMedications(rawText);

    return ExtractedMedicalInfo(
      allergies: allergies,
      conditions: conditions,
      medications: medications,
    );
  }

  static List<String> _extractAllergies(String text) {
    final result = <String>{};

    // 模式1：过敏史：青霉素、磺胺
    final historyMatches = RegExp(
      r'(?:药物|食物)?过敏史\s*[:：]\s*([^\n。；;]+)',
    ).allMatches(text);
    for (final m in historyMatches) {
      final raw = m.group(1)!.trim();
      if (_isNegatedValue(raw)) continue;
      for (final part in raw.split(RegExp(r'[、,，/\s]+'))) {
        final clean = part.trim();
        if (clean.length >= 2 && !_isNegatedValue(clean)) {
          result.add(clean);
        }
      }
    }

    // 模式2：对XX过敏
    final directMatches = RegExp(
      r'对\s*([\u4e00-\u9fa5A-Za-z0-9]{2,12})\s*过敏',
    ).allMatches(text);
    for (final m in directMatches) {
      final idx = m.start;
      final prefix = text.substring(idx >= 4 ? idx - 4 : 0, idx);
      if (_negations.any((n) => prefix.contains(n))) continue;
      result.add(m.group(1)!.trim());
    }

    return result.toList();
  }

  static List<ChronicCondition> _extractConditions(String text) {
    final foundNames = <String>{};

    // 1. 匹配常见慢性病词库（带否定词过滤，如“否认高血压”）
    for (final cond in _knownConditions) {
      int start = 0;
      while (true) {
        final idx = text.indexOf(cond, start);
        if (idx < 0) break;
        final prefix = text.substring(idx >= 6 ? idx - 6 : 0, idx);
        final negated = _negations.any((n) => prefix.contains(n));
        if (!negated) {
          // 避免“2型糖尿病”和“糖尿病”同时命中重复添加
          if (cond == '糖尿病' &&
              (foundNames.contains('2型糖尿病') || foundNames.contains('1型糖尿病'))) {
            break;
          }
          if (cond == '房颤' && foundNames.contains('心房颤动')) break;
          foundNames.add(cond);
          break;
        }
        start = idx + cond.length;
      }
    }

    return foundNames.map((n) => ChronicCondition(name: n)).toList();
  }

  static List<Medication> _extractMedications(String text) {
    final meds = <Medication>[];
    final seenNames = <String>{};

    final lines = text.split(RegExp(r'[\r\n]+'));
    final dosageRegex = RegExp(
      r'(\d+(?:\.\d+)?\s*(?:mg|g|ug|μg|ml|IU|毫克|克|片|粒|袋|支))',
      caseSensitive: false,
    );
    final freqRegex = RegExp(
      r'(每[日天]\s*[一二三四两1-4]\s*次|一天\s*[一二三四两1-4]\s*次|早晚各一次|睡前一次|qd|bid|tid|qid|qn)',
      caseSensitive: false,
    );

    for (final rawLine in lines) {
      final line = rawLine.trim();
      if (line.length < 4 || line.length > 80) continue;

      final dosageMatch = dosageRegex.firstMatch(line);
      final freqMatch = freqRegex.firstMatch(line);
      if (dosageMatch == null && freqMatch == null) continue;

      // 药名通常在剂量或频次前面
      final cutIdx = [
        if (dosageMatch != null) dosageMatch.start,
        if (freqMatch != null) freqMatch.start,
      ].reduce((a, b) => a < b ? a : b);

      var medName = line.substring(0, cutIdx).trim();
      // 去除序号前缀与表格竖线等符号如 "1."、"Rp:"、"·"、"|"
      medName = medName
          .replaceFirst(RegExp(r'^(?:Rp[:：\s]*|\d+[\.、\)]\s*|[·•\-|｜\[\]【】]+\s*)'), '')
          .replaceAll(RegExp(r'[|｜]+$'), '')
          .trim();

      // 过滤非药名行（如纯数字、检验指标参考值“空腹血糖 6.1 mmol/L”）
      if (medName.length < 2 ||
          medName.length > 20 ||
          RegExp(r'^\d+$').hasMatch(medName) ||
          medName.contains('参考') ||
          medName.contains('检验') ||
          medName.contains('结果')) {
        continue;
      }

      if (seenNames.add(medName)) {
        meds.add(Medication.create(
          name: medName,
          dosage: dosageMatch?.group(1)?.trim(),
          frequency: freqMatch?.group(1)?.trim(),
        ));
      }
    }

    return meds;
  }

  static bool _isNegatedValue(String value) {
    return _negations.any((n) => value == n || value.startsWith(n));
  }
}
