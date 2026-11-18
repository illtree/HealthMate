import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 时间轴主页面 - HealthMate 的核心页面
/// 显示所有健康记录，按 eventTime 倒序排列
class TimelinePage extends ConsumerWidget {
  const TimelinePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('健康记录'),
        actions: [
          // 当前档案切换
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: TextButton.icon(
              icon: const Icon(Icons.person),
              label: const Text('我的档案'),
              onPressed: () {
                // TODO: 显示档案切换底部弹窗
              },
            ),
          ),
        ],
      ),
      body: const _TimelineBody(),
      // FAB：快速录入（主要功能）
      floatingActionButton: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // 语音录入（主按钮）
          FloatingActionButton.extended(
            heroTag: 'voice',
            onPressed: () {
              // TODO: 跳转语音录入页
            },
            icon: const Icon(Icons.mic, size: 28),
            label: const Text('语音记录', style: TextStyle(fontSize: 18)),
            backgroundColor: const Color(0xFF1A7A6E),
            foregroundColor: Colors.white,
          ),
          const SizedBox(height: 12),
          // 拍照录入（次要按钮）
          FloatingActionButton(
            heroTag: 'photo',
            onPressed: () {
              // TODO: 跳转拍照页
            },
            child: const Icon(Icons.camera_alt, size: 28),
          ),
        ],
      ),
    );
  }
}

class _TimelineBody extends StatelessWidget {
  const _TimelineBody();

  @override
  Widget build(BuildContext context) {
    // TODO: 从数据库加载记录，目前显示空状态
    return const _EmptyState();
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.health_and_safety_outlined,
            size: 80,
            color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.4),
          ),
          const SizedBox(height: 24),
          Text(
            '还没有健康记录',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 12),
          Text(
            '点击下方按钮\n用语音或拍照记录健康信息',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyLarge?.copyWith(
              color: const Color(0xFF555555),
            ),
          ),
        ],
      ),
    );
  }
}
