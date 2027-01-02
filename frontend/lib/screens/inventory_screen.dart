import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/api_service.dart';
import '../services/calculation_service.dart';
import '../services/format_service.dart';
import '../services/sync_service.dart';
import '../widgets/custom_scaffold.dart';
import '../widgets/form_validation_helper.dart';
import '../providers/company_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class InventoryScreen extends StatelessWidget {
  const InventoryScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const CustomScaffold(
      title: 'Inventory Status',
      requiredModule: 'inventory',
      body: StockTab(),
    );
  }
}

// --- Stock Status Tab ---
class StockTab extends StatefulWidget {
  const StockTab({super.key});

  @override
  State<StockTab> createState() => _StockTabState();
}

class _StockTabState extends State<StockTab> {
  List<dynamic> _products = [];
  bool _isLoading = true;
  DateTime? _selectedDate;
  String _defaultUnit = 'Primary';
  VoidCallback? _dataChangeListener;

  @override
  void initState() {
    super.initState();
    _loadData();
    _dataChangeListener = () {
      if (mounted) _loadData();
    };
    SyncService.dataChangeNotifier.addListener(_dataChangeListener!);
  }

  @override
  void dispose() {
    if (_dataChangeListener != null) {
      SyncService.dataChangeNotifier.removeListener(_dataChangeListener!);
    }
    super.dispose();
  }

  Future<void> _loadData() async {
    final api = Provider.of<ApiService>(context, listen: false);
    setState(() => _isLoading = true);
    try {
      final prefs = await SharedPreferences.getInstance();
      final unitPref = prefs.getString('default_inventory_unit') ?? 'Primary';

      List<dynamic> products;
      if (_selectedDate != null) {
        final endOfDay = DateTime(
          _selectedDate!.year,
          _selectedDate!.month,
          _selectedDate!.day,
          23,
          59,
          59,
        );
        products = await api.getStockAtDate(endOfDay.toIso8601String());
      } else {
        await api.reconcileStock(forceFromBills: false, notify: false);
        products = await api.getProducts();
      }

      setState(() {
        _products = products;
        _defaultUnit = unitPref;
        _isLoading = false;
      });
    } catch (e) {
      setState(() => _isLoading = false);
    }
  }

  Future<void> _showAdjustStockDialog(Map<String, dynamic> product) async {
    final primaryUnit = (product['primary_unit'] ?? 'Primary').toString().trim();
    final rawSecUnit = product['secondary_unit']?.toString().trim();
    final hasSecondary = CalculationService.hasSecondaryUnit(rawSecUnit);
    final api = Provider.of<ApiService>(context, listen: false);
    final pid = product['id'] is int
        ? product['id'] as int
        : int.parse(product['id'].toString());

    final breakdown = await api.getProductStockBreakdown(pid);
    if (!mounted) return;
    Map<String, dynamic>? savedResult;
    final submitted = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AdjustStockDialog(
        product: product,
        stockBreakdown: breakdown,
        onSave: ({
          required double adjustmentPrimary,
          double? adjustmentSecondary,
          double? openingStockPrimary,
          double? openingStockSecondary,
          required String reason,
          required String adjustmentDate,
          required String lastEditedUnit,
          required String idempotencyKey,
        }) async {
          final res = await api.createStockAdjustment(
            pid,
            adjustmentPrimary: adjustmentPrimary,
            adjustmentSecondary: adjustmentSecondary,
            openingStockPrimary: openingStockPrimary,
            openingStockSecondary: openingStockSecondary,
            reason: reason,
            adjustmentDate: adjustmentDate,
            lastEditedUnit: lastEditedUnit,
            idempotencyKey: idempotencyKey,
          );
          savedResult = {
            'primary': (res['stock_primary'] as num?)?.toDouble() ??
                ((product['stock_primary'] as num?)?.toDouble() ?? 0.0) + adjustmentPrimary,
            'secondary': (res['stock_secondary'] as num?)?.toDouble(),
          };
        },
      ),
    );

    if (submitted == true && savedResult != null && mounted) {
      final pDisplay = CalculationService.formatStockQuantity(savedResult!['primary'] as double);
      final sVal = savedResult!['secondary'] as double?;
      final summary = (hasSecondary && sVal != null)
          ? '$pDisplay $primaryUnit (${CalculationService.formatStockQuantity(sVal)} ${rawSecUnit!})'
          : '$pDisplay $primaryUnit';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Stock adjusted for ${CalculationService.formatProductDisplayName(product['name'], product: product)} • Current Stock: $summary'),
          backgroundColor: Colors.green,
        ),
      );
      _loadData();
    }
  }

  Future<void> _showProductStockDetailsDialog(Map<String, dynamic> product) async {
    final api = Provider.of<ApiService>(context, listen: false);
    final pid = product['id'] is int
        ? product['id'] as int
        : int.parse(product['id'].toString());
    final cp = Provider.of<CompanyProvider>(context, listen: false);
    final canEditAdj = cp.isSuperAdmin ||
        cp.hasPermission('inventory.adjustments', 'edit') ||
        cp.hasPermission('inventory.adjustments', 'manage') ||
        cp.hasPermission('inventory', 'update') ||
        cp.hasPermission('inventory', 'manage');
    final canCreateAdj = canEditAdj ||
        cp.hasPermission('inventory.adjustments', 'create') ||
        cp.hasPermission('inventory', 'create');

    final breakdown = await api.getProductStockBreakdown(pid);
    final ledger = await api.getInventoryLedger(productId: pid);
    if (!mounted) return;

    final pUnit = (product['primary_unit'] ?? 'Primary').toString().trim();
    final rawSec = product['secondary_unit']?.toString().trim();
    final hasSec = CalculationService.hasSecondaryUnit(rawSec);
    final sUnit = hasSec ? rawSec! : '';
    final bd = breakdown ?? <String, dynamic>{};
    final List<Map<String, dynamic>> adjustments = (bd['adjustments'] is List)
        ? (bd['adjustments'] as List).map((e) => Map<String, dynamic>.from(e as Map)).toList()
        : <Map<String, dynamic>>[];

    String fmtPair(dynamic priVal, dynamic secVal, {bool signed = false}) {
      final p = (priVal as num?)?.toDouble() ?? 0.0;
      final pSign = signed && p > 0 ? '+' : '';
      final pStr = '$pSign${CalculationService.formatStockQuantity(p)} $pUnit';
      if (!hasSec || secVal == null) return pStr;
      final s = (secVal as num).toDouble();
      final sSign = signed && s > 0 ? '+' : '';
      return '$pStr / $sSign${CalculationService.formatStockQuantity(s)} $sUnit';
    }

    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(CalculationService.formatProductDisplayName(product['name'], product: product)),
        content: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 560,
            maxHeight: MediaQuery.sizeOf(context).height * 0.75,
          ),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Formula: Opening + Purchases + Production − Consumption − Sales + Adjustments',
                  style: TextStyle(fontSize: 12, color: Colors.blueGrey.shade700, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 10),
                _detailRow('Opening Stock', fmtPair(bd['opening_stock_primary'] ?? product['opening_stock_primary'], bd['opening_stock_secondary'] ?? product['opening_stock_secondary'])),
                _detailRow('Purchases (+)', fmtPair(bd['purchases_primary'] ?? 0, bd['purchases_secondary'])),
                _detailRow('Production (+)', fmtPair(bd['production_primary'] ?? 0, bd['production_secondary'])),
                _detailRow('RM Consumption (−)', fmtPair(bd['rm_consumption_primary'] ?? 0, bd['rm_consumption_secondary'])),
                _detailRow('Sales (−)', fmtPair(bd['sales_primary'] ?? 0, bd['sales_secondary'])),
                if (((bd['manual_rm_primary'] as num?)?.toDouble() ?? 0.0).abs() > 1e-6)
                  _detailRow('Manual RM (±)', fmtPair(bd['manual_rm_primary'], bd['manual_rm_secondary'], signed: true)),
                _detailRow('Stock Adjustments (±)', fmtPair(bd['adjustments_primary'] ?? 0, bd['adjustments_secondary'], signed: true)),
                const Divider(),
                _detailRow(
                  'Calculated Current Stock',
                  fmtPair(bd['computed_stock_primary'] ?? product['stock_primary'], bd['computed_stock_secondary'] ?? product['stock_secondary']),
                  bold: true,
                ),
                const SizedBox(height: 16),
                const Text('Stock Adjustment History', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                const SizedBox(height: 6),
                if (adjustments.isEmpty)
                  const Text('No stock adjustment records yet.', style: TextStyle(color: Colors.grey, fontSize: 12))
                else
                  ...adjustments.map((adj) {
                    final isRev = adj['is_reversed'] == true || adj['status'] == 'Reversed' || adj['status'] == 'Corrected';
                    final isDark = Theme.of(context).brightness == Brightness.dark;
                    final adjId = adj['id'] is int ? adj['id'] as int : int.tryParse(adj['id']?.toString() ?? '');
                    return Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      color: isRev
                          ? (isDark ? Colors.white.withValues(alpha: 0.05) : Colors.grey.shade100)
                          : (isDark ? Colors.blue.withValues(alpha: 0.14) : Colors.blue.shade50),
                      child: Padding(
                        padding: const EdgeInsets.all(10),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Expanded(
                                  child: Text(
                                    '${FormatService.formatDate(adj['adjustment_date']?.toString())} • ${adj['status'] ?? 'Active'}',
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 12,
                                      color: isRev
                                          ? Theme.of(context).colorScheme.onSurfaceVariant
                                          : (isDark ? Colors.lightBlue.shade200 : Colors.blue.shade900),
                                      decoration: isRev ? TextDecoration.lineThrough : null,
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                Text(
                                  fmtPair(adj['adjustment_primary'], adj['adjustment_secondary'], signed: true),
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    color: isRev ? Colors.grey : Colors.teal.shade800,
                                    decoration: isRev ? TextDecoration.lineThrough : null,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text('Reason: ${adj['reason'] ?? '-'}', style: const TextStyle(fontSize: 12)),
                            Text(
                              'Stock: ${fmtPair(adj['previous_stock_primary'], adj['previous_stock_secondary'])} → ${fmtPair(adj['new_stock_primary'], adj['new_stock_secondary'])}',
                              style: TextStyle(fontSize: 11, color: Colors.blueGrey.shade700),
                            ),
                            if (adj['created_by_name'] != null)
                              Text('By: ${adj['created_by_name']}', style: const TextStyle(fontSize: 11, color: Colors.grey)),
                            if (isRev && adj['reversal_reason'] != null)
                              Text('Reversal: ${adj['reversal_reason']}', style: TextStyle(fontSize: 11, color: Colors.red.shade700)),
                            if (!isRev && canEditAdj && adjId != null)
                              Row(
                                mainAxisAlignment: MainAxisAlignment.end,
                                children: [
                                  TextButton.icon(
                                    icon: const Icon(Icons.edit, size: 15),
                                    label: const Text('Correct', style: TextStyle(fontSize: 12)),
                                    onPressed: () async {
                                      Navigator.pop(ctx);
                                      await _showCorrectAdjustmentDialog(product, adj, breakdown: bd);
                                    },
                                  ),
                                  TextButton.icon(
                                    icon: const Icon(Icons.undo, size: 15, color: Colors.red),
                                    label: const Text('Reverse', style: TextStyle(fontSize: 12, color: Colors.red)),
                                    onPressed: () async {
                                      await api.reverseStockAdjustment(adjId, reason: 'Reversed by user');
                                      if (!ctx.mounted) return;
                                      Navigator.pop(ctx);
                                      _loadData();
                                    },
                                  ),
                                ],
                              ),
                          ],
                        ),
                      ),
                    );
                  }),
                if (ledger.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  const Text('Recent Inventory Ledger Entries', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                  const SizedBox(height: 4),
                  ...ledger.take(10).map((lr) => Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Text(
                      '${lr['date'] ?? ''} • ${lr['source_module'] ?? ''} (${lr['transaction_type'] ?? ''}): ${lr['notes'] ?? ''}',
                      style: const TextStyle(fontSize: 11, color: Colors.black54),
                    ),
                  )),
                ],
              ],
            ),
          ),
        ),
        actions: [
          if (canCreateAdj)
            ElevatedButton.icon(
              icon: const Icon(Icons.tune, size: 16),
              label: const Text('Add Adjustment'),
              onPressed: () {
                Navigator.pop(ctx);
                _showAdjustStockDialog(product);
              },
            ),
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
        ],
      ),
    );
  }

  Future<void> _showCorrectAdjustmentDialog(
    Map<String, dynamic> product,
    Map<String, dynamic> existingAdj, {
    Map<String, dynamic>? breakdown,
  }) async {
    final api = Provider.of<ApiService>(context, listen: false);
    final adjId = existingAdj['id'] is int
        ? existingAdj['id'] as int
        : int.parse(existingAdj['id'].toString());
    final submitted = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AdjustStockDialog(
        product: product,
        stockBreakdown: breakdown,
        initialAdjustment: existingAdj,
        onSave: ({
          required double adjustmentPrimary,
          double? adjustmentSecondary,
          double? openingStockPrimary,
          double? openingStockSecondary,
          required String reason,
          required String adjustmentDate,
          required String lastEditedUnit,
          required String idempotencyKey,
        }) async {
          await api.correctStockAdjustment(
            adjId,
            adjustmentPrimary: adjustmentPrimary,
            adjustmentSecondary: adjustmentSecondary,
            reason: reason,
            adjustmentDate: adjustmentDate,
            lastEditedUnit: lastEditedUnit,
          );
        },
      ),
    );
    if (submitted == true && mounted) {
      _loadData();
    }
  }

  Future<void> _showCompanyAdjustmentHistoryDialog() async {
    final api = Provider.of<ApiService>(context, listen: false);
    final rows = await api.getCompanyStockAdjustments();
    if (!mounted) return;
    final prodById = <int, Map<String, dynamic>>{
      for (final p in _products)
        if (p['id'] != null) (p['id'] is int ? p['id'] as int : int.parse(p['id'].toString())): Map<String, dynamic>.from(p as Map),
    };
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Stock Adjustment History'),
        content: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 560,
            maxHeight: MediaQuery.sizeOf(context).height * 0.72,
          ),
          child: rows.isEmpty
              ? const Text('No stock adjustments recorded yet.')
              : ListView.builder(
                  shrinkWrap: true,
                  itemCount: rows.length,
                  itemBuilder: (_, idx) {
                    final r = rows[idx];
                    final pid = r['product_id'] is int ? r['product_id'] as int : int.tryParse(r['product_id']?.toString() ?? '');
                    final prod = pid != null ? prodById[pid] : null;
                    final pName = prod != null
                        ? CalculationService.formatProductDisplayName(prod['name'], product: prod)
                        : 'Product #${r['product_id']}';
                    final pUnit = prod?['primary_unit']?.toString() ?? '';
                    final sUnit = prod?['secondary_unit']?.toString() ?? '';
                    final adjP = (r['adjustment_primary'] as num?)?.toDouble() ?? 0.0;
                    final adjS = (r['adjustment_secondary'] as num?)?.toDouble();
                    final deltaStr = '${adjP > 0 ? '+' : ''}${CalculationService.formatStockQuantity(adjP)} $pUnit' +
                        (adjS != null && sUnit.isNotEmpty && sUnit.toLowerCase() != 'none'
                            ? ' / ${adjS > 0 ? '+' : ''}${CalculationService.formatStockQuantity(adjS)} $sUnit'
                            : '');
                    final isRev = r['is_reversed'] == true || r['status'] == 'Reversed' || r['status'] == 'Corrected';
                    return ListTile(
                      dense: true,
                      title: Text(
                        '$pName • $deltaStr',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          decoration: isRev ? TextDecoration.lineThrough : null,
                        ),
                      ),
                      subtitle: Text(
                        '${FormatService.formatDate(r['adjustment_date']?.toString())} • ${r['reason'] ?? '-'} (${r['status'] ?? 'Active'})',
                      ),
                    );
                  },
                ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
        ],
      ),
    );
  }

  Widget _detailRow(String label, String value, {bool bold = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Flexible(
            child: Text(label, style: TextStyle(fontSize: 13, fontWeight: bold ? FontWeight.bold : FontWeight.normal)),
          ),
          const SizedBox(width: 8),
          Text(
            value,
            style: TextStyle(
              fontSize: 13,
              fontWeight: bold ? FontWeight.bold : FontWeight.w600,
              color: bold ? Colors.blue.shade900 : null,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) return const Center(child: CircularProgressIndicator());

    // Group products by category
    Map<String, List<dynamic>> groupedProducts = {};
    for (var p in _products) {
      String category = 'Uncategorized';
      if (p['product_type'] != null && p['product_type']['name'] != null) {
        category = p['product_type']['name'];
      }
      groupedProducts.putIfAbsent(category, () => []).add(p);
    }

    final categories = groupedProducts.keys.toList()..sort();

    List<Widget> productWidgets = [];
    for (var category in categories) {
      productWidgets.add(
        Padding(
          padding: const EdgeInsets.all(16.0),
          child: Text(
            "$category Stock",
            style: const TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 18,
              color: Colors.blue,
            ),
          ),
        ),
      );

      productWidgets.addAll(
        groupedProducts[category]!.map((p) {
          final double pStock = (p['stock_primary'] as num? ?? 0.0).toDouble();
          final double convFactor = (p['conversion_factor'] as num? ?? 1.0).toDouble();
          final bool autoConv = p['auto_convert'] == null
              ? true
              : CalculationService.isProductAutoConvert(p);
          final double? savedSecStock = (p['stock_secondary'] as num?)?.toDouble();
          final double sStock = (autoConv && convFactor > 0)
              ? (pStock / convFactor)
              : (savedSecStock ?? (convFactor > 0 ? (pStock / convFactor) : pStock));
          final double openPri = (p['opening_stock_primary'] as num?)?.toDouble() ?? 0.0;
          final double? openSec = (p['opening_stock_secondary'] as num?)?.toDouble();
          final String sUnit = p['secondary_unit']?.toString() ?? '';
          final bool isNegative = pStock < 0;

          return Card(
            margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            elevation: isNegative ? 2 : 1,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
              side: isNegative ? BorderSide(color: Colors.red.shade300, width: 1.2) : BorderSide.none,
            ),
            child: ListTile(
              onTap: () => _showProductStockDetailsDialog(p),
              leading: Icon(
                isNegative ? Icons.warning : Icons.category,
                color: isNegative ? Colors.red : Colors.blue,
              ),
              title: Text(
                CalculationService.formatProductDisplayName(p['name'], product: p),
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              subtitle: (isNegative || openPri > 0 || (openSec ?? 0) > 0)
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (openPri > 0 || (openSec ?? 0) > 0)
                          Text(
                            sUnit.isNotEmpty && sUnit.toLowerCase() != 'none'
                                ? 'Opening: ${CalculationService.formatStockQuantity(openPri)} ${p['primary_unit']} / ${CalculationService.formatStockQuantity(openSec ?? (convFactor > 0 ? openPri / convFactor : 0.0))} $sUnit'
                                : 'Opening: ${CalculationService.formatStockQuantity(openPri)} ${p['primary_unit']}',
                            style: TextStyle(color: Colors.teal.shade700, fontSize: 11),
                          ),
                        if (isNegative)
                          Text(
                            'Negative stock: requires purchase or stock adjustment',
                            style: TextStyle(color: Colors.red.shade700, fontSize: 11),
                          ),
                      ],
                    )
                  : null,
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Stock values
                  Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      if (_defaultUnit == 'Secondary' && sUnit.isNotEmpty) ...[
                        Text(
                          "${CalculationService.formatStockQuantity(sStock)} $sUnit",
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                            color: isNegative ? Colors.red.shade800 : null,
                          ),
                        ),
                        Text(
                          "${CalculationService.formatStockQuantity(pStock)} ${p['primary_unit']}",
                          style: TextStyle(
                            fontSize: 11,
                            color: isNegative ? Colors.red.shade600 : Colors.grey,
                          ),
                        ),
                      ] else ...[
                        Text(
                          "${CalculationService.formatStockQuantity(pStock)} ${p['primary_unit']}",
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                            color: isNegative ? Colors.red.shade800 : null,
                          ),
                        ),
                        if (sUnit.isNotEmpty)
                          Text(
                            "${CalculationService.formatStockQuantity(sStock)} $sUnit",
                            style: TextStyle(
                              fontSize: 11,
                              color: isNegative ? Colors.red.shade600 : Colors.grey,
                            ),
                          ),
                      ],
                    ],
                  ),
                  if (Provider.of<CompanyProvider>(context, listen: false).isSuperAdmin ||
                      Provider.of<CompanyProvider>(context, listen: false).hasPermission('inventory.adjustments', 'create') ||
                      Provider.of<CompanyProvider>(context, listen: false).hasPermission('inventory.adjustments', 'manage') ||
                      Provider.of<CompanyProvider>(context, listen: false).hasPermission('inventory', 'update') ||
                      Provider.of<CompanyProvider>(context, listen: false).hasPermission('inventory', 'manage') ||
                      Provider.of<CompanyProvider>(context, listen: false).hasPermission('inventory', 'create')) ...[
                    const SizedBox(width: 4),
                    IconButton(
                      icon: const Icon(Icons.info_outline, color: Colors.blue),
                      tooltip: 'Stock Breakdown & History',
                      onPressed: () => _showProductStockDetailsDialog(p),
                    ),
                    IconButton(
                      icon: const Icon(Icons.tune, color: Colors.blueGrey),
                      tooltip: 'Add Stock Adjustment',
                      onPressed: () => _showAdjustStockDialog(p),
                    ),
                  ],
                ],
              ),
            ),
          );
        }).toList(),
      );
    }

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(8.0),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                _selectedDate == null
                    ? "Current Stock"
                    : "Stock As Of: ${FormatService.formatDate(_selectedDate)}",
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    alignment: WrapAlignment.end,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                  if (Provider.of<CompanyProvider>(context, listen: false).hasSuperAdminAuthority ||
                      Provider.of<CompanyProvider>(context, listen: false).hasPermission('inventory.adjustments', 'view') ||
                      Provider.of<CompanyProvider>(context, listen: false).hasPermission('inventory', 'read') ||
                      Provider.of<CompanyProvider>(context, listen: false).hasModuleAccess('inventory'))
                    OutlinedButton.icon(
                      icon: const Icon(Icons.history, size: 18),
                      label: const Text("History"),
                      onPressed: _showCompanyAdjustmentHistoryDialog,
                    ),
                  if (_selectedDate == null &&
                      (Provider.of<CompanyProvider>(context, listen: false).isSuperAdmin ||
                          Provider.of<CompanyProvider>(context, listen: false).hasPermission('inventory.adjustments', 'create') ||
                          Provider.of<CompanyProvider>(context, listen: false).hasPermission('inventory.adjustments', 'manage') ||
                          Provider.of<CompanyProvider>(context, listen: false).hasPermission('inventory', 'update') ||
                          Provider.of<CompanyProvider>(context, listen: false).hasPermission('inventory', 'manage')))
                    OutlinedButton.icon(
                      icon: const Icon(Icons.sync, size: 18),
                      label: const Text("Sync Stock"),
                      onPressed: () async {
                        final api = Provider.of<ApiService>(context, listen: false);
                        final messenger = ScaffoldMessenger.of(context);
                        final ok = await api.reconcileStock(forceFromBills: true, notify: false);
                        if (!mounted) return;
                        await _loadData();
                        if (!mounted) return;
                        messenger.showSnackBar(
                          SnackBar(
                            content: Text(
                              ok
                                  ? 'Stock recalculated from Opening, Purchases, Production, Sales & Adjustments'
                                  : 'Unable to recalculate stock from server',
                            ),
                            backgroundColor: ok ? Colors.green : Colors.orange,
                          ),
                        );
                      },
                    ),
                  if (_selectedDate != null)
                    IconButton(
                      icon: const Icon(Icons.clear, color: Colors.red),
                      onPressed: () {
                        setState(() => _selectedDate = null);
                        _loadData();
                      },
                    ),
                  ElevatedButton.icon(
                    icon: const Icon(Icons.calendar_month),
                    label: const Text("Select Date"),
                    onPressed: () async {
                      final d = await showDatePicker(
                        context: context,
                        initialDate: _selectedDate ?? DateTime.now(),
                        firstDate: DateTime(2000),
                        lastDate: DateTime.now(),
                      );
                      if (d != null) {
                        setState(() => _selectedDate = d);
                        _loadData();
                      }
                    },
                  ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        Expanded(child: ListView(children: [...productWidgets])),
      ],
    );
  }
}

typedef AdjustStockSaveCallback = Future<void> Function({
  required double adjustmentPrimary,
  double? adjustmentSecondary,
  double? openingStockPrimary,
  double? openingStockSecondary,
  required String reason,
  required String adjustmentDate,
  required String lastEditedUnit,
  required String idempotencyKey,
});

/// Dialog allowing editable Opening Stock, read-only auto-calculated Current Stock, and signed Stock Adjustment inputs.
class AdjustStockDialog extends StatefulWidget {
  final Map<String, dynamic> product;
  final AdjustStockSaveCallback onSave;
  final Map<String, dynamic>? stockBreakdown;
  final Map<String, dynamic>? initialAdjustment;

  const AdjustStockDialog({
    super.key,
    required this.product,
    required this.onSave,
    this.stockBreakdown,
    this.initialAdjustment,
  });

  @override
  State<AdjustStockDialog> createState() => _AdjustStockDialogState();
}

class _AdjustStockDialogState extends State<AdjustStockDialog> {
  final _coordinator = FormValidationCoordinator();
  late final TextEditingController _openingPrimaryCtrl;
  late final TextEditingController _openingSecondaryCtrl;
  late final TextEditingController _adjPrimaryCtrl;
  late final TextEditingController _adjSecondaryCtrl;
  late final TextEditingController _reasonCtrl;

  late final String _productName;
  late final String _productType;
  late final String _primaryUnit;
  late final String _secondaryUnit;
  late final bool _hasSecondary;
  late final double _convFactor;
  late final bool _hasValidConv;
  late final bool _autoSyncUnits;

  late final double _openingPrimary;
  late final double? _openingSecondary;
  late final double _baseCurrentPrimary;
  late final double? _baseCurrentSecondary;
  late DateTime _adjustmentDate;
  late final String _idempotencyKey;

  bool _isUpdating = false;
  bool _isSubmitting = false;
  String _lastEditedUnit = 'primary';
  String? _submitError;

  @override
  void initState() {
    super.initState();
    _productName = CalculationService.formatProductDisplayName(widget.product['name'], product: widget.product);
    _productType = (widget.product['product_type'] is Map
            ? widget.product['product_type']['name']
            : (widget.stockBreakdown?['product_type'] ?? widget.product['type_name']))
        ?.toString()
        .trim() ?? 'General';
    _primaryUnit = (widget.product['primary_unit'] ?? 'Primary').toString().trim();
    final rawSec = widget.product['secondary_unit']?.toString().trim();
    _hasSecondary = CalculationService.hasSecondaryUnit(rawSec);
    _secondaryUnit = _hasSecondary ? rawSec! : 'None';
    _convFactor = (widget.product['conversion_factor'] as num?)?.toDouble() ?? 1.0;
    _hasValidConv = CalculationService.isValidConversionFactor(_convFactor);
    final rawAc = widget.product['auto_convert'];
    _autoSyncUnits = rawAc == null ? true : CalculationService.isProductAutoConvert(widget.product);

    final bd = widget.stockBreakdown;
    final rawOpenPri = (bd?['opening_stock_primary'] as num?)?.toDouble() ??
        (widget.product['opening_stock_primary'] as num?)?.toDouble();
    final hasExplicitOpeningPri = rawOpenPri != null && rawOpenPri > 0;
    _openingPrimary = rawOpenPri ?? 0.0;
    final rawOpenSec = (bd?['opening_stock_secondary'] as num?)?.toDouble() ??
        (widget.product['opening_stock_secondary'] as num?)?.toDouble();
    _openingSecondary = _hasSecondary
        ? (_autoSyncUnits && _hasValidConv
            ? (hasExplicitOpeningPri
                ? CalculationService.convertPrimaryToSecondary(_openingPrimary, _convFactor)
                : null)
            : ((rawOpenSec != null && rawOpenSec > 0)
                ? rawOpenSec
                : (hasExplicitOpeningPri && _hasValidConv
                    ? CalculationService.convertPrimaryToSecondary(_openingPrimary, _convFactor)
                    : null)))
        : null;

    final rawCompPri = (bd?['computed_stock_primary'] as num?)?.toDouble() ??
        (widget.product['stock_primary'] as num?)?.toDouble() ??
        0.0;
    final rawCompSec = (bd?['computed_stock_secondary'] as num?)?.toDouble() ??
        (widget.product['stock_secondary'] as num?)?.toDouble();
    final initAdj = widget.initialAdjustment;
    final double initAdjPri = initAdj != null ? ((initAdj['adjustment_primary'] as num?)?.toDouble() ?? 0.0) : 0.0;
    final double? initAdjSec = initAdj != null && initAdj['adjustment_secondary'] != null
        ? (initAdj['adjustment_secondary'] as num).toDouble()
        : (_hasSecondary ? 0.0 : null);

    // When correcting an existing active adjustment, base stock excludes the replaced adjustment's delta
    _baseCurrentPrimary = initAdj != null && initAdj['is_reversed'] != true
        ? double.parse((rawCompPri - initAdjPri).toStringAsFixed(4))
        : rawCompPri;
    final double? curSec = _hasSecondary
        ? (_autoSyncUnits && _hasValidConv
            ? CalculationService.convertPrimaryToSecondary(_baseCurrentPrimary, _convFactor)
            : ((rawCompSec ??
                    (_hasValidConv
                        ? CalculationService.convertPrimaryToSecondary(rawCompPri, _convFactor)
                        : 0.0)) -
                (initAdj != null && initAdj['is_reversed'] != true ? (initAdjSec ?? 0.0) : 0.0)))
        : null;
    _baseCurrentSecondary = curSec;

    _openingPrimaryCtrl = TextEditingController(
      text: hasExplicitOpeningPri
          ? CalculationService.formatStockQuantity(_openingPrimary)
          : '0',
    );
    _openingSecondaryCtrl = TextEditingController(
      text: _hasSecondary
          ? (_openingSecondary != null && _openingSecondary! > 0
              ? CalculationService.formatStockQuantity(_openingSecondary!)
              : '0')
          : '',
    );
    _adjPrimaryCtrl = TextEditingController(
      text: initAdj != null ? CalculationService.formatStockQuantity(initAdjPri) : '',
    );
    _adjSecondaryCtrl = TextEditingController(
      text: _hasSecondary
          ? (initAdj != null && initAdjSec != null
              ? CalculationService.formatStockQuantity(initAdjSec)
              : '')
          : '',
    );
    _reasonCtrl = TextEditingController(
      text: initAdj?['reason']?.toString() ?? '',
    );
    final parsedInitDate = FormatService.tryParseDate(initAdj?['adjustment_date']?.toString());
    _adjustmentDate = parsedInitDate ?? DateTime.now();
    _idempotencyKey = 'adj_${widget.product['id']}_${DateTime.now().microsecondsSinceEpoch}';
  }

  @override
  void dispose() {
    _coordinator.dispose();
    _openingPrimaryCtrl.dispose();
    _openingSecondaryCtrl.dispose();
    _adjPrimaryCtrl.dispose();
    _adjSecondaryCtrl.dispose();
    _reasonCtrl.dispose();
    super.dispose();
  }

  void _setCtrlText(TextEditingController ctrl, String text) {
    ctrl.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  double _parseSignedOrZero(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty || trimmed == '-' || trimmed == '+') return 0.0;
    final parsed = double.tryParse(trimmed);
    return (parsed != null && parsed.isFinite) ? parsed : 0.0;
  }

  double _parseNonNegOr(String text, double fallback) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return 0.0;
    final parsed = double.tryParse(trimmed);
    return (parsed != null && parsed.isFinite && parsed >= 0) ? parsed : fallback;
  }

  void _onOpeningChanged(String rawValue, {required bool fromPrimary}) {
    if (_isUpdating) return;
    setState(() => _submitError = null);
    if (!_autoSyncUnits || !_hasSecondary || !_hasValidConv) return;

    final targetCtrl = fromPrimary ? _openingSecondaryCtrl : _openingPrimaryCtrl;
    _isUpdating = true;
    try {
      final trimmed = rawValue.trim();
      if (trimmed.isEmpty) {
        _setCtrlText(targetCtrl, '');
        return;
      }
      final parsed = double.tryParse(trimmed);
      if (parsed == null || !parsed.isFinite || parsed < 0) return;
      final converted = fromPrimary
          ? CalculationService.roundStockQuantity(parsed / _convFactor)
          : CalculationService.roundStockQuantity(parsed * _convFactor);
      _setCtrlText(targetCtrl, CalculationService.formatStockQuantity(converted));
    } finally {
      _isUpdating = false;
    }
  }

  String? _validateOpeningQuantity(String? value, String unitLabel) {
    final trimmed = value?.trim() ?? '';
    if (trimmed.isEmpty) return null; // treated as 0 default
    final parsed = double.tryParse(trimmed);
    if (parsed == null || !parsed.isFinite) return 'Enter a valid number for Opening $unitLabel';
    if (parsed < 0) return 'Opening quantity cannot be negative';
    return null;
  }

  void _onAdjustmentChanged(String rawValue, {required bool fromPrimary}) {
    if (_isUpdating) return;
    _lastEditedUnit = fromPrimary ? 'primary' : 'secondary';
    setState(() => _submitError = null);

    if (!_autoSyncUnits || !_hasSecondary || !_hasValidConv) return;

    final targetCtrl = fromPrimary ? _adjSecondaryCtrl : _adjPrimaryCtrl;
    _isUpdating = true;
    try {
      final trimmed = rawValue.trim();
      if (trimmed.isEmpty) {
        _setCtrlText(targetCtrl, '');
        return;
      }
      if (trimmed == '-' || trimmed == '+') return;
      final parsed = double.tryParse(trimmed);
      if (parsed == null || !parsed.isFinite) return;
      final converted = fromPrimary
          ? CalculationService.roundStockQuantity(parsed / _convFactor)
          : CalculationService.roundStockQuantity(parsed * _convFactor);
      _setCtrlText(targetCtrl, CalculationService.formatStockQuantity(converted));
    } finally {
      _isUpdating = false;
    }
  }

  String? _validateSignedQuantity(String? value, String unitLabel) {
    final trimmed = value?.trim() ?? '';
    if (trimmed.isEmpty) return null; // treated as 0
    final parsed = double.tryParse(trimmed);
    if (parsed == null || !parsed.isFinite) return 'Enter a valid number for $unitLabel';
    return null;
  }

  Future<void> _handleSave() async {
    if (_isSubmitting) return;
    if (_autoSyncUnits && _hasSecondary && !_hasValidConv) {
      setState(() {
        _submitError =
            'Invalid product conversion ratio ($_convFactor). Configure a valid conversion factor before adjusting stock.';
      });
      return;
    }
    if (!await _coordinator.validateAndFocus()) return;
    if (!mounted) return;

    final double newOpenPri = CalculationService.roundStockQuantity(
      _parseNonNegOr(_openingPrimaryCtrl.text, _openingPrimary),
    );
    final double? newOpenSec = _hasSecondary
        ? CalculationService.roundStockQuantity(
            _parseNonNegOr(_openingSecondaryCtrl.text, _openingSecondary ?? 0.0),
          )
        : null;
    final bool openingChanged = (newOpenPri - _openingPrimary).abs() > 1e-6 ||
        (_hasSecondary &&
            newOpenSec != null &&
            (newOpenSec - (_openingSecondary ?? 0.0)).abs() > 1e-6);

    final rawPriText = _adjPrimaryCtrl.text.trim();
    final rawSecText = _adjSecondaryCtrl.text.trim();
    final double parsedPri = rawPriText.isEmpty ? 0.0 : (double.tryParse(rawPriText) ?? 0.0);
    final double? parsedSec = _hasSecondary
        ? (rawSecText.isEmpty ? 0.0 : (double.tryParse(rawSecText) ?? 0.0))
        : null;

    double adjPri;
    double? adjSec;
    if (_hasSecondary && _autoSyncUnits) {
      if (_lastEditedUnit == 'secondary') {
        adjSec = CalculationService.roundStockQuantity(parsedSec ?? 0.0);
        adjPri = CalculationService.roundStockQuantity(adjSec * _convFactor);
      } else {
        adjPri = CalculationService.roundStockQuantity(parsedPri);
        adjSec = CalculationService.roundStockQuantity(adjPri / _convFactor);
      }
    } else {
      adjPri = CalculationService.roundStockQuantity(parsedPri);
      adjSec = _hasSecondary ? CalculationService.roundStockQuantity(parsedSec ?? 0.0) : null;
    }

    final bool hasDelta = adjPri.abs() >= 1e-9 || (adjSec != null && adjSec.abs() >= 1e-9);
    if (!hasDelta && !openingChanged) {
      setState(() {
        _submitError = 'Enter a non-zero adjustment quantity or change Opening Stock.';
      });
      return;
    }

    final reason = _reasonCtrl.text.trim();
    if (hasDelta && reason.isEmpty) {
      setState(() {
        _submitError = 'Adjustment Reason is required.';
      });
      return;
    }
    final effectiveReason = reason.isNotEmpty ? reason : 'Opening Stock Update';

    setState(() {
      _isSubmitting = true;
      _submitError = null;
    });

    try {
      await widget.onSave(
        adjustmentPrimary: adjPri,
        adjustmentSecondary: adjSec,
        openingStockPrimary: openingChanged ? newOpenPri : null,
        openingStockSecondary: openingChanged ? newOpenSec : null,
        reason: effectiveReason,
        adjustmentDate: FormatService.toIsoDate(_adjustmentDate),
        lastEditedUnit: _lastEditedUnit,
        idempotencyKey: _idempotencyKey,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _submitError = e.toString().replaceAll('Exception:', '').trim();
      });
    }
  }

  Widget _readOnlyBox(String label, String value, {Key? fieldKey, Color? fillColor, Color? textColor}) {
    return InputDecorator(
      key: fieldKey,
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
        filled: true,
        fillColor: fillColor ?? Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
        isDense: true,
      ),
      child: Text(
        value,
        style: TextStyle(
          fontWeight: FontWeight.w600,
          color: textColor ?? Theme.of(context).colorScheme.onSurface,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final double curOpenPri = _parseNonNegOr(_openingPrimaryCtrl.text, _openingPrimary);
    final double? curOpenSec = _hasSecondary
        ? _parseNonNegOr(_openingSecondaryCtrl.text, _openingSecondary ?? 0.0)
        : null;
    final double openDeltaPri = curOpenPri - _openingPrimary;
    final double openDeltaSec = _hasSecondary ? ((curOpenSec ?? 0.0) - (_openingSecondary ?? 0.0)) : 0.0;

    final double adjPri = _parseSignedOrZero(_adjPrimaryCtrl.text);
    final double adjSec = _hasSecondary ? _parseSignedOrZero(_adjSecondaryCtrl.text) : 0.0;
    final double previewPri = CalculationService.roundStockQuantity(_baseCurrentPrimary + openDeltaPri + adjPri);
    final double? previewSec = _hasSecondary
        ? (_autoSyncUnits && _hasValidConv
            ? CalculationService.roundStockQuantity(previewPri / _convFactor)
            : CalculationService.roundStockQuantity((_baseCurrentSecondary ?? 0.0) + openDeltaSec + adjSec))
        : null;

    final String baseCurrentText = _hasSecondary && _baseCurrentSecondary != null
        ? '${CalculationService.formatStockQuantity(_baseCurrentPrimary)} $_primaryUnit / ${CalculationService.formatStockQuantity(_baseCurrentSecondary!)} $_secondaryUnit'
        : '${CalculationService.formatStockQuantity(_baseCurrentPrimary)} $_primaryUnit';
    final String previewCurrentText = _hasSecondary && previewSec != null
        ? '${CalculationService.formatStockQuantity(previewPri)} $_primaryUnit / ${CalculationService.formatStockQuantity(previewSec)} $_secondaryUnit'
        : '${CalculationService.formatStockQuantity(previewPri)} $_primaryUnit';

    final bool isEditingExisting = widget.initialAdjustment != null;
    final bd = widget.stockBreakdown;

    return AlertDialog(
      title: Text(isEditingExisting ? 'Correct Stock Adjustment' : 'Adjust Stock / Opening Balance'),
      content: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 480,
          maxHeight: MediaQuery.sizeOf(context).height * 0.78,
        ),
        child: SingleChildScrollView(
          child: Form(
            key: _coordinator.formKey,
            autovalidateMode: _coordinator.autovalidateMode,
            onChanged: _coordinator.onFormChanged,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Padding(
                  padding: EdgeInsets.only(bottom: 8),
                  child: AppRequiredLegend(),
                ),
                ValidationSummaryBanner(coordinator: _coordinator),
                // 1. Product Name
                _readOnlyBox('1. Product Name', _productName, fieldKey: const Key('adjust_product_name_readonly')),
                const SizedBox(height: 10),
                // 2. Product Type
                _readOnlyBox('2. Product Type', _productType, fieldKey: const Key('adjust_product_type_readonly')),
                const SizedBox(height: 10),
                // 3. Primary Unit & 4. Secondary Unit
                Row(
                  children: [
                    Expanded(
                      child: _readOnlyBox('3. Primary Unit', _primaryUnit, fieldKey: const Key('adjust_primary_unit_readonly')),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _readOnlyBox('4. Secondary Unit', _secondaryUnit, fieldKey: const Key('adjust_secondary_unit_readonly')),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                // 5. Opening Stock (Editable)
                Row(
                  children: [
                    Expanded(
                      child: TextFormField(
                        key: const Key('adjust_opening_primary_field'),
                        controller: _openingPrimaryCtrl,
                        enabled: !_isSubmitting && !isEditingExisting,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: InputDecoration(
                          labelText: '5. Opening ($_primaryUnit)',
                          hintText: '0',
                          border: const OutlineInputBorder(),
                          isDense: true,
                        ),
                        onTap: () {
                          if (_openingPrimaryCtrl.text.trim() == '0') {
                            _openingPrimaryCtrl.clear();
                          }
                        },
                        onChanged: (val) => _onOpeningChanged(val, fromPrimary: true),
                        validator: (val) => _validateOpeningQuantity(val, _primaryUnit),
                      ),
                    ),
                    if (_hasSecondary) ...[
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextFormField(
                          key: const Key('adjust_opening_secondary_field'),
                          controller: _openingSecondaryCtrl,
                          enabled: !_isSubmitting && !isEditingExisting && (!_autoSyncUnits || _hasValidConv),
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: InputDecoration(
                            labelText: '5. Opening ($_secondaryUnit)',
                            hintText: '0',
                            border: const OutlineInputBorder(),
                            isDense: true,
                          ),
                          onTap: () {
                            if (_openingSecondaryCtrl.text.trim() == '0') {
                              _openingSecondaryCtrl.clear();
                            }
                          },
                          onChanged: (val) => _onOpeningChanged(val, fromPrimary: false),
                          validator: (val) => _validateOpeningQuantity(val, _secondaryUnit),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 10),
                // 6. Current Stock – Read Only (with live preview & formula)
                _readOnlyBox(
                  '6. Current Stock (Read Only)',
                  'Current: $baseCurrentText\nPreview After Adjustment: $previewCurrentText',
                  fieldKey: const Key('adjust_current_stock_readonly'),
                  fillColor: previewPri < 0 ? Colors.red.shade50 : Colors.blue.shade50,
                  textColor: previewPri < 0 ? Colors.red.shade900 : Colors.blue.shade900,
                ),
                if (bd != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    () {
                      final p = (bd['purchases_primary'] as num?)?.toDouble() ?? 0.0;
                      final pr = (bd['production_primary'] as num?)?.toDouble() ?? 0.0;
                      final rm = (bd['rm_consumption_primary'] as num?)?.toDouble() ?? 0.0;
                      final s = (bd['sales_primary'] as num?)?.toDouble() ?? 0.0;
                      final a = (bd['adjustments_primary'] as num?)?.toDouble() ?? 0.0;
                      return 'Formula: Opening (${CalculationService.formatStockQuantity(curOpenPri)}) + Pur (${CalculationService.formatStockQuantity(p)}) + Prod (${CalculationService.formatStockQuantity(pr)}) − Cons (${CalculationService.formatStockQuantity(rm)}) − Sales (${CalculationService.formatStockQuantity(s)}) + Adj (${CalculationService.formatStockQuantity(a)})';
                    }(),
                    style: TextStyle(fontSize: 11, color: Colors.blueGrey.shade700),
                  ),
                ],
                if (_hasSecondary && !_hasValidConv) ...[
                  const SizedBox(height: 8),
                  Text(
                    'Invalid conversion ratio ($_convFactor). Update product configuration first.',
                    style: TextStyle(color: Colors.orange.shade900, fontSize: 12),
                  ),
                ],
                const SizedBox(height: 14),
                // 7. Primary Unit Adjustment
                TextFormField(
                  key: const Key('adjust_primary_field'),
                  controller: _adjPrimaryCtrl,
                  enabled: !_isSubmitting,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
                  decoration: appInputDecoration(
                    label: '7. Primary Unit Adjustment ($_primaryUnit)',
                    hintText: 'Enter adjustment (e.g. +10 or -5)',
                    helperText: _hasSecondary && _autoSyncUnits
                        ? 'Auto Convert ON: + add or − deduct $_primaryUnit (auto-updates $_secondaryUnit)'
                        : 'Enter positive (+10) or negative (-5) $_primaryUnit adjustment independently',
                  ),
                  onChanged: (val) => _onAdjustmentChanged(val, fromPrimary: true),
                  validator: (val) => _validateSignedQuantity(val, _primaryUnit),
                ),
                // 8. Secondary Unit Adjustment
                if (_hasSecondary) ...[
                  const SizedBox(height: 12),
                  TextFormField(
                    key: const Key('adjust_secondary_field'),
                    controller: _adjSecondaryCtrl,
                    enabled: !_isSubmitting && (!_autoSyncUnits || _hasValidConv),
                    keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
                    decoration: appInputDecoration(
                      label: '8. Secondary Unit Adjustment ($_secondaryUnit)',
                      hintText: 'Enter adjustment (e.g. +1 or -1)',
                      helperText: _autoSyncUnits
                          ? 'Auto Convert ON: + add or − deduct $_secondaryUnit (1 $_secondaryUnit = ${CalculationService.formatStockQuantity(_convFactor)} $_primaryUnit)'
                          : 'Auto Convert OFF: independent $_secondaryUnit adjustment (+1 or -1)',
                    ),
                    onChanged: (val) => _onAdjustmentChanged(val, fromPrimary: false),
                    validator: (val) => _validateSignedQuantity(val, _secondaryUnit),
                  ),
                ],
                const SizedBox(height: 12),
                // 9. Adjustment Reason
                TextFormField(
                  key: const Key('adjust_reason_field'),
                  controller: _reasonCtrl,
                  enabled: !_isSubmitting,
                  decoration: appInputDecoration(
                    label: '9. Adjustment Reason',
                    required: true,
                    hintText: 'Enter reason (e.g. Damage, Physical Count)',
                    helperText: 'Required for Stock Adjustments (e.g. Shrinkage, Damage, Physical Count)',
                  ),
                  validator: (v) {
                    final pri = double.tryParse(_adjPrimaryCtrl.text.trim()) ?? 0.0;
                    final sec = _hasSecondary ? (double.tryParse(_adjSecondaryCtrl.text.trim()) ?? 0.0) : 0.0;
                    if ((pri.abs() >= 1e-9 || sec.abs() >= 1e-9) && (v == null || v.trim().isEmpty)) {
                      return 'Adjustment Reason is required';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 12),
                // 10. Adjustment Date
                InkWell(
                  key: const Key('adjust_date_field'),
                  onTap: _isSubmitting
                      ? null
                      : () async {
                          final picked = await showDatePicker(
                            context: context,
                            initialDate: _adjustmentDate,
                            firstDate: DateTime(2000),
                            lastDate: DateTime(2100),
                          );
                          if (picked != null && mounted) {
                            setState(() => _adjustmentDate = picked);
                          }
                        },
                  child: InputDecorator(
                    decoration: const InputDecoration(
                      labelText: '10. Adjustment Date',
                      border: OutlineInputBorder(),
                      suffixIcon: Icon(Icons.calendar_today, size: 18),
                    ),
                    child: Text(FormatService.formatDate(_adjustmentDate)),
                  ),
                ),
                if (_submitError != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    _submitError!,
                    style: TextStyle(
                      color: Colors.red.shade700,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          key: const Key('adjust_cancel_button'),
          onPressed: _isSubmitting ? null : () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        // 11. Save Adjustment button
        ElevatedButton(
          key: const Key('adjust_save_button'),
          onPressed: _isSubmitting ? null : _handleSave,
          style: ElevatedButton.styleFrom(
            backgroundColor: Colors.blue,
            foregroundColor: Colors.white,
          ),
          child: _isSubmitting
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                )
              : const Text('Save Adjustment'),
        ),
      ],
    );
  }
}
