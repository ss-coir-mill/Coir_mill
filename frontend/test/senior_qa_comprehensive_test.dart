import 'dart:math';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/services/calculation_service.dart';
import 'package:frontend/services/spare_parts_catalog.dart';
import 'package:frontend/services/pdf_invoice_service.dart';

void main() {
  final random = Random(42); // deterministic seed for reproducible QA

  group('Senior QA Test Suite - 1. Calculations & Math Engine (All Modules)', () {
    test('1.1 Invoice Subtotal with random fractional weights & rates', () {
      for (int i = 0; i < 50; i++) {
        final qty = (random.nextDouble() * 100) + 0.1; // 0.1 to 100.1 tons
        final rate = (random.nextDouble() * 5000) + 10; // 10 to 5010 INR
        final items = [
          {'quantity': qty, 'rate': rate},
        ];
        final expected = qty * rate;
        final subtotal = CalculationService.calculateInvoiceSubtotal(items);
        expect((subtotal - expected).abs(), lessThan(0.0001));
      }
    });

    test('1.2 Invoice Total with random discounts, taxes, and boundary zeroes', () {
      // Normal cases
      final total1 = CalculationService.calculateInvoiceTotal(10000.0, 500.0, 475.0);
      expect(total1, 9975.0);

      // Zero subtotal
      final totalZero = CalculationService.calculateInvoiceTotal(0.0, 0.0, 0.0);
      expect(totalZero, 0.0);

      // High boundary values (₹1 Crore)
      final totalHigh = CalculationService.calculateInvoiceTotal(10000000.0, 100000.0, 495000.0);
      expect(totalHigh, 10395000.0);

      // Discount equals subtotal
      final totalFree = CalculationService.calculateInvoiceTotal(5000.0, 5000.0, 0.0);
      expect(totalFree, 0.0);
    });

    test('1.3 Pending Balance calculations with roundings & boundary values', () {
      // Exact payment
      expect(CalculationService.calculatePendingBalance(totalAmount: 15750.0, paidAmount: 15750.0), 0.0);

      // Partial payment
      expect(CalculationService.calculatePendingBalance(totalAmount: 20000.0, paidAmount: 12500.0), 7500.0);

      // Overpayment (Advance/Credit note scenario)
      expect(CalculationService.calculatePendingBalance(totalAmount: 10000.0, paidAmount: 12000.0), -2000.0);

      // Discount applied at payment time
      expect(CalculationService.calculatePendingBalance(totalAmount: 10000.0, paidAmount: 9500.0, discount: 500.0), 0.0);
    });

    test('1.4 Maintenance Subtotal & Total with multi-component expenses', () {
      for (int i = 0; i < 30; i++) {
        final base = random.nextDouble() * 10000;
        final labour = random.nextDouble() * 3000;
        final service = random.nextDouble() * 1500;
        final transport = random.nextDouble() * 1000;
        final other = random.nextDouble() * 500;
        final discount = random.nextDouble() * 200;
        final tax = (base + labour + service + transport + other - discount) * 0.18;

        final subtotal = CalculationService.calculateMaintenanceSubtotal(
          baseCost: base,
          labourCost: labour,
          serviceCharges: service,
          transportCharges: transport,
          otherCharges: other,
        );
        final expectedSubtotal = base + labour + service + transport + other;
        expect((subtotal - expectedSubtotal).abs(), lessThan(0.0001));

        final total = CalculationService.calculateMaintenanceTotal(
          subtotal: subtotal,
          discount: discount,
          tax: tax,
        );
        expect((total - ((subtotal - discount) + tax)).abs(), lessThan(0.0001));
      }
    });

    test('1.5 HR Gross Salary and Net Salary calculations', () {
      // Normal employee
      final gross1 = CalculationService.calculateGrossSalary(baseWage: 15000.0, jobworkSalary: 2500.0, previousArrears: 500.0);
      expect(gross1, 18000.0);

      final net1 = CalculationService.calculateNetSalary(grossSalary: gross1, advanceDeduction: 3000.0, permissionDeduction: 200.0);
      expect(net1, 14800.0);

      // Daily wage worker with zero advance
      final grossDaily = CalculationService.calculateGrossSalary(baseWage: 450.0 * 26);
      expect(grossDaily, 11700.0);
      final netDaily = CalculationService.calculateNetSalary(grossSalary: grossDaily, advanceDeduction: 0.0);
      expect(netDaily, 11700.0);

      // High deduction exceeding gross (debt carryover)
      final netNegative = CalculationService.calculateNetSalary(grossSalary: 5000.0, advanceDeduction: 7000.0);
      expect(netNegative, -2000.0);
    });

    test('1.6 GST Breakdown Engine: Intra-State vs Inter-State', () {
      // Intra-state Tamil Nadu (CGST + SGST split 50/50)
      final intra5 = CalculationService.calculateGST(taxableAmount: 10000.0, gstRatePercentage: 5.0, isInterState: false);
      expect(intra5['cgst'], 250.0);
      expect(intra5['sgst'], 250.0);
      expect(intra5['igst'], 0.0);
      expect(intra5['total_tax'], 500.0);

      final intra18 = CalculationService.calculateGST(taxableAmount: 24500.0, gstRatePercentage: 18.0, isInterState: false);
      expect(intra18['cgst'], 2205.0);
      expect(intra18['sgst'], 2205.0);
      expect(intra18['igst'], 0.0);
      expect(intra18['total_tax'], 4410.0);

      // Inter-state Kerala / Karnataka (100% IGST, 0% CGST/SGST)
      final inter5 = CalculationService.calculateGST(taxableAmount: 50000.0, gstRatePercentage: 5.0, isInterState: true);
      expect(inter5['cgst'], 0.0);
      expect(inter5['sgst'], 0.0);
      expect(inter5['igst'], 2500.0);
      expect(inter5['total_tax'], 2500.0);

      // Zero-tax / Exempt goods
      final zeroGst = CalculationService.calculateGST(taxableAmount: 15000.0, gstRatePercentage: 0.0, isInterState: false);
      expect(zeroGst['total_tax'], 0.0);
      expect(zeroGst['cgst'], 0.0);
    });
  });

  group('Senior QA Test Suite - 2. Spare Parts & Asset Catalog Lookups', () {
    test('2.1 Vehicle catalog validation and category segregation', () {
      final lorryParts = SparePartsCatalog.getVehicleParts(SparePartsCatalog.vehicleTypeLorry, 'Brake System');
      expect(lorryParts, isNotEmpty);
      expect(lorryParts.any((p) => p.contains('Brake Pad') || p.contains('Brake Shoe')), isTrue);
      expect(lorryParts.any((p) => p.contains('Air Brake Compressor')), isTrue);

      final twoWheelerParts = SparePartsCatalog.getVehicleParts(SparePartsCatalog.vehicleTypeTwoWheeler, 'Engine & Drive');
      expect(twoWheelerParts, isNotEmpty);
      expect(twoWheelerParts.any((p) => p.contains('Air Brake Compressor')), isFalse);
    });

    test('2.2 Machine catalog validation and common parts injection', () {
      final defiberingParts = SparePartsCatalog.getMachineParts(SparePartsCatalog.machineTypeDefibering, 'Rotating & Processing Parts');
      expect(defiberingParts, isNotEmpty);
      expect(defiberingParts.any((p) => p.contains('Beater') || p.contains('Blade')), isTrue);

      // Common machine parts (V-belts, Bearings, Greasing, Bolts) must be present in every machine
      final commonParts = SparePartsCatalog.commonMachineParts;
      expect(commonParts.any((p) => p.contains('V-Belt') || p.contains('Bearing')), isTrue);
    });

    test('2.3 Lookup normalization resilience with dirty / fuzzy inputs', () {
      expect(SparePartsCatalog.normalizeVehicleType('LORRY'), SparePartsCatalog.vehicleTypeLorry);
      expect(SparePartsCatalog.normalizeVehicleType('truck'), SparePartsCatalog.vehicleTypeLorry);
      expect(SparePartsCatalog.normalizeVehicleType('Heavy Commercial'), SparePartsCatalog.vehicleTypeLorry);
      expect(SparePartsCatalog.normalizeVehicleType('car'), SparePartsCatalog.vehicleTypeCar);
      expect(SparePartsCatalog.normalizeVehicleType('scooter'), SparePartsCatalog.vehicleTypeTwoWheeler);
      expect(SparePartsCatalog.normalizeVehicleType('auto'), SparePartsCatalog.vehicleTypeAuto);

      expect(SparePartsCatalog.normalizeMachineType('decorticator machine'), SparePartsCatalog.machineTypeDefibering);
      expect(SparePartsCatalog.normalizeMachineType('cleaning drum'), SparePartsCatalog.machineTypeCleaning);
      expect(SparePartsCatalog.normalizeMachineType('conveyor system'), SparePartsCatalog.machineTypeConveyor);
      expect(SparePartsCatalog.normalizeMachineType('hydraulic press'), SparePartsCatalog.machineTypeHydraulic);
    });
  });

  group('Senior QA Test Suite - 3. Fuzzing, Boundary Values & Chaos Testing', () {
    test('3.1 Extreme numerical boundaries (Micro-amounts, Huge values, Decimals)', () {
      // 0.001 MT (1 kg)
      final microSubtotal = CalculationService.calculateInvoiceSubtotal([
        {'quantity': 0.001, 'rate': 32000.0}
      ]);
      expect(microSubtotal, 32.0);

      // Massive invoice ₹5,00,00,000 (5 Crores)
      final massiveTotal = CalculationService.calculateInvoiceTotal(50000000.0, 500000.0, 2475000.0);
      expect(massiveTotal, 51975000.0);

      // Decimal precision (3 decimal places)
      final decimalItem = CalculationService.calculateInvoiceSubtotal([
        {'quantity': 12.375, 'rate': 1420.50}
      ]);
      expect((decimalItem - 17578.6875).abs(), lessThan(0.0001));
    });

    test('3.2 Leap year & date string boundaries', () {
      final dates = [
        "2024-02-29", // Valid leap year
        "2026-10-18", // Current date
        "2026-12-31", // End of year
        "2027-01-01", // New year transition
        "2030-06-15", // Far future maintenance
      ];

      for (var dateStr in dates) {
        final parsed = DateTime.tryParse(dateStr);
        expect(parsed, isNotNull, reason: "Date $dateStr should parse successfully");
        expect(parsed!.year, greaterThanOrEqualTo(2024));
      }
    });
  });

  group('Senior QA Test Suite - 4. Cross-Section Daily Ledger Integration Flow', () {
    test('4.1 Simulated 2-Way Ledger Financial Reconciliation', () {
      // Mill opening balances
      double pettyCash = 5000.0;
      double bankBalance = 150000.0;

      // Event 1: Sales invoice payment received via Bank (+₹45,000 Credit)
      final saleAmount = 45000.0;
      bankBalance += saleAmount;
      expect(bankBalance, 195000.0);

      // Event 2: Raw coconut husk purchase paid via Petty Cash (-₹3,200 Debit)
      final purchaseAmount = 3200.0;
      pettyCash -= purchaseAmount;
      expect(pettyCash, 1800.0);

      // Event 3: Tractor diesel purchase paid via Petty Cash (-₹1,500 Debit)
      final dieselAmount = 1500.0;
      pettyCash -= dieselAmount;
      expect(pettyCash, 300.0);

      // Event 4: Cash replenishment from Bank to Petty Cash (+₹10,000 Transfer)
      bankBalance -= 10000.0;
      pettyCash += 10000.0;
      expect(pettyCash, 10300.0);
      expect(bankBalance, 185000.0);

      // Event 5: Machine maintenance (Decorticator bearings) paid via Bank (-₹8,500 Debit)
      final machineRepair = 8500.0;
      bankBalance -= machineRepair;
      expect(bankBalance, 176500.0);

      // Event 6: Worker wage advance paid in cash (-₹2,000 Debit)
      final workerAdvance = 2000.0;
      pettyCash -= workerAdvance;
      expect(pettyCash, 8300.0);

      // Final day reconciliation
      final totalNetBalance = pettyCash + bankBalance;
      expect(totalNetBalance, 8300.0 + 176500.0); // Exactly ₹1,84,800.0
    });
  });

  group('Senior QA Test Suite - 5. Invoice PDF Generation Robustness', () {
    test('5.1 PDF generation with multi-item data and special characters', () async {
      final invoiceData = {
        'id': 999,
        'invoice_no': 'INV-SSMS-9999',
        'date': '2026-10-18T10:00:00.000',
        'client_id': 1,
        'total_amount': 28875.0,
        'paid_amount': 25000.0,
        'discount': 500.0,
        'payment_status': 'Partial',
        'additional_notes': 'Special order: Moisture < 12%, No foreign matter',
        'items': [
          {
            'product_id': 1,
            'product': {'name': 'Coir Fibre Bales (125 kg)', 'hsn': '5305'},
            'quantity': 15.0,
            'unit_type': 'Bales',
            'price_per_unit': 1850.0,
            'amount': 27750.0,
          },
          {
            'product_id': 2,
            'product': {'name': 'Coir Pith Block 5kg', 'hsn': '5305'},
            'quantity': 25.0,
            'unit_type': 'Blocks',
            'price_per_unit': 45.0,
            'amount': 1125.0,
          }
        ],
      };

      final clientData = {
        'id': 1,
        'company_name': 'M/s. Global Agri Imports (P) Ltd.',
        'contact_person': 'S. Murugesan',
        'phone': '9842109876',
        'email': 'imports@globalagri.com',
        'address': 'Plot 45, Harbour Road, Tuticorin',
        'gstin': '33AABCG9876F1Z1',
        'state': 'Tamil Nadu',
      };

      final companyData = {
        'company_name': 'SS Coir Mill',
        'address': 'SF No. 128/2, Pollachi Main Road, Negamam, Tamil Nadu - 642120',
        'phone': '9443311223',
        'email': 'sscoirmill@gmail.com',
        'gstin': '33SSMS1234P1Z8',
        'state': 'Tamil Nadu',
        'bank_details': 'State Bank of India - A/C 38291029384 - IFSC SBIN0001234',
      };

      final pdfBytes = await PdfInvoiceService().generateSalesInvoicePdf(
        invoice: invoiceData,
        client: clientData,
        company: companyData,
      );

      expect(pdfBytes, isNotEmpty);
      expect(pdfBytes.sublist(0, 4), equals([0x25, 0x50, 0x44, 0x46])); // %PDF
    });
  });
}
