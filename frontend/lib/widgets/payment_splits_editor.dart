import 'dart:convert';
import 'package:flutter/material.dart';
import '../services/format_service.dart';
import 'form_validation_helper.dart';

class PaymentSplitEntry {
  int? paymentAccountId;
  String? paymentAccountName;
  String? paymentMode;
  final TextEditingController amountCtrl;
  final TextEditingController referenceCtrl;

  PaymentSplitEntry({
    this.paymentAccountId,
    this.paymentAccountName,
    this.paymentMode,
    String initialAmount = '',
    String initialReference = '',
  })  : amountCtrl = TextEditingController(text: initialAmount),
        referenceCtrl = TextEditingController(text: initialReference);

  double get amount => double.tryParse(amountCtrl.text.trim()) ?? 0.0;

  void dispose() {
    amountCtrl.dispose();
    referenceCtrl.dispose();
  }
}

class PaymentSplitsHelper {
  static double totalAmount(List<PaymentSplitEntry> rows) {
    final paise = rows.fold<int>(
      0,
      (sum, r) => sum + ((r.amount <= 0 ? 0.0 : r.amount) * 100).round(),
    );
    return double.parse((paise / 100.0).toStringAsFixed(2));
  }

  static String? validate(
    List<PaymentSplitEntry> rows, {
    double? expectedTotal,
    bool requireAtLeastOnePositive = true,
  }) {
    if (rows.isEmpty) {
      return requireAtLeastOnePositive ? 'Please add at least one payment account.' : null;
    }
    int posCount = 0;
    for (int i = 0; i < rows.length; i++) {
      final r = rows[i];
      final amt = r.amount;
      if (amt < 0) return 'Payment row #${i + 1} amount cannot be negative.';
      if (amt > 0) {
        posCount++;
        if (r.paymentAccountId == null && (r.paymentAccountName == null || r.paymentAccountName!.trim().isEmpty)) {
          return 'Select a Payment Account for row #${i + 1}.';
        }
      } else if (rows.length > 1) {
        return 'Enter an amount > 0 for payment row #${i + 1} or remove it.';
      }
    }
    if (requireAtLeastOnePositive && posCount == 0) {
      return 'Enter a payment amount greater than zero.';
    }
    if (expectedTotal != null) {
      final tot = totalAmount(rows);
      if ((tot - expectedTotal).abs() > 0.01) {
        return 'Allocated splits (${FormatService.currencySymbol}${tot.toStringAsFixed(2)}) must equal ${FormatService.currencySymbol}${expectedTotal.toStringAsFixed(2)}.';
      }
    }
    return null;
  }

  static List<Map<String, dynamic>> toPayloadList(List<PaymentSplitEntry> rows) {
    return rows
        .where((r) => r.amount > 0 && (r.paymentAccountId != null || (r.paymentAccountName ?? '').trim().isNotEmpty))
        .map((r) => {
              if (r.paymentAccountId != null) 'payment_account_id': r.paymentAccountId,
              if (r.paymentAccountName != null && r.paymentAccountName!.trim().isNotEmpty)
                'payment_account': r.paymentAccountName!.trim(),
              if (r.paymentMode != null && r.paymentMode!.trim().isNotEmpty)
                'payment_mode': r.paymentMode!.trim(),
              'amount': double.parse(r.amount.toStringAsFixed(2)),
              if (r.referenceCtrl.text.trim().isNotEmpty) 'reference_no': r.referenceCtrl.text.trim(),
            })
        .toList();
  }

  static String summarize(List<PaymentSplitEntry> rows) {
    final active = rows.where((r) => r.amount > 0 && (r.paymentAccountName ?? '').trim().isNotEmpty).toList();
    if (active.isEmpty) return '';
    if (active.length == 1) return active.first.paymentAccountName!.trim();
    return active.map((r) => '${r.paymentAccountName!.trim()} (${FormatService.currencySymbol}${r.amount.toStringAsFixed(2)})').join(' + ');
  }

  static List<Map<String, dynamic>> parseSplitsFromDetail(dynamic rawDetail) {
    try {
      Map<String, dynamic>? dec;
      if (rawDetail is Map) {
        dec = Map<String, dynamic>.from(rawDetail);
      } else if (rawDetail is String && rawDetail.trim().startsWith('{')) {
        final parsed = jsonDecode(rawDetail);
        if (parsed is Map) dec = Map<String, dynamic>.from(parsed);
      }
      if (dec != null && dec['payment_splits'] is List) {
        return (dec['payment_splits'] as List)
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
      }
    } catch (_) {}
    return [];
  }

  static String? formatSplitSummaryFromDetail(dynamic rawDetail) {
    final splits = parseSplitsFromDetail(rawDetail);
    if (splits.length <= 1) return null;
    return splits
        .map((s) => '${s['payment_account'] ?? ''} ${FormatService.currencySymbol}${((s['amount'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(2)}')
        .join(' + ');
  }
}

class PaymentSplitsEditor extends StatelessWidget {
  final String keyPrefix;
  final List<PaymentSplitEntry> entries;
  final List<Map<String, dynamic>> accounts;
  final List<String> paymentModes;
  final double? expectedTotal;
  final bool showPaymentMode;
  final bool showReference;
  final bool readOnly;
  final bool requirePositiveAmounts;
  final String title;
  final VoidCallback onChanged;
  final VoidCallback? onAddRow;
  final ValueChanged<int>? onRemoveRow;

  const PaymentSplitsEditor({
    super.key,
    required this.keyPrefix,
    required this.entries,
    required this.accounts,
    this.paymentModes = const [],
    this.expectedTotal,
    this.showPaymentMode = true,
    this.showReference = false,
    this.readOnly = false,
    this.requirePositiveAmounts = true,
    this.title = 'Payment Accounts & Split Amounts',
    required this.onChanged,
    this.onAddRow,
    this.onRemoveRow,
  });

  String _accLabel(Map<String, dynamic> acc) {
    final name = (acc['name'] ?? '').toString();
    final bal = (acc['current_balance'] as num? ?? acc['balance'] as num?);
    if (bal != null) {
      return '$name (${FormatService.currencySymbol}${bal.toDouble().toStringAsFixed(2)})';
    }
    return name;
  }

  @override
  Widget build(BuildContext context) {
    final totalAllocated = PaymentSplitsHelper.totalAmount(entries);
    final double? diff = expectedTotal != null
        ? double.parse((expectedTotal! - totalAllocated).toStringAsFixed(2))
        : null;
    final bool isBalanced = diff == null || diff.abs() <= 0.01;

    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      key: Key('${keyPrefix}_container'),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: isDark
            ? Colors.blueGrey.shade900.withValues(alpha: 0.45)
            : Colors.blueGrey.shade50.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: isBalanced
              ? (isDark ? Colors.blueGrey.shade700 : Colors.blueGrey.shade200)
              : Colors.orange.shade400,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 6,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.account_balance_wallet_outlined, size: 16, color: Colors.teal),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      title,
                      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              if (!readOnly && onAddRow != null)
                TextButton.icon(
                  key: Key('${keyPrefix}_add_btn'),
                  onPressed: onAddRow,
                  icon: const Icon(Icons.add_circle_outline, size: 16),
                  label: const Text('Add Payment Method', style: TextStyle(fontSize: 12)),
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          ...List.generate(entries.length, (i) {
            final row = entries[i];
            final accIds = accounts
                .map((a) => (a['id'] as num?)?.toInt())
                .whereType<int>()
                .toList();
            final matchedId = (row.paymentAccountId != null && accIds.contains(row.paymentAccountId))
                ? row.paymentAccountId
                : null;
            final modeOptions = paymentModes.isNotEmpty
                ? List<String>.from(paymentModes)
                : <String>['Cash', 'UPI', 'Bank Transfer', 'NEFT', 'RTGS', 'Cheque', 'Other'];
            if (row.paymentMode != null && row.paymentMode!.trim().isNotEmpty && !modeOptions.contains(row.paymentMode)) {
              modeOptions.insert(0, row.paymentMode!);
            }

            return Padding(
              padding: EdgeInsets.only(bottom: i == entries.length - 1 ? 0 : 8),
              child: LayoutBuilder(
                builder: (ctx, box) {
                  final bool rowNeedsRequired = requirePositiveAmounts || entries.length > 1 || row.amount > 0;
                  final accField = DropdownButtonFormField<int?>(
                    key: Key('${keyPrefix}_acc_$i'),
                    value: matchedId,
                    isExpanded: true,
                    decoration: appInputDecoration(
                      label: entries.length > 1 ? 'Account #${i + 1}' : 'Payment Account',
                      required: rowNeedsRequired,
                      hintText: 'Select account',
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                    ),
                    validator: rowNeedsRequired
                        ? (val) => (val == null && (row.paymentAccountName ?? '').trim().isEmpty)
                            ? 'Select payment account'
                            : null
                        : null,
                    items: accounts.map((a) {
                      final id = (a['id'] as num?)?.toInt();
                      return DropdownMenuItem<int?>(
                        value: id,
                        child: Text(_accLabel(a), overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5)),
                      );
                    }).toList(),
                    onChanged: readOnly
                        ? null
                        : (val) {
                            row.paymentAccountId = val;
                            final match = accounts.firstWhere(
                              (a) => (a['id'] as num?)?.toInt() == val,
                              orElse: () => <String, dynamic>{},
                            );
                            row.paymentAccountName = match['name']?.toString();
                            onChanged();
                          },
                  );
                  final amtField = TextFormField(
                    key: Key('${keyPrefix}_amt_$i'),
                    controller: row.amountCtrl,
                    readOnly: readOnly,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: appInputDecoration(
                      label: 'Amount',
                      required: rowNeedsRequired,
                      hintText: 'Enter amount',
                      prefixText: '${FormatService.currencySymbol} ',
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                    ),
                    validator: rowNeedsRequired
                        ? (val) => AppValidators.numberField(
                              val,
                              'Amount',
                              required: true,
                              allowZero: false,
                            )
                        : (val) => AppValidators.numberField(
                              val,
                              'Amount',
                              required: false,
                              allowZero: true,
                            ),
                    onChanged: (_) => onChanged(),
                  );
                  final delBtn = (!readOnly && entries.length > 1 && onRemoveRow != null)
                      ? IconButton(
                          key: Key('${keyPrefix}_del_$i'),
                          onPressed: () => onRemoveRow!(i),
                          icon: const Icon(Icons.delete_outline, color: Colors.red, size: 20),
                          tooltip: 'Remove payment method',
                          padding: const EdgeInsets.only(top: 6),
                          constraints: const BoxConstraints(),
                        )
                      : null;
                  final narrow = box.maxWidth < 290;
                  return Column(
                    children: [
                      if (narrow) ...[
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(child: accField),
                            if (delBtn != null) ...[const SizedBox(width: 4), delBtn],
                          ],
                        ),
                        const SizedBox(height: 6),
                        amtField,
                      ] else
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(flex: 3, child: accField),
                            const SizedBox(width: 8),
                            Expanded(flex: 2, child: amtField),
                            if (delBtn != null) ...[const SizedBox(width: 4), delBtn],
                          ],
                        ),
                      if ((showPaymentMode && modeOptions.isNotEmpty) || showReference || (diff != null && diff > 0.01 && !readOnly)) ...[
                        const SizedBox(height: 6),
                        if (narrow)
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (showPaymentMode && modeOptions.isNotEmpty)
                                DropdownButtonFormField<String>(
                                  key: Key('${keyPrefix}_mode_$i'),
                                  value: (row.paymentMode != null && modeOptions.contains(row.paymentMode))
                                      ? row.paymentMode
                                      : modeOptions.first,
                                  isExpanded: true,
                                  decoration: const InputDecoration(
                                    labelText: 'Mode',
                                    border: OutlineInputBorder(),
                                    isDense: true,
                                    contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                  ),
                                  items: modeOptions
                                      .map((m) => DropdownMenuItem(value: m, child: Text(m, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12))))
                                      .toList(),
                                  onChanged: readOnly
                                      ? null
                                      : (val) {
                                          row.paymentMode = val;
                                          onChanged();
                                        },
                                ),
                              if (showPaymentMode && modeOptions.isNotEmpty && showReference) const SizedBox(height: 6),
                              if (showReference)
                                TextFormField(
                                  key: Key('${keyPrefix}_ref_$i'),
                                  controller: row.referenceCtrl,
                                  readOnly: readOnly,
                                  decoration: const InputDecoration(
                                    labelText: 'Ref / UTR (Optional)',
                                    border: OutlineInputBorder(),
                                    isDense: true,
                                    contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                  ),
                                  onChanged: (_) => onChanged(),
                                ),
                              if (!readOnly && diff != null && diff > 0.01)
                                Align(
                                  alignment: Alignment.centerRight,
                                  child: TextButton(
                                    key: Key('${keyPrefix}_fill_$i'),
                                    onPressed: () {
                                      final nextAmt = row.amount + diff;
                                      row.amountCtrl.text = nextAmt.toStringAsFixed(2);
                                      onChanged();
                                    },
                                    style: TextButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                      minimumSize: Size.zero,
                                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                    ),
                                    child: Text('+${FormatService.currencySymbol}${diff.toStringAsFixed(2)}', style: const TextStyle(fontSize: 11.5)),
                                  ),
                                ),
                            ],
                          )
                        else
                          Row(
                            children: [
                              if (showPaymentMode && modeOptions.isNotEmpty)
                                Expanded(
                                  child: DropdownButtonFormField<String>(
                                    key: Key('${keyPrefix}_mode_$i'),
                                    value: (row.paymentMode != null && modeOptions.contains(row.paymentMode))
                                        ? row.paymentMode
                                        : modeOptions.first,
                                    isExpanded: true,
                                    decoration: const InputDecoration(
                                      labelText: 'Mode',
                                      border: OutlineInputBorder(),
                                      isDense: true,
                                      contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                    ),
                                    items: modeOptions
                                        .map((m) => DropdownMenuItem(value: m, child: Text(m, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12))))
                                        .toList(),
                                    onChanged: readOnly
                                        ? null
                                        : (val) {
                                            row.paymentMode = val;
                                            onChanged();
                                          },
                                  ),
                                ),
                              if (showPaymentMode && modeOptions.isNotEmpty && showReference) const SizedBox(width: 8),
                              if (showReference)
                                Expanded(
                                  child: TextFormField(
                                    key: Key('${keyPrefix}_ref_$i'),
                                    controller: row.referenceCtrl,
                                    readOnly: readOnly,
                                    decoration: const InputDecoration(
                                      labelText: 'Ref / UTR (Optional)',
                                      border: OutlineInputBorder(),
                                      isDense: true,
                                      contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                    ),
                                    onChanged: (_) => onChanged(),
                                  ),
                                ),
                              if (!readOnly && diff != null && diff > 0.01) ...[
                                const SizedBox(width: 6),
                                TextButton(
                                  key: Key('${keyPrefix}_fill_$i'),
                                  onPressed: () {
                                    final nextAmt = row.amount + diff;
                                    row.amountCtrl.text = nextAmt.toStringAsFixed(2);
                                    onChanged();
                                  },
                                  style: TextButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                    minimumSize: Size.zero,
                                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                  ),
                                  child: Text('+${FormatService.currencySymbol}${diff.toStringAsFixed(2)}', style: const TextStyle(fontSize: 11.5)),
                                ),
                              ],
                            ],
                          ),
                      ],
                    ],
                  );
                },
              ),
            );
          }),
          const SizedBox(height: 8),
          Wrap(
            spacing: 12,
            runSpacing: 4,
            alignment: WrapAlignment.spaceBetween,
            children: [
              Text(
                'Total Payment Allocated: ${FormatService.currencySymbol}${totalAllocated.toStringAsFixed(2)}',
                key: Key('${keyPrefix}_total_text'),
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: isBalanced ? Colors.teal.shade900 : Colors.orange.shade900,
                ),
              ),
              if (diff != null && diff.abs() > 0.01)
                Text(
                  diff > 0
                      ? 'Remaining to allocate: ${FormatService.currencySymbol}${diff.toStringAsFixed(2)}'
                      : 'Over-allocated by: ${FormatService.currencySymbol}${(-diff).toStringAsFixed(2)}',
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: Colors.red.shade700),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
