import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/database/providers.dart';
import '../../core/models/health_record.dart';
import '../../core/services/medical_text_extractor.dart';
import '../../shared/widgets/profile_switcher_button.dart';
import '../settings/settings_page.dart';
import '../voice/voice_page.dart';
import '../voice/voice_service.dart';
import '../capture/capture_page.dart';
import 'record_detail_page.dart';

enum _TimelineDatePreset { all, days90, year1, custom }

/// 时间轴主页面（默认按时间由近到远排序，支持关键字与时间区间检索）
class TimelinePage extends ConsumerStatefulWidget {
  const TimelinePage({super.key});

  @override
  ConsumerState<TimelinePage> createState() => _TimelinePageState();
}

class _TimelinePageState extends ConsumerState<TimelinePage> {
  final _scrollController = ScrollController();
  final _searchController = TextEditingController();
  Timer? _searchDebounce;
  _TimelineDatePreset _datePreset = _TimelineDatePreset.all;
  DateTimeRange? _customRange;
  String? _speakingRecordId;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchController.dispose();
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

  void _onKeywordChanged(String value) {
    setState(() {});
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 280), () {
      if (!mounted) return;
      ref.read(timelineProvider.notifier).setSearchFilters(keyword: value);
    });
  }

  Future<void> _selectDatePreset(_TimelineDatePreset preset) async {
    final now = DateTime.now();
    if (preset == _TimelineDatePreset.custom) {
      final picked = await showDateRangePicker(
        context: context,
        firstDate: DateTime(2000),
        lastDate: now,
        initialDateRange: _customRange ??
            DateTimeRange(
              start: now.subtract(const Duration(days: 90)),
              end: now,
            ),
        helpText: '选择记录时间范围',
        saveText: '确定',
      );
      if (picked == null || !mounted) return;
      setState(() {
        _datePreset = _TimelineDatePreset.custom;
        _customRange = picked;
      });
      await ref.read(timelineProvider.notifier).setSearchFilters(
            updateDateRange: true,
            startDate: picked.start,
            endDate: picked.end,
          );
      return;
    }

    setState(() => _datePreset = preset);
    DateTime? start;
    DateTime? end;
    if (preset == _TimelineDatePreset.days90) {
      start = now.subtract(const Duration(days: 90));
    } else if (preset == _TimelineDatePreset.year1) {
      start = now.subtract(const Duration(days: 365));
    }
    await ref.read(timelineProvider.notifier).setSearchFilters(
          updateDateRange: true,
          startDate: start,
          endDate: end,
        );
  }

  Future<void> _resetSearch() async {
    _searchDebounce?.cancel();
    _searchController.clear();
    setState(() {
      _datePreset = _TimelineDatePreset.all;
      _customRange = null;
    });
    await ref.read(timelineProvider.notifier).clearSearchFilters();
  }

  String _formatChipDate(DateTime d) =>
      '${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final timelineAsync = ref.watch(timelineProvider);
    final notifier = ref.read(timelineProvider.notifier);
    final hasSearch = notifier.hasActiveSearch ||
        _searchController.text.trim().isNotEmpty ||
        _datePreset != _TimelineDatePreset.all;

    return Scaffold(
      appBar: AppBar(
        title: const Text('健康记录'),
        actions: const [
          ProfileSwitcherButton(),
        ],
      ),
      body: Column(
        children: [
          _buildSearchBar(),
          Expanded(
            child: timelineAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) =>
                  _ErrorState(error: e.toString(), onRetry: _onRefresh),
              data: (records) => records.isEmpty
                  ? (hasSearch
                      ? _NoSearchMatchState(onReset: _resetSearch)
                      : const _EmptyState())
                  : RefreshIndicator(
                      onRefresh: _onRefresh,
                      child: ListView.builder(
                        controller: _scrollController,
                        padding: const EdgeInsets.only(bottom: 88),
                        itemCount: records.length + 1,
                        itemBuilder: (ctx, i) {
                          if (i == records.length) {
                            return _LoadMoreIndicator(
                              hasMore: notifier.hasMore,
                            );
                          }
                          final record = records[i];
                          return _RecordCard(
                            record: record,
                            isSpeaking: _speakingRecordId == record.id,
                            onDelete: () => _deleteRecord(record),
                            onSpeak: () => _speakRecord(record),
                          );
                        },
                      ),
                    ),
            ),
          ),
        ],
      ),
      floatingActionButton: _DualInputPill(
        onNote: _openVoice,
        onCamera: _openCamera,
      ),
    );
  }

  Widget _buildSearchBar() {
    final customLabel =
        (_datePreset == _TimelineDatePreset.custom && _customRange != null)
            ? '${_formatChipDate(_customRange!.start)}~${_formatChipDate(_customRange!.end)}'
            : '按日期';
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      decoration: BoxDecoration(
        color: Theme.of(context).scaffoldBackgroundColor,
        border: Border(
          bottom: BorderSide(color: Colors.grey.shade200),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _searchController,
            onChanged: _onKeywordChanged,
            textInputAction: TextInputAction.search,
            style: const TextStyle(fontSize: 16),
            decoration: InputDecoration(
              hintText: '搜索关键字（诊断、病历、药名、类型）',
              hintStyle: TextStyle(fontSize: 15, color: Colors.grey[600]),
              prefixIcon: const Icon(Icons.search, color: Color(0xFF1A7A6E)),
              suffixIcon: _searchController.text.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.clear),
                      tooltip: '清空搜索',
                      onPressed: () {
                        _searchDebounce?.cancel();
                        _searchController.clear();
                        setState(() {});
                        ref
                            .read(timelineProvider.notifier)
                            .setSearchFilters(keyword: '');
                      },
                    )
                  : null,
              isDense: true,
              filled: true,
              fillColor: Colors.grey.shade100,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          const SizedBox(height: 8),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                ChoiceChip(
                  label: const Text('全部时间'),
                  selected: _datePreset == _TimelineDatePreset.all,
                  onSelected: (_) =>
                      _selectDatePreset(_TimelineDatePreset.all),
                ),
                const SizedBox(width: 8),
                ChoiceChip(
                  label: const Text('近3个月'),
                  selected: _datePreset == _TimelineDatePreset.days90,
                  onSelected: (_) =>
                      _selectDatePreset(_TimelineDatePreset.days90),
                ),
                const SizedBox(width: 8),
                ChoiceChip(
                  label: const Text('近1年'),
                  selected: _datePreset == _TimelineDatePreset.year1,
                  onSelected: (_) =>
                      _selectDatePreset(_TimelineDatePreset.year1),
                ),
                const SizedBox(width: 8),
                ChoiceChip(
                  label: Text(customLabel),
                  selected: _datePreset == _TimelineDatePreset.custom,
                  onSelected: (_) =>
                      _selectDatePreset(_TimelineDatePreset.custom),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<bool> _ensureActiveProfile() async {
    if (ref.read(currentProfileIdProvider) != null) return true;
    await showCreateProfileDialog(context, ref);
    return ref.read(currentProfileIdProvider) != null;
  }

  Future<void> _openVoice() async {
    if (!await _ensureActiveProfile() || !mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const QuickNotePage()),
    );
  }

  Future<void> _openCamera() async {
    if (!await _ensureActiveProfile() || !mounted) return;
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
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消')),
          TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('确认删除', style: TextStyle(color: Colors.red))),
        ],
      ),
    );
    if (confirm != true) return;
    await ref.read(recordDaoProvider).softDelete(record.id);
    ref.read(timelineProvider.notifier).removeRecord(record.id);
    invalidateRecordQueries(ref);
  }

  Future<void> _speakRecord(HealthRecord record) async {
    final voice = ref.read(voiceServiceProvider);
    if (_speakingRecordId == record.id) {
      await voice.stopSpeaking();
      if (mounted) setState(() => _speakingRecordId = null);
      return;
    }

    final text = '${record.typeLabel}，${record.eventTime.month}月'
        '${record.eventTime.day}日。${record.content}';
    final rate = ref.read(speechRateProvider);

    setState(() => _speakingRecordId = record.id);
    try {
      await voice.speak(
        text,
        speechRate: rate,
        onComplete: () {
          if (mounted && _speakingRecordId == record.id) {
            setState(() => _speakingRecordId = null);
          }
        },
      );
    } catch (e) {
      if (mounted) {
        setState(() => _speakingRecordId = null);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('朗读失败：$e'), backgroundColor: Colors.orange),
        );
      }
    }
  }
}

class _DualInputPill extends StatelessWidget {
  final VoidCallback onNote;
  final VoidCallback onCamera;

  const _DualInputPill({required this.onNote, required this.onCamera});

  @override
  Widget build(BuildContext context) {
    return Material(
      elevation: 6,
      borderRadius: BorderRadius.circular(28),
      color: const Color(0xFF1A7A6E),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Tooltip(
            message: '记一笔',
            child: InkWell(
              onTap: onNote,
              borderRadius:
                  const BorderRadius.horizontal(left: Radius.circular(28)),
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                child: Icon(
                  Icons.keyboard_alt_outlined,
                  color: Colors.white,
                  size: 26,
                ),
              ),
            ),
          ),
          Container(width: 1, height: 26, color: Colors.white30),
          Tooltip(
            message: '拍照',
            child: InkWell(
              onTap: onCamera,
              borderRadius:
                  const BorderRadius.horizontal(right: Radius.circular(28)),
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                child: Icon(
                  Icons.camera_alt,
                  color: Colors.white,
                  size: 26,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RecordCard extends StatelessWidget {
  final HealthRecord record;
  final bool isSpeaking;
  final VoidCallback onDelete;
  final VoidCallback onSpeak;

  const _RecordCard({
    required this.record,
    required this.isSpeaking,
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
        return false;
      },
      child: Card(
        child: ListTile(
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          leading: _SourceIcon(source: record.source),
          title: Text(
            MedicalTextExtractor.buildTimelineTitle(record),
            style: const TextStyle(
                fontSize: 18, fontWeight: FontWeight.w600, height: 1.4),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  _formatDate(record.eventTime),
                  style: const TextStyle(fontSize: 14, color: Colors.grey),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: const Color(0xFFE0F2F1),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(record.typeLabel,
                      style: const TextStyle(
                          fontSize: 13, color: Color(0xFF1A7A6E))),
                ),
              ],
            ),
          ),
          trailing: IconButton(
            icon: Icon(
              isSpeaking
                  ? Icons.stop_circle_outlined
                  : Icons.volume_up_outlined,
              size: 28,
              color: isSpeaking ? const Color(0xFF1A7A6E) : null,
            ),
            tooltip: isSpeaking ? '停止朗读' : '朗读',
            onPressed: onSpeak,
          ),
          onTap: () {
            Navigator.of(context).push(
              MaterialPageRoute(
                  builder: (_) => RecordDetailPage(record: record)),
            );
          },
        ),
      ),
    );
  }

  static String _formatDate(DateTime dt) {
    final now = DateTime.now();
    if (dt.year == now.year && dt.month == now.month && dt.day == now.day) {
      if (dt.hour == 0 && dt.minute == 0) {
        return '今天';
      }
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
      RecordSource.photo => (Icons.camera_alt, const Color(0xFF1976D2)),
      RecordSource.voice => (Icons.mic, const Color(0xFF388E3C)),
      RecordSource.aiResponse => (Icons.smart_toy, const Color(0xFF7B1FA2)),
      RecordSource.text => (Icons.edit, const Color(0xFFF57C00)),
      RecordSource.device => (Icons.watch, const Color(0xFF0097A7)),
    };
    return Container(
      width: 48,
      height: 48,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Icon(icon, color: color, size: 26),
    );
  }
}

class _NoSearchMatchState extends StatelessWidget {
  final VoidCallback onReset;
  const _NoSearchMatchState({required this.onReset});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.search_off_outlined,
                size: 68, color: Colors.grey.shade400),
            const SizedBox(height: 16),
            Text('未找到匹配的记录', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            const Text(
              '可换个关键字，或把时间范围改为「全部时间」再试试',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 15, color: Colors.grey),
            ),
            const SizedBox(height: 20),
            OutlinedButton.icon(
              onPressed: onReset,
              icon: const Icon(Icons.refresh),
              label: const Text('重置检索条件', style: TextStyle(fontSize: 16)),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.health_and_safety_outlined,
                size: 80,
                color: Theme.of(context)
                    .colorScheme
                    .primary
                    .withValues(alpha: 0.4)),
            const SizedBox(height: 24),
            Text('还没有健康记录', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 12),
            Text('记录现在的感受\n或拍下医院报告',
                textAlign: TextAlign.center,
                style: Theme.of(context)
                    .textTheme
                    .bodyLarge
                    ?.copyWith(color: const Color(0xFF555555))),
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
          Text(error,
              style: const TextStyle(color: Colors.grey),
              textAlign: TextAlign.center),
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
          child: Text('已显示全部记录',
              style: TextStyle(color: Colors.grey, fontSize: 14)),
        ),
      );
    }
    return const Padding(
      padding: EdgeInsets.all(24),
      child: Center(child: CircularProgressIndicator()),
    );
  }
}
