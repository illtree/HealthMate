import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/database/providers.dart';
import '../../core/models/health_profile.dart';
import '../../core/services/medical_text_extractor.dart';
import '../../shared/widgets/id_card_scan_helper.dart';
import '../../shared/widgets/profile_switcher_button.dart';
import '../emergency/emergency_page.dart';
import '../settings/reminder_page.dart';
import '../timeline/record_detail_page.dart';

/// 健康档案页（连接真实数据）
class ProfilePage extends ConsumerWidget {
  const ProfilePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profileAsync = ref.watch(currentProfileProvider);
    final gender = ref.watch(currentProfileGenderProvider).valueOrNull;

    return Scaffold(
      appBar: AppBar(
        title: const Text('健康档案'),
        actions: [
          const ProfileSwitcherButton(),
          profileAsync.whenOrNull(
            data: (profile) => profile != null
                ? IconButton(
                    icon: const Icon(Icons.edit),
                    tooltip: '编辑基本信息',
                    onPressed: () =>
                        _editBasicInfo(context, ref, profile, gender),
                  )
                : null,
          ) ?? const SizedBox.shrink(),
        ],
      ),
      body: profileAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.error_outline, size: 48, color: Colors.red),
              const SizedBox(height: 16),
              Text('加载失败：$e', textAlign: TextAlign.center),
              const SizedBox(height: 16),
              ElevatedButton(
                onPressed: () => ref.refresh(currentProfileProvider),
                child: const Text('重试'),
              ),
            ],
          ),
        ),
        data: (profile) {
          if (profile == null) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.person_outline,
                      size: 72,
                      color: Theme.of(context)
                          .colorScheme
                          .primary
                          .withValues(alpha: 0.45),
                    ),
                    const SizedBox(height: 16),
                    Text('尚未建立健康档案',
                        style: Theme.of(context).textTheme.titleLarge),
                    const SizedBox(height: 8),
                    const Text(
                      '建立档案后可管理过敏史、慢性病、用药及急救卡；也可以到“分享 -> 分享档案”直接导入已有档案。',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 15, color: Colors.grey),
                    ),
                    const SizedBox(height: 24),
                    ElevatedButton.icon(
                      onPressed: () => showCreateProfileDialog(context, ref),
                      icon: const Icon(Icons.person_add_alt_1),
                      label: const Text('新建档案', style: TextStyle(fontSize: 18)),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF1A7A6E),
                        foregroundColor: Colors.white,
                        minimumSize: const Size(200, 52),
                      ),
                    ),
                  ],
                ),
              ),
            );
          }
          return _ProfileBody(profile: profile, gender: gender);
        },
      ),
    );
  }

  void _editBasicInfo(
    BuildContext context,
    WidgetRef ref,
    HealthProfile profile,
    String? gender,
  ) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _BasicInfoSheet(
        profile: profile,
        ref: ref,
        initialGender: gender,
      ),
    );
  }
}

// ─────────────────── 档案主体 ───────────────────

class _ProfileBody extends ConsumerWidget {
  final HealthProfile profile;
  final String? gender;
  const _ProfileBody({required this.profile, this.gender});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // 紧急医疗卡 & 用药提醒（与当前人物强关联，放在档案页最醒目位置）
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Row(
            children: [
              Expanded(
                child: _QuickFeatureCard(
                  icon: Icons.medical_services,
                  label: '紧急医疗卡',
                  color: const Color(0xFFD32F2F),
                  bgColor: const Color(0xFFFFEBEE),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const EmergencyCardPage(),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _QuickFeatureCard(
                  icon: Icons.alarm,
                  label: '用药提醒',
                  color: const Color(0xFF1A7A6E),
                  bgColor: const Color(0xFFE0F2F1),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const ReminderPage(),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        _SectionCard(
          title: '基本信息',
          icon: Icons.person,
          children: [
            _InfoRow(label: '姓名', value: profile.name),
            _InfoRow(label: '性别', value: gender ?? '未填写'),
            _InfoRow(
              label: '出生年月',
              value: profile.birthDate != null
                  ? '${profile.birthDate!.year}年${profile.birthDate!.month}月${profile.birthDate!.day}日'
                  : '未填写',
            ),
            _InfoRow(
              label: '年龄',
              value: profile.age != null ? '${profile.age}岁' : '未填写',
            ),
            _InfoRow(label: '血型', value: profile.bloodType ?? '未填写'),
          ],
        ),
        _SectionCard(
          title: '过敏史',
          icon: Icons.warning_amber,
          children: [
            ...profile.allergies.map((a) => _ListItem(
                  text: a,
                  onTap: () => _editAllergy(context, ref, profile, a),
                  onDelete: () => _deleteAllergy(context, ref, profile, a),
                )),
            _AddButton(
              label: '添加过敏原',
              onTap: () => _addAllergy(context, ref, profile),
            ),
          ],
        ),
        _SectionCard(
          title: '慢性病',
          icon: Icons.monitor_heart,
          children: [
            ...profile.conditions.map((c) => _ListItem(
                  text: '${c.name}${c.diagnosedYear != null ? '（${c.diagnosedYear}年确诊）' : ''}',
                  subtitle: c.notes,
                  onTap: () => _editCondition(context, ref, profile, c),
                  onDelete: () => _deleteCondition(context, ref, profile, c),
                )),
            _AddButton(
              label: '添加慢性病',
              onTap: () => _addCondition(context, ref, profile),
            ),
          ],
        ),
        _SectionCard(
          title: '当前用药',
          icon: Icons.medication,
          children: [
            ...profile.currentMedications.where((m) => m.isActive).map((m) => _ListItem(
                  text: m.name,
                  subtitle: [m.dosage, m.frequency, m.purpose]
                      .where((s) => s != null && s.isNotEmpty)
                      .join(' · '),
                  onTap: () => _editMedication(context, ref, profile, m),
                  onDelete: () => _deleteMedication(context, ref, profile, m),
                )),
            _AddButton(
              label: '添加药物',
              onTap: () => _addMedication(context, ref, profile),
            ),
          ],
        ),
        _SectionCard(
          title: '植入设备',
          icon: Icons.settings_input_component,
          children: [
            ...profile.implants.map((i) => _ListItem(
                  text: i.name,
                  subtitle: i.notes,
                  onTap: () => _editImplant(context, ref, profile, i),
                  onDelete: () => _deleteImplant(context, ref, profile, i),
                )),
            _AddButton(
              label: '添加植入设备',
              onTap: () => _addImplant(context, ref, profile),
            ),
          ],
        ),
        _SectionCard(
          title: '紧急联系人',
          icon: Icons.phone,
          children: [
            ...profile.emergencyContacts.map((c) => _ListItem(
                  text: '${c.name}${c.relationship != null ? '（${c.relationship}）' : ''}',
                  subtitle: c.phone,
                  onTap: () => _editContact(context, ref, profile, c),
                )),
            _AddButton(
              label: '添加紧急联系人',
              onTap: () => _addContact(context, ref, profile),
            ),
          ],
        ),
        const SizedBox(height: 32),
      ],
    );
  }

  Future<void> _saveProfile(BuildContext context, WidgetRef ref, HealthProfile updated) async {
    try {
      final dao = ref.read(profileDaoProvider);
      await dao.updateProfile(updated);
      ref.invalidate(currentProfileProvider);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('✅ 已保存'), duration: Duration(seconds: 2)),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('保存失败：$e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  void _deleteAllergy(BuildContext context, WidgetRef ref, HealthProfile profile, String allergy) {
    final updated = _copy(profile, allergies: profile.allergies.where((a) => a != allergy).toList());
    _saveProfile(context, ref, updated);
  }

  void _deleteCondition(BuildContext context, WidgetRef ref, HealthProfile profile, ChronicCondition cond) {
    final updated = _copy(profile, conditions: profile.conditions.where((c) => c.name != cond.name).toList());
    _saveProfile(context, ref, updated);
  }

  void _deleteMedication(BuildContext context, WidgetRef ref, HealthProfile profile, Medication med) {
    final updated = _copy(profile, medications: profile.currentMedications.where((m) => m.id != med.id).toList());
    _saveProfile(context, ref, updated);
  }

  void _deleteImplant(BuildContext context, WidgetRef ref, HealthProfile profile, MedicalImplant implant) {
    final updated = _copy(profile, implants: profile.implants.where((i) => i.id != implant.id).toList());
    _saveProfile(context, ref, updated);
  }

  void _addAllergy(BuildContext context, WidgetRef ref, HealthProfile profile) {
    _showSimpleInputDialog(
      context: context,
      title: '添加过敏原',
      hint: '例如：青霉素、花生、海鲜',
      onConfirm: (text) {
        if (text.trim().isEmpty) return;
        _saveProfile(context, ref, _copy(profile, allergies: [...profile.allergies, text.trim()]));
      },
    );
  }

  void _editAllergy(BuildContext context, WidgetRef ref, HealthProfile profile, String current) {
    _showSimpleInputDialog(
      context: context,
      title: '查看/编辑过敏原',
      hint: '例如：青霉素、花生、海鲜',
      initialValue: current,
      confirmText: '保存',
      onConfirm: (text) {
        if (text.trim().isEmpty) return;
        final updated = profile.allergies.map((a) => a == current ? text.trim() : a).toList();
        _saveProfile(context, ref, _copy(profile, allergies: updated));
      },
    );
  }

  void _addCondition(BuildContext context, WidgetRef ref, HealthProfile profile) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => _ConditionSheet(
        onSave: (cond) => _saveProfile(context, ref, _copy(profile, conditions: [...profile.conditions, cond])),
      ),
    );
  }

  void _editCondition(BuildContext context, WidgetRef ref, HealthProfile profile, ChronicCondition current) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => _ConditionSheet(
        initial: current,
        onSave: (cond) {
          final updated = profile.conditions.map((c) => identical(c, current) || c.name == current.name ? cond : c).toList();
          _saveProfile(context, ref, _copy(profile, conditions: updated));
        },
      ),
    );
  }

  void _addMedication(BuildContext context, WidgetRef ref, HealthProfile profile) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => _MedicationSheet(
        onSave: (med) => _saveProfile(context, ref, _copy(profile, medications: [...profile.currentMedications, med])),
      ),
    );
  }

  void _editMedication(BuildContext context, WidgetRef ref, HealthProfile profile, Medication current) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => _MedicationSheet(
        initial: current,
        onSave: (med) {
          final updated = profile.currentMedications.map((m) => m.id == current.id ? med : m).toList();
          _saveProfile(context, ref, _copy(profile, medications: updated));
        },
      ),
    );
  }

  void _addImplant(BuildContext context, WidgetRef ref, HealthProfile profile) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => _ImplantSheet(
        onSave: (implant) => _saveProfile(context, ref, _copy(profile, implants: [...profile.implants, implant])),
      ),
    );
  }

  void _editImplant(BuildContext context, WidgetRef ref, HealthProfile profile, MedicalImplant current) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => _ImplantSheet(
        initial: current,
        onSave: (implant) {
          final updated = profile.implants.map((i) => i.id == current.id ? implant : i).toList();
          _saveProfile(context, ref, _copy(profile, implants: updated));
        },
      ),
    );
  }

  void _addContact(BuildContext context, WidgetRef ref, HealthProfile profile) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => _ContactSheet(
        onSave: (contact) => _saveProfile(context, ref,
            _copy(profile, emergencyContacts: [...profile.emergencyContacts, contact])),
      ),
    );
  }

  void _editContact(BuildContext context, WidgetRef ref, HealthProfile profile, EmergencyContact current) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => _ContactSheet(
        initial: current,
        onSave: (contact) {
          final updated = profile.emergencyContacts.map((c) => identical(c, current) || (c.name == current.name && c.phone == current.phone) ? contact : c).toList();
          _saveProfile(context, ref, _copy(profile, emergencyContacts: updated));
        },
      ),
    );
  }

  HealthProfile _copy(
    HealthProfile p, {
    String? name,
    DateTime? birthDate,
    String? bloodType,
    List<String>? allergies,
    List<ChronicCondition>? conditions,
    List<Medication>? medications,
    List<MedicalImplant>? implants,
    List<EmergencyContact>? emergencyContacts,
  }) {
    return HealthProfile(
      id: p.id,
      name: name ?? p.name,
      avatarPath: p.avatarPath,
      birthDate: birthDate ?? p.birthDate,
      bloodType: bloodType ?? p.bloodType,
      allergies: allergies ?? p.allergies,
      conditions: conditions ?? p.conditions,
      currentMedications: medications ?? p.currentMedications,
      implants: implants ?? p.implants,
      emergencyContacts: emergencyContacts ?? p.emergencyContacts,
      createdAt: p.createdAt,
      updatedAt: DateTime.now(),
    );
  }

  void _showSimpleInputDialog({
    required BuildContext context,
    required String title,
    required String hint,
    required ValueChanged<String> onConfirm,
    String? initialValue,
    String confirmText = '添加',
  }) {
    final controller = TextEditingController(text: initialValue);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: InputDecoration(hintText: hint),
          style: const TextStyle(fontSize: 18),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          ElevatedButton(
            onPressed: () {
              onConfirm(controller.text);
              Navigator.pop(ctx);
            },
            child: Text(confirmText),
          ),
        ],
      ),
    );
  }
}

class _QuickFeatureCard extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final Color bgColor;
  final VoidCallback onTap;

  const _QuickFeatureCard({
    required this.icon,
    required this.label,
    required this.color,
    required this.bgColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: bgColor,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: color.withValues(alpha: 0.25)),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, color: color, size: 26),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                    color: color,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ─────────────────── 基本信息编辑弹窗 ───────────────────

class _BasicInfoSheet extends StatefulWidget {
  final HealthProfile profile;
  final WidgetRef ref;
  final String? initialGender;
  const _BasicInfoSheet({
    required this.profile,
    required this.ref,
    this.initialGender,
  });

  @override
  State<_BasicInfoSheet> createState() => _BasicInfoSheetState();
}

class _BasicInfoSheetState extends State<_BasicInfoSheet> {
  late final TextEditingController _nameCtrl;
  String? _gender;
  DateTime? _birthDate;
  String? _bloodType;
  bool _isScanning = false;
  static const _bloodTypes = ['A+', 'A-', 'B+', 'B-', 'AB+', 'AB-', 'O+', 'O-'];

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.profile.name);
    _gender = widget.initialGender;
    _birthDate = widget.profile.birthDate;
    _bloodType = widget.profile.bloodType;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        left: 24, right: 24, top: 24,
        bottom: MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text('编辑基本信息',
                      style: Theme.of(context).textTheme.titleLarge),
                ),
                TextButton.icon(
                  onPressed: _isScanning ? null : _scanIdCard,
                  icon: _isScanning
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.badge_outlined),
                  label: Text(
                    _isScanning ? '识别中…' : '拍证件填写',
                    style: const TextStyle(fontSize: 16),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _nameCtrl,
              decoration: const InputDecoration(labelText: '姓名', border: OutlineInputBorder()),
              style: const TextStyle(fontSize: 18),
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 10,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const Text('性别：', style: TextStyle(fontSize: 16)),
                ...['男', '女'].map(
                  (g) => ChoiceChip(
                    label: Text(g, style: const TextStyle(fontSize: 16)),
                    selected: _gender == g,
                    onSelected: (selected) => setState(
                      () => _gender = selected ? g : null,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            OutlinedButton.icon(
              onPressed: _pickBirthDate,
              icon: const Icon(Icons.calendar_today),
              label: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(_birthDate != null
                    ? '出生日期：${_birthDate!.year}年${_birthDate!.month}月${_birthDate!.day}日'
                    : '选择出生日期'),
              ),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(double.infinity, 52),
                textStyle: const TextStyle(fontSize: 16),
              ),
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<String>(
              value: _bloodType,
              decoration: const InputDecoration(labelText: '血型', border: OutlineInputBorder()),
              style: const TextStyle(fontSize: 18, color: Colors.black87),
              items: _bloodTypes.map((t) => DropdownMenuItem(value: t, child: Text(t))).toList(),
              onChanged: (v) => setState(() => _bloodType = v),
              hint: const Text('请选择'),
            ),
            const SizedBox(height: 24),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('取消', style: TextStyle(fontSize: 18)),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: ElevatedButton(
                    onPressed: _save,
                    child: const Text('保存', style: TextStyle(fontSize: 18)),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _scanIdCard() async {
    setState(() => _isScanning = true);
    final parsed = await scanIdCardWithUi(context);
    if (!mounted) return;
    setState(() {
      _isScanning = false;
      if (parsed != null) {
        if (parsed.name != null) _nameCtrl.text = parsed.name!;
        if (parsed.gender != null) _gender = parsed.gender;
        if (parsed.birthDate != null) _birthDate = parsed.birthDate;
      }
    });
    if (parsed != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('✅ 已识别证件信息，请核对后点击保存')),
      );
    }
  }

  Future<void> _pickBirthDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _birthDate ?? DateTime(1960),
      firstDate: DateTime(1900),
      lastDate: DateTime.now(),
      helpText: '选择出生日期',
    );
    if (picked != null) setState(() => _birthDate = picked);
  }

  Future<void> _save() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('姓名不能为空')));
      return;
    }
    final updated = HealthProfile(
      id: widget.profile.id,
      name: name,
      avatarPath: widget.profile.avatarPath,
      birthDate: _birthDate,
      bloodType: _bloodType,
      allergies: widget.profile.allergies,
      conditions: widget.profile.conditions,
      currentMedications: widget.profile.currentMedications,
      implants: widget.profile.implants,
      emergencyContacts: widget.profile.emergencyContacts,
      createdAt: widget.profile.createdAt,
      updatedAt: DateTime.now(),
    );
    final dao = widget.ref.read(profileDaoProvider);
    await dao.updateProfile(updated);
    await dao.updateProfileGender(widget.profile.id, _gender);
    invalidateProfileQueries(widget.ref);
    if (mounted) Navigator.pop(context);
  }
}

// ─────────────────── 表单弹窗 ───────────────────

class _ConditionSheet extends StatefulWidget {
  final ChronicCondition? initial;
  final ValueChanged<ChronicCondition> onSave;
  const _ConditionSheet({this.initial, required this.onSave});

  @override
  State<_ConditionSheet> createState() => _ConditionSheetState();
}

class _ConditionSheetState extends State<_ConditionSheet> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _yearCtrl;
  late final TextEditingController _notesCtrl;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.initial?.name);
    _yearCtrl = TextEditingController(text: widget.initial?.diagnosedYear);
    _notesCtrl = TextEditingController(text: widget.initial?.notes);
  }

  @override
  void dispose() {
    _nameCtrl.dispose(); _yearCtrl.dispose(); _notesCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _SheetScaffold(
      title: widget.initial == null ? '添加慢性病' : '慢性病详情 / 编辑',
      onSave: _save,
      child: Column(children: [
        _FieldInput(controller: _nameCtrl, label: '病名 *', hint: '例如：高血压'),
        const SizedBox(height: 12),
        _FieldInput(controller: _yearCtrl, label: '确诊年份', hint: '例如：2018', keyboardType: TextInputType.number),
        const SizedBox(height: 12),
        _FieldInput(controller: _notesCtrl, label: '备注', hint: '可选'),
        if (widget.initial != null)
          _RelatedRecordsSection(keyword: widget.initial!.name),
      ]),
    );
  }

  void _save() {
    if (_nameCtrl.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('请填写病名')));
      return;
    }
    widget.onSave(ChronicCondition(
      name: _nameCtrl.text.trim(),
      diagnosedYear: _yearCtrl.text.trim().isEmpty ? null : _yearCtrl.text.trim(),
      notes: _notesCtrl.text.trim().isEmpty ? null : _notesCtrl.text.trim(),
    ));
    Navigator.pop(context);
  }
}

class _MedicationSheet extends StatefulWidget {
  final Medication? initial;
  final ValueChanged<Medication> onSave;
  const _MedicationSheet({this.initial, required this.onSave});

  @override
  State<_MedicationSheet> createState() => _MedicationSheetState();
}

class _MedicationSheetState extends State<_MedicationSheet> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _dosageCtrl;
  late final TextEditingController _freqCtrl;
  late final TextEditingController _purposeCtrl;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.initial?.name);
    _dosageCtrl = TextEditingController(text: widget.initial?.dosage);
    _freqCtrl = TextEditingController(text: widget.initial?.frequency);
    _purposeCtrl = TextEditingController(text: widget.initial?.purpose);
  }

  @override
  void dispose() {
    _nameCtrl.dispose(); _dosageCtrl.dispose();
    _freqCtrl.dispose(); _purposeCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _SheetScaffold(
      title: widget.initial == null ? '添加药物' : '用药详情 / 编辑',
      onSave: _save,
      child: Column(children: [
        _FieldInput(controller: _nameCtrl, label: '药品名 *', hint: '例如：二甲双胍'),
        const SizedBox(height: 12),
        _FieldInput(controller: _dosageCtrl, label: '剂量', hint: '例如：500mg'),
        const SizedBox(height: 12),
        _FieldInput(controller: _freqCtrl, label: '频次', hint: '例如：每日两次'),
        const SizedBox(height: 12),
        _FieldInput(controller: _purposeCtrl, label: '用途', hint: '例如：控制血糖'),
        if (widget.initial != null)
          _RelatedRecordsSection(keyword: widget.initial!.name),
      ]),
    );
  }

  void _save() {
    if (_nameCtrl.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('请填写药品名')));
      return;
    }
    final med = widget.initial == null
        ? Medication.create(
            name: _nameCtrl.text.trim(),
            dosage: _dosageCtrl.text.trim().isEmpty ? null : _dosageCtrl.text.trim(),
            frequency: _freqCtrl.text.trim().isEmpty ? null : _freqCtrl.text.trim(),
            purpose: _purposeCtrl.text.trim().isEmpty ? null : _purposeCtrl.text.trim(),
          )
        : Medication(
            id: widget.initial!.id,
            name: _nameCtrl.text.trim(),
            dosage: _dosageCtrl.text.trim().isEmpty ? null : _dosageCtrl.text.trim(),
            frequency: _freqCtrl.text.trim().isEmpty ? null : _freqCtrl.text.trim(),
            purpose: _purposeCtrl.text.trim().isEmpty ? null : _purposeCtrl.text.trim(),
            isActive: widget.initial!.isActive,
            startDate: widget.initial!.startDate,
          );
    widget.onSave(med);
    Navigator.pop(context);
  }
}

class _ImplantSheet extends StatefulWidget {
  final MedicalImplant? initial;
  final ValueChanged<MedicalImplant> onSave;
  const _ImplantSheet({this.initial, required this.onSave});

  @override
  State<_ImplantSheet> createState() => _ImplantSheetState();
}

class _ImplantSheetState extends State<_ImplantSheet> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _brandCtrl;
  late final TextEditingController _notesCtrl;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.initial?.name);
    _brandCtrl = TextEditingController(text: widget.initial?.brand);
    _notesCtrl = TextEditingController(text: widget.initial?.notes);
  }

  @override
  void dispose() {
    _nameCtrl.dispose(); _brandCtrl.dispose(); _notesCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _SheetScaffold(
      title: widget.initial == null ? '添加植入设备' : '植入设备详情 / 编辑',
      onSave: _save,
      child: Column(children: [
        _FieldInput(controller: _nameCtrl, label: '设备名 *', hint: '例如：心脏起搏器'),
        const SizedBox(height: 12),
        _FieldInput(controller: _brandCtrl, label: '品牌', hint: '可选'),
        const SizedBox(height: 12),
        _FieldInput(controller: _notesCtrl, label: '备注', hint: '例如：非MRI兼容'),
      ]),
    );
  }

  void _save() {
    if (_nameCtrl.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('请填写设备名')));
      return;
    }
    widget.onSave(MedicalImplant(
      id: widget.initial?.id ?? 'implant-${DateTime.now().millisecondsSinceEpoch}',
      name: _nameCtrl.text.trim(),
      brand: _brandCtrl.text.trim().isEmpty ? null : _brandCtrl.text.trim(),
      implantDate: widget.initial?.implantDate,
      notes: _notesCtrl.text.trim().isEmpty ? null : _notesCtrl.text.trim(),
    ));
    Navigator.pop(context);
  }
}

class _ContactSheet extends StatefulWidget {
  final EmergencyContact? initial;
  final ValueChanged<EmergencyContact> onSave;
  const _ContactSheet({this.initial, required this.onSave});

  @override
  State<_ContactSheet> createState() => _ContactSheetState();
}

class _ContactSheetState extends State<_ContactSheet> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _phoneCtrl;
  late final TextEditingController _relCtrl;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.initial?.name);
    _phoneCtrl = TextEditingController(text: widget.initial?.phone);
    _relCtrl = TextEditingController(text: widget.initial?.relationship);
  }

  @override
  void dispose() {
    _nameCtrl.dispose(); _phoneCtrl.dispose(); _relCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _SheetScaffold(
      title: widget.initial == null ? '添加紧急联系人' : '紧急联系人详情 / 编辑',
      onSave: _save,
      child: Column(children: [
        _FieldInput(controller: _nameCtrl, label: '姓名 *', hint: '例如：王小明'),
        const SizedBox(height: 12),
        _FieldInput(controller: _phoneCtrl, label: '手机号 *', hint: '138XXXXXXXX', keyboardType: TextInputType.phone),
        const SizedBox(height: 12),
        _FieldInput(controller: _relCtrl, label: '关系', hint: '例如：女儿'),
      ]),
    );
  }

  void _save() {
    if (_nameCtrl.text.trim().isEmpty || _phoneCtrl.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('请填写姓名和手机号')));
      return;
    }
    widget.onSave(EmergencyContact(
      name: _nameCtrl.text.trim(),
      phone: _phoneCtrl.text.trim(),
      relationship: _relCtrl.text.trim().isEmpty ? null : _relCtrl.text.trim(),
    ));
    Navigator.pop(context);
  }
}

// ─────────────────── 通用底部弹窗脚手架 ───────────────────

class _SheetScaffold extends StatelessWidget {
  final String title;
  final VoidCallback onSave;
  final Widget child;

  const _SheetScaffold({required this.title, required this.onSave, required this.child});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        left: 24, right: 24, top: 24,
        bottom: MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 20),
          child,
          const SizedBox(height: 24),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('取消', style: TextStyle(fontSize: 18)),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: ElevatedButton(
                  onPressed: onSave,
                  child: const Text('保存', style: TextStyle(fontSize: 18)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _FieldInput extends StatelessWidget {
  final TextEditingController controller;
  final String label;
  final String hint;
  final TextInputType keyboardType;

  const _FieldInput({
    required this.controller,
    required this.label,
    required this.hint,
    this.keyboardType = TextInputType.text,
  });

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      keyboardType: keyboardType,
      style: const TextStyle(fontSize: 18),
      decoration: InputDecoration(labelText: label, hintText: hint, border: const OutlineInputBorder()),
    );
  }
}

// ─────────────────── 关联病历记录 ───────────────────

class _RelatedRecordsSection extends ConsumerWidget {
  final String keyword;
  const _RelatedRecordsSection({required this.keyword});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final key = keyword.trim();
    if (key.isEmpty) return const SizedBox.shrink();
    final records = (ref.watch(timelineProvider).valueOrNull ?? [])
        .where((r) => r.content.contains(key))
        .take(5)
        .toList();

    if (records.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 16),
        const Divider(),
        const SizedBox(height: 6),
        Text(
          '关联病历记录（${records.length}）',
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: Color(0xFF1A7A6E)),
        ),
        const SizedBox(height: 6),
        ...records.map((r) => ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              leading: const Icon(Icons.description_outlined, color: Color(0xFF1A7A6E)),
              title: Text(
                MedicalTextExtractor.buildTimelineTitle(r),
                style: const TextStyle(fontSize: 15),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                '${r.eventTime.year}-${r.eventTime.month.toString().padLeft(2, '0')}-${r.eventTime.day.toString().padLeft(2, '0')}',
                style: const TextStyle(fontSize: 13),
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => RecordDetailPage(record: r)),
                );
              },
            )),
      ],
    );
  }
}

// ─────────────────── 展示组件 ───────────────────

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
              Expanded(
                child: Text(title, style: Theme.of(context).textTheme.titleSmall),
              ),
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
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: Theme.of(context).textTheme.bodyLarge),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: Theme.of(context)
                  .textTheme
                  .bodyLarge
                  ?.copyWith(color: const Color(0xFF888888)),
            ),
          ),
        ],
      ),
    );
  }
}

class _ListItem extends StatelessWidget {
  final String text;
  final String? subtitle;
  final VoidCallback? onTap;
  final VoidCallback? onDelete;

  const _ListItem({required this.text, this.subtitle, this.onTap, this.onDelete});

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      onTap: onTap,
      title: Text(text, style: const TextStyle(fontSize: 17)),
      subtitle: subtitle != null && subtitle!.isNotEmpty
          ? Text(subtitle!, style: const TextStyle(fontSize: 14, color: Colors.grey))
          : null,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (onTap != null)
            const Icon(Icons.chevron_right, color: Colors.grey),
          if (onDelete != null)
            IconButton(
              icon: const Icon(Icons.delete_outline, color: Colors.red),
              onPressed: onDelete,
            ),
        ],
      ),
    );
  }
}

class _AddButton extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  const _AddButton({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return TextButton.icon(
      onPressed: onTap,
      icon: const Icon(Icons.add_circle_outline),
      label: Text(label, style: const TextStyle(fontSize: 17)),
    );
  }
}
