import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/screens/employees_screen.dart';
import 'package:frontend/screens/hr_screen.dart';
import 'package:frontend/services/api_service.dart';
import 'package:frontend/services/app_update_service.dart';
import 'package:frontend/utils/employee_type_helper.dart';
import 'package:frontend/widgets/app_update_dialog.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _GroupedHrFakeApi extends ApiService {
  final List<dynamic> mockEmployees;
  final List<dynamic> mockAttendance;
  final List<Map<String, dynamic>> savedAttendanceCalls = [];

  _GroupedHrFakeApi({
    required this.mockEmployees,
    this.mockAttendance = const [],
  });

  @override
  Future<List<dynamic>> getEmployees() async => mockEmployees;

  @override
  List<String> getConfigList(String category, List<String> fallback) => fallback;

  @override
  Future<Map<String, dynamic>> getHrScheduleSettings() async => {
        'std_hours_per_day': 8.0,
        'working_days_per_week': 6.0,
        'paid_holiday_policy': 'Paid',
        'holiday_additional_pay_mode': 'None',
        'holiday_additional_pay_value': 0.0,
      };

  @override
  Future<List<dynamic>> getAttendance(String dateStr) async => mockAttendance;

  @override
  Future<List<Map<String, dynamic>>> getHolidays({
    String? holidayDate,
    String? fromDate,
    String? toDate,
    bool forAttendance = false,
  }) async =>
      [];

  @override
  Future<List<Map<String, dynamic>>> getPayrollHistory() async => [];

  @override
  Future<int> createPayroll(
    String fromDate,
    String toDate,
    List<String> targetWageTypes,
    List<int> selectedEmployeeIds, {
    bool allowDuplicatePeriod = false,
    String? remarks,
  }) async {
    lastCreatePayrollEmployeeIds = List<int>.from(selectedEmployeeIds);
    return selectedEmployeeIds.length;
  }

  List<int>? lastCreatePayrollEmployeeIds;

  @override
  Future<bool> saveAttendanceRecord(Map<String, dynamic> data) async {
    savedAttendanceCalls.add(Map<String, dynamic>.from(data));
    return true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AppUpdateService.resetSessionForTest();
  });

  final sampleEmployees = <Map<String, dynamic>>[
    {
      'id': 1,
      'name': 'Ramesh',
      'designation': 'Spinner',
      'phone': '111',
      'wage_type': 'Daily',
      'wage_rate': 700,
      'daily_working_hours': 8.0,
      'employee_type': null,
      'is_active': true,
    },
    {
      'id': 2,
      'name': 'Vikram',
      'designation': 'Fitter',
      'phone': '222',
      'wage_type': 'Hourly',
      'wage_rate': 150,
      'daily_working_hours': 8.0,
      'employee_type': 'External Employee',
      'is_active': true,
    },
    {
      'id': 3,
      'name': 'Suresh Inactive',
      'designation': 'Helper',
      'phone': '333',
      'wage_type': 'Daily',
      'wage_rate': 500,
      'daily_working_hours': 8.0,
      'employee_type': 'Company Employee',
      'is_active': false,
    },
  ];

  CompanyProvider makeCompanyProvider() {
    final cp = CompanyProvider();
    cp.isGlobalAdmin = false;
    cp.setActiveCompany(ApiService(), {
      'id': 100008,
      'name': 'SS Coir Mill',
      'code': 'SSCM',
      'role': 'Manager',
      'permissions': [
        'hr.view',
        'hr.employees.view',
        'hr.attendance.view',
        'hr.attendance.mark',
        'hr.attendance.permission_entry',
      ],
    });
    return cp;
  }

  group('EmployeeTypeHelper', () {
    test('exposes all 5 canonical employee types and consistent grouping', () {
      expect(
        EmployeeTypeHelper.options,
        const [
          'Company Employee',
          'External Employee',
          'Intern / Trainee',
          'Temporary / Seasonal',
          'Consultant',
        ],
      );
      expect(EmployeeTypeHelper.normalize(null), 'Company Employee');
      final grouped = EmployeeTypeHelper.partitionAndGroup(
        sampleEmployees,
        selectedCategory: 'ALL',
        selectedEmployeeType: 'ALL',
      );
      expect(grouped.companyActive.map((e) => e['name']).toList(), ['Ramesh']);
      expect(grouped.otherActiveGroups.length, 1);
      expect(grouped.otherActiveGroups.first.title, 'External Employee • Hourly (1)');
      expect(grouped.inactive.map((e) => e['name']).toList(), ['Suresh Inactive']);
    });
  });

  group('Employees & Attendance Grouping, Dropdown Filters, Search & Inactive Guard', () {
    testWidgets('EmployeesTab defaults to Company Employees, collapses others/inactive, and searches across all groups',
        (tester) async {
      final api = _GroupedHrFakeApi(mockEmployees: sampleEmployees);
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api),
            ChangeNotifierProvider<CompanyProvider>.value(value: makeCompanyProvider()),
          ],
          child: const MaterialApp(home: Scaffold(body: EmployeesTab())),
        ),
      );
      await tester.pumpAndSettle();

      // Active Company Employee shown by default; External & Inactive start collapsed
      expect(find.text('Ramesh'), findsOneWidget);
      expect(find.text('External Employee • Hourly (1)'), findsOneWidget);
      expect(find.text('Vikram'), findsNothing);
      expect(find.text('Inactive Employees (1)'), findsOneWidget);
      expect(find.text('Suresh Inactive'), findsNothing);

      // Search finds employees inside collapsed External & Inactive sections
      await tester.enterText(find.byKey(const Key('emp_list_search_field')), 'Vikram');
      await tester.pumpAndSettle();
      expect(find.descendant(of: find.byType(ListTile), matching: find.text('Vikram')), findsOneWidget);

      await tester.enterText(find.byKey(const Key('emp_list_search_field')), 'Suresh');
      await tester.pumpAndSettle();
      expect(find.descendant(of: find.byType(ListTile), matching: find.text('Suresh Inactive')), findsOneWidget);
    });

    testWidgets('AttendanceTab groups employees consistently and excludes inactive employees unless explicitly enabled',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final api = _GroupedHrFakeApi(mockEmployees: sampleEmployees);
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api),
            ChangeNotifierProvider<CompanyProvider>.value(value: makeCompanyProvider()),
          ],
          child: const MaterialApp(home: Scaffold(body: AttendanceTab())),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('att_category_filter_dropdown')), findsOneWidget);
      expect(find.byKey(const Key('att_type_filter_dropdown')), findsOneWidget);
      expect(find.text('Ramesh'), findsOneWidget);
      expect(find.text('External Employee • Hourly (1)'), findsOneWidget);
      expect(find.text('Vikram'), findsNothing);
      expect(find.text('Inactive Employees (1)'), findsOneWidget);
      expect(find.text('Suresh Inactive'), findsNothing);

      // Search expands & reveals matching inactive employee in AttendanceTab
      await tester.enterText(find.byKey(const Key('att_search_field')), 'Vikram');
      await tester.pumpAndSettle();
      expect(find.text('Vikram'), findsWidgets);

      await tester.enterText(find.byKey(const Key('att_search_field')), '');
      await tester.pumpAndSettle();

      // Register attendance without expanding/enabling Inactive Employee -> must save active employees only (1 & 2), NOT 3
      await tester.tap(find.text('Register Attendance'));
      await tester.pumpAndSettle();
      final savedIds = api.savedAttendanceCalls.map((c) => c['employee_id']).toList();
      expect(savedIds, containsAll([1, 2]));
      expect(savedIds, isNot(contains(3)));
    });

    testWidgets('AttendanceTab preserves existing attendance entry on date for inactive employees',
        (tester) async {
      final api = _GroupedHrFakeApi(
        mockEmployees: sampleEmployees,
        mockAttendance: [
          {
            'id': 99,
            'employee_id': 3,
            'status': 'Half Day',
            'hours_worked': 4.0,
            'permission_hours': 0.0,
            'permission_reason': '',
            'notes': '',
            'is_closed': false,
          },
        ],
      );
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api),
            ChangeNotifierProvider<CompanyProvider>.value(value: makeCompanyProvider()),
          ],
          child: const MaterialApp(home: Scaffold(body: AttendanceTab())),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Register Attendance'));
      await tester.pumpAndSettle();
      final savedById = {
        for (final c in api.savedAttendanceCalls) c['employee_id']: c['status'],
      };
      expect(savedById[3], 'Half Day');
    });

    testWidgets('AttendanceViewerTab renders Search, Category/Type dropdowns, collapsible groups & search across collapsed/inactive', (tester) async {
      final api = _GroupedHrFakeApi(mockEmployees: sampleEmployees);
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api),
            ChangeNotifierProvider<CompanyProvider>.value(value: makeCompanyProvider()),
          ],
          child: const MaterialApp(home: Scaffold(body: AttendanceViewerTab())),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      expect(find.byKey(const Key('att_search_field')), findsOneWidget);
      expect(find.byKey(const Key('att_category_filter_dropdown')), findsOneWidget);
      expect(find.byKey(const Key('att_type_filter_dropdown')), findsOneWidget);

      // Default view shows Active Company Employee, collapses non-Company & Inactive
      expect(find.text('Company Employees (1)'), findsOneWidget);
      expect(find.text('Ramesh'), findsOneWidget);
      expect(find.text('External Employee • Hourly (1)'), findsOneWidget);
      expect(find.text('Vikram'), findsNothing);
      expect(find.text('Inactive Employees (1)'), findsOneWidget);
      expect(find.text('Suresh Inactive'), findsNothing);

      // Expand non-Company group manually -> shows Vikram
      await tester.tap(find.byKey(const Key('att_group_External Employee__Hourly')));
      await tester.pumpAndSettle();
      expect(find.text('Vikram'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Collapse again -> hides Vikram
      await tester.tap(find.byKey(const Key('att_group_External Employee__Hourly')));
      await tester.pumpAndSettle();
      expect(find.text('Vikram'), findsNothing);

      // Search finds across collapsed non-Company and Inactive groups
      await tester.enterText(find.byKey(const Key('att_search_field')), 'Suresh');
      await tester.pumpAndSettle();
      expect(find.text('Suresh Inactive'), findsOneWidget);
      expect(find.text('Ramesh'), findsNothing);

      // Clear search restores default collapsed state
      await tester.enterText(find.byKey(const Key('att_search_field')), '');
      await tester.pumpAndSettle();
      expect(find.text('Ramesh'), findsOneWidget);
      expect(find.text('Vikram'), findsNothing);
      expect(find.text('Suresh Inactive'), findsNothing);

      // Filter by Employee Type dropdown -> External Employee auto-expands External group
      await tester.tap(find.byKey(const Key('att_type_filter_dropdown')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('External Employee (1)').last);
      await tester.pumpAndSettle();
      expect(find.text('Vikram'), findsOneWidget);
      expect(find.text('Ramesh'), findsNothing);
    });

    testWidgets('Create Payroll dialog displays Employee Type options, other employee types, search & creates payroll for External Employee', (tester) async {
      final api = _GroupedHrFakeApi(
        mockEmployees: [
          ...sampleEmployees,
          {
            'id': 4,
            'name': 'Karan Piece',
            'designation': 'Binder',
            'phone': '444',
            'wage_type': 'Per Unit',
            'wage_rate': 12,
            'daily_working_hours': 8.0,
            'employee_type': 'Consultant',
            'is_active': true,
          },
        ],
      );
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api),
            ChangeNotifierProvider<CompanyProvider>.value(value: makeCompanyProvider()..isGlobalAdmin = true),
          ],
          child: const MaterialApp(home: Scaffold(body: WagesTab())),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Create Payroll'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      expect(find.byKey(const Key('payroll_emp_search_field')), findsOneWidget);
      expect(find.byKey(const Key('payroll_category_filter_dropdown')), findsOneWidget);
      expect(find.byKey(const Key('payroll_type_filter_dropdown')), findsOneWidget);

      // Company Employees expanded, Other Employee Types & Inactive collapsible
      expect(find.text('Company Employees (1)'), findsOneWidget);
      expect(find.text('Ramesh'), findsOneWidget);
      expect(find.text('External Employee • Hourly (1)'), findsOneWidget);
      expect(find.text('Consultant • Per Unit (1)'), findsOneWidget);
      expect(find.text('Inactive Employees (1)'), findsOneWidget);

      // Selecting External Employee from Employee Type dropdown exposes Vikram
      await tester.tap(find.byKey(const Key('payroll_type_filter_dropdown')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('External Employee (1)').last);
      await tester.pumpAndSettle();
      expect(find.text('Vikram'), findsOneWidget);

      // Select Vikram and submit Create Payroll
      await tester.ensureVisible(find.text('Vikram'));
      await tester.tap(find.text('Vikram'));
      await tester.pumpAndSettle();

      final createBtn = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.widgetWithText(FilledButton, 'Create Payroll'),
      );
      await tester.tap(createBtn);
      await tester.pumpAndSettle();

      expect(api.lastCreatePayrollEmployeeIds, equals([2]));
    });
  });

  group('Update Now Unsaved Work Guard', () {
    testWidgets('pauses automatic check when unsaved work is registered and warns in dialog', (tester) async {
      SharedPreferences.setMockInitialValues({'custom_base_url': 'https://api.am.veininfotech.com'});
      AppUpdateService.registerUnsavedWork('General Transaction');
      expect(AppUpdateService.hasUnsavedWork, isTrue);

      final cp = CompanyProvider();
      cp.setAvailableEntities(
        userRole: 'Accountant',
        isGlobalAdmin: false,
        companies: [
          {'id': 100008, 'name': 'SS Coir Mill'},
        ],
        permissions: ['ledger.daily.view'],
      );

      const sampleUpdate = AppUpdateInfo(
        latestVersion: '1.0.99',
        buildNumber: 99,
        tag: 'v1.0.99',
        releaseNotes: 'Test update',
        mandatory: false,
        apkUrl: 'https://api.am.veininfotech.com/app/download-apk',
        directApkUrl: '',
        repoReleasesUrl: 'https://am.veininfotech.com',
      );

      await tester.pumpWidget(
        ChangeNotifierProvider<CompanyProvider>.value(
          value: cp,
          child: const MaterialApp(
            home: Scaffold(
              body: AppUpdateDialog(update: sampleUpdate),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Update Status:'), findsOneWidget);
      expect(find.text('Paused (unsaved work open)'), findsOneWidget);

      AppUpdateService.unregisterUnsavedWork('General Transaction');
      expect(AppUpdateService.hasUnsavedWork, isFalse);
    });
  });
}
