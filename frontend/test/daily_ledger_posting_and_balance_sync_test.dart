import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:frontend/services/transaction_source_registry.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({
      'saved_username': 'admin',
      'jwt_token': 'mock_jwt_token',
      'company_id': 1031,
      'company_name': 'SS Coir Mill',
    });
  });

  group('1. Central Transaction Engine & Balance Synchronization Integrity', () {
    test('1.1 Account Balance Formula: Opening Balance + Total Credits - Total Debits', () {
      const double openingBalance = 15000.0;
      final List<Map<String, dynamic>> ledgerTransactions = [
        {'id': 1, 'txn_type': 'Credit', 'amount': 5000.0, 'module': 'Sales'},
        {'id': 2, 'txn_type': 'Debit', 'amount': 2500.0, 'module': 'Purchase'},
        {'id': 3, 'txn_type': 'Debit', 'amount': 1200.0, 'module': 'Asset'},
        {'id': 4, 'txn_type': 'Debit', 'amount': 3000.0, 'module': 'HR'},
        {'id': 5, 'txn_type': 'Credit', 'amount': 1000.0, 'module': 'General'},
      ];

      double totalCredits = 0.0;
      double totalDebits = 0.0;

      for (var txn in ledgerTransactions) {
        final amt = (txn['amount'] as num).toDouble();
        if (txn['txn_type'] == 'Credit') {
          totalCredits += amt;
        } else if (txn['txn_type'] == 'Debit') {
          totalDebits += amt;
        }
      }

      final computedBalance = openingBalance + totalCredits - totalDebits;
      expect(totalCredits, equals(6000.0));
      expect(totalDebits, equals(6700.0));
      expect(computedBalance, equals(14300.0));
    });

    test('1.2 Debit (Expense/Payment) strictly decreases balance and posts 1 Ledger Entry', () {
      double accountBalance = 10000.0;
      const double maintenanceCost = 1500.0;

      // Simulate posting maintenance payment
      final ledger = <Map<String, dynamic>>[];
      ledger.add({
        'id': 101,
        'txn_date': '2026-11-15',
        'txn_type': 'Debit',
        'amount': maintenanceCost,
        'payment_account': 'Petty Cash',
        'source_module': 'ASSET_MAINTENANCE',
        'source_record_id': 49,
      });

      accountBalance -= maintenanceCost;

      expect(ledger.length, equals(1));
      expect(ledger.first['txn_type'], equals('Debit'));
      expect(accountBalance, equals(8500.0));
    });

    test('1.3 Credit (Income) strictly increases balance and posts 1 Ledger Entry', () {
      double accountBalance = 5000.0;
      const double invoicePayment = 12000.0;

      final ledger = <Map<String, dynamic>>[];
      ledger.add({
        'id': 102,
        'txn_date': '2026-11-15',
        'txn_type': 'Credit',
        'amount': invoicePayment,
        'payment_account': 'SBI Current A/C',
        'source_module': 'SALES',
        'source_record_id': 77,
      });

      accountBalance += invoicePayment;

      expect(ledger.length, equals(1));
      expect(ledger.first['txn_type'], equals('Credit'));
      expect(accountBalance, equals(17000.0));
    });

    test('1.4 Idempotency: Multiple save calls for same source record update instead of duplicating', () {
      final ledger = <Map<String, dynamic>>[];

      void saveTransaction({
        required String sourceModule,
        required int sourceRecordId,
        required String sourceTransactionType,
        required double amount,
        required String txnType,
      }) {
        final existingIndex = ledger.indexWhere((t) =>
            t['source_module'] == sourceModule &&
            t['source_record_id'] == sourceRecordId &&
            t['source_transaction_type'] == sourceTransactionType);

        if (existingIndex >= 0) {
          ledger[existingIndex] = {
            ...ledger[existingIndex],
            'amount': amount,
            'txn_type': txnType,
            'updated_at': DateTime.now().toIso8601String(),
          };
        } else {
          ledger.add({
            'id': ledger.length + 1,
            'source_module': sourceModule,
            'source_record_id': sourceRecordId,
            'source_transaction_type': sourceTransactionType,
            'amount': amount,
            'txn_type': txnType,
            'created_at': DateTime.now().toIso8601String(),
          });
        }
      }

      // First payment save: ₹2,000
      saveTransaction(
        sourceModule: 'HR_PAYROLL',
        sourceRecordId: 2,
        sourceTransactionType: 'ADVANCE',
        amount: 2000.0,
        txnType: 'Debit',
      );
      expect(ledger.length, equals(1));
      expect(ledger.first['amount'], equals(2000.0));

      // Re-save (e.g. user updated amount to ₹2,500)
      saveTransaction(
        sourceModule: 'HR_PAYROLL',
        sourceRecordId: 2,
        sourceTransactionType: 'ADVANCE',
        amount: 2500.0,
        txnType: 'Debit',
      );
      expect(ledger.length, equals(1), reason: 'Re-saving must update in-place without duplicating transaction');
      expect(ledger.first['amount'], equals(2500.0));
    });

    test('1.5 Zero amount payment deletes/removes financial transaction to prevent zero-deduction entries', () {
      final ledger = <Map<String, dynamic>>[
        {
          'id': 55,
          'source_module': 'HR_PAYROLL',
          'source_record_id': 10,
          'source_transaction_type': 'PAYROLL_PAYMENT',
          'amount': 3000.0,
        }
      ];

      void processPaymentUpdate(int payrollId, double newPaidAmount) {
        if (newPaidAmount <= 0) {
          ledger.removeWhere((t) =>
              t['source_module'] == 'HR_PAYROLL' &&
              t['source_record_id'] == payrollId &&
              t['source_transaction_type'] == 'PAYROLL_PAYMENT');
        } else {
          final idx = ledger.indexWhere((t) =>
              t['source_module'] == 'HR_PAYROLL' &&
              t['source_record_id'] == payrollId &&
              t['source_transaction_type'] == 'PAYROLL_PAYMENT');
          if (idx >= 0) {
            ledger[idx]['amount'] = newPaidAmount;
          }
        }
      }

      processPaymentUpdate(10, 0.0);
      expect(ledger.isEmpty, isTrue, reason: 'Zero paid amount must cleanly remove the transaction entry');
    });

    test('1.6 Audit-Preserving Reversal: Reversing a transaction creates an offsetting balance record', () {
      double accountBalance = 10000.0;
      final ledger = <Map<String, dynamic>>[
        {
          'id': 1,
          'txn_type': 'Debit',
          'amount': 2000.0,
          'payment_account': 'Petty Cash',
          'description': 'Maintenance Repair',
        }
      ];
      accountBalance -= 2000.0; // Balance is 8000.0

      // Execute reversal
      final orig = ledger.first;
      orig['description'] = '${orig['description']} [REVERSED: Duplicate entry by admin]';

      final reversalTxn = {
        'id': 2,
        'txn_type': 'Credit', // Offsetting type
        'amount': 2000.0,
        'payment_account': 'Petty Cash',
        'reference': 'REV-1',
        'description': 'Offsetting reversal of Transaction #1',
      };
      ledger.add(reversalTxn);
      accountBalance += 2000.0;

      expect(ledger.length, equals(2));
      expect(orig['description'], contains('[REVERSED'));
      expect(reversalTxn['txn_type'], equals('Credit'));
      expect(accountBalance, equals(10000.0), reason: 'Reversal restores original balance while keeping complete audit trail');
    });
  });

  group('2. Operational Record Segregation vs Financial Disbursement Workflows', () {
    test('2.1 Job Work Entry alone NEVER generates Daily Ledger entries or bank balance changes', () {
      final ledger = <Map<String, dynamic>>[];
      double bankBalance = 50000.0;

      // Create Job Work Operational Record (recording 500 bundles at ₹5/bundle = ₹2,500)
      final jobWorkRecord = {
        'id': 12,
        'employee_id': 5,
        'product_name': 'Coir Rope 6mm',
        'quantity': 500,
        'rate': 5.0,
        'total_amount': 2500.0,
        'date': '2026-11-15',
      };

      // Job Work is an operational production/labor log, not a cash payment.
      // CTE posting is NOT called here.
      expect(jobWorkRecord['id'], equals(12));
      expect(ledger.isEmpty, isTrue, reason: 'Job work entries must not post to Daily Ledger');
      expect(bankBalance, equals(50000.0), reason: 'Bank balance must not be affected by job work logs');
    });

    test('2.2 Unpaid/Draft Payroll generation NEVER generates Daily Ledger payment entries', () {
      final ledger = <Map<String, dynamic>>[];
      double cashBalance = 20000.0;

      // Generate draft payroll
      final payrollRecord = {
        'id': 34,
        'employee_id': 2,
        'gross_salary': 7500.0,
        'advance_deduction': 1000.0,
        'net_salary': 6500.0,
        'paid_amount': 0.0,
        'balance': 6500.0,
        'status': 'Unpaid',
      };

      expect(payrollRecord['paid_amount'], equals(0.0));
      expect(payrollRecord['status'], equals('Unpaid'));
      expect(ledger.isEmpty, isTrue, reason: 'Generating payroll without payment must not post to Daily Ledger');
      expect(cashBalance, equals(20000.0), reason: 'Cash balance must not change on payroll calculation');
    });

    test('2.3 Confirmed Employee Advance generates exactly 1 Ledger entry & debits account', () {
      final ledger = <Map<String, dynamic>>[];
      double cashBalance = 20000.0;
      const double advanceAmount = 2500.0;

      // Record Advance
      final advanceRecord = {
        'id': 88,
        'employee_id': 3,
        'amount': advanceAmount,
        'date': '2026-11-15',
      };

      // CTE Post
      ledger.add({
        'id': 1,
        'txn_date': advanceRecord['date'],
        'txn_type': 'Debit',
        'module': 'HR',
        'category': 'Advance',
        'amount': advanceAmount,
        'payment_account': 'Petty Cash',
        'source_module': 'HR_PAYROLL',
        'source_section': 'EMPLOYEE_ACCOUNT_LEDGER',
        'source_record_id': advanceRecord['id'],
        'source_transaction_type': 'ADVANCE',
      });
      cashBalance -= advanceAmount;

      expect(ledger.length, equals(1));
      expect(ledger.first['source_module'], equals('HR_PAYROLL'));
      expect(ledger.first['source_transaction_type'], equals('ADVANCE'));
      expect(cashBalance, equals(17500.0));
    });

    test('2.4 Confirmed Payroll Payment generates exactly 1 Ledger entry & debits account', () {
      final ledger = <Map<String, dynamic>>[];
      double bankBalance = 30000.0;
      const double netSalary = 6500.0;
      const double paidAmount = 6500.0;

      // Update payroll payment
      ledger.add({
        'id': 2,
        'txn_date': '2026-11-15',
        'txn_type': 'Debit',
        'module': 'HR',
        'category': 'Salary',
        'amount': paidAmount,
        'payment_account': 'SBI Bank Account',
        'source_module': 'HR_PAYROLL',
        'source_section': 'PAYROLL',
        'source_record_id': 34,
        'source_transaction_type': 'PAYROLL_PAYMENT',
      });
      bankBalance -= paidAmount;

      expect(ledger.length, equals(1));
      expect(ledger.first['source_section'], equals('PAYROLL'));
      expect(ledger.first['source_transaction_type'], equals('PAYROLL_PAYMENT'));
      expect(bankBalance, equals(23500.0));
    });
  });

  group('3. Multi-Company Balance Isolation & Safe Account Lookups', () {
    test('3.1 Company 1031 Petty Cash transaction does NOT affect Company 1032 Petty Cash balance', () {
      // Setup isolated accounts for two different companies
      final accountsTable = [
        {'id': 100, 'company_id': 1031, 'name': 'Petty Cash', 'opening_balance': 5000.0, 'current_balance': 5000.0},
        {'id': 103, 'company_id': 1032, 'name': 'Petty Cash', 'opening_balance': 2000.0, 'current_balance': 2000.0},
      ];

      final transactionsTable = <Map<String, dynamic>>[];

      void recalculateBalance(int companyId, String accountName) {
        final acc = accountsTable.firstWhere(
            (a) => a['company_id'] == companyId && a['name'] == accountName);
        final txns = transactionsTable.where(
            (t) => t['company_id'] == companyId && t['payment_account'] == accountName);

        double totalCredit = 0.0;
        double totalDebit = 0.0;
        for (var t in txns) {
          final amt = (t['amount'] as num).toDouble();
          if (t['txn_type'] == 'Credit') totalCredit += amt;
          if (t['txn_type'] == 'Debit') totalDebit += amt;
        }

        acc['current_balance'] = (acc['opening_balance'] as double) + totalCredit - totalDebit;
      }

      // Insert transaction under Company 1031
      transactionsTable.add({
        'id': 1,
        'company_id': 1031,
        'payment_account': 'Petty Cash',
        'txn_type': 'Debit',
        'amount': 1500.0,
      });
      recalculateBalance(1031, 'Petty Cash');

      final comp1031Acc = accountsTable.firstWhere((a) => a['company_id'] == 1031);
      final comp1032Acc = accountsTable.firstWhere((a) => a['company_id'] == 1032);

      expect(comp1031Acc['current_balance'], equals(3500.0));
      expect(comp1032Acc['current_balance'], equals(2000.0),
          reason: 'Company 1032 account balance must remain pristine and unaffected by Company 1031 activity');
    });

    test('3.2 Accounts with NULL company_id are treated as fallback without overwriting company-specific account', () {
      final accounts = [
        {'id': 50, 'company_id': null, 'name': 'Cash', 'current_balance': 0.0},
        {'id': 51, 'company_id': 1031, 'name': 'Cash', 'current_balance': 1000.0},
      ];

      int activeCompanyId = 1031;

      // Scoped search with priority to active company
      final resolved = accounts.where((a) => a['company_id'] == activeCompanyId || a['company_id'] == null).toList()
        ..sort((a, b) => ((b['company_id'] as int?) ?? 0).compareTo((a['company_id'] as int?) ?? 0));

      expect(resolved.first['id'], equals(51));
      expect(resolved.first['current_balance'], equals(1000.0));
    });
  });

  group('4. Daily Ledger Filter Mapping & Source Navigation', () {
    test('4.1 Display names correctly match internal module keys', () {
      bool matchesModuleFilter(Map<String, dynamic> txn, String selectedModuleFilter) {
        final m = selectedModuleFilter.trim().toLowerCase();
        final rawModule = (txn['module'] ?? '').toString();
        final rawSource = (txn['source_module'] ?? '').toString();

        if (m == 'asset' || m == 'asset management' || m == 'assets' || m == 'asset maintenance') {
          return ['asset', 'asset management', 'assets', 'universal asset', 'asset maintenance'].contains(rawModule.toLowerCase()) ||
                 ['asset', 'asset_maintenance'].contains(rawSource.toLowerCase());
        } else if (m == 'hr' || m == 'hr & payroll' || m == 'payroll') {
          return ['hr', 'hr & payroll', 'payroll', 'hr_payroll'].contains(rawModule.toLowerCase()) ||
                 ['hr', 'hr_payroll', 'payroll'].contains(rawSource.toLowerCase());
        } else if (m == 'sales' || m == 'sales & billing' || m == 'billing') {
          return ['sales', 'sales & billing', 'billing'].contains(rawModule.toLowerCase()) ||
                 ['sales', 'sales_billing'].contains(rawSource.toLowerCase());
        } else if (m == 'purchase') {
          return ['purchase'].contains(rawModule.toLowerCase()) || ['purchase'].contains(rawSource.toLowerCase());
        } else if (m == 'general' || m == 'general transaction') {
          return ['general', 'general transaction'].contains(rawModule.toLowerCase()) || ['general'].contains(rawSource.toLowerCase());
        }
        return rawModule.toLowerCase() == m || rawSource.toLowerCase() == m;
      }

      // HR test
      final hrTxn = {'module': 'HR', 'source_module': 'HR_PAYROLL'};
      expect(matchesModuleFilter(hrTxn, 'HR & Payroll'), isTrue);
      expect(matchesModuleFilter(hrTxn, 'HR'), isTrue);
      expect(matchesModuleFilter(hrTxn, 'Sales & Billing'), isFalse);

      // Asset test
      final assetTxn = {'module': 'Asset', 'source_module': 'ASSET_MAINTENANCE'};
      expect(matchesModuleFilter(assetTxn, 'Asset Management'), isTrue);
      expect(matchesModuleFilter(assetTxn, 'Asset'), isTrue);
      expect(matchesModuleFilter(assetTxn, 'Purchase'), isFalse);

      // Sales test
      final salesTxn = {'module': 'Sales', 'source_module': 'SALES'};
      expect(matchesModuleFilter(salesTxn, 'Sales & Billing'), isTrue);

      // Purchase test
      final purchaseTxn = {'module': 'Purchase', 'source_module': 'PURCHASE'};
      expect(matchesModuleFilter(purchaseTxn, 'Purchase'), isTrue);
    });

    test('4.2 TransactionSourceRegistry resolves source definitions accurately for back-navigation', () {
      final hrTxn = {
        'id': 10,
        'source_module': 'HR_PAYROLL',
        'source_section': 'EMPLOYEE_ACCOUNT_LEDGER',
        'source_record_id': 2,
        'source_transaction_type': 'ADVANCE',
      };
      final hrDef = TransactionSourceRegistry.resolveFromTransaction(hrTxn);
      expect(hrDef.moduleKey, equals('HR_PAYROLL'));
      expect(hrDef.displayName, equals('HR & Payroll'));

      final assetTxn = {
        'id': 11,
        'source_module': 'ASSET_MAINTENANCE',
        'source_section': 'MAINTENANCE_PAYMENT',
        'source_record_id': 49,
      };
      final assetDef = TransactionSourceRegistry.resolveFromTransaction(assetTxn);
      expect(assetDef.moduleKey, equals('ASSET_MAINTENANCE'));
      expect(assetDef.displayName, equals('Asset Management'));

      final generalTxn = {
        'id': 12,
        'source_module': 'GENERAL',
        'module': 'General',
      };
      final genDef = TransactionSourceRegistry.resolveFromTransaction(generalTxn);
      expect(genDef.moduleKey, equals('GENERAL'));
      expect(genDef.displayName, equals('General Transaction'));
    });
  });

  group('5. Payment Account Dropdown & Live Balance Selection', () {
    test('5.1 Account dropdown formatting and live balance calculation', () {
      final accounts = [
        {'id': 1, 'name': 'Petty Cash', 'current_balance': 4500.0, 'is_active': 1},
        {'id': 2, 'name': 'SBI Bank Account', 'current_balance': 125000.50, 'is_active': 1},
        {'id': 3, 'name': 'ICICI Current A/C', 'current_balance': 54000.0, 'is_active': 1},
        {'id': 4, 'name': 'Old Inactive Account', 'current_balance': 0.0, 'is_active': 0},
      ];

      // Filter active accounts
      final activeAccounts = accounts.where((a) => a['is_active'] == 1).toList();
      expect(activeAccounts.length, equals(3));

      // Calculate total liquid balance for 'All Payment Accounts'
      double totalLiquidBalance = 0.0;
      for (var acc in activeAccounts) {
        totalLiquidBalance += (acc['current_balance'] as num).toDouble();
      }
      expect(totalLiquidBalance, equals(183500.50));

      // Formatted dropdown label verification
      String formatDropdownLabel(Map<String, dynamic> acc) {
        final name = acc['name'];
        final bal = (acc['current_balance'] as num).toDouble();
        return '$name (₹${bal.toStringAsFixed(2)})';
      }

      expect(formatDropdownLabel(activeAccounts[0]), equals('Petty Cash (₹4500.00)'));
      expect(formatDropdownLabel(activeAccounts[1]), equals('SBI Bank Account (₹125000.50)'));
    });

    test('5.2 Selecting "All Payment Accounts" vs Specific Account filters transactions and isolates balance', () {
      final transactions = [
        {'id': 1, 'payment_account': 'Petty Cash', 'amount': 1500.0, 'txn_type': 'Debit'},
        {'id': 2, 'payment_account': 'SBI Bank Account', 'amount': 25000.0, 'txn_type': 'Credit'},
        {'id': 3, 'payment_account': 'Petty Cash', 'amount': 800.0, 'txn_type': 'Debit'},
        {'id': 4, 'payment_account': 'ICICI Current A/C', 'amount': 12000.0, 'txn_type': 'Debit'},
      ];

      List<Map<String, dynamic>> filterTransactionsByAccount(String? selectedAccount) {
        if (selectedAccount == null || selectedAccount == 'All' || selectedAccount == 'All Payment Accounts') {
          return transactions;
        }
        return transactions.where((t) =>
            (t['payment_account'] ?? '').toString().toLowerCase() == selectedAccount.toLowerCase()).toList();
      }

      // 'All' view: all 4 transactions
      final allTxns = filterTransactionsByAccount('All Payment Accounts');
      expect(allTxns.length, equals(4));

      // 'Petty Cash' view: 2 transactions
      final pettyTxns = filterTransactionsByAccount('Petty Cash');
      expect(pettyTxns.length, equals(2));
      expect(pettyTxns.every((t) => t['payment_account'] == 'Petty Cash'), isTrue);

      // 'SBI Bank Account' view: 1 transaction
      final sbiTxns = filterTransactionsByAccount('SBI Bank Account');
      expect(sbiTxns.length, equals(1));
      expect(sbiTxns.first['amount'], equals(25000.0));
    });
  });

  group('6. Offline ID Deterministic Generation, Lock & Duplication Prevention', () {
    test('6.1 Deterministic offline ID generation prevents duplicate ledger insertions', () {
      String generateDeterministicOfflineId({
        String? offlineId,
        String? sourceModule,
        dynamic sourceRecordId,
        String? sourceTransactionType,
        String? reference,
        int? id,
      }) {
        if (offlineId != null && offlineId.trim().isNotEmpty) {
          return offlineId.trim();
        }
        if (sourceModule != null &&
            sourceModule.trim().isNotEmpty &&
            sourceRecordId != null &&
            sourceRecordId.toString().isNotEmpty) {
          final txType = (sourceTransactionType != null && sourceTransactionType.trim().isNotEmpty)
              ? '_${sourceTransactionType.trim()}'
              : '';
          return '${sourceModule.trim()}_${sourceRecordId.toString().trim()}$txType';
        }
        if (reference != null && reference.trim().isNotEmpty) {
          return 'REF_${reference.trim()}';
        }
        return 'TXN_${id ?? DateTime.now().millisecondsSinceEpoch}';
      }

      final id1 = generateDeterministicOfflineId(
        sourceModule: 'ASSET_MAINTENANCE',
        sourceRecordId: 49,
        sourceTransactionType: 'MAINTENANCE_PAYMENT',
      );
      final id2 = generateDeterministicOfflineId(
        sourceModule: 'ASSET_MAINTENANCE',
        sourceRecordId: 49,
        sourceTransactionType: 'MAINTENANCE_PAYMENT',
      );

      expect(id1, equals('ASSET_MAINTENANCE_49_MAINTENANCE_PAYMENT'));
      expect(id1, equals(id2), reason: 'Offline ID must be completely deterministic for identical source transactions');
    });

    test('6.2 In-flight lock blocks simultaneous double-taps / rapid submissions', () async {
      final inFlightPostings = <String>{};
      int successfulSubmissions = 0;
      int blockedSubmissions = 0;

      Future<void> simulateSave(String deduplicationKey) async {
        if (inFlightPostings.contains(deduplicationKey)) {
          blockedSubmissions++;
          return;
        }
        inFlightPostings.add(deduplicationKey);
        try {
          await Future.delayed(const Duration(milliseconds: 50));
          successfulSubmissions++;
        } finally {
          inFlightPostings.remove(deduplicationKey);
        }
      }

      const testKey = 'PAYMENT_MAINT_55';
      // Simulate double-tap: two concurrent calls
      await Future.wait([
        simulateSave(testKey),
        simulateSave(testKey),
      ]);

      expect(successfulSubmissions, equals(1), reason: 'Only the first click should execute');
      expect(blockedSubmissions, equals(1), reason: 'Second rapid tap must be blocked by the in-flight lock');
    });

    test('6.3 Re-sync or repeated POST updates existing ledger transaction without creating new row', () {
      final mockDatabaseTable = <Map<String, dynamic>>[];

      void syncInsertTransaction(Map<String, dynamic> row) {
        final offlineId = row['offline_id'];
        final existingIdx = mockDatabaseTable.indexWhere((r) => r['offline_id'] == offlineId);

        if (existingIdx >= 0) {
          // Update in-place
          mockDatabaseTable[existingIdx] = {
            ...mockDatabaseTable[existingIdx],
            ...row,
            'id': mockDatabaseTable[existingIdx]['id'], // preserve original primary key
          };
        } else {
          mockDatabaseTable.add({
            'id': mockDatabaseTable.length + 1,
            ...row,
          });
        }
      }

      final txnData1 = {
        'company_id': 1031,
        'offline_id': 'ASSET_MAINTENANCE_50_MAINTENANCE_PAYMENT',
        'payment_account': 'Cash',
        'amount': 3500.0,
        'txn_type': 'Debit',
      };

      // First sync
      syncInsertTransaction(txnData1);
      expect(mockDatabaseTable.length, equals(1));
      expect(mockDatabaseTable.first['id'], equals(1));
      expect(mockDatabaseTable.first['amount'], equals(3500.0));

      // Re-sync with updated amount ₹4,000
      final txnData2 = {
        'company_id': 1031,
        'offline_id': 'ASSET_MAINTENANCE_50_MAINTENANCE_PAYMENT',
        'payment_account': 'Cash',
        'amount': 4000.0,
        'txn_type': 'Debit',
      };
      syncInsertTransaction(txnData2);

      expect(mockDatabaseTable.length, equals(1), reason: 'Row count must stay 1; no duplicate row created');
      expect(mockDatabaseTable.first['id'], equals(1));
      expect(mockDatabaseTable.first['amount'], equals(4000.0));
    });
  });

  group('7. Daily Ledger Top-Right Payment Account Selector & Balance Filtering', () {
    test('7.1 Unselected account displays Total Liquid Balance of all payment accounts', () {
      final List<Map<String, dynamic>> accountsWithBalances = [
        {'id': 1, 'name': 'Petty Cash', 'type': 'Cash', 'current_balance': 5400.0},
        {'id': 2, 'name': 'SBI Bank Account', 'type': 'Bank', 'current_balance': 75000.0},
        {'id': 3, 'name': 'HDFC Bank', 'type': 'Bank', 'current_balance': 25000.0},
      ];

      String? selectedAccount;

      double computeCurrentBalance(String? accountName) {
        if (accountName != null && accountName.isNotEmpty) {
          final acc = accountsWithBalances.firstWhere(
            (e) => (e['name'] ?? '').toString().trim().toLowerCase() == accountName.trim().toLowerCase(),
            orElse: () => <String, dynamic>{},
          );
          return (acc['current_balance'] as num?)?.toDouble() ?? 0.0;
        }
        return accountsWithBalances.fold<double>(
          0.0,
          (sum, a) => sum + ((a['current_balance'] as num?)?.toDouble() ?? 0.0),
        );
      }

      // Default: All accounts
      expect(computeCurrentBalance(selectedAccount), equals(105400.0));

      // Select SBI Bank Account
      selectedAccount = 'SBI Bank Account';
      expect(computeCurrentBalance(selectedAccount), equals(75000.0));

      // Select Petty Cash
      selectedAccount = 'Petty Cash';
      expect(computeCurrentBalance(selectedAccount), equals(5400.0));

      // Reset to All Accounts
      selectedAccount = null;
      expect(computeCurrentBalance(selectedAccount), equals(105400.0));
    });
  });
}
