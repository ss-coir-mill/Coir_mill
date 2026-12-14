import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/screens/admin/role_permission_screen.dart';
import 'package:frontend/screens/config_screen.dart';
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
  Future<List<dynamic>> getUsers({int? companyId, int? organisationId}) async => const [];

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
  Future<Map<String, dynamic>> getOrganizationFormatSettings(int orgId) async => {
        'organization_id': orgId,
        'date_format': 'dd/MM/yyyy',
        'currency_symbol': '₹',
        'currency_code': 'INR',
      };

  @override
  Future<Map<String, dynamic>> updateOrganizationFormatSettings(
    int orgId, {
    required String dateFormat,
    required String currencySymbol,
    required String currencyCode,
  }) async {
    lastSavedFormat = {
      'organization_id': orgId,
      'date_format': dateFormat,
      'currency_symbol': currencySymbol,
      'currency_code': currencyCode,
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

      expect(find.text('Organization Date & Currency Format'), findsOneWidget);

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
  });
}
