import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/screens/admin/role_permission_screen.dart';
import 'package:frontend/screens/config_screen.dart';
import 'package:frontend/screens/dashboard_screen.dart';
import 'package:frontend/services/api_service.dart';
import 'package:frontend/services/format_service.dart';
import 'package:frontend/widgets/dynamic_form_renderer.dart';

class _SuperInCompanyProvider extends CompanyProvider {
  _SuperInCompanyProvider() {
    isGlobalAdmin = true;
    userGlobalRole = 'SuperAdmin';
    currentOrgId = 100000;
    currentOrgName = 'SS Coir Group';
    currentCompanyId = 100008;
    companyName = 'SS Coir Mill';
    // Mimics CompanyProvider.isSuperAdmin returning false when inside a company
    currentRole = 'SuperAdmin';
    setAvailableEntities(
      orgs: const [
        {'id': 100000, 'organization_id': 100000, 'org_name': 'SS Coir Group'},
      ],
      companies: const [
        {'id': 100008, 'name': 'SS Coir Mill', 'organisation_id': 100000},
      ],
    );
  }
}

class _OrgAdminNonDelegableProvider extends CompanyProvider {
  _OrgAdminNonDelegableProvider() {
    isGlobalAdmin = false;
    userGlobalRole = 'OrgAdmin';
    currentRole = 'OrgAdmin';
    currentOrgId = 100000;
    currentOrgName = 'SS Coir Group';
    setAvailableEntities(
      orgs: const [
        {'id': 100000, 'organization_id': 100000, 'org_name': 'SS Coir Group'},
      ],
      permissions: const ['roles.permissions', 'roles.view', 'ledger.daily.view'],
    );
  }
}

class _RoleAndFormatFakeApi extends ApiService {
  List<int>? lastSavedPermIds;
  int? lastSavedRoleId;
  Map<String, dynamic>? lastSavedFormat;
  Map<String, dynamic>? lastSavedGlobalFormat;
  Map<String, dynamic> serverGlobalConfig = {'global_enforced': false};

  static final List<Map<String, dynamic>> _perms = [
    {'id': 1, 'permission_code': 'ledger.daily.view', 'name': 'View Daily Ledger', 'module': 'ledger', 'scope': 'company'},
    {'id': 2, 'permission_code': 'assets.maintenance.delete', 'name': 'Delete Asset Maintenance', 'module': 'assets', 'scope': 'company'},
    {'id': 3, 'permission_code': 'roles.permissions', 'name': 'Manage Role Permissions', 'module': 'settings', 'scope': 'organisation'},
    {'id': 4, 'permission_code': 'ledger.vouchers.create', 'name': 'Add Transaction', 'module': 'ledger', 'scope': 'company'},
  ];

  @override
  Future<List<Map<String, dynamic>>> fetchSystemPermissions() async => _perms;

  @override
  Future<List<Map<String, dynamic>>> fetchRoles({int? companyId, String? scope}) async => [
        {'id': 1, 'name': 'SuperAdmin', 'code': 'SUPER_ADMIN', 'scope': 'system', 'is_system_role': true},
        {'id': 2, 'name': 'OrgAdmin', 'code': 'ORG_ADMIN', 'scope': 'organisation', 'organisation_id': 100000, 'is_system_role': true},
        {'id': 100062, 'name': 'Admin', 'code': 'ADMIN', 'scope': 'company', 'organisation_id': 100000, 'is_system_role': false},
      ];

  @override
  Future<List<Map<String, dynamic>>> fetchCompanies({int? organisationId}) async => [
        {'id': 100008, 'name': 'SS Coir Mill', 'organisation_id': 100000},
      ];

  @override
  Future<List<dynamic>> getUsers({int? companyId, int? organisationId, int limit = 200}) async => const [];

  @override
  Future<List<Map<String, dynamic>>> fetchUserRoleAssignments({int? companyId, int? userId}) async => const [];

  @override
  Future<Map<String, dynamic>?> fetchUserProfile() async => null;

  @override
  Future<List<int>> fetchRolePermissions(int roleId) async {
    if (roleId == 2) return [1, 3];
    if (roleId == 100062) return [1, 2]; // Includes perm 2 (assets.maintenance.delete) that OrgAdmin lacks
    return [1, 2, 3];
  }

  @override
  Future<bool> updateRolePermissions(int roleId, List<int> permissionIds) async {
    lastSavedRoleId = roleId;
    lastSavedPermIds = List<int>.from(permissionIds);
    return true;
  }

  @override
  Future<List<Map<String, dynamic>>> fetchOrganisations() async => [
        {
          'id': 100000,
          'organization_id': 100000,
          'org_name': 'SS Coir Group',
          'date_format': 'dd/MM/yyyy',
          'currency_symbol': '₹',
          'currency_code': 'INR',
        },
      ];

  @override
  Future<Map<String, dynamic>> getGlobalFormatSettings() async => serverGlobalConfig;

  @override
  Future<Map<String, dynamic>> updateGlobalFormatSettings({
    required String dateFormat,
    required String currencySymbol,
    required String currencyCode,
    Map<String, dynamic>? preferences,
    bool resetToDefault = false,
  }) async {
    lastSavedGlobalFormat = {
      'global_enforced': true,
      'date_format': dateFormat,
      'currency_symbol': currencySymbol,
      'currency_code': currencyCode,
      'preferences': preferences ?? FormatService.defaultPreferencesMap(),
      'reset_to_default': resetToDefault,
    };
    serverGlobalConfig = Map<String, dynamic>.from(lastSavedGlobalFormat!);
    return lastSavedGlobalFormat!;
  }

  @override
  Future<Map<String, dynamic>> getOrganizationFormatSettings(int orgId) async => {
        'organization_id': orgId,
        'date_format': 'dd/MM/yyyy',
        'currency_symbol': '₹',
        'currency_code': 'INR',
        'global_enforced': serverGlobalConfig['global_enforced'] == true,
      };

  @override
  Future<Map<String, dynamic>> updateOrganizationFormatSettings(
    int orgId, {
    required String dateFormat,
    required String currencySymbol,
    required String currencyCode,
    Map<String, dynamic>? preferences,
    bool applyGlobally = false,
  }) async {
    lastSavedFormat = {
      'organization_id': orgId,
      'date_format': dateFormat,
      'currency_symbol': currencySymbol,
      'currency_code': currencyCode,
      if (preferences != null) 'preferences': preferences,
      if (applyGlobally) 'apply_globally': true,
    };
    return lastSavedFormat!;
  }
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await FormatService.instance.resetToDefaults();
  });

  tearDown(() async {
    await FormatService.instance.resetToDefaults();
  });

  group('FormatService tests', () {
    test('formats dates cleanly across supported organization patterns', () async {
      final dt = DateTime(2026, 12, 14, 9, 30);

      await FormatService.instance.applySettings(orgId: 1, dateFormat: 'dd/MM/yyyy', currencySymbol: '₹', currencyCode: 'INR');
      expect(FormatService.formatDate(dt), '14/12/2026');
      expect(FormatService.formatDate('2026-12-14'), '14/12/2026');
      expect(FormatService.formatDate('14/12/2026'), '14/12/2026');

      await FormatService.instance.applySettings(orgId: 1, dateFormat: 'MM/dd/yyyy', currencySymbol: r'$', currencyCode: 'USD');
      expect(FormatService.formatDate(dt), '12/14/2026');
      expect(FormatService.datePlaceholder, 'MM/DD/YYYY');
      expect(FormatService.currencyIcon, Icons.attach_money);
      expect(FormatService.formatDate('01/02/2026'), '01/02/2026');
      expect(FormatService.toIsoDate('01/02/2026'), '2026-01-02');
      expect(FormatService.formatCurrency(1250.5), r'$1250.50');
      expect(FormatService.formatCurrency(-42.1), r'-$42.10');
      expect(FormatService.pdfCurrencySymbol, r'$');

      await FormatService.instance.applySettings(orgId: 1, dateFormat: 'yyyy/MM/dd', currencySymbol: '€', currencyCode: 'EUR');
      expect(FormatService.formatDate(dt), '2026/12/14');
      expect(FormatService.currencyIcon, Icons.euro);
      expect(FormatService.formatCurrency(99), '€99.00');
      expect(FormatService.pdfCurrencySymbol, 'EUR ');

      await FormatService.instance.applySettings(orgId: 1, dateFormat: 'dd MMM yyyy', currencySymbol: '₹', currencyCode: 'INR');
      expect(FormatService.formatDate(dt), '14 Dec 2026');
      expect(FormatService.toIsoDate('14 Dec 2026'), '2026-12-14');
      expect(FormatService.currencyIcon, Icons.currency_rupee);
      expect(FormatService.pdfCurrencySymbol, 'Rs.');
    });

    test('persists and reloads separate formats per organization id', () async {
      await FormatService.instance.applySettings(orgId: 10, dateFormat: 'yyyy-MM-dd', currencySymbol: r'$', currencyCode: 'USD');
      await FormatService.instance.applySettings(orgId: 20, dateFormat: 'dd-MM-yyyy', currencySymbol: 'AED', currencyCode: 'AED');

      await FormatService.instance.loadForOrg(10);
      expect(FormatService.dateFormat, 'yyyy-MM-dd');
      expect(FormatService.currencySymbol, r'$');

      await FormatService.instance.loadForOrg(20);
      expect(FormatService.dateFormat, 'dd-MM-yyyy');
      expect(FormatService.currencySymbol, 'AED');
    });
  });

  group('RolePermissionScreen fixes', () {
    testWidgets('SuperAdmin inside company context is NOT locked and can save OrgAdmin permissions', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final api = _RoleAndFormatFakeApi();
      final cp = _SuperInCompanyProvider();
      expect(cp.isSuperAdmin, isFalse);
      expect(cp.hasSuperAdminAuthority, isTrue);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api),
            ChangeNotifierProvider<CompanyProvider>.value(value: cp),
          ],
          child: MaterialApp(home: RolePermissionScreen(apiService: api)),
        ),
      );
      await tester.pumpAndSettle();

      // Should NOT default to locked SuperAdmin role or show locked banner for OrgAdmin
      expect(find.textContaining('system-level immutable'), findsNothing);
      final expandAll = find.text('Expand All');
      if (expandAll.evaluate().isNotEmpty) {
        await tester.tap(expandAll);
        await tester.pumpAndSettle();
      }
      // Toggle an off switch (perm 4: Add Transaction) -> enables Save Permissions
      final offSwitch = find.byWidgetPredicate((w) => w is Switch && w.onChanged != null && !w.value).first;
      await tester.ensureVisible(offSwitch);
      await tester.tap(offSwitch);
      await tester.pumpAndSettle();

      final saveBtn = find.textContaining('Save Permissions').last;
      await tester.ensureVisible(saveBtn);
      await tester.tap(saveBtn);
      await tester.pumpAndSettle();

      expect(api.lastSavedRoleId, 2); // OrgAdmin editable even with is_system_role=true
      expect(api.lastSavedPermIds, containsAll([1, 3]));
      expect(api.lastSavedPermIds!.length, greaterThanOrEqualTo(3));
    });

    testWidgets('OrgAdmin saving child Admin role preserves pre-existing non-delegable permissions', (tester) async {
      tester.view.physicalSize = const Size(1400, 1100);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final api = _RoleAndFormatFakeApi();
      final cp = _OrgAdminNonDelegableProvider();
      cp.setAvailableEntities(
        orgs: const [
          {'id': 100000, 'organization_id': 100000, 'org_name': 'SS Coir Group'},
        ],
        permissions: const ['roles.permissions', 'roles.view', 'ledger.daily.view', 'ledger.vouchers.create'],
      );

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api),
            ChangeNotifierProvider<CompanyProvider>.value(value: cp),
          ],
          child: MaterialApp(home: RolePermissionScreen(apiService: api)),
        ),
      );
      await tester.pumpAndSettle();

      final expandAll = find.text('Expand All');
      if (expandAll.evaluate().isNotEmpty) {
        await tester.tap(expandAll);
        await tester.pumpAndSettle();
      }
      // Toggle an off grantable switch -> triggers unsaved change
      final offSwitch = find.byWidgetPredicate((w) => w is Switch && w.onChanged != null && !w.value).first;
      await tester.ensureVisible(offSwitch);
      await tester.tap(offSwitch);
      await tester.pumpAndSettle();

      final saveBtn = find.textContaining('Save Permissions').last;
      await tester.ensureVisible(saveBtn);
      await tester.tap(saveBtn);
      await tester.pumpAndSettle();

      expect(api.lastSavedRoleId, 100062);
      // Perm 2 (assets.maintenance.delete) was NOT held by OrgAdmin (1, 3, 4), yet MUST be preserved!
      expect(api.lastSavedPermIds, containsAll([1, 2]));
    });
  });

  group('FormatSettingsTab UI test', () {
    testWidgets('Saves selected Date Format and Currency Format and updates FormatService', (tester) async {
      tester.view.physicalSize = const Size(1000, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final api = _RoleAndFormatFakeApi();
      final cp = _SuperInCompanyProvider();

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api),
            ChangeNotifierProvider<CompanyProvider>.value(value: cp),
          ],
          child: const MaterialApp(
            home: Scaffold(body: FormatSettingsTab()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Format & Appearance'), findsOneWidget);

      // Expand Data & Currency Format section (collapsed by default)
      await tester.tap(find.text('Data & Currency Format'));
      await tester.pumpAndSettle();

      // Select yyyy-MM-dd
      await tester.tap(find.text('DD/MM/YYYY (14/12/2026)'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('YYYY-MM-DD (2026-12-14)').last);
      await tester.pumpAndSettle();

      // Select US Dollar ($)
      await tester.tap(find.text('Indian Rupee (₹ / INR)'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(r'US Dollar ($ / USD)').last);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Save Format Settings'));
      await tester.pumpAndSettle();

      expect(api.lastSavedFormat?['date_format'], 'yyyy-MM-dd');
      expect(api.lastSavedFormat?['currency_symbol'], r'$');
      expect(api.lastSavedFormat?['currency_code'], 'USD');
      expect(FormatService.dateFormat, 'yyyy-MM-dd');
      expect(FormatService.currencySymbol, r'$');
    });

    testWidgets('Input fields (DynamicFormRenderer date, datetime, currency) reflect active organization format', (tester) async {
      await FormatService.instance.applySettings(
        orgId: 100000,
        dateFormat: 'MM/dd/yyyy',
        currencySymbol: r'$',
        currencyCode: 'USD',
      );
      final cp = _SuperInCompanyProvider();

      await tester.pumpWidget(
        ChangeNotifierProvider<CompanyProvider>.value(
          value: cp,
          child: const MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: DynamicFormRenderer(
                  embedInCard: false,
                  schema: {
                    'unsectioned_fields': [
                      {
                        'id': 1,
                        'field_code': 'insp_date',
                        'field_name': 'Inspection Date',
                        'field_type': 'date',
                        'is_active': true,
                      },
                      {
                        'id': 2,
                        'field_code': 'maint_cost',
                        'field_name': 'Maintenance Cost',
                        'field_type': 'currency',
                        'unit': '₹',
                        'is_active': true,
                      },
                    ],
                  },
                  initialValues: {
                    1: '2026-12-14',
                    2: '450.00',
                  },
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Date input displays MM/dd/yyyy ('12/14/2026'), NOT '2026-12-14'
      expect(find.text('12/14/2026'), findsOneWidget);
      expect(find.text('2026-12-14'), findsNothing);

      // Currency input uses '$' prefix instead of static '₹'
      final tf = tester.widget<TextField>(find.byType(TextField));
      expect(tf.decoration?.prefixText, r'$ ');
    });

    test('expanded Data, Currency, Number, Time, Quantity & Theme formatting helpers work cleanly', () async {
      final dt = DateTime(2026, 12, 14, 15, 45);
      await FormatService.instance.applySettings(
        orgId: 5,
        dateFormat: 'dd-MM-yyyy',
        currencySymbol: '₹',
        currencyCode: 'INR',
        preferences: {
          'time_format': '24h',
          'currency_position': 'after',
          'number_format': 'indian',
          'decimal_precision': 2,
          'thousand_separator': ',',
          'negative_number_format': '(1,000)',
          'weight_unit': 'ton',
          'quantity_unit': 'Bags',
          'quantity_decimal_precision': 1,
          'font_family': 'Poppins',
          'theme_mode': 'Dark Mode',
          'sidebar_width': 310,
          'high_contrast_mode': true,
          'tooltip_enabled': false,
          'reduced_motion': true,
        },
      );

      expect(FormatService.formatDateTime(dt), '14-12-2026 15:45');
      expect(FormatService.formatCurrency(125000), '1,25,000.00 ₹');
      expect(FormatService.formatCurrency(-2500), '(2,500.00 ₹)');
      expect(FormatService.formatQuantity(25.5), '25.5 Bags');
      expect(FormatService.formatQuantity(3.25, isWeight: true), '3.3 ton');
      expect(FormatService.instance.themeMode, ThemeMode.dark);
      expect(FormatService.instance.resolvedFontFamily, 'Poppins');
      expect(FormatService.instance.sidebarWidth, 310.0);
      expect(FormatService.instance.buildTheme(isDark: true).brightness, Brightness.dark);

      // International number format
      await FormatService.instance.applySettings(
        orgId: 5,
        dateFormat: 'yyyy-MM-dd',
        currencySymbol: r'$',
        currencyCode: 'USD',
        preferences: {
          'currency_position': 'before',
          'number_format': 'international',
          'thousand_separator': ',',
          'negative_number_format': '-1,000',
        },
      );
      expect(FormatService.formatCurrency(1250000.5), r'$1,250,000.50');
    });

    testWidgets('showDatePicker Calendar Edit Manual Date Entry obeys configured dateFormat and rejects invalid dates', (tester) async {
      await FormatService.instance.applySettings(
        orgId: 100000,
        dateFormat: 'dd/MM/yyyy',
        currencySymbol: '₹',
        currencyCode: 'INR',
      );

      DateTime? pickedResult;
      await tester.pumpWidget(
        AnimatedBuilder(
          animation: FormatService.instance,
          builder: (context, _) {
            return MaterialApp(
              localizationsDelegates: FormatService.instance.localizationsDelegates,
              home: Scaffold(
                body: Builder(
                  builder: (ctx) => ElevatedButton(
                    onPressed: () async {
                      pickedResult = await showDatePicker(
                        context: ctx,
                        initialDate: DateTime(2026, 12, 14),
                        firstDate: DateTime(2000),
                        lastDate: DateTime(2100),
                      );
                    },
                    child: const Text('Pick Date'),
                  ),
                ),
              ),
            );
          },
        ),
      );
      await tester.pumpAndSettle();

      // Open calendar in dd/MM/yyyy mode
      await tester.tap(find.text('Pick Date'));
      await tester.pumpAndSettle();

      // Switch to manual edit mode (Pencil icon)
      await tester.tap(find.byIcon(Icons.edit_outlined));
      await tester.pumpAndSettle();

      // Initial value should be 14/12/2026 (dd/MM/yyyy), not 12/14/2026 (US default)
      expect(find.text('14/12/2026'), findsOneWidget);
      expect(find.text('12/14/2026'), findsNothing);

      // Enter an invalid dd/MM/yyyy date first (month 13)
      await tester.enterText(find.byType(TextFormField), '25/13/2026');
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.text('Invalid format. Use dd/mm/yyyy'), findsOneWidget);
      expect(pickedResult, isNull);

      // Now enter valid dd/MM/yyyy date 25/12/2026
      await tester.enterText(find.byType(TextFormField), '25/12/2026');
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(pickedResult, DateTime(2026, 12, 25));
      expect(FormatService.toIsoDate(pickedResult), '2026-12-25');

      // Switch organization Date Format to yyyy-MM-dd and verify manual entry updates immediately
      await FormatService.instance.applySettings(
        orgId: 100000,
        dateFormat: 'yyyy-MM-dd',
        currencySymbol: '₹',
        currencyCode: 'INR',
      );
      await tester.pumpAndSettle();

      pickedResult = null;
      await tester.tap(find.text('Pick Date'));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.edit_outlined));
      await tester.pumpAndSettle();
      expect(find.text('2026-12-14'), findsOneWidget);

      await tester.enterText(find.byType(TextFormField), '2026-08-19');
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(pickedResult, DateTime(2026, 8, 19));
    });

    testWidgets('Expanded Format & Appearance settings render cleanly on narrow mobile (360px) without overflow and support Global Admin save + Reset to Default', (tester) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final api = _RoleAndFormatFakeApi();
      final cp = _SuperInCompanyProvider();
      // Move SuperAdmin to Global System scope
      cp.currentCompanyId = null;
      cp.currentOrgId = null;

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api),
            ChangeNotifierProvider<CompanyProvider>.value(value: cp),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                padding: EdgeInsets.all(12),
                child: FormatSettingsTab(),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Expand subsections on 360px screen and ensure zero RenderFlex overflows
      for (final section in ['A. Font Style', 'B. Colours', 'C. Layout & Display', 'D. Theme', 'E. Additional Preferences']) {
        final finder = find.text(section);
        await tester.ensureVisible(finder);
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      // Select Dark Mode chip under Theme -> immediately previews Dark Mode live
      final darkChip = find.text('Dark Mode');
      await tester.ensureVisible(darkChip);
      await tester.tap(darkChip);
      await tester.pumpAndSettle();
      expect(FormatService.instance.isPreviewing, isTrue);
      expect(FormatService.instance.themeMode, ThemeMode.dark);

      // Verify Live Preview switch can toggle off and back on safely
      final liveSwitch = find.byKey(const ValueKey('live_preview_switch'));
      await tester.ensureVisible(liveSwitch);
      await tester.tap(liveSwitch);
      await tester.pumpAndSettle();
      expect(FormatService.instance.isPreviewing, isFalse);

      await tester.tap(liveSwitch);
      await tester.pumpAndSettle();
      expect(FormatService.instance.isPreviewing, isTrue);
      expect(FormatService.instance.themeMode, ThemeMode.dark);

      // Save as System Admin in Global mode -> hits global API & clears preview
      final saveBtn = find.text('Save Format Settings');
      await tester.ensureVisible(saveBtn);
      await tester.tap(saveBtn);
      await tester.pumpAndSettle();

      expect(api.lastSavedGlobalFormat, isNotNull);
      expect(api.lastSavedGlobalFormat?['preferences']['theme_mode'], 'Dark Mode');
      expect(FormatService.instance.isPreviewing, isFalse);
      expect(FormatService.instance.globalEnforced, isTrue);

      // Reset to Default -> reverts draft & immediately restores classic default format
      final resetBtn = find.text('Reset to Default');
      await tester.ensureVisible(resetBtn);
      await tester.tap(resetBtn);
      await tester.pumpAndSettle();

      expect(FormatService.dateFormat, 'dd/MM/yyyy');
      expect(FormatService.currencySymbol, '₹');
      expect(FormatService.instance.useDefaultTheme, isTrue);
      expect(FormatService.instance.isPreviewing, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Color picker Apply updates live app appearance immediately and 404 on /global-format-settings falls back cleanly', (tester) async {
      final api = _RoleAndFormatFake404GlobalApi();
      final cp = _SuperInCompanyProvider();
      cp.currentCompanyId = null;
      cp.currentOrgId = null;

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api),
            ChangeNotifierProvider<CompanyProvider>.value(value: cp),
          ],
          child: AnimatedBuilder(
            animation: FormatService.instance,
            builder: (_, __) => MaterialApp(
              theme: FormatService.instance.buildTheme(isDark: false),
              home: const Scaffold(
                body: SingleChildScrollView(
                  padding: EdgeInsets.all(12),
                  child: FormatSettingsTab(),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Expand B. Colours and tap Primary Colour -> Apply a new hex color
      await tester.ensureVisible(find.text('B. Colours'));
      await tester.tap(find.text('B. Colours'));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Primary Colour'));
      await tester.tap(find.text('Primary Colour'));
      await tester.pumpAndSettle();

      await tester.enterText(find.widgetWithText(TextField, 'Custom Hex (#RRGGBB)'), '#B91C1C');
      await tester.tap(find.text('Apply'));
      await tester.pumpAndSettle();

      // Clicking Apply must immediately apply preview & disable classic default override
      expect(FormatService.instance.isPreviewing, isTrue);
      expect(FormatService.instance.primaryColor, '#B91C1C');
      expect(FormatService.instance.useDefaultTheme, isFalse);
      expect(FormatService.instance.buildTheme().primaryColor.toARGB32(), 0xFFB91C1C);

      // Save when /global-format-settings returns 404 -> falls back to org endpoint cleanly without error
      await tester.ensureVisible(find.text('Save Format Settings'));
      await tester.tap(find.text('Save Format Settings'));
      await tester.pumpAndSettle();

      expect(api.lastSavedFormat?['currency_code'], 'INR');
      expect(find.textContaining('Failed to save format settings'), findsNothing);
      expect(FormatService.instance.primaryColor, '#B91C1C');
    });

    testWidgets('Dark Mode theme provides dark surfaces, bright primary/icons, crisp logo backing, and readable dashboard/drawer contrast', (tester) async {
      await FormatService.instance.applySettings(
        orgId: 100000,
        dateFormat: 'dd/MM/yyyy',
        currencySymbol: '₹',
        currencyCode: 'INR',
        preferences: {
          'theme_mode': 'Dark Mode',
          'use_default_theme': false,
          'primary_color': '#009688',
          'secondary_color': '#1A237E',
          'font_color': '#0F172A',
          'background_color': '#F8FAFC',
        },
        persist: false,
      );

      final darkTheme = FormatService.instance.buildTheme(isDark: true);
      expect(darkTheme.brightness, Brightness.dark);
      expect(darkTheme.scaffoldBackgroundColor, const Color(0xFF0F172A));
      expect(darkTheme.colorScheme.surface, const Color(0xFF1E293B));
      expect(darkTheme.colorScheme.onSurface, isNot(const Color(0xFF0F172A)));
      expect(HSLColor.fromColor(darkTheme.colorScheme.primary).lightness, greaterThanOrEqualTo(0.60));

      final tmpLogo = File('${Directory.systemTemp.path}/ssms_dark_test_logo.png');
      tmpLogo.writeAsBytesSync(base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
      ));
      addTearDown(() {
        if (tmpLogo.existsSync()) tmpLogo.deleteSync();
      });

      final api = _RoleAndFormatFakeApi();
      final cp = _DarkModeCompanyProvider();
      cp.logoFilename = tmpLogo.path;

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api),
            ChangeNotifierProvider<CompanyProvider>.value(value: cp),
          ],
          child: MaterialApp(
            theme: darkTheme,
            home: const DashboardScreen(),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));

      // Verify dark Scaffold background & crisp light backing on AppBar logo
      final scaffold = tester.widget<Scaffold>(find.byType(Scaffold).first);
      expect(scaffold.backgroundColor ?? darkTheme.scaffoldBackgroundColor, const Color(0xFF0F172A));
      final navLogo = tester.widget<Container>(find.byKey(const Key('navbar_company_logo')));
      final navLogoDec = navLogo.decoration as BoxDecoration;
      expect(navLogoDec.color, Colors.white.withValues(alpha: 0.92));

      // Verify bright cloud sync icons in dark AppBar and sync banner
      final cloudIcons = tester.widgetList<Icon>(find.byIcon(Icons.cloud_done)).toList();
      expect(cloudIcons, isNotEmpty);
      for (final cloudIcon in cloudIcons) {
        expect(HSLColor.fromColor(cloudIcon.color!).lightness, greaterThanOrEqualTo(0.65));
      }

      // Verify Dashboard module card title is light/onSurface rather than dark black87
      final billingTitle = tester.widget<Text>(find.text('Billing & Operations').first);
      expect(billingTitle.style?.color, darkTheme.colorScheme.onSurface);

      // Open Drawer and confirm logo backing and brightened drawer item color
      final scaffoldState = tester.state<ScaffoldState>(find.byType(Scaffold).first);
      scaffoldState.openDrawer();
      await tester.pump(const Duration(milliseconds: 300));

      final drawerConfigText = tester.widget<Text>(find.text('Settings & Config').last);
      expect(
        HSLColor.fromColor(drawerConfigText.style!.color!).lightness,
        greaterThanOrEqualTo(0.70),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('Role Permission Tree renders recent Format, HR, Stock & Invoice capabilities and prunes global system toggle for non-SuperAdmin', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1400, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final api = _UpdatedTreeFakeApi();

      // 1. As OrgAdmin (non-SuperAdmin): new company/org nodes visible, global system toggle hidden
      final orgCp = _OrgAdminUpdatedTreeProvider();
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api),
            ChangeNotifierProvider<CompanyProvider>.value(value: orgCp),
          ],
          child: MaterialApp(
            home: Scaffold(body: RolePermissionScreen(key: const ValueKey('org_tree'), initialRoleId: 100062, apiService: api)),
          ),
        ),
      );
      await tester.pumpAndSettle(const Duration(milliseconds: 300));
      final expandOrg = find.text('Expand All');
      if (expandOrg.evaluate().isNotEmpty) {
        await tester.tap(expandOrg);
        await tester.pumpAndSettle();
      }

      expect(find.textContaining('View Report (Attendance & Permissions'), findsWidgets);
      expect(find.textContaining('Adjust Stock & Reconcile'), findsWidgets);
      expect(find.textContaining('Format & Appearance'), findsWidgets);
      expect(find.textContaining('Enforce Global Format & Appearance'), findsNothing);

      // 2. As SuperAdmin: global system toggle IS visible
      final superCp = _SuperInCompanyProvider();
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api),
            ChangeNotifierProvider<CompanyProvider>.value(value: superCp),
          ],
          child: MaterialApp(
            home: Scaffold(body: RolePermissionScreen(key: const ValueKey('super_tree'), initialRoleId: 100062, apiService: api)),
          ),
        ),
      );
      await tester.pumpAndSettle(const Duration(milliseconds: 300));
      final expandSuper = find.text('Expand All');
      if (expandSuper.evaluate().isNotEmpty) {
        await tester.tap(expandSuper);
        await tester.pumpAndSettle();
      }
      final searchSuper = find.byType(TextField).first;
      await tester.enterText(searchSuper, 'Global Format');
      await tester.pumpAndSettle();
      expect(find.textContaining('Enforce Global Format & Appearance'), findsWidgets);
      expect(tester.takeException(), isNull);
    });
  });
}

class _OrgAdminUpdatedTreeProvider extends _OrgAdminNonDelegableProvider {
  _OrgAdminUpdatedTreeProvider() {
    setAvailableEntities(
      orgs: const [
        {'id': 100000, 'organization_id': 100000, 'org_name': 'SS Coir Group'},
      ],
      permissions: const [
        'roles.permissions',
        'roles.view',
        'settings.preferences.view',
        'settings.preferences.manage',
        'hr.employees.reports.view',
        'hr.advances.delete',
        'inventory.adjustments.create',
        'purchases.invoices.edit',
        'sales.receipts.collect',
      ],
    );
  }
}

class _UpdatedTreeFakeApi extends _RoleAndFormatFakeApi {
  @override
  Future<List<Map<String, dynamic>>> fetchSystemPermissions() async => const [
        {'id': 101, 'permission_code': 'settings.preferences.view', 'name': 'View Format & Appearance Settings', 'module': 'settings', 'scope': 'company'},
        {'id': 102, 'permission_code': 'settings.preferences.manage', 'name': 'Manage Format & Appearance Settings', 'module': 'settings', 'scope': 'company'},
        {'id': 103, 'permission_code': 'settings.global_preferences.manage', 'name': 'Enforce Global Format & Appearance', 'module': 'settings', 'scope': 'system'},
        {'id': 104, 'permission_code': 'hr.employees.reports.view', 'name': 'View Employee Consolidated Reports', 'module': 'hr', 'scope': 'company'},
        {'id': 105, 'permission_code': 'hr.advances.delete', 'name': 'Delete Employee Account Ledger / Advance', 'module': 'hr', 'scope': 'company'},
        {'id': 106, 'permission_code': 'inventory.adjustments.create', 'name': 'Record Stock Adjustment', 'module': 'inventory', 'scope': 'company'},
        {'id': 107, 'permission_code': 'purchases.invoices.edit', 'name': 'Edit Purchase Invoice', 'module': 'purchases', 'scope': 'company'},
        {'id': 108, 'permission_code': 'sales.receipts.collect', 'name': 'Collect Customer Payment Receipt', 'module': 'sales', 'scope': 'company'},
      ];
}

class _DarkModeCompanyProvider extends _SuperInCompanyProvider {
  @override
  bool hasPermission(String module, String action) => true;

  @override
  bool hasModuleAccess(String module) => true;
}

class _RoleAndFormatFake404GlobalApi extends _RoleAndFormatFakeApi {
  @override
  Future<Map<String, dynamic>> updateGlobalFormatSettings({
    required String dateFormat,
    required String currencySymbol,
    required String currencyCode,
    Map<String, dynamic>? preferences,
    bool resetToDefault = false,
  }) async {
    throw Exception('Not Found');
  }
}
