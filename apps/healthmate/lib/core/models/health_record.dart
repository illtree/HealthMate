import 'dart:convert';
import 'package:uuid/uuid.dart';

/// 记录来源
enum RecordSource {
  photo,       // 拍照
  voice,       // 语音输入
  text,        // 文字输入
  aiResponse,  // AI回复
  device,      // 设备数据
}

/// 记录类型
enum RecordType {
  report,       // 检验/检查报告
  prescription, // 处方
  medicalNote,  // 病历/诊断记录
  symptom,      // 症状/体感日记
  medication,   // 用药记录
  aiReply,      // AI建议
  other,        // 其他
}

/// 核心健康记录 - 所有记录的统一数据模型
class HealthRecord {
  static const String kStructuredPhotoPathsKey = 'photo_paths';
  static const String kStructuredPhotoHashesKey = 'photo_hashes';
  static const String kStructuredCustomTitleKey = 'custom_title';
  static const String kStructuredDocIdsKey = 'doc_ids';
  static const String kStructuredPageNumKey = 'page_num';
  static const String kStructuredPageTotalKey = 'page_total';
  static const String kStructuredPendingAiKey = 'pending_ai';

  final String id;
  final String profileId;
  final DateTime eventTime;
  final DateTime uploadTime;
  final RecordSource source;
  final RecordType type;
  final String content;
  final String? rawFilePath;
  final Map<String, dynamic> structured;
  final List<String> tags;
  final bool isArchived;
  final bool isDeleted;
  final DateTime? deletedAt;

  const HealthRecord({
    required this.id,
    required this.profileId,
    required this.eventTime,
    required this.uploadTime,
    required this.source,
    required this.type,
    required this.content,
    this.rawFilePath,
    this.structured = const {},
    this.tags = const [],
    this.isArchived = false,
    this.isDeleted = false,
    this.deletedAt,
  });

  factory HealthRecord.create({
    required String profileId,
    required RecordSource source,
    required RecordType type,
    required String content,
    DateTime? eventTime,
    String? rawFilePath,
    Map<String, dynamic>? structured,
    List<String>? tags,
  }) {
    final now = DateTime.now();
    return HealthRecord(
      id: const Uuid().v4(),
      profileId: profileId,
      eventTime: eventTime ?? now,
      uploadTime: now,
      source: source,
      type: type,
      content: content,
      rawFilePath: rawFilePath,
      structured: structured ?? {},
      tags: tags ?? [],
    );
  }

  /// 是否属于“已保存原图但尚未经过 AI 整理”的记录
  bool get isPendingAi => structured[kStructuredPendingAiKey] == true;

  /// 该条记录关联的全部原图本地路径（兼容单图 rawFilePath 与多页 photo_paths）
  List<String> get photoPaths {
    final result = <String>[];
    final seen = <String>{};
    void addPath(String? raw) {
      final path = raw?.trim();
      if (path != null && path.isNotEmpty && seen.add(path)) {
        result.add(path);
      }
    }

    addPath(rawFilePath);
    final extra = structured[kStructuredPhotoPathsKey];
    if (extra is List) {
      for (final item in extra) {
        addPath(item?.toString());
      }
    }
    return List<String>.unmodifiable(result);
  }

  int get photoCount => photoPaths.length;

  /// 已记录的原图 SHA-256 哈希集合（用于识图前跳过完全相同的原图以节省 AI Token）
  List<String> get photoHashes {
    final raw = structured[kStructuredPhotoHashesKey];
    if (raw is List) {
      return raw
          .map((e) => e?.toString().trim().toLowerCase() ?? '')
          .where((e) => e.isNotEmpty)
          .toList(growable: false);
    }
    return const [];
  }

  String? get customTitle {
    final title = structured[kStructuredCustomTitleKey]?.toString().trim();
    return (title != null && title.isNotEmpty) ? title : null;
  }

  List<String> get storedDocIds {
    final raw = structured[kStructuredDocIdsKey];
    if (raw is List) {
      return raw
          .map((e) => e?.toString().trim().toUpperCase() ?? '')
          .where((e) => e.isNotEmpty)
          .toList(growable: false);
    }
    return const [];
  }

  int? get storedPageNumber {
    final raw = structured[kStructuredPageNumKey];
    if (raw is int) return raw;
    return int.tryParse(raw?.toString() ?? '');
  }

  int? get storedPageTotal {
    final raw = structured[kStructuredPageTotalKey];
    if (raw is int) return raw;
    return int.tryParse(raw?.toString() ?? '');
  }

  String get summary {
    final flat = content.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (flat.length <= 50) return flat;
    return '${flat.substring(0, 50)}...';
  }

  String get sourceLabel {
    switch (source) {
      case RecordSource.photo:
        return '📷 拍照';
      case RecordSource.voice:
        return '🎙️ 语音';
      case RecordSource.text:
        return '✏️ 文字';
      case RecordSource.aiResponse:
        return '🤖 AI回复';
      case RecordSource.device:
        return '📱 设备';
    }
  }

  String get typeLabel => localizedTypeLabel(false);

  String localizedTypeLabel(bool isEnglish) {
    if (isEnglish) {
      switch (type) {
        case RecordType.report:
          return 'Lab / Imaging Report';
        case RecordType.medicalNote:
          return 'Clinic / Discharge Note';
        case RecordType.prescription:
          return 'Prescription / Meds';
        case RecordType.symptom:
          return 'Symptom Note';
        case RecordType.medication:
          return 'Medication Log';
        case RecordType.aiReply:
          return 'AI Reply';
        case RecordType.other:
          return 'Other';
      }
    }
    switch (type) {
      case RecordType.report:
        return '检查报告';
      case RecordType.medicalNote:
        return '门诊/出院记录';
      case RecordType.prescription:
        return '处方/用药';
      case RecordType.symptom:
        return '体感日记';
      case RecordType.medication:
        return '用药记录';
      case RecordType.aiReply:
        return 'AI 建议';
      case RecordType.other:
        return '其他';
    }
  }

  HealthRecord copyWith({
    String? content,
    DateTime? eventTime,
    RecordType? type,
    String? rawFilePath,
    List<String>? tags,
    Map<String, dynamic>? structured,
    bool? isArchived,
    bool? isDeleted,
    DateTime? deletedAt,
  }) {
    return HealthRecord(
      id: id,
      profileId: profileId,
      eventTime: eventTime ?? this.eventTime,
      uploadTime: uploadTime,
      source: source,
      type: type ?? this.type,
      content: content ?? this.content,
      rawFilePath: rawFilePath ?? this.rawFilePath,
      structured: structured ?? this.structured,
      tags: tags ?? this.tags,
      isArchived: isArchived ?? this.isArchived,
      isDeleted: isDeleted ?? this.isDeleted,
      deletedAt: deletedAt ?? this.deletedAt,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'profile_id': profileId,
      'event_time': eventTime.toIso8601String(),
      'upload_time': uploadTime.toIso8601String(),
      'source': source.name,
      'type': type.name,
      'content': content,
      'raw_file_path': rawFilePath,
      'structured': jsonEncode(structured),
      'tags': tags.join(','),
      'is_archived': isArchived ? 1 : 0,
      'is_deleted': isDeleted ? 1 : 0,
      'deleted_at': deletedAt?.toIso8601String(),
    };
  }

  factory HealthRecord.fromMap(Map<String, dynamic> map) {
    return HealthRecord(
      id: map['id'] as String,
      profileId: map['profile_id'] as String,
      eventTime: DateTime.parse(map['event_time'] as String),
      uploadTime: DateTime.parse(map['upload_time'] as String),
      source: RecordSource.values.byName(map['source'] as String),
      type: RecordType.values.byName(map['type'] as String),
      content: map['content'] as String,
      rawFilePath: map['raw_file_path'] as String?,
      structured: map['structured'] != null &&
              (map['structured'] as String).isNotEmpty
          ? Map<String, dynamic>.from(
              jsonDecode(map['structured'] as String) as Map)
          : {},
      tags: (map['tags'] as String).isEmpty
          ? []
          : (map['tags'] as String).split(','),
      isArchived: map['is_archived'] == 1,
      isDeleted: map['is_deleted'] == 1,
      deletedAt: map['deleted_at'] != null
          ? DateTime.parse(map['deleted_at'] as String)
          : null,
    );
  }
}
