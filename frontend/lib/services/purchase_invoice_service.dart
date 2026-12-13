import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'api_service.dart';
import 'calculation_service.dart';
import 'sync_service.dart';

/// Manages Purchase Invoices (`/inventory/purchase-invoices`),
/// cumulative split payments against linked `raw_material_purchases`, and Debit ledger sync.
/// Never alters inventory stock counts (stock is owned solely by `raw_material_purchases`).
class PurchaseInvoiceService {
  final ApiService _api;
  PurchaseInvoiceService({ApiService? api}) : _api = api ?? ApiService();

  static final ValueNotifier<int> purchaseInvoiceUpdateNotifier = ValueNotifier<int>(0);

  static bool isExcludedPurchaseInvoice(Map<String, dynamic> row) {
    final st = (row['status'] ?? '').toString().trim().toLowerCase();
    return st == 'cancelled' || st == 'void' || st == 'reversed' || st == 'deleted';
  }

  Map<String, dynamic> _normalizeInvoiceRow(Map<String, dynamic> raw) {
    final inv = Map<String, dynamic>.from(raw);
    if ((inv['vendor'] == null || inv['vendor'] is! Map) &&
        inv['vendor_snapshot'] != null &&
        inv['vendor_snapshot'].toString().trim().isNotEmpty) {
      try {
        final snap = jsonDecode(inv['vendor_snapshot'].toString());
        if (snap is Map) {
          inv['vendor'] = Map<String, dynamic>.from(snap);
          inv['vendor_name'] ??= snap['name'];
        }
      } catch (_) {}
    } else if (inv['vendor'] is Map) {
      inv['vendor'] = Map<String, dynamic>.from(inv['vendor'] as Map);
      inv['vendor_name'] ??= (inv['vendor'] as Map)['name'];
    }
    return inv;
  }

  Future<String> generatePurchaseInvoiceNo() async {
    final now = DateTime.now();
    final yymm = '${now.year.toString().substring(2)}${now.month.toString().padLeft(2, '0')}';
    final prefix = 'PINV/$yymm/';

    List<Map<String, dynamic>> rows = [];
    try {
      rows = await _api.getPurchaseInvoices();
    } catch (_) {}

    final existingNos = <String>{};
    int maxSeq = 0;
    for (final r in rows) {
      final no = (r['invoice_no'] as String? ?? '').trim();
      if (no.isNotEmpty) existingNos.add(no);
      if (no.startsWith(prefix)) {
        final parts = no.split('/');
        if (parts.isNotEmpty) {
          final seq = int.tryParse(parts.last) ?? 0;
          if (seq > maxSeq) maxSeq = seq;
        }
      }
    }
    int nextSeq = maxSeq + 1;
    String candidate = '$prefix${nextSeq.toString().padLeft(4, '0')}';
    while (existingNos.contains(candidate)) {
      nextSeq++;
      candidate = '$prefix${nextSeq.toString().padLeft(4, '0')}';
    }
    return candidate;
  }

  Future<List<Map<String, dynamic>>> getPurchaseInvoices() async {
    final rows = await _api.getPurchaseInvoices();
    return rows.map(_normalizeInvoiceRow).toList();
  }

  Future<Map<String, dynamic>?> getPurchaseInvoiceById(int id) async {
    final row = await _api.getPurchaseInvoiceById(id);
    if (row == null) return null;
    return _normalizeInvoiceRow(row);
  }

  /// Sums all active previous Purchase Invoices linked to `purchaseId`
  /// (optionally excluding `excludeInvoiceId` when editing).
  Future<Map<String, dynamic>> getCumulativePreviousPayments(
    int purchaseId, {
    int? excludeInvoiceId,
  }) async {
    final allRows = await getPurchaseInvoices();
    final activeRows = <Map<String, dynamic>>[];
    double sumPaid = 0.0;
    double fixedDisc = 0.0;
    double maxGrandTotal = 0.0;

    final sorted = allRows.where((r) {
      final pid = r['purchase_id'] is int
          ? r['purchase_id'] as int
          : int.tryParse(r['purchase_id']?.toString() ?? '');
      final rid = r['id'] is int ? r['id'] as int : int.tryParse(r['id']?.toString() ?? '');
      if (pid != purchaseId) return false;
      if (excludeInvoiceId != null && rid == excludeInvoiceId) return false;
      return true;
    }).toList()
      ..sort((a, b) {
        final ai = (a['id'] as num?)?.toInt() ?? 0;
        final bi = (b['id'] as num?)?.toInt() ?? 0;
        return ai.compareTo(bi);
      });

    for (final row in sorted) {
      if (isExcludedPurchaseInvoice(row)) continue;
      activeRows.add(row);
      final p = (row['paid_amount'] as num?)?.toDouble() ?? 0.0;
      if (p > 0) sumPaid += p;
      final d = (row['discount'] as num?)?.toDouble() ?? 0.0;
      if (d > 0) fixedDisc += d;
      final g = (row['grand_total'] as num?)?.toDouble() ?? 0.0;
      if (g > maxGrandTotal) maxGrandTotal = g;
    }

    final lastInvoice = activeRows.isNotEmpty ? activeRows.last : null;

    return {
      'rows': activeRows,
      'previousPaid': CalculationService.roundStockQuantity(sumPaid, decimals: 2),
      'discount': CalculationService.roundStockQuantity(fixedDisc, decimals: 2),
      'companyFreight': 0.0,
      'originalGrandTotal': maxGrandTotal,
      'lastInvoice': lastInvoice,
    };
  }

  /// Resolves the authoritative total cost for a Purchase row, falling back to
  /// `quantity * price_per_unit` when legacy rows saved `cost == 0`.
  static double resolveEffectivePurchaseCost(dynamic purchase) {
    if (purchase == null) return 0.0;
    final rawCost = (purchase['cost'] as num?)?.toDouble() ??
        double.tryParse(purchase['cost']?.toString() ?? '') ??
        0.0;
    if (rawCost > 0) return rawCost;

    final rawPpu = (purchase['price_per_unit'] as num?)?.toDouble() ??
        double.tryParse(purchase['price_per_unit']?.toString() ?? '') ??
        0.0;
    if (rawPpu <= 0) return 0.0;

    final prod = purchase['product'] is Map ? purchase['product'] as Map : null;
    final secUnit = (prod?['secondary_unit'] ?? '').toString().trim().toLowerCase();
    final unitType = (purchase['unit_type'] ?? '').toString().trim().toLowerCase();
    final secQty = (purchase['quantity_secondary'] as num?)?.toDouble() ??
        double.tryParse(purchase['quantity_secondary']?.toString() ?? '') ??
        0.0;
    final priQty = (purchase['quantity_primary'] as num?)?.toDouble() ??
        double.tryParse(purchase['quantity_primary']?.toString() ?? '') ??
        0.0;

    if (secUnit.isNotEmpty && secUnit == unitType && secQty > 0) {
      return CalculationService.roundStockQuantity(secQty * rawPpu, decimals: 2);
    }
    if (priQty > 0) {
      return CalculationService.roundStockQuantity(priQty * rawPpu, decimals: 2);
    }
    if (secQty > 0) {
      return CalculationService.roundStockQuantity(secQty * rawPpu, decimals: 2);
    }
    return 0.0;
  }

  /// Aggregates split payment status across all active `purchase_invoices` linked to `purchase`.
  static Map<String, dynamic> summarizePurchasePayments({
    required dynamic purchase,
    required List<Map<String, dynamic>> purchaseInvoices,
    double? overrideTotal,
  }) {
    final int? purchaseId = purchase?['id'] is int
        ? purchase['id'] as int
        : int.tryParse(purchase?['id']?.toString() ?? '');

    final matching = <Map<String, dynamic>>[];
    if (purchaseId != null) {
      for (final pi in purchaseInvoices) {
        if (isExcludedPurchaseInvoice(pi)) continue;
        final piPurchaseId = pi['purchase_id'] is int
            ? pi['purchase_id'] as int
            : int.tryParse(pi['purchase_id']?.toString() ?? '');
        if (piPurchaseId == purchaseId) {
          matching.add(pi);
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
    for (final pi in matching) {
      final p = (pi['paid_amount'] as num?)?.toDouble() ?? 0.0;
      if (p > 0) cumulativePaid += p;
      final d = (pi['discount'] as num?)?.toDouble() ?? 0.0;
      if (d > 0) fixedDiscount = d;
      final g = (pi['grand_total'] as num?)?.toDouble() ?? 0.0;
      if (g > maxGrandTotal) maxGrandTotal = g;
    }

    final fallbackCost = resolveEffectivePurchaseCost(purchase);
    final originalGrandTotal = maxGrandTotal > 0
        ? maxGrandTotal
        : (overrideTotal != null && overrideTotal > 0 ? overrideTotal : fallbackCost);

    if (matching.isEmpty) {
      final paid = (purchase?['paid_amount'] as num?)?.toDouble() ?? 0.0;
      final disc = (purchase?['discount'] as num?)?.toDouble() ?? 0.0;
      final rem = CalculationService.calculatePurchaseInvoiceBalance(
        grandTotal: originalGrandTotal,
        previousPaid: 0.0,
        currentPaid: paid,
        discount: disc,
      );
      String status = purchase?['payment_status']?.toString() ?? 'Unpaid';
      if (rem <= 0.01 && originalGrandTotal > 0) {
        status = 'Paid';
      } else if (paid > 0.01) {
        status = 'Partial';
      }
      return {
        'matchingInvoices': matching,
        'latestInvoice': null,
        'cumulativePaid': paid,
        'discount': disc,
        'companyFreight': 0.0,
        'originalGrandTotal': originalGrandTotal,
        'remainingBalance': rem,
        'status': status,
      };
    }

    final latestInvoice = matching.last;

    final remainingBalance = CalculationService.calculatePurchaseInvoiceBalance(
      grandTotal: originalGrandTotal,
      previousPaid: 0.0,
      currentPaid: cumulativePaid,
      discount: fixedDiscount,
    );
    String status = 'Unpaid';
    if (remainingBalance <= 0.01 && originalGrandTotal > 0) {
      status = 'Paid';
    } else if (cumulativePaid > 0.01) {
      status = 'Partial';
    }

    return {
      'matchingInvoices': matching,
      'latestInvoice': latestInvoice,
      'cumulativePaid': CalculationService.roundStockQuantity(cumulativePaid, decimals: 2),
      'discount': CalculationService.roundStockQuantity(fixedDiscount, decimals: 2),
      'companyFreight': 0.0,
      'originalGrandTotal': originalGrandTotal,
      'remainingBalance': remainingBalance,
      'status': status,
    };
  }

  Future<int> savePurchaseInvoice({
    required Map<String, dynamic> invoiceData,
    required List<Map<String, dynamic>> items,
    String? idempotencyKey,
  }) async {
    final payload = <String, dynamic>{
      ...invoiceData,
      'items': items,
    };
    final created = await _api.createPurchaseInvoice(
      payload,
      idempotencyKey: idempotencyKey,
    );
    final rawId = created['id'];
    final int? invoiceId = rawId is int ? rawId : int.tryParse(rawId?.toString() ?? '');
    if (invoiceId == null || invoiceId <= 0) {
      throw Exception('Backend did not return a valid Purchase Invoice ID.');
    }

    purchaseInvoiceUpdateNotifier.value++;
    SyncService.notifyDataChanged();
    return invoiceId;
  }

  Future<void> updatePurchaseInvoice(
    int id, {
    required Map<String, dynamic> invoiceData,
    required List<Map<String, dynamic>> items,
  }) async {
    final payload = <String, dynamic>{
      ...invoiceData,
      'items': items,
    };
    await _api.updatePurchaseInvoice(id, payload);
    purchaseInvoiceUpdateNotifier.value++;
    SyncService.notifyDataChanged();
  }

  Future<void> deletePurchaseInvoice(int id) async {
    await _api.deletePurchaseInvoice(id);
    purchaseInvoiceUpdateNotifier.value++;
    SyncService.notifyDataChanged();
  }
}
