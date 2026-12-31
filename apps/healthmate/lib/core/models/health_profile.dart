import 'package:uuid/uuid.dart';

/// 慢性病记录
class ChronicCondition {
  final String name;
  final String? diagnosedYear; // 确诊时间（年份或 YYYY-MM / YYYY-MM-DD）
  final String? status;
  final String? hospital;
  final String? treatments;
  final String? recommendedTreatments;
  final String? notes;

  const ChronicCondition({
    required this.name,
    this.diagnosedYear,
    this.status,
    this.hospital,
    this.treatments,
    this.recommendedTreatments,
    this.notes,
  });
}

/// 当前用药
class Medication {
  final String id;
  final String name;        // 药品名
  final String? dosage;     // 剂量（如 100mg）
  final String? frequency;  // 频次（如 每日一次）
  final String? purpose;    // 用途
  final bool isActive;      // 是否仍在服用
  final DateTime? startDate;

  const Medication({
    required this.id,
    required this.name,
    this.dosage,
    this.frequency,
    this.purpose,
    this.isActive = true,
    this.startDate,
  });

  factory Medication.create({required String name, String? dosage, String? frequency, String? purpose}) {
    return Medication(
      id: const Uuid().v4(),
      name: name,
      dosage: dosage,
      frequency: frequency,
      purpose: purpose,
    );
  }
}

/// 植入医疗设备（影响MRI等检查）
class MedicalImplant {
  final String id;
  final String name;        // 设备名（如：心脏起搏器、金属支架）
  final String? brand;      // 品牌
  final String? implantDate;// 植入时间
  final String? notes;      // 备注（如：是否MRI兼容）

  const MedicalImplant({
    required this.id,
    required this.name,
    this.brand,
    this.implantDate,
    this.notes,
  });
}

/// 紧急联系人
class EmergencyContact {
  final String name;
  final String phone;
  final String? relationship; // 关系（如：女儿、儿子）

  const EmergencyContact({
    required this.name,
    required this.phone,
    this.relationship,
  });
}

/// 用户健康档案
///
/// 一个App可以有多个档案（老两口各一个）
class HealthProfile {
  final String id;
  final String name;           // 显示名称
  final String? avatarPath;
  final DateTime? birthDate;
  final String? bloodType;     // A+ / A- / B+ / B- / AB+ / AB- / O+ / O-
  final List<String> allergies;             // 过敏原
  final List<ChronicCondition> conditions;  // 慢性病
  final List<Medication> currentMedications;
  final List<MedicalImplant> implants;      // 植入设备
  final List<EmergencyContact> emergencyContacts;
  final DateTime createdAt;
  final DateTime updatedAt;

  const HealthProfile({
    required this.id,
    required this.name,
    this.avatarPath,
    this.birthDate,
    this.bloodType,
    this.allergies = const [],
    this.conditions = const [],
    this.currentMedications = const [],
    this.implants = const [],
    this.emergencyContacts = const [],
    required this.createdAt,
    required this.updatedAt,
  });

  factory HealthProfile.create({required String name, DateTime? birthDate}) {
    final now = DateTime.now();
    return HealthProfile(
      id: const Uuid().v4(),
      name: name,
      birthDate: birthDate,
      createdAt: now,
      updatedAt: now,
    );
  }

  /// 计算年龄
  int? get age {
    if (birthDate == null) return null;
    final today = DateTime.now();
    int age = today.year - birthDate!.year;
    if (today.month < birthDate!.month ||
        (today.month == birthDate!.month && today.day < birthDate!.day)) {
      age--;
    }
    return age;
  }

  /// 生成AI问询上下文摘要（脱敏：不含真实姓名）
  String toAiContext({
    List<String>? recentSymptoms,
    int recentDays = 30,
  }) {
    final buffer = StringBuffer();
    buffer.writeln('📋 我的健康档案（供AI参考）：');
    buffer.writeln('━' * 25);

    // 基本信息（脱敏）
    final ageStr = age != null ? '$age岁' : '年龄未知';
    buffer.writeln('基本信息：$ageStr，血型${bloodType ?? '未填写'}');

    // 过敏
    if (allergies.isNotEmpty) {
      buffer.writeln('⚠️ 过敏：${allergies.join('、')}');
    }

    // 植入设备
    if (implants.isNotEmpty) {
      buffer.writeln('🔩 植入设备：${implants.map((e) => e.name).join('、')}');
    }

    // 慢性病
    if (conditions.isNotEmpty) {
      buffer.writeln('慢性病：${conditions.map((e) => e.name).join('、')}');
    }

    // 当前用药
    final activeMeds = currentMedications.where((m) => m.isActive).toList();
    if (activeMeds.isNotEmpty) {
      buffer.writeln('当前用药：');
      for (final med in activeMeds) {
        final detail = [med.dosage, med.frequency].whereType<String>().join(' ');
        buffer.writeln('  · ${med.name}${detail.isNotEmpty ? '（$detail）' : ''}');
      }
    }

    // 近期症状
    if (recentSymptoms != null && recentSymptoms.isNotEmpty) {
      buffer.writeln('近${recentDays}天记录：');
      for (final s in recentSymptoms.take(5)) {
        buffer.writeln('  · $s');
      }
    }

    buffer.writeln('━' * 25);
    buffer.writeln('我的问题是：');
    buffer.writeln();
    buffer.writeln('⚠️ 以上仅供AI参考，所有建议请遵照医嘱。');

    return buffer.toString();
  }
}
