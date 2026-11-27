import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import '../../core/database/providers.dart';
import '../settings/reminder_service.dart';

/// App 启动页：初始化数据库，判断是否首次使用
///
/// 性能设计：
/// - 显示 Logo 的同时后台完成 DB 初始化
/// - DB 初始化完成后立即跳转，用户几乎感觉不到等待
class SplashPage extends ConsumerStatefulWidget {
  const SplashPage({super.key});

  @override
  ConsumerState<SplashPage> createState() => _SplashPageState();
}

class _SplashPageState extends ConsumerState<SplashPage>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _fadeAnim;

  @override
  void initState() {
    super.initState();
    // 沉浸式状态栏
    SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
    ));

    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 600),
    );
    _fadeAnim = CurvedAnimation(parent: _controller, curve: Curves.easeIn);
    _controller.forward();

    // 初始化并路由
    _initAndRoute();
  }

  Future<void> _initAndRoute() async {
    try {
      // 并行执行：最少显示 800ms（Logo展示） + 数据库初始化
      final results = await Future.wait([
        Future.delayed(const Duration(milliseconds: 800)), // 最短展示时间
        _loadInitialProfile(),
        ReminderService.initialize(), // 通知服务初始化
      ]);

      final profileId = results[1] as String?;

      if (!mounted) return;

      if (profileId == null) {
        // 首次使用：跳转引导页
        Navigator.of(context).pushReplacementNamed('/onboarding');
      } else {
        // 已有档案：直接进主界面
        ref.read(currentProfileIdProvider.notifier).state = profileId;
        Navigator.of(context).pushReplacementNamed('/home');
      }
    } catch (e) {
      if (!mounted) return;
      // 初始化失败（极少见）：显示错误，引导用户重启
      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (_) => AlertDialog(
          title: const Text('启动失败'),
          content: Text('数据库初始化失败，请重启App。\n错误：$e'),
          actions: [
            TextButton(
              onPressed: () => SystemNavigator.pop(),
              child: const Text('退出'),
            ),
          ],
        ),
      );
    }
  }

  /// 加载上次使用的档案 ID
  /// 返回 null 表示首次使用
  Future<String?> _loadInitialProfile() async {
    final dao = ref.read(profileDaoProvider);
    final profiles = await dao.getAllProfiles();
    if (profiles.isEmpty) return null;
    final lastId = await loadLastProfileId();
    if (lastId != null && profiles.any((p) => p.id == lastId)) {
      return lastId;
    }
    return profiles.first.id;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF1A7A6E),
      body: Center(
        child: FadeTransition(
          opacity: _fadeAnim,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 100, height: 100,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(24),
                ),
                child: const Icon(Icons.health_and_safety,
                    size: 60, color: Colors.white),
              ),
              const SizedBox(height: 24),
              const Text(
                '健康助手',
                style: TextStyle(
                  fontSize: 32,
                  fontWeight: FontWeight.bold,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'HealthMate',
                style: TextStyle(
                  fontSize: 16,
                  color: Colors.white.withValues(alpha: 0.8),
                  letterSpacing: 2,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
