import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/screens/purchase_invoice_screen.dart';
import 'package:frontend/services/api_service.dart';
import 'package:frontend/services/calculation_service.dart';
import 'package:frontend/services/pdf_invoice_service.dart';
import 'package:frontend/widgets/invoice_payment_dialog.dart';
import 'package:frontend/widgets/party_balance_summary_card.dart';

class _FakeOpeningBalApiService extends ApiService {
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
        {'id': 1, 'name': 'Cash Drawer', 'account_type': 'Cash'},
      ];
    }
    if (category == 'Payment Mode') {
      return [
        {'id': 1, 'name': 'Cash'},
      ];
    }
    return [];
  }

  @override
  Future<List<Map<String, dynamic>>> getProductSubTypes({int? typeId, bool forceRefresh = false}) async => [];

  @override
  Future<List<Map<String, dynamic>>> getPurchaseInvoices() async => [];

  @override
  Future<Map<String, dynamic>?> getEntityPeriodBalances(
    String entityType, {
    int? periodId,
    int? companyId,
    String? asOfDate,
  }) async {
    if (entityType == 'vendor') {
      return {
        'has_period': true,
        'period': {'id': 1, 'name': 'FY 2026-27'},
        'items': [
          {
            'entity_id': 1,
            'entity_name': 'Coir Husk Traders',
            'opening_balance': 20000.0,
            'opening_direction': 'credit',
            'opening_signed': 20000.0,
            'total_increases': 0.0,
            'total_decreases': 0.0,
            'closing_balance': 20000.0,
            'closing_direction': 'credit',
            'closing_signed': 20000.0,
          },
        ],
      };
    }
    if (entityType == 'client') {
      return {
        'has_period': true,
        'period': {'id': 1, 'name': 'FY 2026-27'},
        'items': [
          {
            'entity_id': 22,
            'entity_name': 'Green Earth Exports',
            'opening_balance': 10000.0,
            'opening_direction': 'debit',
            'opening_signed': 10000.0,
            'opening_settled': 0.0,
            'opening_remaining': 10000.0,
            'total_increases': 5000.0,
            'total_decreases': 0.0,
            'closing_balance': 15000.0,
            'closing_direction': 'debit',
            'closing_signed': 15000.0,
          },
        ],
      };
    }
    return null;
  }

  Map<String, dynamic>? lastGstPaymentPayload;

  @override
  Future<List<Map<String, dynamic>>> getGstInvoicePayments(int invoiceId) async => [];

  @override
  Future<Map<String, dynamic>> recordGstInvoicePayment(
    int invoiceId,
    Map<String, dynamic> payload, {
    String? idempotencyKey,
  }) async {
    lastGstPaymentPayload = Map<String, dynamic>.from(payload);
    return {'status': 'ok'};
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Invoice Party Opening Balance Summary', () {
    test('calculates Client and Vendor balances separately from Invoice Grand Total without double-counting', () {
      // 1. Client first invoice: Opening 10,000 Dr, Invoice 5,000, Paid 1,000 -> Closing 14,000 Dr
      final clientCreate = CalculationService.calculateInvoicePartyBalanceSummary(
        isPurchase: false,
        periodBalance: {
          'opening_balance': 10000.0,
          'opening_direction': 'debit',
          'opening_signed': 10000.0,
          'total_increases': 0.0,
          'total_decreases': 0.0,
        },
        currentInvoiceTotal: 5000.0,
        currentInvoicePaid: 1000.0,
        currentInvoiceDiscount: 0.0,
        periodName: 'FY 2026-27',
      );
      expect(clientCreate['opening_balance'], 10000.0);
      expect(clientCreate['opening_direction_code'], 'Dr');
      expect(clientCreate['current_invoice_total'], 5000.0);
      expect(clientCreate['current_invoice_payments'], 1000.0);
      expect(clientCreate['closing_balance'], 14000.0);
      expect(clientCreate['closing_direction_code'], 'Dr');

      // 2. Edit mode after saved invoice is included in total_increases/decreases -> no double counting!
      final clientEdit = CalculationService.calculateInvoicePartyBalanceSummary(
        isPurchase: false,
        periodBalance: {
          'opening_balance': 10000.0,
          'opening_direction': 'debit',
          'opening_signed': 10000.0,
          'total_increases': 5000.0,
          'total_decreases': 1000.0,
        },
        currentInvoiceTotal: 6500.0,
        currentInvoicePaid: 1000.0,
        isEditMode: true,
        savedInvoiceTotal: 5000.0,
        savedInvoicePaid: 1000.0,
      );
      expect(clientEdit['other_invoices_total'], 0.0);
      expect(clientEdit['other_payments_total'], 0.0);
      expect(clientEdit['closing_balance'], 15500.0);

      // 3. Vendor first invoice: Opening 20,000 Cr + Invoice 8,000 - Paid 2,000 -> Closing 26,000 Cr
      final vendorCreate = CalculationService.calculateInvoicePartyBalanceSummary(
        isPurchase: true,
        periodBalance: {
          'opening_balance': 20000.0,
          'opening_direction': 'credit',
          'opening_signed': 20000.0,
          'total_increases': 0.0,
          'total_decreases': 0.0,
        },
        currentInvoiceTotal: 8000.0,
        currentInvoicePaid: 2000.0,
        periodName: 'FY 2026-27',
      );
      expect(vendorCreate['opening_balance'], 20000.0);
      expect(vendorCreate['opening_direction_code'], 'Cr');
      expect(vendorCreate['closing_balance'], 26000.0);
      expect(vendorCreate['closing_direction_code'], 'Cr');
    });

    testWidgets('PurchaseInvoiceFormDialog shows opening & total payable summary without adding to Grand Total', (tester) async {
      final api = _FakeOpeningBalApiService();
      final companyProvider = CompanyProvider();

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api),
            ChangeNotifierProvider<CompanyProvider>.value(value: companyProvider),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 900,
                height: 750,
                child: PurchaseInvoiceFormDialog(
                  purchases: const [],
                products: const [
                  {
                    'id': 10,
                    'name': 'Raw Coconut Husk',
                    'primary_unit': 'KG',
                    'conversion_factor': 1.0,
                    'gst_rate': 0.0,
                  },
                ],
                vendors: const [
                  {
                    'id': 1,
                    'name': 'Coir Husk Traders',
                    'state': 'Tamil Nadu',
                    'address': 'Salem',
                  },
                ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Select Vendor #1 (Opening 20,000 Cr)
      await tester.ensureVisible(find.byKey(const Key('pinv_vendor_dropdown')));
      await tester.tap(find.byKey(const Key('pinv_vendor_dropdown')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Coir Husk Traders').last);
      await tester.pumpAndSettle();

      // Select Product #10 and enter qty 100 @ 50 -> Grand Total = 5,000
      await tester.ensureVisible(find.byKey(const Key('pinv_item_0_product')));
      await tester.tap(find.byKey(const Key('pinv_item_0_product')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Raw Coconut Husk').last);
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('pinv_item_0_pri_qty')));
      await tester.enterText(find.byKey(const Key('pinv_item_0_pri_qty')), '100');
      await tester.ensureVisible(find.byKey(const Key('pinv_item_0_pri_price')));
      await tester.enterText(find.byKey(const Key('pinv_item_0_pri_price')), '50');
      await tester.pumpAndSettle();

      // Invoice Grand Total remains 5,000.00 (NOT 25,000.00!)
      final grandText = tester.widget<Text>(find.byKey(const Key('pinv_grand_total_text'))).data;
      expect(grandText, contains('5000.00'));

      // Vendor Details shows PartyBalanceSummaryCard with Opening 20,000 + Invoice 5,000 = Total Payable 25,000
      expect(find.byKey(const Key('pinv_vendor_period_balance_banner')), findsOneWidget);
      expect(find.byType(PartyBalanceSummaryCard), findsOneWidget);
      expect(find.text('Previous Period Opening Balance'), findsOneWidget);
      expect(find.text('Total Outstanding / Payable'), findsOneWidget);
      expect(find.textContaining('20000'), findsWidgets);
      expect(find.textContaining('25000'), findsWidgets);
    });

    test('PdfInvoiceService generates valid PDFs with Account Balance Summary for Sales and Purchase', () async {
      final pbVendor = CalculationService.calculateInvoicePartyBalanceSummary(
        isPurchase: true,
        periodBalance: {'opening_balance': 20000.0, 'opening_direction': 'credit', 'opening_signed': 20000.0},
        currentInvoiceTotal: 5000.0,
        currentInvoicePaid: 1000.0,
        periodName: 'FY 2026-27',
      );
      final Uint8List pBytes = await PdfInvoiceService().generatePurchaseInvoicePdf(
        invoice: {
          'invoice_no': 'PINV-PDF-1',
          'invoice_date': '15/04/2026',
          'vendor_name': 'Coir Husk Traders',
          'subtotal': 5000.0,
          'taxable_amount': 5000.0,
          'grand_total': 5000.0,
          'paid_amount': 1000.0,
          'balance_amount': 4000.0,
          'period_balance': pbVendor,
          'items': [
            {'description': 'Raw Husk', 'primary_qty': 500, 'primary_unit': 'KG', 'price_per_primary': 10.0, 'amount': 5000.0},
          ],
        },
        company: {'company_name': 'SS Coir Mill', 'state': 'Tamil Nadu'},
      );
      expect(pBytes.length, greaterThan(1000));
      expect(String.fromCharCodes(pBytes.take(4)), '%PDF');

      final pbClient = CalculationService.calculateInvoicePartyBalanceSummary(
        isPurchase: false,
        periodBalance: {'opening_balance': 10000.0, 'opening_direction': 'debit', 'opening_signed': 10000.0},
        currentInvoiceTotal: 5000.0,
        currentInvoicePaid: 2000.0,
        periodName: 'FY 2026-27',
      );
      final Uint8List sBytes = await PdfInvoiceService().generateGstInvoicePdf(
        invoice: {
          'invoice_no': 'GINV-PDF-1',
          'date': '15/04/2026',
          'customer_name': 'Green Earth Exports',
          'customer': {'name_board': 'Green Earth Exports', 'state': 'Tamil Nadu'},
          'subtotal': 5000.0,
          'taxable_amount': 5000.0,
          'grand_total': 5000.0,
          'paid_amount': 2000.0,
          'balance_amount': 3000.0,
          'period_balance': pbClient,
          'items': [
            {'description': 'Coir Pith', 'qty': 100, 'rate': 50.0, 'amount': 5000.0},
          ],
        },
        company: {'company_name': 'SS Coir Mill', 'state': 'Tamil Nadu'},
      );
      expect(sBytes.length, greaterThan(1000));
      expect(String.fromCharCodes(sBytes.take(4)), '%PDF');
    });

    test('allocatePaymentAcrossOpeningAndInvoice splits combined payment and discount FIFO in exact paise', () {
      // Case 1: Opening Remaining = 10,000, Invoice Remaining = 5,000, Combined Pay = 12,500
      final alloc = CalculationService.allocatePaymentAcrossOpeningAndInvoice(
        openingRemaining: 10000.0,
        invoiceRemaining: 5000.0,
        paymentAmount: 12500.0,
        discountAmount: 500.0,
        includeOpeningBalance: true,
        allocationOrder: 'opening_first',
      );
      expect(alloc['opening_paid'], 10000.0);
      expect(alloc['opening_discount'], 0.0);
      expect(alloc['invoice_paid'], 2500.0);
      expect(alloc['invoice_discount'], 500.0);
      expect(alloc['remaining_opening'], 0.0);
      expect(alloc['remaining_invoice'], 2000.0);
      expect(alloc['remaining_total'], 2000.0);

      // Case 2: Discount-only or Cash+Discount settling part of Opening Due (4,000 + 1,000 on 10,000 Opening)
      final allocOpenOnly = CalculationService.allocatePaymentAcrossOpeningAndInvoice(
        openingRemaining: 10000.0,
        invoiceRemaining: 5000.0,
        paymentAmount: 4000.0,
        discountAmount: 1000.0,
        includeOpeningBalance: true,
        allocationOrder: 'opening_first',
      );
      expect(allocOpenOnly['opening_paid'], 4000.0);
      expect(allocOpenOnly['opening_discount'], 1000.0);
      expect(allocOpenOnly['invoice_paid'], 0.0);
      expect(allocOpenOnly['remaining_opening'], 5000.0);
      expect(allocOpenOnly['remaining_invoice'], 5000.0);
      expect(allocOpenOnly['remaining_total'], 10000.0);
    });

    testWidgets('InvoicePaymentDialog settles both Opening Balance and Current Invoice with FIFO preview', (tester) async {
      final api = _FakeOpeningBalApiService();
      final companyProvider = CompanyProvider();
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api),
            ChangeNotifierProvider<CompanyProvider>.value(value: companyProvider),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: InvoicePaymentDialog(
                isPurchase: false,
                invoice: const {
                  'id': 501,
                  'invoice_no': 'GINV-OB-501',
                  'date': '20/04/2026',
                  'customer_name': 'Green Earth Exports',
                  'grand_total': 5000.0,
                  'paid_amount': 0.0,
                  'discount': 0.0,
                  'balance_amount': 5000.0,
                  'status': 'Unpaid',
                  'period_balance': {
                    'period_name': 'FY 2026-27',
                    'opening_balance': 10000.0,
                    'opening_settled': 0.0,
                    'opening_remaining': 10000.0,
                    'closing_balance': 15000.0,
                    'closing_direction': 'debit',
                  },
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Shows Include Opening Balance toggle (enabled by default) & Combined Total = 15,000
      final chkFinder = find.byKey(const Key('inv_pay_include_opening_chk'));
      expect(chkFinder, findsOneWidget);
      expect(tester.widget<CheckboxListTile>(chkFinder).value, isTrue);
      expect(find.textContaining('15000.00'), findsWidgets);

      // Enter combined payment of 12,000 (10,000 Opening + 2,000 Invoice)
      await tester.ensureVisible(find.byKey(const Key('inv_pay_amount_field')));
      await tester.enterText(find.byKey(const Key('inv_pay_amount_field')), '12000');
      await tester.pumpAndSettle();

      // Live preview displays 10,000 Opening + 2,000 Invoice and 3,000 Remaining Total
      expect(find.byKey(const Key('inv_pay_allocation_preview')), findsOneWidget);
      expect(find.textContaining('10000.00'), findsWidgets);
      expect(find.textContaining('2000.00'), findsWidgets);
      expect(find.textContaining('3000.00'), findsWidgets);

      // Select Payment Account & submit
      await tester.ensureVisible(find.byKey(const Key('inv_pay_account_dropdown')));
      await tester.tap(find.byKey(const Key('inv_pay_account_dropdown')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cash Drawer').last);
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('inv_pay_submit_btn')));
      await tester.tap(find.byKey(const Key('inv_pay_submit_btn')));
      await tester.pumpAndSettle();

      expect(api.lastGstPaymentPayload, isNotNull);
      expect(api.lastGstPaymentPayload!['amount'], 12000.0);
      expect(api.lastGstPaymentPayload!['include_opening_balance'], isTrue);
      expect(api.lastGstPaymentPayload!['allocation_order'], 'opening_first');
    });
  });
}
