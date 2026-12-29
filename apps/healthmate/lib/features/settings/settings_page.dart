import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/database/providers.dart';
import '../../core/services/app_update_service.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/models/health_profile.dart';
import '../../core/services/ai_vision_service.dart';
import '../profile/profile_page.dart';
import '../../shared/theme/app_theme.dart';
import '../../shared/widgets/profile_switcher_button.dart';

final fontSizeProvider =
    StateNotifierProvider<FontSizeNotifier, FontSizePreference>(
  (ref) => FontSizeNotifier(),
);

class FontSizeNotifier extends StateNotifier<FontSizePreference> {
  FontSizeNotifier() : super(FontSizePreference.standard);

  void set(FontSizePreference pref) => state = pref;

  double get scale => switch (state) {
        FontSizePreference.standard => 1.0,
        FontSizePreference.large => 1.2,
        FontSizePreference.huge => 1.4,
      };
}

final speechRateProvider = StateProvider<double>((ref) => 0.5);

class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(appStringsProvider);
    final language = ref.watch(languageProvider);
    final themePref = ref.watch(themeModeProvider);
    final aiConfig = ref.watch(aiConfigProvider);
    final fontSize = ref.watch(fontSizeProvider);
    final speechRate = ref.watch(speechRateProvider);
    final profilesAsync = ref.watch(allProfilesProvider);
    final currentProfileId = ref.watch(currentProfileIdProvider);

    return Scaffold(
      appBar: AppBar(title: Text(s.settingsTab)),
      body: ListView(
        children: [
          _Section(
            title: s.isEnglish ? 'AI Engine' : 'AI 引擎',
            children: [
              _Tile(
                icon: Icons.auto_awesome,
                title: s.isEnglish ? 'Built-in AI API Key' : '内置 AI 接口配置',
                subtitle: aiConfig.isConfigured
                    ? '${aiConfig.preset.displayName(s.isEnglish)} · ${aiConfig.model}'
                    : (s.isEnglish
                        ? 'Not configured (using free External AI workflow)'
                        : '未配置（当前使用免费的“发送到外部 AI”模式）'),
                onTap: () async {
                  await ref.read(aiConfigProvider.notifier).ensureLoaded();
                  if (!context.mounted) return;
                  await _showAiConfigSheet(
                    context,
                    ref,
                    ref.read(aiConfigProvider),
                    s,
                  );
                },
              ),
              _Tile(
                icon: Icons.vpn_key_outlined,
                title: s.isEnglish
                    ? 'Import Shared AI Token'
                    : '导入共享 AI 口令',
                subtitle: s.isEnglish
                    ? 'Paste a shared HMAI1:... token to enable built-in AI'
                    : '粘贴对方发来的 HMAI1:... 加密口令，一键启用 AI 直连',
                onTap: () => _showImportTokenDialog(context, ref, s),
              ),
              if (aiConfig.isConfigured)
                _Tile(
                  icon: Icons.share_outlined,
                  title: s.isEnglish
                      ? 'Export Shared AI Token'
                      : '生成共享 AI 口令（可选）',
                  subtitle: s.isEnglish
                      ? 'Archives never include keys; generate a separate token to share AI access'
                      : '病历分享包不含 Key；如需共用此 AI，可单独发口令',
                  onTap: () => _exportShareToken(context, aiConfig, s),
                ),
            ],
          ),
          _Section(
            title: s.isEnglish ? 'Language & Display' : '语言与显示',
            children: [
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.language,
                            color: Color(0xFF1A7A6E), size: 26),
                        const SizedBox(width: 12),
                        Text(
                          s.isEnglish ? 'Language' : '语言',
                          style: const TextStyle(fontSize: 18),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    _LanguageSelector(
                      current: language,
                      isEnglish: s.isEnglish,
                      onChanged: (v) =>
                          ref.read(languageProvider.notifier).setLanguage(v),
                    ),
                  ],
                ),
              ),
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.text_fields,
                            color: Color(0xFF1A7A6E), size: 26),
                        const SizedBox(width: 12),
                        Text(
                          s.isEnglish ? 'Font Size' : '字号',
                          style: const TextStyle(fontSize: 18),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    _FontSizeSelector(
                      current: fontSize,
                      isEnglish: s.isEnglish,
                      onChanged: (v) =>
                          ref.read(fontSizeProvider.notifier).set(v),
                    ),
                  ],
                ),
              ),
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.brightness_6_outlined,
                            color: Color(0xFF1A7A6E), size: 26),
                        const SizedBox(width: 12),
                        Text(
                          s.isEnglish ? 'Appearance' : '外观配色',
                          style: const TextStyle(fontSize: 18),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    _ThemeModeSelector(
                      current: themePref,
                      isEnglish: s.isEnglish,
                      onChanged: (v) =>
                          ref.read(themeModeProvider.notifier).setTheme(v),
                    ),
                  ],
                ),
              ),
            ],
          ),
          _Section(
            title: s.isEnglish ? 'Voice Readout' : '语音朗读',
            children: [
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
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
                            s.isEnglish
                                ? 'Speech Rate: ${_rateLabel(speechRate, true)}'
                                : '朗读语速：${_rateLabel(speechRate, false)}',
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
                      label: _rateLabel(speechRate, s.isEnglish),
                      onChanged: (v) =>
                          ref.read(speechRateProvider.notifier).state = v,
                    ),
                  ],
                ),
              ),
            ],
          ),
          _Section(
            title: s.isEnglish ? 'Profiles' : '档案管理',
            children: [
              profilesAsync.when(
                loading: () => ListTile(
                  title: Text(s.isEnglish ? 'Loading...' : '加载中…'),
                ),
                error: (e, _) =>
                    ListTile(title: Text('${s.loadFailed}: $e')),
                data: (profiles) {
                  return Column(
                    children: [
                      if (profiles.isEmpty)
                        _Tile(
                          icon: Icons.person_outline,
                          title: s.isEnglish ? 'No profiles yet' : '尚无档案',
                          subtitle: s.isEnglish
                              ? 'Create one below or import an archive'
                              : '可点击下方“新建档案”或“分享 / 导入档案”',
                        )
                      else
                        ...profiles.map((p) => _ProfileTile(
                              profile: p,
                              isActive: p.id == currentProfileId,
                              isEnglish: s.isEnglish,
                              onSwitch: () => switchActiveProfile(ref, p.id),
                              onDelete: () =>
                                  _confirmDeleteProfile(context, ref, p, s),
                            )),
                      _Tile(
                        icon: Icons.person_add_alt_1,
                        title: s.isEnglish ? 'New Profile' : '新建档案',
                        onTap: () => showCreateProfileDialog(context, ref),
                      ),
                      _Tile(
                        icon: Icons.folder_shared_outlined,
                        title: s.shareArchive,
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const ArchiveSharePage(),
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ],
          ),
          _Section(
            title: s.isEnglish ? 'Data' : '数据管理',
            children: [
              _Tile(
                icon: Icons.delete_forever_outlined,
                title: s.isEnglish ? 'Clear All Local Data' : '清空所有用户数据',
                subtitle: s.isEnglish
                    ? 'Delete all profiles, records, and photos on this device'
                    : '删除本机全部档案、病历记录、提醒与照片',
                onTap: () => _confirmDeleteAllData(context, ref, s),
              ),
            ],
          ),
          _Section(
            title: s.isEnglish ? 'About' : '关于',
            children: [
              _Tile(
                icon: Icons.info,
                title: s.isEnglish ? 'Version' : '版本',
                subtitle: 'v$kCurrentAppVersion',
              ),
              _Tile(
                icon: Icons.system_update_outlined,
                title: s.isEnglish ? 'Check for Updates' : '检查更新',
                subtitle: s.isEnglish
                    ? 'Check GitHub Releases for a newer APK'
                    : '检查 GitHub Releases 是否有新版本',
                onTap: () => _checkForUpdatesManually(context, ref, s),
              ),
              _Tile(
                icon: Icons.gavel,
                title: s.isEnglish ? 'Disclaimer' : '免责声明',
                onTap: () => _showDisclaimer(context, s),
              ),
              _Tile(
                icon: Icons.code,
                title: s.isEnglish ? 'Open Source' : '开源地址',
                subtitle: 'github.com/illtree/HealthMate (MIT License)',
                onTap: () {},
              ),
            ],
          ),
          const SizedBox(height: 48),
        ],
      ),
    );
  }

  Future<void> _showAiConfigSheet(
    BuildContext context,
    WidgetRef ref,
    AiConfig current,
    AppStrings s,
  ) async {
    var selectedPreset = current.preset;
    final baseUrlCtrl = TextEditingController(
      text: current.baseUrl.isNotEmpty
          ? current.baseUrl
          : selectedPreset.defaultBaseUrl,
    );
    final modelCtrl = TextEditingController(
      text: current.model.isNotEmpty
          ? current.model
          : selectedPreset.defaultModel,
    );
    final keyCtrl = TextEditingController(text: current.apiKey);
    var obscureKey = true;
    var isTesting = false;
    String? testMessage;
    bool testOk = false;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          AiConfig buildDraft() => AiConfig(
                preset: selectedPreset,
                baseUrl: baseUrlCtrl.text.trim(),
                model: modelCtrl.text.trim(),
                apiKey: keyCtrl.text.trim(),
              );

          return Padding(
            padding: EdgeInsets.fromLTRB(
              20,
              20,
              20,
              MediaQuery.of(ctx).viewInsets.bottom + 20,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    s.isEnglish ? 'AI Engine Configuration' : '内置 AI 接口配置',
                    style: Theme.of(ctx).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    s.isEnglish
                        ? 'Your key is stored encrypted locally. Network proxy/VPN is handled by your device.'
                        : '密钥仅在本机加密保存。网络环境由您自行决定；未配置 Key 时软件自动启用免费外部 AI 流程。',
                    style: const TextStyle(fontSize: 13, color: Colors.grey),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: AiProviderPreset.values.map((preset) {
                      final selected = preset == selectedPreset;
                      return ChoiceChip(
                        label: Text(preset.displayName(s.isEnglish)),
                        selected: selected,
                        selectedColor: const Color(0xFF1A7A6E),
                        labelStyle: TextStyle(
                          color: selected ? Colors.white : null,
                        ),
                        onSelected: (_) {
                          setSheetState(() {
                            selectedPreset = preset;
                            if (preset != AiProviderPreset.custom) {
                              baseUrlCtrl.text = preset.defaultBaseUrl;
                              modelCtrl.text = preset.defaultModel;
                            }
                            testMessage = null;
                          });
                        },
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: baseUrlCtrl,
                    decoration: InputDecoration(
                      labelText: 'Base URL',
                      border: const OutlineInputBorder(),
                      isDense: true,
                      hintText: selectedPreset.defaultBaseUrl,
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: modelCtrl,
                    decoration: InputDecoration(
                      labelText: s.isEnglish ? 'Vision Model' : '视觉模型名',
                      border: const OutlineInputBorder(),
                      isDense: true,
                      hintText: selectedPreset.defaultModel,
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: keyCtrl,
                    obscureText: obscureKey,
                    decoration: InputDecoration(
                      labelText: 'API Key',
                      border: const OutlineInputBorder(),
                      isDense: true,
                      suffixIcon: IconButton(
                        icon: Icon(
                          obscureKey
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                        ),
                        onPressed: () =>
                            setSheetState(() => obscureKey = !obscureKey),
                      ),
                    ),
                  ),
                  if (testMessage != null) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: testOk
                            ? const Color(0xFFE8F5F3)
                            : Colors.red.shade50,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        testMessage!,
                        style: TextStyle(
                          fontSize: 13,
                          color: testOk
                              ? const Color(0xFF1A7A6E)
                              : Colors.red.shade700,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: isTesting
                              ? null
                              : () async {
                                  final draft = buildDraft();
                                  if (!draft.isConfigured) {
                                    setSheetState(() {
                                      testOk = false;
                                      testMessage = s.isEnglish
                                          ? 'Please enter Base URL, Model, and API Key.'
                                          : '请完整填写 Base URL、模型和 API Key';
                                    });
                                    return;
                                  }
                                  setSheetState(() {
                                    isTesting = true;
                                    testMessage = null;
                                  });
                                  try {
                                    await AiVisionService().testConnection(
                                      draft,
                                      isEnglish: s.isEnglish,
                                    );
                                    if (!ctx.mounted) return;
                                    setSheetState(() {
                                      testOk = true;
                                      testMessage = s.isEnglish
                                          ? 'Connection successful!'
                                          : '连接成功，接口可用！';
                                    });
                                  } catch (e) {
                                    if (!ctx.mounted) return;
                                    setSheetState(() {
                                      testOk = false;
                                      testMessage = '$e';
                                    });
                                  } finally {
                                    if (ctx.mounted) {
                                      setSheetState(() => isTesting = false);
                                    }
                                  }
                                },
                          icon: isTesting
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child:
                                      CircularProgressIndicator(strokeWidth: 2),
                                )
                              : const Icon(Icons.wifi_tethering, size: 18),
                          label: Text(s.isEnglish ? 'Test' : '测试连接'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF1A7A6E),
                            foregroundColor: Colors.white,
                          ),
                          onPressed: () async {
                            final draft = buildDraft();
                            try {
                              if (draft.apiKey.isEmpty) {
                                await ref
                                    .read(aiConfigProvider.notifier)
                                    .clearConfig();
                              } else {
                                await ref
                                    .read(aiConfigProvider.notifier)
                                    .saveConfig(draft);
                              }
                              if (ctx.mounted) Navigator.pop(ctx);
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text(s.saved)),
                                );
                              }
                            } catch (e) {
                              if (ctx.mounted) {
                                setSheetState(() {
                                  testOk = false;
                                  testMessage = '${s.saveFailed}: $e';
                                });
                              }
                            }
                          },
                          child: Text(s.save),
                        ),
                      ),
                    ],
                  ),
                  if (current.isConfigured) ...[
                    const SizedBox(height: 6),
                    TextButton(
                      onPressed: () async {
                        await ref.read(aiConfigProvider.notifier).clearConfig();
                        if (ctx.mounted) Navigator.pop(ctx);
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(s.isEnglish
                                  ? 'Switched to free External AI mode'
                                  : '已清除 Key，已切回免费外部 AI 模式'),
                            ),
                          );
                        }
                      },
                      child: Text(
                        s.isEnglish
                            ? 'Clear Key & Use Free External AI'
                            : '清除 Key（切回免费外部 AI 模式）',
                        style: const TextStyle(color: Colors.red),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _exportShareToken(
    BuildContext context,
    AiConfig config,
    AppStrings s,
  ) async {
    final token = config.encodeShareToken();
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.isEnglish ? 'Shared AI Key Token' : '共享 AI 口令'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              s.isEnglish
                  ? 'Recommendation: create a quota-limited sub-key first. Share this token privately only with trusted recipients.'
                  : '建议先在服务商后台创建“限额子 Key”后再生成口令。此口令仅用于点对点共享 AI 额度，不会随病历导出包外泄：',
              style: const TextStyle(fontSize: 13, color: Colors.grey),
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.grey.shade100,
                borderRadius: BorderRadius.circular(8),
              ),
              child: SelectableText(
                token,
                style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(s.cancel),
          ),
          ElevatedButton.icon(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: token));
              if (ctx.mounted) Navigator.pop(ctx);
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(s.copiedText)),
                );
              }
            },
            icon: const Icon(Icons.copy, size: 16),
            label: Text(s.copy),
          ),
        ],
      ),
    );
  }

  Future<void> _showImportTokenDialog(
    BuildContext context,
    WidgetRef ref,
    AppStrings s,
  ) async {
    final ctrl = TextEditingController();
    final imported = await showDialog<AiConfig>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.isEnglish ? 'Import Shared AI Token' : '导入共享 AI 口令'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              s.isEnglish
                  ? 'Paste the shared HMAI1:... token:'
                  : '请粘贴对方发送的 HMAI1:... 加密口令：',
              style: const TextStyle(fontSize: 14),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: ctrl,
              maxLines: 3,
              decoration: const InputDecoration(
                hintText: 'HMAI1:...',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(s.cancel),
          ),
          ElevatedButton(
            onPressed: () {
              try {
                final cfg = AiConfig.decodeShareToken(ctrl.text);
                Navigator.pop(ctx, cfg);
              } catch (_) {
                ScaffoldMessenger.of(ctx).showSnackBar(
                  SnackBar(
                    content: Text(s.isEnglish
                        ? 'Invalid HMAI1 token format'
                        : '口令格式无效，请检查是否完整复制了 HMAI1: 开头的内容'),
                    backgroundColor: Colors.red,
                  ),
                );
              }
            },
            child: Text(s.confirmImport),
          ),
        ],
      ),
    );
    if (imported == null) return;
    await ref.read(aiConfigProvider.notifier).saveConfig(imported);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(s.isEnglish
              ? 'AI Engine enabled (${imported.model})'
              : '已导入 AI 配置（${imported.model}），现在可直接识别与对话'),
          backgroundColor: const Color(0xFF1A7A6E),
        ),
      );
    }
  }

  String _rateLabel(double rate, bool isEnglish) {
    if (rate <= 0.3) return isEnglish ? 'Slow' : '慢';
    if (rate <= 0.6) return isEnglish ? 'Normal' : '正常';
    if (rate <= 0.8) return isEnglish ? 'Fast' : '快';
    return isEnglish ? 'Fastest' : '最快';
  }

  void _confirmDeleteProfile(
    BuildContext context,
    WidgetRef ref,
    HealthProfile profile,
    AppStrings s,
  ) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.isEnglish ? 'Delete Profile' : '删除档案'),
        content: Text(s.isEnglish
            ? 'Delete "${profile.name}" and all its health records? This cannot be undone.'
            : '确定删除「${profile.name}」的档案及其全部健康记录与提醒？\n此操作不可撤销。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: Text(s.cancel)),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () async {
              Navigator.pop(ctx);
              try {
                final dao = ref.read(profileDaoProvider);
                await dao.deleteProfile(profile.id);
                final currentId = ref.read(currentProfileIdProvider);
                if (currentId == profile.id) {
                  final profiles = await dao.getAllProfiles();
                  if (profiles.isNotEmpty) {
                    await switchActiveProfile(ref, profiles.first.id);
                  } else {
                    await resetActiveProfile(ref);
                  }
                } else {
                  invalidateProfileQueries(ref);
                }
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(s.isEnglish
                          ? 'Deleted "${profile.name}"'
                          : '已删除「${profile.name}」的档案与记录'),
                    ),
                  );
                }
              } catch (e) {
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text('${s.saveFailed}: $e'),
                      backgroundColor: Colors.red,
                    ),
                  );
                }
              }
            },
            child: Text(s.delete, style: const TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }

  void _confirmDeleteAllData(
    BuildContext context,
    WidgetRef ref,
    AppStrings s,
  ) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.isEnglish ? 'Clear All Data' : '清空所有用户数据'),
        content: Text(s.isEnglish
            ? 'Delete all profiles, records, reminders, and photos stored on this device? This cannot be undone.'
            : '确定清空本机保存的所有档案、病历记录、用药提醒与记录照片？\n\n清空后无法恢复，如需备份请先导出档案分享包。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: Text(s.cancel)),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () async {
              Navigator.pop(ctx);
              try {
                await ref.read(profileDaoProvider).deleteAllData();
                await resetActiveProfile(ref);
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(s.isEnglish
                          ? 'All local data cleared'
                          : '已清空所有用户数据'),
                    ),
                  );
                }
              } catch (e) {
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text('${s.saveFailed}: $e'),
                      backgroundColor: Colors.red,
                    ),
                  );
                }
              }
            },
            child: Text(s.confirmDelete,
                style: const TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }

  Future<void> _checkForUpdatesManually(
    BuildContext context,
    WidgetRef ref,
    AppStrings s,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          s.isEnglish ? 'Checking for updates...' : '正在检查更新…',
        ),
        duration: const Duration(seconds: 2),
      ),
    );

    final prefs = ref.read(appPrefsStoreProvider);
    final service = AppUpdateService(
      readPref: prefs.read,
      writePref: prefs.write,
    );
    final result = await service.checkForUpdateResult();
    if (!context.mounted) return;
    messenger.hideCurrentSnackBar();

    switch (result.status) {
      case AppUpdateStatus.updateAvailable:
      case AppUpdateStatus.skipped:
        final release = result.release;
        if (release != null) {
          await showAppUpdateDialog(
            context,
            release,
            isEnglish: s.isEnglish,
            service: service,
          );
        }
        break;
      case AppUpdateStatus.upToDate:
      case AppUpdateStatus.cooldown:
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              s.isEnglish
                  ? 'You are already on the latest version (v$kCurrentAppVersion).'
                  : '当前已是最新版本（v$kCurrentAppVersion）',
            ),
            backgroundColor: const Color(0xFF1A7A6E),
          ),
        );
        break;
      case AppUpdateStatus.noApkAsset:
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              s.isEnglish
                  ? 'A new release was found, but no APK asset is attached yet.'
                  : '发现新版本，但暂未上传 APK 安装包，请稍后再试',
            ),
          ),
        );
        break;
      case AppUpdateStatus.error:
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              result.errorMessage ??
                  (s.isEnglish ? 'Update check failed.' : '检查更新失败，请稍后重试'),
            ),
            backgroundColor: Colors.red,
          ),
        );
        break;
    }
  }

  void _showDisclaimer(BuildContext context, AppStrings s) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.isEnglish ? 'Medical Disclaimer' : '免责声明'),
        content: SingleChildScrollView(
          child: Text(
            s.isEnglish
                ? 'HealthMate is a personal health archive and organization tool. All AI outputs are for reference only and do not constitute medical diagnosis or treatment.\n\nAlways follow your physician\'s advice. In an emergency, contact local emergency services immediately.\n\nAll health records and keys are encrypted locally on your device; HealthMate operates no cloud servers.\n\nLicense: MIT License'
                : '健康助手仅作为个人健康记录与管理辅助工具，所有AI问询参考不构成医疗诊断或治疗建议。\n\n'
                    '请务必遵照医生的医嘱进行治疗和用药，紧急情况请立即拨打急救电话。\n\n'
                    '本App不设云端服务器，所有档案、记录与API Key仅在您的设备本地加密保存。\n\n'
                    '开源协议：MIT License',
            style: const TextStyle(fontSize: 16, height: 1.6),
          ),
        ),
        actions: [
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(s.confirm),
          ),
        ],
      ),
    );
  }
}

class _LanguageSelector extends StatelessWidget {
  final AppLanguage current;
  final bool isEnglish;
  final ValueChanged<AppLanguage> onChanged;

  const _LanguageSelector({
    required this.current,
    required this.isEnglish,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return SegmentedButton<AppLanguage>(
      segments: [
        ButtonSegment(
          value: AppLanguage.system,
          label: Text(isEnglish ? 'Auto' : '跟随系统'),
        ),
        const ButtonSegment(value: AppLanguage.zh, label: Text('中文')),
        const ButtonSegment(value: AppLanguage.en, label: Text('EN')),
      ],
      selected: {current},
      onSelectionChanged: (sel) => onChanged(sel.first),
      style: ButtonStyle(
        textStyle: WidgetStateProperty.all(const TextStyle(fontSize: 13)),
      ),
    );
  }
}

class _ProfileTile extends StatelessWidget {
  final HealthProfile profile;
  final bool isActive;
  final bool isEnglish;
  final VoidCallback onSwitch;
  final VoidCallback? onDelete;

  const _ProfileTile({
    required this.profile,
    required this.isActive,
    required this.isEnglish,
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
        isActive
            ? (isEnglish ? 'Active' : '当前使用')
            : (isEnglish ? 'Tap to switch' : '点击切换'),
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
              tooltip: isEnglish ? 'Switch' : '切换到此档案',
              onPressed: onSwitch,
            ),
          if (onDelete != null)
            IconButton(
              icon: const Icon(Icons.delete_outline, color: Colors.red),
              tooltip: isEnglish ? 'Delete' : '删除档案',
              onPressed: onDelete,
            ),
        ],
      ),
      onTap: isActive ? null : onSwitch,
      minVerticalPadding: 12,
    );
  }
}

class _FontSizeSelector extends StatelessWidget {
  final FontSizePreference current;
  final bool isEnglish;
  final ValueChanged<FontSizePreference> onChanged;

  const _FontSizeSelector({
    required this.current,
    required this.isEnglish,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return SegmentedButton<FontSizePreference>(
      segments: [
        ButtonSegment(
          value: FontSizePreference.standard,
          label: Text(isEnglish ? 'Std' : '标准'),
        ),
        ButtonSegment(
          value: FontSizePreference.large,
          label: Text(isEnglish ? 'L' : '大'),
        ),
        ButtonSegment(
          value: FontSizePreference.huge,
          label: Text(isEnglish ? 'XL' : '超大'),
        ),
      ],
      selected: {current},
      onSelectionChanged: (s) => onChanged(s.first),
      style: ButtonStyle(
        textStyle: WidgetStateProperty.all(const TextStyle(fontSize: 14)),
      ),
    );
  }
}

class _ThemeModeSelector extends StatelessWidget {
  final AppThemePreference current;
  final bool isEnglish;
  final ValueChanged<AppThemePreference> onChanged;

  const _ThemeModeSelector({
    required this.current,
    required this.isEnglish,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return SegmentedButton<AppThemePreference>(
      segments: [
        ButtonSegment(
          value: AppThemePreference.system,
          label: Text(isEnglish ? 'System' : '跟随系统'),
        ),
        ButtonSegment(
          value: AppThemePreference.light,
          label: Text(isEnglish ? 'Light' : '浅色'),
        ),
        ButtonSegment(
          value: AppThemePreference.dark,
          label: Text(isEnglish ? 'Dark' : '深色'),
        ),
      ],
      selected: {current},
      onSelectionChanged: (s) => onChanged(s.first),
      style: ButtonStyle(
        textStyle: WidgetStateProperty.all(const TextStyle(fontSize: 14)),
      ),
    );
  }
}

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
  final VoidCallback? onTap;

  const _Tile({
    required this.icon,
    required this.title,
    this.subtitle,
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
      trailing: onTap != null ? const Icon(Icons.chevron_right) : null,
      onTap: onTap,
      minVerticalPadding: 16,
    );
  }
}
