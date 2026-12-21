import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'api_service.dart';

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

  const AppUpdateInfo({
    required this.latestVersion,
    required this.buildNumber,
    required this.tag,
    required this.releaseNotes,
    required this.mandatory,
    required this.apkUrl,
    required this.directApkUrl,
    required this.repoReleasesUrl,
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
    );
  }

  String get preferredDownloadUrl => apkUrl.isNotEmpty ? apkUrl : directApkUrl;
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
  static const String fallbackVersionName = '1.0.14';
  static const int fallbackBuildNumber = 15;

  /// Holds the latest available update (or `null` when up to date / not checked).
  static final ValueNotifier<AppUpdateInfo?> availableUpdate = ValueNotifier<AppUpdateInfo?>(null);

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
      if (api.baseUrl.isEmpty) {
        await api.initBaseUrl();
      }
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
      final remote = AppUpdateInfo.fromJson(decoded);
      final installed = await getInstalledVersion();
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
            // Keep detailed server proxy message rather than letting a raw GitHub 404 overwrite it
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
