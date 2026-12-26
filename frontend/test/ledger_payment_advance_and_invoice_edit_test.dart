import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/screens/daily_ledger_screen.dart';
import 'package:frontend/screens/employees_screen.dart';
import 'package:frontend/screens/gst_invoice_screen.dart';
import 'package:frontend/screens/purchase_invoice_screen.dart';
import 'package:frontend/services/api_service.dart';
import 'package:frontend/services/format_service.dart';
import 'package:frontend/services/transaction_service.dart';

class _FakeLedgerAndInvoiceApiService extends ApiService {
  List<Map<String, dynamic>> fakeAccountHistory = [];
  List<Map<String, dynamic>> fakeEmployees = [
    {'id': 1, 'name': 'Ravi Kumar', 'role': 'Operator', 'status': 'Active'},
  ];

  Map<String, dynamic>? savedPurchaseInvoice;
  Map<String, dynamic>? lastPurchaseUpdatePayload;
  Map<String, dynamic>? savedGstInvoice;
  Map<String, dynamic>? lastGstUpdatePayload;

  @override
  Future<Map<String, dynamic>?> getCompanyProfile() async => {
        'company_name': 'SS Coir Mill',
        'state': 'Tamil Nadu',
        'address': '10 Mill Road',
        'gstin': '33AAAAA0000A1Z5',
      };

  @override
  Future<List<Map<String, dynamic>>> getAppConfigurations({
    String? category,
    String? status,
  }) async {
    if (category == 'Payment Account') {
      return [
        {'id': 1, 'name': 'HDFC Bank', 'account_type': 'Bank'},
        {'id': 2, 'name': 'Cash Drawer', 'account_type': 'Cash'},
      ];
    }
    if (category == 'Payment Mode') {
      return [
        {'id': 1, 'name': 'Bank Transfer'},
        {'id': 2, 'name': 'Cash'},
      ];
    }
    return [];
  }

  @override
  Future<List<dynamic>> getEmployees({bool includeInactive = false}) async => fakeEmployees;

  @override
  Future<List<Map<String, dynamic>>> getFinancialPeriods({int? companyId}) async => [];

  @override
  Future<Map<String, dynamic>?> getPeriodDailyLedger({
    int? periodId,
    String? fromDate,
    String? toDate,
    String? paymentAccount,
    String? txnType,
    String? module,
    int? companyId,
  }) async =>
      null;

  @override
  Future<List<Map<String, dynamic>>> getEmployeeAccountHistory(int employeeId) async =>
      fakeAccountHistory;

  @override
  Future<double> getEmployeeAdvanceBalance(int employeeId) async => 500.0;

  Future<List<dynamic>> getPayrolls({int? employeeId}) async => [];

  @override
  Future<List<dynamic>> getAttendance(String dateStr) async => [];

  @override
  Future<List<Map<String, dynamic>>> getEmployeeWorkRates(int employeeId) async => [];

  @override
  Future<List<Map<String, dynamic>>> getJobTypes({bool includeInactive = false}) async => [];

  @override
  Future<List<Map<String, dynamic>>> getEmployeeDocuments(int employeeId) async => [];

  @override
  Future<List<dynamic>> getProducts() async => [
        {
          'id': 14,
          'name': 'Brown Fiber',
          'hsn_code': '5305',
          'primary_unit': 'KG',
          'secondary_unit': 'Bundles',
          'conversion_factor': 35.0,
          'auto_convert': false,
          'gst_rate': 5.0,
          'default_purchase_price': 20.0,
          'default_selling_price': 30.0,
        },
        {
          'id': 15,
          'name': 'Coir Pith',
          'hsn_code': '5305',
          'primary_unit': 'KG',
          'secondary_unit': 'Tons',
          'conversion_factor': 1000.0,
          'auto_convert': true,
          'gst_rate': 5.0,
          'default_purchase_price': 10.0,
          'default_selling_price': 15.0,
        },
      ];

  @override
  Future<List<Map<String, dynamic>>> getProductSubTypes({int? typeId, bool forceRefresh = false}) async => [];

  @override
  Future<List<dynamic>> getClients() async => [
        {
          'id': 22,
          'company_name': 'Green Earth Exports',
          'state': 'Tamil Nadu',
          'gstin': '33BBBBB1111B1Z2',
          'address': 'Salem',
          'phone': '9876543210',
        },
      ];

  @override
  Future<List<dynamic>> getGstCustomers() async => [
        {
          'id': 22,
          'company_name': 'Green Earth Exports',
          'name_board': 'Green Earth Exports',
          'state': 'Tamil Nadu',
          'gstin': '33BBBBB1111B1Z2',
          'address': 'Salem',
          'phone': '9876543210',
        },
      ];

  @override
  Future<List<Map<String, dynamic>>> getPurchaseInvoices() async =>
      savedPurchaseInvoice != null ? [savedPurchaseInvoice!] : [];

  @override
  Future<Map<String, dynamic>?> getPurchaseInvoiceById(int id) async => savedPurchaseInvoice;

  @override
  Future<List<Map<String, dynamic>>> getPurchaseInvoicePayments(int invoiceId) async => [
        {'id': 1, 'amount': 200.0, 'discount_amount': 0.0, 'payment_date': '2026-12-01'},
      ];

  @override
  Future<Map<String, dynamic>> updatePurchaseInvoice(int id, Map<String, dynamic> payload) async {
    lastPurchaseUpdatePayload = Map<String, dynamic>.from(payload);
    savedPurchaseInvoice = {
      ...?savedPurchaseInvoice,
      ...payload,
      'id': id,
    };
    return savedPurchaseInvoice!;
  }

  @override
  Future<Map<String, dynamic>?> getEntityPeriodBalances(
    String entityType, {
    int? periodId,
    int? companyId,
    String? asOfDate,
  }) async =>
      null;

  @override
  Future<Map<String, dynamic>?> getGstInvoiceById(int id) async => savedGstInvoice;

  @override
  Future<List<Map<String, dynamic>>> getGstInvoicePayments(int invoiceId) async => [
        {'id': 11, 'amount': 500.0, 'discount_amount': 0.0, 'payment_date': '2026-12-01'},
      ];

  @override
  Future<Map<String, dynamic>> updateGstInvoice(int id, Map<String, dynamic> payload) async {
    lastGstUpdatePayload = Map<String, dynamic>.from(payload);
    savedGstInvoice = {
      ...?savedGstInvoice,
      ...payload,
      'id': id,
    };
    return savedGstInvoice!;
  }
}

class _FakePeriodRecoveryApiService extends _FakeLedgerAndInvoiceApiService {
  @override
  Future<List<Map<String, dynamic>>> getFinancialPeriods({int? companyId}) async => [
        {
          'id': 1,
          'name': 'FY 2026-27',
          'start_date': '2026-04-01',
          'end_date': '2027-03-31',
          'status': 'Open',
        },
      ];

  @override
  Future<Map<String, dynamic>?> getPeriodDailyLedger({
    int? periodId,
    String? fromDate,
    String? toDate,
    String? paymentAccount,
    String? txnType,
    String? module,
    int? companyId,
  }) async =>
      {
        'period': {'id': 1, 'name': 'FY 2026-27', 'start_date': '2026-04-01', 'end_date': '2027-03-31', 'status': 'Open'},
        'summary': {'opening_signed': 5000.0},
        'opening_entries': [
          {
            'id': -1,
            'is_opening_entry': true,
            'txn_date': '2026-04-01',
            'txn_type': 'Credit',
            'module': 'Opening Balance',
            'payment_account': 'Cash Drawer',
            'amount': 5000.0,
            'signed_amount': 5000.0,
            'balance_after': 5000.0,
            'opening_source_type': 'manual',
          },
        ],
        'transactions': [
          {
            'id': 1,
            'txn_date': '2026-12-10',
            'txn_type': 'Debit',
            'module': 'Purchase',
            'category': 'Raw Material',
            'payment_account': 'HDFC Bank',
            'amount': '900.0',
            'balance_after': '49100.0',
            'description': 'Purchase Payment #1',
          },
          {
            'id': 2,
            'txn_date': '2026-12-11',
            'txn_type': 'Debit',
            'module': 'HR',
            'category': 'Salary',
            'payment_account': 'HDFC Bank',
            'amount': 3500.0,
            'balance_after': '45600.0',
            'description': 'Payment & Advance - Ravi Kumar (2026-12-01 to 2026-12-10)',
            'detail': jsonEncode({
              'employee_name': 'Ravi Kumar',
              'payment_amount': '3500.0',
              'advance_deduction': '500.0',
            }),
          },
          {
            'id': 3,
            'txn_date': '2026-12-12',
            'txn_type': 'Credit',
            'module': 'Sales',
            'category': 'Sales Receipt',
            'payment_account': 'Cash Drawer',
            'amount': '1500.0',
            'balance_after': 6500.0,
            'description': 'Latest Cash Sale',
          },
        ],
      };
}

class _FakeDailyTxnService extends TransactionService {
  final List<Map<String, dynamic>> txns;
  _FakeDailyTxnService(this.txns);

  @override
  Future<List<Map<String, dynamic>>> getAccountsWithBalances() async => [
        {'id': 1, 'name': 'HDFC Bank', 'type': 'Bank', 'current_balance': 50000.0},
        {'id': 2, 'name': 'Cash Drawer', 'type': 'Cash', 'current_balance': 10000.0},
      ];

  @override
  Future<List<Map<String, dynamic>>> getTransactions({
    String? fromDate,
    String? toDate,
    String? module,
    String? paymentAccount,
    String? txnType,
  }) async =>
      txns;

  @override
  Future<Map<String, dynamic>> getFinancialReportData({
    String? fromDate,
    String? toDate,
  }) async =>
      {'total_credit': 0.0, 'total_debit': 0.0, 'net_balance': 0.0};
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await FormatService.instance.applySettings(
      dateFormat: 'dd/MM/yyyy',
      currencySymbol: '₹',
      currencyCode: 'INR',
      persist: false,
      preferences: {
        'round_off_rules': {
          'round_off_purchase_total': {'mode': 'none', 'precision': '1', 'method': 'normal'},
          'round_off_sales_total': {'mode': 'none', 'precision': '1', 'method': 'normal'},
        },
      },
    );
  });

  testWidgets('DailyLedgerScreen renders Payment & Advance as Payment Account | Employee Name | Total Amount - Advance = Amount without altering other purposes', (tester) async {
    final fakeApi = _FakeLedgerAndInvoiceApiService();
    final cp = CompanyProvider();
    cp.isGlobalAdmin = true;

    final fakeTxnSvc = _FakeDailyTxnService([
      {
        'id': 1,
        'txn_date': '2026-12-10',
        'txn_type': 'Debit',
        'module': 'HR',
        'category': 'Salary',
        'payment_account': 'HDFC Bank',
        'amount': 4000.0,
        'balance_after': 46000.0,
        'description': 'Payment & Advance - Ravi Kumar (2026-12-01 to 2026-12-10)',
        'detail': jsonEncode({
          'employee_name': 'Ravi Kumar',
          'payment_amount': 4000.0,
          'total_payment_amount': 4000.0,
          'advance_deduction': 1000.0,
          'payroll_id': 7,
        }),
      },
      {
        'id': 2,
        'txn_date': '2026-12-11',
        'txn_type': 'Debit',
        'module': 'General',
        'category': 'Tea & Snacks',
        'payment_account': 'Cash Drawer',
        'amount': 250.0,
        'description': 'Office Tea Expense',
      },
    ]);

    tester.view.physicalSize = const Size(1280, 1800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiService>.value(value: fakeApi),
          ChangeNotifierProvider<CompanyProvider>.value(value: cp),
        ],
        child: MaterialApp(
          home: DailyLedgerScreen(txnService: fakeTxnSvc),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.textContaining('Purpose: Payment & Advance'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    // Payment & Advance row displays the single equation format
    expect(find.textContaining('Purpose: Payment & Advance'), findsOneWidget);
    expect(find.text('Payment Account'), findsWidgets);
    expect(find.text('Employee Name'), findsWidgets);
    expect(find.text('Total Amount - Advance = Amount'), findsOneWidget);
    expect(find.text('HDFC Bank'), findsWidgets);
    expect(find.text('Ravi Kumar'), findsOneWidget);
    expect(find.text('₹5000.00 - ₹1000.00 = ₹4000.00', findRichText: true), findsOneWidget);

    // Other transaction purposes retain normal display
    expect(find.textContaining('Office Tea Expense'), findsOneWidget);
    expect(find.textContaining('- ₹250.00'), findsOneWidget);
  });

  testWidgets('DailyLedgerScreen renders multiple records with stringified numbers and recovers all records from period-daily-ledger when raw query returns fewer rows', (tester) async {
    final fakeApi = _FakePeriodRecoveryApiService();
    final cp = CompanyProvider()..isGlobalAdmin = true;
    // Simulate raw-query returning only 1 row while period-daily-ledger has 3 rows
    final fakeTxnSvc = _FakeDailyTxnService([
      {
        'id': 3,
        'txn_date': '2026-12-12',
        'txn_type': 'Credit',
        'module': 'Sales',
        'category': 'Sales Receipt',
        'payment_account': 'Cash Drawer',
        'amount': '1500.0',
        'description': 'Latest Cash Sale',
      },
    ]);

    // Simulate standard phone viewport (390x844) to ensure header/balance/filter scroll with records
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiService>.value(value: fakeApi),
          ChangeNotifierProvider<CompanyProvider>.value(value: cp),
        ],
        child: MaterialApp(
          home: DailyLedgerScreen(txnService: fakeTxnSvc),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('daily_ledger_scroll_view')), findsOneWidget);
    // Newest / last entered record is at the top, followed by older records
    expect(find.textContaining('Latest Cash Sale'), findsOneWidget);
    expect(find.textContaining('Purpose: Payment & Advance'), findsOneWidget);
    expect(
      tester.getTopLeft(find.textContaining('Latest Cash Sale')).dy,
      lessThan(tester.getTopLeft(find.textContaining('Purpose: Payment & Advance')).dy),
    );

    await tester.scrollUntilVisible(
      find.textContaining('Opening Balance • Cash Drawer'),
      250,
      scrollable: find.descendant(
        of: find.byKey(const Key('daily_ledger_scroll_view')),
        matching: find.byType(Scrollable),
      ).first,
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('Purchase Payment #1'), findsOneWidget);
    expect(find.textContaining('Opening Balance • Cash Drawer'), findsOneWidget);
    expect(
      tester.getTopLeft(find.textContaining('Purchase Payment #1')).dy,
      lessThan(tester.getTopLeft(find.textContaining('Opening Balance • Cash Drawer')).dy),
    );

    // Scroll back up and verify Hide Summary frees additional vertical space cleanly
    await tester.drag(find.byKey(const Key('daily_ledger_scroll_view')), const Offset(0, 600));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('daily_ledger_toggle_summary_btn')));
    await tester.pumpAndSettle();
    expect(find.text('Show Summary'), findsOneWidget);
  });

  testWidgets('Employee Account Ledger displays Payment & Advance in Payment Account | Employee Name | Total Amount - Advance = Amount format', (tester) async {
    final fakeApi = _FakeLedgerAndInvoiceApiService()
      ..fakeAccountHistory = [
        {
          'id': 10,
          'employee_id': 1,
          'description': 'Advance',
          'amount': 1000.0,
          'date': '2026-12-01',
          'payroll_id': 0,
          'payment_account': 'Cash Drawer',
        },
        {
          'id': 11,
          'employee_id': 1,
          'description': 'Advance Deduction',
          'amount': 500.0,
          'date': '2026-12-10',
          'payroll_id': 5,
          'payment_account': 'HDFC Bank',
        },
        {
          'id': 12,
          'employee_id': 1,
          'description': 'Payment',
          'amount': 2500.0,
          'date': '2026-12-10',
          'payroll_id': 5,
          'payment_account': 'HDFC Bank',
        },
      ];
    final cp = CompanyProvider();
    cp.isGlobalAdmin = true;

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiService>.value(value: fakeApi),
          ChangeNotifierProvider<CompanyProvider>.value(value: cp),
        ],
        child: MaterialApp(
          home: EmployeeDetailScreen(
            employee: {'id': 1, 'name': 'Ravi Kumar', 'role': 'Operator', 'status': 'Active'},
            onEmployeeUpdated: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.descendant(of: find.byType(TabBar), matching: find.text('Account Ledger')));
    await tester.pumpAndSettle();

    expect(find.textContaining('Purpose: Payment & Advance'), findsOneWidget);
    expect(find.text('Payment Account'), findsWidgets);
    expect(find.text('Employee Name'), findsOneWidget);
    expect(find.text('Total Amount - Advance = Amount'), findsOneWidget);
    expect(find.text('₹3000.00 - ₹500.00 = ₹2500.00', findRichText: true), findsOneWidget);
    // Standalone Advance row preserves normal +/- format and appears below newer Payment & Advance
    expect(find.text('+ 1000.00'), findsOneWidget);
    expect(
      tester.getTopLeft(find.textContaining('Purpose: Payment & Advance')).dy,
      lessThan(tester.getTopLeft(find.text('+ 1000.00')).dy),
    );
  });

  testWidgets('PurchaseInvoiceFormDialog Edit mode distinguishes editable Unit Price from read-only totals, restores Auto Convert OFF secondary pricing, and updates totals accurately', (tester) async {
    await FormatService.instance.applySettings(
      dateFormat: 'dd/MM/yyyy',
      currencySymbol: '₹',
      currencyCode: 'INR',
      persist: false,
      preferences: {
        'round_off_rules': {
          'round_off_purchase_total': {'mode': 'round_off_editable', 'precision': '1', 'method': 'normal'},
          'round_off_sales_total': {'mode': 'none', 'precision': '1', 'method': 'normal'},
        },
      },
    );
    final fakeApi = _FakeLedgerAndInvoiceApiService()
      ..savedPurchaseInvoice = {
        'id': 501,
        'invoice_no': 'PINV-501',
        'invoice_date': '2026-12-10',
        'vendor_id': 1,
        'vendor_name': 'Green Husk Suppliers',
        'vendor_state': 'Tamil Nadu',
        'freight_paid_by': 'None',
        'loading_charges': 0.0,
        'freight_charges': 0.0,
        'subtotal': 1800.0,
        'taxable_amount': 1800.0,
        'cgst_amount': 45.0,
        'sgst_amount': 45.0,
        'igst_amount': 0.0,
        'grand_total': 1890.0,
        'paid_amount': 200.0,
        'discount': 0.0,
        'balance_amount': 1690.0,
        'payment_account': 'HDFC Bank',
        'payment_account_type': 'Bank Transfer',
        'items': [
          {
            'product_id': 14,
            'description': 'Brown Fiber',
            'hsn': '5305',
            'primary_qty': 0.0,
            'secondary_qty': 2.0,
            'primary_unit': 'KG',
            'secondary_unit': 'Bundles',
            'conversion_factor': 35.0,
            'price_per_primary': 0.0,
            'price_per_secondary': 900.0,
            'gst_rate': 5.0,
            'amount': 1800.0,
          },
        ],
      };

    final cp = CompanyProvider();
    final products = await fakeApi.getProducts();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiService>.value(value: fakeApi),
          ChangeNotifierProvider<CompanyProvider>.value(value: cp),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 900,
              height: 850,
              child: PurchaseInvoiceFormDialog(
                editInvoiceId: 501,
                purchases: const [],
                products: products,
                vendors: const [
                  {'id': 1, 'name': 'Green Husk Suppliers', 'state': 'Tamil Nadu'},
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Auto Convert OFF secondary price/qty restored accurately (not ₹0.00!)
    expect(tester.widget<Text>(find.byKey(const Key('pinv_item_0_amount'))).data, '₹1800.00');
    expect(tester.widget<Text>(find.byKey(const Key('pinv_grand_total_text'))).data, '₹1890.00');
    expect(find.text('Item Amount (Auto-Calculated)'), findsOneWidget);
    expect(find.text('Subtotal (Auto)'), findsOneWidget);
    expect(find.text('Grand Total (Auto)'), findsOneWidget);

    // Override Grand Total must NOT be pre-filled when savedGrand == autoGrand
    final overrideCtrl = tester.widget<TextFormField>(find.byKey(const Key('pinv_grand_total_editable'))).controller!;
    expect(overrideCtrl.text, isEmpty);

    // Edit Secondary Unit Price from 900 -> 1000 (Auto Convert OFF keeps Primary Price 0)
    await tester.ensureVisible(find.byKey(const Key('pinv_item_0_sec_price')));
    await tester.enterText(find.byKey(const Key('pinv_item_0_sec_price')), '1000');
    await tester.pumpAndSettle();

    expect(tester.widget<Text>(find.byKey(const Key('pinv_item_0_amount'))).data, '₹2000.00');
    expect(tester.widget<Text>(find.byKey(const Key('pinv_grand_total_text'))).data, '₹2100.00');
    expect(tester.widget<TextFormField>(find.byKey(const Key('pinv_item_0_pri_price'))).controller!.text, '0');
    expect(tester.widget<TextFormField>(find.byKey(const Key('pinv_balance_field'))).controller!.text, '1900.00');

    await tester.ensureVisible(find.byKey(const Key('pinv_save_btn')));
    await tester.tap(find.byKey(const Key('pinv_save_btn')));
    await tester.pumpAndSettle();

    expect(fakeApi.lastPurchaseUpdatePayload, isNotNull);
    expect(fakeApi.lastPurchaseUpdatePayload!['grand_total'], 2100.0);
    expect(fakeApi.lastPurchaseUpdatePayload!['paid_amount'], 200.0);
  });

  testWidgets('GstInvoiceFormTab Edit mode clarifies Unit Price vs read-only Item Amount, reconstructs Auto Convert OFF secondary pricing, and updates totals', (tester) async {
    await FormatService.instance.applySettings(
      dateFormat: 'dd/MM/yyyy',
      currencySymbol: '₹',
      currencyCode: 'INR',
      persist: false,
      preferences: {
        'round_off_rules': {
          'round_off_purchase_total': {'mode': 'none', 'precision': '1', 'method': 'normal'},
          'round_off_sales_total': {'mode': 'round_off_editable', 'precision': '1', 'method': 'normal'},
        },
      },
    );
    final fakeApi = _FakeLedgerAndInvoiceApiService()
      ..savedGstInvoice = {
        'id': 801,
        'invoice_no': 'SS-801',
        'date': '2026-12-10',
        'customer_id': 22,
        'customer_name': 'Green Earth Exports',
        'customer_state': 'Tamil Nadu',
        'customer': {
          'id': 22,
          'company_name': 'Green Earth Exports',
          'name_board': 'Green Earth Exports',
          'state': 'Tamil Nadu',
          'gstin': '33BBBBB1111B1Z2',
          'address': 'Salem',
          'phone': '9876543210',
        },
        'freight_paid_by': 'None',
        'loading_charges': 0.0,
        'freight_charges': 0.0,
        'gst_rate': 5.0,
        'subtotal': 1800.0,
        'taxable_amount': 1800.0,
        'cgst_amount': 45.0,
        'sgst_amount': 45.0,
        'igst_amount': 0.0,
        'grand_total': 1890.0,
        'paid_amount': 500.0,
        'discount': 0.0,
        'balance_amount': 1390.0,
        'payment_account': 'HDFC Bank',
        'payment_account_type': 'Bank Transfer',
        'items': [
          {
            'product_id': 14,
            'description': 'Brown Fiber',
            'hsn': '5305',
            'qty': 70.0,
            'secondary_quantity': '2',
            'unit': 'KG',
            'secondary_unit': 'Bundles',
            'rate': 0.0,
            'gst_rate': 5.0,
            'amount': 1800.0,
          },
        ],
      };

    final cp = CompanyProvider();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiService>.value(value: fakeApi),
          ChangeNotifierProvider<CompanyProvider>.value(value: cp),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: GstInvoiceFormTab(editInvoiceId: 801),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Auto Convert OFF secondary price reconstructed from saved amount / secondary_quantity
    expect(tester.widget<TextFormField>(find.byKey(const Key('gst_item_0_sec_rate'))).controller!.text, '900');
    expect(tester.widget<Text>(find.byKey(const Key('gst_item_0_amount'))).data, '₹1800.00');
    expect(tester.widget<Text>(find.byKey(const Key('ginv_grand_total_text'))).data, '₹1890');
    expect(find.text('Item Amount (Auto-Calculated)'), findsOneWidget);
    expect(find.text('Subtotal (Auto)'), findsOneWidget);
    expect(find.text('Grand Total (Auto)'), findsOneWidget);

    // Override Grand Total must NOT be pre-filled when saved total matches auto-calculated total
    final overrideCtrl = tester.widget<TextFormField>(find.byKey(const Key('ginv_grand_total_editable'))).controller!;
    expect(overrideCtrl.text, isEmpty);

    // Edit Secondary Unit Price 900 -> 1100 and check auto recalculation
    await tester.ensureVisible(find.byKey(const Key('gst_item_0_sec_rate')));
    await tester.enterText(find.byKey(const Key('gst_item_0_sec_rate')), '1100');
    await tester.pumpAndSettle();

    expect(tester.widget<Text>(find.byKey(const Key('gst_item_0_amount'))).data, '₹2200.00');
    expect(tester.widget<Text>(find.byKey(const Key('ginv_grand_total_text'))).data, '₹2310');

    await tester.ensureVisible(find.widgetWithText(ElevatedButton, 'Update Invoice'));
    await tester.tap(find.widgetWithText(ElevatedButton, 'Update Invoice'));
    await tester.pumpAndSettle();

    expect(fakeApi.lastGstUpdatePayload, isNotNull);
    expect(fakeApi.lastGstUpdatePayload!['grand_total'], 2310.0);
    expect(fakeApi.lastGstUpdatePayload!['paid_amount'], 500.0);
  });
}
