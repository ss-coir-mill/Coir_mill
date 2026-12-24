import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api_service.dart';
import '../utils/web_reload_stub.dart'
    if (dart.library.js_interop) '../utils/web_reload_web.dart';

class AppVersionInfo {
  final String versionName;
  final int versionCode;

  const AppVersionInfo({
    required this.versionName,
    required this.versionCode,
  });
}

class AppUpdateInfo {
  final String latestVersion;
  final int buildNumber;
  final String tag;
  final String releaseNotes;
  final bool mandatory;
  final String apkUrl;
  final String directApkUrl;
  final String repoReleasesUrl;
  final String? backendVersion;
  final String? webVersion;
  final String? androidVersion;
  final bool vpsUpdaterConfigured;
  final String? lastUpdatedAt;
  final List<String> affectedComponents;

  const AppUpdateInfo({
    required this.latestVersion,
    required this.buildNumber,
    required this.tag,
    required this.releaseNotes,
    required this.mandatory,
    required this.apkUrl,
    required this.directApkUrl,
    required this.repoReleasesUrl,
    this.backendVersion,
    this.webVersion,
    this.androidVersion,
    this.vpsUpdaterConfigured = false,
    this.lastUpdatedAt,
    this.affectedComponents = const [],
  });

  factory AppUpdateInfo.fromJson(Map<String, dynamic> json) {
    final latestVer = (json['latest_version'] ?? '1.0.8').toString().trim().replaceFirst(RegExp(r'^[vV]'), '');
    return AppUpdateInfo(
      latestVersion: latestVer,
      buildNumber: int.tryParse((json['build_number'] ?? '1').toString()) ?? 1,
      tag: (json['tag'] ?? 'v$latestVer').toString().trim(),
      releaseNotes: (json['release_notes'] ?? '').toString().trim(),
      mandatory: json['mandatory'] == true,
      apkUrl: (json['apk_url'] ?? '').toString().trim(),
      directApkUrl: (json['direct_apk_url'] ?? '').toString().trim(),
      repoReleasesUrl: (json['repo_releases_url'] ?? '').toString().trim(),
      backendVersion: json['backend_version']?.toString().trim(),
      webVersion: json['web_version']?.toString().trim(),
      androidVersion: json['android_version']?.toString().trim(),
      vpsUpdaterConfigured: json['vps_updater_configured'] == true,
      lastUpdatedAt: json['last_updated_at']?.toString().trim(),
      affectedComponents: (json['affected_components'] is List)
          ? (json['affected_components'] as List).map((e) => e.toString()).toList()
          : const [],
    );
  }

  String get preferredDownloadUrl => apkUrl.isNotEmpty ? apkUrl : directApkUrl;
}

class VpsUpdateStatus {
  final String installedVersion;
  final String latestVersion;
  final String backendVersion;
  final String webVersion;
  final String androidVersion;
  final String tag;
  final String releaseNotes;
  final String? currentCommit;
  final String? latestCommitSha;
  final String? latestCommitMessage;
  final String updateSource;
  final List<String> stagedReleases;
  final bool localApkAvailable;
  final bool updateAvailable;
  final bool vpsUpdaterConfigured;
  final bool isDeploying;
  final String deploymentStatus;
  final String lastMessage;
  final String? lastUpdatedAt;
  final bool backupAvailable;
  final bool rollbackAvailable;
  final bool? rollbackVerified;
  final String? latestSnapshotId;
  final List<String> snapshots;
  final List<String> affectedComponents;

  const VpsUpdateStatus({
    required this.installedVersion,
    required this.latestVersion,
    required this.backendVersion,
    required this.webVersion,
    required this.androidVersion,
    required this.tag,
    required this.releaseNotes,
    this.currentCommit,
    this.latestCommitSha,
    this.latestCommitMessage,
    this.updateSource = 'hostinger_local',
    this.stagedReleases = const [],
    this.localApkAvailable = false,
    required this.updateAvailable,
    required this.vpsUpdaterConfigured,
    required this.isDeploying,
    required this.deploymentStatus,
    required this.lastMessage,
    this.lastUpdatedAt,
    required this.backupAvailable,
    required this.rollbackAvailable,
    this.rollbackVerified,
    this.latestSnapshotId,
    this.snapshots = const [],
    this.affectedComponents = const [],
  });

  factory VpsUpdateStatus.fromJson(Map<String, dynamic> json) {
    return VpsUpdateStatus(
      installedVersion: (json['installed_version'] ?? '').toString(),
      latestVersion: (json['latest_version'] ?? '').toString(),
      backendVersion: (json['backend_version'] ?? '').toString(),
      webVersion: (json['web_version'] ?? '').toString(),
      androidVersion: (json['android_version'] ?? '').toString(),
      tag: (json['tag'] ?? '').toString(),
      releaseNotes: (json['release_notes'] ?? '').toString(),
      currentCommit: json['current_commit']?.toString(),
      latestCommitSha: json['latest_commit_sha']?.toString(),
      latestCommitMessage: json['latest_commit_message']?.toString(),
      updateSource: (json['update_source'] ?? 'hostinger_local').toString(),
      stagedReleases: (json['staged_releases'] is List)
          ? (json['staged_releases'] as List).map((e) => e.toString()).toList()
          : const [],
      localApkAvailable: json['local_apk_available'] == true,
      updateAvailable: json['update_available'] == true,
      vpsUpdaterConfigured: json['vps_updater_configured'] == true,
      isDeploying: json['is_deploying'] == true,
      deploymentStatus: (json['deployment_status'] ?? 'idle').toString(),
      lastMessage: (json['last_message'] ?? '').toString(),
      lastUpdatedAt: json['last_updated_at']?.toString(),
      backupAvailable: json['backup_available'] == true,
      rollbackAvailable: json['rollback_available'] == true,
      rollbackVerified: json['rollback_verified'] is bool ? json['rollback_verified'] as bool : null,
      latestSnapshotId: json['latest_snapshot_id']?.toString(),
      snapshots: (json['snapshots'] is List)
          ? (json['snapshots'] as List).map((e) => e.toString()).toList()
          : const [],
      affectedComponents: (json['affected_components'] is List)
          ? (json['affected_components'] as List).map((e) => e.toString()).toList()
          : const [],
    );
  }
}

class VpsHistoryEntry {
  final int id;
  final String action;
  final String entityId;
  final String details;
  final String? timestamp;

  const VpsHistoryEntry({
    required this.id,
    required this.action,
    required this.entityId,
    required this.details,
    this.timestamp,
  });

  factory VpsHistoryEntry.fromJson(Map<String, dynamic> json) {
    return VpsHistoryEntry(
      id: int.tryParse((json['id'] ?? '0').toString()) ?? 0,
      action: (json['action'] ?? '').toString(),
      entityId: (json['entity_id'] ?? '').toString(),
      details: (json['details'] ?? '').toString(),
      timestamp: json['timestamp']?.toString(),
    );
  }
}

class VpsActionResult {
  final bool success;
  final bool started;
  final String message;

  const VpsActionResult({
    required this.success,
    this.started = false,
    required this.message,
  });
}

class ApkInstallResult {
  final String status; // 'LAUNCHED' | 'PERMISSION_REQUIRED' | 'UNSUPPORTED_PLATFORM' | 'NO_URL' | 'ERROR'
  final String? filePath;
  final String? message;

  const ApkInstallResult({
    required this.status,
    this.filePath,
    this.message,
  });
}

class AppUpdateService {
  static const MethodChannel _channel = MethodChannel('com.ssms.accountmanager/app_updater');
  static const String fallbackVersionName = '1.0.15';
  static const int fallbackBuildNumber = 16;

  /// Holds the latest available update (or `null` when up to date / not checked).
  static final ValueNotifier<AppUpdateInfo?> availableUpdate = ValueNotifier<AppUpdateInfo?>(null);

  /// Holds the most recent server metadata fetched by [checkForUpdate] (even when up to date).
  static AppUpdateInfo? lastServerVersion;

  static final Set<String> _unsavedWorkScopes = <String>{};

  static bool get hasUnsavedWork => _unsavedWorkScopes.isNotEmpty;
  static List<String> get activeUnsavedScopes => List<String>.unmodifiable(_unsavedWorkScopes);

  static void registerUnsavedWork(String scope) {
    final clean = scope.trim();
    if (clean.isNotEmpty) _unsavedWorkScopes.add(clean);
  }

  static void unregisterUnsavedWork(String scope) {
    _unsavedWorkScopes.remove(scope.trim());
  }

  static bool _checkedThisSession = false;
  static bool _promptedThisSession = false;

  static bool get hasCheckedThisSession => _checkedThisSession;
  static bool get hasPromptedThisSession => _promptedThisSession;

  static void markPromptedThisSession() {
    _promptedThisSession = true;
  }

  @visibleForTesting
  static void resetSessionForTest() {
    _checkedThisSession = false;
    _promptedThisSession = false;
    availableUpdate.value = null;
    lastServerVersion = null;
    _unsavedWorkScopes.clear();
  }

  /// Reloads Flutter Web cleanly after clearing stale service worker caches.
  static Future<bool> applyWebReloadUpdate() async {
    return await reloadWebClientNow();
  }

  /// Parses dotted semantic version numbers (e.g. `1.0.8` -> `[1, 0, 8]`).
  static List<int> _parseSemverParts(String version) {
    final clean = version.trim().replaceFirst(RegExp(r'^[vV]'), '').split(RegExp(r'[+-]')).first;
    if (clean.isEmpty) return const [0];
    return clean.split('.').map((seg) => int.tryParse(seg.trim()) ?? 0).toList();
  }

  /// Returns true when remote [latestVersion]/[latestBuild] is strictly newer than
  /// [currentVersion]/[currentBuild].
  static bool isNewerVersion({
    required String latestVersion,
    required String currentVersion,
    int? latestBuild,
    int? currentBuild,
  }) {
    final latestParts = _parseSemverParts(latestVersion);
    final currentParts = _parseSemverParts(currentVersion);
    final maxLen = latestParts.length > currentParts.length ? latestParts.length : currentParts.length;

    for (var i = 0; i < maxLen; i++) {
      final l = i < latestParts.length ? latestParts[i] : 0;
      final c = i < currentParts.length ? currentParts[i] : 0;
      if (l > c) return true;
      if (l < c) return false;
    }

    if (latestBuild != null && currentBuild != null && latestBuild > 0 && currentBuild > 0) {
      return latestBuild > currentBuild;
    }
    return false;
  }

  /// Reads the running APK's version name & code from Android PackageManager.
  static Future<AppVersionInfo> getInstalledVersion() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return const AppVersionInfo(
        versionName: fallbackVersionName,
        versionCode: fallbackBuildNumber,
      );
    }
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>('getInstalledVersion');
      if (res != null) {
        final name = (res['versionName'] ?? fallbackVersionName).toString().trim();
        final codeRaw = res['versionCode'];
        final code = codeRaw is int ? codeRaw : int.tryParse('$codeRaw') ?? fallbackBuildNumber;
        return AppVersionInfo(
          versionName: name.isEmpty ? fallbackVersionName : name,
          versionCode: code,
        );
      }
    } catch (e) {
      debugPrint('[AppUpdateService] getInstalledVersion fallback: $e');
    }
    return const AppVersionInfo(
      versionName: fallbackVersionName,
      versionCode: fallbackBuildNumber,
    );
  }

  /// Fetches server release metadata (`GET /app/version`) and updates [availableUpdate].
  /// Safe to call silently on startup; never throws.
  static Future<AppUpdateInfo?> checkForUpdate({
    bool force = false,
    http.Client? client,
  }) async {
    if (!force && _checkedThisSession) {
      return availableUpdate.value;
    }
    _checkedThisSession = true;

    final httpClient = client ?? http.Client();
    try {
      final api = ApiService();
      try {
        await api.initBaseUrl();
      } catch (_) {}
      final uri = Uri.parse('${api.baseUrl}/app/version');
      final response = await httpClient.get(uri).timeout(const Duration(seconds: 35));
      if (response.statusCode != 200) {
        debugPrint('[AppUpdateService] /app/version HTTP ${response.statusCode}');
        return null;
      }
      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) {
        return null;
      }
      var remote = AppUpdateInfo.fromJson(decoded);
      final installed = await getInstalledVersion();

      // On Flutter Web, also inspect the live Nginx-served /version.json so hotfix web rebuilds are detected immediately.
      if (kIsWeb && client == null) {
        try {
          final webUri = Uri.base.resolve('version.json?cb=${DateTime.now().millisecondsSinceEpoch}');
          final webResp = await httpClient.get(webUri).timeout(const Duration(seconds: 10));
          if (webResp.statusCode == 200) {
            final webJson = jsonDecode(webResp.body);
            if (webJson is Map<String, dynamic>) {
              final wVer = (webJson['version'] ?? '').toString().trim().replaceFirst(RegExp(r'^[vV]'), '');
              final wBuild = int.tryParse('${webJson['build_number'] ?? ''}') ?? 0;
              if (wVer.isNotEmpty &&
                  isNewerVersion(
                    latestVersion: wVer,
                    currentVersion: remote.latestVersion,
                    latestBuild: wBuild > 0 ? wBuild : null,
                    currentBuild: remote.buildNumber,
                  )) {
                remote = AppUpdateInfo(
                  latestVersion: wVer,
                  buildNumber: wBuild > 0 ? wBuild : remote.buildNumber,
                  tag: 'v$wVer',
                  releaseNotes: remote.releaseNotes,
                  mandatory: remote.mandatory,
                  apkUrl: remote.apkUrl,
                  directApkUrl: remote.directApkUrl,
                  repoReleasesUrl: remote.repoReleasesUrl,
                  backendVersion: remote.backendVersion,
                  webVersion: wBuild > 0 ? '$wVer+$wBuild' : wVer,
                  androidVersion: remote.androidVersion,
                  vpsUpdaterConfigured: remote.vpsUpdaterConfigured,
                  lastUpdatedAt: remote.lastUpdatedAt,
                  affectedComponents: remote.affectedComponents,
                );
              }
            }
          }
        } catch (_) {}
      }

      lastServerVersion = remote;
      final hasUpdate = isNewerVersion(
        latestVersion: remote.latestVersion,
        currentVersion: installed.versionName,
        latestBuild: remote.buildNumber,
        currentBuild: installed.versionCode,
      );
      availableUpdate.value = hasUpdate ? remote : null;
      return availableUpdate.value;
    } catch (e) {
      debugPrint('[AppUpdateService] Update check skipped/failed: $e');
      return null;
    } finally {
      if (client == null) {
        httpClient.close();
      }
    }
  }

  /// Streams the APK into app cache storage and triggers Android's package installer.
  static Future<ApkInstallResult> downloadAndInstallApk(
    AppUpdateInfo update, {
    required void Function(double? progress, String status) onProgress,
    http.Client? client,
  }) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return const ApkInstallResult(
        status: 'UNSUPPORTED_PLATFORM',
        message: 'In-app APK installation is only available on Android devices.',
      );
    }

    final candidates = <String>[
      if (update.apkUrl.isNotEmpty) update.apkUrl,
      if (update.directApkUrl.isNotEmpty && update.directApkUrl != update.apkUrl) update.directApkUrl,
    ];
    if (candidates.isEmpty) {
      return const ApkInstallResult(
        status: 'NO_URL',
        message: 'No APK download URL is configured on the server.',
      );
    }

    final httpClient = client ?? http.Client();
    String? lastError;

    try {
      final tempDir = await getTemporaryDirectory();
      final safeTag = update.tag.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
      final outPath = p.join(tempDir.path, 'ssms_update_$safeTag.apk');
      final outFile = File(outPath);

      for (final url in candidates) {
        try {
          onProgress(null, 'Connecting to update server...');
          final req = http.Request('GET', Uri.parse(url));
          final streamed = await httpClient.send(req).timeout(const Duration(seconds: 45));

          if (streamed.statusCode != 200) {
            final errBody = await streamed.stream.bytesToString();
            String serverMsg = 'HTTP ${streamed.statusCode}';
            try {
              final parsed = jsonDecode(errBody);
              if (parsed is Map && parsed['detail'] != null) {
                serverMsg = parsed['detail'].toString();
              }
            } catch (_) {}
            // Keep detailed server proxy message rather than letting a raw HTTP 404 overwrite it
            if (lastError == null || lastError.startsWith('HTTP ')) {
              lastError = serverMsg;
            }
            continue;
          }

          final contentType = (streamed.headers['content-type'] ?? '').toLowerCase();
          if (contentType.contains('text/html') || contentType.contains('application/json')) {
            lastError = 'Server returned non-APK response ($contentType).';
            continue;
          }

          if (await outFile.exists()) {
            await outFile.delete();
          }

          final totalBytes = streamed.contentLength ?? 0;
          var received = 0;
          final sink = outFile.openWrite();
          try {
            await for (final chunk in streamed.stream) {
              sink.add(chunk);
              received += chunk.length;
              if (totalBytes > 0) {
                final pct = (received / totalBytes).clamp(0.0, 1.0);
                final mbDone = (received / (1024 * 1024)).toStringAsFixed(1);
                final mbTotal = (totalBytes / (1024 * 1024)).toStringAsFixed(1);
                onProgress(pct, 'Downloading $mbDone MB / $mbTotal MB...');
              } else {
                final mbDone = (received / (1024 * 1024)).toStringAsFixed(1);
                onProgress(null, 'Downloading $mbDone MB...');
              }
            }
            await sink.flush();
          } finally {
            await sink.close();
          }

          if (!await outFile.exists() || await outFile.length() == 0) {
            lastError = 'Downloaded APK file is empty.';
            continue;
          }

          onProgress(1.0, 'Opening Android installer...');
          return await installDownloadedApk(outPath);
        } catch (e) {
          lastError = e.toString();
        }
      }

      return ApkInstallResult(
        status: 'ERROR',
        message: lastError ?? 'Failed to download APK.',
      );
    } finally {
      if (client == null) {
        httpClient.close();
      }
    }
  }

  static Future<Map<String, String>> _authHeaders() async {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString('jwt_token') ?? '';
    return {
      'Content-Type': 'application/json',
      if (token.isNotEmpty) 'Authorization': 'Bearer $token',
    };
  }

  static Future<VpsUpdateStatus?> fetchVpsStatus({http.Client? client}) async {
    final httpClient = client ?? http.Client();
    try {
      final baseUrl = await ApiService.resolveBaseUrl();
      final headers = await _authHeaders();
      final res = await httpClient
          .get(Uri.parse('$baseUrl/app/vps-status'), headers: headers)
          .timeout(const Duration(seconds: 20));
      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body);
        if (decoded is Map<String, dynamic>) {
          return VpsUpdateStatus.fromJson(decoded);
        }
      }
    } catch (e) {
      debugPrint('[AppUpdateService] fetchVpsStatus notice: $e');
    } finally {
      if (client == null) {
        httpClient.close();
      }
    }
    return null;
  }

  static Future<List<VpsHistoryEntry>> fetchVpsHistory({http.Client? client}) async {
    final httpClient = client ?? http.Client();
    try {
      final baseUrl = await ApiService.resolveBaseUrl();
      final headers = await _authHeaders();
      final res = await httpClient
          .get(Uri.parse('$baseUrl/app/vps-history'), headers: headers)
          .timeout(const Duration(seconds: 20));
      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body);
        if (decoded is List) {
          return decoded
              .whereType<Map>()
              .map((e) => VpsHistoryEntry.fromJson(Map<String, dynamic>.from(e)))
              .toList();
        }
      }
    } catch (e) {
      debugPrint('[AppUpdateService] fetchVpsHistory notice: $e');
    } finally {
      if (client == null) {
        httpClient.close();
      }
    }
    return const [];
  }

  static Future<VpsActionResult> triggerVpsUpdate({
    String targetRef = 'local',
    http.Client? client,
  }) async {
    final httpClient = client ?? http.Client();
    try {
      final baseUrl = await ApiService.resolveBaseUrl();
      final headers = await _authHeaders();
      final res = await httpClient
          .post(
            Uri.parse('$baseUrl/app/vps-update'),
            headers: headers,
            body: jsonEncode({'target_ref': targetRef}),
          )
          .timeout(const Duration(seconds: 30));
      final body = _safeDecodeMap(res.body);
      if (res.statusCode == 200 || res.statusCode == 202) {
        return VpsActionResult(
          success: true,
          started: body['started'] == true,
          message: (body['message'] ?? 'VPS update started.').toString(),
        );
      }
      return VpsActionResult(
        success: false,
        message: (body['detail'] ?? body['message'] ?? 'HTTP ${res.statusCode}').toString(),
      );
    } catch (e) {
      return VpsActionResult(success: false, message: 'Update request failed: $e');
    } finally {
      if (client == null) {
        httpClient.close();
      }
    }
  }

  static Future<VpsActionResult> triggerVpsRollback({
    String snapshotId = 'latest',
    http.Client? client,
  }) async {
    final httpClient = client ?? http.Client();
    try {
      final baseUrl = await ApiService.resolveBaseUrl();
      final headers = await _authHeaders();
      final res = await httpClient
          .post(
            Uri.parse('$baseUrl/app/vps-rollback'),
            headers: headers,
            body: jsonEncode({'snapshot_id': snapshotId}),
          )
          .timeout(const Duration(seconds: 30));
      final body = _safeDecodeMap(res.body);
      if (res.statusCode == 200 || res.statusCode == 202) {
        return VpsActionResult(
          success: true,
          started: body['started'] == true,
          message: (body['message'] ?? 'Rollback started.').toString(),
        );
      }
      return VpsActionResult(
        success: false,
        message: (body['detail'] ?? body['message'] ?? 'HTTP ${res.statusCode}').toString(),
      );
    } catch (e) {
      return VpsActionResult(success: false, message: 'Rollback request failed: $e');
    } finally {
      if (client == null) {
        httpClient.close();
      }
    }
  }

  static Map<String, dynamic> _safeDecodeMap(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return Map<String, dynamic>.from(decoded);
      }
    } catch (_) {}
    return const {};
  }

  /// Launches the Android package installer for an already-downloaded [filePath].
  static Future<ApkInstallResult> installDownloadedApk(String filePath) async {
    try {
      final result = await _channel.invokeMethod<String>('installApk', {'path': filePath});
      final status = result ?? 'LAUNCHED';
      if (status == 'PERMISSION_REQUIRED') {
        return ApkInstallResult(
          status: status,
          filePath: filePath,
          message: 'Please allow "Install unknown apps" for SSMS Account Manager, then tap Install APK again.',
        );
      }
      return ApkInstallResult(status: status, filePath: filePath);
    } on PlatformException catch (e) {
      return ApkInstallResult(
        status: 'ERROR',
        filePath: filePath,
        message: e.message ?? e.code,
      );
    } catch (e) {
      return ApkInstallResult(
        status: 'ERROR',
        filePath: filePath,
        message: e.toString(),
      );
    }
  }
}
