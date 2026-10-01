import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/services/pdf_invoice_service.dart';
import 'package:frontend/widgets/invoice_success_dialog.dart';

void main() {
  test('generateSalesInvoicePdf generates valid PDF bytes with proper %PDF header', () async {
    final inv = {
      'id': 101,
      'invoice_no': 'INV-0101',
      'date': '2026-09-24T10:30:00.000',
      'client_id': 1,
      'total_amount': 1500.0,
      'paid_amount': 500.0,
      'discount': 100.0,
      'payment_status': 'Partial',
      'additional_notes': 'Delivered in good condition',
      'items': [
        {
          'product_id': 1,
          'product': {'name': 'TMT Steel 12mm', 'hsn': '7214'},
          'quantity': 20.0,
          'unit_type': 'Nos',
          'price_per_unit': 75.0,
          'amount': 1500.0,
        },
        {
          'product_id': 2,
          'product': {'name': 'Binding Wire', 'hsn': '7217'},
          'quantity': 2.0,
          'unit_type': 'Kg',
          'price_per_unit': 50.0,
          'amount': 100.0,
        }
      ],
    };

    final client = {
      'id': 1,
      'company_name': 'Krishna Builders & Promoters',
      'contact_person': 'Ramesh Kumar',
      'phone': '9876543210',
      'email': 'krishna@example.com',
      'address': '45 Commercial Road, Coimbatore',
      'gstin': '33AABCK1234F1Z5',
      'state': 'Tamil Nadu',
    };

    final company = {
      'company_name': 'Sri Sakthi Murugan Steels',
      'address': 'Salem Main Road, Salem, Tamil Nadu',
      'phone': '9443322110',
      'email': 'ssms.salem@example.com',
      'gstin': '33SSMS1234P1Z8',
      'state': 'Tamil Nadu',
      'bank_details': 'HDFC Bank - A/C 50200012345678 - IFSC HDFC0001234',
    };

    final bytes = await PdfInvoiceService().generateSalesInvoicePdf(
      invoice: inv,
      client: client,
      company: company,
    );

    expect(bytes, isNotEmpty);
    // PDF signature check (%PDF-1.x)
    expect(bytes.sublist(0, 4), equals([0x25, 0x50, 0x44, 0x46]));
  });

  test('saveSalesInvoicePdf writes file without error', () async {
    final inv = {
      'id': 101,
      'invoice_no': 'INV-0101',
      'total_amount': 1500.0,
      'items': [],
    };
    final client = {'company_name': 'Test Client'};
    final company = {'company_name': 'Test Company'};

    try {
      final path = await PdfInvoiceService().saveSalesInvoicePdf(
        invoice: inv,
        client: client,
        company: company,
      );
      expect(path, isNotEmpty);
    } catch (e) {
      rethrow;
    }
  });

  test('generateGstInvoicePdf and saveGstInvoicePdf generate and save valid PDF', () async {
    final gstInv = {
      'invoice_no': 'GST/2609/0001',
      'date': '24/09/2026',
      'sale_id': 101,
      'subtotal': 5000.0,
      'taxable_amount': 5000.0,
      'gst_rate': 18.0,
      'cgst_amount': 450.0,
      'sgst_amount': 450.0,
      'igst_amount': 0.0,
      'grand_total': 5900.0,
      'round_off': 0.0,
      'weight': 100.0,
      'weight_adj': 5.0,
      'total_weight': 105.0,
      'vehicle_no': 'TN38AB1234',
      'customer': {
        'company_name': 'Salem Infra Pvt Ltd',
        'address': 'Salem Bypass',
        'gstin': '33AAAAA0000A1Z5',
        'phone': '9876543210',
      },
      'items': [
        {
          's_no': 1,
          'description': 'Steel Rods 10mm',
          'hsn': '7214',
          'qty': 100,
          'rate': 50.0,
          'amount': 5000.0,
        }
      ],
    };

    final company = {
      'company_name': 'Sri Sakthi Murugan Steels',
      'address': 'Salem Main Road',
      'phone': '9443322110',
      'gstin': '33SSMS1234P1Z8',
    };

    final bytes = await PdfInvoiceService().generateGstInvoicePdf(
      invoice: gstInv,
      company: company,
    );
    expect(bytes, isNotEmpty);
    expect(bytes.sublist(0, 4), equals([0x25, 0x50, 0x44, 0x46]));

    final savedPath = await PdfInvoiceService().saveGstInvoicePdf(
      invoice: gstInv,
      company: company,
    );
    expect(savedPath, isNotEmpty);
  });

  testWidgets('InvoiceSuccessDialog renders title, subtitle, and buttons', (WidgetTester tester) async {
    final inv = {
      'id': 42,
      'invoice_no': 'INV-0042',
      'total_amount': 2500.0,
      'items': [
        {'name': 'Cement 50kg', 'quantity': 5, 'price_per_unit': 500, 'amount': 2500}
      ],
    };
    final client = {'company_name': 'Star Construction'};
    final company = {'company_name': 'My Company'};

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: InvoiceSuccessDialog(
            invoice: inv,
            client: client,
            company: company,
          ),
        ),
      ),
    );

    expect(find.text('Invoice Generated'), findsOneWidget);
    expect(find.text('Invoice has been generated successfully.'), findsOneWidget);
    expect(find.text('Print Invoice'), findsOneWidget);
    expect(find.text('Save as PDF'), findsOneWidget);
    expect(find.text('Close'), findsOneWidget);
  });
}
