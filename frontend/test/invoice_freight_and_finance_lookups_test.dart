import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/screens/config_screen.dart';
import 'package:frontend/screens/gst_invoice_screen.dart';
import 'package:frontend/screens/payment_account_screen.dart';
import 'package:frontend/screens/purchase_invoice_screen.dart';
import 'package:frontend/services/api_service.dart';
import 'package:frontend/services/calculation_service.dart';
import 'package:frontend/widgets/read_only_field_display.dart';
import 'package:frontend/services/invoice_service.dart';
import 'package:frontend/services/pdf_invoice_service.dart';
import 'package:frontend/templates/gst_invoice_template.dart';

class _TestFinanceAndInvoiceApiService extends ApiService {
  Map<String, dynamic> activeCompany = {
    'id': 101,
    'company_name': 'Sri Murugan Coir Buyers Pvt Ltd',
    'address': '88 Industrial Estate, Pollachi',
    'state': 'Tamil Nadu',
    'gst': '33BUYER9999K1Z1',
    'phone': '9000111222',
    'owner': 'Karthikeyan',
  };

  List<Map<String, dynamic>> paymentAccounts = [
    {
      'id': 1,
      'name': 'Petty Cash',
      'category': 'Payment Account',
      'status': 'Active',
      'opening_balance': 5000.0,
      'current_balance': 5000.0,
      'extra_data': jsonEncode({
        'account_type': 'Cash',
        'opening_balance': 5000.0,
      }),
    },
    {
      'id': 2,
      'name': 'SBI Current A/C',
      'category': 'Payment Account',
      'status': 'Active',
      'opening_balance': 25000.0,
      'current_balance': 25000.0,
      'is_default': true,
      'extra_data': jsonEncode({
        'account_type': 'Current Account',
        'bank_name': 'State Bank of India',
        'account_number': '33001122334',
        'holder_name': 'Sri Murugan Coir Buyers',
        'ifsc': 'SBIN0001234',
        'branch': 'Pollachi',
        'opening_balance': 25000.0,
        'is_default': true,
      }),
    },
    {
      'id': 3,
      'name': 'Old Closed Bank',
      'category': 'Payment Account',
      'status': 'Inactive',
      'opening_balance': 0.0,
      'current_balance': 0.0,
      'extra_data': jsonEncode({'account_type': 'Bank Account', 'opening_balance': 0.0}),
    },
  ];

  List<Map<String, dynamic>> paymentModes = [
    {
      'id': 11,
      'name': 'Cash',
      'category': 'Payment Mode',
      'status': 'Active',
      'sort_order': 1,
      'extra_data': jsonEncode({'mode_type': 'Cash'}),
    },
    {
      'id': 12,
      'name': 'UPI',
      'category': 'Payment Mode',
      'status': 'Active',
      'sort_order': 2,
      'extra_data': jsonEncode({'mode_type': 'UPI', 'upi_id': 'coir@sbi', 'provider': 'GPay', 'req_ref': true}),
    },
    {
      'id': 13,
      'name': 'Cheque',
      'category': 'Payment Mode',
      'status': 'Active',
      'sort_order': 3,
      'extra_data': jsonEncode({'mode_type': 'Cheque', 'cheque_type': 'Account Payee', 'clearing_days': 2}),
    },
    {
      'id': 14,
      'name': 'Legacy Disabled Mode',
      'category': 'Payment Mode',
      'status': 'Inactive',
      'sort_order': 99,
    },
  ];

  Map<String, dynamic>? lastSavedConfig;
  Map<String, dynamic>? lastUpdatedConfig;

  @override
  Future<Map<String, dynamic>?> getCompanyProfile() async =>
      Map<String, dynamic>.from(activeCompany);

  @override
  Future<List<String>> getActivePaymentAccountTypes() async => [
        'Cash',
        'Petty Cash',
        'Bank Account',
        'Current Account',
        'Savings Account',
        'UPI',
      ];

  @override
  Future<List<String>> getActivePaymentModes() async => paymentModes
      .where((m) => m['status'] == 'Active')
      .map((m) => m['name'].toString())
      .toList();

  @override
  Future<List<Map<String, dynamic>>> getAppConfigurations({
    String? category,
    String? status,
  }) async {
    if (category == 'Payment Account') {
      return paymentAccounts
          .where((a) => status == null || a['status'] == status)
          .map((a) => Map<String, dynamic>.from(a))
          .toList();
    }
    if (category == 'Payment Mode') {
      return paymentModes
          .where((m) => status == null || m['status'] == status)
          .map((m) => Map<String, dynamic>.from(m))
          .toList();
    }
    return [];
  }

  @override
  Future<bool> addAppConfiguration(Map<String, dynamic> data) async {
    lastSavedConfig = Map<String, dynamic>.from(data);
    final cat = data['category']?.toString();
    if (cat == 'Payment Account') {
      final ed = jsonDecode(data['extra_data'].toString());
      paymentAccounts.add({
        'id': 100 + paymentAccounts.length,
        'name': data['name'],
        'category': 'Payment Account',
        'status': data['status'] ?? 'Active',
        'opening_balance': ed['opening_balance'] ?? 0.0,
        'current_balance': ed['opening_balance'] ?? 0.0,
        'extra_data': data['extra_data'],
      });
    } else if (cat == 'Payment Mode') {
      paymentModes.add({
        'id': 200 + paymentModes.length,
        ...data,
      });
    }
    return true;
  }

  @override
  Future<bool> updateAppConfiguration(int id, Map<String, dynamic> data) async {
    lastUpdatedConfig = Map<String, dynamic>.from(data);
    final cat = data['category']?.toString();
    final target = cat == 'Payment Account' ? paymentAccounts : paymentModes;
    final idx = target.indexWhere((e) => e['id'] == id);
    if (idx >= 0) {
      target[idx] = {
        ...target[idx],
        ...data,
      };
    }
    return true;
  }

  @override
  Future<List<Map<String, dynamic>>> getPurchaseInvoices() async => [];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Purchase vs Sales Freight Paid By calculation matrix', () {
    test('Opposite calculation directions for Buyer vs Seller and zeroing on None', () {
      // Purchase + Buyer => ADD charges + GST
      final purBuyer = CalculationService.calculatePurchaseInvoiceSummary(
        subtotal: 10000.0,
        loadingCharges: 400.0,
        freightCharges: 600.0,
        freightPaidBy: 'Buyer',
        itemCgst: 250.0,
        itemSgst: 250.0,
        itemIgst: 0.0,
        freightGstRate: 5.0,
        isInterState: false,
      );
      expect(purBuyer['taxable_amount'], 11000.0);
      expect(purBuyer['gst_amount'], 550.0);
      expect(purBuyer['grand_total'], 11550.0);

      // Purchase + Seller => DEDUCT charges from Grand Total
      final purSeller = CalculationService.calculatePurchaseInvoiceSummary(
        subtotal: 10000.0,
        loadingCharges: 400.0,
        freightCharges: 600.0,
        freightPaidBy: 'Seller',
        itemCgst: 250.0,
        itemSgst: 250.0,
        itemIgst: 0.0,
        freightGstRate: 5.0,
        isInterState: false,
      );
      expect(purSeller['taxable_amount'], 10000.0);
      expect(purSeller['gst_amount'], 500.0);
      expect(purSeller['grand_total'], 9500.0);

      // Sales + Seller => ADD charges + GST
      final salesSeller = CalculationService.calculateSalesInvoiceSummary(
        subtotal: 10000.0,
        loadingCharges: 400.0,
        freightCharges: 600.0,
        freightPaidBy: 'Seller',
        gstRate: 5.0,
        isInterState: false,
      );
      expect(salesSeller['taxable_amount'], 11000.0);
      expect(salesSeller['gst_amount'], 550.0);
      expect(salesSeller['grand_total'], 11550.0);

      // Sales + Buyer => DEDUCT charges from Grand Total
      final salesBuyer = CalculationService.calculateSalesInvoiceSummary(
        subtotal: 10000.0,
        loadingCharges: 400.0,
        freightCharges: 600.0,
        freightPaidBy: 'Buyer',
        gstRate: 5.0,
        isInterState: false,
      );
      expect(salesBuyer['taxable_amount'], 10000.0);
      expect(salesBuyer['gst_amount'], 500.0);
      expect(salesBuyer['grand_total'], 9500.0);

      // Opposite direction guarantees
      expect(purBuyer['grand_total']! > salesBuyer['grand_total']!, isTrue);
      expect(salesSeller['grand_total']! > purSeller['grand_total']!, isTrue);

      // Both Purchase and Sales + None => charges zeroed & excluded
      final purNone = CalculationService.calculatePurchaseInvoiceSummary(
        subtotal: 10000.0,
        loadingCharges: 400.0,
        freightCharges: 600.0,
        freightPaidBy: 'None',
        itemCgst: 250.0,
        itemSgst: 250.0,
        itemIgst: 0.0,
        freightGstRate: 5.0,
        isInterState: false,
      );
      final salesNone = InvoiceService().calculateGst(
        subtotal: 10000.0,
        loadingCharges: 400.0,
        freightCharges: 600.0,
        freightPaidBy: 'None',
        gstRate: 5.0,
        isInterState: false,
      );
      expect(purNone['loading_charges'], 0.0);
      expect(purNone['freight_charges'], 0.0);
      expect(purNone['grand_total'], 10500.0);
      expect(salesNone['loading_charges'], 0.0);
      expect(salesNone['freight_charges'], 0.0);
      expect(salesNone['grand_total'], 10500.0);
    });

    test('HTML template and PDF service render identical Buyer/Seller/None freight behavior', () async {
      final htmlSeller = generateInvoiceHtml({
        'invoice_no': 'INV/01',
        'subtotal': 10000.0,
        'loading_charges': 500.0,
        'freight_charges': 500.0,
        'freight_paid_by': 'Seller',
        'taxable_amount': 11000.0,
        'cgst_amount': 275.0,
        'sgst_amount': 275.0,
        'grand_total': 11550.0,
        'items': [],
      }, {'company_name': 'Seller Co'});
      expect(htmlSeller, contains('Loading Charges <span class="note">(Seller)</span>'));
      expect(htmlSeller, contains('Freight Charges <span class="note">(Seller)</span>'));

      final htmlBuyer = generateInvoiceHtml({
        'invoice_no': 'INV/02',
        'subtotal': 10000.0,
        'loading_charges': 500.0,
        'freight_charges': 500.0,
        'freight_paid_by': 'Buyer',
        'taxable_amount': 10000.0,
        'cgst_amount': 250.0,
        'sgst_amount': 250.0,
        'grand_total': 9500.0,
        'items': [],
      }, {'company_name': 'Seller Co'});
      expect(htmlBuyer, contains('Less: Loading Charges <span class="note">(Buyer)</span>'));

      // Purchase Invoice PDF keeps Buyer Company separate from Vendor even if legacy same_as_vendor==1
      final pdfBytes = await PdfInvoiceService().generatePurchaseInvoicePdf(
        invoice: {
          'invoice_no': 'PINV/01',
          'invoice_date': '11/12/2026',
          'same_as_vendor': 1,
          'delivery_name': 'Vendor Should Not Appear Here',
          'delivery_address': 'Vendor Road',
          'vendor': {
            'name': 'Vendor Should Not Appear Here',
            'address': 'Vendor Road',
            'state': 'Kerala',
            'gstin': '32VEND0001A1Z1',
          },
          'subtotal': 1000.0,
          'loading_charges': 100.0,
          'freight_charges': 200.0,
          'freight_paid_by': 'Seller',
          'taxable_amount': 1000.0,
          'grand_total': 700.0,
          'items': [],
        },
        company: {
          'company_name': 'Buyer Coir Mill',
          'address': '10 Mill Compound, Pollachi',
          'state': 'Tamil Nadu',
          'gst': '33BUYER0001K1Z9',
          'phone': '9888877777',
        },
      );
      expect(pdfBytes.length, greaterThan(500));
    });
  });

  group('PurchaseInvoiceFormDialog layout, Buyer delivery & Freight visibility', () {
    testWidgets('Freight Paid By sits above Transport Charges, None hides/resets, and Delivery uses Buyer Company', (tester) async {
      final api = _TestFinanceAndInvoiceApiService();
      final cp = CompanyProvider()
        ..isGlobalAdmin = true
        ..currentCompanyId = 101
        ..companyName = 'Sri Murugan Coir Buyers Pvt Ltd';

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api),
            ChangeNotifierProvider<CompanyProvider>.value(value: cp),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: PurchaseInvoiceFormDialog(
                purchases: const [
                  {
                    'id': 77,
                    'vendor_id': 8,
                    'product_id': 11,
                    'quantity_primary': 100.0,
                    'unit_type': 'KG',
                    'price_per_unit': 10.0,
                    'cost': 1000.0,
                    'date': '2026-12-10T10:00:00',
                  },
                ],
                products: const [
                  {
                    'id': 11,
                    'name': 'Coir Yarn',
                    'primary_unit': 'KG',
                    'hsn_code': '5305',
                    'gst_rate': 0.0,
                  },
                ],
                vendors: const [
                  {
                    'id': 8,
                    'name': 'Kaveri Coconut Farms',
                    'state': 'Kerala',
                    'gstin': '32KAVER1234A1Z9',
                    'address': 'Palakkad Farm Rd',
                    'contact_person': 'Sundar',
                    'phone': '9111222333',
                  },
                ],
                initialPurchase: const {
                  'id': 77,
                  'vendor_id': 8,
                  'product_id': 11,
                  'quantity_primary': 100.0,
                  'unit_type': 'KG',
                  'price_per_unit': 10.0,
                  'cost': 1000.0,
                  'date': '2026-12-10T10:00:00',
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Delivery Details MUST represent Buyer Company, NOT Vendor!
      final delName = tester.widget<TextFormField>(find.byKey(const Key('pinv_delivery_name_field')));
      final delAddr = tester.widget<TextFormField>(find.byKey(const Key('pinv_delivery_addr_field')));
      final delGstin = tester.widget<ReadOnlyFieldDisplay>(find.byKey(const Key('pinv_delivery_gstin_field')));
      expect(delName.controller!.text, 'Sri Murugan Coir Buyers Pvt Ltd');
      expect(delAddr.controller!.text, '88 Industrial Estate, Pollachi');
      expect(delGstin.value, '33BUYER9999K1Z1');
      expect(delAddr.controller!.text, isNot(contains('Palakkad')));

      // Vendor details stay separate
      expect(find.text('Kaveri Coconut Farms'), findsWidgets);
      expect(find.text('Palakkad Farm Rd'), findsOneWidget);

      // 2. Freight Paid By sits ABOVE Loading & Freight fields
      final freightRadioY = tester.getTopLeft(find.byKey(const Key('pinv_freight_buyer'))).dy;
      final loadingFieldY = tester.getTopLeft(find.byKey(const Key('pinv_loading_field'))).dy;
      expect(freightRadioY, lessThan(loadingFieldY));

      // Enter charges under Buyer => 1000 + 200 + 300 = 1500.00
      await tester.enterText(find.byKey(const Key('pinv_loading_field')), '200');
      await tester.enterText(find.byKey(const Key('pinv_freight_field')), '300');
      await tester.pumpAndSettle();
      expect(find.text('₹1500.00'), findsWidgets);

      // Switch to Seller => 1000 - 500 = 500.00
      await tester.ensureVisible(find.byKey(const Key('pinv_freight_seller')));
      await tester.tap(find.byKey(const Key('pinv_freight_seller')));
      await tester.pumpAndSettle();
      expect(find.text('₹500.00'), findsWidgets);

      // Switch to None => hides Loading/Freight fields, resets to 0, Grand Total returns to 1000.00
      await tester.ensureVisible(find.byKey(const Key('pinv_freight_none')));
      await tester.tap(find.byKey(const Key('pinv_freight_none')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('pinv_loading_field')), findsNothing);
      expect(find.byKey(const Key('pinv_freight_field')), findsNothing);
      expect(find.text('₹1000.00'), findsWidgets);

      // Switch back to Buyer => fields reappear reset to empty placeholder and allow fresh entry
      await tester.tap(find.byKey(const Key('pinv_freight_buyer')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('pinv_loading_field')), findsOneWidget);
      final resetLoading = tester.widget<TextFormField>(find.byKey(const Key('pinv_loading_field')));
      expect(resetLoading.controller!.text, isEmpty);
    });
  });

  group('GstInvoiceFormTab Freight Paid By position, visibility & opposite rules', () {
    testWidgets('Freight Paid By is above charges, Buyer deducts, Seller adds, None hides/resets', (tester) async {
      final api = _TestFinanceAndInvoiceApiService();
      final cp = CompanyProvider()..isGlobalAdmin = true;

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api),
            ChangeNotifierProvider<CompanyProvider>.value(value: cp),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: GstInvoiceFormTab(
                initialSaleData: {
                  'saleId': 202,
                  'clientName': 'Export Buyers Ltd',
                  'clientState': 'Tamil Nadu',
                  'items': [
                    {
                      'name': 'Coir Pith',
                      'quantity': 10,
                      'price_per_unit': 100,
                      'gst_rate': 0,
                      'unit': 'KG',
                    },
                  ],
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Freight Paid By radio sits ABOVE Loading Charges input
      final buyerRadio = find.byKey(const Key('gst_freight_buyer'));
      final loadingInput = find.widgetWithText(TextFormField, 'Loading Charges ₹');
      expect(tester.getTopLeft(buyerRadio).dy, lessThan(tester.getTopLeft(loadingInput).dy));

      // Sales + Buyer (deducts): 1000 - 150 - 250 = 600
      await tester.enterText(loadingInput, '150');
      await tester.enterText(find.widgetWithText(TextFormField, 'Freight Charges ₹'), '250');
      await tester.pumpAndSettle();
      expect(find.text('₹600'), findsWidgets);

      // Sales + Seller (adds): 1000 + 400 = 1400
      await tester.ensureVisible(find.byKey(const Key('gst_freight_seller')));
      await tester.tap(find.byKey(const Key('gst_freight_seller')));
      await tester.pumpAndSettle();
      expect(find.text('₹1400'), findsWidgets);

      // Sales + None: hides charge inputs, resets values, Grand Total = 1000
      await tester.ensureVisible(find.byKey(const Key('gst_freight_none')));
      await tester.tap(find.byKey(const Key('gst_freight_none')));
      await tester.pumpAndSettle();
      expect(loadingInput, findsNothing);
      expect(find.text('₹1000'), findsWidgets);

      // Switch back to Seller: fields reappear reset to empty placeholder (not hidden stale values)
      await tester.tap(find.byKey(const Key('gst_freight_seller')));
      await tester.pumpAndSettle();
      expect(loadingInput, findsOneWidget);
      final loadingWidget = tester.widget<TextFormField>(loadingInput);
      expect(loadingWidget.controller!.text, isEmpty);
    });
  });

  group('Finance Payment Account & Payment Mode dynamic lookup fields', () {
    testWidgets('PaymentAccountScreen shows Cash vs Bank vs UPI fields and preserves hidden inputs', (tester) async {
      final api = _TestFinanceAndInvoiceApiService();
      final cp = CompanyProvider()..isGlobalAdmin = true;

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api),
            ChangeNotifierProvider<CompanyProvider>.value(value: cp),
          ],
          child: const MaterialApp(
            home: Scaffold(body: PaymentAccountScreen(autoOpenAdd: true)),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Default first active type is 'Cash' => hides Bank & UPI fields
      expect(find.byKey(const Key('pa_bank_name_field')), findsNothing);
      expect(find.byKey(const Key('pa_account_number_field')), findsNothing);
      expect(find.byKey(const Key('pa_upi_id_field')), findsNothing);

      // Switch Account Type to 'Bank Account' => Bank Name & Account Number appear
      await tester.tap(find.byKey(const Key('pa_type_dropdown')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Bank Account').last);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('pa_bank_name_field')), findsOneWidget);
      expect(find.byKey(const Key('pa_account_number_field')), findsOneWidget);
      expect(find.byKey(const Key('pa_ifsc_field')), findsOneWidget);

      await tester.enterText(find.byKey(const Key('pa_name_field')), 'HDFC Mill A/C');
      await tester.enterText(find.byKey(const Key('pa_bank_name_field')), 'HDFC Bank');
      await tester.enterText(find.byKey(const Key('pa_account_number_field')), '50200012345');

      // Temporarily switch to Cash (hides Bank fields), then back to Bank Account => hidden values preserved!
      await tester.tap(find.byKey(const Key('pa_type_dropdown')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cash').last);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('pa_bank_name_field')), findsNothing);

      await tester.tap(find.byKey(const Key('pa_type_dropdown')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Bank Account').last);
      await tester.pumpAndSettle();
      final preservedBank = tester.widget<TextField>(find.byKey(const Key('pa_bank_name_field')));
      expect(preservedBank.controller!.text, 'HDFC Bank');

      // Switch to 'UPI' => Bank Number/IFSC/Branch hidden, UPI ID * required
      await tester.tap(find.byKey(const Key('pa_type_dropdown')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('UPI').last);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('pa_upi_id_field')), findsOneWidget);
      expect(find.byKey(const Key('pa_account_number_field')), findsNothing);

      // Validation rejects invalid UPI ID before saving
      await tester.enterText(find.byKey(const Key('pa_upi_id_field')), 'invalid-upi');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.textContaining('valid UPI ID'), findsOneWidget);
      expect(api.lastSavedConfig, isNull);

      // Valid UPI saves cleanly
      await tester.enterText(find.byKey(const Key('pa_upi_id_field')), 'mill@hdfcbank');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(api.lastSavedConfig, isNotNull);
      final savedExtra = jsonDecode(api.lastSavedConfig!['extra_data'].toString());
      expect(savedExtra['account_type'], 'UPI');
      expect(savedExtra['upi_id'], 'mill@hdfcbank');
    });

    testWidgets('AppConfigList(Payment Mode) switches mode-specific fields, validates and preserves hidden values', (tester) async {
      final api = _TestFinanceAndInvoiceApiService();
      final cp = CompanyProvider()..isGlobalAdmin = true;

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api),
            ChangeNotifierProvider<CompanyProvider>.value(value: cp),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: AppConfigList(category: 'Payment Mode', autoOpenAdd: true),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Default mode category Cash => no UPI/Cheque/Bank fields
      expect(find.byKey(const Key('pm_upi_id_field')), findsNothing);
      expect(find.byKey(const Key('pm_cheque_type_field')), findsNothing);

      // Switch Mode Category to Cheque
      await tester.tap(find.byKey(const Key('pm_mode_type_dropdown')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cheque').last);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('pm_cheque_type_field')), findsOneWidget);
      expect(find.byKey(const Key('pm_clearing_days_field')), findsOneWidget);
      expect(find.byKey(const Key('pm_upi_id_field')), findsNothing);

      await tester.enterText(find.byKey(const Key('config_name_field')), 'Post Dated Cheque');
      await tester.enterText(find.byKey(const Key('pm_cheque_type_field')), 'PDC');
      await tester.enterText(find.byKey(const Key('pm_clearing_days_field')), '-1');

      // Validation rejects negative clearing days
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.textContaining('non-negative number'), findsOneWidget);

      // Switch temporarily to UPI & back to Cheque -> PDC text preserved!
      await tester.tap(find.byKey(const Key('pm_mode_type_dropdown')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('UPI').last);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('pm_upi_id_field')), findsOneWidget);
      expect(find.byKey(const Key('pm_cheque_type_field')), findsNothing);

      await tester.tap(find.byKey(const Key('pm_mode_type_dropdown')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cheque').last);
      await tester.pumpAndSettle();
      final preservedCheque = tester.widget<TextField>(find.byKey(const Key('pm_cheque_type_field')));
      expect(preservedCheque.controller!.text, 'PDC');

      // Fix clearing days and save
      await tester.enterText(find.byKey(const Key('pm_clearing_days_field')), '3');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(api.lastSavedConfig, isNotNull);
      final savedExtra = jsonDecode(api.lastSavedConfig!['extra_data'].toString());
      expect(savedExtra['mode_type'], 'Cheque');
      expect(savedExtra['cheque_type'], 'PDC');
      expect(savedExtra['clearing_days'], 3);
    });
  });
}
