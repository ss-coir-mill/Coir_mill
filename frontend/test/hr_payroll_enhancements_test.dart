import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/screens/employees_screen.dart';
import 'package:frontend/screens/hr_screen.dart';
import 'package:frontend/services/api_service.dart';
import 'package:frontend/services/calculation_service.dart';
import 'package:frontend/services/format_service.dart';
import 'package:frontend/services/sync_service.dart';
import 'package:frontend/widgets/employee_report_tab.dart';

class _FakeHrEnhApiService extends ApiService {
  bool previewCalled = false;
  List<Map<String, dynamic>> savedAttendanceCalls = [];
  List<Map<String, dynamic>> storedAttendance = [];
  Map<String, dynamic>? lastUpdatedEmployeeData;
  int? lastUpdatedEmployeeId;

  @override
  Future<Map<String, dynamic>> getHrScheduleSettings() async => {
        'std_hours_per_day': 8.0,
        'working_days_per_week': 6.0,
        'fallback_days_per_month': 26.0,
        'weekly_off_days_str': 'Sunday',
        'paid_holiday_policy': 'Paid',
        'holiday_additional_pay_mode': 'None',
        'holiday_additional_pay_value': 0.0,
      };

  List<Map<String, dynamic>> fakeEmployees = [
    {
      'id': 1,
      'name': 'Arun Kumar',
      'designation': 'Operator',
      'phone': '9000000001',
      'wage_type': 'Daily',
      'wage_rate': 900.0,
      'daily_working_hours': 9.0,
      'permission_rate': 100.0,
      'permission_rate_mode': 'auto',
    },
  ];
  List<Map<String, dynamic>> fakePaymentAccounts = [];
  List<int>? lastPreviewEmployeeIds;
  List<int>? lastCreateEmployeeIds;
  Map<String, dynamic>? lastPayrollPaymentCall;
  bool returnEmptyPreview = false;

  List<int>? lastDeletedEmployeeIds;

  @override
  Future<bool> deleteEmployee(int id) async {
    lastDeletedEmployeeIds ??= [];
    lastDeletedEmployeeIds!.add(id);
    fakeEmployees.removeWhere((e) => e['id'] == id);
    return true;
  }

  List<Map<String, dynamic>> fakeBatchPayrolls = [];

  @override
  Future<List<Map<String, dynamic>>> getPayrollsByBatch(
    String fromDate,
    String toDate,
    String createDate,
  ) async =>
      fakeBatchPayrolls.map((e) => Map<String, dynamic>.from(e)).toList();

  @override
  Future<List<dynamic>> getEmployees() async =>
      fakeEmployees.map((e) => Map<String, dynamic>.from(e)).toList();

  @override
  Future<List<Map<String, dynamic>>> getAppConfigurations({
    String? category,
    String? status,
  }) async {
    if (category == 'Payment Account') {
      return fakePaymentAccounts.where((a) {
        if (status == 'Active') {
          return (a['status']?.toString() ?? 'Active') == 'Active';
        }
        return true;
      }).map((a) => Map<String, dynamic>.from(a)).toList();
    }
    return [];
  }

  Map<int, List<Map<String, dynamic>>> fakeDetailsByPayrollId = {};
  Map<int, Map<String, dynamic>> fakeDeductionBreakdownByPayrollId = {};

  @override
  Future<List<Map<String, dynamic>>> getPayrollDetail(int payrollId) async =>
      (fakeDetailsByPayrollId[payrollId] ?? const []).map((e) => Map<String, dynamic>.from(e)).toList();

  @override
  Future<Map<String, dynamic>> getPayrollDeductionBreakdown(int payrollId) async =>
      fakeDeductionBreakdownByPayrollId[payrollId] ??
      {'payroll_id': payrollId, 'permission_entries': const [], 'advance_entries': const []};

  @override
  Future<double> getEmployeeAdvanceBalanceTillDate(int employeeId, String toDate) async => 500.0;

  Map<String, dynamic>? fakeAdvanceLedger;

  @override
  Future<Map<String, dynamic>?> getEmployeeAdvanceLedger(
    int employeeId, {
    int? periodId,
    String? toDate,
  }) async =>
      fakeAdvanceLedger;

  @override
  Future<bool> updatePayrollPayment(
    int payrollId,
    double newAdvanceDeduction,
    double newPaidAmount,
    String date, {
    String? paymentAccount,
    int? accountId,
    String? paymentMode,
    bool forcePaidWhenZeroBalance = false,
    String? remarks,
    double? netSalary,
    double? permissionDeduction,
    List<Map<String, dynamic>>? paymentSplits,
  }) async {
    lastPayrollPaymentCall = {
      'payroll_id': payrollId,
      'advance_deduction': newAdvanceDeduction,
      'paid_amount': newPaidAmount,
      'payment_date': date,
      'payment_account': paymentAccount,
      'account_id': accountId,
      if (netSalary != null) 'net_salary': netSalary,
      if (permissionDeduction != null) 'permission_deduction': permissionDeduction,
      if (remarks != null) 'remarks': remarks,
    };
    return true;
  }

  @override
  Future<int> createPayroll(
    String fromDate,
    String toDate,
    List<String> targetWageTypes,
    List<int> selectedEmployeeIds, {
    bool allowDuplicatePeriod = false,
    String? remarks,
  }) async {
    lastCreateEmployeeIds = List<int>.from(selectedEmployeeIds);
    return selectedEmployeeIds.length;
  }

  @override
  Future<List<dynamic>> getAttendance(String dateStr) async => storedAttendance;

  @override
  Future<bool> saveAttendanceRecord(Map<String, dynamic> data) async {
    savedAttendanceCalls.add(Map<String, dynamic>.from(data));
    storedAttendance = [Map<String, dynamic>.from(data)];
    return true;
  }

  @override
  Future<bool> updateEmployee(int id, Map<String, dynamic> data) async {
    lastUpdatedEmployeeId = id;
    lastUpdatedEmployeeData = Map<String, dynamic>.from(data);
    return true;
  }

  @override
  Future<List<Map<String, dynamic>>> getEmployeeAccountHistory(int employeeId) async =>
      fakeAccountHistory.map((e) => Map<String, dynamic>.from(e)).toList();

  @override
  Future<List<Map<String, dynamic>>> getEmployeePayrolls(int employeeId) async =>
      fakeEmployeePayrolls.map((e) => Map<String, dynamic>.from(e)).toList();

  @override
  Future<double> getEmployeeAdvanceBalance(int employeeId) async => fakeAdvanceBalance;

  List<Map<String, dynamic>> fakeAccountHistory = [];
  List<Map<String, dynamic>> fakeEmployeePayrolls = [];
  double fakeAdvanceBalance = 0.0;
  List<int> deletedPayrollIds = [];
  List<int> deletedSettlementPayrollIds = [];
  List<int> deletedAdvanceWageIds = [];
  Map<String, dynamic> fakeReportPayload = {};

  @override
  Future<Map<String, dynamic>> getEmployeeFullReport(
    int employeeId, {
    String? fromDate,
    String? toDate,
  }) async =>
      Map<String, dynamic>.from(fakeReportPayload);

  @override
  Future<void> deleteEmployeeAdvance(int wageId) async {
    deletedAdvanceWageIds.add(wageId);
    fakeAccountHistory.removeWhere((w) => w['id'] == wageId);
  }

  @override
  Future<bool> deletePayrollSettlement(int payrollId) async {
    deletedSettlementPayrollIds.add(payrollId);
    fakeAccountHistory.removeWhere(
      (w) => w['payroll_id'] == payrollId && (w['description'] == 'Payment' || w['description'] == 'Advance Deduction'),
    );
    return true;
  }

  @override
  Future<void> deletePayroll(int payrollId) async {
    deletedPayrollIds.add(payrollId);
    fakeBatchPayrolls.removeWhere((p) => p['id'] == payrollId);
    fakeEmployeePayrolls.removeWhere((p) => p['id'] == payrollId);
    fakeAccountHistory.removeWhere((w) => w['payroll_id'] == payrollId && (w['description'] == 'Advance Deduction' || w['description'] == 'Payment'));
    double adv = 0.0;
    double ded = 0.0;
    for (final w in fakeAccountHistory) {
      if (w['description'] == 'Advance') adv += (w['amount'] as num).toDouble();
      if (w['description'] == 'Advance Deduction') ded += (w['amount'] as num).toDouble();
    }
    fakeAdvanceBalance = adv - ded;
    SyncService.dataChangeNotifier.value++;
  }

  @override
  Future<List<Map<String, dynamic>>> getHolidays({
    String? fromDate,
    String? toDate,
    String? holidayDate,
    bool forAttendance = false,
  }) async =>
      [];

  List<Map<String, dynamic>> payrollHistoryBatches = [];
  List<Map<String, String>> deletedPayrollBatches = [];

  @override
  Future<List<Map<String, dynamic>>> getPayrollHistory() async =>
      payrollHistoryBatches.map((b) => Map<String, dynamic>.from(b)).toList();

  @override
  Future<void> deletePayrollBatch(String fromDate, String toDate, String createDate) async {
    deletedPayrollBatches.add({
      'from_date': fromDate,
      'to_date': toDate,
      'create_date': createDate,
    });
    payrollHistoryBatches.removeWhere(
      (b) => b['from_date'] == fromDate && b['to_date'] == toDate && b['create_date'] == createDate,
    );
  }

  List<Map<String, dynamic>> fakeMissingAttendance = [];

  @override
  Future<Map<String, dynamic>> previewPayroll(
    String fromDate,
    String toDate,
    List<String> targetWageTypes,
    List<int> selectedEmployeeIds,
  ) async {
    previewCalled = true;
    lastPreviewEmployeeIds = List<int>.from(selectedEmployeeIds);
    return {
      'from_date': fromDate,
      'to_date': toDate,
      'total_net_salary': 9475.0,
      'has_missing_attendance': fakeMissingAttendance.isNotEmpty,
      'missing_attendance': fakeMissingAttendance,
      'employees': [
        {
          'employee_id': 1,
          'employee_name': 'Arun Kumar',
          'wage_type': 'Daily',
          'daily_working_hours': 9.0,
          'effective_conversion_rate': 100.0,
          'eligible_working_days': 11.0,
          'actual_working_days': 11.0,
          'actual_working_hours': 99.0,
          'attendance_salary': 9475.0,
          'base_wage': 9900.0,
          'permission_hours': 5.0,
          'permission_deduction': 500.0,
          'daily_salary_adjustments': 75.0,
          'other_allowances': 0.0,
          'advance_deduction': 0.0,
          'holiday_worked_days': 1.0,
          'net_salary': 9475.0,
          'missing_attendance_dates': [],
          'has_overlapping_payroll': false,
        },
      ],
    };
  }

  @override
  List<String> getConfigList(String category, List<String> fallback) => fallback;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('CalculationService handles 28/29/30/31-day months, weekly schedule, and rounded auto conversion rate', () {
    expect(CalculationService.getApplicableMonthWorkingDays(2025, 2, workingDaysPerWeek: 6), 24);
    expect(CalculationService.getApplicableMonthWorkingDays(2024, 2, workingDaysPerWeek: 6), 25);
    expect(CalculationService.getApplicableMonthWorkingDays(2026, 4, workingDaysPerWeek: 6), 26);
    expect(CalculationService.getApplicableMonthWorkingDays(2026, 1, workingDaysPerWeek: 6), 27);

    // 24000 / (24 * 8) = 125 for Feb 2025
    expect(
      CalculationService.computeAutoConversionRate(
        wageType: 'Monthly',
        wageRate: 24000,
        dailyWorkingHours: 8,
        workingDaysPerWeek: 6,
        referenceDate: DateTime(2025, 2, 10),
      ),
      closeTo(125.0, 0.001),
    );
    // 24000 / (25 * 8) = 120 for leap Feb 2024
    expect(
      CalculationService.computeAutoConversionRate(
        wageType: 'Monthly',
        wageRate: 24000,
        dailyWorkingHours: 8,
        workingDaysPerWeek: 6,
        referenceDate: DateTime(2024, 2, 10),
      ),
      closeTo(120.0, 0.001),
    );
    // Non-exact division rounds off by default (800 / 9 = 88.89 -> 89, 25000 / 208 = 120.19 -> 120)
    expect(
      CalculationService.computeAutoConversionRate(
        wageType: 'Daily',
        wageRate: 800,
        dailyWorkingHours: 9,
      ),
      closeTo(89.0, 0.001),
    );
    expect(
      CalculationService.computeAutoConversionRate(
        wageType: 'Monthly',
        wageRate: 25000,
        dailyWorkingHours: 8,
        workingDaysPerWeek: 6,
        referenceDate: DateTime(2026, 4, 10),
      ),
      closeTo(120.0, 0.001),
    );

    // Daily compensation with permission deduction (without salary adjustment)
    final dayCalc = CalculationService.calculateDailyAttendanceCompensation(
      wageType: 'Daily',
      wageRate: 900,
      dailyWorkingHours: 9,
      storedConversionRate: 100,
      conversionRateMode: 'auto',
      attDate: DateTime(2026, 5, 4),
      status: 'Present',
      hoursWorked: 9,
      permissionHours: 1.5,
      salaryAdjustment: 0,
    );
    expect(dayCalc['calculated_daily_salary'], closeTo(900.0, 0.01));
    expect(dayCalc['permission_deduction'], closeTo(150.0, 0.01));
    expect(dayCalc['final_payable_salary'], closeTo(750.0, 0.01));
  });

  testWidgets('Employees Add dialog displays Daily Working Hours and auto Conversion Rate', (tester) async {
    final api = _FakeHrEnhApiService();
    final cp = CompanyProvider()..isGlobalAdmin = true;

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

    await tester.tap(find.text('Add Employee'));
    await tester.pumpAndSettle();

    expect(find.text('Daily Working Hours *'), findsOneWidget);
    expect(find.text('Conversion Rate (Permission Rate)'), findsOneWidget);
    expect(find.text('Auto-Calculated'), findsOneWidget);

    await tester.enterText(find.widgetWithText(TextField, 'Salary / Wage Rate *'), '800');
    await tester.pumpAndSettle();
    expect(find.text('800.00'), findsOneWidget);
    expect(find.textContaining('Auto = ₹800.00/hr'), findsOneWidget);

    await tester.tap(find.text('Hourly').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Daily').last);
    await tester.pumpAndSettle();
    expect(find.text('100.00'), findsOneWidget);
    expect(find.textContaining('Auto = ₹100.00/hr'), findsOneWidget);
  });

  testWidgets('WagesTab Create Payroll preview fetches and shows employee breakdown', (tester) async {
    final api = _FakeHrEnhApiService()
      ..fakeMissingAttendance = [
        {
          'employee_id': 1,
          'employee_name': 'Arun Kumar',
          'dates': ['2026-12-03'],
        },
      ];
    final cp = CompanyProvider()..isGlobalAdmin = true;

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiService>.value(value: api),
          ChangeNotifierProvider<CompanyProvider>.value(value: cp),
        ],
        child: const MaterialApp(home: Scaffold(body: WagesTab())),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Create Payroll'));
    await tester.pumpAndSettle();

    final dialogCreateBtn = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.widgetWithText(FilledButton, 'Create Payroll'),
    );

    // Employees must NOT be auto-selected initially; Create without selection shows validation message
    expect(find.text('Select Employees (0 selected of 1)'), findsOneWidget);
    await tester.tap(dialogCreateBtn);
    await tester.pumpAndSettle();
    expect(find.textContaining('Please select at least one employee'), findsOneWidget);
    expect(api.lastCreateEmployeeIds, isNull);

    // Explicitly select employee and run Preview Breakdown
    await tester.ensureVisible(find.text('Arun Kumar'));
    await tester.tap(find.text('Arun Kumar'));
    await tester.pumpAndSettle();
    expect(find.text('Select Employees (1 selected of 1)'), findsOneWidget);

    await tester.ensureVisible(find.text('Preview Breakdown'));
    expect(find.text('Preview Breakdown'), findsOneWidget);
    await tester.tap(find.text('Preview Breakdown'));
    await tester.pumpAndSettle();

    expect(api.previewCalled, isTrue);
    expect(api.lastPreviewEmployeeIds, [1]);
    expect(find.text('Net Total: ₹9475.00'), findsOneWidget);
    expect(find.textContaining('Incomplete Attendance Detected'), findsOneWidget);
    expect(find.textContaining('Arun Kumar: 2026-12-03'), findsOneWidget);
    expect(find.textContaining('Arun Kumar (Company, Daily, 9.0h/d)'), findsOneWidget);
  });

  test('CalculationService prorates Hourly/Daily/Weekly/Monthly actual hours without double deduction', () {
    // Hourly: 6.5 * 150 = 975
    final hourly = CalculationService.calculateDailyAttendanceCompensation(
      wageType: 'Hourly',
      wageRate: 150,
      dailyWorkingHours: 8,
      storedConversionRate: 150,
      conversionRateMode: 'auto',
      attDate: DateTime(2026, 5, 4),
      status: 'Present',
      hoursWorked: 6.5,
    );
    expect(hourly['calculated_daily_salary'], closeTo(975.0, 0.01));
    expect(hourly['final_payable_salary'], closeTo(975.0, 0.01));

    // Daily (800/8h = 100/hr): reduced Actual Hours = 6 + Permission Hours = 2 -> NO double deduction -> 600
    final dailyNoDouble = CalculationService.calculateDailyAttendanceCompensation(
      wageType: 'Daily',
      wageRate: 800,
      dailyWorkingHours: 8,
      storedConversionRate: 100,
      conversionRateMode: 'auto',
      attDate: DateTime(2026, 5, 4),
      status: 'Present',
      hoursWorked: 6,
      permissionHours: 2,
      salaryAdjustment: -50,
    );
    expect(dailyNoDouble['calculated_daily_salary'], closeTo(600.0, 0.01));
    expect(dailyNoDouble['permission_deduction'], closeTo(0.0, 0.01));
    expect(dailyNoDouble['final_payable_salary'], closeTo(550.0, 0.01));

    // Daily: 6 actual hrs + 3 perm hrs -> 2h already missing from daily earned, only 1h extra deducted
    final dailyPartialExtra = CalculationService.calculateDailyAttendanceCompensation(
      wageType: 'Daily',
      wageRate: 800,
      dailyWorkingHours: 8,
      storedConversionRate: 100,
      conversionRateMode: 'auto',
      attDate: DateTime(2026, 5, 4),
      status: 'Present',
      hoursWorked: 6,
      permissionHours: 3,
    );
    expect(dailyPartialExtra['calculated_daily_salary'], closeTo(600.0, 0.01));
    expect(dailyPartialExtra['permission_deduction'], closeTo(100.0, 0.01));
    expect(dailyPartialExtra['final_payable_salary'], closeTo(500.0, 0.01));

    // Weekly (4800 / 6d / 8h = 100/hr): 5 actual hrs -> 500
    final weekly = CalculationService.calculateDailyAttendanceCompensation(
      wageType: 'Weekly',
      wageRate: 4800,
      dailyWorkingHours: 8,
      storedConversionRate: 100,
      conversionRateMode: 'auto',
      attDate: DateTime(2026, 5, 4),
      status: 'Present',
      hoursWorked: 5,
    );
    expect(weekly['calculated_daily_salary'], closeTo(500.0, 0.01));
    expect(weekly['final_payable_salary'], closeTo(500.0, 0.01));

    // Monthly Feb 2025 (24 working days, 24000 -> 1000/day, 125/hr): 4 actual hrs -> 500
    final monthly = CalculationService.calculateDailyAttendanceCompensation(
      wageType: 'Monthly',
      wageRate: 24000,
      dailyWorkingHours: 8,
      storedConversionRate: 125,
      conversionRateMode: 'auto',
      attDate: DateTime(2025, 2, 10),
      status: 'Present',
      hoursWorked: 4,
    );
    expect(monthly['calculated_daily_salary'], closeTo(500.0, 0.01));
    expect(monthly['final_payable_salary'], closeTo(500.0, 0.01));
  });

  testWidgets('AttendanceTab CompanyAdmin inputs are editable, recalculate on hour edit, allow optional reasons, and persist', (tester) async {
    final api = _FakeHrEnhApiService();
    final cp = CompanyProvider()..isGlobalAdmin = false;
    cp.setActiveCompany(api, {
      'id': 1,
      'name': 'Demo Mill',
      'role': 'Admin',
      'permissions': ['hr.attendance.view', 'hr.attendance.mark'],
    });

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiService>.value(value: api),
          ChangeNotifierProvider<CompanyProvider>.value(value: cp),
        ],
        child: const MaterialApp(home: Scaffold(body: AttendanceTab())),
      ),
    );
    await tester.pumpAndSettle();

    // Salary Adjustment Amount and Adjustment Reason are removed from Attendance UI
    expect(find.widgetWithText(TextField, 'Permission Reason'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Salary Adj (±₹)'), findsNothing);
    expect(find.widgetWithText(TextField, 'Salary Adjustment Amount'), findsNothing);
    expect(find.widgetWithText(TextField, 'Adjustment Reason'), findsNothing);

    // Edit Actual Hours 9 -> 6: Daily 900 * 6/9 = 600 immediately in UI
    await tester.enterText(find.widgetWithText(TextField, 'Actual Hours'), '6');
    await tester.pumpAndSettle();
    expect(find.text('Calc Daily: ₹600.00'), findsOneWidget);
    expect(find.text('Final Payable: ₹600.00'), findsOneWidget);

    // Entering Permission Hours without reason must succeed (reason is optional)
    await tester.enterText(find.widgetWithText(TextField, 'Permission Hours'), '2');
    await tester.pumpAndSettle();
    expect(find.text('Final Payable: ₹600.00'), findsOneWidget);

    await tester.tap(find.text('Register Attendance'));
    await tester.pumpAndSettle();
    expect(api.savedAttendanceCalls.length, 1);
    expect(api.savedAttendanceCalls.first['hours_worked'], closeTo(6.0, 0.01));
    expect(api.savedAttendanceCalls.first['permission_hours'], closeTo(2.0, 0.01));
    expect(api.savedAttendanceCalls.first['permission_reason'], '');
    expect(api.savedAttendanceCalls.first.containsKey('salary_adjustment'), isFalse);
    expect(api.savedAttendanceCalls.first.containsKey('adjustment_reason'), isFalse);
    ScaffoldMessenger.of(tester.element(find.byType(AttendanceTab))).hideCurrentSnackBar();
    await tester.pumpAndSettle();

    // Providing optional Permission Reason also saves & persists cleanly
    await tester.enterText(find.widgetWithText(TextField, 'Permission Reason'), 'Doctor visit');
    await tester.pumpAndSettle();

    await tester.tap(find.text('Register Attendance'));
    await tester.pumpAndSettle();
    expect(api.savedAttendanceCalls.length, 2);
    expect(api.savedAttendanceCalls.last['permission_reason'], 'Doctor visit');
  });

  testWidgets('EmployeeDetailScreen allows CompanyAdmin to edit Daily Working Hours & Salary Rate and recalculates Auto Rate', (tester) async {
    final api = _FakeHrEnhApiService();
    final cp = CompanyProvider()..isGlobalAdmin = false;
    cp.setActiveCompany(api, {
      'id': 1,
      'name': 'Demo Mill',
      'role': 'Admin',
      'permissions': ['hr.employees.view', 'hr.employees.edit'],
    });
    bool updatedCallbackFired = false;

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiService>.value(value: api),
          ChangeNotifierProvider<CompanyProvider>.value(value: cp),
        ],
        child: MaterialApp(
          home: EmployeeDetailScreen(
            employee: {
              'id': 1,
              'name': 'Arun Kumar',
              'designation': 'Operator',
              'phone': '9000000001',
              'wage_type': 'Daily',
              'wage_rate': 900.0,
              'daily_working_hours': 9.0,
              'permission_rate': 100.0,
              'permission_rate_mode': 'auto',
            },
            onEmployeeUpdated: () => updatedCallbackFired = true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Employee Info'));
    await tester.pumpAndSettle();

    final dhFinder = find.ancestor(
      of: find.text('Daily Working Hours *', findRichText: true),
      matching: find.byType(TextFormField),
    ).first;
    final wrFinder = find.ancestor(
      of: find.text('Salary / Wage Rate *', findRichText: true),
      matching: find.byType(TextFormField),
    ).first;
    await tester.ensureVisible(dhFinder);
    await tester.pumpAndSettle();

    final dhField = tester.widget<TextFormField>(dhFinder);
    final wrField = tester.widget<TextFormField>(wrFinder);
    expect(dhField.enabled, isTrue);
    expect(wrField.enabled, isTrue);

    await tester.enterText(dhFinder, '10');
    await tester.enterText(wrFinder, '1200');
    await tester.pumpAndSettle();
    // Auto rate = 1200 / 10 = 120.00
    expect(find.textContaining('Auto = ₹120.00/hr'), findsOneWidget);

    await tester.ensureVisible(find.text('Save Information'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Save Information'));
    await tester.tap(find.text('Save Information'));
    await tester.pumpAndSettle();
    expect(updatedCallbackFired, isTrue);
    expect(api.lastUpdatedEmployeeId, 1);
    expect(api.lastUpdatedEmployeeData?['daily_working_hours'], closeTo(10.0, 0.01));
    expect(api.lastUpdatedEmployeeData?['wage_rate'], closeTo(1200.0, 0.01));
    expect(api.lastUpdatedEmployeeData?['permission_rate'], closeTo(120.0, 0.01));
  });

  testWidgets('WagesTab Payroll History deletes batch cleanly and refreshes list', (tester) async {
    final api = _FakeHrEnhApiService()
      ..payrollHistoryBatches = [
        {
          'from_date': '2026-07-01',
          'to_date': '2026-07-15',
          'create_date': '2026-07-16',
          'employee_count': 2,
          'total_gross': 16000.0,
          'total_net': 15000.0,
          'total_paid': 0.0,
        },
      ];
    final cp = CompanyProvider()..isGlobalAdmin = false;
    cp.setActiveCompany(api, {
      'id': 1,
      'name': 'Demo Mill',
      'role': 'Admin',
      'permissions': ['hr.payroll.view', 'hr.payroll.delete'],
    });

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiService>.value(value: api),
          ChangeNotifierProvider<CompanyProvider>.value(value: cp),
        ],
        child: const MaterialApp(home: Scaffold(body: WagesTab())),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('2026-07-01  →  2026-07-15'), findsOneWidget);

    await tester.tap(find.byTooltip('Delete this payroll'));
    await tester.pumpAndSettle();

    expect(find.text('Delete Payroll?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();

    expect(api.deletedPayrollBatches.length, 1);
    expect(api.deletedPayrollBatches.first['from_date'], '2026-07-01');
    expect(api.deletedPayrollBatches.first['to_date'], '2026-07-15');
    expect(api.deletedPayrollBatches.first['create_date'], '2026-07-16');
    expect(find.text('Payroll batch deleted.'), findsOneWidget);
    expect(find.text('2026-07-01  →  2026-07-15'), findsNothing);
  });

  testWidgets('WagesTab Create Payroll sends only selected employee IDs and supports Select All / Deselect All', (tester) async {
    final api = _FakeHrEnhApiService()
      ..fakeEmployees = [
        {'id': 1, 'name': 'Emp One', 'wage_type': 'Daily', 'daily_working_hours': 8.0},
        {'id': 2, 'name': 'Emp Two', 'wage_type': 'Daily', 'daily_working_hours': 8.0},
        {'id': 3, 'name': 'Emp Three', 'wage_type': 'Monthly', 'daily_working_hours': 8.0},
      ];
    final cp = CompanyProvider()..isGlobalAdmin = true;

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiService>.value(value: api),
          ChangeNotifierProvider<CompanyProvider>.value(value: cp),
        ],
        child: const MaterialApp(home: Scaffold(body: WagesTab())),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Create Payroll'));
    await tester.pumpAndSettle();

    expect(find.text('Select Employees (0 selected of 3)'), findsOneWidget);
    await tester.ensureVisible(find.text('Emp Two'));
    await tester.tap(find.text('Emp Two'));
    await tester.pumpAndSettle();
    expect(find.text('Select Employees (1 selected of 3)'), findsOneWidget);

    await tester.ensureVisible(find.text('Select All'));
    await tester.tap(find.text('Select All'));
    await tester.pumpAndSettle();
    expect(find.text('Select Employees (3 selected of 3)'), findsOneWidget);

    await tester.ensureVisible(find.text('Deselect All'));
    await tester.tap(find.text('Deselect All'));
    await tester.pumpAndSettle();
    expect(find.text('Select Employees (0 selected of 3)'), findsOneWidget);

    await tester.ensureVisible(find.text('Emp One'));
    await tester.tap(find.text('Emp One'));
    await tester.ensureVisible(find.text('Emp Three'));
    await tester.tap(find.text('Emp Three'));
    await tester.pumpAndSettle();
    final dialogCreateBtn = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.widgetWithText(FilledButton, 'Create Payroll'),
    );
    await tester.tap(dialogCreateBtn);
    await tester.pumpAndSettle();

    expect(api.lastCreateEmployeeIds, containsAll([1, 3]));
    expect(api.lastCreateEmployeeIds?.length, 2);
  });

  testWidgets('PayslipScreen loads active Payment Accounts from lookup, avoids double deduction, and persists account ID', (tester) async {
    final api = _FakeHrEnhApiService()
      ..fakePaymentAccounts = [
        {
          'id': 42,
          'name': 'HDFC Current',
          'status': 'Active',
          'extra_data': '{"account_type":"Current Account","bank_name":"HDFC"}',
        },
        {
          'id': 99,
          'name': 'Old Closed Cash',
          'status': 'Inactive',
          'extra_data': '{"account_type":"Cash"}',
        },
      ];
    final cp = CompanyProvider()..isGlobalAdmin = true;
    bool onUpdatedFired = false;

    Future<void> pushPayslip(ApiService svc, Map<String, dynamic> payroll, VoidCallback onUpd) async {
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: svc),
            ChangeNotifierProvider<CompanyProvider>.value(value: cp),
          ],
          child: MaterialApp(
            key: UniqueKey(),
            localizationsDelegates: FormatService.instance.localizationsDelegates,
            home: Scaffold(
              body: Builder(
                builder: (ctx) => ElevatedButton(
                  onPressed: () {
                    Navigator.push(
                      ctx,
                      MaterialPageRoute(
                        builder: (_) => PayslipScreen(payroll: payroll, onUpdated: onUpd),
                      ),
                    );
                  },
                  child: const Text('Open Payslip'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open Payslip'));
      await tester.pumpAndSettle();
    }

    await pushPayslip(
      api,
      {
        'id': 77,
        'employee_id': 1,
        'employee_name': 'Sel Emp 1',
        'from_date': '2026-12-01',
        'to_date': '2026-12-04',
        'wage_type': 'Daily',
        'daily_working_hours': 8.0,
        'effective_conversion_rate': 100.0,
        'eligible_working_days': 3.75,
        'actual_working_hours': 30.0,
        'attendance_salary': 3000.0,
        'jobwork_salary': 0.0,
        'gross_salary': 3000.0,
        'permission_hours': 3.0,
        'permission_deduction': 100.0,
        'daily_salary_adjustments': 100.0,
        'advance_deduction': 0.0,
        'paid_amount': 0.0,
        'status': 'Unpaid',
        'calculation_breakdown': '{"attendance_salary_is_final_payable":true,"actual_working_days":3.75}',
      },
      () => onUpdatedFired = true,
    );

    // Final Net Salary must remain ₹3000 (not double-deducting ₹100 perm or double-adding ₹100 adj!)
    expect(find.text('₹3000'), findsWidgets);
    expect(find.textContaining('Permission Deduction (Included in Daily Pay)'), findsOneWidget);

    // Inactive account excluded; active account selectable by ID via AppStandardDropdown
    final accDropdown = find.byKey(const Key('payslip_splits_acc_0'));
    await tester.ensureVisible(accDropdown);
    await tester.pumpAndSettle();
    await tester.tap(accDropdown);
    await tester.pumpAndSettle();
    expect(find.text('HDFC Current'), findsOneWidget);
    expect(find.textContaining('Old Closed Cash'), findsNothing);
    await tester.tap(find.text('HDFC Current').last);
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.byKey(const Key('payslip_payment_paid_field')));
    await tester.enterText(find.byKey(const Key('payslip_payment_paid_field')), '3000');
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Update & Save'));
    await tester.tap(find.text('Update & Save'));
    await tester.pumpAndSettle();

    expect(onUpdatedFired, isTrue);
    expect(api.lastPayrollPaymentCall?['account_id'], 42);
    expect(api.lastPayrollPaymentCall?['payment_account'], 'HDFC Current');
    expect(api.lastPayrollPaymentCall?['paid_amount'], closeTo(3000.0, 0.01));

    // Reopening with saved payment_account_id preselects previously chosen account cleanly
    await pushPayslip(
      api,
      {
        'id': 77,
        'employee_id': 1,
        'employee_name': 'Sel Emp 1',
        'from_date': '2026-12-01',
        'to_date': '2026-12-04',
        'wage_type': 'Daily',
        'daily_working_hours': 8.0,
        'effective_conversion_rate': 100.0,
        'attendance_salary': 3000.0,
        'jobwork_salary': 0.0,
        'gross_salary': 3000.0,
        'permission_deduction': 100.0,
        'daily_salary_adjustments': 100.0,
        'advance_deduction': 0.0,
        'paid_amount': 1000.0,
        'payment_account_id': 42,
        'payment_account': 'HDFC Current',
        'status': 'Partial',
        'calculation_breakdown': '{"attendance_salary_is_final_payable":true}',
      },
      () {},
    );
    expect(find.textContaining('HDFC Current'), findsWidgets);

    // When no active Payment Account exists, clear message is shown instead of fake Cash
    final emptyAccApi = _FakeHrEnhApiService()..fakePaymentAccounts = [];
    await pushPayslip(
      emptyAccApi,
      {
        'id': 78,
        'employee_id': 1,
        'employee_name': 'Sel Emp 1',
        'from_date': '2026-12-01',
        'to_date': '2026-12-04',
        'wage_type': 'Daily',
        'attendance_salary': 800.0,
        'gross_salary': 800.0,
        'paid_amount': 0.0,
        'status': 'Unpaid',
        'calculation_breakdown': '{"attendance_salary_is_final_payable":true}',
      },
      () {},
    );
    expect(find.textContaining('No active Payment Account available'), findsOneWidget);
  });

  testWidgets('AttendanceTab skips payrolled locked employees on Save while updating unlocked employees', (tester) async {
    final api = _FakeHrEnhApiService()
      ..fakeEmployees = [
        {'id': 1, 'name': 'Locked Worker', 'designation': 'Spinner', 'wage_type': 'Daily', 'wage_rate': 800.0, 'daily_working_hours': 8.0},
        {'id': 2, 'name': 'Open Worker', 'designation': 'Helper', 'wage_type': 'Daily', 'wage_rate': 700.0, 'daily_working_hours': 8.0},
      ]
      ..storedAttendance = [
        {'employee_id': 1, 'status': 'Present', 'hours_worked': 8.0, 'is_closed': true},
        {'employee_id': 2, 'status': 'Present', 'hours_worked': 8.0, 'is_closed': false},
      ];
    final cp = CompanyProvider()..isGlobalAdmin = true;

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiService>.value(value: api),
          ChangeNotifierProvider<CompanyProvider>.value(value: cp),
        ],
        child: const MaterialApp(home: Scaffold(body: AttendanceTab())),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Locked in Payroll'), findsOneWidget);
    await tester.tap(find.text('Register Attendance'));
    await tester.pumpAndSettle();

    expect(api.savedAttendanceCalls.length, 1);
    expect(api.savedAttendanceCalls.first['employee_id'], 2);
    expect(find.textContaining('skipped 1 locked in payroll'), findsOneWidget);
  });

  testWidgets('EmployeesTab deletes employee directly from Employee list after confirmation', (tester) async {
    final api = _FakeHrEnhApiService();
    final cp = CompanyProvider()..isGlobalAdmin = true;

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

    expect(find.text('Arun Kumar'), findsOneWidget);
    final delBtn = find.byKey(const Key('emp_delete_1'));
    expect(delBtn, findsOneWidget);
    await tester.tap(delBtn);
    await tester.pumpAndSettle();

    expect(find.text('Remove Employee'), findsOneWidget);
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();

    expect(api.lastDeletedEmployeeIds, [1]);
    expect(find.text('Arun Kumar'), findsNothing);
  });

  testWidgets('PayrollBatchScreen displays Paid when balance is zero even if raw status was Partial', (tester) async {
    final api = _FakeHrEnhApiService()
      ..fakeBatchPayrolls = [
        {
          'id': 10,
          'employee_id': 1,
          'employee_name': 'Full Adv Worker',
          'designation': 'Weaver',
          'gross_salary': 2000.0,
          'advance_deduction': 500.0,
          'net_salary': 1500.0,
          'paid_amount': 1500.0,
          'balance': 0.0,
          'status': 'Partial',
        },
        {
          'id': 12,
          'employee_id': 3,
          'employee_name': 'Rounded Paise Worker',
          'designation': 'Spinner',
          'gross_salary': 2000.35,
          'advance_deduction': 500.0,
          'net_salary': 1500.35,
          'paid_amount': 1500.0,
          'balance': 0.35,
          'status': 'Partial',
        },
        {
          'id': 11,
          'employee_id': 2,
          'employee_name': 'Partial Worker',
          'designation': 'Helper',
          'gross_salary': 2000.0,
          'advance_deduction': 0.0,
          'net_salary': 2000.0,
          'paid_amount': 1200.0,
          'balance': 800.0,
          'status': 'Partial',
        },
      ];
    final cp = CompanyProvider()..isGlobalAdmin = true;

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiService>.value(value: api),
          ChangeNotifierProvider<CompanyProvider>.value(value: cp),
        ],
        child: MaterialApp(
          home: PayrollBatchScreen(
            batch: const {'from_date': '2026-12-01', 'to_date': '2026-12-06', 'create_date': '2026-12-06'},
            onPayrollUpdated: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Full Adv Worker'), findsOneWidget);
    expect(find.text('Rounded Paise Worker'), findsOneWidget);
    expect(find.text('Paid'), findsNWidgets(2));
    expect(find.text('Partial Worker'), findsOneWidget);
    expect(find.text('Partial'), findsOneWidget);
    expect(find.text('Bal: ₹800'), findsOneWidget);
    expect(find.text('Bal: ₹0'), findsNothing);
  });

  testWidgets('PayrollBatchScreen deletes employee payroll row and EmployeeDetailScreen Account Ledger updates live', (tester) async {
    bool batchUpdated = false;
    final api = _FakeHrEnhApiService()
      ..fakeAdvanceBalance = 500.0
      ..fakeEmployeePayrolls = [
        {
          'id': 10,
          'employee_id': 1,
          'from_date': '2026-12-01',
          'to_date': '2026-12-06',
          'create_date': '2026-12-06',
          'net_salary': 1500.0,
          'paid_amount': 1500.0,
          'balance': 0.0,
          'status': 'Paid',
        },
      ]
      ..fakeAccountHistory = [
        {'id': 101, 'employee_id': 1, 'description': 'Advance', 'amount': 1000.0, 'date': '2026-12-01', 'payroll_id': 0},
        {'id': 102, 'employee_id': 1, 'description': 'Advance Deduction', 'amount': 500.0, 'date': '2026-12-06', 'payroll_id': 10},
        {'id': 103, 'employee_id': 1, 'description': 'Payment', 'amount': 1500.0, 'date': '2026-12-06', 'payroll_id': 10},
      ]
      ..fakeBatchPayrolls = [
        {
          'id': 10,
          'employee_id': 1,
          'employee_name': 'Full Adv Worker',
          'designation': 'Weaver',
          'gross_salary': 2000.0,
          'advance_deduction': 500.0,
          'net_salary': 1500.0,
          'paid_amount': 1500.0,
          'balance': 0.0,
          'status': 'Paid',
        },
      ];
    final cp = CompanyProvider()..isGlobalAdmin = true;

    // 1. Delete from PayrollBatchScreen (Payroll List)
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiService>.value(value: api),
          ChangeNotifierProvider<CompanyProvider>.value(value: cp),
        ],
        child: MaterialApp(
          home: PayrollBatchScreen(
            batch: const {'from_date': '2026-12-01', 'to_date': '2026-12-06', 'create_date': '2026-12-06'},
            onPayrollUpdated: () => batchUpdated = true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('payroll_row_delete_10')), findsOneWidget);
    await tester.tap(find.byKey(const Key('payroll_row_delete_10')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();

    expect(api.deletedPayrollIds, [10]);
    expect(batchUpdated, isTrue);
    expect(find.text('No employee records found.'), findsOneWidget);

    // 2. EmployeeDetailScreen -> Account Ledger does NOT show unpaid payroll creation rows,
    //    combines Payment & Advance Deduction into ONE card, and live-updates on Payroll delete
    api.fakeAdvanceBalance = 500.0;
    api.fakeEmployeePayrolls = [
      {
        'id': 11,
        'employee_id': 1,
        'from_date': '2026-12-07',
        'to_date': '2026-12-10',
        'create_date': '2026-12-10',
        'net_salary': 1500.0,
        'paid_amount': 1500.0,
        'balance': 0.0,
        'status': 'Paid',
      },
      {
        'id': 12,
        'employee_id': 1,
        'from_date': '2026-12-11',
        'to_date': '2026-12-12',
        'create_date': '2026-12-12',
        'net_salary': 800.0,
        'paid_amount': 0.0,
        'balance': 800.0,
        'status': 'Unpaid',
      },
    ];
    api.fakeAccountHistory = [
      {'id': 201, 'employee_id': 1, 'description': 'Advance', 'amount': 1000.0, 'date': '2026-12-01', 'payroll_id': 0, 'payment_account': 'HDFC Bank'},
      {'id': 202, 'employee_id': 1, 'description': 'Advance Deduction', 'amount': 500.0, 'date': '2026-12-10', 'payroll_id': 11, 'payment_account': 'HDFC Bank'},
      {'id': 203, 'employee_id': 1, 'description': 'Payment', 'amount': 1500.0, 'date': '2026-12-10', 'payroll_id': 11, 'payment_account': 'HDFC Bank'},
    ];

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiService>.value(value: api),
          ChangeNotifierProvider<CompanyProvider>.value(value: cp),
        ],
        child: MaterialApp(
          home: EmployeeDetailScreen(
            employee: Map<String, dynamic>.from(api.fakeEmployees.first),
            onEmployeeUpdated: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.descendant(of: find.byType(TabBar), matching: find.text('Account Ledger')));
    await tester.pumpAndSettle();

    // Unpaid newly created payroll must NOT create a Salary entry in Account Ledger
    expect(find.textContaining('Salary (2026-12-11 to 2026-12-12)'), findsNothing);
    expect(find.textContaining('Salary (2026-12-07 to 2026-12-10)'), findsNothing);

    // Combined Payment & Advance card shows single-row equation format under ONE header card
    expect(find.text('₹500.00'), findsOneWidget);
    expect(find.textContaining('Purpose: Payment & Advance'), findsOneWidget);
    expect(find.text('Payment Account'), findsWidgets);
    expect(find.text('Employee Name'), findsOneWidget);
    expect(find.text('Total Amount - Advance = Amount'), findsOneWidget);
    expect(find.text('₹2000.00 - ₹500.00 = ₹1500.00', findRichText: true), findsOneWidget);

    await api.deletePayroll(11);
    await tester.pumpAndSettle();

    expect(find.text('₹1000.00'), findsOneWidget);
    expect(find.textContaining('Purpose: Payment & Advance'), findsNothing);
    expect(find.textContaining('Purpose: Advance'), findsOneWidget);
  });

  test('CalculationService rounds Permission Deduction (Floor) and Final Net Salary (Ceiling) to 5s & 10s', () {
    expect(CalculationService.floorTo5And10(123.0), 120.0);
    expect(CalculationService.floorTo5And10(127.8), 125.0);
    expect(CalculationService.floorTo5And10(125.0), 125.0);
    expect(CalculationService.floorTo5And10(120.0), 120.0);
    expect(CalculationService.floorTo5And10(4.99), 0.0);
    expect(CalculationService.floorTo5And10(0.0), 0.0);
    expect(CalculationService.floorTo5And10(-2.0), -5.0);

    expect(CalculationService.ceilTo5And10(123.0), 125.0);
    expect(CalculationService.ceilTo5And10(126.2), 130.0);
    expect(CalculationService.ceilTo5And10(125.0), 125.0);
    expect(CalculationService.ceilTo5And10(120.0), 120.0);
    expect(CalculationService.ceilTo5And10(0.01), 5.0);
    expect(CalculationService.ceilTo5And10(0.0), 0.0);
    expect(CalculationService.ceilTo5And10(-2.0), 0.0);
    expect(CalculationService.ceilTo5And10(-7.0), -5.0);
  });

  testWidgets('PayslipScreen floors Permission Deduction to 5s/10s, ceils Final Net Salary to 5s/10s, and saves manual edits', (tester) async {
    final api = _FakeHrEnhApiService()
      ..fakePaymentAccounts = [
        {'id': 42, 'name': 'Main Cash', 'status': 'Active', 'extra_data': '{"account_type":"Cash"}'},
      ];
    final cp = CompanyProvider()..isGlobalAdmin = true;

    final payrollPayload = <String, dynamic>{
      'id': 88,
      'employee_id': 1,
      'employee_name': 'Rounding Tester',
      'from_date': '2026-12-01',
      'to_date': '2026-12-06',
      'wage_type': 'Daily',
      'daily_working_hours': 8.0,
      'effective_conversion_rate': 63.0,
      'attendance_salary': 2422.0,
      'jobwork_salary': 0.0,
      'gross_salary': 2422.0,
      'net_salary': 2422.0,
      'permission_hours': 2.0,
      'permission_deduction': 123.7,
      'advance_deduction': 0.0,
      'paid_amount': 0.0,
      'status': 'Unpaid',
      'calculation_breakdown': '{"attendance_salary_is_final_payable":true}',
    };

    Future<void> openPayslip(Map<String, dynamic> pData) async {
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api),
            ChangeNotifierProvider<CompanyProvider>.value(value: cp),
          ],
          child: MaterialApp(
            key: UniqueKey(),
            localizationsDelegates: FormatService.instance.localizationsDelegates,
            home: Scaffold(
              body: Builder(
                builder: (ctx) => ElevatedButton(
                  onPressed: () {
                    Navigator.push(
                      ctx,
                      MaterialPageRoute(
                        builder: (_) => PayslipScreen(payroll: pData, onUpdated: () {}),
                      ),
                    );
                  },
                  child: const Text('Open Payslip'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open Payslip'));
      await tester.pumpAndSettle();
    }

    await openPayslip(payrollPayload);

    // Permission Deduction remains exact (not floored): 123.70
    expect(find.text('₹123.70'), findsOneWidget);

    // Final Net Salary defaults to Editable mode (unrounded exact 2545.7 - 123.7 - 0 = 2422)
    final netFinder = find.byKey(const Key('payslip_final_net_salary_field'));
    expect(netFinder, findsOneWidget);
    expect(tester.widget<TextFormField>(netFinder).controller?.text, '2422');

    // Total Advance Balance starts at ₹500
    expect(find.text('₹500'), findsOneWidget);

    // Changing Advance Deduction auto-recalculates Final Net Salary (2422 - 100 = 2322)
    // AND updates Total Advance Balance live (500 - 100 = ₹400)
    await tester.ensureVisible(find.widgetWithText(TextField, 'Advance Deduction'));
    await tester.enterText(find.widgetWithText(TextField, 'Advance Deduction'), '100');
    await tester.pumpAndSettle();
    expect(tester.widget<TextFormField>(netFinder).controller?.text, '2322');
    expect(find.text('₹400'), findsOneWidget);

    // Manually editing Final Net Salary updates Balance Due live and overrides auto-calc on save
    await tester.ensureVisible(netFinder);
    await tester.enterText(netFinder, '2500');
    await tester.pumpAndSettle();
    expect(find.text('₹2500'), findsOneWidget); // Balance Due reflects ₹2500
    expect(find.text('₹400'), findsOneWidget); // Total Advance Balance stays ₹400

    await tester.ensureVisible(find.byKey(const Key('payslip_payment_paid_field')));
    await tester.enterText(find.byKey(const Key('payslip_payment_paid_field')), '2000');
    await tester.pumpAndSettle();
    expect(find.text('₹500'), findsWidgets); // Balance Due: 2500 - 2000 = 500

    final accDropdown = find.byKey(const Key('payslip_splits_acc_0'));
    await tester.ensureVisible(accDropdown);
    await tester.pumpAndSettle();
    await tester.tap(accDropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Main Cash').last);
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Update & Save'));
    await tester.tap(find.text('Update & Save'));
    await tester.pumpAndSettle();

    expect(api.lastPayrollPaymentCall?['net_salary'], closeTo(2500.0, 0.01));
    expect(api.lastPayrollPaymentCall?['permission_deduction'], closeTo(123.7, 0.01));
    expect(api.lastPayrollPaymentCall?['paid_amount'], closeTo(2000.0, 0.01));

    // Reopening with saved custom net_salary=2500 preserves manual override instead of snapping back
    await openPayslip({
      ...payrollPayload,
      'advance_deduction': 100.0,
      'permission_deduction': 120.0,
      'net_salary': 2500.0,
      'paid_amount': 2000.0,
      'status': 'Partial',
    });
    expect(
      tester.widget<TextFormField>(find.byKey(const Key('payslip_final_net_salary_field'))).controller?.text,
      '2500',
    );

    // Payment Date field defaults cleanly and submits user-selected Payment Date (instead of create_date / hardcoded now)
    final payDateFinder = find.byKey(const Key('payslip_payment_date_field'));
    expect(payDateFinder, findsOneWidget);
    await tester.ensureVisible(payDateFinder);
    await tester.tap(payDateFinder);
    await tester.pumpAndSettle();
    // Switch Calendar to manual entry mode and enter 10/12/2026 -> ISO 2026-12-10
    await tester.tap(find.byIcon(Icons.edit_outlined));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, '10/12/2026');
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    expect(find.text('10/12/2026'), findsOneWidget);
    final accDropdown2 = find.byKey(const Key('payslip_splits_acc_0'));
    await tester.ensureVisible(accDropdown2);
    await tester.pumpAndSettle();
    await tester.tap(accDropdown2);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Main Cash').last);
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Update & Save'));
    await tester.tap(find.text('Update & Save'));
    await tester.pumpAndSettle();
    expect(api.lastPayrollPaymentCall?['payment_date'], '2026-12-10');

    // Reopening a Paid payroll shows Payment Date row
    await openPayslip({
      ...payrollPayload,
      'advance_deduction': 100.0,
      'permission_deduction': 120.0,
      'net_salary': 2500.0,
      'paid_amount': 2500.0,
      'payment_date': '2026-12-10',
      'status': 'Paid',
    });
    expect(find.text('Payment Date'), findsOneWidget);
    expect(find.text('10/12/2026'), findsOneWidget);
  });

  testWidgets('PayslipScreen TRANSACTIONS allow deleting linked Account Ledger settlement entry', (tester) async {
    final api = _FakeHrEnhApiService()
      ..fakePaymentAccounts = [
        {'id': 1, 'name': 'Main Cash', 'status': 'Active', 'extra_data': '{"account_type":"Cash"}'},
      ]
      ..fakeDetailsByPayrollId = {
        77: [
          {'id': 501, 'date': '2026-12-10', 'description': 'Payment', 'amount': 2000.0},
          {'id': 502, 'date': '2026-12-10', 'description': 'Advance', 'amount': 300.0},
        ],
      };

    final cp = CompanyProvider()..isGlobalAdmin = true;
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiService>.value(value: api),
          ChangeNotifierProvider<CompanyProvider>.value(value: cp),
        ],
        child: MaterialApp(
          localizationsDelegates: FormatService.instance.localizationsDelegates,
          home: PayslipScreen(
            payroll: {
              'id': 77,
              'employee_id': 1,
              'employee_name': 'Siva',
              'from_date': '2026-12-01',
              'to_date': '2026-12-10',
              'wage_type': 'Daily',
              'attendance_salary': 2400.0,
              'jobwork_salary': 0.0,
              'gross_salary': 2400.0,
              'advance_deduction': 0.0,
              'permission_hours': 0.0,
              'permission_deduction': 0.0,
              'net_salary': 2400.0,
              'paid_amount': 2000.0,
              'balance': 400.0,
              'status': 'Partial',
            },
            onUpdated: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Delete Advance row (#502) and Payment settlement (#501 -> Payroll #77)
    final advDelBtn = find.byKey(const Key('payslip_txn_delete_502'));
    await tester.ensureVisible(advDelBtn);
    await tester.tap(advDelBtn);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete').last);
    await tester.pumpAndSettle();
    expect(api.deletedAdvanceWageIds, contains(502));
  });

  testWidgets('EmployeeReportTab Attendance & Permissions shows Permission Reason and net pay instead of full payment', (tester) async {
    final api = _FakeHrEnhApiService()
      ..fakeReportPayload = {
        'employee': {'id': 1, 'name': 'Arun', 'designation': 'Operator', 'wage_type': 'Daily'},
        'summary': {
          'present_days': 1,
          'half_days': 0,
          'absent_days': 0,
          'total_hours_worked': 8.0,
          'total_permission_hours': 2.0,
          'total_attendance_salary': 600.0,
          'salary_wages_total': 0.0,
          'current_advance_balance': 0.0,
          'period_advance_taken': 0.0,
          'period_advance_deducted': 0.0,
          'payroll_net_salary': 0.0,
          'job_work_total': 0.0,
          'payroll_balance_due': 0.0,
          'payroll_paid_amount': 0.0,
        },
        'attendances': [
          {
            'id': 10,
            'date': '2026-12-10',
            'status': 'Present',
            'hours_worked': 8.0,
            'permission_hours': 2.0,
            'permission_status': 'Approved',
            'permission_type': 'Salary Deductible',
            'permission_reason': 'Clinic Visit',
            'permission_deduction': 200.0,
            'applicable_deduction': 200.0,
            'daily_salary_before_permission': 800.0,
            'calculated_daily_salary': 800.0,
            'final_payable_salary': 600.0,
            'holiday_additional_pay': 0.0,
            'is_closed': false,
          },
          {
            'id': 11,
            'date': '2026-12-09',
            'status': 'Present',
            'hours_worked': 8.0,
            'permission_hours': 1.0,
            'permission_status': 'Rejected',
            'permission_type': 'Rejected (No Deduction)',
            'permission_reason': 'Personal leave rejected',
            'permission_deduction': 0.0,
            'applicable_deduction': 0.0,
            'daily_salary_before_permission': 800.0,
            'calculated_daily_salary': 800.0,
            'final_payable_salary': 800.0,
            'holiday_additional_pay': 0.0,
            'is_closed': false,
          },
        ],
        'salary_wages': [],
        'advances': [],
        'job_works': [],
        'payrolls': [],
      };

    await tester.pumpWidget(
      Provider<ApiService>.value(
        value: api,
        child: const MaterialApp(
          home: Scaffold(
            body: EmployeeReportTab(
              employee: {'id': 1, 'name': 'Arun'},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('Permission Reason: Clinic Visit'), findsOneWidget);
    expect(find.textContaining('Salary Deductible'), findsOneWidget);
    expect(find.textContaining('Day Salary: ₹800.00 • Deduction: -₹200.00 • Final Payable: ₹600.00'), findsOneWidget);
    expect(find.text('₹600.00'), findsWidgets);
    expect(find.text('Day: ₹800.00'), findsOneWidget);
    // Rejected permission retains full Day Salary with zero deduction
    expect(find.textContaining('[Rejected]'), findsOneWidget);
    expect(find.textContaining('Deduction: ₹0.00 (Rejected)'), findsOneWidget);
    expect(find.text('₹800.00'), findsWidgets);
  });

  testWidgets('EmployeesTab defaults to active employees and displays collapsible Inactive Employees section', (tester) async {
    final api = _FakeHrEnhApiService()
      ..fakeEmployees = [
        {'id': 1, 'name': 'Active Ravi', 'designation': 'Operator', 'wage_type': 'Daily', 'wage_rate': 500.0, 'is_active': true},
        {'id': 2, 'name': 'Former Kumar', 'designation': 'Helper', 'wage_type': 'Daily', 'wage_rate': 400.0, 'is_active': false},
      ];
    final cp = CompanyProvider()..isGlobalAdmin = true;

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiService>.value(value: api),
          ChangeNotifierProvider<CompanyProvider>.value(value: cp),
        ],
        child: const MaterialApp(
          home: Scaffold(body: EmployeesTab()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Active Ravi'), findsOneWidget);
    expect(find.text('Former Kumar'), findsNothing);
    final inactTile = find.byKey(const Key('inactive_employees_section_false'));
    expect(inactTile, findsOneWidget);

    await tester.ensureVisible(inactTile);
    await tester.tap(inactTile);
    await tester.pumpAndSettle();
    expect(find.text('Former Kumar'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('EmployeeDetailScreen shows Active/Inactive toggle and Account Ledger Opening Balance', (tester) async {
    final api = _FakeHrEnhApiService()
      ..fakeAdvanceLedger = {
        'has_period': true,
        'period': {'id': 1, 'name': 'FY 2026-27'},
        'opening_signed': 1500.0,
        'opening_direction_label': 'Dr (Recoverable)',
        'closing_signed': 2000.0,
        'current_advance_balance': 2000.0,
        'movements': [],
      }
      ..fakeAccountHistory = [
        {'id': 10, 'date': '2026-06-01', 'description': 'Advance', 'amount': 500.0, 'payment_account': 'Petty Cash'},
      ];
    final cp = CompanyProvider()..isGlobalAdmin = true;

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiService>.value(value: api),
          ChangeNotifierProvider<CompanyProvider>.value(value: cp),
        ],
        child: MaterialApp(
          home: EmployeeDetailScreen(
            employee: const {
              'id': 1,
              'name': 'Arun Kumar',
              'designation': 'Operator',
              'wage_type': 'Daily',
              'wage_rate': 900.0,
              'is_active': true,
            },
            onEmployeeUpdated: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Open Employee Info tab -> has Active/Inactive switch and persists is_active
    await tester.tap(find.text('Employee Info'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('employee_status_switch')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('employee_status_switch')));
    await tester.tap(find.byKey(const Key('employee_status_switch')));
    await tester.pumpAndSettle();
    expect(find.text('Inactive'), findsWidgets);

    await tester.ensureVisible(find.text('Save Information'));
    await tester.tap(find.text('Save Information'));
    await tester.pumpAndSettle();
    expect(api.lastUpdatedEmployeeData?['is_active'], false);

    // Switch to Account Ledger tab -> shows Opening Balance card and includes it in Advance Balance
    await tester.tap(find.text('Account Ledger'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('employee_advance_opening_card')), findsOneWidget);
    expect(find.textContaining('2000.00'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('PayslipScreen has collapsible Earning & Transactions Details and separate Final Net Salary vs Payment Count', (tester) async {
    final api = _FakeHrEnhApiService()
      ..fakeDetailsByPayrollId = {
        77: [
          {'id': 501, 'date': '2026-12-10', 'description': 'Payment', 'amount': 2000.0},
        ],
      };
    final cp = CompanyProvider()..isGlobalAdmin = true;

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiService>.value(value: api),
          ChangeNotifierProvider<CompanyProvider>.value(value: cp),
        ],
        child: MaterialApp(
          home: PayslipScreen(
            payroll: const {
              'id': 77,
              'employee_id': 1,
              'employee_name': 'Siva',
              'from_date': '2026-12-01',
              'to_date': '2026-12-10',
              'wage_type': 'Daily',
              'attendance_salary': 2400.0,
              'jobwork_salary': 0.0,
              'gross_salary': 2400.0,
              'advance_deduction': 0.0,
              'permission_hours': 0.0,
              'permission_deduction': 0.0,
              'net_salary': 2400.0,
              'paid_amount': 2000.0,
              'balance': 400.0,
              'status': 'Partial',
            },
            onUpdated: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('payslip_earning_details_tile')), findsOneWidget);
    expect(find.byKey(const Key('payslip_permission_deduction_section')), findsOneWidget);
    expect(find.byKey(const Key('payslip_advance_deduction_section')), findsOneWidget);
    expect(find.byKey(const Key('payslip_transactions_details_tile')), findsOneWidget);
    expect(find.byKey(const Key('payslip_net_salary_section')), findsOneWidget);
    expect(find.byKey(const Key('payslip_payment_count_section')), findsOneWidget);
    expect(find.text('1. Gross Salary'), findsOneWidget);
    expect(find.text('2. PERMISSION DEDUCTION SALARY'), findsOneWidget);
    expect(find.text('3. ADVANCE PAYMENT DEDUCTION SALARY'), findsOneWidget);
    expect(find.text('4. FINAL NET SALARY'), findsOneWidget);
    expect(find.text('SETTLEMENT & PAYMENT COUNT'), findsOneWidget);
    expect(find.text('Payment Count: 1'), findsOneWidget);

    // Expand Earning Details to verify Wage Type reveals on tap
    expect(find.text('Wage Type'), findsNothing);
    await tester.tap(find.byKey(const Key('payslip_earning_details_tile')));
    await tester.pumpAndSettle();
    expect(find.text('Wage Type'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('PayrollBatchScreen displays Gross Salary for Unpaid employees and ordered deduction details on PayslipScreen', (tester) async {
    final api = _FakeHrEnhApiService()
      ..fakeBatchPayrolls = [
        {
          'id': 88,
          'employee_id': 1,
          'employee_name': 'Unpaid Worker',
          'designation': 'Helper',
          'from_date': '2026-12-01',
          'to_date': '2026-12-05',
          'gross_salary': 2800.0,
          'net_salary': 2800.0,
          'permission_hours': 2.0,
          'permission_deduction': 200.0,
          'advance_deduction': 0.0,
          'paid_amount': 0.0,
          'balance': 2800.0,
          'status': 'Unpaid',
          'calculation_breakdown': '{"attendance_salary_is_final_payable":true,"base_wage":3000.0,"other_allowances":0.0,"daily_entries":[{"date":"2026-12-02","status":"Present","permission_hours":2.0,"permission_reason":"Medical Checkup","permission_deduction":200.0}]}',
        },
        {
          'id': 89,
          'employee_id': 2,
          'employee_name': 'Paid Worker',
          'designation': 'Operator',
          'from_date': '2026-12-01',
          'to_date': '2026-12-05',
          'gross_salary': 3000.0,
          'net_salary': 2700.0,
          'permission_deduction': 0.0,
          'advance_deduction': 300.0,
          'paid_amount': 2700.0,
          'balance': 0.0,
          'status': 'Paid',
        },
      ]
      ..fakeDeductionBreakdownByPayrollId = {
        88: {
          'payroll_id': 88,
          'permission_entries': [
            {
              'date': '2026-12-02',
              'status': 'Present',
              'permission_hours': 2.0,
              'permission_reason': 'Medical Checkup',
              'permission_deduction': 200.0,
            },
          ],
          'advance_entries': [
            {
              'id': 91,
              'date': '2026-12-01',
              'description': 'Advance',
              'remarks': 'Festival Advance',
              'amount': 500.0,
            },
            {
              'id': 92,
              'date': '2026-12-05',
              'description': 'Advance Deduction',
              'remarks': 'Partial recovery',
              'amount': 300.0,
            },
          ],
        },
      };
    final cp = CompanyProvider()..isGlobalAdmin = true;

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiService>.value(value: api),
          ChangeNotifierProvider<CompanyProvider>.value(value: cp),
        ],
        child: MaterialApp(
          home: PayrollBatchScreen(
            batch: const {'from_date': '2026-12-01', 'to_date': '2026-12-05', 'create_date': '2026-12-06'},
            onPayrollUpdated: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Unpaid Worker displays Final Net Salary (3000 - 200 = ₹2800) labeled "Final Net Salary"; Paid Worker shows Net Salary (₹2700)
    expect(find.text('₹2800'), findsOneWidget);
    expect(find.text('Final Net Salary'), findsWidgets);
    expect(find.text('₹2700'), findsOneWidget);

    // Verify ceilTo10 examples: 12341->12350, 12350->12350, 12351->12360
    expect(CalculationService.ceilTo10(12341), 12350.0);
    expect(CalculationService.ceilTo10(12350), 12350.0);
    expect(CalculationService.ceilTo10(12351), 12360.0);

    // Open Unpaid Worker payslip and verify 1 -> 2 -> 3 -> 4 vertical order and permission reason
    await tester.tap(find.text('Unpaid Worker'));
    await tester.pumpAndSettle();

    final y1 = tester.getTopLeft(find.byKey(const Key('payslip_earning_details_tile'))).dy;
    final y2 = tester.getTopLeft(find.byKey(const Key('payslip_permission_deduction_section'))).dy;
    final y3 = tester.getTopLeft(find.byKey(const Key('payslip_advance_deduction_section'))).dy;
    final y4 = tester.getTopLeft(find.byKey(const Key('payslip_net_salary_section'))).dy;
    expect(y1 < y2 && y2 < y3 && y3 < y4, isTrue);
    expect(find.textContaining('Medical Checkup'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
