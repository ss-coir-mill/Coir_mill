// ignore_for_file: prefer_interpolation_to_compose_strings
import '../services/calculation_service.dart';
import '../services/format_service.dart';

double _toD(dynamic v, [double def = 0.0]) {
  if (v == null) return def;
  if (v is num) return v.toDouble();
  return double.tryParse(v.toString()) ?? def;
}

String generateInvoiceHtml(
  Map<String, dynamic> inv,
  Map<String, dynamic> company,
) {
  final List items = inv['items'] ?? [];
  final customer = inv['customer'] ?? {};
  final bool isInterState =
      (inv['is_inter_state'] ?? 0) == 1 || (inv['is_inter_state'] == true);
  final String freightPaidBy = CalculationService.normalizeFreightPaidBy(
    inv['freight_paid_by']?.toString(),
    isSales: true,
  );
  final bool addFreightCharges = CalculationService.shouldAddFreightCharges(
    freightPaidBy,
    isSales: true,
  );
  final bool deductFreightCharges = CalculationService.shouldDeductFreightCharges(
    freightPaidBy,
    isSales: true,
  );
  final double subtotal = _toD(inv['subtotal']);
  final double loading = freightPaidBy == 'None' ? 0.0 : _toD(inv['loading_charges']);
  final double freight = freightPaidBy == 'None' ? 0.0 : _toD(inv['freight_charges']);
  final double taxable = _toD(inv['taxable_amount']);
  final double cgst = _toD(inv['cgst_amount']);
  final double sgst = _toD(inv['sgst_amount']);
  final double igst = _toD(inv['igst_amount']);
  final double grandTotal = _toD(inv['grand_total']);
  final double roundOff = _toD(inv['round_off']);
  final double gstRate = _toD(inv['gst_rate'], 18.0);
  final double weight = _toD(inv['weight']);
  final double weightAdj = _toD(inv['weight_adj']);
  final double totalWeight = _toD(inv['total_weight']);

  // Amount in words
  final int rupees = grandTotal.floor();
  String amtWords = _toWordsHtml(rupees) + ' Rupees Only';

  // Item rows
  final itemRows = items
      .map((item) {
        return '''
      <tr>
        <td class="center">${item['s_no'] ?? ''}</td>
        <td>${CalculationService.formatProductDisplayName(item['description'] ?? '', item: item)}</td>
        <td class="center">${item['hsn'] ?? ''}</td>
        <td class="center">${_fmt(item['qty'])}</td>
        <td class="center">${item['unit'] ?? ''}</td>
        <td class="right">${FormatService.currencySymbol}${_fmt(item['rate'])}</td>
        <td class="right">${FormatService.currencySymbol}${_fmt(item['discount'])}</td>
        <td class="center">${_fmt(item['gst_rate'])}%</td>
        <td class="right">${FormatService.currencySymbol}${_fmt(item['amount'])}</td>
      </tr>''';
      })
      .join('\n');

  // GST rows
  String gstRows = '';
  if (isInterState) {
    gstRows =
        '<tr><td>Total IGST</td><td class="right">${FormatService.currencySymbol}${_fmt(igst)}</td></tr>';
  } else {
    gstRows =
        '''
      <tr><td>Total CGST</td><td class="right">${FormatService.currencySymbol}${_fmt(cgst)}</td></tr>
      <tr><td>Total SGST</td><td class="right">${FormatService.currencySymbol}${_fmt(sgst)}</td></tr>''';
  }

  // Freight section (Sales: Seller = Add, Buyer = Deduct, None = Hidden/0)
  String freightRow = '';
  if (freightPaidBy != 'None' && (freight > 0 || loading > 0)) {
    if (addFreightCharges) {
      if (loading > 0)
        freightRow +=
            '<tr><td>Loading Charges <span class="note">(Seller)</span></td><td class="right">${FormatService.currencySymbol}${_fmt(loading)}</td></tr>';
      if (freight > 0)
        freightRow +=
            '<tr><td>Freight Charges <span class="note">(Seller)</span></td><td class="right">${FormatService.currencySymbol}${_fmt(freight)}</td></tr>';
    } else if (deductFreightCharges) {
      if (loading > 0)
        freightRow +=
            '<tr><td>Less: Loading Charges <span class="note">(Buyer)</span></td><td class="right">-${FormatService.currencySymbol}${_fmt(loading)}</td></tr>';
      if (freight > 0)
        freightRow +=
            '<tr><td>Less: Freight Charges <span class="note">(Buyer)</span></td><td class="right">-${FormatService.currencySymbol}${_fmt(freight)}</td></tr>';
    }
  }

  final String coName = company['company_name'] ?? 'Company Name';
  final String coAddr = company['address'] ?? '';
  final String coPhone = company['phone'] ?? '';
  final String coGst = company['gst'] ?? '';
  final String coEmail = company['email'] ?? '';
  final String paymentMode =
      (inv['payment_account_type'] ?? inv['payment_method'] ?? '').toString().trim();
  final String modeClass = CalculationService.classifyPaymentMode(paymentMode);
  final String rawBankFallback = inv['bank_details'] ?? company['bank_details'] ?? '';
  String bankDetails = '';
  if (modeClass == 'cash') {
    bankDetails = 'Payment Mode: Cash';
  } else if (modeClass == 'upi') {
    final upi = (inv['upi_id'] ?? '').toString().trim();
    final ref = (inv['reference_no'] ?? '').toString().trim();
    if (upi.isNotEmpty || ref.isNotEmpty) {
      bankDetails = [
        if (upi.isNotEmpty) 'UPI ID: $upi',
        if (ref.isNotEmpty) 'Ref: $ref',
      ].join('\n');
    } else {
      bankDetails = rawBankFallback.toString();
    }
  } else if (modeClass == 'cheque') {
    final chqNo = (inv['cheque_no'] ?? '').toString().trim();
    final chqDate = FormatService.formatDate(inv['cheque_date']).trim();
    bankDetails = [
      if (rawBankFallback.toString().trim().isNotEmpty) rawBankFallback.toString().trim(),
      if (chqNo.isNotEmpty) 'Cheque No: $chqNo',
      if (chqDate.isNotEmpty) 'Cheque Date: $chqDate',
    ].join('\n');
  } else {
    final ref = (inv['reference_no'] ?? '').toString().trim();
    bankDetails = [
      if (rawBankFallback.toString().trim().isNotEmpty) rawBankFallback.toString().trim(),
      if (ref.isNotEmpty && !rawBankFallback.toString().contains(ref)) 'Ref: $ref',
    ].join('\n');
  }

  return '''<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="UTF-8"/>
<meta name="viewport" content="width=device-width, initial-scale=1.0"/>
<title>GST Invoice ${inv['invoice_no'] ?? ''}</title>
<style>
  * { box-sizing: border-box; margin: 0; padding: 0; }
  body { font-family: Arial, Helvetica, sans-serif; font-size: 11pt; color: #111; background: #f4f4f4; }

  .page {
    width: 210mm;
    min-height: 297mm;
    margin: 10mm auto;
    background: #fff;
    padding: 12mm 14mm;
    box-shadow: 0 0 12px rgba(0,0,0,.15);
    position: relative;
  }

  /* Header */
  .inv-header { display: flex; align-items: flex-start; border-bottom: 2.5px solid #1a6b3a; padding-bottom: 8px; margin-bottom: 10px; }
  .inv-header .logo { width: 70px; height: 70px; object-fit: contain; margin-right: 12px; }
  .inv-header .co-info { flex: 1; }
  .inv-header .co-info h1 { font-size: 18pt; color: #1a6b3a; margin-bottom: 2px; }
  .inv-header .co-info p { font-size: 9pt; color: #555; line-height: 1.4; }
  .inv-header .inv-meta { text-align: right; min-width: 150px; }
  .inv-header .inv-meta .inv-title { font-size: 15pt; font-weight: bold; color: #1a6b3a; letter-spacing: 1px; }
  .inv-header .inv-meta table { margin-left: auto; font-size: 9.5pt; }
  .inv-header .inv-meta td { padding: 1px 4px; }
  .inv-header .inv-meta td:first-child { font-weight: bold; }

  /* Billed To */
  .billing-block { display: flex; gap: 10px; margin-bottom: 10px; }
  .billing-box { flex: 1; border: 1px solid #c8e6c9; border-radius: 4px; padding: 8px; }
  .billing-box h3 { font-size: 9pt; text-transform: uppercase; color: #1a6b3a; border-bottom: 1px solid #c8e6c9; padding-bottom: 4px; margin-bottom: 5px; }
  .billing-box p { font-size: 9.5pt; line-height: 1.5; }
  .billing-box .name { font-weight: bold; font-size: 11pt; }

  /* Tables */
  table { width: 100%; border-collapse: collapse; margin-bottom: 8px; }
  th { background: #1a6b3a; color: #fff; padding: 5px 6px; font-size: 9.5pt; }
  td { padding: 4px 6px; font-size: 9.5pt; border-bottom: 1px solid #e8e8e8; vertical-align: middle; }
  tr:nth-child(even) td { background: #f9fdf9; }
  .center { text-align: center; }
  .right { text-align: right; }
  .bold { font-weight: bold; }

  /* Section label */
  .section-label { background: #e8f5e9; color: #1a6b3a; font-weight: bold; font-size: 9pt; padding: 3px 6px; text-transform: uppercase; letter-spacing: .5px; margin: 8px 0 4px; }

  /* Transport block */
  .transport-grid { display: grid; grid-template-columns: 1fr 1fr 1fr; gap: 6px; margin-bottom: 8px; }
  .t-cell { border: 1px solid #ddd; border-radius: 3px; padding: 5px 8px; }
  .t-cell .label { font-size: 8pt; color: #777; }
  .t-cell .value { font-size: 10pt; font-weight: bold; }

  .freight-badge { display: inline-block; padding: 2px 8px; border-radius: 12px; font-size: 9pt; font-weight: bold; }
  .freight-buyer { background: #fff3e0; color: #e65100; }
  .freight-company { background: #e8f5e9; color: #2e7d32; }

  /* Totals */
  .totals-block { display: flex; justify-content: flex-end; margin-bottom: 8px; }
  .totals-table { width: 280px; }
  .totals-table td { font-size: 10pt; }
  .totals-table .subtotal-row td { border-top: 1px solid #ccc; }
  .totals-table .grand-row td { background: #1a6b3a !important; color: #fff; font-weight: bold; font-size: 12pt; border-radius: 2px; }
  .company-expense td { color: #aaa; font-style: italic; }
  .note { font-size: 8pt; }

  /* Amount words */
  .amount-words { border: 1px solid #c8e6c9; border-radius: 4px; padding: 6px 10px; margin-bottom: 10px; font-style: italic; font-size: 9.5pt; color: #333; }
  .amount-words span { font-weight: bold; color: #1a6b3a; }

  /* Footer */
  .footer-block { display: flex; justify-content: space-between; margin-top: 16px; border-top: 1px solid #ddd; padding-top: 10px; }
  .bank-details { flex: 1; font-size: 9pt; line-height: 1.6; }
  .bank-details h4 { color: #1a6b3a; margin-bottom: 4px; }
  .sign-block { text-align: center; width: 160px; }
  .sign-block .sign-line { border-top: 1px solid #333; margin-top: 40px; padding-top: 4px; font-size: 9pt; }

  /* Remarks */
  .remarks { font-size: 9pt; color: #555; border-top: 1px dashed #ccc; margin-top: 6px; padding-top: 6px; }

  /* Print button */
  .no-print { text-align: center; padding: 16px; }
  .btn-print { background: #1a6b3a; color: white; border: none; padding: 10px 28px; font-size: 13pt; border-radius: 6px; cursor: pointer; margin: 4px; }
  .btn-print:hover { background: #145e30; }
  .btn-download { background: #1565c0; color: white; border: none; padding: 10px 28px; font-size: 13pt; border-radius: 6px; cursor: pointer; margin: 4px; }

  @media print {
    body { background: none; }
    .page { margin: 0; box-shadow: none; padding: 8mm 10mm; width: 100%; }
    .no-print { display: none !important; }
    @page { size: A4; margin: 8mm; }
  }
</style>
</head>
<body>

<div class="no-print">
  <button class="btn-print" onclick="window.print()">🖨️ Print / Save as PDF</button>
</div>

<div class="page">

  <!-- HEADER -->
  <div class="inv-header">
    <div class="co-info">
      <h1>$coName</h1>
      <p>$coAddr</p>
      <p>📞 $coPhone &nbsp;&nbsp; ✉️ $coEmail</p>
      <p><strong>GSTIN:</strong> $coGst</p>
    </div>
    <div class="inv-meta">
      <div class="inv-title">TAX INVOICE</div>
      <br/>
      <table>
        <tr><td>Invoice No:</td><td><strong>${inv['invoice_no'] ?? ''}</strong></td></tr>
                <tr><td>Date:</td><td>${FormatService.formatDate(inv['date'])}</td></tr>
        ${(inv['sale_order_date'] ?? '').toString().trim().isNotEmpty ? '<tr><td>Sales Order Date:</td><td>${FormatService.formatDate(inv['sale_order_date'])}</td></tr>' : ''}
        ${inv['due_date']?.toString().isNotEmpty == true ? '<tr><td>Due Date:</td><td>${FormatService.formatDate(inv['due_date'])}</td></tr>' : ''}
        ${inv['e_way_bill_no']?.toString().isNotEmpty == true ? '<tr><td>E-Way Bill:</td><td>${inv['e_way_bill_no']}</td></tr>' : ''}
        ${inv['irn']?.toString().isNotEmpty == true ? '<tr><td>IRN:</td><td>${inv['irn']}</td></tr>' : ''}
        ${inv['payment_terms']?.toString().isNotEmpty == true ? '<tr><td>Terms:</td><td>${inv['payment_terms']}</td></tr>' : ''}

      </table>
    </div>
  </div>

  <!-- BILLED TO -->
  <div class="billing-block">
    <div class="billing-box">
      <h3>Billed To</h3>
      <p class="name">${customer['name_board'] ?? ''}</p>
      <p>GSTIN: ${customer['gstin'] ?? 'Unregistered'}</p>
      <p>${customer['address'] ?? ''}</p>
      <p>State: ${customer['state'] ?? ''}</p>
      <p>Contact: ${customer['contact_person'] ?? ''} &nbsp; 📞 ${customer['phone'] ?? ''}</p>
    </div>
    ${inv['ship_name']?.toString().isNotEmpty == true ? """
    <div class="billing-box">
      <h3>Ship To</h3>
      <p class="name">${inv['ship_name'] ?? ''}</p>
      <p>GSTIN: ${inv['ship_gstin'] ?? 'Unregistered'}</p>
      <p>${inv['ship_address'] ?? ''}</p>
      <p>State: ${inv['ship_state'] ?? ''}</p>
      <p>Contact: ${inv['ship_contact'] ?? ''} &nbsp; 📞 ${inv['ship_phone'] ?? ''}</p>
    </div>
    """ : ''}
    <div class="billing-box">
      <h3>Transport Details</h3>
      <p><strong>Vehicle No:</strong> ${inv['vehicle_no'] ?? '-'}</p>
      <p><strong>LR / RR No:</strong> ${inv['lr_no'] ?? '-'}</p>
      <p><strong>Transporter:</strong> ${inv['transporter'] ?? '-'}</p>
      <p><strong>Gross Weight:</strong> ${_fmt(weight)} kg &nbsp; Adj: ${weightAdj >= 0 ? '+' : ''}${_fmt(weightAdj)} kg</p>
      <p><strong>Net Weight:</strong> ${_fmt(totalWeight)} kg</p>
      <p><strong>Freight Paid By:</strong>&nbsp;
        <span class="freight-badge ${addFreightCharges ? 'freight-buyer' : 'freight-company'}">$freightPaidBy</span>
      </p>
    </div>
  </div>

  <!-- ITEMS TABLE -->
  <div class="section-label">Item Details</div>
  <table>
    <thead>
      <tr>
        <th style="width:32px">S.No</th>
        <th>Description of Goods</th>
        <th style="width:70px">HSN/SAC</th>
        <th style="width:50px">Qty</th>
        <th style="width:40px">Unit</th>
        <th style="width:60px">Rate</th>
        <th style="width:60px">Disc.</th>
        <th style="width:60px">GST%</th>
        <th style="width:90px">Amount</th>
      </tr>
    </thead>
    <tbody>
$itemRows
    </tbody>
    <tfoot>
      <tr>
        <td colspan="8" class="right bold">Sub Total</td>
        <td class="right bold">${FormatService.currencySymbol}${_fmt(subtotal)}</td>
      </tr>
    </tfoot>
  </table>

  <!-- TOTALS + GST -->
  <div class="totals-block">
    <table class="totals-table">
      <tr><td>Sub Total</td><td class="right">${FormatService.currencySymbol}${_fmt(subtotal)}</td></tr>
      $freightRow
      <tr class="subtotal-row"><td>Taxable Amount</td><td class="right">${FormatService.currencySymbol}${_fmt(taxable)}</td></tr>
      $gstRows
      ${roundOff.abs() > 0.001 ? '<tr><td>Round Off</td><td class="right">${roundOff > 0 ? '+' : ''}${_fmt(roundOff)}</td></tr>' : ''}
      <tr class="grand-row"><td>GRAND TOTAL</td><td class="right">${FormatService.currencySymbol}${grandTotal.toStringAsFixed(0)}</td></tr>
    </table>
  </div>

  <!-- AMOUNT IN WORDS -->
  <div class="amount-words">
    Amount in words: <span>$amtWords</span>
  </div>

  <!-- FOOTER -->
  <div class="footer-block">
    <div class="bank-details">
      <h4>Payment Details</h4>
      <pre style="font-family:Arial; font-size:9pt; white-space:pre-wrap;">$bankDetails</pre>
    </div>
    <div class="sign-block">
      <div class="sign-line">Authorized Signatory<br/><strong>$coName</strong></div>
    </div>
  </div>

  ${(inv['remarks'] ?? '').isNotEmpty ? '<div class="remarks"><strong>Remarks / Terms:</strong> ${inv['remarks']}</div>' : ''}

</div><!-- end .page -->

</body>
</html>
''';
}

String _fmt(dynamic v) {
  if (v == null) return '0.00';
  if (v is num) return v.toDouble().toStringAsFixed(2);
  final d = double.tryParse(v.toString()) ?? 0.0;
  return d.toStringAsFixed(2);
}

String _toWordsHtml(int n) {
  if (n == 0) return 'Zero';
  const ones = [
    '',
    'One',
    'Two',
    'Three',
    'Four',
    'Five',
    'Six',
    'Seven',
    'Eight',
    'Nine',
    'Ten',
    'Eleven',
    'Twelve',
    'Thirteen',
    'Fourteen',
    'Fifteen',
    'Sixteen',
    'Seventeen',
    'Eighteen',
    'Nineteen',
  ];
  const tens = [
    '',
    '',
    'Twenty',
    'Thirty',
    'Forty',
    'Fifty',
    'Sixty',
    'Seventy',
    'Eighty',
    'Ninety',
  ];
  String result = '';
  if (n >= 10000000) {
    result += '${_toWordsHtml(n ~/ 10000000)} Crore ';
    n %= 10000000;
  }
  if (n >= 100000) {
    result += '${_toWordsHtml(n ~/ 100000)} Lakh ';
    n %= 100000;
  }
  if (n >= 1000) {
    result += '${_toWordsHtml(n ~/ 1000)} Thousand ';
    n %= 1000;
  }
  if (n >= 100) {
    result += '${_toWordsHtml(n ~/ 100)} Hundred ';
    n %= 100;
  }
  if (n >= 20) {
    result += '${tens[n ~/ 10]} ';
    n %= 10;
  }
  if (n > 0) {
    result += ones[n];
  }
  return result.trim();
}
