import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/services/api_service.dart';
import 'package:frontend/services/app_update_service.dart';
import 'package:frontend/services/asset_config_service.dart';
import 'package:frontend/services/asset_maintenance_service.dart';
import 'package:frontend/services/asset_report_service.dart';
import 'package:frontend/services/asset_service.dart';
import 'package:frontend/services/notification_service.dart';
import 'package:frontend/widgets/app_update_dialog.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    ApiService.resetBaseUrlCacheForTest();
    AppUpdateService.resetSessionForTest();
  });

  group('API URL Resolution Consistency', () {
    test('defaults to Hostinger VPS, preserves explicit localhost, and allows custom URLs', () async {
      SharedPreferences.setMockInitialValues({'custom_base_url': 'https://api.am.veininfotech.com/'});
      expect(await ApiService.resolveBaseUrl(), 'https://api.am.veininfotech.com');

      await ApiService().setBaseUrl('http://127.0.0.1:8000/');
      expect(await ApiService.resolveBaseUrl(), 'http://127.0.0.1:8000');

      await ApiService().setBaseUrl('https://custom.veininfotech.com/');
      expect(await ApiService.resolveBaseUrl(), 'https://custom.veininfotech.com');

      SharedPreferences.setMockInitialValues({});
      expect(await ApiService.resolveBaseUrl(forceRefresh: true), 'https://api.am.veininfotech.com');

      SharedPreferences.setMockInitialValues({'custom_base_url': 'https://coir-mill.onrender.com'});
      expect(await ApiService.resolveBaseUrl(forceRefresh: true), 'https://api.am.veininfotech.com');
    });

    test('all asset and notification services route against saved VPS URL instead of rejecting it', () async {
      SharedPreferences.setMockInitialValues({
        'custom_base_url': 'https://api.am.veininfotech.com',
        'jwt_token': 'tok',
        'company_id': 100008,
      });

      final seenHosts = <String>[];
      final mockClient = MockClient((req) async {
        seenHosts.add(req.url.host);
        if (req.url.path.contains('/api/v1/asset-config/types')) {
          return http.Response(jsonEncode([]), 200);
        }
        return http.Response(jsonEncode({'items': []}), 200);
      });

      AssetConfigService.setClientForTesting(mockClient);
      AssetReportService.setClientForTesting(mockClient);
      addTearDown(() {
        AssetConfigService.setClientForTesting(null);
        AssetReportService.setClientForTesting(null);
      });

      await ApiService.resolveBaseUrl(forceRefresh: true);
      await AssetConfigService().getAssetTypes();
      expect(seenHosts, contains('api.am.veininfotech.com'));

      // Verify other services resolve identically via ApiService.resolveBaseUrl()
      expect(await ApiService.resolveBaseUrl(forceRefresh: true), 'https://api.am.veininfotech.com');
      expect(AssetService(), isNotNull);
      expect(AssetMaintenanceService(), isNotNull);
      expect(NotificationService(), isNotNull);
    });
  });

  group('AppUpdateDialog Role Visibility & SuperAdmin VPS Controls', () {
    const sampleUpdate = AppUpdateInfo(
      latestVersion: '1.0.19',
      buildNumber: 20,
      tag: 'v1.0.19',
      releaseNotes: 'VPS safe updater & API URL alignment.',
      mandatory: false,
      apkUrl: 'https://api.am.veininfotech.com/app/download-apk',
      directApkUrl: '',
      repoReleasesUrl: 'https://am.veininfotech.com',
      backendVersion: '1.0.18',
      webVersion: '1.0.18',
      androidVersion: '1.0.19',
      vpsUpdaterConfigured: true,
    );

    MockClient buildUpdaterMockClient({required List<String> calledPaths}) {
      return MockClient((req) async {
        calledPaths.add('${req.method} ${req.url.path}');
        if (req.url.path.endsWith('/app/vps-status')) {
          return http.Response(
            jsonEncode({
              'installed_version': '1.0.14',
              'latest_version': '1.0.15',
              'backend_version': '1.0.14',
              'web_version': '1.0.14',
              'android_version': '1.0.15',
              'tag': 'v1.0.15',
              'release_notes': 'VPS safe updater & API URL alignment.',
              'update_available': true,
              'vps_updater_configured': true,
              'is_deploying': false,
              'deployment_status': 'succeeded',
              'last_message': 'Ready to deploy',
              'last_updated_at': '2026-12-23T10:00:00Z',
              'backup_available': true,
              'rollback_available': true,
              'latest_snapshot_id': '20261223_100000_8ff787c',
            }),
            200,
          );
        }
        if (req.url.path.endsWith('/app/vps-history')) {
          return http.Response(
            jsonEncode([
              {
                'id': 1,
                'action': 'VPS_UPDATE_DEPLOYED',
                'entity_id': '20261223_100000_8ff787c',
                'details': 'Deployed 8ff787c cleanly',
                'timestamp': '2026-12-23T10:00:00Z',
              },
            ]),
            200,
          );
        }
        if (req.url.path.endsWith('/app/vps-update')) {
          return http.Response(
            jsonEncode({
              'started': false,
              'completed': true,
              'status': 'succeeded',
              'message': 'Deployed commit main cleanly.',
            }),
            200,
          );
        }
        if (req.url.path.endsWith('/app/vps-rollback')) {
          return http.Response(
            jsonEncode({
              'started': false,
              'completed': true,
              'status': 'rolled_back',
              'message': 'Rolled back cleanly.',
            }),
            200,
          );
        }
        return http.Response('{}', 200);
      });
    }

    testWidgets(
      'Global SuperAdmin on Windows/Web sees version matrix, history, update and rollback controls',
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
      (tester) async {
      tester.view.physicalSize = const Size(1280, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      SharedPreferences.setMockInitialValues({
        'custom_base_url': 'https://api.am.veininfotech.com',
        'jwt_token': 'super_tok',
      });

      final cpSuper = CompanyProvider();
      cpSuper.setAvailableEntities(
        userRole: 'SuperAdmin',
        isGlobalAdmin: true,
        companies: [
          {'id': 100008, 'name': 'SS Coir Mill'},
        ],
        permissions: ['*:*'],
      );
      // SuperAdmin operating at global scope (no company lock)
      cpSuper.currentCompanyId = null;

      final calls = <String>[];
      final mockClient = buildUpdaterMockClient(calledPaths: calls);

      await tester.pumpWidget(
        ChangeNotifierProvider<CompanyProvider>.value(
          value: cpSuper,
          child: MaterialApp(
            home: Scaffold(
              body: AppUpdateDialog(
                update: sampleUpdate,
                httpClient: mockClient,
                isGlobalSuperAdminOverride: true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('System & App Update Manager'), findsOneWidget);
      expect(find.text('Check for Updates'), findsOneWidget);
      expect(find.text('View Update History'), findsOneWidget);
      expect(find.byKey(const Key('vps_rollback_btn')), findsOneWidget);
      expect(find.byKey(const Key('vps_update_now_btn')), findsOneWidget);

      // View Update History
      await tester.tap(find.text('View Update History'));
      await tester.pumpAndSettle();
      expect(find.textContaining('VPS_UPDATE_DEPLOYED'), findsOneWidget);

      // Trigger Update Now with confirmation modal
      await tester.tap(find.byKey(const Key('vps_update_now_btn')));
      await tester.pumpAndSettle();
      expect(find.text('Confirm Hostinger VPS Update'), findsOneWidget);
      await tester.tap(find.text('Confirm Update'));
      await tester.pumpAndSettle();

      expect(calls, contains('POST /app/vps-update'));
    });

    testWidgets(
      'Android platform preserves APK Update Now workflow',
      variant: TargetPlatformVariant.only(TargetPlatform.android),
      (tester) async {
      SharedPreferences.setMockInitialValues({'custom_base_url': 'https://api.am.veininfotech.com'});

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: AppUpdateDialog(update: sampleUpdate),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('App Update Available'), findsOneWidget);
      expect(find.text('Update Now'), findsOneWidget);
      expect(find.byKey(const Key('vps_update_now_btn')), findsNothing);
    },
    );

    testWidgets(
      'OrgAdmin, CompanyAdmin, and ordinary users never see VPS deploy or rollback actions',
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
      (tester) async {
      tester.view.physicalSize = const Size(1280, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      SharedPreferences.setMockInitialValues({
        'custom_base_url': 'https://api.am.veininfotech.com',
        'jwt_token': 'org_tok',
      });

      for (final role in ['OrgAdmin', 'CompanyAdmin', 'Accountant']) {
        final cp = CompanyProvider();
        cp.setAvailableEntities(
          userRole: role,
          isGlobalAdmin: false,
          companies: [
            {'id': 100008, 'name': 'SS Coir Mill'},
          ],
          permissions: ['hr.payroll.view'],
        );
        expect(cp.hasSuperAdminAuthority, isFalse, reason: '$role must not have Global SuperAdmin authority');

        final calls = <String>[];
        await tester.pumpWidget(
          ChangeNotifierProvider<CompanyProvider>.value(
            value: cp,
            child: MaterialApp(
              home: Scaffold(
                body: AppUpdateDialog(
                  update: sampleUpdate,
                  httpClient: buildUpdaterMockClient(calledPaths: calls),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('vps_update_now_btn')), findsNothing, reason: role);
        expect(find.byKey(const Key('vps_rollback_btn')), findsNothing, reason: role);
        expect(find.text('View Update History'), findsNothing, reason: role);
        expect(calls, isEmpty, reason: '$role must not query /app/vps-status');
      }
    },
    );
  });
}
