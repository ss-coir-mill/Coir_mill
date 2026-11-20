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
  static double calculateGrossSalary({
    required double baseWage,
    double jobworkSalary = 0.0,
    double previousArrears = 0.0,
  }) {
    return baseWage + jobworkSalary + previousArrears;
  }

  static double calculateNetSalary({
    required double grossSalary,
    double advanceDeduction = 0.0,
    double permissionDeduction = 0.0,
  }) {
    return (grossSalary - advanceDeduction - permissionDeduction).roundToDouble();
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

}
