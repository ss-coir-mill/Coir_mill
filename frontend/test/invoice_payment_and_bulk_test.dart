import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/screens/gst_invoice_screen.dart';
import 'package:frontend/screens/purchase_invoice_screen.dart';
import 'package:frontend/screens/purchase_screen.dart';
import 'package:frontend/screens/sales_screen.dart';
import 'package:frontend/services/api_service.dart';
import 'package:frontend/services/calculation_service.dart';
import 'package:frontend/services/pdf_invoice_service.dart';
import 'package:frontend/templates/gst_invoice_template.dart';
import 'package:frontend/widgets/bulk_payment_dialog.dart';
import 'package:frontend/widgets/invoice_payment_dialog.dart';
import 'package:frontend/widgets/read_only_field_display.dart';

class _PaymentWorkflowFakeApi extends ApiService {
  List<Map<String, dynamic>> storedPurchaseInvoices = [];
  Map<String, dynamic>? lastIndividualPaymentPayload;
  Map<String, dynamic>? lastBulkPaymentPayload;
  bool? lastBulkWasPurchase;
  Map<String, dynamic>? lastUpdatedPurchasePayload;
  int? lastUpdatedPurchaseId;
  Map<String, dynamic>? lastUpdatedGstPayload;
  int? lastUpdatedGstId;
  bool returnNullForGstById = false;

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
        'purchase_id': 502,
        'invoice_no': 'PINV-OLD-01',
        'invoice_date': '01/11/2026',
        'purchase_date': '01/11/2026',
        'vendor_id': 11,
        'vendor_name': 'Sri Murugan Husk Traders',
        'vendor': mockVendors.first,
        'freight_paid_by': 'Buyer',
        'loading_charges': 250.0,
        'freight_charges': 500.0,
        'grand_total': 10750.0,
        'previous_paid': 1000.0,
        'paid_amount': 2000.0,
        'discount': 500.0,
        'balance_amount': 7250.0,
        'status': 'Partial',
        'payment_account': 'ICICI Current',
        'payment_method': 'UPI',
        'vendor_upi_id': 'murugan@sbi',
        'remarks': 'Persisted vendor note',
        'recorded_payment_total': 2000.0,
        'recorded_discount_total': 500.0,
        'payment_history_count': 1,
        'items': [
          {
            'product_id': 101,
            'description': 'Custom Edited Husk Lot A',
            'hsn': '5305',
            'primary_qty': 1000,
            'primary_unit': 'KG',
            'price_per_primary': 10,
            'gst_rate': 5,
            'amount': 10000.0
          }
        ],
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
  Future<Map<String, dynamic>> updatePurchaseInvoice(int id, Map<String, dynamic> payload) async {
    lastUpdatedPurchaseId = id;
    lastUpdatedPurchasePayload = Map<String, dynamic>.from(payload);
    return {...payload, 'id': id};
  }

  @override
  Future<Map<String, dynamic>?> getGstInvoiceById(int id) async {
    if (returnNullForGstById) return null;
    if (id == 601) {
      return {
        'id': 601,
        'sale_id': 301,
        'invoice_no': 'INV/2612/0601',
        'date': '2026-12-03',
        'sale_order_date': '2026-11-28',
        'customer_id': 21,
        'customer': {
          'id': 21,
          'name_board': 'Lakshmi Coir Exports',
          'company_name': 'Lakshmi Coir Exports',
          'gstin': '33LAKSH1234F1Z2',
          'state': 'Tamil Nadu',
          'address': 'Coimbatore',
          'contact_person': 'Karthik',
          'phone': '9000011111',
        },
        'freight_paid_by': 'Seller',
        'loading_charges': 100.0,
        'freight_charges': 200.0,
        'gst_rate': 5.0,
        'grand_total': 5565.0,
        'paid_amount': 1000.0,
        'discount': 0.0,
        'balance_amount': 4565.0,
        'status': 'Partial',
        'payment_account': 'ICICI Current',
        'payment_account_type': 'UPI',
        'upi_id': 'sscoir@icici',
        'remarks': 'Saved sales remark',
        'recorded_payment_total': 1000.0,
        'recorded_discount_total': 0.0,
        'payment_history_count': 1,
        'items': [
          {
            'description': 'Coir Pith 5KG',
            'hsn': '5305',
            'qty': 10,
            'rate': 500,
            'cgst_rate': 2.5,
            'sgst_rate': 2.5,
            'igst_rate': 0.0,
            'unit': 'Blocks',
          }
        ],
      };
    }
    return null;
  }

  @override
  Future<Map<String, dynamic>> updateGstInvoice(int id, Map<String, dynamic> payload) async {
    lastUpdatedGstId = id;
    lastUpdatedGstPayload = Map<String, dynamic>.from(payload);
    return {...payload, 'id': id};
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
          'discount': 500.0,
          'existing_discount': 500.0,
          'outstanding_balance': 9500.0,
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

      // Scenario C: Payment Rs.5,000 oldest-first -> inv 0 gets Rs.5,000 cash (5,000 left);
      // Discount Rs.12,000 allocates backwards from last invoice with balance -> inv 2 gets Rs.8,000 disc, inv 1 gets Rs.4,000 disc!
      final scC = CalculationService.allocateOldestFirst(
        outstandingBalances: [10000, 15000, 8000],
        totalPayment: 5000,
        totalDiscount: 12000,
      );
      expect(scC[0]['payment'], 5000.0);
      expect(scC[0]['discount'], 0.0);
      expect(scC[0]['remaining_after'], 5000.0);
      expect(scC[1]['payment'], 0.0);
      expect(scC[1]['discount'], 4000.0);
      expect(scC[1]['remaining_after'], 11000.0);
      expect(scC[2]['payment'], 0.0);
      expect(scC[2]['discount'], 8000.0);
      expect(scC[2]['remaining_after'], 0.0);

      // Discount priority example: [5000, 3000, 2000], Payment 8000, Discount 2000
      // -> Cash covers inv 0 (5k) + inv 1 (3k); Discount goes to last invoice with remaining balance (inv 2: 2k)
      final scExample = CalculationService.allocateOldestFirst(
        outstandingBalances: [5000, 3000, 2000],
        totalPayment: 8000,
        totalDiscount: 2000,
      );
      expect(scExample[0]['payment'], 5000.0);
      expect(scExample[0]['discount'], 0.0);
      expect(scExample[1]['payment'], 3000.0);
      expect(scExample[1]['discount'], 0.0);
      expect(scExample[2]['payment'], 0.0);
      expect(scExample[2]['discount'], 2000.0);
      expect(scExample[2]['remaining_after'], 0.0);

      // When all invoices are settled by Payment, no invoice receives any discount
      final scFullPaid = CalculationService.allocateOldestFirst(
        outstandingBalances: [5000, 3000, 2000],
        totalPayment: 10000,
        totalDiscount: 500,
      );
      expect(scFullPaid.every((e) => e['discount'] == 0.0), isTrue);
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

      // Sales Order Date is displayed separately & read-only label
      final soDateFinder = find.byKey(const Key('gst_sale_order_date_field'));
      expect(soDateFinder, findsOneWidget);
      final soDateField = tester.widget<ReadOnlyFieldDisplay>(soDateFinder);
      expect(soDateField.value, '28/11/2026');
      expect(find.descendant(of: soDateFinder, matching: find.byType(TextField)), findsNothing);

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

    testWidgets('BulkPaymentDialog uses reordered layout, read-only per-invoice Discount/Payment text & auto-allocates oldest-first', (tester) async {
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

      // Layout order: Select Vendor -> Overall Payment & fields -> Overall Summary -> Invoice Cards
      final vendorY = tester.getTopLeft(find.byKey(const Key('bulk_party_dropdown'))).dy;
      final payFieldY = tester.getTopLeft(find.byKey(const Key('bulk_total_payment_field'))).dy;
      final summaryY = tester.getTopLeft(find.byKey(const Key('bulk_summary_card'))).dy;
      final firstCardY = tester.getTopLeft(find.byKey(const Key('bulk_inv_card_0'))).dy;
      expect(vendorY, lessThan(payFieldY));
      expect(payFieldY, lessThan(summaryY));
      expect(summaryY, lessThan(firstCardY));

      // Per-invoice Discount and Payment Amount are non-editable text (no per-invoice TextFormFields)
      expect(find.byKey(const Key('bulk_inv_0_disc_field')), findsNothing);
      expect(find.byKey(const Key('bulk_inv_0_pay_field')), findsNothing);
      expect(find.byKey(const Key('bulk_inv_0_disc_text')), findsOneWidget);
      expect(find.byKey(const Key('bulk_inv_0_pay_text')), findsOneWidget);

      // 3 eligible invoices displayed oldest-first
      expect(find.textContaining('PINV-OLD-01'), findsOneWidget);
      expect(find.textContaining('PINV-MID-02'), findsOneWidget);
      expect(find.textContaining('PINV-NEW-03'), findsOneWidget);
      expect(find.byKey(const Key('bulk_inv_0_edit_btn')), findsOneWidget);
      expect(find.byKey(const Key('bulk_inv_1_edit_btn')), findsOneWidget);
      expect(find.byKey(const Key('bulk_inv_2_edit_btn')), findsOneWidget);

      // Tapping Edit on an invoice in BulkPaymentDialog opens PurchaseInvoiceFormDialog for that invoice
      await tester.ensureVisible(find.byKey(const Key('bulk_inv_0_edit_btn')));
      await tester.tap(find.byKey(const Key('bulk_inv_0_edit_btn')));
      await tester.pumpAndSettle();
      expect(find.text('Edit Purchase Invoice'), findsOneWidget);
      await tester.tap(find.text('Cancel').last);
      await tester.pumpAndSettle();
      expect(find.text('Purchase Bulk Payment (Vendor)'), findsOneWidget);

      // Enter overall Rs.19,500 -> auto-allocates [9500.00, 10000.00, 0.00]
      final totalPayField = find.byKey(const Key('bulk_total_payment_field'));
      await tester.ensureVisible(totalPayField);
      await tester.enterText(totalPayField, '19500');
      await tester.pumpAndSettle();

      expect(tester.widget<Text>(find.byKey(const Key('bulk_inv_0_pay_text'))).data, 'Payment Amount: ₹9500.00');
      expect(tester.widget<Text>(find.byKey(const Key('bulk_inv_1_pay_text'))).data, 'Payment Amount: ₹10000.00');
      expect(tester.widget<Text>(find.byKey(const Key('bulk_inv_2_pay_text'))).data, 'Payment Amount: ₹0.00');

      // Enter Total Discount Rs.1,000 -> Payment Rs.19,500 covers inv 0 (9500) + inv 1 (10000);
      // Discount allocates backwards to last invoice with remaining balance (inv 2: PINV-NEW-03 gets Rs.1,000)!
      final totalDiscField = find.byKey(const Key('bulk_total_discount_field'));
      await tester.ensureVisible(totalDiscField);
      await tester.enterText(totalDiscField, '1000');
      await tester.pumpAndSettle();

      expect(tester.widget<Text>(find.byKey(const Key('bulk_inv_0_disc_text'))).data, 'Discount: ₹0.00');
      expect(tester.widget<Text>(find.byKey(const Key('bulk_inv_1_disc_text'))).data, 'Discount: ₹0.00');
      expect(tester.widget<Text>(find.byKey(const Key('bulk_inv_2_disc_text'))).data, 'Discount: ₹1000.00');
      expect(tester.widget<Text>(find.byKey(const Key('bulk_inv_0_pay_text'))).data, 'Payment Amount: ₹9500.00');
      expect(tester.widget<Text>(find.byKey(const Key('bulk_inv_1_pay_text'))).data, 'Payment Amount: ₹10000.00');
      expect(tester.widget<Text>(find.byKey(const Key('bulk_inv_2_pay_text'))).data, 'Payment Amount: ₹0.00');

      // Entering full balance Rs.32,500 while discount Rs.1,000 > 0 shows validation error & never applies discount
      await tester.ensureVisible(totalPayField);
      await tester.enterText(totalPayField, '32500');
      await tester.pumpAndSettle();
      expect(find.textContaining('already fully paid after payment allocation'), findsOneWidget);
      expect(tester.widget<Text>(find.byKey(const Key('bulk_inv_0_disc_text'))).data, 'Discount: ₹0.00');
      expect(tester.widget<Text>(find.byKey(const Key('bulk_inv_1_disc_text'))).data, 'Discount: ₹0.00');
      expect(tester.widget<Text>(find.byKey(const Key('bulk_inv_2_disc_text'))).data, 'Discount: ₹0.00');

      // Restore Rs.19,500 payment + Rs.1,000 discount for clean submission -> 3 allocations (inv 0 pay, inv 1 pay, inv 2 disc)
      await tester.enterText(totalPayField, '19500');
      await tester.pumpAndSettle();

      // Overall summary shows separate Existing vs New Discounts & all 7 lines
      expect(find.text('Total Invoice Amount'), findsOneWidget);
      expect(find.text('Total Existing Discounts'), findsOneWidget);
      expect(find.text('Total New Discounts'), findsOneWidget);
      expect(find.text('Total Remaining Balance'), findsOneWidget);

      // Submit Bulk Payment
      final submitBtn = find.byKey(const Key('bulk_submit_btn'));
      await tester.ensureVisible(submitBtn);
      await tester.tap(submitBtn);
      await tester.pumpAndSettle();

      expect(api.lastBulkWasPurchase, isTrue);
      expect(api.lastBulkPaymentPayload!['total_payment_amount'], 19500.0);
      expect(api.lastBulkPaymentPayload!['total_discount'], 1000.0);
      expect((api.lastBulkPaymentPayload!['allocations'] as List).length, 3);
      expect(find.text('Bulk Payment Recorded'), findsOneWidget);
      expect(find.textContaining('BLK-261211-ABC123'), findsOneWidget);
    });

    testWidgets('Edit PurchaseInvoice & GstInvoice load exact saved data, protect history, and show error if missing', (tester) async {
      final api = _PaymentWorkflowFakeApi();
      final cp = CompanyProvider()..isGlobalAdmin = true;

      // 1. Purchase Invoice Edit loads saved items, freight, UPI, remarks, and Payment History Lock Banner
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
                  editInvoiceId: 901,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.widget<TextFormField>(find.byKey(const Key('pinv_no_field'))).controller!.text, 'PINV-OLD-01');
      expect(find.text('Raw Coconut Husk'), findsOneWidget);
      expect(tester.widget<TextFormField>(find.byKey(const Key('pinv_loading_field'))).controller!.text, '250.0');
      expect(tester.widget<TextFormField>(find.byKey(const Key('pinv_freight_field'))).controller!.text, '500.0');
      expect(tester.widget<TextFormField>(find.byKey(const Key('pinv_upi_id_field'))).controller!.text, 'murugan@sbi');
      expect(tester.widget<TextFormField>(find.byKey(const Key('pinv_remarks_field'))).controller!.text, 'Persisted vendor note');
      expect(find.byKey(const Key('pinv_payment_history_lock_banner')), findsOneWidget);

      // Saving Edit updates existing invoice ID 901 rather than creating a new invoice
      await tester.enterText(find.byKey(const Key('pinv_remarks_field')), 'Updated vendor note');
      await tester.ensureVisible(find.byKey(const Key('pinv_save_btn')));
      await tester.tap(find.byKey(const Key('pinv_save_btn')));
      await tester.pumpAndSettle();
      expect(api.lastUpdatedPurchaseId, 901);
      expect(api.lastUpdatedPurchasePayload!['invoice_no'], 'PINV-OLD-01');
      expect(api.lastUpdatedPurchasePayload!['remarks'], 'Updated vendor note');

      // 2. Missing Purchase Invoice ID shows error view, NEVER a blank Create form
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
                  editInvoiceId: 99999,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Unable to Open Invoice for Editing'), findsOneWidget);
      expect(find.byKey(const Key('pinv_no_field')), findsNothing);

      // 3. Sales/GST Invoice Edit loads exact invoice 601 with GST%, Sales Order Date, Payment History lock & updates existing ID
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api),
            ChangeNotifierProvider<CompanyProvider>.value(value: cp),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: GstInvoiceFormTab(editInvoiceId: 601),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Edit GST Invoice'), findsOneWidget);
      expect(tester.widget<TextFormField>(find.byKey(const Key('gst_inv_no_field'))).controller!.text, 'INV/2612/0601');
      expect(tester.widget<ReadOnlyFieldDisplay>(find.byKey(const Key('gst_sale_order_date_field'))).value, '28/11/2026');
      expect(find.byKey(const Key('gst_payment_history_lock_banner')), findsOneWidget);
      expect(find.text('5.0'), findsOneWidget);

      // GST Item Details fields are editable (not read-only)
      expect(find.byKey(const Key('gst_add_item_btn')), findsOneWidget);
      for (final itemKey in ['gst_item_0_desc', 'gst_item_0_hsn', 'gst_item_0_qty', 'gst_item_0_rate']) {
        expect(
          tester.widget<TextField>(find.descendant(of: find.byKey(Key(itemKey)), matching: find.byType(TextField))).readOnly,
          isFalse,
        );
      }

      // Saving edited GST Invoice updates existing ID 601 (never creates a duplicate invoice)
      final updateGstBtn = find.text('Update Invoice');
      await tester.ensureVisible(updateGstBtn);
      await tester.tap(updateGstBtn);
      await tester.pumpAndSettle();
      expect(api.lastUpdatedGstId, 601);
      expect(api.lastUpdatedGstPayload!['invoice_no'], 'INV/2612/0601');

      // Missing GST Invoice shows explicit error screen instead of blank form
      api.returnNullForGstById = true;
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api),
            ChangeNotifierProvider<CompanyProvider>.value(value: cp),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: GstInvoiceFormTab(editInvoiceId: 88888),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Unable to Open Sales Invoice for Editing'), findsOneWidget);
      expect(find.byKey(const Key('gst_inv_no_field')), findsNothing);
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

  group('Auto Convert OFF vs ON Manual Price Entry in Purchase & Sales Invoices', () {
    Future<void> _pumpInvoiceTab(WidgetTester tester, Widget child, ApiService api) async {
      tester.view.physicalSize = const Size(1280, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final cp = CompanyProvider()..isGlobalAdmin = true;
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api),
            ChangeNotifierProvider<CompanyProvider>.value(value: cp),
          ],
          child: MaterialApp(home: Scaffold(body: child)),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('Purchase Invoice: Auto Convert OFF allows independent manual pri/sec prices with no auto-fill; ON converts', (tester) async {
      final api = _PaymentWorkflowFakeApi();
      api.mockProducts.add({
        'id': 102,
        'name': 'Coir Fibre Bundle (Auto)',
        'hsn_code': '5305',
        'primary_unit': 'KG',
        'secondary_unit': 'Bundle',
        'conversion_factor': 50.0,
        'default_purchase_price': 20.0,
        'auto_convert': true,
        'gst_rate': 5.0,
      });

      await _pumpInvoiceTab(
        tester,
        PurchaseInvoiceFormDialog(
          vendors: api.mockVendors,
          products: api.mockProducts,
          purchases: api.mockPurchases,
        ),
        api,
      );

      // Select product 101 (auto_convert: false)
      await tester.ensureVisible(find.byKey(const Key('pinv_item_0_product')));
      await tester.tap(find.byKey(const Key('pinv_item_0_product')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Raw Coconut Husk').last);
      await tester.pumpAndSettle();

      TextFormField priPriceField() => tester.widget<TextFormField>(find.byKey(const Key('pinv_item_0_pri_price')));
      TextFormField secPriceField() => tester.widget<TextFormField>(find.byKey(const Key('pinv_item_0_sec_price')));

      // Auto Convert OFF: secPrice stays empty when product selected (no auto-fill 6000)
      expect(priPriceField().controller?.text, '6');
      expect(secPriceField().controller?.text, isEmpty);

      // Editing primary price does NOT auto-fill secondary price
      await tester.enterText(find.byKey(const Key('pinv_item_0_pri_price')), '7');
      await tester.pumpAndSettle();
      expect(secPriceField().controller?.text, isEmpty);

      // Editing secondary price does NOT overwrite primary price
      await tester.enterText(find.byKey(const Key('pinv_item_0_sec_price')), '5500');
      await tester.pumpAndSettle();
      expect(priPriceField().controller?.text, '7');
      expect(secPriceField().controller?.text, '5500');

      // Switch to product 102 (auto_convert: true)
      await tester.ensureVisible(find.byKey(const Key('pinv_item_0_product')));
      await tester.tap(find.byKey(const Key('pinv_item_0_product')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Coir Fibre Bundle (Auto)').last);
      await tester.pumpAndSettle();

      expect(priPriceField().controller?.text, '20');
      expect(secPriceField().controller?.text, '1000');

      await tester.enterText(find.byKey(const Key('pinv_item_0_pri_price')), '30');
      await tester.pumpAndSettle();
      expect(secPriceField().controller?.text, '1500');
    });

    testWidgets('Sales / GST Invoice: Auto Convert OFF allows independent manual pri/sec prices with no auto-fill; ON converts', (tester) async {
      final api = _PaymentWorkflowFakeApi();
      api.mockProducts[0]['default_selling_price'] = 8.0;
      api.mockProducts.add({
        'id': 102,
        'name': 'Coir Yarn (Auto)',
        'hsn_code': '5305',
        'primary_unit': 'KG',
        'secondary_unit': 'Bale',
        'conversion_factor': 50.0,
        'default_selling_price': 10.0,
        'auto_convert': true,
        'gst_rate': 5.0,
      });

      await _pumpInvoiceTab(tester, const GstInvoiceFormTab(), api);

      // Select product 101 (auto_convert: false)
      await tester.ensureVisible(find.byKey(const Key('gst_item_0_product')));
      await tester.tap(find.byKey(const Key('gst_item_0_product')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Raw Coconut Husk').last);
      await tester.pumpAndSettle();

      TextFormField rateField() => tester.widget<TextFormField>(find.byKey(const Key('gst_item_0_rate')));
      TextFormField secRateField() => tester.widget<TextFormField>(find.byKey(const Key('gst_item_0_sec_rate')));

      expect(rateField().controller?.text, '8');
      expect(secRateField().controller?.text, isEmpty);

      await tester.enterText(find.byKey(const Key('gst_item_0_rate')), '9');
      await tester.pumpAndSettle();
      expect(secRateField().controller?.text, isEmpty);

      await tester.enterText(find.byKey(const Key('gst_item_0_sec_rate')), '7200');
      await tester.pumpAndSettle();
      expect(rateField().controller?.text, '9');
      expect(secRateField().controller?.text, '7200');

      // Switch to product 102 (auto_convert: true)
      await tester.ensureVisible(find.byKey(const Key('gst_item_0_product')));
      await tester.tap(find.byKey(const Key('gst_item_0_product')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Coir Yarn (Auto)').last);
      await tester.pumpAndSettle();

      expect(rateField().controller?.text, '10');
      expect(secRateField().controller?.text, '500');

      await tester.enterText(find.byKey(const Key('gst_item_0_rate')), '12');
      await tester.pumpAndSettle();
      expect(secRateField().controller?.text, '600');
    });

    testWidgets('PurchaseAddEditDialog: Auto Convert OFF keeps BOTH qty and price independent (including on save)', (tester) async {
      tester.view.physicalSize = const Size(800, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final api = _PaymentWorkflowFakeApi();
      final companyProvider = CompanyProvider()..isGlobalAdmin = true;
      final savedPayloads = <Map<String, dynamic>>[];

      final products = [
        {
          'id': 14,
          'name': 'Brown Fiber',
          'type_id': 1,
          'type_name': 'Raw Material',
          'primary_unit': 'KG',
          'secondary_unit': 'Bundles',
          'conversion_factor': 30.0,
          'default_purchase_price': 10.0,
          'auto_convert': false,
        },
        {
          'id': 15,
          'name': 'Coir (Roll Mudi)',
          'type_id': 1,
          'type_name': 'Raw Material',
          'primary_unit': 'KG',
          'secondary_unit': 'Bundles',
          'conversion_factor': 30.0,
          'default_purchase_price': 15.0,
          'auto_convert': true,
        },
      ];

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api),
            ChangeNotifierProvider<CompanyProvider>.value(value: companyProvider),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: PurchaseAddEditDialog(
                vendors: const [{'id': 1, 'name': 'Vendor One'}],
                employees: const [{'id': 1, 'name': 'Emp One'}],
                products: products,
                onSaveOverride: (payload, _) async {
                  savedPayloads.add(payload);
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      TextFormField priQty() => tester.widget<TextFormField>(find.byKey(const Key('pur_primary_qty_field')));
      TextFormField secQty() => tester.widget<TextFormField>(find.byKey(const Key('pur_secondary_qty_field')));
      TextFormField priPrice() => tester.widget<TextFormField>(find.byKey(const Key('pur_ppu_field')));
      TextFormField secPrice() => tester.widget<TextFormField>(find.byKey(const Key('pur_sec_price_field')));

      expect(priPrice().controller?.text, '10');
      expect(secPrice().controller?.text, isEmpty);

      // Typing primary qty does NOT change secondary qty; typing secondary qty does NOT change primary qty
      await tester.enterText(find.byKey(const Key('pur_primary_qty_field')), '120');
      await tester.pumpAndSettle();
      expect(secQty().controller?.text, isEmpty);

      await tester.enterText(find.byKey(const Key('pur_secondary_qty_field')), '5');
      await tester.pumpAndSettle();
      expect(priQty().controller?.text, '120');

      // Typing primary price does NOT change secondary price; typing secondary price does NOT change primary price
      await tester.enterText(find.byKey(const Key('pur_ppu_field')), '12');
      await tester.pumpAndSettle();
      expect(secPrice().controller?.text, isEmpty);

      await tester.enterText(find.byKey(const Key('pur_sec_price_field')), '400');
      await tester.pumpAndSettle();
      expect(priPrice().controller?.text, '12');
      expect(secPrice().controller?.text, '400');
    });

    testWidgets('SalesOrderDialog: Auto Convert OFF keeps BOTH qty and price independent; ON converts', (tester) async {
      tester.view.physicalSize = const Size(800, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final api = _PaymentWorkflowFakeApi();
      final companyProvider = CompanyProvider()..isGlobalAdmin = true;

      final products = [
        {
          'id': 14,
          'name': 'Dry Pith Manual',
          'primary_unit': 'KG',
          'secondary_unit': 'Bags',
          'conversion_factor': 50.0,
          'default_selling_price': 8.0,
          'auto_convert': false,
        },
        {
          'id': 15,
          'name': 'Coir Yarn Auto',
          'primary_unit': 'KG',
          'secondary_unit': 'Bundles',
          'conversion_factor': 30.0,
          'default_selling_price': 20.0,
          'auto_convert': true,
        },
      ];

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api),
            ChangeNotifierProvider<CompanyProvider>.value(value: companyProvider),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: SalesOrderDialog(
                clients: const [{'id': 1, 'company_name': 'Client One'}],
                products: products,
                isRawMaterial: (_) => false,
                onSave: (_) async {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Select Auto Convert OFF product
      await tester.tap(find.byKey(const Key('so_item_0_product')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Dry Pith Manual').last);
      await tester.pumpAndSettle();

      TextField priQty() => tester.widget<TextField>(find.byKey(const Key('so_item_0_qty')));
      TextField secQty() => tester.widget<TextField>(find.byKey(const Key('so_item_0_sec_qty')));
      TextField priPrice() => tester.widget<TextField>(find.byKey(const Key('so_item_0_price')));
      TextField secPrice() => tester.widget<TextField>(find.byKey(const Key('so_item_0_sec_price')));

      expect(priPrice().controller?.text, '8');
      expect(secPrice().controller?.text, isEmpty);

      await tester.enterText(find.byKey(const Key('so_item_0_qty')), '100');
      await tester.pumpAndSettle();
      expect(secQty().controller?.text, isEmpty);

      await tester.enterText(find.byKey(const Key('so_item_0_sec_qty')), '3');
      await tester.pumpAndSettle();
      expect(priQty().controller?.text, '100');

      await tester.enterText(find.byKey(const Key('so_item_0_price')), '11');
      await tester.pumpAndSettle();
      expect(secPrice().controller?.text, isEmpty);

      await tester.enterText(find.byKey(const Key('so_item_0_sec_price')), '600');
      await tester.pumpAndSettle();
      expect(priPrice().controller?.text, '11');
      expect(secPrice().controller?.text, '600');

      // Switch to Auto Convert ON product -> converts both price & qty
      await tester.tap(find.byKey(const Key('so_item_0_product')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Coir Yarn Auto').last);
      await tester.pumpAndSettle();

      expect(priPrice().controller?.text, '20');
      expect(secPrice().controller?.text, '600');

      await tester.enterText(find.byKey(const Key('so_item_0_price')), '25');
      await tester.pumpAndSettle();
      expect(secPrice().controller?.text, '750');
    });
  });
}
