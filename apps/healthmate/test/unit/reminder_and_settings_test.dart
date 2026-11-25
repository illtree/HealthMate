import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:healthmate/core/models/health_profile.dart';
import 'package:healthmate/features/settings/reminder_service.dart';
import 'package:healthmate/features/settings/settings_page.dart';
import 'package:healthmate/shared/theme/app_theme.dart';

void main() {
  group('MedicationReminder', () {
    test('toJson/fromJson 序列化往返一致', () {
      const original = MedicationReminder(
        id: 'rem-1',
        medicationName: '二甲双胍',
        profileId: 'prof-1',
        time: TimeOfDay(hour: 8, minute: 30),
        weekdays: [true, true, true, true, true, false, false],
        isEnabled: true,
        status: ReminderStatus.reminded,
      );

      final json = original.toJson();
      final restored = MedicationReminder.fromJson(json);

      expect(restored.id, equals(original.id));
      expect(restored.medicationName, equals('二甲双胍'));
      expect(restored.profileId, equals('prof-1'));
      expect(restored.time.hour, equals(8));
      expect(restored.time.minute, equals(30));
      expect(restored.weekdays, equals(original.weekdays));
      expect(restored.isEnabled, isTrue);
      expect(restored.status, equals(ReminderStatus.reminded));
    });

    test('createReminder 默认每天提醒且状态为 active', () {
      final reminder = ReminderService.createReminder(
        medicationName: '降压药',
        profileId: 'prof-1',
        time: const TimeOfDay(hour: 9, minute: 0),
      );

      expect(reminder.id, startsWith('reminder-'));
      expect(reminder.weekdays, equals(List.filled(7, true)));
      expect(reminder.isEnabled, isTrue);
      expect(reminder.status, equals(ReminderStatus.active));
    });

    test('nextReminderDateTime 禁用时返回 null，启用时返回未来时间', () {
      final disabled = ReminderService.createReminder(
        medicationName: '阿司匹林',
        profileId: 'prof-1',
        time: const TimeOfDay(hour: 8, minute: 0),
      ).copyWith(isEnabled: false);

      expect(disabled.nextReminderDateTime, isNull);
      expect(disabled.shouldRemindToday, isFalse);

      final enabled = ReminderService.createReminder(
        medicationName: '阿司匹林',
        profileId: 'prof-1',
        time: const TimeOfDay(hour: 8, minute: 0),
      );

      final next = enabled.nextReminderDateTime;
      expect(next, isNotNull);
      expect(next!.isAfter(DateTime.now()), isTrue);
    });
  });

  group('FontSizeNotifier', () {
    test('字号缩放比例正确', () {
      final notifier = FontSizeNotifier();
      expect(notifier.state, equals(FontSizePreference.standard));
      expect(notifier.scale, equals(1.0));

      notifier.set(FontSizePreference.large);
      expect(notifier.scale, equals(1.2));

      notifier.set(FontSizePreference.huge);
      expect(notifier.scale, equals(1.4));
    });
  });

  group('HealthProfile.toAiContext 扩展验证', () {
    test('包含植入设备、近期症状、过滤停用药物，且脱敏与免责声明完整', () {
      final profile = HealthProfile(
        id: 'p1',
        name: '李阿姨',
        bloodType: 'O+',
        implants: const [
          MedicalImplant(id: 'imp-1', name: '心脏起搏器'),
        ],
        currentMedications: const [
          Medication(id: 'm1', name: '氨氯地平', dosage: '5mg', isActive: true),
          Medication(id: 'm2', name: '旧感冒药', isActive: false),
        ],
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );

      final context = profile.toAiContext(
        recentSymptoms: ['早上头晕', '血压150/95'],
        recentDays: 7,
      );

      expect(context, contains('心脏起搏器'));
      expect(context, contains('氨氯地平'));
      expect(context, isNot(contains('旧感冒药')));
      expect(context, contains('近7天记录'));
      expect(context, contains('早上头晕'));
      expect(context, isNot(contains('李阿姨')));
      expect(context, contains('遵照医嘱'));
    });
  });
}
