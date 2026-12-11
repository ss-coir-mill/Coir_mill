import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/screens/gst_invoice_screen.dart';
import 'package:frontend/screens/purchase_invoice_screen.dart';
import 'package:frontend/screens/purchase_screen.dart';
import 'package:frontend/services/api_service.dart';
import 'package:frontend/services/calculation_service.dart';
import 'package:frontend/services/pdf_invoice_service.dart';
import 'package:frontend/templates/gst_invoice_template.dart';
import 'package:frontend/widgets/bulk_payment_dialog.dart';
import 'package:frontend/widgets/invoice_payment_dialog.dart';

class _PaymentWorkflowFakeApi extends ApiService {
  List<Map<String, dynamic>> storedPurchaseInvoices = [];
  Map<String, dynamic>? lastIndividualPaymentPayload;
  Map<String, dynamic>? lastBulkPaymentPayload;
  bool? lastBulkWasPurchase;

  final List<Map<String, dynamic>> mockVendors = [
    {
      'id': 11,
      'name': 'Sri Murugan Husk Traders',
      'gstin': '33MURUG1234A1Z5',
      'state': 'Tamil Nadu',
      'address': 'Pollachi Rd',
      'contact_person': 'Senthil',
      'phone': '9876500001',
      'bank_accounts': jsonEncode([
        {'bank_name': 'SBI Pollachi', 'ac_no': '100200300', 'ifsc': 'SBIN0001001', 'ac_type': 'Current', 'bank_address': 'Pollachi'}
      ]),
      'upi_ids': jsonEncode([
        {'label': 'Primary', 'upi_id': 'murugan@sbi'}
      ]),
    },
    {
      'id': 12,
      'name': 'Kongu Fibre Supply',
      'gstin': '33KONGU5678B1Z9',
      'state': 'Tamil Nadu',
      'address': 'Kangeyam Rd',
      'bank_accounts': jsonEncode([]),
      'upi_ids': jsonEncode([]),
    },
  ];

  final List<Map<String, dynamic>> mockClients = [
    {
      'id': 21,
      'company_name': 'Lakshmi Coir Exports',
      'gstin': '33LAKSH1234F1Z2',
      'state': 'Tamil Nadu',
      'address': 'Coimbatore',
      'phone': '9000011111',
      'contact_person': 'Karthik',
    }
  ];

  final List<Map<String, dynamic>> mockProducts = [
    {
      'id': 101,
      'name': 'Raw Coconut Husk',
      'hsn_code': '5305',
      'primary_unit': 'KG',
      'secondary_unit': 'Load',
      'conversion_factor': 1000.0,
      'default_purchase_price': 6.0,
      'gst_rate': 5.0,
    }
  ];

  final List<Map<String, dynamic>> mockPurchases = [
    {
      'id': 501,
      'date': '2026-12-01T10:00:00Z',
      'product_id': 101,
      'vendor_id': 11,
      'quantity_primary': 2000.0,
      'quantity_secondary': 2.0,
      'unit_type': 'Load',
      'price_per_unit': 6000.0,
      'cost': 12000.0,
      'paid_amount': 0.0,
      'discount': 0.0,
      'payment_status': 'Unpaid',
      'product': {'id': 101, 'name': 'Raw Coconut Husk', 'primary_unit': 'KG', 'secondary_unit': 'Load', 'conversion_factor': 1000.0, 'gst_rate': 5.0},
      'vendor': {'id': 11, 'name': 'Sri Murugan Husk Traders'},
    },
    {
      'id': 502,
      'date': '2026-12-02T10:00:00Z',
      'product_id': 101,
      'vendor_id': 11,
      'quantity_primary': 1000.0,
      'unit_type': 'KG',
      'price_per_unit': 5.0,
      'cost': 5000.0,
      'paid_amount': 0.0,
      'discount': 0.0,
      'payment_status': 'Unpaid',
      'product': {'id': 101, 'name': 'Raw Coconut Husk', 'primary_unit': 'KG', 'gst_rate': 0.0},
      'vendor': {'id': 11, 'name': 'Sri Murugan Husk Traders'},
    },
    {
      'id': 503,
      'date': '2026-12-03T10:00:00Z',
      'product_id': 101,
      'vendor_id': 12,
      'quantity_primary': 1000.0,
      'unit_type': 'KG',
      'price_per_unit': 5.0,
      'cost': 5000.0,
      'paid_amount': 5000.0,
      'discount': 0.0,
      'payment_status': 'Paid',
      'product': {'id': 101, 'name': 'Raw Coconut Husk', 'primary_unit': 'KG', 'gst_rate': 0.0},
      'vendor': {'id': 12, 'name': 'Kongu Fibre Supply'},
    },
  ];

  @override
  Future<Map<String, dynamic>?> getCompanyProfile() async => {
        'id': 1,
        'company_name': 'SS Coir Mill Pvt Ltd',
        'address': '88 Udumalai Rd',
        'state': 'Tamil Nadu',
        'gstin': '33SSCMM1234Z1Z5',
        'phone': '9443322110',
        'bank_details': 'ICICI Bank\nA/C: 6001002003\nIFSC: ICIC0000100',
      };

  @override
  Future<List<Map<String, dynamic>>> getAppConfigurations({String? category, String? status}) async {
    if (category == 'Payment Account') {
      return [
        {'id': 1, 'name': 'Petty Cash', 'category': 'Payment Account', 'status': 'Active', 'extra_data': jsonEncode({'account_type': 'Cash', 'is_default': true})},
        {'id': 2, 'name': 'ICICI Current', 'category': 'Payment Account', 'status': 'Active', 'extra_data': jsonEncode({'account_type': 'Bank Account', 'bank_name': 'ICICI Bank', 'account_number': '6001002003', 'ifsc': 'ICIC0000100', 'upi_id': 'sscoir@icici'})},
      ];
    }
    if (category == 'Payment Mode') {
      return [
        {'id': 10, 'name': 'Cash', 'category': 'Payment Mode', 'status': 'Active'},
        {'id': 11, 'name': 'UPI', 'category': 'Payment Mode', 'status': 'Active'},
        {'id': 12, 'name': 'Bank Transfer', 'category': 'Payment Mode', 'status': 'Active'},
        {'id': 13, 'name': 'Cheque', 'category': 'Payment Mode', 'status': 'Active'},
      ];
    }
    return [];
  }

  @override
  Future<List<dynamic>> getVendors() async => mockVendors;

  @override
  Future<List<dynamic>> getClients() async => mockClients;

  @override
  Future<List<dynamic>> getProducts() async => mockProducts;

  @override
  Future<List<dynamic>> getEmployees() async => [];

  @override
  Future<List<dynamic>> getRawMaterials() async => mockPurchases;

  @override
  Future<List<Map<String, dynamic>>> getPurchaseInvoices() async {
    return [
      // Purchase 502 has an Unpaid invoice; Purchase 503 has a Paid invoice; Purchase 501 has NO invoice yet
      {
        'id': 701,
        'purchase_id': 502,
        'invoice_no': 'PINV-701',
        'invoice_date': '02/12/2026',
        'vendor_id': 11,
        'vendor_name': 'Sri Murugan Husk Traders',
        'grand_total': 5000.0,
        'paid_amount': 0.0,
        'discount': 0.0,
        'balance_amount': 5000.0,
        'status': 'Unpaid',
        'items': [{'description': 'Raw Coconut Husk', 'amount': 5000.0}],
      },
      {
        'id': 702,
        'purchase_id': 503,
        'invoice_no': 'PINV-702',
        'invoice_date': '03/12/2026',
        'vendor_id': 12,
        'vendor_name': 'Kongu Fibre Supply',
        'grand_total': 5000.0,
        'paid_amount': 5000.0,
        'discount': 0.0,
        'balance_amount': 0.0,
        'status': 'Paid',
        'items': [{'description': 'Raw Coconut Husk', 'amount': 5000.0}],
      },
      ...storedPurchaseInvoices,
    ];
  }

  @override
  Future<Map<String, dynamic>?> getPurchaseInvoiceById(int id) async {
    final all = await getPurchaseInvoices();
    for (final i in all) {
      if (i['id'] == id) return Map<String, dynamic>.from(i as Map);
    }
    if (id == 901) {
      return {
        'id': 901,
        'invoice_no': 'PINV-OLD-01',
        'invoice_date': '01/11/2026',
        'vendor_id': 11,
        'vendor_name': 'Sri Murugan Husk Traders',
        'vendor': mockVendors.first,
        'grand_total': 10000.0,
        'paid_amount': 0.0,
        'discount': 0.0,
        'balance_amount': 10000.0,
        'status': 'Unpaid',
        'items': [{'description': 'Husk Lot A', 'primary_qty': 1000, 'primary_unit': 'KG', 'price_per_primary': 10, 'amount': 10000.0}],
      };
    }
    return null;
  }

  @override
  Future<Map<String, dynamic>> createPurchaseInvoice(Map<String, dynamic> payload, {String? idempotencyKey}) async {
    final nextId = 800 + storedPurchaseInvoices.length;
    final created = {...payload, 'id': nextId};
    storedPurchaseInvoices.add(created);
    return created;
  }

  @override
  Future<List<Map<String, dynamic>>> getPurchaseInvoicePayments(int invoiceId) async => [];

  @override
  Future<List<Map<String, dynamic>>> getGstInvoicePayments(int invoiceId) async => [];

  @override
  Future<Map<String, dynamic>> recordPurchaseInvoicePayment(int invoiceId, Map<String, dynamic> payload, {String? idempotencyKey}) async {
    lastIndividualPaymentPayload = payload;
    return {'status': 'success', 'payment': {'id': 1, ...payload}, 'invoice': {'id': invoiceId, 'status': 'Partial'}};
  }

  @override
  Future<Map<String, dynamic>> getVendorEligiblePurchaseInvoices(int vendorId) async {
    return {
      'party_type': 'vendor',
      'party_id': vendorId,
      'party_name': 'Sri Murugan Husk Traders',
      'vendor': mockVendors.first,
      'invoices': [
        {
          'id': 901,
          'invoice_no': 'PINV-OLD-01',
          'invoice_date': '01/11/2026',
          'grand_total': 10000.0,
          'previous_paid': 0.0,
          'discount': 0.0,
          'outstanding_balance': 10000.0,
          'status': 'Unpaid',
          'items': [{'description': 'Husk Lot A', 'amount': 10000.0}],
        },
        {
          'id': 902,
          'invoice_no': 'PINV-MID-02',
          'invoice_date': '10/11/2026',
          'grand_total': 15000.0,
          'previous_paid': 0.0,
          'discount': 0.0,
          'outstanding_balance': 15000.0,
          'status': 'Unpaid',
          'items': [{'description': 'Husk Lot B', 'amount': 15000.0}],
        },
        {
          'id': 903,
          'invoice_no': 'PINV-NEW-03',
          'invoice_date': '20/11/2026',
          'grand_total': 8000.0,
          'previous_paid': 0.0,
          'discount': 0.0,
          'outstanding_balance': 8000.0,
          'status': 'Unpaid',
          'items': [{'description': 'Husk Lot C', 'amount': 8000.0}],
        },
      ],
    };
  }

  @override
  Future<Map<String, dynamic>> bulkPayPurchaseInvoices(Map<String, dynamic> payload, {String? idempotencyKey}) async {
    lastBulkWasPurchase = true;
    lastBulkPaymentPayload = payload;
    return {
      'status': 'success',
      'bulk_payment_ref': 'BLK-261211-ABC123',
      'party_name': 'Sri Murugan Husk Traders',
      'total_allocated_payment': payload['total_payment_amount'],
      'total_allocated_discount': payload['total_discount'],
      'payment_account': payload['payment_account'],
      'payment_mode': payload['payment_mode'],
      'payment_date': payload['payment_date'],
      'payments': (payload['allocations'] as List).map((a) => {
            'invoice_id': a['invoice_id'],
            'invoice_no': 'PINV-${a['invoice_id']}',
            'amount': a['amount'],
            'discount_amount': a['discount_amount'],
          }).toList(),
      'invoices': (payload['allocations'] as List).map((a) => {
            'id': a['invoice_id'],
            'status': 'Partial',
            'balance_amount': 0.0,
          }).toList(),
    };
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});

  group('Oldest-First Allocation & Payment Mode Classification Unit Tests', () {
    test('Scenario A, B & C decimal/paise oldest-first allocations', () {
      // Scenario A: Full balance Rs.33,000 across [10000, 15000, 8000]
      final scA = CalculationService.allocateOldestFirst(
        outstandingBalances: [10000, 15000, 8000],
        totalPayment: 33000,
      );
      expect(scA.map((e) => e['payment']).toList(), [10000.0, 15000.0, 8000.0]);
      expect(scA.map((e) => e['remaining_after']).toList(), [0.0, 0.0, 0.0]);

      // Scenario B: Partial Rs.20,000 across [10000, 15000, 8000] -> [10000, 10000, 0]
      final scB = CalculationService.allocateOldestFirst(
        outstandingBalances: [10000, 15000, 8000],
        totalPayment: 20000,
      );
      expect(scB.map((e) => e['payment']).toList(), [10000.0, 10000.0, 0.0]);
      expect(scB.map((e) => e['remaining_after']).toList(), [0.0, 5000.0, 8000.0]);

      // Scenario C: Discount Rs.12,000 + Cash Rs.5,000 -> oldest gets 10k disc + 0 cash, mid gets 2k disc + 5k cash!
      final scC = CalculationService.allocateOldestFirst(
        outstandingBalances: [10000, 15000, 8000],
        totalPayment: 5000,
        totalDiscount: 12000,
      );
      expect(scC[0]['discount'], 10000.0);
      expect(scC[0]['payment'], 0.0);
      expect(scC[0]['remaining_after'], 0.0);
      expect(scC[1]['discount'], 2000.0);
      expect(scC[1]['payment'], 5000.0);
      expect(scC[1]['remaining_after'], 8000.0);
      expect(scC[2]['discount'], 0.0);
      expect(scC[2]['payment'], 0.0);
    });

    test('Payment Mode classifier maps Cash, UPI, Bank Transfer, Cheque cleanly', () {
      expect(CalculationService.classifyPaymentMode('Cash'), 'cash');
      expect(CalculationService.classifyPaymentMode('UPI'), 'upi');
      expect(CalculationService.classifyPaymentMode('Bank Transfer'), 'bank_transfer');
      expect(CalculationService.classifyPaymentMode('NEFT'), 'bank_transfer');
      expect(CalculationService.classifyPaymentMode('Cheque'), 'cheque');
      expect(CalculationService.classifyPaymentMode('Wallet'), 'other');
    });
  });

  group('Purchase Invoice Standalone Form & Payment Mode Bank Fields', () {
    testWidgets('Removes Linked Purchase Entry, enables Vendor & Items, switches Payment Mode bank fields', (tester) async {
      final api = _PaymentWorkflowFakeApi();
      final cp = CompanyProvider()..isGlobalAdmin = true;

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api),
            ChangeNotifierProvider<CompanyProvider>.value(value: cp),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 900,
                height: 750,
                child: PurchaseInvoiceFormDialog(
                  purchases: api.mockPurchases,
                  products: api.mockProducts,
                  vendors: api.mockVendors,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Linked Purchase dropdown is completely removed
      expect(find.byKey(const Key('pinv_linked_purchase_dropdown')), findsNothing);
      expect(find.text('Linked Purchase Entry *'), findsNothing);

      // 2. Vendor dropdown & Add Item button are enabled for standalone Purchase Invoice
      final vendorDd = tester.widget<DropdownButtonFormField<int?>>(find.byKey(const Key('pinv_vendor_dropdown')));
      expect(vendorDd.onChanged, isNotNull);
      expect(find.byKey(const Key('pinv_add_item_btn')), findsOneWidget);

      // Select Vendor #11 -> populates Vendor Name & saved UPI/Bank defaults
      await tester.tap(find.byKey(const Key('pinv_vendor_dropdown')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sri Murugan Husk Traders').last);
      await tester.pumpAndSettle();
      expect(tester.widget<TextFormField>(find.byKey(const Key('pinv_vendor_name_field'))).controller!.text, 'Sri Murugan Husk Traders');

      // 3. Default Mode is 'Cash' -> Bank/UPI/Cheque fields hidden!
      await tester.ensureVisible(find.byKey(const Key('pinv_cash_bank_hidden_note')));
      expect(find.byKey(const Key('pinv_cash_bank_hidden_note')), findsOneWidget);
      expect(find.byKey(const Key('pinv_bank_name_field')), findsNothing);
      expect(find.byKey(const Key('pinv_upi_id_field')), findsNothing);

      // Switch Payment Mode to 'UPI' -> Vendor UPI ID shown with murugan@sbi
      final cashModeDd = find.widgetWithText(DropdownButtonFormField<String>, 'Cash').last;
      await tester.ensureVisible(cashModeDd);
      await tester.tap(cashModeDd);
      await tester.pumpAndSettle();
      await tester.tap(find.text('UPI').last);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('pinv_upi_id_field')));
      expect(find.byKey(const Key('pinv_upi_id_field')), findsOneWidget);
      expect(tester.widget<TextFormField>(find.byKey(const Key('pinv_upi_id_field'))).controller!.text, 'murugan@sbi');
      expect(find.byKey(const Key('pinv_bank_name_field')), findsNothing);

      // Switch Payment Mode to 'Cheque' -> Cheque Number + Bank fields shown, UPI hidden
      final upiModeDd = find.widgetWithText(DropdownButtonFormField<String>, 'UPI').last;
      await tester.ensureVisible(upiModeDd);
      await tester.tap(upiModeDd);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cheque').last);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('pinv_cheque_no_field')));
      expect(find.byKey(const Key('pinv_cheque_no_field')), findsOneWidget);
      expect(find.byKey(const Key('pinv_bank_name_field')), findsOneWidget);
      expect(find.byKey(const Key('pinv_upi_id_field')), findsNothing);
      // Remarks stays always visible!
      expect(find.byKey(const Key('pinv_remarks_field')), findsOneWidget);
    });
  });

  group('GST / Sales Invoice Sales Order Date & Mode Bank Details', () {
    testWidgets('Shows read-only Sales Order Date and switches Seller bank fields by Payment Mode', (tester) async {
      final api = _PaymentWorkflowFakeApi();
      final cp = CompanyProvider()..isGlobalAdmin = true;

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api),
            ChangeNotifierProvider<CompanyProvider>.value(value: cp),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: GstInvoiceFormTab(
                initialSaleData: {
                  'saleId': 301,
                  'sale_order_date': '2026-11-28T09:30:00',
                  'clientId': 21,
                  'clientName': 'Lakshmi Coir Exports',
                  'clientGstin': '33LAKSH1234F1Z2',
                  'clientState': 'Tamil Nadu',
                  'clientAddress': 'Coimbatore',
                  'items': [
                    {'name': 'Coir Pith 5KG', 'hsn': '5305', 'quantity': 10, 'price_per_unit': 500, 'gst_rate': 5, 'unit': 'Blocks'},
                  ],
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Sales Order Date is displayed separately & read-only
      final soDateFinder = find.byKey(const Key('gst_sale_order_date_field'));
      expect(soDateFinder, findsOneWidget);
      final soDateField = tester.widget<TextFormField>(soDateFinder);
      expect(soDateField.controller!.text, '28/11/2026');
      expect(soDateField.enabled, isFalse);

      // Select Payment Mode -> Cash hides Bank details
      final modeDropdown = find.byKey(const Key('gst_payment_mode_dropdown'));
      await tester.ensureVisible(modeDropdown);
      await tester.tap(find.descendant(of: modeDropdown, matching: find.byType(DropdownButtonFormField<String>)));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cash').last);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('gst_cash_bank_hidden_note')), findsOneWidget);
      expect(find.byKey(const Key('gst_bank_name_field')), findsNothing);

      // Switch to UPI -> UPI ID field shown
      await tester.tap(find.descendant(of: modeDropdown, matching: find.byType(DropdownButtonFormField<String>)));
      await tester.pumpAndSettle();
      await tester.tap(find.text('UPI').last);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('gst_upi_id_field')), findsOneWidget);
    });
  });

  group('Purchase Action Transitions & Purchase Bulk Payment Dialog', () {
    testWidgets('PurchaseListTab shows Create Purchase Invoice (no inv), Add Payment (partial/unpaid), and hides both when Paid', (tester) async {
      final api = _PaymentWorkflowFakeApi();
      final cp = CompanyProvider()..isGlobalAdmin = true;

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api),
            ChangeNotifierProvider<CompanyProvider>.value(value: cp),
          ],
          child: const MaterialApp(home: Scaffold(body: PurchaseListTab())),
        ),
      );
      await tester.pumpAndSettle();

      final menuButtons = find.byIcon(Icons.more_vert);
      expect(menuButtons, findsNWidgets(3));

      // Row 0 (PUR-501: no invoice yet) -> Create Purchase Invoice
      await tester.tap(menuButtons.at(0));
      await tester.pumpAndSettle();
      expect(find.text('Create Purchase Invoice'), findsOneWidget);
      expect(find.text('Add Payment'), findsNothing);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      // Row 1 (PUR-502: Unpaid invoice PINV-701) -> Add Payment (no duplicate Create Purchase Invoice!)
      await tester.tap(menuButtons.at(1));
      await tester.pumpAndSettle();
      expect(find.text('Add Payment'), findsOneWidget);
      expect(find.text('Create Purchase Invoice'), findsNothing);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      // Row 2 (PUR-503: Paid invoice PINV-702) -> Both hidden!
      await tester.tap(menuButtons.at(2));
      await tester.pumpAndSettle();
      expect(find.text('Add Payment'), findsNothing);
      expect(find.text('Create Purchase Invoice'), findsNothing);
    });

    testWidgets('PurchaseInvoicesTab hides Create Purchase Invoice button and shows Bulk Payment', (tester) async {
      final api = _PaymentWorkflowFakeApi();
      final cp = CompanyProvider()..isGlobalAdmin = true;

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api),
            ChangeNotifierProvider<CompanyProvider>.value(value: cp),
          ],
          child: const MaterialApp(home: Scaffold(body: PurchaseInvoicesTab())),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('purchase_bulk_payment_top_btn')), findsOneWidget);
      expect(find.byKey(const Key('create_purchase_invoice_top_btn')), findsNothing);
      expect(find.text('Create Purchase Invoice'), findsNothing);
    });

    testWidgets('BulkPaymentDialog loads oldest-first vendor invoices, auto-allocates, allows manual override & submits', (tester) async {
      final api = _PaymentWorkflowFakeApi();
      final cp = CompanyProvider()..isGlobalAdmin = true;

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api),
            ChangeNotifierProvider<CompanyProvider>.value(value: cp),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: BulkPaymentDialog(isPurchase: true),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Select Vendor 11
      await tester.tap(find.byKey(const Key('bulk_party_dropdown')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sri Murugan Husk Traders').last);
      await tester.pumpAndSettle();

      // 3 eligible invoices displayed oldest-first
      expect(find.textContaining('PINV-OLD-01'), findsOneWidget);
      expect(find.textContaining('PINV-MID-02'), findsOneWidget);
      expect(find.textContaining('PINV-NEW-03'), findsOneWidget);
      expect(find.byKey(const Key('bulk_inv_0_edit_btn')), findsOneWidget);
      expect(find.byKey(const Key('bulk_inv_1_edit_btn')), findsOneWidget);
      expect(find.byKey(const Key('bulk_inv_2_edit_btn')), findsOneWidget);

      // Tapping Edit on an invoice in BulkPaymentDialog opens PurchaseInvoiceFormDialog for that invoice
      await tester.tap(find.byKey(const Key('bulk_inv_0_edit_btn')));
      await tester.pumpAndSettle();
      expect(find.text('Edit Purchase Invoice'), findsOneWidget);
      await tester.tap(find.text('Cancel').last);
      await tester.pumpAndSettle();
      expect(find.text('Purchase Bulk Payment (Vendor)'), findsOneWidget);

      // Enter overall Rs.20,000 -> auto-allocates [10000.00, 10000.00, 0.00]
      final totalPayField = find.byKey(const Key('bulk_total_payment_field'));
      await tester.ensureVisible(totalPayField);
      await tester.enterText(totalPayField, '20000');
      await tester.pumpAndSettle();

      expect(tester.widget<TextFormField>(find.byKey(const Key('bulk_inv_0_pay_field'))).controller!.text, '10000.00');
      expect(tester.widget<TextFormField>(find.byKey(const Key('bulk_inv_1_pay_field'))).controller!.text, '10000.00');
      expect(tester.widget<TextFormField>(find.byKey(const Key('bulk_inv_2_pay_field'))).controller!.text, '0.00');

      // Scenario D: Manual override on invoice 2 (newest) -> Rs.3000 -> Total Payment updates to 23000.00
      final inv2Field = find.byKey(const Key('bulk_inv_2_pay_field'));
      await tester.ensureVisible(inv2Field);
      await tester.enterText(inv2Field, '3000');
      await tester.pumpAndSettle();
      expect(tester.widget<TextFormField>(totalPayField).controller!.text, '23000.00');

      // Submit Bulk Payment
      final submitBtn = find.byKey(const Key('bulk_submit_btn'));
      await tester.ensureVisible(submitBtn);
      await tester.tap(submitBtn);
      await tester.pumpAndSettle();

      expect(api.lastBulkWasPurchase, isTrue);
      expect(api.lastBulkPaymentPayload!['total_payment_amount'], 23000.0);
      expect((api.lastBulkPaymentPayload!['allocations'] as List).length, 3);
      expect(find.text('Bulk Payment Recorded'), findsOneWidget);
      expect(find.textContaining('BLK-261211-ABC123'), findsOneWidget);
    });

    testWidgets('InvoicePaymentDialog validates amount, switches Cash/UPI/Cheque fields, and submits individual payment', (tester) async {
      final api = _PaymentWorkflowFakeApi();
      final cp = CompanyProvider()..isGlobalAdmin = true;

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api),
            ChangeNotifierProvider<CompanyProvider>.value(value: cp),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: InvoicePaymentDialog(
                isPurchase: true,
                invoice: {
                  'id': 701,
                  'invoice_no': 'PINV-701',
                  'vendor_name': 'Sri Murugan Husk Traders',
                  'vendor': api.mockVendors.first,
                  'grand_total': 5000.0,
                  'paid_amount': 0.0,
                  'discount': 0.0,
                  'balance_amount': 5000.0,
                  'status': 'Unpaid',
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Cash mode hides bank/UPI/cheque fields
      expect(find.byKey(const Key('inv_pay_cash_note')), findsOneWidget);
      expect(find.byKey(const Key('inv_pay_upi_field')), findsNothing);

      // Entering amount beyond Rs.5000 shows validation error & blocks submit
      await tester.enterText(find.byKey(const Key('inv_pay_amount_field')), '6000');
      await tester.tap(find.byKey(const Key('inv_pay_submit_btn')));
      await tester.pumpAndSettle();
      expect(find.textContaining('cannot exceed Outstanding Balance'), findsOneWidget);
      expect(api.lastIndividualPaymentPayload, isNull);

      // Valid partial payment Rs.2500 + Cheque mode requires Cheque Number
      await tester.enterText(find.byKey(const Key('inv_pay_amount_field')), '2500');
      final modeDd = find.byKey(const Key('inv_pay_mode_dropdown'));
      await tester.tap(find.descendant(of: modeDd, matching: find.byType(DropdownButtonFormField<String>)));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cheque').last);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('inv_pay_cheque_no_field')), findsOneWidget);
      await tester.enterText(find.byKey(const Key('inv_pay_cheque_no_field')), 'CHQ-777');
      await tester.enterText(find.byKey(const Key('inv_pay_remarks_field')), 'Partial cheque settlement');

      await tester.tap(find.byKey(const Key('inv_pay_submit_btn')));
      await tester.pumpAndSettle();

      expect(api.lastIndividualPaymentPayload, isNotNull);
      expect(api.lastIndividualPaymentPayload!['amount'], 2500.0);
      expect(api.lastIndividualPaymentPayload!['cheque_no'], 'CHQ-777');
      expect(api.lastIndividualPaymentPayload!['remarks'], 'Partial cheque settlement');
    });
  });

  group('Print HTML & PDF Consistency for Sales Order Date & Payment Modes', () {
    test('HTML template & PDF bytes render Sales Order Date and mode-specific bank details', () async {
      final gstInv = {
        'invoice_no': 'INV/2612/001',
        'date': '05/12/2026',
        'sale_order_date': '01/12/2026',
        'customer': {'name_board': 'Lakshmi Coir Exports', 'gstin': '33LAKSH1234F1Z2', 'state': 'Tamil Nadu', 'address': 'Coimbatore'},
        'payment_method': 'UPI',
        'payment_account_type': 'UPI',
        'upi_id': 'sscoir@icici',
        'reference_no': 'UTR987654',
        'subtotal': 1000.0,
        'taxable_amount': 1000.0,
        'cgst_amount': 25.0,
        'sgst_amount': 25.0,
        'igst_amount': 0.0,
        'grand_total': 1050.0,
        'freight_paid_by': 'None',
        'items': [
          {'s_no': 1, 'description': 'Coir Yarn', 'hsn': '5305', 'qty': 10, 'unit': 'KG', 'rate': 100, 'discount': 0, 'gst_rate': 5, 'amount': 1000},
        ],
      };
      final company = {'company_name': 'SS Coir Mill', 'address': 'Pollachi', 'state': 'Tamil Nadu', 'gst': '33SSCM1234'};
      final html = generateInvoiceHtml(gstInv, company);
      expect(html, contains('Sales Order Date:'));
      expect(html, contains('01/12/2026'));
      expect(html, contains('UPI ID: sscoir@icici'));

      final pdfBytes = await PdfInvoiceService().generateGstInvoicePdf(invoice: gstInv, company: company);
      expect(pdfBytes.isNotEmpty, isTrue);

      final purInv = {
        'invoice_no': 'PINV/2612/001',
        'invoice_date': '05/12/2026',
        'vendor': {'name': 'Murugan Husk', 'state': 'Tamil Nadu'},
        'payment_account': 'ICICI Current',
        'payment_method': 'Cheque',
        'vendor_bank_name': 'SBI Pollachi',
        'vendor_account_no': '100200',
        'vendor_ifsc': 'SBIN0001',
        'cheque_no': 'CHQ-5544',
        'cheque_date': '05/12/2026',
        'subtotal': 1000.0,
        'taxable_amount': 1000.0,
        'grand_total': 1000.0,
        'freight_paid_by': 'None',
        'items': [
          {'description': 'Husk', 'primary_qty': 100, 'primary_unit': 'KG', 'price_per_primary': 10, 'gst_rate': 0, 'amount': 1000},
        ],
      };
      final purPdf = await PdfInvoiceService().generatePurchaseInvoicePdf(invoice: purInv, company: company);
      expect(purPdf.isNotEmpty, isTrue);
    });
  });
}
