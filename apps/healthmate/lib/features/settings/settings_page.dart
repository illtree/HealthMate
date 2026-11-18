import 'package:flutter/material.dart';

/// 设置页
class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: ListView(
        children: [
          _SettingSection(title: '显示', children: [
            _SettingTile(icon: Icons.text_fields, title: '字体大小', subtitle: '大'),
            _SettingTile(icon: Icons.contrast, title: '高对比度', trailing: const Switch(value: false, onChanged: null)),
          ]),
          _SettingSection(title: '语音', children: [
            _SettingTile(icon: Icons.speed, title: '朗读语速', subtitle: '正常'),
            _SettingTile(icon: Icons.volume_up, title: '朗读音量', subtitle: '100%'),
          ]),
          _SettingSection(title: '档案管理', children: [
            _SettingTile(icon: Icons.people, title: '管理档案', onTap: () {}),
            _SettingTile(icon: Icons.download, title: '导出数据备份', onTap: () {}),
            _SettingTile(icon: Icons.upload, title: '导入数据', onTap: () {}),
          ]),
          _SettingSection(title: 'AI配置（可选）', children: [
            _SettingTile(
              icon: Icons.key,
              title: 'API Key',
              subtitle: '未配置（使用一键复制模式）',
              onTap: () {},
            ),
          ]),
          _SettingSection(title: '关于', children: [
            _SettingTile(icon: Icons.info, title: '版本', subtitle: 'v0.1.0'),
            _SettingTile(icon: Icons.code, title: '开源地址', subtitle: 'github.com/healthmate', onTap: () {}),
            _SettingTile(icon: Icons.gavel, title: '免责声明', onTap: () {}),
          ]),
        ],
      ),
    );
  }
}

class _SettingSection extends StatelessWidget {
  final String title;
  final List<Widget> children;
  const _SettingSection({required this.title, required this.children});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
          child: Text(title,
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

class _SettingTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;

  const _SettingTile({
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
      subtitle: subtitle != null ? Text(subtitle!, style: const TextStyle(fontSize: 14)) : null,
      trailing: trailing ?? (onTap != null ? const Icon(Icons.chevron_right) : null),
      onTap: onTap,
      minVerticalPadding: 16,
    );
  }
}
