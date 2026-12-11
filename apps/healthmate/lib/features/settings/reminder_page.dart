import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/database/providers.dart';
import 'reminder_service.dart';

/// 用药提醒管理页面
class ReminderPage extends ConsumerWidget {
  const ReminderPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final remindersAsync = ref.watch(remindersProvider);
    final currentProfileId = ref.watch(currentProfileIdProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('用药提醒')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: currentProfileId == null
            ? null
            : () => _showAddDialog(context, ref, currentProfileId),
        icon: const Icon(Icons.add_alarm),
        label: const Text('添加提醒', style: TextStyle(fontSize: 18)),
        backgroundColor: const Color(0xFF1A7A6E),
        foregroundColor: Colors.white,
      ),
      body: remindersAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('加载失败：$e')),
        data: (allReminders) {
          final reminders = currentProfileId == null
              ? allReminders
              : allReminders.where((r) => r.profileId == currentProfileId).toList();

          if (reminders.isEmpty) {
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.alarm_off, size: 64, color: Colors.grey),
                    SizedBox(height: 16),
                    Text(
                      '还没有设置用药提醒',
                      style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
                    ),
                    SizedBox(height: 8),
                    Text(
                      '点击右下角“添加提醒”，按时提醒吃药',
                      style: TextStyle(fontSize: 16, color: Colors.grey),
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              ),
            );
          }

          return ListView.builder(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
            itemCount: reminders.length,
            itemBuilder: (context, index) {
              final r = reminders[index];
              return _ReminderCard(
                reminder: r,
                onToggle: (enabled) async {
                  await ref
                      .read(reminderServiceProvider)
                      .updateReminder(r.copyWith(isEnabled: enabled));
                  ref.invalidate(remindersProvider);
                },
                onConfirm: () async {
                  await ref.read(reminderServiceProvider).confirmReminder(r.id);
                  ref.invalidate(remindersProvider);
                },
                onDelete: () async {
                  await ref.read(reminderServiceProvider).deleteReminder(r.id);
                  ref.invalidate(remindersProvider);
                },
              );
            },
          );
        },
      ),
    );
  }

  Future<void> _showAddDialog(
    BuildContext context,
    WidgetRef ref,
    String profileId,
  ) async {
    final nameCtrl = TextEditingController();
    TimeOfDay selectedTime = const TimeOfDay(hour: 8, minute: 0);

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: const Text('添加用药提醒'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameCtrl,
                autofocus: true,
                style: const TextStyle(fontSize: 18),
                decoration: const InputDecoration(
                  labelText: '药品名称 *',
                  hintText: '例如：降压药、二甲双胍',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 16),
              OutlinedButton.icon(
                onPressed: () async {
                  final picked = await showTimePicker(
                    context: ctx,
                    initialTime: selectedTime,
                  );
                  if (picked != null) {
                    setState(() => selectedTime = picked);
                  }
                },
                icon: const Icon(Icons.access_time),
                label: Text(
                  '提醒时间：${selectedTime.hour.toString().padLeft(2, '0')}:${selectedTime.minute.toString().padLeft(2, '0')}',
                  style: const TextStyle(fontSize: 18),
                ),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(double.infinity, 52),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            ElevatedButton(
              onPressed: () async {
                final name = nameCtrl.text.trim();
                if (name.isEmpty) return;
                Navigator.pop(ctx);
                final reminder = ReminderService.createReminder(
                  medicationName: name,
                  profileId: profileId,
                  time: selectedTime,
                );
                await ref.read(reminderServiceProvider).addReminder(reminder);
                ref.invalidate(remindersProvider);
              },
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
  }
}

class _ReminderCard extends StatelessWidget {
  final MedicationReminder reminder;
  final ValueChanged<bool> onToggle;
  final VoidCallback onConfirm;
  final VoidCallback onDelete;

  const _ReminderCard({
    required this.reminder,
    required this.onToggle,
    required this.onConfirm,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final timeStr =
        '${reminder.time.hour.toString().padLeft(2, '0')}:${reminder.time.minute.toString().padLeft(2, '0')}';

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  timeStr,
                  style: const TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF1A7A6E),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Text(
                    reminder.medicationName,
                    style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
                  ),
                ),
                Switch(
                  value: reminder.isEnabled,
                  onChanged: onToggle,
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  _statusText(reminder.status),
                  style: TextStyle(
                    fontSize: 15,
                    color: reminder.status == ReminderStatus.confirmed
                        ? Colors.green
                        : Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
                Row(
                  children: [
                    if (reminder.status != ReminderStatus.confirmed)
                      TextButton.icon(
                        onPressed: onConfirm,
                        icon: const Icon(Icons.check_circle_outline),
                        label: const Text('今日已服'),
                      ),
                    IconButton(
                      icon: const Icon(Icons.delete_outline, color: Colors.red),
                      tooltip: '删除提醒',
                      onPressed: onDelete,
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  String _statusText(ReminderStatus status) => switch (status) {
        ReminderStatus.active => '每天按时提醒',
        ReminderStatus.reminded => '等待确认服药',
        ReminderStatus.confirmed => '✅ 今日已服药',
        ReminderStatus.skipped => '今日已跳过',
      };
}
