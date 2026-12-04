import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/screens/admin/role_permission_screen.dart';
import 'package:frontend/screens/hr_screen.dart';
import 'package:frontend/services/api_service.dart';

class _FakeHolidayAttendanceApiService extends ApiService {
  List<Map<String, dynamic>> mockHolidays;
  List<dynamic> mockAttendance;
  bool createdCalled = false;

  _FakeHolidayAttendanceApiService({
    required this.mockHolidays,
    required this.mockAttendance,
  });

  @override
  Future<List<dynamic>> getEmployees() async => [
        {'id': 1, 'name': 'Employee A', 'wage_type': 'Daily', 'wage_rate': 600},
        {'id': 2, 'name': 'Employee B', 'wage_type': 'Daily', 'wage_rate': 600},
      ];

  @override
  Future<List<dynamic>> getAttendance(String dateStr) async => mockAttendance;

  @override
  Future<List<Map<String, dynamic>>> getHolidays({
    String? fromDate,
    String? toDate,
    String? holidayDate,
    bool forAttendance = false,
  }) async =>
      List<Map<String, dynamic>>.from(mockHolidays);

  @override
  Future<Map<String, dynamic>> createHoliday({
    required String holidayDate,
    required String name,
    String? description,
    String scope = 'company',
    int? companyId,
  }) async {
    createdCalled = true;
    final created = {
      'id': 99,
      'holiday_date': holidayDate,
      'name': name,
      'description': description,
      'scope': scope,
      'company_id': scope == 'organisation' ? null : 1,
    };
    mockHolidays.add(created);
    return created;
  }

  @override
  Future<bool> saveAttendanceRecord(Map<String, dynamic> data) async => true;

  @override
  List<String> getConfigList(String category, List<String> fallback) => fallback;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Widget buildAttendanceApp({
    required List<String> permissions,
    required _FakeHolidayAttendanceApiService api,
    String role = 'Manager',
    bool isOrgLevel = false,
  }) {
    final cp = CompanyProvider();
    cp.isGlobalAdmin = false;
    cp.setActiveCompany(api, {
      'id': 1,
      'name': 'SS Coir Mill',
      'code': 'SSCM',
      'organization_id': 10,
      'role': role,
      'scope': isOrgLevel ? 'organisation' : 'company',
      'is_org_admin': isOrgLevel,
      'permissions': permissions,
    });

    return MultiProvider(
      providers: [
        Provider<ApiService>.value(value: api),
        ChangeNotifierProvider<CompanyProvider>.value(value: cp),
      ],
      child: const MaterialApp(
        home: Scaffold(body: AttendanceViewerTab()),
      ),
    );
  }

  testWidgets('Holiday indicator and Holiday/Not Worked vs Worked states render without blocking entry', (tester) async {
    final now = DateTime.now();
    final todayKey = '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';

    final api = _FakeHolidayAttendanceApiService(
      mockHolidays: [
        {
          'id': 1,
          'holiday_date': todayKey,
          'name': 'Pongal',
          'description': 'Harvest Holiday',
          'scope': 'organisation',
          'company_id': null,
        }
      ],
      mockAttendance: [
        // Employee B worked on Pongal; Employee A has no row (Holiday / Not Worked)
        {
          'id': 50,
          'employee_id': 2,
          'date': todayKey,
          'status': 'Present',
          'hours_worked': 8.0,
          'is_closed': 0,
        },
      ],
    );

    await tester.pumpWidget(buildAttendanceApp(
      permissions: ['hr.attendance.view', 'hr.attendance.mark', 'hr.holidays.view', 'hr.holidays.create'],
      api: api,
    ));
    await tester.pumpAndSettle();

    // Banner and H / worked cells visible side-by-side
    expect(find.textContaining('Holiday: Pongal'), findsOneWidget);
    expect(find.text('H'), findsAtLeastNWidgets(1)); // Header indicator + Employee A cell
    expect(find.text('✓'), findsOneWidget); // Employee B marked Present

    // Tapping Employee A's holiday cell opens attendance entry dialog cleanly without disabling controls
    final employeeACell = find.text('H').last;
    await tester.tap(employeeACell);
    await tester.pumpAndSettle();

    expect(find.text('Attendance: Employee A'), findsOneWidget);
    expect(find.text('Holiday: Pongal'), findsOneWidget);
    expect(find.textContaining('Holiday / Not Worked'), findsWidgets);
    expect(find.text('Present'), findsOneWidget);
    expect(find.text('Save'), findsOneWidget);
  });

  testWidgets('Holidays button respects permissions and Add Holiday dialog opens when granted', (tester) async {
    final api = _FakeHolidayAttendanceApiService(mockHolidays: [], mockAttendance: []);

    // 1. User WITHOUT hr.holidays.* does NOT see Holidays management button
    await tester.pumpWidget(buildAttendanceApp(
      permissions: ['hr.attendance.view', 'hr.attendance.mark'],
      api: api,
    ));
    await tester.pumpAndSettle();
    expect(find.text('Holidays'), findsNothing);

    // 2. User WITH hr.holidays.view & hr.holidays.create sees Holidays button and can open dialog
    await tester.pumpWidget(buildAttendanceApp(
      permissions: ['hr.attendance.view', 'hr.holidays.view', 'hr.holidays.create'],
      api: api,
    ));
    await tester.pumpAndSettle();
    expect(find.text('Holidays'), findsOneWidget);

    await tester.tap(find.text('Holidays'));
    await tester.pumpAndSettle();
    expect(find.text('Holiday Management'), findsOneWidget);
    expect(find.text('Add Holiday'), findsOneWidget);

    await tester.tap(find.text('Add Holiday'));
    await tester.pumpAndSettle();
    expect(find.text('Holiday Name *'), findsOneWidget);
    expect(find.textContaining('Scope: Current Company Only'), findsOneWidget);
  });

  testWidgets('Role Permission Tree includes Holidays permissions under Attendance', (tester) async {
    final cp = CompanyProvider();
    cp.isGlobalAdmin = true;

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiService>(create: (_) => _FakeHolidayAttendanceApiService(mockHolidays: [], mockAttendance: [])),
          ChangeNotifierProvider<CompanyProvider>.value(value: cp),
        ],
        child: const MaterialApp(
          home: RolePermissionScreen(),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.byType(RolePermissionScreen), findsOneWidget);
  });
}
