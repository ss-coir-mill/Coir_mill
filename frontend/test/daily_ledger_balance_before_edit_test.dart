import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/screens/daily_ledger_screen.dart';
import 'package:frontend/services/api_service.dart';
import 'package:frontend/services/transaction_service.dart';

class _FakeLedgerApiService extends ApiService {
  final Map<String, double> balanceBeforeByAccountDate;

  _FakeLedgerApiService({required this.balanceBeforeByAccountDate});

  @override
  Future<Map<String, dynamic>?> getLedgerBalanceBefore({
    int? accountId,
    String? accountName,
    String? txnDate,
    int? excludeTxnId,
    int? periodId,
    int? companyId,
  }) async {
    final key = '${(accountName ?? '').trim()}|${txnDate ?? ''}|${excludeTxnId ?? ''}';
    if (balanceBeforeByAccountDate.containsKey(key)) {
      return {
        'account_id': accountId,
        'account_name': accountName,
        'balance_before': balanceBeforeByAccountDate[key],
      };
    }
    return null;
  }

  @override
  Future<List<dynamic>> getEmployees() async => [];

  @override
  Future<List<dynamic>> getVendors() async => [];

  @override
  Future<List<dynamic>> getClients() async => [];

  @override
  Future<List<Map<String, dynamic>>> getOtherParties({bool includeInactive = false}) async => [];

  @override
  Future<List<Map<String, dynamic>>> getVehicles({String? search, String? status}) async => [];

  @override
  Future<List<Map<String, dynamic>>> getFactoryAssets({String? search, String? status}) async => [];

  @override
  Future<List<dynamic>> getProducts() async => [];

  @override
  Future<List<Map<String, dynamic>>> getAppConfigurations({String? category, String? status}) async {
    if (category == 'Payment Mode') {
      return [
        {'id': 1, 'name': 'Cash', 'status': 'Active'},
      ];
    }
    return [];
  }

  @override
  Future<List<String>> getActivePaymentModes() async => ['Cash', 'UPI'];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Daily Ledger Edit Balance Before Transaction', () {
    test('TransactionService.calculateBalanceBeforeTransaction deterministically orders same-date & historical txns', () async {
      final txnSvc = TransactionService();
      final accounts = [
        {'id': 1, 'name': 'Petty Cash', 'type': 'Cash', 'opening_balance': 5000.0, 'current_balance': 5660.0},
      ];
      final txns = [
        {
          'id': 10,
          'txn_date': '2026-12-20',
          'created_at': '2026-12-20T09:00:00',
          'txn_type': 'Debit',
          'amount': 350.0,
          'payment_account': 'Petty Cash',
        },
        {
          'id': 11,
          'txn_date': '2026-12-20',
          'created_at': '2026-12-20T14:00:00',
          'txn_type': 'Credit',
          'amount': 500.0,
          'payment_account': 'Petty Cash',
        },
        {
          'id': 12,
          'txn_date': '2026-12-25',
          'created_at': '2026-12-25T11:00:00',
          'txn_type': 'Credit',
          'amount': 510.0,
          'payment_account': 'Petty Cash',
        },
      ];

      // Txn #10 (old Debit 350) -> before = 5000.0
      final before10 = await txnSvc.calculateBalanceBeforeTransaction(
        accountId: 1,
        accountName: 'Petty Cash',
        txnDate: '2026-12-20',
        excludeTxnId: 10,
        excludeCreatedAt: '2026-12-20T09:00:00',
        cachedAccounts: accounts,
        cachedTransactions: txns,
      );
      expect(before10, 5000.0);

      // Txn #11 (same-date Credit 500 after #10) -> before = 4650.0
      final before11 = await txnSvc.calculateBalanceBeforeTransaction(
        accountId: 1,
        accountName: 'Petty Cash',
        txnDate: '2026-12-20',
        excludeTxnId: 11,
        excludeCreatedAt: '2026-12-20T14:00:00',
        cachedAccounts: accounts,
        cachedTransactions: txns,
      );
      expect(before11, 4650.0);

      // Txn #12 (latest Credit 510) -> before = 5150.0 (not 5660.0)
      final before12 = await txnSvc.calculateBalanceBeforeTransaction(
        accountId: 1,
        accountName: 'Petty Cash',
        txnDate: '2026-12-25',
        excludeTxnId: 12,
        excludeCreatedAt: '2026-12-25T11:00:00',
        cachedAccounts: accounts,
        cachedTransactions: txns,
      );
      expect(before12, 5150.0);
    });

    testWidgets('Edit dialog shows Balance Before Transaction (₹5000) & updates Projected Balance (₹4650 -> ₹4660)', (tester) async {
      final accounts = [
        {'id': 1, 'name': 'Petty Cash', 'type': 'Cash', 'opening_balance': 5000.0, 'current_balance': 5660.0},
        {'id': 2, 'name': 'Indian Bank', 'type': 'Bank', 'opening_balance': 10000.0, 'current_balance': 10000.0},
      ];
      final txns = [
        {
          'id': 10,
          'txn_date': '2026-12-20',
          'created_at': '2026-12-20T09:00:00',
          'txn_type': 'Debit',
          'module': 'General',
          'category': 'Office Expense',
          'amount': 350.0,
          'payment_account': 'Petty Cash',
          'account_id': 1,
          'description': 'Stationery',
        },
        {
          'id': 12,
          'txn_date': '2026-12-25',
          'created_at': '2026-12-25T11:00:00',
          'txn_type': 'Credit',
          'module': 'General',
          'category': 'Misc Income',
          'amount': 1010.0,
          'payment_account': 'Petty Cash',
          'account_id': 1,
        },
      ];

      final fakeApi = _FakeLedgerApiService(
        balanceBeforeByAccountDate: {
          'Petty Cash|2026-12-20|10': 5000.0,
          'Indian Bank|2026-12-20|10': 10000.0,
        },
      );

      await tester.pumpWidget(
        ChangeNotifierProvider<CompanyProvider>(
          create: (_) => CompanyProvider(),
          child: MaterialApp(
            home: Scaffold(
              body: TransactionDialog(
                paymentAccounts: const ['Petty Cash', 'Indian Bank'],
                accountsList: accounts,
                editTxn: txns[0],
                allTransactions: txns,
                txnService: TransactionService(),
                apiService: fakeApi,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Label must say "Balance Before Transaction:", never "Current Balance:"
      expect(find.text('Balance Before Transaction:'), findsOneWidget);
      expect(find.text('Current Balance:'), findsNothing);

      // Before = ₹5000.00 (NOT latest ₹5660.00), Original Debit = ₹350.00, Projected = ₹4650.00
      expect(find.byKey(const Key('dl_balance_before_value')), findsOneWidget);
      final beforeText = tester.widget<Text>(find.byKey(const Key('dl_balance_before_value'))).data!;
      final projText = tester.widget<Text>(find.byKey(const Key('dl_projected_balance_value'))).data!;
      expect(beforeText, contains('5000.00'));
      expect(projText, contains('4650.00'));

      // Edit Debit from 350 -> 340 -> Effect row updates to - ₹340.00 and Projected updates to ₹4660.00
      final amountField = find.byKey(const Key('dl_amount_field'));
      await tester.enterText(amountField, '340');
      await tester.pump();

      final effectAfter = tester.widget<Text>(find.byKey(const Key('dl_effect_amount_value'))).data!;
      final projAfter = tester.widget<Text>(find.byKey(const Key('dl_projected_balance_value'))).data!;
      expect(effectAfter, contains('340.00'));
      expect(projAfter, contains('4660.00'));
    });
  });
}
