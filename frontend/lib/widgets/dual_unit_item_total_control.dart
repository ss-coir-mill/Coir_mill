import 'package:flutter/material.dart';
import '../services/calculation_service.dart';
import '../services/format_service.dart';

/// Shared helper to apply reverse calculation when the user edits an item's
/// Total Amount directly in Purchases, Purchase Invoices, Sales Orders, or GST Invoices.
///
/// Supports both:
/// - Direction A (Quantities + Total -> Unit Price(s), retaining any known price when independent)
/// - Direction B (Unit Price(s) + Total -> Quantity/Quantities)
String? applyLineTotalReverseCalculation({
  required String rawTotalText,
  required TextEditingController priQtyCtrl,
  required TextEditingController secQtyCtrl,
  required TextEditingController priPriceCtrl,
  required TextEditingController secPriceCtrl,
  required double conversionFactor,
  required bool hasSecondaryUnit,
  required bool autoConvert,
  required String reverseSolveMode, // 'auto', 'price', 'qty'
  required String anchorQtySide, // 'primary' | 'secondary'
  required String anchorPriceSide, // 'primary' | 'secondary'
  void Function({String? qtySource, String? priceSource})? onSourcesUpdated,
}) {
  final trimmed = rawTotalText.replaceAll(',', '').trim();
  if (trimmed.isEmpty) {
    return null;
  }
  final parsedTotal = double.tryParse(trimmed);
  if (parsedTotal == null || !parsedTotal.isFinite || parsedTotal < 0) {
    return 'Enter a valid non-negative Total Amount.';
  }

  final pq = double.tryParse(priQtyCtrl.text.replaceAll(',', '').trim());
  final sq = hasSecondaryUnit
      ? double.tryParse(secQtyCtrl.text.replaceAll(',', '').trim())
      : null;
  final pp = double.tryParse(priPriceCtrl.text.replaceAll(',', '').trim());
  final sp = hasSecondaryUnit
      ? double.tryParse(secPriceCtrl.text.replaceAll(',', '').trim())
      : null;

  final bool hasAnyQty = (pq != null && pq > 0) || (sq != null && sq > 0);
  final bool hasAnyPrice = (pp != null && pp > 0) || (sp != null && sp > 0);

  bool solveQuantities;
  if (reverseSolveMode == 'qty') {
    solveQuantities = true;
  } else if (reverseSolveMode == 'price') {
    solveQuantities = false;
  } else {
    solveQuantities = !hasAnyQty && hasAnyPrice;
  }

  if (solveQuantities) {
    final res = CalculationService.solveQuantitiesFromTotal(
      totalAmount: parsedTotal,
      primaryPrice: pp,
      secondaryPrice: sp,
      knownPrimaryQty: pq,
      knownSecondaryQty: sq,
      conversionFactor: conversionFactor,
      hasSecondaryUnit: hasSecondaryUnit,
      autoConvert: autoConvert,
      anchorQtySide: anchorQtySide,
    );
    if (res.hint != null) {
      return res.hint;
    }
    if (res.primaryQty != null) {
      priQtyCtrl.text = CalculationService.formatStockQuantity(res.primaryQty!);
    }
    if (hasSecondaryUnit && res.secondaryQty != null) {
      secQtyCtrl.text = CalculationService.formatStockQuantity(res.secondaryQty!);
    }
    onSourcesUpdated?.call(
      qtySource: (res.secondaryQty != null && (res.primaryQty == null || res.primaryQty == 0))
          ? 'secondary'
          : 'primary',
    );
    return null;
  }

  final res = CalculationService.solveUnitPricesFromTotal(
    totalAmount: parsedTotal,
    primaryQty: pq,
    secondaryQty: sq,
    knownPrimaryPrice: pp,
    knownSecondaryPrice: sp,
    conversionFactor: conversionFactor,
    hasSecondaryUnit: hasSecondaryUnit,
    autoConvert: autoConvert,
    anchorPriceSide: anchorPriceSide,
  );
  if (res.hint != null) {
    return res.hint;
  }
  if (res.primaryPrice != null) {
    priPriceCtrl.text = CalculationService.formatStockQuantity(res.primaryPrice!);
  }
  if (hasSecondaryUnit && res.secondaryPrice != null) {
    secPriceCtrl.text = CalculationService.formatStockQuantity(res.secondaryPrice!);
  }
  onSourcesUpdated?.call(
    priceSource: (res.secondaryPrice != null && (res.primaryPrice == null || res.primaryPrice == 0))
        ? 'secondary'
        : 'primary',
  );
  return null;
}

/// Reusable item Amount + editable Total Price & reverse-solver card used across
/// Purchases, Purchase Invoices, Sales Orders, and GST Invoices.
class DualUnitItemTotalControl extends StatelessWidget {
  final Key amountTextKey;
  final Key totalFieldKey;
  final TextEditingController totalCtrl;
  final double computedAmount;
  final String formulaLabel;
  final bool enabled;
  final String reverseSolveMode; // 'auto' | 'price' | 'qty'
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
          LayoutBuilder(
            builder: (ctx, box) {
              final totalField = TextFormField(
                key: totalFieldKey,
                controller: totalCtrl,
                enabled: enabled,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: 'Total Price (Editable)',
                  prefixText: '${FormatService.currencySymbol} ',
                  hintText: 'Enter total to calculate price or qty',
                  isDense: true,
                  border: const OutlineInputBorder(),
                  filled: true,
                  fillColor: Theme.of(ctx).colorScheme.surface,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                ),
                onChanged: onTotalChanged,
              );
              final modeChipRow = Wrap(
                spacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    'Calc:',
                    style: TextStyle(fontSize: 11, color: Colors.grey.shade700, fontWeight: FontWeight.w500),
                  ),
                  ChoiceChip(
                    label: const Text('Auto', style: TextStyle(fontSize: 11)),
                    selected: reverseSolveMode == 'auto',
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    onSelected: !enabled ? null : (_) => onModeChanged('auto'),
                  ),
                  ChoiceChip(
                    label: const Text('Unit Price', style: TextStyle(fontSize: 11)),
                    selected: reverseSolveMode == 'price',
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    onSelected: !enabled ? null : (_) => onModeChanged('price'),
                  ),
                  ChoiceChip(
                    label: const Text('Qty', style: TextStyle(fontSize: 11)),
                    selected: reverseSolveMode == 'qty',
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    onSelected: !enabled ? null : (_) => onModeChanged('qty'),
                  ),
                ],
              );
              if (box.maxWidth < 400) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    totalField,
                    const SizedBox(height: 6),
                    modeChipRow,
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(child: totalField),
                  const SizedBox(width: 8),
                  modeChipRow,
                ],
              );
            },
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
