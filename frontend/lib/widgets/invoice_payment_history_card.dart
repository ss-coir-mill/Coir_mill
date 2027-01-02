import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/api_service.dart';
import '../services/format_service.dart';
import '../services/sync_service.dart';

/// Displays each individual payment allocated to a single Purchase or Sales invoice
/// (both normal payments and Bulk Payments), with Date | Payment Details | Amount,
/// and Grand Total / Total Paid / Balance Due at the bottom.
///
/// Automatically refreshes whenever [SyncService.dataChangeNotifier] fires
/// (create / edit / delete / bulk payment).
class InvoicePaymentHistoryCard extends StatefulWidget {
  final int invoiceId;
  final bool isPurchase;
  final double grandTotal;
  final bool dense;
  final double knownTotalPaid;
  final double knownDiscount;
  final dynamic fallbackDate;
  final String? fallbackAccount;

  const InvoicePaymentHistoryCard({
    super.key,
    required this.invoiceId,
    required this.isPurchase,
    required this.grandTotal,
    this.dense = false,
    this.knownTotalPaid = 0.0,
    this.knownDiscount = 0.0,
    this.fallbackDate,
    this.fallbackAccount,
  });

  @override
  State<InvoicePaymentHistoryCard> createState() => _InvoicePaymentHistoryCardState();
}

class _InvoicePaymentHistoryCardState extends State<InvoicePaymentHistoryCard> {
  Future<List<Map<String, dynamic>>>? _future;

  @override
  void initState() {
    super.initState();
    _future = _fetch();
    SyncService.dataChangeNotifier.addListener(_onSyncChanged);
  }

  @override
  void dispose() {
    SyncService.dataChangeNotifier.removeListener(_onSyncChanged);
    super.dispose();
  }

  void _onSyncChanged() {
    if (!mounted) return;
    setState(() {
      _future = _fetch();
    });
  }

  @override
  void didUpdateWidget(covariant InvoicePaymentHistoryCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.invoiceId != widget.invoiceId || oldWidget.isPurchase != widget.isPurchase) {
      _future = _fetch();
    }
  }

  Future<List<Map<String, dynamic>>> _fetch() async {
    final api = Provider.of<ApiService>(context, listen: false);
    final rows = widget.isPurchase
        ? await api.getPurchaseInvoicePayments(widget.invoiceId)
        : await api.getGstInvoicePayments(widget.invoiceId);
    // Keep only allocations applied directly to this invoice (exclude opening_balance rows)
    final filtered = rows.where((p) {
      final target = (p['target'] ?? 'invoice').toString().toLowerCase();
      final invType = (p['invoice_type'] ?? '').toString().toLowerCase();
      if (target == 'opening_balance' || invType == 'opening_balance') return false;
      final amt = _toDouble(p['amount']);
      final disc = _toDouble(p['discount_amount']);
      return amt > 0 || disc > 0;
    }).toList();
    // For older invoices saved before invoice_payments rows existed (or partially migrated),
    // prepend the missing earlier payment amount so history & balance stay 100% accurate.
    double allocPaid = 0.0;
    double allocDisc = 0.0;
    for (final p in filtered) {
      allocPaid += _toDouble(p['amount']);
      allocDisc += _toDouble(p['discount_amount']);
    }
    final double missingPaid = widget.knownTotalPaid - allocPaid;
    final double missingDisc = widget.knownDiscount - allocDisc;
    if (missingPaid > 0.01) {
      filtered.add({
        'id': 0,
        'payment_date': widget.fallbackDate,
        'amount': missingPaid,
        'discount_amount': missingDisc > 0.01 ? missingDisc : 0.0,
        'payment_account': widget.fallbackAccount ?? '',
        'payment_mode': 'Previous Payment',
      });
    }

    // Sort chronologically ascending (oldest / first payment first)
    filtered.sort((a, b) {
      final da = _parseDate(a['payment_date'] ?? a['created_at']);
      final db = _parseDate(b['payment_date'] ?? b['created_at']);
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
    });
    return filtered;
  }

  DateTime? _parseDate(dynamic raw) {
    final s = (raw ?? '').toString().trim();
    if (s.isEmpty) return null;
    final iso = DateTime.tryParse(s);
    if (iso != null) return iso;
    // Handle DD-MM-YYYY or DD/MM/YYYY
    final m = RegExp(r'^(\d{1,2})[-/](\d{1,2})[-/](\d{4})$').firstMatch(s);
    if (m != null) {
      final d = int.tryParse(m.group(1)!);
      final mo = int.tryParse(m.group(2)!);
      final y = int.tryParse(m.group(3)!);
      if (d != null && mo != null && y != null) {
        return DateTime(y, mo, d);
      }
    }
    return null;
  }

  double _toDouble(dynamic v) {
    if (v is num) return v.toDouble();
    return double.tryParse(v?.toString() ?? '') ?? 0.0;
  }

  String _paymentDetailsText(Map<String, dynamic> p) {
    final parts = <String>[];
    final bulkRef = (p['bulk_payment_ref'] ?? '').toString().trim();
    final refNo = (p['reference_no'] ?? '').toString().trim();
    final acct = (p['payment_account'] ?? '').toString().trim();
    final mode = (p['payment_mode'] ?? '').toString().trim();
    final disc = _toDouble(p['discount_amount']);

    if (bulkRef.isNotEmpty) {
      parts.add('Bulk: $bulkRef');
    } else if (refNo.isNotEmpty) {
      parts.add('Ref: $refNo');
    }
    if (acct.isNotEmpty) parts.add(acct);
    if (mode.isNotEmpty && mode.toLowerCase() != acct.toLowerCase()) parts.add(mode);
    if (disc > 0) parts.add('Disc: ${FormatService.formatCurrency(disc)}');

    if (parts.isEmpty) return 'Payment';
    return parts.join(' • ');
  }

  @override
  Widget build(BuildContext context) {
    final accent = widget.isPurchase ? Colors.teal : Colors.indigo;

    return FutureBuilder<List<Map<String, dynamic>>>(
      future: _future,
      builder: (context, snap) {
        if (snap.connectionState == ConnectionState.waiting) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: LinearProgressIndicator(minHeight: 2),
          );
        }
        if (snap.hasError) {
          return const SizedBox.shrink();
        }
        final payments = List<Map<String, dynamic>>.from(snap.data ?? const [])
          ..sort((a, b) {
            final da = _parseDate(a['payment_date'] ?? a['created_at']);
            final db = _parseDate(b['payment_date'] ?? b['created_at']);
            if (da != null && db != null) {
              final cmp = da.compareTo(db);
              if (cmp != 0) return cmp;
            }
            final ia = (a['id'] is num) ? (a['id'] as num).toInt() : (int.tryParse(a['id']?.toString() ?? '') ?? 0);
            final ib = (b['id'] is num) ? (b['id'] as num).toInt() : (int.tryParse(b['id']?.toString() ?? '') ?? 0);
            return ia.compareTo(ib);
          });
        // Hide payment history when no payment has been recorded
        if (payments.isEmpty) {
          return const SizedBox.shrink();
        }

        double totalPaid = 0.0;
        double totalDiscount = 0.0;
        for (final p in payments) {
          totalPaid += _toDouble(p['amount']);
          totalDiscount += _toDouble(p['discount_amount']);
        }
        final balanceDue = (widget.grandTotal - totalPaid - totalDiscount).clamp(0.0, double.infinity);

        return Container(
          margin: const EdgeInsets.only(top: 8),
          padding: EdgeInsets.all(widget.dense ? 8 : 10),
          decoration: BoxDecoration(
            color: accent.shade50.withValues(alpha: 0.45),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: accent.shade200),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.payments_outlined, size: 15, color: accent.shade700),
                  const SizedBox(width: 6),
                  Text(
                    'Payment History (${payments.length})',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: accent.shade800,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              // Table header: Date | Payment Details | Amount
              Container(
                padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 6),
                decoration: BoxDecoration(
                  color: accent.shade100.withValues(alpha: 0.6),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: const Row(
                  children: [
                    SizedBox(
                      width: 82,
                      child: Text(
                        'Date',
                        style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: Colors.blueGrey),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        'Payment Details',
                        style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: Colors.blueGrey),
                      ),
                    ),
                    SizedBox(
                      width: 86,
                      child: Text(
                        'Amount',
                        textAlign: TextAlign.right,
                        style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: Colors.blueGrey),
                      ),
                    ),
                  ],
                ),
              ),
              ...payments.asMap().entries.map((entry) {
                final idx = entry.key;
                final p = entry.value;
                final amt = _toDouble(p['amount']);
                final dateStr = FormatService.formatDate(p['payment_date'] ?? p['created_at']);
                final details = _paymentDetailsText(p);

                return Container(
                  padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 6),
                  decoration: BoxDecoration(
                    border: Border(
                      bottom: BorderSide(
                        color: idx < payments.length - 1 ? Colors.grey.shade300 : accent.shade200,
                        width: 0.6,
                      ),
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 82,
                        child: Text(
                          dateStr,
                          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
                        ),
                      ),
                      Expanded(
                        child: Text(
                          details,
                          style: const TextStyle(fontSize: 11, color: Colors.black87),
                        ),
                      ),
                      SizedBox(
                        width: 86,
                        child: Text(
                          FormatService.formatCurrency(amt),
                          textAlign: TextAlign.right,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.bold,
                            color: Colors.green.shade800,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              }),
              const SizedBox(height: 6),
              // Summary footer: Grand Total / Total Paid / Balance Due
              _footerRow('Grand Total', FormatService.formatCurrency(widget.grandTotal), Colors.black87),
              _footerRow('Total Paid', FormatService.formatCurrency(totalPaid), Colors.green.shade800),
              if (totalDiscount > 0)
                _footerRow('Discount', FormatService.formatCurrency(totalDiscount), Colors.deepPurple),
              _footerRow(
                'Balance Due',
                FormatService.formatCurrency(balanceDue),
                balanceDue <= 0.01 ? Colors.green.shade700 : Colors.red.shade700,
                isBold: true,
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _footerRow(String label, String value, Color valueColor, {bool isBold = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1.5, horizontal: 6),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: isBold ? FontWeight.bold : FontWeight.w500,
              color: Colors.black87,
            ),
          ),
          Text(
            value,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.bold,
              color: valueColor,
            ),
          ),
        ],
      ),
    );
  }
}
