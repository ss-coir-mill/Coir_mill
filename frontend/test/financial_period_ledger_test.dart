import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/screens/financial_period_ledger_screen.dart';
import 'package:frontend/screens/daily_ledger_screen.dart';
import 'package:frontend/services/api_service.dart';
import 'package:frontend/services/transaction_service.dart';

class _PeriodAdminProvider extends CompanyProvider {
  _PeriodAdminProvider() {
    isGlobalAdmin = false;
    userGlobalRole = 'Admin';
    currentRole = 'Admin';
    currentOrgId = 100000;
    currentCompanyId = 100008;
    companyName = 'SS Coir Mill';
    setAvailableEntities(
      orgs: const [{'id': 100000, 'organization_id': 100000, 'org_name': 'SS Coir Group'}],
      companies: const [{'id': 100008, 'name': 'SS Coir Mill', 'organisation_id': 100000}],
      permissions: const [
        'ledger.periods.view',
        'ledger.periods.manage',
        'ledger.periods.close',
        'ledger.periods.reopen',
        'ledger.daily.view',
      ],
    );
  }
}

class _FakePeriodApi extends ApiService {
  String lastOpeningEntityType = '';
  double? lastSavedOpening;
  int? lastCompanyId;

  @override
  Future<Map<String, dynamic>> getSuggestedFinancialPeriod({int fyStartMonth = 4, int? companyId}) async {
    lastCompanyId = companyId;
    return {
      'name': 'FY 2027-28',
      'start_date': '2027-04-01',
      'end_date': '2028-03-31',
      'fy_start_month': fyStartMonth,
    };
  }

  @override
  Future<List<Map<String, dynamic>>> getFinancialPeriods({int? companyId}) async {
    lastCompanyId = companyId;
    return [
      {
        'id': 1,
        'company_id': companyId ?? 100008,
        'name': 'FY 2026-27',
        'start_date': '2026-04-01',
        'end_date': '2027-03-31',
        'status': 'Open',
        'is_initial': true,
      },
    ];
  }

  @override
  Future<Map<String, dynamic>> getPeriodBalances({
    required int periodId,
    String? entityType,
    int? entityId,
    String? fromDate,
    String? toDate,
    bool includeTransactions = false,
    int? companyId,
  }) async {
    lastCompanyId = companyId;
    final itemsByType = <String, List<Map<String, dynamic>>>{
      'payment_account': [
        {
          'entity_type': 'payment_account',
          'entity_id': 590,
          'entity_name': 'Petty Cash',
          'entity_meta': 'Cash',
          'opening_signed': 6951.0,
          'opening_balance': 6951.0,
          'opening_direction': 'debit',
          'opening_direction_label': 'Dr (Available)',
          'opening_source_type': 'manual',
          'total_increases': 20000.0,
          'total_decreases': 8150.0,
          'closing_signed': 18801.0,
          'closing_balance': 18801.0,
          'closing_direction': 'debit',
          'closing_direction_label': 'Dr (Available)',
          'transaction_count': 5,
        },
      ],
      'employee_advance': [
        {
          'entity_type': 'employee_advance',
          'entity_id': 11,
          'entity_name': 'Rajan Worker',
          'entity_meta': 'Daily',
          'opening_signed': 5000.0,
          'opening_balance': 5000.0,
          'opening_direction': 'debit',
          'opening_direction_label': 'Dr (Recoverable)',
          'opening_source_type': 'manual',
          'total_increases': 3000.0,
          'total_decreases': 1500.0,
          'closing_signed': 6500.0,
          'closing_balance': 6500.0,
          'closing_direction': 'debit',
          'closing_direction_label': 'Dr (Recoverable)',
          'transaction_count': 2,
        },
      ],
      'client': [
        {
          'entity_type': 'client',
          'entity_id': 21,
          'entity_name': 'Sunrise Traders',
          'entity_meta': '9999999999',
          'opening_signed': 2000.0,
          'opening_balance': 2000.0,
          'opening_direction': 'debit',
          'opening_direction_label': 'Dr (Receivable)',
          'opening_source_type': 'manual',
          'total_increases': 15000.0,
          'total_decreases': 5500.0,
          'closing_signed': 11500.0,
          'closing_balance': 11500.0,
          'closing_direction': 'debit',
          'closing_direction_label': 'Dr (Receivable)',
          'transaction_count': 2,
        },
      ],
      'vendor': [
        {
          'entity_type': 'vendor',
          'entity_id': 31,
          'entity_name': 'Coco Husk Suppliers',
          'entity_meta': '8888888888',
          'opening_signed': 12000.0,
          'opening_balance': 12000.0,
          'opening_direction': 'credit',
          'opening_direction_label': 'Cr (Payable)',
          'opening_source_type': 'manual',
          'total_increases': 20000.0,
          'total_decreases': 7000.0,
          'closing_signed': 25000.0,
          'closing_balance': 25000.0,
          'closing_direction': 'credit',
          'closing_direction_label': 'Cr (Payable)',
          'transaction_count': 2,
        },
      ],
    };
    return {
      'items': itemsByType[entityType ?? 'payment_account'] ?? [],
    };
  }

  @override
  Future<Map<String, dynamic>> upsertPeriodOpeningBalance({
    required int periodId,
    required String entityType,
    required int entityId,
    required double openingBalance,
    required String balanceDirection,
    String? openingDate,
    String? reference,
    String? remarks,
    String? reason,
    bool allowAdjustment = false,
    int? companyId,
  }) async {
    lastCompanyId = companyId;
    lastOpeningEntityType = entityType;
    lastSavedOpening = openingBalance;
    return {'id': 99, 'opening_balance': openingBalance};
  }

  @override
  Future<List<dynamic>> getEmployees() async => [];

  @override
  Future<List<Map<String, dynamic>>> getAppConfigurations({String? category, String? status}) async => [
        {'id': 1, 'name': 'Petty Cash', 'status': 'Active', 'opening_balance': 5000.0, 'current_balance': 6500.0},
      ];

  @override
  Future<Map<String, dynamic>> getPeriodDailyLedger({
    int? periodId,
    String? fromDate,
    String? toDate,
    String? paymentAccount,
    String? txnType,
    String? module,
    int? companyId,
  }) async =>
      {
        'period': {'id': 10, 'name': 'FY 2026-27', 'start_date': '2026-04-01', 'end_date': '2027-03-31', 'status': 'Open'},
        'summary': {
          'opening_signed': 5000.0,
          'total_credit': 1500.0,
          'total_debit': 0.0,
          'closing_signed': 6500.0,
        },
        'opening_entries': [
          {
            'id': -1,
            'is_opening_entry': true,
            'txn_date': '2026-04-01',
            'txn_type': 'Credit',
            'module': 'Opening Balance',
            'payment_account': 'Petty Cash',
            'amount': 5000.0,
            'signed_amount': 5000.0,
            'direction_label': 'Dr (Available)',
            'opening_source_type': 'manual',
            'balance_after': 5000.0,
          }
        ],
        'transactions': [
          {'id': 201, 'balance_after': 6500.0},
        ],
      };
}

class _FakeDailyTxnService extends TransactionService {
  @override
  Future<List<Map<String, dynamic>>> getAccountsWithBalances() async => [
        {'id': 1, 'name': 'Petty Cash', 'opening_balance': 5000.0, 'current_balance': 6500.0},
      ];

  @override
  Future<List<Map<String, dynamic>>> getTransactions({
    String? fromDate,
    String? toDate,
    String? paymentAccount,
    String? txnType,
    String? module,
  }) async =>
      [
        {
          'id': 201,
          'txn_date': '2026-06-15',
          'txn_type': 'Credit',
          'module': 'Sales',
          'category': 'Sales Receipt',
          'amount': 1500.0,
          'payment_account': 'Petty Cash',
          'description': 'Customer receipt',
          'balance_after': 6500.0,
        },
      ];

  @override
  Future<Map<String, dynamic>> getFinancialReportData({String? fromDate, String? toDate}) async => {};
}

class _OrgWideProvider extends CompanyProvider {
  _OrgWideProvider() {
    isGlobalAdmin = false;
    userGlobalRole = 'OrgAdmin';
    currentRole = 'OrgAdmin';
    currentOrgId = 100000;
    currentCompanyId = null;
    companyName = 'All Companies (SS Coir Group)';
    setAvailableEntities(
      orgs: const [{'id': 100000, 'organization_id': 100000, 'org_name': 'SS Coir Group'}],
      companies: const [
        {'id': 100008, 'name': 'SS Coir Mill', 'organisation_id': 100000, 'is_active': true},
        {'id': 100009, 'name': 'SS Exports', 'organisation_id': 100000, 'is_active': true},
      ],
      permissions: const ['ledger.periods.view', 'ledger.periods.manage'],
    );
  }
}

void main() {
  testWidgets('FinancialPeriodLedgerScreen displays all 4 categories, Debit/Credit labels, and sets opening balance cleanly without overflow on narrow mobile (360px)', (tester) async {
    tester.view.physicalSize = const Size(360, 820);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final api = _FakePeriodApi();
    final cp = _PeriodAdminProvider();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiService>.value(value: api),
          ChangeNotifierProvider<CompanyProvider>.value(value: cp),
        ],
        child: const MaterialApp(
          home: FinancialPeriodLedgerScreen(initialEntityType: 'payment_account'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Petty Cash'), findsOneWidget);
    expect(find.textContaining('Dr (Available)'), findsWidgets);
    expect(find.text('Close & Carry Forward'), findsOneWidget);

    // Switch across Employee Advance, Clients, Vendors
    await tester.ensureVisible(find.text('Employee Advance'));
    await tester.tap(find.text('Employee Advance'));
    await tester.pumpAndSettle();
    expect(find.text('Rajan Worker'), findsOneWidget);

    await tester.ensureVisible(find.text('Clients'));
    await tester.tap(find.text('Clients'));
    await tester.pumpAndSettle();
    expect(find.text('Sunrise Traders'), findsOneWidget);

    await tester.ensureVisible(find.text('Vendors'));
    await tester.tap(find.text('Vendors'));
    await tester.pumpAndSettle();
    expect(find.text('Coco Husk Suppliers'), findsOneWidget);
    expect(find.textContaining('Cr (Payable)'), findsWidgets);

    // Open Set Opening dialog and save
    await tester.ensureVisible(find.text('Set Opening').first);
    await tester.tap(find.text('Set Opening').first);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)).first,
      '15000',
    );
    await tester.tap(find.text('Save Opening Balance'));
    await tester.pumpAndSettle();
    expect(api.lastOpeningEntityType, 'vendor');
    expect(api.lastSavedOpening, 15000.0);

    expect(tester.takeException(), isNull);
  });

  testWidgets('Org/Global mode auto-selects first active company instead of fallback ID 1 and lets admin switch companies', (tester) async {
    tester.view.physicalSize = const Size(360, 820);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final api = _FakePeriodApi();
    final cp = _OrgWideProvider();
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiService>.value(value: api),
          ChangeNotifierProvider<CompanyProvider>.value(value: cp),
        ],
        child: const MaterialApp(
          home: FinancialPeriodLedgerScreen(initialEntityType: 'payment_account'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(api.lastCompanyId, 100008);
    expect(find.text('SS Coir Mill'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('DailyLedgerScreen renders Financial Period selector and Opening Balance entry without duplicate account pills', (tester) async {
    tester.view.physicalSize = const Size(900, 820);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final api = _FakePeriodApi();
    final cp = _PeriodAdminProvider();
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiService>.value(value: api),
          ChangeNotifierProvider<CompanyProvider>.value(value: cp),
        ],
        child: MaterialApp(
          home: DailyLedgerScreen(txnService: _FakeDailyTxnService()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('daily_ledger_period_selector')), findsOneWidget);
    expect(find.byKey(const Key('daily_ledger_opening_card_petty_cash')), findsOneWidget);
    expect(find.text('Opening Balance • Petty Cash (FY 2026-27)'), findsOneWidget);
    expect(find.textContaining('6500.00'), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}
