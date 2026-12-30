import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/screens/company_dashboard_screen.dart';
import 'package:frontend/screens/company_select_screen.dart';
import 'package:frontend/screens/config_screen.dart';
import 'package:frontend/screens/config/asset_category_create_screen.dart';
import 'package:frontend/screens/dashboard_screen.dart';
import 'package:frontend/screens/login_screen.dart';
import 'package:frontend/screens/notification_configuration_screen.dart';
import 'package:frontend/screens/notifications_center_screen.dart';
import 'package:frontend/screens/organization_dashboard_screen.dart';
import 'package:frontend/screens/organization_home_screen.dart';
import 'package:frontend/screens/assets/universal_asset_home_screen.dart';
import 'package:frontend/services/api_service.dart';
import 'package:frontend/services/asset_config_service.dart';
import 'package:frontend/services/asset_maintenance_service.dart';
import 'package:frontend/services/asset_report_service.dart';
import 'package:frontend/services/asset_service.dart';
import 'package:frontend/services/device_permission_service.dart';
import 'package:frontend/services/inapp_notification_service.dart';
import 'package:frontend/widgets/app_standard_dropdown.dart';
import 'package:frontend/widgets/appearance_format_settings_sections.dart';
import 'package:frontend/widgets/asset_picture_widget.dart';
import 'package:frontend/widgets/custom_scaffold.dart';
import 'package:frontend/widgets/device_permission_onboarding_dialog.dart';
import 'package:frontend/widgets/dynamic_form_renderer.dart';

class _MockDashboardAuthApiService extends ApiService {
  final Map<String, dynamic> profileToReturn;
  final Map<int, Map<String, dynamic>> companySummaries;
  final Map<String, dynamic>? orgSummary;

  _MockDashboardAuthApiService({
    required this.profileToReturn,
    this.companySummaries = const {},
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
  Future<Map<String, dynamic>?> getCompanyDashboardSummary({
    int? companyId,
    String? fromDate,
    String? toDate,
  }) async {
    if (companyId != null && companySummaries.containsKey(companyId)) {
      return companySummaries[companyId];
    }
    return companySummaries.values.isNotEmpty ? companySummaries.values.first : null;
  }

  @override
  Future<Map<String, dynamic>?> getOrganizationDashboardSummary({
    int? organisationId,
    String? fromDate,
    String? toDate,
  }) async =>
      orgSummary;

  @override
  ImageProvider? buildMediaImageProvider(String? rawPath) {
    if (rawPath == null || rawPath.trim().isEmpty) return null;
    final samplePng = Uint8List.fromList([
      137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82,
      0, 0, 0, 1, 0, 0, 0, 1, 8, 6, 0, 0, 0, 31, 21, 196, 137, 0,
      0, 0, 11, 73, 68, 65, 84, 120, 156, 99, 96, 0, 2, 0, 0, 5,
      0, 1, 13, 10, 45, 180, 0, 0, 0, 0, 73, 69, 78, 68, 174, 66,
      96, 130,
    ]);
    return MemoryImage(samplePng);
  }
}

class _FakeAssetConfigService extends AssetConfigService {
  @override
  Future<bool> checkIsSystemAdmin(BuildContext context) async => true;

  @override
  bool checkIsSystemAdminSync(BuildContext context) => true;

  @override
  Future<List<Map<String, dynamic>>> getLookupLibrary({
    String? category,
    String? subtype,
    String? dataType,
    String? search,
    String? source,
    bool includeCore = true,
    bool includeInactive = false,
  }) async =>
      [];

  @override
  Future<Map<String, dynamic>?> getDefaultCoreFields() async => {
        'protected_field_codes': ['asset_code', 'name'],
      };

  @override
  Future<List<Map<String, dynamic>>> getAssetTypes({bool includeInactive = false}) async => [];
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

  testWidgets('2. CustomScaffold header places company branding left & bordered icons right without overflow', (tester) async {
    final cp = CompanyProvider();
    cp.setAvailableEntities(
      userRole: 'Manager',
      permissions: ['settings.preferences.view', 'sales.view'],
    );
    cp.currentCompanyId = 101;
    cp.companyName = 'SS Coir Mill Private Limited';
    cp.currentRole = 'Manager';
    cp.logoFilename = '/config/company/logo/comp_101.png';

    final mockApi = _MockDashboardAuthApiService(profileToReturn: {});

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiService>.value(value: mockApi),
          ChangeNotifierProvider<CompanyProvider>.value(value: cp),
        ],
        child: const MaterialApp(
          home: CustomScaffold(
            title: 'Home',
            body: Center(child: Text('Home Body')),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byKey(const Key('navbar_company_branding')), findsOneWidget);
    expect(find.byKey(const Key('navbar_company_logo')), findsOneWidget);
    expect(find.byKey(const Key('navbar_notification_bell')), findsOneWidget);
    // Single notification bell icon only (no duplicate bell icons)
    expect(find.byIcon(Icons.notifications_none), findsOneWidget);
    expect(find.byKey(const Key('navbar_dashboard_btn')), findsOneWidget);
    // Branding pill sits to the LEFT, open center space, user pill/icons pinned flush right (no wasted right gap)
    final brandRect = tester.getRect(find.byKey(const Key('navbar_company_branding')));
    final bellRect = tester.getRect(find.byKey(const Key('navbar_notification_bell')));
    final userBtnRect = tester.getRect(find.byKey(const Key('navbar_user_info_btn')));
    expect(brandRect.left, lessThan(bellRect.left));
    expect(bellRect.right, lessThan(userBtnRect.right));
    expect(userBtnRect.right, greaterThan(760));
    expect(tester.takeException(), isNull);

    // Drawer directly exposes Settings & Config on Home without expanding Administration
    final scaffoldState = tester.state<ScaffoldState>(find.byType(Scaffold).first);
    scaffoldState.openDrawer();
    await tester.pumpAndSettle();
    final settingsFinder = find.byKey(const Key('drawer_settings_config_item'));
    final drawerScrollable = find.descendant(
      of: find.byType(Drawer),
      matching: find.byType(Scrollable),
    );
    if (drawerScrollable.evaluate().isNotEmpty) {
      await tester.scrollUntilVisible(
        settingsFinder,
        200,
        scrollable: drawerScrollable.first,
      );
      await tester.pumpAndSettle();
    }
    expect(settingsFinder, findsOneWidget);
    Navigator.of(tester.element(settingsFinder)).pop();
    await tester.pumpAndSettle();

    // Organization logo fallback renders cleanly in navbar when company logo is absent
    final cpOrgFallback = CompanyProvider();
    cpOrgFallback.currentCompanyId = 102;
    cpOrgFallback.currentOrgId = 10;
    cpOrgFallback.companyName = 'SS Coir Mill';
    cpOrgFallback.currentRole = 'Manager';
    cpOrgFallback.availableCompanies = [
      {'id': 102, 'name': 'SS Coir Mill', 'organisation_id': 10, 'logo_filename': null},
    ];
    cpOrgFallback.availableOrganisations = [
      {'id': 10, 'name': 'SS Group', 'logo_filename': '/uploads/logos/org_10.jpg'},
    ];
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiService>.value(value: mockApi),
          ChangeNotifierProvider<CompanyProvider>.value(value: cpOrgFallback),
        ],
        child: const MaterialApp(
          home: CustomScaffold(
            title: 'Home',
            body: Center(child: Text('Org Logo Test')),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(
      find.descendant(
        of: find.byKey(const Key('navbar_company_logo')),
        matching: find.byType(Image),
      ),
      findsOneWidget,
    );

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiService>.value(value: mockApi),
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
    expect(find.text('Activity'), findsOneWidget);
    expect(find.text('System Updates'), findsNothing);
    expect(find.text('App Updated'), findsNothing);
  });

  testWidgets('3a. Remembered last company enters clean Home (DashboardScreen without KPI overview) & navigates to CompanyDashboardScreen', (tester) async {
    SharedPreferences.setMockInitialValues({
      'last_company_id_ravi': 202,
      'last_org_id_ravi': 10,
      'device_perm_onboarding_done_ravi': true,
    });
    ApiService.resetBaseUrlCacheForTest();
    addTearDown(InAppNotificationFeed.instance.stopPolling);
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
      companySummaries: {
        202: {
          'company_id': 202,
          'company_name': 'Mill Beta',
          'finance': {
            'sales_total': 25000,
            'sales_outstanding': 4000,
            'purchases_total': 10000,
            'purchases_payable': 2000,
            'cash_bank_balance': 8500,
            'income_total': 15000,
            'expenses_total': 6000,
          },
          'charts': {
            'monthly_financial_trend': [
              {'month': '2026-11', 'label': 'Nov 26', 'income': 5000, 'expenses': 2000, 'sales': 12000, 'purchases': 4000},
              {'month': '2026-12', 'label': 'Dec 26', 'income': 10000, 'expenses': 4000, 'sales': 13000, 'purchases': 6000},
            ],
          },
        },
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
    await tester.ensureVisible(find.byKey(const Key('login_submit_btn')));
    await tester.tap(find.byKey(const Key('login_submit_btn')));
    await tester.pumpAndSettle();

    expect(cpA.currentCompanyId, equals(202));
    expect(find.byType(DashboardScreen), findsOneWidget);
    expect(find.byType(CompanySelectScreen), findsNothing);
    // Home page does NOT show inline KPI overview cards or Open Dashboard button
    expect(find.text('Company Overview'), findsNothing);
    expect(find.byKey(const Key('home_open_company_dashboard_btn')), findsNothing);

    // Open Side Navigation Drawer & tap Open Dashboard
    await tester.tap(find.byTooltip('Open navigation menu'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('drawer_open_dashboard_item')), findsOneWidget);
    await tester.tap(find.byKey(const Key('drawer_open_dashboard_item')));
    await tester.pumpAndSettle();

    expect(find.byType(CompanyDashboardScreen), findsOneWidget);
    expect(find.text('Sales Total'), findsOneWidget);
    expect(find.text('Income vs Expenses'), findsWidgets);
    await tester.scrollUntilVisible(
      find.text('Monthly Financial Trends'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Monthly Financial Trends'), findsOneWidget);
  });

  testWidgets('3b. Multi-company OrgAdmin without saved company enters OrganizationHomeScreen & can open Org Dashboard -> Company Dashboard', (tester) async {
    SharedPreferences.setMockInitialValues({
      'device_perm_onboarding_done_org_boss': true,
    });
    ApiService.resetBaseUrlCacheForTest();
    addTearDown(InAppNotificationFeed.instance.stopPolling);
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
          'finance': {'sales_total': 90000, 'sales_outstanding': 12000, 'purchases_total': 30000, 'purchases_payable': 5000, 'cash_bank_balance': 40000, 'income_total': 50000, 'expenses_total': 20000},
          'hr': {'active_employees': 18, 'present_today': 16, 'payroll_balance_due': 20000},
        },
        'charts': {
          'monthly_financial_trend': [
            {'month': '2026-12', 'label': 'Dec 26', 'income': 50000, 'expenses': 20000, 'sales': 90000, 'purchases': 30000},
          ],
          'company_comparison': [
            {'company_id': 201, 'company_name': 'Mill Alpha', 'company_code': 'MA', 'sales_total': 50000, 'purchases_total': 18000, 'active_employees': 10, 'total_assets': 4},
            {'company_id': 202, 'company_name': 'Mill Beta', 'company_code': 'MB', 'sales_total': 40000, 'purchases_total': 12000, 'active_employees': 8, 'total_assets': 3},
          ],
        },
        'companies': [
          {'company_id': 201, 'company_name': 'Mill Alpha', 'company_code': 'MA', 'finance': {'sales_total': 50000}},
          {'company_id': 202, 'company_name': 'Mill Beta', 'company_code': 'MB', 'finance': {'sales_total': 40000}},
        ],
      },
      companySummaries: {
        201: {
          'company_id': 201,
          'company_name': 'Mill Alpha',
          'finance': {'sales_total': 50000, 'sales_outstanding': 8000, 'purchases_total': 18000, 'purchases_payable': 2000, 'cash_bank_balance': 22000, 'income_total': 30000, 'expenses_total': 12000},
          'charts': {},
        },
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
    await tester.ensureVisible(find.byKey(const Key('login_submit_btn')));
    await tester.tap(find.byKey(const Key('login_submit_btn')));
    await tester.pumpAndSettle();

    // Opens clean OrganizationHomeScreen, NOT OrganizationDashboardScreen directly, with no inline Open Dashboard button
    expect(find.byType(OrganizationHomeScreen), findsOneWidget);
    expect(find.byType(OrganizationDashboardScreen), findsNothing);
    expect(find.byKey(const Key('org_home_open_dashboard_btn')), findsNothing);

    await tester.tap(find.byTooltip('Open navigation menu'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('drawer_open_dashboard_item')), findsOneWidget);
    await tester.tap(find.byKey(const Key('drawer_open_dashboard_item')));
    await tester.pumpAndSettle();

    expect(find.byType(OrganizationDashboardScreen), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Mill Alpha'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Mill Alpha'), findsOneWidget);

    // Tap Open Dashboard for Mill Alpha -> must switch companyId=201 & open CompanyDashboardScreen
    await tester.tap(find.text('Open Dashboard').first);
    await tester.pumpAndSettle();

    expect(cpB.currentCompanyId, equals(201));
    expect(find.byType(CompanyDashboardScreen), findsOneWidget);
    expect(find.byKey(const Key('back_to_org_dashboard_btn')), findsOneWidget);

    InAppNotificationFeed.instance.stopPolling();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('4. AssetCategoryCreateScreen prominently exposes Asset Picture toggle alongside Fields & Documents', (tester) async {
    final cp = CompanyProvider()..isGlobalAdmin = true;
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiService>(create: (_) => ApiService()),
          ChangeNotifierProvider<CompanyProvider>.value(value: cp),
        ],
        child: MaterialApp(
          home: AssetCategoryCreateScreen(configService: _FakeAssetConfigService()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.byKey(const Key('category_asset_picture_config_card')),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.byKey(const Key('category_asset_picture_config_card')), findsOneWidget);
    expect(find.byKey(const Key('category_asset_picture_switch')), findsOneWidget);
    expect(find.text('Add Asset Picture'), findsOneWidget);

    await tester.tap(find.byKey(const Key('category_asset_picture_switch')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('category_asset_picture_required_chk')), findsOneWidget);
    expect(find.text('Asset Picture Added'), findsOneWidget);
  });

  testWidgets('5. DevicePermissionOnboardingDialog renders cards and markOnboardingCompleted prevents repeat prompt', (tester) async {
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

  testWidgets('6. AppStandardDropdown handles search, selection, validation error, empty/disabled states & long text without overflow', (tester) async {
    String? selected;
    final formKey = GlobalKey<FormState>();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 300,
            child: StatefulBuilder(
              builder: (context, setState) => Form(
                key: formKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AppStandardDropdown<String>(
                      key: const Key('std_dd_primary'),
                      value: selected,
                      items: const [
                        'Short Item',
                        'Very Long Departmental Operational Category Name That Must Wrap Or Ellipsize Cleanly Without Any Overflow',
                      ],
                      labelText: 'Department',
                      isRequired: true,
                      searchFieldKey: const Key('std_dd_search'),
                      validator: (v) => (v == null || v.isEmpty) ? 'Department is required' : null,
                      onChanged: (v) => setState(() => selected = v),
                    ),
                    const SizedBox(height: 12),
                    const AppStandardDropdown<String>(
                      key: Key('std_dd_disabled'),
                      value: null,
                      items: ['Disabled Choice'],
                      labelText: 'Locked',
                      enabled: false,
                    ),
                    const SizedBox(height: 12),
                    const AppStandardDropdown<String>(
                      key: Key('std_dd_empty'),
                      value: null,
                      items: [],
                      labelText: 'Empty List',
                    ),
                    ElevatedButton(
                      onPressed: () => formKey.currentState!.validate(),
                      child: const Text('Validate'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Select Department'), findsOneWidget);
    expect(find.text('Select Locked'), findsOneWidget);

    // Validation error triggers when nothing selected
    await tester.tap(find.text('Validate'));
    await tester.pumpAndSettle();
    expect(find.text('Department is required'), findsOneWidget);

    // Disabled dropdown does not open dialog
    await tester.tap(find.byKey(const Key('std_dd_disabled')));
    await tester.pumpAndSettle();
    expect(find.text('Select Locked'), findsOneWidget);

    // Empty dropdown opens empty message safely
    await tester.tap(find.byKey(const Key('std_dd_empty')));
    await tester.pumpAndSettle();
    expect(find.text('No empty list options available.'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();

    // Primary dropdown search and select long option
    await tester.tap(find.byKey(const Key('std_dd_primary')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('std_dd_search')), 'Very Long');
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Very Long Departmental').last);
    await tester.pumpAndSettle();

    expect(find.textContaining('Very Long Departmental'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('7. UniversalAssetHomeScreen keeps single top Add Asset button with no bottom FAB', (tester) async {
    final cp = CompanyProvider()
      ..currentCompanyId = 1
      ..companyName = 'Mill Alpha'
      ..isGlobalAdmin = true;
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiService>.value(value: _MockDashboardAuthApiService(profileToReturn: {})),
          ChangeNotifierProvider<CompanyProvider>.value(value: cp),
        ],
        child: MaterialApp(
          home: UniversalAssetHomeScreen(
            assetService: _FakeAssetService(),
            configService: _FakeAssetConfigService(),
            maintenanceService: _FakeAssetMaintenanceService(),
            reportService: _FakeAssetReportService(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('asset_top_add_btn')), findsOneWidget);
    expect(find.byType(FloatingActionButton), findsNothing);
  });

  testWidgets('8. NotificationConfigurationScreen is separated from FormatSettingsPanel and accessible via ConfigScreen System menu', (tester) async {
    final cp = CompanyProvider()
      ..currentCompanyId = 1
      ..companyName = 'Mill Alpha'
      ..isGlobalAdmin = true;
    final mockApi = _MockNotifCfgApiService(profileToReturn: {});

    // 1. Format & Appearance no longer embeds Notification Configuration
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiService>.value(value: mockApi),
          ChangeNotifierProvider<CompanyProvider>.value(value: cp),
        ],
        child: const MaterialApp(
          home: Scaffold(body: FormatSettingsPanel()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('jump_to_notif_cfg_btn')), findsNothing);
    expect(find.byKey(const Key('format_notification_config_section')), findsNothing);
    expect(find.text('Notification Configuration'), findsNothing);

    // 2. ConfigScreen System category opens standalone NotificationConfigurationScreen
    tester.view.physicalSize = const Size(1280, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiService>.value(value: mockApi),
          ChangeNotifierProvider<CompanyProvider>.value(value: cp),
        ],
        child: const MaterialApp(home: ConfigScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('System'), findsOneWidget);
    await tester.tap(find.text('System'));
    await tester.pumpAndSettle();

    expect(find.text('Notification Configuration'), findsOneWidget);
    await tester.ensureVisible(find.text('Notification Configuration'));
    await tester.tap(find.text('Notification Configuration'));
    await tester.pumpAndSettle();

    expect(find.byType(NotificationConfigurationScreen), findsOneWidget);
    expect(find.byKey(const Key('notification_configuration_page')), findsOneWidget);
    expect(find.byKey(const Key('notif_action_toggle_hr.employees.create')), findsOneWidget);
    expect(find.textContaining('Mandatory Security & Governance Notifications'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('notif_action_toggle_hr.employees.create')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('notif_action_toggle_hr.employees.create')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('notif_cfg_save_btn')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('notif_cfg_save_btn')));
    await tester.pumpAndSettle();
  });
}

class _MockNotifCfgApiService extends _MockDashboardAuthApiService {
  _MockNotifCfgApiService({required super.profileToReturn});

  @override
  Future<List<Map<String, dynamic>>> fetchOrganisations() async => [
        {'id': 10, 'name': 'SS Group'},
      ];

  @override
  Future<Map<String, dynamic>> getGlobalFormatSettings() async => {'global_enforced': false};

  @override
  Future<Map<String, dynamic>> getOrganizationFormatSettings(int orgId) async => {'global_enforced': false};

  @override
  Future<Map<String, dynamic>?> getNotificationActionConfigs({
    String scope = 'company',
    int? organisationId,
    int? companyId,
  }) async =>
      {
        'scope': scope,
        'items': [
          {
            'action_key': 'hr.employees.create',
            'module': 'HR & Payroll',
            'section': 'Employees',
            'label': 'Create Employee',
            'description': 'Notify on create.',
            'enabled': true,
          },
        ],
        'mandatory_security': [
          {
            'key': 'security.auth_credentials',
            'label': 'Password & Credential Security Changes',
            'description': 'Always active for security compliance.',
          },
        ],
      };

  @override
  Future<Map<String, dynamic>?> saveNotificationActionConfigs({
    required String scope,
    int? organisationId,
    int? companyId,
    required List<Map<String, dynamic>> items,
  }) async =>
      {
        'scope': scope,
        'items': [
          {
            'action_key': 'hr.employees.create',
            'module': 'HR & Payroll',
            'section': 'Employees',
            'label': 'Create Employee',
            'description': 'Notify on create.',
            'enabled': false,
          },
        ],
      };
}

class _FakeAssetService extends AssetService {
  @override
  Future<List<Map<String, dynamic>>> getAssets({
    int? assetTypeId,
    String? statusFilter,
    String? search,
    bool includeInactive = false,
  }) async =>
      [];
}

class _FakeAssetMaintenanceService extends AssetMaintenanceService {
  @override
  Future<List<Map<String, dynamic>>> getMaintenanceRecords({
    int? assetId,
    String? paymentStatus,
    String? search,
    String? statusFilter,
  }) async =>
      [];
}

class _FakeAssetReportService extends AssetReportService {
  @override
  Future<List<Map<String, dynamic>>> getReminders({int daysAhead = 30}) async => [];

  @override
  Future<Map<String, dynamic>?> getExpiryNotifications({
    bool exactOnly = false,
    int maxDaysAhead = 30,
    String? milestone,
    String? referenceDate,
  }) async =>
      {};

  @override
  Future<Map<String, dynamic>?> getAssetRegisterReport({
    String? category,
    String? statusFilter,
  }) async =>
      {};
}
