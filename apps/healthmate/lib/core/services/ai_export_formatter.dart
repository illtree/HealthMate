import 'dart:io';
import '../models/health_profile.dart';
import '../models/health_record.dart';
import 'ai_vision_service.dart';
import 'medical_text_extractor.dart';
import 'privacy_scrubber.dart';

class ParsedAiReportItem {
  final String? dateStr;
  final DateTime? parsedDate;
  final RecordType? type;
  final String title;
  final List<int> photoIndices;
  final String correctedContent;

  const ParsedAiReportItem({
    this.dateStr,
    this.parsedDate,
    this.type,
    required this.title,
    this.photoIndices = const [],
    required this.correctedContent,
  });
}

class ParsedAiResponse {
  final List<ParsedAiReportItem> reports;
  final AiProfileSuggestions profileSuggestions;
  final String remainingAdvice;

  const ParsedAiResponse({
    this.reports = const [],
    this.profileSuggestions = const AiProfileSuggestions(),
    required this.remainingAdvice,
  });

  bool get hasReports => reports.isNotEmpty;
  bool get hasAdvice => remainingAdvice.trim().isNotEmpty;
}

class AiExportFormatter {
  static String _cleanRecordContent(HealthRecord r, {String? patientName}) {
    final cleaned = PrivacyScrubber.stripIrrelevantReportFields(
      r.content,
      patientName: patientName,
    );
    return cleaned.isNotEmpty ? cleaned : r.content.trim();
  }

  static String _formatDateTime(DateTime dt, {bool dateOnly = false}) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    if (dateOnly || (dt.hour == 0 && dt.minute == 0)) {
      return '$y-$m-$d';
    }
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '$y-$m-$d $hh:$mm';
  }

  static String _ageLabel(DateTime? birthDate, bool isEnglish) {
    if (birthDate == null) return isEnglish ? 'Unknown age' : '年龄未知';
    final now = DateTime.now();
    var age = now.year - birthDate.year;
    if (now.month < birthDate.month ||
        (now.month == birthDate.month && now.day < birthDate.day)) {
      age--;
    }
    if (age < 0 || age > 130) return isEnglish ? 'Unknown age' : '年龄未知';
    return isEnglish ? '$age yrs' : '$age岁';
  }

  static String _formatGenderForAi(String? rawGender, bool isEnglish) {
    final g = rawGender?.trim();
    if (g == null || g.isEmpty) return '';
    if (g == '男' || g.toLowerCase() == 'male') {
      return isEnglish ? 'Male' : '性别男';
    }
    if (g == '女' || g.toLowerCase() == 'female') {
      return isEnglish ? 'Female' : '性别女';
    }
    return g;
  }

  /// 生成完整双语脱敏健康上下文（绝不包含患者姓名、电话或 API Key）
  static String buildFullPrompt({
    required HealthProfile profile,
    required List<HealthRecord> records,
    String? gender,
    bool isEnglish = false,
    int maxRecords = 80,
  }) {
    final buf = StringBuffer();
    final activeMeds = profile.currentMedications.where((m) => m.isActive).toList();
    final genderText = _formatGenderForAi(gender, isEnglish);
    final ageText = _ageLabel(profile.birthDate, isEnglish);

    if (isEnglish) {
      buf.writeln('=== Anonymized Patient Summary ===');
      final basics = <String>[
        if (genderText.isNotEmpty) genderText,
        ageText,
        if (profile.bloodType != null && profile.bloodType!.trim().isNotEmpty)
          'Blood Type: ${profile.bloodType}',
      ];
      buf.writeln('Profile: ${basics.join(', ')}');
      if (profile.allergies.isNotEmpty) {
        buf.writeln('Allergies: ${profile.allergies.join(', ')}');
      }
      if (profile.implants.isNotEmpty) {
        buf.writeln(
          'Implants: ${profile.implants.map((e) => e.name).join(', ')}',
        );
      }
      if (profile.conditions.isNotEmpty) {
        buf.writeln(
          'Conditions: ${profile.conditions.map((e) => e.name).join(', ')}',
        );
      }
      if (activeMeds.isNotEmpty) {
        buf.writeln(
          'Current Medications: ${activeMeds.map((m) => [m.name, m.dosage, m.frequency].whereType<String>().where((s) => s.trim().isNotEmpty).join(' ')).join('; ')}',
        );
      }
      buf.writeln();
      buf.writeln('=== Recent Health Records ===');
    } else {
      buf.writeln('=== 个人健康摘要（已自动脱敏姓名与联系方式） ===');
      final basics = <String>[
        if (genderText.isNotEmpty) genderText,
        ageText,
        if (profile.bloodType != null && profile.bloodType!.trim().isNotEmpty)
          '血型${profile.bloodType}',
      ];
      buf.writeln('基本信息：${basics.join(' · ')}');
      if (profile.allergies.isNotEmpty) {
        buf.writeln('过敏史：${profile.allergies.join('、')}');
      }
      if (profile.implants.isNotEmpty) {
        buf.writeln(
          '体内植入物：${profile.implants.map((e) => e.name).join('、')}',
        );
      }
      if (profile.conditions.isNotEmpty) {
        buf.writeln(
          '慢性病/诊断：${profile.conditions.map((e) => e.name).join('、')}',
        );
      }
      if (activeMeds.isNotEmpty) {
        buf.writeln(
          '当前用药：${activeMeds.map((m) => [m.name, m.dosage, m.frequency].whereType<String>().where((s) => s.trim().isNotEmpty).join(' ')).join('；')}',
        );
      }
      buf.writeln();
      buf.writeln('=== 病历与检查记录（按时间倒序） ===');
    }

    final limited = records.where((r) => !r.isDeleted).take(maxRecords).toList();
    if (limited.isEmpty) {
      buf.writeln(isEnglish ? '(No records in selected range)' : '（所选区间暂无记录）');
    } else {
      for (final r in limited) {
        final dateStr = _formatDateTime(r.eventTime, dateOnly: true);
        final title = r.customTitle?.isNotEmpty == true
            ? r.customTitle!
            : r.localizedTypeLabel(isEnglish);
        buf.writeln('[$dateStr ${r.localizedTypeLabel(isEnglish)}] $title');
        buf.writeln(_cleanRecordContent(r, patientName: profile.name));
        buf.writeln();
      }
    }

    return buf.toString().trim();
  }

  /// 生成单条记录分享提示词
  static String buildSingleRecordPrompt({
    required HealthRecord record,
    HealthProfile? profile,
    String? gender,
    bool isEnglish = false,
  }) {
    final dateStr = _formatDateTime(record.eventTime);
    final label = record.localizedTypeLabel(isEnglish);
    final cleaned = _cleanRecordContent(record, patientName: profile?.name);
    if (isEnglish) {
      return 'Record Date: $dateStr | Type: $label\n\n$cleaned';
    }
    return '记录日期：$dateStr | 类型：$label\n\n$cleaned';
  }

  /// 免费外部 AI 模式：拍照后复制并分享的标准化批量识别提示词
  static String buildBatchCapturePrompt({
    required int photoCount,
    String? patientName,
    bool isEnglish = false,
    DateTime? referenceDate,
  }) {
    final now = referenceDate ?? DateTime.now();
    final todayStr =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    final scrubNoteEn = (patientName != null && patientName.trim().isNotEmpty)
        ? 'Remove patient name, address, phone, ID numbers, and hospital ad footers. '
        : 'Remove patient name, address, phone, ID numbers, and hospital ad footers. ';
    final cornerHintEn = photoCount > 1
        ? 'Note: Each photo is stamped P0, P1, ..., P${photoCount - 1} in its top-left corner because chat apps may reorder uploaded images. Always read the exact P number from each photo corner for "photo_indices" (0-based, never start at 1).\n'
        : '';
    final cornerHintZh = photoCount > 1
        ? '注意：由于聊天软件收图可能会打乱上传顺序，每张照片左上角已印有 P0、P1……P${photoCount - 1} 编号。填写 photo_indices 时请务必直接读取图片左上角看到的 P 编号数字（从 0 开始，切勿按上传顺猜测或从 1 开始）。\n'
        : '';
    if (isEnglish) {
      return '''Today is $todayStr. Please examine all $photoCount attached medical photos (labeled P0 to P${photoCount - 1}).
${cornerHintEn}1. Split distinct medical reports/notes into separate items in "reports"; combine multi-page photos of the same document in proper page order under "photo_indices".
2. Extract the exact report date (YYYY-MM-DD), type ("report" | "medicalNote" | "prescription" | "other"), concise title, and clean medical summary (use semicolons or normal spacing, avoid literal \\n escapes). Strict accuracy rule: if curved bottles, glare, or upside-down/blurry text make a drug name or dose unreadable, NEVER guess—mark it "[unclear]". For formal hospital reports use the printed date; for home device screens (BP monitor, glucometer, thermometer, oximeter) or MM-DD without a year, device clocks are often outdated—use today ($todayStr). $scrubNoteEn
3. Extract any explicitly confirmed allergies, chronic conditions/diagnoses (exclude negated/suspected/family history), and active prescribed medications into "profile_suggestions" (leave [] if none; put clean drug names only without status tags like "(planned)").
4. Start your reply with the exact block below so HealthMate can auto-import it back into the app, followed by your explanation and advice in plain text:

【HEALTHMATE_IMPORT】
{
  "reports": [
    {
      "date": "YYYY-MM-DD",
      "type": "report",
      "title": "Report Title",
      "photo_indices": [0],
      "content": "Clean medical findings and values..."
    }
  ],
  "profile_suggestions": {
    "allergies": [],
    "conditions": [],
    "medications": []
  }
}
【/HEALTHMATE_IMPORT】''';
    }

    return '''今天是 $todayStr。请帮我整理这 $photoCount 张医院报告/病历照片（编号 P0 到 P${photoCount - 1}）：
${cornerHintZh}1. 若照片包含多份不同日期或不同项目的文件，请分别拆成多条；若同一份报告有正反面或多页，请在 photo_indices 中按正确页序合并。
2. 准确识别日期（YYYY-MM-DD）、类型（"report"|"medicalNote"|"prescription"|"other"）和简洁名称；严禁幻觉——若输液瓶弧面、反光、倒置或模糊导致药名/剂量无法看清，严禁猜测或臆造药名，务必标注“[模糊/待核实]”。若是医院纸质报告且印有完整年月日则按纸面日期，若是家用仪器屏幕照片（血压计、血糖仪、体温计等）或只有“月-日”缺少年份，仪器时钟常未校准，请一律按今天（$todayStr）填写 date。整理正文时请去除患者姓名、电话、住址、身份证/就诊卡号及医院广告页脚，指标之间用分号或逗号连接（不要输出 \\n 字符）。
3. 若处方、病历或报告中明确出现过敏史、已确诊慢性病/诊断（排除否认/待排/家族史）及当前医嘱用药，请务必提取填入 profile_suggestions（allergies 填过敏原，conditions 填慢病/诊断名，medications 仅填干净药名，勿带“（拟调整）”“（拟加用）”或前缀动词“予”）；没有则留空 []。
4. 请先严格保留并输出下方【HEALTHMATE_IMPORT】...【/HEALTHMATE_IMPORT】格式的结构化 JSON（把示例文字替换为真实内容，方便 App 一键导入），然后再在下方写出通俗解读与就医建议：

【HEALTHMATE_IMPORT】
{
  "reports": [
    {
      "date": "YYYY-MM-DD",
      "type": "report",
      "title": "检查/病历名称",
      "photo_indices": [0],
      "content": "去隐私后的关键指标与诊断结论..."
    }
  ],
  "profile_suggestions": {
    "allergies": [],
    "conditions": [],
    "medications": []
  }
}
【/HEALTHMATE_IMPORT】''';
  }

  /// 收集已有记录中的本地原图路径（去重并限制上限）
  static List<String> collectExistingPhotoPaths(
    List<HealthRecord> records, {
    int maxCount = 9,
  }) {
    final result = <String>[];
    final seen = <String>{};
    for (final r in records) {
      if (r.isDeleted) continue;
      for (final path in r.photoPaths) {
        if (path.trim().isEmpty) continue;
        if (!seen.add(path)) continue;
        if (File(path).existsSync()) {
          result.add(path);
          if (result.length >= maxCount) return result;
        }
      }
    }
    return result;
  }

  static final RegExp _importBlockRegex = RegExp(
    r'(?:【HEALTHMATE_IMPORT】|\[HEALTHMATE_IMPORT\])\s*([\s\S]*?)\s*(?:【/HEALTHMATE_IMPORT】|\[/HEALTHMATE_IMPORT\])',
    caseSensitive: false,
  );

  static final RegExp _legacyBlockRegex = RegExp(
    r'【报告校对[:：]\s*([^\n】]+)】\s*([\s\S]*?)\s*【/报告校对】',
  );

  static bool _isTemplatePlaceholderReport(AiAnalyzedReport r) {
    final title = r.title.trim();
    final content = r.content.trim();
    if (title == 'Report Title' || title == '检查/病历名称') {
      return true;
    }
    if (content.startsWith('Clean medical findings') ||
        content.startsWith('去隐私后的关键指标')) {
      return true;
    }
    return false;
  }

  /// 解析外部 AI 回复：兼容新版【HEALTHMATE_IMPORT】JSON、裸 JSON 与旧版【报告校对】块
  static ParsedAiResponse parseExternalAiResponse(String rawReply) {
    final text = rawReply.trim();
    if (text.isEmpty) {
      return const ParsedAiResponse(remainingAdvice: '');
    }

    final importMatches = _importBlockRegex.allMatches(text).toList();
    for (final importMatch in importMatches.reversed) {
      final jsonBody = importMatch.group(1) ?? '';
      try {
        final batch = AiVisionService.parseBatchAnalysisJson(
          jsonBody,
          photoCount: 0,
        );
        final realReports = batch.reports
            .where((r) => !_isTemplatePlaceholderReport(r))
            .toList(growable: false);
        if (realReports.isEmpty) continue;

        final items = realReports
            .map((r) => ParsedAiReportItem(
                  dateStr: r.eventDate != null
                      ? _formatDateTime(r.eventDate!, dateOnly: true)
                      : null,
                  parsedDate: r.eventDate,
                  type: r.type,
                  title: r.title,
                  photoIndices: r.photoIndices,
                  correctedContent: r.content,
                ))
            .toList(growable: false);
        var advice =
            text.replaceRange(importMatch.start, importMatch.end, '').trim();
        advice = advice.replaceAll(_importBlockRegex, '').trim();
        return ParsedAiResponse(
          reports: items,
          profileSuggestions: batch.profileSuggestions,
          remainingAdvice: advice,
        );
      } catch (_) {}
    }

    // 尝试提取 Markdown 代码块中的 JSON（适配千问/豆包等未保留外层标签、仅输出代码块或点击“复制代码”的场景）
    final fenceRegex = RegExp(r'```(?:json)?\s*([\s\S]*?)\s*```', caseSensitive: false);
    final fenceMatches = fenceRegex.allMatches(text).toList();
    for (final fenceMatch in fenceMatches.reversed) {
      final candidate = fenceMatch.group(1) ?? '';
      if (!candidate.contains('"reports"')) continue;
      try {
        final batch = AiVisionService.parseBatchAnalysisJson(
          candidate,
          photoCount: 0,
        );
        final realReports = batch.reports
            .where((r) => !_isTemplatePlaceholderReport(r))
            .toList(growable: false);
        if (realReports.isEmpty) continue;
        final items = realReports
            .map((r) => ParsedAiReportItem(
                  dateStr: r.eventDate != null
                      ? _formatDateTime(r.eventDate!, dateOnly: true)
                      : null,
                  parsedDate: r.eventDate,
                  type: r.type,
                  title: r.title,
                  photoIndices: r.photoIndices,
                  correctedContent: r.content,
                ))
            .toList(growable: false);
        final advice =
            text.replaceRange(fenceMatch.start, fenceMatch.end, '').trim();
        return ParsedAiResponse(
          reports: items,
          profileSuggestions: batch.profileSuggestions,
          remainingAdvice: advice,
        );
      } catch (_) {}
    }

    // 尝试裸 JSON（无代码块包裹）
    if (text.contains('"reports"') && text.contains('{')) {
      try {
        final batch = AiVisionService.parseBatchAnalysisJson(text, photoCount: 0);
        final realReports = batch.reports
            .where((r) => !_isTemplatePlaceholderReport(r))
            .toList(growable: false);
        if (realReports.isNotEmpty) {
          final items = realReports
              .map((r) => ParsedAiReportItem(
                    dateStr: r.eventDate != null
                        ? _formatDateTime(r.eventDate!, dateOnly: true)
                        : null,
                    parsedDate: r.eventDate,
                    type: r.type,
                    title: r.title,
                    photoIndices: r.photoIndices,
                    correctedContent: r.content,
                  ))
              .toList(growable: false);
          return ParsedAiResponse(
            reports: items,
            profileSuggestions: batch.profileSuggestions,
            remainingAdvice: '',
          );
        }
      } catch (_) {}
    }

    // 兼容旧版【报告校对：YYYY-MM-DD 名称】...【/报告校对】
    final legacyMatches = _legacyBlockRegex.allMatches(text).toList();
    if (legacyMatches.isNotEmpty) {
      final items = <ParsedAiReportItem>[];
      var stripped = text;
      for (final m in legacyMatches.reversed) {
        stripped = stripped.replaceRange(m.start, m.end, '');
      }
      for (final m in legacyMatches) {
        final header = (m.group(1) ?? '').trim();
        final body = (m.group(2) ?? '').trim();
        final dateMatch = RegExp(r'(\d{4}-\d{1,2}-\d{1,2})').firstMatch(header);
        final parsedDate =
            dateMatch != null ? DateTime.tryParse(dateMatch.group(1)!) : null;
        final title = dateMatch != null
            ? header.replaceFirst(dateMatch.group(0)!, '').trim()
            : header;
        items.add(ParsedAiReportItem(
          dateStr: dateMatch?.group(1),
          parsedDate: parsedDate,
          title: title.isNotEmpty ? title : 'Report',
          correctedContent: body,
        ));
      }
      return ParsedAiResponse(
        reports: items,
        remainingAdvice: stripped.trim(),
      );
    }

    return ParsedAiResponse(remainingAdvice: text);
  }

  static ParsedAiResponse parseAiResponse(String rawReply) =>
      parseExternalAiResponse(rawReply);

  /// 若外部 AI 回复按 1..N（而非 0..N-1）填写了 photo_indices，自动整体平移 -1 校正
  static List<ParsedAiReportItem> normalizeBatchReportIndices(
    List<ParsedAiReportItem> reports,
    int photoCount,
  ) {
    if (photoCount <= 0 || reports.isEmpty) return reports;
    final allRaw = <int>[];
    for (final r in reports) {
      allRaw.addAll(r.photoIndices);
    }
    final isOneBased = allRaw.isNotEmpty &&
        !allRaw.contains(0) &&
        allRaw.every((idx) => idx >= 1 && idx <= photoCount) &&
        allRaw.contains(photoCount);
    if (!isOneBased) return reports;
    return reports
        .map((r) => ParsedAiReportItem(
              dateStr: r.dateStr,
              parsedDate: r.parsedDate,
              type: r.type,
              title: r.title,
              photoIndices: r.photoIndices
                  .map((idx) => idx - 1)
                  .where((idx) => idx >= 0 && idx < photoCount)
                  .toList(growable: false),
              correctedContent: r.correctedContent,
            ))
        .toList(growable: false);
  }

  static String normalizeForDedup(String raw) =>
      raw.replaceAll(RegExp(r'\s+'), '').toLowerCase();

  /// 合并 AI 返回的 profile_suggestions 与本地医疗关键词/处方药名兜底提取结果
  static AiProfileSuggestions mergeProfileSuggestions({
    AiProfileSuggestions fromAi = const AiProfileSuggestions(),
    List<ParsedAiReportItem> parsedReports = const [],
    List<AiAnalyzedReport> visionReports = const [],
  }) {
    final allergies = <String>[];
    final conditions = <String>[];
    final medications = <String>[];
    final seenAllergy = <String>{};
    final seenCond = <String>{};
    final seenMed = <String>{};

    void addAllergy(String raw) {
      final v = raw.trim();
      if (v.isNotEmpty && seenAllergy.add(v.toLowerCase())) {
        allergies.add(v);
      }
    }

    void addCondition(String raw) {
      final v = raw.trim();
      if (v.isEmpty) return;
      final lower = v.toLowerCase();
      if (conditions.any((c) => c.toLowerCase().contains(lower))) {
        return;
      }
      conditions.removeWhere((c) => lower.contains(c.toLowerCase()));
      if (seenCond.add(lower)) {
        conditions.add(v);
      }
    }

    void addMedication(String raw) {
      final clean = MedicalTextExtractor.normalizeMedicationName(raw);
      if (clean.isEmpty) return;
      final key = MedicalTextExtractor.medicationDedupKey(clean);
      if (key.isEmpty) return;
      final existingIdx = medications.indexWhere(
        (m) => MedicalTextExtractor.medicationDedupKey(m) == key,
      );
      if (existingIdx >= 0) {
        if (clean.length > medications[existingIdx].length) {
          medications[existingIdx] = clean;
        }
        return;
      }
      if (seenMed.add(key)) {
        medications.add(clean);
      }
    }

    fromAi.allergies.forEach(addAllergy);
    fromAi.conditions.forEach(addCondition);
    fromAi.medications.forEach(addMedication);

    void extractFromText(String title, String content, RecordType? type) {
      final combined = '$title\n$content';
      final extracted = MedicalTextExtractor.extractMedicalInfo(
        combined,
        recordType: type ?? MedicalTextExtractor.inferRecordType(combined),
      );
      extracted.allergies.forEach(addAllergy);
      for (final c in extracted.conditions) {
        addCondition(c.name);
      }
      for (final m in extracted.medications) {
        addMedication(m.name);
      }
    }

    for (final r in parsedReports) {
      extractFromText(r.title, r.correctedContent, r.type);
    }
    for (final r in visionReports) {
      extractFromText(r.title, r.content, r.type);
    }

    return AiProfileSuggestions(
      allergies: allergies,
      conditions: conditions,
      medications: medications,
    );
  }
}
