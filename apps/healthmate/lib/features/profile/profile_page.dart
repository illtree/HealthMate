import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/database/profile_dao.dart';
import '../../core/database/providers.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/models/health_profile.dart';
import '../../core/services/external_share_service.dart';
import '../../core/services/family_share_service.dart';
import '../../core/services/medical_text_extractor.dart';
import '../../shared/widgets/profile_switcher_button.dart';
import 'widgets/chronic_condition_sheet.dart';

class ProfilePage extends ConsumerWidget {
  const ProfilePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(appStringsProvider);
    final profileAsync = ref.watch(currentProfileProvider);
    final genderAsync = ref.watch(currentProfileGenderProvider);

    return Scaffold(
      appBar: AppBar(
        title: Text(s.profileTab),
        actions: [
          IconButton(
            icon: const Icon(Icons.folder_shared_outlined),
            tooltip: s.shareArchive,
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const ArchiveSharePage(),
              ),
            ),
          ),
          const ProfileSwitcherButton(openProfileOnTapActive: false),
        ],
      ),
      body: profileAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('${s.loadFailed}: $e')),
        data: (profile) {
          if (profile == null) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.person_outline, size: 72, color: Colors.grey[400]),
                    const SizedBox(height: 16),
                    Text(
                      s.isEnglish ? 'No active profile' : '当前暂无健康档案',
                      style: const TextStyle(fontSize: 20),
                    ),
                    const SizedBox(height: 16),
                    ElevatedButton.icon(
                      onPressed: () => showCreateProfileDialog(context, ref),
                      icon: const Icon(Icons.person_add_alt_1),
                      label: Text(s.isEnglish ? 'Create Profile' : '新建健康档案'),
                    ),
                  ],
                ),
              ),
            );
          }

          final gender = genderAsync.valueOrNull;
          final genderDisplay =
              HealthProfileDao.displayGender(gender, isEnglish: s.isEnglish);
          final birthText = profile.birthDate != null
              ? '${profile.birthDate!.year}-${profile.birthDate!.month.toString().padLeft(2, '0')}-${profile.birthDate!.day.toString().padLeft(2, '0')}'
              : (s.isEnglish ? 'Not set' : '未设置');

          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              // ── 基本信息卡片 ──
              _SectionCard(
                title: s.basicInfo,
                icon: Icons.badge_outlined,
                actionLabel: s.edit,
                onAction: () => _editBasicInfo(context, ref, profile, gender, s),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _InfoRow(
                      label: s.isEnglish ? 'Name' : '姓名',
                      value: profile.name,
                    ),
                    _InfoRow(
                      label: s.isEnglish ? 'Gender' : '性别',
                      value: genderDisplay.isNotEmpty
                          ? genderDisplay
                          : (s.isEnglish ? 'Not set' : '未设置'),
                    ),
                    _InfoRow(
                      label: s.isEnglish ? 'Birth Date' : '出生日期',
                      value: birthText,
                    ),
                    _InfoRow(
                      label: s.isEnglish ? 'Blood Type' : '血型',
                      value: profile.bloodType?.isNotEmpty == true
                          ? profile.bloodType!
                          : (s.isEnglish ? 'Not set' : '未设置'),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),

              // ── 过敏史 ──
              _SectionCard(
                title: s.allergies,
                icon: Icons.warning_amber_rounded,
                accentColor: Colors.orange.shade800,
                actionLabel: s.isEnglish ? '+ Add' : '+ 添加',
                onAction: () => _addSimpleItem(
                  context: context,
                  ref: ref,
                  profile: profile,
                  title: s.allergies,
                  hint: s.isEnglish ? 'e.g. Penicillin, Seafood' : '例如：青霉素、海鲜',
                  onSave: (val) => HealthProfile(
                    id: profile.id,
                    name: profile.name,
                    avatarPath: profile.avatarPath,
                    birthDate: profile.birthDate,
                    bloodType: profile.bloodType,
                    allergies: [...profile.allergies, val],
                    conditions: profile.conditions,
                    currentMedications: profile.currentMedications,
                    implants: profile.implants,
                    emergencyContacts: profile.emergencyContacts,
                    createdAt: profile.createdAt,
                    updatedAt: DateTime.now(),
                  ),
                ),
                child: profile.allergies.isEmpty
                    ? _EmptyLine(s.isEnglish ? 'None recorded' : '暂无记录')
                    : Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: profile.allergies
                            .map((a) => Chip(
                                  label: Text(a, style: const TextStyle(fontSize: 15)),
                                  backgroundColor: Colors.orange.shade50,
                                  deleteIcon: const Icon(Icons.close, size: 18),
                                  onDeleted: () => _saveUpdatedProfile(
                                    ref,
                                    HealthProfile(
                                      id: profile.id,
                                      name: profile.name,
                                      avatarPath: profile.avatarPath,
                                      birthDate: profile.birthDate,
                                      bloodType: profile.bloodType,
                                      allergies: profile.allergies
                                          .where((e) => e != a)
                                          .toList(),
                                      conditions: profile.conditions,
                                      currentMedications:
                                          profile.currentMedications,
                                      implants: profile.implants,
                                      emergencyContacts:
                                          profile.emergencyContacts,
                                      createdAt: profile.createdAt,
                                      updatedAt: DateTime.now(),
                                    ),
                                  ),
                                ))
                            .toList(),
                      ),
              ),
              const SizedBox(height: 14),

              // ── 慢性病/诊断 ──
              _SectionCard(
                title: s.conditions,
                icon: Icons.medical_information_outlined,
                actionLabel: s.isEnglish ? '+ Add' : '+ 添加',
                onAction: () async {
                  final created = await showChronicConditionSheet(
                    context: context,
                    isEnglish: s.isEnglish,
                  );
                  if (created == null) return;
                  await _saveUpdatedProfile(
                    ref,
                    HealthProfile(
                      id: profile.id,
                      name: profile.name,
                      avatarPath: profile.avatarPath,
                      birthDate: profile.birthDate,
                      bloodType: profile.bloodType,
                      allergies: profile.allergies,
                      conditions: [...profile.conditions, created],
                      currentMedications: profile.currentMedications,
                      implants: profile.implants,
                      emergencyContacts: profile.emergencyContacts,
                      createdAt: profile.createdAt,
                      updatedAt: DateTime.now(),
                    ),
                  );
                },
                child: profile.conditions.isEmpty
                    ? _EmptyLine(s.isEnglish ? 'None recorded' : '暂无记录')
                    : Column(
                        children: profile.conditions.asMap().entries.map((entry) {
                          final idx = entry.key;
                          final c = entry.value;
                          final subtitleParts = [
                            c.status,
                            c.diagnosedYear,
                            c.notes,
                          ]
                              .whereType<String>()
                              .map((e) => e.trim())
                              .where((e) => e.isNotEmpty)
                              .toList();
                          Future<void> deleteAt() async {
                            final next = [...profile.conditions]..removeAt(idx);
                            await _saveUpdatedProfile(
                              ref,
                              HealthProfile(
                                id: profile.id,
                                name: profile.name,
                                avatarPath: profile.avatarPath,
                                birthDate: profile.birthDate,
                                bloodType: profile.bloodType,
                                allergies: profile.allergies,
                                conditions: next,
                                currentMedications: profile.currentMedications,
                                implants: profile.implants,
                                emergencyContacts: profile.emergencyContacts,
                                createdAt: profile.createdAt,
                                updatedAt: DateTime.now(),
                              ),
                            );
                          }

                          return ListTile(
                            contentPadding: EdgeInsets.zero,
                            dense: true,
                            onTap: () async {
                              final updated = await showChronicConditionSheet(
                                context: context,
                                isEnglish: s.isEnglish,
                                initial: c,
                                onDelete: deleteAt,
                              );
                              if (updated == null) return;
                              final next = [...profile.conditions];
                              next[idx] = updated;
                              await _saveUpdatedProfile(
                                ref,
                                HealthProfile(
                                  id: profile.id,
                                  name: profile.name,
                                  avatarPath: profile.avatarPath,
                                  birthDate: profile.birthDate,
                                  bloodType: profile.bloodType,
                                  allergies: profile.allergies,
                                  conditions: next,
                                  currentMedications: profile.currentMedications,
                                  implants: profile.implants,
                                  emergencyContacts: profile.emergencyContacts,
                                  createdAt: profile.createdAt,
                                  updatedAt: DateTime.now(),
                                ),
                              );
                            },
                            title: Text(c.name,
                                style: const TextStyle(fontSize: 17)),
                            subtitle: subtitleParts.isNotEmpty
                                ? Text(
                                    subtitleParts.join(' · '),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  )
                                : null,
                            trailing: IconButton(
                              icon: const Icon(Icons.delete_outline, size: 20),
                              onPressed: deleteAt,
                            ),
                          );
                        }).toList(),
                      ),
              ),
              const SizedBox(height: 14),

              // ── 正在用药 ──
              _SectionCard(
                title: s.medications,
                icon: Icons.medication_outlined,
                actionLabel: s.isEnglish ? '+ Add' : '+ 添加',
                onAction: () => _addMedication(context, ref, profile, s),
                child: profile.currentMedications.isEmpty
                    ? _EmptyLine(s.isEnglish ? 'None recorded' : '暂无用药记录')
                    : Column(
                        children: profile.currentMedications
                            .map((m) => ListTile(
                                  contentPadding: EdgeInsets.zero,
                                  dense: true,
                                  title: Text(
                                    m.name,
                                    style: TextStyle(
                                      fontSize: 17,
                                      decoration: m.isActive
                                          ? null
                                          : TextDecoration.lineThrough,
                                      color: m.isActive
                                          ? null
                                          : Colors.grey,
                                    ),
                                  ),
                                  subtitle: [m.dosage, m.frequency, m.purpose]
                                          .whereType<String>()
                                          .where((e) => e.isNotEmpty)
                                          .isNotEmpty
                                      ? Text([m.dosage, m.frequency, m.purpose]
                                          .whereType<String>()
                                          .where((e) => e.isNotEmpty)
                                          .join(' · '))
                                      : null,
                                  trailing: IconButton(
                                    icon: const Icon(Icons.delete_outline,
                                        size: 20),
                                    onPressed: () => _saveUpdatedProfile(
                                      ref,
                                      HealthProfile(
                                        id: profile.id,
                                        name: profile.name,
                                        avatarPath: profile.avatarPath,
                                        birthDate: profile.birthDate,
                                        bloodType: profile.bloodType,
                                        allergies: profile.allergies,
                                        conditions: profile.conditions,
                                        currentMedications: profile
                                            .currentMedications
                                            .where((e) => e.id != m.id)
                                            .toList(),
                                        implants: profile.implants,
                                        emergencyContacts:
                                            profile.emergencyContacts,
                                        createdAt: profile.createdAt,
                                        updatedAt: DateTime.now(),
                                      ),
                                    ),
                                  ),
                                ))
                            .toList(),
                      ),
              ),
              const SizedBox(height: 14),

              // ── 体内植入物 ──
              _SectionCard(
                title: s.implants,
                icon: Icons.monitor_heart_outlined,
                actionLabel: s.isEnglish ? '+ Add' : '+ 添加',
                onAction: () => _addSimpleItem(
                  context: context,
                  ref: ref,
                  profile: profile,
                  title: s.implants,
                  hint: s.isEnglish
                      ? 'e.g. Pacemaker, Coronary Stent'
                      : '例如：心脏支架、起搏器（MRI 安全注意）',
                  onSave: (val) => HealthProfile(
                    id: profile.id,
                    name: profile.name,
                    avatarPath: profile.avatarPath,
                    birthDate: profile.birthDate,
                    bloodType: profile.bloodType,
                    allergies: profile.allergies,
                    conditions: profile.conditions,
                    currentMedications: profile.currentMedications,
                    implants: [
                      ...profile.implants,
                      MedicalImplant(
                        id: DateTime.now().millisecondsSinceEpoch.toString(),
                        name: val,
                      ),
                    ],
                    emergencyContacts: profile.emergencyContacts,
                    createdAt: profile.createdAt,
                    updatedAt: DateTime.now(),
                  ),
                ),
                child: profile.implants.isEmpty
                    ? _EmptyLine(s.isEnglish ? 'None recorded' : '暂无记录')
                    : Column(
                        children: profile.implants
                            .map((imp) => ListTile(
                                  contentPadding: EdgeInsets.zero,
                                  dense: true,
                                  title: Text(imp.name,
                                      style: const TextStyle(fontSize: 17)),
                                  trailing: IconButton(
                                    icon: const Icon(Icons.delete_outline,
                                        size: 20),
                                    onPressed: () => _saveUpdatedProfile(
                                      ref,
                                      HealthProfile(
                                        id: profile.id,
                                        name: profile.name,
                                        avatarPath: profile.avatarPath,
                                        birthDate: profile.birthDate,
                                        bloodType: profile.bloodType,
                                        allergies: profile.allergies,
                                        conditions: profile.conditions,
                                        currentMedications:
                                            profile.currentMedications,
                                        implants: profile.implants
                                            .where((e) => e.id != imp.id)
                                            .toList(),
                                        emergencyContacts:
                                            profile.emergencyContacts,
                                        createdAt: profile.createdAt,
                                        updatedAt: DateTime.now(),
                                      ),
                                    ),
                                  ),
                                ))
                            .toList(),
                      ),
              ),
              const SizedBox(height: 14),

              // ── 紧急联系人 ──
              _SectionCard(
                title: s.isEnglish ? 'Emergency Contacts' : '紧急联系人',
                icon: Icons.contact_phone_outlined,
                actionLabel: s.isEnglish ? '+ Add' : '+ 添加',
                onAction: () => _addEmergencyContact(context, ref, profile, s),
                child: profile.emergencyContacts.isEmpty
                    ? _EmptyLine(s.isEnglish ? 'None recorded' : '暂无紧急联系人')
                    : Column(
                        children: profile.emergencyContacts
                            .map((c) => ListTile(
                                  contentPadding: EdgeInsets.zero,
                                  dense: true,
                                  title: Text(
                                    '${c.name}${c.relationship?.isNotEmpty == true ? ' (${c.relationship})' : ''}',
                                    style: const TextStyle(fontSize: 17),
                                  ),
                                  subtitle: Text(c.phone),
                                  trailing: IconButton(
                                    icon: const Icon(Icons.delete_outline,
                                        size: 20),
                                    onPressed: () => _saveUpdatedProfile(
                                      ref,
                                      HealthProfile(
                                        id: profile.id,
                                        name: profile.name,
                                        avatarPath: profile.avatarPath,
                                        birthDate: profile.birthDate,
                                        bloodType: profile.bloodType,
                                        allergies: profile.allergies,
                                        conditions: profile.conditions,
                                        currentMedications:
                                            profile.currentMedications,
                                        implants: profile.implants,
                                        emergencyContacts: profile
                                            .emergencyContacts
                                            .where((e) =>
                                                e.name != c.name ||
                                                e.phone != c.phone)
                                            .toList(),
                                        createdAt: profile.createdAt,
                                        updatedAt: DateTime.now(),
                                      ),
                                    ),
                                  ),
                                ))
                            .toList(),
                      ),
              ),
              const SizedBox(height: 32),
            ],
          );
        },
      ),
    );
  }

  Future<void> _saveUpdatedProfile(WidgetRef ref, HealthProfile updated) async {
    await ref.read(profileDaoProvider).updateProfile(updated);
    invalidateProfileQueries(ref);
  }

  Future<void> _editBasicInfo(
    BuildContext context,
    WidgetRef ref,
    HealthProfile profile,
    String? currentGender,
    AppStrings s,
  ) async {
    final nameCtrl = TextEditingController(text: profile.name);
    var selectedGender = HealthProfileDao.normalizeGender(currentGender);
    var birthDate = profile.birthDate;
    var bloodType = profile.bloodType;
    const bloodTypes = ['A+', 'A-', 'B+', 'B-', 'AB+', 'AB-', 'O+', 'O-'];

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: Text(s.basicInfo),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: InputDecoration(
                    labelText: s.isEnglish ? 'Name' : '姓名',
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  children: [
                    ('男', s.isEnglish ? 'Male' : '男'),
                    ('女', s.isEnglish ? 'Female' : '女'),
                  ].map((opt) {
                    return ChoiceChip(
                      label: Text(opt.$2),
                      selected: selectedGender == opt.$1,
                      onSelected: (sel) => setState(
                        () => selectedGender = sel ? opt.$1 : null,
                      ),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: () async {
                    final picked = await showDatePicker(
                      context: ctx,
                      initialDate: birthDate ?? DateTime(1975),
                      firstDate: DateTime(1900),
                      lastDate: DateTime.now(),
                    );
                    if (picked != null && ctx.mounted) {
                      setState(() => birthDate = picked);
                    }
                  },
                  icon: const Icon(Icons.cake_outlined),
                  label: Text(
                    birthDate != null
                        ? '${birthDate!.year}-${birthDate!.month.toString().padLeft(2, '0')}-${birthDate!.day.toString().padLeft(2, '0')}'
                        : (s.isEnglish ? 'Pick Birth Date' : '选择出生日期'),
                  ),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: bloodTypes.contains(bloodType) ? bloodType : null,
                  decoration: InputDecoration(
                    labelText: s.isEnglish ? 'Blood Type' : '血型',
                    border: const OutlineInputBorder(),
                  ),
                  items: [
                    DropdownMenuItem(
                      value: null,
                      child: Text(s.isEnglish ? 'Unknown' : '未填写'),
                    ),
                    ...bloodTypes
                        .map((b) => DropdownMenuItem(value: b, child: Text(b))),
                  ],
                  onChanged: (v) => setState(() => bloodType = v),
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
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(s.save),
            ),
          ],
        ),
      ),
    );

    if (saved != true || nameCtrl.text.trim().isEmpty) return;

    final updated = HealthProfile(
      id: profile.id,
      name: nameCtrl.text.trim(),
      avatarPath: profile.avatarPath,
      birthDate: birthDate,
      bloodType: bloodType,
      allergies: profile.allergies,
      conditions: profile.conditions,
      currentMedications: profile.currentMedications,
      implants: profile.implants,
      emergencyContacts: profile.emergencyContacts,
      createdAt: profile.createdAt,
      updatedAt: DateTime.now(),
    );
    final dao = ref.read(profileDaoProvider);
    await dao.updateProfile(updated);
    await dao.updateProfileGender(profile.id, selectedGender);
    invalidateProfileQueries(ref);
  }

  Future<void> _addSimpleItem({
    required BuildContext context,
    required WidgetRef ref,
    required HealthProfile profile,
    required String title,
    required String hint,
    required HealthProfile Function(String val) onSave,
  }) async {
    final s = ref.read(appStringsProvider);
    final ctrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: InputDecoration(
            hintText: hint,
            border: const OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(s.cancel),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(s.save),
          ),
        ],
      ),
    );
    final val = ctrl.text.trim();
    if (ok == true && val.isNotEmpty) {
      await _saveUpdatedProfile(ref, onSave(val));
    }
  }

  Future<void> _addMedication(
    BuildContext context,
    WidgetRef ref,
    HealthProfile profile,
    AppStrings s,
  ) async {
    final nameCtrl = TextEditingController();
    final doseCtrl = TextEditingController();
    final freqCtrl = TextEditingController();

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.medications),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameCtrl,
                autofocus: true,
                decoration: InputDecoration(
                  labelText: s.isEnglish ? 'Medication Name' : '药品名称',
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: doseCtrl,
                decoration: InputDecoration(
                  labelText: s.isEnglish ? 'Dosage (e.g. 5mg)' : '剂量（如 5mg）',
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: freqCtrl,
                decoration: InputDecoration(
                  labelText:
                      s.isEnglish ? 'Frequency (e.g. QD)' : '频次（如 每日一次）',
                  border: const OutlineInputBorder(),
                ),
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
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(s.save),
          ),
        ],
      ),
    );

    final name = MedicalTextExtractor.normalizeMedicationName(nameCtrl.text);
    if (ok != true || name.isEmpty) return;

    final newDose = doseCtrl.text.trim();
    final newFreq = freqCtrl.text.trim();
    final existingIdx = profile.currentMedications.indexWhere(
      (e) => MedicalTextExtractor.isSameMedicationName(e.name, name),
    );

    final List<Medication> updatedMeds;
    if (existingIdx >= 0) {
      if (newDose.isEmpty && newFreq.isEmpty) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                s.isEnglish
                    ? '"$name" is already in medications'
                    : '「$name」已在用药列表中，未重复添加',
              ),
            ),
          );
        }
        return;
      }
      final existing = profile.currentMedications[existingIdx];
      updatedMeds = List<Medication>.from(profile.currentMedications);
      updatedMeds[existingIdx] = Medication(
        id: existing.id,
        name: name,
        dosage: newDose.isNotEmpty ? newDose : existing.dosage,
        frequency: newFreq.isNotEmpty ? newFreq : existing.frequency,
        purpose: existing.purpose,
        isActive: true,
        startDate: existing.startDate,
      );
    } else {
      updatedMeds = MedicalTextExtractor.deduplicateMedications([
        ...profile.currentMedications,
        Medication.create(
          name: name,
          dosage: newDose.isNotEmpty ? newDose : null,
          frequency: newFreq.isNotEmpty ? newFreq : null,
        ),
      ]);
    }

    final updated = HealthProfile(
      id: profile.id,
      name: profile.name,
      avatarPath: profile.avatarPath,
      birthDate: profile.birthDate,
      bloodType: profile.bloodType,
      allergies: profile.allergies,
      conditions: profile.conditions,
      currentMedications: updatedMeds,
      implants: profile.implants,
      emergencyContacts: profile.emergencyContacts,
      createdAt: profile.createdAt,
      updatedAt: DateTime.now(),
    );
    await _saveUpdatedProfile(ref, updated);
    if (existingIdx >= 0 && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            s.isEnglish ? 'Updated "$name"' : '已更新「$name」剂量/频次',
          ),
        ),
      );
    }
  }

  Future<void> _addEmergencyContact(
    BuildContext context,
    WidgetRef ref,
    HealthProfile profile,
    AppStrings s,
  ) async {
    final nameCtrl = TextEditingController();
    final phoneCtrl = TextEditingController();
    final relCtrl = TextEditingController();

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.isEnglish ? 'Emergency Contact' : '紧急联系人'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameCtrl,
                autofocus: true,
                decoration: InputDecoration(
                  labelText: s.isEnglish ? 'Name' : '姓名',
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: phoneCtrl,
                keyboardType: TextInputType.phone,
                decoration: InputDecoration(
                  labelText: s.isEnglish ? 'Phone' : '联系电话',
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: relCtrl,
                decoration: InputDecoration(
                  labelText: s.isEnglish ? 'Relationship' : '关系（如 配偶/子女）',
                  border: const OutlineInputBorder(),
                ),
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
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(s.save),
          ),
        ],
      ),
    );

    if (ok != true ||
        nameCtrl.text.trim().isEmpty ||
        phoneCtrl.text.trim().isEmpty) {
      return;
    }

    final updated = HealthProfile(
      id: profile.id,
      name: profile.name,
      avatarPath: profile.avatarPath,
      birthDate: profile.birthDate,
      bloodType: profile.bloodType,
      allergies: profile.allergies,
      conditions: profile.conditions,
      currentMedications: profile.currentMedications,
      implants: profile.implants,
      emergencyContacts: [
        ...profile.emergencyContacts,
        EmergencyContact(
          name: nameCtrl.text.trim(),
          phone: phoneCtrl.text.trim(),
          relationship:
              relCtrl.text.trim().isNotEmpty ? relCtrl.text.trim() : null,
        ),
      ],
      createdAt: profile.createdAt,
      updatedAt: DateTime.now(),
    );
    await _saveUpdatedProfile(ref, updated);
  }
}

class _SectionCard extends StatelessWidget {
  final String title;
  final IconData icon;
  final Color? accentColor;
  final String actionLabel;
  final VoidCallback onAction;
  final Widget child;

  const _SectionCard({
    required this.title,
    required this.icon,
    this.accentColor,
    required this.actionLabel,
    required this.onAction,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final color = accentColor ?? const Color(0xFF1A7A6E);
    return Card(
      elevation: 0.5,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: Colors.grey.shade200),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, color: color, size: 22),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: onAction,
                  child: Text(actionLabel, style: const TextStyle(fontSize: 15)),
                ),
              ],
            ),
            const SizedBox(height: 8),
            child,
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
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          SizedBox(
            width: 110,
            child: Text(
              label,
              style: const TextStyle(fontSize: 15, color: Colors.grey),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500),
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyLine extends StatelessWidget {
  final String text;
  const _EmptyLine(this.text);

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: const TextStyle(fontSize: 15, color: Colors.grey),
    );
  }
}

enum _ArchiveImportMode { merge, createNew }

class _ArchiveImportDecision {
  final _ArchiveImportMode mode;
  final ProfileConflictStrategy strategy;
  const _ArchiveImportDecision(this.mode, this.strategy);
}

class ArchiveSharePage extends ConsumerStatefulWidget {
  const ArchiveSharePage({super.key});

  @override
  ConsumerState<ArchiveSharePage> createState() => _ArchiveSharePageState();
}

class _ArchiveSharePageState extends ConsumerState<ArchiveSharePage> {
  bool _includePhotos = true;
  bool _isExporting = false;
  bool _isImporting = false;

  Future<void> _exportArchive(
    HealthProfile profile,
    String? gender,
    AppStrings s,
  ) async {
    if (_isExporting || _isImporting) return;
    setState(() => _isExporting = true);
    try {
      final file = await FamilyShareService.exportProfileToFile(
        profile: profile,
        recordDao: ref.read(recordDaoProvider),
        gender: gender,
        includePhotos: _includePhotos,
        isEnglish: s.isEnglish,
      );
      if (!mounted) return;
      await ExternalShareService.shareFiles(
        filePaths: [file.path],
        subject: s.isEnglish
            ? '${profile.name} Health Archive'
            : '${profile.name}的健康档案',
        text: s.isEnglish
            ? 'HealthMate archive bundle for ${profile.name} (no API keys included).'
            : '健康助手档案分享包（${profile.name}），不含 API Key。',
        chooserTitle: s.shareArchive,
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('${s.shareFailed}: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isExporting = false);
    }
  }

  Future<void> _importArchive(AppStrings s) async {
    if (_isExporting || _isImporting) return;
    setState(() => _isImporting = true);
    try {
      final picked = await FilePicker.platform.pickFiles(
        type: FileType.any,
        withData: true,
      );
      if (picked == null || picked.files.isEmpty) return;

      final file = picked.files.single;
      final bytes = file.bytes ??
          (file.path != null ? await File(file.path!).readAsBytes() : null);
      if (bytes == null || bytes.isEmpty) {
        throw FormatException(
          s.isEnglish ? 'Unable to read selected file' : '无法读取所选文件内容',
        );
      }

      final bundle = await FamilyShareService.parseBundleInIsolate(bytes);
      if (!mounted) return;

      final existingProfiles =
          await ref.read(profileDaoProvider).getAllProfiles();
      if (!mounted) return;

      final sameNameTarget =
          existingProfiles.cast<HealthProfile?>().firstWhere(
                (p) => p?.name.trim() == bundle.profile.name.trim(),
                orElse: () => null,
              );

      ProfileDiffSummary? diffSummary;
      if (sameNameTarget != null) {
        final localGender = await ref
            .read(profileDaoProvider)
            .getProfileGender(sameNameTarget.id);
        final existingRecords =
            await ref.read(recordDaoProvider).exportAll(sameNameTarget.id);
        if (!mounted) return;
        diffSummary = FamilyShareService.analyzeMergeDiff(
          local: sameNameTarget,
          localGender: localGender,
          existingRecords: existingRecords,
          bundle: bundle,
          isEnglish: s.isEnglish,
        );
      }

      final decision = await _showImportConfirmDialog(
        bundle,
        sameNameTarget,
        diffSummary,
        s,
      );
      if (decision == null || !mounted) return;

      final result = await FamilyShareService.importBundleToDatabase(
        bundle: bundle,
        profileDao: ref.read(profileDaoProvider),
        recordDao: ref.read(recordDaoProvider),
        mergeTarget:
            decision.mode == _ArchiveImportMode.merge ? sameNameTarget : null,
        conflictStrategy: decision.strategy,
        customNewName: (decision.mode == _ArchiveImportMode.createNew &&
                sameNameTarget != null)
            ? (s.isEnglish
                ? '${bundle.profile.name} (Imported)'
                : '${bundle.profile.name}（导入）')
            : null,
      );

      invalidateProfileQueries(ref);
      await switchActiveProfile(ref, result.profileId);

      if (mounted) {
        final msg = result.skippedDuplicates > 0
            ? (s.isEnglish
                ? 'Imported "${result.profileName}": ${result.importedRecords} added, ${result.skippedDuplicates} duplicate(s) skipped'
                : '已导入「${result.profileName}」，新增 ${result.importedRecords} 条，跳过 ${result.skippedDuplicates} 条重复记录')
            : (s.isEnglish
                ? 'Imported "${result.profileName}" (${result.importedRecords} records)'
                : '已导入「${result.profileName}」，新增 ${result.importedRecords} 条记录');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(msg),
            backgroundColor: const Color(0xFF1A7A6E),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('${s.importFailed}: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isImporting = false);
    }
  }

  Future<_ArchiveImportDecision?> _showImportConfirmDialog(
    SharedProfileBundle bundle,
    HealthProfile? sameNameTarget,
    ProfileDiffSummary? diff,
    AppStrings s,
  ) async {
    var mode = sameNameTarget != null
        ? _ArchiveImportMode.merge
        : _ArchiveImportMode.createNew;
    var strategy = ProfileConflictStrategy.keepLocal;

    return showDialog<_ArchiveImportDecision>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: Text(s.confirmImportArchive),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${s.archiveNameLabel}: ${bundle.profile.name}',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 4),
                Text(
                  s.isEnglish
                      ? 'Records: ${bundle.records.length} · Photos: ${bundle.photoCount}'
                      : '包含记录：${bundle.records.length} 条 · 照片：${bundle.photoCount} 张',
                ),
                if (sameNameTarget != null && diff != null) ...[
                  const Divider(height: 20),
                  Text(
                    s.isEnglish
                        ? 'Same-name profile exists locally (${diff.newRecordsCount} new records).'
                        : '本机已存在同名档案（预计新增 ${diff.newRecordsCount} 条，去重 ${diff.duplicateRecordsCount} 条）。',
                    style: const TextStyle(fontSize: 13),
                  ),
                  const SizedBox(height: 8),
                  RadioListTile<_ArchiveImportMode>(
                    contentPadding: EdgeInsets.zero,
                    value: _ArchiveImportMode.merge,
                    groupValue: mode,
                    title: Text(s.isEnglish ? 'Merge into existing' : '合并到现有档案'),
                    onChanged: (v) => setState(() => mode = v!),
                  ),
                  RadioListTile<_ArchiveImportMode>(
                    contentPadding: EdgeInsets.zero,
                    value: _ArchiveImportMode.createNew,
                    groupValue: mode,
                    title:
                        Text(s.isEnglish ? 'Import as new profile' : '另存为新档案'),
                    onChanged: (v) => setState(() => mode = v!),
                  ),
                  if (mode == _ArchiveImportMode.merge && diff.hasConflicts) ...[
                    const SizedBox(height: 6),
                    SegmentedButton<ProfileConflictStrategy>(
                      segments: [
                        ButtonSegment(
                          value: ProfileConflictStrategy.keepLocal,
                          label: Text(s.isEnglish ? 'Keep local' : '保留本机'),
                        ),
                        ButtonSegment(
                          value: ProfileConflictStrategy.overwriteWithIncoming,
                          label: Text(s.isEnglish ? 'Use incoming' : '以导入为准'),
                        ),
                      ],
                      selected: {strategy},
                      onSelectionChanged: (sel) =>
                          setState(() => strategy = sel.first),
                    ),
                  ],
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(s.cancel),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(
                ctx,
                _ArchiveImportDecision(mode, strategy),
              ),
              child: Text(s.confirmImport),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(appStringsProvider);
    final profile = ref.watch(currentProfileProvider).valueOrNull;
    final gender = ref.watch(currentProfileGenderProvider).valueOrNull;

    return Scaffold(
      appBar: AppBar(title: Text(s.shareArchive)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (profile != null) ...[
            Card(
              elevation: 0.5,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(color: Colors.grey.shade200),
              ),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      s.isEnglish ? 'Export & Share Archive' : '打包分享当前档案',
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      s.isEnglish
                          ? '${profile.name} · Conditions: ${profile.conditions.length} · Meds: ${profile.currentMedications.where((m) => m.isActive).length} · Allergies: ${profile.allergies.length}'
                          : '${profile.name} · 慢性病 ${profile.conditions.length} 项 · 当前用药 ${profile.currentMedications.where((m) => m.isActive).length} 项 · 过敏史 ${profile.allergies.length} 项',
                      style: const TextStyle(fontSize: 15, color: Colors.grey),
                    ),
                    const SizedBox(height: 8),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        s.isEnglish ? 'Include original photos' : '同时打包病历/报告原图',
                      ),
                      subtitle: Text(
                        s.isEnglish
                            ? 'Compressed JPEG images; API keys are never exported'
                            : '仅包含健康档案与压缩原图，绝不包含任何 API Key',
                        style: const TextStyle(fontSize: 13),
                      ),
                      value: _includePhotos,
                      onChanged: (v) => setState(() => _includePhotos = v),
                    ),
                    const SizedBox(height: 10),
                    ElevatedButton.icon(
                      onPressed: _isExporting
                          ? null
                          : () => _exportArchive(profile, gender, s),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF1A7A6E),
                        foregroundColor: Colors.white,
                        minimumSize: const Size(double.infinity, 52),
                      ),
                      icon: _isExporting
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.ios_share),
                      label: Text(
                        _isExporting
                            ? (s.isEnglish ? 'Exporting...' : '正在打包分享文件...')
                            : (s.isEnglish ? 'Export & Share Archive' : '打包并分享档案'),
                        style: const TextStyle(fontSize: 17),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
          ],
          OutlinedButton.icon(
            onPressed: _isImporting ? null : () => _importArchive(s),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(double.infinity, 54),
            ),
            icon: _isImporting
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.file_download_outlined, size: 26),
            label: Text(
              _isImporting
                  ? (s.isEnglish ? 'Reading archive...' : '正在读取档案...')
                  : (s.isEnglish ? 'Import Received Archive' : '导入收到的档案'),
              style: const TextStyle(fontSize: 17),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            s.isEnglish
                ? 'To share AI API quota separately, go to Settings -> AI Engine -> Export Shared AI Token.'
                : '提示：病历包不含任何 API Key。如需共用内置 AI，请前往“设置 -> AI 引擎”单独生成 HMAI1 口令。',
            style: const TextStyle(fontSize: 14, color: Colors.grey, height: 1.5),
          ),
        ],
      ),
    );
  }
}
