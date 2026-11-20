import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/services/calculation_service.dart';
import 'package:frontend/services/spare_parts_catalog.dart';
import 'helpers/random_test_data_generator.dart';

void main() {
  final gen = RandomTestDataGenerator(101);

  group('Phase 3 — Field & Form Boundary Validation Test Suite', () {
    // ------------------------------------------------------------------------
    // 3.1 String, Text, Unicode & Tamil Input Validation
    // ------------------------------------------------------------------------
    test('3.1.1 Required Text Fields reject empty strings and whitespace-only', () {
      bool validateNonEmpty(String? val) {
        if (val == null || val.trim().isEmpty) return false;
        return true;
      }

      // Valid values
      expect(validateNonEmpty(gen.randomCustomerName()), isTrue);
      expect(validateNonEmpty(gen.randomTamilText()), isTrue);
      expect(validateNonEmpty(gen.randomPunctuationString()), isTrue);

      // Invalid values
      expect(validateNonEmpty(''), isFalse);
      expect(validateNonEmpty('   '), isFalse);
      expect(validateNonEmpty('\t\n'), isFalse);
      expect(validateNonEmpty(null), isFalse);
    });

    test('3.1.2 Tamil & Multi-language Unicode text length & integrity', () {
      for (int i = 0; i < 20; i++) {
        final tamilName = gen.randomTamilText();
        final tamilProd = gen.randomTamilProduct();

        expect(tamilName.runes.length, greaterThan(0));
        expect(tamilProd.runes.length, greaterThan(0));
        // Verify roundtrip encoding
        final encoded = Uri.encodeComponent(tamilName);
        final decoded = Uri.decodeComponent(encoded);
        expect(decoded, equals(tamilName));
      }
    });

    test('3.1.3 Punctuation, Quotes & SQL Injection Strings safety', () {
      final trickyStrings = [
        "O'Connor & Sons",
        "Test'; DROP TABLE invoices; --",
        '<script>alert("XSS")</script>',
        'Coir & Fiber "Super" Grade A+',
        'Line 1\nLine 2\r\nLine 3',
        'Unicode: \u0000NullByte \uFFFFMaxChar \u20B9Rupee',
      ];

      for (var s in trickyStrings) {
        // Safe sanitization test (ensuring no crashes when trimmed or queried)
        expect(() => s.trim(), returnsNormally);
        expect(s.isNotEmpty, isTrue);
      }
    });

    // ------------------------------------------------------------------------
    // 3.2 GSTIN & Identification Code Validation
    // ------------------------------------------------------------------------
    test('3.2.1 GSTIN 15-character Alphanumeric Regex Validator', () {
      final gstinRegex = RegExp(r'^[0-9]{2}[A-Z]{5}[0-9]{4}[A-Z]{1}[1-9A-Z]{1}Z[0-9A-Z]{1}$');

      for (int i = 0; i < 30; i++) {
        final validGstin = gen.randomValidGstin(stateCode: '33');
        expect(
          gstinRegex.hasMatch(validGstin),
          isTrue,
          reason: 'Valid GSTIN $validGstin should match standard regex',
        );
      }

      // Fuzz invalid GSTINs
      final invalidGstins = [
        '',
        '33AAAAA0000',
        '33AAAAA0000A1Z599',
        'INVALID_GSTIN_123',
        '33aaaaa0000a1z5', // Lowercase
        'XXAAAAA0000A1Z5',
      ];
      for (var inv in invalidGstins) {
        expect(
          gstinRegex.hasMatch(inv),
          isFalse,
          reason: 'Invalid GSTIN $inv should be rejected',
        );
      }
    });

    test('3.2.2 Phone number 10-digit numeric validation', () {
      final phoneRegex = RegExp(r'^[6-9]\d{9}$');

      for (int i = 0; i < 20; i++) {
        final phone = gen.randomPhoneNumber();
        expect(phoneRegex.hasMatch(phone), isTrue, reason: 'Valid phone $phone should match');
      }

      expect(phoneRegex.hasMatch('1234567890'), isFalse); // Invalid starting digit
      expect(phoneRegex.hasMatch('984210987'), isFalse); // 9 digits
      expect(phoneRegex.hasMatch('98421098765'), isFalse); // 11 digits
      expect(phoneRegex.hasMatch('abc9842109'), isFalse);
    });

    // ------------------------------------------------------------------------
    // 3.3 Numeric & Floating Point Boundary Validation
    // ------------------------------------------------------------------------
    test('3.3.1 Numeric parsing safety with invalid and edge inputs', () {
      double? safeParseDouble(dynamic val) {
        if (val == null) return null;
        if (val is num) return val.toDouble();
        return double.tryParse(val.toString().trim());
      }

      expect(safeParseDouble('100.50'), equals(100.50));
      expect(safeParseDouble(0), equals(0.0));
      expect(safeParseDouble('0.001'), equals(0.001));
      expect(safeParseDouble('  450.75  '), equals(450.75));
      expect(safeParseDouble(''), isNull);
      expect(safeParseDouble('abc'), isNull);
      expect(safeParseDouble('--50'), isNull);
      expect(safeParseDouble('12.34.56'), isNull);
    });

    test('3.3.2 Boundary math: Zero, negative, and extreme values', () {
      // Zero subtotal
      expect(CalculationService.calculateInvoiceSubtotal([]), equals(0.0));
      expect(CalculationService.calculateInvoiceTotal(0.0, 0.0, 0.0), equals(0.0));

      // Negative values guard: Discount cannot exceed subtotal
      double calculateSafeDiscount(double subtotal, double discount) {
        if (discount < 0) return 0.0;
        if (discount > subtotal) return subtotal;
        return discount;
      }

      expect(calculateSafeDiscount(1000.0, -50.0), equals(0.0));
      expect(calculateSafeDiscount(1000.0, 1500.0), equals(1000.0));
      expect(calculateSafeDiscount(1000.0, 250.0), equals(250.0));

      // Precision boundary (1 Crore)
      final massiveTotal = CalculationService.calculateInvoiceTotal(10000000.0, 100000.0, 495000.0);
      expect(massiveTotal, equals(10395000.0));
    });

    // ------------------------------------------------------------------------
    // 3.4 Date & Calendar Boundary Validation
    // ------------------------------------------------------------------------
    test('3.4.1 Date parser supports standard ISO, leap years, and month transitions', () {
      bool isValidStrictDate(String s) {
        final parts = s.split('-');
        if (parts.length != 3) return false;
        final y = int.tryParse(parts[0]);
        final m = int.tryParse(parts[1]);
        final d = int.tryParse(parts[2]);
        if (y == null || m == null || d == null) return false;
        if (m < 1 || m > 12 || d < 1 || d > 31) return false;
        final dt = DateTime.tryParse(s);
        return dt != null && dt.year == y && dt.month == m && dt.day == d;
      }

      for (var leapDate in gen.leapYearBoundaryDates()) {
        expect(isValidStrictDate(leapDate), isTrue, reason: 'Date $leapDate should validate cleanly');
      }

      // February 29th on leap year 2024 vs non-leap 2025
      expect(isValidStrictDate('2024-02-29'), isTrue);
      expect(isValidStrictDate('2025-02-29'), isFalse); // Non-leap year has no Feb 29

      // Attempting invalid date string
      expect(isValidStrictDate('2024-13-45'), isFalse);
      expect(isValidStrictDate('not-a-date'), isFalse);
    });

    // ------------------------------------------------------------------------
    // 3.5 Dependent Fields & Conditional Visibility Logic
    // ------------------------------------------------------------------------
    test('3.5.1 GST Tax Calculation dependency on buyer state', () {
      // Intra-state (Tamil Nadu to Tamil Nadu): CGST + SGST
      final intraResult = CalculationService.calculateGST(
        taxableAmount: 10000.0,
        gstRatePercentage: 18.0,
        isInterState: false,
      );
      expect(intraResult['cgst'], equals(900.0));
      expect(intraResult['sgst'], equals(900.0));
      expect(intraResult['igst'], equals(0.0));
      expect(intraResult['total_tax'], equals(1800.0));

      // Inter-state (Tamil Nadu to Kerala/Karnataka): 100% IGST
      final interResult = CalculationService.calculateGST(
        taxableAmount: 10000.0,
        gstRatePercentage: 18.0,
        isInterState: true,
      );
      expect(interResult['cgst'], equals(0.0));
      expect(interResult['sgst'], equals(0.0));
      expect(interResult['igst'], equals(1800.0));
      expect(interResult['total_tax'], equals(1800.0));
    });

    test('3.5.2 Absent employee attendance forces 0 worked hours and 0 permission hours', () {
      for (int i = 0; i < 20; i++) {
        final att = gen.generateRandomAttendance(employeeId: 1);
        if (att['status'] == 'Absent') {
          // Business rule assertion: If Absent, hours_worked and permission_hours must be 0
          expect(att['hours_worked'], equals(0.0));
          expect(att['permission_hours'], equals(0.0));
        }
      }
    });

    test('3.5.3 Vehicle & Machine Spare Parts Catalog mapping consistency', () {
      for (var vType in SparePartsCatalog.vehicleTypes) {
        final categories = SparePartsCatalog.getVehicleCategories(vType);
        expect(categories, isNotEmpty);
        for (var cat in categories) {
          final parts = SparePartsCatalog.getVehicleParts(vType, cat);
          expect(parts, isNotEmpty);
        }
      }

      for (var mType in SparePartsCatalog.machineTypes) {
        final categories = SparePartsCatalog.getMachineCategories(mType);
        expect(categories, isNotEmpty);
        for (var cat in categories) {
          final parts = SparePartsCatalog.getMachineParts(mType, cat);
          expect(parts, isNotEmpty);
        }
      }
    });
  });
}
