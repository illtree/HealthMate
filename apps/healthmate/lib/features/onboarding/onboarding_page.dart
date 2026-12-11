import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/database/providers.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/models/health_profile.dart';

/// 首次启动引导页（极简建档，或跳过直接进入）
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
  bool _isSaving = false;

  static const _bloodTypes = ['A+', 'A-', 'B+', 'B-', 'AB+', 'AB-', 'O+', 'O-'];

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _pickBirthDate(AppStrings s) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _birthDate ?? DateTime(1975),
      firstDate: DateTime(1900),
      lastDate: DateTime.now(),
      helpText: s.isEnglish ? 'Select Birth Date' : '选择出生日期',
    );
    if (picked != null && mounted) {
      setState(() => _birthDate = picked);
    }
  }

  Future<void> _createProfile(AppStrings s) async {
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
            content: Text('${s.saveFailed}: $e'),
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
    final s = ref.watch(appStringsProvider);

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
                        child: const Icon(
                          Icons.health_and_safety,
                          size: 48,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        s.appTitle,
                        style: Theme.of(context).textTheme.headlineMedium,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        s.isEnglish
                            ? 'Local encrypted health archive & AI organizer'
                            : '本地加密保存您的健康档案与病历',
                        style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSurfaceVariant,
                            ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 32),
                Text(
                  s.isEnglish
                      ? 'Create Health Profile (Optional)'
                      : '建立健康档案（可选）',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 14),
                TextFormField(
                  controller: _nameController,
                  decoration: InputDecoration(
                    labelText: s.isEnglish ? 'Name or Alias' : '姓名（或称呼）',
                    hintText: s.isEnglish ? 'e.g. Me, Dad, Alice' : '例如：本人、爸爸',
                    prefixIcon: const Icon(Icons.person),
                  ),
                  style: const TextStyle(fontSize: 20),
                  textInputAction: TextInputAction.next,
                  validator: (v) => (v == null || v.trim().isEmpty)
                      ? (s.isEnglish ? 'Please enter a name' : '请输入姓名')
                      : null,
                ),
                const SizedBox(height: 14),
                InputDecorator(
                  decoration: InputDecoration(
                    labelText: s.isEnglish ? 'Gender (Optional)' : '性别（可选）',
                    prefixIcon: const Icon(Icons.wc_outlined),
                  ),
                  child: Wrap(
                    spacing: 10,
                    runSpacing: 6,
                    children: [
                      ('男', s.isEnglish ? 'Male' : '男'),
                      ('女', s.isEnglish ? 'Female' : '女'),
                    ]
                        .map(
                          (opt) => ChoiceChip(
                            label: Text(
                              opt.$2,
                              style: const TextStyle(fontSize: 16),
                            ),
                            selected: _selectedGender == opt.$1,
                            onSelected: (selected) => setState(
                              () => _selectedGender = selected ? opt.$1 : null,
                            ),
                          ),
                        )
                        .toList(),
                  ),
                ),
                const SizedBox(height: 14),
                InkWell(
                  onTap: () => _pickBirthDate(s),
                  borderRadius: BorderRadius.circular(12),
                  child: InputDecorator(
                    decoration: InputDecoration(
                      labelText:
                          s.isEnglish ? 'Birth Date (Optional)' : '出生日期（可选）',
                      prefixIcon: const Icon(Icons.cake_outlined),
                    ),
                    child: Text(
                      _birthDate != null
                          ? '${_birthDate!.year}-${_birthDate!.month.toString().padLeft(2, '0')}-${_birthDate!.day.toString().padLeft(2, '0')}'
                          : (s.isEnglish ? 'Tap to select' : '点击选择'),
                      style: TextStyle(
                        fontSize: 18,
                        color: _birthDate != null ? Colors.black87 : Colors.grey,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                DropdownButtonFormField<String>(
                  initialValue: _selectedBloodType,
                  decoration: InputDecoration(
                    labelText: s.isEnglish
                        ? 'Blood Type (Optional)'
                        : '血型（可选，急救时重要）',
                    prefixIcon: const Icon(Icons.water_drop),
                  ),
                  style: const TextStyle(fontSize: 20, color: Colors.black87),
                  items: [
                    DropdownMenuItem(
                      value: null,
                      child: Text(s.isEnglish ? 'Skip for now' : '暂不填写'),
                    ),
                    ..._bloodTypes
                        .map((t) => DropdownMenuItem(value: t, child: Text(t))),
                  ],
                  onChanged: (v) => setState(() => _selectedBloodType = v),
                ),
                const SizedBox(height: 10),
                Text(
                  s.isEnglish
                      ? 'Allergies, conditions, and medications can be added later in Profile.'
                      : '其他信息（过敏、慢性病等）可之后在“档案”中补充',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 28),
                ElevatedButton(
                  onPressed: _isSaving ? null : () => _createProfile(s),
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
                            color: Colors.white,
                            strokeWidth: 3,
                          ),
                        )
                      : Text(
                          s.isEnglish ? 'Create Profile & Enter' : '建立档案并进入',
                          style: const TextStyle(fontSize: 21),
                        ),
                ),
                const SizedBox(height: 12),
                TextButton(
                  onPressed: _isSaving ? null : _skipAndEnter,
                  style: TextButton.styleFrom(
                    minimumSize: const Size(double.infinity, 48),
                  ),
                  child: Text(
                    s.isEnglish ? 'Skip for now' : '暂不建档，直接进入软件',
                    style: const TextStyle(
                      fontSize: 17,
                      color: Color(0xFF1A7A6E),
                    ),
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
