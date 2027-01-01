import 'dart:async';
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

typedef WindowsProcessStarter = Future<Process> Function(
  String executable,
  List<String> arguments, {
  ProcessStartMode mode,
});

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
  final int? minSupportedBuild;
  final String tag;
  final String releaseNotes;
  final bool mandatory;
  final String apkUrl;
  final String directApkUrl;
  final int? apkSizeBytes;
  final String? apkSha256;
  final String windowsUrl;
  final String? windowsVersion;
  final int? windowsBuildNumber;
  final int? windowsSizeBytes;
  final String? windowsSha256;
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
    this.minSupportedBuild,
    required this.tag,
    required this.releaseNotes,
    required this.mandatory,
    required this.apkUrl,
    required this.directApkUrl,
    this.apkSizeBytes,
    this.apkSha256,
    this.windowsUrl = '',
    this.windowsVersion,
    this.windowsBuildNumber,
    this.windowsSizeBytes,
    this.windowsSha256,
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
      minSupportedBuild: int.tryParse((json['min_supported_build'] ?? '').toString()),
      tag: (json['tag'] ?? 'v$latestVer').toString().trim(),
      releaseNotes: (json['release_notes'] ?? '').toString().trim(),
      mandatory: json['mandatory'] == true,
      apkUrl: (json['apk_url'] ?? '').toString().trim(),
      directApkUrl: (json['direct_apk_url'] ?? '').toString().trim(),
      apkSizeBytes: int.tryParse((json['apk_size_bytes'] ?? '').toString()),
      apkSha256: json['apk_sha256']?.toString().trim().toLowerCase(),
      windowsUrl: (json['windows_url'] ?? '').toString().trim(),
      windowsVersion: json['windows_version']?.toString().trim().replaceFirst(RegExp(r'^[vV]'), ''),
      windowsBuildNumber: int.tryParse((json['windows_build_number'] ?? '').toString()),
      windowsSizeBytes: int.tryParse((json['windows_size_bytes'] ?? '').toString()),
      windowsSha256: json['windows_sha256']?.toString().trim().toLowerCase(),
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

  bool isCompatibleWith(int currentBuild) {
    final minB = minSupportedBuild;
    if (minB == null || minB <= 0 || currentBuild <= 0) return true;
    return currentBuild >= minB;
  }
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
  static const String fallbackVersionName = '1.0.28';
  static const int fallbackBuildNumber = 29;

  /// Holds the latest available update (or `null` when up to date / not checked).
  static final ValueNotifier<AppUpdateInfo?> availableUpdate = ValueNotifier<AppUpdateInfo?>(null);

  /// Holds the most recent server metadata fetched by [checkForUpdate] (even when up to date).
  static AppUpdateInfo? lastServerVersion;

  /// Holds the most recently resolved installed client version/build.
  static AppVersionInfo? lastInstalledVersion;

  /// Holds the most recent check error message (cleared on success).
  static String? lastCheckError;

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
    lastInstalledVersion = null;
    lastCheckError = null;
    _unsavedWorkScopes.clear();
  }

  static String formatBytes(int? bytes) {
    if (bytes == null || bytes <= 0) return '';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  static int? _parseBuildFromVersion(String? raw) {
    if (raw == null) return null;
    final plusIdx = raw.indexOf('+');
    if (plusIdx < 0 || plusIdx == raw.length - 1) return null;
    return int.tryParse(raw.substring(plusIdx + 1).trim());
  }

  /// Determines if [remote] represents a newer compatible client build for the active platform.
  static bool hasClientUpdate(
    AppUpdateInfo remote,
    AppVersionInfo installed, {
    bool? isWebOverride,
    TargetPlatform? platformOverride,
  }) {
    if (!remote.isCompatibleWith(installed.versionCode)) {
      return false;
    }
    final isWeb = isWebOverride ?? kIsWeb;
    final platform = platformOverride ?? defaultTargetPlatform;

    if (isWeb) {
      final rawWeb = (remote.webVersion != null && remote.webVersion!.isNotEmpty)
          ? remote.webVersion!
          : remote.latestVersion;
      final webBuild = _parseBuildFromVersion(rawWeb) ?? remote.buildNumber;
      return isNewerVersion(
        latestVersion: rawWeb,
        currentVersion: installed.versionName,
        latestBuild: webBuild,
        currentBuild: installed.versionCode,
      );
    }

    if (platform == TargetPlatform.windows) {
      if (remote.windowsUrl.isEmpty) return false;
      final winVer = (remote.windowsVersion != null && remote.windowsVersion!.isNotEmpty)
          ? remote.windowsVersion!
          : remote.latestVersion;
      final winBuild = (remote.windowsBuildNumber != null && remote.windowsBuildNumber! > 0)
          ? remote.windowsBuildNumber!
          : remote.buildNumber;
      return isNewerVersion(
        latestVersion: winVer,
        currentVersion: installed.versionName,
        latestBuild: winBuild,
        currentBuild: installed.versionCode,
      );
    }

    final androidVer = (remote.androidVersion != null && remote.androidVersion!.isNotEmpty)
        ? remote.androidVersion!
        : remote.latestVersion;
    return isNewerVersion(
      latestVersion: androidVer,
      currentVersion: installed.versionName,
      latestBuild: remote.buildNumber,
      currentBuild: installed.versionCode,
    );
  }

  /// Reloads Flutter Web cleanly after clearing stale service worker caches.
  static Future<bool> applyWebReloadUpdate() async {
    return await reloadWebClientNow();
  }

  static bool _webAutoReloadScheduled = false;

  /// Silently checks `/version.json` with cache-busting headers on Flutter Web.
  /// When a newer frontend build is deployed and no forms have unsaved changes,
  /// triggers an automatic clean reload without showing Android-style Update prompts.
  static Future<bool> checkAndApplyWebAutoUpdateIfNeeded({
    http.Client? client,
    bool? isWebOverride,
    Future<bool> Function()? reloadOverride,
  }) async {
    final isWeb = isWebOverride ?? kIsWeb;
    if (!isWeb || _webAutoReloadScheduled || hasUnsavedWork) return false;
    final httpClient = client ?? http.Client();
    try {
      final webUri = Uri.base.resolve('version.json?cb=${DateTime.now().millisecondsSinceEpoch}');
      final res = await httpClient.get(
        webUri,
        headers: const {
          'Cache-Control': 'no-cache, no-store, must-revalidate',
          'Pragma': 'no-cache',
        },
      ).timeout(const Duration(seconds: 10));
      if (res.statusCode != 200) return false;
      final webJson = jsonDecode(res.body);
      if (webJson is! Map<String, dynamic>) return false;
      final wVer = (webJson['version'] ?? '').toString().trim().replaceFirst(RegExp(r'^[vV]'), '');
      final wBuild = int.tryParse('${webJson['build_number'] ?? ''}');
      if (wVer.isEmpty) return false;
      final installed = await getInstalledVersion();
      final isNewer = isNewerVersion(
        latestVersion: wVer,
        currentVersion: installed.versionName,
        latestBuild: (wBuild != null && wBuild > 0) ? wBuild : null,
        currentBuild: installed.versionCode,
      );
      if (!isNewer || hasUnsavedWork) return false;
      final tag = '$wVer+${wBuild ?? ''}';
      try {
        final prefs = await SharedPreferences.getInstance();
        final lastReloadedTag = prefs.getString('trakly_web_auto_reload_tag');
        if (lastReloadedTag == tag) {
          return false;
        }
        await prefs.setString('trakly_web_auto_reload_tag', tag);
      } catch (_) {}
      _webAutoReloadScheduled = true;
      return await (reloadOverride ?? applyWebReloadUpdate)();
    } catch (_) {
      return false;
    } finally {
      if (client == null) {
        httpClient.close();
      }
    }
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
      const info = AppVersionInfo(
        versionName: fallbackVersionName,
        versionCode: fallbackBuildNumber,
      );
      lastInstalledVersion = info;
      return info;
    }
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>('getInstalledVersion');
      if (res != null) {
        final name = (res['versionName'] ?? fallbackVersionName).toString().trim();
        final codeRaw = res['versionCode'];
        final code = codeRaw is int ? codeRaw : int.tryParse('$codeRaw') ?? fallbackBuildNumber;
        final info = AppVersionInfo(
          versionName: name.isEmpty ? fallbackVersionName : name,
          versionCode: code,
        );
        lastInstalledVersion = info;
        return info;
      }
    } catch (e) {
      debugPrint('[AppUpdateService] getInstalledVersion fallback: $e');
    }
    const fallback = AppVersionInfo(
      versionName: fallbackVersionName,
      versionCode: fallbackBuildNumber,
    );
    lastInstalledVersion = fallback;
    return fallback;
  }

  static Future<int?> getAvailableStorageBytes() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return null;
    try {
      final res = await _channel.invokeMethod<dynamic>('getAvailableStorageBytes');
      if (res is int) return res;
      if (res is num) return res.toInt();
      return int.tryParse('$res');
    } catch (_) {
      return null;
    }
  }

  static Future<bool> canInstallPackages() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return true;
    try {
      final res = await _channel.invokeMethod<bool>('canInstallPackages');
      return res ?? true;
    } catch (_) {
      return true;
    }
  }

  /// Pure-Dart FIPS 180-4 SHA-256 hex digest helper for client package integrity checks.
  static String computeSha256Hex(List<int> bytes) {
    const k = <int>[
      0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
      0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
      0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
      0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
      0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
      0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
      0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
      0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
    ];
    final h = <int>[
      0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
      0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
    ];
    const m32 = 0xFFFFFFFF;
    int rotr(int x, int n) => ((x & m32) >>> n) | ((x << (32 - n)) & m32);

    final bitLen = bytes.length * 8;
    final rem = (bytes.length + 1) % 64;
    final padZeros = rem <= 56 ? (56 - rem) : (120 - rem);
    final padded = Uint8List(bytes.length + 1 + padZeros + 8);
    padded.setAll(0, bytes);
    padded[bytes.length] = 0x80;
    final bd = ByteData.view(padded.buffer);
    bd.setUint32(padded.length - 8, (bitLen ~/ 0x100000000) & m32);
    bd.setUint32(padded.length - 4, bitLen & m32);

    final w = List<int>.filled(64, 0);
    for (var off = 0; off < padded.length; off += 64) {
      for (var i = 0; i < 16; i++) {
        w[i] = bd.getUint32(off + i * 4);
      }
      for (var i = 16; i < 64; i++) {
        final s0 = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ ((w[i - 15] & m32) >>> 3);
        final s1 = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ ((w[i - 2] & m32) >>> 10);
        w[i] = (w[i - 16] + s0 + w[i - 7] + s1) & m32;
      }
      var a = h[0], b = h[1], c = h[2], d = h[3];
      var e = h[4], f = h[5], g = h[6], hh = h[7];
      for (var i = 0; i < 64; i++) {
        final s1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25);
        final ch = (e & f) ^ ((~e) & g);
        final t1 = (hh + s1 + ch + k[i] + w[i]) & m32;
        final s0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22);
        final maj = (a & b) ^ (a & c) ^ (b & c);
        final t2 = (s0 + maj) & m32;
        hh = g; g = f; f = e; e = (d + t1) & m32;
        d = c; c = b; b = a; a = (t1 + t2) & m32;
      }
      h[0] = (h[0] + a) & m32; h[1] = (h[1] + b) & m32;
      h[2] = (h[2] + c) & m32; h[3] = (h[3] + d) & m32;
      h[4] = (h[4] + e) & m32; h[5] = (h[5] + f) & m32;
      h[6] = (h[6] + g) & m32; h[7] = (h[7] + hh) & m32;
    }
    return h.map((v) => v.toRadixString(16).padLeft(8, '0')).join();
  }

  /// Fetches server release metadata (`GET /app/version`) and updates [availableUpdate].
  /// Safe to call silently on startup; never throws.
  static Future<AppUpdateInfo?> checkForUpdate({
    bool force = false,
    http.Client? client,
    bool? isWebOverride,
    TargetPlatform? platformOverride,
  }) async {
    if (!force && _checkedThisSession) {
      return availableUpdate.value;
    }
    _checkedThisSession = true;
    lastCheckError = null;

    final httpClient = client ?? http.Client();
    try {
      final api = ApiService();
      try {
        await api.initBaseUrl();
      } catch (_) {}
      final uri = Uri.parse('${api.baseUrl}/app/version');
      final response = await httpClient.get(uri).timeout(const Duration(seconds: 35));
      if (response.statusCode != 200) {
        lastCheckError = 'Update check failed (HTTP ${response.statusCode}).';
        debugPrint('[AppUpdateService] /app/version HTTP ${response.statusCode}');
        return null;
      }
      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) {
        lastCheckError = 'Invalid update metadata from server.';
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
                  minSupportedBuild: remote.minSupportedBuild,
                  tag: 'v$wVer',
                  releaseNotes: remote.releaseNotes,
                  mandatory: remote.mandatory,
                  apkUrl: remote.apkUrl,
                  directApkUrl: remote.directApkUrl,
                  apkSizeBytes: remote.apkSizeBytes,
                  apkSha256: remote.apkSha256,
                  windowsUrl: remote.windowsUrl,
                  windowsVersion: remote.windowsVersion,
                  windowsBuildNumber: remote.windowsBuildNumber,
                  windowsSizeBytes: remote.windowsSizeBytes,
                  windowsSha256: remote.windowsSha256,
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
      final isWebClient = isWebOverride ?? kIsWeb;
      if (isWebClient) {
        availableUpdate.value = null;
        return null;
      }
      final hasUpdate = hasClientUpdate(
        remote,
        installed,
        isWebOverride: isWebOverride,
        platformOverride: platformOverride,
      );
      availableUpdate.value = hasUpdate ? remote : null;
      return availableUpdate.value;
    } catch (e) {
      lastCheckError = 'Could not reach update server: $e';
      debugPrint('[AppUpdateService] Update check skipped/failed: $e');
      return null;
    } finally {
      if (client == null) {
        httpClient.close();
      }
    }
  }

  /// Streams the APK into app cache storage, verifies package integrity, and triggers Android's installer.
  static Future<ApkInstallResult> downloadAndInstallApk(
    AppUpdateInfo update, {
    required void Function(double? progress, String status) onProgress,
    http.Client? client,
    Directory? cacheDirOverride,
    Future<ApkInstallResult> Function(String filePath)? installerOverride,
    int? availableStorageBytesOverride,
  }) async {
    if (installerOverride == null && (kIsWeb || defaultTargetPlatform != TargetPlatform.android)) {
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

    final freeBytes = availableStorageBytesOverride ?? await getAvailableStorageBytes();
    final requiredMinBytes = (update.apkSizeBytes != null && update.apkSizeBytes! > 0)
        ? update.apkSizeBytes! + (15 * 1024 * 1024)
        : 0;
    if (freeBytes != null && requiredMinBytes > 0 && freeBytes < requiredMinBytes) {
      return ApkInstallResult(
        status: 'ERROR',
        message:
            'Insufficient storage space on device (need ~${formatBytes(requiredMinBytes)} free, '
            'only ${formatBytes(freeBytes)} available).',
      );
    }

    final httpClient = client ?? http.Client();
    String? lastError;

    try {
      final tempDir = cacheDirOverride ?? await getTemporaryDirectory();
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

          final headerSha = (streamed.headers['x-checksum-sha256'] ?? '').trim().toLowerCase();
          final expectedSha = (update.apkSha256 != null && update.apkSha256!.isNotEmpty)
              ? update.apkSha256!.toLowerCase()
              : headerSha;
          final headerLen = streamed.contentLength ?? 0;
          final totalBytes = headerLen > 0 ? headerLen : (update.apkSizeBytes ?? 0);

          var received = 0;
          final sink = outFile.openWrite();
          try {
            await for (final chunk in streamed.stream.timeout(const Duration(seconds: 45))) {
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

          onProgress(1.0, 'Verifying package integrity...');
          final fileBytes = await outFile.readAsBytes();
          if (update.apkSizeBytes != null &&
              update.apkSizeBytes! > 0 &&
              fileBytes.length != update.apkSizeBytes) {
            await outFile.delete();
            lastError =
                'Downloaded APK size mismatch (expected ${update.apkSizeBytes} bytes, got ${fileBytes.length}).';
            continue;
          }
          if (fileBytes.length < 4 ||
              fileBytes[0] != 0x50 ||
              fileBytes[1] != 0x4B ||
              fileBytes[2] != 0x03 ||
              fileBytes[3] != 0x04) {
            await outFile.delete();
            lastError = 'Downloaded file is not a valid Android APK package.';
            continue;
          }
          if (expectedSha.isNotEmpty) {
            final actualSha = computeSha256Hex(fileBytes);
            if (actualSha != expectedSha) {
              await outFile.delete();
              lastError = 'APK integrity checksum verification failed.';
              continue;
            }
          }

          onProgress(1.0, 'Launching Android installer...');
          if (installerOverride != null) {
            return await installerOverride(outPath);
          }
          return await installDownloadedApk(outPath);
        } on FileSystemException catch (fse) {
          if (await outFile.exists()) {
            try { await outFile.delete(); } catch (_) {}
          }
          lastError = 'Storage error saving APK (check free device space): ${fse.message}';
        } on TimeoutException {
          if (await outFile.exists()) {
            try { await outFile.delete(); } catch (_) {}
          }
          lastError = 'Download timed out while connecting to update server.';
        } catch (e) {
          if (await outFile.exists()) {
            try { await outFile.delete(); } catch (_) {}
          }
          lastError = 'Download interrupted: $e';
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

  /// Downloads, verifies, and runs a Windows installer/archive update, then exits safely so files can update.
  static Future<ApkInstallResult> downloadAndInstallWindowsUpdate(
    AppUpdateInfo update, {
    required void Function(double? progress, String status) onProgress,
    http.Client? client,
    Directory? cacheDirOverride,
    WindowsProcessStarter? processStarterOverride,
    VoidCallback? onBeforeExit,
  }) async {
    if (update.windowsUrl.isEmpty) {
      return const ApkInstallResult(
        status: 'NO_URL',
        message: 'No Windows update package is published on the Hostinger server.',
      );
    }
    final httpClient = client ?? http.Client();
    File? outFile;
    try {
      final tempDir = cacheDirOverride ?? await getTemporaryDirectory();
      final uri = Uri.parse(update.windowsUrl);
      final rawExt = p.extension(uri.path).toLowerCase();
      final ext = (rawExt == '.msix' || rawExt == '.zip' || rawExt == '.exe') ? rawExt : '.exe';
      final safeTag = update.tag.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
      final outPath = p.join(tempDir.path, 'ssms_win_update_$safeTag$ext');
      outFile = File(outPath);
      if (await outFile.exists()) {
        await outFile.delete();
      }

      onProgress(null, 'Connecting to update server...');
      final streamed = await httpClient.send(http.Request('GET', uri)).timeout(const Duration(seconds: 45));
      if (streamed.statusCode != 200) {
        return ApkInstallResult(
          status: 'ERROR',
          message: 'Windows update download failed (HTTP ${streamed.statusCode}).',
        );
      }

      final contentType = (streamed.headers['content-type'] ?? '').toLowerCase();
      if (contentType.contains('text/html') || contentType.contains('application/json')) {
        return ApkInstallResult(
          status: 'ERROR',
          message: 'Server returned invalid Windows installer response ($contentType).',
        );
      }

      final headerSha = (streamed.headers['x-checksum-sha256'] ?? '').trim().toLowerCase();
      final expectedSha = (update.windowsSha256 != null && update.windowsSha256!.isNotEmpty)
          ? update.windowsSha256!.toLowerCase()
          : headerSha;
      final totalBytes = (streamed.contentLength ?? 0) > 0
          ? streamed.contentLength!
          : (update.windowsSizeBytes ?? 0);

      var received = 0;
      final sink = outFile.openWrite();
      try {
        await for (final chunk in streamed.stream.timeout(const Duration(seconds: 45))) {
          sink.add(chunk);
          received += chunk.length;
          if (totalBytes > 0) {
            onProgress(
              (received / totalBytes).clamp(0.0, 1.0),
              'Downloading ${(received / (1024 * 1024)).toStringAsFixed(1)} MB / ${(totalBytes / (1024 * 1024)).toStringAsFixed(1)} MB...',
            );
          } else {
            onProgress(null, 'Downloading ${(received / (1024 * 1024)).toStringAsFixed(1)} MB...');
          }
        }
        await sink.flush();
      } finally {
        await sink.close();
      }

      onProgress(1.0, 'Verifying Windows update integrity...');
      final bytes = await outFile.readAsBytes();
      if (bytes.isEmpty) {
        await outFile.delete();
        return const ApkInstallResult(status: 'ERROR', message: 'Downloaded Windows update is empty.');
      }
      if (update.windowsSizeBytes != null &&
          update.windowsSizeBytes! > 0 &&
          bytes.length != update.windowsSizeBytes) {
        await outFile.delete();
        return ApkInstallResult(
          status: 'ERROR',
          message: 'Windows update size mismatch (expected ${update.windowsSizeBytes}, got ${bytes.length}).',
        );
      }
      if (expectedSha.isNotEmpty) {
        final actual = computeSha256Hex(bytes);
        if (actual != expectedSha) {
          await outFile.delete();
          return const ApkInstallResult(status: 'ERROR', message: 'Windows update checksum verification failed.');
        }
      }

      onProgress(1.0, 'Installing update and restarting...');
      final starter = processStarterOverride ?? Process.start;
      if (ext == '.exe') {
        await starter(outPath, ['/SILENT', '/CLOSEAPPLICATIONS', '/RESTARTAPPLICATIONS'], mode: ProcessStartMode.detached);
      } else if (ext == '.msix') {
        await starter('powershell', ['-NoProfile', '-Command', 'Add-AppxPackage -Path "$outPath"'], mode: ProcessStartMode.detached);
      } else {
        final appDir = p.dirname(Platform.resolvedExecutable);
        final exeName = p.basename(Platform.resolvedExecutable);
        final psScript = File(p.join(tempDir.path, 'ssms_apply_update_$safeTag.ps1'));
        await psScript.writeAsString(
          'Start-Sleep -Seconds 2\n'
          'Expand-Archive -LiteralPath "$outPath" -DestinationPath "$appDir" -Force\n'
          'Start-Process -FilePath "${p.join(appDir, exeName)}"\n',
        );
        await starter('powershell', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', psScript.path], mode: ProcessStartMode.detached);
      }
      (onBeforeExit ?? () => exit(0))();
      return ApkInstallResult(status: 'LAUNCHED', filePath: outPath);
    } on FileSystemException catch (fse) {
      if (outFile != null && await outFile.exists()) {
        try { await outFile.delete(); } catch (_) {}
      }
      return ApkInstallResult(status: 'ERROR', message: 'Storage error saving Windows update: ${fse.message}');
    } catch (e) {
      if (outFile != null && await outFile.exists()) {
        try { await outFile.delete(); } catch (_) {}
      }
      return ApkInstallResult(status: 'ERROR', message: 'Windows update failed: $e');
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
          message: 'Please allow "Install unknown apps" for Trakly, then tap Install APK again.',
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
