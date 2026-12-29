import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/screens/config_screen.dart';
import 'package:frontend/screens/dashboard_screen.dart';
import 'package:frontend/screens/employees_screen.dart';
import 'package:frontend/screens/hr_screen.dart';
import 'package:frontend/services/api_service.dart';
import 'package:frontend/services/format_service.dart';
import 'package:frontend/widgets/appearance_format_settings_sections.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _HrLookupFakeApi extends ApiService {
  int _nextId = 100;
  final List<Map<String, dynamic>> configItems = [
    {
      'id': 1,
      'category': 'Designation',
      'name': 'Coir Spinner',
      'description': 'Fiber spinning machine operator',
      'sort_order': 1,
      'status': 'Active',
    },
    {
      'id': 2,
      'category': 'Designation',
      'name': 'Helper',
      'description': 'General mill helper',
      'sort_order': 2,
      'status': 'Active',
    },
    {
      'id': 10,
      'category': 'Employee Type',
      'name': 'Company Employee',
      'description': 'Internal payroll staff',
      'sort_order': 1,
      'status': 'Active',
    },
    {
      'id': 11,
      'category': 'Employee Type',
      'name': 'External Employee',
      'description': 'Contractor worker',
      'sort_order': 2,
      'status': 'Active',
    },
    {
      'id': 12,
      'category': 'Employee Type',
      'name': 'Intern / Trainee',
      'description': 'Trainee',
      'sort_order': 3,
      'status': 'Active',
    },
    {
      'id': 13,
      'category': 'Employee Type',
      'name': 'Temporary / Seasonal',
      'description': 'Seasonal workforce',
      'sort_order': 4,
      'status': 'Active',
    },
    {
      'id': 14,
      'category': 'Employee Type',
      'name': 'Consultant',
      'description': 'External advisor',
      'sort_order': 5,
      'status': 'Active',
    },
  ];

  final List<Map<String, dynamic>> employees = [
    {
      'id': 1,
      'name': 'Murugan S',
      'designation': 'Coir Spinner',
      'wage_type': 'Daily',
      'wage_rate': 650.0,
      'daily_working_hours': 8.0,
      'employee_type': 'Company Employee',
      'is_active': true,
    },
    {
      'id': 2,
      'name': 'Velu R',
      'designation': 'Helper',
      'wage_type': 'Daily',
      'wage_rate': 500.0,
      'daily_working_hours': 8.0,
      'employee_type': 'External Employee',
      'is_active': true,
    },
    {
      'id': 3,
      'name': 'Old Retired',
      'designation': 'Helper',
      'wage_type': 'Daily',
      'wage_rate': 400.0,
      'daily_working_hours': 8.0,
      'employee_type': 'Company Employee',
      'is_active': false,
    },
  ];

  Map<String, dynamic>? lastSavedEmployee;
  Map<String, dynamic>? lastUpdatedEmployee;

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
  List<String> getConfigList(String category, List<String> fallback) {
    final active = configItems
        .where(
          (c) =>
              (c['category'] ?? '').toString().toLowerCase() ==
                  category.toLowerCase() &&
              (c['status'] ?? 'Active').toString().toLowerCase() == 'active',
        )
        .map((c) => c['name'].toString())
        .toList();
    return active.isNotEmpty ? active : fallback;
  }

  @override
  Future<List<Map<String, dynamic>>> getAppConfigurations({
    String? category,
    String? status,
  }) async {
    return configItems
        .where((c) {
          if (category != null &&
              category.isNotEmpty &&
              (c['category'] ?? '').toString().toLowerCase() !=
                  category.toLowerCase()) {
            return false;
          }
          if (status != null &&
              status.isNotEmpty &&
              (c['status'] ?? 'Active').toString().toLowerCase() !=
                  status.toLowerCase()) {
            return false;
          }
          return true;
        })
        .map((c) => Map<String, dynamic>.from(c))
        .toList();
  }

  @override
  Future<List<String>> getActiveDesignations() async =>
      getConfigList('Designation', const []);

  @override
  Future<List<String>> getActiveEmployeeTypes() async =>
      getConfigList('Employee Type', const [
        'Company Employee',
        'External Employee',
        'Intern / Trainee',
        'Temporary / Seasonal',
        'Consultant',
      ]);

  @override
  Future<bool> addAppConfiguration(Map<String, dynamic> data) async {
    final cat = (data['category'] ?? '').toString().trim();
    final name = (data['name'] ?? '').toString().trim();
    final dup = configItems.any(
      (c) =>
          (c['category'] ?? '').toString().trim().toLowerCase() ==
              cat.toLowerCase() &&
          (c['name'] ?? '').toString().trim().toLowerCase() ==
              name.toLowerCase(),
    );
    if (dup) {
      throw Exception('Lookup value "$name" already exists in "$cat".');
    }
    configItems.add({
      'id': _nextId++,
      'category': cat,
      'name': name,
      'description': data['description'],
      'sort_order': data['sort_order'] ?? 0,
      'status': data['status'] ?? 'Active',
    });
    return true;
  }

  @override
  Future<bool> updateAppConfiguration(int id, Map<String, dynamic> data) async {
    final idx = configItems.indexWhere((c) => c['id'] == id);
    if (idx < 0) return false;
    configItems[idx] = {...configItems[idx], ...data, 'id': id};
    return true;
  }

  @override
  Future<bool> deleteAppConfiguration(int id) async {
    configItems.removeWhere((c) => c['id'] == id);
    return true;
  }

  @override
  Future<List<dynamic>> getEmployees({
    bool? activeOnly,
    String? employeeType,
    String? wageType,
    String? search,
  }) async =>
      employees.map((e) => Map<String, dynamic>.from(e)).toList();

  @override
  Future<bool> addEmployee(Map<String, dynamic> data) async {
    lastSavedEmployee = Map<String, dynamic>.from(data);
    final created = {...data, 'id': _nextId++, 'is_active': true};
    employees.add(created);
    return true;
  }

  @override
  Future<bool> updateEmployee(int id, Map<String, dynamic> data) async {
    lastUpdatedEmployee = Map<String, dynamic>.from(data);
    final idx = employees.indexWhere((e) => e['id'] == id);
    if (idx >= 0) {
      employees[idx] = {...employees[idx], ...data};
    }
    return true;
  }

  @override
  Future<Map<String, dynamic>> getHrScheduleSettings() async => {
        'std_hours_per_day': 8.0,
        'working_days_per_week': 6.0,
        'paid_holiday_policy': 'Paid',
        'holiday_additional_pay_mode': 'None',
        'holiday_additional_pay_value': 0.0,
      };

  @override
  Future<List<dynamic>> getAttendance(String dateStr) async => [];

  @override
  Future<List<Map<String, dynamic>>> getHolidays({
    String? holidayDate,
    String? fromDate,
    String? toDate,
    bool forAttendance = false,
  }) async =>
      [];

  @override
  Future<List<Map<String, dynamic>>> getEmployeeAccountHistory(int id) async =>
      [];

  @override
  Future<List<Map<String, dynamic>>> getEmployeePayrolls(int id) async => [];

  @override
  Future<Map<String, dynamic>?> getEmployeeAdvanceLedger(
    int id, {
    int? periodId,
    String? toDate,
  }) async =>
      {'has_period': false, 'current_advance_balance': 0.0};

  @override
  Future<double> getEmployeeAdvanceBalance(int id) async => 0.0;

  @override
  Future<double> getEmployeeAdvanceBalanceTillDate(int id, String d) async =>
      0.0;

  Future<List<Map<String, dynamic>>> getExpiryNotifications({
    int days = 30,
  }) async =>
      [];
}

Widget _wrapWithProviders(Widget child, {required _HrLookupFakeApi api}) {
  final cp = CompanyProvider()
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
    );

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

  testWidgets('1. Dashboard and Format Settings display HR & Payroll module naming', (tester) async {
    final api = _HrLookupFakeApi();
    await tester.pumpWidget(_wrapWithProviders(const DashboardScreen(), api: api));
    await tester.pumpAndSettle();

    expect(find.text('HR & Payroll'), findsOneWidget);
    expect(find.text('HR & Employees'), findsNothing);

    await tester.pumpWidget(
      _wrapWithProviders(
        const Scaffold(
          body: SingleChildScrollView(
            child: FormatSettingsPanel(),
          ),
        ),
        api: api,
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Round-Off Settings'));
    await tester.pumpAndSettle();

    expect(find.text('1. HR & Payroll → Conversion Rate'), findsOneWidget);
    expect(find.text('2. HR & Payroll → Payroll → Permission Deduction'), findsOneWidget);
    expect(find.text('3. HR & Payroll → Payroll → Final Net Salary'), findsOneWidget);
    expect(find.textContaining('HR & Employees'), findsNothing);
  });

  testWidgets('2. Settings & Config HR & Payroll shows Designation & Employee Type configs with activate/deactivate & duplicate check', (tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final api = _HrLookupFakeApi();
    await tester.pumpWidget(_wrapWithProviders(const ConfigScreen(), api: api));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(find.text('HR & Payroll'), 300);
    await tester.tap(find.text('HR & Payroll'));
    await tester.pumpAndSettle();

    expect(find.text('Designation Configuration'), findsOneWidget);
    expect(find.text('Employee Type Configuration'), findsOneWidget);

    await tester.scrollUntilVisible(find.text('Designation Configuration'), 200);
    await tester.drag(find.byType(ListView).first, const Offset(0, -160));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Designation Configuration'));
    await tester.pumpAndSettle();

    expect(find.text('Coir Spinner'), findsOneWidget);
    expect(find.text('Helper'), findsOneWidget);

    // Duplicate prevention test
    await tester.tap(find.byKey(const Key('app_config_add_designation')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, 'coir spinner');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(find.textContaining('already exists'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    // Quick deactivate & re-activate without overflow
    await tester.tap(find.byKey(const Key('app_config_toggle_1')));
    await tester.pumpAndSettle();
    expect(find.text('Inactive'), findsNWidgets(2));

    await tester.tap(find.byKey(const Key('app_config_toggle_1')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('3. Add Employee Designation searchable dropdown navigates to Designation Config & returns with form data preserved', (tester) async {
    final api = _HrLookupFakeApi();
    await tester.pumpWidget(
      _wrapWithProviders(const Scaffold(body: EmployeesTab()), api: api),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Add Employee'));
    await tester.pumpAndSettle();

    // Designation placeholder shows ONLY "Select Designation" without overlapping "Search or select"
    expect(find.text('Select Designation'), findsOneWidget);
    expect(find.textContaining('Search or select designation'), findsNothing);

    // Fill initial employee fields before adding a new designation
    await tester.enterText(find.widgetWithText(TextFormField, 'Name *'), 'Ramesh Kumar');
    await tester.enterText(find.widgetWithText(TextFormField, 'Phone'), '9876543210');

    // Open searchable Designation picker
    await tester.ensureVisible(find.byKey(const Key('emp_add_designation_dropdown')));
    await tester.tap(find.byKey(const Key('emp_add_designation_dropdown')));
    await tester.pumpAndSettle();

    expect(find.text('Coir Spinner'), findsOneWidget);
    expect(find.byKey(const Key('searchable_lookup_add_designation')), findsOneWidget);

    // Click + Add Designation -> opens Designation Configuration -> auto-opens Add dialog
    await tester.tap(find.byKey(const Key('searchable_lookup_add_designation')));
    await tester.pumpAndSettle();

    expect(find.text('Designation Configuration'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField).first, 'Boiler Operator');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    // Returned cleanly to Add Employee with "Boiler Operator" selected & previous fields preserved!
    expect(find.text('Boiler Operator'), findsOneWidget);
    expect(find.text('Ramesh Kumar'), findsOneWidget);
    expect(find.text('9876543210'), findsOneWidget);
  });

  testWidgets('4. Newly added Employee Type propagates to Employees & Attendance filters and collapsible groups', (tester) async {
    final api = _HrLookupFakeApi();
    await api.addAppConfiguration({
      'category': 'Employee Type',
      'name': 'Security Staff',
      'status': 'Active',
      'sort_order': 6,
    });
    api.employees.add({
      'id': 4,
      'name': 'Anand Security',
      'designation': 'Guard',
      'wage_type': 'Daily',
      'wage_rate': 600.0,
      'daily_working_hours': 8.0,
      'employee_type': 'Security Staff',
      'is_active': true,
    });

    // Check EmployeesTab
    await tester.pumpWidget(
      _wrapWithProviders(const Scaffold(body: EmployeesTab()), api: api),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('emp_group_Security Staff__Daily_false')), findsOneWidget);
    expect(find.byKey(const Key('emp_group_External Employee__Daily_false')), findsOneWidget);
    expect(find.byKey(const Key('inactive_employees_section_false')), findsOneWidget);

    await tester.tap(find.byKey(const Key('emp_type_filter_dropdown')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Security Staff'), findsWidgets);
    await tester.tap(find.textContaining('Security Staff').last);
    await tester.pumpAndSettle();
    expect(find.text('Anand Security'), findsOneWidget);

    // Unmount EmployeesTab cleanly before mounting AttendanceViewerTab
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();

    // Check AttendanceViewerTab preserves same grouping & filter
    await tester.pumpWidget(
      _wrapWithProviders(const Scaffold(body: AttendanceViewerTab()), api: api),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('Security Staff • Daily'), findsOneWidget);
    expect(find.byKey(const Key('att_inactive_employees_section')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('5. Employee Info preserves legacy designation & shows searchable picker', (tester) async {
    final api = _HrLookupFakeApi();
    await tester.pumpWidget(
      _wrapWithProviders(
        EmployeeDetailScreen(
          employee: const {
            'id': 9,
            'name': 'Palani M',
            'designation': 'Legacy Master',
            'wage_type': 'Daily',
            'wage_rate': 500.0,
            'daily_working_hours': 8.0,
            'employee_type': 'Company Employee',
            'is_active': true,
          },
          onEmployeeUpdated: () {},
        ),
        api: api,
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Employee Info'));
    await tester.pumpAndSettle();

    expect(find.text('Legacy Master'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('emp_edit_designation_dropdown')));
    await tester.tap(find.byKey(const Key('emp_edit_designation_dropdown')));
    await tester.pumpAndSettle();

    expect(find.text('Existing saved value'), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('searchable_lookup_search_designation')),
      'Spinner',
    );
    await tester.pumpAndSettle();
    expect(find.text('Coir Spinner'), findsOneWidget);
    await tester.tap(find.text('Coir Spinner'));
    await tester.pumpAndSettle();

    expect(find.text('Coir Spinner'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('6. Add Employee Type searchable dropdown adds new Employee Type via Settings & Config, preserves form & respects RBAC', (tester) async {
    final api = _HrLookupFakeApi();
    await tester.pumpWidget(
      _wrapWithProviders(const Scaffold(body: EmployeesTab()), api: api),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Add Employee'));
    await tester.pumpAndSettle();

    await tester.enterText(find.widgetWithText(TextFormField, 'Name *'), 'Kavitha Devi');
    await tester.enterText(find.widgetWithText(TextFormField, 'Phone'), '9123456780');

    // Open searchable Employee Type picker -> shows + Add Employee Type
    await tester.ensureVisible(find.byKey(const Key('emp_add_type_dropdown')));
    await tester.tap(find.byKey(const Key('emp_add_type_dropdown')));
    await tester.pumpAndSettle();

    expect(find.text('Select Employee Type'), findsOneWidget);
    expect(find.byKey(const Key('searchable_lookup_add_employee_type')), findsOneWidget);

    await tester.tap(find.byKey(const Key('searchable_lookup_add_employee_type')));
    await tester.pumpAndSettle();

    expect(find.text('Employee Type Configuration'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField).first, 'Night Shift Crew');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    // Auto-selected in Add Employee form & entered form fields preserved
    expect(find.text('Night Shift Crew'), findsWidgets);
    expect(find.text('Kavitha Devi'), findsOneWidget);
    expect(find.text('9123456780'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Close Add Employee dialog before checking ReadOnly RBAC gating
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    // Unmount and mount with ReadOnly CompanyProvider -> + Add Employee Type must be hidden
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();

    final readOnlyCp = CompanyProvider()
      ..isGlobalAdmin = false
      ..currentCompanyId = 1
      ..companyName = 'SS Coir Mill'
      ..currentRole = 'ReadOnly';
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiService>.value(value: api),
          ChangeNotifierProvider<CompanyProvider>.value(value: readOnlyCp),
        ],
        child: const MaterialApp(
          home: Scaffold(body: EmployeesTab()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Open Employee Info via direct detail screen to confirm RBAC hides add button
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiService>.value(value: api),
          ChangeNotifierProvider<CompanyProvider>.value(value: readOnlyCp),
        ],
        child: MaterialApp(
          home: EmployeeDetailScreen(
            employee: const {
              'id': 11,
              'name': 'Viewer Only',
              'designation': 'Spinner',
              'wage_type': 'Daily',
              'wage_rate': 500.0,
              'daily_working_hours': 8.0,
              'employee_type': 'Company Employee',
              'is_active': true,
            },
            onEmployeeUpdated: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Employee Info'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('emp_edit_type_dropdown')));
    await tester.tap(find.byKey(const Key('emp_edit_type_dropdown')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('searchable_lookup_add_employee_type')), findsNothing);
    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
