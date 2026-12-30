import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/screens/daily_ledger_screen.dart';
import 'package:frontend/screens/general_transaction_screen.dart';
import 'package:frontend/screens/intercompany_transfer_screen.dart';
import 'package:frontend/screens/payment_account_screen.dart';
import 'package:frontend/services/api_service.dart';
import 'package:frontend/services/transaction_service.dart';

class _TestCompany extends CompanyProvider {
  _TestCompany() {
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
        'ledger.accounts.manage',
        'ledger.intercompany.transfer',
      ],
    );
  }
}

class _FakeDefaultAccountApiService extends ApiService {
  Map<String, dynamic>? lastSetDefaultArg;
  Map<String, dynamic>? lastUpdatedConfigData;

  List<Map<String, dynamic>> accounts = [
    {
      'id': 1,
      'account_id': 1,
      'name': 'Petty Cash',
      'category': 'Payment Account',
      'status': 'Active',
      'opening_balance': 1000.0,
      'current_balance': 1500.0,
      'is_default': false,
      'extra_data': jsonEncode({
        'account_type': 'Petty Cash',
        'opening_balance': 1000.0,
        'is_default': false,
      }),
    },
    {
      'id': 2,
      'account_id': 2,
      'name': 'HDFC Bank',
      'category': 'Payment Account',
      'status': 'Active',
      'opening_balance': 50000.0,
      'current_balance': 54321.50,
      'is_default': true,
      'extra_data': jsonEncode({
        'account_type': 'Bank',
        'bank_name': 'HDFC',
        'account_number': '1234567890',
        'opening_balance': 50000.0,
        'is_default': true,
      }),
    },
  ];

  @override
  Future<List<Map<String, dynamic>>> getAppConfigurations({
    String? category,
    String? status,
  }) async {
    if (category == 'Payment Account') {
      return accounts.map((e) => Map<String, dynamic>.from(e)).toList();
    }
    if (category == 'Payment Mode') {
      return [
        {'id': 10, 'name': 'Bank Transfer', 'status': 'Active'},
        {'id': 11, 'name': 'Cash', 'status': 'Active'},
      ];
    }
    return const [];
  }

  @override
  Future<List<String>> getActivePaymentAccountTypes() async => ['Petty Cash', 'Bank', 'Cash'];

  @override
  Future<List<String>> getActivePaymentModes() async => ['Bank Transfer', 'Cash', 'NEFT'];

  @override
  Future<bool> setDefaultPaymentAccount(Map<String, dynamic> account) async {
    lastSetDefaultArg = Map<String, dynamic>.from(account);
    final targetName = (account['name'] ?? '').toString();
    accounts = accounts.map((a) {
      final copy = Map<String, dynamic>.from(a);
      final isMatch = copy['name'] == targetName;
      final ed = Map<String, dynamic>.from(TransactionService.parseExtraData(copy['extra_data']));
      ed['is_default'] = isMatch;
      copy['is_default'] = isMatch;
      copy['extra_data'] = jsonEncode(ed);
      return copy;
    }).toList();
    return true;
  }

  @override
  Future<bool> updateAppConfiguration(int id, Map<String, dynamic> data) async {
    lastUpdatedConfigData = Map<String, dynamic>.from(data);
    return true;
  }

  @override
  Future<List<Map<String, dynamic>>> getEmployees() async => const [];

  @override
  Future<Map<String, dynamic>> getIntercompanyTransferTargets() async => {
        'organization_id': 10,
        'source_company_id': 1,
        'source_company_name': 'Alpha Coir',
        'companies': [
          {
            'id': 2,
            'name': 'Beta Mills',
            'code': 'BM2',
            'payment_accounts': [
              {'id': 201, 'name': 'Beta HDFC Bank', 'type': 'Bank', 'is_default': true},
            ],
          },
        ],
      };
}

class _FakeDefaultAccountTxnService extends TransactionService {
  final _FakeDefaultAccountApiService api;

  _FakeDefaultAccountTxnService(this.api);

  @override
  Future<List<Map<String, dynamic>>> getAccountsWithBalances() async {
    return api.accounts.map((a) {
      final ed = TransactionService.parseExtraData(a['extra_data']);
      return {
        'id': a['id'],
        'company_id': 1,
        'name': a['name'],
        'type': (ed['account_type'] == 'Bank') ? 'Bank' : 'Cash',
        'opening_balance': a['opening_balance'],
        'current_balance': a['current_balance'],
        'active': 1,
        'is_default': a['is_default'],
        'extra_data': a['extra_data'],
      };
    }).toList();
  }

  @override
  Future<List<Map<String, dynamic>>> getTransactions({
    String? fromDate,
    String? toDate,
    String? paymentAccount,
    String? module,
    String? txnType,
  }) async =>
      const [];

  @override
  Future<Map<String, dynamic>> getFinancialReportData({
    String? fromDate,
    String? toDate,
  }) async =>
      {
        'total_income': 0.0,
        'total_expense': 0.0,
        'net_balance': 0.0,
      };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('TransactionService default payment account helpers', () {
    test('pickDefaultAccount prioritizes explicit is_default active account over Petty Cash', () {
      final list = [
        {'id': 1, 'name': 'Petty Cash', 'active': 1, 'is_default': false},
        {
          'id': 2,
          'name': 'HDFC Bank',
          'active': 1,
          'extra_data': '{"account_type":"Bank","is_default":true}',
        },
      ];
      expect(TransactionService.findExplicitDefaultAccount(list)?['name'], 'HDFC Bank');
      expect(TransactionService.pickDefaultAccount(list)?['name'], 'HDFC Bank');

      // Falls back to Petty Cash when none marked is_default
      final noExplicit = [
        {'id': 3, 'name': 'SBI Bank', 'active': 1},
        {'id': 1, 'name': 'Petty Cash', 'active': 1},
      ];
      expect(TransactionService.findExplicitDefaultAccount(noExplicit), isNull);
      expect(TransactionService.pickDefaultAccount(noExplicit)?['name'], 'Petty Cash');

      // Inactive default is ignored cleanly
      final inactiveDefault = [
        {'id': 2, 'name': 'Closed Bank', 'active': 0, 'is_default': true},
        {'id': 1, 'name': 'Petty Cash', 'active': 1, 'is_default': false},
      ];
      expect(TransactionService.findExplicitDefaultAccount(inactiveDefault), isNull);
      expect(TransactionService.pickDefaultAccount(inactiveDefault)?['name'], 'Petty Cash');
    });
  });

  group('PaymentAccountScreen Default Payment Account toggle and star action', () {
    testWidgets('shows Default badge, star toggle, and Default Payment Account switch in Edit dialog', (tester) async {
      final company = _TestCompany();
      final fakeApi = _FakeDefaultAccountApiService();

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<CompanyProvider>.value(value: company),
            Provider<ApiService>.value(value: fakeApi),
          ],
          child: const MaterialApp(
            home: Scaffold(body: PaymentAccountScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // HDFC Bank shows Default badge initially
      expect(find.text('Default'), findsOneWidget);

      // Tapping Star icon on Petty Cash sets Petty Cash as default
      await tester.tap(find.byTooltip('Set as Default Account'));
      await tester.pumpAndSettle();
      expect(fakeApi.lastSetDefaultArg?['name'], 'Petty Cash');

      // Open Edit dialog for HDFC Bank and toggle Default Payment Account switch
      await tester.tap(find.byTooltip('Edit Account').last);
      await tester.pumpAndSettle();
      expect(find.text('Default Payment Account'), findsOneWidget);

      final switchFinder = find.widgetWithText(SwitchListTile, 'Default Payment Account');
      await tester.ensureVisible(switchFinder);
      await tester.tap(switchFinder);
      await tester.pump();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      final savedExtra = TransactionService.parseExtraData(fakeApi.lastUpdatedConfigData?['extra_data']);
      expect(savedExtra['is_default'], isTrue);
    });
  });

  group('Daily Ledger View Payment Account Balance defaults to Default Account', () {
    testWidgets('shows default account name & balance in View Balance button and stays selectable', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final company = _TestCompany();
      final fakeApi = _FakeDefaultAccountApiService();
      final fakeTxn = _FakeDefaultAccountTxnService(fakeApi);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<CompanyProvider>.value(value: company),
            Provider<ApiService>.value(value: fakeApi),
          ],
          child: MaterialApp(home: DailyLedgerScreen(txnService: fakeTxn)),
        ),
      );
      await tester.pumpAndSettle();

      // View Balance pill automatically defaults to HDFC Bank (Default) balance
      expect(find.text('HDFC Bank'), findsOneWidget);
      expect(find.text('₹54321.50'), findsOneWidget);

      // Opening menu shows Default badge and allows switching to Petty Cash
      await tester.tap(find.text('HDFC Bank'));
      await tester.pumpAndSettle();
      expect(find.text('Default'), findsOneWidget);
      await tester.tap(find.text('Petty Cash').last);
      await tester.pumpAndSettle();
      expect(find.text('Petty Cash'), findsOneWidget);
      expect(find.text('₹1500.00'), findsOneWidget);

      // View Payment Account toolbar button is visible and opens PaymentAccountScreen
      expect(find.byKey(const Key('daily_ledger_view_payment_account_btn')), findsOneWidget);
      await tester.tap(find.byKey(const Key('daily_ledger_view_payment_account_btn')));
      await tester.pumpAndSettle();
      expect(find.byType(PaymentAccountScreen), findsOneWidget);
      expect(find.text('Payment Accounts'), findsOneWidget);
      expect(find.text('HDFC Bank'), findsOneWidget);
    });

    testWidgets('hides View Payment Account when company user lacks ledger.accounts permission and enforces view-only RBAC', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // 1. User with only ledger.daily.view cannot see View Payment Account
      final restrictedCp = CompanyProvider()
        ..currentCompanyId = 1
        ..companyName = 'Alpha Coir'
        ..currentOrgId = 10
        ..currentRole = 'Operator'
        ..userGlobalRole = 'Operator';
      restrictedCp.setAvailableEntities(
        orgs: const [
          {'organization_id': 10, 'org_name': 'Alpha Group'},
        ],
        companies: const [
          {'id': 1, 'name': 'Alpha Coir'},
        ],
        permissions: const ['ledger.daily.view'],
      );
      final fakeApi = _FakeDefaultAccountApiService();
      final fakeTxn = _FakeDefaultAccountTxnService(fakeApi);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<CompanyProvider>.value(value: restrictedCp),
            Provider<ApiService>.value(value: fakeApi),
          ],
          child: MaterialApp(home: DailyLedgerScreen(txnService: fakeTxn)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('daily_ledger_view_payment_account_btn')), findsNothing);

      // 2. View-only user with ledger.accounts.view sees View Payment Account on narrow Android layout & opens read-only PaymentAccountScreen
      final viewOnlyCp = CompanyProvider()
        ..currentCompanyId = 1
        ..companyName = 'Alpha Coir'
        ..currentOrgId = 10
        ..currentRole = 'Auditor'
        ..userGlobalRole = 'Auditor';
      viewOnlyCp.setAvailableEntities(
        orgs: const [
          {'organization_id': 10, 'org_name': 'Alpha Group'},
        ],
        companies: const [
          {'id': 1, 'name': 'Alpha Coir'},
        ],
        permissions: const ['ledger.daily.view', 'ledger.accounts.view'],
      );

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<CompanyProvider>.value(value: viewOnlyCp),
            Provider<ApiService>.value(value: fakeApi),
          ],
          child: MaterialApp(home: DailyLedgerScreen(txnService: fakeTxn)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('daily_ledger_view_payment_account_btn')), findsOneWidget);

      await tester.tap(find.byKey(const Key('daily_ledger_view_payment_account_btn')));
      await tester.pumpAndSettle();
      expect(find.byType(PaymentAccountScreen), findsOneWidget);
      expect(find.text('HDFC Bank'), findsOneWidget);
      expect(find.text('Add Account'), findsNothing);
      expect(find.byIcon(Icons.edit), findsNothing);
      expect(find.byIcon(Icons.delete), findsNothing);
    });
  });

  group('Transaction screens preselect Default Account and allow changing it', () {
    testWidgets('GeneralTransactionScreen & IntercompanyTransferScreen preselect HDFC Bank instead of Petty Cash', (tester) async {
      final company = _TestCompany();
      final fakeApi = _FakeDefaultAccountApiService();
      final fakeTxn = _FakeDefaultAccountTxnService(fakeApi);

      // 1. IntercompanyTransferScreen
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
      expect(find.text('HDFC Bank (₹54321.50)'), findsOneWidget);

      // Editable: user can switch to Petty Cash
      await tester.tap(find.text('HDFC Bank (₹54321.50)'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Petty Cash (₹1500.00)').last);
      await tester.pumpAndSettle();
      expect(find.text('Petty Cash (₹1500.00)'), findsOneWidget);

      // 2. GeneralTransactionScreen
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<CompanyProvider>.value(value: company),
            Provider<ApiService>.value(value: fakeApi),
          ],
          child: MaterialApp(
            home: GeneralTransactionScreen(apiService: fakeApi, txnService: fakeTxn),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('HDFC Bank'), findsWidgets);
    });
  });
}
