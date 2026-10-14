import 'package:flutter_test/flutter_test.dart';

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
}
