import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/database/providers.dart';
import '../../core/models/health_profile.dart';
import '../voice/voice_service.dart';

/// 紧急医疗卡页面
///
/// 设计要求：
/// - 大字、高对比（红白配色）
/// - 离线可用（所有数据本地）
/// - 重要信息一眼看清（急救人员快速获取）
class EmergencyCardPage extends ConsumerWidget {
  const EmergencyCardPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profileAsync = ref.watch(currentProfileProvider);

    return Scaffold(
      backgroundColor: const Color(0xFFFFEBEE),
      appBar: AppBar(
        backgroundColor: const Color(0xFFD32F2F),
        foregroundColor: Colors.white,
        title: const Row(
          children: [
            Icon(Icons.emergency, size: 28),
            SizedBox(width: 8),
            Text('紧急医疗卡', style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.volume_up),
            tooltip: '朗读',
            onPressed: () => _speakCard(ref, profileAsync.valueOrNull),
          ),
        ],
      ),
      body: profileAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('加载失败：$e')),
        data: (profile) => profile == null
            ? const _NoProfile()
            : _CardContent(profile: profile),
      ),
    );
  }

  Future<void> _speakCard(WidgetRef ref, HealthProfile? profile) async {
    if (profile == null) return;
    final voice = ref.read(voiceServiceProvider);
    final buffer = StringBuffer('这是紧急医疗卡。');
    if (profile.bloodType != null) buffer.write('血型：${profile.bloodType}。');
    if (profile.allergies.isNotEmpty) {
      buffer.write('过敏：${profile.allergies.join("、")}。');
    }
    if (profile.implants.isNotEmpty) {
      buffer.write('植入设备：${profile.implants.map((i) => i.name).join("、")}。');
    }
    if (profile.emergencyContacts.isNotEmpty) {
      final c = profile.emergencyContacts.first;
      buffer.write('紧急联系人：${c.name}，电话：${c.phone}。');
    }
    await voice.speak(buffer.toString());
  }
}

class _CardContent extends StatelessWidget {
  final HealthProfile profile;
  const _CardContent({required this.profile});

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 顶部提示
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFD32F2F),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Text(
              '⚠️ 请急救人员查看以下重要信息',
              style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
              textAlign: TextAlign.center,
            ),
          ),
          const SizedBox(height: 20),

          // 血型（最重要，放最上面最大）
          _BigInfoCard(
            icon: Icons.water_drop,
            iconColor: Colors.red,
            label: '血型',
            value: profile.bloodType ?? '未填写',
            valueSize: 48,
          ),
          const SizedBox(height: 16),

          // 过敏史
          if (profile.allergies.isNotEmpty)
            _InfoSection(
              icon: Icons.warning_amber,
              iconColor: Colors.orange,
              title: '⚠️ 过敏史（用药前必看）',
              items: profile.allergies,
              urgent: true,
            ),

          // 植入设备
          if (profile.implants.isNotEmpty)
            _InfoSection(
              icon: Icons.settings_input_component,
              iconColor: Colors.blue,
              title: '🔩 植入设备（影响MRI等检查）',
              items: profile.implants.map((i) => i.name).toList(),
            ),

          // 慢性病
          if (profile.conditions.isNotEmpty)
            _InfoSection(
              icon: Icons.monitor_heart,
              iconColor: const Color(0xFF7B1FA2),
              title: '慢性病',
              items: profile.conditions.map((c) => c.name).toList(),
            ),

          // 当前用药
          if (profile.currentMedications.isNotEmpty)
            _InfoSection(
              icon: Icons.medication,
              iconColor: const Color(0xFF388E3C),
              title: '当前用药',
              items: profile.currentMedications
                  .where((m) => m.isActive)
                  .map((m) => '${m.name}${m.dosage != null ? " ${m.dosage}" : ""}')
                  .toList(),
            ),

          const SizedBox(height: 20),

          // 紧急联系人
          if (profile.emergencyContacts.isNotEmpty) ...[
            const Text('紧急联系人',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
            const SizedBox(height: 12),
            ...profile.emergencyContacts.map((c) => _ContactCard(contact: c)),
          ],
        ],
      ),
    );
  }
}

class _BigInfoCard extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String label;
  final String value;
  final double valueSize;

  const _BigInfoCard({
    required this.icon, required this.iconColor,
    required this.label, required this.value, required this.valueSize,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      color: Colors.white,
      elevation: 3,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Row(
          children: [
            Icon(icon, color: iconColor, size: 36),
            const SizedBox(width: 16),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: const TextStyle(fontSize: 18, color: Colors.grey)),
                Text(value, style: TextStyle(fontSize: valueSize, fontWeight: FontWeight.bold)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _InfoSection extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String title;
  final List<String> items;
  final bool urgent;

  const _InfoSection({
    required this.icon, required this.iconColor,
    required this.title, required this.items, this.urgent = false,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      color: urgent ? const Color(0xFFFFF3E0) : Colors.white,
      elevation: urgent ? 3 : 1,
      margin: const EdgeInsets.only(bottom: 16),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Icon(icon, color: iconColor),
              const SizedBox(width: 8),
              Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            ]),
            const SizedBox(height: 10),
            ...items.map((item) => Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                children: [
                  const Text('• ', style: TextStyle(fontSize: 20, color: Colors.grey)),
                  Expanded(child: Text(item, style: const TextStyle(fontSize: 20))),
                ],
              ),
            )),
          ],
        ),
      ),
    );
  }
}

class _ContactCard extends StatelessWidget {
  final EmergencyContact contact;
  const _ContactCard({required this.contact});

  @override
  Widget build(BuildContext context) {
    return Card(
      color: Colors.white,
      margin: const EdgeInsets.only(bottom: 12),
      child: ListTile(
        leading: const Icon(Icons.phone, color: Color(0xFF1A7A6E), size: 32),
        title: Text('${contact.name}（${contact.relationship ?? ""}）',
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
        subtitle: Text(contact.phone, style: const TextStyle(fontSize: 24, color: Color(0xFF1A7A6E))),
        contentPadding: const EdgeInsets.all(16),
      ),
    );
  }
}

class _NoProfile extends StatelessWidget {
  const _NoProfile();

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.person_off, size: 60, color: Colors.grey),
          SizedBox(height: 16),
          Text('请先在"档案"中填写个人信息', style: TextStyle(fontSize: 18)),
        ],
      ),
    );
  }
}
