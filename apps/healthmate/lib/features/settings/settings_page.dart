import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../../core/database/providers.dart';
import '../../core/models/health_profile.dart';
import '../../shared/theme/app_theme.dart';
import '../emergency/emergency_page.dart';
import 'reminder_page.dart';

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
    FontSizePreference.large    => 1.2,
    FontSizePreference.huge     => 1.4,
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
              trailing: _FontSizeSelector(current: fontSize, onChanged: (v) {
                ref.read(fontSizeProvider.notifier).set(v);
              }),
            ),
          ]),

          // ── 语音 ──
          _Section(title: '语音', children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.speed, color: Color(0xFF1A7A6E), size: 28),
                      const SizedBox(width: 12),
                      Text(
                        '朗读语速：${_rateLabel(speechRate)}',
                        style: const TextStyle(fontSize: 18),
                      ),
                    ],
                  ),
                  Slider(
                    value: speechRate,
                    min: 0.1,
                    max: 1.0,
                    divisions: 9,
                    label: _rateLabel(speechRate),
                    onChanged: (v) => ref.read(speechRateProvider.notifier).state = v,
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
                if (profiles.isEmpty) {
                  return _Tile(
                    icon: Icons.person_add,
                    title: '尚无档案',
                    subtitle: '请先完成初始设置',
                  );
                }
                return Column(
                  children: [
                    ...profiles.map((p) => _ProfileTile(
                      profile: p,
                      isActive: p.id == currentProfileId,
                      onSwitch: () {
                        ref.read(currentProfileIdProvider.notifier).state = p.id;
                        ref.invalidate(currentProfileProvider);
                        ref.invalidate(timelineProvider);
                      },
                      onDelete: profiles.length > 1
                          ? () => _confirmDeleteProfile(context, ref, p)
                          : null,
                    )),
                    _Tile(
                      icon: Icons.person_add_alt_1,
                      title: '新建档案',
                      onTap: () => _createProfile(context, ref),
                    ),
                  ],
                );
              },
            ),
          ]),

          // ── 快捷入口 ──
          _Section(title: '快捷入口', children: [
            _Tile(
              icon: Icons.alarm,
              title: '用药提醒',
              subtitle: '设置每日吃药闹钟提醒',
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const ReminderPage()),
              ),
            ),
            _Tile(
              icon: Icons.medical_services,
              title: '紧急医疗卡',
              subtitle: '急救人员快速查看关键信息',
              iconColor: Colors.red,
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const EmergencyCardPage()),
              ),
            ),
          ]),

          // ── AI 配置 ──
          _Section(title: 'AI 配置（可选）', children: [
            _Tile(
              icon: Icons.key,
              title: 'API Key',
              subtitle: '用于App内直接问诊（可选）',
              onTap: () => _editApiKey(context),
            ),
          ]),

          // ── 关于 ──
          _Section(title: '关于', children: [
            const _Tile(icon: Icons.info, title: '版本', subtitle: 'v0.1.0'),
            _Tile(
              icon: Icons.gavel,
              title: '免责声明',
              onTap: () => _showDisclaimer(context),
            ),
            _Tile(
              icon: Icons.code,
              title: '开源地址',
              subtitle: 'github.com/healthmate（MIT License）',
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

  void _createProfile(BuildContext context, WidgetRef ref) {
    final ctrl = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('新建档案'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(hintText: '请输入名字，例如：爸爸'),
          style: const TextStyle(fontSize: 18),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          ElevatedButton(
            onPressed: () async {
              final name = ctrl.text.trim();
              if (name.isEmpty) return;
              Navigator.pop(ctx);
              final profile = HealthProfile.create(name: name);
              final dao = ref.read(profileDaoProvider);
              await dao.insertProfile(profile);
              ref.invalidate(allProfilesProvider);
              // 自动切换到新档案
              ref.read(currentProfileIdProvider.notifier).state = profile.id;
              ref.invalidate(currentProfileProvider);
              ref.invalidate(timelineProvider);
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('✅ 已创建档案：$name')),
                );
              }
            },
            child: const Text('创建'),
          ),
        ],
      ),
    );
  }

  void _confirmDeleteProfile(BuildContext context, WidgetRef ref, HealthProfile profile) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除档案'),
        content: Text('确定删除「${profile.name}」的档案？\n相关健康记录不会被删除。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () async {
              Navigator.pop(ctx);
              final dao = ref.read(profileDaoProvider);
              await dao.deleteProfile(profile.id);
              ref.invalidate(allProfilesProvider);
              // 若删除的是当前档案，切换到第一个
              final currentId = ref.read(currentProfileIdProvider);
              if (currentId == profile.id) {
                final profiles = await dao.getAllProfiles();
                ref.read(currentProfileIdProvider.notifier).state =
                    profiles.isNotEmpty ? profiles.first.id : null;
                ref.invalidate(currentProfileProvider);
                ref.invalidate(timelineProvider);
              }
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('已删除「${profile.name}」的档案')),
                );
              }
            },
            child: const Text('删除', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }

  void _editApiKey(BuildContext context) {
    const storage = FlutterSecureStorage();
    final ctrl = TextEditingController();

    // 读取已保存的 key
    storage.read(key: 'openai_api_key').then((saved) {
      if (saved != null) ctrl.text = saved;
    });

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('配置 API Key'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              '配置后可在App内直接与AI对话。\n留空则使用「一键复制」模式。',
              style: TextStyle(fontSize: 15, color: Colors.grey),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: ctrl,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'API Key',
                hintText: 'sk-...',
                border: OutlineInputBorder(),
              ),
              style: const TextStyle(fontSize: 16),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          ElevatedButton(
            onPressed: () async {
              final key = ctrl.text.trim();
              if (key.isEmpty) {
                await storage.delete(key: 'openai_api_key');
              } else {
                await storage.write(key: 'openai_api_key', value: key);
              }
              if (ctx.mounted) Navigator.pop(ctx);
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(key.isEmpty ? '已清除 API Key' : '✅ API Key 已保存（加密存储）')),
                );
              }
            },
            child: const Text('保存'),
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
            'HealthMate 仅作为个人健康记录工具，所有AI建议仅供参考，不构成医疗诊断或治疗建议。\n\n'
            '请务必遵照医生的医嘱进行治疗和用药，紧急情况请立即拨打120急救电话。\n\n'
            '本App不收集任何个人数据，所有信息仅存储在您的设备本地，使用加密保护。\n\n'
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
        backgroundColor: isActive ? const Color(0xFF1A7A6E) : Colors.grey.shade200,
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
          if (isActive) const Icon(Icons.check_circle, color: Color(0xFF1A7A6E)),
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
        ButtonSegment(value: FontSizePreference.large,    label: Text('大')),
        ButtonSegment(value: FontSizePreference.huge,     label: Text('超大')),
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
  final Color? iconColor;

  const _Tile({
    required this.icon,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.iconColor,
  });

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: Icon(icon, size: 28, color: iconColor ?? const Color(0xFF1A7A6E)),
      title: Text(title, style: const TextStyle(fontSize: 18)),
      subtitle: subtitle != null ? Text(subtitle!, style: const TextStyle(fontSize: 14)) : null,
      trailing: trailing ?? (onTap != null ? const Icon(Icons.chevron_right) : null),
      onTap: onTap,
      minVerticalPadding: 16,
    );
  }
}
