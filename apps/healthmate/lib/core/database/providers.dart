import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../l10n/app_strings.dart';
import '../models/health_profile.dart';
import '../models/health_record.dart';
import '../services/ai_vision_service.dart';
import 'database_helper.dart';
import 'profile_dao.dart';
import 'record_dao.dart';

const _secureStorage = FlutterSecureStorage();
const _activeProfileIdKey = 'healthmate_active_profile_id';
const _languagePrefKey = 'healthmate_language';
const _aiConfigPrefKey = 'healthmate_ai_config';
const _skipExternalAiGuidePrefKey = 'healthmate_skip_external_ai_guide';

/// 是否跳过外部 AI 分享前提示弹窗（勾选“不再提示”后持久化）
final skipExternalAiGuideProvider =
    StateNotifierProvider<SkipExternalAiGuideNotifier, bool>(
  (ref) => SkipExternalAiGuideNotifier(),
);

class SkipExternalAiGuideNotifier extends StateNotifier<bool> {
  SkipExternalAiGuideNotifier() : super(false) {
    _load();
  }

  Future<void> _load() async {
    try {
      final raw = await _secureStorage.read(key: _skipExternalAiGuidePrefKey);
      if (raw == 'true') state = true;
    } catch (_) {}
  }

  Future<void> setSkip(bool skip) async {
    state = skip;
    try {
      if (skip) {
        await _secureStorage.write(
          key: _skipExternalAiGuidePrefKey,
          value: 'true',
        );
      } else {
        await _secureStorage.delete(key: _skipExternalAiGuidePrefKey);
      }
    } catch (_) {}
  }
}

/// 记录最近一次已成功导入的剪贴板回复原文，跨页面同步隐藏重复导入横幅
final lastImportedClipboardProvider = StateProvider<String?>((ref) => null);

class PendingShareBatch {
  final String profileId;
  final List<String> pendingRecordIds;
  final List<String> photoPaths;

  const PendingShareBatch({
    required this.profileId,
    required this.pendingRecordIds,
    required this.photoPaths,
  });
}

/// 记录最近一次发往外部 AI 整理的待处理照片批次，防止混串历史待整理记录序号
final lastExternalShareBatchProvider =
    StateProvider<PendingShareBatch?>((ref) => null);

/// 当前语言偏好（跟随系统 / 中文 / English）
final languageProvider = StateNotifierProvider<LanguageNotifier, AppLanguage>(
  (ref) => LanguageNotifier(),
);

class LanguageNotifier extends StateNotifier<AppLanguage> {
  LanguageNotifier() : super(AppLanguage.system) {
    _load();
  }

  Future<void> _load() async {
    try {
      final raw = await _secureStorage.read(key: _languagePrefKey);
      if (raw != null) {
        final match = AppLanguage.values.where((e) => e.name == raw);
        if (match.isNotEmpty) state = match.first;
      }
    } catch (_) {}
  }

  Future<void> setLanguage(AppLanguage lang) async {
    state = lang;
    try {
      await _secureStorage.write(key: _languagePrefKey, value: lang.name);
    } catch (_) {}
  }
}

/// 根据用户偏好与系统 Locale 计算当前语言文案字典
final appStringsProvider = Provider<AppStrings>((ref) {
  final lang = ref.watch(languageProvider);
  final bool isEnglish;
  switch (lang) {
    case AppLanguage.en:
      isEnglish = true;
    case AppLanguage.zh:
      isEnglish = false;
    case AppLanguage.system:
      final locale = WidgetsBinding.instance.platformDispatcher.locale;
      isEnglish = locale.languageCode != 'zh';
  }
  return AppStrings(isEnglish: isEnglish);
});

/// 内置 AI 接口配置（本地加密存储；未配置 Key 时自动走免费外部 AI 流）
final aiConfigProvider = StateNotifierProvider<AiConfigNotifier, AiConfig>(
  (ref) => AiConfigNotifier(),
);

class AiConfigNotifier extends StateNotifier<AiConfig> {
  AiConfigNotifier() : super(AiConfig.empty()) {
    _load();
  }

  Future<void> _load() async {
    try {
      final raw = await _secureStorage.read(key: _aiConfigPrefKey);
      if (raw != null && raw.trim().isNotEmpty) {
        state = AiConfig.fromJsonString(raw);
      }
    } catch (_) {}
  }

  Future<void> saveConfig(AiConfig config) async {
    state = config;
    try {
      await _secureStorage.write(
        key: _aiConfigPrefKey,
        value: config.toJsonString(),
      );
    } catch (_) {}
  }

  Future<void> clearConfig() async {
    state = AiConfig.empty();
    try {
      await _secureStorage.delete(key: _aiConfigPrefKey);
    } catch (_) {}
  }
}

final databaseHelperProvider = Provider<DatabaseHelper>((ref) {
  return DatabaseHelper.instance;
});

final profileDaoProvider = Provider<HealthProfileDao>((ref) {
  return HealthProfileDao(ref.watch(databaseHelperProvider));
});

final recordDaoProvider = Provider<HealthRecordDao>((ref) {
  return HealthRecordDao(ref.watch(databaseHelperProvider));
});

final currentProfileIdProvider = StateProvider<String?>((ref) => null);

final currentProfileProvider = FutureProvider<HealthProfile?>((ref) async {
  final id = ref.watch(currentProfileIdProvider);
  if (id == null) return null;
  return ref.read(profileDaoProvider).getProfileById(id);
});

final currentProfileGenderProvider = FutureProvider<String?>((ref) async {
  final id = ref.watch(currentProfileIdProvider);
  if (id == null) return null;
  return ref.read(profileDaoProvider).getProfileGender(id);
});

final allProfilesProvider = FutureProvider<List<HealthProfile>>((ref) async {
  return ref.read(profileDaoProvider).getAllProfiles();
});

Future<String?> loadPersistedActiveProfileId() async {
  return _secureStorage.read(key: _activeProfileIdKey);
}

Future<String?> loadLastProfileId() => loadPersistedActiveProfileId();

Future<void> savePersistedActiveProfileId(String? profileId) async {
  if (profileId == null || profileId.isEmpty) {
    await _secureStorage.delete(key: _activeProfileIdKey);
  } else {
    await _secureStorage.write(key: _activeProfileIdKey, value: profileId);
  }
}

Future<void> saveLastProfileId(String? profileId) =>
    savePersistedActiveProfileId(profileId);

void invalidateProfileQueries(WidgetRef ref) {
  ref.invalidate(allProfilesProvider);
  ref.invalidate(currentProfileProvider);
  ref.invalidate(currentProfileGenderProvider);
}

void invalidateRecordQueries(WidgetRef ref) {
  ref.invalidate(recentRecordsProvider);
  ref.invalidate(allRecordsProvider);
  ref.invalidate(recordsInRangeProvider);
}

Future<void> switchActiveProfile(WidgetRef ref, String profileId) async {
  await savePersistedActiveProfileId(profileId);
  ref.read(currentProfileIdProvider.notifier).state = profileId;
  invalidateProfileQueries(ref);
  invalidateRecordQueries(ref);
}

Future<void> resetActiveProfile(WidgetRef ref) async {
  await savePersistedActiveProfileId(null);
  ref.read(currentProfileIdProvider.notifier).state = null;
  invalidateProfileQueries(ref);
  invalidateRecordQueries(ref);
}

class TimelineNotifier
    extends StateNotifier<AsyncValue<List<HealthRecord>>> {
  final HealthRecordDao _dao;
  final String? _profileId;

  String _searchKeyword = '';
  DateTime? _searchStartDate;
  DateTime? _searchEndDate;

  int _offset = 0;
  static const int _pageSize = 20;
  bool _hasMore = true;

  TimelineNotifier(this._dao, this._profileId)
      : super(const AsyncValue.loading()) {
    if (_profileId != null) {
      loadInitial();
    } else {
      state = const AsyncValue.data([]);
    }
  }

  bool get hasMore => _hasMore;
  String get searchKeyword => _searchKeyword;
  DateTime? get searchStartDate => _searchStartDate;
  DateTime? get searchEndDate => _searchEndDate;
  bool get hasActiveFilters =>
      _searchKeyword.isNotEmpty ||
      _searchStartDate != null ||
      _searchEndDate != null;

  Future<void> setSearchFilters({
    String? keyword,
    DateTime? startDate,
    DateTime? endDate,
  }) async {
    _searchKeyword = (keyword ?? '').trim();
    _searchStartDate = startDate;
    _searchEndDate = endDate;
    await loadInitial();
  }

  Future<void> setSearchKeyword(String keyword) async {
    _searchKeyword = keyword.trim();
    await loadInitial();
  }

  Future<void> setDateRange(DateTime? startDate, DateTime? endDate) async {
    _searchStartDate = startDate;
    _searchEndDate = endDate;
    await loadInitial();
  }

  Future<void> resetFilters() async {
    _searchKeyword = '';
    _searchStartDate = null;
    _searchEndDate = null;
    await loadInitial();
  }

  Future<void> loadInitial() async {
    final pid = _profileId;
    if (pid == null) {
      state = const AsyncValue.data([]);
      return;
    }

    state = const AsyncValue.loading();
    _offset = 0;
    _hasMore = true;

    try {
      final records = hasActiveFilters
          ? await _dao.searchRecords(
              profileId: pid,
              keyword: _searchKeyword,
              startDate: _searchStartDate,
              endDate: _searchEndDate,
              limit: _pageSize,
              offset: 0,
            )
          : await _dao.getRecords(
              profileId: pid,
              limit: _pageSize,
              offset: 0,
            );
      _offset = records.length;
      _hasMore = records.length == _pageSize;
      state = AsyncValue.data(records);
    } catch (e, st) {
      state = AsyncValue.error(e, st);
    }
  }

  Future<void> loadMore() async {
    final pid = _profileId;
    if (pid == null || !_hasMore) return;
    final current = state.valueOrNull ?? [];

    try {
      final more = hasActiveFilters
          ? await _dao.searchRecords(
              profileId: pid,
              keyword: _searchKeyword,
              startDate: _searchStartDate,
              endDate: _searchEndDate,
              limit: _pageSize,
              offset: _offset,
            )
          : await _dao.getRecords(
              profileId: pid,
              limit: _pageSize,
              offset: _offset,
            );
      _offset += more.length;
      _hasMore = more.length == _pageSize;
      state = AsyncValue.data([...current, ...more]);
    } catch (_) {}
  }

  Future<void> refresh() => loadInitial();

  void prependRecord(HealthRecord record) {
    final current = state.valueOrNull ?? [];
    state = AsyncValue.data([record, ...current]);
  }

  void removeRecord(String id) {
    final current = state.valueOrNull ?? [];
    state = AsyncValue.data(current.where((r) => r.id != id).toList());
  }
}

final timelineProvider = StateNotifierProvider<TimelineNotifier,
    AsyncValue<List<HealthRecord>>>((ref) {
  final dao = ref.watch(recordDaoProvider);
  final profileId = ref.watch(currentProfileIdProvider);
  return TimelineNotifier(dao, profileId);
});

final recentRecordsProvider = FutureProvider<List<HealthRecord>>((ref) async {
  final pid = ref.watch(currentProfileIdProvider);
  if (pid == null) return [];
  return ref.read(recordDaoProvider).getRecentRecords(
        profileId: pid,
        days: 90,
        limit: 100,
      );
});

final allRecordsProvider = FutureProvider<List<HealthRecord>>((ref) async {
  final pid = ref.watch(currentProfileIdProvider);
  if (pid == null) return [];
  return ref.read(recordDaoProvider).exportAll(pid);
});

typedef RecordRangeRequest = ({
  String profileId,
  int days,
  String? customStartIso,
  String? customEndIso,
});

final recordsInRangeProvider =
    FutureProvider.family<List<HealthRecord>, RecordRangeRequest>(
        (ref, req) async {
  final dao = ref.read(recordDaoProvider);
  if (req.customStartIso != null || req.customEndIso != null) {
    final start =
        req.customStartIso != null ? DateTime.parse(req.customStartIso!) : null;
    final end =
        req.customEndIso != null ? DateTime.parse(req.customEndIso!) : null;
    return dao.searchRecords(
      profileId: req.profileId,
      startDate: start,
      endDate: end,
      limit: 500,
    );
  }
  if (req.days <= 0) {
    return dao.exportAll(req.profileId);
  }
  return dao.getRecentRecords(
    profileId: req.profileId,
    days: req.days,
    limit: 500,
  );
});
