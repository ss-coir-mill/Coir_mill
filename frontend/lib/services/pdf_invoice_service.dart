import 'dart:convert';
import 'database_helper.dart';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:open_file/open_file.dart';
import 'package:printing/printing.dart';
import 'package:url_launcher/url_launcher.dart';
import 'api_service.dart';
import 'invoice_service.dart';
import 'calculation_service.dart';
import 'format_service.dart';

class PdfInvoiceService {
  static final PdfInvoiceService _instance = PdfInvoiceService._internal();
  factory PdfInvoiceService() => _instance;
  static DateTime? _parsePaymentSortDate(dynamic raw) {
    final s = (raw ?? '').toString().trim();
    if (s.isEmpty) return null;
    final iso = DateTime.tryParse(s);
    if (iso != null) return iso;
    final m = RegExp(r'^(\d{1,2})[-/](\d{1,2})[-/](\d{4})$').firstMatch(s);
    if (m != null) {
      final d = int.tryParse(m.group(1)!);
      final mo = int.tryParse(m.group(2)!);
      final y = int.tryParse(m.group(3)!);
      if (d != null && mo != null && y != null) return DateTime(y, mo, d);
    }
    return null;
  }

  static int _comparePaymentsAsc(Map<String, dynamic> a, Map<String, dynamic> b) {
    final da = _parsePaymentSortDate(a['payment_date'] ?? a['created_at']);
    final db = _parsePaymentSortDate(b['payment_date'] ?? b['created_at']);
    if (da != null && db != null) {
      final cmp = da.compareTo(db);
      if (cmp != 0) return cmp;
    } else {
      final sa = (a['payment_date'] ?? a['created_at'] ?? '').toString();
      final sb = (b['payment_date'] ?? b['created_at'] ?? '').toString();
      final cmp = sa.compareTo(sb);
      if (cmp != 0) return cmp;
    }
    final ia = (a['id'] is num) ? (a['id'] as num).toInt() : (int.tryParse(a['id']?.toString() ?? '') ?? 0);
    final ib = (b['id'] is num) ? (b['id'] as num).toInt() : (int.tryParse(b['id']?.toString() ?? '') ?? 0);
    return ia.compareTo(ib);
  }

  PdfInvoiceService._internal();

  final InvoiceService _invSvc = InvoiceService();

  /// Generate PDF bytes for a sales invoice
  Future<Uint8List> generateSalesInvoicePdf({
    required Map<String, dynamic> invoice,
    required Map<String, dynamic> client,
    required Map<String, dynamic> company,
  }) async {
    final pdf = pw.Document();

    final invoiceId = invoice['id'] ?? 0;
    final bool isPurchase =
        (invoice['invoice_type']?.toString().toUpperCase() ?? '') == 'PURCHASE';
    final invoiceNo =
        invoice['invoice_no'] ??
        '${isPurchase ? 'PUR' : 'INV'}-${invoiceId.toString().padLeft(4, '0')}';

    final String dateStr = FormatService.formatDate(invoice['date']);

    final items = (invoice['items'] as List?) ?? [];
    final double totalAmount =
        (invoice['total_amount'] as num?)?.toDouble() ?? 0.0;
    final double discount = (invoice['discount'] as num?)?.toDouble() ?? 0.0;
    final double paidAmount =
        (invoice['paid_amount'] as num?)?.toDouble() ?? 0.0;
    final double balance = CalculationService.calculatePendingBalance(
      totalAmount: totalAmount, 
      paidAmount: paidAmount, 
      discount: discount
    ).clamp(0.0, double.infinity);
    final String paymentStatus = (invoice['payment_status'] ?? 'Unpaid')
        .toString();
    final String notes = (invoice['additional_notes'] ?? '').toString();

    // Calculate subtotal from items if available
    double calculatedSubtotal = 0.0;
    for (var it in items) {
      final double q = (it['quantity'] as num?)?.toDouble() ?? 0.0;
      final double p = (it['price_per_unit'] as num?)?.toDouble() ?? 0.0;
      final double a = (it['amount'] as num?)?.toDouble() ?? (q * p);
      calculatedSubtotal += a;
    }
    if (calculatedSubtotal <= 0) {
      calculatedSubtotal = totalAmount; // totalAmount is already gross subtotal
    }

    final amountInWordsText = _invSvc.amountInWords(totalAmount);

    // Company info
    final companyName = (company['company_name'] ?? 'Company Name')
        .toString()
        .trim();
    final companyAddress = (company['address'] ?? '').toString().trim();
    final companyPhone = (company['phone'] ?? '').toString().trim();
    final companyEmail = (company['email'] ?? '').toString().trim();
    final companyGstin = (company['gstin'] ?? '').toString().trim();
    final companyState = (company['state'] ?? '').toString().trim();
    final bankDetails = (company['bank_details'] ?? '').toString().trim();

    // Client info
    final clientName = (client['company_name'] ?? client['name'] ?? 'Customer')
        .toString()
        .trim();
    final clientContact = (client['contact_person'] ?? '').toString().trim();
    final clientAddress = (client['address'] ?? '').toString().trim();
    final clientPhone = (client['phone'] ?? '').toString().trim();
    final clientEmail = (client['email'] ?? '').toString().trim();
    final clientGstin = (client['gstin'] ?? '').toString().trim();
    final clientState = (client['state'] ?? '').toString().trim();

    pdf.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(32),
        build: (pw.Context context) {
          return pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              // Header Section
              pw.Row(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Expanded(
                    flex: 6,
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text(
                          companyName.isNotEmpty
                              ? companyName
                              : 'BUSINESS INVOICE',
                          style: pw.TextStyle(
                            fontSize: 18,
                            fontWeight: pw.FontWeight.bold,
                            color: PdfColors.blue900,
                          ),
                        ),
                        if (companyAddress.isNotEmpty)
                          pw.Padding(
                            padding: const pw.EdgeInsets.only(top: 2),
                            child: pw.Text(
                              companyAddress,
                              style: const pw.TextStyle(
                                fontSize: 9,
                                color: PdfColors.grey800,
                              ),
                            ),
                          ),
                        pw.Row(
                          children: [
                            if (companyPhone.isNotEmpty)
                              pw.Text(
                                'Phone: $companyPhone  ',
                                style: const pw.TextStyle(
                                  fontSize: 9,
                                  color: PdfColors.grey800,
                                ),
                              ),
                            if (companyEmail.isNotEmpty)
                              pw.Text(
                                'Email: $companyEmail',
                                style: const pw.TextStyle(
                                  fontSize: 9,
                                  color: PdfColors.grey800,
                                ),
                              ),
                          ],
                        ),
                        if (companyGstin.isNotEmpty)
                          pw.Text(
                            'GSTIN: $companyGstin',
                            style: const pw.TextStyle(
                              fontSize: 9,
                              color: PdfColors.grey800,
                            ),
                          ),
                        if (companyState.isNotEmpty)
                          pw.Text(
                            'State: $companyState',
                            style: const pw.TextStyle(
                              fontSize: 9,
                              color: PdfColors.grey800,
                            ),
                          ),
                      ],
                    ),
                  ),
                  pw.Expanded(
                    flex: 4,
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.end,
                      children: [
                        pw.Container(
                          padding: const pw.EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: pw.BoxDecoration(
                            color: PdfColors.blue800,
                            borderRadius: pw.BorderRadius.circular(4),
                          ),
                          child: pw.Text(
                            isPurchase ? 'PURCHASE INVOICE' : 'SALES INVOICE',
                            style: pw.TextStyle(
                              fontSize: 14,
                              fontWeight: pw.FontWeight.bold,
                              color: PdfColors.white,
                            ),
                          ),
                        ),
                        pw.SizedBox(height: 6),
                        pw.Text(
                          'Invoice No: $invoiceNo',
                          style: pw.TextStyle(
                            fontWeight: pw.FontWeight.bold,
                            fontSize: 11,
                          ),
                        ),
                        pw.Text(
                          'Date: $dateStr',
                          style: const pw.TextStyle(fontSize: 10),
                        ),
                        pw.SizedBox(height: 4),
                        pw.Container(
                          padding: const pw.EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: pw.BoxDecoration(
                            color: paymentStatus.toLowerCase() == 'paid'
                                ? PdfColors.green50
                                : paymentStatus.toLowerCase() == 'partial'
                                ? PdfColors.orange50
                                : PdfColors.red50,
                            borderRadius: pw.BorderRadius.circular(3),
                            border: pw.Border.all(
                              color: paymentStatus.toLowerCase() == 'paid'
                                  ? PdfColors.green400
                                  : paymentStatus.toLowerCase() == 'partial'
                                  ? PdfColors.orange400
                                  : PdfColors.red400,
                            ),
                          ),
                          child: pw.Text(
                            'Status: ${paymentStatus.toUpperCase()}',
                            style: pw.TextStyle(
                              fontSize: 9,
                              fontWeight: pw.FontWeight.bold,
                              color: paymentStatus.toLowerCase() == 'paid'
                                  ? PdfColors.green800
                                  : paymentStatus.toLowerCase() == 'partial'
                                  ? PdfColors.orange800
                                  : PdfColors.red800,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              pw.SizedBox(height: 12),
              pw.Divider(color: PdfColors.grey400, thickness: 1),
              pw.SizedBox(height: 8),

              // Billed To Section
              pw.Container(
                padding: const pw.EdgeInsets.all(8),
                decoration: pw.BoxDecoration(
                  color: PdfColors.grey100,
                  borderRadius: pw.BorderRadius.circular(4),
                ),
                child: pw.Row(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Expanded(
                      child: pw.Column(
                        crossAxisAlignment: pw.CrossAxisAlignment.start,
                        children: [
                          pw.Text(
                            isPurchase ? 'VENDOR:' : 'BILLED TO:',
                            style: pw.TextStyle(
                              fontSize: 9,
                              fontWeight: pw.FontWeight.bold,
                              color: PdfColors.blue900,
                            ),
                          ),
                          pw.SizedBox(height: 2),
                          pw.Text(
                            clientName,
                            style: pw.TextStyle(
                              fontSize: 11,
                              fontWeight: pw.FontWeight.bold,
                            ),
                          ),
                          if (clientContact.isNotEmpty)
                            pw.Text(
                              'Attn: $clientContact',
                              style: const pw.TextStyle(fontSize: 9),
                            ),
                          if (clientAddress.isNotEmpty)
                            pw.Text(
                              clientAddress,
                              style: const pw.TextStyle(fontSize: 9),
                            ),
                          if (clientPhone.isNotEmpty)
                            pw.Text(
                              'Phone: $clientPhone',
                              style: const pw.TextStyle(fontSize: 9),
                            ),
                          if (clientEmail.isNotEmpty)
                            pw.Text(
                              'Email: $clientEmail',
                              style: const pw.TextStyle(fontSize: 9),
                            ),
                          if (clientGstin.isNotEmpty)
                            pw.Text(
                              'GSTIN: $clientGstin',
                              style: pw.TextStyle(
                                fontSize: 9,
                                fontWeight: pw.FontWeight.bold,
                              ),
                            ),
                          if (clientState.isNotEmpty)
                            pw.Text(
                              'State: $clientState',
                              style: const pw.TextStyle(fontSize: 9),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              pw.SizedBox(height: 14),

              // Items Table
              pw.Table(
                border: pw.TableBorder.all(
                  color: PdfColors.grey300,
                  width: 0.5,
                ),
                columnWidths: {
                  0: const pw.FixedColumnWidth(28),
                  1: const pw.FlexColumnWidth(4),
                  2: const pw.FlexColumnWidth(1.5),
                  3: const pw.FlexColumnWidth(2),
                  4: const pw.FlexColumnWidth(2),
                },
                children: [
                  // Table Header
                  pw.TableRow(
                    decoration: const pw.BoxDecoration(color: PdfColors.blue50),
                    children: [
                      _th('#', align: pw.TextAlign.center),
                      _th('Item Description'),
                      _th('Qty', align: pw.TextAlign.right),
                      _th('Unit Price', align: pw.TextAlign.right),
                      _th('Amount', align: pw.TextAlign.right),
                    ],
                  ),
                  // Table Rows
                  ...items.asMap().entries.map((entry) {
                    final idx = entry.key + 1;
                    final it = entry.value;
                    final prodName = CalculationService.formatProductDisplayName(
                      it['product']?['name'] ?? it['description'] ?? it['name'] ?? 'Item $idx',
                      product: it['product'],
                      item: it,
                    );
                    final unitType = (it['unit_type'] ?? '').toString();
                    final double q =
                        (it['quantity'] as num?)?.toDouble() ?? 0.0;
                    final double p =
                        (it['price_per_unit'] as num?)?.toDouble() ?? 0.0;
                    final double a =
                        (it['amount'] as num?)?.toDouble() ?? (q * p);

                    final secQty = it['secondary_quantity'];
                    final secUnit = (it['secondary_unit'] ?? '').toString().trim();
                    final secStr = (secQty != null && secQty.toString().trim().isNotEmpty)
                        ? '($secQty ${secUnit.isNotEmpty ? secUnit : ''})'.trim()
                        : '';

                    return pw.TableRow(
                      children: [
                        _td('$idx', align: pw.TextAlign.center),
                        _td(prodName),
                        _td(
                          '${_fmtQty(q)} ${unitType.isNotEmpty ? unitType : ''}${secStr.isNotEmpty ? ' $secStr' : ''}'.trim(),
                          align: pw.TextAlign.right,
                        ),
                        _td('${FormatService.pdfCurrencySymbol} ${_fmt(p)}', align: pw.TextAlign.right),
                        _td(
                          '${FormatService.pdfCurrencySymbol} ${_fmt(a)}',
                          align: pw.TextAlign.right,
                          isBold: true,
                        ),
                      ],
                    );
                  }),
                  if (items.isEmpty)
                    pw.TableRow(
                      children: [
                        _td('1', align: pw.TextAlign.center),
                        _td('Sale Goods / Services'),
                        _td('1', align: pw.TextAlign.right),
                        _td(
                          '${FormatService.pdfCurrencySymbol} ${_fmt(totalAmount)}',
                          align: pw.TextAlign.right,
                        ),
                        _td(
                          '${FormatService.pdfCurrencySymbol} ${_fmt(totalAmount)}',
                          align: pw.TextAlign.right,
                          isBold: true,
                        ),
                      ],
                    ),
                ],
              ),
              pw.SizedBox(height: 12),

              // Summary / Calculation Section
              pw.Row(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  // Left side: Words, Bank, Notes
                  pw.Expanded(
                    flex: 6,
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Container(
                          padding: const pw.EdgeInsets.all(6),
                          decoration: pw.BoxDecoration(
                            color: PdfColors.grey100,
                            borderRadius: pw.BorderRadius.circular(3),
                          ),
                          child: pw.Column(
                            crossAxisAlignment: pw.CrossAxisAlignment.start,
                            children: [
                              pw.Text(
                                'Amount in Words:',
                                style: pw.TextStyle(
                                  fontSize: 8,
                                  fontWeight: pw.FontWeight.bold,
                                  color: PdfColors.grey700,
                                ),
                              ),
                              pw.Text(
                                amountInWordsText,
                                style: pw.TextStyle(
                                  fontSize: 9,
                                  fontStyle: pw.FontStyle.italic,
                                  fontWeight: pw.FontWeight.bold,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (bankDetails.isNotEmpty) ...[
                          pw.SizedBox(height: 8),
                          pw.Text(
                            'Bank Details:',
                            style: pw.TextStyle(
                              fontSize: 8,
                              fontWeight: pw.FontWeight.bold,
                            ),
                          ),
                          pw.Text(
                            bankDetails,
                            style: const pw.TextStyle(fontSize: 8),
                          ),
                        ],
                        if (notes.isNotEmpty) ...[
                          pw.SizedBox(height: 8),
                          pw.Text(
                            'Notes / Terms:',
                            style: pw.TextStyle(
                              fontSize: 8,
                              fontWeight: pw.FontWeight.bold,
                            ),
                          ),
                          pw.Text(
                            notes,
                            style: const pw.TextStyle(
                              fontSize: 8,
                              color: PdfColors.grey800,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  pw.SizedBox(width: 16),
                  // Right side: Subtotal, Discount, Total, Paid, Balance
                  pw.Expanded(
                    flex: 4,
                    child: pw.Column(
                      children: [
                        _summaryRow(
                          'Subtotal',
                          '${FormatService.pdfCurrencySymbol} ${_fmt(calculatedSubtotal)}',
                        ),
                        if (discount > 0)
                          _summaryRow(
                            'Discount (-)',
                            '${FormatService.pdfCurrencySymbol} ${_fmt(discount)}',
                            color: PdfColors.red800,
                          ),
                        pw.Divider(color: PdfColors.grey400, thickness: 0.5),
                        pw.Container(
                          padding: const pw.EdgeInsets.symmetric(
                            vertical: 4,
                            horizontal: 6,
                          ),
                          decoration: pw.BoxDecoration(
                            color: PdfColors.blue50,
                            borderRadius: pw.BorderRadius.circular(3),
                            border: pw.Border.all(
                              color: PdfColors.blue300,
                              width: 0.5,
                            ),
                          ),
                          child: pw.Row(
                            mainAxisAlignment:
                                pw.MainAxisAlignment.spaceBetween,
                            children: [
                              pw.Text(
                                'Grand Total',
                                style: pw.TextStyle(
                                  fontSize: 11,
                                  fontWeight: pw.FontWeight.bold,
                                  color: PdfColors.blue900,
                                ),
                              ),
                              pw.Text(
                                '${FormatService.pdfCurrencySymbol} ${_fmt(totalAmount)}',
                                style: pw.TextStyle(
                                  fontSize: 12,
                                  fontWeight: pw.FontWeight.bold,
                                  color: PdfColors.blue900,
                                ),
                              ),
                            ],
                          ),
                        ),
                        pw.SizedBox(height: 4),
                        if (paidAmount > 0)
                          _summaryRow(
                            'Paid Amount',
                            '${FormatService.pdfCurrencySymbol} ${_fmt(paidAmount)}',
                            color: PdfColors.green800,
                          ),
                        if (balance > 0)
                          _summaryRow(
                            'Balance Due',
                            '${FormatService.pdfCurrencySymbol} ${_fmt(balance)}',
                            color: PdfColors.red800,
                            isBold: true,
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              pw.Spacer(),

              // Signatory & Footer
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(
                        'Terms & Conditions:',
                        style: pw.TextStyle(
                          fontSize: 8,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                      pw.Text(
                        '1. Goods once sold will not be taken back.',
                        style: const pw.TextStyle(
                          fontSize: 7,
                          color: PdfColors.grey700,
                        ),
                      ),
                      pw.Text(
                        '2. Subject to local jurisdiction.',
                        style: const pw.TextStyle(
                          fontSize: 7,
                          color: PdfColors.grey700,
                        ),
                      ),
                    ],
                  ),
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.center,
                    children: [
                      pw.Text(
                        'For $companyName',
                        style: pw.TextStyle(
                          fontSize: 9,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                      pw.SizedBox(height: 28),
                      pw.Container(
                        width: 120,
                        height: 0.5,
                        color: PdfColors.black,
                      ),
                      pw.SizedBox(height: 3),
                      pw.Text(
                        'Authorized Signatory',
                        style: const pw.TextStyle(fontSize: 8),
                      ),
                    ],
                  ),
                ],
              ),
              pw.SizedBox(height: 6),
              pw.Center(
                child: pw.Text(
                  'This is a computer generated invoice.',
                  style: const pw.TextStyle(
                    fontSize: 7,
                    color: PdfColors.grey600,
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );

    return pdf.save();
  }

  /// Print invoice using device print dialog
  Future<void> printSalesInvoice({
    required Map<String, dynamic> invoice,
    required Map<String, dynamic> client,
    required Map<String, dynamic> company,
  }) async {
    final bytes = await generateSalesInvoicePdf(
      invoice: invoice,
      client: client,
      company: company,
    );

    final invoiceId = invoice['id'] ?? 0;
    final bool isPurchase =
        (invoice['invoice_type']?.toString().toUpperCase() ?? '') == 'PURCHASE';
    final invoiceNo =
        invoice['invoice_no'] ??
        '${isPurchase ? 'PUR' : 'INV'}-${invoiceId.toString().padLeft(4, '0')}';
    final jobName = 'Invoice_${invoiceNo.replaceAll(RegExp(r'[^\w\-]'), '_')}';

    await Printing.layoutPdf(
      onLayout: (PdfPageFormat format) async => bytes,
      name: jobName,
    );
  }

  /// Save invoice PDF to storage and invoke native share/save sheet
  Future<String> saveSalesInvoicePdf({
    required Map<String, dynamic> invoice,
    required Map<String, dynamic> client,
    required Map<String, dynamic> company,
  }) async {
    final bytes = await generateSalesInvoicePdf(
      invoice: invoice,
      client: client,
      company: company,
    );

    final invoiceId = invoice['id'] ?? 0;
    final invoiceNo =
        (invoice['invoice_no'] ?? 'INV-${invoiceId.toString().padLeft(4, '0')}')
            .toString();
    final cleanInvoiceNo = invoiceNo.replaceAll(RegExp(r'[^\w\-]'), '_');
    return await savePdfBytes(
      bytes: bytes,
      baseFilename: 'Invoice_$cleanInvoiceNo',
    );
  }

  pw.Widget _buildPartyPeriodBalancePdfBox({
    required bool isPurchase,
    required Map<String, dynamic> periodBalance,
  }) {
    final String periodName = (periodBalance['period_name'] ?? '').toString().trim();
    final double openBal = (periodBalance['opening_balance'] as num?)?.toDouble() ?? 0.0;
    final double openSigned = (periodBalance['opening_signed'] as num?)?.toDouble() ?? 0.0;
    final String openCode = (periodBalance['opening_direction_code'] ??
            (periodBalance['opening_direction'] == 'credit' ? 'Cr' : 'Dr'))
        .toString();
    final double otherInv = (periodBalance['other_invoices_total'] as num?)?.toDouble() ?? 0.0;
    final double otherPay = (periodBalance['other_payments_total'] as num?)?.toDouble() ?? 0.0;
    final double curInv = (periodBalance['current_invoice_total'] as num?)?.toDouble() ?? 0.0;
    final double curPaid = (periodBalance['current_invoice_payments'] as num?)?.toDouble() ?? 0.0;
    final double closeBal = (periodBalance['closing_balance'] as num?)?.toDouble() ?? 0.0;
    final double closeSigned = (periodBalance['closing_signed'] as num?)?.toDouble() ?? 0.0;
    final String closeCode = (periodBalance['closing_direction_code'] ??
            (periodBalance['closing_direction'] == 'credit' ? 'Cr' : 'Dr'))
        .toString();
    final String closeLabel = (periodBalance['closing_direction_label'] ?? closeCode).toString().trim();
    final sym = FormatService.pdfCurrencySymbol;

    final String openText = openSigned < -0.005
        ? '-$sym ${_fmt(openBal)} ($openCode)'
        : '$sym ${_fmt(openBal)} $openCode';
    final String closeText = closeSigned < -0.005
        ? '$sym ${_fmt(closeBal)} $closeLabel'
        : '$sym ${_fmt(closeBal)} $closeCode';

    final PdfColor accentBg = isPurchase ? PdfColors.teal50 : PdfColors.blue50;
    final PdfColor accentBorder = isPurchase ? PdfColors.teal300 : PdfColors.blue300;
    final PdfColor accentText = isPurchase ? PdfColors.teal900 : PdfColors.blue900;

    return pw.Container(
      margin: const pw.EdgeInsets.only(top: 6),
      padding: const pw.EdgeInsets.all(6),
      decoration: pw.BoxDecoration(
        color: accentBg,
        borderRadius: pw.BorderRadius.circular(3),
        border: pw.Border.all(color: accentBorder, width: 0.6),
      ),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(
            'Account Balance Summary${periodName.isNotEmpty ? ' ($periodName)' : ''}',
            style: pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold, color: accentText),
          ),
          pw.SizedBox(height: 3),
          _summaryRow('Previous Period Opening Balance', openText),
          if (otherInv > 0.005)
            _summaryRow(
              isPurchase ? 'Prior Period Purchases' : 'Prior Period Sales',
              '+ $sym ${_fmt(otherInv)}',
            ),
          if (otherPay > 0.005)
            _summaryRow(
              isPurchase ? 'Prior Payments / Adj.' : 'Prior Receipts / Adj.',
              '- $sym ${_fmt(otherPay)}',
            ),
          _summaryRow('Current Invoice Grand Total', '+ $sym ${_fmt(curInv)}'),
          if (curPaid > 0.005)
            _summaryRow(
              isPurchase ? 'Invoice Paid / Discount' : 'Invoice Receipt / Disc.',
              '- $sym ${_fmt(curPaid)}',
            ),
          pw.Divider(height: 5, thickness: 0.5, color: accentBorder),
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Text(
                isPurchase ? 'Total Outstanding / Payable' : 'Total Outstanding / Receivable',
                style: pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold, color: accentText),
              ),
              pw.Text(
                closeText,
                style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold, color: accentText),
              ),
            ],
          ),
          pw.SizedBox(height: 2),
          pw.Text(
            'Note: Opening balance is tracked separately and not included in Invoice Grand Total.',
            style: const pw.TextStyle(fontSize: 6.5, color: PdfColors.grey700),
          ),
        ],
      ),
    );
  }

  /// Generate PDF bytes for a GST invoice using pure vector layout
  Future<Uint8List> generateGstInvoicePdf({
    required Map<String, dynamic> invoice,
    required Map<String, dynamic> company,
    Map<String, dynamic>? periodBalance,
  }) async {
    final pdf = pw.Document();

    final invoiceNo = (invoice['invoice_no'] ?? 'GST-INV').toString();
    final dateStr = FormatService.formatDate(invoice['date']);
    final vehicleNo = (invoice['vehicle_no'] ?? '').toString();
    final lrNo = (invoice['lr_no'] ?? '').toString();
    final transporter = (invoice['transporter'] ?? '').toString();

    // Fetch invoice-wise payment allocations (normal + Bulk Payments) directly from backend
    List<Map<String, dynamic>> paymentHistory = [];
    final invIdRaw = invoice['id'];
    final int? invId = (invIdRaw is int) ? invIdRaw : (invIdRaw is num ? invIdRaw.toInt() : int.tryParse(invIdRaw?.toString() ?? ''));
    if (invId != null && invId > 0) {
      try {
        final rows = await ApiService().getGstInvoicePayments(invId);
        paymentHistory = rows.where((p) {
          final target = (p['target'] ?? 'invoice').toString().toLowerCase();
          final invType = (p['invoice_type'] ?? '').toString().toLowerCase();
          if (target == 'opening_balance' || invType == 'opening_balance') return false;
          final amt = (p['amount'] as num?)?.toDouble() ?? 0.0;
          final disc = (p['discount_amount'] as num?)?.toDouble() ?? 0.0;
          return amt > 0 || disc > 0;
        }).toList()
          ..sort(_comparePaymentsAsc);
      } catch (_) {}
    }
    // Include legacy payment amount for older sales invoices if missing from invoice_payments
    final double salesKnownPaid = ((invoice['previous_paid'] as num?)?.toDouble() ?? 0.0) +
        ((invoice['paid_amount'] as num?)?.toDouble() ?? 0.0);
    double salesAllocPaid = 0.0;
    for (final p in paymentHistory) {
      salesAllocPaid += ((p['amount'] ?? p['paid_amount']) as num?)?.toDouble() ?? 0.0;
    }
    if (salesKnownPaid - salesAllocPaid > 0.01) {
      paymentHistory.insert(0, {
        'id': 0,
        'payment_date': invoice['payment_date'] ?? invoice['date'],
        'amount': salesKnownPaid - salesAllocPaid,
        'discount_amount': paymentHistory.isEmpty ? ((invoice['discount'] as num?)?.toDouble() ?? 0.0) : 0.0,
        'payment_account': invoice['payment_account'],
        'payment_mode': paymentHistory.isEmpty ? invoice['payment_mode'] : 'Previous Payment',
        'reference_no': paymentHistory.isEmpty ? invoice['reference_no'] : null,
      });
      paymentHistory.sort(_comparePaymentsAsc);
    }

    // Customer
    Map<String, dynamic> customer = {};
    if (invoice['customer'] is Map) {
      customer = Map<String, dynamic>.from(invoice['customer']);
    } else if (invoice['customer_snapshot'] != null) {
      try {
        final parsed = jsonDecode(invoice['customer_snapshot'].toString());
        if (parsed is Map) customer = Map<String, dynamic>.from(parsed);
      } catch (_) {}
    }
    final custName =
        (customer['company_name'] ??
                customer['name'] ??
                invoice['customer_name'] ??
                'Customer')
            .toString()
            .trim();
    final custAddress = (customer['address'] ?? '').toString().trim();
    final custPhone = (customer['phone'] ?? '').toString().trim();
    final custGstin = (customer['gstin'] ?? '').toString().trim();
    final custState = (customer['state'] ?? '').toString().trim();

    // Company
    final companyName = (company['company_name'] ?? 'Sri Sakthi Murugan Steels')
        .toString()
        .trim();
    final companyAddress = (company['address'] ?? '').toString().trim();
    final companyPhone = (company['phone'] ?? '').toString().trim();
    final companyEmail = (company['email'] ?? '').toString().trim();
    final companyGstin = (company['gstin'] ?? company['gst'] ?? '')
        .toString()
        .trim();
    final companyState = (company['state'] ?? '').toString().trim();
    final gstPaymentMode =
        (invoice['payment_account_type'] ?? invoice['payment_method'] ?? '')
            .toString()
            .trim();
    final gstModeClass = CalculationService.classifyPaymentMode(gstPaymentMode);
    final rawGstBank =
        (invoice['bank_details'] ?? company['bank_details'] ?? '')
            .toString()
            .trim();
    final String bankDetails = () {
      if (gstModeClass == 'cash') {
        return '';
      }
      if (gstModeClass == 'upi') {
        final upi = (invoice['upi_id'] ?? '').toString().trim();
        final ref = (invoice['reference_no'] ?? '').toString().trim();
        if (upi.isNotEmpty || ref.isNotEmpty) {
          return [
            if (upi.isNotEmpty) 'UPI ID: $upi',
            if (ref.isNotEmpty) 'Ref: $ref',
          ].join('\n');
        }
        return rawGstBank;
      }
      if (gstModeClass == 'cheque') {
        final chq = (invoice['cheque_no'] ?? '').toString().trim();
        final chqDt = FormatService.formatDate(invoice['cheque_date']).trim();
        return [
          if (rawGstBank.isNotEmpty) rawGstBank,
          if (chq.isNotEmpty) 'Cheque No: $chq',
          if (chqDt.isNotEmpty) 'Cheque Date: $chqDt',
        ].join('\n');
      }
      final ref = (invoice['reference_no'] ?? '').toString().trim();
      return [
        if (rawGstBank.isNotEmpty) rawGstBank,
        if (ref.isNotEmpty && !rawGstBank.contains(ref)) 'Ref: $ref',
      ].join('\n');
    }();
    final String saleOrderDateStr =
        FormatService.formatDate(invoice['sale_order_date']).trim();

    final items = (invoice['items'] as List?) ?? [];
    final double subtotal = (invoice['subtotal'] as num?)?.toDouble() ?? 0.0;
    final String freightPaidBy = CalculationService.normalizeFreightPaidBy(
      invoice['freight_paid_by']?.toString(),
      isSales: true,
    );
    final double rawLoading = (invoice['loading_charges'] as num?)?.toDouble() ?? 0.0;
    final double rawFreight = (invoice['freight_charges'] as num?)?.toDouble() ?? 0.0;
    final double loadingCharges = freightPaidBy == 'None' ? 0.0 : rawLoading;
    final double freightCharges = freightPaidBy == 'None' ? 0.0 : rawFreight;
    final bool freightAdded = CalculationService.shouldAddFreightCharges(freightPaidBy, isSales: true);
    final bool freightDeducted = CalculationService.shouldDeductFreightCharges(freightPaidBy, isSales: true);
    final double taxableAmount =
        (invoice['taxable_amount'] as num?)?.toDouble() ?? subtotal;
    final double gstRate = (invoice['gst_rate'] as num?)?.toDouble() ?? 18.0;
    final bool isInterState =
        (invoice['is_inter_state'] ?? 0) == 1 ||
        (invoice['is_inter_state'] == true);
    final double cgst = (invoice['cgst_amount'] as num?)?.toDouble() ?? 0.0;
    final double sgst = (invoice['sgst_amount'] as num?)?.toDouble() ?? 0.0;
    final double igst = (invoice['igst_amount'] as num?)?.toDouble() ?? 0.0;
    final double roundOff = (invoice['round_off'] as num?)?.toDouble() ?? 0.0;
    final double grandTotal =
        (invoice['grand_total'] as num?)?.toDouble() ??
        (taxableAmount + cgst + sgst + igst + roundOff);

    final double weight = (invoice['weight'] as num?)?.toDouble() ?? 0.0;
    final double weightAdj = (invoice['weight_adj'] as num?)?.toDouble() ?? 0.0;
    final double totalWeight =
        (invoice['total_weight'] as num?)?.toDouble() ?? (weight + weightAdj);

    final amountInWordsText = _invSvc.amountInWords(grandTotal);

    pdf.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(32),
        build: (pw.Context context) {
          return pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              // Header Section
              pw.Row(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Expanded(
                    flex: 6,
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text(
                          companyName.isNotEmpty
                              ? companyName
                              : 'GST TAX INVOICE',
                          style: pw.TextStyle(
                            fontSize: 18,
                            fontWeight: pw.FontWeight.bold,
                            color: PdfColors.green900,
                          ),
                        ),
                        if (companyAddress.isNotEmpty)
                          pw.Padding(
                            padding: const pw.EdgeInsets.only(top: 2),
                            child: pw.Text(
                              companyAddress,
                              style: const pw.TextStyle(
                                fontSize: 9,
                                color: PdfColors.grey800,
                              ),
                            ),
                          ),
                        pw.Row(
                          children: [
                            if (companyPhone.isNotEmpty)
                              pw.Text(
                                'Phone: $companyPhone  ',
                                style: const pw.TextStyle(
                                  fontSize: 9,
                                  color: PdfColors.grey800,
                                ),
                              ),
                            if (companyEmail.isNotEmpty)
                              pw.Text(
                                'Email: $companyEmail',
                                style: const pw.TextStyle(
                                  fontSize: 9,
                                  color: PdfColors.grey800,
                                ),
                              ),
                          ],
                        ),
                        if (companyGstin.isNotEmpty)
                          pw.Text(
                            'GSTIN: $companyGstin',
                            style: const pw.TextStyle(
                              fontSize: 9,
                              color: PdfColors.grey800,
                            ),
                          ),
                        if (companyState.isNotEmpty)
                          pw.Text(
                            'State: $companyState',
                            style: const pw.TextStyle(
                              fontSize: 9,
                              color: PdfColors.grey800,
                            ),
                          ),
                      ],
                    ),
                  ),
                  pw.Expanded(
                    flex: 4,
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.end,
                      children: [
                        pw.Container(
                          padding: const pw.EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: pw.BoxDecoration(
                            color: PdfColors.green800,
                            borderRadius: pw.BorderRadius.circular(4),
                          ),
                          child: pw.Text(
                            'TAX INVOICE',
                            style: pw.TextStyle(
                              fontSize: 14,
                              fontWeight: pw.FontWeight.bold,
                              color: PdfColors.white,
                            ),
                          ),
                        ),
                        pw.SizedBox(height: 6),
                        pw.Text(
                          'Invoice No: $invoiceNo',
                          style: pw.TextStyle(
                            fontWeight: pw.FontWeight.bold,
                            fontSize: 11,
                          ),
                        ),
                        pw.Text(
                          'Date: $dateStr',
                          style: const pw.TextStyle(fontSize: 10),
                        ),
                        if (saleOrderDateStr.isNotEmpty)
                          pw.Text(
                            'Sales Order Date: $saleOrderDateStr',
                            style: const pw.TextStyle(
                              fontSize: 9.5,
                              color: PdfColors.grey800,
                            ),
                          ),
                        if (vehicleNo.isNotEmpty)
                          pw.Text(
                            'Vehicle No: $vehicleNo',
                            style: const pw.TextStyle(
                              fontSize: 9,
                              color: PdfColors.grey800,
                            ),
                          ),
                        if (lrNo.isNotEmpty)
                          pw.Text(
                            'LR No: $lrNo',
                            style: const pw.TextStyle(
                              fontSize: 9,
                              color: PdfColors.grey800,
                            ),
                          ),
                        if (transporter.isNotEmpty)
                          pw.Text(
                            'Transporter: $transporter',
                            style: const pw.TextStyle(
                              fontSize: 9,
                              color: PdfColors.grey800,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              pw.SizedBox(height: 10),
              pw.Divider(color: PdfColors.grey400, thickness: 1),
              pw.SizedBox(height: 6),

              // Billed To Section
              pw.Container(
                padding: const pw.EdgeInsets.all(8),
                decoration: pw.BoxDecoration(
                  color: PdfColors.grey100,
                  borderRadius: pw.BorderRadius.circular(4),
                ),
                child: pw.Row(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Expanded(
                      child: pw.Column(
                        crossAxisAlignment: pw.CrossAxisAlignment.start,
                        children: [
                          pw.Text(
                            'BILLED TO (BUYER):',
                            style: pw.TextStyle(
                              fontSize: 9,
                              fontWeight: pw.FontWeight.bold,
                              color: PdfColors.green900,
                            ),
                          ),
                          pw.SizedBox(height: 2),
                          pw.Text(
                            custName,
                            style: pw.TextStyle(
                              fontSize: 11,
                              fontWeight: pw.FontWeight.bold,
                            ),
                          ),
                          if (custAddress.isNotEmpty)
                            pw.Text(
                              custAddress,
                              style: const pw.TextStyle(fontSize: 9),
                            ),
                          if (custPhone.isNotEmpty)
                            pw.Text(
                              'Phone: $custPhone',
                              style: const pw.TextStyle(fontSize: 9),
                            ),
                          if (custGstin.isNotEmpty)
                            pw.Text(
                              'GSTIN: $custGstin',
                              style: pw.TextStyle(
                                fontSize: 9,
                                fontWeight: pw.FontWeight.bold,
                              ),
                            ),
                          if (custState.isNotEmpty)
                            pw.Text(
                              'State: $custState',
                              style: const pw.TextStyle(fontSize: 9),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              pw.SizedBox(height: 12),

              // Items Table
              pw.Table(
                border: pw.TableBorder.all(
                  color: PdfColors.grey300,
                  width: 0.5,
                ),
                columnWidths: {
                  0: const pw.FixedColumnWidth(28),
                  1: const pw.FlexColumnWidth(4),
                  2: const pw.FlexColumnWidth(1.8),
                  3: const pw.FlexColumnWidth(1.6),
                  4: const pw.FlexColumnWidth(2),
                  5: const pw.FlexColumnWidth(2),
                },
                children: [
                  // Table Header
                  pw.TableRow(
                    decoration: const pw.BoxDecoration(
                      color: PdfColors.green50,
                    ),
                    children: [
                      _th('#', align: pw.TextAlign.center),
                      _th('Description of Goods'),
                      _th('HSN', align: pw.TextAlign.center),
                      _th('Qty', align: pw.TextAlign.right),
                      _th('Rate', align: pw.TextAlign.right),
                      _th('Amount', align: pw.TextAlign.right),
                    ],
                  ),
                  // Table Rows
                  ...items.asMap().entries.map((entry) {
                    final idx = entry.key + 1;
                    final it = entry.value;
                    final desc = CalculationService.formatProductDisplayName(
                      it['description'] ??
                          it['product']?['name'] ??
                          it['name'] ??
                          'Item $idx',
                      item: it,
                      product: it['product'],
                    );
                    final hsn = (it['hsn'] ?? it['product']?['hsn'] ?? '')
                        .toString();
                    final double q =
                        (it['qty'] as num?)?.toDouble() ??
                        (it['quantity'] as num?)?.toDouble() ??
                        1.0;
                    final double r =
                        (it['rate'] as num?)?.toDouble() ??
                        (it['price_per_unit'] as num?)?.toDouble() ??
                        0.0;
                    final double a =
                        (it['amount'] as num?)?.toDouble() ?? (q * r);

                    final unitType = (it['unit_type'] ?? '').toString();
                    final secQty = it['secondary_quantity'];
                    final secUnit = (it['secondary_unit'] ?? '').toString().trim();
                    final secStr = (secQty != null && secQty.toString().trim().isNotEmpty)
                        ? '($secQty ${secUnit.isNotEmpty ? secUnit : ''})'.trim()
                        : '';

                    return pw.TableRow(
                      children: [
                        _td('${it['s_no'] ?? idx}', align: pw.TextAlign.center),
                        _td(desc.toString()),
                        _td(hsn, align: pw.TextAlign.center),
                        _td(
                          '${_fmtQty(q)} ${unitType.isNotEmpty ? unitType : ''}${secStr.isNotEmpty ? ' $secStr' : ''}'.trim(),
                          align: pw.TextAlign.right,
                        ),
                        _td('${FormatService.pdfCurrencySymbol} ${_fmt(r)}', align: pw.TextAlign.right),
                        _td(
                          '${FormatService.pdfCurrencySymbol} ${_fmt(a)}',
                          align: pw.TextAlign.right,
                          isBold: true,
                        ),
                      ],
                    );
                  }),
                  if (items.isEmpty)
                    pw.TableRow(
                      children: [
                        _td('1', align: pw.TextAlign.center),
                        _td('Taxable Supplies / Goods'),
                        _td('-', align: pw.TextAlign.center),
                        _td('1', align: pw.TextAlign.right),
                        _td('${FormatService.pdfCurrencySymbol} ${_fmt(subtotal)}', align: pw.TextAlign.right),
                        _td(
                          '${FormatService.pdfCurrencySymbol} ${_fmt(subtotal)}',
                          align: pw.TextAlign.right,
                          isBold: true,
                        ),
                      ],
                    ),
                ],
              ),
              pw.SizedBox(height: 10),

              // Summary / Tax Calculation Section
              pw.Row(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  // Left side: Words, Weight, Bank, Freight Note
                  pw.Expanded(
                    flex: 6,
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Container(
                          padding: const pw.EdgeInsets.all(6),
                          decoration: pw.BoxDecoration(
                            color: PdfColors.grey100,
                            borderRadius: pw.BorderRadius.circular(3),
                          ),
                          child: pw.Column(
                            crossAxisAlignment: pw.CrossAxisAlignment.start,
                            children: [
                              pw.Text(
                                'Amount in Words:',
                                style: pw.TextStyle(
                                  fontSize: 8,
                                  fontWeight: pw.FontWeight.bold,
                                  color: PdfColors.grey700,
                                ),
                              ),
                              pw.Text(
                                amountInWordsText,
                                style: pw.TextStyle(
                                  fontSize: 9,
                                  fontStyle: pw.FontStyle.italic,
                                  fontWeight: pw.FontWeight.bold,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (totalWeight > 0) ...[
                          pw.SizedBox(height: 6),
                          pw.Text(
                            'Weight Details: Gross: ${_fmt(weight)} kg | Adj: ${_fmt(weightAdj)} kg | Total: ${_fmt(totalWeight)} kg',
                            style: const pw.TextStyle(
                              fontSize: 8,
                              color: PdfColors.grey800,
                            ),
                          ),
                        ],
                        if (gstModeClass == 'cash') ...[
                          pw.SizedBox(height: 6),
                          pw.Text(
                            'Payment Mode: Cash',
                            style: pw.TextStyle(
                              fontSize: 8,
                              fontWeight: pw.FontWeight.bold,
                            ),
                          ),
                        ] else if (bankDetails.isNotEmpty) ...[
                          pw.SizedBox(height: 6),
                          pw.Text(
                            gstModeClass == 'upi'
                                ? 'UPI Payment Details:'
                                : (gstModeClass == 'cheque' ? 'Cheque Details:' : 'Bank Details:'),
                            style: pw.TextStyle(
                              fontSize: 8,
                              fontWeight: pw.FontWeight.bold,
                            ),
                          ),
                          pw.Text(
                            bankDetails,
                            style: const pw.TextStyle(fontSize: 8),
                          ),
                        ],
                      ],
                    ),
                  ),
                  pw.SizedBox(width: 16),
                  // Right side: Subtotal, Loading, Freight, Taxable, GST, RoundOff, Grand Total
                  pw.Expanded(
                    flex: 4,
                    child: pw.Column(
                      children: [
                        _summaryRow('Subtotal', '${FormatService.pdfCurrencySymbol} ${_fmt(subtotal)}'),
                        if (freightPaidBy != 'None' && loadingCharges > 0)
                          _summaryRow(
                            freightAdded
                                ? 'Loading Charges (Seller)'
                                : (freightDeducted
                                    ? 'Less: Loading (Buyer)'
                                    : 'Loading Charges'),
                            freightDeducted
                                ? '- ${FormatService.pdfCurrencySymbol} ${_fmt(loadingCharges)}'
                                : '${FormatService.pdfCurrencySymbol} ${_fmt(loadingCharges)}',
                          ),
                        if (freightPaidBy != 'None' && freightCharges > 0)
                          _summaryRow(
                            freightAdded
                                ? 'Freight Charges (Seller)'
                                : (freightDeducted
                                    ? 'Less: Freight (Buyer)'
                                    : 'Freight Charges'),
                            freightDeducted
                                ? '- ${FormatService.pdfCurrencySymbol} ${_fmt(freightCharges)}'
                                : '${FormatService.pdfCurrencySymbol} ${_fmt(freightCharges)}',
                          ),
                        _summaryRow(
                          'Taxable Amount',
                          '${FormatService.pdfCurrencySymbol} ${_fmt(taxableAmount)}',
                          isBold: true,
                        ),
                        pw.Divider(color: PdfColors.grey300, thickness: 0.5),
                        if (isInterState)
                          _summaryRow(
                            'IGST @ ${gstRate.toInt()}%',
                            '${FormatService.pdfCurrencySymbol} ${_fmt(igst)}',
                          )
                        else ...[
                          _summaryRow(
                            'CGST @ ${(gstRate / 2).toStringAsFixed(1)}%',
                            '${FormatService.pdfCurrencySymbol} ${_fmt(cgst)}',
                          ),
                          _summaryRow(
                            'SGST @ ${(gstRate / 2).toStringAsFixed(1)}%',
                            '${FormatService.pdfCurrencySymbol} ${_fmt(sgst)}',
                          ),
                        ],
                        if (roundOff != 0)
                          _summaryRow('Round Off', '${FormatService.pdfCurrencySymbol} ${_fmt(roundOff)}'),
                        pw.Divider(color: PdfColors.grey400, thickness: 0.5),
                        pw.Container(
                          padding: const pw.EdgeInsets.symmetric(
                            vertical: 4,
                            horizontal: 6,
                          ),
                          decoration: pw.BoxDecoration(
                            color: PdfColors.green50,
                            borderRadius: pw.BorderRadius.circular(3),
                            border: pw.Border.all(
                              color: PdfColors.green300,
                              width: 0.5,
                            ),
                          ),
                          child: pw.Row(
                            mainAxisAlignment:
                                pw.MainAxisAlignment.spaceBetween,
                            children: [
                              pw.Text(
                                'Grand Total',
                                style: pw.TextStyle(
                                  fontSize: 11,
                                  fontWeight: pw.FontWeight.bold,
                                  color: PdfColors.green900,
                                ),
                              ),
                              pw.Text(
                                '${FormatService.pdfCurrencySymbol} ${_fmt(grandTotal)}',
                                style: pw.TextStyle(
                                  fontSize: 12,
                                  fontWeight: pw.FontWeight.bold,
                                  color: PdfColors.green900,
                                ),
                              ),
                            ],
                          ),
                        ),
                        ...() {
                          final activePays = paymentHistory.where((p) => ((p['amount'] ?? p['paid_amount']) as num?)?.toDouble() != null && (((p['amount'] ?? p['paid_amount']) as num?)!.toDouble() > 0)).toList();
                          double sumPaid = 0.0;
                          double sumDisc = 0.0;
                          for (final p in paymentHistory) {
                            sumPaid += ((p['amount'] ?? p['paid_amount']) as num?)?.toDouble() ?? 0.0;
                            sumDisc += ((p['discount_amount'] ?? p['discount']) as num?)?.toDouble() ?? 0.0;
                          }
                          final invDisc = (invoice['discount'] as num?)?.toDouble() ?? 0.0;
                          final effDisc = sumDisc > 0 ? sumDisc : invDisc;
                          final remBal = (grandTotal - sumPaid - effDisc).clamp(0.0, double.infinity);

                          return <pw.Widget>[
                            if (activePays.isNotEmpty) ...[
                              pw.SizedBox(height: 5),
                              pw.Text('Payment History', style: pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold, color: PdfColors.green900)),
                              pw.SizedBox(height: 2),
                              pw.Table(
                                border: pw.TableBorder.all(color: PdfColors.grey400, width: 0.4),
                                columnWidths: const {
                                  0: pw.FlexColumnWidth(2.4),
                                  1: pw.FlexColumnWidth(4.0),
                                  2: pw.FlexColumnWidth(2.2),
                                },
                                children: [
                                  pw.TableRow(
                                    decoration: const pw.BoxDecoration(color: PdfColors.green50),
                                    children: [
                                      pw.Padding(padding: const pw.EdgeInsets.all(3), child: pw.Text('Date', style: pw.TextStyle(fontSize: 7.5, fontWeight: pw.FontWeight.bold))),
                                      pw.Padding(padding: const pw.EdgeInsets.all(3), child: pw.Text('Payment Details', style: pw.TextStyle(fontSize: 7.5, fontWeight: pw.FontWeight.bold))),
                                      pw.Padding(padding: const pw.EdgeInsets.all(3), child: pw.Text('Amount', textAlign: pw.TextAlign.right, style: pw.TextStyle(fontSize: 7.5, fontWeight: pw.FontWeight.bold))),
                                    ],
                                  ),
                                  ...activePays.map((p) {
                                    final pDate = FormatService.formatDate(p['payment_date'] ?? p['date'] ?? p['created_at']);
                                    final pAmt = ((p['amount'] ?? p['paid_amount']) as num?)?.toDouble() ?? 0.0;
                                    final bulkRef = (p['bulk_payment_ref'] ?? '').toString().trim();
                                    final refNo = (p['reference_no'] ?? '').toString().trim();
                                    final acct = (p['payment_account'] ?? '').toString().trim();
                                    final mode = (p['payment_mode'] ?? '').toString().trim();
                                    final details = [
                                      if (bulkRef.isNotEmpty) 'Bulk: $bulkRef' else if (refNo.isNotEmpty) 'Ref: $refNo',
                                      if (acct.isNotEmpty) acct,
                                      if (mode.isNotEmpty && mode.toLowerCase() != acct.toLowerCase()) mode,
                                    ].join(' - ');
                                    return pw.TableRow(
                                      children: [
                                        pw.Padding(padding: const pw.EdgeInsets.all(3), child: pw.Text(pDate, style: const pw.TextStyle(fontSize: 7.5))),
                                        pw.Padding(padding: const pw.EdgeInsets.all(3), child: pw.Text(details.isNotEmpty ? details : 'Payment', style: const pw.TextStyle(fontSize: 7.5))),
                                        pw.Padding(padding: const pw.EdgeInsets.all(3), child: pw.Text('${FormatService.pdfCurrencySymbol} ${_fmt(pAmt)}', textAlign: pw.TextAlign.right, style: pw.TextStyle(fontSize: 7.5, fontWeight: pw.FontWeight.bold))),
                                      ],
                                    );
                                  }),
                                ],
                              ),
                              pw.SizedBox(height: 3),
                              _summaryRow('Total Paid', '${FormatService.pdfCurrencySymbol} ${_fmt(sumPaid)}'),
                            ],
                            if (effDisc > 0)
                              _summaryRow('Discount', '${FormatService.pdfCurrencySymbol} ${_fmt(effDisc)}'),
                            if (activePays.isNotEmpty || effDisc > 0 || remBal > 0.005)
                              _summaryRow('Balance Due', '${FormatService.pdfCurrencySymbol} ${_fmt(remBal)}', isBold: true),
                          ];
                        }(),
                      ],
                    ),
                  ),
                ],
              ),
              pw.Spacer(),

              // Signatory & Footer
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(
                        'Terms & Conditions:',
                        style: pw.TextStyle(
                          fontSize: 8,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                      pw.Text(
                        '1. Goods once sold will not be taken back.',
                        style: const pw.TextStyle(
                          fontSize: 7,
                          color: PdfColors.grey700,
                        ),
                      ),
                      pw.Text(
                        '2. Subject to local jurisdiction.',
                        style: const pw.TextStyle(
                          fontSize: 7,
                          color: PdfColors.grey700,
                        ),
                      ),
                    ],
                  ),
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.center,
                    children: [
                      pw.Text(
                        'For $companyName',
                        style: pw.TextStyle(
                          fontSize: 9,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                      pw.SizedBox(height: 28),
                      pw.Container(
                        width: 120,
                        height: 0.5,
                        color: PdfColors.black,
                      ),
                      pw.SizedBox(height: 3),
                      pw.Text(
                        'Authorized Signatory',
                        style: const pw.TextStyle(fontSize: 8),
                      ),
                    ],
                  ),
                ],
              ),
              pw.SizedBox(height: 6),
              pw.Center(
                child: pw.Text(
                  'This is a computer generated invoice.',
                  style: const pw.TextStyle(
                    fontSize: 7,
                    color: PdfColors.grey600,
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );

    return pdf.save();
  }

  /// Print GST invoice using system print dialog
  Future<void> printGstInvoice({
    required Map<String, dynamic> invoice,
    required Map<String, dynamic> company,
  }) async {
    final bytes = await generateGstInvoicePdf(
      invoice: invoice,
      company: company,
    );
    final invoiceNo = (invoice['invoice_no'] ?? 'GST_INV').toString();
    final jobName = 'Invoice_${invoiceNo.replaceAll(RegExp(r'[^\w\-]'), '_')}';
    await Printing.layoutPdf(
      onLayout: (PdfPageFormat format) async => bytes,
      name: jobName,
    );
  }

  /// Save GST invoice PDF to storage/downloads and invoke native share/save sheet
  Future<String> saveGstInvoicePdf({
    required Map<String, dynamic> invoice,
    required Map<String, dynamic> company,
  }) async {
    final bytes = await generateGstInvoicePdf(
      invoice: invoice,
      company: company,
    );
    final invoiceNo = (invoice['invoice_no'] ?? 'GST_INV').toString();
    final cleanInvoiceNo = invoiceNo.replaceAll(RegExp(r'[^\w\-]'), '_');
    return await savePdfBytes(
      bytes: bytes,
      baseFilename: 'Invoice_$cleanInvoiceNo',
    );
  }

  /// Universal PDF save & download method across Web, Desktop, and Mobile
  static Future<String> savePdfBytes({
    required Uint8List bytes,
    required String baseFilename,
  }) async {
    final filename = '$baseFilename.pdf';

    if (kIsWeb) {
      // In Web browsers, Printing.sharePdf automatically initiates a direct file download
      await Printing.sharePdf(bytes: bytes, filename: filename);
      return filename;
    }

    String uniquePathForDir(Directory dir) {
      String candidate = p.join(dir.path, filename);
      int counter = 1;
      while (File(candidate).existsSync()) {
        candidate = p.join(dir.path, '${baseFilename}_$counter.pdf');
        counter++;
      }
      return candidate;
    }

    Directory targetDir = await getSafeDownloadsDirectory();
    String filePath = uniquePathForDir(targetDir);
    try {
      await File(filePath).writeAsBytes(bytes);
    } catch (e) {
      // Android 10+ Scoped Storage or restricted directory fallback to app documents sandbox
      debugPrint('Primary PDF directory write failed ($e); falling back to ApplicationDocumentsDirectory');
      targetDir = await getApplicationDocumentsDirectory();
      filePath = uniquePathForDir(targetDir);
      await File(filePath).writeAsBytes(bytes);
    }

    // On mobile (Android / iOS), also trigger native share sheet
    if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
      try {
        await Printing.sharePdf(bytes: bytes, filename: p.basename(filePath));
      } catch (e) {
        debugPrint('Mobile share notice: $e');
      }
    }

    return filePath;
  }

  /// Resolve the best available downloads/save directory across Windows, Android, iOS, Linux, and macOS
  static Future<Directory> getSafeDownloadsDirectory() async {
    if (kIsWeb) {
      throw UnsupportedError('Filesystem directories are not available on Web');
    }

    // On iOS, Documents directory integrates with UIFileSharingEnabled & Files app cleanly
    if (Platform.isIOS) {
      try {
        return await getApplicationDocumentsDirectory();
      } catch (_) {}
    }

    Directory? dir;
    try {
      dir = await getDownloadsDirectory();
    } catch (_) {}

    if (dir == null) {
      try {
        if (!kIsWeb && Platform.isWindows) {
          final userProfile = Platform.environment['USERPROFILE'];
          if (userProfile != null && userProfile.isNotEmpty) {
            final winDownloads = Directory(p.join(userProfile, 'Downloads'));
            if (!winDownloads.existsSync()) {
              winDownloads.createSync(recursive: true);
            }
            dir = winDownloads;
          }
        } else if (!kIsWeb && Platform.isAndroid) {
          // Prefer app-scoped external storage / documents before public Downloads to avoid Scoped Storage EACCES
          dir = await getExternalStorageDirectory() ?? await getApplicationDocumentsDirectory();
        } else if (!kIsWeb && (Platform.isMacOS || Platform.isLinux)) {
          final home = Platform.environment['HOME'];
          if (home != null && home.isNotEmpty) {
            final unixDownloads = Directory(p.join(home, 'Downloads'));
            if (!unixDownloads.existsSync()) {
              unixDownloads.createSync(recursive: true);
            }
            dir = unixDownloads;
          }
        }
      } catch (_) {}
    }

    if (dir == null) {
      try {
        dir = await getExternalStorageDirectory();
      } catch (_) {}
    }

    if (dir == null) {
      try {
        dir = await getApplicationDocumentsDirectory();
      } catch (_) {}
    }

    dir ??= Directory.current;
    return dir;
  }

  /// Open the saved PDF file with the default system application
  static Future<bool> openFile(String filePath) async {
    if (kIsWeb) return false;
    try {
      final file = File(filePath);
      if (!file.existsSync()) return false;

      if (!kIsWeb && Platform.isWindows) {
        final res = await Process.run('cmd', ['/c', 'start', '', filePath]);
        return res.exitCode == 0;
      }

      if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
        final res = await OpenFile.open(filePath);
        return res.type == ResultType.done;
      }

      final uri = Uri.file(filePath);
      if (await canLaunchUrl(uri)) {
        return await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
    } catch (e) {
      debugPrint('Error opening file: $e');
    }
    return false;
  }

  /// Open File Explorer / file manager with the saved PDF file selected
  static Future<void> showInFolder(String filePath) async {
    if (kIsWeb) return;
    try {
      if (!kIsWeb && Platform.isWindows) {
        await Process.run('explorer.exe', ['/select,', filePath]);
      } else if (!kIsWeb && Platform.isMacOS) {
        await Process.run('open', ['-R', filePath]);
      }
    } catch (e) {
      debugPrint('Error showing in folder: $e');
    }
  }

  // --- Helper Widgets & Formatters ---

  static pw.Widget _th(String text, {pw.TextAlign align = pw.TextAlign.left}) {
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 5),
      child: pw.Text(
        text,
        textAlign: align,
        style: pw.TextStyle(
          fontWeight: pw.FontWeight.bold,
          fontSize: 9,
          color: PdfColors.blue900,
        ),
      ),
    );
  }



  static pw.Widget _td(
    String text, {
    pw.TextAlign align = pw.TextAlign.left,
    bool isBold = false,
  }) {
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      child: pw.Text(
        text,
        textAlign: align,
        style: pw.TextStyle(
          fontSize: 8.5,
          fontWeight: isBold ? pw.FontWeight.bold : pw.FontWeight.normal,
        ),
      ),
    );
  }

  static pw.Widget _summaryRow(
    String label,
    String value, {
    PdfColor? color,
    bool isBold = false,
  }) {
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 2, horizontal: 2),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text(
            label,
            style: pw.TextStyle(
              fontSize: 8.5,
              color: color ?? PdfColors.grey800,
              fontWeight: isBold ? pw.FontWeight.bold : pw.FontWeight.normal,
            ),
          ),
          pw.Text(
            value,
            style: pw.TextStyle(
              fontSize: 8.5,
              color: color ?? PdfColors.black,
              fontWeight: isBold ? pw.FontWeight.bold : pw.FontWeight.normal,
            ),
          ),
        ],
      ),
    );
  }

  static String _fmt(dynamic v) {
    if (v == null) return '0.00';
    if (v is num) return v.toDouble().toStringAsFixed(2);
    final d = double.tryParse(v.toString()) ?? 0.0;
    return d.toStringAsFixed(2);
  }

  static String _fmtQty(double q) {
    if (q == q.roundToDouble()) return q.toInt().toString();
    return q.toStringAsFixed(2);
  }

  /// Generate Work Order / Maintenance Report PDF for Vehicles or Factory Machinery
  Future<Uint8List> generateAssetMaintenanceWorkOrderPdf({
    required Map<String, dynamic> maintenance,
    required Map<String, dynamic> asset,
    required Map<String, dynamic> company,
    List<Map<String, dynamic>>? particulars,
  }) async {
    final pdf = pw.Document();

    final companyName = (company['company_name'] ?? company['name'] ?? 'Company').toString().trim();
    final companyAddress = (company['address'] ?? '').toString().trim();
    final companyPhone = (company['phone'] ?? '').toString().trim();
    final companyGstin = (company['gstin'] ?? '').toString().trim();

    final maintId = maintenance['id'] ?? 0;
    final workOrderNo = 'WO-${maintId.toString().padLeft(4, '0')}';
    final maintDate = FormatService.formatDate(
      maintenance['maintenance_date'] ?? DateTime.now().toIso8601String().split('T')[0],
    );
    final maintType = (maintenance['maintenance_type'] ?? 'General Service').toString();
    final vendor = (maintenance['vendor'] ?? maintenance['garage_vendor'] ?? 'In-House').toString();
    final billNo = (maintenance['bill_number'] ?? maintenance['bill_no'] ?? '-').toString();
    final status = (maintenance['status'] ?? 'Completed').toString();
    final desc = (maintenance['description'] ?? maintenance['other_description'] ?? '').toString();

    final isVehicle = (asset['asset_type'] ?? '').toString().toUpperCase() == 'VEHICLE' || asset.containsKey('vehicle_number');
    final assetCode = (asset['asset_code'] ?? asset['vehicle_number'] ?? asset['asset_number'] ?? 'ASSET-$maintId').toString();
    final assetName = (asset['name'] ?? asset['vehicle_name'] ?? asset['factory_asset_name'] ?? 'Equipment').toString();
    final assetTypeDetail = (asset['vehicle_type'] ?? asset['factoryAsset_type'] ?? asset['asset_type'] ?? (isVehicle ? 'Vehicle' : 'Machine')).toString();
    final primaryMetric = isVehicle 
        ? 'Current KM: ${asset['current_km'] ?? maintenance['odometer_km'] ?? '0'} km'
        : 'Running Hours: ${asset['current_hours'] ?? maintenance['running_hours'] ?? '0'} hrs';
    final assignedPerson = (asset['driver'] ?? asset['operator'] ?? '-').toString();

    final double partsCost = (maintenance['parts_cost'] as num?)?.toDouble() ?? 0.0;
    final double labourCost = (maintenance['labour_cost'] as num?)?.toDouble() ?? 0.0;
    final double totalCost = (maintenance['cost'] ?? maintenance['total_amount'] as num?)?.toDouble() ?? (partsCost + labourCost);
    final double paidAmount = (maintenance['paid_amount'] as num?)?.toDouble() ?? totalCost;
    final double unpaidAmount = (maintenance['unpaid_amount'] as num?)?.toDouble() ?? (totalCost - paidAmount).clamp(0.0, double.infinity);
    final String paymentAccount = (maintenance['payment_account'] ?? 'Cash').toString();

    final partsList = particulars ?? (maintenance['particulars'] as List?)?.map((e) => Map<String, dynamic>.from(e as Map)).toList() ?? [];

    pdf.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(32),
        build: (pw.Context context) {
          return pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              // Header
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(companyName, style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold, color: PdfColors.teal800)),
                      if (companyAddress.isNotEmpty) pw.Text(companyAddress, style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700)),
                      if (companyPhone.isNotEmpty) pw.Text('Phone: $companyPhone', style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700)),
                      if (companyGstin.isNotEmpty) pw.Text('GSTIN: $companyGstin', style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700)),
                    ],
                  ),
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.end,
                    children: [
                      pw.Container(
                        padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: pw.BoxDecoration(color: PdfColors.teal800, borderRadius: pw.BorderRadius.circular(4)),
                        child: pw.Text('WORK ORDER', style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold, color: PdfColors.white)),
                      ),
                      pw.SizedBox(height: 4),
                      pw.Text('No: $workOrderNo', style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold)),
                      pw.Text('Date: $maintDate', style: const pw.TextStyle(fontSize: 9)),
                      pw.Text('Status: $status', style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold, color: status == 'Completed' ? PdfColors.green800 : PdfColors.orange800)),
                    ],
                  ),
                ],
              ),
              pw.Divider(thickness: 1, color: PdfColors.grey400),
              pw.SizedBox(height: 8),

              // Asset & Service Information Box
              pw.Container(
                padding: const pw.EdgeInsets.all(10),
                decoration: pw.BoxDecoration(
                  color: PdfColors.grey100,
                  borderRadius: pw.BorderRadius.circular(6),
                  border: pw.Border.all(color: PdfColors.grey300),
                ),
                child: pw.Row(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Expanded(
                      child: pw.Column(
                        crossAxisAlignment: pw.CrossAxisAlignment.start,
                        children: [
                          pw.Text('EQUIPMENT / ASSET DETAILS', style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold, color: PdfColors.teal900)),
                          pw.SizedBox(height: 4),
                          pw.Text('Asset: $assetName ($assetCode)', style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold)),
                          pw.Text('Type: $assetTypeDetail', style: const pw.TextStyle(fontSize: 9)),
                          pw.Text(primaryMetric, style: const pw.TextStyle(fontSize: 9)),
                          if (assignedPerson != '-') pw.Text('${isVehicle ? 'Driver' : 'Operator'}: $assignedPerson', style: const pw.TextStyle(fontSize: 9)),
                        ],
                      ),
                    ),
                    pw.SizedBox(width: 16),
                    pw.Expanded(
                      child: pw.Column(
                        crossAxisAlignment: pw.CrossAxisAlignment.start,
                        children: [
                          pw.Text('SERVICE & WORKSHOP DETAILS', style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold, color: PdfColors.teal900)),
                          pw.SizedBox(height: 4),
                          pw.Text('Maintenance Type: $maintType', style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold)),
                          pw.Text('Workshop / Vendor: $vendor', style: const pw.TextStyle(fontSize: 9)),
                          pw.Text('Bill / Ref No: $billNo', style: const pw.TextStyle(fontSize: 9)),
                          if (desc.isNotEmpty) pw.Text('Remarks: $desc', style: const pw.TextStyle(fontSize: 8.5, color: PdfColors.grey800)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              pw.SizedBox(height: 14),

              // Parts & Consumables Table
              pw.Text('PARTS & SERVICE PARTICULAR BREAKDOWN', style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold, color: PdfColors.teal900)),
              pw.SizedBox(height: 6),
              pw.Table(
                border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.5),
                children: [
                  pw.TableRow(
                    decoration: const pw.BoxDecoration(color: PdfColors.teal50),
                    children: [
                      _th('#', align: pw.TextAlign.center),
                      _th('Particular / Spare Part Description'),
                      _th('Category'),
                      _th('Qty', align: pw.TextAlign.center),
                      _th('Rate (${FormatService.pdfCurrencySymbol})', align: pw.TextAlign.right),
                      _th('Total (${FormatService.pdfCurrencySymbol})', align: pw.TextAlign.right),
                    ],
                  ),
                  if (partsList.isEmpty)
                    pw.TableRow(
                      children: [
                        _td('1', align: pw.TextAlign.center),
                        _td(maintType),
                        _td('General Service'),
                        _td('1', align: pw.TextAlign.center),
                        _td(_fmt(partsCost > 0 ? partsCost : totalCost), align: pw.TextAlign.right),
                        _td(_fmt(partsCost > 0 ? partsCost : totalCost), align: pw.TextAlign.right),
                      ],
                    )
                  else
                    ...partsList.asMap().entries.map((entry) {
                      final idx = entry.key + 1;
                      final pItem = entry.value;
                      final name = (pItem['particular'] ?? pItem['spare_part_name'] ?? pItem['part_name'] ?? 'Spare Part').toString();
                      final cat = (pItem['spare_part_category'] ?? pItem['category'] ?? '-').toString();
                      final qty = (pItem['quantity'] as num?)?.toDouble() ?? 1.0;
                      final rate = (pItem['unit_price'] as num?)?.toDouble() ?? ((pItem['amount'] ?? pItem['total_cost'] as num?)?.toDouble() ?? 0.0) / (qty > 0 ? qty : 1.0);
                      final amt = (pItem['amount'] ?? pItem['total_cost'] as num?)?.toDouble() ?? (qty * rate);

                      return pw.TableRow(
                        children: [
                          _td(idx.toString(), align: pw.TextAlign.center),
                          _td(name),
                          _td(cat),
                          _td(_fmtQty(qty), align: pw.TextAlign.center),
                          _td(_fmt(rate), align: pw.TextAlign.right),
                          _td(_fmt(amt), align: pw.TextAlign.right),
                        ],
                      );
                    }),
                ],
              ),
              pw.SizedBox(height: 12),

              // Totals & Financial Accounting Reconciliation Box
              pw.Row(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Expanded(
                    flex: 3,
                    child: pw.Container(
                      padding: const pw.EdgeInsets.all(8),
                      decoration: pw.BoxDecoration(
                        border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.5),
                        borderRadius: pw.BorderRadius.circular(4),
                      ),
                      child: pw.Column(
                        crossAxisAlignment: pw.CrossAxisAlignment.start,
                        children: [
                          pw.Text('FINANCIAL & LEDGER AUDIT TRAIL', style: pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold, color: PdfColors.teal900)),
                          pw.SizedBox(height: 4),
                          pw.Text('Payment Account: $paymentAccount', style: const pw.TextStyle(fontSize: 8.5)),
                          pw.Text('Accounting Mode: Direct Ledger Integration', style: const pw.TextStyle(fontSize: 8.5)),
                          pw.Text('Verified By: Trakly Financial Engine', style: const pw.TextStyle(fontSize: 8.5, color: PdfColors.grey700)),
                        ],
                      ),
                    ),
                  ),
                  pw.SizedBox(width: 14),
                  pw.Expanded(
                    flex: 2,
                    child: pw.Container(
                      padding: const pw.EdgeInsets.all(8),
                      decoration: pw.BoxDecoration(
                        color: PdfColors.grey50,
                        border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.5),
                        borderRadius: pw.BorderRadius.circular(4),
                      ),
                      child: pw.Column(
                        children: [
                          _summaryRow('Spare Parts Cost:', '${FormatService.pdfCurrencySymbol} ${_fmt(partsCost)}'),
                          _summaryRow('Labour & Service Charges:', '${FormatService.pdfCurrencySymbol} ${_fmt(labourCost)}'),
                          pw.Divider(color: PdfColors.grey300),
                          _summaryRow('Total Expense:', '${FormatService.pdfCurrencySymbol} ${_fmt(totalCost)}', isBold: true),
                          _summaryRow('Amount Paid:', '${FormatService.pdfCurrencySymbol} ${_fmt(paidAmount)}', color: PdfColors.green800, isBold: true),
                          if (unpaidAmount > 0)
                            _summaryRow('Outstanding Balance:', '${FormatService.pdfCurrencySymbol} ${_fmt(unpaidAmount)}', color: PdfColors.red800, isBold: true),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              pw.Spacer(),

              // Signatures
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.center,
                    children: [
                      pw.Container(width: 130, height: 1, color: PdfColors.grey500),
                      pw.SizedBox(height: 4),
                      pw.Text('Workshop / Technician Signature', style: const pw.TextStyle(fontSize: 8.5)),
                    ],
                  ),
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.center,
                    children: [
                      pw.Container(width: 130, height: 1, color: PdfColors.grey500),
                      pw.SizedBox(height: 4),
                      pw.Text('Authorized Plant / Fleet Manager', style: pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold)),
                    ],
                  ),
                ],
              ),
              pw.SizedBox(height: 8),
              pw.Center(
                child: pw.Text('Generated electronically by Trakly • Factory Accounts & Operations', style: const pw.TextStyle(fontSize: 7.5, color: PdfColors.grey600)),
              ),
            ],
          );
        },
      ),
    );

    return pdf.save();
  }

  /// Print or Share Maintenance Work Order PDF
  Future<void> printOrShareMaintenanceWorkOrder({
    required Map<String, dynamic> maintenance,
    required Map<String, dynamic> asset,
    required Map<String, dynamic> company,
    List<Map<String, dynamic>>? particulars,
    String? customFileName,
  }) async {
    final bytes = await generateAssetMaintenanceWorkOrderPdf(
      maintenance: maintenance,
      asset: asset,
      company: company,
      particulars: particulars,
    );

    final id = maintenance['id'] ?? 'WO';
    final name = customFileName ?? 'Work_Order_$id.pdf';
    await Printing.layoutPdf(
      onLayout: (PdfPageFormat format) async => bytes,
      name: name,
    );
  }

  /// Generate PDF bytes for a Purchase Invoice (Supplier/Vendor Bill — distinct from Sales Tax Invoice)
  Future<Uint8List> generatePurchaseInvoicePdf({
    required Map<String, dynamic> invoice,
    required Map<String, dynamic> company,
    Map<String, dynamic>? periodBalance,
  }) async {
    final pdf = pw.Document();
    final invoiceNo = (invoice['invoice_no'] ?? 'PINV-${invoice['id'] ?? 0}').toString();
    final invoiceDate = FormatService.formatDate(invoice['invoice_date'] ?? invoice['date']);
    final purchaseDate = FormatService.formatDate(invoice['purchase_date']);
    final purchaseId = invoice['purchase_id'];
    final vehicleNo = (invoice['vehicle_no'] ?? '').toString().trim();
    final lrNo = (invoice['lr_no'] ?? '').toString().trim();
    final transporter = (invoice['transporter'] ?? '').toString().trim();

    // Fetch invoice-wise payment allocations (normal + Bulk Payments) directly from backend
    List<Map<String, dynamic>> paymentHistory = [];
    final invIdRaw = invoice['id'];
    final int? invId = (invIdRaw is int) ? invIdRaw : (invIdRaw is num ? invIdRaw.toInt() : int.tryParse(invIdRaw?.toString() ?? ''));
    if (invId != null && invId > 0) {
      try {
        final rows = await ApiService().getPurchaseInvoicePayments(invId);
        paymentHistory = rows.where((p) {
          final target = (p['target'] ?? 'invoice').toString().toLowerCase();
          final invType = (p['invoice_type'] ?? '').toString().toLowerCase();
          if (target == 'opening_balance' || invType == 'opening_balance') return false;
          final amt = (p['amount'] as num?)?.toDouble() ?? 0.0;
          final disc = (p['discount_amount'] as num?)?.toDouble() ?? 0.0;
          return amt > 0 || disc > 0;
        }).toList()
          ..sort(_comparePaymentsAsc);
      } catch (_) {}
    }
    // Include legacy payment amount for older purchase invoices if missing from invoice_payments
    final double purKnownPaid = ((invoice['previous_paid'] as num?)?.toDouble() ?? 0.0) +
        ((invoice['paid_amount'] as num?)?.toDouble() ?? 0.0);
    double purAllocPaid = 0.0;
    for (final p in paymentHistory) {
      purAllocPaid += ((p['amount'] ?? p['paid_amount']) as num?)?.toDouble() ?? 0.0;
    }
    if (purKnownPaid - purAllocPaid > 0.01) {
      paymentHistory.insert(0, {
        'id': 0,
        'payment_date': invoice['payment_date'] ?? invoice['invoice_date'] ?? invoice['date'],
        'amount': purKnownPaid - purAllocPaid,
        'discount_amount': paymentHistory.isEmpty ? ((invoice['discount'] as num?)?.toDouble() ?? 0.0) : 0.0,
        'payment_account': invoice['payment_account'],
        'payment_mode': paymentHistory.isEmpty ? invoice['payment_mode'] : 'Previous Payment',
        'reference_no': paymentHistory.isEmpty ? invoice['reference_no'] : null,
      });
      paymentHistory.sort(_comparePaymentsAsc);
    }

    // Vendor Snapshot
    Map<String, dynamic> vendor = {};
    if (invoice['vendor'] is Map) {
      vendor = Map<String, dynamic>.from(invoice['vendor']);
    } else if (invoice['vendor_snapshot'] != null && invoice['vendor_snapshot'].toString().isNotEmpty) {
      try {
        final parsed = jsonDecode(invoice['vendor_snapshot'].toString());
        if (parsed is Map) vendor = Map<String, dynamic>.from(parsed);
      } catch (_) {}
    }
    final vendorName = (vendor['name'] ?? invoice['vendor_name'] ?? 'Vendor').toString().trim();
    final vendorAddress = (vendor['address'] ?? '').toString().trim();
    final vendorPhone = (vendor['phone'] ?? '').toString().trim();
    final vendorGstin = (vendor['gstin'] ?? '').toString().trim();
    final vendorState = (vendor['state'] ?? '').toString().trim();
    final vendorContact = (vendor['contact_person'] ?? '').toString().trim();

    // Company (Buyer)
    final companyName = (company['company_name'] ?? company['name'] ?? 'SS Coir Mill').toString().trim();
    final companyAddress = (company['address'] ?? '').toString().trim();
    final companyPhone = (company['phone'] ?? '').toString().trim();
    final companyGstin = (company['gstin'] ?? company['gst'] ?? '').toString().trim();
    final companyState = (company['state'] ?? '').toString().trim();
    final companyContact = (company['managing_director_name'] ?? company['owner'] ?? '').toString().trim();

    // Buyer Delivery Details (MUST represent Buyer Company, never fallback to Vendor)
    final bool sameAsVendorLegacy = (invoice['same_as_vendor'] == 1 || invoice['same_as_vendor'] == true);
    final rawDelName = (invoice['delivery_name'] ?? '').toString().trim();
    final rawDelAddr = (invoice['delivery_address'] ?? '').toString().trim();
    final rawDelState = (invoice['delivery_state'] ?? '').toString().trim();
    final rawDelContact = (invoice['delivery_contact'] ?? '').toString().trim();
    final rawDelPhone = (invoice['delivery_phone'] ?? '').toString().trim();
    final rawDelGstin = (invoice['delivery_gstin'] ?? '').toString().trim();

    final bool deliveryLooksLikeVendor = sameAsVendorLegacy ||
        (rawDelAddr.isNotEmpty && vendorAddress.isNotEmpty && rawDelAddr.toLowerCase() == vendorAddress.toLowerCase() && rawDelName.toLowerCase() == vendorName.toLowerCase());
    final deliveryName = (!deliveryLooksLikeVendor && rawDelName.isNotEmpty) ? rawDelName : companyName;
    final deliveryAddress = (!deliveryLooksLikeVendor && rawDelAddr.isNotEmpty) ? rawDelAddr : companyAddress;
    final deliveryState = (!deliveryLooksLikeVendor && rawDelState.isNotEmpty) ? rawDelState : companyState;
    final deliveryContact = (!deliveryLooksLikeVendor && rawDelContact.isNotEmpty) ? rawDelContact : companyContact;
    final deliveryPhone = (!deliveryLooksLikeVendor && rawDelPhone.isNotEmpty) ? rawDelPhone : companyPhone;
    final deliveryGstin = (!deliveryLooksLikeVendor && rawDelGstin.isNotEmpty) ? rawDelGstin : companyGstin;

    final items = (invoice['items'] as List?) ?? [];
    final double subtotal = (invoice['subtotal'] as num?)?.toDouble() ?? 0.0;
    final String freightPaidBy = CalculationService.normalizeFreightPaidBy(
      invoice['freight_paid_by']?.toString(),
      isSales: false,
    );
    final double rawLoading = (invoice['loading_charges'] as num?)?.toDouble() ?? 0.0;
    final double rawFreight = (invoice['freight_charges'] as num?)?.toDouble() ?? 0.0;
    final double loadingCharges = freightPaidBy == 'None' ? 0.0 : rawLoading;
    final double freightCharges = freightPaidBy == 'None' ? 0.0 : rawFreight;
    final bool freightBilled = CalculationService.shouldAddFreightCharges(freightPaidBy, isSales: false);
    final bool freightDeducted = CalculationService.shouldDeductFreightCharges(freightPaidBy, isSales: false);
    final double taxableAmount = (invoice['taxable_amount'] as num?)?.toDouble() ?? subtotal;
    final bool isInterState = (invoice['is_inter_state'] ?? 0) == 1 || (invoice['is_inter_state'] == true);
    final double cgst = (invoice['cgst_amount'] as num?)?.toDouble() ?? 0.0;
    final double sgst = (invoice['sgst_amount'] as num?)?.toDouble() ?? 0.0;
    final double igst = (invoice['igst_amount'] as num?)?.toDouble() ?? 0.0;
    final double roundOff = (invoice['round_off'] as num?)?.toDouble() ?? 0.0;
    final double grandTotal = (invoice['grand_total'] as num?)?.toDouble() ??
        (taxableAmount + cgst + sgst + igst + roundOff);

    final double weight = (invoice['weight'] as num?)?.toDouble() ?? 0.0;
    final double weightAdj = (invoice['weight_adj'] as num?)?.toDouble() ?? 0.0;
    final double totalWeight = (invoice['total_weight'] as num?)?.toDouble() ?? (weight + weightAdj);

    final vendorBankName = (invoice['vendor_bank_name'] ?? '').toString().trim();
    final vendorAcNo = (invoice['vendor_account_no'] ?? '').toString().trim();
    final vendorIfsc = (invoice['vendor_ifsc'] ?? '').toString().trim();
    final vendorAcType = (invoice['vendor_account_type'] ?? '').toString().trim();
    final vendorBankAddr = (invoice['vendor_bank_address'] ?? '').toString().trim();
    final vendorUpiId = (invoice['vendor_upi_id'] ?? '').toString().trim();
    final chequeNo = (invoice['cheque_no'] ?? '').toString().trim();
    final chequeDate = FormatService.formatDate(invoice['cheque_date']).trim();
    final refNo = (invoice['reference_no'] ?? '').toString().trim();
    final bankDetails = (invoice['bank_details'] ?? '').toString().trim();
    final remarks = (invoice['remarks'] ?? '').toString().trim();
    final paymentAccount = (invoice['payment_account'] ?? '').toString().trim();
    final paymentMode = (invoice['payment_account_type'] ?? invoice['payment_method'] ?? '').toString().trim();
    final purModeClass = CalculationService.classifyPaymentMode(paymentMode);
    final amountInWordsText = _invSvc.amountInWords(grandTotal);

    pdf.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(28),
        build: (pw.Context context) {
          return pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              // Header
              pw.Row(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Expanded(
                    flex: 6,
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text(
                          companyName,
                          style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold, color: PdfColors.teal900),
                        ),
                        if (companyAddress.isNotEmpty)
                          pw.Text(companyAddress, style: const pw.TextStyle(fontSize: 8.5, color: PdfColors.grey800)),
                        if (companyPhone.isNotEmpty)
                          pw.Text('Phone: $companyPhone', style: const pw.TextStyle(fontSize: 8.5, color: PdfColors.grey800)),
                        if (companyGstin.isNotEmpty)
                          pw.Text('GSTIN: $companyGstin', style: const pw.TextStyle(fontSize: 8.5, color: PdfColors.grey800)),
                        if (companyState.isNotEmpty)
                          pw.Text('State: $companyState', style: const pw.TextStyle(fontSize: 8.5, color: PdfColors.grey800)),
                      ],
                    ),
                  ),
                  pw.Expanded(
                    flex: 4,
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.end,
                      children: [
                        pw.Container(
                          padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: pw.BoxDecoration(
                            color: PdfColors.teal800,
                            borderRadius: pw.BorderRadius.circular(4),
                          ),
                          child: pw.Text(
                            'PURCHASE INVOICE',
                            style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold, color: PdfColors.white),
                          ),
                        ),
                        pw.SizedBox(height: 5),
                        pw.Text('Invoice No: $invoiceNo', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 10)),
                        pw.Text('Invoice Date: $invoiceDate', style: const pw.TextStyle(fontSize: 9)),
                        if (purchaseDate.isNotEmpty)
                          pw.Text('Purchase Date: $purchaseDate', style: const pw.TextStyle(fontSize: 9)),
                        if (purchaseId != null)
                          pw.Text('Purchase Ref: PUR-$purchaseId', style: const pw.TextStyle(fontSize: 9)),
                        if (vehicleNo.isNotEmpty)
                          pw.Text('Vehicle No: $vehicleNo', style: const pw.TextStyle(fontSize: 8.5, color: PdfColors.grey800)),
                        if (lrNo.isNotEmpty)
                          pw.Text('LR/RR No: $lrNo', style: const pw.TextStyle(fontSize: 8.5, color: PdfColors.grey800)),
                        if (transporter.isNotEmpty)
                          pw.Text('Transporter: $transporter', style: const pw.TextStyle(fontSize: 8.5, color: PdfColors.grey800)),
                      ],
                    ),
                  ),
                ],
              ),
              pw.SizedBox(height: 8),
              pw.Divider(color: PdfColors.grey400, thickness: 1),
              pw.SizedBox(height: 6),

              // Supplier (Vendor) & Delivery Box
              pw.Container(
                padding: const pw.EdgeInsets.all(8),
                decoration: pw.BoxDecoration(
                  color: PdfColors.grey100,
                  borderRadius: pw.BorderRadius.circular(4),
                ),
                child: pw.Row(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Expanded(
                      child: pw.Column(
                        crossAxisAlignment: pw.CrossAxisAlignment.start,
                        children: [
                          pw.Text(
                            'SUPPLIER / VENDOR DETAILS:',
                            style: pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold, color: PdfColors.teal900),
                          ),
                          pw.SizedBox(height: 2),
                          pw.Text(vendorName, style: pw.TextStyle(fontSize: 10.5, fontWeight: pw.FontWeight.bold)),
                          if (vendorAddress.isNotEmpty) pw.Text(vendorAddress, style: const pw.TextStyle(fontSize: 8.5)),
                          if (vendorContact.isNotEmpty) pw.Text('Contact: $vendorContact', style: const pw.TextStyle(fontSize: 8.5)),
                          if (vendorPhone.isNotEmpty) pw.Text('Phone: $vendorPhone', style: const pw.TextStyle(fontSize: 8.5)),
                          if (vendorGstin.isNotEmpty)
                            pw.Text('GSTIN: $vendorGstin', style: pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold)),
                          if (vendorState.isNotEmpty) pw.Text('State: $vendorState', style: const pw.TextStyle(fontSize: 8.5)),
                        ],
                      ),
                    ),
                    pw.SizedBox(width: 12),
                    pw.Expanded(
                      child: pw.Column(
                        crossAxisAlignment: pw.CrossAxisAlignment.start,
                        children: [
                          pw.Text(
                            'DELIVERY DETAILS (BUYER):',
                            style: pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold, color: PdfColors.teal900),
                          ),
                          pw.SizedBox(height: 2),
                          if (deliveryName.isNotEmpty)
                            pw.Text(deliveryName, style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold)),
                          if (deliveryAddress.isNotEmpty) pw.Text(deliveryAddress, style: const pw.TextStyle(fontSize: 8.5)),
                          if (deliveryContact.isNotEmpty) pw.Text('Contact: $deliveryContact', style: const pw.TextStyle(fontSize: 8.5)),
                          if (deliveryPhone.isNotEmpty) pw.Text('Phone: $deliveryPhone', style: const pw.TextStyle(fontSize: 8.5)),
                          if (deliveryGstin.isNotEmpty)
                            pw.Text('GSTIN: $deliveryGstin', style: pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold)),
                          if (deliveryState.isNotEmpty) pw.Text('State: $deliveryState', style: const pw.TextStyle(fontSize: 8.5)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              pw.SizedBox(height: 10),

              // Purchase Items Table
              pw.Table(
                border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.5),
                columnWidths: {
                  0: const pw.FixedColumnWidth(24),
                  1: const pw.FlexColumnWidth(3.2),
                  2: const pw.FlexColumnWidth(1.3),
                  3: const pw.FlexColumnWidth(2.1),
                  4: const pw.FlexColumnWidth(2.0),
                  5: const pw.FlexColumnWidth(1.0),
                  6: const pw.FlexColumnWidth(1.7),
                },
                children: [
                  pw.TableRow(
                    decoration: const pw.BoxDecoration(color: PdfColors.teal50),
                    children: [
                      _th('#', align: pw.TextAlign.center),
                      _th('Material'),
                      _th('HSN', align: pw.TextAlign.center),
                      _th('Quantity', align: pw.TextAlign.right),
                      _th('Rate', align: pw.TextAlign.right),
                      _th('GST%', align: pw.TextAlign.right),
                      _th('Amount', align: pw.TextAlign.right),
                    ],
                  ),
                  ...items.asMap().entries.map((entry) {
                    final idx = entry.key + 1;
                    final it = entry.value;
                    final desc = CalculationService.formatProductDisplayName(
                      it['description'] ?? 'Material $idx',
                      item: it,
                      product: it['product'],
                    );
                    final hsn = (it['hsn'] ?? '').toString();
                    final double pq = (it['primary_qty'] as num?)?.toDouble() ?? 0.0;
                    final double? sq = (it['secondary_qty'] as num?)?.toDouble();
                    final String pu = (it['primary_unit'] ?? '').toString();
                    final String su = (it['secondary_unit'] ?? '').toString();
                    final double pp = (it['price_per_primary'] as num?)?.toDouble() ?? 0.0;
                    final double? sp = (it['price_per_secondary'] as num?)?.toDouble();
                    final double gRate = (it['gst_rate'] as num?)?.toDouble() ?? 0.0;
                    final double amt = (it['amount'] as num?)?.toDouble() ?? (pq * pp);

                    final qtyText = (sq != null && su.isNotEmpty)
                        ? '${_fmtQty(pq)} $pu\n(${_fmtQty(sq)} $su)'
                        : '${_fmtQty(pq)} $pu';
                    final rateText = (sp != null && su.isNotEmpty)
                        ? '${FormatService.pdfCurrencySymbol}${_fmt(pp)}/$pu\n(${FormatService.pdfCurrencySymbol}${_fmt(sp)}/$su)'
                        : '${FormatService.pdfCurrencySymbol}${_fmt(pp)}/$pu';

                    return pw.TableRow(
                      children: [
                        _td('${it['s_no'] ?? idx}', align: pw.TextAlign.center),
                        _td(desc),
                        _td(hsn.isEmpty ? '-' : hsn, align: pw.TextAlign.center),
                        _td(qtyText.trim(), align: pw.TextAlign.right),
                        _td(rateText.trim(), align: pw.TextAlign.right),
                        _td('${_fmtQty(gRate)}%', align: pw.TextAlign.right),
                        _td('${FormatService.pdfCurrencySymbol} ${_fmt(amt)}', align: pw.TextAlign.right, isBold: true),
                      ],
                    );
                  }),
                ],
              ),
              pw.SizedBox(height: 10),

              // Summary & Bank Details
              pw.Row(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Expanded(
                    flex: 6,
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Container(
                          padding: const pw.EdgeInsets.all(6),
                          decoration: pw.BoxDecoration(
                            color: PdfColors.grey100,
                            borderRadius: pw.BorderRadius.circular(3),
                          ),
                          child: pw.Column(
                            crossAxisAlignment: pw.CrossAxisAlignment.start,
                            children: [
                              pw.Text('Amount in Words:', style: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold, color: PdfColors.grey700)),
                              pw.Text(amountInWordsText, style: pw.TextStyle(fontSize: 8.5, fontStyle: pw.FontStyle.italic, fontWeight: pw.FontWeight.bold)),
                            ],
                          ),
                        ),
                        if (totalWeight != 0 || weight > 0) ...[
                          pw.SizedBox(height: 5),
                          pw.Text(
                            'Weight: ${_fmt(weight)} kg | Adj: ${_fmt(weightAdj)} kg | Total Weight: ${_fmt(totalWeight)} kg',
                            style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey800),
                          ),
                        ],
                        if (paymentAccount.isNotEmpty || paymentMode.isNotEmpty) ...[
                          pw.SizedBox(height: 4),
                          pw.Text(
                            'Payment Account: ${paymentAccount.isEmpty ? '-' : paymentAccount}${paymentMode.isNotEmpty ? ' ($paymentMode)' : ''}',
                            style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey800),
                          ),
                        ],
                        if (purModeClass == 'upi' && (vendorUpiId.isNotEmpty || refNo.isNotEmpty || bankDetails.isNotEmpty)) ...[
                          pw.SizedBox(height: 5),
                          pw.Text('Vendor UPI Details:', style: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold)),
                          pw.Text(
                            [
                              if (vendorUpiId.isNotEmpty) 'UPI ID: $vendorUpiId',
                              if (refNo.isNotEmpty) 'Ref: $refNo',
                              if (vendorUpiId.isEmpty && refNo.isEmpty && bankDetails.isNotEmpty) bankDetails,
                            ].join(' | '),
                            style: const pw.TextStyle(fontSize: 8),
                          ),
                        ] else if (purModeClass == 'cheque' && (vendorBankName.isNotEmpty || vendorAcNo.isNotEmpty || chequeNo.isNotEmpty || bankDetails.isNotEmpty)) ...[
                          pw.SizedBox(height: 5),
                          pw.Text('Vendor Cheque / Bank Details:', style: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold)),
                          if (vendorBankName.isNotEmpty || vendorAcNo.isNotEmpty)
                            pw.Text(
                              'Bank: $vendorBankName | A/C: $vendorAcNo | IFSC: $vendorIfsc',
                              style: const pw.TextStyle(fontSize: 8),
                            ),
                          if (chequeNo.isNotEmpty)
                            pw.Text(
                              'Cheque No: $chequeNo${chequeDate.isNotEmpty ? ' | Date: $chequeDate' : ''}',
                              style: const pw.TextStyle(fontSize: 8),
                            ),
                        ] else if (purModeClass != 'cash' && (vendorBankName.isNotEmpty || vendorAcNo.isNotEmpty || bankDetails.isNotEmpty)) ...[
                          pw.SizedBox(height: 5),
                          pw.Text('Vendor Bank Details:', style: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold)),
                          if (vendorBankName.isNotEmpty || vendorAcNo.isNotEmpty)
                            pw.Text(
                              'Bank: $vendorBankName${vendorAcType.isNotEmpty ? ' ($vendorAcType)' : ''} | A/C: $vendorAcNo | IFSC: $vendorIfsc${vendorBankAddr.isNotEmpty ? '\nAddress: $vendorBankAddr' : ''}${refNo.isNotEmpty ? '\nRef: $refNo' : ''}',
                              style: const pw.TextStyle(fontSize: 8),
                            )
                          else
                            pw.Text(bankDetails, style: const pw.TextStyle(fontSize: 8)),
                        ],
                        if (remarks.isNotEmpty) ...[
                          pw.SizedBox(height: 5),
                          pw.Text('Remarks: $remarks', style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey800)),
                        ],
                      ],
                    ),
                  ),
                  pw.SizedBox(width: 14),
                  pw.Expanded(
                    flex: 4,
                    child: pw.Column(
                      children: [
                        _summaryRow('Item Subtotal', '${FormatService.pdfCurrencySymbol} ${_fmt(subtotal)}'),
                        if (freightPaidBy != 'None' && loadingCharges > 0)
                          _summaryRow(
                            freightBilled
                                ? 'Loading Charges (Buyer)'
                                : (freightDeducted ? 'Less: Loading (Seller)' : 'Loading Charges'),
                            freightDeducted
                                ? '- ${FormatService.pdfCurrencySymbol} ${_fmt(loadingCharges)}'
                                : '${FormatService.pdfCurrencySymbol} ${_fmt(loadingCharges)}',
                          ),
                        if (freightPaidBy != 'None' && freightCharges > 0)
                          _summaryRow(
                            freightBilled
                                ? 'Freight Charges (Buyer)'
                                : (freightDeducted ? 'Less: Freight (Seller)' : 'Freight Charges'),
                            freightDeducted
                                ? '- ${FormatService.pdfCurrencySymbol} ${_fmt(freightCharges)}'
                                : '${FormatService.pdfCurrencySymbol} ${_fmt(freightCharges)}',
                          ),
                        _summaryRow('Taxable Amount', '${FormatService.pdfCurrencySymbol} ${_fmt(taxableAmount)}', isBold: true),
                        pw.Divider(color: PdfColors.grey300, thickness: 0.5),
                        if (isInterState)
                          _summaryRow('IGST', '${FormatService.pdfCurrencySymbol} ${_fmt(igst)}')
                        else ...[
                          _summaryRow('CGST', '${FormatService.pdfCurrencySymbol} ${_fmt(cgst)}'),
                          _summaryRow('SGST', '${FormatService.pdfCurrencySymbol} ${_fmt(sgst)}'),
                        ],
                        if (roundOff.abs() > 0.001) _summaryRow('Round Off', '${FormatService.pdfCurrencySymbol} ${_fmt(roundOff)}'),
                        pw.Divider(color: PdfColors.grey400, thickness: 0.5),
                        pw.Container(
                          padding: const pw.EdgeInsets.symmetric(vertical: 4, horizontal: 6),
                          decoration: pw.BoxDecoration(
                            color: PdfColors.teal50,
                            borderRadius: pw.BorderRadius.circular(3),
                            border: pw.Border.all(color: PdfColors.teal300, width: 0.5),
                          ),
                          child: pw.Row(
                            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                            children: [
                              pw.Text('Grand Total', style: pw.TextStyle(fontSize: 10.5, fontWeight: pw.FontWeight.bold, color: PdfColors.teal900)),
                              pw.Text('${FormatService.pdfCurrencySymbol} ${_fmt(grandTotal)}', style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold, color: PdfColors.teal900)),
                            ],
                          ),
                        ),
                        ...() {
                          final activePays = paymentHistory.where((p) => ((p['amount'] ?? p['paid_amount']) as num?)?.toDouble() != null && (((p['amount'] ?? p['paid_amount']) as num?)!.toDouble() > 0)).toList();
                          double sumPaid = 0.0;
                          double sumDisc = 0.0;
                          for (final p in paymentHistory) {
                            sumPaid += ((p['amount'] ?? p['paid_amount']) as num?)?.toDouble() ?? 0.0;
                            sumDisc += ((p['discount_amount'] ?? p['discount']) as num?)?.toDouble() ?? 0.0;
                          }
                          final invDisc = (invoice['discount'] as num?)?.toDouble() ?? 0.0;
                          final effDisc = sumDisc > 0 ? sumDisc : invDisc;
                          final remBal = CalculationService.calculatePurchaseInvoiceBalance(
                            grandTotal: grandTotal,
                            previousPaid: 0.0,
                            currentPaid: sumPaid,
                            discount: effDisc,
                          );

                          return <pw.Widget>[
                            if (activePays.isNotEmpty) ...[
                              pw.SizedBox(height: 5),
                              pw.Text('Payment History', style: pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold, color: PdfColors.teal900)),
                              pw.SizedBox(height: 2),
                              pw.Table(
                                border: pw.TableBorder.all(color: PdfColors.grey400, width: 0.4),
                                columnWidths: const {
                                  0: pw.FlexColumnWidth(2.4),
                                  1: pw.FlexColumnWidth(4.0),
                                  2: pw.FlexColumnWidth(2.2),
                                },
                                children: [
                                  pw.TableRow(
                                    decoration: const pw.BoxDecoration(color: PdfColors.teal50),
                                    children: [
                                      pw.Padding(padding: const pw.EdgeInsets.all(3), child: pw.Text('Date', style: pw.TextStyle(fontSize: 7.5, fontWeight: pw.FontWeight.bold))),
                                      pw.Padding(padding: const pw.EdgeInsets.all(3), child: pw.Text('Payment Details', style: pw.TextStyle(fontSize: 7.5, fontWeight: pw.FontWeight.bold))),
                                      pw.Padding(padding: const pw.EdgeInsets.all(3), child: pw.Text('Amount', textAlign: pw.TextAlign.right, style: pw.TextStyle(fontSize: 7.5, fontWeight: pw.FontWeight.bold))),
                                    ],
                                  ),
                                  ...activePays.map((p) {
                                    final pDate = FormatService.formatDate(p['payment_date'] ?? p['invoice_date'] ?? p['created_at']);
                                    final pAmt = ((p['amount'] ?? p['paid_amount']) as num?)?.toDouble() ?? 0.0;
                                    final bulkRef = (p['bulk_payment_ref'] ?? '').toString().trim();
                                    final refNo = (p['reference_no'] ?? '').toString().trim();
                                    final acct = (p['payment_account'] ?? '').toString().trim();
                                    final mode = (p['payment_mode'] ?? '').toString().trim();
                                    final details = [
                                      if (bulkRef.isNotEmpty) 'Bulk: $bulkRef' else if (refNo.isNotEmpty) 'Ref: $refNo',
                                      if (acct.isNotEmpty) acct,
                                      if (mode.isNotEmpty && mode.toLowerCase() != acct.toLowerCase()) mode,
                                    ].join(' - ');
                                    return pw.TableRow(
                                      children: [
                                        pw.Padding(padding: const pw.EdgeInsets.all(3), child: pw.Text(pDate, style: const pw.TextStyle(fontSize: 7.5))),
                                        pw.Padding(padding: const pw.EdgeInsets.all(3), child: pw.Text(details.isNotEmpty ? details : 'Payment', style: const pw.TextStyle(fontSize: 7.5))),
                                        pw.Padding(padding: const pw.EdgeInsets.all(3), child: pw.Text('${FormatService.pdfCurrencySymbol} ${_fmt(pAmt)}', textAlign: pw.TextAlign.right, style: pw.TextStyle(fontSize: 7.5, fontWeight: pw.FontWeight.bold))),
                                      ],
                                    );
                                  }),
                                ],
                              ),
                              pw.SizedBox(height: 3),
                              _summaryRow('Total Paid', '${FormatService.pdfCurrencySymbol} ${_fmt(sumPaid)}'),
                            ],
                            if (effDisc > 0) _summaryRow('Discount', '${FormatService.pdfCurrencySymbol} ${_fmt(effDisc)}'),
                            _summaryRow('Balance Due', '${FormatService.pdfCurrencySymbol} ${_fmt(remBal)}', isBold: true),
                          ];
                        }(),
                      ],
                    ),
                  ),
                ],
              ),
              pw.Spacer(),
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [
                  pw.Text('Generated electronically by Trakly', style: const pw.TextStyle(fontSize: 7.5, color: PdfColors.grey600)),
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.center,
                    children: [
                      pw.Container(width: 120, height: 0.5, color: PdfColors.black),
                      pw.SizedBox(height: 3),
                      pw.Text('Authorized Signatory ($companyName)', style: const pw.TextStyle(fontSize: 8)),
                    ],
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );

    return pdf.save();
  }

  Future<void> printPurchaseInvoice({
    required Map<String, dynamic> invoice,
    required Map<String, dynamic> company,
  }) async {
    final bytes = await generatePurchaseInvoicePdf(invoice: invoice, company: company);
    final invoiceNo = (invoice['invoice_no'] ?? 'PUR_INV').toString();
    final jobName = 'PurchaseInvoice_${invoiceNo.replaceAll(RegExp(r'[^\w\-]'), '_')}';
    await Printing.layoutPdf(onLayout: (PdfPageFormat format) async => bytes, name: jobName);
  }

  Future<String> savePurchaseInvoicePdf({
    required Map<String, dynamic> invoice,
    required Map<String, dynamic> company,
  }) async {
    final bytes = await generatePurchaseInvoicePdf(invoice: invoice, company: company);
    final invoiceNo = (invoice['invoice_no'] ?? 'PUR_INV').toString();
    final cleanNo = invoiceNo.replaceAll(RegExp(r'[^\w\-]'), '_');
    return await savePdfBytes(bytes: bytes, baseFilename: 'PurchaseInvoice_$cleanNo');
  }
}
