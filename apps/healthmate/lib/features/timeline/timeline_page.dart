import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/database/providers.dart';
import '../../core/models/health_record.dart';
import '../voice/voice_page.dart';
import '../capture/capture_page.dart';

/// 时间轴主页面（连接真实数据）
class TimelinePage extends ConsumerStatefulWidget {
  const TimelinePage({super.key});

  @override
  ConsumerState<TimelinePage> createState() => _TimelinePageState();
}

class _TimelinePageState extends ConsumerState<TimelinePage> {
  final _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  /// 滚动到底部时自动加载更多（无限滚动）
  void _onScroll() {
    if (_scrollController.position.pixels >=
        _scrollController.position.maxScrollExtent - 200) {
      ref.read(timelineProvider.notifier).loadMore();
    }
  }

  Future<void> _onRefresh() async {
    await ref.read(timelineProvider.notifier).refresh();
  }

  @override
  Widget build(BuildContext context) {
    final timelineAsync = ref.watch(timelineProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('健康记录'),
        actions: [
          // 当前档案切换按钮
          _ProfileSwitchButton(),
        ],
      ),
      body: timelineAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => _ErrorState(error: e.toString(), onRetry: _onRefresh),
        data: (records) => records.isEmpty
            ? _EmptyState(onVoice: _openVoice, onCamera: _openCamera)
            : RefreshIndicator(
                onRefresh: _onRefresh,
                child: ListView.builder(
                  controller: _scrollController,
                  itemCount: records.length + 1,
                  itemBuilder: (ctx, i) {
                    if (i == records.length) {
                      return _LoadMoreIndicator(
                        hasMore: ref.read(timelineProvider.notifier).hasMore,
                      );
                    }
                    return _RecordCard(
                      record: records[i],
                      onDelete: () => _deleteRecord(records[i]),
                      onSpeak: () => _speakRecord(records[i]),
                    );
                  },
                ),
              ),
      ),
      floatingActionButton: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          FloatingActionButton.extended(
            heroTag: 'voice',
            onPressed: _openVoice,
            icon: const Icon(Icons.mic, size: 28),
            label: const Text('语音记录', style: TextStyle(fontSize: 18)),
            backgroundColor: const Color(0xFF1A7A6E),
            foregroundColor: Colors.white,
          ),
          const SizedBox(height: 12),
          FloatingActionButton(
            heroTag: 'photo',
            onPressed: _openCamera,
            tooltip: '拍照记录',
            child: const Icon(Icons.camera_alt, size: 28),
          ),
        ],
      ),
    );
  }

  void _openVoice() {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const VoicePage()),
    );
  }

  void _openCamera() {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const CapturePage()),
    );
  }

  Future<void> _deleteRecord(HealthRecord record) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('移入回收站？'),
        content: const Text('可在设置中恢复，30天后自动清除。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false),
              child: const Text('取消')),
          TextButton(onPressed: () => Navigator.pop(context, true),
              child: const Text('确认删除', style: TextStyle(color: Colors.red))),
        ],
      ),
    );
    if (confirm != true) return;
    await ref.read(recordDaoProvider).softDelete(record.id);
    ref.read(timelineProvider.notifier).removeRecord(record.id);
  }

  Future<void> _speakRecord(HealthRecord record) async {
    final voice = ref.read(voiceServiceProvider);
    final text = '${record.typeLabel}，${record.eventTime.month}月'
        '${record.eventTime.day}日。${record.content}';
    await voice.speak(text);
  }
}

// ─────────── 子组件 ───────────

class _ProfileSwitchButton extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profileAsync = ref.watch(currentProfileProvider);
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: TextButton.icon(
        icon: const Icon(Icons.person, size: 20),
        label: Text(
          profileAsync.valueOrNull?.name ?? '档案',
          style: const TextStyle(fontSize: 16),
        ),
        onPressed: () {
          // TODO v0.2: 档案切换底部弹窗
        },
      ),
    );
  }
}

class _RecordCard extends StatelessWidget {
  final HealthRecord record;
  final VoidCallback onDelete;
  final VoidCallback onSpeak;

  const _RecordCard({
    required this.record,
    required this.onDelete,
    required this.onSpeak,
  });

  @override
  Widget build(BuildContext context) {
    return Dismissible(
      key: Key(record.id),
      direction: DismissDirection.endToStart,
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 20),
        color: Colors.red,
        child: const Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.delete, color: Colors.white),
            Text('删除', style: TextStyle(color: Colors.white, fontSize: 14)),
          ],
        ),
      ),
      confirmDismiss: (_) async {
        onDelete();
        return false; // 实际删除由 onDelete 处理
      },
      child: Card(
        child: ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          leading: _SourceIcon(source: record.source),
          title: Text(
            record.summary,
            style: const TextStyle(fontSize: 18, height: 1.4),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(
              children: [
                Text(
                  _formatDate(record.eventTime),
                  style: const TextStyle(fontSize: 14, color: Colors.grey),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: const Color(0xFFE0F2F1),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(record.typeLabel,
                      style: const TextStyle(fontSize: 13, color: Color(0xFF1A7A6E))),
                ),
              ],
            ),
          ),
          trailing: IconButton(
            icon: const Icon(Icons.volume_up_outlined, size: 28),
            tooltip: '朗读',
            onPressed: onSpeak,
          ),
          onTap: () {
            // TODO: 跳转记录详情页
          },
        ),
      ),
    );
  }

  static String _formatDate(DateTime dt) {
    final now = DateTime.now();
    if (dt.year == now.year && dt.month == now.month && dt.day == now.day) {
      return '今天 ${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
    }
    if (dt.year == now.year) {
      return '${dt.month}月${dt.day}日';
    }
    return '${dt.year}年${dt.month}月${dt.day}日';
  }
}

class _SourceIcon extends StatelessWidget {
  final RecordSource source;
  const _SourceIcon({required this.source});

  @override
  Widget build(BuildContext context) {
    final (icon, color) = switch (source) {
      RecordSource.photo      => (Icons.camera_alt, const Color(0xFF1976D2)),
      RecordSource.voice      => (Icons.mic,         const Color(0xFF388E3C)),
      RecordSource.aiResponse => (Icons.smart_toy,   const Color(0xFF7B1FA2)),
      RecordSource.text       => (Icons.edit,         const Color(0xFFF57C00)),
      RecordSource.device     => (Icons.watch,        const Color(0xFF0097A7)),
    };
    return Container(
      width: 48, height: 48,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Icon(icon, color: color, size: 26),
    );
  }
}

class _EmptyState extends StatelessWidget {
  final VoidCallback onVoice;
  final VoidCallback onCamera;
  const _EmptyState({required this.onVoice, required this.onCamera});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.health_and_safety_outlined, size: 80,
                color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.4)),
            const SizedBox(height: 24),
            Text('还没有健康记录',
                style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 12),
            Text('用语音说出今天的感受\n或拍下医院报告',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyLarge
                    ?.copyWith(color: const Color(0xFF555555))),
            const SizedBox(height: 40),
            ElevatedButton.icon(
              onPressed: onVoice,
              icon: const Icon(Icons.mic, size: 26),
              label: const Text('开始语音记录', style: TextStyle(fontSize: 20)),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF1A7A6E),
                foregroundColor: Colors.white,
                minimumSize: const Size(240, 60),
              ),
            ),
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: onCamera,
              icon: const Icon(Icons.camera_alt, size: 24),
              label: const Text('拍照存档', style: TextStyle(fontSize: 18)),
              style: OutlinedButton.styleFrom(minimumSize: const Size(240, 56)),
            ),
          ],
        ),
      ),
    );
  }
}

class _ErrorState extends StatelessWidget {
  final String error;
  final VoidCallback onRetry;
  const _ErrorState({required this.error, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.error_outline, size: 60, color: Colors.red),
          const SizedBox(height: 16),
          const Text('加载失败', style: TextStyle(fontSize: 20)),
          const SizedBox(height: 8),
          Text(error, style: const TextStyle(color: Colors.grey), textAlign: TextAlign.center),
          const SizedBox(height: 24),
          ElevatedButton(onPressed: onRetry, child: const Text('重试')),
        ],
      ),
    );
  }
}

class _LoadMoreIndicator extends StatelessWidget {
  final bool hasMore;
  const _LoadMoreIndicator({required this.hasMore});

  @override
  Widget build(BuildContext context) {
    if (!hasMore) {
      return const Padding(
        padding: EdgeInsets.all(24),
        child: Center(
          child: Text('已显示全部记录', style: TextStyle(color: Colors.grey, fontSize: 14)),
        ),
      );
    }
    return const Padding(
      padding: EdgeInsets.all(24),
      child: Center(child: CircularProgressIndicator()),
    );
  }
}
