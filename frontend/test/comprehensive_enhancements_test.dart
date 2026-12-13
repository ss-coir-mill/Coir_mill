import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/services/api_service.dart';
import 'package:frontend/services/calculation_service.dart';
import 'package:frontend/widgets/bulk_payment_dialog.dart';
import 'package:frontend/widgets/read_only_field_display.dart';
import 'package:frontend/widgets/remark_display.dart';

class _EnhancementFakeApi extends ApiService {
  Map<String, dynamic>? capturedBulkPayload;
  bool? capturedIsPurchase;

  final List<Map<String, dynamic>> _vendors = [
    {'id': 1, 'name': 'Test Vendor', 'gstin': '33AAAAA0000A1Z5'},
  ];

  final List<Map<String, dynamic>> _eligibleInvoices = [
    {
      'id': 101,
      'invoice_no': 'PINV-101',
      'invoice_date': '01/12/2026',
      'grand_total': 1000.0,
      'previous_paid': 0.0,
      'discount': 0.0,
      'outstanding_balance': 1000.0,
      'status': 'Unpaid',
      'remarks': 'Urgent delivery\nCheck weight',
      'items': [
        {'description': 'Raw Husk', 'amount': 1000.0},
      ],
    },
    {
      'id': 102,
      'invoice_no': 'PINV-102',
      'invoice_date': '05/12/2026',
      'grand_total': 500.0,
      'previous_paid': 0.0,
      'discount': 0.0,
      'outstanding_balance': 500.0,
      'status': 'Unpaid',
      'remarks': 'Second lot',
      'items': [
        {'description': 'Coir Fiber', 'amount': 500.0},
      ],
    },
  ];

  final List<Map<String, dynamic>> _bulkHistory = [
    {
      'bulk_payment_ref': 'BULK-REF-99',
      'payment_date': '2026-12-06',
      'payment_mode': 'Cash',
      'payment_account': 'Main Cash',
      'total_payment_amount': 700.0,
      'total_discount_amount': 100.0,
      'entries': [
        {
          'invoice_number': 'PINV-101',
          'invoice_date': '01/12/2026',
          'original_invoice_amount': 1000.0,
          'previous_payment': 0.0,
          'current_payment_deducted': 700.0,
          'discount_applied': 100.0,
          'remaining_balance': 200.0,
          'invoice_remark': 'Urgent delivery\nCheck weight',
        },
      ],
    },
  ];

  @override
  Future<List<dynamic>> getVendors({String? status}) async => _vendors;

  @override
  Future<List<Map<String, dynamic>>> getAppConfigurations({
    String? category,
    String? status,
  }) async {
    if (category == 'Payment Account') {
      return [
        {
          'id': 1,
          'name': 'Main Cash',
          'category': 'Payment Account',
          'status': 'Active',
          'active': 1,
          'extra_data': jsonEncode({'account_type': 'Cash', 'is_default': true}),
        },
      ];
    }
    if (category == 'Payment Mode') {
      return [
        {'id': 2, 'name': 'Cash', 'category': 'Payment Mode', 'status': 'Active', 'active': 1},
      ];
    }
    return [];
  }

  @override
  Future<Map<String, dynamic>> getVendorEligiblePurchaseInvoices(int vendorId) async {
    return {
      'party_name': 'Test Vendor',
      'party': _vendors.first,
      'invoices': _eligibleInvoices,
    };
  }

  @override
  Future<List<Map<String, dynamic>>> getPurchaseBulkPayments({int? vendorId}) async {
    return _bulkHistory;
  }

  @override
  Future<Map<String, dynamic>> bulkPayPurchaseInvoices(
    Map<String, dynamic> payload, {
    String? idempotencyKey,
  }) async {
    capturedBulkPayload = payload;
    capturedIsPurchase = true;
    return {
      'bulk_payment_ref': 'BULK-TEST-1',
      'party_name': 'Test Vendor',
      'payment_date': payload['payment_date'],
      'payment_account': payload['payment_account'],
      'payment_mode': payload['payment_mode'],
      'total_paid': payload['total_payment_amount'],
      'total_discount': payload['total_discount'],
      'payments': [],
    };
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Module 8 & 9 - RemarkDisplayWidget & ReadOnlyFieldDisplay', () {
    test('splitRemarks and appendRemarkText preserve multiple remarks without duplicates', () {
      expect(splitRemarks(null), isEmpty);
      expect(splitRemarks('• Line 1\n- Line 2\nLine 1'), ['Line 1', 'Line 2']);
      final combined = appendRemarkText('First line', 'Second line\nfirst line\nThird');
      expect(combined, 'First line\nSecond line\nThird');
    });

    testWidgets('RemarkDisplayWidget renders multi-line remarks point-wise', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: RemarkDisplayWidget(
              remarks: 'Previous payment adjusted\nTransport charges confirmed',
            ),
          ),
        ),
      );
      expect(find.text('Remarks:'), findsOneWidget);
      expect(find.text('Previous payment adjusted'), findsOneWidget);
      expect(find.text('Transport charges confirmed'), findsOneWidget);
      expect(find.text('• '), findsNWidgets(2));
    });

    testWidgets('ReadOnlyFieldDisplay renders label and value without editable TextField', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: ReadOnlyFieldDisplay(
              label: 'Sales Order Date',
              value: '01/12/2026',
            ),
          ),
        ),
      );
      expect(find.text('Sales Order Date'), findsOneWidget);
      expect(find.text('01/12/2026'), findsOneWidget);
      expect(find.byType(TextFormField), findsNothing);
      expect(find.byType(TextField), findsNothing);
    });
  });

  group('Module 1 & 3 - Opposite Freight & Payment/Discount Separation', () {
    test('Purchase vs Sales opposite Freight Paid By calculations', () {
      // Purchase: Buyer adds charges, Seller deducts charges, None ignores
      final purBuyer = CalculationService.calculateInvoiceFreightSummary(
        subtotal: 1000,
        isSales: false,
        freightPaidBy: 'Buyer',
        loadingCharges: 50,
        freightCharges: 150,
      );
      final purSeller = CalculationService.calculateInvoiceFreightSummary(
        subtotal: 1000,
        isSales: false,
        freightPaidBy: 'Seller',
        loadingCharges: 50,
        freightCharges: 150,
      );
      final purNone = CalculationService.calculateInvoiceFreightSummary(
        subtotal: 1000,
        isSales: false,
        freightPaidBy: 'None',
        loadingCharges: 50,
        freightCharges: 150,
      );
      expect(purBuyer['grand_total'], 1200.0);
      expect(purSeller['grand_total'], 800.0);
      expect(purNone['grand_total'], 1000.0);

      // Sales: Seller adds charges, Buyer deducts charges
      final salBuyer = CalculationService.calculateInvoiceFreightSummary(
        subtotal: 1000,
        isSales: true,
        freightPaidBy: 'Buyer',
        loadingCharges: 50,
        freightCharges: 150,
      );
      final salSeller = CalculationService.calculateInvoiceFreightSummary(
        subtotal: 1000,
        isSales: true,
        freightPaidBy: 'Seller',
        loadingCharges: 50,
        freightCharges: 150,
      );
      expect(salBuyer['grand_total'], 800.0);
      expect(salSeller['grand_total'], 1200.0);
    });
  });

  group('Module 4 - Bulk Payment Selection, Exclusion & 8-Column History', () {
    testWidgets('Deselecting an invoice excludes it from allocation and History renders remarks', (tester) async {
      tester.view.physicalSize = const Size(1280, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final api = _EnhancementFakeApi();
      final companyProvider = CompanyProvider()..isGlobalAdmin = true;

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api),
            ChangeNotifierProvider<CompanyProvider>.value(value: companyProvider),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: BulkPaymentDialog(key: Key('bulk_pay_dialog'), isPurchase: true),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Select Vendor
      await tester.tap(find.byKey(const Key('bulk_party_dropdown')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Test Vendor').last);
      await tester.pumpAndSettle();

      // Initially both checkboxes selected (Select All active) -> Grand total ₹1500
      expect(find.byKey(const Key('bulk_inv_0_checkbox')), findsOneWidget);
      expect(find.byKey(const Key('bulk_inv_1_checkbox')), findsOneWidget);

      // Uncheck first invoice (PINV-101 ₹1000) so ONLY PINV-102 (₹500) remains selected
      await tester.ensureVisible(find.byKey(const Key('bulk_inv_0_checkbox')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('bulk_inv_0_checkbox')));
      await tester.pumpAndSettle();

      // Enter overall payment ₹500 -> should go 100% to PINV-102, 0 to PINV-101
      await tester.ensureVisible(find.byKey(const Key('bulk_total_payment_field')));
      await tester.enterText(find.byKey(const Key('bulk_total_payment_field')), '500');
      await tester.pumpAndSettle();

      // Submit
      await tester.ensureVisible(find.byKey(const Key('bulk_submit_btn')));
      await tester.tap(find.byKey(const Key('bulk_submit_btn')));
      await tester.pumpAndSettle();

      expect(api.capturedBulkPayload, isNotNull);
      final allocations = List<Map<String, dynamic>>.from(
        api.capturedBulkPayload!['allocations'] as List,
      );
      expect(allocations.length, 1);
      expect(allocations.first['invoice_id'], 102);
      expect(allocations.first['amount'], 500.0);

      // Verify History tab renders batch entry & point-wise invoice remarks
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api),
            ChangeNotifierProvider<CompanyProvider>.value(value: companyProvider),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: BulkPaymentDialog(key: Key('bulk_history_dialog'), isPurchase: true),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('History'));
      await tester.pumpAndSettle();
      expect(find.text('Urgent delivery'), findsWidgets);
      expect(find.text('Check weight'), findsWidgets);
    });
  });
}
