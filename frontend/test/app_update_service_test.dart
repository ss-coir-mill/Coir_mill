import 'dart:convert';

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

  group('AppUpdateService.isNewerVersion', () {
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
  });

  group('AppUpdateService.checkForUpdate', () {
    test('populates availableUpdate when remote release is newer', () async {
      final mockClient = MockClient((request) async {
        expect(request.url.path, endsWith('/app/version'));
        return http.Response(
          jsonEncode({
            'latest_version': '1.0.10',
            'build_number': 11,
            'tag': 'v1.0.10',
            'release_notes': 'Auto-updater improvements',
            'mandatory': false,
            'apk_url': 'https://coir-mill.onrender.com/app/download-apk',
            'repo_releases_url': 'https://github.com/ss-coir-mill/Coir_mill/releases',
          }),
          200,
        );
      });

      final info = await AppUpdateService.checkForUpdate(force: true, client: mockClient);
      expect(info, isNotNull);
      expect(info!.latestVersion, equals('1.0.10'));
      expect(AppUpdateService.availableUpdate.value?.tag, equals('v1.0.10'));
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
    });
  });

  group('AppUpdateBanner & AppUpdateDialog', () {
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
        latestVersion: '1.0.9',
        buildNumber: 10,
        tag: 'v1.0.9',
        releaseNotes: 'Instant in-app updates ready.',
        mandatory: false,
        apkUrl: 'https://coir-mill.onrender.com/app/download-apk',
        directApkUrl: '',
        repoReleasesUrl: 'https://github.com/ss-coir-mill/Coir_mill/releases',
      );
      await tester.pump();

      expect(find.text('App Update Available: v1.0.9'), findsOneWidget);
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
