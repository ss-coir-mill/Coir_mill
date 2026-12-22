import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/screens/employees_screen.dart';
import 'package:frontend/screens/intercompany_transfer_screen.dart';
import 'package:frontend/screens/payment_account_screen.dart';
import 'package:frontend/services/api_service.dart';
import 'package:frontend/services/transaction_service.dart';

class _TestCompanyProvider extends CompanyProvider {
  _TestCompanyProvider() {
    currentCompanyId = 1;
    companyName = 'Alpha Coir';
    currentOrgId = 10;
    currentOrgName = 'Alpha Group';
    currentRole = 'Admin';
    setAvailableEntities(
      orgs: const [
        {'organization_id': 10, 'org_name': 'Alpha Group'},
      ],
      companies: const [
        {'id': 1, 'name': 'Alpha Coir'},
      ],
      permissions: const [
        'ledger.daily.view',
        'ledger.vouchers.create',
        'ledger.accounts.view',
        'ledger.accounts.create',
        'ledger.accounts.edit',
        'ledger.accounts.manage',
        'ledger.accounts.set_default',
        'ledger.intercompany.transfer',
        'hr.employees.view',
        'hr.read',
      ],
    );
  }
}

class _FakeFeatureApiService extends ApiService {
  Map<String, dynamic>? lastUpdatedConfig;
  Map<String, dynamic>? lastTransferPayload;
  String? lastReportFromDate;
  String? lastReportToDate;

  final List<Map<String, dynamic>> accounts = [
    {
      'id': 11,
      'account_id': 11,
      'name': 'HDFC Bank',
      'type': 'Bank',
      'category': 'Payment Account',
      'status': 'Active',
      'opening_balance': 5000.0,
      'current_balance': 8500.0,
      'is_default': true,
      'is_common_org': false,
      'extra_data': jsonEncode({
        'account_type': 'Bank',
        'opening_balance': 5000.0,
        'is_default': true,
        'is_common_org': false,
      }),
    },
    {
      'id': 12,
      'account_id': 12,
      'name': 'Org Pool SBI',
      'type': 'Bank',
      'category': 'Payment Account',
      'status': 'Active',
      'opening_balance': 20000.0,
      'current_balance': 25000.0,
      'is_default': false,
      'is_common_org': true,
      'extra_data': jsonEncode({
        'account_type': 'Bank',
        'opening_balance': 20000.0,
        'is_default': false,
        'is_common_org': true,
        'common_account_key': 'ORG-KEY-1',
      }),
    },
  ];

  @override
  Future<List<Map<String, dynamic>>> getAppConfigurations({
    String? category,
    String? status,
  }) async {
    if (category == 'Payment Account') {
      return accounts.map((a) => Map<String, dynamic>.from(a)).toList();
    }
    return const [];
  }

  @override
  Future<List<String>> getActivePaymentAccountTypes() async => ['Bank', 'Cash', 'Petty Cash'];

  @override
  Future<List<String>> getActivePaymentModes() async => ['Bank Transfer', 'NEFT', 'Cash'];

  @override
  Future<bool> updateAppConfiguration(int id, Map<String, dynamic> data) async {
    lastUpdatedConfig = Map<String, dynamic>.from(data);
    return true;
  }

  @override
  Future<Map<String, dynamic>> getIntercompanyTransferTargets() async => {
        'organization_id': 10,
        'source_company_id': 1,
        'source_company_name': 'Alpha Coir',
        'companies': [
          {
            'id': 1,
            'name': 'Alpha Coir',
            'code': 'AC1',
            'is_current_company': true,
            'payment_accounts': [
              {'id': 11, 'name': 'HDFC Bank', 'type': 'Bank', 'is_default': true, 'is_common_org': false},
              {'id': 13, 'name': 'KVB Bank', 'type': 'Bank', 'is_default': false, 'is_common_org': false},
            ],
          },
        ],
      };

  @override
  Future<Map<String, dynamic>> createIntercompanyTransfer({
    required int targetCompanyId,
    int? sourceAccountId,
    String? sourceAccountName,
    List<Map<String, dynamic>>? sourceSplits,
    int? targetAccountId,
    String? targetAccountName,
    String? targetPaymentMode,
    List<Map<String, dynamic>>? targetSplits,
    required double amount,
    String? txnDate,
    String? paymentMode,
    String? reference,
    String? notes,
  }) async {
    lastTransferPayload = {
      'target_company_id': targetCompanyId,
      'source_account_id': sourceAccountId,
      'source_account_name': sourceAccountName,
      'target_account_id': targetAccountId,
      'target_account_name': targetAccountName,
      'amount': amount,
    };
    return {
      'status': 'completed',
      'is_same_company': targetCompanyId == 1,
      'transfer_ref': 'ICT-TEST-1',
      'amount': amount,
      'source_company_id': 1,
      'source_company_name': 'Alpha Coir',
      'source_account_name': sourceAccountName,
      'source_new_balance': 6500.0,
      'target_company_id': targetCompanyId,
      'target_company_name': 'Alpha Coir',
      'target_account_id': targetAccountId,
      'target_account_name': targetAccountName,
    };
  }

  @override
  Future<List<Map<String, dynamic>>> getEmployeeAccountHistory(int employeeId) async => const [];

  @override
  Future<List<Map<String, dynamic>>> getEmployeePayrolls(int employeeId) async => const [];

  @override
  Future<double> getEmployeeAdvanceBalance(int employeeId) async => 1000.0;

  @override
  Future<Map<String, dynamic>> getHrScheduleSettings() async => {'working_days_per_week': 6};

  @override
  Future<Map<String, dynamic>> getEmployeeFullReport(
    int employeeId, {
    String? fromDate,
    String? toDate,
  }) async {
    lastReportFromDate = fromDate;
    lastReportToDate = toDate;
    return {
      'employee': {'id': employeeId, 'name': 'Suresh', 'designation': 'Spinner', 'wage_type': 'Daily'},
      'summary': {
        'attendance_records': 1,
        'present_days': 1,
        'half_days': 0,
        'absent_days': 0,
        'holiday_days': 0,
        'total_hours_worked': 8.0,
        'total_permission_hours': 1.0,
        'total_attendance_salary': 700.0,
        'total_holiday_pay': 0.0,
        'salary_wages_count': 1,
        'salary_wages_total': 600.0,
        'job_work_count': 1,
        'job_work_total': 600.0,
        'period_advance_taken': 1500.0,
        'period_advance_deducted': 500.0,
        'current_advance_balance': 1000.0,
        'payroll_count': 1,
        'payroll_gross_salary': 1300.0,
        'payroll_net_salary': 700.0,
        'payroll_paid_amount': 700.0,
        'payroll_balance_due': 0.0,
      },
      'attendances': [
        {
          'id': 1,
          'date': '2026-12-01',
          'status': 'Present',
          'hours_worked': 8.0,
          'permission_hours': 1.0,
          'calculated_daily_salary': 700.0,
          'holiday_additional_pay': 0.0,
          'is_closed': true,
        },
      ],
      'advances': [
        {
          'id': 2,
          'date': '2026-12-02',
          'type': 'Advance Given',
          'amount': 1500.0,
          'payment_account': 'HDFC Bank',
          'payroll_id': null,
        },
      ],
      'job_works': [
        {
          'id': 3,
          'date': '2026-12-03',
          'job_type': 'Coir Yarn',
          'quantity': 20.0,
          'price_per_unit': 30.0,
          'worker_count': 1,
          'share_per_employee': 600.0,
        },
      ],
      'salary_wages': [
        {
          'id': 4,
          'date': '2026-12-03',
          'description': 'Job Work: Coir Yarn',
          'amount': 600.0,
          'is_paid': true,
          'payroll_id': 101,
        },
      ],
      'payrolls': [
        {
          'id': 101,
          'from_date': '2026-12-01',
          'to_date': '2026-12-05',
          'gross_salary': 1300.0,
          'advance_deduction': 500.0,
          'net_salary': 700.0,
          'paid_amount': 700.0,
          'balance': 0.0,
          'status': 'Paid',
          'payment_account': 'HDFC Bank',
        },
      ],
    };
  }
}

class _FakeFeatureTxnService extends TransactionService {
  final _FakeFeatureApiService api;
  _FakeFeatureTxnService(this.api);

  @override
  Future<List<Map<String, dynamic>>> getAccountsWithBalances() async => api.accounts;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('PaymentAccountScreen displays Common (Org) badge and Edit toggle', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final fakeApi = _FakeFeatureApiService();
    final company = _TestCompanyProvider();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<CompanyProvider>.value(value: company),
          Provider<ApiService>.value(value: fakeApi),
        ],
        child: const MaterialApp(home: Scaffold(body: PaymentAccountScreen())),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Common (Org)'), findsOneWidget);

    await tester.tap(find.byTooltip('Edit Account').first);
    await tester.pumpAndSettle();

    expect(find.text('Common for All Companies in Organization'), findsOneWidget);
    await tester.ensureVisible(find.text('Common for All Companies in Organization'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Common for All Companies in Organization'));
    await tester.pump();
    await tester.ensureVisible(find.text('Save'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(fakeApi.lastUpdatedConfig, isNotNull);
    final savedExtra = jsonDecode(fakeApi.lastUpdatedConfig!['extra_data'].toString());
    expect(savedExtra['is_common_org'], true);
  });

  testWidgets('IntercompanyTransferScreen allows same-company transfer excluding source account', (tester) async {
    tester.view.physicalSize = const Size(1280, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final fakeApi = _FakeFeatureApiService();
    final fakeTxn = _FakeFeatureTxnService(fakeApi);
    final company = _TestCompanyProvider();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<CompanyProvider>.value(value: company),
          Provider<ApiService>.value(value: fakeApi),
        ],
        child: MaterialApp(
          home: IntercompanyTransferScreen(apiService: fakeApi, txnService: fakeTxn),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Alpha Coir (AC1) (This Company)'), findsOneWidget);
    // Source defaulted to HDFC Bank (11), so Receiver excludes 11 and picks KVB Bank (13)
    expect(find.text('KVB Bank'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('ict_total_amount_field')), '2000');
    await tester.ensureVisible(find.text('Send Amount & Update Both Ledgers'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Send Amount & Update Both Ledgers'));
    await tester.pumpAndSettle();

    expect(fakeApi.lastTransferPayload, isNotNull);
    expect(fakeApi.lastTransferPayload!['target_company_id'], 1);
    expect(fakeApi.lastTransferPayload!['source_account_id'], 11);
    expect(fakeApi.lastTransferPayload!['target_account_id'], 13);
    expect(fakeApi.lastTransferPayload!['amount'], 2000.0);
  });

  testWidgets('EmployeeDetailScreen includes Report tab showing attendance, advances, jobwork and payroll', (tester) async {
    tester.view.physicalSize = const Size(1280, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final fakeApi = _FakeFeatureApiService();
    final company = _TestCompanyProvider();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<CompanyProvider>.value(value: company),
          Provider<ApiService>.value(value: fakeApi),
        ],
        child: MaterialApp(
          home: EmployeeDetailScreen(
            employee: const {
              'id': 55,
              'name': 'Suresh',
              'designation': 'Spinner',
              'wage_type': 'Daily',
              'wage_rate': 800.0,
              'daily_working_hours': 8.0,
            },
            onEmployeeUpdated: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Report'), findsOneWidget);
    await tester.tap(find.text('Report'));
    await tester.pumpAndSettle();

    expect(find.text('Attendance & Permissions (1)'), findsOneWidget);
    expect(find.text('Advances & Deductions (1)'), findsOneWidget);
    expect(find.text('Job Work (1)'), findsOneWidget);
    expect(find.text('Salary & Wage Entries (1)'), findsOneWidget);
    expect(find.text('Payroll History (1)'), findsOneWidget);
    expect(find.text('2026-12-01  •  Present'), findsOneWidget);
    expect(find.text('Advance Given  •  2026-12-02'), findsOneWidget);
    expect(find.text('Coir Yarn  •  2026-12-03'), findsOneWidget);

    await tester.tap(find.text('This Month'));
    await tester.pumpAndSettle();
    expect(fakeApi.lastReportFromDate, isNotNull);
    expect(fakeApi.lastReportToDate, isNotNull);
  });
}
