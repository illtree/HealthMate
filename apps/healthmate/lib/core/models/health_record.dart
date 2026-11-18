import 'dart:convert';
import 'package:uuid/uuid.dart';

/// 记录来源
enum RecordSource {
  photo,       // 拍照
  voice,       // 语音输入
  text,        // 文字输入
  aiResponse,  // AI回复（粘贴回来的）
  device,      // 设备数据（血糖仪等，v0.4）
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
///
/// 双时间戳设计：
/// - [eventTime]：健康事件实际发生的时间（用户可修改，默认为录入时间）
/// - [uploadTime]：录入App的时间（系统自动，不可修改）
class HealthRecord {
  final String id;
  final String profileId;      // 所属用户档案
  final DateTime eventTime;    // 事件发生时间（可由用户指定）
  final DateTime uploadTime;   // 录入时间（系统自动）
  final RecordSource source;
  final RecordType type;
  final String content;        // 主要文字内容（OCR/STT/手动输入）
  final String? rawFilePath;   // 原始文件路径（照片/音频），永久保留
  final Map<String, dynamic> structured; // 结构化提取字段
  final List<String> tags;
  final bool isArchived;
  final bool isDeleted;        // 软删除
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

  /// 创建新记录（自动生成ID和uploadTime）
  factory HealthRecord.create({
    required String profileId,
    required RecordSource source,
    required RecordType type,
    required String content,
    DateTime? eventTime,  // 不传则默认为当前时间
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

  /// 用于时间轴显示的摘要（最多50字）
  String get summary {
    if (content.length <= 50) return content;
    return '${content.substring(0, 50)}...';
  }

  /// 来源的中文显示名
  String get sourceLabel {
    switch (source) {
      case RecordSource.photo:      return '📷 拍照';
      case RecordSource.voice:      return '🎙️ 语音';
      case RecordSource.text:       return '✏️ 文字';
      case RecordSource.aiResponse: return '🤖 AI回复';
      case RecordSource.device:     return '📱 设备';
    }
  }

  /// 类型的中文显示名
  String get typeLabel {
    switch (type) {
      case RecordType.report:       return '检查报告';
      case RecordType.prescription: return '处方';
      case RecordType.medicalNote:  return '病历';
      case RecordType.symptom:      return '体感日记';
      case RecordType.medication:   return '用药记录';
      case RecordType.aiReply:      return 'AI建议';
      case RecordType.other:        return '其他';
    }
  }

  HealthRecord copyWith({
    String? content,
    DateTime? eventTime,
    RecordType? type,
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
      rawFilePath: rawFilePath,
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
      structured: map['structured'] != null && (map['structured'] as String).isNotEmpty
          ? Map<String, dynamic>.from(jsonDecode(map['structured'] as String) as Map)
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
