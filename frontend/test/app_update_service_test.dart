import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:frontend/services/app_update_service.dart';
import 'package:frontend/widgets/app_update_dialog.dart';

void main() {
  setUp(() {
    AppUpdateService.resetSessionForTest();
  });

  group('AppUpdateService.isNewerVersion & compatibility', () {
    test('detects newer semver and build numbers accurately', () {
      expect(
        AppUpdateService.isNewerVersion(latestVersion: '1.0.9', currentVersion: '1.0.8'),
        isTrue,
      );
      expect(
        AppUpdateService.isNewerVersion(latestVersion: 'v1.1.0', currentVersion: '1.0.9'),
        isTrue,
      );
      expect(
        AppUpdateService.isNewerVersion(
          latestVersion: '1.0.8',
          currentVersion: '1.0.8',
          latestBuild: 10,
          currentBuild: 9,
        ),
        isTrue,
      );
      expect(
        AppUpdateService.isNewerVersion(
          latestVersion: '1.0.8',
          currentVersion: '1.0.8',
          latestBuild: 9,
          currentBuild: 9,
        ),
        isFalse,
      );
      expect(
        AppUpdateService.isNewerVersion(latestVersion: '1.0.7', currentVersion: '1.0.8'),
        isFalse,
      );
    });

    test('computes deterministic SHA-256 and detects platform-specific availability', () {
      expect(
        AppUpdateService.computeSha256Hex(utf8.encode('abc')),
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
      );

      const androidOnly = AppUpdateInfo(
        latestVersion: '1.0.17',
        buildNumber: 18,
        tag: 'v1.0.17',
        releaseNotes: 'Android build',
        mandatory: false,
        apkUrl: 'https://api.am.veininfotech.com/app/download-apk',
        directApkUrl: '',
        repoReleasesUrl: '',
      );
      const oldInstalled = AppVersionInfo(versionName: '1.0.16', versionCode: 17);
      // Android sees update
      expect(
        AppUpdateService.hasClientUpdate(
          androidOnly,
          oldInstalled,
          isWebOverride: false,
          platformOverride: TargetPlatform.android,
        ),
        isTrue,
      );
      // Windows does NOT offer update if no Windows installer URL exists
      expect(
        AppUpdateService.hasClientUpdate(
          androidOnly,
          oldInstalled,
          isWebOverride: false,
          platformOverride: TargetPlatform.windows,
        ),
        isFalse,
      );
      // Web does NOT falsely show update when already matching latest webVersion
      expect(
        AppUpdateService.hasClientUpdate(
          androidOnly,
          const AppVersionInfo(versionName: '1.0.17', versionCode: 18),
          isWebOverride: true,
          platformOverride: TargetPlatform.android,
        ),
        isFalse,
      );
    });
  });

  group('AppUpdateService.checkForUpdate', () {
    test('populates availableUpdate when remote release is newer', () async {
      final mockClient = MockClient((request) async {
        expect(request.url.path, endsWith('/app/version'));
        return http.Response(
          jsonEncode({
            'latest_version': '9.9.9',
            'build_number': 999,
            'tag': 'v9.9.9',
            'release_notes': 'Auto-updater improvements',
            'mandatory': false,
            'apk_url': 'https://api.am.veininfotech.com/app/download-apk',
            'apk_size_bytes': 29123456,
            'repo_releases_url': 'https://am.veininfotech.com',
          }),
          200,
        );
      });

      final info = await AppUpdateService.checkForUpdate(force: true, client: mockClient);
      expect(info, isNotNull);
      expect(info!.latestVersion, equals('9.9.9'));
      expect(info.apkSizeBytes, equals(29123456));
      expect(AppUpdateService.availableUpdate.value?.tag, equals('v9.9.9'));
    });

    test('returns null when installed version matches remote version', () async {
      final mockClient = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'latest_version': AppUpdateService.fallbackVersionName,
            'build_number': AppUpdateService.fallbackBuildNumber,
            'tag': 'v${AppUpdateService.fallbackVersionName}',
            'release_notes': '',
            'mandatory': false,
          }),
          200,
        );
      });

      final info = await AppUpdateService.checkForUpdate(force: true, client: mockClient);
      expect(info, isNull);
      expect(AppUpdateService.availableUpdate.value, isNull);
      expect(AppUpdateService.lastCheckError, isNull);
    });

    test('records user-facing error when update check fails', () async {
      final failClient = MockClient((_) async => http.Response('Service Unavailable', 503));
      final info = await AppUpdateService.checkForUpdate(force: true, client: failClient);
      expect(info, isNull);
      expect(AppUpdateService.lastCheckError, contains('503'));
    });
  });

  group('APK & Windows download integrity verification & auto-install', () {
    test('downloads valid APK, verifies size & SHA-256, and launches installer automatically without second prompt', () async {
      final tmpDir = await Directory.systemTemp.createTemp('ssms_apk_ok_');
      addTearDown(() async {
        if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      });

      final fakeApk = <int>[0x50, 0x4B, 0x03, 0x04, ...utf8.encode('VALID_ANDROID_APK_CONTENT')];
      final sha = AppUpdateService.computeSha256Hex(fakeApk);
      String? launchedPath;

      final mockClient = MockClient.streaming((req, _) async {
        return http.StreamedResponse(
          Stream.value(fakeApk),
          200,
          contentLength: fakeApk.length,
          headers: {
            'content-type': 'application/vnd.android.package-archive',
            'x-checksum-sha256': sha,
          },
        );
      });

      final update = AppUpdateInfo(
        latestVersion: '1.0.17',
        buildNumber: 18,
        tag: 'v1.0.17',
        releaseNotes: 'Verified update',
        mandatory: false,
        apkUrl: 'https://api.am.veininfotech.com/app/download-apk',
        directApkUrl: '',
        apkSizeBytes: fakeApk.length,
        apkSha256: sha,
        repoReleasesUrl: '',
      );

      final res = await AppUpdateService.downloadAndInstallApk(
        update,
        onProgress: (_, __) {},
        client: mockClient,
        cacheDirOverride: tmpDir,
        availableStorageBytesOverride: 500 * 1024 * 1024,
        installerOverride: (path) async {
          launchedPath = path;
          return ApkInstallResult(status: 'LAUNCHED', filePath: path);
        },
      );

      expect(res.status, 'LAUNCHED');
      expect(launchedPath, isNotNull);
      expect(File(launchedPath!).existsSync(), isTrue);
    });

    test('blocks APK installation on SHA-256 mismatch and insufficient storage', () async {
      final tmpDir = await Directory.systemTemp.createTemp('ssms_apk_bad_');
      addTearDown(() async {
        if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      });

      final fakeApk = <int>[0x50, 0x4B, 0x03, 0x04, ...utf8.encode('CORRUPTED')];
      bool installerInvoked = false;

      final badHashUpdate = AppUpdateInfo(
        latestVersion: '1.0.17',
        buildNumber: 18,
        tag: 'v1.0.17',
        releaseNotes: '',
        mandatory: false,
        apkUrl: 'https://api.am.veininfotech.com/app/download-apk',
        directApkUrl: '',
        apkSizeBytes: fakeApk.length,
        apkSha256: '0' * 64,
        repoReleasesUrl: '',
      );

      final mockClient = MockClient.streaming((req, _) async {
        return http.StreamedResponse(
          Stream.value(fakeApk),
          200,
          contentLength: fakeApk.length,
          headers: {'content-type': 'application/vnd.android.package-archive'},
        );
      });

      final badRes = await AppUpdateService.downloadAndInstallApk(
        badHashUpdate,
        onProgress: (_, __) {},
        client: mockClient,
        cacheDirOverride: tmpDir,
        availableStorageBytesOverride: 500 * 1024 * 1024,
        installerOverride: (path) async {
          installerInvoked = true;
          return ApkInstallResult(status: 'LAUNCHED', filePath: path);
        },
      );
      expect(badRes.status, 'ERROR');
      expect(badRes.message, contains('checksum verification failed'));
      expect(installerInvoked, isFalse);

      // Low free storage rejected prior to download
      final lowSpaceRes = await AppUpdateService.downloadAndInstallApk(
        badHashUpdate,
        onProgress: (_, __) {},
        cacheDirOverride: tmpDir,
        availableStorageBytesOverride: 1024, // 1 KB free
        installerOverride: (path) async => ApkInstallResult(status: 'LAUNCHED', filePath: path),
      );
      expect(lowSpaceRes.status, 'ERROR');
      expect(lowSpaceRes.message, contains('Insufficient storage'));
    });

    test('Windows update downloads, verifies checksum, launches installer, and invokes safe restart', () async {
      final tmpDir = await Directory.systemTemp.createTemp('ssms_win_ok_');
      addTearDown(() async {
        if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      });

      final fakeExe = <int>[0x4D, 0x5A, ...utf8.encode('FAKE_WINDOWS_INSTALLER')];
      final sha = AppUpdateService.computeSha256Hex(fakeExe);
      String? launchedExe;
      bool exitCalled = false;

      final mockClient = MockClient.streaming((req, _) async {
        return http.StreamedResponse(
          Stream.value(fakeExe),
          200,
          contentLength: fakeExe.length,
          headers: {
            'content-type': 'application/octet-stream',
            'x-checksum-sha256': sha,
          },
        );
      });

      final winUpdate = AppUpdateInfo(
        latestVersion: '1.0.17',
        buildNumber: 18,
        tag: 'v1.0.17',
        releaseNotes: 'Windows updater test',
        mandatory: false,
        apkUrl: '',
        directApkUrl: '',
        windowsUrl: 'https://api.am.veininfotech.com/app/download-windows',
        windowsVersion: '1.0.17',
        windowsBuildNumber: 18,
        windowsSizeBytes: fakeExe.length,
        windowsSha256: sha,
        repoReleasesUrl: '',
      );

      final res = await AppUpdateService.downloadAndInstallWindowsUpdate(
        winUpdate,
        onProgress: (_, __) {},
        client: mockClient,
        cacheDirOverride: tmpDir,
        processStarterOverride: (exe, args, {ProcessStartMode mode = ProcessStartMode.normal}) async {
          launchedExe = exe;
          expect(mode, ProcessStartMode.detached);
          return Process.start(Platform.resolvedExecutable, ['--version']);
        },
        onBeforeExit: () => exitCalled = true,
      );

      expect(res.status, 'LAUNCHED');
      expect(launchedExe, isNotNull);
      expect(exitCalled, isTrue);
    });
  });

  group('AppUpdateBanner & AppUpdateDialog visibility and install flows', () {
    testWidgets('hides Update Now and displays up-to-date message when latest version is installed', (tester) async {
      const latestInfo = AppUpdateInfo(
        latestVersion: '1.0.16',
        buildNumber: 17,
        tag: 'v1.0.16',
        releaseNotes: 'Already up to date.',
        mandatory: false,
        apkUrl: 'https://api.am.veininfotech.com/app/download-apk',
        directApkUrl: '',
        repoReleasesUrl: '',
      );

      for (final scenario in [
        (isWeb: false, platform: TargetPlatform.android),
        (isWeb: false, platform: TargetPlatform.windows),
        (isWeb: true, platform: TargetPlatform.android),
      ]) {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: AppUpdateDialog(
                update: latestInfo,
                isGlobalSuperAdminOverride: false,
                isWebOverride: scenario.isWeb,
                platformOverride: scenario.platform,
                installedVersionOverride: const AppVersionInfo(versionName: '1.0.16', versionCode: 17),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('app_up_to_date_banner')), findsOneWidget);
        expect(find.text('You are using the latest version.'), findsWidgets);
        expect(find.byKey(const Key('android_update_now_btn')), findsNothing);
        expect(find.byKey(const Key('windows_client_update_now_btn')), findsNothing);
        expect(find.byKey(const Key('web_client_update_now_btn')), findsNothing);
        expect(find.text('Update Now'), findsNothing);
      }
    });

    testWidgets('shows Update Now on Android when newer build exists, displays size, and shows Retry on failed download', (tester) async {
      const newerUpdate = AppUpdateInfo(
        latestVersion: '1.0.17',
        buildNumber: 18,
        tag: 'v1.0.17',
        releaseNotes: 'Faster updates and bug fixes.',
        mandatory: false,
        apkUrl: 'https://api.am.veininfotech.com/app/download-apk',
        directApkUrl: '',
        apkSizeBytes: 29360128, // 28.0 MB
        repoReleasesUrl: '',
      );

      final tmpDir = Directory.systemTemp.createTempSync('ssms_ui_retry_');
      addTearDown(() {
        if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
      });

      final failDownloadClient = MockClient.streaming((req, _) async {
        return http.StreamedResponse(Stream.value(utf8.encode('fail')), 500);
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AppUpdateDialog(
              update: newerUpdate,
              httpClient: failDownloadClient,
              cacheDirOverride: tmpDir,
              isGlobalSuperAdminOverride: false,
              isWebOverride: false,
              platformOverride: TargetPlatform.android,
              installedVersionOverride: const AppVersionInfo(versionName: '1.0.16', versionCode: 17),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('App Update Available'), findsOneWidget);
      expect(find.text('28.0 MB'), findsOneWidget);
      expect(find.byKey(const Key('android_update_now_btn')), findsOneWidget);
      expect(find.text('Update Now'), findsOneWidget);

      await tester.runAsync(() async {
        await tester.tap(find.byKey(const Key('android_update_now_btn')));
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pumpAndSettle();

      expect(find.text('Retry Update'), findsOneWidget);
      expect(find.textContaining('500'), findsWidgets);
    });

    testWidgets('hides banner when no update is available and opens dialog when tapped', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: AppUpdateBanner(),
          ),
        ),
      );

      expect(find.textContaining('App Update Available'), findsNothing);

      AppUpdateService.availableUpdate.value = const AppUpdateInfo(
        latestVersion: '1.0.18',
        buildNumber: 19,
        tag: 'v1.0.18',
        releaseNotes: 'Instant in-app updates ready.',
        mandatory: false,
        apkUrl: 'https://api.am.veininfotech.com/app/download-apk',
        directApkUrl: '',
        windowsUrl: 'https://api.am.veininfotech.com/app/download-windows',
        repoReleasesUrl: 'https://am.veininfotech.com',
      );
      await tester.pump();

      expect(find.text('App Update Available: v1.0.18'), findsOneWidget);
      expect(find.text('Update Now'), findsOneWidget);

      await tester.tap(find.text('Update Now'));
      await tester.pumpAndSettle();

      expect(find.byType(AppUpdateDialog), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(AppUpdateDialog),
          matching: find.text('Instant in-app updates ready.'),
        ),
        findsOneWidget,
      );
      expect(find.text('Later'), findsOneWidget);
    });
  });
}
