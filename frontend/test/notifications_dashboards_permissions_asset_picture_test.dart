import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/screens/company_select_screen.dart';
import 'package:frontend/screens/dashboard_screen.dart';
import 'package:frontend/screens/login_screen.dart';
import 'package:frontend/screens/notifications_center_screen.dart';
import 'package:frontend/screens/organization_dashboard_screen.dart';
import 'package:frontend/services/api_service.dart';
import 'package:frontend/services/device_permission_service.dart';
import 'package:frontend/widgets/asset_picture_widget.dart';
import 'package:frontend/widgets/custom_scaffold.dart';
import 'package:frontend/widgets/device_permission_onboarding_dialog.dart';
import 'package:frontend/widgets/dynamic_form_renderer.dart';

class _MockDashboardAuthApiService extends ApiService {
  final Map<String, dynamic> profileToReturn;
  final Map<String, dynamic>? companySummary;
  final Map<String, dynamic>? orgSummary;

  _MockDashboardAuthApiService({
    required this.profileToReturn,
    this.companySummary,
    this.orgSummary,
  });

  @override
  Future<void> initBaseUrl() async {}

  @override
  Future<String?> login(String username, String password, {bool rememberMe = true}) async {
    await setToken('mock_jwt_$username');
    return null;
  }

  @override
  Future<Map<String, dynamic>?> fetchUserProfile() async => profileToReturn;

  @override
  Future<Map<String, dynamic>?> getCompanyDashboardSummary({int? companyId}) async => companySummary;

  @override
  Future<Map<String, dynamic>?> getOrganizationDashboardSummary({int? organisationId}) async => orgSummary;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    ApiService.resetBaseUrlCacheForTest();
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('1. AssetPictureThumbnail fallback icon & DynamicFormRenderer asset_picture builder', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              const AssetPictureThumbnail(
                assetId: 0,
                categoryIcon: 'local_shipping',
                size: 48,
              ),
              Expanded(
                child: DynamicFormRenderer(
                  schema: const {
                    'sections': [
                      {
                        'section': {'name': 'General'},
                        'fields': [
                          {
                            'id': 901,
                            'field_name': 'Asset Picture',
                            'field_code': 'asset_picture',
                            'field_type': 'asset_picture',
                            'is_required': false,
                          },
                        ],
                      },
                    ],
                    'unsectioned_fields': [],
                  },
                  customFieldBuilder: (field) => Text('CUSTOM_PIC:${field['field_name']}'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byIcon(Icons.local_shipping), findsOneWidget);
    expect(find.text('CUSTOM_PIC:Asset Picture'), findsOneWidget);

    // Valid 1x1 PNG preview bytes
    final samplePng = Uint8List.fromList([
      137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82,
      0, 0, 0, 1, 0, 0, 0, 1, 8, 6, 0, 0, 0, 31, 21, 196, 137, 0,
      0, 0, 11, 73, 68, 65, 84, 120, 156, 99, 96, 0, 2, 0, 0, 5,
      0, 1, 13, 10, 45, 180, 0, 0, 0, 0, 73, 69, 78, 68, 174, 66,
      96, 130,
    ]);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AssetPictureThumbnail(
            assetId: 1,
            previewBytes: samplePng,
            size: 48,
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(Image), findsOneWidget);
  });

  testWidgets('2. CustomScaffold shows AppBar notification bell & NotificationsCenterScreen renders filter controls', (tester) async {
    final cp = CompanyProvider();
    cp.currentCompanyId = 101;
    cp.companyName = 'SS Coir Mill';
    cp.currentRole = 'Manager';

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiService>(create: (_) => ApiService()),
          ChangeNotifierProvider<CompanyProvider>.value(value: cp),
        ],
        child: const MaterialApp(
          home: CustomScaffold(
            title: 'Dashboard',
            body: Center(child: Text('Home Body')),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byKey(const Key('navbar_notification_bell')), findsOneWidget);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiService>(create: (_) => ApiService()),
          ChangeNotifierProvider<CompanyProvider>.value(value: cp),
        ],
        child: const MaterialApp(
          home: NotificationsCenterScreen(),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Notifications'), findsOneWidget);
    expect(find.text('Mark All Read'), findsOneWidget);
    expect(find.text('Unread'), findsOneWidget);
    expect(find.text('Asset Expiry'), findsOneWidget);
    expect(find.text('App Updates'), findsOneWidget);
  });

  testWidgets('3a. Remembered last company routes direct to Dashboard on re-login', (tester) async {
    SharedPreferences.setMockInitialValues({
      'last_company_id_ravi': 202,
      'last_org_id_ravi': 10,
    });
    ApiService.resetBaseUrlCacheForTest();
    final cpA = CompanyProvider();
    final apiA = _MockDashboardAuthApiService(
      profileToReturn: {
        'id': 501,
        'username': 'ravi',
        'role': 'Manager',
        'is_global_admin': false,
        'organisations': [
          {'id': 10, 'name': 'SS Group', 'code': 'SSG', 'status': 'Active'},
        ],
        'companies': [
          {'id': 201, 'organisation_id': 10, 'name': 'Mill Alpha', 'code': 'MA', 'status': 'Active', 'role': 'Manager'},
          {'id': 202, 'organisation_id': 10, 'name': 'Mill Beta', 'code': 'MB', 'status': 'Active', 'role': 'Manager', 'permissions': ['sales.view']},
        ],
        'permissions': ['sales.view'],
      },
      companySummary: {
        'company_id': 202,
        'finance': {'sales_total': 25000, 'sales_outstanding': 4000, 'purchases_total': 10000, 'cash_bank_balance': 8500},
      },
    );

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiService>.value(value: apiA),
          ChangeNotifierProvider<CompanyProvider>.value(value: cpA),
        ],
        child: const MaterialApp(home: LoginScreen()),
      ),
    );
    await tester.pump();
    await tester.enterText(find.byKey(const Key('login_username_field')), 'ravi');
    await tester.enterText(find.byKey(const Key('login_password_field')), 'pass');
    await tester.tap(find.byKey(const Key('login_submit_btn')));
    await tester.pumpAndSettle();

    expect(cpA.currentCompanyId, equals(202));
    expect(find.byType(DashboardScreen), findsOneWidget);
    expect(find.byType(CompanySelectScreen), findsNothing);
    expect(find.text('Company Overview'), findsOneWidget);
  });

  testWidgets('3b. Multi-company OrgAdmin without saved company enters OrganizationDashboardScreen', (tester) async {
    SharedPreferences.setMockInitialValues({});
    ApiService.resetBaseUrlCacheForTest();
    final cpB = CompanyProvider();
    final apiB = _MockDashboardAuthApiService(
      profileToReturn: {
        'id': 502,
        'username': 'org_boss',
        'role': 'OrgAdmin',
        'is_global_admin': false,
        'organisations': [
          {'id': 10, 'name': 'SS Group', 'code': 'SSG', 'status': 'Active'},
        ],
        'companies': [
          {'id': 201, 'organisation_id': 10, 'name': 'Mill Alpha', 'code': 'MA', 'status': 'Active', 'role': 'OrgAdmin'},
          {'id': 202, 'organisation_id': 10, 'name': 'Mill Beta', 'code': 'MB', 'status': 'Active', 'role': 'OrgAdmin'},
        ],
        'permissions': ['sales.view', 'hr.view'],
      },
      orgSummary: {
        'organisation': {'id': 10, 'name': 'SS Group', 'code': 'SSG'},
        'company_count': 2,
        'comparison_permitted': true,
        'totals': {
          'finance': {'sales_total': 90000, 'sales_outstanding': 12000, 'purchases_total': 30000, 'purchases_payable': 5000, 'cash_bank_balance': 40000},
          'hr': {'active_employees': 18, 'present_today': 16, 'payroll_balance_due': 20000},
        },
        'companies': [
          {'id': 201, 'name': 'Mill Alpha', 'code': 'MA', 'finance': {'sales_total': 50000}},
          {'id': 202, 'name': 'Mill Beta', 'code': 'MB', 'finance': {'sales_total': 40000}},
        ],
      },
    );

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiService>.value(value: apiB),
          ChangeNotifierProvider<CompanyProvider>.value(value: cpB),
        ],
        child: const MaterialApp(home: LoginScreen()),
      ),
    );
    await tester.pump();
    await tester.enterText(find.byKey(const Key('login_username_field')), 'org_boss');
    await tester.enterText(find.byKey(const Key('login_password_field')), 'pass');
    await tester.tap(find.byKey(const Key('login_submit_btn')));
    await tester.pumpAndSettle();

    expect(find.byType(OrganizationDashboardScreen), findsOneWidget);
    expect(find.text('SS Group'), findsWidgets);
    await tester.scrollUntilVisible(find.text('Mill Alpha'), 200);
    expect(find.text('Mill Alpha'), findsOneWidget);
    expect(find.text('Open Dashboard'), findsNWidgets(2));
  });

  testWidgets('4. DevicePermissionOnboardingDialog renders cards and markOnboardingCompleted prevents repeat prompt', (tester) async {
    await DevicePermissionService.instance.markOnboardingCompleted('alice');
    expect(await DevicePermissionService.instance.shouldShowFirstLoginOnboarding('alice'), isFalse);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: DevicePermissionOnboardingDialog(username: 'alice', isFirstLoginFlow: true),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Photos & Gallery'), findsOneWidget);
    expect(find.text('Camera'), findsOneWidget);
    expect(find.text('Notifications'), findsOneWidget);
    expect(find.text('Continue'), findsOneWidget);
  });
}
