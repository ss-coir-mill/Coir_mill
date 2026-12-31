import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'database_helper.dart';
import 'sync_service.dart';
import 'calculation_service.dart';
import 'transaction_service.dart';
import 'format_service.dart';

class InvoiceService {
  final DatabaseHelper _db = DatabaseHelper();
  static final ValueNotifier<int> gstInvoiceUpdateNotifier = ValueNotifier<int>(
    0,
  );
  static bool _gstInvoiceColumnsVerified = false;
  static final Map<int, DateTime> _lastCustomerSyncAt = {};

  // ── Invoice Number ──────────────────────────────────────────────────────────
  Future<String> generateInvoiceNo() async {
    final db = await _db.database;
    final now = DateTime.now();
    final yymm =
        '${now.year.toString().substring(2)}${now.month.toString().padLeft(2, '0')}';
    final prefix = 'INV/$yymm/';
    final compId = db.companyId;

    final result = compId != null
        ? await db.rawQuery(
            'SELECT invoice_no FROM gst_invoices WHERE (company_id = ? OR company_id IS NULL) AND invoice_no LIKE ?',
            [compId, '$prefix%'],
          )
        : await db.rawQuery(
            'SELECT invoice_no FROM gst_invoices WHERE invoice_no LIKE ?',
            ['$prefix%'],
          );

    int maxSeq = 0;
    for (var r in result) {
      final no = (r['invoice_no'] as String? ?? '').trim();
      final parts = no.split('/');
      if (parts.isNotEmpty) {
        final seq = int.tryParse(parts.last) ?? 0;
        if (seq > maxSeq) maxSeq = seq;
      }
    }
    int nextSeq = maxSeq + 1;
    String candidate = '$prefix${nextSeq.toString().padLeft(4, '0')}';
    while (true) {
      final exists = compId != null
          ? await db.query(
              'gst_invoices',
              columns: ['id'],
              where: '(company_id = ? OR company_id IS NULL) AND invoice_no = ?',
              whereArgs: [compId, candidate],
            )
          : await db.query(
              'gst_invoices',
              columns: ['id'],
              where: 'invoice_no = ?',
              whereArgs: [candidate],
            );
      if (exists.isEmpty) break;
      nextSeq++;
      candidate = '$prefix${nextSeq.toString().padLeft(4, '0')}';
    }
    return candidate;
  }

  // ── GST Calculation ─────────────────────────────────────────────────────────
  Map<String, double> calculateGst({
    required double subtotal,
    required double loadingCharges,
    required double freightCharges,
    required String freightPaidBy,
    required double gstRate,
    required bool isInterState,
  }) {
    return CalculationService.calculateSalesInvoiceSummary(
      subtotal: subtotal,
      loadingCharges: loadingCharges,
      freightCharges: freightCharges,
      freightPaidBy: freightPaidBy,
      gstRate: gstRate,
      freightGstRate: gstRate,
      isInterState: isInterState,
    );
  }

  // ── Amount In Words ─────────────────────────────────────────────────────────
  String amountInWords(double amount) {
    final int rupees = amount.floor();
    final int paise = ((amount - rupees) * 100).round();

    final words = _toWords(rupees);
    if (paise > 0) {
      return '$words Rupees and ${_toWords(paise)} Paise Only';
    }
    return '$words Rupees Only';
  }

  String _toWords(int n) {
    if (n == 0) return 'Zero';
    final ones = [
      '',
      'One',
      'Two',
      'Three',
      'Four',
      'Five',
      'Six',
      'Seven',
      'Eight',
      'Nine',
      'Ten',
      'Eleven',
      'Twelve',
      'Thirteen',
      'Fourteen',
      'Fifteen',
      'Sixteen',
      'Seventeen',
      'Eighteen',
      'Nineteen',
    ];
    final tens = [
      '',
      '',
      'Twenty',
      'Thirty',
      'Forty',
      'Fifty',
      'Sixty',
      'Seventy',
      'Eighty',
      'Ninety',
    ];

    String result = '';
    if (n >= 10000000) {
      result += '${_toWords(n ~/ 10000000)} Crore ';
      n %= 10000000;
    }
    if (n >= 100000) {
      result += '${_toWords(n ~/ 100000)} Lakh ';
      n %= 100000;
    }
    if (n >= 1000) {
      result += '${_toWords(n ~/ 1000)} Thousand ';
      n %= 1000;
    }
    if (n >= 100) {
      result += '${_toWords(n ~/ 100)} Hundred ';
      n %= 100;
    }
    if (n >= 20) {
      result += '${tens[n ~/ 10]} ';
      n %= 10;
    }
    if (n > 0) {
      result += ones[n];
    }
    return result.trim();
  }

  // ── Customers CRUD ──────────────────────────────────────────────────────────
  Future<List<Map<String, dynamic>>> getGstCustomers({bool forceSync = false}) async {
    final db = await _db.database;
    final compId = db.companyId;
    final cacheKey = compId ?? 0;
    final lastSync = _lastCustomerSyncAt[cacheKey];
    final shouldSync = forceSync ||
        lastSync == null ||
        DateTime.now().difference(lastSync).inSeconds >= 60;

    // Batch-sync clients into gst_customers without N+1 per-client queries
    if (shouldSync) {
      try {
        final queries = await Future.wait([
          compId != null
              ? db.query('clients', where: 'company_id = ? OR company_id IS NULL', whereArgs: [compId])
              : db.query('clients'),
          compId != null
              ? db.query('gst_customers', where: 'company_id = ? OR company_id IS NULL', whereArgs: [compId])
              : db.query('gst_customers'),
        ]);
        final clients = queries[0];
        final existingCusts = queries[1];
        final custByLowerName = <String, Map<String, dynamic>>{};
        for (final g in existingCusts) {
          final k = (g['name_board'] ?? '').toString().trim().toLowerCase();
          if (k.isNotEmpty) custByLowerName.putIfAbsent(k, () => g);
        }

        for (final c in clients) {
          final name = (c['company_name'] as String? ?? '').trim();
          if (name.isEmpty) continue;
          final key = name.toLowerCase();
          final eg = custByLowerName[key];
          if (eg == null) {
            await db.insert('gst_customers', {
              if (compId != null) 'company_id': compId,
              'name_board': name,
              'gstin': c['gstin'] ?? '',
              'state': c['state'] ?? '',
              'address': c['address'] ?? '',
              'contact_person': c['contact_person'] ?? '',
              'phone': c['phone'] ?? '',
            });
          } else {
            final updateData = <String, dynamic>{};
            if (compId != null && eg['company_id'] == null) {
              updateData['company_id'] = compId;
            }
            for (final field in const ['gstin', 'state', 'address', 'contact_person', 'phone']) {
              if ((eg[field] == null || eg[field].toString().isEmpty) &&
                  c[field] != null &&
                  c[field].toString().isNotEmpty) {
                updateData[field] = c[field];
              }
            }
            if (updateData.isNotEmpty) {
              await db.update('gst_customers', updateData, where: 'id = ?', whereArgs: [eg['id']]);
            }
          }
        }
        _lastCustomerSyncAt[cacheKey] = DateTime.now();
      } catch (_) {}
    }

    final list = compId != null
        ? await db.query(
            'gst_customers',
            where: 'company_id = ? OR company_id IS NULL',
            whereArgs: [compId],
            orderBy: 'name_board ASC',
          )
        : await db.query('gst_customers', orderBy: 'name_board ASC');
    return list.map((m) {
      final map = Map<String, dynamic>.from(m);
      map['company_name'] = map['name_board'];
      return map;
    }).toList();
  }

  Future<int> saveGstCustomer(Map<String, dynamic> data) async {
    final db = await _db.database;
    final compId = db.companyId;
    final insertCust = Map<String, dynamic>.from(data);
    if (compId != null && insertCust['company_id'] == null) {
      insertCust['company_id'] = compId;
    }
    final id = await db.insert('gst_customers', insertCust);
    // Also save into clients table if not present so it shows in clients list
    try {
      final name = (data['name_board'] as String? ?? '').trim();
      if (name.isNotEmpty) {
        final existingClient = compId != null
            ? await db.query(
                'clients',
                where: '(company_id = ? OR company_id IS NULL) AND LOWER(company_name) = ?',
                whereArgs: [compId, name.toLowerCase()],
              )
            : await db.query(
                'clients',
                where: 'LOWER(company_name) = ?',
                whereArgs: [name.toLowerCase()],
              );
        if (existingClient.isEmpty) {
          await db.insert('clients', {
            if (compId != null) 'company_id': compId,
            'company_name': name,
            'gstin': data['gstin'] ?? '',
            'state': data['state'] ?? '',
            'address': data['address'] ?? '',
            'contact_person': data['contact_person'] ?? '',
            'phone': data['phone'] ?? '',
          });
        }
      }
    } catch (_) {}
    return id;
  }

  Future<void> updateGstCustomer(int id, Map<String, dynamic> data) async {
    final db = await _db.database;
    await db.update('gst_customers', data, where: 'id = ?', whereArgs: [id]);
  }

  Future<void> deleteGstCustomer(int id) async {
    await _db.delete('gst_customers', id);
    SyncService.triggerAutoSync(debounceSeconds: 2);
  }

  // ── Invoices CRUD ───────────────────────────────────────────────────────────
  Future<void> _ensureSaleIdColumn(dynamic db) async {
    if (_gstInvoiceColumnsVerified) return;
    try {
      final cols = await db.rawQuery("PRAGMA table_info(gst_invoices)");
      final names = cols.map((c) => (c['name'] ?? '').toString()).toSet();
      if (!names.contains('sale_id')) {
        await db.execute("ALTER TABLE gst_invoices ADD COLUMN sale_id INTEGER");
      }
      for (final colDef in const [
        'sale_order_date TEXT',
        'upi_id TEXT',
        'cheque_no TEXT',
        'cheque_date TEXT',
        'reference_no TEXT',
      ]) {
        final colName = colDef.split(' ').first;
        if (!names.contains(colName)) {
          await db.execute("ALTER TABLE gst_invoices ADD COLUMN $colDef");
        }
      }
      _gstInvoiceColumnsVerified = true;
    } catch (_) {}
  }

  Future<List<Map<String, dynamic>>> getGstInvoices() async {
    final db = await _db.database;
    await _ensureSaleIdColumn(db);
    final compId = db.companyId;
    final invoices = compId != null
        ? await db.rawQuery('''
            SELECT gi.*, gc.name_board as customer_name
            FROM gst_invoices gi
            LEFT JOIN gst_customers gc ON gi.customer_id = gc.id
            WHERE gi.company_id = ? OR gi.company_id IS NULL
            ORDER BY gi.id DESC
          ''', [compId])
        : await db.rawQuery('''
            SELECT gi.*, gc.name_board as customer_name
            FROM gst_invoices gi
            LEFT JOIN gst_customers gc ON gi.customer_id = gc.id
            ORDER BY gi.id DESC
          ''');
    final List<Map<String, dynamic>> result = [];
    for (var m in invoices) {
      final inv = Map<String, dynamic>.from(m);
      if (inv['customer_snapshot'] != null && inv['customer_snapshot'].toString().trim().isNotEmpty) {
        try {
          final snap = jsonDecode(inv['customer_snapshot'] as String);
          final snapName = (snap['name_board'] ?? snap['company_name'] ?? '').toString().trim();
          if (snapName.isNotEmpty) {
            // Prefer the snapshot captured for this invoice when customer_id is mismatched or empty
            inv['customer_name'] = snapName;
          }
        } catch (_) {}
      }
      result.add(inv);
    }
    return result;
  }

  Future<Map<String, dynamic>?> getGstInvoiceById(int id) async {
    final db = await _db.database;
    await _ensureSaleIdColumn(db);
    final rows = await db.query(
      'gst_invoices',
      where: 'id = ?',
      whereArgs: [id],
    );
    if (rows.isEmpty) return null;
    final inv = Map<String, dynamic>.from(rows.first);
    final rawItems = await db.query(
      'gst_invoice_items',
      where: 'invoice_id = ?',
      whereArgs: [id],
      orderBy: 's_no ASC',
    );
    final double headerGstRate = (inv['gst_rate'] as num?)?.toDouble() ?? 0.0;
    inv['items'] = rawItems.map((rawIt) {
      final it = Map<String, dynamic>.from(rawIt);
      double itemGst = (it['gst_rate'] as num?)?.toDouble() ?? 0.0;
      if (itemGst <= 0) {
        final cRate = (it['cgst_rate'] as num?)?.toDouble() ?? 0.0;
        final sRate = (it['sgst_rate'] as num?)?.toDouble() ?? 0.0;
        final iRate = (it['igst_rate'] as num?)?.toDouble() ?? 0.0;
        itemGst = cRate + sRate + iRate;
      }
      if (itemGst <= 0) {
        final taxSum = ((it['cgst_amount'] as num?)?.toDouble() ?? 0.0) +
            ((it['sgst_amount'] as num?)?.toDouble() ?? 0.0) +
            ((it['igst_amount'] as num?)?.toDouble() ?? 0.0);
        if (taxSum > 0 && headerGstRate > 0) {
          itemGst = headerGstRate;
        }
      }
      it['gst_rate'] = itemGst;
      return it;
    }).toList();
    if (inv['customer_snapshot'] != null && inv['customer_snapshot'].toString().trim().isNotEmpty) {
      try {
        inv['customer'] = jsonDecode(inv['customer_snapshot']);
      } catch (_) {}
    }
    if ((inv['customer'] == null || (inv['customer'] is Map && (inv['customer'] as Map).isEmpty)) &&
        inv['customer_id'] != null) {
      try {
        final custRows = await db.query(
          'gst_customers',
          where: 'id = ?',
          whereArgs: [inv['customer_id']],
          limit: 1,
        );
        if (custRows.isNotEmpty) {
          final cMap = Map<String, dynamic>.from(custRows.first);
          cMap['company_name'] ??= cMap['name_board'];
          inv['customer'] = cMap;
          inv['customer_name'] ??= cMap['name_board'];
        }
      } catch (_) {}
    }
    if ((inv['sale_order_date'] ?? '').toString().trim().isEmpty && inv['sale_id'] != null) {
      try {
        final sRows = await db.query(
          'invoices',
          columns: ['date'],
          where: 'id = ?',
          whereArgs: [inv['sale_id']],
          limit: 1,
        );
        if (sRows.isNotEmpty && (sRows.first['date'] ?? '').toString().trim().isNotEmpty) {
          inv['sale_order_date'] = sRows.first['date'].toString();
        }
      } catch (_) {}
    }
    try {
      final payRows = await db.query(
        'invoice_payments',
        where: 'invoice_type = ? AND invoice_id = ?',
        whereArgs: ['gst_invoice', id],
        orderBy: 'id DESC',
      );
      inv['payment_history'] = payRows;
      inv['payment_history_count'] = payRows.length;
      inv['recorded_payment_total'] = CalculationService.roundStockQuantity(
        payRows.fold<double>(0.0, (s, r) => s + ((r['amount'] as num?)?.toDouble() ?? 0.0)),
        decimals: 2,
      );
      inv['recorded_discount_total'] = CalculationService.roundStockQuantity(
        payRows.fold<double>(0.0, (s, r) => s + ((r['discount_amount'] as num?)?.toDouble() ?? 0.0)),
        decimals: 2,
      );
    } catch (_) {
      inv['payment_history'] = const [];
      inv['payment_history_count'] = 0;
      inv['recorded_payment_total'] = 0.0;
      inv['recorded_discount_total'] = 0.0;
    }
    return inv;
  }

  static bool isExcludedGstInvoice(Map<String, dynamic> row) {
    final st = (row['status'] ?? '').toString().trim().toLowerCase();
    return st == 'cancelled' || st == 'void' || st == 'reversed' || st == 'deleted';
  }

  /// Single source of truth for aggregating all active GST invoice split payments
  /// linked to a Sales Order (`sale_id`).
  static Map<String, dynamic> summarizeSalesOrderPayments({
    required dynamic saleOrder,
    required List<Map<String, dynamic>> gstInvoices,
    double? overrideTotal,
  }) {
    final int? saleId = saleOrder?['id'] is int
        ? saleOrder['id'] as int
        : int.tryParse(saleOrder?['id']?.toString() ?? '');

    final List<Map<String, dynamic>> matching = [];
    if (saleId != null) {
      for (final gi in gstInvoices) {
        if (isExcludedGstInvoice(gi)) continue;
        final giSaleId = gi['sale_id'] is int
            ? gi['sale_id'] as int
            : int.tryParse(gi['sale_id']?.toString() ?? '');
        if (giSaleId == saleId) {
          matching.add(gi);
        }
      }
      matching.sort((a, b) {
        final ai = (a['id'] as num?)?.toInt() ?? 0;
        final bi = (b['id'] as num?)?.toInt() ?? 0;
        return ai.compareTo(bi);
      });
    }

    double cumulativePaid = 0.0;
    double fixedDiscount = 0.0;
    double maxGrandTotal = 0.0;

    for (final gi in matching) {
      final p = (gi['paid_amount'] as num?)?.toDouble() ?? 0.0;
      if (p > 0) cumulativePaid += p;
      final d = (gi['discount'] as num?)?.toDouble() ?? 0.0;
      if (d > 0) fixedDiscount += d;
      final g = (gi['grand_total'] as num?)?.toDouble() ?? 0.0;
      if (g > maxGrandTotal) maxGrandTotal = g;
    }

    if (matching.isEmpty && saleOrder != null) {
      final rawStatus =
          (saleOrder['payment_status'] ?? '').toString().trim().toLowerCase();
      if (rawStatus != 'unpaid') {
        final orderPaid = (saleOrder['paid_amount'] as num?)?.toDouble() ?? 0.0;
        final orderDisc = (saleOrder['discount'] as num?)?.toDouble() ?? 0.0;
        if (orderPaid > 0) cumulativePaid = orderPaid;
        if (orderDisc > 0) fixedDiscount = orderDisc;
      }
    }

    final double fallbackOrderTotal =
        (saleOrder?['total_amount'] as num?)?.toDouble() ?? 0.0;
    final double originalGrandTotal = maxGrandTotal > 0
        ? maxGrandTotal
        : (overrideTotal != null && overrideTotal > 0
            ? overrideTotal
            : fallbackOrderTotal);

    final latestGst = matching.isNotEmpty ? matching.last : null;
    // Company freight is already reduced directly from Grand Total; avoid double-deducting in balance.
    const double companyFreight = 0.0;

    final double settledTotal = cumulativePaid + fixedDiscount;
    final double remainingBalance = (originalGrandTotal - settledTotal)
        .clamp(0.0, double.infinity);
    final double overpaidAmount =
        (originalGrandTotal > 0 && cumulativePaid > originalGrandTotal + 0.01)
            ? (cumulativePaid - originalGrandTotal)
            : 0.0;

    String status = 'Unpaid';
    if (overpaidAmount > 0.01) {
      status = 'Overpaid';
    } else if (remainingBalance <= 0.01 && originalGrandTotal > 0) {
      status = 'Paid';
    } else if (cumulativePaid > 0.01) {
      status = 'Partial';
    }

    return {
      'matchingGst': matching,
      'latestGst': latestGst,
      'cumulativePaid': cumulativePaid,
      'discount': fixedDiscount,
      'companyFreight': companyFreight,
      'originalGrandTotal': originalGrandTotal,
      'remainingBalance': remainingBalance,
      'overpaidAmount': overpaidAmount,
      'status': status,
    };
  }

  /// Queries all active previous GST invoices for `saleId` (optionally excluding `excludeInvoiceId`
  /// when editing an existing invoice so the current payment is never double-counted).
  Future<Map<String, dynamic>> getCumulativePreviousPayments(
    int saleId, {
    int? excludeInvoiceId,
  }) async {
    final db = await _db.database;
    await _ensureSaleIdColumn(db);
    final compId = db.companyId;
    final compClause = compId != null ? '(company_id = ? OR company_id IS NULL) AND ' : '';
    final where = excludeInvoiceId != null
        ? '${compClause}sale_id = ? AND id != ?'
        : '${compClause}sale_id = ?';
    final whereArgs = <Object?>[
      if (compId != null) compId,
      saleId,
      if (excludeInvoiceId != null) excludeInvoiceId,
    ];
    final rows = await db.query(
      'gst_invoices',
      where: where,
      whereArgs: whereArgs,
      orderBy: 'id ASC',
    );

    final activeRows = <Map<String, dynamic>>[];
    double sumPaid = 0.0;
    double fixedDisc = 0.0;
    double maxGrandTotal = 0.0;

    for (final r in rows) {
      final row = Map<String, dynamic>.from(r);
      if (isExcludedGstInvoice(row)) continue;
      activeRows.add(row);
      final p = (row['paid_amount'] as num?)?.toDouble() ?? 0.0;
      if (p > 0) sumPaid += p;
      final d = (row['discount'] as num?)?.toDouble() ?? 0.0;
      if (d > 0) fixedDisc += d;
      final g = (row['grand_total'] as num?)?.toDouble() ?? 0.0;
      if (g > maxGrandTotal) maxGrandTotal = g;
    }

    return {
      'rows': activeRows,
      'previousPaid': sumPaid,
      'discount': fixedDisc,
      'originalGrandTotal': maxGrandTotal,
      'lastInvoice': activeRows.isNotEmpty ? activeRows.last : null,
    };
  }

  Future<int> saveGstInvoice({
    required Map<String, dynamic> invoiceData,
    required List<Map<String, dynamic>> items,
  }) async {
    final db = await _db.database;
    await _ensureSaleIdColumn(db);

    final compId = db.companyId;
    final String invNo = (invoiceData['invoice_no'] as String? ?? '').trim();
    if (invNo.isEmpty) {
      invoiceData['invoice_no'] = await generateInvoiceNo();
    } else {
      final dup = compId != null
          ? await db.query(
              'gst_invoices',
              columns: ['id'],
              where: '(company_id = ? OR company_id IS NULL) AND invoice_no = ?',
              whereArgs: [compId, invNo],
            )
          : await db.query(
              'gst_invoices',
              columns: ['id'],
              where: 'invoice_no = ?',
              whereArgs: [invNo],
            );
      if (dup.isNotEmpty) {
        invoiceData['invoice_no'] = await generateInvoiceNo();
      }
    }

    invoiceData['company_id'] = compId;

    int invoiceId = -1;
    await db.transaction((txn) async {
      invoiceId = await txn.insert('gst_invoices', invoiceData);
      for (int i = 0; i < items.length; i++) {
        await txn.insert('gst_invoice_items', {
          ...items[i],
          'invoice_id': invoiceId,
          'company_id': compId,
          's_no': i + 1,
        });
      }
    });
    // --- Ledger & Payment Account Integration ---
    await _syncGstInvoiceToLedger(invoiceId, invoiceData);
    await _syncToSalesInvoice(invoiceData);

    gstInvoiceUpdateNotifier.value++;
    SyncService.triggerAutoSync(debounceSeconds: 2);
    return invoiceId;
  }

  Future<void> updateGstInvoice(
    int id, {
    required Map<String, dynamic> invoiceData,
    required List<Map<String, dynamic>> items,
  }) async {
    final db = await _db.database;
    await _ensureSaleIdColumn(db);
    final compId = db.companyId;
    final updateData = Map<String, dynamic>.from(invoiceData);
    updateData.remove('created_at');
    updateData['company_id'] = compId;
    await db.transaction((txn) async {
      await txn.update(
        'gst_invoices',
        updateData,
        where: 'id = ?',
        whereArgs: [id],
      );
      await txn.delete(
        'gst_invoice_items',
        where: 'invoice_id = ?',
        whereArgs: [id],
      );
      for (int i = 0; i < items.length; i++) {
        await txn.insert('gst_invoice_items', {
          ...items[i],
          'invoice_id': id,
          'company_id': compId,
          's_no': i + 1,
        });
      }
    });

    // --- Ledger & Payment Account Integration ---
    await _syncGstInvoiceToLedger(id, updateData);
    await _syncToSalesInvoice(updateData);

    gstInvoiceUpdateNotifier.value++;
    SyncService.triggerAutoSync(debounceSeconds: 2);
  }

  Future<void> _syncToSalesInvoice(Map<String, dynamic> invoiceData) async {
    try {
      final db = await _db.database;
      int? saleId = invoiceData['sale_id'] as int?;

      // If saleId is null, search by customer and total amount to link with matching sales order
      if (saleId == null) {
        final custId = invoiceData['customer_id'];
        final grandTot = (invoiceData['grand_total'] as num?)?.toDouble() ??
            double.tryParse(invoiceData['grand_total']?.toString() ?? '0') ?? 0.0;
        final subTot = (invoiceData['subtotal'] as num?)?.toDouble() ??
            double.tryParse(invoiceData['subtotal']?.toString() ?? '0') ?? 0.0;

        List<Map<String, dynamic>> candidates = [];
        if (custId != null) {
          candidates = await db.query('invoices', where: 'client_id = ?', whereArgs: [custId], orderBy: 'id DESC');
        }
        if (candidates.isEmpty) {
          candidates = await db.query('invoices', orderBy: 'id DESC', limit: 50);
        }
        for (final cand in candidates) {
          final tot = (cand['total_amount'] as num?)?.toDouble() ?? 0.0;
          if ((tot - grandTot).abs() < 1.0 || (tot - subTot).abs() < 1.0) {
            saleId = cand['id'] as int?;
            invoiceData['sale_id'] = saleId;
            if (invoiceData['id'] != null) {
              await db.update('gst_invoices', {'sale_id': saleId}, where: 'id = ?', whereArgs: [invoiceData['id']]);
            }
            break;
          }
        }
      }

      if (saleId == null) return;

      await syncSaleOrderFromGstInvoices(
        saleId,
        fallbackGrandTotal: (invoiceData['grand_total'] as num?)?.toDouble() ??
            double.tryParse(invoiceData['grand_total']?.toString() ?? '0') ??
            0.0,
        paymentDate: invoiceData['payment_date']?.toString(),
        paymentAccount: invoiceData['payment_account']?.toString(),
      );
    } catch (e) {
      debugPrint('Error syncing GST invoice to sales order: $e');
    }
  }

  /// Recalculates a Sales Order's cumulative `paid_amount`, `discount`, and `payment_status`
  /// from all active `gst_invoices` linked to `saleId`.
  Future<void> syncSaleOrderFromGstInvoices(
    int saleId, {
    double fallbackGrandTotal = 0.0,
    String? paymentDate,
    String? paymentAccount,
  }) async {
    final db = await _db.database;
    await _ensureSaleIdColumn(db);
    final saleRows = await db.query('invoices', where: 'id = ?', whereArgs: [saleId], limit: 1);
    final saleOrder = saleRows.isNotEmpty ? saleRows.first : {'id': saleId, 'total_amount': fallbackGrandTotal};
    final linkedRows = await db.query(
      'gst_invoices',
      where: 'sale_id = ?',
      whereArgs: [saleId],
      orderBy: 'id ASC',
    );
    final summary = summarizeSalesOrderPayments(
      saleOrder: saleOrder,
      gstInvoices: linkedRows.map((e) => Map<String, dynamic>.from(e)).toList(),
      overrideTotal: fallbackGrandTotal,
    );

    final updateMap = <String, dynamic>{
      'paid_amount': summary['cumulativePaid'],
      'discount': summary['discount'],
      'payment_status': summary['status'],
    };
    if (paymentDate != null && paymentDate.isNotEmpty) {
      updateMap['payment_date'] = paymentDate;
    }
    if (paymentAccount != null && paymentAccount.isNotEmpty) {
      updateMap['payment_account'] = paymentAccount;
    }
    await db.update('invoices', updateMap, where: 'id = ?', whereArgs: [saleId]);
  }

  Future<void> _syncGstInvoiceToLedger(int invoiceId, Map<String, dynamic> invoiceData) async {
    try {
      // Preserve independent multi-payment records created via individual/bulk Payment workflows
      try {
        final db = await _db.database;
        final existingPayRows = await db.query(
          'invoice_payments',
          columns: ['id'],
          where: 'invoice_type = ? AND invoice_id = ?',
          whereArgs: ['gst_invoice', invoiceId],
          limit: 1,
        );
        if (existingPayRows.isNotEmpty) {
          return;
        }
      } catch (_) {}
      final txnSvc = TransactionService();
      final double paidAmt = (invoiceData['paid_amount'] as num?)?.toDouble() ?? 
                             double.tryParse(invoiceData['paid_amount']?.toString() ?? '0') ?? 0.0;
      final double discAmt = (invoiceData['discount'] as num?)?.toDouble() ??
                             double.tryParse(invoiceData['discount']?.toString() ?? '0') ?? 0.0;
      final double grandTot = (invoiceData['grand_total'] as num?)?.toDouble() ??
                              double.tryParse(invoiceData['grand_total']?.toString() ?? '0') ?? 0.0;
      final double balAmt = (invoiceData['balance_amount'] as num?)?.toDouble() ??
                            double.tryParse(invoiceData['balance_amount']?.toString() ?? '0') ??
                            ((grandTot - paidAmt - discAmt) > 0 ? (grandTot - paidAmt - discAmt) : 0.0);
      final String statusLabel = (invoiceData['status']?.toString() == 'Paid' || balAmt <= 0.01)
          ? 'Paid'
          : 'Partially Paid';
      
      final String? paymentAccount = invoiceData['payment_account']?.toString() ?? 
                                     invoiceData['payment_method']?.toString();

      // Parse date to YYYY-MM-DD
      String txnDateStr = DateTime.now().toIso8601String().split('T')[0];
      final rawDate = invoiceData['date']?.toString();
      if (rawDate != null && rawDate.contains('/')) {
        final parts = rawDate.split('/');
        if (parts.length == 3) {
          final d = parts[0].padLeft(2, '0');
          final m = parts[1].padLeft(2, '0');
          final y = parts[2];
          txnDateStr = '$y-$m-$d';
        }
      } else if (rawDate != null && rawDate.contains('-')) {
        txnDateStr = rawDate.split('T')[0];
      }

      final int? linkedSaleId = invoiceData['sale_id'] is int
          ? invoiceData['sale_id'] as int
          : int.tryParse(invoiceData['sale_id']?.toString() ?? '');
      final bool isLinkedToSale = linkedSaleId != null && linkedSaleId > 0;

      const String targetModule = 'GST_INVOICE';
      const String targetSection = 'GST_INVOICE';
      final int targetRecordId = invoiceId;
      const String targetTxnType = 'GST_INVOICE_PAYMENT';

      if (paidAmt > 0 && paymentAccount != null && paymentAccount.trim().isNotEmpty) {
        final discNote = discAmt > 0 ? ' | Discount: ${FormatService.currencySymbol}${discAmt.toStringAsFixed(2)}' : '';
        final desc = 'Payment for GST Invoice ${invoiceData['invoice_no'] ?? ''} ($statusLabel)$discNote'.trim();
        final detailText = 'Account: ${paymentAccount.trim()} | Status: $statusLabel$discNote';
        await txnSvc.saveTransaction(
          txnDate: txnDateStr,
          txnType: 'Credit',
          module: 'Sales',
          category: isLinkedToSale ? 'Sale Payment' : 'Invoice Payment',
          subcategory: isLinkedToSale ? 'Sales Order' : 'GST Invoice',
          paymentAccount: paymentAccount.trim(),
          amount: paidAmt,
          relatedRecordId: targetRecordId,
          description: desc,
          detail: detailText,
          sourceModule: targetModule,
          sourceSection: targetSection,
          sourceRecordId: targetRecordId,
          sourceTransactionType: targetTxnType,
        );
      } else {
        // If paid amount is 0 or account is empty, remove this invoice's ledger transaction
        final existing = await txnSvc.getTransactionBySource('GST_INVOICE', invoiceId, 'GST_INVOICE_PAYMENT');
        if (existing != null && existing['id'] is int) {
          await txnSvc.deleteTransaction(existing['id'] as int);
        }
      }
    } catch (e, stack) {
      debugPrint('Error syncing GST invoice to ledger: $e\n$stack');
    }
  }

  Future<void> deleteGstInvoice(int id) async {
    final db = await _db.database;
    int? linkedSaleId;
    try {
      final invRow = await _db.queryById('gst_invoices', id);
      if (invRow != null && invRow['sale_id'] != null) {
        linkedSaleId = invRow['sale_id'] is int
            ? invRow['sale_id'] as int
            : int.tryParse(invRow['sale_id'].toString());
      }
    } catch (_) {}

    final items = await db.query('gst_invoice_items', where: 'invoice_id = ?', whereArgs: [id]);
    for (final it in items) {
      if (it['id'] is int) {
        await _db.delete('gst_invoice_items', it['id'] as int);
      }
    }
    await _db.delete('gst_invoices', id);

    // Delete linked ledger transaction(s) and reset linked Sales Order payment status
    try {
      final txnSvc = TransactionService();
      final existing = await txnSvc.getTransactionBySource('GST_INVOICE', id, 'GST_INVOICE_PAYMENT');
      if (existing != null && existing['id'] is int) {
        await txnSvc.deleteTransaction(existing['id'] as int);
      }
      if (linkedSaleId != null && linkedSaleId > 0) {
        await syncSaleOrderFromGstInvoices(linkedSaleId);
      }
    } catch (e) {
      debugPrint('Error deleting ledger transaction for GST invoice: $e');
    }

    gstInvoiceUpdateNotifier.value++;
    SyncService.notifyDataChanged();
    SyncService.triggerAutoSync(debounceSeconds: 2);
  }
}
