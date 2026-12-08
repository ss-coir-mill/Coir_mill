import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/screens/daily_ledger_screen.dart';
import 'package:frontend/services/api_service.dart';
import 'package:frontend/services/transaction_service.dart';

class _FakeLedgerApiService extends ApiService {
  @override
  Future<List<Map<String, dynamic>>> getAppConfigurations({String? category, String? status}) async {
    if (category == 'Payment Account') {
      return [
        {'id': 590, 'name': 'Petty Cash', 'status': 'Active', 'opening_balance': 9151.0, 'current_balance': 9151.0},
        {'id': 599, 'name': 'Indian Bank', 'status': 'Active', 'opening_balance': 380641.55, 'current_balance': 380641.55},
      ];
    }
    return [];
  }

  @override
  Future<List<dynamic>> getEmployees() async => [];
}

class _FakeLedgerTxnService extends TransactionService {
  final List<String?> requestedFilterAccounts = [];

  final List<Map<String, dynamic>> allTxns = [
    {
      'id': 1,
      'txn_date': '2026-12-08',
      'txn_type': 'Debit',
      'module': 'General',
      'category': 'Tea & Snacks',
      'description': 'Cash Tea Expense',
      'amount': 150.0,
      'payment_account': 'Petty Cash',
    },
    {
      'id': 2,
      'txn_date': '2026-12-08',
      'txn_type': 'Credit',
      'module': 'Sales',
      'category': 'Customer Receipt',
      'description': 'Bank Transfer In',
      'amount': 2000.0,
      'payment_account': 'Indian Bank',
    },
  ];

  @override
  Future<List<Map<String, dynamic>>> getAccountsWithBalances() async => [
        {
          'id': 590,
          'name': 'Petty Cash',
          'type': 'Cash',
          'opening_balance': 9151.0,
          'current_balance': 9001.0,
        },
        {
          'id': 599,
          'name': 'Indian Bank',
          'type': 'Bank',
          'opening_balance': 380641.55,
          'current_balance': 382641.55,
        },
      ];

  @override
  Future<List<Map<String, dynamic>>> getTransactions({
    String? fromDate,
    String? toDate,
    String? paymentAccount,
    String? txnType,
    String? module,
  }) async {
    requestedFilterAccounts.add(paymentAccount);
    if (paymentAccount != null && paymentAccount.isNotEmpty) {
      return allTxns
          .where((t) => t['payment_account'].toString().toLowerCase() == paymentAccount.toLowerCase())
          .toList();
    }
    return List<Map<String, dynamic>>.from(allTxns);
  }

  @override
  Future<Map<String, dynamic>> getFinancialReportData({String? fromDate, String? toDate}) async => {};
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('Daily Ledger View Balance selector does not filter records; separate Filter button filters records', (tester) async {
    tester.view.physicalSize = const Size(900, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final cp = CompanyProvider()..isGlobalAdmin = true;
    final fakeApi = _FakeLedgerApiService();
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

    // Initially all transactions are visible and View Balance defaults to All Accounts
    expect(find.textContaining('Cash Tea Expense'), findsOneWidget);
    expect(find.textContaining('Bank Transfer In'), findsOneWidget);
    expect(find.text('All Accounts'), findsOneWidget);

    // 1. Open top-right View Balance selector and choose Indian Bank
    await tester.tap(find.text('All Accounts'));
    await tester.pumpAndSettle();
    expect(find.text('Default Opening: ₹380641.55'), findsOneWidget);
    await tester.tap(find.text('Indian Bank').last);
    await tester.pumpAndSettle();

    // Balance viewer now shows Indian Bank's balance, AND both transactions stay visible (NOT filtered!)
    expect(find.text('Indian Bank'), findsOneWidget);
    expect(find.text('₹382641.55'), findsOneWidget);
    expect(find.textContaining('Cash Tea Expense'), findsOneWidget);
    expect(find.textContaining('Bank Transfer In'), findsOneWidget);
    expect(fakeTxn.requestedFilterAccounts, equals([null]));

    // 2. Tap separate Filter button to filter transactions by Petty Cash
    await tester.tap(find.widgetWithText(OutlinedButton, 'Filter'));
    await tester.pumpAndSettle();
    expect(find.text('Filter & Search Transactions'), findsOneWidget);

    await tester.tap(find.text('Payment Account'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Petty Cash').last);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Apply Filter'));
    await tester.pumpAndSettle();

    // Transaction list is now filtered to Petty Cash only, while View Balance still shows Indian Bank!
    expect(find.textContaining('Cash Tea Expense'), findsOneWidget);
    expect(find.textContaining('Bank Transfer In'), findsNothing);
    expect(find.text('Account: Petty Cash'), findsOneWidget);
    expect(find.text('Indian Bank'), findsOneWidget);
    expect(fakeTxn.requestedFilterAccounts.last, equals('Petty Cash'));
  });
}
