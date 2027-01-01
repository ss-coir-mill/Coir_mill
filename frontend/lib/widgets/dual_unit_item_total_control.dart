import 'package:flutter/material.dart';
import '../services/calculation_service.dart';
import '../services/format_service.dart';

/// Applies automatic independent dual-unit calculation when the user edits
/// Total Price directly in Purchases, Purchase Invoices, Sales Orders, or GST Invoices.
///
/// Exact rules:
/// - **When [autoConvert] is `false` (OFF):** reverse calculations are strictly
///   disabled. Changing Total Price never modifies any quantity or unit price
///   controller. All quantities and unit prices remain manual user-entry fields;
///   only Total Price is automatically calculated from the available complete
///   `(Qty × Price)` pair.
/// - **When [autoConvert] is `true` (ON):**
///   - Primary triad: `(Total Price, Primary Qty, Primary Price)`
///     - If Primary Qty > 0: `Primary Price = Total Price ÷ Primary Qty`
///     - Else if Primary Price > 0: `Primary Qty = Total Price ÷ Primary Price`
///     - Else keep both blank.
///   - Secondary triad: `(Total Price, Secondary Qty, Secondary Price)`
///     - If Secondary Qty > 0: `Secondary Price = Total Price ÷ Secondary Qty`
///     - Else if Secondary Price > 0: `Secondary Qty = Total Price ÷ Secondary Price`
///     - Else keep both blank.
///
/// Never cross-multiplies primary and secondary fields, and never inserts `0`
/// for missing values.
String? applyLineTotalReverseCalculation({
  required String rawTotalText,
  required TextEditingController priQtyCtrl,
  required TextEditingController secQtyCtrl,
  required TextEditingController priPriceCtrl,
  required TextEditingController secPriceCtrl,
  required double conversionFactor,
  required bool hasSecondaryUnit,
  required bool autoConvert,
  required String reverseSolveMode,
  required String anchorQtySide,
  required String anchorPriceSide,
  void Function({String? qtySource, String? priceSource})? onSourcesUpdated,
}) {
  if (!autoConvert) {
    // Requirement F: When Auto Convert is OFF, disable both Section B (price from
    // total & qty) and Section C (qty from total & price). Manual values must stay
    // completely untouched.
    return null;
  }
  final trimmed = rawTotalText.replaceAll(',', '').trim();
  if (trimmed.isEmpty) {
    return null;
  }
  final parsedTotal = double.tryParse(trimmed);
  if (parsedTotal == null || !parsedTotal.isFinite || parsedTotal < 0) {
    return 'Enter a valid non-negative Total Price.';
  }

  final pq = double.tryParse(priQtyCtrl.text.replaceAll(',', '').trim());
  final sq = hasSecondaryUnit
      ? double.tryParse(secQtyCtrl.text.replaceAll(',', '').trim())
      : null;
  final pp = double.tryParse(priPriceCtrl.text.replaceAll(',', '').trim());
  final sp = hasSecondaryUnit
      ? double.tryParse(secPriceCtrl.text.replaceAll(',', '').trim())
      : null;

  bool updatedAny = false;

  // Primary triad (completely independent of secondary)
  if (pq != null && pq > 0) {
    priPriceCtrl.text = CalculationService.formatStockQuantity(
      CalculationService.roundStockQuantity(parsedTotal / pq, decimals: 4),
    );
    updatedAny = true;
  } else if (pp != null && pp > 0) {
    priQtyCtrl.text = CalculationService.formatStockQuantity(
      CalculationService.roundStockQuantity(parsedTotal / pp, decimals: 4),
    );
    updatedAny = true;
  }

  // Secondary triad (completely independent of primary)
  if (hasSecondaryUnit) {
    if (sq != null && sq > 0) {
      secPriceCtrl.text = CalculationService.formatStockQuantity(
        CalculationService.roundStockQuantity(parsedTotal / sq, decimals: 4),
      );
      updatedAny = true;
    } else if (sp != null && sp > 0) {
      secQtyCtrl.text = CalculationService.formatStockQuantity(
        CalculationService.roundStockQuantity(parsedTotal / sp, decimals: 4),
      );
      updatedAny = true;
    }
  }

  if (!updatedAny) {
    return 'Enter a quantity or unit price to calculate the missing value.';
  }

  onSourcesUpdated?.call(
    qtySource: (sq != null && sq > 0 && (pq == null || pq <= 0)) ? 'secondary' : 'primary',
    priceSource: (sp != null && sp > 0 && (pp == null || pp <= 0)) ? 'secondary' : 'primary',
  );
  return null;
}

/// Reusable item Amount + editable Total Price card used across
/// Purchases, Purchase Invoices, Sales Orders, and GST Invoices.
///
/// Default calculation is automatic — no `Calc: Auto`, `Unit Price`, or `Qty`
/// status chips are displayed.
class DualUnitItemTotalControl extends StatelessWidget {
  final Key amountTextKey;
  final Key totalFieldKey;
  final TextEditingController totalCtrl;
  final double computedAmount;
  final String formulaLabel;
  final bool enabled;
  final String reverseSolveMode;
  final String? hintText;
  final Color accentColor;
  final ValueChanged<String> onTotalChanged;
  final ValueChanged<String> onModeChanged;

  const DualUnitItemTotalControl({
    super.key,
    required this.amountTextKey,
    required this.totalFieldKey,
    required this.totalCtrl,
    required this.computedAmount,
    required this.formulaLabel,
    required this.enabled,
    required this.reverseSolveMode,
    required this.hintText,
    required this.accentColor,
    required this.onTotalChanged,
    required this.onModeChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: accentColor.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: accentColor.withValues(alpha: 0.28)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Text(
                  formulaLabel,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    color: accentColor,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '${FormatService.currencySymbol}${computedAmount.toStringAsFixed(2)}',
                key: amountTextKey,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  color: accentColor,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          TextFormField(
            key: totalFieldKey,
            controller: totalCtrl,
            enabled: enabled,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: 'Total Price',
              prefixText: '${FormatService.currencySymbol} ',
              hintText: 'Enter total price',
              isDense: true,
              border: const OutlineInputBorder(),
              filled: true,
              fillColor: Theme.of(context).colorScheme.surface,
              contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
            ),
            onChanged: onTotalChanged,
          ),
          if (hintText != null && hintText!.trim().isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              hintText!,
              style: TextStyle(
                fontSize: 11,
                color: Colors.deepOrange.shade800,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
