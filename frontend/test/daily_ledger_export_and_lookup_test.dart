import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/screens/daily_ledger_screen.dart';
import 'package:frontend/screens/general_transaction_screen.dart';
import 'package:frontend/services/api_service.dart';
import 'package:frontend/services/daily_ledger_export_service.dart';
import 'package:frontend/services/transaction_service.dart';

class _FakeLookupApiService extends ApiService {
  @override
  Future<List<String>> getActivePaymentModes() async => ['Cash', 'UPI', 'NEFT Custom'];

  @override
  Future<List<Map<String, dynamic>>> getAppConfigurations({String? category, String? status}) async {
    if (category == 'General Expense Category') {
      return [
        {'id': 10, 'category': 'General Expense Category', 'name': 'Custom Fuel Card', 'status': 'Active'},
        {'id': 11, 'category': 'General Expense Category', 'name': 'Mill Generator', 'status': 'Active'},
      ];
    }
    if (category == 'General Income Category') {
      return [
        {'id': 20, 'category': 'General Income Category', 'name': 'Husk Byproduct Sale', 'status': 'Active'},
      ];
    }
    if (category == 'Payment Account') {
      return [
        {'id': 590, 'name': 'Petty Cash', 'status': 'Active', 'opening_balance': 5000.0, 'current_balance': 5000.0},
      ];
    }
    return [];
  }

  @override
  Future<List<dynamic>> getEmployees() async => [];

  @override
  Future<Map<String, dynamic>?> getCompanyProfile() async => {
        'company_name': 'SSMS Coir Mill',
        'address': 'Pollachi',
        'phone': '9999999999',
        'gstin': '33ABCDE1234F1Z5',
      };
}

class _FakeLedgerTxnService extends TransactionService {
  final List<Map<String, dynamic>> sampleTxns = [
    {
      'id': 101,
      'txn_date': '2026-04-10',
      'txn_type': 'Credit',
      'module': 'Sales',
      'category': 'Invoice Receipt',
      'detail': 'ABC Traders',
      'payment_account': 'Indian Bank',
      'reference': 'NEFT-88',
      'description': 'Customer receipt, batch 1',
      'amount': 15000.0,
      'balance_after': 25000.0,
      'is_verified': true,
    },
    {
      'id': 102,
      'txn_date': '2026-04-10',
      'txn_type': 'Debit',
      'module': 'General',
      'category': 'Custom Fuel Card',
      'detail': 'Generator Diesel',
      'payment_account': 'Petty Cash',
      'reference': 'Cash',
      'description': 'General Expense: Generator Diesel',
      'amount': 2500.0,
      'balance_after': 7500.0,
      'is_verified': false,
    },
  ];

  @override
  Future<List<Map<String, dynamic>>> getAccountsWithBalances() async => [
        {'id': 590, 'name': 'Petty Cash', 'type': 'Cash', 'opening_balance': 10000.0, 'current_balance': 7500.0},
        {'id': 599, 'name': 'Indian Bank', 'type': 'Bank', 'opening_balance': 10000.0, 'current_balance': 25000.0},
      ];

  @override
  Future<List<Map<String, dynamic>>> getTransactions({
    String? fromDate,
    String? toDate,
    String? paymentAccount,
    String? txnType,
    String? module,
  }) async =>
      List<Map<String, dynamic>>.from(sampleTxns);

  @override
  Future<Map<String, dynamic>> getFinancialReportData({String? fromDate, String? toDate}) async => {
        'total_income': 15000.0,
        'total_expense': 2500.0,
        'net_balance': 12500.0,
        'income_by_module': {'Sales': 15000.0},
        'expense_by_module': {'General': 2500.0},
      };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('DailyLedgerExportService period date resolution & formatting', () {
    test('resolves Specific Day, From/To (including swapped), Monthly, Quarterly, and Yearly correctly', () {
      final dayRange = DailyLedgerExportService.resolveExportDateRange(
        period: LedgerExportPeriod.specificDay,
        specificDay: DateTime(2026, 4, 15),
      );
      expect(dayRange.fromDate, '2026-04-15');
      expect(dayRange.toDate, '2026-04-15');
      expect(dayRange.fileSlug, 'Day_2026-04-15');

      final swappedRange = DailyLedgerExportService.resolveExportDateRange(
        period: LedgerExportPeriod.dateRange,
        fromDate: DateTime(2026, 4, 20),
        toDate: DateTime(2026, 4, 5),
      );
      expect(swappedRange.fromDate, '2026-04-05');
      expect(swappedRange.toDate, '2026-04-20');
      expect(swappedRange.fileSlug, 'Range_2026-04-05_to_2026-04-20');

      final leapFeb = DailyLedgerExportService.resolveExportDateRange(
        period: LedgerExportPeriod.monthly,
        year: 2024,
        month: 2,
      );
      expect(leapFeb.fromDate, '2024-02-01');
      expect(leapFeb.toDate, '2024-02-29');

      final nonLeapFeb = DailyLedgerExportService.resolveExportDateRange(
        period: LedgerExportPeriod.monthly,
        year: 2025,
        month: 2,
      );
      expect(nonLeapFeb.toDate, '2025-02-28');

      final q2 = DailyLedgerExportService.resolveExportDateRange(
        period: LedgerExportPeriod.quarterly,
        year: 2026,
        quarter: 2,
      );
      expect(q2.fromDate, '2026-04-01');
      expect(q2.toDate, '2026-06-30');
      expect(q2.fileSlug, 'Quarterly_2026_Q2');

      final q4 = DailyLedgerExportService.resolveExportDateRange(
        period: LedgerExportPeriod.quarterly,
        year: 2026,
        quarter: 4,
      );
      expect(q4.fromDate, '2026-10-01');
      expect(q4.toDate, '2026-12-31');

      final yearly = DailyLedgerExportService.resolveExportDateRange(
        period: LedgerExportPeriod.yearly,
        year: 2026,
      );
      expect(yearly.fromDate, '2026-01-01');
      expect(yearly.toDate, '2026-12-31');
      expect(yearly.fileSlug, 'Yearly_2026');
    });

    test('builds valid CSV and PDF bytes containing summary and transactions', () async {
      final txns = _FakeLedgerTxnService().sampleTxns;
      final range = DailyLedgerExportService.resolveExportDateRange(
        period: LedgerExportPeriod.monthly,
        year: 2026,
        month: 4,
      );
      final company = {'company_name': 'SSMS Coir Mill', 'address': 'Pollachi'};

      final summary = DailyLedgerExportService.computeSummary(txns);
      expect(summary.totalCredit, 15000.0);
      expect(summary.totalDebit, 2500.0);
      expect(summary.netBalance, 12500.0);
      expect(summary.incomeByModule['Sales'], 15000.0);
      expect(summary.expenseByModule['General'], 2500.0);

      final csv = DailyLedgerExportService.buildDailyLedgerCsv(
        transactions: txns,
        range: range,
        company: company,
      );
      expect(csv, contains('DAILY LEDGER TRANSACTION RECORDS & FINANCIAL REPORT'));
      expect(csv, contains('Total Income (Credit),15000.00'));
      expect(csv, contains('Total Expense (Debit),2500.00'));
      expect(csv, contains('Net Balance,12500.00'));
      expect(csv, contains('"Customer receipt, batch 1"'));
      expect(csv, contains('Custom Fuel Card'));

      final pdfBytes = await DailyLedgerExportService().generateDailyLedgerPdf(
        transactions: txns,
        range: range,
        company: company,
      );
      expect(pdfBytes.length, greaterThan(500));
      expect(String.fromCharCodes(pdfBytes.take(4)), '%PDF');
    });
  });

  group('GeneralTransactionScreen lookup config & DailyLedgerScreen download dialog', () {
    testWidgets('GeneralTransactionScreen loads Expense/Income categories from Config & exposes + Add Value', (tester) async {
      final cp = CompanyProvider()..isGlobalAdmin = true;
      final fakeApi = _FakeLookupApiService();
      final fakeTxn = _FakeLedgerTxnService();

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: fakeApi),
            ChangeNotifierProvider<CompanyProvider>.value(value: cp),
          ],
          child: MaterialApp(
            home: GeneralTransactionScreen(
              apiService: fakeApi,
              txnService: fakeTxn,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Configured Expense category is auto-selected
      expect(find.text('Custom Fuel Card'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Tap Income toggle and verify configured Income category loads
      await tester.tap(find.text('Income (Credit / Inflow)'));
      await tester.pumpAndSettle();
      expect(find.text('Husk Byproduct Sale'), findsOneWidget);

      // Open Category dropdown and verify + Add Value lookup shortcut is present for authorized user
      await tester.tap(find.text('Husk Byproduct Sale'));
      await tester.pumpAndSettle();
      expect(find.text('+ Add Value'), findsWidgets);

      // Dismiss open dropdown overlay safely
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
    });

    testWidgets('DailyLedgerScreen Download dialog displays all 5 periods and both formats without overflow', (tester) async {
      tester.view.physicalSize = const Size(400, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final cp = CompanyProvider()..isGlobalAdmin = true;
      final fakeApi = _FakeLookupApiService();
      final fakeTxn = _FakeLedgerTxnService();

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: fakeApi),
            ChangeNotifierProvider<CompanyProvider>.value(value: cp),
          ],
          child: MaterialApp(
            home: DailyLedgerScreen(txnService: fakeTxn),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final downloadBtn = find.text('Download');
      expect(downloadBtn, findsOneWidget);
      await tester.tap(downloadBtn);
      await tester.pumpAndSettle();

      expect(find.text('Download Daily Ledger & Report'), findsOneWidget);
      expect(find.text('Specific Day'), findsOneWidget);
      expect(find.text('From / To'), findsOneWidget);
      expect(find.text('Monthly'), findsOneWidget);
      expect(find.text('Quarterly'), findsOneWidget);
      expect(find.text('Yearly'), findsOneWidget);
      expect(find.text('PDF Report'), findsOneWidget);
      expect(find.text('CSV (Excel)'), findsOneWidget);

      // Switch to Quarterly and verify range preview updates cleanly
      await tester.tap(find.text('Quarterly'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Range: Q'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
