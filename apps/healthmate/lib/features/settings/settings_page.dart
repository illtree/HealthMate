import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/database/providers.dart';
import '../../core/models/health_profile.dart';
import '../../shared/theme/app_theme.dart';
import '../../shared/widgets/profile_switcher_button.dart';

// ─────────────────── 设置状态 Providers ───────────────────

/// 字体大小偏好
final fontSizeProvider = StateNotifierProvider<FontSizeNotifier, FontSizePreference>(
  (ref) => FontSizeNotifier(),
);

class FontSizeNotifier extends StateNotifier<FontSizePreference> {
  FontSizeNotifier() : super(FontSizePreference.standard);

  void set(FontSizePreference pref) => state = pref;

  /// 获取当前字号缩放比例
  double get scale => switch (state) {
        FontSizePreference.standard => 1.0,
        FontSizePreference.large => 1.2,
        FontSizePreference.huge => 1.4,
      };
}

/// TTS 朗读语速（0.1 ~ 1.0）
final speechRateProvider = StateProvider<double>((ref) => 0.5);

// ─────────────────── 设置页 ───────────────────

class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final fontSize = ref.watch(fontSizeProvider);
    final speechRate = ref.watch(speechRateProvider);
    final profilesAsync = ref.watch(allProfilesProvider);
    final currentProfileId = ref.watch(currentProfileIdProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: ListView(
        children: [
          // ── 显示 ──
          _Section(title: '显示', children: [
            _Tile(
              icon: Icons.text_fields,
              title: '字体大小',
              trailing: _FontSizeSelector(
                current: fontSize,
                onChanged: (v) {
                  ref.read(fontSizeProvider.notifier).set(v);
                },
              ),
            ),
          ]),

          // ── 语音设置 ──
          _Section(title: '语音朗读', children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.speed,
                          color: Color(0xFF1A7A6E), size: 28),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          '朗读语速：${_rateLabel(speechRate)}',
                          style: const TextStyle(fontSize: 18),
                        ),
                      ),
                    ],
                  ),
                  Slider(
                    value: speechRate,
                    min: 0.1,
                    max: 1.0,
                    divisions: 9,
                    label: _rateLabel(speechRate),
                    onChanged: (v) =>
                        ref.read(speechRateProvider.notifier).state = v,
                  ),
                ],
              ),
            ),
          ]),

          // ── 档案管理 ──
          _Section(title: '档案管理', children: [
            profilesAsync.when(
              loading: () => const ListTile(title: Text('加载中…')),
              error: (e, _) => ListTile(title: Text('加载失败：$e')),
              data: (profiles) {
                return Column(
                  children: [
                    if (profiles.isEmpty)
                      const _Tile(
                        icon: Icons.person_outline,
                        title: '尚无档案',
                        subtitle: '可点击下方“新建档案”，或到“分享”页导入档案',
                      )
                    else
                      ...profiles.map((p) => _ProfileTile(
                            profile: p,
                            isActive: p.id == currentProfileId,
                            onSwitch: () => switchActiveProfile(ref, p.id),
                            onDelete: () => _confirmDeleteProfile(context, ref, p),
                          )),
                    _Tile(
                      icon: Icons.person_add_alt_1,
                      title: '新建档案',
                      onTap: () => showCreateProfileDialog(context, ref),
                    ),
                  ],
                );
              },
            ),
          ]),

          // ── 数据管理 ──
          _Section(title: '数据管理', children: [
            _Tile(
              icon: Icons.delete_forever_outlined,
              title: '清空所有用户数据',
              subtitle: '删除本机全部档案、病历记录、提醒与照片',
              onTap: () => _confirmDeleteAllData(context, ref),
            ),
          ]),

          // ── 关于 ──
          _Section(title: '关于', children: [
            const _Tile(icon: Icons.info, title: '版本', subtitle: 'v0.3.4'),
            _Tile(
              icon: Icons.gavel,
              title: '免责声明',
              onTap: () => _showDisclaimer(context),
            ),
            _Tile(
              icon: Icons.code,
              title: '开源地址',
              subtitle: 'github.com/illtree/HealthMate（MIT License）',
              onTap: () {},
            ),
          ]),

          const SizedBox(height: 48),
        ],
      ),
    );
  }

  String _rateLabel(double rate) {
    if (rate <= 0.3) return '慢';
    if (rate <= 0.6) return '正常';
    if (rate <= 0.8) return '快';
    return '最快';
  }

  void _confirmDeleteProfile(
      BuildContext context, WidgetRef ref, HealthProfile profile) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除档案'),
        content: Text('确定删除「${profile.name}」的档案及其全部健康记录与提醒？\n此操作不可撤销。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () async {
              Navigator.pop(ctx);
              final dao = ref.read(profileDaoProvider);
              await dao.deleteProfile(profile.id);
              ref.invalidate(allProfilesProvider);
              final currentId = ref.read(currentProfileIdProvider);
              if (currentId == profile.id) {
                final profiles = await dao.getAllProfiles();
                if (profiles.isNotEmpty) {
                  await switchActiveProfile(ref, profiles.first.id);
                } else {
                  await resetActiveProfile(ref);
                }
              }
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('已删除「${profile.name}」的档案与记录')),
                );
              }
            },
            child: const Text('删除', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }

  void _confirmDeleteAllData(BuildContext context, WidgetRef ref) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('清空所有用户数据'),
        content: const Text(
          '确定清空本机保存的所有档案、病历记录、用药提醒与记录照片？\n\n清空后无法恢复，如需备份请先到“分享 -> 分享档案”导出。',
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () async {
              Navigator.pop(ctx);
              await ref.read(profileDaoProvider).deleteAllData();
              await resetActiveProfile(ref);
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('已清空所有用户数据')),
                );
              }
            },
            child: const Text('确认清空', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }

  void _showDisclaimer(BuildContext context) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('免责声明'),
        content: const SingleChildScrollView(
          child: Text(
            '健康助手仅作为个人健康记录与管理辅助工具，所有AI问询参考不构成医疗诊断或治疗建议。\n\n'
            '请务必遵照医生的医嘱进行治疗和用药，紧急情况请立即拨打120急救电话。\n\n'
            '本App不设云端服务器，不收集任何个人数据，所有信息仅存储在您的设备本地并加密保护。\n\n'
            '开源协议：MIT License',
            style: TextStyle(fontSize: 16, height: 1.6),
          ),
        ),
        actions: [
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('我知道了'),
          ),
        ],
      ),
    );
  }
}

// ─────────────────── 档案切换列表项 ───────────────────

class _ProfileTile extends StatelessWidget {
  final HealthProfile profile;
  final bool isActive;
  final VoidCallback onSwitch;
  final VoidCallback? onDelete;

  const _ProfileTile({
    required this.profile,
    required this.isActive,
    required this.onSwitch,
    this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: CircleAvatar(
        backgroundColor:
            isActive ? const Color(0xFF1A7A6E) : Colors.grey.shade200,
        child: Text(
          profile.name.isNotEmpty ? profile.name[0] : '?',
          style: TextStyle(
            color: isActive ? Colors.white : Colors.grey,
            fontSize: 20,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
      title: Text(profile.name, style: const TextStyle(fontSize: 18)),
      subtitle: Text(
        isActive ? '当前使用' : '点击切换',
        style: TextStyle(
          fontSize: 14,
          color: isActive ? const Color(0xFF1A7A6E) : Colors.grey,
        ),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (isActive)
            const Icon(Icons.check_circle, color: Color(0xFF1A7A6E)),
          if (!isActive)
            IconButton(
              icon: const Icon(Icons.swap_horiz),
              tooltip: '切换到此档案',
              onPressed: onSwitch,
            ),
          if (onDelete != null)
            IconButton(
              icon: const Icon(Icons.delete_outline, color: Colors.red),
              tooltip: '删除档案',
              onPressed: onDelete,
            ),
        ],
      ),
      onTap: isActive ? null : onSwitch,
      minVerticalPadding: 12,
    );
  }
}

// ─────────────────── 字体大小选择器 ───────────────────

class _FontSizeSelector extends StatelessWidget {
  final FontSizePreference current;
  final ValueChanged<FontSizePreference> onChanged;

  const _FontSizeSelector({required this.current, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return SegmentedButton<FontSizePreference>(
      segments: const [
        ButtonSegment(value: FontSizePreference.standard, label: Text('标准')),
        ButtonSegment(value: FontSizePreference.large, label: Text('大')),
        ButtonSegment(value: FontSizePreference.huge, label: Text('超大')),
      ],
      selected: {current},
      onSelectionChanged: (s) => onChanged(s.first),
      style: ButtonStyle(
        textStyle: WidgetStateProperty.all(const TextStyle(fontSize: 14)),
      ),
    );
  }
}

// ─────────────────── 展示组件 ───────────────────

class _Section extends StatelessWidget {
  final String title;
  final List<Widget> children;

  const _Section({required this.title, required this.children});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
          child: Text(
            title,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: Theme.of(context).colorScheme.primary,
            ),
          ),
        ),
        ...children,
        const Divider(height: 1),
      ],
    );
  }
}

class _Tile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;

  const _Tile({
    required this.icon,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: Icon(icon, size: 28, color: const Color(0xFF1A7A6E)),
      title: Text(title, style: const TextStyle(fontSize: 18)),
      subtitle: subtitle != null
          ? Text(subtitle!, style: const TextStyle(fontSize: 14))
          : null,
      trailing:
          trailing ?? (onTap != null ? const Icon(Icons.chevron_right) : null),
      onTap: onTap,
      minVerticalPadding: 16,
    );
  }
}
