import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'database_helper.dart';
import 'sync_service.dart';
import 'calculation_service.dart';
import 'transaction_service.dart';

class InvoiceService {
  final DatabaseHelper _db = DatabaseHelper();
  static final ValueNotifier<int> gstInvoiceUpdateNotifier = ValueNotifier<int>(
    0,
  );

  // ── Invoice Number ──────────────────────────────────────────────────────────
  Future<String> generateInvoiceNo() async {
    final db = await _db.database;
    final now = DateTime.now();
    final yymm =
        '${now.year.toString().substring(2)}${now.month.toString().padLeft(2, '0')}';
    final prefix = 'INV/$yymm/';

    final result = await db.rawQuery(
      "SELECT invoice_no FROM gst_invoices WHERE (company_id = ?) AND invoice_no LIKE ?",
      [db.companyId, '$prefix%'],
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
      final exists = await db.query(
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
    double taxable = subtotal;
    if (freightPaidBy == 'Buyer') {
      taxable += loadingCharges + freightCharges;
    }

    final gstResult = CalculationService.calculateGST(
      taxableAmount: taxable,
      gstRatePercentage: gstRate,
      isInterState: isInterState,
    );
    final double gstAmount = gstResult['total_tax']!;
    final double cgst = gstResult['cgst']!;
    final double sgst = gstResult['sgst']!;
    final double igst = gstResult['igst']!;

    double rawTotal;
    if (freightPaidBy == 'Company') {
      // Customer only pays: subtotal + gst (freight is company expense)
      rawTotal = subtotal + gstAmount;
    } else {
      rawTotal = subtotal + loadingCharges + freightCharges + gstAmount;
    }

    final double rounded = rawTotal.roundToDouble();
    final double roundOff = rounded - rawTotal;

    return {
      'taxable_amount': taxable,
      'gst_amount': gstAmount,
      'cgst': cgst,
      'sgst': sgst,
      'igst': igst,
      'grand_total': rounded,
      'round_off': roundOff,
    };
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
  Future<List<Map<String, dynamic>>> getGstCustomers() async {
    final db = await _db.database;
    // Sync clients table into gst_customers table if not already present
    try {
      final clients = await db.query('clients');
      for (var c in clients) {
        final name = (c['company_name'] as String? ?? '').trim();
        if (name.isEmpty) continue;
        final existing = await db.query(
          'gst_customers',
          where: 'LOWER(name_board) = ?',
          whereArgs: [name.toLowerCase()],
        );
        if (existing.isEmpty) {
          await db.insert('gst_customers', {
            'name_board': name,
            'gstin': c['gstin'] ?? '',
            'state': c['state'] ?? '',
            'address': c['address'] ?? '',
            'contact_person': c['contact_person'] ?? '',
            'phone': c['phone'] ?? '',
          });
        } else {
          final eg = existing.first;
          final updateData = <String, dynamic>{};
          if ((eg['gstin'] == null || eg['gstin'].toString().isEmpty) &&
              c['gstin'] != null &&
              c['gstin'].toString().isNotEmpty) {
            updateData['gstin'] = c['gstin'];
          }
          if ((eg['state'] == null || eg['state'].toString().isEmpty) &&
              c['state'] != null &&
              c['state'].toString().isNotEmpty) {
            updateData['state'] = c['state'];
          }
          if ((eg['address'] == null || eg['address'].toString().isEmpty) &&
              c['address'] != null &&
              c['address'].toString().isNotEmpty) {
            updateData['address'] = c['address'];
          }
          if ((eg['contact_person'] == null ||
                  eg['contact_person'].toString().isEmpty) &&
              c['contact_person'] != null &&
              c['contact_person'].toString().isNotEmpty) {
            updateData['contact_person'] = c['contact_person'];
          }
          if ((eg['phone'] == null || eg['phone'].toString().isEmpty) &&
              c['phone'] != null &&
              c['phone'].toString().isNotEmpty) {
            updateData['phone'] = c['phone'];
          }
          if (updateData.isNotEmpty) {
            await db.update(
              'gst_customers',
              updateData,
              where: 'id = ?',
              whereArgs: [eg['id']],
            );
          }
        }
      }
    } catch (_) {}

    final list = await db.query('gst_customers', orderBy: 'name_board ASC');
    return list.map((m) {
      final map = Map<String, dynamic>.from(m);
      map['company_name'] = map['name_board'];
      return map;
    }).toList();
  }

  Future<int> saveGstCustomer(Map<String, dynamic> data) async {
    final db = await _db.database;
    final id = await db.insert('gst_customers', data);
    // Also save into clients table if not present so it shows in clients list
    try {
      final name = (data['name_board'] as String? ?? '').trim();
      if (name.isNotEmpty) {
        final existingClient = await db.query(
          'clients',
          where: 'LOWER(company_name) = ?',
          whereArgs: [name.toLowerCase()],
        );
        if (existingClient.isEmpty) {
          await db.insert('clients', {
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
    try {
      final cols = await db.rawQuery("PRAGMA table_info(gst_invoices)");
      final hasSaleId = cols.any((c) => c['name'] == 'sale_id');
      if (!hasSaleId) {
        await db.execute("ALTER TABLE gst_invoices ADD COLUMN sale_id INTEGER");
      }
    } catch (_) {}
  }

  Future<List<Map<String, dynamic>>> getGstInvoices() async {
    final db = await _db.database;
    await _ensureSaleIdColumn(db);
    final compId = db.companyId;
    final invoices = await db.rawQuery('''
      SELECT gi.*, gc.name_board as customer_name
      FROM gst_invoices gi
      LEFT JOIN gst_customers gc ON (gi.customer_id = gc.id AND gc.company_id = ?)
      WHERE gi.company_id = ?
      ORDER BY gi.id DESC
    ''', [compId, compId]);
    final List<Map<String, dynamic>> result = [];
    for (var m in invoices) {
      final inv = Map<String, dynamic>.from(m);
      if ((inv['customer_name'] == null ||
              inv['customer_name'].toString().isEmpty) &&
          inv['customer_snapshot'] != null) {
        try {
          final snap = jsonDecode(inv['customer_snapshot'] as String);
          inv['customer_name'] = snap['name_board'] ?? snap['company_name'];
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
    inv['items'] = await db.query(
      'gst_invoice_items',
      where: 'invoice_id = ?',
      whereArgs: [id],
      orderBy: 's_no ASC',
    );
    if (inv['customer_snapshot'] != null) {
      try {
        inv['customer'] = jsonDecode(inv['customer_snapshot']);
      } catch (_) {}
    }
    return inv;
  }

  Future<int> saveGstInvoice({
    required Map<String, dynamic> invoiceData,
    required List<Map<String, dynamic>> items,
  }) async {
    final db = await _db.database;
    await _ensureSaleIdColumn(db);

    // Prevent duplicate invoice records for the same sales record
    if (invoiceData['sale_id'] != null) {
      final existing = await db.query(
        'gst_invoices',
        columns: ['id', 'invoice_no'],
        where: 'sale_id = ?',
        whereArgs: [invoiceData['sale_id']],
      );
      if (existing.isNotEmpty) {
        final existingId = existing.first['id'] as int;
        final existingNo = existing.first['invoice_no'] as String?;
        if (existingNo != null && existingNo.isNotEmpty) {
          invoiceData['invoice_no'] = existingNo;
        }
        await updateGstInvoice(
          existingId,
          invoiceData: invoiceData,
          items: items,
        );
        return existingId;
      }
    }

    final String invNo = (invoiceData['invoice_no'] as String? ?? '').trim();
    if (invNo.isEmpty) {
      invoiceData['invoice_no'] = await generateInvoiceNo();
    } else {
      final dup = await db.query(
        'gst_invoices',
        columns: ['id'],
        where: 'invoice_no = ?',
        whereArgs: [invNo],
      );
      if (dup.isNotEmpty) {
        invoiceData['invoice_no'] = await generateInvoiceNo();
      }
    }

    final compId = db.companyId;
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
    invoiceData['company_id'] = compId;
    await db.transaction((txn) async {
      await txn.update(
        'gst_invoices',
        invoiceData,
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
    await _syncGstInvoiceToLedger(id, invoiceData);
    await _syncToSalesInvoice(invoiceData);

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

      final paidAmt = (invoiceData['paid_amount'] as num?)?.toDouble() ??
          double.tryParse(invoiceData['paid_amount']?.toString() ?? '0') ?? 0.0;
      final grandTot = (invoiceData['grand_total'] as num?)?.toDouble() ??
          double.tryParse(invoiceData['grand_total']?.toString() ?? '0') ?? 0.0;
      final balAmt = (invoiceData['balance_amount'] as num?)?.toDouble() ??
          double.tryParse(invoiceData['balance_amount']?.toString() ?? '0') ??
          ((grandTot - paidAmt) > 0 ? (grandTot - paidAmt) : 0.0);

      String status = 'Unpaid';
      if (balAmt <= 0.01 || (grandTot > 0 && paidAmt >= grandTot - 0.01)) {
        status = 'Paid';
      } else if (paidAmt > 0.01) {
        status = 'Partial';
      }

      final updateMap = <String, dynamic>{
        'paid_amount': paidAmt,
        'payment_status': status,
        'payment_date': DateTime.now().toIso8601String(),
      };
      if (invoiceData['payment_account'] != null && invoiceData['payment_account'].toString().isNotEmpty) {
        updateMap['payment_account'] = invoiceData['payment_account'];
      }
      await db.update('invoices', updateMap, where: 'id = ?', whereArgs: [saleId]);
    } catch (e) {
      debugPrint('Error syncing GST invoice to sales order: $e');
    }
  }

  Future<void> _syncGstInvoiceToLedger(int invoiceId, Map<String, dynamic> invoiceData) async {
    try {
      final txnSvc = TransactionService();
      final double paidAmt = (invoiceData['paid_amount'] as num?)?.toDouble() ?? 
                             double.tryParse(invoiceData['paid_amount']?.toString() ?? '0') ?? 0.0;
      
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

      if (paidAmt > 0 && paymentAccount != null && paymentAccount.trim().isNotEmpty) {
        await txnSvc.saveTransaction(
          txnDate: txnDateStr,
          txnType: 'Credit',
          module: 'Sales',
          category: 'Invoice Payment',
          subcategory: 'GST Invoice',
          paymentAccount: paymentAccount.trim(),
          amount: paidAmt,
          relatedRecordId: invoiceId,
          description: 'Payment for GST Invoice ${invoiceData['invoice_no'] ?? ''}'.trim(),
          sourceModule: 'GST_INVOICE',
          sourceSection: 'GST_INVOICE',
          sourceRecordId: invoiceId,
          sourceTransactionType: 'GST_INVOICE_PAYMENT',
        );
      } else {
        // If paid amount is 0 or account is empty, remove any existing transaction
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
    final items = await db.query('gst_invoice_items', where: 'invoice_id = ?', whereArgs: [id]);
    for (final it in items) {
      if (it['id'] is int) {
        await _db.delete('gst_invoice_items', it['id'] as int);
      }
    }
    await _db.delete('gst_invoices', id);

    // Delete linked ledger transaction if any
    try {
      final txnSvc = TransactionService();
      final existing = await txnSvc.getTransactionBySource('GST_INVOICE', id, 'GST_INVOICE_PAYMENT');
      if (existing != null && existing['id'] is int) {
        await txnSvc.deleteTransaction(existing['id'] as int);
      }
    } catch (e) {
      debugPrint('Error deleting ledger transaction for GST invoice: $e');
    }

    gstInvoiceUpdateNotifier.value++;
    SyncService.triggerAutoSync(debounceSeconds: 2);
  }
}
