import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_tts/flutter_tts.dart';
import '../../core/database/profile_dao.dart';
import '../../core/database/providers.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/models/health_profile.dart';
import '../settings/settings_page.dart';

typedef EmergencyCardPage = EmergencyPage;

class EmergencyPage extends ConsumerStatefulWidget {
  const EmergencyPage({super.key});

  @override
  ConsumerState<EmergencyPage> createState() => _EmergencyPageState();
}

class _EmergencyPageState extends ConsumerState<EmergencyPage> {
  final FlutterTts _tts = FlutterTts();
  bool _isSpeaking = false;

  @override
  void initState() {
    super.initState();
    _tts.setCompletionHandler(() {
      if (mounted) setState(() => _isSpeaking = false);
    });
  }

  @override
  void dispose() {
    _tts.stop();
    super.dispose();
  }

  int? _calcAge(DateTime? birthDate) {
    if (birthDate == null) return null;
    final now = DateTime.now();
    var age = now.year - birthDate.year;
    if (now.month < birthDate.month ||
        (now.month == birthDate.month && now.day < birthDate.day)) {
      age--;
    }
    return age >= 0 ? age : null;
  }

  String _buildSpeechText(HealthProfile p, String? gender, AppStrings s) {
    final buf = StringBuffer();
    final age = _calcAge(p.birthDate);
    if (s.isEnglish) {
      buf.write('Emergency Medical Card for ${p.name}. ');
      if (gender != null && gender.isNotEmpty) {
        buf.write('Gender: ${HealthProfileDao.displayGender(gender, isEnglish: true)}. ');
      }
      if (age != null) buf.write('Age: $age. ');
      buf.write('Blood type: ${p.bloodType ?? "Unknown"}. ');
      if (p.allergies.isNotEmpty) {
        buf.write('Allergies: ${p.allergies.join(", ")}. ');
      }
      if (p.implants.isNotEmpty) {
        buf.write('Medical implants: ${p.implants.map((i) => i.name).join(", ")}. ');
      }
      if (p.conditions.isNotEmpty) {
        buf.write('Conditions: ${p.conditions.map((c) => c.name).join(", ")}. ');
      }
      final meds = p.currentMedications.where((m) => m.isActive).toList();
      if (meds.isNotEmpty) {
        buf.write('Current medications: ${meds.map((m) => m.name).join(", ")}. ');
      }
    } else {
      buf.write('紧急医疗卡：${p.name}。');
      if (gender != null && gender.isNotEmpty) {
        buf.write('性别：${HealthProfileDao.displayGender(gender, isEnglish: false)}。');
      }
      if (age != null) buf.write('年龄：$age岁。');
      buf.write('血型：${p.bloodType ?? "未填写"}。');
      if (p.allergies.isNotEmpty) {
        buf.write('过敏史：${p.allergies.join("、")}。');
      }
      if (p.implants.isNotEmpty) {
        buf.write('体内植入物：${p.implants.map((i) => i.name).join("、")}。');
      }
      if (p.conditions.isNotEmpty) {
        buf.write('慢性病：${p.conditions.map((c) => c.name).join("、")}。');
      }
      final meds = p.currentMedications.where((m) => m.isActive).toList();
      if (meds.isNotEmpty) {
        buf.write('正在用药：${meds.map((m) => m.name).join("、")}。');
      }
    }
    return buf.toString();
  }

  Future<void> _toggleSpeech(
    HealthProfile profile,
    String? gender,
    AppStrings s,
  ) async {
    if (_isSpeaking) {
      await _tts.stop();
      setState(() => _isSpeaking = false);
      return;
    }
    try {
      final rate = ref.read(speechRateProvider);
      await _tts.setLanguage(s.isEnglish ? 'en-US' : 'zh-CN');
      await _tts.setSpeechRate(rate);
      setState(() => _isSpeaking = true);
      await _tts.speak(_buildSpeechText(profile, gender, s));
    } catch (e) {
      setState(() => _isSpeaking = false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${s.speakFailed}: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(appStringsProvider);
    final profileAsync = ref.watch(currentProfileProvider);
    final gender = ref.watch(currentProfileGenderProvider).valueOrNull;

    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFFC62828),
        foregroundColor: Colors.white,
        iconTheme: const IconThemeData(color: Colors.white),
        titleTextStyle: const TextStyle(
          color: Colors.white,
          fontSize: 20,
          fontWeight: FontWeight.w600,
        ),
        title: Text(s.emergencyCard),
        actions: [
          if (profileAsync.valueOrNull != null)
            IconButton(
              icon: Icon(_isSpeaking ? Icons.stop_circle : Icons.volume_up),
              tooltip: _isSpeaking ? s.stopSpeaking : s.readAloud,
              onPressed: () =>
                  _toggleSpeech(profileAsync.valueOrNull!, gender, s),
            ),
        ],
      ),
      body: profileAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('${s.loadFailed}: $e')),
        data: (profile) {
          if (profile == null) {
            return Center(
              child: Text(s.isEnglish ? 'No active profile' : '请先建立健康档案'),
            );
          }

          final genderText =
              HealthProfileDao.displayGender(gender, isEnglish: s.isEnglish);
          final age = _calcAge(profile.birthDate);
          final activeMeds =
              profile.currentMedications.where((m) => m.isActive).toList();

          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Container(
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: const Color(0xFFFDF0F0),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: const Color(0xFFF3C6C6)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            profile.name,
                            style: const TextStyle(
                              fontSize: 26,
                              fontWeight: FontWeight.bold,
                              color: Color(0xFF9E1C1C),
                            ),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 6),
                          decoration: BoxDecoration(
                            color: const Color(0xFFC62828),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            profile.bloodType?.isNotEmpty == true
                                ? profile.bloodType!
                                : (s.isEnglish ? 'Blood: ?' : '血型未填'),
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      [
                        if (genderText.isNotEmpty) genderText,
                        if (age != null)
                          (s.isEnglish ? 'Age $age' : '$age 岁'),
                      ].join(' · '),
                      style: const TextStyle(
                        fontSize: 16,
                        color: Colors.black87,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              _EmergencyCardSection(
                title: s.allergies,
                icon: Icons.warning_amber_rounded,
                accentColor: Colors.deepOrange.shade700,
                items: profile.allergies,
                emptyText: s.isEnglish ? 'None recorded' : '暂无记录',
              ),
              const SizedBox(height: 12),
              _EmergencyCardSection(
                title: s.implants,
                icon: Icons.monitor_heart_outlined,
                accentColor: const Color(0xFFC62828),
                items: profile.implants.map((i) => i.name).toList(),
                emptyText: s.isEnglish ? 'None recorded' : '暂无记录',
              ),
              const SizedBox(height: 12),
              _EmergencyCardSection(
                title: s.conditions,
                icon: Icons.medical_information_outlined,
                accentColor: const Color(0xFF1A7A6E),
                items: profile.conditions.map((c) => c.name).toList(),
                emptyText: s.isEnglish ? 'None recorded' : '暂无记录',
              ),
              const SizedBox(height: 12),
              _EmergencyCardSection(
                title: s.medications,
                icon: Icons.medication_outlined,
                accentColor: const Color(0xFF1A7A6E),
                items: activeMeds
                    .map((m) => [m.name, m.dosage, m.frequency]
                        .whereType<String>()
                        .where((e) => e.isNotEmpty)
                        .join(' · '))
                    .toList(),
                emptyText: s.isEnglish ? 'None recorded' : '暂无用药',
              ),
              const SizedBox(height: 12),
              Card(
                elevation: 0.5,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: BorderSide(color: Colors.grey.shade200),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.contact_phone,
                              color: Color(0xFFC62828)),
                          const SizedBox(width: 8),
                          Text(
                            s.isEnglish ? 'Emergency Contacts' : '紧急联系人',
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      if (profile.emergencyContacts.isEmpty)
                        Text(
                          s.isEnglish ? 'None recorded' : '暂无紧急联系人',
                          style: const TextStyle(color: Colors.grey),
                        )
                      else
                        ...profile.emergencyContacts.map(
                          (c) => ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(
                              '${c.name}${c.relationship?.isNotEmpty == true ? ' (${c.relationship})' : ''}',
                              style: const TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            subtitle: Text(
                              c.phone,
                              style: const TextStyle(fontSize: 16),
                            ),
                            trailing: IconButton(
                              icon: const Icon(Icons.copy),
                              tooltip: s.copy,
                              onPressed: () async {
                                await Clipboard.setData(
                                  ClipboardData(text: c.phone),
                                );
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(content: Text(s.copiedText)),
                                  );
                                }
                              },
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _EmergencyCardSection extends StatelessWidget {
  final String title;
  final IconData icon;
  final Color accentColor;
  final List<String> items;
  final String emptyText;

  const _EmergencyCardSection({
    required this.title,
    required this.icon,
    required this.accentColor,
    required this.items,
    required this.emptyText,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 0.5,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: Colors.grey.shade200),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, color: accentColor),
                const SizedBox(width: 8),
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (items.isEmpty)
              Text(emptyText, style: const TextStyle(color: Colors.grey))
            else
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: items
                    .map(
                      (item) => Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: accentColor.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          item,
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w500,
                            color: accentColor,
                          ),
                        ),
                      ),
                    )
                    .toList(),
              ),
          ],
        ),
      ),
    );
  }
}
