import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:url_launcher/url_launcher.dart';
import 'pdf_invoice_service.dart';

enum LedgerExportPeriod {
  specificDay,
  dateRange,
  monthly,
  quarterly,
  yearly,
}

enum LedgerExportFormat {
  pdf,
  csv,
}

class DailyLedgerExportPeriodRange {
  final LedgerExportPeriod period;
  final String fromDate; // yyyy-MM-dd
  final String toDate; // yyyy-MM-dd
  final String displayLabel;
  final String periodTitle;
  final String fileSlug;

  const DailyLedgerExportPeriodRange({
    required this.period,
    required this.fromDate,
    required this.toDate,
    required this.displayLabel,
    required this.periodTitle,
    required this.fileSlug,
  });
}

class DailyLedgerSummary {
  final double totalCredit;
  final double totalDebit;
  final double netBalance;
  final int transactionCount;
  final Map<String, double> incomeByModule;
  final Map<String, double> expenseByModule;
  final Map<String, double> creditByAccount;
  final Map<String, double> debitByAccount;

  const DailyLedgerSummary({
    required this.totalCredit,
    required this.totalDebit,
    required this.netBalance,
    required this.transactionCount,
    required this.incomeByModule,
    required this.expenseByModule,
    required this.creditByAccount,
    required this.debitByAccount,
  });
}

class DailyLedgerExportResult {
  final String path;
  final String filename;
  final int recordCount;
  final LedgerExportFormat format;
  final DailyLedgerExportPeriodRange range;

  const DailyLedgerExportResult({
    required this.path,
    required this.filename,
    required this.recordCount,
    required this.format,
    required this.range,
  });
}

class DailyLedgerExportService {
  static final DailyLedgerExportService _instance = DailyLedgerExportService._internal();
  factory DailyLedgerExportService() => _instance;
  DailyLedgerExportService._internal();

  static const List<String> monthNames = [
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];

  static const List<String> quarterLabels = [
    'Q1 (Jan - Mar)',
    'Q2 (Apr - Jun)',
    'Q3 (Jul - Sep)',
    'Q4 (Oct - Dec)',
  ];

  /// Pure date-range resolver for Specific Day, From/To Range, Monthly, Quarterly, and Yearly exports.
  static DailyLedgerExportPeriodRange resolveExportDateRange({
    required LedgerExportPeriod period,
    DateTime? specificDay,
    DateTime? fromDate,
    DateTime? toDate,
    int? year,
    int? month,
    int? quarter,
  }) {
    final now = DateTime.now();
    final apiFmt = DateFormat('yyyy-MM-dd');
    final dispFmt = DateFormat('dd MMM yyyy');

    switch (period) {
      case LedgerExportPeriod.specificDay:
        final d = specificDay ?? now;
        final dayOnly = DateTime(d.year, d.month, d.day);
        final iso = apiFmt.format(dayOnly);
        return DailyLedgerExportPeriodRange(
          period: period,
          fromDate: iso,
          toDate: iso,
          displayLabel: dispFmt.format(dayOnly),
          periodTitle: 'Daily Report',
          fileSlug: 'Day_$iso',
        );

      case LedgerExportPeriod.dateRange:
        var start = fromDate ?? DateTime(now.year, now.month, 1);
        var end = toDate ?? now;
        start = DateTime(start.year, start.month, start.day);
        end = DateTime(end.year, end.month, end.day);
        if (start.isAfter(end)) {
          final tmp = start;
          start = end;
          end = tmp;
        }
        final fromIso = apiFmt.format(start);
        final toIso = apiFmt.format(end);
        return DailyLedgerExportPeriodRange(
          period: period,
          fromDate: fromIso,
          toDate: toIso,
          displayLabel: '${dispFmt.format(start)} to ${dispFmt.format(end)}',
          periodTitle: 'Custom Date Range Report',
          fileSlug: 'Range_${fromIso}_to_$toIso',
        );

      case LedgerExportPeriod.monthly:
        final y = year ?? now.year;
        final m = (month ?? now.month).clamp(1, 12);
        final start = DateTime(y, m, 1);
        final end = DateTime(y, m + 1, 0);
        final monthStr = monthNames[m - 1];
        final ymSlug = '$y-${m.toString().padLeft(2, '0')}';
        return DailyLedgerExportPeriodRange(
          period: period,
          fromDate: apiFmt.format(start),
          toDate: apiFmt.format(end),
          displayLabel: '$monthStr $y (${dispFmt.format(start)} to ${dispFmt.format(end)})',
          periodTitle: 'Monthly Report ($monthStr $y)',
          fileSlug: 'Monthly_$ymSlug',
        );

      case LedgerExportPeriod.quarterly:
        final y = year ?? now.year;
        final currentQuarter = ((now.month - 1) ~/ 3) + 1;
        final q = (quarter ?? currentQuarter).clamp(1, 4);
        final startMonth = (q - 1) * 3 + 1;
        final endMonth = q * 3;
        final start = DateTime(y, startMonth, 1);
        final end = DateTime(y, endMonth + 1, 0);
        final qLabel = quarterLabels[q - 1];
        return DailyLedgerExportPeriodRange(
          period: period,
          fromDate: apiFmt.format(start),
          toDate: apiFmt.format(end),
          displayLabel: '$qLabel $y (${dispFmt.format(start)} to ${dispFmt.format(end)})',
          periodTitle: 'Quarterly Report ($qLabel $y)',
          fileSlug: 'Quarterly_${y}_Q$q',
        );

      case LedgerExportPeriod.yearly:
        final y = year ?? now.year;
        final start = DateTime(y, 1, 1);
        final end = DateTime(y, 12, 31);
        return DailyLedgerExportPeriodRange(
          period: period,
          fromDate: apiFmt.format(start),
          toDate: apiFmt.format(end),
          displayLabel: 'Year $y (01 Jan $y to 31 Dec $y)',
          periodTitle: 'Yearly Report ($y)',
          fileSlug: 'Yearly_$y',
        );
    }
  }

  /// Computes KPI totals and module/account breakdowns from filtered transaction rows.
  static DailyLedgerSummary computeSummary(List<Map<String, dynamic>> transactions) {
    double totalCredit = 0.0;
    double totalDebit = 0.0;
    final Map<String, double> incomeByModule = {};
    final Map<String, double> expenseByModule = {};
    final Map<String, double> creditByAccount = {};
    final Map<String, double> debitByAccount = {};

    for (final txn in transactions) {
      final amount = (txn['amount'] as num?)?.toDouble() ??
          double.tryParse(txn['amount']?.toString() ?? '0') ??
          0.0;
      final txnType = (txn['txn_type'] ?? '').toString().trim();
      final module = ((txn['module'] ?? '').toString().trim().isNotEmpty)
          ? txn['module'].toString().trim()
          : 'General';
      final account = ((txn['payment_account'] ?? '').toString().trim().isNotEmpty)
          ? txn['payment_account'].toString().trim()
          : 'Unassigned';

      if (txnType == 'Credit') {
        totalCredit += amount;
        incomeByModule[module] = (incomeByModule[module] ?? 0.0) + amount;
        creditByAccount[account] = (creditByAccount[account] ?? 0.0) + amount;
      } else if (txnType == 'Debit') {
        totalDebit += amount;
        expenseByModule[module] = (expenseByModule[module] ?? 0.0) + amount;
        debitByAccount[account] = (debitByAccount[account] ?? 0.0) + amount;
      }
    }

    return DailyLedgerSummary(
      totalCredit: totalCredit,
      totalDebit: totalDebit,
      netBalance: totalCredit - totalDebit,
      transactionCount: transactions.length,
      incomeByModule: incomeByModule,
      expenseByModule: expenseByModule,
      creditByAccount: creditByAccount,
      debitByAccount: debitByAccount,
    );
  }

  static String _formatDisplayDate(dynamic rawDate) {
    final s = (rawDate ?? '').toString().trim();
    if (s.isEmpty) return '-';
    final parsed = DateTime.tryParse(s);
    if (parsed != null) {
      return DateFormat('dd-MM-yyyy').format(parsed);
    }
    return s.split('T').first;
  }

  static String _verificationStatus(Map<String, dynamic> txn) {
    bool isTrue(dynamic v) => v == true || v == 1 || v == '1' || v == 'true';
    if (isTrue(txn['is_rejected'])) return 'Rejected';
    if (isTrue(txn['is_verified']) || isTrue(txn['is_locked'])) return 'Verified';
    return 'Unverified';
  }

  static String _csvEscape(dynamic value) {
    final raw = (value ?? '').toString();
    final safe = raw.replaceAll('\r\n', ' ').replaceAll('\n', ' ').replaceAll('\r', ' ');
    if (safe.contains(',') || safe.contains('"')) {
      return '"${safe.replaceAll('"', '""')}"';
    }
    return safe;
  }

  /// Generates CSV string containing summary report, module breakdowns, and transaction records.
  static String buildDailyLedgerCsv({
    required List<Map<String, dynamic>> transactions,
    required DailyLedgerExportPeriodRange range,
    required Map<String, dynamic> company,
    String? filterAccount,
    String? filterTxnType,
    String? filterModule,
  }) {
    final summary = computeSummary(transactions);
    final companyName = (company['company_name'] ?? company['name'] ?? 'Company').toString().trim();
    final generatedAt = DateFormat('dd-MM-yyyy hh:mm a').format(DateTime.now());
    final buf = StringBuffer();

    void writeRow(List<dynamic> cols) {
      buf.writeln(cols.map(_csvEscape).join(','));
    }

    writeRow(['DAILY LEDGER TRANSACTION RECORDS & FINANCIAL REPORT']);
    writeRow(['Company', companyName]);
    writeRow(['Report Period', range.periodTitle]);
    writeRow(['Date Range', '${range.fromDate} to ${range.toDate}']);
    writeRow(['Account Filter', (filterAccount == null || filterAccount.isEmpty) ? 'All Accounts' : filterAccount]);
    writeRow(['Type Filter', (filterTxnType == null || filterTxnType.isEmpty) ? 'All (Credit & Debit)' : filterTxnType]);
    writeRow(['Module Filter', (filterModule == null || filterModule.isEmpty) ? 'All Modules' : filterModule]);
    writeRow(['Generated On', generatedAt]);
    buf.writeln();

    writeRow(['FINANCIAL SUMMARY']);
    writeRow(['Total Income (Credit)', summary.totalCredit.toStringAsFixed(2)]);
    writeRow(['Total Expense (Debit)', summary.totalDebit.toStringAsFixed(2)]);
    writeRow(['Net Balance', summary.netBalance.toStringAsFixed(2)]);
    writeRow(['Transaction Count', summary.transactionCount]);
    buf.writeln();

    if (summary.incomeByModule.isNotEmpty || summary.expenseByModule.isNotEmpty) {
      writeRow(['MODULE BREAKDOWN']);
      writeRow(['Type', 'Module', 'Amount']);
      summary.incomeByModule.forEach((mod, amt) {
        writeRow(['Income (Credit)', mod, amt.toStringAsFixed(2)]);
      });
      summary.expenseByModule.forEach((mod, amt) {
        writeRow(['Expense (Debit)', mod, amt.toStringAsFixed(2)]);
      });
      buf.writeln();
    }

    writeRow(['LEDGER TRANSACTION RECORDS']);
    writeRow([
      'Txn ID',
      'Date',
      'Module',
      'Category',
      'Detail / Party',
      'Payment Account',
      'Type',
      'Credit (+)',
      'Debit (-)',
      'Balance After',
      'Reference / Mode',
      'Description',
      'Status',
    ]);

    for (final txn in transactions) {
      final txnType = (txn['txn_type'] ?? '').toString();
      final amount = (txn['amount'] as num?)?.toDouble() ??
          double.tryParse(txn['amount']?.toString() ?? '0') ??
          0.0;
      final balAfter = (txn['balance_after'] as num?)?.toDouble();
      writeRow([
        txn['id'] ?? '',
        _formatDisplayDate(txn['txn_date']),
        txn['module'] ?? '',
        txn['category'] ?? '',
        txn['detail'] ?? '',
        txn['payment_account'] ?? '',
        txnType,
        txnType == 'Credit' ? amount.toStringAsFixed(2) : '',
        txnType == 'Debit' ? amount.toStringAsFixed(2) : '',
        balAfter != null ? balAfter.toStringAsFixed(2) : '',
        txn['reference'] ?? '',
        txn['description'] ?? '',
        _verificationStatus(txn),
      ]);
    }

    return buf.toString();
  }

  /// Generates landscape A4 PDF with financial summary, module/account breakdowns, and itemized transactions.
  Future<Uint8List> generateDailyLedgerPdf({
    required List<Map<String, dynamic>> transactions,
    required DailyLedgerExportPeriodRange range,
    required Map<String, dynamic> company,
    String? filterAccount,
    String? filterTxnType,
    String? filterModule,
  }) async {
    final pdf = pw.Document();
    final summary = computeSummary(transactions);

    final companyName = (company['company_name'] ?? company['name'] ?? 'Company Account').toString().trim();
    final companyAddress = (company['address'] ?? '').toString().trim();
    final companyPhone = (company['phone'] ?? '').toString().trim();
    final companyGstin = (company['gstin'] ?? '').toString().trim();
    final generatedAt = DateFormat('dd MMM yyyy, hh:mm a').format(DateTime.now());
    final numFmt = NumberFormat('#,##0.00', 'en_IN');

    String fmtAmt(double v) => 'Rs. ${numFmt.format(v)}';

    final filterParts = <String>[
      'Account: ${(filterAccount == null || filterAccount.isEmpty) ? 'All' : filterAccount}',
      'Type: ${(filterTxnType == null || filterTxnType.isEmpty) ? 'All' : filterTxnType}',
      'Module: ${(filterModule == null || filterModule.isEmpty) ? 'All' : filterModule}',
    ];

    final allAccounts = <String>{
      ...summary.creditByAccount.keys,
      ...summary.debitByAccount.keys,
    }.toList()
      ..sort();

    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4.landscape,
        margin: const pw.EdgeInsets.all(24),
        header: (context) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Expanded(
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(
                        companyName,
                        style: pw.TextStyle(
                          fontSize: 15,
                          fontWeight: pw.FontWeight.bold,
                          color: PdfColors.teal900,
                        ),
                      ),
                      if (companyAddress.isNotEmpty)
                        pw.Text(companyAddress, style: const pw.TextStyle(fontSize: 8.5, color: PdfColors.grey700)),
                      if (companyPhone.isNotEmpty || companyGstin.isNotEmpty)
                        pw.Text(
                          [
                            if (companyPhone.isNotEmpty) 'Ph: $companyPhone',
                            if (companyGstin.isNotEmpty) 'GSTIN: $companyGstin',
                          ].join(' | '),
                          style: const pw.TextStyle(fontSize: 8.5, color: PdfColors.grey700),
                        ),
                    ],
                  ),
                ),
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.end,
                  children: [
                    pw.Container(
                      padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: pw.BoxDecoration(
                        color: PdfColors.teal800,
                        borderRadius: pw.BorderRadius.circular(4),
                      ),
                      child: pw.Text(
                        'DAILY LEDGER & FINANCIAL REPORT',
                        style: pw.TextStyle(
                          fontSize: 11,
                          fontWeight: pw.FontWeight.bold,
                          color: PdfColors.white,
                        ),
                      ),
                    ),
                    pw.SizedBox(height: 4),
                    pw.Text(
                      range.periodTitle,
                      style: pw.TextStyle(fontSize: 9.5, fontWeight: pw.FontWeight.bold),
                    ),
                    pw.Text(
                      'Period: ${range.displayLabel}',
                      style: const pw.TextStyle(fontSize: 8.5, color: PdfColors.grey800),
                    ),
                  ],
                ),
              ],
            ),
            pw.SizedBox(height: 6),
            pw.Container(
              width: double.infinity,
              padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: pw.BoxDecoration(
                color: PdfColors.grey100,
                borderRadius: pw.BorderRadius.circular(3),
              ),
              child: pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Text(
                    'Filters: ${filterParts.join('  |  ')}',
                    style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey800),
                  ),
                  pw.Text(
                    'Generated: $generatedAt',
                    style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700),
                  ),
                ],
              ),
            ),
            pw.SizedBox(height: 10),
          ],
        ),
        footer: (context) => pw.Container(
          margin: const pw.EdgeInsets.only(top: 8),
          child: pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Text(
                'Daily Ledger Report • ${range.fromDate} to ${range.toDate}',
                style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey600),
              ),
              pw.Text(
                'Page ${context.pageNumber} of ${context.pagesCount}',
                style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey600),
              ),
            ],
          ),
        ),
        build: (context) => [
          // KPI Summary Row
          pw.Row(
            children: [
              _buildKpiBox('Total Income (Credit)', fmtAmt(summary.totalCredit), PdfColors.green800, PdfColors.green50),
              pw.SizedBox(width: 8),
              _buildKpiBox('Total Expense (Debit)', fmtAmt(summary.totalDebit), PdfColors.red800, PdfColors.red50),
              pw.SizedBox(width: 8),
              _buildKpiBox(
                'Net Cash Flow',
                fmtAmt(summary.netBalance),
                summary.netBalance >= 0 ? PdfColors.teal900 : PdfColors.orange900,
                summary.netBalance >= 0 ? PdfColors.teal50 : PdfColors.orange50,
              ),
              pw.SizedBox(width: 8),
              _buildKpiBox('Total Records', '${summary.transactionCount}', PdfColors.blueGrey800, PdfColors.blueGrey50),
            ],
          ),
          pw.SizedBox(height: 14),

          // Module Breakdown Row (if data exists)
          if (summary.incomeByModule.isNotEmpty || summary.expenseByModule.isNotEmpty) ...[
            pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Expanded(
                  child: _buildBreakdownTable(
                    'Income by Module',
                    summary.incomeByModule,
                    fmtAmt,
                    PdfColors.green800,
                    PdfColors.green50,
                  ),
                ),
                pw.SizedBox(width: 12),
                pw.Expanded(
                  child: _buildBreakdownTable(
                    'Expense by Module',
                    summary.expenseByModule,
                    fmtAmt,
                    PdfColors.red800,
                    PdfColors.red50,
                  ),
                ),
              ],
            ),
            pw.SizedBox(height: 12),
          ],

          // Payment Account Summary
          if (allAccounts.isNotEmpty) ...[
            pw.Text(
              'Payment Account Summary',
              style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold, color: PdfColors.teal900),
            ),
            pw.SizedBox(height: 4),
            pw.TableHelper.fromTextArray(
              headerStyle: pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold, color: PdfColors.white),
              headerDecoration: const pw.BoxDecoration(color: PdfColors.blueGrey700),
              cellStyle: const pw.TextStyle(fontSize: 8.5),
              cellPadding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.5),
              headers: ['Payment Account', 'Total Credit (+)', 'Total Debit (-)', 'Period Net'],
              cellAlignments: {
                0: pw.Alignment.centerLeft,
                1: pw.Alignment.centerRight,
                2: pw.Alignment.centerRight,
                3: pw.Alignment.centerRight,
              },
              data: allAccounts.map((acc) {
                final cr = summary.creditByAccount[acc] ?? 0.0;
                final dr = summary.debitByAccount[acc] ?? 0.0;
                return [acc, fmtAmt(cr), fmtAmt(dr), fmtAmt(cr - dr)];
              }).toList(),
            ),
            pw.SizedBox(height: 14),
          ],

          // Itemized Transactions Table
          pw.Text(
            'Ledger Transaction Records (${transactions.length})',
            style: pw.TextStyle(fontSize: 10.5, fontWeight: pw.FontWeight.bold, color: PdfColors.teal900),
          ),
          pw.SizedBox(height: 6),
          if (transactions.isEmpty)
            pw.Container(
              padding: const pw.EdgeInsets.all(16),
              decoration: pw.BoxDecoration(
                color: PdfColors.grey100,
                border: pw.Border.all(color: PdfColors.grey300),
                borderRadius: pw.BorderRadius.circular(4),
              ),
              child: pw.Center(
                child: pw.Text(
                  'No transactions recorded for ${range.displayLabel} with the selected filters.',
                  style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey700),
                ),
              ),
            )
          else
            pw.TableHelper.fromTextArray(
              headerCount: 1,
              headerStyle: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold, color: PdfColors.white),
              headerDecoration: const pw.BoxDecoration(color: PdfColors.teal800),
              cellStyle: const pw.TextStyle(fontSize: 7.5),
              oddRowDecoration: const pw.BoxDecoration(color: PdfColors.grey50),
              cellPadding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 4),
              border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.5),
              columnWidths: {
                0: const pw.FixedColumnWidth(54),
                1: const pw.FixedColumnWidth(32),
                2: const pw.FlexColumnWidth(1.3),
                3: const pw.FlexColumnWidth(1.8),
                4: const pw.FlexColumnWidth(1.1),
                5: const pw.FlexColumnWidth(1.2),
                6: const pw.FixedColumnWidth(62),
                7: const pw.FixedColumnWidth(62),
                8: const pw.FixedColumnWidth(64),
              },
              cellAlignments: {
                0: pw.Alignment.centerLeft,
                1: pw.Alignment.center,
                2: pw.Alignment.centerLeft,
                3: pw.Alignment.centerLeft,
                4: pw.Alignment.centerLeft,
                5: pw.Alignment.centerLeft,
                6: pw.Alignment.centerRight,
                7: pw.Alignment.centerRight,
                8: pw.Alignment.centerRight,
              },
              headers: [
                'Date',
                'ID',
                'Module / Category',
                'Particulars / Description',
                'Account',
                'Reference',
                'Credit (+)',
                'Debit (-)',
                'Balance',
              ],
              data: transactions.map((txn) {
                final txnType = (txn['txn_type'] ?? '').toString();
                final amount = (txn['amount'] as num?)?.toDouble() ??
                    double.tryParse(txn['amount']?.toString() ?? '0') ??
                    0.0;
                final balAfter = (txn['balance_after'] as num?)?.toDouble();
                final mod = (txn['module'] ?? '').toString().trim();
                final cat = (txn['category'] ?? '').toString().trim();
                final modCat = [mod, if (cat.isNotEmpty && cat != mod) cat].join(' / ');
                final detail = (txn['detail'] ?? '').toString().trim();
                final desc = (txn['description'] ?? '').toString().trim();
                final particulars = (detail.isNotEmpty && desc.isNotEmpty && detail != desc)
                    ? '$detail ($desc)'
                    : (detail.isNotEmpty ? detail : (desc.isNotEmpty ? desc : '-'));
                return [
                  _formatDisplayDate(txn['txn_date']),
                  '#${txn['id'] ?? ''}',
                  modCat.isNotEmpty ? modCat : '-',
                  particulars,
                  (txn['payment_account'] ?? '-').toString(),
                  (txn['reference'] ?? '-').toString(),
                  txnType == 'Credit' ? fmtAmt(amount) : '-',
                  txnType == 'Debit' ? fmtAmt(amount) : '-',
                  balAfter != null ? fmtAmt(balAfter) : '-',
                ];
              }).toList(),
            ),
        ],
      ),
    );

    return pdf.save();
  }

  pw.Widget _buildKpiBox(String title, String value, PdfColor textColor, PdfColor bgColor) {
    return pw.Expanded(
      child: pw.Container(
        padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: pw.BoxDecoration(
          color: bgColor,
          borderRadius: pw.BorderRadius.circular(4),
          border: pw.Border.all(color: PdfColors.grey300, width: 0.5),
        ),
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text(title, style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700)),
            pw.SizedBox(height: 3),
            pw.Text(
              value,
              style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold, color: textColor),
            ),
          ],
        ),
      ),
    );
  }

  pw.Widget _buildBreakdownTable(
    String title,
    Map<String, double> data,
    String Function(double) fmtAmt,
    PdfColor headerColor,
    PdfColor accentBg,
  ) {
    final entries = data.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Text(
          title,
          style: pw.TextStyle(fontSize: 9.5, fontWeight: pw.FontWeight.bold, color: headerColor),
        ),
        pw.SizedBox(height: 4),
        if (entries.isEmpty)
          pw.Container(
            width: double.infinity,
            padding: const pw.EdgeInsets.all(8),
            decoration: pw.BoxDecoration(
              color: accentBg,
              borderRadius: pw.BorderRadius.circular(3),
              border: pw.Border.all(color: PdfColors.grey300, width: 0.5),
            ),
            child: pw.Text('None recorded', style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey600)),
          )
        else
          pw.TableHelper.fromTextArray(
            headerStyle: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold, color: PdfColors.white),
            headerDecoration: pw.BoxDecoration(color: headerColor),
            cellStyle: const pw.TextStyle(fontSize: 8),
            cellPadding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 3),
            border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.5),
            cellAlignments: {0: pw.Alignment.centerLeft, 1: pw.Alignment.centerRight},
            headers: ['Module', 'Amount'],
            data: entries.map((e) => [e.key, fmtAmt(e.value)]).toList(),
          ),
      ],
    );
  }

  /// Generates and saves Daily Ledger report + records in PDF or CSV format.
  Future<DailyLedgerExportResult> exportDailyLedger({
    required List<Map<String, dynamic>> transactions,
    required DailyLedgerExportPeriodRange range,
    required LedgerExportFormat format,
    required Map<String, dynamic> company,
    String? filterAccount,
    String? filterTxnType,
    String? filterModule,
  }) async {
    final baseFilename = 'DailyLedger_${range.fileSlug}';

    if (format == LedgerExportFormat.pdf) {
      final bytes = await generateDailyLedgerPdf(
        transactions: transactions,
        range: range,
        company: company,
        filterAccount: filterAccount,
        filterTxnType: filterTxnType,
        filterModule: filterModule,
      );
      final savedPath = await PdfInvoiceService.savePdfBytes(
        bytes: bytes,
        baseFilename: baseFilename,
      );
      return DailyLedgerExportResult(
        path: savedPath,
        filename: '$baseFilename.pdf',
        recordCount: transactions.length,
        format: format,
        range: range,
      );
    }

    // CSV format
    final csv = buildDailyLedgerCsv(
      transactions: transactions,
      range: range,
      company: company,
      filterAccount: filterAccount,
      filterTxnType: filterTxnType,
      filterModule: filterModule,
    );
    final filename = '$baseFilename.csv';

    if (kIsWeb) {
      final uri = Uri.dataFromString(
        '\uFEFF$csv',
        mimeType: 'text/csv',
        encoding: utf8,
      );
      await launchUrl(uri, mode: LaunchMode.platformDefault);
      return DailyLedgerExportResult(
        path: filename,
        filename: filename,
        recordCount: transactions.length,
        format: format,
        range: range,
      );
    }

    final csvBytes = utf8.encode('\uFEFF$csv');
    String uniqueCsvPath(Directory dir) {
      String candidate = p.join(dir.path, filename);
      int counter = 1;
      while (File(candidate).existsSync()) {
        candidate = p.join(dir.path, '${baseFilename}_$counter.csv');
        counter++;
      }
      return candidate;
    }

    Directory targetDir = await PdfInvoiceService.getSafeDownloadsDirectory();
    String filePath = uniqueCsvPath(targetDir);
    try {
      await File(filePath).writeAsBytes(csvBytes);
    } catch (_) {
      targetDir = await getApplicationDocumentsDirectory();
      filePath = uniqueCsvPath(targetDir);
      await File(filePath).writeAsBytes(csvBytes);
    }

    return DailyLedgerExportResult(
      path: filePath,
      filename: p.basename(filePath),
      recordCount: transactions.length,
      format: format,
      range: range,
    );
  }
}
