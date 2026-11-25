import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image_picker/image_picker.dart';
import '../../core/database/providers.dart';
import '../../core/models/health_profile.dart';
import '../../core/services/medical_text_extractor.dart';
import '../../shared/widgets/profile_switcher_button.dart';

/// 健康档案页（连接真实数据）
class ProfilePage extends ConsumerWidget {
  const ProfilePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profileAsync = ref.watch(currentProfileProvider);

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
                    onPressed: () => _editBasicInfo(context, ref, profile),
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
            return const Center(child: Text('尚未创建档案'));
          }
          return _ProfileBody(profile: profile);
        },
      ),
    );
  }

  void _editBasicInfo(BuildContext context, WidgetRef ref, HealthProfile profile) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _BasicInfoSheet(profile: profile, ref: ref),
    );
  }
}

// ─────────────────── 档案主体 ───────────────────

class _ProfileBody extends ConsumerWidget {
  final HealthProfile profile;
  const _ProfileBody({required this.profile});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _SectionCard(
          title: '基本信息',
          icon: Icons.person,
          children: [
            _InfoRow(label: '姓名', value: profile.name),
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
          title: '⚠️ 过敏史',
          icon: Icons.warning_amber,
          children: [
            ...profile.allergies.map((a) => _ListItem(
                  text: a,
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
                  onDelete: () => _deleteMedication(context, ref, profile, m),
                )),
            _AddButton(
              label: '添加药物',
              onTap: () => _addMedication(context, ref, profile),
            ),
          ],
        ),
        _SectionCard(
          title: '🔩 植入设备',
          icon: Icons.settings_input_component,
          children: [
            ...profile.implants.map((i) => _ListItem(
                  text: i.name,
                  subtitle: i.notes,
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
  }) {
    final controller = TextEditingController();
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
            child: const Text('添加'),
          ),
        ],
      ),
    );
  }
}

// ─────────────────── 基本信息编辑弹窗 ───────────────────

class _BasicInfoSheet extends StatefulWidget {
  final HealthProfile profile;
  final WidgetRef ref;
  const _BasicInfoSheet({required this.profile, required this.ref});

  @override
  State<_BasicInfoSheet> createState() => _BasicInfoSheetState();
}

class _BasicInfoSheetState extends State<_BasicInfoSheet> {
  late final TextEditingController _nameCtrl;
  DateTime? _birthDate;
  String? _bloodType;
  bool _isScanning = false;
  static const _bloodTypes = ['A+', 'A-', 'B+', 'B-', 'AB+', 'AB-', 'O+', 'O-'];

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.profile.name);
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
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('编辑基本信息', style: Theme.of(context).textTheme.titleLarge),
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
          const SizedBox(height: 16),
          OutlinedButton.icon(
            onPressed: _pickBirthDate,
            icon: const Icon(Icons.calendar_today),
            label: Text(_birthDate != null
                ? '出生日期：${_birthDate!.year}年${_birthDate!.month}月${_birthDate!.day}日'
                : '选择出生日期'),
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
    );
  }

  Future<void> _scanIdCard() async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.camera_alt, color: Color(0xFF1A7A6E)),
              title: const Text('拍照识别身份证/医保卡', style: TextStyle(fontSize: 18)),
              subtitle: const Text('仅本地识别姓名和生日，不保存证件照片与号码'),
              onTap: () => Navigator.pop(ctx, ImageSource.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library, color: Color(0xFF1A7A6E)),
              title: const Text('从相册选择证件照片', style: TextStyle(fontSize: 18)),
              onTap: () => Navigator.pop(ctx, ImageSource.gallery),
            ),
          ],
        ),
      ),
    );
    if (source == null) return;

    final picker = ImagePicker();
    final xFile = await picker.pickImage(source: source);
    if (xFile == null) return;

    setState(() => _isScanning = true);
    try {
      final recognizer = TextRecognizer(script: TextRecognitionScript.chinese);
      final result = await recognizer.processImage(InputImage.fromFile(File(xFile.path)));
      await recognizer.close();

      final parsed = MedicalTextExtractor.parseIdCardOcr(result.text);
      if (!mounted) return;

      if (!parsed.hasAny) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('未识别到姓名或出生日期，请保持光线充足重试')),
        );
        return;
      }

      setState(() {
        if (parsed.name != null) _nameCtrl.text = parsed.name!;
        if (parsed.birthDate != null) _birthDate = parsed.birthDate;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('✅ 已识别证件信息，请核对后点击保存')),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('证件识别失败：$e'), backgroundColor: Colors.orange),
        );
      }
    } finally {
      if (mounted) setState(() => _isScanning = false);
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

  void _save() {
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
    widget.ref.read(profileDaoProvider).updateProfile(updated).then((_) {
      widget.ref.invalidate(currentProfileProvider);
      if (mounted) Navigator.pop(context);
    });
  }
}

// ─────────────────── 表单弹窗 ───────────────────

class _ConditionSheet extends StatefulWidget {
  final ValueChanged<ChronicCondition> onSave;
  const _ConditionSheet({required this.onSave});

  @override
  State<_ConditionSheet> createState() => _ConditionSheetState();
}

class _ConditionSheetState extends State<_ConditionSheet> {
  final _nameCtrl = TextEditingController();
  final _yearCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();

  @override
  void dispose() {
    _nameCtrl.dispose(); _yearCtrl.dispose(); _notesCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _SheetScaffold(
      title: '添加慢性病',
      onSave: _save,
      child: Column(children: [
        _FieldInput(controller: _nameCtrl, label: '病名 *', hint: '例如：高血压'),
        const SizedBox(height: 12),
        _FieldInput(controller: _yearCtrl, label: '确诊年份', hint: '例如：2018', keyboardType: TextInputType.number),
        const SizedBox(height: 12),
        _FieldInput(controller: _notesCtrl, label: '备注', hint: '可选'),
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
  final ValueChanged<Medication> onSave;
  const _MedicationSheet({required this.onSave});

  @override
  State<_MedicationSheet> createState() => _MedicationSheetState();
}

class _MedicationSheetState extends State<_MedicationSheet> {
  final _nameCtrl = TextEditingController();
  final _dosageCtrl = TextEditingController();
  final _freqCtrl = TextEditingController();
  final _purposeCtrl = TextEditingController();

  @override
  void dispose() {
    _nameCtrl.dispose(); _dosageCtrl.dispose();
    _freqCtrl.dispose(); _purposeCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _SheetScaffold(
      title: '添加药物',
      onSave: _save,
      child: Column(children: [
        _FieldInput(controller: _nameCtrl, label: '药品名 *', hint: '例如：二甲双胍'),
        const SizedBox(height: 12),
        _FieldInput(controller: _dosageCtrl, label: '剂量', hint: '例如：500mg'),
        const SizedBox(height: 12),
        _FieldInput(controller: _freqCtrl, label: '频次', hint: '例如：每日两次'),
        const SizedBox(height: 12),
        _FieldInput(controller: _purposeCtrl, label: '用途', hint: '例如：控制血糖'),
      ]),
    );
  }

  void _save() {
    if (_nameCtrl.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('请填写药品名')));
      return;
    }
    widget.onSave(Medication.create(
      name: _nameCtrl.text.trim(),
      dosage: _dosageCtrl.text.trim().isEmpty ? null : _dosageCtrl.text.trim(),
      frequency: _freqCtrl.text.trim().isEmpty ? null : _freqCtrl.text.trim(),
      purpose: _purposeCtrl.text.trim().isEmpty ? null : _purposeCtrl.text.trim(),
    ));
    Navigator.pop(context);
  }
}

class _ImplantSheet extends StatefulWidget {
  final ValueChanged<MedicalImplant> onSave;
  const _ImplantSheet({required this.onSave});

  @override
  State<_ImplantSheet> createState() => _ImplantSheetState();
}

class _ImplantSheetState extends State<_ImplantSheet> {
  final _nameCtrl = TextEditingController();
  final _brandCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();

  @override
  void dispose() {
    _nameCtrl.dispose(); _brandCtrl.dispose(); _notesCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _SheetScaffold(
      title: '添加植入设备',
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
      id: 'implant-${DateTime.now().millisecondsSinceEpoch}',
      name: _nameCtrl.text.trim(),
      brand: _brandCtrl.text.trim().isEmpty ? null : _brandCtrl.text.trim(),
      notes: _notesCtrl.text.trim().isEmpty ? null : _notesCtrl.text.trim(),
    ));
    Navigator.pop(context);
  }
}

class _ContactSheet extends StatefulWidget {
  final ValueChanged<EmergencyContact> onSave;
  const _ContactSheet({required this.onSave});

  @override
  State<_ContactSheet> createState() => _ContactSheetState();
}

class _ContactSheetState extends State<_ContactSheet> {
  final _nameCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _relCtrl = TextEditingController();

  @override
  void dispose() {
    _nameCtrl.dispose(); _phoneCtrl.dispose(); _relCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _SheetScaffold(
      title: '添加紧急联系人',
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
          Text(value, style: Theme.of(context).textTheme.bodyLarge?.copyWith(color: const Color(0xFF888888))),
        ],
      ),
    );
  }
}

class _ListItem extends StatelessWidget {
  final String text;
  final String? subtitle;
  final VoidCallback? onDelete;

  const _ListItem({required this.text, this.subtitle, this.onDelete});

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(text, style: const TextStyle(fontSize: 17)),
      subtitle: subtitle != null && subtitle!.isNotEmpty
          ? Text(subtitle!, style: const TextStyle(fontSize: 14, color: Colors.grey))
          : null,
      trailing: onDelete != null
          ? IconButton(
              icon: const Icon(Icons.delete_outline, color: Colors.red),
              onPressed: onDelete,
            )
          : null,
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
