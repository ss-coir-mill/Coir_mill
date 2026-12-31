import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'database_helper.dart';
import 'invoice_service.dart';
import 'sync_service.dart';
import 'format_service.dart';

class TransactionService {
  final DatabaseHelper _db = DatabaseHelper();
  static final Set<String> _inFlightPostings = {};

  // Get all active accounts with ground-truth current balances
  // Closing Balance = Opening Balance + Total Posted Income (Credits) - Total Posted Expenses (Debits)
  Future<List<Map<String, dynamic>>> getAccountsWithBalances() async {
    final db = await _db.database;
    final compId = db.companyId;

    try {
      final queryStr = '''
        SELECT a.id,
               a.company_id,
               a.name,
               a.type,
               COALESCE(a.opening_balance, 0) AS opening_balance,
               COALESCE(a.active, 1) AS active,
               a.extra_data,
               COALESCE(a.current_balance, 0) AS stored_current_balance,
               (
                 COALESCE(a.opening_balance, 0) +
                 COALESCE((
                   SELECT SUM(CASE WHEN t.txn_type = 'Credit' THEN t.amount ELSE -t.amount END)
                   FROM transactions t
                   WHERE t.payment_account = a.name
                     AND ${compId != null ? '(t.company_id = ? OR t.company_id IS NULL)' : '(t.company_id = a.company_id OR t.company_id IS NULL)'}
                 ), 0)
               ) AS current_balance
        FROM accounts a
        WHERE ${compId != null ? '(a.company_id = ? OR a.company_id IS NULL)' : '1=1'}
          AND (a.active = 1 OR a.active IS NULL)
        ORDER BY CASE WHEN a.name = 'Petty Cash' THEN 0 ELSE 1 END, a.name ASC
      ''';

      final raw = await db.rawQuery(queryStr, compId != null ? [compId, compId] : []);
      if (raw.isNotEmpty) {
        final adjusted = raw.map((row) {
          final copy = Map<String, dynamic>.from(row);
          if (isCommonOrgAccount(copy)) {
            copy['current_balance'] = (copy['stored_current_balance'] as num?)?.toDouble() ??
                (copy['current_balance'] as num?)?.toDouble() ??
                0.0;
          }
          copy.remove('stored_current_balance');
          return copy;
        }).toList();
        return await _enrichAccountsWithConfig(db, compId, adjusted);
      }
    } catch (e) {
      debugPrint('[TransactionService] Ground truth query note: $e');
    }

    final results = await db.query(
      'accounts',
      where: compId != null ? '(active = 1 OR active IS NULL) AND (company_id = ? OR company_id IS NULL)' : 'active = 1 OR active IS NULL',
      whereArgs: compId != null ? [compId] : null,
      orderBy: "CASE WHEN name = 'Petty Cash' THEN 0 ELSE 1 END, name ASC",
    );
    return await _enrichAccountsWithConfig(db, compId, results);
  }

  /// Merges holder_name / account metadata from Payment Account configurations onto account rows.
  Future<List<Map<String, dynamic>>> _enrichAccountsWithConfig(
    CloudDatabaseExecutor db,
    int? compId,
    List<Map<String, dynamic>> accounts,
  ) async {
    final enriched = accounts.map((a) => Map<String, dynamic>.from(a)).toList();
    try {
      final configs = await db.query(
        'app_configurations',
        where: compId != null
            ? "category = ? AND (company_id = ? OR company_id IS NULL)"
            : "category = ?",
        whereArgs: compId != null ? ['Payment Account', compId] : ['Payment Account'],
      );
      final Map<String, Map<String, dynamic>> metaByName = {};
      for (final c in configs) {
        final key = (c['name'] ?? '').toString().trim().toLowerCase();
        if (key.isEmpty || c['extra_data'] == null) continue;
        try {
          final parsed = jsonDecode(c['extra_data'].toString());
          if (parsed is Map) {
            metaByName[key] = Map<String, dynamic>.from(parsed);
          }
        } catch (_) {}
      }
      for (final acc in enriched) {
        final key = (acc['name'] ?? '').toString().trim().toLowerCase();
        final meta = metaByName[key];
        final accExtra = parseExtraData(acc['extra_data']);
        if (meta != null) {
          final holder = (meta['holder_name'] ?? '').toString().trim();
          if (holder.isNotEmpty) acc['holder_name'] = holder;
          final accType = (meta['account_type'] ?? '').toString().trim();
          if (accType.isNotEmpty && (acc['type'] == null || acc['type'].toString().isEmpty)) {
            acc['type'] = accType;
          }
          for (final k in ['bank_name', 'account_number', 'ifsc', 'branch', 'upi_id']) {
            final v = (meta[k] ?? '').toString().trim();
            if (v.isNotEmpty) acc[k] = v;
          }
        }
        for (final k in ['holder_name', 'bank_name', 'account_number', 'ifsc', 'branch', 'upi_id']) {
          final v = (accExtra[k] ?? '').toString().trim();
          if (v.isNotEmpty && (acc[k] == null || acc[k].toString().trim().isEmpty)) {
            acc[k] = v;
          }
        }
        final resolvedDefault = isAccountDefault(acc) ||
            (accExtra['is_default'] == null &&
                meta != null &&
                (meta['is_default'] == true ||
                    meta['is_default'] == 1 ||
                    meta['is_default']?.toString().toLowerCase() == 'true'));
        acc['is_default'] = resolvedDefault;
        acc['is_common_org'] = isCommonOrgAccount(acc);
        final cKey = getCommonAccountKey(acc);
        if (cKey.isNotEmpty) {
          acc['common_account_key'] = cKey;
        }
      }
      enriched.sort((a, b) {
        final aDef = isAccountDefault(a) ? 0 : 1;
        final bDef = isAccountDefault(b) ? 0 : 1;
        if (aDef != bDef) return aDef.compareTo(bDef);
        final aName = (a['name'] ?? '').toString().trim();
        final bName = (b['name'] ?? '').toString().trim();
        final aPetty = aName.toLowerCase() == 'petty cash' ? 0 : 1;
        final bPetty = bName.toLowerCase() == 'petty cash' ? 0 : 1;
        if (aPetty != bPetty) return aPetty.compareTo(bPetty);
        return aName.toLowerCase().compareTo(bName.toLowerCase());
      });
    } catch (e) {
      debugPrint('[TransactionService] _enrichAccountsWithConfig note: $e');
    }
    return enriched;
  }

  /// Parses an `extra_data` Map or JSON string safely.
  static Map<String, dynamic> parseExtraData(dynamic rawExtra) {
    if (rawExtra == null) return const <String, dynamic>{};
    if (rawExtra is Map) {
      return Map<String, dynamic>.from(rawExtra);
    }
    final text = rawExtra.toString().trim();
    if (text.isEmpty || text == 'null') return const <String, dynamic>{};
    try {
      final decoded = jsonDecode(text);
      if (decoded is Map) {
        return Map<String, dynamic>.from(decoded);
      }
    } catch (_) {}
    return const <String, dynamic>{};
  }

  static bool _isTruthyFlag(dynamic val) {
    return val == true ||
        val == 1 ||
        val?.toString().trim().toLowerCase() == 'true' ||
        val?.toString().trim() == '1';
  }

  static bool _isActiveAccount(Map<String, dynamic> acc) {
    final status = (acc['status'] ?? '').toString().trim().toLowerCase();
    if (status == 'inactive') return false;
    final activeVal = acc['active'];
    if (activeVal == 0 || activeVal == -1 || activeVal == false || activeVal?.toString() == '0') {
      return false;
    }
    return true;
  }

  /// Returns true if an account is explicitly marked as the company's Default Payment Account.
  static bool isAccountDefault(Map<String, dynamic> acc) {
    if (_isTruthyFlag(acc['is_default'])) return true;
    final extra = parseExtraData(acc['extra_data']);
    return _isTruthyFlag(extra['is_default']);
  }

  /// Returns true if an account is shared across all active companies in the same Organization.
  static bool isCommonOrgAccount(Map<String, dynamic> acc) {
    if (_isTruthyFlag(acc['is_common_org'])) return true;
    final extra = parseExtraData(acc['extra_data']);
    return _isTruthyFlag(extra['is_common_org']);
  }

  /// Returns the organization-wide grouping key for a common organization payment account.
  static String getCommonAccountKey(Map<String, dynamic> acc) {
    final direct = (acc['common_account_key'] ?? '').toString().trim();
    if (direct.isNotEmpty) return direct;
    final extra = parseExtraData(acc['extra_data']);
    return (extra['common_account_key'] ?? '').toString().trim();
  }

  /// Returns the active account explicitly marked `is_default: true`, or null if none is set.
  static Map<String, dynamic>? findExplicitDefaultAccount(List<dynamic> accounts) {
    for (final raw in accounts) {
      if (raw is Map) {
        final acc = Map<String, dynamic>.from(raw);
        if (_isActiveAccount(acc) && isAccountDefault(acc)) {
          return acc;
        }
      }
    }
    return null;
  }

  /// Picks the configured Default Payment Account first, then 'Petty Cash', then the first active account.
  static Map<String, dynamic>? pickDefaultAccount(List<dynamic> accounts) {
    final mapped = accounts
        .whereType<Map>()
        .map((raw) => Map<String, dynamic>.from(raw))
        .toList();
    final active = mapped.where(_isActiveAccount).toList();
    if (active.isEmpty) {
      if (mapped.isEmpty) return null;
      return mapped.first;
    }
    final explicit = findExplicitDefaultAccount(active);
    if (explicit != null) return explicit;
    for (final acc in active) {
      if ((acc['name'] ?? '').toString().trim().toLowerCase() == 'petty cash') {
        return acc;
      }
    }
    return active.first;
  }

  /// Formats an account entry consistently as `Account (Holder) • Type (₹Balance)`.
  static String formatAccountLabel(Map<String, dynamic> acc) {
    final name = acc['name']?.toString() ?? 'Account';
    final holder = (acc['holder_name'] ?? '').toString().trim();
    final type = acc['type']?.toString() ?? 'Account';
    final bal = (acc['current_balance'] as num?)?.toDouble() ?? 0.0;
    final prefix = holder.isNotEmpty ? '$name ($holder)' : name;
    return '$prefix • $type (${FormatService.currencySymbol}${bal.toStringAsFixed(2)})';
  }

  // Create or Update a Transaction with strict idempotency and duplicate prevention
  Future<int> saveTransaction({
    int? id,
    int? accountId,
    String? offlineId,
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
    String? remarks,
    String? attachmentPath,
    String? sourceModule,
    String? sourceSection,
    int? sourceRecordId,
    String? sourceTransactionType,
  }) async {
    final db = await _db.database;
    final compId = db.companyId;

    // Construct deterministic posting identifier for duplicate prevention
    final String resolvedOfflineId = offlineId ?? (
      (sourceModule != null && sourceRecordId != null)
        ? '${sourceModule}_${sourceRecordId}_${sourceTransactionType ?? "TXN"}'
        : (reference != null && reference.trim().isNotEmpty
            ? 'REF_${reference.trim()}'
            : 'TXN_${txnDate}_${amount}_${paymentAccount}_${DateTime.now().millisecondsSinceEpoch}')
    );

    // In-flight operation lock: prevents rapid double-tapping from dispatching concurrent duplicates
    if (_inFlightPostings.contains(resolvedOfflineId)) {
      await Future.delayed(const Duration(milliseconds: 300));
      final existing = await getTransactionByOfflineId(resolvedOfflineId);
      if (existing != null) return existing['id'] as int;
    }
    _inFlightPostings.add(resolvedOfflineId);

    try {
      // Look up or verify account_id and paymentAccount
      int? resolvedAccountId = accountId;
      String resolvedPaymentAccount = paymentAccount;

      if (resolvedAccountId != null) {
        final accQuery = await db.query(
          'accounts',
          where: compId != null ? 'id = ? AND (company_id = ? OR company_id IS NULL)' : 'id = ?',
          whereArgs: compId != null ? [resolvedAccountId, compId] : [resolvedAccountId],
          limit: 1,
        );
        if (accQuery.isNotEmpty) {
          resolvedPaymentAccount = accQuery.first['name']?.toString() ?? paymentAccount;
        }
      } else if (paymentAccount.isNotEmpty) {
        final accQuery = await db.query(
          'accounts',
          where: compId != null ? 'name = ? AND (company_id = ? OR company_id IS NULL)' : 'name = ?',
          whereArgs: compId != null ? [paymentAccount, compId] : [paymentAccount],
          orderBy: compId != null ? 'CASE WHEN company_id = $compId THEN 0 ELSE 1 END' : 'id ASC',
          limit: 1,
        );
        if (accQuery.isNotEmpty) {
          resolvedAccountId = accQuery.first['id'] as int;
        } else {
          resolvedAccountId = await db.insert('accounts', {
            'company_id': compId,
            'name': paymentAccount,
            'type': paymentAccount.toLowerCase().contains('bank') ? 'Bank' : 'Cash',
            'is_dirty': 1,
            'created_at': DateTime.now().toIso8601String()
          });
        }
      }

      int? finalId = id;
      String? oldPaymentAccount;

      // 1. Check existing by offlineId
      if (finalId == null) {
        final existingByOff = await getTransactionByOfflineId(resolvedOfflineId);
        if (existingByOff != null) {
          finalId = existingByOff['id'] as int;
          oldPaymentAccount = existingByOff['payment_account']?.toString();
        }
      }

      // 2. Check existing by source definition
      if (finalId == null && sourceModule != null && sourceRecordId != null) {
        final existing = await getTransactionBySource(sourceModule, sourceRecordId, sourceTransactionType);
        if (existing != null) {
          finalId = existing['id'] as int;
          oldPaymentAccount = existing['payment_account']?.toString();
        }
      } else if (finalId != null) {
        final existing = await db.query('transactions', where: 'id = ?', whereArgs: [finalId], limit: 1);
        if (existing.isNotEmpty) {
          oldPaymentAccount = existing.first['payment_account']?.toString();
        }
      }

      // If amount is 0 and record exists, delete to avoid invalid 0-deduction transactions
      if (amount <= 0 && finalId != null) {
        await deleteTransaction(finalId);
        return finalId;
      } else if (amount <= 0) {
        return 0;
      }

      final data = {
        'company_id': compId ?? db.companyId,
        'offline_id': resolvedOfflineId,
        'txn_date': txnDate,
        'txn_type': txnType,
        'module': module,
        'category': category,
        'subcategory': subcategory,
        'detail': detail,
        'amount': amount,
        'payment_account': resolvedPaymentAccount,
        'account_id': resolvedAccountId,
        'related_record_id': relatedRecordId,
        'reference': reference,
        'description': description,
        if (remarks != null) 'remarks': remarks.trim().isNotEmpty ? remarks.trim() : null,
        'attachment_path': attachmentPath,
        'source_module': sourceModule,
        'source_section': sourceSection,
        'source_record_id': sourceRecordId,
        'source_transaction_type': sourceTransactionType,
        'is_dirty': 1,
        'updated_at': DateTime.now().toIso8601String(),
      };

      int newId;
      if (finalId == null) {
        data['created_at'] = DateTime.now().toIso8601String();
        newId = await db.insert('transactions', data);
      } else {
        final remoteUpdated = await db.updateLedgerTransaction(finalId, data);
        if (remoteUpdated != null) {
          InvoiceService.gstInvoiceUpdateNotifier.value++;
          return finalId;
        }
        await db.update('transactions', data, where: 'id = ?', whereArgs: [finalId]);
        newId = finalId;
        if (sourceModule == 'GST_INVOICE' && sourceRecordId != null) {
          await _syncGstInvoicePaymentFromLedger(db, sourceRecordId, amount);
        }
      }

      await recalculatePaymentAccountBalance(resolvedPaymentAccount, resolvedAccountId);
      if (oldPaymentAccount != null && oldPaymentAccount != resolvedPaymentAccount) {
        await recalculatePaymentAccountBalance(oldPaymentAccount);
      }
      SyncService.triggerAutoSync(debounceSeconds: 2);
      return newId;
    } finally {
      _inFlightPostings.remove(resolvedOfflineId);
    }
  }

  // Find a transaction by its stable offline/idempotency key
  Future<Map<String, dynamic>?> getTransactionByOfflineId(String offlineId) async {
    if (offlineId.isEmpty) return null;
    final db = await _db.database;
    final compId = db.companyId;
    final results = await db.query(
      'transactions',
      where: compId != null
          ? 'offline_id = ? AND (company_id = ? OR company_id IS NULL)'
          : 'offline_id = ?',
      whereArgs: compId != null ? [offlineId, compId] : [offlineId],
      limit: 1,
    );
    if (results.isNotEmpty) return results.first;
    return null;
  }

  // Find a transaction by module and related ID (to prevent duplicates)
  Future<Map<String, dynamic>?> getTransactionBySource(String sourceModule, int sourceRecordId, [String? sourceTransactionType]) async {
    final db = await _db.database;
    final compId = db.companyId;
    if (sourceTransactionType != null && sourceTransactionType.isNotEmpty) {
      final results = await db.query(
        'transactions',
        where: compId != null
            ? 'source_module = ? AND source_record_id = ? AND source_transaction_type = ? AND (company_id = ? OR company_id IS NULL)'
            : 'source_module = ? AND source_record_id = ? AND source_transaction_type = ?',
        whereArgs: compId != null
            ? [sourceModule, sourceRecordId, sourceTransactionType, compId]
            : [sourceModule, sourceRecordId, sourceTransactionType],
        limit: 1,
      );
      if (results.isNotEmpty) return results.first;
    }
    final results = await db.query(
      'transactions',
      where: compId != null
          ? 'source_module = ? AND source_record_id = ? AND (company_id = ? OR company_id IS NULL)'
          : 'source_module = ? AND source_record_id = ?',
      whereArgs: compId != null
          ? [sourceModule, sourceRecordId, compId]
          : [sourceModule, sourceRecordId],
      limit: 1,
    );
    if (results.isNotEmpty) return results.first;
    return null;
  }

  // Find a transaction by module and related ID (to prevent duplicates)
  Future<Map<String, dynamic>?> getTransactionByRelatedRecord(String module, int relatedRecordId) async {
    final db = await _db.database;
    final compId = db.companyId;
    final results = await db.query(
      'transactions',
      where: compId != null
          ? 'module = ? AND related_record_id = ? AND (company_id = ? OR company_id IS NULL)'
          : 'module = ? AND related_record_id = ?',
      whereArgs: compId != null
          ? [module, relatedRecordId, compId]
          : [module, relatedRecordId],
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
    final compId = db.companyId;
    String where = compId != null ? '(t.company_id = ? OR t.company_id IS NULL)' : '1=1';
    List<dynamic> whereArgs = compId != null ? [compId] : [];

    if (fromDate != null && fromDate.isNotEmpty) {
      where += ' AND SUBSTR(t.txn_date, 1, 10) >= ?';
      whereArgs.add(fromDate);
    }
    if (toDate != null && toDate.isNotEmpty) {
      where += ' AND SUBSTR(t.txn_date, 1, 10) <= ?';
      whereArgs.add(toDate);
    }
    if (paymentAccount != null && paymentAccount.isNotEmpty) {
      where += ' AND t.payment_account = ?';
      whereArgs.add(paymentAccount);
    }
    if (module != null && module.isNotEmpty) {
      final m = module.trim().toLowerCase();
      if (m == 'asset' || m == 'asset management' || m == 'assets' || m == 'universal asset' || m == 'asset maintenance') {
        where += " AND (t.module IN ('Asset', 'Asset Management', 'ASSETS', 'Universal Asset', 'Asset Maintenance') OR t.source_module IN ('Asset', 'ASSET', 'ASSET_MAINTENANCE'))";
      } else if (m == 'hr' || m == 'hr & payroll' || m == 'payroll' || m == 'hr_payroll') {
        where += " AND (t.module IN ('HR', 'HR & Payroll', 'Payroll', 'HR_PAYROLL') OR t.source_module IN ('HR', 'HR_PAYROLL', 'PAYROLL'))";
      } else if (m == 'sales' || m == 'sales & billing' || m == 'billing' || m == 'sales_billing') {
        where += " AND (t.module IN ('Sales', 'Sales & Billing', 'Billing', 'SALES') OR t.source_module IN ('Sales', 'SALES', 'SALES_BILLING'))";
      } else if (m == 'purchase') {
        where += " AND (t.module IN ('Purchase', 'PURCHASE') OR t.source_module IN ('Purchase', 'PURCHASE', 'PURCHASE_INVOICE'))";
      } else if (m == 'vehicle' || m == 'vehicle management') {
        where += " AND (t.module IN ('Vehicle', 'Vehicle Management', 'VEHICLE') OR t.source_module IN ('Vehicle', 'VEHICLE'))";
      } else if (m == 'general' || m == 'general transaction') {
        where += " AND (t.module IN ('General', 'General Transaction', 'GENERAL') OR t.source_module IN ('General', 'GENERAL'))";
      } else if (m == 'inter-company transfer' || m == 'intercompany_transfer' || m == 'transaction between companies' || m == 'intercompany') {
        where += " AND (t.module IN ('Inter-Company Transfer', 'Transaction Between Companies', 'INTERCOMPANY_TRANSFER') OR t.source_module = 'INTERCOMPANY_TRANSFER')";
      } else if (m == 'factory machine' || m == 'machine' || m == 'factory') {
        where += " AND (t.module IN ('Factory Machine', 'Machine', 'Factory'))";
      } else {
        where += ' AND (t.module = ? OR t.source_module = ?)';
        whereArgs.addAll([module, module]);
      }
    }
    if (txnType != null && txnType.isNotEmpty) {
      where += ' AND t.txn_type = ?';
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
                   AND ${compId != null ? '(t2.company_id = ? OR t2.company_id IS NULL)' : '1=1'}
                   AND (t2.txn_date < t.txn_date OR (t2.txn_date = t.txn_date AND t2.id <= t.id))
               )
             ) AS balance_after
      FROM transactions t
      LEFT JOIN accounts a ON (a.name = t.payment_account AND ${compId != null ? '(a.company_id = ? OR a.company_id IS NULL)' : '1=1'})
      WHERE $where
      ORDER BY t.txn_date DESC, t.id DESC
    ''';

    final prefixArgs = compId != null ? [compId, compId] : [];
    return await db.rawQuery(queryStr, [...prefixArgs, ...whereArgs]);
  }

  Future<void> _syncGstInvoicePaymentFromLedger(
    dynamic db,
    int gstInvoiceId,
    double newPaidAmount,
  ) async {
    final gstRows = await db.query('gst_invoices', where: 'id = ?', whereArgs: [gstInvoiceId], limit: 1);
    if (gstRows.isEmpty) return;

    final gst = gstRows.first;
    final gTotal = (gst['grand_total'] as num?)?.toDouble() ?? 0.0;
    final disc = (gst['discount'] as num?)?.toDouble() ?? 0.0;

    final int? saleId = gst['sale_id'] is int
        ? gst['sale_id'] as int
        : int.tryParse(gst['sale_id']?.toString() ?? '');

    double otherPaid = 0.0;
    if (saleId != null) {
      final invSvc = InvoiceService();
      final prev = await invSvc.getCumulativePreviousPayments(
        saleId,
        excludeInvoiceId: gstInvoiceId,
      );
      otherPaid = (prev['previousPaid'] as num?)?.toDouble() ?? 0.0;
    }

    final cumulativePaid = otherPaid + newPaidAmount;
    final newBal = (gTotal - cumulativePaid - disc).clamp(0.0, double.infinity);
    final newStatus = (newBal <= 0.01 && gTotal > 0)
        ? 'Paid'
        : (cumulativePaid > 0.01 ? 'Partial' : 'Unpaid');

    await db.update(
      'gst_invoices',
      {'paid_amount': newPaidAmount, 'balance_amount': newBal, 'status': newStatus},
      where: 'id = ?',
      whereArgs: [gstInvoiceId],
    );

    if (saleId != null) {
      await InvoiceService().syncSaleOrderFromGstInvoices(
        saleId,
        fallbackGrandTotal: gTotal,
      );
    }
    InvoiceService.gstInvoiceUpdateNotifier.value++;
  }

  // Delete transaction (cascades server-side to HR Payroll, Employee Advances, Purchases, Sales & Asset Maintenance)
  Future<void> deleteTransaction(int id) async {
    final db = await _db.database;
    final remoteRes = await db.deleteLedgerTransaction(id);
    if (remoteRes != null) {
      InvoiceService.gstInvoiceUpdateNotifier.value++;
      return;
    }

    final txn = await db.query('transactions', where: 'id = ?', whereArgs: [id], limit: 1);
    if (txn.isNotEmpty) {
      final row = txn.first;
      final account = row['payment_account'] as String?;
      final srcModule = row['source_module']?.toString();
      final srcId = row['source_record_id'] as int?;
      await _db.delete('transactions', id);
      if (account != null) {
        await recalculatePaymentAccountBalance(account);
      }

      // Sync deletion back to GST Invoice & Sales Order
      if (srcModule == 'GST_INVOICE' && srcId != null) {
        await _syncGstInvoicePaymentFromLedger(db, srcId, 0.0);
      } else if (srcModule == 'SALES' && srcId != null) {
        await db.update('invoices', {'paid_amount': 0.0, 'payment_status': 'Unpaid'}, where: 'id = ?', whereArgs: [srcId]);
      }

      SyncService.notifyDataChanged();
      InvoiceService.gstInvoiceUpdateNotifier.value++;
    }
  }

  /// Deletes all Daily Ledger transactions linked to an originating record and recalculates affected balances.
  Future<void> deleteTransactionsForRecord({
    List<String> sourceModules = const [],
    List<String> modules = const [],
    required int recordId,
  }) async {
    final db = await _db.database;
    final compId = db.companyId;
    final Set<int> txnIds = {};

    Future<void> collect(String where, List<Object?> args) async {
      final rows = await db.query(
        'transactions',
        columns: ['id'],
        where: compId != null ? '$where AND (company_id = ? OR company_id IS NULL)' : where,
        whereArgs: compId != null ? [...args, compId] : args,
      );
      for (final row in rows) {
        final rawId = row['id'];
        final tid = rawId is int ? rawId : int.tryParse(rawId?.toString() ?? '');
        if (tid != null && tid > 0) txnIds.add(tid);
      }
    }

    for (final srcMod in sourceModules) {
      await collect('source_module = ? AND source_record_id = ?', [srcMod, recordId]);
    }
    for (final mod in modules) {
      await collect('module = ? AND related_record_id = ?', [mod, recordId]);
    }

    for (final tid in txnIds) {
      await deleteTransaction(tid);
    }
  }

  /// Reverses an existing transaction by marking the original as reversed and creating
  /// an offsetting balancing transaction, strictly preserving financial audit history.
  Future<int?> reverseTransaction({
    required int transactionId,
    required String reason,
    String? reversedBy,
  }) async {
    final db = await _db.database;
    final txns = await db.query('transactions', where: 'id = ?', whereArgs: [transactionId], limit: 1);
    if (txns.isEmpty) return null;
    final original = txns.first;

    final originalDesc = original['description']?.toString() ?? '';
    if (originalDesc.contains('[REVERSED]')) {
      throw Exception('Transaction #${original['id']} has already been reversed.');
    }

    final origType = original['txn_type']?.toString() ?? 'Debit';
    final reversalType = origType == 'Debit' ? 'Credit' : 'Debit';
    final amount = (original['amount'] as num?)?.toDouble() ?? 0.0;
    final account = original['payment_account']?.toString() ?? 'Cash';
    final dateStr = DateFormat('yyyy-MM-dd').format(DateTime.now());

    // 1. Mark original transaction description as reversed
    final auditSuffix = ' [REVERSED: $reason${reversedBy != null ? " by $reversedBy" : ""}]';
    await db.update(
      'transactions',
      {
        'description': '$originalDesc$auditSuffix',
        'is_dirty': 1,
        'updated_at': DateTime.now().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [transactionId],
    );

    // 2. Insert offsetting reversal record into transactions table
    final reversalData = <String, dynamic>{
      'company_id': db.companyId,
      'txn_date': dateStr,
      'txn_type': reversalType,
      'module': original['module'] ?? 'General',
      'category': 'Reversal / Correction',
      'subcategory': original['category']?.toString(),
      'detail': 'Reversal of Txn #${original['id']}: $reason',
      'amount': amount,
      'payment_account': account,
      'account_id': original['account_id'],
      'related_record_id': original['related_record_id'],
      'reference': 'REV-${original['id']}',
      'description': 'Offsetting reversal of Transaction #${original['id']} ($reason)',
      'source_module': original['source_module'] ?? 'GENERAL',
      'source_section': 'REVERSAL',
      'source_record_id': original['id'],
      'source_transaction_type': 'Reversal',
      'is_dirty': 1,
      'created_at': DateTime.now().toIso8601String(),
      'updated_at': DateTime.now().toIso8601String(),
    };

    final revId = await db.insert('transactions', reversalData);
    await recalculatePaymentAccountBalance(account);
    SyncService.triggerAutoSync(debounceSeconds: 2);
    return revId;
  }

  Future<void> recalculatePaymentAccountBalance(String accountName, [int? accountId]) async {
    if (accountName.isEmpty && accountId == null) return;
    
    final db = await _db.database;
    final compId = db.companyId;
    
    // Get account by ID if provided, otherwise by name
    List<Map<String, dynamic>> accounts;
    if (accountId != null) {
      accounts = await db.query(
        'accounts',
        where: compId != null ? 'id = ? AND (company_id = ? OR company_id IS NULL)' : 'id = ?',
        whereArgs: compId != null ? [accountId, compId] : [accountId],
        limit: 1,
      );
    } else {
      accounts = await db.query(
        'accounts',
        where: compId != null
            ? 'name = ? AND (active >= 0 OR active IS NULL) AND (company_id = ? OR company_id IS NULL)'
            : 'name = ? AND (active >= 0 OR active IS NULL)',
        whereArgs: compId != null ? [accountName, compId] : [accountName],
        orderBy: compId != null ? 'CASE WHEN company_id = $compId THEN 0 ELSE 1 END' : 'id ASC',
        limit: 1,
      );
    }
    if (accounts.isEmpty) return;

    final acc = accounts.first;
    // Common organization accounts aggregate transactions across ALL companies in the org;
    // the backend maintains their authoritative org-wide current_balance so client must not
    // overwrite it with a single-company sum.
    if (isCommonOrgAccount(acc)) return;

    final targetName = acc['name']?.toString() ?? accountName;
    final openingBalance = (acc['opening_balance'] as num?)?.toDouble() ?? 0.0;

    // Sum all transactions for this payment account within this company scope
    final txns = await db.query(
      'transactions',
      where: compId != null ? 'payment_account = ? AND (company_id = ? OR company_id IS NULL)' : 'payment_account = ?',
      whereArgs: compId != null ? [targetName, compId] : [targetName],
    );
    double totalCredit = 0.0;
    double totalDebit = 0.0;

    for (var txn in txns) {
      final amt = (txn['amount'] as num?)?.toDouble() ?? 0.0;
      if (txn['txn_type'] == 'Credit') {
        totalCredit += amt;
      } else if (txn['txn_type'] == 'Debit') {
        totalDebit += amt;
      }
    }

    final newBalance = double.parse((openingBalance + totalCredit - totalDebit).toStringAsFixed(2));
    
    await db.update(
      'accounts',
      {'current_balance': newBalance, 'updated_at': DateTime.now().toIso8601String(), 'is_dirty': 1},
      where: 'id = ?',
      whereArgs: [acc['id']]
    );
  }

  // Get aggregated financial report data
  Future<Map<String, dynamic>> getFinancialReportData({String? fromDate, String? toDate}) async {
    final db = await _db.database;
    final compId = db.companyId;
    String where = compId != null ? '(company_id = ? OR company_id IS NULL)' : '1=1';
    List<dynamic> whereArgs = compId != null ? [compId] : [];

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
      String module = txn['module'] as String? ?? 'Unknown';

      // Normalize module aliases
      if (module == 'Machine' || module == 'Factory') {
        module = 'Factory Machine';
      } else if (module == 'ASSETS' || module == 'Universal Asset' || module == 'Asset Maintenance') {
        module = 'Asset';
      }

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

  static String _normalizeLedgerDateKey(dynamic raw) {
    final s = (raw ?? '').toString().trim();
    if (s.isEmpty) return '';
    if (s.length >= 10 && RegExp(r'^\d{4}-\d{2}-\d{2}').hasMatch(s)) {
      return s.substring(0, 10);
    }
    final dmy = RegExp(r'^(\d{1,2})[/-](\d{1,2})[/-](\d{4})').firstMatch(s);
    if (dmy != null) {
      return '${dmy.group(3)}-${dmy.group(2)!.padLeft(2, '0')}-${dmy.group(1)!.padLeft(2, '0')}';
    }
    return s.split('T').first.split(' ').first;
  }

  /// Deterministic offline/local calculation of the account balance immediately before
  /// the specified transaction date & id (never counts `excludeTxnId` twice).
  Future<double> calculateBalanceBeforeTransaction({
    int? accountId,
    required String accountName,
    required String txnDate,
    int? excludeTxnId,
    String? excludeCreatedAt,
    List<Map<String, dynamic>>? cachedAccounts,
    List<Map<String, dynamic>>? cachedTransactions,
  }) async {
    final cleanAcc = accountName.trim().toLowerCase();
    double openingBal = 0.0;

    if (cachedAccounts != null) {
      final matched = cachedAccounts.cast<Map<String, dynamic>?>().firstWhere(
            (a) =>
                (accountId != null && (a?['id'] is num && (a!['id'] as num).toInt() == accountId)) ||
                ((a?['name'] ?? '').toString().trim().toLowerCase() == cleanAcc),
            orElse: () => null,
          );
      if (matched != null) {
        openingBal = (matched['opening_balance'] as num?)?.toDouble() ??
            (double.tryParse('${matched['opening_balance'] ?? 0}') ?? 0.0);
      }
    }

    List<Map<String, dynamic>> txns;
    if (cachedTransactions != null) {
      txns = cachedTransactions
          .where((t) => (t['payment_account'] ?? '').toString().trim().toLowerCase() == cleanAcc)
          .map((t) => Map<String, dynamic>.from(t))
          .toList();
    } else {
      final db = await _db.database;
      final compId = db.companyId;
      if (cachedAccounts == null) {
        final accRows = await db.query(
          'accounts',
          where: compId != null ? '(company_id = ? OR company_id IS NULL)' : null,
          whereArgs: compId != null ? [compId] : null,
        );
        final matched = accRows.cast<Map<String, dynamic>?>().firstWhere(
              (a) =>
                  (accountId != null && (a?['id'] is num && (a!['id'] as num).toInt() == accountId)) ||
                  ((a?['name'] ?? '').toString().trim().toLowerCase() == cleanAcc),
              orElse: () => null,
            );
        if (matched != null) {
          openingBal = (matched['opening_balance'] as num?)?.toDouble() ??
              (double.tryParse('${matched['opening_balance'] ?? 0}') ?? 0.0);
        }
      }
      final rows = await db.query(
        'transactions',
        where: compId != null ? '(company_id = ? OR company_id IS NULL)' : null,
        whereArgs: compId != null ? [compId] : null,
      );
      txns = rows
          .where((t) => (t['payment_account'] ?? '').toString().trim().toLowerCase() == cleanAcc)
          .map((t) => Map<String, dynamic>.from(t))
          .toList();
    }

    txns.sort((a, b) {
      final dA = _normalizeLedgerDateKey(a['txn_date'] ?? a['created_at']);
      final dB = _normalizeLedgerDateKey(b['txn_date'] ?? b['created_at']);
      final cmpD = dA.compareTo(dB);
      if (cmpD != 0) return cmpD;
      final tsA = (a['created_at'] ?? '').toString();
      final tsB = (b['created_at'] ?? '').toString();
      final cmpT = tsA.compareTo(tsB);
      if (cmpT != 0) return cmpT;
      final idA = (a['id'] as num?)?.toInt() ?? 0;
      final idB = (b['id'] as num?)?.toInt() ?? 0;
      return idA.compareTo(idB);
    });

    final targetDateKey = _normalizeLedgerDateKey(txnDate);
    final targetTs = (excludeCreatedAt ?? '').toString();
    double running = openingBal;

    for (final tx in txns) {
      final txId = (tx['id'] as num?)?.toInt();
      if (excludeTxnId != null && txId == excludeTxnId) continue;

      final ds = _normalizeLedgerDateKey(tx['txn_date'] ?? tx['created_at']);
      final ts = (tx['created_at'] ?? '').toString();

      if (excludeTxnId != null) {
        final cmpD = ds.compareTo(targetDateKey);
        if (cmpD > 0) break;
        if (cmpD == 0) {
          final cmpT = ts.compareTo(targetTs);
          if (cmpT > 0 || (cmpT == 0 && (txId ?? 0) >= excludeTxnId)) {
            continue;
          }
        }
      } else {
        if (ds.compareTo(targetDateKey) > 0) break;
      }

      final amt = (tx['amount'] as num?)?.toDouble() ??
          (double.tryParse('${tx['amount'] ?? 0}') ?? 0.0);
      final isCredit = (tx['txn_type'] ?? '').toString().trim().toLowerCase() == 'credit';
      running += isCredit ? amt : -amt;
    }

    return double.parse(running.toStringAsFixed(2));
  }
}
