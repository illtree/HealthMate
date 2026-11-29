import 'dart:io';
import '../models/health_profile.dart';
import '../models/health_record.dart';
import 'ocr_post_processor.dart';

/// AI 问诊上下文格式化工具（纯 Dart 逻辑，便于单元测试回归）
class AiExportFormatter {
  static String _cleanRecordContent(HealthRecord record) {
    if (record.source == RecordSource.photo) {
      return OcrPostProcessor.stripIrrelevantReportFields(record.content);
    }
    return record.content;
  }

  static String buildFullPrompt({
    required HealthProfile profile,
    required List<HealthRecord> records,
    String? gender,
    bool includeBasicInfo = true,
    bool includeAllergies = true,
    bool includeImplants = true,
    bool includeConditions = true,
    bool includeMedications = true,
    bool includeRecords = true,
    bool includeFullContent = true,
    String rangeHeading = '近期健康记录：',
    int? maxRecords,
    int maxRecordChars = 1600,
  }) {
    final buffer = StringBuffer();
    buffer.writeln('📋 我的健康档案（供AI参考）：');
    buffer.writeln('━' * 25);

    if (includeBasicInfo) {
      final parts = <String>[
        if (gender != null && gender.trim().isNotEmpty) '性别${gender.trim()}',
        profile.age != null ? '${profile.age}岁' : '年龄未知',
        '血型${profile.bloodType ?? '未填写'}',
      ];
      buffer.writeln('基本信息：${parts.join('，')}');
    }

    if (includeAllergies && profile.allergies.isNotEmpty) {
      buffer.writeln('⚠️ 过敏：${profile.allergies.join('、')}');
    }

    if (includeImplants && profile.implants.isNotEmpty) {
      buffer.writeln(
        '🔩 植入设备：${profile.implants.map((e) => e.name).join('、')}',
      );
    }

    if (includeConditions && profile.conditions.isNotEmpty) {
      buffer.writeln('慢性病：${profile.conditions.map((e) => e.name).join('、')}');
    }

    if (includeMedications) {
      final activeMeds =
          profile.currentMedications.where((m) => m.isActive).toList();
      if (activeMeds.isNotEmpty) {
        buffer.writeln('当前用药：');
        for (final med in activeMeds) {
          final detail = [med.dosage, med.frequency]
              .whereType<String>()
              .where((s) => s.trim().isNotEmpty)
              .join(' ');
          buffer.writeln(
            '  · ${med.name}${detail.isNotEmpty ? '（$detail）' : ''}',
          );
        }
      }
    }

    if (includeRecords && records.isNotEmpty) {
      buffer.writeln(rangeHeading);
      final limit = maxRecords ?? 20;
      final selected = records.take(limit).toList();

      for (final r in selected) {
        final dt = r.eventTime;
        final date =
            '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
        if (!includeFullContent) {
          buffer.writeln('  · $date ${r.typeLabel}：${r.summary}');
          continue;
        }

        final normalized = _cleanRecordContent(r)
            .replaceAll('\r\n', '\n')
            .replaceAll(RegExp(r'\n{3,}'), '\n\n')
            .trim();
        final body = normalized.length > maxRecordChars
            ? '${normalized.substring(0, maxRecordChars)}…（内容较长已截断，完整原图可在记录详情查看）'
            : normalized;
        if (body.contains('\n')) {
          final indented = body.split('\n').map((l) => '    $l').join('\n');
          buffer.writeln('  · $date ${r.typeLabel}：');
          buffer.writeln(indented);
        } else {
          buffer.writeln('  · $date ${r.typeLabel}：$body');
        }
      }
    }

    buffer.writeln('━' * 25);
    buffer.writeln('我的问题是：');
    buffer.writeln();
    buffer.writeln('⚠️ 以上仅供AI参考，所有建议请遵照医嘱。');
    return buffer.toString();
  }

  static String buildSingleRecordPrompt(
    HealthRecord record, {
    HealthProfile? profile,
    String? gender,
  }) {
    final buffer = StringBuffer();
    final dt = record.eventTime;
    final hasClock = dt.hour != 0 || dt.minute != 0;
    final dateStr =
        '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}'
        '${hasClock ? ' ${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}' : ''}';

    buffer.writeln('📋 单条健康记录（供AI参考）：');
    buffer.writeln('记录类型：${record.typeLabel}');
    buffer.writeln('记录时间：$dateStr');

    if (profile != null) {
      final parts = <String>[
        if (gender != null && gender.trim().isNotEmpty) '性别${gender.trim()}',
        if (profile.age != null) '${profile.age}岁',
        if (profile.bloodType != null && profile.bloodType!.trim().isNotEmpty)
          '血型${profile.bloodType}',
      ];
      if (parts.isNotEmpty) {
        buffer.writeln('基本信息：${parts.join('，')}');
      }
      if (profile.allergies.isNotEmpty) {
        buffer.writeln('⚠️ 过敏：${profile.allergies.join('、')}');
      }
      if (profile.conditions.isNotEmpty) {
        buffer.writeln(
          '既往慢性病：${profile.conditions.map((e) => e.name).join('、')}',
        );
      }
      final activeMeds =
          profile.currentMedications.where((m) => m.isActive).toList();
      if (activeMeds.isNotEmpty) {
        buffer.writeln(
          '当前用药：${activeMeds.map((m) => m.name).join('、')}',
        );
      }
    }

    buffer.writeln('━' * 20);
    buffer.writeln(_cleanRecordContent(record).trim());
    buffer.writeln('━' * 20);
    buffer.writeln('请结合以上记录帮我解读重点指标与注意事项（仅供参考，所有建议请遵照医嘱）：');
    return buffer.toString();
  }

  static List<String> collectExistingPhotoPaths(
    Iterable<HealthRecord> records, {
    int maxCount = 9,
  }) {
    final result = <String>[];
    final seen = <String>{};
    for (final r in records) {
      if (result.length >= maxCount) break;
      final path = r.rawFilePath?.trim();
      if (path == null || path.isEmpty || seen.contains(path)) continue;
      if (File(path).existsSync()) {
        seen.add(path);
        result.add(path);
      }
    }
    return result;
  }
}
