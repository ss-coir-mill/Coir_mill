import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/screens/config_screen.dart';
import 'package:frontend/screens/daily_ledger_screen.dart';
import 'package:frontend/screens/intercompany_transfer_screen.dart';
import 'package:frontend/services/api_service.dart';
import 'package:frontend/services/transaction_service.dart';
import 'package:frontend/services/transaction_source_registry.dart';

class _TestCompanyProvider extends CompanyProvider {
  _TestCompanyProvider({
    List<String> perms = const [],
    String role = 'Accountant',
    bool globalSuperAdmin = false,
  }) {
    currentCompanyId = 1;
    companyName = 'Alpha Coir';
    currentOrgId = 10;
    currentOrgName = 'Alpha Group';
    currentRole = role;
    userGlobalRole = globalSuperAdmin ? 'SuperAdmin' : role;
    isGlobalAdmin = globalSuperAdmin;
    setAvailableEntities(
      orgs: const [
        {'organization_id': 10, 'org_name': 'Alpha Group'},
      ],
      companies: const [
        {'id': 1, 'name': 'Alpha Coir'},
      ],
      permissions: perms,
    );
  }
}

class _FakeIntercompanyApiService extends ApiService {
  Map<String, dynamic>? lastTransferPayload;

  @override
  Future<Map<String, dynamic>> getIntercompanyTransferTargets() async {
    return {
      'organization_id': 10,
      'source_company_id': 1,
      'source_company_name': 'Alpha Coir',
      'companies': [
        {
          'id': 2,
          'name': 'Beta Mills',
          'code': 'BM2',
          'payment_accounts': [
            {'id': 201, 'name': 'SBI Main', 'type': 'Bank', 'is_default': true},
            {'id': 202, 'name': 'ICICI Current', 'type': 'Bank', 'is_default': false},
          ],
        },
        {
          'id': 3,
          'name': 'Gamma Trading',
          'code': 'GT3',
          'payment_accounts': [
            {'id': 301, 'name': 'Axis Corporate', 'type': 'Bank', 'is_default': false},
          ],
        },
      ],
    };
  }

  @override
  Future<List<String>> getActivePaymentModes() async => ['Bank Transfer', 'NEFT', 'Cash'];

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
      'txn_date': txnDate,
      'payment_mode': paymentMode,
      'reference': reference,
      'notes': notes,
    };
    return {
      'status': 'completed',
      'transfer_ref': 'ICT-20261208-TEST01',
      'amount': amount,
      'source_company_id': 1,
      'source_company_name': 'Alpha Coir',
      'source_account_name': sourceAccountName ?? 'HDFC Bank',
      'source_new_balance': 7500.0,
      'target_company_id': targetCompanyId,
      'target_company_name': targetCompanyId == 3 ? 'Gamma Trading' : 'Beta Mills',
      'target_account_id': targetAccountId,
      'target_account_name': targetAccountName,
    };
  }

  @override
  Future<List<Map<String, dynamic>>> getAppConfigurations({
    String? category,
    String? status,
  }) async {
    if (category == 'Payment Account') {
      return [
        {'id': 1, 'name': 'HDFC Bank', 'status': 'Active'},
        {'id': 2, 'name': 'Petty Cash', 'status': 'Active'},
      ];
    }
    if (category == 'General Expense Category') {
      return [
        {'id': 10, 'category': 'General Expense Category', 'name': 'Custom Fuel Card', 'status': 'Active'},
      ];
    }
    if (category == 'General Income Category') {
      return [
        {'id': 20, 'category': 'General Income Category', 'name': 'Husk Byproduct Sale', 'status': 'Active'},
      ];
    }
    return const [];
  }

  @override
  Future<List<Map<String, dynamic>>> getEmployees() async => const [];

  @override
  Future<Map<String, dynamic>?> getCompanyProfile() async => {
        'company_name': 'Alpha Coir',
        'state': 'Tamil Nadu',
      };
}

class _FakeLedgerTransactionService extends TransactionService {
  final List<Map<String, dynamic>> accounts;
  final List<Map<String, dynamic>> txns;

  _FakeLedgerTransactionService({
    required this.accounts,
  }) : txns = const [];

  @override
  Future<List<Map<String, dynamic>>> getAccountsWithBalances() async => accounts;

  @override
  Future<List<Map<String, dynamic>>> getTransactions({
    String? fromDate,
    String? toDate,
    String? paymentAccount,
    String? module,
    String? txnType,
  }) async =>
      txns;

  @override
  Future<Map<String, dynamic>> getFinancialReportData({
    String? fromDate,
    String? toDate,
  }) async =>
      {
        'total_income': 0.0,
        'total_expense': 0.0,
        'net_balance': 0.0,
        'by_module': <Map<String, dynamic>>[],
      };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('TransactionSourceRegistry inter-company authorization and resolution', () {
    test('shows Transaction Between Companies only when ledger.intercompany.transfer is granted', () {
      final authorized = _TestCompanyProvider(
        perms: ['ledger.daily.view', 'ledger.vouchers.create', 'ledger.intercompany.transfer'],
      );
      final withoutTransfer = _TestCompanyProvider(
        perms: ['ledger.daily.view', 'ledger.vouchers.create'],
      );
      final readOnlyUser = _TestCompanyProvider(
        role: 'ReadOnly',
        perms: ['ledger.daily.view', 'ledger.intercompany.transfer'],
      );

      final authKeys = TransactionSourceRegistry.getAuthorizedSourcesForCreation(authorized)
          .map((e) => e.moduleKey)
          .toList();
      final blockedKeys = TransactionSourceRegistry.getAuthorizedSourcesForCreation(withoutTransfer)
          .map((e) => e.moduleKey)
          .toList();
      final roKeys = TransactionSourceRegistry.getAuthorizedSourcesForCreation(readOnlyUser)
          .map((e) => e.moduleKey)
          .toList();

      expect(authKeys, contains('INTERCOMPANY_TRANSFER'));
      expect(blockedKeys, isNot(contains('INTERCOMPANY_TRANSFER')));
      expect(roKeys, isNot(contains('INTERCOMPANY_TRANSFER')));

      final def = TransactionSourceRegistry.getSource('INTERCOMPANY_TRANSFER');
      expect(def?.displayName, 'Transaction Between Companies');
    });

    test('resolveFromTransaction maps INTERCOMPANY_TRANSFER rows properly', () {
      final resolved = TransactionSourceRegistry.resolveFromTransaction({
        'module': 'Inter-Company Transfer',
        'category': 'Transfer Out',
        'source_module': 'INTERCOMPANY_TRANSFER',
      });
      expect(resolved.moduleKey, 'INTERCOMPANY_TRANSFER');
      expect(resolved.displayName, 'Transaction Between Companies');
    });
  });

  group('IntercompanyTransferScreen UI and submission', () {
    testWidgets('allows selecting receiver company bank account without showing target balances and posts transfer', (tester) async {
      tester.view.physicalSize = const Size(1280, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final company = _TestCompanyProvider(
        perms: ['ledger.daily.view', 'ledger.intercompany.transfer'],
      );
      final fakeApi = _FakeIntercompanyApiService();
      final fakeTxn = _FakeLedgerTransactionService(
        accounts: [
          {'id': 11, 'name': 'HDFC Bank', 'type': 'Bank', 'current_balance': 10000.0, 'active': 1},
          {'id': 12, 'name': 'Petty Cash', 'type': 'Cash', 'current_balance': 2500.0, 'active': 1},
        ],
      );

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<CompanyProvider>.value(value: company),
            Provider<ApiService>.value(value: fakeApi),
          ],
          child: MaterialApp(
            home: IntercompanyTransferScreen(
              apiService: fakeApi,
              txnService: fakeTxn,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Transaction Between Companies'), findsOneWidget);
      expect(find.textContaining('From : Alpha Coir'), findsOneWidget);
      expect(find.text('Beta Mills (BM2)'), findsOneWidget);
      expect(find.text('Payment Details'), findsOneWidget);
      expect(find.text('SBI Main'), findsOneWidget);
      expect(find.textContaining('Petty Cash (₹2500.00)'), findsOneWidget);

      // Select non-default receiver bank account 'ICICI Current'
      await tester.ensureVisible(find.text('SBI Main'));
      await tester.tap(find.text('SBI Main'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('ICICI Current').last);
      await tester.pumpAndSettle();
      expect(find.text('ICICI Current'), findsOneWidget);

      // Switch receiver company to Gamma Trading -> resets receiver bank account cleanly
      await tester.ensureVisible(find.text('Beta Mills (BM2)'));
      await tester.tap(find.text('Beta Mills (BM2)'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Gamma Trading (GT3)').last);
      await tester.pumpAndSettle();
      expect(find.text('Axis Corporate'), findsOneWidget);

      // Switch back to Beta Mills and select ICICI Current
      await tester.ensureVisible(find.text('Gamma Trading (GT3)'));
      await tester.tap(find.text('Gamma Trading (GT3)'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Beta Mills (BM2)').last);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('SBI Main'));
      await tester.tap(find.text('SBI Main'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('ICICI Current').last);
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const Key('ict_total_amount_field')), '2500');
      await tester.pump();

      await tester.ensureVisible(find.text('Send Amount & Update Both Ledgers'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Send Amount & Update Both Ledgers'));
      await tester.pumpAndSettle();

      expect(fakeApi.lastTransferPayload, isNotNull);
      expect(fakeApi.lastTransferPayload!['target_company_id'], 2);
      expect(fakeApi.lastTransferPayload!['target_account_id'], 202);
      expect(fakeApi.lastTransferPayload!['target_account_name'], 'ICICI Current');
      expect(fakeApi.lastTransferPayload!['amount'], 2500.0);
    });
  });

  group('Daily Ledger Download dialog All options', () {
    testWidgets('includes All Payment Accounts, All Types, and All Modules options and can switch back to All', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final company = _TestCompanyProvider(
        perms: [
          'ledger.daily.view',
          'ledger.reports.export',
          'ledger.accounts.view',
          'ledger.vouchers.create',
        ],
      );
      final fakeApi = _FakeIntercompanyApiService();
      final fakeTxn = _FakeLedgerTransactionService(
        accounts: [
          {'id': 11, 'name': 'HDFC Bank', 'type': 'Bank', 'current_balance': 10000.0, 'active': 1},
          {'id': 12, 'name': 'Petty Cash', 'type': 'Cash', 'current_balance': 2500.0, 'active': 1},
        ],
      );

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<CompanyProvider>.value(value: company),
            Provider<ApiService>.value(value: fakeApi),
          ],
          child: MaterialApp(
            home: DailyLedgerScreen(txnService: fakeTxn),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Download'));
      await tester.pumpAndSettle();

      expect(find.text('Download Daily Ledger & Report'), findsOneWidget);
      expect(find.text('All Payment Accounts'), findsOneWidget);
      expect(find.text('All Types'), findsOneWidget);
      expect(find.text('All Modules'), findsOneWidget);

      // Select 'Debit' from Type dropdown, then switch back to 'All Types'
      await tester.tap(find.text('All Types'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Debit').last);
      await tester.pumpAndSettle();
      expect(find.text('Debit'), findsWidgets);

      await tester.tap(find.text('Debit').last);
      await tester.pumpAndSettle();
      expect(find.text('All Types'), findsWidgets);
      await tester.tap(find.text('All Types').last);
      await tester.pumpAndSettle();
      expect(find.text('All Types'), findsOneWidget);

      // Select 'HDFC Bank' from Payment Account dropdown, then switch back to 'All Payment Accounts'
      await tester.tap(find.text('All Payment Accounts'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('HDFC Bank').last);
      await tester.pumpAndSettle();

      await tester.tap(find.text('HDFC Bank').last);
      await tester.pumpAndSettle();
      expect(find.text('All Payment Accounts'), findsWidgets);
      await tester.tap(find.text('All Payment Accounts').last);
      await tester.pumpAndSettle();
      expect(find.text('All Payment Accounts'), findsOneWidget);
    });
  });

  group('Settings & Config Daily Ledger -> General Transactions section', () {
    testWidgets('places General Transactions in separate Daily Ledger section outside Finance and opens tabs', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final company = _TestCompanyProvider(
        perms: [
          'ledger.daily.view',
          'ledger.accounts.view',
          'lookup.payment_mode.view',
        ],
      );
      final fakeApi = _FakeIntercompanyApiService();

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<CompanyProvider>.value(value: company),
            Provider<ApiService>.value(value: fakeApi),
          ],
          child: const MaterialApp(home: ConfigScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Finance'), findsOneWidget);
      expect(find.text('Daily Ledger'), findsOneWidget);

      // Finance should NOT contain General Expense Categories or General Income Categories
      await tester.tap(find.text('Finance'));
      await tester.pumpAndSettle();
      expect(find.text('Payment Accounts'), findsOneWidget);
      expect(find.text('Payment Mode'), findsOneWidget);
      expect(find.text('General Expense Categories'), findsNothing);
      expect(find.text('General Income Categories'), findsNothing);

      // Daily Ledger section should contain General Transactions
      await tester.ensureVisible(find.text('Daily Ledger'));
      await tester.tap(find.text('Daily Ledger'));
      await tester.pumpAndSettle();
      expect(find.text('General Transactions'), findsOneWidget);

      // Tapping General Transactions opens tabbed General Expense & Income Categories lookups
      await tester.tap(find.text('General Transactions'));
      await tester.pumpAndSettle();
      expect(find.text('Expense Categories'), findsOneWidget);
      expect(find.text('Income Categories'), findsOneWidget);
      expect(find.text('Custom Fuel Card'), findsOneWidget);

      await tester.tap(find.text('Income Categories'));
      await tester.pumpAndSettle();
      expect(find.text('Husk Byproduct Sale'), findsOneWidget);
    });
  });
}
