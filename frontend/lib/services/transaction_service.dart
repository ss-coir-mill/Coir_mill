import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'database_helper.dart';


class TransactionService {
  final DatabaseHelper _db = DatabaseHelper();

  // Create or Update a Transaction
  Future<int> saveTransaction({
    int? id,
    required String txnDate,
    required String txnType, // 'Debit' or 'Credit'
    required String module,
    required String category,
    String? subcategory,
    String? detail,
    required double amount,
    required String paymentAccount,
    int? relatedRecordId,
    String? reference,
    String? description,
    String? attachmentPath,
    String? sourceModule,
    String? sourceSection,
    int? sourceRecordId,
    String? sourceTransactionType,
  }) async {
    final data = {
      'txn_date': txnDate,
      'txn_type': txnType,
      'module': module,
      'category': category,
      'subcategory': subcategory,
      'detail': detail,
      'amount': amount,
      'payment_account': paymentAccount,
      'related_record_id': relatedRecordId,
      'reference': reference,
      'description': description,
      'attachment_path': attachmentPath,
      'source_module': sourceModule,
      'source_section': sourceSection,
      'source_record_id': sourceRecordId,
      'source_transaction_type': sourceTransactionType,
      'updated_at': DateTime.now().toIso8601String(),
    };

    final db = await _db.database;

    // Phase 1 Backward Compatibility: 
    // Look up or create the account_id based on the string paymentAccount
    int? accountId;
    if (paymentAccount.isNotEmpty) {
      final accQuery = await db.query('accounts', where: 'name = ?', whereArgs: [paymentAccount], limit: 1);
      if (accQuery.isNotEmpty) {
        accountId = accQuery.first['id'] as int;
      } else {
        accountId = await db.insert('accounts', {
          'name': paymentAccount,
          'type': paymentAccount.toLowerCase().contains('bank') ? 'Bank' : 'Cash',
          'created_at': DateTime.now().toIso8601String()
        });
      }
    }
    
    data['account_id'] = accountId;

    int? finalId = id;
    if (finalId == null && sourceModule != null && sourceRecordId != null && sourceTransactionType != null) {
      final existing = await getTransactionBySource(sourceModule, sourceRecordId, sourceTransactionType);
      if (existing != null) {
        finalId = existing['id'] as int;
      }
    }

    int newId;
    if (finalId == null) {
      data['created_at'] = DateTime.now().toIso8601String();
      newId = await db.insert('transactions', data);
    } else {
      await db.update('transactions', data, where: 'id = ?', whereArgs: [finalId]);
      newId = finalId;
    }
    
    await recalculatePaymentAccountBalance(paymentAccount);
    return newId;
  }

  // Find a transaction by module and related ID (to prevent duplicates)
  Future<Map<String, dynamic>?> getTransactionBySource(String sourceModule, int sourceRecordId, String sourceTransactionType) async {
    final db = await _db.database;
    final results = await db.query(
      'transactions',
      where: 'source_module = ? AND source_record_id = ? AND source_transaction_type = ?',
      whereArgs: [sourceModule, sourceRecordId, sourceTransactionType],
      limit: 1,
    );
    if (results.isNotEmpty) return results.first;
    return null;
  }

  // Find a transaction by module and related ID (to prevent duplicates)
  Future<Map<String, dynamic>?> getTransactionByRelatedRecord(String module, int relatedRecordId) async {
    final db = await _db.database;
    final results = await db.query(
      'transactions',
      where: 'module = ? AND related_record_id = ?',
      whereArgs: [module, relatedRecordId],
      limit: 1,
    );
    if (results.isNotEmpty) return results.first;
    return null;
  }

  // Get all transactions
  Future<List<Map<String, dynamic>>> getTransactions({
    String? fromDate,
    String? toDate,
    String? paymentAccount,
    String? module,
    String? txnType,
  }) async {
    final db = await _db.database;
    String where = '1=1';
    List<dynamic> whereArgs = [];

    if (fromDate != null && fromDate.isNotEmpty) {
      where += ' AND txn_date >= ?';
      whereArgs.add(fromDate);
    }
    if (toDate != null && toDate.isNotEmpty) {
      where += ' AND txn_date <= ?';
      whereArgs.add(toDate);
    }
    if (paymentAccount != null && paymentAccount.isNotEmpty) {
      where += ' AND payment_account = ?';
      whereArgs.add(paymentAccount);
    }
    if (module != null && module.isNotEmpty) {
      where += ' AND module = ?';
      whereArgs.add(module);
    }
    if (txnType != null && txnType.isNotEmpty) {
      where += ' AND txn_type = ?';
      whereArgs.add(txnType);
    }

    final queryStr = '''
      SELECT t.*, 
             a.type AS payment_account_type,
             (
               COALESCE(a.opening_balance, 0) + 
               (
                 SELECT COALESCE(SUM(CASE WHEN t2.txn_type = 'Credit' THEN t2.amount ELSE -t2.amount END), 0)
                 FROM transactions t2 
                 WHERE t2.payment_account = t.payment_account 
                   AND (t2.txn_date < t.txn_date OR (t2.txn_date = t.txn_date AND t2.id <= t.id))
               )
             ) AS balance_after
      FROM transactions t
      LEFT JOIN accounts a ON a.name = t.payment_account
      WHERE $where
      ORDER BY t.txn_date DESC, t.id DESC
    ''';

    return await db.rawQuery(queryStr, whereArgs);
  }

  // Delete transaction
  Future<void> deleteTransaction(int id) async {
    final db = await _db.database;
    final txn = await db.query('transactions', where: 'id = ?', whereArgs: [id], limit: 1);
    if (txn.isNotEmpty) {
      final account = txn.first['payment_account'] as String?;
      await db.delete('transactions', where: 'id = ?', whereArgs: [id]);
      if (account != null) {
        await recalculatePaymentAccountBalance(account);
      }
    }
  }

  Future<void> recalculatePaymentAccountBalance(String accountName) async {
    if (accountName.isEmpty) return;
    
    final db = await _db.database;
    
    // Get account
    final accounts = await db.query('accounts', where: 'name = ?', whereArgs: [accountName], limit: 1);
    if (accounts.isEmpty) return;
    
    final acc = accounts.first;
    final openingBalance = (acc['opening_balance'] as num?)?.toDouble() ?? 0.0;
    
    // Sum all transactions
    final txns = await db.query('transactions', where: 'account_id = ? OR payment_account = ?', whereArgs: [acc['id'], accountName]);
    double totalCredit = 0.0;
    double totalDebit = 0.0;
    
    for (var txn in txns) {
      final amt = (txn['amount'] as num?)?.toDouble() ?? 0.0;
      if (txn['txn_type'] == 'Credit') totalCredit += amt;
      else if (txn['txn_type'] == 'Debit') totalDebit += amt;
    }
    
    final newBalance = openingBalance + totalCredit - totalDebit;
    
    await db.update(
      'accounts',
      {'current_balance': newBalance, 'updated_at': DateTime.now().toIso8601String()},
      where: 'id = ?',
      whereArgs: [acc['id']]
    );
  }

  // Get aggregated financial report data
  Future<Map<String, dynamic>> getFinancialReportData({String? fromDate, String? toDate}) async {
    final db = await _db.database;
    String where = '1=1';
    List<dynamic> whereArgs = [];

    if (fromDate != null && fromDate.isNotEmpty) {
      where += ' AND txn_date >= ?';
      whereArgs.add(fromDate);
    }
    if (toDate != null && toDate.isNotEmpty) {
      where += ' AND txn_date <= ?';
      whereArgs.add(toDate);
    }

    final txns = await db.query('transactions', where: where, whereArgs: whereArgs);

    double totalIncome = 0;
    double totalExpense = 0;
    final Map<String, double> incomeByModule = {};
    final Map<String, double> expenseByModule = {};

    for (var txn in txns) {
      final amount = (txn['amount'] as num?)?.toDouble() ?? 0.0;
      final type = txn['txn_type'] as String?;
      final module = txn['module'] as String? ?? 'Unknown';

      if (type == 'Credit') {
        totalIncome += amount;
        incomeByModule[module] = (incomeByModule[module] ?? 0) + amount;
      } else if (type == 'Debit') {
        totalExpense += amount;
        expenseByModule[module] = (expenseByModule[module] ?? 0) + amount;
      }
    }

    return {
      'total_income': totalIncome,
      'total_expense': totalExpense,
      'net_balance': totalIncome - totalExpense,
      'income_by_module': incomeByModule,
      'expense_by_module': expenseByModule,
    };
  }
}
