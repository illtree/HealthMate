import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 健康档案页
class ProfilePage extends ConsumerWidget {
  const ProfilePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      appBar: AppBar(title: const Text('健康档案')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _SectionCard(
            title: '基本信息',
            icon: Icons.person,
            children: const [
              _InfoRow(label: '姓名', value: '未填写'),
              _InfoRow(label: '出生年月', value: '未填写'),
              _InfoRow(label: '血型', value: '未填写'),
            ],
          ),
          _SectionCard(
            title: '⚠️ 过敏史',
            icon: Icons.warning_amber,
            children: const [_AddButton(label: '添加过敏原')],
          ),
          _SectionCard(
            title: '慢性病',
            icon: Icons.monitor_heart,
            children: const [_AddButton(label: '添加慢性病')],
          ),
          _SectionCard(
            title: '当前用药',
            icon: Icons.medication,
            children: const [_AddButton(label: '添加药物')],
          ),
          _SectionCard(
            title: '🔩 植入设备',
            icon: Icons.settings_input_component,
            children: const [_AddButton(label: '添加植入设备')],
          ),
          _SectionCard(
            title: '紧急联系人',
            icon: Icons.phone,
            children: const [_AddButton(label: '添加紧急联系人')],
          ),
        ],
      ),
    );
  }
}

class _SectionCard extends StatelessWidget {
  final String title;
  final IconData icon;
  final List<Widget> children;

  const _SectionCard({required this.title, required this.icon, required this.children});

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 16),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Icon(icon, color: const Color(0xFF1A7A6E)),
              const SizedBox(width: 8),
              Text(title, style: Theme.of(context).textTheme.titleSmall),
            ]),
            const Divider(height: 24),
            ...children,
          ],
        ),
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  final String label;
  final String value;
  const _InfoRow({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: Theme.of(context).textTheme.bodyLarge),
          Text(value, style: Theme.of(context).textTheme.bodyLarge?.copyWith(
            color: const Color(0xFF888888),
          )),
        ],
      ),
    );
  }
}

class _AddButton extends StatelessWidget {
  final String label;
  const _AddButton({required this.label});

  @override
  Widget build(BuildContext context) {
    return TextButton.icon(
      onPressed: () {}, // TODO
      icon: const Icon(Icons.add_circle_outline),
      label: Text(label),
    );
  }
}
