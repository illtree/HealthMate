import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:timezone/data/latest_all.dart' as tz;
import 'package:timezone/timezone.dart' as tz;

// ─────────────────── 数据模型 ───────────────────

/// 提醒状态机
enum ReminderStatus {
  active,    // 进行中
  reminded,  // 已提醒（等待确认）
  confirmed, // 已确认（今日已服）
  skipped,   // 已跳过（今日未服）
}

/// 单条用药提醒配置
class MedicationReminder {
  final String id;
  final String medicationName;
  final String profileId;
  final TimeOfDay time;      // 提醒时间
  final List<bool> weekdays; // 7天，index 0=周一，6=周日
  final bool isEnabled;
  final ReminderStatus status;

  const MedicationReminder({
    required this.id,
    required this.medicationName,
    required this.profileId,
    required this.time,
    required this.weekdays,
    this.isEnabled = true,
    this.status = ReminderStatus.active,
  });

  /// 转换为 JSON（存储用）
  Map<String, dynamic> toJson() => {
    'id': id,
    'medicationName': medicationName,
    'profileId': profileId,
    'hour': time.hour,
    'minute': time.minute,
    'weekdays': weekdays,
    'isEnabled': isEnabled,
    'status': status.name,
  };

  factory MedicationReminder.fromJson(Map<String, dynamic> json) {
    return MedicationReminder(
      id: json['id'] as String,
      medicationName: json['medicationName'] as String,
      profileId: json['profileId'] as String,
      time: TimeOfDay(hour: json['hour'] as int, minute: json['minute'] as int),
      weekdays: List<bool>.from(json['weekdays'] as List),
      isEnabled: json['isEnabled'] as bool? ?? true,
      status: ReminderStatus.values.firstWhere(
        (s) => s.name == json['status'],
        orElse: () => ReminderStatus.active,
      ),
    );
  }

  MedicationReminder copyWith({
    bool? isEnabled,
    ReminderStatus? status,
  }) {
    return MedicationReminder(
      id: id,
      medicationName: medicationName,
      profileId: profileId,
      time: time,
      weekdays: weekdays,
      isEnabled: isEnabled ?? this.isEnabled,
      status: status ?? this.status,
    );
  }

  /// 是否今天要提醒
  bool get shouldRemindToday {
    if (!isEnabled) return false;
    final weekday = DateTime.now().weekday; // 1=周一，7=周日
    final index = weekday - 1;
    return index < weekdays.length && weekdays[index];
  }

  /// 下一次提醒时间（今天或明天）
  DateTime? get nextReminderDateTime {
    if (!isEnabled) return null;
    final now = DateTime.now();
    final todayTime = DateTime(now.year, now.month, now.day, time.hour, time.minute);

    // 查找从今天起的下一个有效提醒日
    for (int dayOffset = 0; dayOffset < 8; dayOffset++) {
      final candidate = todayTime.add(Duration(days: dayOffset));
      if (candidate.isAfter(now)) {
        final weekday = candidate.weekday - 1; // 0=周一
        if (weekday < weekdays.length && weekdays[weekday]) {
          return candidate;
        }
      }
    }
    return null;
  }
}

// ─────────────────── ReminderService ───────────────────

/// 用药提醒服务
///
/// 职责：
/// 1. 管理提醒配置（增删改查），持久化到 SecureStorage
/// 2. 调度 flutter_local_notifications 准时推送
/// 3. 状态机：active → reminded → confirmed/skipped → (下个周期 active)
class ReminderService {
  static const _storageKey = 'medication_reminders';
  static const _storage = FlutterSecureStorage();

  static final _plugin = FlutterLocalNotificationsPlugin();
  static bool _initialized = false;

  // ─── 初始化 ───

  /// 在 App 启动时调用一次
  static Future<void> initialize() async {
    if (_initialized) return;

    // 时区初始化
    tz.initializeTimeZones();

    // 通知插件初始化
    const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
    const initSettings = InitializationSettings(android: androidInit);
    await _plugin.initialize(
      initSettings,
      onDidReceiveNotificationResponse: _onNotificationTapped,
    );

    _initialized = true;
  }

  static void _onNotificationTapped(NotificationResponse response) {
    // 点击通知时：通知详情在 payload（reminder id）
    // 此处仅记录，UI 层可通过 stream 响应
    debugPrint('[ReminderService] 通知被点击: ${response.payload}');
  }

  // ─── 存储 ───

  Future<List<MedicationReminder>> loadAll() async {
    final raw = await _storage.read(key: _storageKey);
    if (raw == null || raw.isEmpty) return [];
    final list = jsonDecode(raw) as List<dynamic>;
    return list.map((e) => MedicationReminder.fromJson(e as Map<String, dynamic>)).toList();
  }

  Future<void> _saveAll(List<MedicationReminder> reminders) async {
    final json = jsonEncode(reminders.map((r) => r.toJson()).toList());
    await _storage.write(key: _storageKey, value: json);
  }

  // ─── CRUD ───

  Future<void> addReminder(MedicationReminder reminder) async {
    final all = await loadAll();
    all.add(reminder);
    await _saveAll(all);
    if (reminder.isEnabled) {
      await _scheduleReminder(reminder);
    }
  }

  Future<void> updateReminder(MedicationReminder reminder) async {
    final all = await loadAll();
    final idx = all.indexWhere((r) => r.id == reminder.id);
    if (idx < 0) return;
    all[idx] = reminder;
    await _saveAll(all);
    // 取消旧提醒，重新调度
    await _cancelReminder(reminder.id);
    if (reminder.isEnabled) {
      await _scheduleReminder(reminder);
    }
  }

  Future<void> deleteReminder(String reminderId) async {
    final all = await loadAll();
    all.removeWhere((r) => r.id == reminderId);
    await _saveAll(all);
    await _cancelReminder(reminderId);
  }

  Future<void> confirmReminder(String reminderId) async {
    final all = await loadAll();
    final idx = all.indexWhere((r) => r.id == reminderId);
    if (idx < 0) return;
    all[idx] = all[idx].copyWith(status: ReminderStatus.confirmed);
    await _saveAll(all);
  }

  Future<void> skipReminder(String reminderId) async {
    final all = await loadAll();
    final idx = all.indexWhere((r) => r.id == reminderId);
    if (idx < 0) return;
    all[idx] = all[idx].copyWith(status: ReminderStatus.skipped);
    await _saveAll(all);
  }

  /// 每天凌晨重置状态（由系统调度，或App启动时检查）
  Future<void> resetDailyStatus() async {
    final all = await loadAll();
    bool changed = false;
    final reset = all.map((r) {
      if (r.status == ReminderStatus.confirmed || r.status == ReminderStatus.skipped) {
        changed = true;
        return r.copyWith(status: ReminderStatus.active);
      }
      return r;
    }).toList();
    if (changed) await _saveAll(reset);
  }

  // ─── 通知调度 ───

  Future<void> _scheduleReminder(MedicationReminder reminder) async {
    final next = reminder.nextReminderDateTime;
    if (next == null) return;

    final tzNext = tz.TZDateTime.from(next, tz.local);
    final notifId = reminder.id.hashCode.abs() % 100000;

    await _plugin.zonedSchedule(
      notifId,
      '💊 用药提醒',
      '该服用「${reminder.medicationName}」了，请按时服药。',
      tzNext,
      const NotificationDetails(
        android: AndroidNotificationDetails(
          'medication_reminder',
          '用药提醒',
          channelDescription: '按时用药提醒通知',
          importance: Importance.high,
          priority: Priority.high,
          icon: '@mipmap/ic_launcher',
          // 老年人：大字体、高优先级
          styleInformation: BigTextStyleInformation(
            '该服用药物了，请按时服药。\n⚠️ 所有用药请遵照医嘱',
          ),
        ),
      ),
      androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
      uiLocalNotificationDateInterpretation:
          UILocalNotificationDateInterpretation.absoluteTime,
      payload: reminder.id,
      matchDateTimeComponents: DateTimeComponents.dayOfWeekAndTime,
    );

    debugPrint('[ReminderService] 已调度提醒：${reminder.medicationName} at $tzNext');
  }

  Future<void> _cancelReminder(String reminderId) async {
    final notifId = reminderId.hashCode.abs() % 100000;
    await _plugin.cancel(notifId);
    debugPrint('[ReminderService] 已取消提醒：$reminderId');
  }

  /// 重新调度所有已启用的提醒（App 重启后调用）
  Future<void> rescheduleAll() async {
    final all = await loadAll();
    for (final reminder in all.where((r) => r.isEnabled)) {
      await _scheduleReminder(reminder);
    }
    debugPrint('[ReminderService] 已重新调度 ${all.where((r) => r.isEnabled).length} 个提醒');
  }

  /// 创建新提醒（辅助工厂方法）
  static MedicationReminder createReminder({
    required String medicationName,
    required String profileId,
    required TimeOfDay time,
    List<bool>? weekdays,
  }) {
    return MedicationReminder(
      id: 'reminder-${DateTime.now().millisecondsSinceEpoch}',
      medicationName: medicationName,
      profileId: profileId,
      time: time,
      // 默认：每天提醒
      weekdays: weekdays ?? List.filled(7, true),
    );
  }
}

// ─────────────────── Riverpod Provider ───────────────────

final reminderServiceProvider = Provider<ReminderService>((ref) => ReminderService());

/// 当前档案的提醒列表
final remindersProvider = FutureProvider<List<MedicationReminder>>((ref) async {
  final service = ref.read(reminderServiceProvider);
  final all = await service.loadAll();
  return all;
});
