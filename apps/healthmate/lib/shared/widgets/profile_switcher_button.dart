import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/database/providers.dart';
import '../../core/models/health_profile.dart';
import '../../features/profile/profile_page.dart';

/// 顶部档案一键切换按钮
class ProfileSwitcherButton extends ConsumerWidget {
  final bool openProfileOnTapActive;

  const ProfileSwitcherButton({
    super.key,
    this.openProfileOnTapActive = true,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(appStringsProvider);
    final profileAsync = ref.watch(currentProfileProvider);
    final name =
        profileAsync.valueOrNull?.name ?? (s.isEnglish ? 'No Profile' : '未建档');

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
        onPressed: () => _showSwitcherSheet(context),
      ),
    );
  }

  void _showSwitcherSheet(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _ProfileSwitcherSheet(
        openProfileOnTapActive: openProfileOnTapActive,
      ),
    );
  }
}

/// 公共的新建档案弹窗（中英双语），返回新建成功的档案 ID
Future<String?> showCreateProfileDialog(
  BuildContext context,
  WidgetRef ref, {
  bool closeParentSheet = false,
  String? subtitle,
}) async {
  final s = ref.read(appStringsProvider);
  final ctrl = TextEditingController();
  String? selectedGender;

  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => AlertDialog(
        title: Text(s.isEnglish ? 'New Profile' : '新建档案'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (subtitle != null && subtitle.isNotEmpty) ...[
                Text(
                  subtitle,
                  style: const TextStyle(fontSize: 14, color: Colors.grey),
                ),
                const SizedBox(height: 10),
              ],
              TextField(
                controller: ctrl,
                autofocus: true,
                decoration: InputDecoration(
                  hintText: s.isEnglish ? 'e.g. Me, Mom' : '例如：本人、爸爸',
                  border: const OutlineInputBorder(),
                ),
                style: const TextStyle(fontSize: 18),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    s.isEnglish ? 'Gender:' : '性别：',
                    style: const TextStyle(fontSize: 16),
                  ),
                  ...[
                    ('男', s.isEnglish ? 'Male' : '男'),
                    ('女', s.isEnglish ? 'Female' : '女'),
                  ].map(
                    (opt) => ChoiceChip(
                      label: Text(opt.$2),
                      selected: selectedGender == opt.$1,
                      onSelected: (selected) => setState(
                        () => selectedGender = selected ? opt.$1 : null,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(s.cancel),
          ),
          ElevatedButton(
            onPressed: () {
              if (ctrl.text.trim().isEmpty) return;
              Navigator.pop(ctx, true);
            },
            child: Text(s.confirm),
          ),
        ],
      ),
    ),
  );

  final name = ctrl.text.trim();
  if (ok != true || name.isEmpty) return null;

  final profile = HealthProfile.create(name: name);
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
      SnackBar(
        content: Text(
          s.isEnglish ? 'Switched to "$name"' : '✅ 已新建并切换到「$name」',
        ),
      ),
    );
  }
  return profile.id;
}

/// 确保当前存在有效激活档案：若为空则自动恢复已有档案，若无任何档案则引导新建并返回 ID
Future<String?> ensureActiveProfileId(
  BuildContext context,
  WidgetRef ref,
) async {
  final dao = ref.read(profileDaoProvider);
  final current = ref.read(currentProfileIdProvider);
  if (current != null && current.isNotEmpty) {
    final exists = await dao.getProfileById(current);
    if (exists != null) return current;
  }

  final existing = await dao.getAllProfiles();
  if (existing.isNotEmpty) {
    await switchActiveProfile(ref, existing.first.id);
    return existing.first.id;
  }

  if (!context.mounted) return null;
  final s = ref.read(appStringsProvider);
  return showCreateProfileDialog(
    context,
    ref,
    subtitle: s.isEnglish
        ? 'Create a profile first to save this record.'
        : '请先建立一个健康档案，建好后会自动继续保存',
  );
}

class _ProfileSwitcherSheet extends ConsumerWidget {
  final bool openProfileOnTapActive;

  const _ProfileSwitcherSheet({this.openProfileOnTapActive = true});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(appStringsProvider);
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
                  child: Text(
                    s.isEnglish ? 'Switch Profile' : '切换档案',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                TextButton.icon(
                  onPressed: () => showCreateProfileDialog(
                    context,
                    ref,
                    closeParentSheet: true,
                  ),
                  icon: const Icon(Icons.person_add_alt_1),
                  label: Text(
                    s.isEnglish ? 'New' : '新建',
                    style: const TextStyle(fontSize: 16),
                  ),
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
                child: Text('${s.loadFailed}: $e'),
              ),
              data: (profiles) {
                if (profiles.isEmpty) {
                  return Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      s.isEnglish ? 'No profiles yet. Tap New above.' : '暂无档案，请点击右上角新建',
                    ),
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
                          isActive
                              ? (openProfileOnTapActive
                                  ? (s.isEnglish
                                      ? 'Active · Tap to view/edit'
                                      : '当前使用 · 点击查看/编辑')
                                  : (s.isEnglish ? 'Active' : '当前使用'))
                              : (s.isEnglish ? 'Tap to switch' : '点击切换'),
                          style: TextStyle(
                            fontSize: 14,
                            color: isActive
                                ? const Color(0xFF1A7A6E)
                                : Colors.grey,
                          ),
                        ),
                        trailing: isActive
                            ? Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (openProfileOnTapActive)
                                    const Icon(
                                      Icons.chevron_right,
                                      color: Color(0xFF1A7A6E),
                                    ),
                                  const Icon(Icons.check_circle,
                                      color: Color(0xFF1A7A6E)),
                                ],
                              )
                            : null,
                        onTap: () async {
                          final navigator = Navigator.of(context);
                          if (!isActive) {
                            await switchActiveProfile(ref, p.id);
                            if (context.mounted) navigator.pop();
                            return;
                          }
                          if (context.mounted) navigator.pop();
                          if (openProfileOnTapActive) {
                            navigator.push(
                              MaterialPageRoute<void>(
                                builder: (_) => const ProfilePage(),
                              ),
                            );
                          }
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
