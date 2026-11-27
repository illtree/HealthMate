import '../models/health_profile.dart';
import '../models/health_record.dart';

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

  static final _docIdRegex = RegExp(
    r'(?:门诊号|住院号|病历号|处方号|检验号|报告单号|检查号|条码号)\s*[:：]?\s*([A-Za-z0-9\-]{5,24})',
  );

  static const _reportTitlePatterns = <(String, String)>[
    ('CT诊断报告', r'CT\s*(?:诊断|检查)?报告|CT平扫|CT增强|头颅CT|胸部CT|腹部CT'),
    ('DR诊断报告', r'DR\s*(?:诊断|检查)?报告|X线(?:诊断|检查)报告|胸片'),
    ('核磁共振(MRI)报告', r'MRI|磁共振(?:成像)?(?:诊断|检查)?报告'),
    ('超声(B超/彩超)报告', r'彩超|B超|超声(?:诊断|检查)报告'),
    ('心电图报告', r'心电图(?:诊断|检查)?报告|常规心电图'),
    ('血常规', r'血常规|血细胞分析'),
    ('尿常规', r'尿常规|尿液分析'),
    ('肝功能', r'肝功(?:能)?'),
    ('肾功能', r'肾功(?:能)?'),
    ('血脂检查', r'血脂(?:全套)?'),
    ('血糖检查', r'空腹血糖|糖化血红蛋白|血糖检测'),
    ('凝血功能', r'凝血(?:四项|功能)'),
    ('甲状腺功能', r'甲功|甲状腺功能'),
    ('出院小结', r'出院(?:小结|记录)'),
    ('门诊病历', r'门诊病历|门诊诊疗记录'),
    ('处方单', r'处方笺|门\(急\)诊处方|处方单|Rp\s*[:：]'),
    ('病理报告', r'病理(?:诊断)?报告'),
    ('胃肠镜报告', r'胃镜|肠镜'),
  ];

  /// 从报告 OCR 文本中提取报告/检查产生的日期
  static DateTime? extractEventTime(String rawText) {
    if (rawText.trim().isEmpty) return null;

    final labeledDateRegex = RegExp(
      r'(?:检查|报告|就诊|采样|开具|打印|申请|接诊|签发|检验|诊断)\s*(?:日期|时间)\s*[:：]?\s*'
      r'(20\d{2})\s*[-年/.]\s*(\d{1,2})\s*[-月/.]\s*(\d{1,2})(?:\s*日)?'
      r'(?:[ \t]+(\d{1,2})\s*[:：]\s*(\d{1,2}))?',
    );
    for (final m in labeledDateRegex.allMatches(rawText)) {
      final parsed = _parseMatchToDateTime(m);
      if (parsed != null) return parsed;
    }

    final lines = rawText.split(RegExp(r'[\r\n]+'));
    final headLines = lines.take(5).join(' ');
    final headDateRegex = RegExp(
      r'(20\d{2})\s*[-年/.]\s*(\d{1,2})\s*[-月/.]\s*(\d{1,2})(?:\s*日)?'
      r'(?:[ \t]+(\d{1,2})\s*[:：]\s*(\d{1,2}))?',
    );
    for (final m in headDateRegex.allMatches(headLines)) {
      final parsed = _parseMatchToDateTime(m);
      if (parsed != null) return parsed;
    }

    return null;
  }

  static DateTime? _parseMatchToDateTime(RegExpMatch m) {
    final year = int.tryParse(m.group(1)!);
    final month = int.tryParse(m.group(2)!);
    final day = int.tryParse(m.group(3)!);
    if (year == null || month == null || day == null) return null;
    if (year > DateTime.now().year + 1) return null;
    if (month < 1 || month > 12 || day < 1 || day > 31) return null;

    final hour = int.tryParse(m.group(4) ?? '') ?? 0;
    final minute = int.tryParse(m.group(5) ?? '') ?? 0;
    if (hour < 0 || hour > 23 || minute < 0 || minute > 59) return null;

    final dt = DateTime(year, month, day, hour, minute);
    if (dt.year != year || dt.month != month || dt.day != day) return null;
    return dt;
  }

  static final _headerNoiseRegex = RegExp(
    r'(?:姓名|患者姓名)\s*[:：]?\s*[\u4e00-\u9fa5·]{2,8}|'
    r'性别\s*[:：]?\s*[男女]|'
    r'患者类型\s*[:：]?\s*[\u4e00-\u9fa5]*|'
    r'年龄\s*[:：]?\s*\d+\s*岁?|'
    r'科室\s*[:：]?\s*[\u4e00-\u9fa5]+|'
    r'床号\s*[:：]?\s*[\w\-]*|'
    r'送检医师\s*[:：]?\s*[\u4e00-\u9fa5]+|'
    r'(?:报告|审核|操作)(?:医[师生]|者)\s*[:：]?\s*[\u4e00-\u9fa5]+',
  );

  /// 生成时间轴卡片的简洁标题（避免显示"姓名/性别/患者类型"等表头废话）
  static String buildTimelineTitle(HealthRecord record) {
    if (record.source != RecordSource.photo) {
      return record.summary.replaceAll(RegExp(r'\s+'), ' ').trim();
    }

    final text = record.content;
    String? detectedType;
    for (final (label, pattern) in _reportTitlePatterns) {
      if (RegExp(pattern, caseSensitive: false).hasMatch(text)) {
        detectedType = label;
        break;
      }
    }
    detectedType ??= record.typeLabel;

    final compact = text.replaceAll(RegExp(r'[\r\n]+'), '');
    final idMatch = _docIdRegex.firstMatch(compact);
    if (idMatch != null) {
      return '$detectedType · ${idMatch.group(1)!.toUpperCase()}';
    }

    final lines = text.split(RegExp(r'[\r\n]+'));
    for (final line in lines) {
      var cleaned = line.trim();
      if (cleaned.isEmpty) continue;
      cleaned = cleaned.replaceAll(_headerNoiseRegex, '').trim();
      if (RegExp(r'^[A-Za-z0-9/\-]+$').hasMatch(cleaned)) continue;
      if (cleaned.length < 2) continue;
      if (cleaned == detectedType) continue;
      if (cleaned.contains(detectedType)) {
        final rest = cleaned
            .replaceFirst(detectedType, '')
            .replaceAll(RegExp(r'(?:检验|检查|诊断)?报告单?'), '')
            .trim();
        if (rest.isEmpty) continue;
      }
      if (cleaned.isNotEmpty) {
        final display =
            cleaned.length > 20 ? '${cleaned.substring(0, 20)}…' : cleaned;
        return '$detectedType · $display';
      }
    }

    return detectedType;
  }

  /// 从证件 OCR 原文中提取姓名和出生日期（不保留身份证号）
  static IdCardParseResult parseIdCardOcr(String rawText) {
    if (rawText.trim().isEmpty) return const IdCardParseResult();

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

    for (final cond in _knownConditions) {
      int start = 0;
      while (true) {
        final idx = text.indexOf(cond, start);
        if (idx < 0) break;
        final prefix = text.substring(idx >= 6 ? idx - 6 : 0, idx);
        final negated = _negations.any((n) => prefix.contains(n));
        if (!negated) {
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

    if (foundNames.isEmpty) return [];

    final yearMatch = RegExp(
      r'(?:报告|检查|就诊|诊断)?(?:日期|时间)?\s*[:：]?\s*(20\d{2})\s*[-年/.]\s*\d{1,2}',
    ).firstMatch(text);
    final diagnosedYear = yearMatch?.group(1);

    final opinionMatch = RegExp(
      r'(?:诊断意见|影像诊断|影像学意见|印象|临床诊断|初步诊断)\s*[:：]\s*([^\r\n]{4,}(?:\r?\n[^\r\n]{2,}){0,2})',
    ).firstMatch(text);
    String? opinionNotes =
        opinionMatch?.group(1)?.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (opinionNotes != null && opinionNotes.length > 120) {
      opinionNotes = '${opinionNotes.substring(0, 120)}...';
    }

    return foundNames
        .map((n) => ChronicCondition(
              name: n,
              diagnosedYear: diagnosedYear,
              notes: opinionNotes,
            ))
        .toList();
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

      final cutIdx = [
        if (dosageMatch != null) dosageMatch.start,
        if (freqMatch != null) freqMatch.start,
      ].reduce((a, b) => a < b ? a : b);

      var medName = line.substring(0, cutIdx).trim();
      medName = medName
          .replaceFirst(
              RegExp(r'^(?:Rp[:：\s]*|\d+[\.、\)]\s*|[·•\-|｜\[\]【】]+\s*)'), '')
          .replaceAll(RegExp(r'[|｜]+$'), '')
          .trim();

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
