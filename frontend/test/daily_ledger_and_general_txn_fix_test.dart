import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/screens/daily_ledger_screen.dart';
import 'package:frontend/screens/general_transaction_screen.dart';
import 'package:frontend/screens/transaction_module_selection_screen.dart';
import 'package:frontend/services/api_service.dart';
import 'package:frontend/services/transaction_service.dart';

class _FakeGeneralApiService extends ApiService {
  @override
  Future<List<String>> getActivePaymentModes() async => ['Cash', 'Cash', 'UPI', 'UPI', 'Bank Transfer'];

  @override
  Future<List<Map<String, dynamic>>> getAppConfigurations({String? category, String? status}) async {
    final all = [
      {'id': 1, 'category': 'Payment Mode', 'name': 'Cash', 'status': 'Active'},
      {'id': 2, 'category': 'Payment Mode', 'name': 'Cash', 'status': 'Active'},
      {'id': 3, 'category': 'Transaction Category', 'name': 'Office Tea', 'status': 'Active'},
      {'id': 4, 'category': 'Transaction Category', 'name': 'Office Tea', 'status': 'Active'},
      {'id': 5, 'category': 'General Expense Category', 'name': 'Custom Diesel Expense', 'status': 'Active'},
      {'id': 6, 'category': 'General Income Category', 'name': 'Coir Pith Scrap Income', 'status': 'Active'},
      {'id': 7, 'category': 'General Income Category', 'name': 'Rent Receipt', 'status': 'Active'},
      {'id': 8, 'category': 'General Income Category', 'name': 'Inactive Income Opt', 'status': 'Inactive'},
    ];
    return all.where((row) {
      if (category != null && category.isNotEmpty && row['category'] != category) {
        return false;
      }
      if (status != null && status.isNotEmpty && row['status'] != status) {
        return false;
      }
      return true;
    }).toList();
  }
}

class _FakeGeneralTxnService extends TransactionService {
  int? savedSourceRecordId;
  bool saveCalled = false;

  @override
  Future<List<Map<String, dynamic>>> getAccountsWithBalances() async => [
        {'id': 590, 'name': 'Petty Cash', 'type': 'Petty Cash', 'current_balance': 10081.0},
        {'id': 590, 'name': 'Petty Cash', 'type': 'Petty Cash', 'current_balance': 10081.0},
      ];

  @override
  Future<int> saveTransaction({
    int? id,
    int? accountId,
    String? offlineId,
    required String txnDate,
    required String txnType,
    required String module,
    required String category,
    String? subcategory,
    String? detail,
    required double amount,
    required String paymentAccount,
    int? relatedRecordId,
    String? reference,
    String? description,
    String? remarks,
    String? attachmentPath,
    String? sourceModule,
    String? sourceSection,
    int? sourceRecordId,
    String? sourceTransactionType,
  }) async {
    saveCalled = true;
    savedSourceRecordId = sourceRecordId;
    return 101;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('GeneralTransactionScreen deduplicates duplicate modes/accounts and saves 32-bit safe sourceRecordId', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final cp = CompanyProvider()..isGlobalAdmin = true;
    final fakeApi = _FakeGeneralApiService();
    final fakeTxn = _FakeGeneralTxnService();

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

    expect(find.text('General Transaction Entry'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Particulars / Description *'),
      'Electricity Bill',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Total Amount (₹) *'),
      '250',
    );
    final saveBtn = find.text('Save Transaction');
    await tester.ensureVisible(saveBtn);
    await tester.tap(saveBtn);
    await tester.pumpAndSettle();

    expect(fakeTxn.saveCalled, isTrue);
    expect(fakeTxn.savedSourceRecordId, isNotNull);
    expect(fakeTxn.savedSourceRecordId! <= 2147483647, isTrue);
  });

  testWidgets('DailyLedgerScreen and TransactionModuleSelectionScreen render without right overflow at 360px width', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final cp = CompanyProvider()..isGlobalAdmin = true;

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiService>(create: (_) => _FakeGeneralApiService()),
          ChangeNotifierProvider<CompanyProvider>.value(value: cp),
        ],
        child: const MaterialApp(home: DailyLedgerScreen()),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiService>(create: (_) => _FakeGeneralApiService()),
          ChangeNotifierProvider<CompanyProvider>.value(value: cp),
        ],
        child: const MaterialApp(home: TransactionModuleSelectionScreen()),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
  });

  testWidgets('GeneralTransactionScreen Income (Credit) fetches configured General Income Categories', (tester) async {
    final cp = CompanyProvider()..isGlobalAdmin = true;
    final fakeApi = _FakeGeneralApiService();
    final fakeTxn = _FakeGeneralTxnService();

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

    // Initially Expense mode shows configured General Expense Category
    expect(find.text('Custom Diesel Expense'), findsOneWidget);
    expect(find.text('Coir Pith Scrap Income'), findsNothing);

    // Switch to Income (Credit / Inflow)
    await tester.tap(find.text('Income (Credit / Inflow)'));
    await tester.pumpAndSettle();

    expect(find.text('Coir Pith Scrap Income'), findsOneWidget);
    expect(find.text('Inactive Income Opt'), findsNothing);

    await tester.tap(find.text('Coir Pith Scrap Income'));
    await tester.pumpAndSettle();
    expect(find.text('Rent Receipt'), findsOneWidget);
  });
}
