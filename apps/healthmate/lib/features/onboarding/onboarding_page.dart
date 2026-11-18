import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/database/providers.dart';
import '../../core/models/health_profile.dart';

/// 首次启动引导页
/// 用户需要先创建一个健康档案才能进入主界面
class OnboardingPage extends ConsumerStatefulWidget {
  const OnboardingPage({super.key});

  @override
  ConsumerState<OnboardingPage> createState() => _OnboardingPageState();
}

class _OnboardingPageState extends ConsumerState<OnboardingPage> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  String? _selectedBloodType;
  bool _isSaving = false;

  static const _bloodTypes = ['A+', 'A-', 'B+', 'B-', 'AB+', 'AB-', 'O+', 'O-'];

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _createProfile() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() => _isSaving = true);
    try {
      final now = DateTime.now();
      final profile = HealthProfile(
        id: DateTime.now().millisecondsSinceEpoch.toString(),
        name: _nameController.text.trim(),
        bloodType: _selectedBloodType,
        createdAt: now,
        updatedAt: now,
      );

      final dao = ref.read(profileDaoProvider);
      await dao.insertProfile(profile);

      // 设置为当前档案
      ref.read(currentProfileIdProvider.notifier).state = profile.id;

      if (mounted) {
        // 跳转到主界面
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Spacer(),
                // Logo 区
                Center(
                  child: Column(
                    children: [
                      Container(
                        width: 80, height: 80,
                        decoration: BoxDecoration(
                          color: const Color(0xFF1A7A6E),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: const Icon(Icons.health_and_safety,
                            size: 48, color: Colors.white),
                      ),
                      const SizedBox(height: 16),
                      Text('健康伴侣',
                          style: Theme.of(context).textTheme.headlineMedium),
                      const SizedBox(height: 8),
                      Text('让AI真正了解您的健康状况',
                          style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                            color: const Color(0xFF555555),
                          )),
                    ],
                  ),
                ),
                const Spacer(),

                // 表单区
                Text('先建立您的健康档案',
                    style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 20),

                // 姓名
                TextFormField(
                  controller: _nameController,
                  decoration: const InputDecoration(
                    labelText: '您的姓名（或称呼）',
                    hintText: '如：张建国、爸爸、妈妈',
                    prefixIcon: Icon(Icons.person),
                  ),
                  style: const TextStyle(fontSize: 20),
                  textInputAction: TextInputAction.next,
                  validator: (v) =>
                      (v == null || v.trim().isEmpty) ? '请输入姓名' : null,
                ),
                const SizedBox(height: 16),

                // 血型（可选）
                DropdownButtonFormField<String>(
                  value: _selectedBloodType,
                  decoration: const InputDecoration(
                    labelText: '血型（可选，急救时重要）',
                    prefixIcon: Icon(Icons.water_drop),
                  ),
                  style: const TextStyle(fontSize: 20, color: Colors.black87),
                  items: [
                    const DropdownMenuItem(value: null, child: Text('暂不填写')),
                    ..._bloodTypes.map((t) =>
                        DropdownMenuItem(value: t, child: Text(t))),
                  ],
                  onChanged: (v) => setState(() => _selectedBloodType = v),
                ),

                const SizedBox(height: 8),
                Text('其他信息（过敏、慢性病等）可以之后在"档案"中补充',
                    style: Theme.of(context).textTheme.bodySmall),

                const Spacer(),

                // 创建按钮
                ElevatedButton(
                  onPressed: _isSaving ? null : _createProfile,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF1A7A6E),
                    foregroundColor: Colors.white,
                    minimumSize: const Size(double.infinity, 68),
                  ),
                  child: _isSaving
                      ? const SizedBox(
                          width: 28, height: 28,
                          child: CircularProgressIndicator(
                              color: Colors.white, strokeWidth: 3))
                      : const Text('开始使用', style: TextStyle(fontSize: 22)),
                ),
                const SizedBox(height: 16),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
