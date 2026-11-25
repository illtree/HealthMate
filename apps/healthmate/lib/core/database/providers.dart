import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../models/health_record.dart';
import '../models/health_profile.dart';
import 'record_dao.dart';
import 'profile_dao.dart';

const _lastProfileStorage = FlutterSecureStorage();
const _lastProfileKey = 'healthmate_last_profile_id';

/// 读取上次使用的档案 ID
Future<String?> loadLastProfileId() =>
    _lastProfileStorage.read(key: _lastProfileKey);

/// 保存当前使用的档案 ID
Future<void> saveLastProfileId(String profileId) =>
    _lastProfileStorage.write(key: _lastProfileKey, value: profileId);

/// 统一切换当前激活档案并持久化，同时刷新依赖数据
Future<void> switchActiveProfile(WidgetRef ref, String profileId) async {
  ref.read(currentProfileIdProvider.notifier).state = profileId;
  ref.invalidate(currentProfileProvider);
  ref.invalidate(timelineProvider);
  ref.invalidate(recentRecordsProvider);
  await saveLastProfileId(profileId);
}

// ─────────────────── DAO Providers ───────────────────

/// HealthRecord DAO（全局单例）
final recordDaoProvider = Provider<HealthRecordDao>(
  (ref) => HealthRecordDao(),
);

/// HealthProfile DAO（全局单例）
final profileDaoProvider = Provider<HealthProfileDao>(
  (ref) => HealthProfileDao(),
);

// ─────────────────── 当前档案 ───────────────────

/// 当前激活的档案 ID（用户切换档案时更新）
final currentProfileIdProvider = StateProvider<String?>((ref) => null);

/// 当前档案详情（自动从数据库读取）
final currentProfileProvider = FutureProvider<HealthProfile?>((ref) async {
  final profileId = ref.watch(currentProfileIdProvider);
  if (profileId == null) return null;
  final dao = ref.read(profileDaoProvider);
  return dao.getProfile(profileId);
});

/// 所有档案列表（用于档案切换）
final allProfilesProvider = FutureProvider<List<HealthProfile>>((ref) async {
  final dao = ref.read(profileDaoProvider);
  return dao.getAllProfiles();
});

// ─────────────────── 时间轴 ───────────────────

/// 时间轴分页数据 - 通知器
class TimelineNotifier extends AsyncNotifier<List<HealthRecord>> {
  int _page = 0;
  bool _hasMore = true;
  RecordType? _filterType;

  @override
  Future<List<HealthRecord>> build() async {
    _page = 0;
    _hasMore = true;
    return _loadPage();
  }

  Future<List<HealthRecord>> _loadPage() async {
    final profileId = ref.read(currentProfileIdProvider);
    if (profileId == null) return [];

    final dao = ref.read(recordDaoProvider);
    final records = await dao.getTimelinePage(
      profileId: profileId,
      page: _page,
      filterType: _filterType,
    );

    if (records.length < HealthRecordDao.pageSize) {
      _hasMore = false;
    }
    return records;
  }

  /// 加载下一页（无限滚动）
  Future<void> loadMore() async {
    if (!_hasMore) return;
    final current = state.valueOrNull ?? [];
    _page++;
    final next = await _loadPage();
    state = AsyncData([...current, ...next]);
  }

  /// 下拉刷新（重置到第一页）
  Future<void> refresh() async {
    _page = 0;
    _hasMore = true;
    state = const AsyncLoading();
    state = AsyncData(await _loadPage());
  }

  /// 切换过滤类型
  Future<void> setFilter(RecordType? type) async {
    _filterType = type;
    _page = 0;
    _hasMore = true;
    state = const AsyncLoading();
    state = AsyncData(await _loadPage());
  }

  bool get hasMore => _hasMore;

  /// 插入新记录后，乐观更新（立即显示，不等数据库刷新）
  /// 保持流畅：用户操作后立刻看到结果
  void prependRecord(HealthRecord record) {
    final current = state.valueOrNull ?? [];
    state = AsyncData([record, ...current]);
  }

  /// 软删除某条记录（从列表移除，立即生效）
  void removeRecord(String id) {
    final current = state.valueOrNull ?? [];
    state = AsyncData(current.where((r) => r.id != id).toList());
  }
}

final timelineProvider =
    AsyncNotifierProvider<TimelineNotifier, List<HealthRecord>>(
  TimelineNotifier.new,
);

// ─────────────────── AI 导出 ───────────────────

/// 最近 N 天记录（用于 AI 上下文生成）
final recentRecordsProvider =
    FutureProvider.family<List<HealthRecord>, int>((ref, days) async {
  final profileId = ref.watch(currentProfileIdProvider);
  if (profileId == null) return [];
  final dao = ref.read(recordDaoProvider);
  return dao.getRecentRecords(profileId: profileId, days: days);
});
