import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/api_service.dart';
import '../providers/company_provider.dart';
import '../widgets/app_standard_dropdown.dart';
import '../widgets/contextual_lookup_dropdown.dart';
import '../widgets/form_validation_helper.dart';
import '../services/purchase_invoice_service.dart';
import '../services/pdf_invoice_service.dart';
import '../widgets/bulk_payment_dialog.dart';
import '../widgets/invoice_payment_dialog.dart';
import '../widgets/invoice_payment_history_card.dart';
import '../widgets/party_balance_summary_card.dart';
import '../widgets/remark_display.dart';
import '../widgets/styled_tab_bar.dart';
import '../widgets/dual_unit_item_total_control.dart';
import 'purchase_invoice_screen.dart';
import 'financial_period_ledger_screen.dart';
import 'party_detail_screen.dart';
import 'party_management_screen.dart';

import 'dart:convert';
import '../services/calculation_service.dart';
import '../services/format_service.dart';
import '../services/sync_service.dart';

class PurchaseTab extends StatefulWidget {
  final ValueListenable<int>? refreshTrigger;
  const PurchaseTab({super.key, this.refreshTrigger});

  static final ValueNotifier<int> purchaseUpdateNotifier = ValueNotifier<int>(0);

  @override
  State<PurchaseTab> createState() => _PurchaseTabState();
}

class _PurchaseTabState extends State<PurchaseTab> with SingleTickerProviderStateMixin {
  late final TabController _nestedController;
  final ValueNotifier<int> _ordersRefresh = ValueNotifier<int>(0);
  final ValueNotifier<int> _invoicesRefresh = ValueNotifier<int>(0);

  @override
  void initState() {
    super.initState();
    _nestedController = TabController(length: 3, vsync: this);
    widget.refreshTrigger?.addListener(_onParentRefresh);
  }

  @override
  void didUpdateWidget(covariant PurchaseTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshTrigger != widget.refreshTrigger) {
      oldWidget.refreshTrigger?.removeListener(_onParentRefresh);
      widget.refreshTrigger?.addListener(_onParentRefresh);
    }
  }

  void _onParentRefresh() {
    if (_nestedController.index == 0) {
      _ordersRefresh.value++;
    } else if (_nestedController.index == 1) {
      _invoicesRefresh.value++;
    } else {
      PurchaseTab.purchaseUpdateNotifier.value++;
    }
  }

  @override
  void dispose() {
    widget.refreshTrigger?.removeListener(_onParentRefresh);
    _nestedController.dispose();
    _ordersRefresh.dispose();
    _invoicesRefresh.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        AppStyledTabBar(
          isSecondary: true,
          controller: _nestedController,
          tabs: const [
            Tab(
              height: 40,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.shopping_cart, size: 17),
                  SizedBox(width: 6),
                  Flexible(child: Text('Purchases', maxLines: 1, overflow: TextOverflow.ellipsis)),
                ],
              ),
            ),
            Tab(
              height: 40,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.receipt, size: 17),
                  SizedBox(width: 6),
                  Flexible(child: Text('Purchases Invoices', maxLines: 1, overflow: TextOverflow.ellipsis)),
                ],
              ),
            ),
            Tab(
              height: 40,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.business_outlined, size: 17),
                  SizedBox(width: 6),
                  Flexible(child: Text('Vendors', maxLines: 1, overflow: TextOverflow.ellipsis)),
                ],
              ),
            ),
          ],
        ),
        Expanded(
          child: TabBarView(
            controller: _nestedController,
            children: [
              PurchaseListTab(refreshTrigger: _ordersRefresh),
              PurchaseInvoicesTab(refreshTrigger: _invoicesRefresh),
              const VendorsTab(),
            ],
          ),
        ),
      ],
    );
  }
}

bool _isRawMaterialProduct(dynamic prod) {
  if (prod == null) return false;
  final typeName = (prod['type_name'] ?? prod['product_type']?['name'] ?? '').toString().toLowerCase().trim();
  if (typeName.contains('finished') || typeName.contains('finish') || typeName.contains('by-product') || typeName.contains('byproduct') || typeName.contains('waste')) {
    return false;
  }
  if (typeName.contains('raw') || typeName.contains('material') || typeName == 'rm') return true;
  final typeId = prod['type_id'] ?? prod['product_type']?['id'];
  if (typeId == 2 || typeId == '2') return true;
  final name = (prod['name'] ?? '').toString().toLowerCase();
  if (name.contains('raw husk') || name.contains('raw coconut') || name.contains('coconut husk')) return true;
  return false;
}

Color _getPurchaseStatusColor(String status) {
  switch (status) {
    case 'Paid':
      return Colors.green;
    case 'Partial':
      return Colors.orange;
    default:
      return Colors.red;
  }
}

String _formatPurchaseNumber(num? val) {
  if (val == null) return '0';
  final d = val.toDouble();
  return d == d.roundToDouble() ? d.toInt().toString() : d.toStringAsFixed(2);
}

String _formatPurchaseQuantity(dynamic item, {bool includeEquivalent = false}) {
  final p = item['product'] ?? {};
  final secUnit = p['secondary_unit']?.toString().trim() ?? '';
  final unitType = item['unit_type']?.toString().trim() ?? '';
  final bool useSec = secUnit.isNotEmpty && unitType == secUnit;
  final num? mainQty = (useSec ? item['quantity_secondary'] : item['quantity_primary']) as num?;
  final unitLabel = unitType.isNotEmpty ? unitType : (p['primary_unit'] ?? '');
  final mainStr = '${_formatPurchaseNumber(mainQty)} $unitLabel'.trim();
  if (includeEquivalent && secUnit.isNotEmpty && secUnit.toLowerCase() != 'none') {
    final num? eqQty = (useSec ? item['quantity_primary'] : item['quantity_secondary']) as num?;
    final eqUnit = useSec ? (p['primary_unit'] ?? '') : secUnit;
    if (eqQty != null && eqQty > 0 && eqUnit.toString().isNotEmpty) {
      return '$mainStr (${_formatPurchaseNumber(eqQty)} $eqUnit)';
    }
  }
  return mainStr;
}

Future<bool> _confirmAndDeletePurchase(BuildContext context, int id) async {
  final confirm = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text("Confirm Delete"),
      content: const SingleChildScrollView(
        child: Text(
          "Are you sure? This will reverse stock and remove any linked purchase invoices and ledger entries.",
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text("Cancel"),
        ),
        ElevatedButton(
          onPressed: () => Navigator.pop(context, true),
          style: ElevatedButton.styleFrom(
            backgroundColor: Colors.red,
            foregroundColor: Colors.white,
          ),
          child: const Text("Delete"),
        ),
      ],
    ),
  );
  if (confirm == true && context.mounted) {
    try {
      await Provider.of<ApiService>(context, listen: false).deleteRawMaterial(id);
      PurchaseTab.purchaseUpdateNotifier.value++;
      PurchaseInvoiceService.purchaseInvoiceUpdateNotifier.value++;
      return true;
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Failed to delete purchase: ${e.toString().replaceAll('Exception:', '').trim()}',
            ),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }
  return false;
}

Future<bool> _showPurchaseAddEditDialog(
  BuildContext context, {
  required List<dynamic> products,
  required List<dynamic> vendors,
  required List<dynamic> employees,
  dynamic item,
}) async {
  final saved = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => PurchaseAddEditDialog(
      products: products,
      vendors: vendors,
      employees: employees,
      item: item is Map ? Map<String, dynamic>.from(item) : null,
    ),
  );
  return saved == true;
}

// --- TAB 1: PURCHASES (ENTRY & LIST) ---
class PurchaseListTab extends StatefulWidget {
  final ValueListenable<int>? refreshTrigger;
  const PurchaseListTab({super.key, this.refreshTrigger});
  @override
  State<PurchaseListTab> createState() => _PurchaseListTabState();
}

class _PurchaseListTabState extends State<PurchaseListTab> {
  List<dynamic> _items = [];
  List<dynamic> _products = [];
  List<dynamic> _employees = [];
  List<dynamic> _vendors = [];
  List<Map<String, dynamic>> _purchaseInvoices = [];
  bool _isLoading = true;

  DateTime? _startDate;
  DateTime? _endDate;
  int? _selectedVendorId;

  void _showFilterSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) => StatefulBuilder(
        builder: (context, setSheetState) => SafeArea(
          child: SingleChildScrollView(
            padding: EdgeInsets.only(
              left: 20,
              right: 20,
              top: 20,
              bottom: MediaQuery.viewInsetsOf(context).bottom + 20,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Expanded(
                      child: Text(
                        "Filter Purchases",
                        style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                AppStandardDropdown<int?>(
                  value: _selectedVendorId,
                  items: <int?>[
                    null,
                    ..._vendors.map((v) => v['id'] as int?),
                  ],
                  labelText: 'Vendor',
                  hintText: 'All Vendors',
                  itemLabel: (vid) {
                    if (vid == null) return 'All Vendors';
                    final v = _vendors.firstWhere(
                      (item) => item['id'] == vid,
                      orElse: () => <String, dynamic>{},
                    );
                    return v['name']?.toString() ?? 'Vendor #$vid';
                  },
                  onChanged: (v) {
                    setSheetState(() => _selectedVendorId = v);
                    setState(() => _selectedVendorId = v);
                  },
                ),
              const SizedBox(height: 16),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(double.infinity, 50),
                ),
                onPressed: () async {
                  final d = await showDateRangePicker(
                    context: context,
                    firstDate: DateTime(2020),
                    lastDate: DateTime(2030),
                  );
                  if (d != null) {
                    setSheetState(() {
                      _startDate = d.start;
                      _endDate = d.end;
                    });
                    setState(() {
                      _startDate = d.start;
                      _endDate = d.end;
                    });
                  }
                },
                icon: const Icon(Icons.date_range),
                label: Text(
                  _startDate == null
                      ? "Select Date Range"
                      : "${FormatService.formatDate(_startDate)} - ${FormatService.formatDate(_endDate)}",
                ),
              ),
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: () => Navigator.pop(context),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.blue,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                  child: const Text("Apply Filters"),
                ),
              ),
            ],
          ),
        ),
      ),
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    PurchaseTab.purchaseUpdateNotifier.addListener(_onExternalPurchaseUpdate);
    PurchaseInvoiceService.purchaseInvoiceUpdateNotifier.addListener(_onExternalPurchaseUpdate);
    widget.refreshTrigger?.addListener(_onExternalPurchaseUpdate);
    _loadData();
  }

  @override
  void didUpdateWidget(covariant PurchaseListTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshTrigger != widget.refreshTrigger) {
      oldWidget.refreshTrigger?.removeListener(_onExternalPurchaseUpdate);
      widget.refreshTrigger?.addListener(_onExternalPurchaseUpdate);
    }
  }

  @override
  void dispose() {
    PurchaseTab.purchaseUpdateNotifier.removeListener(_onExternalPurchaseUpdate);
    PurchaseInvoiceService.purchaseInvoiceUpdateNotifier.removeListener(_onExternalPurchaseUpdate);
    widget.refreshTrigger?.removeListener(_onExternalPurchaseUpdate);
    super.dispose();
  }

  void _onExternalPurchaseUpdate() {
    if (mounted) _loadData();
  }

  Future<void> _loadData() async {
    try {
      final api = Provider.of<ApiService>(context, listen: false);
      final items = await api.getRawMaterials();
      final prods = await api.getProducts();
      final emps = await api.getEmployees();
      final vends = await api.getVendors();
      List<Map<String, dynamic>> pInvs = [];
      try {
        pInvs = await PurchaseInvoiceService(api: api).getPurchaseInvoices();
      } catch (_) {}

      if (mounted) {
        setState(() {
          _items = items;
          _products = prods;
          _employees = emps;
          _vendors = vends;
          _purchaseInvoices = pInvs;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Color _getStatusColor(String status) => _getPurchaseStatusColor(status);

  Future<void> _openCreatePurchaseInvoice(dynamic item) async {
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 950, maxHeight: 780),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: PurchaseInvoiceFormDialog(
              purchases: _items,
              products: _products,
              vendors: _vendors,
              initialPurchase: item is Map ? Map<String, dynamic>.from(item) : null,
              onSaved: () => PurchaseTab.purchaseUpdateNotifier.value++,
              onCancel: () => Navigator.pop(ctx, false),
            ),
          ),
        ),
      ),
    );
    if (saved == true && mounted) {
      _loadData();
    }
  }

  Future<void> _openAddPaymentForPurchase(Map<String, dynamic> inv) async {
    final invId = inv['id'];
    if (invId == null) return;
    final int idInt = invId is int ? invId : int.tryParse(invId.toString()) ?? 0;
    if (idInt <= 0) return;
    final api = Provider.of<ApiService>(context, listen: false);
    final fullInv = await PurchaseInvoiceService(api: api).getPurchaseInvoiceById(idInt) ?? inv;
    if (!mounted) return;
    final paidOk = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => InvoicePaymentDialog(
        isPurchase: true,
        invoice: fullInv,
      ),
    );
    if (paidOk == true && mounted) {
      PurchaseTab.purchaseUpdateNotifier.value++;
      _loadData();
    }
  }

  void _showDetails(dynamic item) {
    final dt = DateTime.tryParse(item['date']?.toString() ?? '')?.toLocal() ?? DateTime.now();
    final emp = _employees.firstWhere(
      (e) => e['id'] == item['handled_by_employee_id'],
      orElse: () => <String, dynamic>{'name': 'Unknown'},
    );
    final vendor = _vendors.firstWhere(
      (v) => v['id'] == item['vendor_id'],
      orElse: () => item['vendor'] is Map
          ? Map<String, dynamic>.from(item['vendor'])
          : <String, dynamic>{'name': item['supplier'] ?? 'None'},
    );
    final rawProd = item['product'] is Map ? Map<String, dynamic>.from(item['product']) : <String, dynamic>{};
    final p = (rawProd['name'] != null && rawProd['name'].toString().trim().isNotEmpty)
        ? rawProd
        : _products.firstWhere(
            (pr) => pr['id'] == item['product_id'],
            orElse: () => rawProd,
          );
    final double effectiveCost = PurchaseInvoiceService.resolveEffectivePurchaseCost(item);

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        title: const Text("Purchase Details"),
        content: SizedBox(
          width: double.maxFinite,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: 480,
              maxHeight: MediaQuery.of(context).size.height * 0.72,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _detailRow(
                    "Material",
                    CalculationService.formatProductDisplayName(
                      p['name'] ?? 'Unknown',
                      subTypeName: item['sub_type_name'],
                      product: p,
                      item: item,
                    ),
                  ),
                  _detailRow(
                    "Quantity",
                    "${item['unit_type'] == p['secondary_unit'] ? (item['quantity_secondary'] ?? 0) : item['quantity_primary']} ${item['unit_type'] ?? ''}",
                  ),
                  if (p['secondary_unit'] != null &&
                      p['secondary_unit'].toString().trim().isNotEmpty &&
                      p['secondary_unit'].toString().toLowerCase() != 'none')
                    _detailRow(
                      "Equivalent",
                      "${item['unit_type'] == p['secondary_unit'] ? item['quantity_primary'] : (item['quantity_secondary'] ?? 0)} ${item['unit_type'] == p['secondary_unit'] ? p['primary_unit'] : p['secondary_unit']}",
                    ),
                  _detailRow("Price per Unit", "${FormatService.currencySymbol}${item['price_per_unit'] ?? 0}"),
                  _detailRow("Date", FormatService.formatDate(dt)),
                  _detailRow("Vendor", (vendor['name'] ?? 'None').toString()),
                  _detailRow("Handled By", (emp['name'] ?? 'Unknown').toString()),
                  const Divider(),
                  const Text(
                    "Payment Summary",
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: Colors.blue,
                    ),
                  ),
                  _detailRow("Total Cost", "${FormatService.currencySymbol}${effectiveCost.toStringAsFixed(2)}"),
                  _detailRow("Paid Amount", "${FormatService.currencySymbol}${item['paid_amount'] ?? 0.0}"),
                  _detailRow("Discount", "${FormatService.currencySymbol}${item['discount'] ?? 0.0}"),
                  _detailRow(
                    "Balance",
                    "${FormatService.currencySymbol}${CalculationService.calculatePendingBalance(totalAmount: effectiveCost, paidAmount: (item['paid_amount'] as num? ?? 0).toDouble(), discount: (item['discount'] as num? ?? 0).toDouble())}",
                  ),
                  _detailRow("Status", (item['payment_status'] ?? 'Unpaid').toString()),
                  if (item['payment_account'] != null && item['payment_account'].toString().isNotEmpty)
                    _detailRow("Payment Account", item['payment_account'].toString()),
                  if (item['payment_date'] != null && item['payment_date'].toString().trim().isNotEmpty)
                    _detailRow("Payment Date", FormatService.formatDate(item['payment_date'])),
                ],
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text("Close"),
          ),
        ],
      ),
    );
  }

  Widget _detailRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4.0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 118,
            child: Text(
              "$label:",
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(value, softWrap: true),
          ),
        ],
      ),
    );
  }

  Future<void> _deleteItem(int id) async {
    final deleted = await _confirmAndDeletePurchase(context, id);
    if (deleted && mounted) {
      _loadData();
    }
  }

  Future<void> _showAddEditDialog([dynamic item]) async {
    final saved = await _showPurchaseAddEditDialog(
      context,
      products: _products,
      vendors: _vendors,
      employees: _employees,
      item: item,
    );
    if (saved && mounted) {
      _loadData();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) return const Center(child: CircularProgressIndicator());
    final company = Provider.of<CompanyProvider>(context);

    final filtered = _items.where((item) {
      if (_selectedVendorId != null && item['vendor_id'] != _selectedVendorId)
        return false;
      if (_startDate != null && _endDate != null) {
        final d = DateTime.parse(item['date']).toLocal();
        final dateOnly = DateTime(d.year, d.month, d.day);
        if (dateOnly.isBefore(_startDate!) || dateOnly.isAfter(_endDate!))
          return false;
      }
      return true;
    }).toList();

    return Column(
      children: [
        // Filter & Action Row
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12.0, vertical: 8.0),
          child: SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    ActionChip(
                      avatar: Icon(
                        Icons.filter_list,
                        size: 16,
                        color: (_startDate != null || _selectedVendorId != null)
                            ? Colors.blue
                            : null,
                      ),
                      label: Text(
                        (_startDate != null || _selectedVendorId != null)
                            ? "Filters Active"
                            : "Filters",
                      ),
                      onPressed: () => _showFilterSheet(),
                    ),
                    if (_startDate != null || _selectedVendorId != null)
                      IconButton(
                        icon: const Icon(Icons.refresh, color: Colors.red),
                        onPressed: () => setState(() {
                          _startDate = null;
                          _endDate = null;
                          _selectedVendorId = null;
                        }),
                        tooltip: "Clear Filters",
                      ),
                  ],
                ),
                if (company.isSuperAdmin || company.hasPermission('purchases', 'create'))
                  ElevatedButton.icon(
                    onPressed: () => _showAddEditDialog(),
                    icon: const Icon(Icons.add),
                    label: const Text("Add Purchase"),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.blue,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const Divider(height: 1),
        Container(
          color: Colors.grey[200],
          padding: const EdgeInsets.symmetric(vertical: 8.0, horizontal: 4.0),
          child: Row(
            children: const [
              SizedBox(width: 40),
              SizedBox(
                width: 72,
                child: Text(
                  "Date",
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11),
                ),
              ),
              Expanded(
                flex: 3,
                child: Text(
                  "Material",
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11),
                ),
              ),
              Expanded(
                flex: 2,
                child: Text(
                  "Qty",
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11),
                ),
              ),
              Expanded(
                flex: 2,
                child: Text(
                  "Cost / Paid",
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11),
                ),
              ),
              Expanded(
                flex: 2,
                child: Text(
                  "Status / Bal",
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(
            itemCount: filtered.length,
            itemBuilder: (context, index) {
              final item = filtered[index];
              final rawProd = item['product'] is Map ? Map<String, dynamic>.from(item['product']) : <String, dynamic>{};
              final p = (rawProd['name'] != null && rawProd['name'].toString().trim().isNotEmpty)
                  ? rawProd
                  : _products.firstWhere(
                      (pr) => pr['id'] == item['product_id'],
                      orElse: () => rawProd,
                    );
              final itemWithResolvedProd = {
                ...Map<String, dynamic>.from(item as Map),
                'product': p,
              };
              final dt = DateTime.tryParse(item['date']?.toString() ?? '')?.toLocal() ?? DateTime.now();
              final emp = _employees.firstWhere(
                (e) => e['id'] == item['handled_by_employee_id'],
                orElse: () => <String, dynamic>{'name': 'Unknown'},
              );
              final vendor = _vendors.firstWhere(
                (v) => v['id'] == item['vendor_id'],
                orElse: () => item['vendor'] is Map
                    ? Map<String, dynamic>.from(item['vendor'])
                    : <String, dynamic>{},
              );
              final vendorName = (vendor['name'] ?? item['supplier'] ?? '').toString().trim();
              final purSummary = PurchaseInvoiceService.summarizePurchasePayments(
                purchase: itemWithResolvedProd,
                purchaseInvoices: _purchaseInvoices,
              );
              final bool hasPurInv = (purSummary['matchingInvoices'] as List).isNotEmpty;
              final bool purPaid = (purSummary['status'] ?? '').toString().trim().toLowerCase() == 'paid' ||
                  ((purSummary['remainingBalance'] as num?)?.toDouble() ?? 0.0) <= 0.01;
              final Map<String, dynamic>? latestPurInv = purSummary['latestInvoice'] as Map<String, dynamic>?;
              final bool canPurPay = company.isSuperAdmin ||
                  company.hasPermission('purchases.payments', 'disburse') ||
                  company.hasPermission('purchases.orders', 'edit') ||
                  company.hasPermission('purchases', 'update');

              return Card(
                margin: const EdgeInsets.symmetric(
                  horizontal: 4.0,
                  vertical: 2.0,
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8.0),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 40,
                        child: PopupMenuButton<String>(
                          icon: const Icon(Icons.more_vert, size: 20),
                          onSelected: (value) {
                            if (value == 'edit') _showAddEditDialog(item);
                            if (value == 'details') _showDetails(item);
                            if (value == 'create_invoice') _openCreatePurchaseInvoice(item);
                            if (value == 'add_payment' && latestPurInv != null) {
                              _openAddPaymentForPurchase(latestPurInv);
                            }
                            if (value == 'delete') _deleteItem(item['id']);
                          },
                          itemBuilder: (context) => [
                            const PopupMenuItem(
                              value: 'details',
                              child: ListTile(
                                leading: Icon(Icons.info),
                                title: Text("Details"),
                              ),
                            ),
                            if (company.isSuperAdmin || company.hasPermission('purchases', 'update'))
                              const PopupMenuItem(
                                value: 'edit',
                                child: ListTile(
                                  leading: Icon(Icons.edit),
                                  title: Text("Edit"),
                                ),
                              ),
                            if (!hasPurInv &&
                                (company.isSuperAdmin ||
                                    company.hasPermission('purchases.orders', 'create') ||
                                    company.hasPermission('purchases', 'create') ||
                                    company.hasPermission('purchases', 'update')))
                              const PopupMenuItem(
                                value: 'create_invoice',
                                child: ListTile(
                                  leading: Icon(
                                    Icons.receipt_long,
                                    color: Colors.teal,
                                  ),
                                  title: Text("Create Purchase Invoice"),
                                ),
                              ),
                            if (hasPurInv && !purPaid && latestPurInv != null && canPurPay)
                              const PopupMenuItem(
                                value: 'add_payment',
                                child: ListTile(
                                  leading: Icon(
                                    Icons.payments_outlined,
                                    color: Colors.orange,
                                  ),
                                  title: Text("Add Payment"),
                                ),
                              ),
                            if (company.isSuperAdmin ||
                                company.hasPermission('purchases.orders', 'cancel') ||
                                company.hasPermission('purchases.orders', 'delete') ||
                                company.hasPermission('purchases', 'delete'))
                              const PopupMenuItem(
                                value: 'delete',
                                child: ListTile(
                                  leading: Icon(Icons.delete, color: Colors.red),
                                  title: Text(
                                    "Delete",
                                    style: TextStyle(color: Colors.red),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      SizedBox(
                        width: 72,
                        child: Text(
                          FormatService.formatDate(dt),
                          style: const TextStyle(
                            fontSize: 10,
                            color: Colors.black,
                          ),
                        ),
                      ),
                      Expanded(
                        flex: 3,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              CalculationService.formatProductDisplayName(
                                p['name'] ?? 'Unknown',
                                subTypeName: item['sub_type_name'],
                                product: p,
                                item: item,
                              ),
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 12,
                              ),
                            ),
                            if (vendorName.isNotEmpty)
                              InkWell(
                                onTap: () {
                                  final vId = item['vendor_id'] ?? vendor['id'];
                                  if (vId == null) return;
                                  final vMap = vendor.isNotEmpty
                                      ? Map<String, dynamic>.from(vendor)
                                      : <String, dynamic>{'id': vId, 'name': vendorName};
                                  Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) => PartyDetailScreen(
                                        partyType: 'vendor',
                                        party: vMap,
                                        onUpdated: _loadData,
                                      ),
                                    ),
                                  );
                                },
                                child: Text(
                                  "Vendor: $vendorName",
                                  style: TextStyle(
                                    fontSize: 10,
                                    color: Colors.teal.shade700,
                                    fontWeight: FontWeight.w600,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            Text(
                              "By: ${emp['name']}",
                              style: TextStyle(fontSize: 10, color: Theme.of(context).colorScheme.onSurfaceVariant),
                            ),
                          ],
                        ),
                      ),
                      Expanded(
                        flex: 2,
                        child: Text(
                          _formatPurchaseQuantity(itemWithResolvedProd, includeEquivalent: true),
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: Theme.of(context).colorScheme.onSurface,
                          ),
                        ),
                      ),
                      Expanded(
                        flex: 2,
                        child: Builder(
                          builder: (_) {
                            final summary = PurchaseInvoiceService.summarizePurchasePayments(
                              purchase: itemWithResolvedProd,
                              purchaseInvoices: _purchaseInvoices,
                            );
                            final double displayTotal = (summary['originalGrandTotal'] as num).toDouble();
                            final double displayPaid = (summary['cumulativePaid'] as num).toDouble();
                            final latestInv = summary['latestInvoice'] as Map<String, dynamic>?;
                            final accName = (latestInv?['payment_account'] ?? item['payment_account'] ?? '').toString();
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.centerLeft,
                                  child: Text(
                                    "${FormatService.currencySymbol}${displayTotal.toStringAsFixed(2).replaceAll(RegExp(r'\.00$'), '')}",
                                    style: const TextStyle(
                                      fontSize: 11,
                                      color: Colors.green,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                                if (displayPaid > 0) ...[
                                  FittedBox(
                                    fit: BoxFit.scaleDown,
                                    alignment: Alignment.centerLeft,
                                    child: Text(
                                      "Paid: ${FormatService.currencySymbol}${displayPaid.toStringAsFixed(2).replaceAll(RegExp(r'\.00$'), '')}",
                                      style: const TextStyle(
                                        fontSize: 9,
                                        color: Colors.blueGrey,
                                      ),
                                    ),
                                  ),
                                  if (accName.isNotEmpty)
                                    Text(
                                      "A/C: $accName",
                                      style: const TextStyle(
                                        fontSize: 8,
                                        color: Colors.indigo,
                                        fontWeight: FontWeight.w600,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                ],
                              ],
                            );
                          },
                        ),
                      ),
                      Expanded(
                        flex: 2,
                        child: Builder(
                          builder: (_) {
                            final summary = PurchaseInvoiceService.summarizePurchasePayments(
                              purchase: item,
                              purchaseInvoices: _purchaseInvoices,
                            );
                            final String st = (summary['status'] ?? 'Unpaid').toString();
                            final double bal = (summary['remainingBalance'] as num).toDouble();
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(
                                  st,
                                  style: TextStyle(
                                    fontSize: 10,
                                    color: _getStatusColor(st),
                                    fontWeight: FontWeight.bold,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                if (st != 'Paid')
                                  FittedBox(
                                    fit: BoxFit.scaleDown,
                                    alignment: Alignment.centerLeft,
                                    child: Text(
                                      "Bal: ${FormatService.currencySymbol}${bal.toStringAsFixed(2).replaceAll(RegExp(r'\.00$'), '')}",
                                      style: const TextStyle(
                                        fontSize: 9,
                                        color: Colors.red,
                                      ),
                                    ),
                                  ),
                              ],
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        Container(
          padding: const EdgeInsets.all(12),
          color: Colors.blueGrey[50],
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Text(
                  "Purchases: ${filtered.length}",
                  style: const TextStyle(fontWeight: FontWeight.bold),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  "Total Cost: ${FormatService.currencySymbol}${filtered.fold<double>(0, (sum, item) => sum + PurchaseInvoiceService.resolveEffectivePurchaseCost(item)).toStringAsFixed(2)}",
                  textAlign: TextAlign.end,
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    color: Colors.redAccent,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// --- TAB 2: PURCHASE INVOICES ---
class PurchaseInvoicesTab extends StatefulWidget {
  final ValueListenable<int>? refreshTrigger;
  const PurchaseInvoicesTab({super.key, this.refreshTrigger});
  @override
  State<PurchaseInvoicesTab> createState() => _PurchaseInvoicesTabState();
}

class _PurchaseInvoicesTabState extends State<PurchaseInvoicesTab> {
  PurchaseInvoiceService get _invSvc =>
      PurchaseInvoiceService(api: Provider.of<ApiService>(context, listen: false));
  List<Map<String, dynamic>> _purchaseInvoices = [];
  List<dynamic> _purchases = [];
  List<dynamic> _products = [];
  List<dynamic> _vendors = [];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    PurchaseTab.purchaseUpdateNotifier.addListener(_onExternalUpdate);
    PurchaseInvoiceService.purchaseInvoiceUpdateNotifier.addListener(_onExternalUpdate);
    widget.refreshTrigger?.addListener(_onExternalUpdate);
    _loadInvoices();
  }

  @override
  void didUpdateWidget(covariant PurchaseInvoicesTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshTrigger != widget.refreshTrigger) {
      oldWidget.refreshTrigger?.removeListener(_onExternalUpdate);
      widget.refreshTrigger?.addListener(_onExternalUpdate);
    }
  }

  @override
  void dispose() {
    PurchaseTab.purchaseUpdateNotifier.removeListener(_onExternalUpdate);
    PurchaseInvoiceService.purchaseInvoiceUpdateNotifier.removeListener(_onExternalUpdate);
    widget.refreshTrigger?.removeListener(_onExternalUpdate);
    super.dispose();
  }

  void _onExternalUpdate() {
    if (mounted) _loadInvoices();
  }

  Future<void> _loadInvoices() async {
    try {
      final api = Provider.of<ApiService>(context, listen: false);
      final purInvs = await _invSvc.getPurchaseInvoices();
      final purchases = await api.getRawMaterials();
      final prods = await api.getProducts();
      final vends = await api.getVendors();
      if (mounted) {
        setState(() {
          _purchaseInvoices = purInvs;
          _purchases = purchases;
          _products = prods;
          _vendors = vends;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _openCreateOrEditForm({int? editInvoiceId, Map<String, dynamic>? initialPurchase}) async {
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 950, maxHeight: 780),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: PurchaseInvoiceFormDialog(
              purchases: _purchases,
              products: _products,
              vendors: _vendors,
              editInvoiceId: editInvoiceId,
              initialPurchase: initialPurchase,
              onSaved: () => PurchaseTab.purchaseUpdateNotifier.value++,
              onCancel: () => Navigator.pop(ctx, false),
            ),
          ),
        ),
      ),
    );
    if (saved == true && mounted) {
      _loadInvoices();
    }
  }

  Future<void> _openPaymentForInvoice(int id) async {
    final fullInv = await _invSvc.getPurchaseInvoiceById(id);
    if (fullInv == null || !mounted) return;
    final paidOk = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => InvoicePaymentDialog(
        isPurchase: true,
        invoice: fullInv,
      ),
    );
    if (paidOk == true && mounted) {
      PurchaseTab.purchaseUpdateNotifier.value++;
      _loadInvoices();
    }
  }

  Future<void> _openBulkPayment() async {
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => BulkPaymentDialog(
        isPurchase: true,
        onCompleted: () {
          PurchaseTab.purchaseUpdateNotifier.value++;
        },
      ),
    );
    if (ok == true && mounted) {
      _loadInvoices();
    }
  }

  Future<void> _openPrintPreview(int id) async {
    final fullInv = await _invSvc.getPurchaseInvoiceById(id);
    if (fullInv == null || !mounted) return;
    final api = Provider.of<ApiService>(context, listen: false);
    final company = await api.getCompanyProfile() ?? {};
    await PdfInvoiceService().printPurchaseInvoice(invoice: fullInv, company: company);
  }

  Future<void> _savePdf(int id) async {
    final fullInv = await _invSvc.getPurchaseInvoiceById(id);
    if (fullInv == null || !mounted) return;
    final api = Provider.of<ApiService>(context, listen: false);
    final company = await api.getCompanyProfile() ?? {};
    final path = await PdfInvoiceService().savePurchaseInvoicePdf(invoice: fullInv, company: company);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Purchase Invoice PDF saved: $path'), backgroundColor: Colors.teal),
      );
    }
  }

  Future<void> _deleteInvoice(int id) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Delete Purchase Invoice?'),
        content: const SingleChildScrollView(
          child: Text('This deletes the invoice and reverses its ledger payment entry without altering purchase stock.'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
    if (ok == true) {
      await _invSvc.deletePurchaseInvoice(id);
      PurchaseTab.purchaseUpdateNotifier.value++;
      _loadInvoices();
    }
  }

  Future<void> _showInvoiceDetails(int id) async {
    final inv = await _invSvc.getPurchaseInvoiceById(id);
    if (inv == null || !mounted) return;
    final company = Provider.of<CompanyProvider>(context, listen: false);
    final vendor = inv['vendor'] is Map ? Map<String, dynamic>.from(inv['vendor']) : <String, dynamic>{};
    final items = (inv['items'] as List?) ?? [];
    final double grandTot = (inv['grand_total'] as num?)?.toDouble() ?? 0.0;
    final double paid = (inv['paid_amount'] as num?)?.toDouble() ?? 0.0;
    final double prevPaid = (inv['previous_paid'] as num?)?.toDouble() ?? 0.0;
    final double discount = (inv['discount'] as num?)?.toDouble() ?? 0.0;
    final double bal = (inv['balance_amount'] as num?)?.toDouble() ?? 0.0;
    final status = (inv['status'] ?? 'Unpaid').toString();
    final statusColor = _getPurchaseStatusColor(status);

    await showDialog(
      context: context,
      builder: (dialogCtx) => Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720, maxHeight: 740),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.receipt_long, color: Colors.teal.shade700, size: 22),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Purchase Invoice ${inv['invoice_no'] ?? ''}',
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: statusColor.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(status, style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: statusColor)),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close, size: 20),
                      onPressed: () => Navigator.pop(dialogCtx),
                    ),
                  ],
                ),
                const Divider(),
                _sectionLabel('Purchase Invoice Details'),
                _detailRow('Invoice Date', (inv['invoice_date'] ?? '').toString()),
                if ((inv['purchase_date'] ?? '').toString().isNotEmpty)
                  _detailRow('Purchase Date', inv['purchase_date'].toString()),
                if (inv['purchase_id'] != null) _detailRow('Purchase Ref', 'PUR-${inv['purchase_id']}'),
                const SizedBox(height: 8),
                _sectionLabel('Vendor Details'),
                _detailRow('Vendor', (vendor['name'] ?? inv['vendor_name'] ?? 'Unknown').toString()),
                if ((vendor['gstin'] ?? '').toString().isNotEmpty) _detailRow('Vendor GSTIN', vendor['gstin'].toString()),
                if ((vendor['state'] ?? '').toString().isNotEmpty) _detailRow('Vendor State', vendor['state'].toString()),
                if ((vendor['address'] ?? '').toString().isNotEmpty) _detailRow('Vendor Address', vendor['address'].toString()),
                const SizedBox(height: 6),
                _sectionLabel('Delivery Details (Buyer)'),
                if ((inv['delivery_name'] ?? '').toString().isNotEmpty)
                  _detailRow('Buyer Name', inv['delivery_name'].toString()),
                if ((inv['delivery_address'] ?? '').toString().isNotEmpty)
                  _detailRow('Delivery Address', '${inv['delivery_address']}${(inv['delivery_state'] ?? '').toString().isNotEmpty ? ' (${inv['delivery_state']})' : ''}'),
                if ((inv['delivery_gstin'] ?? '').toString().isNotEmpty)
                  _detailRow('Buyer GSTIN', inv['delivery_gstin'].toString()),
                if ((inv['delivery_phone'] ?? '').toString().isNotEmpty)
                  _detailRow('Contact / Phone', '${inv['delivery_contact'] ?? '-'} | ${inv['delivery_phone']}'),
                _detailRow('Freight Paid By', CalculationService.normalizeFreightPaidBy(inv['freight_paid_by']?.toString(), isSales: false)),
                if ((inv['vehicle_no'] ?? '').toString().isNotEmpty || (inv['transporter'] ?? '').toString().isNotEmpty)
                  _detailRow('Transport', 'Veh: ${inv['vehicle_no'] ?? '-'} | LR: ${inv['lr_no'] ?? '-'} | ${inv['transporter'] ?? '-'}'),
                const SizedBox(height: 8),
                _sectionLabel('Item Details'),
                ...items.asMap().entries.map((e) {
                  final it = e.value;
                  final pq = (it['primary_qty'] as num?)?.toDouble() ?? 0.0;
                  final sq = (it['secondary_qty'] as num?)?.toDouble();
                  final pu = (it['primary_unit'] ?? '').toString();
                  final su = (it['secondary_unit'] ?? '').toString();
                  final pp = (it['price_per_primary'] as num?)?.toDouble() ?? 0.0;
                  final sp = (it['price_per_secondary'] as num?)?.toDouble();
                  final qtyStr = (sq != null && su.isNotEmpty)
                      ? '${CalculationService.formatStockQuantity(pq)} $pu (${CalculationService.formatStockQuantity(sq)} $su)'
                      : '${CalculationService.formatStockQuantity(pq)} $pu';
                  final priceStr = (sp != null && su.isNotEmpty)
                      ? '${FormatService.currencySymbol}${pp.toStringAsFixed(2)}/$pu (${FormatService.currencySymbol}${sp.toStringAsFixed(2)}/$su)'
                      : '${FormatService.currencySymbol}${pp.toStringAsFixed(2)}/$pu';
                  return Card(
                    margin: const EdgeInsets.only(bottom: 6),
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('${e.key + 1}. ${CalculationService.formatProductDisplayName(it['description'] ?? 'Material', item: it)} ${(it['hsn'] ?? '').toString().isNotEmpty ? '[HSN: ${it['hsn']}]' : ''}',
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                          Text('Qty: $qtyStr • Rate: $priceStr • GST: ${it['gst_rate'] ?? 0}%', style: const TextStyle(fontSize: 12)),
                          Align(
                            alignment: Alignment.centerRight,
                            child: Text('Amount: ${FormatService.currencySymbol}${((it['amount'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(2)}',
                                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                          ),
                        ],
                      ),
                    ),
                  );
                }),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(color: Colors.teal.shade50, borderRadius: BorderRadius.circular(8)),
                  child: Column(
                    children: [
                      _summaryRow('Item Subtotal', (inv['subtotal'] as num?)?.toDouble() ?? 0.0),
                      if (CalculationService.isFreightChargesEnabled(inv['freight_paid_by']?.toString()) &&
                          ((inv['loading_charges'] as num?)?.toDouble() ?? 0.0) > 0)
                        _summaryRow(
                          CalculationService.shouldDeductFreightCharges(inv['freight_paid_by']?.toString(), isSales: false)
                              ? 'Less: Loading (Seller)'
                              : 'Loading Charges (Buyer)',
                          CalculationService.shouldDeductFreightCharges(inv['freight_paid_by']?.toString(), isSales: false)
                              ? -((inv['loading_charges'] as num).toDouble())
                              : (inv['loading_charges'] as num).toDouble(),
                        ),
                      if (CalculationService.isFreightChargesEnabled(inv['freight_paid_by']?.toString()) &&
                          ((inv['freight_charges'] as num?)?.toDouble() ?? 0.0) > 0)
                        _summaryRow(
                          CalculationService.shouldDeductFreightCharges(inv['freight_paid_by']?.toString(), isSales: false)
                              ? 'Less: Freight (Seller)'
                              : 'Freight Charges (Buyer)',
                          CalculationService.shouldDeductFreightCharges(inv['freight_paid_by']?.toString(), isSales: false)
                              ? -((inv['freight_charges'] as num).toDouble())
                              : (inv['freight_charges'] as num).toDouble(),
                        ),
                      _summaryRow('Taxable Amount', (inv['taxable_amount'] as num?)?.toDouble() ?? 0.0),
                      if (((inv['igst_amount'] as num?)?.toDouble() ?? 0.0) > 0)
                        _summaryRow('IGST', (inv['igst_amount'] as num).toDouble())
                      else ...[
                        _summaryRow('CGST', (inv['cgst_amount'] as num?)?.toDouble() ?? 0.0),
                        _summaryRow('SGST', (inv['sgst_amount'] as num?)?.toDouble() ?? 0.0),
                      ],
                      const Divider(),
                      _summaryRow('Grand Total', grandTot),
                      if (prevPaid > 0) _summaryRow('Previous Paid', prevPaid),
                      _summaryRow('Current Paid (${inv['payment_account'] ?? '-'})', paid),
                      if (discount > 0) _summaryRow('Discount', discount),
                      _summaryRow('Balance Payable', bal),
                    ],
                  ),
                ),
                InvoicePaymentHistoryCard(
                  invoiceId: id,
                  isPurchase: true,
                  grandTotal: grandTot,
                  knownTotalPaid: prevPaid + paid,
                  knownDiscount: discount,
                  fallbackDate: inv['invoice_date'] ?? inv['purchase_date'],
                  fallbackAccount: inv['payment_account']?.toString(),
                ),
                if (inv['period_balance'] is Map) ...[
                  const SizedBox(height: 8),
                  PartyBalanceSummaryCard(
                    isPurchase: true,
                    summary: Map<String, dynamic>.from(inv['period_balance'] as Map),
                    dense: true,
                  ),
                ],
                if ((inv['vendor_upi_id'] ?? '').toString().isNotEmpty ||
                    (inv['cheque_no'] ?? '').toString().isNotEmpty ||
                    (inv['vendor_bank_name'] ?? '').toString().isNotEmpty ||
                    (inv['vendor_account_no'] ?? '').toString().isNotEmpty ||
                    (inv['bank_details'] ?? '').toString().isNotEmpty) ...[
                  const SizedBox(height: 8),
                  _sectionLabel('Vendor Payment Details'),
                  if ((inv['vendor_upi_id'] ?? '').toString().isNotEmpty)
                    _detailRow('UPI ID', inv['vendor_upi_id'].toString()),
                  if ((inv['vendor_bank_name'] ?? '').toString().isNotEmpty ||
                      (inv['vendor_account_no'] ?? '').toString().isNotEmpty) ...[
                    _detailRow('Bank', '${inv['vendor_bank_name'] ?? ''} (${inv['vendor_account_type'] ?? ''})'),
                    _detailRow('A/C & IFSC', '${inv['vendor_account_no'] ?? ''} • IFSC: ${inv['vendor_ifsc'] ?? ''}'),
                  ],
                  if ((inv['cheque_no'] ?? '').toString().isNotEmpty)
                    _detailRow('Cheque', '${inv['cheque_no']}${(inv['cheque_date'] ?? '').toString().isNotEmpty ? ' (${inv['cheque_date']})' : ''}'),
                  if ((inv['reference_no'] ?? '').toString().isNotEmpty)
                    _detailRow('Reference', inv['reference_no'].toString()),
                ],
                if ((inv['remarks'] ?? '').toString().isNotEmpty) ...[
                  const SizedBox(height: 6),
                  RemarkDisplayWidget(remarks: inv['remarks'], label: 'Remark'),
                ],
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (status.trim().toLowerCase() != 'paid' && bal > 0.01 &&
                        (company.isSuperAdmin ||
                            company.hasPermission('purchases.payments', 'disburse') ||
                            company.hasPermission('purchases.orders', 'edit') ||
                            company.hasPermission('purchases', 'update')))
                      ElevatedButton.icon(
                        key: const Key('pinv_detail_payment_btn'),
                        onPressed: () {
                          Navigator.pop(dialogCtx);
                          _openPaymentForInvoice(id);
                        },
                        icon: const Icon(Icons.payments_outlined, size: 16),
                        label: const Text('Payment'),
                        style: ElevatedButton.styleFrom(backgroundColor: Colors.orange.shade700, foregroundColor: Colors.white),
                      ),
                    OutlinedButton.icon(
                      onPressed: () => _openPrintPreview(id),
                      icon: const Icon(Icons.print, size: 16),
                      label: const Text('Print'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => _savePdf(id),
                      icon: const Icon(Icons.picture_as_pdf, size: 16),
                      label: const Text('Save PDF'),
                    ),
                    if (company.isSuperAdmin ||
                        company.hasPermission('purchases.orders', 'edit') ||
                        company.hasPermission('purchases', 'update'))
                      OutlinedButton.icon(
                        onPressed: () {
                          Navigator.pop(dialogCtx);
                          _openCreateOrEditForm(editInvoiceId: id);
                        },
                        icon: const Icon(Icons.edit, size: 16),
                        label: const Text('Edit'),
                      ),
                    if (company.isSuperAdmin ||
                        company.hasPermission('purchases.orders', 'cancel') ||
                        company.hasPermission('purchases', 'delete'))
                      OutlinedButton.icon(
                        onPressed: () {
                          Navigator.pop(dialogCtx);
                          _deleteInvoice(id);
                        },
                        icon: const Icon(Icons.delete, size: 16, color: Colors.red),
                        label: const Text('Delete', style: TextStyle(color: Colors.red)),
                      ),
                    TextButton(onPressed: () => Navigator.pop(dialogCtx), child: const Text('Close')),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) return const Center(child: CircularProgressIndicator());
    final company = Provider.of<CompanyProvider>(context);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Purchase Invoices (${_purchaseInvoices.length})',
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              if (company.isSuperAdmin ||
                  company.hasPermission('purchases.payments', 'disburse') ||
                  company.hasPermission('purchases.orders', 'edit') ||
                  company.hasPermission('purchases', 'update'))
                ElevatedButton.icon(
                  key: const Key('purchase_bulk_payment_top_btn'),
                  onPressed: _openBulkPayment,
                  icon: const Icon(Icons.account_balance_wallet_outlined, size: 18),
                  label: const Text('Bulk Payment'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.orange.shade700,
                    foregroundColor: Colors.white,
                  ),
                ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: _purchaseInvoices.isEmpty
              ? const Center(
                  child: Text(
                    'No purchase invoices yet.\nCreate one from a Purchase row in the Purchases tab.',
                    textAlign: TextAlign.center,
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(8),
                  itemCount: _purchaseInvoices.length,
                  itemBuilder: (context, i) {
                    final inv = _purchaseInvoices[i];
                    final int invId = (inv['id'] as num).toInt();
                    final vendorName = (inv['vendor_name'] ?? inv['vendor']?['name'] ?? 'Vendor').toString();
                    final invNo = (inv['invoice_no'] ?? 'PINV-$invId').toString();
                    final dateStr = FormatService.formatDate(inv['invoice_date']);
                    final double grandTot = (inv['grand_total'] as num?)?.toDouble() ?? 0.0;
                    final double prevPaid = (inv['previous_paid'] as num?)?.toDouble() ?? 0.0;
                    final double paid = (inv['paid_amount'] as num?)?.toDouble() ?? 0.0;
                    final double totalPaid = prevPaid + paid;
                    final double disc = (inv['discount'] as num?)?.toDouble() ?? 0.0;
                    final double bal = (inv['balance_amount'] as num?)?.toDouble() ?? 0.0;
                    final status = (inv['status'] ?? 'Unpaid').toString();
                    final purRef = inv['purchase_id'] != null ? 'PUR-${inv['purchase_id']}' : 'Standalone';

                    return Card(
                      margin: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
                      child: ListTile(
                        leading: CircleAvatar(
                          backgroundColor: Colors.teal.shade700,
                          child: const Icon(Icons.receipt_long, color: Colors.white, size: 20),
                        ),
                        title: Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 4,
                          children: [
                            Text('$invNo • ', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                            InkWell(
                              onTap: () {
                                final vId = inv['vendor_id'] ?? inv['vendor']?['id'];
                                if (vId == null) return;
                                final vMap = inv['vendor'] is Map
                                    ? Map<String, dynamic>.from(inv['vendor'] as Map)
                                    : <String, dynamic>{'id': vId, 'name': vendorName};
                                Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) => PartyDetailScreen(
                                      partyType: 'vendor',
                                      party: vMap,
                                      onUpdated: _loadInvoices,
                                    ),
                                  ),
                                );
                              },
                              child: Text(
                                vendorName,
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 14,
                                  color: Colors.teal.shade700,
                                ),
                              ),
                            ),
                          ],
                        ),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '$purRef • $dateStr • $status'
                              '${inv['payment_account'] != null && inv['payment_account'].toString().isNotEmpty ? ' • A/C: ${inv['payment_account']}' : ''}\n'
                              'Paid: ${FormatService.currencySymbol}${totalPaid.toStringAsFixed(2)}${disc > 0 ? ' • Disc: ${FormatService.currencySymbol}${disc.toStringAsFixed(2)}' : ''}${bal > 0.01 ? ' • Bal: ${FormatService.currencySymbol}${bal.toStringAsFixed(2)}' : ''}',
                              style: const TextStyle(fontSize: 12),
                            ),
                            RemarkDisplayWidget(remarks: inv['remarks'], dense: true),
                          ],
                        ),
                        onTap: () => _showInvoiceDetails(invId),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text(
                                  '${FormatService.currencySymbol}${grandTot.toStringAsFixed(2).replaceAll(RegExp(r'\.00$'), '')}',
                                  style: TextStyle(fontWeight: FontWeight.bold, color: Colors.teal.shade800, fontSize: 14),
                                ),
                                if (totalPaid > 0)
                                  Text('Paid: ${FormatService.currencySymbol}${totalPaid.toStringAsFixed(0)}', style: const TextStyle(fontSize: 10, color: Colors.blueGrey)),
                                if (disc > 0)
                                  Text('Disc: ${FormatService.currencySymbol}${disc.toStringAsFixed(0)}', style: const TextStyle(fontSize: 10, color: Colors.deepPurple)),
                              ],
                            ),
                            PopupMenuButton<String>(
                              onSelected: (v) {
                                if (v == 'payment') _openPaymentForInvoice(invId);
                                if (v == 'view') _showInvoiceDetails(invId);
                                if (v == 'print') _openPrintPreview(invId);
                                if (v == 'pdf') _savePdf(invId);
                                if (v == 'edit') _openCreateOrEditForm(editInvoiceId: invId);
                                if (v == 'delete') _deleteInvoice(invId);
                              },
                              itemBuilder: (_) {
                                final isPaid = status.trim().toLowerCase() == 'paid' || bal <= 0.01;
                                final canPay = company.isSuperAdmin ||
                                    company.hasPermission('purchases.payments', 'disburse') ||
                                    company.hasPermission('purchases.orders', 'edit') ||
                                    company.hasPermission('purchases', 'update');
                                return [
                                  if (!isPaid && canPay)
                                    const PopupMenuItem(
                                      value: 'payment',
                                      child: ListTile(leading: Icon(Icons.payments_outlined, color: Colors.orange), title: Text('Payment')),
                                    ),
                                  const PopupMenuItem(
                                    value: 'view',
                                    child: ListTile(leading: Icon(Icons.visibility, color: Colors.teal), title: Text('View Details')),
                                  ),
                                const PopupMenuItem(
                                  value: 'print',
                                  child: ListTile(leading: Icon(Icons.print, color: Colors.blue), title: Text('Print Purchase Invoice')),
                                ),
                                const PopupMenuItem(
                                  value: 'pdf',
                                  child: ListTile(leading: Icon(Icons.picture_as_pdf, color: Colors.indigo), title: Text('Save PDF')),
                                ),
                                if (company.isSuperAdmin ||
                                    company.hasPermission('purchases.orders', 'edit') ||
                                    company.hasPermission('purchases', 'update'))
                                  const PopupMenuItem(
                                    value: 'edit',
                                    child: ListTile(leading: Icon(Icons.edit), title: Text('Edit')),
                                  ),
                                if (company.isSuperAdmin ||
                                    company.hasPermission('purchases.orders', 'cancel') ||
                                    company.hasPermission('purchases', 'delete'))
                                  const PopupMenuItem(
                                    value: 'delete',
                                    child: ListTile(
                                      leading: Icon(Icons.delete, color: Colors.red),
                                      title: Text('Delete', style: TextStyle(color: Colors.red)),
                                    ),
                                  ),
                                ];
                              },
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _sectionLabel(String title) => Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Row(
          children: [
            Container(width: 4, height: 16, color: Colors.teal.shade700),
            const SizedBox(width: 6),
            Expanded(child: Text(title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13))),
          ],
        ),
      );

  Widget _detailRow(String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 1.5),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(width: 120, child: Text('$label:', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12))),
            Expanded(child: Text(value, style: const TextStyle(fontSize: 12))),
          ],
        ),
      );

  Widget _summaryRow(String label, double value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: Text(label, style: const TextStyle(fontSize: 12))),
            const SizedBox(width: 8),
            Text('${FormatService.currencySymbol}${value.toStringAsFixed(2)}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
          ],
        ),
      );
}

// --- TAB 3: VENDORS ---
class VendorsTab extends StatefulWidget {
  const VendorsTab({super.key});
  @override
  State<VendorsTab> createState() => _VendorsTabState();
}

class _VendorsTabState extends State<VendorsTab> {
  List<dynamic> _vendors = [];
  List<String> _vendorGroups = [];
  Map<int, Map<String, dynamic>> _vendorPeriodBalances = {};
  String? _activePeriodName;
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    PurchaseTab.purchaseUpdateNotifier.addListener(_onExternalVendorUpdate);
    PurchaseInvoiceService.purchaseInvoiceUpdateNotifier.addListener(_onExternalVendorUpdate);
    SyncService.dataChangeNotifier.addListener(_onExternalVendorUpdate);
    _loadVendors();
  }

  void _onExternalVendorUpdate() {
    if (mounted) _loadVendors();
  }

  @override
  void dispose() {
    PurchaseTab.purchaseUpdateNotifier.removeListener(_onExternalVendorUpdate);
    PurchaseInvoiceService.purchaseInvoiceUpdateNotifier.removeListener(_onExternalVendorUpdate);
    SyncService.dataChangeNotifier.removeListener(_onExternalVendorUpdate);
    super.dispose();
  }

  Future<void> _loadVendors() async {
    final api = Provider.of<ApiService>(context, listen: false);
    final vendors = await api.getVendors();
    final groupConfigs = await api.getAppConfigurations(category: 'Vendor Group', status: 'Active');
    
    List<String> groups = ['None'];
    for (var g in groupConfigs) {
      if (g['name'] != null && g['name'].toString().isNotEmpty && g['name'] != 'None') {
        groups.add(g['name'].toString());
      }
    }

    Map<int, Map<String, dynamic>> pMap = {};
    String? pName;
    try {
      final pResp = await api.getEntityPeriodBalances('vendor');
      if (pResp != null) {
        if (pResp['period'] is Map) {
          pName = (pResp['period'] as Map)['name']?.toString();
        }
        for (final row in (pResp['items'] as List?) ?? []) {
          if (row is Map) {
            final vid = (row['entity_id'] is num)
                ? (row['entity_id'] as num).toInt()
                : int.tryParse(row['entity_id']?.toString() ?? '');
            if (vid != null) pMap[vid] = Map<String, dynamic>.from(row);
          }
        }
      }
    } catch (_) {}

    if (mounted) {
      setState(() {
        _vendors = vendors;
        _vendorGroups = groups;
        _vendorPeriodBalances = pMap;
        _activePeriodName = pName;
        _isLoading = false;
      });
    }
  }

  void _showDetails(dynamic vendor) {
    List<dynamic> banks = [];
    List<dynamic> upis = [];
    try {
      if (vendor['bank_accounts'] != null)
        banks = jsonDecode(vendor['bank_accounts']);
      if (vendor['upi_ids'] != null) upis = jsonDecode(vendor['upi_ids']);
    } catch (_) {}

    final int? vid = (vendor['id'] is num)
        ? (vendor['id'] as num).toInt()
        : int.tryParse(vendor['id']?.toString() ?? '');
    final pBal = vid != null ? _vendorPeriodBalances[vid] : null;

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        title: Text(vendor['name']?.toString() ?? 'Vendor Details'),
        content: SizedBox(
          width: double.maxFinite,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: 480,
              maxHeight: MediaQuery.of(context).size.height * 0.72,
            ),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _infoRow("Contact Person", vendor['contact_person'] ?? '-'),
              _infoRow("Phone", vendor['phone'] ?? '-'),
              _infoRow("Address", vendor['address'] ?? '-'),
              _infoRow("GSTIN", vendor['gstin'] ?? '-'),
              _infoRow("State", vendor['state'] ?? '-'),
              if (pBal != null) ...[
                const Divider(),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Colors.teal.shade50,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.teal.shade200),
                  ),
                  child: Builder(builder: (context) {
                    final double openAmt = ((pBal['opening_balance'] ?? pBal['opening_amount']) as num? ?? 0).toDouble();
                    final double openSettled = (pBal['opening_settled'] as num? ?? 0).toDouble();
                    final double openRem = (pBal['opening_remaining'] as num? ?? (openAmt - openSettled)).toDouble();
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Account Balance${_activePeriodName != null ? ' ($_activePeriodName)' : ''}',
                          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Colors.teal.shade900),
                        ),
                        const SizedBox(height: 4),
                        _infoRow("Opening Balance", "${FormatService.formatCurrency(openAmt)} (${pBal['opening_direction'] == 'debit' ? 'Dr' : 'Cr'})"),
                        if (openSettled > 0.005)
                          _infoRow("Opening Settled", FormatService.formatCurrency(openSettled)),
                        if (openSettled > 0.005 || openRem > 0.005)
                          _infoRow("Remaining Opening Due", FormatService.formatCurrency(openRem < 0 ? 0 : openRem)),
                        _infoRow("Purchases / Credits", FormatService.formatCurrency((pBal['total_increases'] as num? ?? 0).toDouble())),
                        _infoRow("Payments / Debits", FormatService.formatCurrency((pBal['total_decreases'] as num? ?? 0).toDouble())),
                        _infoRow("Total Payable (Closing)", "${FormatService.formatCurrency(((pBal['closing_balance'] ?? pBal['closing_amount']) as num? ?? 0).toDouble())} (${pBal['closing_direction'] == 'debit' ? 'Dr' : 'Cr'})"),
                      ],
                    );
                  }),
                ),
              ],
              const Divider(),
              const Text(
                "Bank Accounts",
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: Colors.blue,
                ),
              ),
              if (banks.isEmpty)
                const Text(
                  "No bank accounts added",
                  style: TextStyle(fontSize: 12, color: Colors.grey),
                ),
              ...banks.map(
                (b) => Card(
                  color: Colors.blue.withOpacity(0.05),
                  child: Padding(
                    padding: const EdgeInsets.all(8.0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          "${b['bank_name']} (${b['ac_type']})",
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        Text("A/C: ${b['ac_no']}"),
                        Text("IFSC: ${b['ifsc']}"),
                        Text("Address: ${b['bank_address']}"),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              const Text(
                "UPI IDs",
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: Colors.deepPurple,
                ),
              ),
              if (upis.isEmpty)
                const Text(
                  "No UPI IDs added",
                  style: TextStyle(fontSize: 12, color: Colors.grey),
                ),
              ...upis.map(
                (u) => ListTile(
                  dense: true,
                  leading: const Icon(Icons.payment, size: 16),
                  title: Text(u['upi_id']),
                  subtitle: Text(u['label']),
                ),
              ),
            ],
          ),
        ),
          ),
        ),
        actions: [
          if (vid != null)
            TextButton.icon(
              icon: const Icon(Icons.receipt_long, size: 16),
              label: const Text('Transactions & Ledger'),
              onPressed: () {
                Navigator.pop(context);
                Navigator.push(
                  this.context,
                  MaterialPageRoute(
                    builder: (_) => FinancialPeriodLedgerScreen(
                      initialEntityType: 'vendor',
                      initialEntityId: vid,
                      screenTitle: 'Vendor Financial Period Ledger',
                    ),
                  ),
                ).then((_) => _loadVendors());
              },
            ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text("Close"),
          ),
        ],
      ),
    );
  }

  Widget _infoRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2.0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 112,
            child: Text(
              "$label:",
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(fontSize: 12),
              softWrap: true,
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _showAddEditDialog([dynamic vendor]) async {
    final res = await showQuickVendorFormDialog(
      context,
      vendor: vendor,
      initialVendorGroups: _vendorGroups,
    );
    if (res != null && mounted) {
      await _loadVendors();
    }
  }

  // Legacy dialog body moved to top-level showQuickVendorFormDialog for shared reuse across Party Management and Purchase shortcuts.
  Future<void> _unusedPlaceholder() async {}

  Future<void> _deleteVendor(int id) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text("Delete Vendor"),
        content: const SingleChildScrollView(
          child: Text(
            "Are you sure? This will not remove their purchase history.",
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text("Cancel"),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text("Delete", style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
    if (confirm == true) {
      setState(() => _isLoading = true);
      await Provider.of<ApiService>(context, listen: false).deleteVendor(id);
      _loadVendors();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) return const Center(child: CircularProgressIndicator());
    final cp = Provider.of<CompanyProvider>(context);
    final bool canLedger = cp.hasSuperAdminAuthority ||
        cp.hasPermission('ledger.periods', 'view') ||
        cp.hasPermission('ledger', 'read');
    final bool canCreate = !cp.isReadOnly && (
        cp.hasSuperAdminAuthority ||
        cp.hasPermission('purchases.vendors', 'create') ||
        cp.hasPermission('purchases', 'create') ||
        cp.hasPermission('purchases', 'manage'));
    final bool canEdit = !cp.isReadOnly && (
        cp.hasSuperAdminAuthority ||
        cp.hasPermission('purchases.vendors', 'edit') ||
        cp.hasPermission('purchases', 'update') ||
        cp.hasPermission('purchases', 'manage'));
    final bool canDelete = !cp.isReadOnly && (
        cp.hasSuperAdminAuthority ||
        cp.hasPermission('purchases.vendors', 'delete') ||
        cp.hasPermission('purchases', 'delete') ||
        cp.hasPermission('purchases', 'manage'));
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(8.0),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                "Total Vendors: ${_vendors.length}",
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  if (canLedger)
                    OutlinedButton.icon(
                      onPressed: () {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => const FinancialPeriodLedgerScreen(
                              initialEntityType: 'vendor',
                              screenTitle: 'Vendor Period Balances & Ledgers',
                            ),
                          ),
                        );
                      },
                      icon: const Icon(Icons.account_balance_outlined, size: 18),
                      label: const Text("Vendor Ledger"),
                    ),
                  if (canCreate)
                    ElevatedButton.icon(
                      onPressed: () => _showAddEditDialog(),
                      icon: const Icon(Icons.add),
                      label: const Text("Add Vendor"),
                    ),
                ],
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Container(
          color: Colors.grey[200],
          padding: const EdgeInsets.symmetric(vertical: 8.0, horizontal: 4.0),
          child: Row(
            children: const [
              SizedBox(width: 40),
              SizedBox(
                width: 30,
                child: Text(
                  "S.No",
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11),
                ),
              ),
              Expanded(
                flex: 3,
                child: Text(
                  "Vendor Name",
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11),
                ),
              ),
              Expanded(
                flex: 3,
                child: Text(
                  "Contact Info",
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11),
                ),
              ),
              Expanded(
                flex: 2,
                child: Text(
                  "Address",
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(
            itemCount: _vendors.length,
            itemBuilder: (context, index) {
              final v = _vendors[index];
              return Card(
                margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 40,
                        child: PopupMenuButton<String>(
                          icon: const Icon(Icons.more_vert, size: 20),
                          onSelected: (val) {
                            if (val == 'details') {
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => PartyDetailScreen(
                                    partyType: 'vendor',
                                    party: Map<String, dynamic>.from(v as Map),
                                    onUpdated: _loadVendors,
                                    onEdit: canEdit ? () => _showAddEditDialog(v) : null,
                                  ),
                                ),
                              );
                            }
                            if (val == 'edit') _showAddEditDialog(v);
                            if (val == 'delete') _deleteVendor(v['id']);
                          },
                          itemBuilder: (context) => [
                            const PopupMenuItem(
                              value: 'details',
                              child: ListTile(
                                leading: Icon(Icons.info),
                                title: Text("Details"),
                              ),
                            ),
                            if (canEdit)
                              const PopupMenuItem(
                                value: 'edit',
                                child: ListTile(
                                  leading: Icon(Icons.edit),
                                  title: Text("Edit"),
                                ),
                              ),
                            if (canDelete)
                              const PopupMenuItem(
                                value: 'delete',
                                child: ListTile(
                                  leading: Icon(Icons.delete, color: Colors.red),
                                  title: Text(
                                    "Delete",
                                    style: TextStyle(color: Colors.red),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      SizedBox(
                        width: 30,
                        child: Text(
                          "${index + 1}",
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                      Expanded(
                        flex: 3,
                        child: InkWell(
                          onTap: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => PartyDetailScreen(
                                  partyType: 'vendor',
                                  party: Map<String, dynamic>.from(v as Map),
                                  onUpdated: _loadVendors,
                                  onEdit: canEdit ? () => _showAddEditDialog(v) : null,
                                ),
                              ),
                            );
                          },
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                v['name'],
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  color: Colors.teal.shade800,
                                ),
                              ),
                              if (_vendorPeriodBalances[(v['id'] is num) ? (v['id'] as num).toInt() : int.tryParse(v['id']?.toString() ?? '')] case final pBal?)
                                Text(
                                  'Op: ${FormatService.formatCurrency(((pBal['opening_balance'] ?? pBal['opening_amount']) as num? ?? 0).toDouble())} ${pBal['opening_direction'] == 'debit' ? 'Dr' : 'Cr'} • Cl: ${FormatService.formatCurrency(((pBal['closing_balance'] ?? pBal['closing_amount']) as num? ?? 0).toDouble())} ${pBal['closing_direction'] == 'debit' ? 'Dr' : 'Cr'}',
                                  style: TextStyle(fontSize: 10.5, color: Colors.teal.shade700, fontWeight: FontWeight.w600),
                                ),
                            ],
                          ),
                        ),
                      ),
                      Expanded(
                        flex: 3,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              v['contact_person'] ?? '-',
                              style: const TextStyle(fontSize: 12),
                            ),
                            Text(
                              v['phone'] ?? '-',
                              style: const TextStyle(
                                fontSize: 11,
                                color: Colors.blue,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Expanded(
                        flex: 2,
                        child: Text(
                          v['address'] ?? '-',
                          style: const TextStyle(fontSize: 11),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

typedef PurchaseSaveCallback = Future<void> Function(Map<String, dynamic> data, int? editId);

class _PurchaseItemDraft {
  int? productId;
  int? subTypeId;
  String? subTypeName;
  String primaryUnit;
  String secondaryUnit;
  double conversionFactor;
  bool autoConvert;
  String qtySource;
  String priceSource;
  String reverseSolveMode = 'auto';
  String? reverseHint;
  bool isUpdating = false;

  final TextEditingController priQtyCtrl;
  final TextEditingController secQtyCtrl;
  final TextEditingController priPriceCtrl;
  final TextEditingController secPriceCtrl;
  final TextEditingController totalCtrl;

  _PurchaseItemDraft({
    this.productId,
    this.subTypeId,
    this.subTypeName,
    this.primaryUnit = '',
    this.secondaryUnit = '',
    this.conversionFactor = 1.0,
    this.autoConvert = false,
    this.qtySource = 'primary',
    this.priceSource = 'primary',
    String initialPriQty = '',
    String initialSecQty = '',
    String initialPriPrice = '',
    String initialSecPrice = '',
    String initialTotal = '',
  }) : priQtyCtrl = TextEditingController(text: initialPriQty),
       secQtyCtrl = TextEditingController(text: initialSecQty),
       priPriceCtrl = TextEditingController(text: initialPriPrice),
       secPriceCtrl = TextEditingController(text: initialSecPrice),
       totalCtrl = TextEditingController(text: initialTotal);

  bool get hasSecondaryUnit {
    final s = secondaryUnit.trim();
    if (!CalculationService.hasSecondaryUnit(s)) return false;
    return primaryUnit.trim().toLowerCase() != s.toLowerCase();
  }

  void dispose() {
    priQtyCtrl.dispose();
    secQtyCtrl.dispose();
    priPriceCtrl.dispose();
    secPriceCtrl.dispose();
    totalCtrl.dispose();
  }
}

/// Add/Edit Raw Material Purchase dialog matching the Sales Order Item Details UI
/// with bidirectional Primary & Secondary quantities/prices and multi-item row creation.
class PurchaseAddEditDialog extends StatefulWidget {
  final List<dynamic> products;
  final List<dynamic> vendors;
  final List<dynamic> employees;
  final Map<String, dynamic>? item;
  final PurchaseSaveCallback? onSaveOverride;

  const PurchaseAddEditDialog({
    super.key,
    required this.products,
    required this.vendors,
    required this.employees,
    this.item,
    this.onSaveOverride,
  });

  @override
  State<PurchaseAddEditDialog> createState() => _PurchaseAddEditDialogState();
}

class _PurchaseAddEditDialogState extends State<PurchaseAddEditDialog> {
  final _coordinator = FormValidationCoordinator();

  late List<dynamic> _vendorsList;
  late final List<dynamic> _candidateMaterials;
  final List<_PurchaseItemDraft> _items = [];
  List<Map<String, dynamic>> _allSubTypes = [];
  int? _selectedEmpId;
  int? _selectedVendorId;
  late DateTime _selectedDateTime;
  double? _manualGrandTotal;
  final _manualGrandTotalCtrl = TextEditingController();
  bool _saving = false;
  String? _errorMessage;

  void _resetManualGrandTotal() {
    _manualGrandTotal = null;
    if (_manualGrandTotalCtrl.text.isNotEmpty) {
      _manualGrandTotalCtrl.clear();
    }
  }

  bool get _isEdit => widget.item != null;

  bool _isProductAutoConvert(Map<String, dynamic>? prod) =>
      CalculationService.isProductAutoConvert(prod);

  List<Map<String, dynamic>> _subTypesForProduct(int? productId) {
    final prod = _findProduct(productId);
    final typeId = _toInt(prod?['type_id'] ?? prod?['product_type']?['id']);
    if (typeId == null) return [];
    return _allSubTypes.where((st) => _toInt(st['product_type_id']) == typeId).toList();
  }

  @override
  void initState() {
    super.initState();
    final seenSubIds = <dynamic>{};
    for (final pr in widget.products) {
      final pt = pr['product_type'];
      if (pt is Map && pt['sub_types'] is List) {
        for (final st in (pt['sub_types'] as List)) {
          if (st is Map && seenSubIds.add(st['id'])) {
            _allSubTypes.add(Map<String, dynamic>.from(st));
          }
        }
      }
    }
    try {
      Provider.of<ApiService>(context, listen: false).getProductSubTypes().then((rows) {
        if (mounted && rows.isNotEmpty) {
          setState(() => _allSubTypes = rows);
        }
      }).catchError((_) {});
    } catch (_) {}
    final item = widget.item;
    final int? editProdId = _isEdit ? _toInt(item!['product_id']) : null;
    _selectedEmpId = _isEdit
        ? _toInt(item!['handled_by_employee_id'])
        : (widget.employees.isNotEmpty ? _toInt(widget.employees.first['id']) : null);
    _vendorsList = List<dynamic>.from(widget.vendors);
    _selectedVendorId = _isEdit
        ? _toInt(item!['vendor_id'])
        : (_vendorsList.isNotEmpty ? _toInt(_vendorsList.first['id']) : null);
    _selectedDateTime = _isEdit
        ? (DateTime.tryParse(item!['date']?.toString() ?? '') ?? DateTime.now())
        : DateTime.now();

    _candidateMaterials = widget.products.where((p) => _isRawMaterialProduct(p)).toList();
    if (_isEdit && editProdId != null) {
      final editProd = _findProduct(editProdId);
      if (editProd != null && !_candidateMaterials.any((p) => _toInt(p['id']) == editProdId)) {
        _candidateMaterials.insert(0, editProd);
      }
    }

    if (_isEdit && item != null) {
      final prod = _findProduct(editProdId) ??
          (item['product'] is Map ? Map<String, dynamic>.from(item['product']) : null);
      final pUnit = _resolvePrimaryUnit(prod, item['unit_type']);
      final sUnit = _resolveSecondaryUnit(prod, null);
      final conv = _resolveConversionFactor(prod);
      final isAutoConvert = _isProductAutoConvert(prod);
      final hasSec = CalculationService.hasSecondaryUnit(sUnit) &&
          pUnit.trim().toLowerCase() != sUnit.trim().toLowerCase();

      final double? pq = (item['quantity_primary'] as num?)?.toDouble();
      final double? sq = (item['quantity_secondary'] as num?)?.toDouble();
      final double? rawPpu = (item['price_per_unit'] as num?)?.toDouble();
      final double cost = (item['cost'] as num?)?.toDouble() ?? 0.0;
      final String enteredUnit = (item['unit_type'] ?? '').toString().trim();
      final bool usedSec = hasSec && enteredUnit.toLowerCase() == sUnit.trim().toLowerCase();

      String initPriQty = pq != null ? CalculationService.formatStockQuantity(pq) : '';
      String initSecQty = '';
      if (hasSec) {
        if (sq != null) {
          initSecQty = CalculationService.formatStockQuantity(sq);
        } else if (pq != null && isAutoConvert) {
          initSecQty = CalculationService.formatStockQuantity(
            CalculationService.convertPrimaryToSecondary(pq, conv),
          );
        }
      }

      String initPriPrice = '';
      String initSecPrice = '';
      if (usedSec) {
        final double secPrice = (rawPpu != null && rawPpu > 0)
            ? rawPpu
            : (sq != null && sq > 0 && cost > 0 ? cost / sq : 0.0);
        if (secPrice > 0) {
          initSecPrice = CalculationService.formatStockQuantity(secPrice);
          final savedPriP = (item['price_per_primary'] as num?)?.toDouble();
          if (savedPriP != null && savedPriP > 0) {
            initPriPrice = CalculationService.formatStockQuantity(savedPriP);
          } else if (isAutoConvert) {
            initPriPrice = CalculationService.formatStockQuantity(
              CalculationService.convertSecondaryPriceToPrimary(secPrice, conv),
            );
          }
        }
      } else {
        final double priPrice = (rawPpu != null && rawPpu > 0)
            ? rawPpu
            : (pq != null && pq > 0 && cost > 0 ? cost / pq : 0.0);
        if (priPrice > 0) {
          initPriPrice = CalculationService.formatStockQuantity(priPrice);
          if (hasSec) {
            final savedSecP = (item['price_per_secondary'] as num?)?.toDouble();
            if (savedSecP != null && savedSecP > 0) {
              initSecPrice = CalculationService.formatStockQuantity(savedSecP);
            } else if (isAutoConvert) {
              initSecPrice = CalculationService.formatStockQuantity(
                CalculationService.convertPrimaryPriceToSecondary(priPrice, conv),
              );
            }
          }
        }
      }

      _items.add(
        _PurchaseItemDraft(
          productId: editProdId,
          subTypeId: _toInt(item['sub_type_id']) ?? _toInt(prod?['sub_type_id']),
          subTypeName: item['sub_type_name']?.toString() ??
              item['sub_type']?['name']?.toString() ??
              prod?['sub_type']?['name']?.toString(),
          primaryUnit: pUnit,
          secondaryUnit: sUnit,
          conversionFactor: conv,
          autoConvert: isAutoConvert,
          qtySource: usedSec ? 'secondary' : 'primary',
          priceSource: usedSec ? 'secondary' : 'primary',
          initialPriQty: initPriQty,
          initialSecQty: initSecQty,
          initialPriPrice: initPriPrice,
          initialSecPrice: initSecPrice,
        ),
      );
      if (FormatService.isPurchaseTotalEditable) {
        final double rawInitAmt = _computeItemAmount(_items.last);
        final double? savedCost = (item['cost'] as num?)?.toDouble();
        if (savedCost != null && (savedCost - rawInitAmt).abs() > 0.01) {
          _manualGrandTotal = savedCost;
          _manualGrandTotalCtrl.text = savedCost.toStringAsFixed(savedCost == savedCost.roundToDouble() ? 0 : 2);
        }
      }
    } else {
      _items.add(_createNewDraft());
    }
  }

  _PurchaseItemDraft _createNewDraft() {
    final int? firstPid = _candidateMaterials.isNotEmpty
        ? _toInt(_candidateMaterials.first['id'])
        : null;
    final prod = _findProduct(firstPid);
    final pUnit = _resolvePrimaryUnit(prod, null);
    final sUnit = _resolveSecondaryUnit(prod, null);
    final conv = _resolveConversionFactor(prod);
    final isAutoConvert = _isProductAutoConvert(prod);
    final hasSec = CalculationService.hasSecondaryUnit(sUnit) &&
        pUnit.trim().toLowerCase() != sUnit.trim().toLowerCase();
    final defPrice = double.tryParse(prod?['default_purchase_price']?.toString() ?? '');
    final String initPriPrice =
        (defPrice != null && defPrice > 0) ? CalculationService.formatStockQuantity(defPrice) : '';
    final String initSecPrice = (isAutoConvert && hasSec && defPrice != null && defPrice > 0)
        ? CalculationService.formatStockQuantity(
            CalculationService.convertPrimaryPriceToSecondary(defPrice, conv),
          )
        : '';
    return _PurchaseItemDraft(
      productId: firstPid,
      subTypeId: _toInt(prod?['sub_type_id']),
      subTypeName: prod?['sub_type']?['name']?.toString() ?? prod?['sub_type_name']?.toString(),
      primaryUnit: pUnit,
      secondaryUnit: sUnit,
      conversionFactor: conv,
      autoConvert: isAutoConvert,
      initialPriPrice: initPriPrice,
      initialSecPrice: initSecPrice,
    );
  }

  @override
  void dispose() {
    _coordinator.dispose();
    _manualGrandTotalCtrl.dispose();
    for (final it in _items) {
      it.dispose();
    }
    super.dispose();
  }

  int? _toInt(dynamic val) {
    if (val == null) return null;
    if (val is int) return val;
    if (val is num) return val.toInt();
    return int.tryParse(val.toString());
  }

  Map<String, dynamic>? _findProduct(int? id) {
    if (id == null) return null;
    for (final p in widget.products) {
      if (p != null && _toInt(p['id']) == id) {
        return Map<String, dynamic>.from(p as Map);
      }
    }
    return null;
  }

  String _resolvePrimaryUnit(Map<String, dynamic>? prod, dynamic fallback) {
    final pVal = prod?['primary_unit']?.toString().trim() ?? '';
    if (pVal.isNotEmpty) return pVal;
    final fVal = fallback?.toString().trim() ?? '';
    return fVal.isNotEmpty ? fVal : 'KG';
  }

  String _resolveSecondaryUnit(Map<String, dynamic>? prod, dynamic fallback) {
    final sVal = prod?['secondary_unit']?.toString().trim() ?? '';
    if (CalculationService.hasSecondaryUnit(sVal)) return sVal;
    final fVal = fallback?.toString().trim() ?? '';
    return CalculationService.hasSecondaryUnit(fVal) ? fVal : '';
  }

  double _resolveConversionFactor(Map<String, dynamic>? prod) {
    final c = double.tryParse(prod?['conversion_factor']?.toString() ?? '');
    return CalculationService.isValidConversionFactor(c) ? c! : 1.0;
  }

  void _onProductSelected(_PurchaseItemDraft item, int? productId) {
    setState(() {
      _errorMessage = null;
      _resetManualGrandTotal();
      item.productId = productId;
      final prod = _findProduct(productId);
      if (prod == null) return;

      item.primaryUnit = _resolvePrimaryUnit(prod, item.primaryUnit);
      item.secondaryUnit = _resolveSecondaryUnit(prod, null);
      item.conversionFactor = _resolveConversionFactor(prod);
      item.autoConvert = _isProductAutoConvert(prod);
      item.subTypeId = _toInt(prod['sub_type_id']);
      item.subTypeName = prod['sub_type']?['name']?.toString() ?? prod['sub_type_name']?.toString();

      final defPrice = double.tryParse(prod['default_purchase_price']?.toString() ?? '');
      if (defPrice != null && defPrice > 0) {
        item.priceSource = 'primary';
        item.priPriceCtrl.text = CalculationService.formatStockQuantity(defPrice);
      }

      if (!item.hasSecondaryUnit) {
        item.qtySource = 'primary';
        item.priceSource = 'primary';
        item.secQtyCtrl.clear();
        item.secPriceCtrl.clear();
        return;
      }

      item.isUpdating = true;
      try {
        if (item.autoConvert) {
          final pq = double.tryParse(item.priQtyCtrl.text.replaceAll(',', '').trim());
          final sq = double.tryParse(item.secQtyCtrl.text.replaceAll(',', '').trim());
          if (item.qtySource == 'secondary' && sq != null && sq >= 0) {
            item.priQtyCtrl.text = CalculationService.formatStockQuantity(
              CalculationService.convertSecondaryToPrimary(sq, item.conversionFactor),
            );
          } else if (pq != null && pq >= 0) {
            item.secQtyCtrl.text = CalculationService.formatStockQuantity(
              CalculationService.convertPrimaryToSecondary(pq, item.conversionFactor),
            );
          }
        }

        if (item.autoConvert) {
          final pp = double.tryParse(item.priPriceCtrl.text.replaceAll(',', '').trim());
          final sp = double.tryParse(item.secPriceCtrl.text.replaceAll(',', '').trim());
          if (item.priceSource == 'secondary' && sp != null && sp >= 0) {
            item.priPriceCtrl.text = CalculationService.formatStockQuantity(
              CalculationService.convertSecondaryPriceToPrimary(sp, item.conversionFactor),
            );
          } else if (pp != null && pp >= 0) {
            item.secPriceCtrl.text = CalculationService.formatStockQuantity(
              CalculationService.convertPrimaryPriceToSecondary(pp, item.conversionFactor),
            );
          }
        } else if (defPrice != null && defPrice > 0) {
          item.secPriceCtrl.clear();
        }
      } finally {
        item.isUpdating = false;
      }
    });
  }

  void _syncPairedField(
    _PurchaseItemDraft item,
    String rawValue, {
    required bool isQuantity,
    required bool fromPrimary,
  }) {
    if (item.isUpdating) return;
    setState(() {
      _errorMessage = null;
      _resetManualGrandTotal();
      if (isQuantity) {
        item.qtySource = fromPrimary ? 'primary' : 'secondary';
      } else {
        item.priceSource = fromPrimary ? 'primary' : 'secondary';
      }
      if (!item.autoConvert ||
          !item.hasSecondaryUnit ||
          !CalculationService.isValidConversionFactor(item.conversionFactor)) {
        item.isUpdating = true;
        try {
          item.reverseHint = null;
          final amt = _computeItemAmount(item);
          final amtTxt = amt > 0 ? amt.toStringAsFixed(2) : '';
          item.totalCtrl.value = TextEditingValue(
            text: amtTxt,
            selection: TextSelection.collapsed(offset: amtTxt.length),
          );
        } finally {
          item.isUpdating = false;
        }
        return;
      }

      final targetCtrl = isQuantity
          ? (fromPrimary ? item.secQtyCtrl : item.priQtyCtrl)
          : (fromPrimary ? item.secPriceCtrl : item.priPriceCtrl);

      item.isUpdating = true;
      try {
        final trimmed = rawValue.replaceAll(',', '').trim();
        if (trimmed.isEmpty) {
          targetCtrl.clear();
        } else {
          final parsed = double.tryParse(trimmed);
          if (parsed != null && parsed.isFinite && parsed >= 0) {
            final converted = isQuantity
                ? (fromPrimary
                    ? CalculationService.convertPrimaryToSecondary(parsed, item.conversionFactor)
                    : CalculationService.convertSecondaryToPrimary(parsed, item.conversionFactor))
                : (fromPrimary
                    ? CalculationService.convertPrimaryPriceToSecondary(parsed, item.conversionFactor)
                    : CalculationService.convertSecondaryPriceToPrimary(parsed, item.conversionFactor));

            final formatted = CalculationService.formatStockQuantity(converted);
            targetCtrl.value = TextEditingValue(
              text: formatted,
              selection: TextSelection.collapsed(offset: formatted.length),
            );
          }
        }
        item.reverseHint = null;
        final amt = _computeItemAmount(item);
        final amtTxt = amt > 0 ? amt.toStringAsFixed(2) : '';
        item.totalCtrl.value = TextEditingValue(
          text: amtTxt,
          selection: TextSelection.collapsed(offset: amtTxt.length),
        );
      } finally {
        item.isUpdating = false;
      }
    });
  }

  void _onItemTotalChanged(_PurchaseItemDraft item, String rawTotal) {
    if (item.isUpdating) return;
    setState(() {
      _errorMessage = null;
      _resetManualGrandTotal();
      item.isUpdating = true;
      try {
        item.reverseHint = applyLineTotalReverseCalculation(
          rawTotalText: rawTotal,
          priQtyCtrl: item.priQtyCtrl,
          secQtyCtrl: item.secQtyCtrl,
          priPriceCtrl: item.priPriceCtrl,
          secPriceCtrl: item.secPriceCtrl,
          conversionFactor: item.conversionFactor,
          hasSecondaryUnit: item.hasSecondaryUnit,
          autoConvert: item.autoConvert,
          reverseSolveMode: item.reverseSolveMode,
          anchorQtySide: item.qtySource,
          anchorPriceSide: item.priceSource,
          onSourcesUpdated: ({String? qtySource, String? priceSource}) {
            if (qtySource != null) item.qtySource = qtySource;
            if (priceSource != null) item.priceSource = priceSource;
          },
        );
      } finally {
        item.isUpdating = false;
      }
    });
  }

  double _computeItemAmount(_PurchaseItemDraft item) {
    return CalculationService.calculateSalesLineAmount(
      primaryQty: double.tryParse(item.priQtyCtrl.text.replaceAll(',', '').trim()),
      secondaryQty: double.tryParse(item.secQtyCtrl.text.replaceAll(',', '').trim()),
      primaryPrice: double.tryParse(item.priPriceCtrl.text.replaceAll(',', '').trim()),
      secondaryPrice: double.tryParse(item.secPriceCtrl.text.replaceAll(',', '').trim()),
      conversionFactor: item.conversionFactor,
      hasSecondaryUnit: item.hasSecondaryUnit,
      autoConvert: item.autoConvert,
      qtySource: item.qtySource,
      priceSource: item.priceSource,
    );
  }

  Future<void> _handleSave() async {
    if (_saving) return;
    if (!await _coordinator.validateAndFocus()) {
      setState(() => _errorMessage = null);
      return;
    }

    final selectedItems = _items.where((it) => it.productId != null).toList();
    if (selectedItems.isEmpty) {
      setState(() => _errorMessage = 'Please select at least one material.');
      return;
    }

    final List<Map<String, dynamic>> payloads = [];
    for (final it in selectedItems) {
      final prodObj = _findProduct(it.productId);
      if (prodObj == null) {
        setState(() => _errorMessage = 'Please select a valid material for all items.');
        return;
      }

      double? pq = double.tryParse(it.priQtyCtrl.text.replaceAll(',', '').trim());
      double? sq = double.tryParse(it.secQtyCtrl.text.replaceAll(',', '').trim());
      double? pp = double.tryParse(it.priPriceCtrl.text.replaceAll(',', '').trim());
      double? sp = double.tryParse(it.secPriceCtrl.text.replaceAll(',', '').trim());

      if (it.hasSecondaryUnit &&
          CalculationService.isValidConversionFactor(it.conversionFactor) &&
          it.autoConvert) {
        if (it.qtySource == 'secondary' && sq != null && sq >= 0) {
          pq = CalculationService.convertSecondaryToPrimary(sq, it.conversionFactor);
        } else if (pq != null && pq >= 0) {
          sq ??= CalculationService.convertPrimaryToSecondary(pq, it.conversionFactor);
        }

        if (it.priceSource == 'secondary' && sp != null && sp >= 0) {
          pp = CalculationService.convertSecondaryPriceToPrimary(sp, it.conversionFactor);
        } else if (pp != null && pp >= 0) {
          sp ??= CalculationService.convertPrimaryPriceToSecondary(pp, it.conversionFactor);
        }
      }

      final double finalPriQty = pq ?? 0.0;
      final double finalSecQty = sq ?? 0.0;
      if (finalPriQty <= 0 && (it.autoConvert || !it.hasSecondaryUnit || finalSecQty <= 0)) {
        setState(() => _errorMessage = 'Quantity must be greater than 0 for all items.');
        return;
      }
      if ((pp ?? 0.0) < 0 || finalSecQty < 0 || (sp ?? 0.0) < 0) {
        setState(() => _errorMessage = 'Quantities and prices cannot be negative.');
        return;
      }

      final double amount = _computeItemAmount(it);
      final bool useSecondaryUnitPrice = it.hasSecondaryUnit &&
          ((!it.autoConvert && finalPriQty <= 0 && finalSecQty > 0) ||
              (it.autoConvert && it.priceSource == 'secondary'));
      final String unitType = useSecondaryUnitPrice
          ? it.secondaryUnit
          : (it.primaryUnit.isNotEmpty ? it.primaryUnit : 'Primary');
      final double savedPpu = useSecondaryUnitPrice ? (sp ?? 0.0) : (pp ?? 0.0);

      payloads.add({
        'product_id': it.productId,
        'sub_type_id': it.subTypeId,
        'sub_type_name': it.subTypeName,
        'quantity_primary': CalculationService.roundStockQuantity(finalPriQty),
        'quantity_secondary': it.hasSecondaryUnit && sq != null
            ? CalculationService.roundStockQuantity(sq)
            : null,
        'unit_type': unitType,
        'price_per_unit': CalculationService.roundStockQuantity(savedPpu),
        if (pp != null) 'price_per_primary': CalculationService.roundStockQuantity(pp),
        if (it.hasSecondaryUnit && sp != null)
          'price_per_secondary': CalculationService.roundStockQuantity(sp),
        'handled_by_employee_id': _selectedEmpId,
        'vendor_id': _selectedVendorId,
        'cost': CalculationService.roundStockQuantity(amount, decimals: 2),
        'date': _selectedDateTime.toIso8601String(),
      });
    }

    double rawSubtotal = 0.0;
    for (final p in payloads) {
      rawSubtotal += (p['cost'] as num?)?.toDouble() ?? 0.0;
    }
    rawSubtotal = CalculationService.roundStockQuantity(rawSubtotal, decimals: 2);
    final double autoRoundedTotal = CalculationService.applyRoundOff(
      rawSubtotal,
      FormatService.purchaseTotalRoundOffRule,
    );
    final double effectiveGrandTotal = (FormatService.isPurchaseTotalEditable && _manualGrandTotal != null)
        ? CalculationService.roundStockQuantity(_manualGrandTotal!, decimals: 2)
        : autoRoundedTotal;
    final double roundOffDelta = CalculationService.roundStockQuantity(
      effectiveGrandTotal - rawSubtotal,
      decimals: 2,
    );
    if (payloads.isNotEmpty && roundOffDelta.abs() > 0.001) {
      final lastCost = (payloads.last['cost'] as num?)?.toDouble() ?? 0.0;
      payloads.last['cost'] = CalculationService.roundStockQuantity(lastCost + roundOffDelta, decimals: 2);
    }

    setState(() {
      _saving = true;
      _errorMessage = null;
    });
    try {
      if (widget.onSaveOverride != null) {
        for (final data in payloads) {
          await widget.onSaveOverride!(data, _isEdit ? _toInt(widget.item!['id']) : null);
        }
      } else {
        final api = Provider.of<ApiService>(context, listen: false);
        if (_isEdit) {
          await api.updateRawMaterial(_toInt(widget.item!['id'])!, payloads.first);
        } else {
          for (final data in payloads) {
            await api.addRawMaterial(data);
          }
        }
        PurchaseTab.purchaseUpdateNotifier.value++;
      }

      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = 'Error saving purchase: ${e.toString().replaceAll('Exception:', '').trim()}';
        });
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_selectedVendorId != null &&
        !_vendorsList.any((v) => _toInt(v['id']) == _selectedVendorId)) {
      _selectedVendorId = _vendorsList.isNotEmpty ? _toInt(_vendorsList.first['id']) : null;
    }
    if (_selectedEmpId != null &&
        !widget.employees.any((e) => _toInt(e['id']) == _selectedEmpId)) {
      _selectedEmpId = widget.employees.isNotEmpty ? _toInt(widget.employees.first['id']) : null;
    }

    double rawSubtotal = 0.0;
    for (final it in _items) {
      rawSubtotal += _computeItemAmount(it);
    }
    rawSubtotal = CalculationService.roundStockQuantity(rawSubtotal, decimals: 2);
    final double autoRoundedTotal = CalculationService.applyRoundOff(
      rawSubtotal,
      FormatService.purchaseTotalRoundOffRule,
    );
    final double grandTotal = (FormatService.isPurchaseTotalEditable && _manualGrandTotal != null)
        ? CalculationService.roundStockQuantity(_manualGrandTotal!, decimals: 2)
        : autoRoundedTotal;
    final double roundOffDelta = CalculationService.roundStockQuantity(
      grandTotal - rawSubtotal,
      decimals: 2,
    );

    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 20),
      title: Text(_isEdit ? 'Edit Purchase' : 'New Purchase'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: SizedBox(
          width: double.maxFinite,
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
                  if (_errorMessage != null) ...[
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      margin: const EdgeInsets.only(bottom: 12),
                      decoration: BoxDecoration(
                        color: Colors.red.shade50,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: Colors.red.shade300),
                      ),
                      child: Text(
                        _errorMessage!,
                        style: TextStyle(color: Colors.red.shade900, fontSize: 12),
                      ),
                    ),
                  ],
                  Row(
                    children: [
                      Expanded(
                        child: AppStandardDropdown<int>(
                          value: _selectedVendorId,
                          items: _vendorsList.map((v) => _toInt(v['id'])).whereType<int>().toList(),
                          labelText: 'Vendor',
                          hintText: 'Select vendor',
                          isRequired: true,
                          enabled: !_saving,
                          validator: (v) => AppValidators.requiredDropdown(v, 'Vendor'),
                          itemLabel: (vid) {
                            for (final v in _vendorsList) {
                              if (_toInt(v['id']) == vid) {
                                return v['name']?.toString() ?? 'Vendor #$vid';
                              }
                            }
                            return 'Vendor #$vid';
                          },
                          onChanged: _saving ? null : (v) => setState(() => _selectedVendorId = v),
                        ),
                      ),
                      const SizedBox(width: 6),
                      if (Provider.of<CompanyProvider>(context, listen: false).isSuperAdmin ||
                          Provider.of<CompanyProvider>(context, listen: false)
                              .hasPermission('purchases.vendors', 'view') ||
                          Provider.of<CompanyProvider>(context, listen: false)
                              .hasPermission('purchases', 'read') ||
                          Provider.of<CompanyProvider>(context, listen: false)
                              .hasPermission('purchases', 'manage'))
                        OutlinedButton.icon(
                          key: const Key('purchase_add_vendor_shortcut'),
                          onPressed: _saving
                              ? null
                              : () async {
                                  final prevIds = _vendorsList
                                      .map((v) => _toInt(v['id']))
                                      .whereType<int>()
                                      .toSet();
                                  await Navigator.of(context).push(
                                    MaterialPageRoute(
                                      builder: (_) => const PartyManagementScreen(
                                        initialTabKey: 'vendors',
                                      ),
                                    ),
                                  );
                                  if (!mounted) return;
                                  try {
                                    final api = Provider.of<ApiService>(context, listen: false);
                                    final refreshed = await api.getVendors();
                                    if (!mounted) return;
                                    setState(() {
                                      _vendorsList = refreshed
                                          .whereType<Map>()
                                          .map((e) => Map<String, dynamic>.from(e))
                                          .toList();
                                      for (final v in _vendorsList) {
                                        final id = _toInt(v['id']);
                                        if (id != null && !prevIds.contains(id)) {
                                          _selectedVendorId = id;
                                          break;
                                        }
                                      }
                                    });
                                  } catch (_) {}
                                },
                          icon: const Icon(Icons.add_business_outlined, size: 18),
                          label: const Text('Add Vendor'),
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  LayoutBuilder(
                    builder: (ctx, box) {
                      final empDropdown = AppStandardDropdown<int>(
                        value: _selectedEmpId,
                        items: widget.employees.map((e) => _toInt(e['id'])).whereType<int>().toList(),
                        labelText: 'Handled By',
                        hintText: 'Select employee',
                        isRequired: true,
                        enabled: !_saving,
                        validator: (v) => v == null ? 'Please select an employee' : null,
                        itemLabel: (eid) {
                          for (final e in widget.employees) {
                            if (_toInt(e['id']) == eid) {
                              return e['name']?.toString() ?? 'Employee #$eid';
                            }
                          }
                          return 'Employee #$eid';
                        },
                        onChanged: _saving ? null : (v) => setState(() => _selectedEmpId = v),
                      );
                      final dateField = InkWell(
                        onTap: _saving
                            ? null
                            : () async {
                                final d = await showDatePicker(
                                  context: context,
                                  initialDate: _selectedDateTime,
                                  firstDate: DateTime(2020),
                                  lastDate: DateTime(2030),
                                );
                                if (d != null && mounted) setState(() => _selectedDateTime = d);
                              },
                        child: InputDecorator(
                          decoration: const InputDecoration(
                            labelText: 'Date',
                            isDense: true,
                            border: OutlineInputBorder(),
                            suffixIcon: Icon(Icons.calendar_today, size: 16),
                          ),
                          child: Text(
                            FormatService.formatDate(_selectedDateTime),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      );
                      if (box.maxWidth < 360) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            empDropdown,
                            const SizedBox(height: 10),
                            dateField,
                          ],
                        );
                      }
                      return Row(
                        children: [
                          Expanded(child: empDropdown),
                          const SizedBox(width: 10),
                          Expanded(child: dateField),
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Expanded(
                        child: Text(
                          'Items',
                          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                        ),
                      ),
                      if (!_isEdit)
                        TextButton.icon(
                          key: const Key('pur_add_item_btn'),
                          icon: const Icon(Icons.add_circle_outline, size: 18),
                          label: const Text('Add Item'),
                          onPressed: _saving
                              ? null
                              : () => setState(() {
                                    _resetManualGrandTotal();
                                    _items.add(_createNewDraft());
                                  }),
                        ),
                    ],
                  ),
                ..._items.asMap().entries.map((entry) {
                  final i = entry.key;
                  final it = entry.value;
                  final pUnit = it.primaryUnit;
                  final hasSec = it.hasSecondaryUnit;
                  final sUnitDisplay = hasSec ? it.secondaryUnit : pUnit;
                  final itemAmount = _computeItemAmount(it);

                  final List<DropdownMenuItem<int>> productItems = _candidateMaterials
                      .map((p) {
                        final pid = _toInt(p['id']);
                        if (pid == null) return null;
                        final su = p['secondary_unit']?.toString().trim() ?? '';
                        final pu = p['primary_unit']?.toString().trim() ?? '';
                        final unitSummary = CalculationService.hasSecondaryUnit(su) &&
                                pu.toLowerCase() != su.toLowerCase()
                            ? ' ($pu / $su)'
                            : (pu.isNotEmpty ? ' ($pu)' : '');
                        return DropdownMenuItem<int>(
                          value: pid,
                          child: Text(
                            '${CalculationService.formatProductDisplayName(p['name'] ?? 'Product #$pid', product: p)}$unitSummary',
                            overflow: TextOverflow.ellipsis,
                          ),
                        );
                      })
                      .whereType<DropdownMenuItem<int>>()
                      .toList();

                  return Card(
                    margin: const EdgeInsets.symmetric(vertical: 6),
                    elevation: 1,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                      side: BorderSide(color: Colors.grey.shade300),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  'Item ${i + 1}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 13,
                                  ),
                                ),
                              ),
                              if (!_isEdit && _items.length > 1)
                                IconButton(
                                  key: Key('pur_item_${i}_remove_btn'),
                                  icon: const Icon(Icons.delete_outline, color: Colors.red, size: 18),
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints(),
                                  tooltip: 'Remove Item',
                                  onPressed: _saving
                                      ? null
                                      : () => setState(() {
                                            _resetManualGrandTotal();
                                            _items.removeAt(i).dispose();
                                          }),
                                ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          AppStandardDropdown<int>(
                            key: i == 0
                                ? const Key('pur_material_dropdown')
                                : Key('pur_item_${i}_product'),
                            value: productItems.any((d) => d.value == it.productId)
                                ? it.productId
                                : null,
                            items: productItems.map((d) => d.value).whereType<int>().toList(),
                            labelText: 'Product',
                            hintText: 'Select Product',
                            isRequired: true,
                            enabled: !_saving,
                            validator: (v) => v == null ? 'Please select a material' : null,
                            itemLabel: (pid) {
                              for (final p in _candidateMaterials) {
                                if (_toInt(p['id']) == pid) {
                                  final su = p['secondary_unit']?.toString().trim() ?? '';
                                  final pu = p['primary_unit']?.toString().trim() ?? '';
                                  final unitSummary = CalculationService.hasSecondaryUnit(su) &&
                                          pu.toLowerCase() != su.toLowerCase()
                                      ? ' ($pu / $su)'
                                      : (pu.isNotEmpty ? ' ($pu)' : '');
                                  return '${CalculationService.formatProductDisplayName(p['name'] ?? 'Product #$pid', product: p)}$unitSummary';
                                }
                              }
                              return 'Product #$pid';
                            },
                            onChanged: _saving ? null : (v) => _onProductSelected(it, v),
                          ),
                          Builder(
                            builder: (_) {
                              final subTypes = _subTypesForProduct(it.productId);
                              if (subTypes.isEmpty) return const SizedBox.shrink();
                              final validSub = subTypes.any((s) => _toInt(s['id']) == it.subTypeId)
                                  ? it.subTypeId
                                  : null;
                              return Padding(
                                padding: const EdgeInsets.only(top: 10),
                                child: AppStandardDropdown<int?>(
                                  key: Key('pur_item_${i}_subtype'),
                                  value: validSub,
                                  items: <int?>[
                                    null,
                                    ...subTypes.map((st) => _toInt(st['id'])),
                                  ],
                                  labelText: 'Sub-Type',
                                  hintText: 'None',
                                  enabled: !_saving,
                                  itemLabel: (sid) {
                                    if (sid == null) return 'None';
                                    for (final st in subTypes) {
                                      if (_toInt(st['id']) == sid) {
                                        return (st['name'] ?? '').toString();
                                      }
                                    }
                                    return '';
                                  },
                                  onChanged: _saving
                                      ? null
                                      : (val) => setState(() {
                                            it.subTypeId = val;
                                            final m = subTypes.firstWhere(
                                              (s) => _toInt(s['id']) == val,
                                              orElse: () => <String, dynamic>{},
                                            );
                                            it.subTypeName = val != null ? m['name']?.toString() : null;
                                          }),
                                ),
                              );
                            },
                          ),
                          if (hasSec) ...[
                            const SizedBox(height: 6),
                            Text(
                              '1 $sUnitDisplay = ${CalculationService.formatStockQuantity(it.conversionFactor)} $pUnit${it.autoConvert ? ' • Auto Convert ON' : ' • Manual Qty & Price (Auto Convert OFF)'}',
                              style: TextStyle(
                                fontSize: 11,
                                color: it.autoConvert ? Colors.blueGrey.shade700 : Colors.deepOrange.shade700,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                          const SizedBox(height: 10),
                          LayoutBuilder(
                            builder: (ctx, box) {
                              final priQtyField = TextFormField(
                                key: i == 0
                                    ? const Key('pur_primary_qty_field')
                                    : Key('pur_item_${i}_pri_qty'),
                                enabled: !_saving,
                                controller: it.priQtyCtrl,
                                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                decoration: appInputDecoration(
                                  label: 'Quantity ($pUnit)',
                                  required: true,
                                  hintText: 'Enter quantity',
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                                ),
                                validator: (v) {
                                  if (!it.autoConvert && hasSec) {
                                    final sec = double.tryParse(it.secQtyCtrl.text.trim()) ?? 0.0;
                                    if ((v == null || v.trim().isEmpty) && sec > 0) return null;
                                  }
                                  return AppValidators.numberField(
                                    v,
                                    'Quantity',
                                    required: true,
                                    allowZero: false,
                                  );
                                },
                                onChanged: (v) => _syncPairedField(
                                  it,
                                  v,
                                  isQuantity: true,
                                  fromPrimary: true,
                                ),
                              );
                              final secQtyField = TextFormField(
                                key: i == 0
                                    ? const Key('pur_secondary_qty_field')
                                    : Key('pur_item_${i}_sec_qty'),
                                enabled: !_saving && hasSec,
                                controller: it.secQtyCtrl,
                                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                decoration: appInputDecoration(
                                  label: hasSec ? 'Quantity ($sUnitDisplay)' : 'Quantity ($pUnit)',
                                  hintText: hasSec ? 'Enter qty' : 'N/A',
                                  filled: !hasSec,
                                  fillColor: !hasSec ? Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.45) : null,
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                                ),
                                validator: hasSec
                                    ? (v) => AppValidators.numberField(
                                          v,
                                          'Secondary Quantity',
                                          required: false,
                                          allowZero: true,
                                        )
                                    : null,
                                onChanged: !hasSec
                                    ? null
                                    : (v) => _syncPairedField(
                                          it,
                                          v,
                                          isQuantity: true,
                                          fromPrimary: false,
                                        ),
                              );
                              if (box.maxWidth < 300) {
                                return Column(
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: [
                                    priQtyField,
                                    const SizedBox(height: 8),
                                    secQtyField,
                                  ],
                                );
                              }
                              return Row(
                                children: [
                                  Expanded(child: priQtyField),
                                  const SizedBox(width: 8),
                                  Expanded(child: secQtyField),
                                ],
                              );
                            },
                          ),
                          const SizedBox(height: 10),
                          LayoutBuilder(
                            builder: (ctx, box) {
                              final priPriceField = TextFormField(
                                key: i == 0
                                    ? const Key('pur_ppu_field')
                                    : Key('pur_item_${i}_pri_price'),
                                enabled: !_saving,
                                controller: it.priPriceCtrl,
                                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                decoration: InputDecoration(
                                  labelText: 'Price / $pUnit',
                                  prefixText: '${FormatService.currencySymbol} ',
                                  hintText: 'Enter price',
                                  isDense: true,
                                  border: const OutlineInputBorder(),
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                                ),
                                onChanged: (v) => _syncPairedField(
                                  it,
                                  v,
                                  isQuantity: false,
                                  fromPrimary: true,
                                ),
                              );
                              final secPriceField = TextFormField(
                                key: i == 0
                                    ? const Key('pur_sec_price_field')
                                    : Key('pur_item_${i}_sec_price'),
                                enabled: !_saving && hasSec,
                                controller: it.secPriceCtrl,
                                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                decoration: InputDecoration(
                                  labelText: hasSec ? 'Price / $sUnitDisplay' : 'Price / $pUnit',
                                  prefixText: hasSec ? '${FormatService.currencySymbol} ' : '',
                                  hintText: hasSec ? 'Enter price' : 'N/A',
                                  filled: !hasSec,
                                  fillColor: !hasSec ? Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.45) : null,
                                  isDense: true,
                                  border: const OutlineInputBorder(),
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                                ),
                                onChanged: !hasSec
                                    ? null
                                    : (v) => _syncPairedField(
                                          it,
                                          v,
                                          isQuantity: false,
                                          fromPrimary: false,
                                        ),
                              );
                              if (box.maxWidth < 300) {
                                return Column(
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: [
                                    priPriceField,
                                    const SizedBox(height: 8),
                                    secPriceField,
                                  ],
                                );
                              }
                              return Row(
                                children: [
                                  Expanded(child: priPriceField),
                                  const SizedBox(width: 8),
                                  Expanded(child: secPriceField),
                                ],
                              );
                            },
                          ),
                          const SizedBox(height: 10),
                          DualUnitItemTotalControl(
                            amountTextKey: i == 0
                                ? const Key('pur_item_0_amount')
                                : Key('pur_item_${i}_amount'),
                            totalFieldKey: i == 0
                                ? const Key('pur_item_0_total_field')
                                : Key('pur_item_${i}_total_field'),
                            totalCtrl: it.totalCtrl,
                            computedAmount: itemAmount,
                            formulaLabel: hasSec && it.qtySource == 'secondary'
                                ? 'Amount ($sUnitDisplay × Price / $sUnitDisplay)'
                                : 'Amount ($pUnit × Price / $pUnit)',
                            enabled: !_saving,
                            reverseSolveMode: it.reverseSolveMode,
                            hintText: it.reverseHint,
                            accentColor: Colors.green.shade800,
                            onTotalChanged: (v) => _onItemTotalChanged(it, v),
                            onModeChanged: (mode) {
                              setState(() {
                                it.reverseSolveMode = mode;
                                it.reverseHint = null;
                              });
                              if (it.totalCtrl.text.trim().isNotEmpty) {
                                _onItemTotalChanged(it, it.totalCtrl.text);
                              }
                            },
                          ),
                        ],
                      ),
                    ),
                  );
                }),
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: Colors.blue.withValues(alpha: 0.06),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (roundOffDelta.abs() > 0.001) ...[
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text('Subtotal', style: TextStyle(fontSize: 12)),
                            Text('${FormatService.currencySymbol}${rawSubtotal.toStringAsFixed(2)}', style: const TextStyle(fontSize: 12)),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text('Round-Off', style: TextStyle(fontSize: 12)),
                            Text(
                              '${roundOffDelta >= 0 ? '+' : ''}${FormatService.currencySymbol}${roundOffDelta.toStringAsFixed(2)}',
                              key: const Key('pur_round_off_text'),
                              style: const TextStyle(fontSize: 12),
                            ),
                          ],
                        ),
                        const Divider(height: 10),
                      ],
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Expanded(
                            child: Text(
                              'Total Purchase Amount',
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            '${FormatService.currencySymbol}${grandTotal.toStringAsFixed(2)}',
                            key: const Key('pur_total_text'),
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 15,
                              color: Colors.blue.shade900,
                            ),
                          ),
                        ],
                      ),
                      if (FormatService.isPurchaseTotalEditable) ...[
                        const SizedBox(height: 8),
                        TextFormField(
                          key: const Key('pur_total_editable'),
                          enabled: !_saving,
                          controller: _manualGrandTotalCtrl,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: InputDecoration(
                            labelText: 'Override Total Purchase Amount (Editable)',
                            prefixText: '${FormatService.currencySymbol} ',
                            border: const OutlineInputBorder(),
                            isDense: true,
                            helperText: 'Leave blank for auto (${FormatService.currencySymbol}${autoRoundedTotal.toStringAsFixed(2)} • raw: ${FormatService.currencySymbol}${rawSubtotal.toStringAsFixed(2)})',
                          ),
                          onChanged: (v) {
                            setState(() {
                              final t = v.trim();
                              _manualGrandTotal = t.isEmpty ? null : double.tryParse(t);
                            });
                          },
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          key: const Key('pur_save_btn'),
          onPressed: _saving ? null : _handleSave,
          child: _saving
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
              : Text(_isEdit ? 'Update' : 'Save'),
        ),
      ],
    );
  }
}

/// Shared Add/Edit Vendor dialog reused by Party Management (VendorsTab) and
/// quick "Add Vendor" shortcuts in Purchases & Purchase Invoice screens.
Future<Map<String, dynamic>?> showQuickVendorFormDialog(
  BuildContext context, {
  dynamic vendor,
  List<String>? initialVendorGroups,
}) async {
  final isEdit = vendor != null;
  final nameCtrl = TextEditingController(text: isEdit ? (vendor['name'] ?? '').toString() : '');
  final contactCtrl = TextEditingController(text: isEdit ? (vendor['contact_person'] ?? '').toString() : '');
  final phoneCtrl = TextEditingController(text: isEdit ? (vendor['phone'] ?? '').toString() : '');
  final addressCtrl = TextEditingController(text: isEdit ? (vendor['address'] ?? '').toString() : '');
  final gstinCtrl = TextEditingController(text: isEdit ? (vendor['gstin'] ?? '').toString() : '');
  final stateCtrl = TextEditingController(text: isEdit ? (vendor['state'] ?? '').toString() : '');

  final api = Provider.of<ApiService>(context, listen: false);
  List<String> vendorGroups = List<String>.from(initialVendorGroups ?? const ['None']);
  if (!vendorGroups.contains('None')) vendorGroups.insert(0, 'None');
  if (initialVendorGroups == null || initialVendorGroups.length <= 1) {
    try {
      final groupConfigs = await api.getAppConfigurations(category: 'Vendor Group', status: 'Active');
      for (final c in groupConfigs) {
        final n = c['name']?.toString() ?? '';
        if (n.isNotEmpty && !vendorGroups.contains(n)) vendorGroups.add(n);
      }
    } catch (_) {}
  }

  String selectedGroup = (isEdit && vendor['vendor_group'] != null && vendorGroups.contains(vendor['vendor_group']))
      ? vendor['vendor_group'].toString()
      : 'None';

  List<Map<String, String>> banks = [];
  List<Map<String, String>> upis = [];
  if (isEdit) {
    try {
      if (vendor['bank_accounts'] != null) {
        banks = List<Map<String, String>>.from(
          jsonDecode(vendor['bank_accounts']).map((x) => Map<String, String>.from(x)),
        );
      }
      if (vendor['upi_ids'] != null) {
        upis = List<Map<String, String>>.from(
          jsonDecode(vendor['upi_ids']).map((x) => Map<String, String>.from(x)),
        );
      }
    } catch (_) {}
  }

  if (!context.mounted) {
    nameCtrl.dispose();
    contactCtrl.dispose();
    phoneCtrl.dispose();
    addressCtrl.dispose();
    gstinCtrl.dispose();
    stateCtrl.dispose();
    return null;
  }

  final vendorCoordinator = FormValidationCoordinator();
  final result = await showDialog<Map<String, dynamic>?>(
    context: context,
    builder: (dialogCtx) => StatefulBuilder(
      builder: (dialogCtx, setDialogState) => AlertDialog(
        title: Text(isEdit ? 'Edit Vendor' : 'Add Vendor'),
        content: SizedBox(
          width: 460,
          child: SingleChildScrollView(
            child: Form(
              key: vendorCoordinator.formKey,
              autovalidateMode: vendorCoordinator.autovalidateMode,
              onChanged: vendorCoordinator.onFormChanged,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.only(bottom: 8),
                    child: AppRequiredLegend(),
                  ),
                  ValidationSummaryBanner(coordinator: vendorCoordinator),
                  TextFormField(
                    key: const Key('vendor_form_name_field'),
                    controller: nameCtrl,
                    decoration: appInputDecoration(
                      label: 'Vendor Name',
                      required: true,
                      hintText: 'Enter vendor or business name',
                    ),
                    validator: (v) => AppValidators.requiredText(v, 'Vendor Name'),
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: contactCtrl,
                    decoration: appInputDecoration(
                      label: 'Contact Person',
                      hintText: 'Enter contact person name',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: phoneCtrl,
                    keyboardType: TextInputType.phone,
                    decoration: appInputDecoration(
                      label: 'Phone',
                      hintText: 'Enter phone number',
                    ),
                    validator: (v) => AppValidators.phone(v, required: false),
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: addressCtrl,
                    decoration: appInputDecoration(
                      label: 'Address',
                      hintText: 'Enter address',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: gstinCtrl,
                    textCapitalization: TextCapitalization.characters,
                    decoration: appInputDecoration(
                      label: 'GSTIN',
                      hintText: 'e.g. 33AAAAA0000A1Z5',
                    ),
                    validator: (v) => AppValidators.gstin(v, required: false),
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: stateCtrl,
                    decoration: appInputDecoration(
                      label: 'State',
                      hintText: 'Enter state',
                    ),
                  ),
                const SizedBox(height: 12),
                ContextualLookupDropdown(
                  value: selectedGroup,
                  labelText: 'Vendor Group',
                  items: vendorGroups,
                  lookupCategory: 'Vendor Group',
                  onRefreshRequested: () async {
                    final groupConfigs = await api.getAppConfigurations(category: 'Vendor Group', status: 'Active');
                    final fresh = groupConfigs.map((c) => c['name']?.toString() ?? '').where((n) => n.isNotEmpty).toList();
                    if (fresh.isNotEmpty) {
                      setDialogState(() {
                        vendorGroups = ['None', ...fresh.where((e) => e != 'None')];
                      });
                    }
                  },
                  onChanged: (v) {
                    if (v != null) {
                      setDialogState(() {
                        if (!vendorGroups.contains(v)) vendorGroups.add(v);
                        selectedGroup = v;
                      });
                    }
                  },
                ),
                const Divider(),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('Bank Details', style: TextStyle(fontWeight: FontWeight.bold)),
                    IconButton(
                      icon: const Icon(Icons.add_circle, color: Colors.blue),
                      onPressed: () {
                        setDialogState(() {
                          banks.add({
                            'ac_no': '',
                            'ifsc': '',
                            'bank_name': '',
                            'ac_type': 'Savings',
                            'bank_address': '',
                          });
                        });
                      },
                    ),
                  ],
                ),
                ...banks.asMap().entries.map((entry) {
                  final i = entry.key;
                  final b = entry.value;
                  return Card(
                    child: Padding(
                      padding: const EdgeInsets.all(8.0),
                      child: Column(
                        children: [
                          Row(
                            children: [
                              Expanded(child: Text('Account #${i + 1}')),
                              IconButton(
                                icon: const Icon(Icons.remove_circle, color: Colors.red),
                                onPressed: () => setDialogState(() => banks.removeAt(i)),
                              ),
                            ],
                          ),
                          TextFormField(
                            initialValue: b['bank_name'] ?? '',
                            onChanged: (v) => b['bank_name'] = v,
                            decoration: const InputDecoration(labelText: 'Bank Name'),
                          ),
                          TextFormField(
                            initialValue: b['ac_no'] ?? '',
                            onChanged: (v) => b['ac_no'] = v,
                            decoration: const InputDecoration(labelText: 'A/C Number'),
                          ),
                          TextFormField(
                            initialValue: b['ifsc'] ?? '',
                            onChanged: (v) => b['ifsc'] = v,
                            decoration: const InputDecoration(labelText: 'IFSC'),
                          ),
                          AppStandardDropdown<String>(
                            value: ['Savings', 'Current'].contains(b['ac_type']) ? b['ac_type'] : 'Savings',
                            items: const ['Savings', 'Current'],
                            labelText: 'A/C Type',
                            hintText: 'Select A/C Type',
                            enableSearch: false,
                            onChanged: (v) => setDialogState(() => b['ac_type'] = v ?? 'Savings'),
                          ),
                          TextFormField(
                            initialValue: b['bank_address'] ?? '',
                            onChanged: (v) => b['bank_address'] = v,
                            decoration: const InputDecoration(labelText: 'Bank Address'),
                          ),
                        ],
                      ),
                    ),
                  );
                }),
                const Divider(),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('UPI Details', style: TextStyle(fontWeight: FontWeight.bold)),
                    IconButton(
                      icon: const Icon(Icons.add_circle, color: Colors.deepPurple),
                      onPressed: () {
                        setDialogState(() => upis.add({'label': 'Primary', 'upi_id': ''}));
                      },
                    ),
                  ],
                ),
                ...upis.asMap().entries.map((entry) {
                  final i = entry.key;
                  final u = entry.value;
                  return Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          initialValue: u['label'] ?? '',
                          onChanged: (v) => u['label'] = v,
                          decoration: const InputDecoration(labelText: 'Label'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 2,
                        child: TextFormField(
                          initialValue: u['upi_id'] ?? '',
                          onChanged: (v) => u['upi_id'] = v,
                          decoration: const InputDecoration(labelText: 'UPI ID'),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.remove_circle, color: Colors.red),
                        onPressed: () => setDialogState(() => upis.removeAt(i)),
                      ),
                    ],
                  );
                }),
              ],
            ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx, null),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            key: const Key('vendor_form_save_btn'),
            onPressed: () async {
              if (!await vendorCoordinator.validateAndFocus()) return;
              if (!dialogCtx.mounted) return;
              final cleanName = nameCtrl.text.trim();
              final data = <String, dynamic>{
                'name': cleanName,
                'contact_person': contactCtrl.text.trim(),
                'phone': phoneCtrl.text.trim(),
                'address': addressCtrl.text.trim(),
                'gstin': gstinCtrl.text.trim(),
                'state': stateCtrl.text.trim(),
                'vendor_group': selectedGroup == 'None' ? null : selectedGroup,
                'bank_accounts': jsonEncode(banks),
                'upi_ids': jsonEncode(upis),
              };
              try {
                Map<String, dynamic>? saved;
                if (isEdit) {
                  await api.updateVendor(vendor['id'], data);
                  saved = {...Map<String, dynamic>.from(vendor as Map), ...data};
                } else {
                  saved = await api.addVendorReturning(data);
                }
                if (dialogCtx.mounted) Navigator.pop(dialogCtx, saved ?? data);
              } catch (e) {
                if (dialogCtx.mounted) {
                  ScaffoldMessenger.of(dialogCtx).showSnackBar(
                    SnackBar(
                      content: Text('Error saving vendor: ${e.toString().replaceFirst('Exception: ', '')}'),
                      backgroundColor: Colors.red.shade700,
                    ),
                  );
                }
              }
            },
            child: Text(isEdit ? 'Update' : 'Add'),
          ),
        ],
      ),
    ),
  );
  nameCtrl.dispose();
  contactCtrl.dispose();
  phoneCtrl.dispose();
  addressCtrl.dispose();
  gstinCtrl.dispose();
  stateCtrl.dispose();
  return result;
}
