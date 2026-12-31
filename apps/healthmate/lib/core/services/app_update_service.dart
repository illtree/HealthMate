import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

/// 当前应用版本号（后续与 pubspec.yaml 保持同步）。
const String kCurrentAppVersion = '1.0.5';

/// GitHub Releases 最新版本检查接口。
const String kLatestReleaseApiUrl =
    'https://api.github.com/repos/illtree/HealthMate/releases/latest';

/// GitHub Releases 最新版本网页地址（API 限流时降级使用，不占 REST API 配额）。
const String kLatestReleaseWebUrl =
    'https://github.com/illtree/HealthMate/releases/latest';

/// Android 原生安装通道名称。
const String kAppUpdaterChannelName = 'com.healthmate.healthmate/app_updater';

/// 临时目录下保存的 APK 文件名。
const String kUpdateApkFileName = 'HealthMate$kCurrentAppVersion.apk';

/// 偏好键：上次自动检查时间戳（毫秒）。
const String kPrefLastAutoCheckMs = 'app_update_last_auto_check_ms';

/// 偏好键：上次检查返回的 ETag 与响应 JSON 缓存（304 不计入 GitHub 限流）。
const String kPrefLastReleaseEtag = 'app_update_last_release_etag';
const String kPrefLastReleaseJson = 'app_update_last_release_json';

/// 偏好键：用户已跳过的版本号。
const String kPrefSkippedVersion = 'app_update_skipped_version';

/// 默认自动检查冷却时间（24 小时）。
const Duration kAutoCheckCooldown = Duration(hours: 24);

/// 字符串偏好读取回调（可对接本地 AppPrefsStore）。
typedef AppPrefReader = Future<String?> Function(String key);

/// 字符串偏好写入回调（可对接本地 AppPrefsStore）。
typedef AppPrefWriter = Future<void> Function(String key, String value);

/// 移除版本号前缀 `v`/`V` 与首尾空白。
String _stripVersionPrefix(String raw) {
  final trimmed = raw.trim();
  if (trimmed.startsWith('v') || trimmed.startsWith('V')) {
    return trimmed.substring(1).trim();
  }
  return trimmed;
}

/// 标准化版本号：去除前缀 `v`/`V` 及 `+build` 后缀。
String normalizeVersion(String raw) {
  final withoutPrefix = _stripVersionPrefix(raw);
  final plusIndex = withoutPrefix.indexOf('+');
  if (plusIndex >= 0) {
    return withoutPrefix.substring(0, plusIndex).trim();
  }
  return withoutPrefix;
}

/// 语义化版本比较：若 [remote] 高于 [current] 返回 `true`。
///
/// 支持 `x.y.z`（自动补齐缺失段位，忽略前缀 `v`/`V` 与 `+build` 元数据），
/// 并兼容标准 semver 预发布标签（例如 `1.0.4 > 1.0.4-beta.1`）。
bool isNewerVersion(String remote, String current) {
  final parsedRemote = _ParsedSemVer.tryParse(remote);
  final parsedCurrent = _ParsedSemVer.tryParse(current);
  if (parsedRemote == null || parsedCurrent == null) {
    return false;
  }
  return parsedRemote.compareTo(parsedCurrent) > 0;
}

@immutable
class _ParsedSemVer implements Comparable<_ParsedSemVer> {
  const _ParsedSemVer({
    required this.core,
    required this.preRelease,
  });

  final List<int> core;
  final List<String> preRelease;

  static _ParsedSemVer? tryParse(String raw) {
    final cleaned = normalizeVersion(raw);
    if (cleaned.isEmpty) return null;

    final dashIndex = cleaned.indexOf('-');
    final coreText = dashIndex >= 0 ? cleaned.substring(0, dashIndex) : cleaned;
    final preText = dashIndex >= 0 ? cleaned.substring(dashIndex + 1) : '';

    if (coreText.isEmpty) return null;
    final coreParts = coreText.split('.');
    final coreNumbers = <int>[];
    for (final part in coreParts) {
      final value = int.tryParse(part);
      if (value == null || value < 0) return null;
      coreNumbers.add(value);
    }

    final preParts = preText.isEmpty
        ? const <String>[]
        : preText.split('.').where((e) => e.isNotEmpty).toList(growable: false);

    return _ParsedSemVer(core: coreNumbers, preRelease: preParts);
  }

  @override
  int compareTo(_ParsedSemVer other) {
    final maxLen =
        core.length > other.core.length ? core.length : other.core.length;
    for (var i = 0; i < maxLen; i++) {
      final a = i < core.length ? core[i] : 0;
      final b = i < other.core.length ? other.core[i] : 0;
      if (a != b) return a.compareTo(b);
    }

    // 主版本相同：正式版高于预发布版
    if (preRelease.isEmpty && other.preRelease.isEmpty) return 0;
    if (preRelease.isEmpty) return 1;
    if (other.preRelease.isEmpty) return -1;

    final minPreLen = preRelease.length < other.preRelease.length
        ? preRelease.length
        : other.preRelease.length;
    for (var i = 0; i < minPreLen; i++) {
      final a = preRelease[i];
      final b = other.preRelease[i];
      if (a == b) continue;

      final aNum = int.tryParse(a);
      final bNum = int.tryParse(b);
      if (aNum != null && bNum != null) {
        return aNum.compareTo(bNum);
      }
      if (aNum != null) return -1;
      if (bNum != null) return 1;
      return a.compareTo(b);
    }

    return preRelease.length.compareTo(other.preRelease.length);
  }
}

/// GitHub Release 更新信息模型。
@immutable
class AppReleaseInfo {
  const AppReleaseInfo({
    required this.version,
    required this.tagName,
    required this.releaseNotes,
    required this.apkDownloadUrl,
    required this.htmlUrl,
  });

  /// 去除前缀 `v`/`V` 后的版本号（例如 `1.0.4`）。
  final String version;

  /// GitHub Release 原始标签名（例如 `v1.0.4`）。
  final String tagName;

  /// 发布说明（对应 GitHub API 的 `body` 字段）。
  final String releaseNotes;

  /// `.apk` 安装包直链（对应 assets 中 `.apk` 结尾的 `browser_download_url`）。
  final String apkDownloadUrl;

  /// Release 网页地址。
  final String htmlUrl;

  /// 从 GitHub Releases API JSON 解析；缺少合法 `.apk` 资产或标签时返回 `null`。
  static AppReleaseInfo? tryFromGitHubJson(Map<String, dynamic> json) {
    final tagName = (json['tag_name'] as String?)?.trim() ?? '';
    if (tagName.isEmpty) return null;

    final version = _stripVersionPrefix(tagName);
    if (version.isEmpty) return null;

    final releaseNotes = (json['body'] as String?)?.trim() ?? '';
    final htmlUrl = (json['html_url'] as String?)?.trim() ?? '';
    final assets = json['assets'];

    String? apkUrl;
    if (assets is List) {
      for (final rawAsset in assets) {
        if (rawAsset is! Map) continue;
        final name = (rawAsset['name'] as String?)?.trim() ?? '';
        final downloadUrl =
            (rawAsset['browser_download_url'] as String?)?.trim() ?? '';
        if (downloadUrl.isEmpty) continue;

        final uri = Uri.tryParse(downloadUrl);
        if (uri == null || uri.scheme.toLowerCase() != 'https') continue;

        final isApkByName = name.toLowerCase().endsWith('.apk');
        final isApkByPath = uri.path.toLowerCase().endsWith('.apk');
        if (isApkByName || isApkByPath) {
          apkUrl = downloadUrl;
          break;
        }
      }
    }

    if (apkUrl == null) return null;

    return AppReleaseInfo(
      version: version,
      tagName: tagName,
      releaseNotes: releaseNotes,
      apkDownloadUrl: apkUrl,
      htmlUrl: htmlUrl,
    );
  }
}

/// 更新检查状态。
enum AppUpdateStatus {
  /// 发现可更新的新版本。
  updateAvailable,

  /// 当前已是最新版本。
  upToDate,

  /// 远程存在新版本但未找到 `.apk` 下载资产。
  noApkAsset,

  /// 已被用户跳过或处于自动检查冷却期。
  skipped,

  /// 处于 24 小时自动检查冷却期。
  cooldown,

  /// 请求失败、超时或响应异常。
  error,
}

/// 手动/自动检查更新的结构化结果。
@immutable
class AppUpdateCheckResult {
  const AppUpdateCheckResult._({
    required this.status,
    this.release,
    this.errorMessage,
  });

  const AppUpdateCheckResult.updateAvailable(AppReleaseInfo release)
      : this._(
          status: AppUpdateStatus.updateAvailable,
          release: release,
        );

  const AppUpdateCheckResult.upToDate()
      : this._(status: AppUpdateStatus.upToDate);

  const AppUpdateCheckResult.noApkAsset()
      : this._(status: AppUpdateStatus.noApkAsset);

  const AppUpdateCheckResult.skipped(AppReleaseInfo release)
      : this._(
          status: AppUpdateStatus.skipped,
          release: release,
        );

  const AppUpdateCheckResult.cooldown()
      : this._(status: AppUpdateStatus.cooldown);

  const AppUpdateCheckResult.error(String message)
      : this._(
          status: AppUpdateStatus.error,
          errorMessage: message,
        );

  final AppUpdateStatus status;
  final AppReleaseInfo? release;
  final String? errorMessage;

  bool get hasUpdate =>
      status == AppUpdateStatus.updateAvailable && release != null;
}

/// 下载取消标记，用于中止流式 APK 下载并清理临时文件。
class UpdateCancelToken {
  bool _isCancelled = false;
  final List<VoidCallback> _listeners = <VoidCallback>[];

  bool get isCancelled => _isCancelled;

  void addListener(VoidCallback listener) {
    if (_isCancelled) {
      listener();
      return;
    }
    _listeners.add(listener);
  }

  void removeListener(VoidCallback listener) {
    _listeners.remove(listener);
  }

  void cancel() {
    if (_isCancelled) return;
    _isCancelled = true;
    final snapshot = List<VoidCallback>.from(_listeners);
    _listeners.clear();
    for (final listener in snapshot) {
      listener();
    }
  }
}

/// 下载被主动取消时抛出的内部异常。
class UpdateDownloadCancelledException implements Exception {
  const UpdateDownloadCancelledException();

  @override
  String toString() => '下载已取消';
}

/// APK 安装或下载失败异常。
class AppUpdateException implements Exception {
  const AppUpdateException(this.message, {this.code});

  final String message;
  final String? code;

  @override
  String toString() => message;
}

/// 应用更新服务：负责版本检查、冷却与跳过偏好、APK 流式下载及拉起 Android 安装。
class AppUpdateService {
  AppUpdateService({
    this.currentVersion = kCurrentAppVersion,
    this.apiUrl = kLatestReleaseApiUrl,
    this.readPref,
    this.writePref,
    http.Client? httpClient,
    MethodChannel? methodChannel,
  })  : _externalClient = httpClient,
        _channel = methodChannel ?? const MethodChannel(kAppUpdaterChannelName);

  final String currentVersion;
  final String apiUrl;
  final AppPrefReader? readPref;
  final AppPrefWriter? writePref;
  final http.Client? _externalClient;
  final MethodChannel _channel;

  /// 判断是否已超过自动检查冷却时间（默认 24 小时）。
  Future<bool> shouldAutoCheck({
    Duration cooldown = kAutoCheckCooldown,
  }) async {
    final reader = readPref;
    if (reader == null) return true;

    try {
      final raw = await reader(kPrefLastAutoCheckMs);
      if (raw == null || raw.trim().isEmpty) return true;
      final lastMs = int.tryParse(raw.trim());
      if (lastMs == null || lastMs <= 0) return true;
      final elapsedMs = DateTime.now().millisecondsSinceEpoch - lastMs;
      return elapsedMs < 0 || elapsedMs >= cooldown.inMilliseconds;
    } catch (_) {
      return true;
    }
  }

  /// 记录本次自动检查的时间戳。
  Future<void> markAutoCheckNow() async {
    final writer = writePref;
    if (writer == null) return;

    try {
      await writer(
        kPrefLastAutoCheckMs,
        DateTime.now().millisecondsSinceEpoch.toString(),
      );
    } catch (_) {
      // 忽略偏好写入异常，避免影响主流程
    }
  }

  /// 读取已跳过的版本号。
  Future<String?> getSkippedVersion() async {
    final reader = readPref;
    if (reader == null) return null;

    try {
      final raw = await reader(kPrefSkippedVersion);
      if (raw == null || raw.trim().isEmpty) return null;
      return normalizeVersion(raw);
    } catch (_) {
      return null;
    }
  }

  /// 记录用户跳过的版本号。
  Future<void> skipVersion(String version) async {
    final writer = writePref;
    if (writer == null) return;

    final normalized = normalizeVersion(version);
    if (normalized.isEmpty) return;

    try {
      await writer(kPrefSkippedVersion, normalized);
    } catch (_) {
      // 忽略偏好写入异常
    }
  }

  /// 清除已跳过的版本号记录。
  Future<void> clearSkippedVersion() async {
    final writer = writePref;
    if (writer == null) return;

    try {
      await writer(kPrefSkippedVersion, '');
    } catch (_) {
      // 忽略偏好写入异常
    }
  }

  /// 静默检查更新：有可用新版本时返回 [AppReleaseInfo]，其余情况（失败/超时/无 APK/已是最新）均返回 `null`。
  Future<AppReleaseInfo?> checkForUpdate({
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final result = await checkForUpdateResult(timeout: timeout);
    return result.hasUpdate ? result.release : null;
  }

  /// 启动自动检查更新：遵守 24 小时冷却期与“跳过此版本”设置。
  Future<AppReleaseInfo?> checkForAutoUpdate({
    Duration timeout = const Duration(seconds: 8),
    Duration cooldown = kAutoCheckCooldown,
  }) async {
    final result = await checkForUpdateResult(
      timeout: timeout,
      respectCooldown: true,
      respectSkippedVersion: true,
      cooldown: cooldown,
    );
    return result.hasUpdate ? result.release : null;
  }

  /// 带状态与错误信息的检查更新方法，供手动点击「检查更新」时提示结果。
  Future<AppUpdateCheckResult> checkForUpdateResult({
    Duration timeout = const Duration(seconds: 8),
    bool respectCooldown = false,
    bool respectSkippedVersion = false,
    Duration cooldown = kAutoCheckCooldown,
  }) async {
    if (respectCooldown && !(await shouldAutoCheck(cooldown: cooldown))) {
      return const AppUpdateCheckResult.cooldown();
    }

    final uri = Uri.tryParse(apiUrl);
    if (uri == null || uri.scheme.toLowerCase() != 'https') {
      return const AppUpdateCheckResult.error('更新检查地址无效');
    }

    final ownsClient = _externalClient == null;
    final client = _externalClient ?? http.Client();

    try {
      String? cachedEtag;
      String? cachedJson;
      if (readPref != null) {
        try {
          cachedEtag = (await readPref!(kPrefLastReleaseEtag))?.trim();
          cachedJson = (await readPref!(kPrefLastReleaseJson))?.trim();
        } catch (_) {}
      }

      final headers = <String, String>{
        'Accept': 'application/vnd.github+json',
        'X-GitHub-Api-Version': '2022-11-28',
        'User-Agent': 'HealthMate-Android/$currentVersion',
        if (cachedEtag != null &&
            cachedEtag.isNotEmpty &&
            cachedJson != null &&
            cachedJson.isNotEmpty)
          'If-None-Match': cachedEtag,
      };

      final response = await client.get(uri, headers: headers).timeout(timeout);

      if (response.statusCode == 403 || response.statusCode == 429) {
        final fallback = await _checkViaWebRedirect(
          client: client,
          timeout: timeout,
          respectCooldown: respectCooldown,
          respectSkippedVersion: respectSkippedVersion,
        );
        if (fallback != null) return fallback;
        return const AppUpdateCheckResult.error('请求过于频繁，请稍后再试');
      }
      if (response.statusCode == 404) {
        if (respectCooldown) await markAutoCheckNow();
        return const AppUpdateCheckResult.upToDate();
      }
      if (response.statusCode != 200 && response.statusCode != 304) {
        return AppUpdateCheckResult.error(
          '检查更新失败（HTTP ${response.statusCode}）',
        );
      }

      if (respectCooldown) {
        await markAutoCheckNow();
      }

      String rawJson;
      if (response.statusCode == 304 &&
          cachedJson != null &&
          cachedJson.isNotEmpty) {
        rawJson = cachedJson;
      } else {
        rawJson = utf8.decode(response.bodyBytes);
        final newEtag = response.headers['etag']?.trim();
        if (writePref != null && newEtag != null && newEtag.isNotEmpty) {
          try {
            await writePref!(kPrefLastReleaseEtag, newEtag);
            await writePref!(kPrefLastReleaseJson, rawJson);
          } catch (_) {}
        }
      }

      return await _evaluateReleaseJson(
        rawJson,
        respectSkippedVersion: respectSkippedVersion,
      );
    } on TimeoutException {
      return const AppUpdateCheckResult.error('检查更新超时，请检查网络连接');
    } on SocketException {
      return const AppUpdateCheckResult.error('网络连接失败，请稍后重试');
    } on HandshakeException {
      return const AppUpdateCheckResult.error('安全连接失败，请检查网络或系统时间');
    } on FormatException {
      return const AppUpdateCheckResult.error('更新信息解析失败');
    } on http.ClientException {
      return const AppUpdateCheckResult.error('网络请求异常，请稍后重试');
    } catch (_) {
      return const AppUpdateCheckResult.error('检查更新失败，请稍后重试');
    } finally {
      if (ownsClient) {
        client.close();
      }
    }
  }

  Future<AppUpdateCheckResult> _evaluateReleaseJson(
    String rawJson, {
    required bool respectSkippedVersion,
  }) async {
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map<String, dynamic>) {
      return const AppUpdateCheckResult.error('更新信息格式异常');
    }
    final tagName = (decoded['tag_name'] as String?)?.trim() ?? '';
    if (tagName.isEmpty || !isNewerVersion(tagName, currentVersion)) {
      return const AppUpdateCheckResult.upToDate();
    }
    final release = AppReleaseInfo.tryFromGitHubJson(decoded);
    if (release == null) {
      return const AppUpdateCheckResult.noApkAsset();
    }
    if (respectSkippedVersion) {
      final skipped = await getSkippedVersion();
      if (skipped != null && skipped == normalizeVersion(release.version)) {
        return AppUpdateCheckResult.skipped(release);
      }
    }
    return AppUpdateCheckResult.updateAvailable(release);
  }

  /// GitHub API 触发 403/429 限流时，改用 Releases 网页 302 跳转解析最新 tag 与 APK 链接。
  Future<AppUpdateCheckResult?> _checkViaWebRedirect({
    required http.Client client,
    required Duration timeout,
    required bool respectCooldown,
    required bool respectSkippedVersion,
  }) async {
    try {
      final req = http.Request('GET', Uri.parse(kLatestReleaseWebUrl))
        ..followRedirects = false
        ..headers['User-Agent'] = 'HealthMate-Android/$currentVersion';
      final streamed = await client.send(req).timeout(timeout);
      final location = streamed.headers['location']?.trim() ?? '';
      await streamed.stream.drain<void>();
      final tagMatch = RegExp(r'/releases/tag/([^/?#]+)').firstMatch(location);
      if (tagMatch == null) return null;

      final tagName = Uri.decodeComponent(tagMatch.group(1)!);
      if (respectCooldown) await markAutoCheckNow();
      if (!isNewerVersion(tagName, currentVersion)) {
        return const AppUpdateCheckResult.upToDate();
      }

      final assetsUri = Uri.parse(
        'https://github.com/illtree/HealthMate/releases/expanded_assets/$tagName',
      );
      final assetsResp = await client
          .get(assetsUri, headers: {'User-Agent': 'HealthMate-Android/$currentVersion'})
          .timeout(timeout);
      if (assetsResp.statusCode != 200) {
        return const AppUpdateCheckResult.noApkAsset();
      }
      final body = utf8.decode(assetsResp.bodyBytes);
      final apkMatch = RegExp(
        r'href="(/illtree/HealthMate/releases/download/[^"]+\.apk)"',
        caseSensitive: false,
      ).firstMatch(body);
      if (apkMatch == null) {
        return const AppUpdateCheckResult.noApkAsset();
      }

      final release = AppReleaseInfo(
        version: _stripVersionPrefix(tagName),
        tagName: tagName,
        releaseNotes: '',
        apkDownloadUrl: 'https://github.com${apkMatch.group(1)!}',
        htmlUrl: 'https://github.com/illtree/HealthMate/releases/tag/$tagName',
      );
      if (respectSkippedVersion) {
        final skipped = await getSkippedVersion();
        if (skipped != null && skipped == normalizeVersion(release.version)) {
          return AppUpdateCheckResult.skipped(release);
        }
      }
      return AppUpdateCheckResult.updateAvailable(release);
    } catch (_) {
      return null;
    }
  }

  /// 流式下载 APK 到临时目录 `healthmate_update.apk`，返回本地文件路径。
  ///
  /// [onProgress] 回调范围为 `0.0 ~ 1.0`（未知总大小时仅在完成时回调 `1.0`）。
  Future<String> downloadApk(
    String downloadUrl, {
    void Function(double progress)? onProgress,
    UpdateCancelToken? cancelToken,
    Duration connectTimeout = const Duration(seconds: 30),
    Duration chunkTimeout = const Duration(seconds: 30),
  }) async {
    final uri = Uri.tryParse(downloadUrl);
    if (uri == null || uri.scheme.toLowerCase() != 'https') {
      throw const AppUpdateException('安装包下载地址无效');
    }

    if (cancelToken?.isCancelled ?? false) {
      throw const UpdateDownloadCancelledException();
    }

    final tempDir = await getTemporaryDirectory();
    final targetPath =
        '${tempDir.path}${Platform.pathSeparator}$kUpdateApkFileName';
    final partPath = '$targetPath.part';
    final targetFile = File(targetPath);
    final partFile = File(partPath);

    if (await partFile.exists()) {
      await partFile.delete();
    }

    final client = http.Client();
    void handleCancel() {
      client.close();
    }

    cancelToken?.addListener(handleCancel);
    IOSink? sink;
    var downloadCompleted = false;

    try {
      final request = http.Request('GET', uri)
        ..followRedirects = true
        ..maxRedirects = 5
        ..headers['User-Agent'] = 'HealthMate-Android/$currentVersion';

      final response = await client.send(request).timeout(connectTimeout);

      if (cancelToken?.isCancelled ?? false) {
        throw const UpdateDownloadCancelledException();
      }

      if (response.statusCode != 200) {
        throw AppUpdateException('下载失败（HTTP ${response.statusCode}）');
      }

      final totalBytes = response.contentLength ?? -1;
      var receivedBytes = 0;
      var lastReportedProgress = -1.0;

      sink = partFile.openWrite(mode: FileMode.writeOnly);

      final stream = response.stream.timeout(chunkTimeout);
      await for (final chunk in stream) {
        if (cancelToken?.isCancelled ?? false) {
          throw const UpdateDownloadCancelledException();
        }
        sink.add(chunk);
        receivedBytes += chunk.length;

        if (totalBytes > 0 && onProgress != null) {
          final progress = (receivedBytes / totalBytes).clamp(0.0, 1.0);
          if (progress - lastReportedProgress >= 0.005 || progress >= 1.0) {
            lastReportedProgress = progress;
            onProgress(progress);
          }
        }
      }

      if (cancelToken?.isCancelled ?? false) {
        throw const UpdateDownloadCancelledException();
      }

      if (receivedBytes == 0) {
        throw const AppUpdateException('下载的安装包为空，请重试');
      }

      if (totalBytes > 0 && receivedBytes != totalBytes) {
        throw const AppUpdateException('安装包下载不完整，请重试');
      }

      await sink.flush();
      await sink.close();
      sink = null;

      if (await targetFile.exists()) {
        await targetFile.delete();
      }
      await partFile.rename(targetPath);

      downloadCompleted = true;
      onProgress?.call(1.0);
      return targetPath;
    } on UpdateDownloadCancelledException {
      rethrow;
    } on AppUpdateException {
      rethrow;
    } on TimeoutException {
      if (cancelToken?.isCancelled ?? false) {
        throw const UpdateDownloadCancelledException();
      }
      throw const AppUpdateException('下载超时，请检查网络后重试');
    } on SocketException {
      if (cancelToken?.isCancelled ?? false) {
        throw const UpdateDownloadCancelledException();
      }
      throw const AppUpdateException('网络中断，请稍后重试');
    } on HandshakeException {
      throw const AppUpdateException('安全连接失败，请检查网络或系统时间');
    } on http.ClientException {
      if (cancelToken?.isCancelled ?? false) {
        throw const UpdateDownloadCancelledException();
      }
      throw const AppUpdateException('下载连接异常，请重试');
    } on FileSystemException {
      throw const AppUpdateException('写入安装包失败，请检查存储空间');
    } finally {
      cancelToken?.removeListener(handleCancel);
      if (sink != null) {
        try {
          await sink.close();
        } catch (_) {}
      }
      client.close();
      if (!downloadCompleted) {
        try {
          if (await partFile.exists()) {
            await partFile.delete();
          }
        } catch (_) {}
      }
    }
  }

  /// 调用 Android 原生通道拉起系统 APK 安装器。
  Future<void> installApk(String filePath) async {
    if (!Platform.isAndroid) {
      throw const AppUpdateException('仅支持在 Android 设备上安装 APK 更新');
    }

    final file = File(filePath);
    if (!await file.exists()) {
      throw const AppUpdateException('安装包不存在，请重新下载');
    }

    try {
      await _channel.invokeMethod<void>(
        'installApk',
        <String, dynamic>{'filePath': filePath},
      );
    } on PlatformException catch (e) {
      throw AppUpdateException(
        e.message?.trim().isNotEmpty == true ? e.message!.trim() : '拉起安装器失败',
        code: e.code,
      );
    } on MissingPluginException {
      throw const AppUpdateException('当前版本未接入原生安装通道');
    }
  }
}

/// 展示版本更新弹窗（自动适配浅色与深色模式）。
Future<void> showAppUpdateDialog(
  BuildContext context,
  AppReleaseInfo release, {
  bool isEnglish = false,
  Future<void> Function(String version)? onSkipVersion,
  AppUpdateService? service,
}) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) => _AppUpdateDialog(
      release: release,
      isEnglish: isEnglish,
      onSkipVersion: onSkipVersion,
      service: service ?? AppUpdateService(),
    ),
  );
}

enum _UpdateDialogPhase {
  idle,
  downloading,
  installing,
  installedPrompt,
  error,
}

class _AppUpdateDialog extends StatefulWidget {
  const _AppUpdateDialog({
    required this.release,
    required this.isEnglish,
    required this.onSkipVersion,
    required this.service,
  });

  final AppReleaseInfo release;
  final bool isEnglish;
  final Future<void> Function(String version)? onSkipVersion;
  final AppUpdateService service;

  @override
  State<_AppUpdateDialog> createState() => _AppUpdateDialogState();
}

class _AppUpdateDialogState extends State<_AppUpdateDialog> {
  _UpdateDialogPhase _phase = _UpdateDialogPhase.idle;
  double _progress = 0.0;
  bool _hasDeterminateProgress = false;
  String? _errorMessage;
  String? _downloadedFilePath;
  bool _isSkipping = false;
  UpdateCancelToken? _cancelToken;

  bool get _en => widget.isEnglish;

  @override
  void dispose() {
    _cancelToken?.cancel();
    super.dispose();
  }

  Future<void> _handleSkip() async {
    if (_isSkipping) return;
    setState(() => _isSkipping = true);

    try {
      final callback = widget.onSkipVersion;
      if (callback != null) {
        await callback(widget.release.version);
      } else {
        await widget.service.skipVersion(widget.release.version);
      }
    } finally {
      if (mounted) {
        Navigator.of(context).pop();
      }
    }
  }

  void _handleCancelDownload() {
    _cancelToken?.cancel();
    _cancelToken = null;
    if (!mounted) return;
    setState(() {
      _phase = _UpdateDialogPhase.idle;
      _progress = 0.0;
      _hasDeterminateProgress = false;
      _errorMessage = null;
    });
  }

  Future<void> _startDownloadAndInstall() async {
    // 若 APK 已下载完成（例如刚从“安装未知应用”设置返回），直接拉起安装
    final existingPath = _downloadedFilePath;
    if (existingPath != null && await File(existingPath).exists()) {
      await _launchInstaller(existingPath);
      return;
    }

    final token = UpdateCancelToken();
    _cancelToken = token;

    setState(() {
      _phase = _UpdateDialogPhase.downloading;
      _progress = 0.0;
      _hasDeterminateProgress = false;
      _errorMessage = null;
    });

    try {
      final filePath = await widget.service.downloadApk(
        widget.release.apkDownloadUrl,
        cancelToken: token,
        onProgress: (value) {
          if (!mounted || token.isCancelled) return;
          setState(() {
            _progress = value.clamp(0.0, 1.0);
            _hasDeterminateProgress = value > 0;
          });
        },
      );

      if (!mounted || token.isCancelled) return;
      _cancelToken = null;
      _downloadedFilePath = filePath;
      await _launchInstaller(filePath);
    } on UpdateDownloadCancelledException {
      if (!mounted) return;
      _cancelToken = null;
      setState(() {
        _phase = _UpdateDialogPhase.idle;
        _progress = 0.0;
        _hasDeterminateProgress = false;
      });
    } on AppUpdateException catch (e) {
      if (!mounted) return;
      _cancelToken = null;
      setState(() {
        _phase = _UpdateDialogPhase.error;
        _errorMessage = _localizeError(e);
      });
    } catch (_) {
      if (!mounted) return;
      _cancelToken = null;
      setState(() {
        _phase = _UpdateDialogPhase.error;
        _errorMessage =
            _en ? 'Download failed. Please try again.' : '下载失败，请稍后重试。';
      });
    }
  }

  Future<void> _launchInstaller(String filePath) async {
    if (!mounted) return;
    setState(() {
      _phase = _UpdateDialogPhase.installing;
      _progress = 1.0;
      _hasDeterminateProgress = true;
      _errorMessage = null;
    });

    try {
      await widget.service.installApk(filePath);
      if (!mounted) return;
      setState(() {
        _phase = _UpdateDialogPhase.installedPrompt;
      });
    } on AppUpdateException catch (e) {
      if (!mounted) return;
      if (e.code == 'FILE_NOT_FOUND') {
        _downloadedFilePath = null;
      }
      setState(() {
        _phase = _UpdateDialogPhase.error;
        _errorMessage = _localizeError(e);
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _phase = _UpdateDialogPhase.error;
        _errorMessage = _en
            ? 'Failed to open installer. Please try again.'
            : '拉起系统安装器失败，请重试。';
      });
    }
  }

  String _localizeError(AppUpdateException error) {
    if (error.code == 'PERMISSION_REQUIRED') {
      return _en
          ? 'Please allow installing unknown apps for HealthMate, then tap "Install Again".'
          : '请先在系统设置中允许安装未知来源应用，然后点击「重新安装」。';
    }
    return error.message;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final maxNotesHeight = MediaQuery.sizeOf(context).height * 0.36;
    final isBusy = _phase == _UpdateDialogPhase.downloading ||
        _phase == _UpdateDialogPhase.installing;

    return PopScope(
      canPop: !isBusy && !_isSkipping,
      child: AlertDialog(
        backgroundColor: colorScheme.surface,
        titlePadding: const EdgeInsets.fromLTRB(24, 24, 24, 12),
        contentPadding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
        actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        title: Row(
          children: [
            Icon(
              Icons.system_update_rounded,
              color: colorScheme.primary,
              size: 26,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                _en ? 'New Version Available' : '发现新版本',
                style: textTheme.titleLarge?.copyWith(
                  color: colorScheme.onSurface,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 260, maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 6,
                children: [
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: colorScheme.primaryContainer,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      'v${widget.release.version}',
                      style: textTheme.labelLarge?.copyWith(
                        color: colorScheme.onPrimaryContainer,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Text(
                    _en
                        ? 'Current: v${widget.service.currentVersion}'
                        : '当前版本：v${widget.service.currentVersion}',
                    style: textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              _buildBodyContent(
                colorScheme: colorScheme,
                textTheme: textTheme,
                maxNotesHeight: maxNotesHeight,
              ),
            ],
          ),
        ),
        actions: _buildActions(colorScheme),
      ),
    );
  }

  Widget _buildBodyContent({
    required ColorScheme colorScheme,
    required TextTheme textTheme,
    required double maxNotesHeight,
  }) {
    switch (_phase) {
      case _UpdateDialogPhase.idle:
        final notes = widget.release.releaseNotes.isNotEmpty
            ? widget.release.releaseNotes
            : (_en ? 'Bug fixes and performance improvements.' : '修复已知问题并提升稳定性。');
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _en ? 'Release Notes' : '更新说明',
              style: textTheme.labelLarge?.copyWith(
                color: colorScheme.onSurface,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              constraints: BoxConstraints(maxHeight: maxNotesHeight),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: colorScheme.outlineVariant,
                ),
              ),
              child: SingleChildScrollView(
                child: SelectableText(
                  notes,
                  style: textTheme.bodyMedium?.copyWith(
                    color: colorScheme.onSurface,
                    height: 1.45,
                  ),
                ),
              ),
            ),
          ],
        );

      case _UpdateDialogPhase.downloading:
        final percent = (_progress * 100).clamp(0, 100).toStringAsFixed(0);
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      _hasDeterminateProgress
                          ? (_en ? 'Downloading update...' : '正在下载更新包...')
                          : (_en ? 'Connecting...' : '正在连接下载服务器...'),
                      style: textTheme.bodyMedium?.copyWith(
                        color: colorScheme.onSurface,
                      ),
                    ),
                  ),
                  if (_hasDeterminateProgress)
                    Text(
                      '$percent%',
                      style: textTheme.titleSmall?.copyWith(
                        color: colorScheme.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              LinearProgressIndicator(
                value: _hasDeterminateProgress ? _progress : null,
                minHeight: 8,
                borderRadius: BorderRadius.circular(4),
                backgroundColor: colorScheme.surfaceContainerHighest,
                color: colorScheme.primary,
              ),
            ],
          ),
        );

      case _UpdateDialogPhase.installing:
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                _en ? 'Opening system installer...' : '下载完成，正在拉起安装器...',
                style: textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onSurface,
                ),
              ),
              const SizedBox(height: 12),
              LinearProgressIndicator(
                value: 1.0,
                minHeight: 8,
                borderRadius: BorderRadius.circular(4),
                backgroundColor: colorScheme.surfaceContainerHighest,
                color: colorScheme.primary,
              ),
            ],
          ),
        );

      case _UpdateDialogPhase.installedPrompt:
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: colorScheme.outlineVariant),
          ),
          child: Text(
            _en
                ? 'The package is ready and the installer has been launched. If it did not appear, tap "Install Again".'
                : '安装包已准备就绪并已调用系统安装器。如果未自动弹出，请点击「重新安装」。',
            style: textTheme.bodyMedium?.copyWith(
              color: colorScheme.onSurface,
              height: 1.45,
            ),
          ),
        );

      case _UpdateDialogPhase.error:
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: colorScheme.errorContainer,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.error_outline_rounded,
                color: colorScheme.onErrorContainer,
                size: 20,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _errorMessage ??
                      (_en ? 'Update failed. Please try again.' : '更新失败，请重试。'),
                  style: textTheme.bodyMedium?.copyWith(
                    color: colorScheme.onErrorContainer,
                    height: 1.4,
                  ),
                ),
              ),
            ],
          ),
        );
    }
  }

  List<Widget> _buildActions(ColorScheme colorScheme) {
    switch (_phase) {
      case _UpdateDialogPhase.idle:
        return [
          TextButton(
            onPressed: _isSkipping ? null : _handleSkip,
            style: TextButton.styleFrom(
              foregroundColor: colorScheme.onSurfaceVariant,
            ),
            child: Text(_en ? 'Skip This Version' : '跳过此版本'),
          ),
          TextButton(
            onPressed: _isSkipping ? null : () => Navigator.of(context).pop(),
            style: TextButton.styleFrom(
              foregroundColor: colorScheme.onSurface,
            ),
            child: Text(_en ? 'Later' : '稍后再说'),
          ),
          FilledButton(
            onPressed: _isSkipping ? null : _startDownloadAndInstall,
            child: Text(_en ? 'Update Now' : '立即更新'),
          ),
        ];

      case _UpdateDialogPhase.downloading:
        return [
          TextButton(
            onPressed: _handleCancelDownload,
            style: TextButton.styleFrom(
              foregroundColor: colorScheme.error,
            ),
            child: Text(_en ? 'Cancel' : '取消下载'),
          ),
        ];

      case _UpdateDialogPhase.installing:
        return [
          TextButton(
            onPressed: null,
            child: Text(_en ? 'Launching...' : '正在打开...'),
          ),
        ];

      case _UpdateDialogPhase.installedPrompt:
        return [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            style: TextButton.styleFrom(
              foregroundColor: colorScheme.onSurfaceVariant,
            ),
            child: Text(_en ? 'Close' : '关闭'),
          ),
          FilledButton(
            onPressed: _startDownloadAndInstall,
            child: Text(_en ? 'Install Again' : '重新安装'),
          ),
        ];

      case _UpdateDialogPhase.error:
        final hasLocalApk = _downloadedFilePath != null;
        return [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            style: TextButton.styleFrom(
              foregroundColor: colorScheme.onSurfaceVariant,
            ),
            child: Text(_en ? 'Later' : '稍后再说'),
          ),
          FilledButton(
            onPressed: _startDownloadAndInstall,
            child: Text(
              hasLocalApk
                  ? (_en ? 'Install Again' : '重新安装')
                  : (_en ? 'Retry' : '重试'),
            ),
          ),
        ];
    }
  }
}
