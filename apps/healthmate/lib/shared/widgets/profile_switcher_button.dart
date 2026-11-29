import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/database/providers.dart';
import '../../core/models/health_profile.dart';
import 'id_card_scan_helper.dart';

/// 顶部档案一键切换按钮（用于记录、档案页 AppBar）
class ProfileSwitcherButton extends ConsumerWidget {
  const ProfileSwitcherButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profileAsync = ref.watch(currentProfileProvider);
    final name = profileAsync.valueOrNull?.name ?? '未建档';

    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: TextButton.icon(
        icon: const Icon(Icons.person, size: 20),
        label: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 96),
              child: Text(
                name,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
              ),
            ),
            const Icon(Icons.arrow_drop_down, size: 20),
          ],
        ),
        onPressed: () => _showSwitcherSheet(context, ref),
      ),
    );
  }

  void _showSwitcherSheet(BuildContext context, WidgetRef ref) {
    showModalBottomSheet<void>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => const _ProfileSwitcherSheet(),
    );
  }
}

/// 公共的新建档案弹窗（支持拍证件识别姓名、性别与生日）
Future<void> showCreateProfileDialog(
  BuildContext context,
  WidgetRef ref, {
  bool closeParentSheet = false,
}) async {
  final ctrl = TextEditingController();
  String? selectedGender;
  DateTime? scannedBirthDate;
  bool isScanning = false;

  await showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => AlertDialog(
        title: const Text('新建档案'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              OutlinedButton.icon(
                onPressed: isScanning
                    ? null
                    : () async {
                        setState(() => isScanning = true);
                        final parsed = await scanIdCardWithUi(ctx);
                        if (!ctx.mounted) return;
                        setState(() {
                          isScanning = false;
                          if (parsed != null) {
                            if (parsed.name != null) ctrl.text = parsed.name!;
                            if (parsed.gender != null) {
                              selectedGender = parsed.gender;
                            }
                            if (parsed.birthDate != null) {
                              scannedBirthDate = parsed.birthDate;
                            }
                          }
                        });
                      },
                icon: isScanning
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.camera_alt_outlined),
                label: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    isScanning ? '识别中…' : '拍证件自动填写',
                    maxLines: 1,
                    style: const TextStyle(fontSize: 16),
                  ),
                ),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(double.infinity, 48),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: ctrl,
                autofocus: true,
                decoration: const InputDecoration(
                  hintText: '例如：本人、张三',
                  border: OutlineInputBorder(),
                ),
                style: const TextStyle(fontSize: 18),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Text('性别：', style: TextStyle(fontSize: 16)),
                  ...['男', '女'].map(
                    (g) => ChoiceChip(
                      label: Text(g),
                      selected: selectedGender == g,
                      onSelected: (selected) => setState(
                        () => selectedGender = selected ? g : null,
                      ),
                    ),
                  ),
                ],
              ),
              if (scannedBirthDate != null) ...[
                const SizedBox(height: 8),
                Text(
                  '✅ 已识别出生日期：${scannedBirthDate!.year}年${scannedBirthDate!.month}月${scannedBirthDate!.day}日',
                  style: const TextStyle(fontSize: 14, color: Color(0xFF1A7A6E)),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          ElevatedButton(
            onPressed: () async {
              final name = ctrl.text.trim();
              if (name.isEmpty) return;
              Navigator.pop(ctx);
              final profile = HealthProfile.create(
                name: name,
                birthDate: scannedBirthDate,
              );
              final dao = ref.read(profileDaoProvider);
              await dao.insertProfile(profile);
              if (selectedGender != null) {
                await dao.updateProfileGender(profile.id, selectedGender);
              }
              invalidateProfileQueries(ref);
              await switchActiveProfile(ref, profile.id);
              if (context.mounted) {
                if (closeParentSheet) Navigator.pop(context);
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('✅ 已新建并切换到「$name」')),
                );
              }
            },
            child: const Text('创建'),
          ),
        ],
      ),
    ),
  );
}

class _ProfileSwitcherSheet extends ConsumerWidget {
  const _ProfileSwitcherSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profilesAsync = ref.watch(allProfilesProvider);
    final currentId = ref.watch(currentProfileIdProvider);

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text('切换档案',
                      style: Theme.of(context).textTheme.titleLarge),
                ),
                TextButton.icon(
                  onPressed: () => showCreateProfileDialog(
                    context,
                    ref,
                    closeParentSheet: true,
                  ),
                  icon: const Icon(Icons.person_add_alt_1),
                  label: const Text('新建', style: TextStyle(fontSize: 16)),
                ),
              ],
            ),
            const SizedBox(height: 12),
            profilesAsync.when(
              loading: () => const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              ),
              error: (e, _) => Padding(
                padding: const EdgeInsets.all(16),
                child: Text('加载档案失败：$e'),
              ),
              data: (profiles) {
                if (profiles.isEmpty) {
                  return const Padding(
                    padding: EdgeInsets.all(16),
                    child: Text('暂无档案，请点击右上角新建'),
                  );
                }
                return ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 320),
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: profiles.length,
                    itemBuilder: (ctx, i) {
                      final p = profiles[i];
                      final isActive = p.id == currentId;
                      return ListTile(
                        leading: CircleAvatar(
                          backgroundColor: isActive
                              ? const Color(0xFF1A7A6E)
                              : Colors.grey.shade200,
                          child: Text(
                            p.name.isNotEmpty ? p.name[0] : '?',
                            style: TextStyle(
                              color: isActive ? Colors.white : Colors.black54,
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        title: Text(p.name, style: const TextStyle(fontSize: 18)),
                        subtitle: Text(
                          isActive ? '当前使用' : '点击切换',
                          style: TextStyle(
                            fontSize: 14,
                            color: isActive
                                ? const Color(0xFF1A7A6E)
                                : Colors.grey,
                          ),
                        ),
                        trailing: isActive
                            ? const Icon(Icons.check_circle,
                                color: Color(0xFF1A7A6E))
                            : null,
                        onTap: () async {
                          if (!isActive) {
                            await switchActiveProfile(ref, p.id);
                          }
                          if (context.mounted) Navigator.pop(context);
                        },
                      );
                    },
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
