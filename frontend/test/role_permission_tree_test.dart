import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/screens/admin/role_permission_screen.dart';
import 'package:frontend/screens/transaction_module_selection_screen.dart';
import 'package:frontend/services/api_service.dart';

class _SuperCompanyProvider extends CompanyProvider {
  _SuperCompanyProvider() {
    isGlobalAdmin = true;
    userGlobalRole = 'SuperAdmin';
  }
}

class _OrgOrCompanyAdminProvider extends CompanyProvider {
  _OrgOrCompanyAdminProvider({
    required String roleName,
    int? activeCompanyId,
    required List<String> perms,
  }) {
    isGlobalAdmin = false;
    userGlobalRole = roleName;
    currentRole = roleName;
    currentOrgId = 10;
    currentOrgName = 'Alpha Group';
    currentCompanyId = activeCompanyId;
    companyName = activeCompanyId != null ? 'Alpha Coir' : 'Account Manager';
    setAvailableEntities(
      orgs: const [
        {'organization_id': 10, 'org_name': 'Alpha Group'},
      ],
      companies: const [
        {'id': 1, 'name': 'Alpha Coir', 'organisation_id': 10},
      ],
      permissions: perms,
    );
  }
}

class _FakeRolePermApiService extends ApiService {
  static final List<Map<String, dynamic>> _perms = [
    {'id': 1, 'permission_code': 'ledger.daily.view', 'name': 'View Daily Ledger', 'module': 'ledger', 'scope': 'company'},
    {'id': 2, 'permission_code': 'ledger.vouchers.view', 'name': 'View Transaction Details', 'module': 'ledger', 'scope': 'company'},
    {'id': 3, 'permission_code': 'ledger.vouchers.create', 'name': 'Add Transaction', 'module': 'ledger', 'scope': 'company'},
    {'id': 4, 'permission_code': 'ledger.transfers.create', 'name': 'Transfer Between Payment Accounts', 'module': 'ledger', 'scope': 'company'},
    {'id': 5, 'permission_code': 'ledger.intercompany.transfer', 'name': 'Transaction Between Companies', 'module': 'ledger', 'scope': 'company'},
    {'id': 6, 'permission_code': 'ledger.vouchers.edit', 'name': 'Edit Transaction', 'module': 'ledger', 'scope': 'company'},
    {'id': 7, 'permission_code': 'ledger.vouchers.reverse', 'name': 'Reverse Transaction', 'module': 'ledger', 'scope': 'company'},
    {'id': 8, 'permission_code': 'ledger.reports.export', 'name': 'Export Ledger Reports', 'module': 'ledger', 'scope': 'company'},
    {'id': 9, 'permission_code': 'ledger.accounts.view', 'name': 'View Payment Accounts', 'module': 'ledger', 'scope': 'company'},
    {'id': 10, 'permission_code': 'ledger.accounts.create', 'name': 'Add Payment Account', 'module': 'ledger', 'scope': 'company'},
    {'id': 11, 'permission_code': 'ledger.accounts.manage', 'name': 'Edit Payment Account', 'module': 'ledger', 'scope': 'company'},
    {'id': 12, 'permission_code': 'ledger.accounts.set_default', 'name': 'Set Default Payment Account', 'module': 'ledger', 'scope': 'company'},
    {'id': 13, 'permission_code': 'ledger.accounts.delete', 'name': 'Delete Payment Account', 'module': 'ledger', 'scope': 'company'},
    {'id': 14, 'permission_code': 'lookup.general_expense_category.view', 'name': 'View Expense Categories', 'module': 'settings', 'scope': 'company'},
    {'id': 15, 'permission_code': 'lookup.general_expense_category.create', 'name': 'Add Expense Category', 'module': 'settings', 'scope': 'company'},
    {'id': 16, 'permission_code': 'lookup.general_income_category.view', 'name': 'View Income Categories', 'module': 'settings', 'scope': 'company'},
    {'id': 17, 'permission_code': 'lookup.general_income_category.create', 'name': 'Add Income Category', 'module': 'settings', 'scope': 'company'},
    {'id': 18, 'permission_code': 'settings.roles.view', 'name': 'View Roles & Permission Matrix', 'module': 'settings', 'scope': 'company'},
    {'id': 19, 'permission_code': 'settings.roles.manage', 'name': 'Manage Roles & Permission Toggles', 'module': 'settings', 'scope': 'company'},
    {'id': 20, 'permission_code': 'settings.round_off.view', 'name': 'View Round-Off Settings', 'module': 'settings', 'scope': 'company'},
    {'id': 21, 'permission_code': 'settings.round_off.manage', 'name': 'Configure Round-Off Settings', 'module': 'settings', 'scope': 'company'},
    {'id': 22, 'permission_code': 'lookup.job_type.view', 'name': 'View Job Work Types', 'module': 'settings', 'scope': 'company'},
    {'id': 23, 'permission_code': 'lookup.job_type.create', 'name': 'Add Job Work Type', 'module': 'settings', 'scope': 'company'},
    {'id': 24, 'permission_code': 'ledger.periods.view', 'name': 'View Financial Periods', 'module': 'ledger', 'scope': 'company'},
    {'id': 25, 'permission_code': 'inventory.adjustments.create', 'name': 'Adjust Stock & Reconcile', 'module': 'inventory', 'scope': 'company'},
  ];

  @override
  Future<List<Map<String, dynamic>>> fetchRoles({int? companyId, String? scope}) async => [
        {'id': 101, 'name': 'Accountant', 'code': 'ACCOUNTANT', 'scope': 'company'},
      ];

  @override
  Future<List<Map<String, dynamic>>> fetchSystemPermissions() async => _perms;

  @override
  Future<List<Map<String, dynamic>>> fetchCompanies({int? organisationId}) async => [
        {'id': 1, 'name': 'Alpha Coir'},
      ];

  @override
  Future<List<dynamic>> getUsers({int? companyId, int? organisationId, int limit = 200}) async => const [];

  @override
  Future<List<Map<String, dynamic>>> fetchUserRoleAssignments({int? companyId, int? userId}) async => const [];

  @override
  Future<Map<String, dynamic>?> fetchUserProfile() async => null;

  @override
  Future<List<int>> fetchRolePermissions(int roleId) async => [1, 3, 5, 12];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('Role Permission Tree includes inter-company transfer, export, default payment account, and Daily Ledger -> General Transactions lookups', (tester) async {
    tester.view.physicalSize = const Size(1400, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final cp = _SuperCompanyProvider();
    final fakeApi = _FakeRolePermApiService();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<CompanyProvider>.value(value: cp),
          Provider<ApiService>.value(value: fakeApi),
        ],
        child: MaterialApp(
          home: RolePermissionScreen(
            initialRoleId: 101,
            apiService: fakeApi,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Expand all tree nodes
    final expandAllFinder = find.text('Expand All');
    if (expandAllFinder.evaluate().isNotEmpty) {
      await tester.tap(expandAllFinder);
      await tester.pumpAndSettle();
    }

    // 1. Daily Ledger module leaves
    expect(find.text('Transfer Between Same Company Payment Accounts'), findsOneWidget);
    expect(find.text('Transaction Between Companies (Same Organization)'), findsOneWidget);
    expect(find.text('Download / Export Daily Ledger & Reports'), findsOneWidget);
    expect(find.text('View Financial Periods, Opening/Closing & As-Of Balances'), findsOneWidget);

    // 2. Settings & Config -> Finance -> Payment Accounts -> Set Default Payment Account
    expect(find.text('Set Default Payment Account'), findsOneWidget);

    // 3. Settings & Config -> Daily Ledger -> General Transactions -> Expense & Income Categories
    expect(find.text('General Transactions'), findsOneWidget);
    expect(find.text('View General Expense Categories'), findsOneWidget);
    expect(find.text('View General Income Categories'), findsOneWidget);

    // 4. Settings & Config -> System -> Format & Appearance -> Round-Off Settings & HR & Payroll -> Job Work Types
    expect(find.text('Round-Off Settings'), findsOneWidget);
    expect(find.text('Configure Round-Off Mode, Precision & Method'), findsOneWidget);
    expect(find.text('Job Work Types'), findsOneWidget);
    expect(find.text('View Job Work Types'), findsOneWidget);
    expect(find.text('Adjust Stock & Reconcile (Opening & Current Stock)'), findsOneWidget);
  });

  testWidgets('Organization Level User sees Transaction Between Companies in both Role Permission Tree and Add Transaction modules', (tester) async {
    tester.view.physicalSize = const Size(1400, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final orgPerms = _FakeRolePermApiService._perms
        .map((p) => p['permission_code'].toString())
        .toList();
    final orgCp = _OrgOrCompanyAdminProvider(
      roleName: 'Organization Admin',
      activeCompanyId: 1,
      perms: orgPerms,
    );
    final fakeApi = _FakeRolePermApiService();

    // 1. Add Transaction module list shows Transaction Between Companies
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<CompanyProvider>.value(value: orgCp),
          Provider<ApiService>.value(value: fakeApi),
        ],
        child: const MaterialApp(home: TransactionModuleSelectionScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Transaction Between Companies'), findsOneWidget);

    // 2. Role Permission Tree shows Transaction Between Companies, Set Default, & General Transactions
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<CompanyProvider>.value(value: orgCp),
          Provider<ApiService>.value(value: fakeApi),
        ],
        child: MaterialApp(
          home: RolePermissionScreen(
            initialRoleId: 101,
            apiService: fakeApi,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final expandAllFinder = find.text('Expand All');
    if (expandAllFinder.evaluate().isNotEmpty) {
      await tester.tap(expandAllFinder);
      await tester.pumpAndSettle();
    }

    expect(find.text('Transaction Between Companies (Same Organization)'), findsOneWidget);
    expect(find.text('Set Default Payment Account'), findsOneWidget);
    expect(find.text('General Transactions'), findsOneWidget);
  });

  testWidgets('Company Level User sees Transaction Between Companies in both Role Permission Tree and Add Transaction modules', (tester) async {
    tester.view.physicalSize = const Size(1400, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final compPerms = _FakeRolePermApiService._perms
        .map((p) => p['permission_code'].toString())
        .toList();
    final compCp = _OrgOrCompanyAdminProvider(
      roleName: 'Admin',
      activeCompanyId: 1,
      perms: compPerms,
    );
    final fakeApi = _FakeRolePermApiService();

    // 1. Add Transaction module list shows Transaction Between Companies
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<CompanyProvider>.value(value: compCp),
          Provider<ApiService>.value(value: fakeApi),
        ],
        child: const MaterialApp(home: TransactionModuleSelectionScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Transaction Between Companies'), findsOneWidget);

    // 2. Role Permission Tree shows Transaction Between Companies, Set Default, & General Transactions
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<CompanyProvider>.value(value: compCp),
          Provider<ApiService>.value(value: fakeApi),
        ],
        child: MaterialApp(
          home: RolePermissionScreen(
            initialRoleId: 101,
            apiService: fakeApi,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final expandAllFinder = find.text('Expand All');
    if (expandAllFinder.evaluate().isNotEmpty) {
      await tester.tap(expandAllFinder);
      await tester.pumpAndSettle();
    }

    expect(find.text('Transaction Between Companies (Same Organization)'), findsOneWidget);
    expect(find.text('Set Default Payment Account'), findsOneWidget);
    expect(find.text('General Transactions'), findsOneWidget);
  });
}
