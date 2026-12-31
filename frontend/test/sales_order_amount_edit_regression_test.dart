import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/screens/sales_screen.dart';
import 'package:frontend/services/invoice_service.dart';

Widget _wrapEditDialog({
  required List<dynamic> clients,
  required List<dynamic> products,
  required Map<String, dynamic> invoice,
  required SalesOrderSaveCallback onSave,
}) {
  return MaterialApp(
    home: Scaffold(
      body: SalesOrderDialog(
        clients: clients,
        products: products,
        invoice: invoice,
        isRawMaterial: (_) => false,
        onSave: onSave,
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('InvoiceService.summarizeSalesOrderPayments (standalone & linked)', () {
    test('preserves paid_amount and recalculates balance when no GST invoice is linked', () {
      // Original: ₹340 with ₹200 already paid
      final saleBefore = {
        'id': 33,
        'total_amount': 340.0,
        'paid_amount': 200.0,
        'discount': 0.0,
        'payment_status': 'Partial',
      };
      var summary = InvoiceService.summarizeSalesOrderPayments(
        saleOrder: saleBefore,
        gstInvoices: const [],
      );
      expect(summary['cumulativePaid'], 200.0);
      expect(summary['originalGrandTotal'], 340.0);
      expect(summary['remainingBalance'], 140.0);
      expect(summary['status'], 'Partial');

      // Increasing amount to ₹350 keeps paid = ₹200 and updates outstanding = ₹150
      final saleIncreased = {
        ...saleBefore,
        'total_amount': 350.0,
      };
      summary = InvoiceService.summarizeSalesOrderPayments(
        saleOrder: saleIncreased,
        gstInvoices: const [],
      );
      expect(summary['cumulativePaid'], 200.0);
      expect(summary['remainingBalance'], 150.0);
      expect(summary['status'], 'Partial');

      // Reducing amount below paid (₹180 vs ₹200 paid) flags Overpaid cleanly
      final saleOverpaid = {
        ...saleBefore,
        'total_amount': 180.0,
      };
      summary = InvoiceService.summarizeSalesOrderPayments(
        saleOrder: saleOverpaid,
        gstInvoices: const [],
      );
      expect(summary['cumulativePaid'], 200.0);
      expect(summary['remainingBalance'], 0.0);
      expect(summary['overpaidAmount'], 20.0);
      expect(summary['status'], 'Overpaid');
    });
  });

  group('SalesOrderDialog Edit Mode preserves payments and excludes stale payment fields', () {
    final clients = [
      {'id': 17, 'company_name': 'Mohan'},
    ];
    final products = [
      {
        'id': 12,
        'name': 'Coir Fibre',
        'primary_unit': 'KG',
        'secondary_unit': null,
        'conversion_factor': 1.0,
        'default_selling_price': 340.0,
      },
    ];

    testWidgets(
      'displays Already Paid & live Outstanding, and submits edit payload without overwriting payments',
      (tester) async {
        Map<String, dynamic>? savedPayload;

        final existingOrder = {
          'id': 33,
          'client_id': 17,
          'date': '2026-12-26T10:00:00',
          'total_amount': 340.0,
          'paid_amount': 200.0,
          'discount': 0.0,
          'payment_status': 'Partial',
          'payment_account': 'Petty Cash',
          'payment_date': '2026-12-30',
          'additional_notes': '',
          'items': [
            {
              'product_id': 12,
              'quantity': 1.0,
              'unit_type': 'KG',
              'price_per_unit': 340.0,
              'amount': 340.0,
            },
          ],
        };

        await tester.pumpWidget(
          _wrapEditDialog(
            clients: clients,
            products: products,
            invoice: existingOrder,
            onSave: (payload) async {
              savedPayload = payload;
            },
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('so_already_paid_text')), findsOneWidget);
        expect(find.text('Already Paid: ₹200.00'), findsOneWidget);
        expect(find.text('Updated Outstanding: ₹140.00'), findsOneWidget);

        // Increase rate from 340 -> 350
        final priceField = find.byKey(const Key('so_item_0_price'));
        await tester.enterText(priceField, '350');
        await tester.pump();
        expect(find.text('Total: ₹350.00'), findsOneWidget);
        expect(find.text('Updated Outstanding: ₹150.00'), findsOneWidget);

        // Save edit
        final saveBtn = find.byKey(const Key('so_save_btn'));
        await tester.ensureVisible(saveBtn);
        await tester.pumpAndSettle();
        await tester.tap(saveBtn);
        await tester.pumpAndSettle();

        expect(savedPayload, isNotNull);
        expect(savedPayload!['total_amount'], 350.0);
        // Must NOT transmit stale payment fields from SalesOrderDialog
        expect(savedPayload!.containsKey('paid_amount'), isFalse);
        expect(savedPayload!.containsKey('payment_status'), isFalse);
        expect(savedPayload!.containsKey('payment_account'), isFalse);
        expect(savedPayload!.containsKey('payment_date'), isFalse);
      },
    );

    testWidgets(
      'shows Overpaid indicator when updated total is reduced below Already Paid',
      (tester) async {
        final existingOrder = {
          'id': 34,
          'client_id': 17,
          'date': '2026-12-26T10:00:00',
          'total_amount': 350.0,
          'paid_amount': 300.0,
          'discount': 0.0,
          'payment_status': 'Partial',
          'items': [
            {
              'product_id': 12,
              'quantity': 1.0,
              'unit_type': 'KG',
              'price_per_unit': 350.0,
              'amount': 350.0,
            },
          ],
        };

        await tester.pumpWidget(
          _wrapEditDialog(
            clients: clients,
            products: products,
            invoice: existingOrder,
            onSave: (_) async {},
          ),
        );
        await tester.pumpAndSettle();

        final priceField = find.byKey(const Key('so_item_0_price'));
        await tester.enterText(priceField, '250');
        await tester.pump();
        expect(find.text('Total: ₹250.00'), findsOneWidget);
        expect(find.text('Already Paid: ₹300.00'), findsOneWidget);
        expect(
          find.text('Overpaid by: ₹50.00 (Payments preserved)'),
          findsOneWidget,
        );
      },
    );
  });
}
