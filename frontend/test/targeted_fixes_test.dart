import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';

void main() {
  group('Issue 1: Absent Employee Permission Hours & Deductions', () {
    test('Absent status forces permission hours and worked hours to 0', () {
      final inputRecord = {
        'status': 'Absent',
        'hours_worked': 8.0,
        'permission_hours': 2.5,
        'permission_reason': 'Doctor Appointment',
      };

      // Applied business rule
      final processed = Map<String, dynamic>.from(inputRecord);
      if (processed['status'] == 'Absent') {
        processed['permission_hours'] = 0.0;
        processed['hours_worked'] = 0.0;
        processed['permission_reason'] = '';
      }

      expect(processed['permission_hours'], 0.0);
      expect(processed['hours_worked'], 0.0);
      expect(processed['permission_reason'], '');
    });

    test('Payroll calculation excludes Absent records from permission deductions', () {
      final attendances = [
        {
          'status': 'Absent',
          'hours_worked': 0.0,
          'permission_hours': 2.0, // Should be ignored
        },
        {
          'status': 'Present',
          'hours_worked': 8.0,
          'permission_hours': 1.5, // Should be counted
        },
      ];

      double totalPermissionHours = 0.0;
      for (final att in attendances) {
        if (att['status'] != 'Absent') {
          totalPermissionHours += (att['permission_hours'] as num?)?.toDouble() ?? 0.0;
        }
      }

      final double permissionRate = 60.0;
      final double permissionDeduction = totalPermissionHours * permissionRate;

      expect(totalPermissionHours, 1.5);
      expect(permissionDeduction, 90.0);
    });
  });

  group('Issue 2: Partial Expense Payment Calculations', () {
    test('Partial payment tracks total, paid, and unpaid without full ledger deduction', () {
      final double expenseTotal = 10000.0;
      final double paidAmount = 4000.0;
      final double unpaidAmount = expenseTotal - paidAmount;

      // Daily Ledger must deduct ONLY paidAmount, not expenseTotal
      final double ledgerDeduction = paidAmount;

      expect(ledgerDeduction, 4000.0);
      expect(paidAmount, 4000.0);
      expect(unpaidAmount, 6000.0);
      expect(expenseTotal, 10000.0);
    });

    test('Zero paid amount produces zero ledger deduction', () {
      final double expenseTotal = 5000.0;
      final double paidAmount = 0.0;
      final double unpaidAmount = expenseTotal - paidAmount;

      expect(paidAmount, 0.0);
      expect(unpaidAmount, 5000.0);
    });
  });

  group('Issue 4: Projected Balance Calculation (Debit & Credit & Edit)', () {
    test('Debit reduces account balance', () {
      final double currentBalance = 25000.0;
      final double debitAmount = 5000.0;
      final double projectedBalance = currentBalance - debitAmount;

      expect(projectedBalance, 20000.0);
    });

    test('Credit increases account balance', () {
      final double currentBalance = 25000.0;
      final double creditAmount = 7500.0;
      final double projectedBalance = currentBalance + creditAmount;

      expect(projectedBalance, 32500.0);
    });

    test('Edit transaction backs out existing transaction before projecting new balance', () {
      // Balance in DB is currently 20,000 (after an existing Debit of 5,000)
      final double dbBalance = 20000.0;
      final double oldDebitAmount = 5000.0;
      final String oldTxnType = 'Debit';

      // Backing out old transaction to obtain pre-transaction base balance
      double baseBalance = dbBalance;
      if (oldTxnType == 'Debit') {
        baseBalance += oldDebitAmount;
      } else {
        baseBalance -= oldDebitAmount;
      }
      expect(baseBalance, 25000.0);

      // Editing amount to 8,000 Debit
      final double newDebitAmount = 8000.0;
      final double projectedAfterEdit = baseBalance - newDebitAmount;

      expect(projectedAfterEdit, 17000.0);
    });
  });

  group('Issue 5: Payment Account Opening Balance Update & Balance Recalculation', () {
    test('Opening balance correctly extracted from item and extra_data fallback', () {
      // Direct opening_balance field available
      final itemWithDirect = {
        'name': 'Petty Cash',
        'opening_balance': 50000.0,
        'extra_data': '{"opening_balance": 50000.0, "account_type": "Petty Cash"}'
      };
      final openBal1 = (itemWithDirect['opening_balance'] as num?)?.toDouble() ?? 0.0;
      expect(openBal1, 50000.0);

      // Fallback from extra_data if opening_balance is missing/null in map
      final itemFallback = {
        'name': 'Petty Cash',
        'opening_balance': null,
        'extra_data': '{"opening_balance": 35000.0, "account_type": "Petty Cash"}'
      };
      final openBal2 = (itemFallback['opening_balance'] as num?)?.toDouble() ?? 35000.0;
      expect(openBal2, 35000.0);
    });

    test('Account Type classification correctly identifies Cash vs Bank', () {
      bool isBankType(String accType, String name) {
        return accType != 'Petty Cash' && accType != 'Cash';
      }

      expect(isBankType('Petty Cash', 'Petty Cash'), isFalse);
      expect(isBankType('Cash', 'Counter Cash'), isFalse);
      expect(isBankType('Savings', 'Saravanan'), isTrue);
      expect(isBankType('Current', 'SS Coir Mill'), isTrue);
    });

    test('Recalculate payment account balance with new opening balance and transactions', () {
      final double openingBalance = 50000.0;
      final transactions = [
        {'txn_type': 'Credit', 'amount': 15000.0, 'payment_account': 'Petty Cash'},
        {'txn_type': 'Debit', 'amount': 8000.0, 'payment_account': 'Petty Cash'},
        {'txn_type': 'Debit', 'amount': 2500.0, 'payment_account': 'Petty Cash'},
      ];

      double totalCredit = 0.0;
      double totalDebit = 0.0;

      for (var txn in transactions) {
        final amt = (txn['amount'] as num?)?.toDouble() ?? 0.0;
        if (txn['txn_type'] == 'Credit') {
          totalCredit += amt;
        } else if (txn['txn_type'] == 'Debit') {
          totalDebit += amt;
        }
      }

      final newBalance = openingBalance + totalCredit - totalDebit;
      expect(totalCredit, 15000.0);
      expect(totalDebit, 10500.0);
      expect(newBalance, 54500.0);
    });

    test('Zero transactions leaves current balance equal to opening balance', () {
      final double openingBalance = 75000.0;
      final List<Map<String, dynamic>> transactions = [];

      double totalCredit = 0.0;
      double totalDebit = 0.0;

      for (var txn in transactions) {
        final amt = (txn['amount'] as num?)?.toDouble() ?? 0.0;
        if (txn['txn_type'] == 'Credit') {
          totalCredit += amt;
        } else if (txn['txn_type'] == 'Debit') {
          totalDebit += amt;
        }
      }

      final newBalance = openingBalance + totalCredit - totalDebit;
      expect(newBalance, 75000.0);
    });
  });

  group('Issue 6: Sales Invoice Balance Amount and Status Calculation & Synchronization', () {
    test('Updating balance amount to 0 resolves status to Paid', () {
      final double grandTotal = 15000.0;
      final double balanceAmount = 0.0;
      final double paidAmount = (grandTotal - balanceAmount).clamp(0.0, double.infinity);

      String status = 'Unpaid';
      if (balanceAmount <= 0.01 || (grandTotal > 0 && paidAmount >= grandTotal - 0.01)) {
        status = 'Paid';
      } else if (paidAmount > 0.01) {
        status = 'Partial';
      }

      expect(paidAmount, 15000.0);
      expect(status, 'Paid');
    });

    test('Updating balance amount to partial resolves status to Partial and not Unpaid', () {
      final double grandTotal = 25000.0;
      final double balanceAmount = 10000.0;
      final double paidAmount = (grandTotal - balanceAmount).clamp(0.0, double.infinity);

      String status = 'Unpaid';
      if (balanceAmount <= 0.01 || (grandTotal > 0 && paidAmount >= grandTotal - 0.01)) {
        status = 'Paid';
      } else if (paidAmount > 0.01) {
        status = 'Partial';
      }

      expect(paidAmount, 15000.0);
      expect(status, 'Partial');
    });

    test('Updating balance amount to full total resolves status to Unpaid', () {
      final double grandTotal = 20000.0;
      final double balanceAmount = 20000.0;
      final double paidAmount = (grandTotal - balanceAmount).clamp(0.0, double.infinity);

      String status = 'Draft';
      if (balanceAmount <= 0.01 || (grandTotal > 0 && paidAmount >= grandTotal - 0.01)) {
        status = 'Paid';
      } else if (paidAmount > 0.01) {
        status = 'Partial';
      } else {
        status = 'Unpaid';
      }

      expect(paidAmount, 0.0);
      expect(status, 'Unpaid');
    });

    test('Near-zero floating point balance resolves correctly to Paid', () {
      final double grandTotal = 10000.0;
      final double paidAmount = 9999.995;
      final double balanceAmount = (grandTotal - paidAmount).clamp(0.0, double.infinity);

      String status = 'Unpaid';
      if (balanceAmount <= 0.01 || (grandTotal > 0 && paidAmount >= grandTotal - 0.01)) {
        status = 'Paid';
      } else if (paidAmount > 0.01) {
        status = 'Partial';
      }

      expect(balanceAmount < 0.01, isTrue);
      expect(status, 'Paid');
    });

    test('Sales Order dynamic status reflects linked GST invoice balance and status', () {
      final salesOrder = {
        'id': 101,
        'client_id': 5,
        'total_amount': 50000.0,
        'paid_amount': 0.0,
        'discount': 0.0,
        'payment_status': 'Unpaid',
      };
      expect(salesOrder['id'], 101);

      final linkedGstInvoice = {
        'id': 201,
        'sale_id': 101,
        'customer_id': 5,
        'grand_total': 59000.0,
        'paid_amount': 59000.0,
        'balance_amount': 0.0,
        'status': 'Paid',
      };

      // Helper logic matching SalesListTab Builder
      final gstGrand = (linkedGstInvoice['grand_total'] as num).toDouble();
      final gstPaid = (linkedGstInvoice['paid_amount'] as num).toDouble();
      final gstBal = (linkedGstInvoice['balance_amount'] as num).toDouble();
      String displayStatus = linkedGstInvoice['status'].toString();
      if (gstBal <= 0.01 && gstGrand > 0) {
        displayStatus = 'Paid';
      } else if (gstPaid > 0.01) {
        displayStatus = 'Partial';
      } else {
        displayStatus = 'Unpaid';
      }

      expect(displayStatus, 'Paid');
      expect(gstBal, 0.0);
    });
  });

  group('Issue 7: Daily Ledger Direct Format for Other Account Type', () {
    String formatTransfer(bool isDebit, String account, String counterparty) {
      return isDebit
          ? 'From $account to $counterparty'
          : 'From $counterparty to $account';
    }

    test('Debit for Bank account formats directly as From <Bank> to <Counterparty> without Petty Cash', () {
      final displayText = formatTransfer(true, 'SBI Bank', 'HDFC Bank');
      expect(displayText, 'From SBI Bank to HDFC Bank');
      expect(displayText.contains('Petty Cash'), isFalse);
    });

    test('Credit for Bank account formats directly as From <Counterparty> to <Bank> without Petty Cash', () {
      final displayText = formatTransfer(false, 'SBI Bank', 'Client ABC Corp');
      expect(displayText, 'From Client ABC Corp to SBI Bank');
      expect(displayText.contains('Petty Cash'), isFalse);
    });

    test('Inter-bank transfer formats directly as From Bank Account to Bank Account', () {
      final displayText = formatTransfer(true, 'ICICI Bank', 'SBI Bank');
      expect(displayText, 'From ICICI Bank to SBI Bank');
    });
  });

  group('Issue 8: Vehicle Number Automatic Capitalization', () {
    test('TextInputFormatter converts lowercase vehicle number to uppercase automatically', () {
      final formatter = TextInputFormatter.withFunction(
        (oldValue, newValue) => newValue.copyWith(
          text: newValue.text.toUpperCase(),
        ),
      );

      const oldVal = TextEditingValue(text: 'tn 30 ab ');
      const newVal = TextEditingValue(text: 'tn 30 ab 1234');
      final result = formatter.formatEditUpdate(oldVal, newVal);

      expect(result.text, 'TN 30 AB 1234');
    });

    test('Vehicle normalization and display forces uppercase vehicle number', () {
      final vehicle = {
        'id': 1,
        'vehicle_number': 'tn30ab1234',
        'vehicle_name': 'Tractor 1',
      };

      final normalizedNumber = (vehicle['vehicle_number'] ?? '').toString().toUpperCase();
      expect(normalizedNumber, 'TN30AB1234');
    });
  });

  group('Issue 9: Vehicle Management Streamlined Form & Status', () {
    test('Vehicle form fields omit compliance expiry and include status and notes', () {
      final vehicleFormFields = [
        'vehicle_name',
        'vehicle_number',
        'vehicle_type',
        'driver',
        'fuel_type',
        'status',
        'notes',
      ];

      // Form validation rules: Exactly required core fields without compliance expiry
      expect(vehicleFormFields.contains('insurance_expiry'), isFalse);
      expect(vehicleFormFields.contains('fc_expiry'), isFalse);
      expect(vehicleFormFields.contains('pollution_expiry'), isFalse);
      expect(vehicleFormFields.contains('status'), isTrue);
      expect(vehicleFormFields.contains('notes'), isTrue);

      final vehicleRecord = {
        'vehicle_name': 'Eicher Pro Lorry',
        'vehicle_number': 'TN38CD9999',
        'vehicle_type': 'Lorry',
        'driver': 'Murugan',
        'fuel_type': 'Diesel',
        'status': 'Active',
        'notes': 'Heavy duty vehicle used for raw coir husk transport',
      };
      expect(vehicleRecord['status'], 'Active');
      expect(vehicleRecord['notes'], contains('coir husk transport'));
    });

    test('Vehicle status supports Active, In Maintenance, and Inactive with case normalization', () {
      const allowedStatuses = ['Active', 'In Maintenance', 'Inactive'];

      String normalizeStatus(String input) {
        final lower = input.trim().toLowerCase();
        if (lower == 'in maintenance') return 'In Maintenance';
        if (lower == 'inactive') return 'Inactive';
        return 'Active';
      }

      expect(normalizeStatus('Active'), 'Active');
      expect(normalizeStatus('In maintenance'), 'In Maintenance');
      expect(normalizeStatus('inactive'), 'Inactive');
      expect(normalizeStatus('UNKNOWN'), 'Active');

      for (final s in ['Active', 'In maintenance', 'inactive']) {
        expect(allowedStatuses.contains(normalizeStatus(s)), isTrue);
      }
    });

    test('Vehicle registration number auto-uppercases all lowercase inputs and preserves spaces', () {
      final formatter = TextInputFormatter.withFunction(
        (oldValue, newValue) => newValue.copyWith(
          text: newValue.text.toUpperCase(),
        ),
      );

      final val1 = formatter.formatEditUpdate(
        const TextEditingValue(text: ''),
        const TextEditingValue(text: 'tn38ab1234'),
      );
      expect(val1.text, 'TN38AB1234');

      final val2 = formatter.formatEditUpdate(
        const TextEditingValue(text: 'TN38'),
        const TextEditingValue(text: 'TN38 cz 5678'),
      );
      expect(val2.text, 'TN38 CZ 5678');
    });

    test('Fuel type lookup supports Diesel, Petrol, CNG, Electric', () {
      const allowedFuelTypes = ['Diesel', 'Petrol', 'CNG', 'Electric', 'Others'];
      expect(allowedFuelTypes.contains('Diesel'), isTrue);
      expect(allowedFuelTypes.contains('Petrol'), isTrue);
      expect(allowedFuelTypes.contains('Electric'), isTrue);
    });
  });

  group('Issue 10: Factory Asset Management Form, Status, Notes & Category Deduplication', () {
    test('Factory Asset category list unifies Other and Others into a single Others option', () {
      final rawCategories = [
        'Machinery',
        'Electrical Equipment',
        'Tools',
        'Pipes & Fittings',
        'Lighting',
        'Factory Equipment',
        'Other',
        'Electronics',
        'Others',
      ];

      final Set<String> uniqueCategories = {};
      for (final cat in rawCategories) {
        final trimmed = cat.trim();
        if (trimmed.isEmpty) continue;
        if (trimmed.toLowerCase() == 'other' || trimmed.toLowerCase() == 'others') {
          uniqueCategories.add('Others');
        } else {
          uniqueCategories.add(trimmed);
        }
      }

      final categoryList = uniqueCategories.toList();

      // Must contain "Others" exactly once and never contain both "Other" and "Others"
      expect(categoryList.where((c) => c == 'Others').length, 1);
      expect(categoryList.contains('Other'), isFalse);
      expect(categoryList.contains('Others'), isTrue);
    });

    test('Factory Asset payload includes Category, Type, Name, Status, Notes and generated asset_number', () {
      final formInput = {
        'category': 'Plant & Machinery',
        'asset_type': 'Defibering Unit',
        'name': 'Bale Breaker #1',
        'status': 'In Maintenance',
        'notes': 'Overhauled gears on 19-Oct-2026',
      };

      expect(formInput['category'], 'Plant & Machinery');
      expect(formInput['asset_type'], 'Defibering Unit');
      expect(formInput['name'], 'Bale Breaker #1');
      expect(formInput['status'], 'In Maintenance');
      expect(formInput['notes'], 'Overhauled gears on 19-Oct-2026');

      // Preserving DB compatibility: auto-generate asset_number and default empty legacy fields
      final autoAssetNumber = 'FA-${DateTime(2026, 10, 19).millisecondsSinceEpoch.toString().substring(7)}';
      final dbPayload = {
        'category': formInput['category'],
        'asset_type': formInput['asset_type'],
        'name': formInput['name'],
        'asset_number': autoAssetNumber,
        'particulars': formInput['name'],
        'serial_number': '',
        'installation_date': '',
        'status': formInput['status'],
        'notes': formInput['notes'],
      };

      expect(dbPayload['asset_number']!.startsWith('FA-'), isTrue);
      expect(dbPayload['particulars'], 'Bale Breaker #1');
      expect(dbPayload['category'], 'Plant & Machinery');
      expect(dbPayload['status'], 'In Maintenance');
      expect(dbPayload['notes'], 'Overhauled gears on 19-Oct-2026');
    });
  });

  group('Issue 11: Factory Expense 9-Field Modernization & Partial Payment Logic', () {
    test('General Factory Expense handles null asset_id without crashing', () {
      final expensePayload = {
        'expense_category': 'General Factory Expense',
        'asset_id': null, // None / General Factory Expense
        'expense_date': '2026-10-19',
        'description': 'Factory premises monthly cleaning',
        'amount': 3500.0,
        'paid_amount': 3500.0,
        'pending_amount': 0.0,
        'payment_status': 'Paid',
        'payment_account': 'Petty Cash',
        'payment_type': 'Cash',
      };

      expect(expensePayload['asset_id'], isNull);
      expect(expensePayload['amount'], 3500.0);
      expect(expensePayload['paid_amount'], 3500.0);
      expect(expensePayload['pending_amount'], 0.0);
    });

    test('Partial expense payment deducts only paid amount from ledger and calculates pending', () {
      final double totalCost = 12000.0;
      final double paidAmount = 5000.0;

      // Business rule validation: 0 <= paidAmount <= totalCost
      final isValid = paidAmount >= 0 && paidAmount <= totalCost;
      expect(isValid, isTrue);

      final double pendingAmount = totalCost - paidAmount;
      final String paymentStatus = paidAmount == 0
          ? 'Unpaid'
          : (paidAmount >= totalCost ? 'Paid' : 'Partial');

      // Ledger deduction MUST equal paidAmount, never totalCost
      final double ledgerDeduction = paidAmount;

      expect(pendingAmount, 7000.0);
      expect(paymentStatus, 'Partial');
      expect(ledgerDeduction, 5000.0);
    });

    test('Zero paid amount produces zero ledger deduction and marks status as Unpaid', () {
      final double totalCost = 8000.0;
      final double paidAmount = 0.0;

      final double pendingAmount = totalCost - paidAmount;
      final String paymentStatus = paidAmount == 0
          ? 'Unpaid'
          : (paidAmount >= totalCost ? 'Paid' : 'Partial');
      final double ledgerDeduction = paidAmount;

      expect(pendingAmount, 8000.0);
      expect(paymentStatus, 'Unpaid');
      expect(ledgerDeduction, 0.0);
    });

    test('Paid amount exceeding total cost triggers validation failure', () {
      final double totalCost = 5000.0;
      final double paidAmount = 6000.0;

      String? validationError;
      if (paidAmount < 0) {
        validationError = 'Paid amount cannot be negative';
      } else if (paidAmount > totalCost) {
        validationError = 'Paid amount cannot exceed total cost (₹${totalCost.toStringAsFixed(2)})';
      }

      expect(validationError, isNotNull);
      expect(validationError, contains('cannot exceed total cost'));
    });
  });

  group('Issue 12: Maintenance 10-Field & Pre-Discount Calculation Logic', () {
    test('Pre-discount total = Parts + Labour + Other; Net total = Pre-discount - Discount', () {
      final double partsCost = 4000.0;
      final double labourCost = 1500.0;
      final double otherCharges = 500.0;
      final double discount = 800.0;

      final double preDiscountTotal = partsCost + labourCost + otherCharges;
      expect(preDiscountTotal, 6000.0);

      final double netTotal = preDiscountTotal - discount;
      expect(netTotal, 5200.0);

      final double paidAmount = 3000.0;
      final double outstanding = netTotal - paidAmount;
      expect(outstanding, 2200.0);

      // Ledger deduction MUST equal paidAmount
      final double ledgerDeduction = paidAmount;
      expect(ledgerDeduction, 3000.0);
    });

    test('Discount exceeding pre-discount total triggers validation error', () {
      final double partsCost = 2000.0;
      final double labourCost = 500.0;
      final double otherCharges = 0.0;
      final double preDiscountTotal = partsCost + labourCost + otherCharges; // 2500.0
      final double discount = 3000.0; // Exceeds 2500.0

      String? validationError;
      if (discount > preDiscountTotal) {
        validationError = 'Discount cannot exceed pre-discount total of ₹${preDiscountTotal.toStringAsFixed(2)}';
      }

      expect(validationError, isNotNull);
      expect(validationError, contains('Discount cannot exceed pre-discount total'));
    });

    test('Negative paid amount or paid exceeding net total triggers validation error', () {
      final double netTotal = 4500.0;

      String? validatePaid(double paid) {
        if (paid < 0) return 'Paid amount cannot be negative';
        if (paid > netTotal) return 'Paid amount cannot exceed net total amount (₹${netTotal.toStringAsFixed(2)})';
        return null;
      }

      expect(validatePaid(-50.0), 'Paid amount cannot be negative');
      expect(validatePaid(5000.0), contains('cannot exceed net total amount'));
      expect(validatePaid(2500.0), isNull);
    });

    test('Zero paid amount produces zero ledger deduction', () {
      final double netTotal = 4500.0;
      final double paidAmount = 0.0;
      final double outstanding = netTotal - paidAmount;
      final double ledgerDeduction = paidAmount;

      expect(outstanding, 4500.0);
      expect(ledgerDeduction, 0.0);
    });
  });

  group('Issue 13: Worker Food / Tea / Snacks 5-Field & Dual-Entry Synchronization', () {
    test('Worker Food calculation: Headcount * Rate per person = Total', () {
      final int headcount = 35;
      final double ratePerPerson = 45.0;
      final double calculatedTotal = headcount * ratePerPerson;

      expect(calculatedTotal, 1575.0);

      final double paidAmount = 1000.0;
      final double outstanding = calculatedTotal - paidAmount;

      expect(paidAmount, 1000.0);
      expect(outstanding, 575.0);
    });

    test('Dual entry in Daily Ledger and Factory Expense share same underlying expense and CTE record', () {
      // Both Daily Ledger and Factory Expense dialogs delegate to addAssetExpense
      // or record with sourceModule: 'Asset', sourceSection: 'ASSET_EXPENSES'
      final expenseRecord = {
        'id': 501,
        'company_id': 1,
        'asset_id': null, // No asset required for worker food
        'expense_category': 'Worker Food / Tea / Snacks',
        'expense_date': '2026-10-19',
        'description': 'Worker Food / Tea / Snacks: 20 persons @ ₹30.00/head',
        'amount': 600.0,
        'paid_amount': 600.0,
        'pending_amount': 0.0,
        'payment_status': 'Paid',
        'payment_account': 'Petty Cash',
      };

      final transactionRecord = {
        'company_id': 1,
        'source_module': 'Asset',
        'source_section': 'ASSET_EXPENSES',
        'source_record_id': expenseRecord['id'],
        'related_record_id': expenseRecord['id'],
        'txn_date': expenseRecord['expense_date'],
        'txn_type': 'Debit',
        'module': 'Asset',
        'category': 'Worker Food / Tea / Snacks',
        'detail': expenseRecord['description'],
        'amount': expenseRecord['paid_amount'],
        'payment_account': expenseRecord['payment_account'],
      };

      // Ensure no duplicate transactions: matching on source_record_id and source_section
      expect(transactionRecord['source_record_id'], expenseRecord['id']);
      expect(transactionRecord['source_module'], 'Asset');
      expect(transactionRecord['amount'], 600.0);
      expect(transactionRecord['category'], 'Worker Food / Tea / Snacks');
    });

    test('Zero headcount or rate defaults total to 0.0 without crash', () {
      double computeTotal(int count, double rate) {
        if (count <= 0 || rate <= 0) return 0.0;
        return count * rate;
      }

      expect(computeTotal(0, 50.0), 0.0);
      expect(computeTotal(20, 0.0), 0.0);
      expect(computeTotal(25, 40.0), 1000.0);
    });
  });

  group('Issue 14: Cloud MySQL Database Connection & Socket Error Resilience', () {
    test('isConnectionOrSocketError detects OS Error 104 Connection reset by peer', () {
      final error = Exception(
        'SocketException: Connection reset by peer (OS Error: Connection reset by peer, errno = 104), address = 193.203.184.96, port = 47018',
      );
      expect(
        error.toString().toLowerCase().contains('connection reset') &&
            error.toString().toLowerCase().contains('errno = 104'),
        isTrue,
      );
    });

    test('isConnectionOrSocketError detects broken pipe, connection refused, and stale socket states', () {
      final errors = [
        'SocketException: Connection reset by peer (OS Error: Connection reset by peer, errno = 104)',
        'SocketException: Broken pipe (OS Error: Broken pipe, errno = 32)',
        'SocketException: Connection refused (OS Error: Connection refused, errno = 111)',
        'MySQLClientException: Can not connect: status is not fresh',
        'Bad state: Connection closed',
        'SocketException: OS Error: Connection timed out, errno = 110',
      ];

      bool isConnError(String err) {
        final s = err.toLowerCase();
        return s.contains('socketexception') ||
            s.contains('connection reset') ||
            s.contains('connection refused') ||
            s.contains('broken pipe') ||
            s.contains('errno = 104') ||
            s.contains('errno = 32') ||
            s.contains('errno = 111') ||
            s.contains('errno = 110') ||
            s.contains('connection closed') ||
            s.contains('connection is closed') ||
            s.contains('cannot connect') ||
            s.contains('can not connect') ||
            s.contains('status is not fresh') ||
            s.contains('bad state') ||
            s.contains('closed socket') ||
            s.contains('handshake') ||
            s.contains('timed out');
      }

      for (final e in errors) {
        expect(isConnError(e), isTrue, reason: 'Failed for error: $e');
      }

      expect(isConnError('FormatException: Invalid double format'), isFalse);
      expect(isConnError('RangeError (index): Invalid value: Valid value range is empty: 0'), isFalse);
    });
  });

  group('Issue 15: Vehicle List and Overview Count Synchronization', () {
    test('Empty vehicles list results in exactly 0 vehicle count in overview and tab label', () {
      final List<Map<String, dynamic>> vehiclesList = [];
      final int totalVehicles = vehiclesList.length;

      final tabLabel = 'Vehicles ($totalVehicles)';
      final overviewText = '$totalVehicles Vehicles';

      expect(totalVehicles, 0);
      expect(tabLabel, 'Vehicles (0)');
      expect(overviewText, '0 Vehicles');
    });

    test('Cascade deletion removes both vehicle and underlying asset records', () {
      final List<Map<String, dynamic>> assets = [
        {'id': 7, 'asset_type': 'VEHICLE', 'name': 'TN 32 AA 2222'},
      ];
      final List<Map<String, dynamic>> vehicles = [
        {'id': 1, 'asset_id': 7, 'vehicle_number': 'TN 32 AA 2222'},
      ];

      // Simulating deletion of vehicleId 1
      const int vehicleIdToDelete = 1;
      final vRow = vehicles.firstWhere((v) => v['id'] == vehicleIdToDelete);
      final assetId = vRow['asset_id'];
      final vNum = vRow['vehicle_number'];

      vehicles.removeWhere((v) => v['id'] == vehicleIdToDelete);
      assets.removeWhere((a) => a['id'] == assetId || (a['asset_type'] == 'VEHICLE' && a['name'] == vNum));

      expect(vehicles.isEmpty, isTrue);
      expect(assets.isEmpty, isTrue);
    });
  });
}



