import 'dart:convert';
import 'format_service.dart';

/// Result of solving dual-unit prices or quantities from a line Total Amount.
class DualUnitSolveResult {
  final double? primaryQty;
  final double? secondaryQty;
  final double? primaryPrice;
  final double? secondaryPrice;
  final String? hint;

  const DualUnitSolveResult({
    this.primaryQty,
    this.secondaryQty,
    this.primaryPrice,
    this.secondaryPrice,
    this.hint,
  });
}

class CalculationService {
  
  // ---------------------------------------------------------
  // 1. INVOICES (Purchases & Sales)
  // ---------------------------------------------------------
  static double calculateInvoiceSubtotal(List<Map<String, dynamic>> items) {
    double subtotal = 0.0;
    for (var item in items) {
      final qty = (item['quantity'] as num?)?.toDouble() ?? 0.0;
      final rate = (item['rate'] ?? item['price'] as num?)?.toDouble() ?? 0.0;
      subtotal += (qty * rate);
    }
    return subtotal;
  }

  static double calculateInvoiceTotal(double subtotal, double discount, double tax) {
    return (subtotal - discount) + tax;
  }

  static double calculatePendingBalance({required double totalAmount, required double paidAmount, double discount = 0.0}) {
    return (totalAmount - paidAmount - discount).roundToDouble();
  }

  // ---------------------------------------------------------
  // 2. EXPENSES & MAINTENANCE (Vehicles & Machines)
  // ---------------------------------------------------------
  static double calculateMaintenanceSubtotal({
    double baseCost = 0.0,
    double labourCost = 0.0,
    double serviceCharges = 0.0,
    double transportCharges = 0.0,
    double otherCharges = 0.0,
  }) {
    return baseCost + labourCost + serviceCharges + transportCharges + otherCharges;
  }

  static double calculateMaintenanceTotal({
    required double subtotal,
    double discount = 0.0,
    double tax = 0.0,
  }) {
    return (subtotal - discount) + tax;
  }

  // ---------------------------------------------------------
  // 3. PAYROLL & HR
  // ---------------------------------------------------------
  static const Map<String, int> _weekdayNameToDart = {
    'mon': DateTime.monday,
    'monday': DateTime.monday,
    'tue': DateTime.tuesday,
    'tues': DateTime.tuesday,
    'tuesday': DateTime.tuesday,
    'wed': DateTime.wednesday,
    'wednesday': DateTime.wednesday,
    'thu': DateTime.thursday,
    'thur': DateTime.thursday,
    'thurs': DateTime.thursday,
    'thursday': DateTime.thursday,
    'fri': DateTime.friday,
    'friday': DateTime.friday,
    'sat': DateTime.saturday,
    'saturday': DateTime.saturday,
    'sun': DateTime.sunday,
    'sunday': DateTime.sunday,
  };

  /// Returns Dart weekday ints (Mon=1..Sun=7) treated as weekly off days.
  static Set<int> getWeeklyOffWeekdays({
    double workingDaysPerWeek = 6.0,
    String? weeklyOffDaysStr,
  }) {
    if (weeklyOffDaysStr != null) {
      final cleaned = weeklyOffDaysStr.trim().toLowerCase();
      if (cleaned == 'none' || cleaned == '0' || cleaned == 'nil' || cleaned == 'no off') {
        return <int>{};
      }
      if (cleaned.isNotEmpty) {
        final parsed = <int>{};
        for (final rawTok in cleaned.replaceAll(';', ',').split(',')) {
          final tok = rawTok.trim();
          if (_weekdayNameToDart.containsKey(tok)) {
            parsed.add(_weekdayNameToDart[tok]!);
          } else {
            final numIdx = int.tryParse(tok);
            if (numIdx != null && numIdx >= 0 && numIdx <= 6) {
              // Convert Python weekday (0=Mon..6=Sun) -> Dart (1=Mon..7=Sun)
              parsed.add(numIdx + 1);
            }
          }
        }
        if (parsed.isNotEmpty) return parsed;
      }
    }
    final activeDays = workingDaysPerWeek.round().clamp(1, 7);
    final offCount = 7 - activeDays;
    if (offCount <= 0) return <int>{};
    return {for (int i = 0; i < offCount; i++) DateTime.sunday - i};
  }

  /// Counts actual calendar working days in (year, month) accounting for 28/29/30/31 days and weekly offs.
  static int getApplicableMonthWorkingDays(
    int year,
    int month, {
    double workingDaysPerWeek = 6.0,
    String? weeklyOffDaysStr,
  }) {
    final offs = getWeeklyOffWeekdays(
      workingDaysPerWeek: workingDaysPerWeek,
      weeklyOffDaysStr: weeklyOffDaysStr,
    );
    final daysInMonth = DateTime(year, month + 1, 0).day;
    int working = 0;
    for (int day = 1; day <= daysInMonth; day++) {
      if (!offs.contains(DateTime(year, month, day).weekday)) {
        working++;
      }
    }
    return working > 0 ? working : 1;
  }

  static String normalizeRoundOffMode(dynamic raw, {String fallback = 'none'}) {
    if (raw is Map) {
      return FormatService.ruleToLegacyMode(FormatService.normalizeRoundOffRule(raw));
    }
    final v = (raw ?? '').toString().trim().toLowerCase();
    if (FormatService.allowedRoundOffModes.contains(v)) return v;
    return FormatService.allowedRoundOffModes.contains(fallback) ? fallback : 'none';
  }

  static Map<String, String> normalizeRoundOffRule(
    dynamic raw, {
    String? key,
    Map<String, String>? fallback,
  }) =>
      FormatService.normalizeRoundOffRule(raw, key: key, fallback: fallback);

  static bool isRoundOffEditable(dynamic raw, {String? key}) =>
      FormatService.isRoundOffEditableRule(raw, key: key);

  static bool isRoundOffEnabled(dynamic raw, {String? key}) =>
      FormatService.isRoundOffEnabledRule(raw, key: key);

  /// Applies a 3-part Round-Off rule (`mode`, `precision`, `method`) or legacy token
  /// deterministically using fixed-point 10^-4 scaling without sequential double rounding:
  /// - `none` / `editable`: 2-decimal precision (`ROUND_HALF_UP`).
  /// - `round_off` / `round_off_editable`:
  ///   - Precision: `1` (₹1), `5` (₹5), `10` (₹10), `5_10` (combined ₹5/₹10 grid in 1 pass).
  ///   - Method: `up` (ceiling toward +inf), `down` (floor toward -inf), `normal` (nearest).
  static double applyRoundOff(double value, dynamic modeOrRule, {int unroundedDecimals = 2}) {
    if (!value.isFinite) return 0.0;
    final rule = FormatService.normalizeRoundOffRule(modeOrRule);
    final behavior = rule['mode'] ?? 'none';
    final int cleaned4 = (double.parse(value.toStringAsFixed(4)) * 10000).round();
    if (behavior == 'none' || behavior == 'editable') {
      final double res = double.parse(value.toStringAsFixed(unroundedDecimals));
      return res == 0.0 ? 0.0 : res;
    }

    final prec = rule['precision'] ?? '1';
    final meth = rule['method'] ?? 'normal';
    final int stepRupees = prec == '10' ? 10 : ((prec == '5' || prec == '5_10') ? 5 : 1);
    final int step4 = stepRupees * 10000;

    int res4;
    if (meth == 'up') {
      res4 = cleaned4 >= 0
          ? ((cleaned4 + step4 - 1) ~/ step4) * step4
          : -((-cleaned4 ~/ step4) * step4);
    } else if (meth == 'down') {
      res4 = cleaned4 >= 0
          ? (cleaned4 ~/ step4) * step4
          : -(((-cleaned4 + step4 - 1) ~/ step4) * step4);
    } else {
      final int absV = cleaned4.abs();
      final int q = (absV + (step4 ~/ 2)) ~/ step4;
      final int outAbs = q * step4;
      res4 = cleaned4 < 0 ? -outAbs : outAbs;
    }
    final double out = res4 / 10000.0;
    return out == 0.0 ? 0.0 : out;
  }

  /// Fixed 30-day divisor for all Monthly salary daily/hourly conversion rate calculations.
  static int getMonthlySalaryDivisorDays(
    int year,
    int month, {
    double workingDaysPerWeek = 6.0,
    String? weeklyOffDaysStr,
    String? basis,
  }) {
    return 30;
  }

  /// Auto-calculates hourly Conversion Rate (Permission Rate) matching backend HR rules.
  static double computeAutoConversionRate({
    required String wageType,
    required double wageRate,
    required double dailyWorkingHours,
    double workingDaysPerWeek = 6.0,
    DateTime? referenceDate,
    String? weeklyOffDaysStr,
    dynamic roundOffMode,
    String? monthlyDaysBasis,
  }) {
    final wt = wageType.trim().toLowerCase();
    final dh = dailyWorkingHours >= 0 ? dailyWorkingHours : 8.0;
    final ref = referenceDate ?? DateTime.now();
    final wDays = workingDaysPerWeek.clamp(1.0, 7.0);
    double raw = 0.0;
    if (wt == 'hourly') {
      raw = wageRate;
    } else if (dh <= 0 || wageRate <= 0) {
      raw = 0.0;
    } else if (wt == 'daily') {
      raw = wageRate / dh;
    } else if (wt == 'weekly') {
      raw = wageRate / (wDays * dh);
    } else if (wt == 'monthly') {
      final mDays = getMonthlySalaryDivisorDays(
        ref.year,
        ref.month,
        workingDaysPerWeek: wDays,
        weeklyOffDaysStr: weeklyOffDaysStr,
        basis: monthlyDaysBasis,
      );
      raw = wageRate / (mDays * dh);
    } else {
      raw = wageRate / dh;
    }
    return applyRoundOff(raw, roundOffMode ?? FormatService.conversionRateRoundOffRule);
  }

  static double computeStandardHourlyRate({
    required String wageType,
    required double wageRate,
    double stdHoursPerDay = 8.0,
    double stdDaysPerMonth = 26.0,
    double stdDaysPerWeek = 6.0,
    DateTime? referenceDate,
    String? weeklyOffDaysStr,
  }) {
    final wt = wageType.trim();
    if (wt == 'Monthly' && referenceDate != null) {
      return computeAutoConversionRate(
        wageType: wt,
        wageRate: wageRate,
        dailyWorkingHours: stdHoursPerDay,
        workingDaysPerWeek: stdDaysPerWeek,
        referenceDate: referenceDate,
        weeklyOffDaysStr: weeklyOffDaysStr,
      );
    }
    if (wt == 'Hourly') return wageRate;
    if (wt == 'Daily') return stdHoursPerDay > 0 ? wageRate / stdHoursPerDay : 0.0;
    if (wt == 'Weekly') {
      return (stdDaysPerWeek > 0 && stdHoursPerDay > 0)
          ? (wageRate / stdDaysPerWeek) / stdHoursPerDay
          : 0.0;
    }
    if (wt == 'Monthly') {
      return (stdDaysPerMonth > 0 && stdHoursPerDay > 0)
          ? (wageRate / stdDaysPerMonth) / stdHoursPerDay
          : 0.0;
    }
    return 0.0;
  }

  /// Calculates daily attendance salary breakdown for live UI display & offline fallback parity.
  static Map<String, double> calculateDailyAttendanceCompensation({
    required String wageType,
    required double wageRate,
    required double dailyWorkingHours,
    required double storedConversionRate,
    required String conversionRateMode,
    required DateTime attDate,
    required String status,
    required double hoursWorked,
    double permissionHours = 0.0,
    double salaryAdjustment = 0.0,
    bool isHoliday = false,
    double workingDaysPerWeek = 6.0,
    String? weeklyOffDaysStr,
    String paidHolidayPolicy = 'Paid',
    String holidayAdditionalPayMode = 'None',
    double holidayAdditionalPayValue = 0.0,
  }) {
    final wt = wageType.trim().toLowerCase();
    final dh = dailyWorkingHours >= 0 ? dailyWorkingHours : 8.0;
    final stLower = status.trim().toLowerCase();
    double permHrs = permissionHours < 0 ? 0.0 : permissionHours;

    double actualHours = 0.0;
    if (stLower == 'absent' || stLower == 'holiday / not worked' || stLower == 'holiday') {
      actualHours = 0.0;
      permHrs = 0.0;
    } else if (stLower == 'half day') {
      actualHours = hoursWorked > 0 ? hoursWorked : (dh * 0.5);
    } else {
      actualHours = hoursWorked > 0 ? hoursWorked : dh;
    }

    final autoRate = computeAutoConversionRate(
      wageType: wageType,
      wageRate: wageRate,
      dailyWorkingHours: dh,
      workingDaysPerWeek: workingDaysPerWeek,
      referenceDate: attDate,
      weeklyOffDaysStr: weeklyOffDaysStr,
    );
    final isManual = conversionRateMode.trim().toLowerCase() == 'manual' ||
        (conversionRateMode.trim().isEmpty &&
            storedConversionRate > 0 &&
            (storedConversionRate - autoRate).abs() > 0.05);
    final effRate = (isManual && storedConversionRate >= 0) ? storedConversionRate : autoRate;

    final mDays = getMonthlySalaryDivisorDays(
      attDate.year,
      attDate.month,
      workingDaysPerWeek: workingDaysPerWeek,
      weeklyOffDaysStr: weeklyOffDaysStr,
    );
    double dailyUnit = wageRate;
    if (wt == 'hourly') {
      dailyUnit = wageRate * dh;
    } else if (wt == 'weekly') {
      dailyUnit = wageRate / (workingDaysPerWeek > 0 ? workingDaysPerWeek : 6.0);
    } else if (wt == 'monthly') {
      dailyUnit = wageRate / mDays;
    }

    double calcDaily = 0.0;
    double holAddPay = 0.0;
    double permDed = 0.0;
    final holPolicy = paidHolidayPolicy.trim().toLowerCase();
    if (stLower == 'absent') {
      calcDaily = 0.0;
    } else if (stLower == 'holiday / not worked' || stLower == 'holiday') {
      if (isHoliday && (holPolicy == 'paid_all' || (holPolicy == 'paid' && (wt == 'weekly' || wt == 'monthly')))) {
        calcDaily = dailyUnit;
      }
    } else {
      if (wt == 'hourly') {
        calcDaily = actualHours * wageRate;
      } else if (dh > 0) {
        calcDaily = dailyUnit * (actualHours / dh);
      } else {
        calcDaily = stLower == 'half day' ? (dailyUnit * 0.5) : dailyUnit;
      }
      final expectedShiftHours = stLower == 'half day' ? (dh * 0.5) : dh;
      final accountedShortfall = (expectedShiftHours - actualHours) > 0 ? (expectedShiftHours - actualHours) : 0.0;
      final effectivePermHours = (permHrs - accountedShortfall) > 0 ? (permHrs - accountedShortfall) : 0.0;
      permDed = double.parse((effectivePermHours * effRate).toStringAsFixed(2));
    }

    if (isHoliday && (stLower == 'present' || stLower == 'half day') && holidayAdditionalPayValue > 0) {
      final mode = holidayAdditionalPayMode.trim().toLowerCase();
      if (mode == 'fixed') {
        holAddPay = holidayAdditionalPayValue;
      } else if (mode == 'multiplier') {
        if (wt == 'hourly') {
          holAddPay = actualHours * wageRate * holidayAdditionalPayValue;
        } else {
          final ratio = dh > 0 ? (actualHours / dh).clamp(0.0, 1.0) : 1.0;
          holAddPay = dailyUnit * ratio * holidayAdditionalPayValue;
        }
      }
    }

    final finalPay = double.parse((calcDaily + holAddPay - permDed + salaryAdjustment).toStringAsFixed(2));
    return {
      'actual_working_hours': double.parse(actualHours.toStringAsFixed(2)),
      'effective_conversion_rate': effRate,
      'auto_conversion_rate': autoRate,
      'calculated_daily_salary': double.parse(calcDaily.toStringAsFixed(2)),
      'holiday_additional_pay': double.parse(holAddPay.toStringAsFixed(2)),
      'permission_hours': double.parse(permHrs.toStringAsFixed(2)),
      'permission_deduction': permDed,
      'salary_adjustment': double.parse(salaryAdjustment.toStringAsFixed(2)),
      'final_payable_salary': finalPay,
    };
  }

  static double calculateGrossSalary({
    required double baseWage,
    double jobworkSalary = 0.0,
    double previousArrears = 0.0,
    double holidayAdditionalPay = 0.0,
  }) {
    return baseWage + holidayAdditionalPay + jobworkSalary + previousArrears;
  }

  /// Rounds `value` down toward -infinity to a multiple of 5 (5s and 10s, ending in 5 or 0).
  static double floorTo5And10(double value) {
    if (!value.isFinite) return 0.0;
    final double cleaned = double.parse(value.toStringAsFixed(4));
    final int scaled = (cleaned * 10000).round();
    const int step = 50000;
    final int resScaled = scaled >= 0
        ? (scaled ~/ step) * step
        : -(((-scaled + step - 1) ~/ step) * step);
    final double res = resScaled / 10000.0;
    return res == 0.0 ? 0.0 : res;
  }

  /// Rounds `value` up toward +infinity to a multiple of 5 (5s and 10s, ending in 5 or 0).
  static double ceilTo5And10(double value) {
    if (!value.isFinite) return 0.0;
    final double cleaned = double.parse(value.toStringAsFixed(4));
    final int scaled = (cleaned * 10000).round();
    const int step = 50000;
    final int resScaled = scaled >= 0
        ? ((scaled + step - 1) ~/ step) * step
        : -((-scaled ~/ step) * step);
    final double res = resScaled / 10000.0;
    return res == 0.0 ? 0.0 : res;
  }

  /// Rounds `value` up toward +infinity to the nearest ₹10 multiple (e.g. 12341 -> 12350, 12350 -> 12350, 12351 -> 12360).
  static double ceilTo10(double value) {
    if (!value.isFinite) return 0.0;
    final double cleaned = double.parse(value.toStringAsFixed(4));
    final int scaled = (cleaned * 10000).round();
    const int step = 100000;
    final int resScaled = scaled >= 0
        ? ((scaled + step - 1) ~/ step) * step
        : -((-scaled ~/ step) * step);
    final double res = resScaled / 10000.0;
    return res == 0.0 ? 0.0 : res;
  }

  static double calculateNetSalary({
    required double grossSalary,
    double advanceDeduction = 0.0,
    double permissionDeduction = 0.0,
    double salaryAdjustment = 0.0,
  }) {
    return (grossSalary - advanceDeduction - permissionDeduction + salaryAdjustment).roundToDouble();
  }

  static double calculatePayrollBalance({
    required double netSalary,
    required double paidAmount,
  }) {
    return (netSalary - paidAmount).roundToDouble();
  }

  // ---------------------------------------------------------
  // 4. TAX / GST CALCULATION
  // ---------------------------------------------------------
  static Map<String, double> calculateGST({
    required double taxableAmount,
    required double gstRatePercentage,
    required bool isInterState,
  }) {
    final double gstAmount = taxableAmount * (gstRatePercentage / 100);
    if (isInterState) {
      return {'cgst': 0.0, 'sgst': 0.0, 'igst': gstAmount, 'total_tax': gstAmount};
    } else {
      return {
        'cgst': gstAmount / 2,
        'sgst': gstAmount / 2,
        'igst': 0.0,
        'total_tax': gstAmount
      };
    }
  }

  // ---------------------------------------------------------
  // 5. INVENTORY & UNIT CONVERSION
  // ---------------------------------------------------------
  static bool hasSecondaryUnit(String? secondaryUnit) {
    final trimmed = secondaryUnit?.trim() ?? '';
    return trimmed.isNotEmpty && trimmed.toLowerCase() != 'none';
  }

  static bool isValidConversionFactor(double? conversionFactor) {
    return conversionFactor != null &&
        conversionFactor.isFinite &&
        conversionFactor > 0;
  }

  static bool isProductAutoConvert(Map<String, dynamic>? prod) {
    final ac = prod?['auto_convert'];
    if (ac == true || ac == 1) return true;
    final s = ac?.toString().trim().toLowerCase() ?? '';
    return s == '1' || s == 'true';
  }

  static double roundStockQuantity(double value, {int decimals = 4}) {
    if (!value.isFinite) return 0.0;
    final rounded = double.parse(value.toStringAsFixed(decimals));
    return rounded == -0.0 ? 0.0 : rounded;
  }

  /// Converts primary quantity to secondary quantity using 1 Secondary = conversionFactor Primary.
  static double convertPrimaryToSecondary(
    double primaryQty,
    double conversionFactor, {
    int decimals = 4,
  }) {
    if (!primaryQty.isFinite || !isValidConversionFactor(conversionFactor)) {
      throw ArgumentError('Invalid conversion factor or primary quantity.');
    }
    return roundStockQuantity(primaryQty / conversionFactor, decimals: decimals);
  }

  /// Converts secondary quantity to primary quantity using 1 Secondary = conversionFactor Primary.
  static double convertSecondaryToPrimary(
    double secondaryQty,
    double conversionFactor, {
    int decimals = 4,
  }) {
    if (!secondaryQty.isFinite || !isValidConversionFactor(conversionFactor)) {
      throw ArgumentError('Invalid conversion factor or secondary quantity.');
    }
    return roundStockQuantity(secondaryQty * conversionFactor, decimals: decimals);
  }

  /// Converts price per primary unit to price per secondary unit (1 Secondary = conversionFactor Primary).
  static double convertPrimaryPriceToSecondary(
    double primaryPrice,
    double conversionFactor, {
    int decimals = 4,
  }) {
    if (!primaryPrice.isFinite || !isValidConversionFactor(conversionFactor)) {
      throw ArgumentError('Invalid conversion factor or primary price.');
    }
    return roundStockQuantity(primaryPrice * conversionFactor, decimals: decimals);
  }

  /// Converts price per secondary unit to price per primary unit (1 Secondary = conversionFactor Primary).
  static double convertSecondaryPriceToPrimary(
    double secondaryPrice,
    double conversionFactor, {
    int decimals = 4,
  }) {
    if (!secondaryPrice.isFinite || !isValidConversionFactor(conversionFactor)) {
      throw ArgumentError('Invalid conversion factor or secondary price.');
    }
    return roundStockQuantity(secondaryPrice / conversionFactor, decimals: decimals);
  }

  /// Calculates line item Total Price using the exact independent unit-pair rule:
  ///   1. `Primary Qty × Primary Price`
  ///   2. `Secondary Qty × Secondary Price`
  ///
  /// Uses whichever complete quantity-and-price pair is available.
  /// Never cross-multiplies primary quantity by secondary price (or vice versa),
  /// and never adds two equivalent representations of the same total together.
  static double calculateSalesLineAmount({
    required double? primaryQty,
    required double? secondaryQty,
    required double? primaryPrice,
    required double? secondaryPrice,
    required double conversionFactor,
    required bool hasSecondaryUnit,
    bool autoConvert = true,
    String qtySource = 'primary',
    String priceSource = 'primary',
  }) {
    final pq = (primaryQty != null && primaryQty.isFinite && primaryQty > 0) ? primaryQty : 0.0;
    final sq = (hasSecondaryUnit && secondaryQty != null && secondaryQty.isFinite && secondaryQty > 0)
        ? secondaryQty
        : 0.0;
    final pp = (primaryPrice != null && primaryPrice.isFinite && primaryPrice > 0) ? primaryPrice : 0.0;
    final sp = (hasSecondaryUnit && secondaryPrice != null && secondaryPrice.isFinite && secondaryPrice > 0)
        ? secondaryPrice
        : 0.0;

    final hasPriPair = pq > 0 && pp > 0;
    final hasSecPair = hasSecondaryUnit && sq > 0 && sp > 0;

    if (hasSecPair && (!hasPriPair || (qtySource == 'secondary' && priceSource == 'secondary'))) {
      return roundStockQuantity(sq * sp, decimals: 2);
    }
    if (hasPriPair) {
      return roundStockQuantity(pq * pp, decimals: 2);
    }
    if (hasSecPair) {
      return roundStockQuantity(sq * sp, decimals: 2);
    }
    return 0.0;
  }

  /// Calculates Unit Prices from Total Price and quantities independently:
  ///   - `Primary Price = Total Price ÷ Primary Qty` (null/blank if Primary Qty is blank/0)
  ///   - `Secondary Price = Total Price ÷ Secondary Qty` (null/blank if Secondary Qty is blank/0)
  static Map<String, double>? solveDualUnitPricesFromTotal({
    required double total,
    required double primaryQty,
    required double secondaryQty,
    double conversionFactor = 1.0,
    bool autoConvert = false,
    int decimals = 4,
  }) {
    if (!total.isFinite || total < 0) return null;
    final pq = primaryQty.isFinite && primaryQty > 0 ? primaryQty : 0.0;
    final sq = secondaryQty.isFinite && secondaryQty > 0 ? secondaryQty : 0.0;
    if (pq == 0 && sq == 0) return null;

    final result = <String, double>{};
    if (pq > 0) {
      result['primary_price'] = roundStockQuantity(total / pq, decimals: decimals);
    }
    if (sq > 0) {
      result['secondary_price'] = roundStockQuantity(total / sq, decimals: decimals);
    }
    return result.isEmpty ? null : result;
  }

  /// Calculates Unit Quantities from Total Price and unit prices independently:
  ///   - `Primary Qty = Total Price ÷ Primary Price` (null/blank if Primary Price is blank/0)
  ///   - `Secondary Qty = Total Price ÷ Secondary Price` (null/blank if Secondary Price is blank/0)
  static Map<String, double>? solveDualUnitQuantitiesFromTotal({
    required double total,
    required double primaryPrice,
    required double secondaryPrice,
    double conversionFactor = 1.0,
    bool autoConvert = false,
    int decimals = 4,
  }) {
    if (!total.isFinite || total < 0) return null;
    final pp = primaryPrice.isFinite && primaryPrice > 0 ? primaryPrice : 0.0;
    final sp = secondaryPrice.isFinite && secondaryPrice > 0 ? secondaryPrice : 0.0;
    if (pp == 0 && sp == 0) return null;

    final result = <String, double>{};
    if (pp > 0) {
      result['primary_qty'] = roundStockQuantity(total / pp, decimals: decimals);
    }
    if (sp > 0) {
      result['secondary_qty'] = roundStockQuantity(total / sp, decimals: decimals);
    }
    return result.isEmpty ? null : result;
  }

  /// Independent unit-price solver:
  ///   - When [autoConvert] is `false`, returns an empty result (reverse calculation disabled).
  ///   - When [autoConvert] is `true`:
  ///     - Primary Unit Price = Total ÷ Primary Qty (stays null/blank if Primary Qty missing/0)
  ///     - Secondary Unit Price = Total ÷ Secondary Qty (stays null/blank if Secondary Qty missing/0)
  static DualUnitSolveResult solveUnitPricesFromTotal({
    required double totalAmount,
    double? primaryQty,
    double? secondaryQty,
    double? knownPrimaryPrice,
    double? knownSecondaryPrice,
    required double conversionFactor,
    required bool hasSecondaryUnit,
    required bool autoConvert,
    String anchorPriceSide = 'primary',
    int decimals = 4,
  }) {
    if (!autoConvert) {
      return const DualUnitSolveResult();
    }
    if (!totalAmount.isFinite || totalAmount < 0) {
      return const DualUnitSolveResult(hint: 'Enter a valid non-negative Total Price.');
    }
    final pq = (primaryQty != null && primaryQty.isFinite && primaryQty > 0) ? primaryQty : 0.0;
    final sq = (hasSecondaryUnit && secondaryQty != null && secondaryQty.isFinite && secondaryQty > 0)
        ? secondaryQty
        : 0.0;
    if (pq == 0 && sq == 0) {
      return const DualUnitSolveResult(hint: 'Enter Primary Qty or Secondary Qty to calculate Unit Price.');
    }
    return DualUnitSolveResult(
      primaryPrice: pq > 0 ? roundStockQuantity(totalAmount / pq, decimals: decimals) : null,
      secondaryPrice: sq > 0 ? roundStockQuantity(totalAmount / sq, decimals: decimals) : null,
    );
  }

  /// Independent unit-quantity solver:
  ///   - When [autoConvert] is `false`, returns an empty result (reverse calculation disabled).
  ///   - When [autoConvert] is `true`:
  ///     - Primary Qty = Total ÷ Primary Unit Price (stays null/blank if Primary Price missing/0)
  ///     - Secondary Qty = Total ÷ Secondary Unit Price (stays null/blank if Secondary Price missing/0)
  static DualUnitSolveResult solveQuantitiesFromTotal({
    required double totalAmount,
    double? primaryPrice,
    double? secondaryPrice,
    double? knownPrimaryQty,
    double? knownSecondaryQty,
    required double conversionFactor,
    required bool hasSecondaryUnit,
    required bool autoConvert,
    String anchorQtySide = 'primary',
    int decimals = 4,
  }) {
    if (!autoConvert) {
      return const DualUnitSolveResult();
    }
    if (!totalAmount.isFinite || totalAmount < 0) {
      return const DualUnitSolveResult(hint: 'Enter a valid non-negative Total Price.');
    }
    final pp = (primaryPrice != null && primaryPrice.isFinite && primaryPrice > 0) ? primaryPrice : 0.0;
    final sp = (hasSecondaryUnit && secondaryPrice != null && secondaryPrice.isFinite && secondaryPrice > 0)
        ? secondaryPrice
        : 0.0;
    if (pp == 0 && sp == 0) {
      return const DualUnitSolveResult(hint: 'Enter Primary Price or Secondary Price to calculate Quantity.');
    }
    return DualUnitSolveResult(
      primaryQty: pp > 0 ? roundStockQuantity(totalAmount / pp, decimals: decimals) : null,
      secondaryQty: sp > 0 ? roundStockQuantity(totalAmount / sp, decimals: decimals) : null,
    );
  }

  static bool areStockQuantitiesConsistent({
    required double primaryQty,
    required double secondaryQty,
    required double conversionFactor,
  }) {
    if (!primaryQty.isFinite ||
        !secondaryQty.isFinite ||
        !isValidConversionFactor(conversionFactor)) {
      return false;
    }
    final expectedPrimary = secondaryQty * conversionFactor;
    final scaleTol = conversionFactor.abs() * 0.00051;
    final tolerance = scaleTol > 0.01 ? scaleTol : 0.01;
    return (primaryQty - expectedPrimary).abs() <= tolerance;
  }

  static String formatStockQuantity(double value, {int maxDecimals = 4}) {
    final rounded = roundStockQuantity(value, decimals: maxDecimals);
    String formatted = rounded.toStringAsFixed(maxDecimals);
    if (formatted.contains('.')) {
      formatted = formatted.replaceFirst(RegExp(r'0+$'), '');
      formatted = formatted.replaceFirst(RegExp(r'\.$'), '');
    }
    return formatted == '-0' ? '0' : formatted;
  }

  /// Normalizes Freight Paid By labels to canonical values: `'Buyer'`, `'Seller'`, or `'None'`.
  /// Preserves backward compatibility with legacy `'Company'` rows (`isSales ? 'Buyer' : 'Seller'`).
  static String normalizeFreightPaidBy(String? freightPaidBy, {required bool isSales}) {
    final clean = (freightPaidBy ?? '').trim().toLowerCase();
    if (clean == 'none') return 'None';
    if (clean == 'seller') return 'Seller';
    if (clean == 'buyer') return 'Buyer';
    if (clean == 'company') return isSales ? 'Buyer' : 'Seller';
    return 'Buyer';
  }

  /// Returns true when Transport & Additional Charges apply (`'Buyer'` or `'Seller'`).
  static bool isFreightChargesEnabled(String? freightPaidBy) {
    return (freightPaidBy ?? '').trim().toLowerCase() != 'none';
  }

  /// Returns true when Transport & Additional Charges must be ADDED to Taxable Amount & Grand Total.
  /// - Purchase: `'Buyer'` adds charges.
  /// - Sales: `'Seller'` adds charges.
  static bool shouldAddFreightCharges(String? freightPaidBy, {required bool isSales}) {
    final normalized = normalizeFreightPaidBy(freightPaidBy, isSales: isSales);
    return isSales ? (normalized == 'Seller') : (normalized == 'Buyer');
  }

  /// Returns true when Transport & Additional Charges must be DEDUCTED from Grand Total.
  /// - Purchase: `'Seller'` deducts charges.
  /// - Sales: `'Buyer'` deducts charges.
  static bool shouldDeductFreightCharges(String? freightPaidBy, {required bool isSales}) {
    final normalized = normalizeFreightPaidBy(freightPaidBy, isSales: isSales);
    return isSales ? (normalized == 'Buyer') : (normalized == 'Seller');
  }

  /// Shared invoice calculation engine with explicit opposite rules for Purchase vs Sales:
  /// - Purchase: `'Buyer'` adds charges, `'Seller'` deducts charges, `'None'` zeros & excludes charges.
  /// - Sales: `'Seller'` adds charges, `'Buyer'` deducts charges, `'None'` zeros & excludes charges.
  static Map<String, double> calculateInvoiceFreightSummary({
    required bool isSales,
    required double subtotal,
    required double loadingCharges,
    required double freightCharges,
    required String freightPaidBy,
    double? itemCgst,
    double? itemSgst,
    double? itemIgst,
    double gstRate = 0.0,
    double? freightGstRate,
    bool isInterState = false,
    dynamic roundOffMode,
    double? manualGrandTotal,
  }) {
    final normalized = normalizeFreightPaidBy(freightPaidBy, isSales: isSales);
    final bool chargesEnabled = normalized != 'None';
    final double effectiveLoading = chargesEnabled ? loadingCharges : 0.0;
    final double effectiveFreight = chargesEnabled ? freightCharges : 0.0;
    final double transportTotal = effectiveLoading + effectiveFreight;

    final bool addCharges = shouldAddFreightCharges(normalized, isSales: isSales);
    final bool deductCharges = shouldDeductFreightCharges(normalized, isSales: isSales);
    final double taxable = subtotal + (addCharges ? transportTotal : 0.0);

    double cgst;
    double sgst;
    double igst;
    if (itemCgst != null || itemSgst != null || itemIgst != null) {
      cgst = itemCgst ?? 0.0;
      sgst = itemSgst ?? 0.0;
      igst = itemIgst ?? 0.0;
      final double fRate = freightGstRate ?? gstRate;
      if (addCharges && transportTotal > 0 && fRate > 0) {
        final fGst = calculateGST(
          taxableAmount: transportTotal,
          gstRatePercentage: fRate,
          isInterState: isInterState,
        );
        cgst += fGst['cgst']!;
        sgst += fGst['sgst']!;
        igst += fGst['igst']!;
      }
    } else {
      final baseTax = calculateGST(
        taxableAmount: subtotal,
        gstRatePercentage: gstRate,
        isInterState: isInterState,
      );
      cgst = baseTax['cgst']!;
      sgst = baseTax['sgst']!;
      igst = baseTax['igst']!;
      final double fRate = freightGstRate ?? gstRate;
      if (addCharges && transportTotal > 0 && fRate > 0) {
        final fGst = calculateGST(
          taxableAmount: transportTotal,
          gstRatePercentage: fRate,
          isInterState: isInterState,
        );
        cgst += fGst['cgst']!;
        sgst += fGst['sgst']!;
        igst += fGst['igst']!;
      }
    }

    final double gstAmount = cgst + sgst + igst;
    final double rawTotal = addCharges
        ? (subtotal + transportTotal + gstAmount)
        : (deductCharges
            ? (subtotal + gstAmount - transportTotal).clamp(0.0, double.infinity)
            : (subtotal + gstAmount));
    final effRule = normalizeRoundOffRule(
      roundOffMode ?? (isSales ? FormatService.salesTotalRoundOffRule : FormatService.purchaseTotalRoundOffRule),
      key: isSales ? 'round_off_sales_total' : 'round_off_purchase_total',
    );
    final double grandTotal = (isRoundOffEditable(effRule) && manualGrandTotal != null && manualGrandTotal.isFinite && manualGrandTotal >= 0)
        ? roundStockQuantity(manualGrandTotal, decimals: 2)
        : applyRoundOff(rawTotal, effRule);
    final double roundOff = roundStockQuantity(grandTotal - rawTotal, decimals: 2);

    return {
      'loading_charges': roundStockQuantity(effectiveLoading, decimals: 2),
      'freight_charges': roundStockQuantity(effectiveFreight, decimals: 2),
      'taxable_amount': roundStockQuantity(taxable, decimals: 2),
      'cgst': roundStockQuantity(cgst, decimals: 2),
      'sgst': roundStockQuantity(sgst, decimals: 2),
      'igst': roundStockQuantity(igst, decimals: 2),
      'gst_amount': roundStockQuantity(gstAmount, decimals: 2),
      'raw_total': roundStockQuantity(rawTotal, decimals: 2),
      'round_off': roundOff,
      'grand_total': grandTotal,
    };
  }

  /// Freight is already applied directly to invoice `grand_total`; keep legacy helper at 0.0.
  static double companyFreightDeduction(String? freightPaidBy, double freightCharges) {
    return 0.0;
  }

  /// Calculates Purchase Invoice totals:
  /// - `freightPaidBy == 'Buyer'`: loading + freight ADDED to taxable subtotal (+ freight GST) and Grand Total.
  /// - `freightPaidBy == 'Seller'`: loading + freight DEDUCTED from Grand Total.
  /// - `freightPaidBy == 'None'`: charges forced to 0 and excluded from all calculations.
  static Map<String, double> calculatePurchaseInvoiceSummary({
    required double subtotal,
    required double loadingCharges,
    required double freightCharges,
    required String freightPaidBy,
    required double itemCgst,
    required double itemSgst,
    required double itemIgst,
    double freightGstRate = 0.0,
    bool isInterState = false,
    dynamic roundOffMode,
    double? manualGrandTotal,
  }) {
    return calculateInvoiceFreightSummary(
      isSales: false,
      subtotal: subtotal,
      loadingCharges: loadingCharges,
      freightCharges: freightCharges,
      freightPaidBy: freightPaidBy,
      itemCgst: itemCgst,
      itemSgst: itemSgst,
      itemIgst: itemIgst,
      freightGstRate: freightGstRate,
      isInterState: isInterState,
      roundOffMode: roundOffMode,
      manualGrandTotal: manualGrandTotal,
    );
  }

  /// Calculates Sales Invoice totals (opposite direction of Purchase):
  /// - `freightPaidBy == 'Seller'`: loading + freight ADDED to taxable subtotal (+ freight GST) and Grand Total.
  /// - `freightPaidBy == 'Buyer'`: loading + freight DEDUCTED from Grand Total.
  /// - `freightPaidBy == 'None'`: charges forced to 0 and excluded from all calculations.
  static Map<String, double> calculateSalesInvoiceSummary({
    required double subtotal,
    required double loadingCharges,
    required double freightCharges,
    required String freightPaidBy,
    double? itemCgst,
    double? itemSgst,
    double? itemIgst,
    double gstRate = 0.0,
    double? freightGstRate,
    bool isInterState = false,
    dynamic roundOffMode,
    double? manualGrandTotal,
  }) {
    return calculateInvoiceFreightSummary(
      isSales: true,
      subtotal: subtotal,
      loadingCharges: loadingCharges,
      freightCharges: freightCharges,
      freightPaidBy: freightPaidBy,
      itemCgst: itemCgst,
      itemSgst: itemSgst,
      itemIgst: itemIgst,
      gstRate: gstRate,
      freightGstRate: freightGstRate,
      isInterState: isInterState,
      roundOffMode: roundOffMode,
      manualGrandTotal: manualGrandTotal,
    );
  }

  /// Calculates remaining Vendor payable balance against the original Purchase Invoice Grand Total.
  static double calculatePurchaseInvoiceBalance({
    required double grandTotal,
    required double previousPaid,
    required double currentPaid,
    required double discount,
    double companyFreight = 0.0,
  }) {
    final rem = grandTotal - previousPaid - currentPaid - discount - companyFreight;
    return rem <= 0 ? 0.0 : roundStockQuantity(rem, decimals: 2);
  }

  /// Classifies a configured Payment Mode label into one of:
  /// `'cash' | 'upi' | 'bank_transfer' | 'cheque' | 'other'`
  /// so forms, payment dialogs, PDFs, and print templates show only relevant details.
  static String classifyPaymentMode(String? mode) {
    final clean = (mode ?? '').trim().toLowerCase();
    if (clean.isEmpty) return 'other';
    if (clean == 'cash' || clean.contains('petty cash')) return 'cash';
    if (clean.contains('upi') ||
        clean.contains('gpay') ||
        clean.contains('phonepe') ||
        clean.contains('paytm') ||
        clean.contains('qr')) {
      return 'upi';
    }
    if (clean.contains('cheque') || clean.contains('check') || clean.contains('dd')) {
      return 'cheque';
    }
    if (clean.contains('bank') ||
        clean.contains('neft') ||
        clean.contains('rtgs') ||
        clean.contains('imps') ||
        clean.contains('transfer') ||
        clean.contains('wire')) {
      return 'bank_transfer';
    }
    return 'other';
  }

  /// Parses DD/MM/YYYY, YYYY-MM-DD, or ISO timestamp strings safely for chronological oldest-first ordering.
  static DateTime parseInvoiceDateForSort(String? rawDate) {
    final s = (rawDate ?? '').trim();
    if (s.isEmpty) return DateTime(9999, 12, 31);
    final dateOnly = s.split('T').first.split(' ').first;
    if (dateOnly.contains('/')) {
      final parts = dateOnly.split('/');
      if (parts.length == 3) {
        final d = int.tryParse(parts[0]);
        final m = int.tryParse(parts[1]);
        var y = int.tryParse(parts[2]);
        if (d != null && m != null && y != null) {
          if (y < 100) y += 2000;
          return DateTime(y, m, d);
        }
      }
    }
    final parsed = DateTime.tryParse(dateOnly);
    return parsed ?? DateTime(9999, 12, 31);
  }

  static int toPaise(num? val) {
    if (val == null) return 0;
    return (val.toDouble() * 100).round();
  }

  static double fromPaise(int paise) {
    return (paise / 100.0);
  }

  /// Allocates [totalPayment] oldest-first across [outstandingBalances], then allocates
  /// [totalDiscount] backwards starting from the last invoice that still has an
  /// outstanding balance after payment allocation.
  /// Returns list of `{payment: double, discount: double, remaining_after: double}` aligned to input indices.
  /// Never allocates discount to invoices already settled (0 remaining after payment),
  /// never exceeds any invoice's remaining balance, and leaves discount at 0 if all
  /// invoices are settled by [totalPayment].
  static List<Map<String, double>> allocateOldestFirst({
    required List<double> outstandingBalances,
    required double totalPayment,
    double totalDiscount = 0.0,
  }) {
    final balPaise = outstandingBalances.map((b) => b <= 0 ? 0 : toPaise(b)).toList();
    var remPayP = totalPayment <= 0 ? 0 : toPaise(totalPayment);

    final payAlloc = List<int>.filled(balPaise.length, 0);
    final remAfterPay = List<int>.filled(balPaise.length, 0);
    for (int i = 0; i < balPaise.length; i++) {
      final p = remPayP < balPaise[i] ? remPayP : balPaise[i];
      payAlloc[i] = p;
      remPayP -= p;
      remAfterPay[i] = balPaise[i] - p;
    }

    var remDiscP = totalDiscount <= 0 ? 0 : toPaise(totalDiscount);
    final discAlloc = List<int>.filled(balPaise.length, 0);
    for (int i = balPaise.length - 1; i >= 0; i--) {
      if (remDiscP <= 0) break;
      final avail = remAfterPay[i];
      if (avail <= 0) continue;
      final d = remDiscP < avail ? remDiscP : avail;
      discAlloc[i] = d;
      remDiscP -= d;
    }

    final out = <Map<String, double>>[];
    for (int i = 0; i < balPaise.length; i++) {
      final remAfter = remAfterPay[i] - discAlloc[i];
      out.add({
        'payment': fromPaise(payAlloc[i]),
        'discount': fromPaise(discAlloc[i]),
        'remaining_after': fromPaise(remAfter),
      });
    }
    return out;
  }

  /// Formats a product or line-item display label to include its Sub-Type when present.
  static String formatProductDisplayName(
    dynamic baseName, {
    dynamic subTypeName,
    dynamic product,
    dynamic item,
  }) {
    final base = (baseName ?? product?['name'] ?? item?['description'] ?? '').toString().trim();
    if (base.isEmpty) return '';
    final resolvedSub = (subTypeName ??
            item?['sub_type_name'] ??
            (item?['sub_type'] is Map ? item['sub_type']['name'] : null) ??
            product?['sub_type_name'] ??
            (product?['sub_type'] is Map ? product['sub_type']['name'] : null) ??
            '')
        .toString()
        .trim();
    if (resolvedSub.isEmpty) return base;
    if (base.toLowerCase().contains('($resolvedSub)'.toLowerCase()) ||
        base.toLowerCase().contains('- $resolvedSub'.toLowerCase())) {
      return base;
    }
    return '$base ($resolvedSub)';
  }

  /// Resolves consistent display values for Payroll Batch, Payslip, Employee Payroll Detail, and PDF.
  /// Preserves Paid/Partial/Carried Forward and manually overridden records; recalculates Unpaid
  /// non-overridden records using active Round-Off Settings without double rounding.
  static Map<String, dynamic> resolvePayrollDisplayTotals(Map<String, dynamic> payroll) {
    final String status = (payroll['status'] ?? 'Unpaid').toString();
    final double gross = (payroll['gross_salary'] as num?)?.toDouble() ?? 0.0;
    final double attendanceSal = (payroll['attendance_salary'] as num?)?.toDouble() ?? 0.0;
    final double jobworkSal = (payroll['jobwork_salary'] as num?)?.toDouble() ?? 0.0;
    final double advDed = (payroll['advance_deduction'] as num?)?.toDouble() ?? 0.0;
    final double savedPerm = (payroll['permission_deduction'] as num?)?.toDouble() ?? 0.0;
    final double? savedNet = (payroll['net_salary'] as num?)?.toDouble();

    Map<String, dynamic> bdMap = {};
    final rawBd = payroll['calculation_breakdown'];
    if (rawBd is String && rawBd.trim().isNotEmpty) {
      try {
        final dec = jsonDecode(rawBd);
        if (dec is Map) bdMap = Map<String, dynamic>.from(dec);
      } catch (_) {}
    } else if (rawBd is Map) {
      bdMap = Map<String, dynamic>.from(rawBd);
    }

    final bool attIncl = bdMap['attendance_salary_is_final_payable'] == true;
    final double preDedGross = () {
      if (bdMap['base_wage'] != null) {
        final double bw = (bdMap['base_wage'] as num).toDouble();
        final double ha = (bdMap['holiday_additional_pay'] as num?)?.toDouble() ??
            (payroll['holiday_additional_pay'] as num?)?.toDouble() ??
            0.0;
        final double adj = (bdMap['daily_salary_adjustments'] as num?)?.toDouble() ??
            (payroll['daily_salary_adjustments'] as num?)?.toDouble() ??
            0.0;
        final double curGross = (bdMap['current_period_gross_salary'] as num?)?.toDouble() ??
            (bw + ha + adj + jobworkSal);
        final double prevBal = (bdMap['previous_balance'] as num?)?.toDouble() ?? 0.0;
        if (bdMap['current_period_gross_salary'] != null) {
          return double.parse((curGross + prevBal).toStringAsFixed(2));
        }
        final double oa = (bdMap['other_allowances'] as num?)?.toDouble() ??
            ((payroll['allowances'] as num?)?.toDouble() ?? jobworkSal);
        return double.parse((bw + ha + adj + oa).toStringAsFixed(2));
      }
      if (attIncl) return double.parse((gross + savedPerm).toStringAsFixed(2));
      return gross;
    }();
    final double prevBalance = (bdMap['previous_balance'] as num?)?.toDouble() ??
        (((payroll['allowances'] as num?)?.toDouble() ?? jobworkSal) - jobworkSal);
    final double curPeriodGross = (bdMap['current_period_gross_salary'] as num?)?.toDouble() ??
        double.parse((preDedGross - prevBalance).toStringAsFixed(2));
    final double preDedAtt = () {
      if (!attIncl) return attendanceSal;
      if (bdMap['base_wage'] != null) {
        final double bw = (bdMap['base_wage'] as num).toDouble();
        final double ha = (bdMap['holiday_additional_pay'] as num?)?.toDouble() ??
            (payroll['holiday_additional_pay'] as num?)?.toDouble() ??
            0.0;
        final double adj = (bdMap['daily_salary_adjustments'] as num?)?.toDouble() ??
            (payroll['daily_salary_adjustments'] as num?)?.toDouble() ??
            0.0;
        return double.parse((bw + ha + adj).toStringAsFixed(2));
      }
      return double.parse((attendanceSal + savedPerm).toStringAsFixed(2));
    }();

    final double rawPermBase = (bdMap['raw_permission_deduction'] as num?)?.toDouble() ?? savedPerm;
    final bool isLockedStatus = status == 'Paid' ||
        status == 'Partial' ||
        status == 'Overpaid' ||
        status == 'Carried Forward';
    final bool wasPermManual = bdMap['manual_permission_deduction_override'] == true;
    final double autoPerm = applyRoundOff(rawPermBase, FormatService.permissionDeductionRoundOffRule);
    final double permDeduction = (isLockedStatus || wasPermManual) ? savedPerm : autoPerm;

    final double unroundedNet = preDedGross - permDeduction - advDed;
    final double autoNet = applyRoundOff(unroundedNet, FormatService.finalNetSalaryRoundOffRule);

    bool wasNetManual = bdMap['manual_net_salary_override'] == true;
    if (!bdMap.containsKey('manual_net_salary_override') && savedNet != null) {
      final double? bdAutoNet = (bdMap['auto_net_salary'] as num?)?.toDouble();
      if (bdAutoNet != null) {
        wasNetManual = (savedNet - bdAutoNet).abs() > 0.01;
      } else {
        final double unroundedLegacy = preDedGross - savedPerm - advDed;
        wasNetManual = (savedNet - unroundedLegacy).abs() > 0.01 &&
            (savedNet - autoNet).abs() > 0.01 &&
            !bdMap.containsKey('round_off_settings');
      }
    }

    final double finalNetSalary = ((isLockedStatus || wasNetManual) && savedNet != null)
        ? savedNet
        : autoNet;

    return <String, dynamic>{
      'att_incl': attIncl,
      'pre_deduction_gross': preDedGross,
      'current_period_gross_salary': curPeriodGross,
      'previous_balance': prevBalance,
      'pre_deduction_attendance': preDedAtt,
      'raw_permission_deduction': rawPermBase,
      'saved_permission_deduction': savedPerm,
      'auto_permission_deduction': autoPerm,
      'permission_deduction': permDeduction,
      'manual_perm_override': wasPermManual,
      'unrounded_net_salary': unroundedNet,
      'auto_net_salary': autoNet,
      'final_net_salary': finalNetSalary,
      'manual_net_override': wasNetManual,
      'is_locked_status': isLockedStatus,
    };
  }

  /// Computes a party's period balance summary for Purchase / Sales Invoices
  /// without adding the opening balance into the invoice's own Grand Total and
  /// without double-counting the current invoice or linked uninvoiced order.
  static Map<String, dynamic> calculateInvoicePartyBalanceSummary({
    required bool isPurchase,
    required Map<String, dynamic>? periodBalance,
    required double currentInvoiceTotal,
    double currentInvoicePaid = 0.0,
    double currentInvoiceDiscount = 0.0,
    bool isEditMode = false,
    double savedInvoiceTotal = 0.0,
    double savedInvoicePaid = 0.0,
    double savedInvoiceDiscount = 0.0,
    double recordedPaymentTotal = 0.0,
    double recordedDiscountTotal = 0.0,
    bool hasLinkedUninvoicedOrder = false,
    double linkedOrderTotal = 0.0,
    double linkedOrderSettled = 0.0,
    String? periodName,
  }) {
    final pb = periodBalance ?? const <String, dynamic>{};

    double parseSignedOpening() {
      if (pb['opening_signed'] is num) {
        return (pb['opening_signed'] as num).toDouble();
      }
      final rawMag = ((pb['opening_balance'] ?? pb['opening_amount']) as num?)?.toDouble() ?? 0.0;
      final dir = (pb['opening_direction'] ?? '').toString().trim().toLowerCase();
      if (isPurchase) {
        return dir == 'debit' ? -rawMag : rawMag;
      } else {
        return dir == 'credit' ? -rawMag : rawMag;
      }
    }

    final double openingSigned = parseSignedOpening();
    final double totalIncreases = (pb['total_increases'] as num?)?.toDouble() ?? 0.0;
    final double totalDecreases = (pb['total_decreases'] as num?)?.toDouble() ?? 0.0;

    final double currentInputSettled =
        (currentInvoicePaid < 0 ? 0.0 : currentInvoicePaid) +
        (currentInvoiceDiscount < 0 ? 0.0 : currentInvoiceDiscount);

    double otherInvoicesTotal = totalIncreases;
    double otherPaymentsTotal = totalDecreases;
    double effectiveCurrentSettled = currentInputSettled;

    if (isEditMode) {
      otherInvoicesTotal = (totalIncreases - savedInvoiceTotal) < 0 ? 0.0 : (totalIncreases - savedInvoiceTotal);
      final double savedSettledInPeriod = recordedPaymentTotal > 0.005
          ? (recordedPaymentTotal + recordedDiscountTotal)
          : (savedInvoicePaid + savedInvoiceDiscount);
      otherPaymentsTotal = (totalDecreases - savedSettledInPeriod) < 0 ? 0.0 : (totalDecreases - savedSettledInPeriod);
      if (recordedPaymentTotal > 0.005) {
        final double recTotal = recordedPaymentTotal + recordedDiscountTotal;
        effectiveCurrentSettled = currentInputSettled > recTotal ? currentInputSettled : recTotal;
      }
    } else if (hasLinkedUninvoicedOrder) {
      otherInvoicesTotal = (totalIncreases - linkedOrderTotal) < 0 ? 0.0 : (totalIncreases - linkedOrderTotal);
      otherPaymentsTotal = (totalDecreases - linkedOrderSettled) < 0 ? 0.0 : (totalDecreases - linkedOrderSettled);
    }

    final double previousBalanceSigned = openingSigned + otherInvoicesTotal - otherPaymentsTotal;
    final double closingSigned = previousBalanceSigned + currentInvoiceTotal - effectiveCurrentSettled;

    String dirCode(double s) {
      if (isPurchase) return s >= -0.005 ? 'Cr' : 'Dr';
      return s >= -0.005 ? 'Dr' : 'Cr';
    }

    String dirName(double s) => dirCode(s) == 'Cr' ? 'credit' : 'debit';

    String dirLabel(double s) {
      if (isPurchase) {
        return s >= -0.005 ? 'Payable (Cr)' : 'Advance (Dr)';
      }
      return s >= -0.005 ? 'Receivable (Dr)' : 'Advance (Cr)';
    }

    double r2(double v) => double.parse(v.toStringAsFixed(2));
    final double openingSettled = (pb['opening_settled'] as num?)?.toDouble() ?? 0.0;
    final double openingRemaining = pb['opening_remaining'] is num
        ? (pb['opening_remaining'] as num).toDouble()
        : (openingSigned > 0 ? ((openingSigned - openingSettled) < 0 ? 0.0 : (openingSigned - openingSettled)) : 0.0);

    return <String, dynamic>{
      'period_name': (periodName ?? pb['period_name'])?.toString(),
      'opening_balance': r2(openingSigned.abs()),
      'opening_signed': r2(openingSigned),
      'opening_direction': dirName(openingSigned),
      'opening_direction_code': dirCode(openingSigned),
      'opening_direction_label': dirLabel(openingSigned),
      'opening_settled': r2(openingSettled),
      'opening_remaining': r2(openingRemaining),
      'other_invoices_total': r2(otherInvoicesTotal),
      'other_payments_total': r2(otherPaymentsTotal),
      'previous_balance': r2(previousBalanceSigned.abs()),
      'previous_balance_signed': r2(previousBalanceSigned),
      'previous_direction': dirName(previousBalanceSigned),
      'previous_direction_code': dirCode(previousBalanceSigned),
      'previous_direction_label': dirLabel(previousBalanceSigned),
      'current_invoice_total': r2(currentInvoiceTotal),
      'current_invoice_payments': r2(effectiveCurrentSettled),
      'total_payments_adjustments': r2(otherPaymentsTotal + effectiveCurrentSettled),
      'closing_balance': r2(closingSigned.abs()),
      'closing_signed': r2(closingSigned),
      'closing_direction': dirName(closingSigned),
      'closing_direction_code': dirCode(closingSigned),
      'closing_direction_label': dirLabel(closingSigned),
    };
  }

  /// Splits a payment + discount allocation between Previous Opening Balance
  /// and Current Invoice Balance using exact integer paise arithmetic.
  static Map<String, double> allocatePaymentAcrossOpeningAndInvoice({
    required double paymentAmount,
    required double discountAmount,
    required double openingRemaining,
    required double invoiceRemaining,
    bool includeOpeningBalance = true,
    String allocationOrder = 'opening_first',
  }) {
    int toP(double v) => v <= 0 ? 0 : (v * 100).round();
    double fromP(int p) => double.parse((p / 100.0).toStringAsFixed(2));

    final int payP = toP(paymentAmount);
    final int discP = toP(discountAmount);
    final int openRemP = includeOpeningBalance ? toP(openingRemaining) : 0;
    final int invRemP = toP(invoiceRemaining);

    int openPayP = 0;
    int openDiscP = 0;
    int invPayP = payP;
    int invDiscP = discP;

    if (includeOpeningBalance && openRemP > 0) {
      if (allocationOrder == 'invoice_first') {
        invPayP = payP < invRemP ? payP : invRemP;
        final int invLeft = (invRemP - invPayP) < 0 ? 0 : (invRemP - invPayP);
        invDiscP = discP < invLeft ? discP : invLeft;
        openPayP = (payP - invPayP) < 0 ? 0 : (payP - invPayP);
        openDiscP = (discP - invDiscP) < 0 ? 0 : (discP - invDiscP);
      } else {
        openPayP = payP < openRemP ? payP : openRemP;
        final int openLeft = (openRemP - openPayP) < 0 ? 0 : (openRemP - openPayP);
        openDiscP = discP < openLeft ? discP : openLeft;
        invPayP = (payP - openPayP) < 0 ? 0 : (payP - openPayP);
        invDiscP = (discP - openDiscP) < 0 ? 0 : (discP - openDiscP);
      }
    }

    final int remOpenAfter = (openRemP - openPayP - openDiscP) < 0 ? 0 : (openRemP - openPayP - openDiscP);
    final int remInvAfter = (invRemP - invPayP - invDiscP) < 0 ? 0 : (invRemP - invPayP - invDiscP);

    return {
      'opening_paid': fromP(openPayP),
      'opening_discount': fromP(openDiscP),
      'invoice_paid': fromP(invPayP),
      'invoice_discount': fromP(invDiscP),
      'remaining_opening': fromP(remOpenAfter),
      'remaining_invoice': fromP(remInvAfter),
      'remaining_total': fromP(remOpenAfter + remInvAfter),
    };
  }

  /// Calculates Total Working Duration, Permission Hours, and Net Working Hours
  /// safely for an attendance record without double-deducting permissions.
  static Map<String, double> calculateAttendanceWorkingHours({
    String? status,
    dynamic hoursWorked,
    dynamic permissionHours,
    List<dynamic>? permissionEntries,
    double? defaultDailyHours,
    dynamic permissionStatus,
    dynamic checkIn,
    dynamic checkOut,
  }) {
    double parseNum(dynamic val) {
      if (val == null) return 0.0;
      if (val is num) return val.isFinite ? val.toDouble() : 0.0;
      final parsed = double.tryParse(val.toString().trim());
      if (parsed == null || !parsed.isFinite) return 0.0;
      return parsed;
    }

    final normStatus = (status ?? '').trim().toLowerCase();
    if (normStatus == 'absent' || normStatus == 'holiday / not worked' || normStatus == 'holiday') {
      return const {
        'total_hours': 0.0,
        'permission_hours': 0.0,
        'net_hours': 0.0,
      };
    }

    final bool hasCheckIn = checkIn != null && checkIn.toString().trim().isNotEmpty;
    final bool hasCheckOut = checkOut != null && checkOut.toString().trim().isNotEmpty;
    final bool incompletePunch = hasCheckIn != hasCheckOut;

    double totalHours = parseNum(hoursWorked);
    if (totalHours < 0) totalHours = 0.0;

    if (totalHours <= 0 && !incompletePunch && defaultDailyHours != null && defaultDailyHours > 0) {
      if (normStatus == 'half day') {
        totalHours = double.parse((defaultDailyHours * 0.5).toStringAsFixed(2));
      } else if (normStatus == 'present' || normStatus.isEmpty) {
        totalHours = double.parse(defaultDailyHours.toStringAsFixed(2));
      }
    }

    double permTotal = 0.0;
    if (permissionEntries != null && permissionEntries.isNotEmpty) {
      final seenIds = <dynamic>{};
      for (final entry in permissionEntries) {
        if (entry is! Map) continue;
        final eid = entry['id'];
        if (eid != null && !seenIds.add(eid)) continue;
        final st = (entry['permission_status'] ?? entry['status'] ?? '').toString().trim().toLowerCase();
        if (st == 'rejected') continue;
        final pVal = parseNum(entry['permission_hours'] ?? entry['hours'] ?? entry['duration_hours']);
        if (pVal > 0) permTotal += pVal;
      }
    } else {
      final pSt = (permissionStatus ?? '').toString().trim().toLowerCase();
      if (pSt != 'rejected') {
        permTotal = parseNum(permissionHours);
        if (permTotal < 0) permTotal = 0.0;
      }
    }

    final effectivePerm = permTotal > totalHours ? totalHours : permTotal;
    final double netHours = double.parse((totalHours - effectivePerm).clamp(0.0, totalHours).toStringAsFixed(4));
    return {
      'total_hours': double.parse(totalHours.toStringAsFixed(4)),
      'permission_hours': double.parse(effectivePerm.toStringAsFixed(4)),
      'net_hours': netHours,
    };
  }

  /// Formats decimal hours into human-readable hours & minutes (e.g., 8.0 -> "8h 00m").
  static String formatWorkingHoursMinutes(double hours) {
    if (!hours.isFinite || hours <= 0) return '0h 00m';
    final int totalMinutes = (hours * 60).round();
    if (totalMinutes <= 0) return '0h 00m';
    final int h = totalMinutes ~/ 60;
    final int m = totalMinutes % 60;
    return '${h}h ${m.toString().padLeft(2, '0')}m';
  }

  /// Formats compact hours/minutes for narrow table badges (e.g., 1.0 -> "1h", 0.5 -> "30m", 1.5 -> "1h 30m").
  static String formatCompactHoursMinutes(double hours) {
    if (!hours.isFinite || hours <= 0) return '0m';
    final int totalMinutes = (hours * 60).round();
    if (totalMinutes <= 0) return '0m';
    final int h = totalMinutes ~/ 60;
    final int m = totalMinutes % 60;
    if (h == 0) return '${m}m';
    if (m == 0) return '${h}h';
    return '${h}h ${m.toString().padLeft(2, '0')}m';
  }
}
