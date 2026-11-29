import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/database/providers.dart';
import '../../core/models/health_profile.dart';
import '../../shared/widgets/id_card_scan_helper.dart';

/// 首次启动引导页（支持拍证件填写，也允许暂不建档直接进入）
class OnboardingPage extends ConsumerStatefulWidget {
  const OnboardingPage({super.key});

  @override
  ConsumerState<OnboardingPage> createState() => _OnboardingPageState();
}

class _OnboardingPageState extends ConsumerState<OnboardingPage> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  String? _selectedGender;
  DateTime? _birthDate;
  String? _selectedBloodType;
  bool _isScanning = false;
  bool _isSaving = false;

  static const _bloodTypes = ['A+', 'A-', 'B+', 'B-', 'AB+', 'AB-', 'O+', 'O-'];

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _scanIdCard() async {
    if (_isScanning || _isSaving) return;
    setState(() => _isScanning = true);
    final parsed = await scanIdCardWithUi(context);
    if (!mounted) return;
    setState(() {
      _isScanning = false;
      if (parsed != null) {
        if (parsed.name != null) _nameController.text = parsed.name!;
        if (parsed.gender != null) _selectedGender = parsed.gender;
        if (parsed.birthDate != null) _birthDate = parsed.birthDate;
      }
    });
    if (parsed != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('✅ 已识别证件信息，请核对后继续')),
      );
    }
  }

  Future<void> _pickBirthDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _birthDate ?? DateTime(1975),
      firstDate: DateTime(1900),
      lastDate: DateTime.now(),
      helpText: '选择出生日期',
    );
    if (picked != null && mounted) {
      setState(() => _birthDate = picked);
    }
  }

  Future<void> _createProfile() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() => _isSaving = true);
    try {
      final profile = HealthProfile.create(
        name: _nameController.text.trim(),
        birthDate: _birthDate,
      );
      final fullProfile = HealthProfile(
        id: profile.id,
        name: profile.name,
        birthDate: _birthDate,
        bloodType: _selectedBloodType,
        createdAt: profile.createdAt,
        updatedAt: profile.updatedAt,
      );

      final dao = ref.read(profileDaoProvider);
      await dao.insertProfile(fullProfile);
      if (_selectedGender != null) {
        await dao.updateProfileGender(fullProfile.id, _selectedGender);
      }
      await switchActiveProfile(ref, fullProfile.id);

      if (mounted) {
        Navigator.of(context).pushReplacementNamed('/home');
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('创建档案失败，请重试：$e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  void _skipAndEnter() {
    Navigator.of(context).pushReplacementNamed('/home');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(height: 24),
                Center(
                  child: Column(
                    children: [
                      Container(
                        width: 80,
                        height: 80,
                        decoration: BoxDecoration(
                          color: const Color(0xFF1A7A6E),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: const Icon(Icons.health_and_safety,
                            size: 48, color: Colors.white),
                      ),
                      const SizedBox(height: 16),
                      Text('健康助手',
                          style: Theme.of(context).textTheme.headlineMedium),
                      const SizedBox(height: 8),
                      Text(
                        '本地加密保存您的健康档案与病历',
                        style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                              color: const Color(0xFF555555),
                            ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 32),
                Text('建立健康档案（可选）',
                    style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 14),
                OutlinedButton.icon(
                  onPressed: (_isScanning || _isSaving) ? null : _scanIdCard,
                  icon: _isScanning
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.camera_alt_outlined),
                  label: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      _isScanning ? '识别中…' : '拍证件自动填写姓名/性别/生日',
                      maxLines: 1,
                      style: const TextStyle(fontSize: 17),
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(double.infinity, 52),
                  ),
                ),
                const SizedBox(height: 14),
                TextFormField(
                  controller: _nameController,
                  decoration: const InputDecoration(
                    labelText: '姓名（或称呼）',
                    hintText: '例如：本人、张建国',
                    prefixIcon: Icon(Icons.person),
                  ),
                  style: const TextStyle(fontSize: 20),
                  textInputAction: TextInputAction.next,
                  validator: (v) =>
                      (v == null || v.trim().isEmpty) ? '请输入姓名' : null,
                ),
                const SizedBox(height: 14),
                InputDecorator(
                  decoration: const InputDecoration(
                    labelText: '性别（可选）',
                    prefixIcon: Icon(Icons.wc_outlined),
                  ),
                  child: Wrap(
                    spacing: 10,
                    runSpacing: 6,
                    children: ['男', '女']
                        .map(
                          (g) => ChoiceChip(
                            label: Text(g, style: const TextStyle(fontSize: 16)),
                            selected: _selectedGender == g,
                            onSelected: (selected) => setState(
                              () => _selectedGender = selected ? g : null,
                            ),
                          ),
                        )
                        .toList(),
                  ),
                ),
                const SizedBox(height: 14),
                InkWell(
                  onTap: _pickBirthDate,
                  borderRadius: BorderRadius.circular(12),
                  child: InputDecorator(
                    decoration: const InputDecoration(
                      labelText: '出生日期（可选）',
                      prefixIcon: Icon(Icons.cake_outlined),
                    ),
                    child: Text(
                      _birthDate != null
                          ? '${_birthDate!.year}年${_birthDate!.month}月${_birthDate!.day}日'
                          : '点击选择（或通过拍证件识别）',
                      style: TextStyle(
                        fontSize: 18,
                        color: _birthDate != null ? Colors.black87 : Colors.grey,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                DropdownButtonFormField<String>(
                  value: _selectedBloodType,
                  decoration: const InputDecoration(
                    labelText: '血型（可选，急救时重要）',
                    prefixIcon: Icon(Icons.water_drop),
                  ),
                  style: const TextStyle(fontSize: 20, color: Colors.black87),
                  items: [
                    const DropdownMenuItem(value: null, child: Text('暂不填写')),
                    ..._bloodTypes
                        .map((t) => DropdownMenuItem(value: t, child: Text(t))),
                  ],
                  onChanged: (v) => setState(() => _selectedBloodType = v),
                ),
                const SizedBox(height: 10),
                Text('其他信息（过敏、慢性病等）可之后在“档案”中补充',
                    style: Theme.of(context).textTheme.bodySmall),
                const SizedBox(height: 28),
                ElevatedButton(
                  onPressed: _isSaving ? null : _createProfile,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF1A7A6E),
                    foregroundColor: Colors.white,
                    minimumSize: const Size(double.infinity, 64),
                  ),
                  child: _isSaving
                      ? const SizedBox(
                          width: 28,
                          height: 28,
                          child: CircularProgressIndicator(
                              color: Colors.white, strokeWidth: 3))
                      : const Text('建立档案并进入', style: TextStyle(fontSize: 21)),
                ),
                const SizedBox(height: 12),
                TextButton(
                  onPressed: _isSaving ? null : _skipAndEnter,
                  style: TextButton.styleFrom(
                    minimumSize: const Size(double.infinity, 48),
                  ),
                  child: const Text(
                    '暂不建档，直接进入软件',
                    style: TextStyle(fontSize: 17, color: Color(0xFF1A7A6E)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
