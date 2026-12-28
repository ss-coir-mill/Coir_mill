import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/screens/about_trakly_screen.dart';
import 'package:frontend/screens/admin/role_permission_screen.dart';
import 'package:frontend/screens/billing_screen.dart';
import 'package:frontend/screens/config/asset_configuration_screen.dart';
import 'package:frontend/screens/employees_screen.dart';
import 'package:frontend/screens/hr_screen.dart';
import 'package:frontend/screens/login_screen.dart';
import 'package:frontend/screens/production_tab.dart';
import 'package:frontend/services/api_service.dart';
import 'package:frontend/services/format_service.dart';

class _TraklyTestApi extends ApiService {
  int getRawMaterialsCalls = 0;
  int getProductionEntriesCalls = 0;
  int getInvoicesCalls = 0;
  int getEmployeesCalls = 0;

  @override
  Future<void> initBaseUrl() async {}

  @override
  Future<String> getSavedUsername() async => 'admin';

  @override
  Future<Map<String, dynamic>?> getCompanyProfile() async => {
        'id': 1,
        'name': 'Trakly Test Mill',
        'company_name': 'Trakly Test Mill',
      };

  @override
  Future<void> loadAppConfigurationsCache() async {}

  @override
  List<String> getConfigList(String category, List<String> defaults) => defaults;

  @override
  Future<List<Map<String, dynamic>>> getAppConfigurations({
    String? category,
    String? status,
  }) async {
    if (category == 'Payment Account') {
      return [
        {'id': 1, 'name': 'Cash Main', 'type': 'Cash', 'status': 'Active'},
      ];
    }
    return [];
  }

  @override
  Future<List<dynamic>> getEmployees({bool? activeOnly, String? employeeType, String? wageType, String? search}) async {
    getEmployeesCalls++;
    return [
      {
        'id': 11,
        'name': 'Karthik Raja',
        'designation': 'Spinner',
        'wage_type': 'Daily',
        'wage_rate': 1000.0,
        'daily_working_hours': 8.0,
        'employee_type': 'Company Employee',
        'is_active': true,
      },
    ];
  }

  @override
  Future<List<dynamic>> getRawMaterials() async {
    getRawMaterialsCalls++;
    return [];
  }

  @override
  Future<List<dynamic>> getProductionEntries({int? productId}) async {
    getProductionEntriesCalls++;
    return [];
  }

  @override
  Future<List<dynamic>> getInvoices({int? skip, int? limit}) async {
    getInvoicesCalls++;
    return [];
  }

  @override
  Future<List<dynamic>> getProducts() async => [];

  @override
  Future<List<dynamic>> getVendors() async => [];

  @override
  Future<List<dynamic>> getClients() async => [];

  @override
  Future<List<dynamic>> getRatios() async => [];

  Future<Map<String, dynamic>?> getPayrollPreview({
    required String fromDate,
    required String toDate,
    required List<String> wageTypes,
    required List<int> employeeIds,
  }) async =>
      {'employees': [], 'total_employees': 0};

  @override
  Future<List<Map<String, dynamic>>> getEmployeeAccountHistory(int employeeId) async => [
        {
          'id': 101,
          'employee_id': employeeId,
          'date': '2026-12-16',
          'description': 'Advance',
          'amount': 3000.0,
          'payroll_id': 88,
          'payment_account': 'HDFC Bank',
          'is_excess_salary_advance': 1,
          'reference': 'ADV-PR-88',
          'remarks': 'Excess salary payment allocated to Employee Advance',
        },
        {
          'id': -501,
          'is_general_party_txn': true,
          'txn_type': 'Credit',
          'source_record_id': 501,
          'employee_id': employeeId,
          'date': '2026-12-18',
          'description': 'Advance Deduction',
          'display_label': 'Advance Repayment Cash',
          'amount': 1200.0,
          'payment_account': 'Cash Main',
          'remarks': 'Returned in cash',
        },
      ];

  @override
  Future<List<Map<String, dynamic>>> getEmployeePayrolls(int employeeId) async => [];

  @override
  Future<List<Map<String, dynamic>>> getPayrollHistory() async => [];

  @override
  Future<Map<String, dynamic>?> getEmployeeAdvanceLedger(int employeeId, {int? periodId, String? toDate}) async => {
        'has_period': false,
        'current_advance_balance': 1800.0,
      };

  @override
  Future<double> getEmployeeAdvanceBalance(int employeeId) async => 1800.0;

  @override
  Future<double> getEmployeeAdvanceBalanceTillDate(int employeeId, String tillDate) async => 1800.0;

  @override
  Future<List<Map<String, dynamic>>> getPayrollDetail(int payrollId) async => [];

  @override
  Future<Map<String, dynamic>> getPayrollDeductionBreakdown(int payrollId) async => {
        'permission_entries': [],
        'advance_entries': [],
      };

  Future<List<Map<String, dynamic>>> getAssetTypes({bool includeInactive = false}) async => [
        {
          'id': 1,
          'name': 'Coir Baling Press Machines',
          'code': 'BALING_PRESS',
          'category': 'Factory & Manufacturing Machinery',
          'description': 'Heavy hydraulic press machinery.',
          'icon': 'precision_manufacturing',
          'current_version': 2,
          'is_active': true,
          'is_maintenance_enabled': true,
          'show_core_specifications': true,
          'field_schema': [],
          'asset_document_rules': [],
          'maintenance_document_rules': [],
        },
      ];

  Future<List<dynamic>> fetchUsers() async => getUsers();

  @override
  Future<List<dynamic>> getUsers({int? organisationId, int? companyId, int limit = 500}) async => [
        {'id': 101, 'username': 'u1', 'name': 'User One', 'role': 'Manager', 'organization_id': 10, 'company_id': 1},
        {'id': 102, 'username': 'u2', 'name': 'User Two', 'role': 'Supervisor', 'organization_id': 10, 'company_id': 1},
        {'id': 103, 'username': 'u3', 'name': 'User Three', 'role': 'User', 'organization_id': 10, 'company_id': 1},
        {'id': 104, 'username': 'u4', 'name': 'User Four', 'role': 'ReadOnly', 'organization_id': 10, 'company_id': 1},
        {'id': 105, 'username': 'u5', 'name': 'User Five', 'role': 'Admin', 'organization_id': 10, 'company_id': 1},
      ];

  @override
  Future<List<Map<String, dynamic>>> fetchRoles({int? companyId, String? scope}) async => [
        {'id': 1, 'name': 'SuperAdmin', 'scope': 'system', 'is_system_role': true},
        {'id': 2, 'name': 'Manager', 'scope': 'company', 'organisation_id': 10},
        {'id': 3, 'name': 'Supervisor', 'scope': 'company', 'organisation_id': 10},
        {'id': 4, 'name': 'User', 'scope': 'company', 'organisation_id': 10},
        {'id': 5, 'name': 'ReadOnly', 'scope': 'company', 'organisation_id': 10},
        {'id': 6, 'name': 'Admin', 'scope': 'company', 'organisation_id': 10},
      ];

  @override
  Future<List<Map<String, dynamic>>> fetchSystemPermissions() async => [
        {'id': 10, 'permission_code': 'sales.orders.view', 'module': 'sales', 'action': 'view', 'scope': 'company'},
      ];

  @override
  Future<List<Map<String, dynamic>>> fetchCompanies({int? organisationId}) async => [
        {'id': 1, 'name': 'Trakly Test Mill', 'organization_id': 10},
      ];

  @override
  Future<List<Map<String, dynamic>>> fetchUserRoleAssignments({int? companyId, int? userId}) async => [];

  @override
  Future<List<String>> fetchUserEffectivePermissions(int companyId, int userId, String role) async => [
        'sales.orders.view',
      ];
}

Widget _wrapWithProviders(Widget child, {required _TraklyTestApi api, CompanyProvider? company}) {
  final cp = company ??
      (CompanyProvider()
        ..currentCompanyId = 1
        ..companyName = 'Trakly Test Mill'
        ..currentOrgId = 10
        ..currentRole = 'SuperAdmin'
        ..isGlobalAdmin = true
        ..userGlobalRole = 'SuperAdmin'
        ..setAvailableEntities(
          orgs: [
            {'id': 10, 'name': 'Org'},
          ],
          companies: [
            {
              'id': 1,
              'name': 'Trakly Test Mill',
              'role': 'SuperAdmin',
              'permissions': ['*:*'],
            },
          ],
          userRole: 'SuperAdmin',
          isGlobalAdmin: true,
          permissions: ['*:*'],
        ));

  return MultiProvider(
    providers: [
      Provider<ApiService>.value(value: api),
      ChangeNotifierProvider<CompanyProvider>.value(value: cp),
      ChangeNotifierProvider<FormatService>.value(value: FormatService.instance),
    ],
    child: MaterialApp(home: child),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('1. Trakly Login page has logo, tagline, password toggle, Remember Me & Forgot Password', (tester) async {
    final api = _TraklyTestApi();
    await tester.pumpWidget(_wrapWithProviders(const LoginScreen(), api: api));
    await tester.pumpAndSettle();

    expect(find.text('Trakly'), findsWidgets);
    expect(find.text('Factory Accounts & Operations, Simplified.'), findsWidgets);
    expect(find.byKey(const Key('login_username_field')), findsOneWidget);
    expect(find.byKey(const Key('login_password_field')), findsOneWidget);
    expect(find.byKey(const Key('login_toggle_password_btn')), findsOneWidget);
    expect(find.byKey(const Key('login_remember_me_checkbox')), findsOneWidget);
    expect(find.byKey(const Key('login_forgot_password_btn')), findsOneWidget);

    await tester.tap(find.byKey(const Key('login_forgot_password_btn')));
    await tester.pumpAndSettle();
    expect(find.text('Password Reset Assistance'), findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    await tester.pumpWidget(_wrapWithProviders(const AboutTraklyScreen(), api: api));
    await tester.pumpAndSettle();
    expect(find.text('About Trakly'), findsOneWidget);
    expect(find.text('Factory Accounts & Operations, Simplified.'), findsOneWidget);
    expect(find.text('Daily Ledger & Financial Periods'), findsOneWidget);
  });

  testWidgets('2. Create Payroll From Date defaults to 1st of current month & Payslip shows excess advance preview', (tester) async {
    final api = _TraklyTestApi();
    await tester.pumpWidget(_wrapWithProviders(const HrEmployeesScreen(initialTabIndex: 3), api: api));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Create Payroll'));
    await tester.pumpAndSettle();

    final now = DateTime.now();
    final firstOfMonth = DateTime(now.year, now.month, 1);
    final formattedFirst = FormatService.formatDate(firstOfMonth);
    expect(find.text(formattedFirst), findsWidgets);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    await tester.pumpWidget(
      _wrapWithProviders(
        PayslipScreen(
          payroll: const {
            'id': 88,
            'employee_id': 11,
            'employee_name': 'Karthik Raja',
            'from_date': '2026-12-01',
            'to_date': '2026-12-15',
            'wage_type': 'Daily',
            'attendance_salary': 15000.0,
            'jobwork_salary': 0.0,
            'gross_salary': 15000.0,
            'permission_deduction': 0.0,
            'advance_deduction': 0.0,
            'net_salary': 15000.0,
            'paid_amount': 0.0,
            'balance': 15000.0,
            'status': 'Unpaid',
          },
          onUpdated: () {},
        ),
        api: api,
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('payslip_payment_paid_field')), '18000');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('payslip_excess_advance_preview_card')), findsOneWidget);
    expect(find.text('Excess Payment → Employee Advance Allocation'), findsOneWidget);
  });

  testWidgets('3. Employee Account Ledger distinguishes excess advance and repayment reduction', (tester) async {
    final api = _TraklyTestApi();
    await tester.pumpWidget(
      _wrapWithProviders(
        EmployeeDetailScreen(
          employee: const {'id': 11, 'name': 'Karthik Raja', 'wage_type': 'Daily', 'wage_rate': 1000.0},
          onEmployeeUpdated: () {},
        ),
        api: api,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Account Ledger'), findsWidgets);
    expect(find.textContaining('Excess Salary → Employee Advance'), findsOneWidget);
    expect(find.textContaining('Advance Repayment'), findsOneWidget);
    expect(find.textContaining('1800.00'), findsOneWidget);
  });

  testWidgets('4. Billing & Operations Refresh reloads active Production tab without redirecting to Purchases', (tester) async {
    final api = _TraklyTestApi();
    await tester.pumpWidget(_wrapWithProviders(const BillingScreen(initialTabName: 'Production'), api: api));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('production_add_btn')), findsOneWidget);
    final initialProdCalls = api.getProductionEntriesCalls;
    final initialPurCalls = api.getRawMaterialsCalls;

    await tester.tap(find.text('Refresh'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('production_add_btn')), findsOneWidget);
    expect(api.getProductionEntriesCalls, greaterThan(initialProdCalls));
    expect(api.getRawMaterialsCalls, equals(initialPurCalls));
  });

  testWidgets('5. Asset Configuration mobile shows labeled Add Category button without overflow', (tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final api = _TraklyTestApi();
    await tester.pumpWidget(_wrapWithProviders(const AssetConfigurationScreen(), api: api));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('asset_config_add_category_btn')), findsOneWidget);
    expect(find.text('Add Category'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('6. Role Permissions User Effective Capabilities displays all >3 eligible users', (tester) async {
    final api = _TraklyTestApi();
    await tester.pumpWidget(_wrapWithProviders(RolePermissionScreen(apiService: api), api: api));
    await tester.pumpAndSettle();

    await tester.tap(find.text('User Effective Capabilities'));
    await tester.pumpAndSettle();

    expect(find.text('5 Eligible Users'), findsOneWidget);
  });

  testWidgets('7. Restricted user hides unauthorized Create/Add actions across modules', (tester) async {
    final api = _TraklyTestApi();
    final readOnlyCp = CompanyProvider()
      ..currentCompanyId = 1
      ..companyName = 'Trakly Test Mill'
      ..currentOrgId = 10
      ..currentRole = 'ReadOnly'
      ..isGlobalAdmin = false;
    readOnlyCp.setAvailableEntities(
      orgs: [
        {'id': 10, 'name': 'Org'},
      ],
      companies: [
        {
          'id': 1,
          'name': 'Trakly Test Mill',
          'role': 'ReadOnly',
          'permissions': ['sales.orders.view', 'production.reports.view'],
        },
      ],
      userRole: 'ReadOnly',
      isGlobalAdmin: false,
      permissions: ['sales.orders.view', 'production.reports.view'],
    );

    await tester.pumpWidget(_wrapWithProviders(const Scaffold(body: ProductionTab()), api: api, company: readOnlyCp));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('production_add_btn')), findsNothing);
  });
}
