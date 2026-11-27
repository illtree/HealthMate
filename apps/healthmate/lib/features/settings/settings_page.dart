import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/database/providers.dart';
import '../../core/models/health_profile.dart';
import '../../core/services/ai_vision_ocr_service.dart';
import '../../shared/theme/app_theme.dart';
import '../../shared/widgets/profile_switcher_button.dart';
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
        FontSizePreference.large => 1.2,
        FontSizePreference.huge => 1.4,
      };
}

/// TTS 朗读语速（0.1 ~ 1.0）
final speechRateProvider = StateProvider<double>((ref) => 0.5);

/// 弹出“AI 精准识图与 API Key”配置弹窗（可供设置页与拍照页共同调用）
Future<bool> showAiConfigDialog(BuildContext context) async {
  final current = await AiVisionOcrService.loadConfig();
  if (!context.mounted) return false;

  final matchedPreset = AiVisionOcrService.presets.firstWhere(
    (p) => p.baseUrl.isNotEmpty && p.baseUrl == current.baseUrl,
    orElse: () => AiVisionOcrService.presets.last,
  );

  String selectedPresetId = matchedPreset.id;
  final keyCtrl = TextEditingController(text: current.apiKey);
  final baseUrlCtrl = TextEditingController(text: current.baseUrl);
  final modelCtrl = TextEditingController(text: current.model);
  bool obscureKey = true;

  bool? saved;
  try {
    saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final activePreset = AiVisionOcrService.presets.firstWhere(
            (p) => p.id == selectedPresetId,
            orElse: () => AiVisionOcrService.presets.first,
          );
          return AlertDialog(
            title: const Text('配置 AI 接口（精准识图）'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '用于拍照页“AI 精准识图”。留空则只使用纯离线识别。',
                    style: TextStyle(fontSize: 14, color: Colors.grey),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    value: selectedPresetId,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: '选择服务商预设',
                      border: OutlineInputBorder(),
                    ),
                    items: AiVisionOcrService.presets
                        .map(
                          (p) => DropdownMenuItem(
                            value: p.id,
                            child: Text(p.label, overflow: TextOverflow.ellipsis),
                          ),
                        )
                        .toList(),
                    onChanged: (val) {
                      if (val == null) return;
                      final next = AiVisionOcrService.presets
                          .firstWhere((p) => p.id == val);
                      setDialogState(() {
                        selectedPresetId = val;
                        if (next.baseUrl.isNotEmpty) {
                          baseUrlCtrl.text = next.baseUrl;
                        }
                        if (next.defaultModel.isNotEmpty) {
                          modelCtrl.text = next.defaultModel;
                        }
                      });
                    },
                  ),
                  if (activePreset.hint.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      activePreset.hint,
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFF1A7A6E),
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  TextField(
                    controller: keyCtrl,
                    obscureText: obscureKey,
                    decoration: InputDecoration(
                      labelText: 'API Key',
                      hintText: 'sk-... 或服务商密钥',
                      border: const OutlineInputBorder(),
                      suffixIcon: IconButton(
                        icon: Icon(
                          obscureKey ? Icons.visibility : Icons.visibility_off,
                        ),
                        onPressed: () =>
                            setDialogState(() => obscureKey = !obscureKey),
                      ),
                    ),
                    style: const TextStyle(fontSize: 15),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: baseUrlCtrl,
                    decoration: const InputDecoration(
                      labelText: '接口地址（Base URL）',
                      hintText: 'https://...',
                      border: OutlineInputBorder(),
                    ),
                    style: const TextStyle(fontSize: 14),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: modelCtrl,
                    decoration: const InputDecoration(
                      labelText: '视觉模型名称',
                      hintText: 'glm-4v-flash / qwen-vl-plus',
                      border: OutlineInputBorder(),
                    ),
                    style: const TextStyle(fontSize: 14),
                  ),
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
                  final cleanKey = keyCtrl.text.trim();
                  await AiVisionOcrService.saveConfig(
                    apiKey: cleanKey,
                    baseUrl: baseUrlCtrl.text.trim(),
                    model: modelCtrl.text.trim(),
                  );
                  if (ctx.mounted) {
                    Navigator.pop(ctx, cleanKey.isNotEmpty);
                  }
                },
                child: const Text('保存'),
              ),
            ],
          );
        },
      ),
    );
  } finally {
    keyCtrl.dispose();
    baseUrlCtrl.dispose();
    modelCtrl.dispose();
  }

  if (context.mounted && saved != null) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          saved ? '✅ AI 配置已保存（加密存储）' : '已清除 API Key',
        ),
      ),
    );
  }
  return saved == true;
}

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
                if (profiles.isEmpty) {
                  return const _Tile(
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
                          onSwitch: () => switchActiveProfile(ref, p.id),
                          onDelete: profiles.length > 1
                              ? () => _confirmDeleteProfile(context, ref, p)
                              : null,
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
              title: 'API Key 与精准识图',
              subtitle: '支持智谱 GLM 免费版、通义千问等（可选）',
              onTap: () => showAiConfigDialog(context),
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

  void _confirmDeleteProfile(
      BuildContext context, WidgetRef ref, HealthProfile profile) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除档案'),
        content: Text('确定删除「${profile.name}」的档案？\n相关健康记录不会被删除。'),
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
                  ref.read(currentProfileIdProvider.notifier).state = null;
                  ref.invalidate(currentProfileProvider);
                  ref.invalidate(timelineProvider);
                }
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
      leading:
          Icon(icon, size: 28, color: iconColor ?? const Color(0xFF1A7A6E)),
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
