import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/screens/purchase_invoice_screen.dart';
import 'package:frontend/screens/purchase_screen.dart';
import 'package:frontend/services/api_service.dart';
import 'package:frontend/services/calculation_service.dart';
import 'package:frontend/services/pdf_invoice_service.dart';
import 'package:frontend/services/purchase_invoice_service.dart';

class _FakePurchaseApiService extends ApiService {
  final List<Map<String, dynamic>> storedInvoices = [];
  bool failNextCreate = false;
  int createCalls = 0;

  @override
  Future<List<Map<String, dynamic>>> getPurchaseInvoices() async =>
      storedInvoices.map((e) => Map<String, dynamic>.from(e)).toList();

  @override
  Future<Map<String, dynamic>?> getPurchaseInvoiceById(int id) async {
    for (final inv in storedInvoices) {
      if (inv['id'] == id) return Map<String, dynamic>.from(inv);
    }
    return null;
  }

  @override
  Future<Map<String, dynamic>> createPurchaseInvoice(
    Map<String, dynamic> payload, {
    String? idempotencyKey,
  }) async {
    createCalls++;
    if (failNextCreate) {
      failNextCreate = false;
      throw Exception('Simulated backend constraint error');
    }
    final newId = storedInvoices.length + 101;
    final rec = Map<String, dynamic>.from(payload)..['id'] = newId;
    storedInvoices.insert(0, rec);
    return rec;
  }

  @override
  Future<List<dynamic>> getRawMaterials() async => [
        {
          'id': 1,
          'product_id': 10,
          'quantity_primary': 2000.0,
          'quantity_secondary': 2.0,
          'unit_type': 'Load',
          'price_per_unit': 6000.0,
          'cost': 12000.0,
          'vendor_id': 5,
          'handled_by_employee_id': 7,
          'date': '2026-12-03T10:00:00',
          'payment_status': 'Unpaid',
          'product': {
            'id': 10,
            'name': 'Raw Coconut Husk',
            'primary_unit': 'KG',
            'secondary_unit': 'Load',
            'conversion_factor': 1000.0,
            'auto_convert': true,
            'gst_rate': 5.0,
          },
        },
      ];

  @override
  Future<List<dynamic>> getProducts() async => [
        {
          'id': 10,
          'name': 'Raw Coconut Husk',
          'type_name': 'Raw Material',
          'type_id': 2,
          'primary_unit': 'KG',
          'secondary_unit': 'Load',
          'conversion_factor': 1000.0,
          'auto_convert': true,
          'hsn_code': '5305',
          'gst_rate': 5.0,
          'default_purchase_price': 6.0,
        },
      ];

  @override
  Future<List<dynamic>> getVendors() async => [
        {
          'id': 5,
          'name': 'Green Husk Suppliers',
          'contact_person': 'Mani',
          'phone': '9876543210',
          'address': 'Pollachi',
          'gstin': '33ABCDE1234F1Z5',
          'state': 'Tamil Nadu',
          'bank_accounts': '[{"bank_name":"SBI","ac_no":"11223344","ifsc":"SBIN0001","ac_type":"Current","bank_address":"Pollachi"}]',
        },
      ];

  @override
  Future<List<dynamic>> getEmployees() async => [
        {'id': 7, 'name': 'Ravi'},
      ];

  @override
  Future<Map<String, dynamic>?> getCompanyProfile() async => {
        'company_name': 'SS Coir Mill',
        'state': 'Tamil Nadu',
        'gstin': '33SSCM0001A1Z1',
        'address': 'Udumalpet',
        'phone': '9999999999',
      };

  @override
  Future<List<Map<String, dynamic>>> getAppConfigurations({String? category, String? status}) async {
    if (category == 'Payment Account') {
      return [
        {'id': 1, 'name': 'Petty Cash'},
      ];
    }
    if (category == 'Payment Mode') {
      return [
        {'id': 10, 'name': 'Cash'},
        {'id': 11, 'name': 'Bank Transfer'},
      ];
    }
    return [];
  }

  @override
  List<String> getConfigList(String category, List<String> fallback) => fallback;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Purchase Invoice Calculation & PDF generation', () {
    test('calculatePurchaseInvoiceSummary handles Buyer (add), Seller (deduct), and None (zeroed)', () {
      // Purchase + Buyer: loading + freight ADDED to taxable & Grand Total
      final buyerRes = CalculationService.calculatePurchaseInvoiceSummary(
        subtotal: 12000.0,
        loadingCharges: 500.0,
        freightCharges: 1500.0,
        freightPaidBy: 'Buyer',
        itemCgst: 300.0,
        itemSgst: 300.0,
        itemIgst: 0.0,
        freightGstRate: 5.0,
        isInterState: false,
      );
      // Taxable = 12000 + 2000 = 14000; Freight GST = 100 (50 CGST + 50 SGST); Grand = 14700
      expect(buyerRes['taxable_amount'], 14000.0);
      expect(buyerRes['cgst'], 350.0);
      expect(buyerRes['sgst'], 350.0);
      expect(buyerRes['grand_total'], 14700.0);

      // Purchase + Seller: loading + freight DEDUCTED directly from Grand Total
      final sellerRes = CalculationService.calculatePurchaseInvoiceSummary(
        subtotal: 12000.0,
        loadingCharges: 500.0,
        freightCharges: 1500.0,
        freightPaidBy: 'Seller',
        itemCgst: 300.0,
        itemSgst: 300.0,
        itemIgst: 0.0,
        freightGstRate: 5.0,
        isInterState: false,
      );
      expect(sellerRes['taxable_amount'], 12000.0);
      expect(sellerRes['grand_total'], 10600.0);
      expect(
        CalculationService.calculatePurchaseInvoiceBalance(
          grandTotal: sellerRes['grand_total']!,
          previousPaid: 0.0,
          currentPaid: 0.0,
          discount: 0.0,
        ),
        10600.0,
      );

      // Purchase + None -> charges forced to 0, neither added nor deducted
      final noneRes = CalculationService.calculatePurchaseInvoiceSummary(
        subtotal: 12000.0,
        loadingCharges: 500.0,
        freightCharges: 1500.0,
        freightPaidBy: 'None',
        itemCgst: 300.0,
        itemSgst: 300.0,
        itemIgst: 0.0,
        freightGstRate: 5.0,
        isInterState: false,
      );
      expect(noneRes['loading_charges'], 0.0);
      expect(noneRes['freight_charges'], 0.0);
      expect(noneRes['taxable_amount'], 12000.0);
      expect(noneRes['cgst'], 300.0);
      expect(noneRes['sgst'], 300.0);
      expect(noneRes['grand_total'], 12600.0);
      expect(
        CalculationService.calculatePurchaseInvoiceBalance(
          grandTotal: noneRes['grand_total']!,
          previousPaid: 0.0,
          currentPaid: 0.0,
          discount: 0.0,
        ),
        12600.0,
      );
    });

    test('summarizePurchasePayments does not double-deduct Seller freight when already reduced from Grand Total', () {
      final sellerSummary = PurchaseInvoiceService.summarizePurchasePayments(
        purchase: {'id': 42, 'cost': 12000.0},
        purchaseInvoices: [
          {
            'id': 1,
            'purchase_id': 42,
            'grand_total': 11100.0,
            'paid_amount': 5000.0,
            'discount': 200.0,
            'freight_paid_by': 'Seller',
            'freight_charges': 1500.0,
            'status': 'Partial',
          },
          {
            'id': 2,
            'purchase_id': 42,
            'grand_total': 11100.0,
            'paid_amount': 4000.0,
            'discount': 200.0,
            'freight_paid_by': 'Seller',
            'freight_charges': 1500.0,
            'status': 'Partial',
          },
        ],
      );
      expect(sellerSummary['companyFreight'], 0.0);
      // 11100 - 9000 - 200 = 1900 (no double-deduction of 1500)
      expect(sellerSummary['remainingBalance'], 1900.0);
      expect(sellerSummary['status'], 'Partial');

      final noneSummary = PurchaseInvoiceService.summarizePurchasePayments(
        purchase: {'id': 42, 'cost': 12000.0},
        purchaseInvoices: [
          {
            'id': 3,
            'purchase_id': 42,
            'grand_total': 12600.0,
            'paid_amount': 5000.0,
            'discount': 200.0,
            'freight_paid_by': 'None',
            'freight_charges': 1500.0,
            'status': 'Partial',
          },
        ],
      );
      expect(noneSummary['companyFreight'], 0.0);
      expect(noneSummary['remainingBalance'], 7400.0);
    });

    test('summarizePurchasePayments aggregates multiple split payments accurately', () {
      final summary = PurchaseInvoiceService.summarizePurchasePayments(
        purchase: {'id': 42, 'cost': 12000.0},
        purchaseInvoices: [
          {'id': 1, 'purchase_id': 42, 'grand_total': 14700.0, 'paid_amount': 5000.0, 'discount': 200.0, 'status': 'Partial'},
          {'id': 2, 'purchase_id': 42, 'grand_total': 14700.0, 'paid_amount': 4500.0, 'discount': 0.0, 'status': 'Partial'},
        ],
      );
      expect(summary['originalGrandTotal'], 14700.0);
      expect(summary['cumulativePaid'], 9500.0);
      expect(summary['discount'], 200.0);
      expect(summary['remainingBalance'], 5000.0);
      expect(summary['status'], 'Partial');
    });

    test('generatePurchaseInvoicePdf builds valid PDF bytes for PURCHASE INVOICE', () async {
      final bytes = await PdfInvoiceService().generatePurchaseInvoicePdf(
        invoice: {
          'id': 1,
          'invoice_no': 'PINV/2612/0001',
          'invoice_date': '03/12/2026',
          'purchase_date': '03/12/2026',
          'vendor': {'name': 'Green Husk Suppliers', 'gstin': '33ABCDE1234F1Z5', 'state': 'Tamil Nadu', 'address': 'Pollachi'},
          'subtotal': 12000.0,
          'taxable_amount': 12000.0,
          'cgst_amount': 300.0,
          'sgst_amount': 300.0,
          'grand_total': 12600.0,
          'paid_amount': 5000.0,
          'balance_amount': 7600.0,
          'vendor_bank_name': 'SBI',
          'vendor_account_no': '11223344',
          'vendor_ifsc': 'SBIN0001',
          'items': [
            {
              's_no': 1,
              'description': 'Raw Coconut Husk',
              'hsn': '5305',
              'primary_qty': 2000.0,
              'secondary_qty': 2.0,
              'primary_unit': 'KG',
              'secondary_unit': 'Load',
              'price_per_primary': 6.0,
              'price_per_secondary': 6000.0,
              'gst_rate': 5.0,
              'amount': 12000.0,
            },
          ],
        },
        company: {'company_name': 'SS Coir Mill', 'state': 'Tamil Nadu'},
      );
      expect(bytes.length, greaterThan(500));
      expect(String.fromCharCodes(bytes.take(4)), '%PDF');
    });
  });

  group('Purchase & Purchase Invoice UI Widget Tests', () {
    testWidgets('PurchaseAddEditDialog supports bidirectional Primary & Secondary quantities and prices, multi-item rows, and Edit preservation', (tester) async {
      final fakeApi = _FakePurchaseApiService();
      final cp = CompanyProvider();
      final products = await fakeApi.getProducts();
      final vendors = await fakeApi.getVendors();
      final employees = await fakeApi.getEmployees();
      final List<Map<String, dynamic>> savedList = [];

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: fakeApi),
            ChangeNotifierProvider<CompanyProvider>.value(value: cp),
          ],
          child: MaterialApp(
            home: Builder(
              builder: (ctx) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    key: const Key('open_pur_dlg_btn'),
                    onPressed: () {
                      showDialog(
                        context: ctx,
                        builder: (_) => PurchaseAddEditDialog(
                          products: products,
                          vendors: vendors,
                          employees: employees,
                          onSaveOverride: (data, _) async {
                            savedList.add(data);
                          },
                        ),
                      );
                    },
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('open_pur_dlg_btn')));
      await tester.pumpAndSettle();

      final priField = find.byKey(const Key('pur_primary_qty_field'));
      final secField = find.byKey(const Key('pur_secondary_qty_field'));
      final ppuField = find.byKey(const Key('pur_ppu_field'));
      final secPriceField = find.byKey(const Key('pur_sec_price_field'));

      // Enter Primary Qty = 1500 KG -> Secondary auto-calculates 1.5 Load
      await tester.enterText(priField, '1500');
      await tester.pump();
      expect(tester.widget<TextFormField>(secField).controller!.text, '1.5');

      // Enter Secondary Qty = 2.5 Load -> Primary auto-calculates 2500 KG
      await tester.enterText(secField, '2.5');
      await tester.pump();
      expect(tester.widget<TextFormField>(priField).controller!.text, '2500');

      // Enter Primary Price = 6 -> Secondary Price auto-calculates 6000, Item Amount = 15000.00
      await tester.enterText(ppuField, '6');
      await tester.pump();
      expect(tester.widget<TextFormField>(secPriceField).controller!.text, '6000');
      expect(tester.widget<Text>(find.byKey(const Key('pur_item_0_amount'))).data, '₹15000.00');

      // Enter Secondary Price = 5500 -> Primary Price auto-calculates 5.5, Item Amount = 13750.00
      await tester.enterText(secPriceField, '5500');
      await tester.pump();
      expect(tester.widget<TextFormField>(ppuField).controller!.text, '5.5');
      expect(tester.widget<Text>(find.byKey(const Key('pur_item_0_amount'))).data, '₹13750.00');

      // Add a 2nd item row (1 Load @ ₹6000/Load = ₹6000) -> Grand Total = ₹19750.00
      await tester.ensureVisible(find.byKey(const Key('pur_add_item_btn')));
      await tester.tap(find.byKey(const Key('pur_add_item_btn')));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('pur_item_1_sec_qty')));
      await tester.enterText(find.byKey(const Key('pur_item_1_sec_qty')), '1');
      await tester.pump();
      await tester.enterText(find.byKey(const Key('pur_item_1_pri_price')), '6');
      await tester.pump();
      expect(tester.widget<Text>(find.byKey(const Key('pur_total_text'))).data, '₹19750.00');

      final saveBtn = find.byKey(const Key('pur_save_btn'));
      await tester.ensureVisible(saveBtn);
      await tester.tap(saveBtn);
      await tester.pumpAndSettle();

      expect(savedList.length, 2);
      expect(savedList[0]['quantity_primary'], 2500.0);
      expect(savedList[0]['quantity_secondary'], 2.5);
      expect(savedList[0]['unit_type'], 'Load');
      expect(savedList[0]['price_per_unit'], 5500.0);
      expect(savedList[0]['cost'], 13750.0);
      expect(savedList[1]['quantity_primary'], 1000.0);
      expect(savedList[1]['cost'], 6000.0);

      // Edit existing purchase preserves secondary unit entered values
      final List<Map<String, dynamic>> editedList = [];
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: fakeApi),
            ChangeNotifierProvider<CompanyProvider>.value(value: cp),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: PurchaseAddEditDialog(
                products: products,
                vendors: vendors,
                employees: employees,
                item: {
                  'id': 99,
                  'product_id': 10,
                  'quantity_primary': 2500.0,
                  'quantity_secondary': 2.5,
                  'unit_type': 'Load',
                  'price_per_unit': 5500.0,
                  'cost': 13750.0,
                  'vendor_id': 5,
                  'handled_by_employee_id': 7,
                  'date': '2026-12-03T10:00:00',
                },
                onSaveOverride: (data, editId) async {
                  expect(editId, 99);
                  editedList.add(data);
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.widget<TextFormField>(find.byKey(const Key('pur_secondary_qty_field'))).controller!.text, '2.5');
      expect(tester.widget<TextFormField>(find.byKey(const Key('pur_sec_price_field'))).controller!.text, '5500');
      expect(tester.widget<TextFormField>(find.byKey(const Key('pur_ppu_field'))).controller!.text, '5.5');
      expect(tester.widget<Text>(find.byKey(const Key('pur_item_0_amount'))).data, '₹13750.00');
    });

    testWidgets('PurchaseListTab replaces Manage Payment with Create Purchase Invoice', (tester) async {
      final fakeApi = _FakePurchaseApiService();
      final cp = CompanyProvider();
      cp.isGlobalAdmin = false;
      await cp.setActiveCompany(fakeApi, {
        'id': 1,
        'name': 'SS Coir Mill',
        'code': 'SSCM',
        'role': 'Manager',
        'permissions': ['purchases.orders.view', 'purchases.orders.create', 'purchases.update', 'purchases.create'],
      });

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: fakeApi),
            ChangeNotifierProvider<CompanyProvider>.value(value: cp),
          ],
          child: const MaterialApp(
            home: Scaffold(body: PurchaseListTab()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.more_vert).first);
      await tester.pumpAndSettle();

      expect(find.text('Manage Payment'), findsNothing);
      expect(find.text('Create Purchase Invoice'), findsOneWidget);
    });

    testWidgets('PurchaseInvoiceFormDialog locks Vendor details, allows editing Item details, and persists created invoice with error handling', (tester) async {
      final fakeApi = _FakePurchaseApiService();
      final cp = CompanyProvider();
      final products = await fakeApi.getProducts();
      final vendors = await fakeApi.getVendors();
      final purchases = await fakeApi.getRawMaterials();
      bool savedCallbackCalled = false;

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
                height: 750,
                child: PurchaseInvoiceFormDialog(
                  purchases: purchases,
                  products: products,
                  vendors: vendors,
                  initialPurchase: Map<String, dynamic>.from(purchases.first),
                  onSaved: () => savedCallbackCalled = true,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Vendor fields are auto-populated from linked Purchase and remain read-only;
      // Item details are auto-populated AND editable even when linked to a Purchase.
      expect(find.byKey(const Key('pinv_add_item_btn')), findsOneWidget);
      final vendorNameField = tester.widget<TextFormField>(find.byKey(const Key('pinv_vendor_name_field')));
      expect(vendorNameField.controller!.text, 'Green Husk Suppliers');
      expect(
        tester.widget<TextField>(find.descendant(of: find.byKey(const Key('pinv_vendor_name_field')), matching: find.byType(TextField))).readOnly,
        isTrue,
      );
      final priQtyField = tester.widget<TextFormField>(find.byKey(const Key('pinv_item_0_pri_qty')));
      expect(priQtyField.controller!.text, '2000');
      expect(
        tester.widget<TextField>(find.descendant(of: find.byKey(const Key('pinv_item_0_pri_qty')), matching: find.byType(TextField))).readOnly,
        isFalse,
      );
      expect(
        tester.widget<DropdownButtonFormField<int?>>(find.byKey(const Key('pinv_vendor_dropdown'))).onChanged,
        isNull,
      );
      expect(
        tester.widget<DropdownButtonFormField<int?>>(find.byKey(const Key('pinv_item_0_product'))).onChanged,
        isNotNull,
      );
      expect(tester.widget<Text>(find.byKey(const Key('pinv_item_0_amount'))).data, '₹12000.00');
      expect(tester.widget<Text>(find.byKey(const Key('pinv_grand_total_text'))).data, '₹12600.00');

      // Verify Item Details can be edited and recalculate totals live, then restore to 2000
      await tester.ensureVisible(find.byKey(const Key('pinv_item_0_pri_qty')));
      await tester.enterText(find.byKey(const Key('pinv_item_0_pri_qty')), '2500');
      await tester.pump();
      expect(tester.widget<Text>(find.byKey(const Key('pinv_item_0_amount'))).data, '₹15000.00');
      expect(tester.widget<Text>(find.byKey(const Key('pinv_grand_total_text'))).data, '₹15750.00');

      await tester.enterText(find.byKey(const Key('pinv_item_0_pri_qty')), '2000');
      await tester.pump();
      expect(tester.widget<Text>(find.byKey(const Key('pinv_item_0_amount'))).data, '₹12000.00');
      expect(tester.widget<Text>(find.byKey(const Key('pinv_grand_total_text'))).data, '₹12600.00');

      // Enter Paid = 5000 and Discount = 600 -> Balance auto-updates to 7000.00
      final paidField = find.byKey(const Key('pinv_paid_field'));
      await tester.ensureVisible(paidField);
      await tester.enterText(paidField, '5000');
      await tester.pump();

      final discField = find.byKey(const Key('pinv_discount_field'));
      await tester.ensureVisible(discField);
      await tester.enterText(discField, '600');
      await tester.pump();

      expect(tester.widget<TextFormField>(find.byKey(const Key('pinv_balance_field'))).controller!.text, '7000.00');

      // Backend error surfaces clearly and does NOT show false success
      fakeApi.failNextCreate = true;
      await tester.tap(find.byKey(const Key('pinv_save_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('pinv_bottom_error_text')), findsOneWidget);
      expect(find.textContaining('Simulated backend constraint error'), findsWidgets);
      expect(find.text('Purchase Invoice Saved'), findsNothing);
      expect(savedCallbackCalled, isFalse);

      // Clear error SnackBar before retrying Create Purchase Invoice
      ScaffoldMessenger.of(tester.element(find.byType(PurchaseInvoiceFormDialog))).clearSnackBars();
      await tester.pumpAndSettle();

      // Successful Create Purchase Invoice saves cleanly and displays confirmation view
      await tester.tap(find.byKey(const Key('pinv_save_btn')));
      await tester.pumpAndSettle();
      expect(savedCallbackCalled, isTrue);
      expect(fakeApi.storedInvoices.length, 1);
      expect(fakeApi.storedInvoices.first['purchase_id'], 1);
      expect(fakeApi.storedInvoices.first['vendor_id'], 5);
      expect(fakeApi.storedInvoices.first['grand_total'], 12600.0);
      expect(fakeApi.storedInvoices.first['paid_amount'], 5000.0);
      expect(fakeApi.storedInvoices.first['balance_amount'], 7000.0);
      expect(find.text('Purchase Invoice Saved'), findsOneWidget);
    });

    testWidgets('PurchaseInvoiceFormDialog Freight Paid By Buyer/Company/None updates totals and balance', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final cp = CompanyProvider();
      final fakeApi = _FakePurchaseApiService();
      final products = await fakeApi.getProducts();
      final vendors = await fakeApi.getVendors();
      final purchases = await fakeApi.getRawMaterials();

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
                height: 750,
                child: PurchaseInvoiceFormDialog(
                  purchases: purchases,
                  products: products,
                  vendors: vendors,
                  initialPurchase: Map<String, dynamic>.from(purchases.first),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final loadingField = find.byKey(const Key('pinv_loading_field'));
      await tester.ensureVisible(loadingField);
      await tester.enterText(loadingField, '500');
      await tester.pump();

      final freightField = find.byKey(const Key('pinv_freight_field'));
      await tester.ensureVisible(freightField);
      await tester.enterText(freightField, '1500');
      await tester.pump();

      // Default is Buyer: adds Loading (500) + Freight (1500) + 5% GST (100) -> Grand = 14700, Balance = 14700
      expect(tester.widget<Text>(find.byKey(const Key('pinv_grand_total_text'))).data, '₹14700.00');
      expect(tester.widget<TextFormField>(find.byKey(const Key('pinv_balance_field'))).controller!.text, '14700.00');

      // Select Seller: Grand Total reduced by Loading (500) + Freight (1500) -> 12600 - 2000 = 10600.00
      final sellerRadio = find.byKey(const Key('pinv_freight_seller'));
      await tester.ensureVisible(sellerRadio);
      await tester.tap(sellerRadio);
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(find.byKey(const Key('pinv_grand_total_text'))).data, '₹10600.00');
      expect(tester.widget<TextFormField>(find.byKey(const Key('pinv_balance_field'))).controller!.text, '10600.00');

      // Select None: Transport charges hidden and reset to 0 -> Grand = 12600.00
      final noneRadio = find.byKey(const Key('pinv_freight_none'));
      await tester.ensureVisible(noneRadio);
      await tester.tap(noneRadio);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('pinv_loading_field')), findsNothing);
      expect(find.byKey(const Key('pinv_freight_field')), findsNothing);
      expect(tester.widget<Text>(find.byKey(const Key('pinv_grand_total_text'))).data, '₹12600.00');
      expect(tester.widget<TextFormField>(find.byKey(const Key('pinv_balance_field'))).controller!.text, '12600.00');

      // Back to Buyer: charge inputs reappear at 0 and can be re-entered to restore 14700.00
      final buyerRadio = find.byKey(const Key('pinv_freight_buyer'));
      await tester.ensureVisible(buyerRadio);
      await tester.tap(buyerRadio);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('pinv_loading_field')), findsOneWidget);
      await tester.enterText(find.byKey(const Key('pinv_loading_field')), '500');
      await tester.enterText(find.byKey(const Key('pinv_freight_field')), '1500');
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(find.byKey(const Key('pinv_grand_total_text'))).data, '₹14700.00');
      expect(tester.widget<TextFormField>(find.byKey(const Key('pinv_balance_field'))).controller!.text, '14700.00');
    });
  });
}
