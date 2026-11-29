import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../models/health_record.dart';
import '../models/health_profile.dart';
import 'record_dao.dart';
import 'profile_dao.dart';

const _lastProfileStorage = FlutterSecureStorage();
const _lastProfileKey = 'healthmate_last_profile_id';

Future<String?> loadLastProfileId() =>
    _lastProfileStorage.read(key: _lastProfileKey);

Future<void> saveLastProfileId(String profileId) =>
    _lastProfileStorage.write(key: _lastProfileKey, value: profileId);

Future<void> clearLastProfileId() =>
    _lastProfileStorage.delete(key: _lastProfileKey);

/// 统一失效所有记录查询缓存（供新增/修改/删除记录后调用，确保“分享 -> 复制给 AI”同步最新数据）
void invalidateRecordQueries(WidgetRef ref) {
  ref.invalidate(recentRecordsProvider);
  ref.invalidate(rangeRecordsProvider);
}

/// 统一失效档案与性别缓存
void invalidateProfileQueries(WidgetRef ref) {
  ref.invalidate(allProfilesProvider);
  ref.invalidate(currentProfileProvider);
  ref.invalidate(currentProfileGenderProvider);
  ref.invalidate(allProfileGendersProvider);
}

/// 统一切换当前激活档案并持久化，同时刷新依赖数据
Future<void> switchActiveProfile(WidgetRef ref, String profileId) async {
  ref.read(currentProfileIdProvider.notifier).state = profileId;
  ref.invalidate(currentProfileProvider);
  ref.invalidate(currentProfileGenderProvider);
  ref.invalidate(allProfileGendersProvider);
  ref.invalidate(timelineProvider);
  invalidateRecordQueries(ref);
  await saveLastProfileId(profileId);
}

/// 清空当前激活档案状态（用于删除全部档案/清空数据后）
Future<void> resetActiveProfile(WidgetRef ref) async {
  ref.read(currentProfileIdProvider.notifier).state = null;
  await clearLastProfileId();
  invalidateProfileQueries(ref);
  ref.invalidate(timelineProvider);
  invalidateRecordQueries(ref);
}

// ─────────────────── DAO Providers ───────────────────

final recordDaoProvider = Provider<HealthRecordDao>(
  (ref) => HealthRecordDao(),
);

final profileDaoProvider = Provider<HealthProfileDao>(
  (ref) => HealthProfileDao(),
);

// ─────────────────── 当前档案 ───────────────────

final currentProfileIdProvider = StateProvider<String?>((ref) => null);

final currentProfileProvider = FutureProvider<HealthProfile?>((ref) async {
  final profileId = ref.watch(currentProfileIdProvider);
  if (profileId == null) return null;
  final dao = ref.read(profileDaoProvider);
  return dao.getProfile(profileId);
});

final currentProfileGenderProvider = FutureProvider<String?>((ref) async {
  final profileId = ref.watch(currentProfileIdProvider);
  if (profileId == null) return null;
  final dao = ref.read(profileDaoProvider);
  return dao.getProfileGender(profileId);
});

final allProfilesProvider = FutureProvider<List<HealthProfile>>((ref) async {
  final dao = ref.read(profileDaoProvider);
  return dao.getAllProfiles();
});

final allProfileGendersProvider =
    FutureProvider<Map<String, String>>((ref) async {
  final dao = ref.read(profileDaoProvider);
  return dao.getAllProfileGenders();
});

// ─────────────────── 时间轴 ───────────────────

class TimelineNotifier extends AsyncNotifier<List<HealthRecord>> {
  int _page = 0;
  bool _hasMore = true;
  RecordType? _filterType;
  String _keyword = '';
  DateTime? _startDate;
  DateTime? _endDate;

  String get keyword => _keyword;
  DateTime? get startDate => _startDate;
  DateTime? get endDate => _endDate;
  bool get hasActiveSearch =>
      _keyword.trim().isNotEmpty || _startDate != null || _endDate != null;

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
      keyword: _keyword,
      startDate: _startDate,
      endDate: _endDate,
    );

    if (records.length < HealthRecordDao.pageSize) {
      _hasMore = false;
    }
    return records;
  }

  Future<void> loadMore() async {
    if (!_hasMore) return;
    final current = state.valueOrNull ?? [];
    _page++;
    final next = await _loadPage();
    state = AsyncData([...current, ...next]);
  }

  Future<void> refresh() async {
    _page = 0;
    _hasMore = true;
    state = const AsyncLoading();
    state = AsyncData(await _loadPage());
  }

  Future<void> setFilter(RecordType? type) async {
    _filterType = type;
    await refresh();
  }

  Future<void> setSearchFilters({
    String? keyword,
    DateTime? startDate,
    DateTime? endDate,
    bool updateDateRange = false,
  }) async {
    if (keyword != null) {
      _keyword = keyword;
    }
    if (updateDateRange) {
      _startDate = startDate;
      _endDate = endDate;
    }
    await refresh();
  }

  Future<void> clearSearchFilters() async {
    _keyword = '';
    _startDate = null;
    _endDate = null;
    _filterType = null;
    await refresh();
  }

  bool get hasMore => _hasMore;

  void prependRecord(HealthRecord record) {
    if (hasActiveSearch) {
      refresh();
      return;
    }
    final current = state.valueOrNull ?? [];
    final updated = [record, ...current]
      ..sort((a, b) => b.eventTime.compareTo(a.eventTime));
    state = AsyncData(updated);
  }

  void removeRecord(String id) {
    final current = state.valueOrNull ?? [];
    state = AsyncData(current.where((r) => r.id != id).toList());
  }
}

final timelineProvider =
    AsyncNotifierProvider<TimelineNotifier, List<HealthRecord>>(
  TimelineNotifier.new,
);

// ─────────────────── 导出查询 ───────────────────

final recentRecordsProvider =
    FutureProvider.family<List<HealthRecord>, int>((ref, days) async {
  final profileId = ref.watch(currentProfileIdProvider);
  if (profileId == null) return [];
  final dao = ref.read(recordDaoProvider);
  return dao.getRecentRecords(profileId: profileId, days: days);
});

class RecordRangeQuery {
  final int? lastDays;
  final DateTime? startDay;
  final DateTime? endDay;

  const RecordRangeQuery.days(int days)
      : lastDays = days,
        startDay = null,
        endDay = null;

  const RecordRangeQuery.all()
      : lastDays = null,
        startDay = null,
        endDay = null;

  RecordRangeQuery.custom(DateTime start, DateTime end)
      : lastDays = null,
        startDay = DateTime(start.year, start.month, start.day),
        endDay = DateTime(end.year, end.month, end.day);

  @override
  bool operator ==(Object other) =>
      other is RecordRangeQuery &&
      other.lastDays == lastDays &&
      other.startDay == startDay &&
      other.endDay == endDay;

  @override
  int get hashCode => Object.hash(lastDays, startDay, endDay);
}

final rangeRecordsProvider =
    FutureProvider.family<List<HealthRecord>, RecordRangeQuery>((ref, query) async {
  final profileId = ref.watch(currentProfileIdProvider);
  if (profileId == null) return [];
  final dao = ref.read(recordDaoProvider);
  if (query.lastDays != null) {
    final since = DateTime.now().subtract(Duration(days: query.lastDays!));
    return dao.getRecordsInRange(profileId: profileId, start: since, limit: 30);
  }
  if (query.startDay != null || query.endDay != null) {
    return dao.getRecordsInRange(
      profileId: profileId,
      start: query.startDay,
      end: query.endDay,
      limit: 50,
    );
  }
  return dao.getRecordsInRange(profileId: profileId, limit: 50);
});
