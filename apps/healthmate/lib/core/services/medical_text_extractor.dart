import '../models/health_profile.dart';
import '../models/health_record.dart';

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

class MedicalTextExtractor {
  static const List<String> _knownAllergens = [
    '青霉素',
    '头孢',
    '阿莫西林',
    '磺胺',
    '阿司匹林',
    '海鲜',
    '花生',
    '花粉',
    '碘伏',
    '酒精',
    'Penicillin',
    'Sulfa',
    'Aspirin',
  ];

  static const List<String> _knownConditions = [
    '高血压',
    '糖尿病',
    '冠心病',
    '高脂血症',
    '高血脂',
    '高甘油三酯血症',
    '高胆固醇血症',
    '高尿酸血症',
    '痛风',
    '良性前列腺增生',
    '前列腺增生',
    '前列腺炎',
    '脑梗死',
    '脑梗塞',
    '脑血管病',
    '脑动脉粥样硬化',
    '颈动脉斑块',
    '动脉粥样硬化',
    '动脉硬化',
    '心律失常',
    '房颤',
    '慢性阻塞性肺疾病',
    '慢阻肺',
    '慢性支气管炎',
    '肺气肿',
    '哮喘',
    '脂肪性肝病',
    '脂肪肝',
    '骨质疏松',
    '骨关节炎',
    '慢性胃炎',
    '反流性食管炎',
    '慢性肾脏病',
    '肾结石',
    '胆囊结石',
    '胆囊息肉',
    '甲状腺功能减退',
    '甲状腺功能亢进',
    '甲状腺结节',
    '贫血',
    'Benign Prostatic Hyperplasia',
    'Hypertension',
    'Diabetes',
    'Hyperlipidemia',
    'Coronary Heart Disease',
    'Gout',
    'Asthma',
    'COPD',
  ];

  static final RegExp _allergyCueRegex = RegExp(
    r'(?:过敏|致敏|变态反应|不耐受|allerg)',
    caseSensitive: false,
  );

  static final RegExp _allergyNegationRegex = RegExp(
    r'(?:无过敏|不过敏|未见过敏|未发现过敏|无药物过敏|否认过敏|否认药物过敏|not\s+allergic|no\s+allergy|no\s+known\s+allerg)',
    caseSensitive: false,
  );

  static final RegExp _sectionSwitchRegex = RegExp(
    r'^(?:诊断|临床诊断|初步诊断|目前诊断|慢性病|慢病|用药|处方|治疗|医嘱|口服|服用|建议|检查|检验|结论|主诉|现病史|家族史|medications?|conditions?|diagnosis|rx)\s*[:：]?',
    caseSensitive: false,
  );

  static const List<String> _commonSuffixlessMeds = [
    '阿司匹林',
    '氯吡格雷',
    '替格瑞洛',
    '华法林',
    '利伐沙班',
    '达比加群',
    '阿托伐他汀',
    '瑞舒伐他汀',
    '辛伐他汀',
    '普伐他汀',
    '匹伐他汀',
    '依折麦布',
    '非诺贝特',
    '二甲双胍',
    '格列美脲',
    '格列齐特',
    '达格列净',
    '恩格列净',
    '西格列汀',
    '阿卡波糖',
    '胰岛素',
    '氨氯地平',
    '硝苯地平',
    '非洛地平',
    '缬沙坦',
    '厄贝沙坦',
    '氯沙坦',
    '替米沙坦',
    '贝那普利',
    '依那普利',
    '美托洛尔',
    '比索洛尔',
    '呋塞米',
    '螺内酯',
    '氢氯噻嗪',
    '非那雄胺',
    '坦索罗辛',
    '左甲状腺素',
    '奥美拉唑',
    '雷贝拉唑',
    '泮托拉唑',
    '别嘌醇',
    '非布司他',
    '苯溴马隆',
  ];

  static final RegExp _negationLeadRegex = RegExp(
    r'(?:无|否认|未见|未发现|不伴|排除|没有|no\s+history\s+of|denies|negative\s+for)\s*$',
    caseSensitive: false,
  );

  static final RegExp _suspectedTailRegex = RegExp(
    r'^\s*(?:待排|待查|疑似|可能|\?|？|suspected|rule\s+out)',
    caseSensitive: false,
  );

  static final RegExp _familyPrefixRegex = RegExp(
    r'(?:家族史|父亲|母亲|父母|兄弟|姐妹|子女|遗传史|family\s+history)',
    caseSensitive: false,
  );

  static final RegExp _medContextRegex = RegExp(
    r'(?:处方|用药|医嘱|口服|每日|每晚|每次|一日|一次|两次|三次|早晚|餐前|餐后|睡前|剂量|规格|服药|服用|Rp|Rx|mg|mcg|μg|ml|粒|袋|支|qd|bid|tid|qn)',
    caseSensitive: false,
  );

  static final RegExp _medNegateOrAllergyRegex = RegExp(
    r'(?:过敏|禁用|停用|未用|否认|无需|不建议|胸片|平片|拍片|摄片|切片|光片|图片|照片|药片|卡片|细胞|标本|患者|医院|检测|检查|报告|结果|参考)',
  );

  static final RegExp _zhMedRegex = RegExp(
    r'([\u4e00-\u9fa5A-Za-z0-9]{2,18}(?:缓释胶囊|肠溶胶囊|软胶囊|硬胶囊|缓释片|控释片|分散片|肠溶片|咀嚼片|泡腾片|含片|薄膜衣片|胶囊|片|颗粒|滴丸|丸|口服液|混悬液|糖浆|喷雾剂|气雾剂|鼻喷剂|吸入剂|注射液|软膏|乳膏|凝胶|贴剂|贴膏|滴眼液|滴耳液|栓))',
  );

  static final RegExp _zhMedLeadStripRegex = RegExp(
    r'^(?:处方|用药|医嘱|长期|规律|坚持|继续|按时|每日|每天|每晚|每早|每次|饭前|餐前|饭后|餐后|睡前|早晚|口服|服用|静滴|静推|肌注|外用|含服|冲服|嚼服|目前|同时|联合|建议|拟加用|拟调整|拟停用|拟改用|暂予|予以|给予|予|配合|加用|改用|使用|、|：|:|\s+|\d+\.)+',
  );

  static final RegExp _medTentativeParenRegex = RegExp(
    r'[（(]\s*(?:拟调整|拟加用|拟停用|拟改用|拟减量|拟增量|拟用|待调整|待调|待定|备选|暂定|暂用|调整中?|加用|proposed|planned|tentative|pending)\s*[）)]',
    caseSensitive: false,
  );

  static final RegExp _medLeadVerbRegex = RegExp(
    r'^(?:拟加用|拟调整|拟停用|拟改用|暂予|予以|给予|予|加用|改用|继续|口服|服用|静滴|静推|肌注|外用)\s*',
  );

  /// 清洗药名中的“（拟调整）”“（拟加用）”及前缀动词“予”等计划性修饰，保留完整药名与真实规格
  static String normalizeMedicationName(String raw) {
    var s = raw.trim();
    if (s.isEmpty) return '';
    s = s.replaceAll(_medTentativeParenRegex, '').trim();
    final strippedVerb = s.replaceFirst(_medLeadVerbRegex, '').trim();
    if (strippedVerb.length >= 2) {
      s = strippedVerb;
    }
    s = s.replaceAll(RegExp(r'\s{2,}'), ' ').trim();
    return s;
  }

  /// 生成用于去重比对的标准化药名键：移除计划性修饰及可选末尾剂量单位（保留 B1/B12 等编号）
  static String medicationDedupKey(String raw) {
    var s = normalizeMedicationName(raw).toLowerCase();
    if (s.isEmpty) return '';
    s = s.replaceAll(
      RegExp(
        r'\s*\d+(?:\.\d+)?\s*(?:mg|mcg|ug|μg|g|ml|iu)\b',
        caseSensitive: false,
      ),
      '',
    );
    s = s.replaceAll(RegExp(r'[（()）\s\-·、:：]+'), '');
    return s;
  }

  static bool isSameMedicationName(String a, String b) {
    final ka = medicationDedupKey(a);
    final kb = medicationDedupKey(b);
    return ka.isNotEmpty && ka == kb;
  }

  /// 对已有或导入的用药列表做去重并清洗脏后缀/前缀，保留已有剂量/频次/用途元数据
  static List<Medication> deduplicateMedications(List<Medication> meds) {
    if (meds.isEmpty) return const [];
    final out = <Medication>[];
    final indexByKey = <String, int>{};
    for (final m in meds) {
      final cleanName = normalizeMedicationName(m.name);
      if (cleanName.isEmpty) continue;
      final key = medicationDedupKey(cleanName);
      if (key.isEmpty) continue;
      final existingIdx = indexByKey[key];
      if (existingIdx == null) {
        indexByKey[key] = out.length;
        out.add(Medication(
          id: m.id,
          name: cleanName,
          dosage: m.dosage,
          frequency: m.frequency,
          purpose: m.purpose,
          isActive: m.isActive,
          startDate: m.startDate,
        ));
      } else {
        final prev = out[existingIdx];
        final prevHasDose = (prev.dosage ?? '').trim().isNotEmpty;
        final currHasDose = (m.dosage ?? '').trim().isNotEmpty;
        final pickName = !prevHasDose && currHasDose
            ? cleanName
            : (prev.name.length >= cleanName.length ? prev.name : cleanName);
        out[existingIdx] = Medication(
          id: prev.id,
          name: pickName,
          dosage: prevHasDose ? prev.dosage : m.dosage,
          frequency: (prev.frequency ?? '').trim().isNotEmpty
              ? prev.frequency
              : m.frequency,
          purpose: (prev.purpose ?? '').trim().isNotEmpty
              ? prev.purpose
              : m.purpose,
          isActive: prev.isActive || m.isActive,
          startDate: prev.startDate ?? m.startDate,
        );
      }
    }
    return out;
  }

  static final RegExp _enMedRegex = RegExp(
    r'\b([A-Za-z][A-Za-z0-9\-]{2,26})\s+\d+(?:\.\d+)?\s*(?:mg|mcg|ug|g)\b',
    caseSensitive: false,
  );

  static const Set<String> _enNonDrugCodes = {
    'wbc',
    'rbc',
    'hgb',
    'plt',
    'crp',
    'psa',
    'tpsa',
    'fpsa',
    'alt',
    'ast',
    'ggt',
    'alp',
    'tbil',
    'dbil',
    'alb',
    'glu',
    'ldl',
    'hdl',
    'tg',
    'tc',
    'hba1c',
    'tsh',
    'ft3',
    'ft4',
    'bun',
    'egfr',
    'ua',
    'creatinine',
    'glucose',
  };

  /// 提取中英文临床文本中的过敏原、确诊慢病与用药，严格屏蔽否定史、家族史、待排病名与非过敏上下文中的药名
  static ExtractedMedicalInfo extractMedicalInfo(
    String rawText, {
    RecordType? recordType,
  }) {
    if (rawText.trim().isEmpty) return const ExtractedMedicalInfo();

    final normalized = rawText.replaceAll(RegExp("['\"‘’“”()（）]"), '');
    final lines = normalized.split(RegExp(r'[\r\n]+'));
    final isRxRecord = recordType == RecordType.prescription ||
        recordType == RecordType.medication;

    final allergies = <String>[];
    final conditions = <ChronicCondition>[];
    final medications = <Medication>[];
    final seenCond = <String>{};
    final seenMed = <String>{};

    for (final line in lines) {
      final isFamilyLine = _familyPrefixRegex.hasMatch(line);
      final lineHasMedContext = isRxRecord || _medContextRegex.hasMatch(line);
      final clauses = line.split(RegExp(r'[，,。；;！!]'));
      var inAllergyRun = false;
      for (final clause in clauses) {
        final c = clause.trim();
        if (c.isEmpty) continue;
        if (isFamilyLine && _familyPrefixRegex.hasMatch(c)) continue;

        final clauseHasMedContext =
            lineHasMedContext || _medContextRegex.hasMatch(c);
        final clauseHasAllergyCue = _allergyCueRegex.hasMatch(c);
        if (clauseHasAllergyCue) {
          inAllergyRun = !_allergyNegationRegex.hasMatch(c) &&
              !_negationLeadRegex.hasMatch(c);
        } else if (_sectionSwitchRegex.hasMatch(c) || clauseHasMedContext) {
          inAllergyRun = false;
        }

        final allowAllergyMatch = (inAllergyRun || clauseHasAllergyCue) &&
            !_allergyNegationRegex.hasMatch(c);
        if (allowAllergyMatch) {
          final lowerClause = c.toLowerCase();
          for (final a in _knownAllergens) {
            final idx = lowerClause.indexOf(a.toLowerCase());
            if (idx < 0) continue;
            final prefix = c.substring(0, idx);
            final suffix = c.substring(idx + a.length);
            if (_negationLeadRegex.hasMatch(prefix) ||
                prefix.contains('无') ||
                prefix.contains('否认') ||
                suffix.startsWith('不过敏') ||
                suffix.startsWith('未见过敏')) {
              continue;
            }
            if (!allergies.contains(a)) allergies.add(a);
          }
        }

        for (final cond in _knownConditions) {
          final idx = c.indexOf(cond);
          if (idx < 0) continue;
          final prefix = c.substring(0, idx);
          final suffix = c.substring(idx + cond.length);
          if (_negationLeadRegex.hasMatch(prefix) ||
              _suspectedTailRegex.hasMatch(suffix) ||
              suffix.startsWith('史') && prefix.contains('无') ||
              prefix.contains('否认') ||
              prefix.contains('无')) {
            continue;
          }
          if (isFamilyLine && !c.contains('目前诊断') && !c.contains('确诊')) {
            continue;
          }
          if (seenCond.any((existing) => existing.contains(cond))) {
            continue;
          }
          if (seenCond.add(cond)) {
            conditions.add(ChronicCondition(name: cond));
          }
        }

        if (clauseHasMedContext && !_medNegateOrAllergyRegex.hasMatch(c)) {
          for (final m in _zhMedRegex.allMatches(c)) {
            var name = (m.group(1) ?? '').trim();
            name = normalizeMedicationName(
              name.replaceFirst(_zhMedLeadStripRegex, '').trim(),
            );
            if (name.length < 3 || _medNegateOrAllergyRegex.hasMatch(name)) {
              continue;
            }
            if (allergies.any((a) => name.toLowerCase().contains(a.toLowerCase()))) {
              continue;
            }
            final key = medicationDedupKey(name);
            if (key.isNotEmpty && seenMed.add(key)) {
              medications.add(Medication.create(name: name));
            }
          }
          for (final drug in _commonSuffixlessMeds) {
            final idx = c.indexOf(drug);
            if (idx < 0) continue;
            final prefix = c.substring(0, idx);
            if (_negationLeadRegex.hasMatch(prefix) ||
                prefix.contains('禁用') ||
                prefix.contains('停用')) {
              continue;
            }
            final key = medicationDedupKey(drug);
            if (allergies.any((a) => key.contains(a.toLowerCase()))) {
              continue;
            }
            if (seenMed.any((existing) => existing.contains(key))) {
              continue;
            }
            if (key.isNotEmpty && seenMed.add(key)) {
              medications.add(Medication.create(name: drug));
            }
          }
          for (final m in _enMedRegex.allMatches(c)) {
            final name = normalizeMedicationName((m.group(1) ?? '').trim());
            final lower = medicationDedupKey(name);
            if (name.length < 3 || _enNonDrugCodes.contains(lower)) continue;
            if (allergies.any((a) => a.toLowerCase() == lower)) continue;
            if (lower.isNotEmpty && seenMed.add(lower)) {
              medications.add(Medication.create(name: name));
            }
          }
        }
      }
    }

    return ExtractedMedicalInfo(
      allergies: allergies,
      conditions: conditions,
      medications: medications,
    );
  }

  /// 基于中英文关键词自动判断记录类型
  static RecordType inferRecordType(String rawText) {
    final text = rawText.trim();
    if (text.isEmpty) return RecordType.other;
    final lower = text.toLowerCase();

    if (lower.contains('处方') ||
        lower.contains('prescription') ||
        RegExp(r'\brx\b').hasMatch(lower) ||
        (lower.contains('用法') && lower.contains('用量')) ||
        (lower.contains('sig:') || lower.contains('disp:'))) {
      return RecordType.prescription;
    }

    if (lower.contains('检查报告') ||
        lower.contains('检验报告') ||
        lower.contains('诊断报告') ||
        lower.contains('血常规') ||
        lower.contains('ct') ||
        lower.contains('mri') ||
        lower.contains('b超') ||
        lower.contains('彩超') ||
        lower.contains('lab report') ||
        lower.contains('blood routine') ||
        lower.contains('cbc') ||
        lower.contains('wbc') ||
        lower.contains('imaging')) {
      return RecordType.report;
    }

    if (lower.contains('门诊病历') ||
        lower.contains('出院小结') ||
        lower.contains('出院记录') ||
        lower.contains('主诉') ||
        lower.contains('现病史') ||
        lower.contains('初步诊断') ||
        lower.contains('outpatient') ||
        lower.contains('clinic note') ||
        lower.contains('chief complaint') ||
        lower.contains('discharge summary')) {
      return RecordType.medicalNote;
    }

    return RecordType.other;
  }

  /// 提取中英文报告/病历上的产生日期与时间
  static DateTime? extractEventTime(String rawText) {
    final text = rawText.trim();
    if (text.isEmpty) return null;

    final labeledRegex = RegExp(
      r'(?:报告日期|报告时间|检查日期|检查时间|检验日期|检验时间|就诊日期|就诊时间|诊断日期|Report\s*Date|Exam\s*Date|Test\s*Date|Date)\s*[:：]\s*(\d{4})[-/.年](\d{1,2})[-/.月](\d{1,2})日?(?:\s+(\d{1,2}):(\d{2}))?',
      caseSensitive: false,
    );
    final labeled = labeledRegex.firstMatch(text);
    if (labeled != null) {
      return _buildSafeDateTime(
        labeled.group(1)!,
        labeled.group(2)!,
        labeled.group(3)!,
        labeled.group(4),
        labeled.group(5),
      );
    }

    final generalRegex = RegExp(
      r'(\d{4})[-/.年](\d{1,2})[-/.月](\d{1,2})日?(?:\s+(\d{1,2}):(\d{2}))?',
    );
    final match = generalRegex.firstMatch(text);
    if (match != null) {
      return _buildSafeDateTime(
        match.group(1)!,
        match.group(2)!,
        match.group(3)!,
        match.group(4),
        match.group(5),
      );
    }
    return null;
  }

  static DateTime? _buildSafeDateTime(
    String y,
    String m,
    String d,
    String? hh,
    String? mm,
  ) {
    final year = int.tryParse(y);
    final month = int.tryParse(m);
    final day = int.tryParse(d);
    if (year == null || month == null || day == null) return null;
    if (year < 1950 || year > 2100 || month < 1 || month > 12 || day < 1 || day > 31) {
      return null;
    }
    final hour = hh != null ? (int.tryParse(hh) ?? 0).clamp(0, 23) : 0;
    final min = mm != null ? (int.tryParse(mm) ?? 0).clamp(0, 59) : 0;
    return DateTime(year, month, day, hour, min);
  }

  static String suggestReportTitle(
    String rawText, {
    RecordType? type,
    String? fallbackLabel,
    bool isEnglish = false,
  }) {
    final effectiveType = type ?? inferRecordType(rawText);
    final lower = rawText.toLowerCase();
    if (lower.contains('血常规') || lower.contains('cbc')) {
      return isEnglish ? 'Blood Routine (CBC)' : '血常规检验报告';
    }
    if (lower.contains('ct')) {
      return isEnglish ? 'CT Scan Report' : 'CT 检查报告';
    }
    if (lower.contains('mri') || lower.contains('核磁')) {
      return isEnglish ? 'MRI Report' : '核磁共振报告';
    }
    switch (effectiveType) {
      case RecordType.report:
        return isEnglish ? 'Lab / Imaging Report' : '检查检验报告';
      case RecordType.prescription:
        return isEnglish ? 'Prescription' : '处方记录';
      case RecordType.medicalNote:
        return isEnglish ? 'Clinic Note' : '门诊/出院记录';
      case RecordType.symptom:
        return isEnglish ? 'Symptom Note' : '体感日记';
      case RecordType.medication:
        return isEnglish ? 'Medication Log' : '用药记录';
      case RecordType.aiReply:
        return isEnglish ? 'AI Health Advice' : 'AI 健康建议';
      case RecordType.other:
        return fallbackLabel ?? (isEnglish ? 'Health Record' : '健康记录');
    }
  }

  /// 生成时间轴卡片主标题（优先 pending_ai、自定义名称，其次中英文类型兜底）
  static String buildTimelineTitle(
    HealthRecord record, {
    bool isEnglish = false,
  }) {
    if (record.isPendingAi) {
      return isEnglish ? 'Pending AI' : '待 AI 整理';
    }
    final custom = record.customTitle;
    if (custom != null && custom.isNotEmpty) {
      return custom;
    }
    if (record.source == RecordSource.photo && record.type == RecordType.other) {
      return isEnglish ? 'Photo Record' : '照片记录';
    }
    return record.localizedTypeLabel(isEnglish);
  }

  static bool _looksLikeHomeMonitorReading(String title, String content) {
    final combined = '$title $content'.toLowerCase();
    const monitorCues = [
      '血压',
      '高压',
      '低压',
      '收缩压',
      '舒张压',
      '脉搏',
      '血糖',
      '体温',
      '血氧',
      '设备显示',
      '血压计',
      '血糖仪',
      'blood pressure',
      'systolic',
      'diastolic',
      'glucometer',
      'blood glucose',
      'oximeter',
    ];
    const hospitalLabCues = [
      '检验科',
      '检验报告',
      '检查报告',
      '参考区间',
      '参考值',
      '样本号',
      '条码号',
      '门诊病历',
      '出院',
      '住院',
      '医院',
      'hospital',
      'laboratory',
      'reference range',
    ];
    final hasMonitor = monitorCues.any(combined.contains);
    final hasHospital = hospitalLabCues.any(combined.contains);
    return hasMonitor && !hasHospital;
  }

  /// 修正家用仪器（血压计/血糖仪等）因内置时钟未校准导致的过时年份，并全局拦截误设的未来日期（绝不影响正常历史报告）
  static DateTime normalizeCapturedRecordDate({
    DateTime? parsedDate,
    required String title,
    required String content,
    DateTime? referenceDate,
  }) {
    final now = referenceDate ?? DateTime.now();
    if (parsedDate == null) return now;
    final maxAllowed = DateTime(now.year, now.month, now.day, 23, 59, 59)
        .add(const Duration(days: 1));
    if (parsedDate.isAfter(maxAllowed)) {
      return DateTime(now.year, now.month, now.day, now.hour, now.minute);
    }
    if (parsedDate.year < now.year &&
        _looksLikeHomeMonitorReading(title, content)) {
      return DateTime(now.year, now.month, now.day, now.hour, now.minute);
    }
    return parsedDate;
  }

  static String _normTitleCore(String title) {
    var t = title.toLowerCase().trim();
    t = t.replaceAll(
      RegExp(r'(?:检验报告单|检查报告单|检验报告|检查报告|报告单|检测记录|记录|[\s\-_:：()（）]+)'),
      '',
    );
    return t;
  }

  static List<String> _extractClinicalNumbers(String content) {
    var stripped = content.replaceAll(
      RegExp(r'\d{4}[-/.年]\d{1,2}[-/.月]\d{1,2}日?'),
      ' ',
    );
    stripped = stripped.replaceAll(
      RegExp(r'\d{1,2}月\d{1,2}日(?:\s*\d{1,2}:\d{2})?'),
      ' ',
    );
    stripped = stripped.replaceAll(RegExp(r'\b\d{1,2}:\d{2}\b'), ' ');
    stripped = stripped.replaceAll(RegExp(r'10\^\d+'), ' ');
    return RegExp(r'\d+(?:\.\d+)?')
        .allMatches(stripped)
        .map((m) => double.tryParse(m.group(0)!))
        .whereType<double>()
        .map((v) => v == v.roundToDouble() ? v.toInt().toString() : v.toString())
        .toList(growable: false);
  }

  static double _multisetDice(List<String> a, List<String> b) {
    if (a.isEmpty || b.isEmpty) return 0.0;
    final counts = <String, int>{};
    for (final item in a) {
      counts[item] = (counts[item] ?? 0) + 1;
    }
    var matches = 0;
    for (final item in b) {
      final c = counts[item] ?? 0;
      if (c > 0) {
        matches++;
        counts[item] = c - 1;
      }
    }
    return (2.0 * matches) / (a.length + b.length);
  }

  static double _charBigramDice(String a, String b) {
    String clean(String s) => s
        .toLowerCase()
        .replaceAll(RegExp(r'[^0-9a-z\u4e00-\u9fa5]'), '');
    final ca = clean(a);
    final cb = clean(b);
    if (ca.isEmpty || cb.isEmpty) return 0.0;
    if (ca == cb) return 1.0;
    if (ca.length < 2 || cb.length < 2) {
      return ca == cb ? 1.0 : 0.0;
    }
    final ga = <String>[];
    for (var i = 0; i < ca.length - 1; i++) {
      ga.add(ca.substring(i, i + 2));
    }
    final gb = <String>[];
    for (var i = 0; i < cb.length - 1; i++) {
      gb.add(cb.substring(i, i + 2));
    }
    return _multisetDice(ga, gb);
  }

  /// 检查新整理出的报告是否与档案中已有记录同日高度重复（同日不同数值的血压/血糖测量绝不误判）
  static HealthRecord? findDuplicateRecord({
    required List<HealthRecord> existingRecords,
    required DateTime eventDate,
    required RecordType type,
    required String title,
    required String content,
    Set<String> ignoreRecordIds = const {},
  }) {
    final candTitleCore = _normTitleCore(title);
    final candNums = _extractClinicalNumbers(content);
    for (final existing in existingRecords) {
      if (existing.isDeleted || existing.isPendingAi) continue;
      if (ignoreRecordIds.contains(existing.id)) continue;

      final et = existing.eventTime;
      if (et.year != eventDate.year ||
          et.month != eventDate.month ||
          et.day != eventDate.day) {
        continue;
      }

      final existTitle = buildTimelineTitle(existing);
      final existTitleCore = _normTitleCore(existTitle);
      final titleCompatible = candTitleCore.isNotEmpty &&
          existTitleCore.isNotEmpty &&
          (candTitleCore == existTitleCore ||
              candTitleCore.contains(existTitleCore) ||
              existTitleCore.contains(candTitleCore));
      if (existing.type != type && !titleCompatible) continue;

      final existNums = _extractClinicalNumbers(existing.content);
      final textDice = _charBigramDice(content, existing.content);

      if (candNums.length >= 2 && existNums.length >= 2) {
        final numDice = _multisetDice(candNums, existNums);
        if (numDice < 0.72) continue;
        if (numDice >= 0.75 && (textDice >= 0.55 || titleCompatible)) {
          return existing;
        }
      } else if (textDice >= 0.78 && (titleCompatible || existing.type == type)) {
        return existing;
      }
    }
    return null;
  }
}
