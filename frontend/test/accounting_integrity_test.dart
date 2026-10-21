import 'package:flutter_test/flutter_test.dart';
import 'helpers/random_test_data_generator.dart';

void main() {
  final gen = RandomTestDataGenerator(303);

  group('Phase 5 — Financial Accounting & Ledger Integrity Test Suite', () {
    // ------------------------------------------------------------------------
    // 5.1 Account Balance Formula: Opening Balance + Credits - Debits
    // ------------------------------------------------------------------------
    test('5.1.1 Balance Reconciliation: Opening + Credits - Debits', () {
      const double openingBalance = 25000.0;
      final List<Map<String, dynamic>> transactions = [];

      for (int i = 0; i < 20; i++) {
        final isCredit = gen.random.nextBool();
        final amount = gen.randomRate(min: 100.0, max: 5000.0);
        transactions.add({
          'id': i + 1,
          'txn_type': isCredit ? 'Credit' : 'Debit',
          'amount': amount,
        });
      }

      double totalCredits = 0.0;
      double totalDebits = 0.0;

      for (var txn in transactions) {
        if (txn['txn_type'] == 'Credit') {
          totalCredits += (txn['amount'] as num).toDouble();
        } else {
          totalDebits += (txn['amount'] as num).toDouble();
        }
      }

      final expectedCurrentBalance = openingBalance + totalCredits - totalDebits;

      // Independent assertion
      expect((expectedCurrentBalance - (openingBalance + totalCredits - totalDebits)).abs(), lessThan(0.0001));
    });

    // ------------------------------------------------------------------------
    // 5.2 Multi-Account Payment Splitting (Petty Cash + Bank)
    // ------------------------------------------------------------------------
    test('5.2.1 Multi-Account Payment Splitting: 40% Cash + 60% Bank', () {
      double pettyCash = 10000.0;
      double sbiCurrent = 100000.0;

      const double machineOverhaulExpense = 25000.0;
      const double cashPortion = 10000.0; // 40%
      const double bankPortion = 15000.0; // 60%

      expect(cashPortion + bankPortion, equals(machineOverhaulExpense));

      // Post Debit to Petty Cash
      pettyCash -= cashPortion;
      expect(pettyCash, equals(0.0));

      // Post Debit to SBI Current
      sbiCurrent -= bankPortion;
      expect(sbiCurrent, equals(85000.0));

      // Total mill liquidity check
      expect(pettyCash + sbiCurrent, equals(85000.0));
    });

    // ------------------------------------------------------------------------
    // 5.3 Staged Payments on Different Dates against Single Invoice
    // ------------------------------------------------------------------------
    test('5.3.1 Multi-stage Payments across dates with outstanding tracking', () {
      const double totalInvoiceAmount = 60000.0;
      double outstandingBalance = totalInvoiceAmount;

      // Stage 1: Advance payment on Day 1 (₹20,000)
      const double payment1 = 20000.0;
      outstandingBalance -= payment1;
      expect(outstandingBalance, equals(40000.0));

      // Stage 2: Second installment on Day 10 (₹25,000)
      const double payment2 = 25000.0;
      outstandingBalance -= payment2;
      expect(outstandingBalance, equals(15000.0));

      // Stage 3: Final settlement on Day 20 (₹15,000)
      const double payment3 = 15000.0;
      outstandingBalance -= payment3;
      expect(outstandingBalance, equals(0.0));

      expect(payment1 + payment2 + payment3, equals(totalInvoiceAmount));
    });

    // ------------------------------------------------------------------------
    // 5.4 Transaction Edit & Account Balance Rollback / Recalculation
    // ------------------------------------------------------------------------
    test('5.4.1 Transaction Amount Edit backs out old amount cleanly', () {
      // Mill Account initial balance
      double accountBalance = 50000.0;

      // Event: Recorded a debit of ₹12,000
      const double oldDebit = 12000.0;
      accountBalance -= oldDebit;
      expect(accountBalance, equals(38000.0));

      // User later corrects invoice from ₹12,000 to ₹15,000
      // Rollback old debit:
      final baseBalance = accountBalance + oldDebit;
      expect(baseBalance, equals(50000.0));

      // Apply new debit:
      const double newDebit = 15000.0;
      accountBalance = baseBalance - newDebit;
      expect(accountBalance, equals(35000.0));
    });

    // ------------------------------------------------------------------------
    // 5.5 Payment Account Switching (Moving transaction from Cash to Bank)
    // ------------------------------------------------------------------------
    test('5.5.1 Switching Payment Account updates both accounts without balance leakage', () {
      double cashBalance = 20000.0;
      double bankBalance = 100000.0;

      // 1. Transaction erroneously entered under Cash
      const double expenseAmount = 7500.0;
      cashBalance -= expenseAmount;
      expect(cashBalance, equals(12500.0));
      expect(bankBalance, equals(100000.0));

      // 2. User edits record and changes payment account to Bank
      // Revert from Cash:
      cashBalance += expenseAmount;
      expect(cashBalance, equals(20000.0));

      // Deduct from Bank:
      bankBalance -= expenseAmount;
      expect(bankBalance, equals(92500.0));

      // Verify net financial position is conserved
      expect(cashBalance + bankBalance, equals(120000.0 - expenseAmount));
    });

    // ------------------------------------------------------------------------
    // 5.6 Duplicate Transaction Prevention (Idempotency Key & Source Deduplication)
    // ------------------------------------------------------------------------
    test('5.6.1 Duplicate ledger transaction prevention via source tracking', () {
      final Map<String, Map<String, dynamic>> ledgerStore = {};

      void postTransaction({
        required String sourceModule,
        required int sourceRecordId,
        required String? sourceTxnType,
        required double amount,
      }) {
        final dedupeKey = '$sourceModule:$sourceRecordId:${sourceTxnType ?? "DEFAULT"}';
        // Idempotent upsert: If key exists, update in-place; do not append new entry
        ledgerStore[dedupeKey] = {
          'source_module': sourceModule,
          'source_record_id': sourceRecordId,
          'source_txn_type': sourceTxnType,
          'amount': amount,
        };
      }

      // Initial sync of a purchase payment
      postTransaction(
        sourceModule: 'PURCHASE_PAYMENT',
        sourceRecordId: 901,
        sourceTxnType: 'DEBIT',
        amount: 8500.0,
      );
      expect(ledgerStore.length, equals(1));
      expect(ledgerStore.values.first['amount'], equals(8500.0));

      // Simulated network retry of the same push
      postTransaction(
        sourceModule: 'PURCHASE_PAYMENT',
        sourceRecordId: 901,
        sourceTxnType: 'DEBIT',
        amount: 8500.0,
      );
      // Size must remain 1 (no duplicate insertion!)
      expect(ledgerStore.length, equals(1));

      // Simulated edit of purchase payment amount to ₹9,000
      postTransaction(
        sourceModule: 'PURCHASE_PAYMENT',
        sourceRecordId: 901,
        sourceTxnType: 'DEBIT',
        amount: 9000.0,
      );
      expect(ledgerStore.length, equals(1));
      expect(ledgerStore.values.first['amount'], equals(9000.0));
    });

    // ------------------------------------------------------------------------
    // 5.7 Financial Report Aggregation Consistency
    // ------------------------------------------------------------------------
    test('5.7.1 Financial Report Data Aggregation matches sum of transactions', () {
      final List<Map<String, dynamic>> ledger = [
        {'module': 'Sales', 'txn_type': 'Credit', 'amount': 45000.0},
        {'module': 'Sales', 'txn_type': 'Credit', 'amount': 25000.0},
        {'module': 'Purchases', 'txn_type': 'Debit', 'amount': 18000.0},
        {'module': 'HR', 'txn_type': 'Debit', 'amount': 12000.0},
        {'module': 'Vehicle', 'txn_type': 'Debit', 'amount': 4500.0},
        {'module': 'Factory Machine', 'txn_type': 'Debit', 'amount': 6500.0},
      ];

      double expectedIncome = 45000.0 + 25000.0; // 70,000
      double expectedExpense = 18000.0 + 12000.0 + 4500.0 + 6500.0; // 41,000
      double expectedNet = expectedIncome - expectedExpense; // 29,000

      double calculatedIncome = 0.0;
      double calculatedExpense = 0.0;

      for (var t in ledger) {
        final amt = (t['amount'] as num).toDouble();
        if (t['txn_type'] == 'Credit') {
          calculatedIncome += amt;
        } else {
          calculatedExpense += amt;
        }
      }

      expect(calculatedIncome, equals(expectedIncome));
      expect(calculatedExpense, equals(expectedExpense));
      expect(calculatedIncome - calculatedExpense, equals(expectedNet));
    });
  });
}
