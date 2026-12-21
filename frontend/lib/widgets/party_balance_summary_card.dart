import 'package:flutter/material.dart';
import '../services/format_service.dart';

/// Displays a party's Financial Period balance reconciliation summary alongside
/// an invoice without adding the opening balance into the invoice's Grand Total.
class PartyBalanceSummaryCard extends StatelessWidget {
  final bool isPurchase;
  final Map<String, dynamic> summary;
  final Color? accentColor;
  final bool dense;

  const PartyBalanceSummaryCard({
    super.key,
    required this.isPurchase,
    required this.summary,
    this.accentColor,
    this.dense = false,
  });

  double _toD(dynamic v) => (v as num?)?.toDouble() ?? double.tryParse(v?.toString() ?? '') ?? 0.0;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final Color baseColor = accentColor ?? (isPurchase ? Colors.teal : Colors.indigo);
    final periodName = (summary['period_name'] ?? '').toString().trim();

    final double openingBal = _toD(summary['opening_balance']);
    final double openingSigned = _toD(summary['opening_signed']);
    final String openCode = (summary['opening_direction_code'] ??
            (summary['opening_direction'] == 'credit' ? 'Cr' : 'Dr'))
        .toString();

    final double otherInvoices = _toD(summary['other_invoices_total']);
    final double otherPayments = _toD(summary['other_payments_total']);
    final double currentTotal = _toD(summary['current_invoice_total']);
    final double currentPaidDisc = _toD(summary['current_invoice_payments']);
    final double closingBal = _toD(summary['closing_balance']);
    final double closingSigned = _toD(summary['closing_signed']);
    final String closeCode = (summary['closing_direction_code'] ??
            (summary['closing_direction'] == 'credit' ? 'Cr' : 'Dr'))
        .toString();
    final String closeLabel = (summary['closing_direction_label'] ?? '').toString().trim();

    final String openAmtStr = openingSigned < -0.005
        ? '-${FormatService.formatCurrency(openingBal)} ($openCode)'
        : '${FormatService.formatCurrency(openingBal)} $openCode';

    final String closeAmtStr = closingSigned < -0.005
        ? '${FormatService.formatCurrency(closingBal)} ${closeLabel.isNotEmpty ? closeLabel : closeCode}'
        : '${FormatService.formatCurrency(closingBal)} $closeCode';

    final double padV = dense ? 7 : 9;
    final double padH = dense ? 9 : 11;
    final Color bg = isDark
        ? baseColor.withValues(alpha: 0.16)
        : Color.lerp(Colors.white, baseColor, 0.06)!;
    final Color border = isDark
        ? baseColor.withValues(alpha: 0.45)
        : baseColor.withValues(alpha: 0.28);
    final Color titleColor = isDark ? Colors.white : Color.lerp(baseColor, Colors.black, 0.35)!;
    final Color textColor = isDark ? Colors.grey.shade200 : Colors.black87;
    final Color mutedColor = isDark ? Colors.grey.shade400 : Colors.grey.shade700;

    return Container(
      width: double.infinity,
      padding: EdgeInsets.symmetric(horizontal: padH, vertical: padV),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: [
              Text(
                'Balance Summary${periodName.isNotEmpty ? ' ($periodName)' : ''}',
                style: TextStyle(
                  fontSize: dense ? 11.5 : 12,
                  fontWeight: FontWeight.bold,
                  color: titleColor,
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: isDark ? Colors.black26 : Colors.white.withValues(alpha: 0.8),
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: border),
                ),
                child: Text(
                  'Separate from Invoice Grand Total',
                  style: TextStyle(fontSize: 9.5, color: mutedColor, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          _row(
            'Previous Period Opening Balance',
            openAmtStr,
            textColor,
            fontSize: dense ? 11 : 11.5,
          ),
          if (otherInvoices > 0.005)
            _row(
              isPurchase ? 'Prior Period Purchases' : 'Prior Period Sales',
              '+ ${FormatService.formatCurrency(otherInvoices)}',
              textColor,
              fontSize: dense ? 11 : 11.5,
            ),
          if (otherPayments > 0.005)
            _row(
              isPurchase ? 'Prior Payments / Adjustments' : 'Prior Receipts / Adjustments',
              '- ${FormatService.formatCurrency(otherPayments)}',
              mutedColor,
              fontSize: dense ? 11 : 11.5,
            ),
          _row(
            'Current Invoice Grand Total',
            '+ ${FormatService.formatCurrency(currentTotal)}',
            textColor,
            fontSize: dense ? 11 : 11.5,
          ),
          if (currentPaidDisc > 0.005)
            _row(
              isPurchase ? 'Invoice Paid / Discount' : 'Invoice Receipt / Discount',
              '- ${FormatService.formatCurrency(currentPaidDisc)}',
              isDark ? Colors.greenAccent.shade200 : Colors.green.shade800,
              fontSize: dense ? 11 : 11.5,
            ),
          Divider(height: dense ? 10 : 12, color: border),
          _row(
            isPurchase ? 'Total Outstanding / Payable' : 'Total Outstanding / Receivable',
            closeAmtStr,
            titleColor,
            bold: true,
            fontSize: dense ? 12 : 12.5,
          ),
        ],
      ),
    );
  }

  Widget _row(
    String label,
    String value,
    Color color, {
    bool bold = false,
    double fontSize = 11.5,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1.5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontSize: fontSize,
                color: color,
                fontWeight: bold ? FontWeight.bold : FontWeight.w500,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            value,
            style: TextStyle(
              fontSize: fontSize,
              color: color,
              fontWeight: bold ? FontWeight.bold : FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}
