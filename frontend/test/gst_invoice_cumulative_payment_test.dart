import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/services/invoice_service.dart';

void main() {
  group('GST Invoice Cumulative Split Payment Calculation', () {
    const double originalGrandTotal = 10000.0;
    final Map<String, dynamic> saleOrder = {
      'id': 42,
      'total_amount': originalGrandTotal,
      'paid_amount': 0.0,
      'discount': 0.0,
      'payment_status': 'Unpaid',
    };

    test('5-step split payments (2000, 3000, 1000, 2000, 2000) maintain Grand Total 10,000 and accurate cumulative totals', () {
      final List<Map<String, dynamic>> gstInvoices = [];

      // Before 1st GST Invoice (Unpaid)
      var summary = InvoiceService.summarizeSalesOrderPayments(
        saleOrder: saleOrder,
        gstInvoices: gstInvoices,
      );
      expect(summary['cumulativePaid'], 0.0);
      expect(summary['originalGrandTotal'], 10000.0);
      expect(summary['remainingBalance'], 10000.0);
      expect(summary['status'], 'Unpaid');

      // 1st GST Invoice: ₹2,000
      gstInvoices.add({
        'id': 1,
        'sale_id': 42,
        'invoice_no': 'INV/2612/0001',
        'grand_total': 10000.0,
        'paid_amount': 2000.0,
        'discount': 0.0,
        'balance_amount': 8000.0,
        'status': 'Partial',
      });
      summary = InvoiceService.summarizeSalesOrderPayments(
        saleOrder: saleOrder,
        gstInvoices: gstInvoices,
      );
      expect(summary['cumulativePaid'], 2000.0);
      expect(summary['originalGrandTotal'], 10000.0);
      expect(summary['remainingBalance'], 8000.0);
      expect(summary['status'], 'Partial');

      // 2nd GST Invoice: ₹3,000 -> Cumulative ₹5,000, Remaining ₹5,000
      gstInvoices.add({
        'id': 2,
        'sale_id': 42,
        'invoice_no': 'INV/2612/0002',
        'grand_total': 10000.0,
        'paid_amount': 3000.0,
        'discount': 0.0,
        'balance_amount': 5000.0,
        'status': 'Partial',
      });
      summary = InvoiceService.summarizeSalesOrderPayments(
        saleOrder: saleOrder,
        gstInvoices: gstInvoices,
      );
      expect(summary['cumulativePaid'], 5000.0);
      expect(summary['originalGrandTotal'], 10000.0);
      expect(summary['remainingBalance'], 5000.0);
      expect(summary['status'], 'Partial');

      // 3rd GST Invoice: ₹1,000 -> Cumulative ₹6,000, Remaining ₹4,000
      gstInvoices.add({
        'id': 3,
        'sale_id': 42,
        'invoice_no': 'INV/2612/0003',
        'grand_total': 10000.0,
        'paid_amount': 1000.0,
        'discount': 0.0,
        'balance_amount': 4000.0,
        'status': 'Partial',
      });
      summary = InvoiceService.summarizeSalesOrderPayments(
        saleOrder: saleOrder,
        gstInvoices: gstInvoices,
      );
      expect(summary['cumulativePaid'], 6000.0);
      expect(summary['originalGrandTotal'], 10000.0);
      expect(summary['remainingBalance'], 4000.0);
      expect(summary['status'], 'Partial');

      // 4th GST Invoice: ₹2,000 -> Cumulative ₹8,000, Remaining ₹2,000
      gstInvoices.add({
        'id': 4,
        'sale_id': 42,
        'invoice_no': 'INV/2612/0004',
        'grand_total': 10000.0,
        'paid_amount': 2000.0,
        'discount': 0.0,
        'balance_amount': 2000.0,
        'status': 'Partial',
      });
      summary = InvoiceService.summarizeSalesOrderPayments(
        saleOrder: saleOrder,
        gstInvoices: gstInvoices,
      );
      expect(summary['cumulativePaid'], 8000.0);
      expect(summary['originalGrandTotal'], 10000.0);
      expect(summary['remainingBalance'], 2000.0);
      expect(summary['status'], 'Partial');

      // 5th (Final) GST Invoice: ₹2,000 -> Cumulative ₹10,000, Remaining ₹0, Paid
      gstInvoices.add({
        'id': 5,
        'sale_id': 42,
        'invoice_no': 'INV/2612/0005',
        'grand_total': 10000.0,
        'paid_amount': 2000.0,
        'discount': 0.0,
        'balance_amount': 0.0,
        'status': 'Paid',
      });
      summary = InvoiceService.summarizeSalesOrderPayments(
        saleOrder: saleOrder,
        gstInvoices: gstInvoices,
      );
      expect(summary['cumulativePaid'], 10000.0);
      expect(summary['originalGrandTotal'], 10000.0);
      expect(summary['remainingBalance'], 0.0);
      expect(summary['status'], 'Paid');
    });

    test('Unpaid order ignores stale paid_amount when no GST invoices exist', () {
      final staleUnpaidOrder = {
        'id': 99,
        'total_amount': 5000.0,
        'paid_amount': 500.0,
        'discount': 50.0,
        'payment_status': 'Unpaid',
      };
      final summary = InvoiceService.summarizeSalesOrderPayments(
        saleOrder: staleUnpaidOrder,
        gstInvoices: const [],
      );
      expect(summary['cumulativePaid'], 0.0);
      expect(summary['discount'], 0.0);
      expect(summary['remainingBalance'], 5000.0);
      expect(summary['status'], 'Unpaid');
    });

    test('Excludes Cancelled, Void, Reversed, Deleted payments and isolates other sale_id records', () {
      final gstInvoices = [
        {'id': 10, 'sale_id': 42, 'grand_total': 10000.0, 'paid_amount': 2000.0, 'discount': 0.0, 'status': 'Partial'},
        {'id': 11, 'sale_id': 42, 'grand_total': 10000.0, 'paid_amount': 3000.0, 'discount': 0.0, 'status': 'Cancelled'},
        {'id': 12, 'sale_id': 42, 'grand_total': 10000.0, 'paid_amount': 1500.0, 'discount': 0.0, 'status': 'Void'},
        {'id': 13, 'sale_id': 42, 'grand_total': 10000.0, 'paid_amount': 1000.0, 'discount': 0.0, 'status': 'Reversed'},
        {'id': 14, 'sale_id': 42, 'grand_total': 10000.0, 'paid_amount': 1000.0, 'discount': 0.0, 'status': 'Partial'},
        {'id': 15, 'sale_id': 999, 'grand_total': 10000.0, 'paid_amount': 7000.0, 'discount': 0.0, 'status': 'Partial'},
      ];

      final summary = InvoiceService.summarizeSalesOrderPayments(
        saleOrder: saleOrder,
        gstInvoices: gstInvoices,
      );
      expect(summary['cumulativePaid'], 3000.0);
      expect(summary['remainingBalance'], 7000.0);
      expect(summary['status'], 'Partial');
    });

    test('Fixed discount and Company freight are not double-counted across multiple split invoices', () {
      final gstInvoices = [
        {
          'id': 21,
          'sale_id': 42,
          'grand_total': 10000.0,
          'paid_amount': 2000.0,
          'discount': 500.0,
          'freight_paid_by': 'Company',
          'freight_charges': 300.0,
          'status': 'Partial',
        },
        {
          'id': 22,
          'sale_id': 42,
          'grand_total': 10000.0,
          'paid_amount': 3000.0,
          'discount': 500.0,
          'freight_paid_by': 'Company',
          'freight_charges': 300.0,
          'status': 'Partial',
        },
        {
          'id': 23,
          'sale_id': 42,
          'grand_total': 10000.0,
          'paid_amount': 1000.0,
          'discount': 500.0,
          'freight_paid_by': 'Company',
          'freight_charges': 300.0,
          'status': 'Partial',
        },
      ];

      final summary = InvoiceService.summarizeSalesOrderPayments(
        saleOrder: saleOrder,
        gstInvoices: gstInvoices,
      );
      // Paid = 2000 + 3000 + 1000 = 6000; Discount = 500 (not 1500); Company Freight = 300 (not 900)
      expect(summary['cumulativePaid'], 6000.0);
      expect(summary['discount'], 500.0);
      expect(summary['companyFreight'], 300.0);
      expect(summary['originalGrandTotal'], 10000.0);
      expect(summary['remainingBalance'], 3200.0);
      expect(summary['status'], 'Partial');
    });
  });
}
