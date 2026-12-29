import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/screens/employees_screen.dart';
import 'package:frontend/screens/hr_screen.dart';
import 'package:frontend/services/api_service.dart';
import 'package:frontend/services/calculation_service.dart';

class _FakeWeeklyOtApiService extends ApiService {
  @override
  Future<List<dynamic>> getEmployees() async => [
        {
          'id': 1,
          'name': 'Weekly Worker',
          'designation': 'Operator',
          'phone': '1111111111',
          'wage_type': 'Weekly',
          'wage_rate': 4800.0,
          'permission_rate': 100.0,
        },
      ];

  @override
  Future<List<dynamic>> getAttendance(String dateStr) async {
    final now = DateTime.now();
    final todayKey = '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    return [
      {
        'id': 10,
        'employee_id': 1,
        'date': todayKey,
        'status': 'Present',
        'hours_worked': 0.0,
        'permission_hours': 1.0,
        'is_closed': 0,
      },
    ];
  }

  @override
  Future<List<Map<String, dynamic>>> getHolidays({
    String? fromDate,
    String? toDate,
    String? holidayDate,
    bool forAttendance = false,
  }) async =>
      [];

  @override
  List<String> getConfigList(String category, List<String> fallback) => fallback;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('CalculationService computes Weekly rate and gross salary accurately without overtime', () {
    // Weekly: ₹4800 / 6 days / 8 hrs = ₹100/hr
    final weeklyStdHr = CalculationService.computeStandardHourlyRate(
      wageType: 'Weekly',
      wageRate: 4800.0,
      stdHoursPerDay: 8.0,
      stdDaysPerWeek: 6.0,
    );
    expect(weeklyStdHr, closeTo(100.0, 0.001));

    expect(
      CalculationService.calculateGrossSalary(
        baseWage: 4800.0,
      ),
      closeTo(4800.0, 0.001),
    );
    expect(getWageRateUnit('Weekly'), '/ Week');
  });

  testWidgets('EmployeesTab includes Weekly category filter and Attendance shows Permission without Overtime', (tester) async {
    final api = _FakeWeeklyOtApiService();
    final cp = CompanyProvider();
    cp.isGlobalAdmin = false;
    cp.setActiveCompany(api, {
      'id': 1,
      'name': 'SS Coir Mill',
      'code': 'SSCM',
      'role': 'Manager',
      'permissions': ['hr.view', 'hr.employees.view', 'hr.attendance.view', 'hr.attendance.mark'],
    });

    // 1. EmployeesTab displays Weekly (1) category pill
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiService>.value(value: api),
          ChangeNotifierProvider<CompanyProvider>.value(value: cp),
        ],
        child: const MaterialApp(home: Scaffold(body: EmployeesTab())),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Weekly (1)'), findsOneWidget);

    // 2. AttendanceViewerTab displays Net Working Hours (8h - 1h perm = 7h 00m) and opens Permission controls without Overtime
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiService>.value(value: api),
          ChangeNotifierProvider<CompanyProvider>.value(value: cp),
        ],
        child: const MaterialApp(home: Scaffold(body: AttendanceViewerTab())),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('✓'), findsNothing);
    expect(find.text('7h 00m'), findsOneWidget);
    await tester.tap(find.text('7h 00m'));
    await tester.pumpAndSettle();

    expect(find.text('Permission Hours'), findsOneWidget);
    expect(find.text('Overtime Hours'), findsNothing);
    expect(find.text('Overtime Pay Rate'), findsNothing);
  });
}
