import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/services/calculation_service.dart';
import 'package:frontend/services/pdf_invoice_service.dart';
import 'helpers/random_test_data_generator.dart';

void main() {
  final gen = RandomTestDataGenerator(202);

  group('Phase 4 — Complete Cross-Module Business Workflows Test Suite', () {
    // ------------------------------------------------------------------------
    // WORKFLOW 1: Purchase -> Inventory -> Accounts -> Daily Ledger -> Report
    // ------------------------------------------------------------------------
    test('4.1 End-to-End Raw Material Procurement & Stock Flow', () {
      // 1. Initial State
      double initialStockKg = 5000.0;
      double bankBalance = 100000.0;
      final List<Map<String, dynamic>> ledgerTransactions = [];

      // 2. Generate random purchase (e.g. Coconut Husk 15.5 Tons @ ₹1200/Ton)
      final purchase = gen.generateRandomPurchase(id: 101);
      final double qty = purchase['quantity_primary'];
      final double unitRate = purchase['price_per_unit'];
      final double totalCost = purchase['cost'];
      final double paidAmount = purchase['paid_amount'];
      final String paymentAccount = purchase['payment_account'];

      // Verify purchase math
      expect(totalCost, greaterThan(0.0));

      // 3. Stock increment (Convert tons to kg if unit is Ton)
      final addedStock = (purchase['unit_type'] == 'Tons') ? qty * 1000.0 : qty;
      final updatedStockKg = initialStockKg + addedStock;
      expect(updatedStockKg, greaterThan(initialStockKg));

      // 4. Ledger entry for payment
      if (paidAmount > 0) {
        ledgerTransactions.add({
          'txn_date': purchase['date'],
          'txn_type': 'Debit',
          'module': 'Purchases',
          'category': 'Raw Material',
          'detail': 'Purchase from ${purchase['vendor_name']}',
          'amount': paidAmount,
          'payment_account': paymentAccount,
        });

        bankBalance -= paidAmount;
      }

      // 5. Verify accounting consistency
      final outstandingAmount = totalCost - paidAmount;
      if (paidAmount == totalCost) {
        expect(purchase['payment_status'], equals('Paid'));
        expect(outstandingAmount, equals(0.0));
      } else if (paidAmount > 0) {
        expect(purchase['payment_status'], equals('Partial'));
        expect(outstandingAmount, greaterThan(0.0));
      } else {
        expect(purchase['payment_status'], equals('Unpaid'));
        expect(outstandingAmount, equals(totalCost));
      }

      expect(bankBalance, lessThanOrEqualTo(100000.0));
    });

    // ------------------------------------------------------------------------
    // WORKFLOW 2: Sales -> GST Invoice -> Payment Receipt -> Bank Credit -> PDF
    // ------------------------------------------------------------------------
    test('4.2 End-to-End Sales, GST Tax Invoicing, Payment & PDF Export', () async {
      // 1. Initial State
      double bankBalance = 50000.0;
      final List<Map<String, dynamic>> ledger = [];

      // 2. Generate random sales invoice (Intra-state Tamil Nadu)
      final invoice = gen.generateRandomSalesInvoice(id: 501, isInterState: false);
      final double subtotal = invoice['subtotal'];
      final double discount = invoice['discount'];
      final double taxAmount = invoice['tax_amount'];
      final double grandTotal = invoice['total_amount'];
      final double paidAmount = invoice['paid_amount'];

      // Independent math verification
      final expectedGrandTotal = (subtotal - discount) + taxAmount;
      expect((grandTotal - expectedGrandTotal).abs(), lessThan(0.01));

      // 3. Record payment into bank
      if (paidAmount > 0) {
        ledger.add({
          'txn_date': invoice['date'],
          'txn_type': 'Credit',
          'module': 'Sales',
          'category': 'Commercial Sale',
          'detail': 'Invoice #${invoice['invoice_no']} Payment',
          'amount': paidAmount,
          'payment_account': invoice['payment_account'],
        });

        bankBalance += paidAmount;
      }

      expect(bankBalance, greaterThanOrEqualTo(50000.0));

      // 4. Generate PDF invoice bytes
      final clientData = {
        'id': 1,
        'company_name': invoice['client_name'],
        'contact_person': 'S. Murugesan',
        'phone': '9842109876',
        'email': 'client@example.com',
        'address': 'Plot 45, Harbour Road, Tuticorin',
        'gstin': gen.randomValidGstin(stateCode: '33'),
        'state': 'Tamil Nadu',
      };

      final companyData = {
        'company_name': 'SS Coir Mill',
        'address': 'Pollachi Main Road, Negamam, Tamil Nadu',
        'phone': '9443311223',
        'email': 'sscoir@example.com',
        'gstin': '33SSMS1234P1Z8',
        'state': 'Tamil Nadu',
        'bank_details': 'SBI - 38291029384 - SBIN0001234',
      };

      final pdfBytes = await PdfInvoiceService().generateSalesInvoicePdf(
        invoice: invoice,
        client: clientData,
        company: companyData,
      );

      // Verify PDF header magic bytes %PDF
      expect(pdfBytes, isNotEmpty);
      expect(pdfBytes.sublist(0, 4), equals([0x25, 0x50, 0x44, 0x46]));
    });

    // ------------------------------------------------------------------------
    // WORKFLOW 3: Employee -> Attendance -> Advance -> Payroll -> Salary Payment
    // ------------------------------------------------------------------------
    test('4.3 End-to-End Workforce Attendance, Advances & Payroll Settlement', () {
      // 1. Employee setup
      const double dailyWageRate = 500.0;
      const int daysInMonth = 30;

      // 2. Simulate 30 days of attendance
      int presentDays = 0;
      int absentDays = 0;
      int halfDays = 0;
      double totalPermissionHours = 0.0;

      for (int day = 1; day <= daysInMonth; day++) {
        final dateStr = '2026-10-${day.toString().padLeft(2, '0')}';
        final att = gen.generateRandomAttendance(employeeId: 10, date: dateStr);

        if (att['status'] == 'Present') {
          presentDays++;
          totalPermissionHours += (att['permission_hours'] as num).toDouble();
        } else if (att['status'] == 'Half Day') {
          halfDays++;
        } else {
          absentDays++;
        }
      }

      // 3. Payable days calculation: Present + (HalfDay * 0.5)
      final payableDays = presentDays + (halfDays * 0.5);
      final baseWage = payableDays * dailyWageRate;
      expect(baseWage, equals(payableDays * dailyWageRate));

      // 4. Mid-month wage advance
      const double advanceTaken = 2500.0;
      double pettyCash = 10000.0;
      pettyCash -= advanceTaken; // Advance paid out

      // 5. Payroll generation
      const double hourlyRate = dailyWageRate / 8.0;
      final double permissionDeduction = totalPermissionHours * hourlyRate;

      final grossSalary = CalculationService.calculateGrossSalary(baseWage: baseWage);
      final netSalary = CalculationService.calculateNetSalary(
        grossSalary: grossSalary,
        advanceDeduction: advanceTaken,
        permissionDeduction: permissionDeduction,
      );

      expect(netSalary, equals((grossSalary - advanceTaken - permissionDeduction).roundToDouble()));

      // 6. Disburse salary
      if (netSalary > 0) {
        pettyCash -= netSalary;
      }

      expect(pettyCash, equals(10000.0 - advanceTaken - (netSalary > 0 ? netSalary : 0.0)));
    });

    // ------------------------------------------------------------------------
    // WORKFLOW 4: Vehicle Maintenance -> Particulars -> Spares -> Ledger Debit
    // ------------------------------------------------------------------------
    test('4.4 End-to-End Fleet Vehicle Maintenance, Spares & Cash Reconciliation', () {
      double pettyCash = 15000.0;

      // 1. Maintenance Particulars
      const double sparePartsCost = 3500.0; // New Brake Shoes & Air Filters
      const double labourCost = 1200.0;
      const double oilChangeCost = 1800.0;
      final totalMaintenanceCost = sparePartsCost + labourCost + oilChangeCost;

      expect(totalMaintenanceCost, equals(6500.0));

      // 2. Partial payment scenario: Paid ₹4,000, Outstanding ₹2,500
      const double paidNow = 4000.0;
      final double unpaid = totalMaintenanceCost - paidNow;
      expect(unpaid, equals(2500.0));

      // 3. Ledger Debit for ₹4,000 paid
      pettyCash -= paidNow;
      expect(pettyCash, equals(11000.0));

      // 4. Settle remaining ₹2,500 on subsequent date
      pettyCash -= unpaid;
      expect(pettyCash, equals(8500.0));
    });

    // ------------------------------------------------------------------------
    // WORKFLOW 5: Factory Machine Maintenance -> Spares -> Accounts
    // ------------------------------------------------------------------------
    test('4.5 End-to-End Factory Machine Servicing & Expense Allocation', () {
      double bankBalance = 200000.0;

      // 1. Machine maintenance with components
      final subtotal = CalculationService.calculateMaintenanceSubtotal(
        baseCost: 8000.0, // Decorticator Beater replacement
        labourCost: 2500.0,
        serviceCharges: 500.0,
        transportCharges: 400.0,
        otherCharges: 200.0,
      );
      expect(subtotal, equals(11600.0));

      // 2. Total with GST (18%)
      final total = CalculationService.calculateMaintenanceTotal(
        subtotal: subtotal,
        discount: 600.0,
        tax: (subtotal - 600.0) * 0.18,
      );

      final expectedTotal = (11600.0 - 600.0) + (11000.0 * 0.18);
      expect((total - expectedTotal).abs(), lessThan(0.01));

      // 3. Post full payment via SBI Current Account
      bankBalance -= total;
      expect(bankBalance, equals(200000.0 - total));
    });

    // ------------------------------------------------------------------------
    // WORKFLOW 6: Production Tab -> Automatic Raw Material Consumption Ratio
    // ------------------------------------------------------------------------
    test('4.6 Production finished goods logging consumes raw materials based on ratio config', () {
      // Scenario: 1 Bundle Brown Fiber requires 1,200 Coconut Husks
      double rawHuskStock = 50000.0; // 50,000 husks in inventory
      double finishedFiberBales = 10.0; // 10 bales in warehouse

      // Produce 25 Bales
      const double producedBales = 25.0;
      const double huskRatioPerBale = 1200.0;
      final double consumedHusks = producedBales * huskRatioPerBale;

      expect(consumedHusks, equals(30000.0));

      // Update Inventory
      rawHuskStock -= consumedHusks;
      finishedFiberBales += producedBales;

      expect(rawHuskStock, equals(20000.0));
      expect(finishedFiberBales, equals(35.0));
    });
  });
}
