import 'dart:math';

/// SSMS Account Manager - Reusable Random Test Data Generator
/// Supports configurable deterministic random seeds for reproducible QA testing.
class RandomTestDataGenerator {
  final Random random;
  final int seed;

  RandomTestDataGenerator([int? seed])
      : seed = seed ?? 42,
        random = Random(seed ?? 42);

  // --------------------------------------------------------------------------
  // 1. TEXT GENERATORS (Normal, Unicode, Tamil, Edge cases, Boundaries)
  // --------------------------------------------------------------------------

  static const List<String> tamilCustomerNames = [
    'ஸ்ரீ குமரன் காயர் இண்டஸ்ட்ரீஸ்',
    'பொள்ளாச்சி கொக்கோ நட்ஸ் டிரேடர்ஸ்',
    'வெங்கடேஸ்வரா ஃபைபர் மில்',
    'முருகன் எண்டர்பிரைசஸ்',
    'சரவணா காயர் பிராடக்ட்ஸ்',
    'கார்த்திக் அக்ரோ எக்ஸ்போர்ட்ஸ்',
  ];

  static const List<String> tamilProducts = [
    'தேங்காய் மட்டை (Husk)',
    'பழுப்பு நார் (Brown Fiber)',
    'வெள்ளை நார் (White Fiber)',
    'காயர் பித் பிளாக் (Coir Pith Block 5kg)',
    'கயிறு (Coir Yarn / Rope)',
    'ஜியோ டெக்ஸ்டைல் மேட் (Geotextile Mat)',
  ];

  static const List<String> englishCustomerNames = [
    'Global Agri Imports Pvt Ltd',
    'Apex Coir Fiber Corp',
    'Southern Eco Substrates LLC',
    'Kongu Valley Fiber Traders',
    'Coimbatore Green Fibers Ltd',
    "O'Connor & Sons Exporters",
  ];

  static const List<String> englishVendors = [
    'Annamalai Coconut Grove Farms',
    'Pollachi Farmers Co-operative',
    'Udumalpet Raw Husk Suppliers',
    'Aliyar Agro Raw Materials',
    'Meenakshi Husk Depot',
  ];

  static const List<String> employeeNames = [
    'P. Murugan',
    'R. Selvam',
    'K. Palanisamy',
    'S. Thangavel',
    'M. Kalimuthu',
    'V. Saravanan',
    'M. Lakshmi',
    'S. Chitra',
  ];

  static const List<String> designations = [
    'Machine Operator',
    'Driver',
    'Supervisor',
    'Accountant',
    'General Labour',
    'Defibering Specialist',
  ];

  static const List<String> paymentAccounts = [
    'Petty Cash',
    'SBI Current A/c - 38291',
    'HDFC Factory A/c - 49102',
    'Indian Overseas Bank - 1102',
    'Cash Counter',
  ];

  static const List<String> vehicleTypes = [
    'Lorry',
    'Tractor',
    'Car',
    'Auto',
    'Two-Wheeler',
  ];

  static const List<String> machineTypes = [
    'Defibering Machine',
    'Decorticator',
    'Baling Press Machine',
    'Screener Machine',
    'Conveyor System',
    'Willowing Machine',
  ];

  /// Random normal company/customer name
  String randomCustomerName() {
    return englishCustomerNames[random.nextInt(englishCustomerNames.length)];
  }

  /// Random Tamil text string for Unicode and multi-language support
  String randomTamilText() {
    return tamilCustomerNames[random.nextInt(tamilCustomerNames.length)];
  }

  /// Random Tamil product name
  String randomTamilProduct() {
    return tamilProducts[random.nextInt(tamilProducts.length)];
  }

  /// Random string with apostrophes, special characters, and SQL-like punctuation
  String randomPunctuationString() {
    const specials = [
      "O'Reilly & Associates",
      'Coir-Tech (P) Ltd. / #12 & #14',
      'Tamil & English: தேங்காய் "Super" Grade A+',
      'Mill #101 <Branch> [Fast-Track] {VIP}',
      'Test "Quoted" & \'Apostrophe\' & %20 Symbols',
    ];
    return specials[random.nextInt(specials.length)];
  }

  /// Random extreme length string (max length boundary)
  String randomLongString(int length) {
    const chars = 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 ';
    return List.generate(length, (_) => chars[random.nextInt(chars.length)]).join();
  }

  /// Whitespace, empty, and invalid strings
  String randomInvalidOrEmptyString() {
    const invalids = ['', '   ', '\t', '\n', '   \n  '];
    return invalids[random.nextInt(invalids.length)];
  }

  /// Random valid Indian GSTIN (e.g. 33AAAAA0000A1Z5)
  String randomValidGstin({String stateCode = '33'}) {
    const panChars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ';
    final pan = List.generate(5, (_) => panChars[random.nextInt(panChars.length)]).join() +
        List.generate(4, (_) => random.nextInt(10).toString()).join() +
        panChars[random.nextInt(panChars.length)];
    return '$stateCode$pan${1 + random.nextInt(9)}Z${panChars[random.nextInt(panChars.length)]}';
  }

  /// Random invalid GSTIN for validation checks
  String randomInvalidGstin() {
    const invalidList = [
      '123',
      'INVALID_GSTIN_123',
      '33AAAAA0000A1', // too short
      '33AAAAA0000A1Z5999', // too long
      'XXAAAAA0000A1Z5', // invalid state code
    ];
    return invalidList[random.nextInt(invalidList.length)];
  }

  /// Random valid 10-digit Indian phone number
  String randomPhoneNumber() {
    final prefix = ['944', '984', '978', '890', '737', '994'][random.nextInt(6)];
    final suffix = List.generate(7, (_) => random.nextInt(10).toString()).join();
    return '$prefix$suffix';
  }

  /// Random Tamil Nadu Vehicle Registration Number
  String randomVehicleNumber() {
    final districts = ['38', '39', '40', '41', '42', '43', '37'];
    final district = districts[random.nextInt(districts.length)];
    const seriesChars = 'ABCDEFGHJKLMNPQRSTUVWXYZ';
    final s1 = seriesChars[random.nextInt(seriesChars.length)];
    final s2 = seriesChars[random.nextInt(seriesChars.length)];
    final number = 1000 + random.nextInt(9000);
    return 'TN $district $s1$s2 $number';
  }

  // --------------------------------------------------------------------------
  // 2. NUMERICAL & MONEY GENERATORS
  // --------------------------------------------------------------------------

  /// Random quantity with realistic decimals (e.g. 15.350 Tons)
  double randomQuantity({double min = 0.5, double max = 50.0}) {
    final val = min + (random.nextDouble() * (max - min));
    return double.parse(val.toStringAsFixed(3));
  }

  /// Random unit rate in INR
  double randomRate({double min = 50.0, double max = 5000.0}) {
    final val = min + (random.nextDouble() * (max - min));
    return double.parse(val.toStringAsFixed(2));
  }

  /// Random discount amount constrained by subtotal
  double randomDiscount({required double subtotal}) {
    if (subtotal <= 0) return 0.0;
    // 0% to 10% discount
    final pct = random.nextDouble() * 0.10;
    return double.parse((subtotal * pct).toStringAsFixed(2));
  }

  /// Random GST Rate % (Standard Indian GST brackets: 0%, 5%, 12%, 18%, 28%)
  double randomGstRate() {
    const rates = [0.0, 5.0, 12.0, 18.0, 28.0];
    return rates[random.nextInt(rates.length)];
  }

  /// Random boundary values (zero, small fraction, massive number, negative)
  double randomBoundaryValue() {
    const boundaries = [
      0.0,
      0.001,
      0.01,
      1.0,
      99999.99,
      1000000.0, // 10 Lakhs
      10000000.0, // 1 Crore
      -100.0, // Negative for validation check
    ];
    return boundaries[random.nextInt(boundaries.length)];
  }

  // --------------------------------------------------------------------------
  // 3. DATE GENERATORS
  // --------------------------------------------------------------------------

  /// Random date between startYear and endYear
  DateTime randomDate({int startYear = 2024, int endYear = 2026}) {
    final year = startYear + random.nextInt(endYear - startYear + 1);
    final month = 1 + random.nextInt(12);
    final maxDay = (month == 2)
        ? (year % 4 == 0 ? 29 : 28)
        : (month == 4 || month == 6 || month == 9 || month == 11 ? 30 : 31);
    final day = 1 + random.nextInt(maxDay);
    return DateTime(year, month, day);
  }

  /// Random date formatted as YYYY-MM-DD
  String randomDateString({int startYear = 2024, int endYear = 2026}) {
    final d = randomDate(startYear: startYear, endYear: endYear);
    return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  }

  /// Leap year boundary test dates
  List<String> leapYearBoundaryDates() {
    return [
      '2024-02-28',
      '2024-02-29', // Leap day
      '2024-03-01',
      '2025-02-28', // Non-leap year end of Feb
      '2026-12-31', // Year end boundary
      '2027-01-01', // New year boundary
    ];
  }

  // --------------------------------------------------------------------------
  // 4. COMPLEX DATA STRUCTS GENERATORS
  // --------------------------------------------------------------------------

  /// Generates a randomized complete Sales Invoice structure
  Map<String, dynamic> generateRandomSalesInvoice({
    int id = 1,
    String? clientName,
    bool isInterState = false,
    bool useTamilProducts = false,
  }) {
    final customer = clientName ?? randomCustomerName();
    final date = randomDateString();
    final itemCount = 1 + random.nextInt(4);

    final List<Map<String, dynamic>> items = [];
    double subtotal = 0.0;

    const englishProducts = [
      'Coir Fibre Bales (125 kg)',
      'Brown Fiber 35kg',
      'Curled Coir Rope',
      'Coir Pith Block 5kg',
      'Geotextile Matting 400 GSM',
    ];

    for (int i = 0; i < itemCount; i++) {
      final qty = randomQuantity(min: 1.0, max: 20.0);
      final rate = randomRate(min: 100.0, max: 2500.0);
      final itemTotal = double.parse((qty * rate).toStringAsFixed(2));
      subtotal += itemTotal;

      final prodName = useTamilProducts
          ? randomTamilProduct()
          : englishProducts[random.nextInt(englishProducts.length)];

      items.add({
        'product_id': i + 1,
        'product': {'name': prodName, 'hsn': '5305'},
        'quantity': qty,
        'unit_type': ['Bales', 'Tons', 'Bundles', 'Kg'][random.nextInt(4)],
        'price_per_unit': rate,
        'amount': itemTotal,
      });
    }

    final discount = randomDiscount(subtotal: subtotal);
    final gstRate = randomGstRate();
    final taxable = subtotal - discount;
    final taxAmount = double.parse((taxable * (gstRate / 100)).toStringAsFixed(2));
    final grandTotal = double.parse((taxable + taxAmount).toStringAsFixed(2));

    // Random payment status: Paid, Partial, Unpaid
    final statusType = random.nextInt(3);
    double paidAmount = 0.0;
    String status = 'Unpaid';
    if (statusType == 1) {
      status = 'Partial';
      paidAmount = double.parse((grandTotal * (0.3 + random.nextDouble() * 0.5)).toStringAsFixed(2));
    } else if (statusType == 2) {
      status = 'Paid';
      paidAmount = grandTotal;
    }

    return {
      'id': id,
      'invoice_no': 'INV-${randomDate().year % 100}${random.nextInt(9000) + 1000}',
      'date': date,
      'client_id': id,
      'client_name': customer,
      'items': items,
      'subtotal': subtotal,
      'discount': discount,
      'gst_rate': gstRate,
      'tax_amount': taxAmount,
      'total_amount': grandTotal,
      'paid_amount': paidAmount,
      'balance_amount': double.parse((grandTotal - paidAmount).toStringAsFixed(2)),
      'payment_status': status,
      'payment_account': paymentAccounts[random.nextInt(paymentAccounts.length)],
      'is_inter_state': isInterState,
      'additional_notes': 'Random test invoice generated with seed $seed',
    };
  }

  /// Generates a randomized complete Raw Material Purchase structure
  Map<String, dynamic> generateRandomPurchase({int id = 1}) {
    final qty = randomQuantity(min: 5.0, max: 50.0);
    final rate = randomRate(min: 20.0, max: 250.0);
    final total = double.parse((qty * rate).toStringAsFixed(2));
    final discount = randomDiscount(subtotal: total);
    final finalCost = total - discount;

    final isPaid = random.nextBool();
    final paidAmount = isPaid ? finalCost : (random.nextBool() ? finalCost * 0.5 : 0.0);
    final status = paidAmount >= finalCost
        ? 'Paid'
        : (paidAmount > 0 ? 'Partial' : 'Unpaid');

    return {
      'id': id,
      'vendor_id': 1 + random.nextInt(5),
      'vendor_name': englishVendors[random.nextInt(englishVendors.length)],
      'product_name': randomTamilProduct(),
      'quantity_primary': qty,
      'unit_type': ['Loads', 'Numbers', 'Tons'][random.nextInt(3)],
      'price_per_unit': rate,
      'cost': finalCost,
      'discount': discount,
      'paid_amount': paidAmount,
      'payment_status': status,
      'payment_account': paymentAccounts[random.nextInt(paymentAccounts.length)],
      'date': randomDateString(),
    };
  }

  /// Generates a randomized Attendance record
  Map<String, dynamic> generateRandomAttendance({required int employeeId, String? date}) {
    final statusRoll = random.nextInt(10);
    String status = 'Present';
    double hoursWorked = 8.0;
    double permHours = 0.0;
    String? permReason;

    if (statusRoll < 2) {
      status = 'Absent';
      hoursWorked = 0.0;
      permHours = 0.0;
    } else if (statusRoll == 2) {
      status = 'Half Day';
      hoursWorked = 4.0;
    } else if (statusRoll == 3) {
      // Present with permission
      status = 'Present';
      hoursWorked = 6.5;
      permHours = 1.5;
      permReason = 'Medical checkup';
    }

    return {
      'employee_id': employeeId,
      'date': date ?? randomDateString(),
      'status': status,
      'hours_worked': hoursWorked,
      'permission_hours': permHours,
      'permission_reason': permReason,
    };
  }
}
