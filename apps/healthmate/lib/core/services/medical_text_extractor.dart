import '../models/health_profile.dart';
import '../models/health_record.dart';

/// 证件（身份证/医保卡）OCR 解析结果
/// 注意：出于隐私与脱敏原则，绝不返回或存储身份证号原文
class IdCardParseResult {
  final String? name;
  final DateTime? birthDate;
  final String? gender;

  const IdCardParseResult({this.name, this.birthDate, this.gender});

  bool get hasAny => name != null || birthDate != null || gender != null;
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
    r'[1-9]\d{5}(19\d{2}|20\d{2})(0[1-9]|1[0-2])(0[1-9]|[12]\d|3[01])\d{2}(\d)[\dXx]',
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
    '脑梗塞',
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

  static const _negations = [
    '无明显',
    '未发现',
    '未见',
    '未患',
    '否认',
    '不详',
    '排除',
    '没有',
    '除外',
    '待排',
    '待查',
    '可疑',
    '疑似',
    '无',
    '非',
  ];

  static final _docIdRegex = RegExp(
    r'(?:门诊号|住院号|病历号|处方号|检验号|报告单号|检查号|条码号)\s*[:：]?\s*([A-Za-z0-9\-]{5,24})',
  );

  static const _noteTitlePatterns = <(String, String)>[
    ('门(急)诊病历', r'门\(急\)诊病历'),
    ('门诊病历', r'门诊病历|门诊诊疗记录'),
    ('住院病历', r'住院病历'),
    ('入院记录', r'入院记录'),
    ('出院小结', r'出院(?:小结|记录)'),
  ];

  static const _prescriptionTitlePatterns = <(String, String)>[
    ('门(急)诊处方', r'门\(急\)诊处方'),
    ('处方笺', r'处方笺'),
    ('处方单', r'处方单|Rp\s*[:：]'),
  ];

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
    ('病理报告', r'病理(?:诊断)?报告'),
    ('胃肠镜报告', r'胃镜|肠镜'),
  ];

  /// 根据 OCR 识别文本自动判断文件类型（检查报告 / 处方 / 病历 / 其他）
  static RecordType inferRecordType(String rawText) {
    final text = rawText.trim();
    if (text.isEmpty) return RecordType.other;

    var medicalNoteScore = 0;
    var prescriptionScore = 0;
    var reportScore = 0;

    if (RegExp(r'门诊病历|门\(急\)诊病历|住院病历|入院记录|出院小结|出院记录|门诊诊疗记录|病程记录')
        .hasMatch(text)) {
      medicalNoteScore += 4;
    }
    final noteSections = [
      '主诉',
      '现病史',
      '既往史',
      '个人史',
      '婚育史',
      '月经婚育史',
      '家族史',
      '体格检查',
      '专科检查',
      '初步诊断',
      '诊疗计划',
      '处理意见',
    ];
    for (final sec in noteSections) {
      if (RegExp(sec + r'\s*[:：]?').hasMatch(text)) {
        medicalNoteScore += 3;
      }
    }

    if (RegExp(r'处方笺|门\(急\)诊处方|处方单|(?:^|\n)\s*Rp\s*[:：]',
            caseSensitive: false)
        .hasMatch(text)) {
      prescriptionScore += 5;
    }
    if (RegExp(r'用法用量|药师审核|发药人|调配人?').hasMatch(text)) {
      prescriptionScore += 2;
    }

    if (RegExp(
            r'(?:CT|DR|MRI|核磁|超声|B超|彩超|心电图|病理|胃镜|肠镜|检验科?|检查)\s*(?:诊断|检查)?报告单?',
            caseSensitive: false)
        .hasMatch(text)) {
      reportScore += 5;
    }
    final reportMarkers = [
      r'影像所见',
      r'影像诊断',
      r'超声所见',
      r'超声提示',
      r'检验目的',
      r'参考范围',
      r'参考区间',
      r'标本类型',
      r'血常规',
      r'尿常规',
      r'mmol/L',
      r'ng/mL',
      r'U/L',
    ];
    for (final marker in reportMarkers) {
      if (RegExp(marker, caseSensitive: false).hasMatch(text)) {
        reportScore += 2;
      }
    }

    if (medicalNoteScore < 6 && _extractMedications(text).length >= 2) {
      prescriptionScore += 3;
    }

    if (medicalNoteScore >= 6 &&
        medicalNoteScore >= prescriptionScore &&
        medicalNoteScore >= reportScore) {
      return RecordType.medicalNote;
    }

    final bestScore = [
      medicalNoteScore,
      prescriptionScore,
      reportScore,
    ].reduce((a, b) => a > b ? a : b);

    if (bestScore < 2) return RecordType.other;
    if (prescriptionScore >= reportScore &&
        prescriptionScore >= medicalNoteScore) {
      return RecordType.prescription;
    }
    if (reportScore >= medicalNoteScore) {
      return RecordType.report;
    }
    return RecordType.medicalNote;
  }

  /// 从报告 OCR 文本中提取报告/检查产生的日期
  static DateTime? extractEventTime(String rawText) {
    if (rawText.trim().isEmpty) return null;

    final primaryDateRegex = RegExp(
      r'(?:报告|检查|检验)\s*(?:日期|时间)\s*[:：]?\s*'
      r'(20\d{2})\s*[-年/.]\s*(\d{1,2})\s*[-月/.]\s*(\d{1,2})(?:\s*日)?'
      r'(?:[ \t]+(\d{1,2})\s*[:：]\s*(\d{1,2}))?',
    );
    for (final m in primaryDateRegex.allMatches(rawText)) {
      final parsed = _parseMatchToDateTime(m);
      if (parsed != null) return parsed;
    }

    final secondaryDateRegex = RegExp(
      r'(?:就诊|诊断|采样|开具|打印|申请|接诊|签发)\s*(?:日期|时间)\s*[:：]?\s*'
      r'(20\d{2})\s*[-年/.]\s*(\d{1,2})\s*[-月/.]\s*(\d{1,2})(?:\s*日)?'
      r'(?:[ \t]+(\d{1,2})\s*[:：]\s*(\d{1,2}))?',
    );
    for (final m in secondaryDateRegex.allMatches(rawText)) {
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

  /// 生成时间轴卡片与详情页顶栏的简洁标题（只展示报告/检测或病历类型，避免显示电话/性别/住址等表头废话）
  static String buildTimelineTitle(HealthRecord record) {
    if (record.source != RecordSource.photo) {
      return record.summary.replaceAll(RegExp(r'\s+'), ' ').trim();
    }

    final text = record.content;
    final inferredType = inferRecordType(text);
    final hasExplicitNoteTitle = RegExp(
      r'门诊病历|门\(急\)诊病历|住院病历|入院记录|出院(?:小结|记录)',
    ).hasMatch(text);
    final effectiveType = record.type == RecordType.other
        ? inferredType
        : ((record.type == RecordType.medicalNote ||
                inferredType == RecordType.medicalNote ||
                hasExplicitNoteTitle)
            ? RecordType.medicalNote
            : record.type);

    String? detectedType;
    if (effectiveType == RecordType.medicalNote) {
      for (final (label, pattern) in _noteTitlePatterns) {
        if (RegExp(pattern, caseSensitive: false).hasMatch(text)) {
          detectedType = label;
          break;
        }
      }
      detectedType ??= '门诊病历';
    } else if (effectiveType == RecordType.prescription) {
      for (final (label, pattern) in _prescriptionTitlePatterns) {
        if (RegExp(pattern, caseSensitive: false).hasMatch(text)) {
          detectedType = label;
          break;
        }
      }
      detectedType ??= '处方单';
    } else {
      for (final (label, pattern) in _reportTitlePatterns) {
        if (RegExp(pattern, caseSensitive: false).hasMatch(text)) {
          detectedType = label;
          break;
        }
      }
      if (detectedType == null) {
        final purposeMatch = RegExp(
          r'检验目的\s*[:：]\s*([\u4e00-\u9fa5A-Za-z0-9\-+/、]{2,20})',
        ).firstMatch(text);
        if (purposeMatch != null) {
          detectedType = '检验报告 · ${purposeMatch.group(1)!.trim()}';
        }
      }
    }
    detectedType ??= record.typeLabel;

    final compact = text.replaceAll(RegExp(r'[\r\n]+'), '');
    final idMatch = _docIdRegex.firstMatch(compact);
    if (idMatch != null) {
      return '$detectedType · ${idMatch.group(1)!.toUpperCase()}';
    }

    if (effectiveType == RecordType.medicalNote) {
      final deptMatch = RegExp(
        r'(?:科\s*室|科别)\s*[:：]\s*(?:门|急)?([\u4e00-\u9fa5]{2,10}(?:科|门诊))',
      ).firstMatch(text);
      if (deptMatch != null) {
        return '$detectedType · ${deptMatch.group(1)!.trim()}';
      }
    }

    return detectedType;
  }

  /// 从证件 OCR 原文中提取姓名、性别和出生日期（不保留身份证号）
  static IdCardParseResult parseIdCardOcr(String rawText) {
    if (rawText.trim().isEmpty) return const IdCardParseResult();

    DateTime? birthDate;
    String? gender;
    final compact = rawText.replaceAll(RegExp(r'[\s\-]'), '');
    final idMatch = _idNumberRegex.firstMatch(compact);
    if (idMatch != null) {
      final year = int.tryParse(idMatch.group(1)!);
      final month = int.tryParse(idMatch.group(2)!);
      final day = int.tryParse(idMatch.group(3)!);
      if (year != null && month != null && day != null) {
        birthDate = DateTime(year, month, day);
      }
      final seqDigit = int.tryParse(idMatch.group(4) ?? '');
      if (seqDigit != null) {
        gender = seqDigit.isOdd ? '男' : '女';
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

    if (gender == null) {
      final genderMatch = RegExp(
        r'性\s*别\s*[:：]?\s*([男女])',
      ).firstMatch(rawText);
      gender = genderMatch?.group(1);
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

    return IdCardParseResult(
      name: name,
      birthDate: birthDate,
      gender: gender,
    );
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

  static const _nonAllergenTokens = {
    '无',
    '暂无',
    '未见',
    '未发现',
    '不详',
    '不祥',
    '未知',
    '无明确',
    '无明显',
    '药物',
    '食物',
    '药物过敏',
    '食物过敏',
    '个人史',
    '既往史',
    '家族史',
    '婚育史',
    '月经婚育史',
    '体格检查',
  };

  static List<String> _extractAllergies(String text) {
    final result = <String>{};

    final historyMatches = RegExp(
      r'(?:药物|食物)?过敏史\s*[:：]\s*([^\n。；;]+)',
    ).allMatches(text);
    for (final m in historyMatches) {
      var raw = m.group(1)!.trim();
      final nextField = RegExp(r'[\u4e00-\u9fa5]{2,8}\s*[:：]').firstMatch(raw);
      if (nextField != null) {
        raw = raw.substring(0, nextField.start).trim();
      }
      if (raw.isEmpty || _isNegatedValue(raw)) continue;
      for (final part in raw.split(RegExp(r'[、,，/\s]+'))) {
        final clean = part.replaceAll(RegExp(r'[:：]'), '').trim();
        if (clean.length < 2) continue;
        if (_isNegatedValue(clean) || _nonAllergenTokens.contains(clean)) {
          continue;
        }
        if (RegExp(r'(?:待排|待查|可疑|疑似|除外|\?|？)$').hasMatch(clean)) {
          continue;
        }
        result.add(clean);
      }
    }

    final directMatches = RegExp(
      r'对\s*([\u4e00-\u9fa5A-Za-z0-9]{2,12})\s*过敏',
    ).allMatches(text);
    for (final m in directMatches) {
      final idx = m.start;
      final clauseStart = _lastBoundaryIndex(
        text,
        idx,
        const ['。', '；', ';', '\n', '\r', '，', ','],
      );
      final compactPrefix = text
          .substring(clauseStart, idx)
          .replaceAll(RegExp(r"""[\s“”"'‘’《》()（）]"""), '');
      if (_negations.any((n) => compactPrefix.contains(n))) continue;
      final afterEnd = (m.end + 4) <= text.length ? m.end + 4 : text.length;
      final suffix = text.substring(m.end, afterEnd).trim();
      if (RegExp(r'^(?:待排|待查|可疑|除外|\?|？)').hasMatch(suffix)) continue;
      final item = m.group(1)!.trim();
      if (!_nonAllergenTokens.contains(item)) {
        result.add(item);
      }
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

        if (!_isConditionNegatedOrUncertain(text, idx, cond)) {
          if (cond == '糖尿病' &&
              (foundNames.contains('2型糖尿病') || foundNames.contains('1型糖尿病'))) {
            break;
          }
          if (cond == '房颤' && foundNames.contains('心房颤动')) break;
          if (cond == '脑梗塞' && foundNames.contains('脑梗死')) break;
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

  static bool _isConditionNegatedOrUncertain(
    String text,
    int idx,
    String cond,
  ) {
    final clauseStart = _lastBoundaryIndex(text, idx, const ['。', '；', ';', '\n', '\r', '，', ',']);
    final clausePrefix = text.substring(clauseStart, idx);
    final compactClausePrefix =
        clausePrefix.replaceAll(RegExp(r"""[\s“”"'‘’《》()（）]"""), '');

    if (_negations.any((n) => compactClausePrefix.contains(n))) {
      return true;
    }

    final sentenceStart = _lastBoundaryIndex(text, idx, const ['。', '；', ';', '\n', '\r']);
    final sentencePrefix = text.substring(sentenceStart, idx);
    if (sentencePrefix.contains('家族史')) {
      return true;
    }

    final compactSentence =
        sentencePrefix.replaceAll(RegExp(r"""[\s“”"'‘’《》]"""), '');
    final negCueMatch = RegExp(r'(?:否认|无明显|未见|未患|排除|无)([^，,;；。\n]*)')
        .allMatches(compactSentence);
    for (final m in negCueMatch) {
      final tail = compactSentence.substring(m.start);
      if (!RegExp(r'(?:^|[,，])(?:有|患有|诊断|确诊|伴有|伴)').hasMatch(tail) &&
          !tail.contains('，有') &&
          !tail.contains(',有')) {
        return true;
      }
    }

    final afterEnd = (idx + cond.length + 6) <= text.length
        ? idx + cond.length + 6
        : text.length;
    final suffix = text
        .substring(idx + cond.length, afterEnd)
        .replaceAll(RegExp(r"""[\s“”"'‘’）)]"""), '');
    if (RegExp(r'^(?:待排|待查|可能|除外|\?|？)').hasMatch(suffix)) {
      return true;
    }

    return false;
  }

  static int _lastBoundaryIndex(String text, int beforeIdx, List<String> delimiters) {
    var best = 0;
    for (final d in delimiters) {
      final pos = text.lastIndexOf(d, beforeIdx > 0 ? beforeIdx - 1 : 0);
      if (pos >= 0 && pos + d.length > best) {
        best = pos + d.length;
      }
    }
    return best;
  }

  static List<Medication> _extractMedications(String text) {
    final meds = <Medication>[];
    final seenNames = <String>{};

    final lines = text.split(RegExp(r'[\r\n]+'));
    final dosageRegex = RegExp(
      r'(\d+(?:\.\d+)?\s*(?:mg|g|ug|μg|ml|IU|毫克|克|片|粒|袋|支))(?![A-Za-z/·*×])',
      caseSensitive: false,
    );
    final freqRegex = RegExp(
      r'(每?[日天]\s*[一二三四两1-4]\s*次|一天\s*[一二三四两1-4]\s*次|[一1]日\s*[一二三四两1-4]\s*次|早晚各一次|睡前一次|qd|bid|tid|qid|qn)(?![A-Za-z])',
      caseSensitive: false,
    );

    for (final rawLine in lines) {
      final line = rawLine.trim();
      if (line.length < 4 || line.length > 80) continue;
      if (line.contains('↑') || line.contains('↓')) continue;
      if (RegExp(r'\d+(?:\.\d+)?\s*[-~—]+\s*\d+(?:\.\d+)?').hasMatch(line)) {
        continue;
      }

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
          medName.contains(':') ||
          medName.contains('：') ||
          RegExp(r'^\d+$').hasMatch(medName) ||
          RegExp(r'(?:参考|检验|结果|蛋白|胆红素|血糖|尿酸|肌酐|转氨酶|计数|比重|浓度|范围|区间)').hasMatch(medName)) {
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
