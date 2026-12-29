import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/api_service.dart';
import '../services/calculation_service.dart';
import '../services/format_service.dart';
import '../services/sync_service.dart';
import '../providers/company_provider.dart';
import '../widgets/app_standard_dropdown.dart';
import '../widgets/remark_display.dart';
import '../widgets/form_validation_helper.dart';
import 'package:shared_preferences/shared_preferences.dart';

class ProductionTab extends StatefulWidget {
  final ValueListenable<int>? refreshTrigger;
  const ProductionTab({super.key, this.refreshTrigger});

  @override
  State<ProductionTab> createState() => _ProductionTabState();
}

class _ProductionTabState extends State<ProductionTab> {
  List<dynamic> _entries = [];
  List<dynamic> _products = [];
  List<dynamic> _employees = [];
  List<dynamic> _ratios = [];
  int? _selectedProductId;
  bool _isLoading = true;
  String _defaultUnit = 'Primary';

  DateTime? _startDate;
  DateTime? _endDate;

  void _showEntryDetailsDialog(
    dynamic entry,
    Map<String, dynamic> prod,
    Map<String, dynamic> emp,
  ) {
    final dt = DateTime.tryParse(entry['date']?.toString() ?? '')?.toLocal();
    final double qtyProd = (entry['quantity_primary_produced'] as num?)?.toDouble() ?? 0.0;
    final double conv = (prod['conversion_factor'] as num?)?.toDouble() ?? 1.0;
    final double safeConv = conv > 0 ? conv : 1.0;
    final bool autoConv = CalculationService.isProductAutoConvert(prod);
    final double? savedSecQty = (entry['quantity_secondary_produced'] as num?)?.toDouble();
    final String sUnitStr = prod['secondary_unit']?.toString().trim() ?? '';
    final bool hasSec = CalculationService.hasSecondaryUnit(sUnitStr) &&
        sUnitStr.toLowerCase() != (prod['primary_unit'] ?? '').toString().trim().toLowerCase();
    final double secProd = autoConv
        ? (qtyProd / safeConv)
        : (savedSecQty ?? (qtyProd / safeConv));
    final remarkText = splitRemarks(entry['remarks']);

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Production Entry Details'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                CalculationService.formatProductDisplayName(prod['name'], product: prod),
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
              ),
              const SizedBox(height: 8),
              if (dt != null) Text('Date: ${FormatService.formatDate(dt)}'),
              Text('Handled By: ${emp['name'] ?? 'Unknown'}'),
              Text(
                'Primary Qty: ${CalculationService.formatStockQuantity(qtyProd)} ${prod['primary_unit'] ?? ''}',
              ),
              if (hasSec)
                Text(
                  'Secondary Qty: ${CalculationService.formatStockQuantity(secProd)} $sUnitStr',
                ),
              const SizedBox(height: 8),
              if (remarkText.isNotEmpty)
                RemarkDisplayWidget(remarks: entry['remarks'], label: 'Remark')
              else
                Text(
                  'Remark: —',
                  style: TextStyle(fontSize: 12.5, color: Colors.grey.shade600),
                ),
            ],
          ),
        ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              _showAddEditDialog(entry);
            },
            child: const Text('Edit'),
          ),
        ],
      ),
    );
  }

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
                        "Filter Production",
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
                Builder(
                  builder: (ctx) {
                    final filterProducts = _products
                        .where(
                          (p) =>
                              p['product_type'] == null ||
                              !(p['product_type']['name'] ?? '')
                                      .toString()
                                      .toLowerCase()
                                      .contains('raw material'),
                        )
                        .toList();
                    final validId = (_selectedProductId != null &&
                            _products.any((p) => p['id'] == _selectedProductId))
                        ? _selectedProductId
                        : null;
                    return AppStandardDropdown<int?>(
                      value: validId,
                      items: <int?>[
                        null,
                        ...filterProducts.map((p) => p['id'] as int?),
                      ],
                      labelText: 'Product',
                      hintText: 'All Products',
                      itemLabel: (pid) {
                        if (pid == null) return 'All Products';
                        final p = filterProducts.firstWhere(
                          (item) => item['id'] == pid,
                          orElse: () => null,
                        );
                        return p != null
                            ? CalculationService.formatProductDisplayName(p['name'], product: p)
                            : 'Product #$pid';
                      },
                      onChanged: (v) {
                        setSheetState(() => _selectedProductId = v);
                        setState(() => _selectedProductId = v);
                      },
                    );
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
    _loadData();
    SyncService.dataChangeNotifier.addListener(_onExternalRefresh);
    widget.refreshTrigger?.addListener(_onExternalRefresh);
  }

  @override
  void didUpdateWidget(covariant ProductionTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshTrigger != widget.refreshTrigger) {
      oldWidget.refreshTrigger?.removeListener(_onExternalRefresh);
      widget.refreshTrigger?.addListener(_onExternalRefresh);
    }
  }

  void _onExternalRefresh() {
    if (mounted) _loadData();
  }

  @override
  void dispose() {
    SyncService.dataChangeNotifier.removeListener(_onExternalRefresh);
    widget.refreshTrigger?.removeListener(_onExternalRefresh);
    super.dispose();
  }

  Future<void> _loadData() async {
    final api = Provider.of<ApiService>(context, listen: false);
    final prods = await api.getProducts();
    final emps = await api.getEmployees();
    final entries = await api.getProductionEntries();
    final ratios = await api.getRatios();
    final prefs = await SharedPreferences.getInstance();
    final unitPref = prefs.getString('default_inventory_unit') ?? 'Primary';
    if (!mounted) return;
    setState(() {
      _products = List<dynamic>.from(prods);
      _employees = List<dynamic>.from(emps);
      _entries = List<dynamic>.from(entries);
      _ratios = List<dynamic>.from(ratios);
      _defaultUnit = unitPref;
      _isLoading = false;
    });
  }

  Future<int?> _showQuickAddRawMaterialDialog() async {
    final nameCtrl = TextEditingController();
    final unitCtrl = TextEditingController(text: 'KG');
    final stockCtrl = TextEditingController();
    final dlgFormKey = GlobalKey<FormState>();

    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("New Raw Material Product"),
        content: SingleChildScrollView(
          child: Form(
            key: dlgFormKey,
            child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: nameCtrl,
                decoration: const InputDecoration(
                  labelText: "Raw Material Name *",
                  hintText: "e.g., Coconut Husk, Coir Fiber",
                ),
                validator: (v) => (v == null || v.trim().isEmpty) ? 'Raw Material Name is required' : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: unitCtrl,
                decoration: const InputDecoration(
                  labelText: "Primary Unit *",
                  hintText: "e.g., KG, Bale, Bundle",
                ),
                validator: (v) => (v == null || v.trim().isEmpty) ? 'Primary Unit is required' : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: stockCtrl,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                  labelText: "Initial Stock",
                  hintText: "0",
                ),
              ),
            ],
          ),
        ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text("Cancel"),
          ),
          ElevatedButton(
            onPressed: () {
              if (!(dlgFormKey.currentState?.validate() ?? false)) return;
              Navigator.pop(ctx, true);
            },
            child: const Text("Create"),
          ),
        ],
      ),
    );

    if (result == true && nameCtrl.text.trim().isNotEmpty) {
      final api = Provider.of<ApiService>(context, listen: false);
      final types = await api.getProductTypes();
      var rmType = types.cast<Map<String, dynamic>?>().firstWhere(
        (t) => (t?['name'] ?? '').toString().toLowerCase().contains('raw material'),
        orElse: () => null,
      );
      int? typeId = rmType?['id'];
      if (typeId == null) {
        await api.addProductType({'name': 'Raw Material'});
        final refreshed = await api.getProductTypes();
        final newlyCreated = refreshed.cast<Map<String, dynamic>?>().firstWhere(
          (t) => (t?['name'] ?? '').toString().toLowerCase().contains('raw material'),
          orElse: () => null,
        );
        typeId = newlyCreated?['id'];
      }

      final double initStock = double.tryParse(stockCtrl.text) ?? 0.0;
      await api.addProduct({
        'name': nameCtrl.text.trim(),
        'type_id': typeId,
        'primary_unit': unitCtrl.text.trim().isEmpty ? 'KG' : unitCtrl.text.trim(),
        'stock_primary': initStock,
        'price': 0.0,
      });

      final prods = await api.getProducts();
      final ratios = await api.getRatios();
      setState(() {
        _products = prods;
        _ratios = ratios;
      });

      final newlyAdded = prods.cast<Map<String, dynamic>?>().firstWhere(
        (p) => p?['name'] == nameCtrl.text.trim(),
        orElse: () => null,
      );
      return newlyAdded?['id'];
    }
    return null;
  }

  Future<void> _showAddEditDialog([dynamic entry]) async {
    await showDialog<bool>(
      context: context,
      builder: (_) => ProductionAddEditDialog(
        products: _products,
        employees: _employees,
        ratios: _ratios,
        entry: entry,
        defaultUnit: _defaultUnit,
        onQuickAddRawMaterial: _showQuickAddRawMaterialDialog,
        onSaved: () {
          if (mounted) _loadData();
        },
      ),
    );
  }

  Future<void> _deleteEntry(int id) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text("Delete Production Record?"),
        content: const SingleChildScrollView(
          child: Text("This will reverse the stock addition. Proceed?"),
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
      await Provider.of<ApiService>(
        context,
        listen: false,
      ).deleteProduction(id);
      _loadData();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) return const Center(child: CircularProgressIndicator());

    final filtered = _entries.where((entry) {
      if (_selectedProductId != null &&
          entry['product_id'] != _selectedProductId)
        return false;
      if (_startDate != null && _endDate != null) {
        final d = DateTime.parse(entry['date']).toLocal();
        final dateOnly = DateTime(d.year, d.month, d.day);
        if (dateOnly.isBefore(_startDate!) || dateOnly.isAfter(_endDate!))
          return false;
      }
      return true;
    }).toList();

    return Column(
      children: [
        // Filter & Action Row (Responsive Wrap so Add Production stays clearly visible)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12.0, vertical: 8.0),
          child: Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    ActionChip(
                      avatar: Icon(
                        Icons.filter_list,
                        size: 16,
                        color: (_startDate != null || _selectedProductId != null)
                            ? Colors.blue
                            : null,
                      ),
                      label: Text(
                        (_startDate != null || _selectedProductId != null)
                            ? "Filters Active"
                            : "Filters",
                      ),
                      onPressed: () => _showFilterSheet(),
                    ),
                    if (_startDate != null || _selectedProductId != null)
                      IconButton(
                        icon: const Icon(Icons.clear, color: Colors.red, size: 20),
                        onPressed: () => setState(() {
                          _startDate = null;
                          _endDate = null;
                          _selectedProductId = null;
                        }),
                        tooltip: "Clear Filters",
                      ),
                  ],
                ),
              ),
              Builder(builder: (btnCtx) {
                final cp = Provider.of<CompanyProvider>(btnCtx);
                final canAdd = !cp.isReadOnly && (cp.hasSuperAdminAuthority || cp.hasPermission('production.logs', 'create') || cp.hasPermission('production', 'create') || cp.hasPermission('inventory', 'create') || cp.hasPermission('inventory', 'manage'));
                if (!canAdd) return const SizedBox.shrink();
                return ElevatedButton.icon(
                  key: const Key('production_add_btn'),
                  onPressed: _showAddEditDialog,
                  icon: const Icon(Icons.add_circle_outline, size: 18),
                  label: const Text('Add Production'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.teal.shade700,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                );
              }),
            ],
          ),
        ),
        Container(
          color: Colors.grey[200],
          padding: const EdgeInsets.symmetric(vertical: 8.0, horizontal: 4.0),
          child: Row(
            children: const [
              SizedBox(width: 40),
              SizedBox(
                width: 80,
                child: Text(
                  "Date",
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11),
                ),
              ),
              Expanded(
                flex: 3,
                child: Text(
                  "Details",
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11),
                ),
              ),
              Expanded(
                flex: 3,
                child: Text(
                  "Qty Produced",
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11),
                ),
              ),
              Expanded(
                flex: 2,
                child: Text(
                  "Total Stock",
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
              final entry = filtered[index];
              final dt = DateTime.parse(entry['date']).toLocal();
              final prod = _products.firstWhere(
                (p) => p['id'] == entry['product_id'],
                orElse: () => <String, dynamic>{
                  'name': 'Unknown',
                  'primary_unit': 'Units',
                  'stock_primary': 0,
                },
              );
              final emp = _employees.firstWhere(
                (e) => e['id'] == entry['handled_by_employee_id'],
                orElse: () => <String, dynamic>{'name': 'Unknown'},
              );

              return Card(
                margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8.0),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 40,
                        child: PopupMenuButton<String>(
                          icon: const Icon(Icons.more_vert, size: 20),
                          onSelected: (value) {
                            if (value == 'view') _showEntryDetailsDialog(entry, prod, emp);
                            if (value == 'edit') _showAddEditDialog(entry);
                            if (value == 'delete') _deleteEntry(entry['id']);
                          },
                          itemBuilder: (context) {
                            final cp = Provider.of<CompanyProvider>(context, listen: false);
                            final canEdit = !cp.isReadOnly && (cp.hasSuperAdminAuthority || cp.hasPermission('production.logs', 'edit') || cp.hasPermission('production', 'update') || cp.hasPermission('inventory', 'update') || cp.hasPermission('inventory', 'manage'));
                            final canDel = !cp.isReadOnly && (cp.hasSuperAdminAuthority || cp.hasPermission('production.logs', 'delete') || cp.hasPermission('production', 'delete') || cp.hasPermission('inventory', 'delete') || cp.hasPermission('inventory', 'manage'));
                            return [
                              const PopupMenuItem(
                                value: 'view',
                                child: ListTile(
                                  leading: Icon(Icons.visibility_outlined),
                                  title: Text("View Details"),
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
                              if (canDel)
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
                            ];
                          },
                        ),
                      ),
                      SizedBox(
                        width: 80,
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
                              CalculationService.formatProductDisplayName(prod['name'], product: prod),
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 12,
                              ),
                            ),
                            Text(
                              "By: ${emp['name']}",
                              style: const TextStyle(fontSize: 10),
                            ),
                            if (splitRemarks(entry['remarks']).isNotEmpty)
                              RemarkDisplayWidget(
                                remarks: entry['remarks'],
                                dense: true,
                                color: Colors.grey.shade700,
                              ),
                          ],
                        ),
                      ),
                      Expanded(
                        flex: 3,
                        child: Builder(
                          builder: (context) {
                            final double qtyProd = (entry['quantity_primary_produced'] as num?)?.toDouble() ?? 0.0;
                            final double conv = (prod['conversion_factor'] as num?)?.toDouble() ?? 1.0;
                            final double safeConv = conv > 0 ? conv : 1.0;
                            final bool autoConv = CalculationService.isProductAutoConvert(prod);
                            final double? savedSecQty = (entry['quantity_secondary_produced'] as num?)?.toDouble();
                            final String sUnitStr = prod['secondary_unit']?.toString().trim() ?? '';
                            final bool hasSec = CalculationService.hasSecondaryUnit(sUnitStr) &&
                                sUnitStr.toLowerCase() != (prod['primary_unit'] ?? '').toString().trim().toLowerCase();
                            final double secProd = autoConv
                                ? (qtyProd / safeConv)
                                : (savedSecQty ?? (qtyProd / safeConv));

                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                if (_defaultUnit == 'Secondary' && hasSec) ...[
                                  Text(
                                    "${CalculationService.formatStockQuantity(secProd)} $sUnitStr",
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  Text(
                                    "(${CalculationService.formatStockQuantity(qtyProd)} ${prod['primary_unit']})",
                                    style: const TextStyle(
                                      fontSize: 10,
                                      color: Colors.grey,
                                    ),
                                  ),
                                ] else ...[
                                  Text(
                                    "${CalculationService.formatStockQuantity(qtyProd)} ${prod['primary_unit']}",
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  if (hasSec)
                                    Text(
                                      "(${CalculationService.formatStockQuantity(secProd)} $sUnitStr)",
                                      style: const TextStyle(
                                        fontSize: 10,
                                        color: Colors.grey,
                                      ),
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
                          builder: (context) {
                            final double stockPrimary = (prod['stock_primary'] as num?)?.toDouble() ?? 0.0;
                            final double conv = (prod['conversion_factor'] as num?)?.toDouble() ?? 1.0;
                            final double safeConv = conv > 0 ? conv : 1.0;
                            final bool autoConv = prod['auto_convert'] == null
                                ? true
                                : CalculationService.isProductAutoConvert(prod);
                            final double? savedSecStock = (prod['stock_secondary'] as num?)?.toDouble();
                            final double secStock = (autoConv && safeConv > 0)
                                ? (stockPrimary / safeConv)
                                : (savedSecStock ?? (stockPrimary / safeConv));

                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                if (_defaultUnit == 'Secondary' &&
                                    prod['secondary_unit'] != null) ...[
                                  Text(
                                    "${CalculationService.formatStockQuantity(secStock)} ${prod['secondary_unit']}",
                                    style: const TextStyle(
                                      color: Colors.blue,
                                      fontWeight: FontWeight.bold,
                                      fontSize: 13,
                                    ),
                                  ),
                                  Text(
                                    "${CalculationService.formatStockQuantity(stockPrimary)} ${prod['primary_unit']}",
                                    style: const TextStyle(
                                      fontSize: 10,
                                      color: Colors.grey,
                                    ),
                                  ),
                                ] else ...[
                                  Text(
                                    "${CalculationService.formatStockQuantity(stockPrimary)} ${prod['primary_unit']}",
                                    style: const TextStyle(
                                      color: Colors.blue,
                                      fontWeight: FontWeight.bold,
                                      fontSize: 13,
                                    ),
                                  ),
                                  if (prod['secondary_unit'] != null)
                                    Text(
                                      "${CalculationService.formatStockQuantity(secStock)} ${prod['secondary_unit']}",
                                      style: const TextStyle(
                                        fontSize: 10,
                                        color: Colors.grey,
                                      ),
                                    ),
                                ],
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
              Text(
                "Total Entries: ${filtered.length}",
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              Text(
                "Total Qty: ${filtered.fold<double>(0, (sum, item) => sum + ((item['quantity_primary_produced'] as num?)?.toDouble() ?? 0.0)).toStringAsFixed(2)} Units",
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  color: Colors.blue,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

typedef ProductionSaveCallback = Future<void> Function(Map<String, dynamic> data, int? entryId);

class ProductionAddEditDialog extends StatefulWidget {
  final List<dynamic> products;
  final List<dynamic> employees;
  final List<dynamic> ratios;
  final dynamic entry;
  final String defaultUnit;
  final Future<int?> Function()? onQuickAddRawMaterial;
  final VoidCallback? onSaved;
  final ProductionSaveCallback? onSaveOverride;

  const ProductionAddEditDialog({
    super.key,
    required this.products,
    required this.employees,
    required this.ratios,
    this.entry,
    this.defaultUnit = 'Primary',
    this.onQuickAddRawMaterial,
    this.onSaved,
    this.onSaveOverride,
  });

  @override
  State<ProductionAddEditDialog> createState() => _ProductionAddEditDialogState();
}

class _ProductionAddEditDialogState extends State<ProductionAddEditDialog> {
  final _coordinator = FormValidationCoordinator();
  final _priQtyCtrl = TextEditingController();
  final _secQtyCtrl = TextEditingController();
  final _manualRmQtyCtrl = TextEditingController(text: '1.0');
  final _remarksCtrl = TextEditingController();
  bool _isUpdatingQty = false;
  bool _saveAsPermanentRatio = true;
  bool _saving = false;
  String? _errorMessage;

  late List<dynamic> _candidateProducts;
  late List<dynamic> _rawMaterialProducts;
  int? _selectedProdId;
  int? _selectedEmpId;
  int? _manualRmId;
  late String _qtySource;
  late DateTime _selectedDateTime;

  bool get _isEdit => widget.entry != null;

  int? _toInt(dynamic val) {
    if (val == null) return null;
    if (val is int) return val;
    if (val is num) return val.toInt();
    return int.tryParse(val.toString());
  }

  Map<String, dynamic>? _findProduct(int? pid) {
    if (pid == null) return null;
    for (final p in widget.products) {
      if (p != null && _toInt(p['id']) == pid) {
        return Map<String, dynamic>.from(p as Map);
      }
    }
    return null;
  }

  String _primaryUnit(Map<String, dynamic>? prod) {
    final v = (prod?['primary_unit'] ?? '').toString().trim();
    return v.isNotEmpty ? v : 'KG';
  }

  String _secondaryUnit(Map<String, dynamic>? prod) {
    final s = (prod?['secondary_unit'] ?? '').toString().trim();
    return CalculationService.hasSecondaryUnit(s) ? s : '';
  }

  bool _hasSecondary(Map<String, dynamic>? prod) {
    final s = _secondaryUnit(prod);
    return s.isNotEmpty && s.toLowerCase() != _primaryUnit(prod).toLowerCase();
  }

  double _convFactor(Map<String, dynamic>? prod) {
    final c = (prod?['conversion_factor'] as num?)?.toDouble() ?? 1.0;
    return CalculationService.isValidConversionFactor(c) ? c : 1.0;
  }

  bool _isAutoConvert(Map<String, dynamic>? prod) =>
      CalculationService.isProductAutoConvert(prod);

  @override
  void initState() {
    super.initState();
    _candidateProducts = widget.products
        .where(
          (p) =>
              p['product_type'] == null ||
              !(p['product_type']['name'] ?? '')
                  .toString()
                  .toLowerCase()
                  .contains('raw material'),
        )
        .toList();
    if (_candidateProducts.isEmpty) {
      _candidateProducts = List.from(widget.products);
    }

    final entry = widget.entry;
    if (_isEdit) {
      final editProd = _findProduct(_toInt(entry['product_id']));
      if (editProd != null && !_candidateProducts.any((p) => _toInt(p['id']) == _toInt(editProd['id']))) {
        _candidateProducts.insert(0, editProd);
      }
    }

    _selectedProdId = _isEdit
        ? _toInt(entry['product_id'])
        : (_candidateProducts.isNotEmpty ? _toInt(_candidateProducts.first['id']) : null);
    if (_selectedProdId != null && !_candidateProducts.any((p) => _toInt(p['id']) == _selectedProdId)) {
      _selectedProdId = _candidateProducts.isNotEmpty ? _toInt(_candidateProducts.first['id']) : null;
    }

    _selectedEmpId = _isEdit
        ? _toInt(entry['handled_by_employee_id'])
        : (widget.employees.isNotEmpty ? _toInt(widget.employees.first['id']) : null);
    if (_selectedEmpId != null && !widget.employees.any((e) => _toInt(e['id']) == _selectedEmpId)) {
      _selectedEmpId = widget.employees.isNotEmpty ? _toInt(widget.employees.first['id']) : null;
    }

    _qtySource = (_isEdit
            ? (entry['unit_type'] ?? 'Primary').toString()
            : widget.defaultUnit)
        .toLowerCase() == 'secondary'
        ? 'secondary'
        : 'primary';

    _selectedDateTime = _isEdit
        ? (DateTime.tryParse(entry['date']?.toString() ?? '') ?? DateTime.now())
        : DateTime.now();

    _rawMaterialProducts = widget.products
        .where(
          (p) => (p['product_type']?['name'] ?? '')
              .toString()
              .toLowerCase()
              .contains('raw material'),
        )
        .toList();
    if (_rawMaterialProducts.isEmpty) {
      _rawMaterialProducts = List.from(widget.products);
    }
    _manualRmId = _rawMaterialProducts.isNotEmpty ? _toInt(_rawMaterialProducts.first['id']) : null;

    if (_isEdit && entry != null) {
      _remarksCtrl.text = entry['remarks']?.toString() ?? '';
      final prod = _findProduct(_selectedProdId);
      final conv = _convFactor(prod);
      final hasSec = _hasSecondary(prod);
      final autoConv = _isAutoConvert(prod);
      final double entered = (entry['quantity_entered'] as num?)?.toDouble() ?? 0.0;
      final String unitT = (entry['unit_type'] ?? 'Primary').toString().trim().toLowerCase();
      final double? savedPri = (entry['quantity_primary_produced'] as num?)?.toDouble();
      final double? savedSec = (entry['quantity_secondary_produced'] as num?)?.toDouble();

      final double initPri = (savedPri != null && !(savedSec == null && savedPri == 0.0 && entered > 0.0))
          ? savedPri
          : (unitT == 'secondary' ? entered * conv : entered);
      _priQtyCtrl.text = CalculationService.formatStockQuantity(initPri);

      if (hasSec) {
        if (savedSec != null) {
          _secQtyCtrl.text = CalculationService.formatStockQuantity(savedSec);
        } else if (unitT == 'secondary') {
          _secQtyCtrl.text = CalculationService.formatStockQuantity(entered);
        } else if (autoConv || initPri > 0) {
          _secQtyCtrl.text = CalculationService.formatStockQuantity(
            CalculationService.convertPrimaryToSecondary(initPri, conv),
          );
        }
      }
    }
  }

  @override
  void dispose() {
    _coordinator.dispose();
    _priQtyCtrl.dispose();
    _secQtyCtrl.dispose();
    _manualRmQtyCtrl.dispose();
    _remarksCtrl.dispose();
    super.dispose();
  }

  void _onProductChanged(int? pid) {
    setState(() {
      _errorMessage = null;
      _selectedProdId = pid;
      final prod = _findProduct(pid);
      if (prod == null) return;
      final hasSec = _hasSecondary(prod);
      final autoConv = _isAutoConvert(prod);
      final conv = _convFactor(prod);

      if (!hasSec) {
        _qtySource = 'primary';
        _secQtyCtrl.clear();
        return;
      }

      if (autoConv) {
        _isUpdatingQty = true;
        try {
          final pq = double.tryParse(_priQtyCtrl.text.replaceAll(',', '').trim());
          final sq = double.tryParse(_secQtyCtrl.text.replaceAll(',', '').trim());
          if (_qtySource == 'secondary' && sq != null && sq >= 0) {
            _priQtyCtrl.text = CalculationService.formatStockQuantity(
              CalculationService.convertSecondaryToPrimary(sq, conv),
            );
          } else if (pq != null && pq >= 0) {
            _secQtyCtrl.text = CalculationService.formatStockQuantity(
              CalculationService.convertPrimaryToSecondary(pq, conv),
            );
          }
        } finally {
          _isUpdatingQty = false;
        }
      }
    });
  }

  void _onQtyChanged(String raw, {required bool fromPrimary}) {
    if (_isUpdatingQty) return;
    final prod = _findProduct(_selectedProdId);
    final hasSec = _hasSecondary(prod);
    final autoConv = _isAutoConvert(prod);
    final conv = _convFactor(prod);

    setState(() {
      _errorMessage = null;
      _qtySource = fromPrimary ? 'primary' : 'secondary';
      if (!autoConv || !hasSec) return;

      final targetCtrl = fromPrimary ? _secQtyCtrl : _priQtyCtrl;
      _isUpdatingQty = true;
      try {
        final trimmed = raw.replaceAll(',', '').trim();
        if (trimmed.isEmpty) {
          targetCtrl.clear();
          return;
        }
        final parsed = double.tryParse(trimmed);
        if (parsed == null || !parsed.isFinite || parsed < 0) return;
        final converted = fromPrimary
            ? CalculationService.convertPrimaryToSecondary(parsed, conv)
            : CalculationService.convertSecondaryToPrimary(parsed, conv);
        final formatted = CalculationService.formatStockQuantity(converted);
        targetCtrl.value = TextEditingValue(
          text: formatted,
          selection: TextSelection.collapsed(offset: formatted.length),
        );
      } finally {
        _isUpdatingQty = false;
      }
    });
  }

  Future<void> _handleSave() async {
    if (_saving) return;
    if (!await _coordinator.validateAndFocus()) return;
    final prod = _findProduct(_selectedProdId);
    final bool hasSec = _hasSecondary(prod);
    final bool autoConv = _isAutoConvert(prod);
    final double conv = _convFactor(prod);

    double? pq = double.tryParse(_priQtyCtrl.text.replaceAll(',', '').trim());
    double? sq = hasSec ? double.tryParse(_secQtyCtrl.text.replaceAll(',', '').trim()) : null;

    if ((pq != null && pq < 0) || (sq != null && sq < 0)) {
      setState(() => _errorMessage = 'Quantities cannot be negative.');
      return;
    }

    double finalPri;
    double? finalSec;
    if (autoConv && hasSec) {
      if (_qtySource == 'secondary' && sq != null) {
        finalSec = CalculationService.roundStockQuantity(sq);
        finalPri = CalculationService.roundStockQuantity(
          CalculationService.convertSecondaryToPrimary(sq, conv),
        );
      } else {
        finalPri = CalculationService.roundStockQuantity(pq ?? 0.0);
        finalSec = CalculationService.roundStockQuantity(
          CalculationService.convertPrimaryToSecondary(finalPri, conv),
        );
      }
      if (finalPri <= 0) {
        setState(() => _errorMessage = 'Quantity must be greater than 0.');
        return;
      }
    } else {
      finalPri = CalculationService.roundStockQuantity(pq ?? 0.0);
      finalSec = hasSec ? CalculationService.roundStockQuantity(sq ?? 0.0) : null;
      if (finalPri <= 0 && (finalSec ?? 0.0) <= 0) {
        setState(() => _errorMessage = 'Enter a Primary or Secondary quantity greater than 0.');
        return;
      }
    }

    final bool useSecondaryEntry = hasSec &&
        ((autoConv && _qtySource == 'secondary') ||
            (!autoConv && finalPri == 0.0 && (finalSec ?? 0.0) > 0.0));
    final String unitType = useSecondaryEntry ? 'Secondary' : 'Primary';
    final double qtyEntered = useSecondaryEntry ? (finalSec ?? 0.0) : finalPri;

    final productRatios = widget.ratios.where((r) => _toInt(r['product_id']) == _selectedProdId).toList();
    final double perUnitConsumption = double.tryParse(_manualRmQtyCtrl.text) ?? 1.0;
    final double manualRmDeduct = perUnitConsumption * qtyEntered;

    final trimmedRemark = _remarksCtrl.text.trim();
    final data = <String, dynamic>{
      'product_id': _selectedProdId,
      'quantity_entered': qtyEntered,
      'unit_type': unitType,
      'quantity_primary_produced': finalPri,
      'quantity_secondary_produced': hasSec ? finalSec : null,
      'handled_by_employee_id': _selectedEmpId,
      'date': _selectedDateTime.toIso8601String(),
      'remarks': trimmedRemark.isEmpty ? null : trimmedRemark,
      if (productRatios.isEmpty && _manualRmId != null) 'manual_rm_id': _manualRmId,
      if (productRatios.isEmpty && _manualRmId != null) 'manual_rm_qty': manualRmDeduct,
    };

    setState(() {
      _saving = true;
      _errorMessage = null;
    });
    try {
      if (widget.onSaveOverride != null) {
        await widget.onSaveOverride!(data, _isEdit ? _toInt(widget.entry['id']) : null);
      } else {
        final api = Provider.of<ApiService>(context, listen: false);
        if (productRatios.isEmpty && _manualRmId != null && _saveAsPermanentRatio && _selectedProdId != null) {
          await api.addRatio({
            'product_id': _selectedProdId,
            'fg_qty': 1.0,
            'fg_unit_type': unitType,
            'raw_material_product_id': _manualRmId,
            'rm_qty': perUnitConsumption,
            'rm_unit_type': 'Primary',
          });
        }
        if (_isEdit) {
          await api.updateProduction(_toInt(widget.entry['id'])!, data);
        } else {
          await api.logProduction(data);
        }
        widget.onSaved?.call();
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _errorMessage = 'Error saving production: $e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final prod = _findProduct(_selectedProdId);
    final pUnit = _primaryUnit(prod);
    final sUnit = _secondaryUnit(prod);
    final hasSec = _hasSecondary(prod);
    final double ratio = _convFactor(prod);
    final bool autoConv = _isAutoConvert(prod);
    final productRatios = widget.ratios.where((r) => _toInt(r['product_id']) == _selectedProdId).toList();

    final double pqPreview = double.tryParse(_priQtyCtrl.text.replaceAll(',', '').trim()) ?? 0.0;
    final double sqPreview = double.tryParse(_secQtyCtrl.text.replaceAll(',', '').trim()) ?? 0.0;
    final double priImpact = (autoConv && hasSec && _qtySource == 'secondary')
        ? CalculationService.convertSecondaryToPrimary(sqPreview, ratio)
        : pqPreview;
    final double secImpact = autoConv && hasSec
        ? (_qtySource == 'secondary'
            ? sqPreview
            : CalculationService.convertPrimaryToSecondary(priImpact, ratio))
        : sqPreview;

    return AlertDialog(
      title: Text(_isEdit ? "Edit Production" : "Log Production"),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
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
                      margin: const EdgeInsets.only(bottom: 10),
                      decoration: BoxDecoration(
                        color: Colors.red.shade50,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: Colors.red.shade300),
                      ),
                      child: Text(_errorMessage!, style: TextStyle(color: Colors.red.shade900, fontSize: 12)),
                    ),
                  ],
                  AppStandardDropdown<int>(
                    key: const Key('prod_product_dropdown'),
                    value: _selectedProdId,
                    items: _candidateProducts.map((p) => _toInt(p['id'])).whereType<int>().toList(),
                    labelText: 'Product to Produce',
                    hintText: 'Select product',
                    isRequired: true,
                    enabled: !_saving,
                    validator: (v) => AppValidators.requiredDropdown(v, 'Product'),
                    itemLabel: (pid) {
                      final p = _candidateProducts.firstWhere(
                        (item) => _toInt(item['id']) == pid,
                        orElse: () => null,
                      );
                      return p != null
                          ? CalculationService.formatProductDisplayName(p['name'], product: p)
                          : 'Product #$pid';
                    },
                    onChanged: _saving ? null : _onProductChanged,
                  ),
                if (hasSec) ...[
                  const SizedBox(height: 6),
                  Text(
                    '1 $sUnit = ${CalculationService.formatStockQuantity(ratio)} $pUnit • ${autoConv ? 'Auto Convert ON' : 'Manual Primary & Secondary (Auto Convert OFF)'}',
                    key: const Key('prod_auto_convert_banner'),
                    style: TextStyle(
                      fontSize: 11,
                      color: autoConv ? Colors.blueGrey.shade700 : Colors.deepOrange.shade700,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                LayoutBuilder(
                  builder: (ctx, box) {
                    final priField = AppSyncedTextFormField(
                      fieldKey: const Key('prod_pri_qty_field'),
                      enabled: !_saving,
                      controller: _priQtyCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: appInputDecoration(
                        label: "Primary Qty ($pUnit)",
                        required: !hasSec || autoConv,
                        hintText: "Enter quantity",
                        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                      ),
                      validator: (v) {
                        if (!autoConv && hasSec) {
                          final sec = double.tryParse(_secQtyCtrl.text.replaceAll(',', '').trim()) ?? 0.0;
                          if ((v ?? _priQtyCtrl.text).trim().isEmpty && sec > 0) return null;
                        }
                        return AppValidators.numberField(
                          (v ?? _priQtyCtrl.text).replaceAll(',', ''),
                          'Primary Quantity',
                          required: true,
                          allowZero: false,
                        );
                      },
                      onChanged: (v) => _onQtyChanged(v, fromPrimary: true),
                    );
                    final secField = AppSyncedTextFormField(
                      fieldKey: const Key('prod_sec_qty_field'),
                      enabled: !_saving && hasSec,
                      controller: _secQtyCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: appInputDecoration(
                        label: hasSec ? "Secondary Qty ($sUnit)" : "Secondary Qty",
                        hintText: hasSec ? "Enter qty" : "N/A",
                        filled: !hasSec,
                        fillColor: !hasSec ? Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.45) : null,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                      ),
                      validator: hasSec
                          ? (v) => AppValidators.numberField(
                                (v ?? _secQtyCtrl.text).replaceAll(',', ''),
                                'Secondary Quantity',
                                required: false,
                                allowZero: true,
                              )
                          : null,
                      onChanged: !hasSec ? null : (v) => _onQtyChanged(v, fromPrimary: false),
                    );
                    if (box.maxWidth < 300) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [priField, const SizedBox(height: 8), secField],
                      );
                    }
                    return Row(
                      children: [
                        Expanded(child: priField),
                        const SizedBox(width: 8),
                        Expanded(child: secField),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.blue.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.blue.withValues(alpha: 0.2)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.add_box_outlined, color: Colors.blue, size: 18),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          "Finished Stock Impact: ${CalculationService.formatStockQuantity(priImpact)} $pUnit${hasSec ? ' / ${CalculationService.formatStockQuantity(secImpact)} $sUnit' : ''} will be added to inventory.",
                          key: const Key('prod_stock_impact_text'),
                          style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.blue, fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                if (productRatios.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.green.shade50,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.green.shade200),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(Icons.inventory_2, color: Colors.green.shade700, size: 18),
                            const SizedBox(width: 8),
                            Text(
                              "Raw Material Consumption",
                              style: TextStyle(fontWeight: FontWeight.bold, color: Colors.green.shade900, fontSize: 13),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        ...productRatios.map((r) {
                          final double fgRatio = (r['fg_qty'] as num?)?.toDouble() ?? 1.0;
                          final double rmRatio = (r['rm_qty'] as num?)?.toDouble() ?? 1.0;
                          final String ratioFgUnit = (r['fg_unit_type'] ?? 'Primary').toString();
                          final double refQty = ratioFgUnit == 'Secondary' ? secImpact : priImpact;
                          final double deductQty = fgRatio > 0 ? (refQty / fgRatio * rmRatio) : 0.0;
                          final rmName = r['rm_name'] ?? 'Raw Material';
                          final rmUnit = r['rm_unit_type'] ?? 'Units';
                          final rmProd = widget.products.cast<Map<String, dynamic>?>().firstWhere(
                            (p) => _toInt(p?['id']) == _toInt(r['raw_material_product_id']),
                            orElse: () => null,
                          );
                          final double rmStock = (rmProd?['stock_primary'] as num?)?.toDouble() ?? 0.0;
                          final bool isStockLow = deductQty > rmStock;
                          return Padding(
                            padding: const EdgeInsets.only(top: 4.0),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Expanded(
                                      child: Text(
                                        "$rmName: ${deductQty.toStringAsFixed(2)} $rmUnit deducted",
                                        style: TextStyle(fontWeight: FontWeight.w600, color: Colors.green.shade900, fontSize: 12),
                                      ),
                                    ),
                                    Text(
                                      "Stock: ${rmStock.toStringAsFixed(1)}",
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: isStockLow ? Colors.red : Colors.grey.shade700,
                                        fontWeight: isStockLow ? FontWeight.bold : FontWeight.normal,
                                      ),
                                    ),
                                  ],
                                ),
                                if (isStockLow)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 2.0),
                                    child: Text(
                                      "⚠️ Insufficient raw material stock in inventory",
                                      style: TextStyle(fontSize: 10, color: Colors.red.shade700),
                                    ),
                                  ),
                              ],
                            ),
                          );
                        }),
                      ],
                    ),
                  )
                else
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.orange.shade50,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.orange.shade300),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(Icons.warning_amber_rounded, color: Colors.orange.shade800, size: 20),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                "Raw Material Missing / Not Linked",
                                style: TextStyle(fontWeight: FontWeight.bold, color: Colors.orange.shade900, fontSize: 13),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          "No consumption ratio is configured for this product. Select the raw material to deduct below:",
                          style: TextStyle(fontSize: 11, color: Colors.orange.shade900),
                        ),
                        const SizedBox(height: 8),
                        if (_rawMaterialProducts.isEmpty) ...[
                          const Text("No raw material products exist in catalog.", style: TextStyle(fontSize: 12, color: Colors.red)),
                          if (widget.onQuickAddRawMaterial != null) ...[
                            const SizedBox(height: 6),
                            OutlinedButton.icon(
                              icon: const Icon(Icons.add, size: 16),
                              label: const Text("Create Raw Material"),
                              onPressed: () async {
                                final newId = await widget.onQuickAddRawMaterial!.call();
                                if (newId != null && mounted) {
                                  setState(() {
                                    _rawMaterialProducts = widget.products.where((p) =>
                                      (p['product_type']?['name'] ?? '').toString().toLowerCase().contains('raw material')
                                    ).toList();
                                    if (_rawMaterialProducts.isEmpty) _rawMaterialProducts = List.from(widget.products);
                                    _manualRmId = newId;
                                  });
                                }
                              },
                            ),
                          ],
                        ] else ...[
                          Row(
                            children: [
                              Expanded(
                                child: AppStandardDropdown<int>(
                                  value: (_manualRmId != null && _rawMaterialProducts.any((p) => _toInt(p['id']) == _manualRmId))
                                      ? _manualRmId
                                      : (_rawMaterialProducts.isNotEmpty ? _toInt(_rawMaterialProducts.first['id']) : null),
                                  items: _rawMaterialProducts.map((p) => _toInt(p['id'])).whereType<int>().toList(),
                                  labelText: 'Raw Material',
                                  hintText: 'Select Raw Material',
                                  enabled: !_saving,
                                  itemLabel: (rid) {
                                    final p = _rawMaterialProducts.firstWhere(
                                      (item) => _toInt(item['id']) == rid,
                                      orElse: () => null,
                                    );
                                    return p != null
                                        ? "${CalculationService.formatProductDisplayName(p['name'], product: p)} (${(p['stock_primary'] as num?)?.toStringAsFixed(1) ?? '0'} in stock)"
                                        : 'Raw Material #$rid';
                                  },
                                  onChanged: _saving ? null : (v) => setState(() => _manualRmId = v),
                                ),
                              ),
                              if (widget.onQuickAddRawMaterial != null)
                                IconButton(
                                  icon: const Icon(Icons.add_circle, color: Colors.blue),
                                  tooltip: "Create New Raw Material",
                                  onPressed: () async {
                                    final newId = await widget.onQuickAddRawMaterial!.call();
                                    if (newId != null && mounted) {
                                      setState(() {
                                        _rawMaterialProducts = widget.products.where((p) =>
                                          (p['product_type']?['name'] ?? '').toString().toLowerCase().contains('raw material')
                                        ).toList();
                                        if (_rawMaterialProducts.isEmpty) _rawMaterialProducts = List.from(widget.products);
                                        _manualRmId = newId;
                                      });
                                    }
                                  },
                                ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          TextFormField(
                            controller: _manualRmQtyCtrl,
                            enabled: !_saving,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            decoration: appInputDecoration(
                              label: "Raw Material consumed per 1 $pUnit",
                              hintText: "Enter qty (default 1.0)",
                            ),
                            validator: (v) => AppValidators.numberField(
                              v,
                              'Raw Material consumption',
                              required: false,
                              allowZero: true,
                            ),
                            onChanged: (_) => setState(() {}),
                          ),
                          Material(
                            type: MaterialType.transparency,
                            child: CheckboxListTile(
                              contentPadding: EdgeInsets.zero,
                              dense: true,
                              title: const Text(
                                "Save as permanent ratio for this product",
                                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
                              ),
                              subtitle: const Text(
                                "Will automatically deduct this raw material on future runs",
                                style: TextStyle(fontSize: 10, color: Colors.grey),
                              ),
                              value: _saveAsPermanentRatio,
                              onChanged: _saving ? null : (v) => setState(() => _saveAsPermanentRatio = v ?? false),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                const SizedBox(height: 8),
                AppStandardDropdown<int>(
                  value: _selectedEmpId,
                  items: widget.employees.map((e) => _toInt(e['id'])).whereType<int>().toList(),
                  labelText: 'Handled by Employee',
                  hintText: 'Select employee',
                  isRequired: true,
                  enabled: !_saving,
                  validator: (v) => AppValidators.requiredDropdown(v, 'Handled by Employee'),
                  itemLabel: (eid) {
                    final e = widget.employees.firstWhere(
                      (item) => _toInt(item['id']) == eid,
                      orElse: () => null,
                    );
                    return e != null ? (e['name']?.toString() ?? 'Employee #$eid') : 'Employee #$eid';
                  },
                  onChanged: _saving ? null : (v) => setState(() => _selectedEmpId = v),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text("Date & Time"),
                  subtitle: Text("${FormatService.formatDate(_selectedDateTime)} ${TimeOfDay.fromDateTime(_selectedDateTime).format(context)}"),
                  trailing: const Icon(Icons.calendar_month),
                  onTap: _saving
                      ? null
                      : () async {
                          final d = await showDatePicker(
                            context: context,
                            initialDate: _selectedDateTime,
                            firstDate: DateTime(2000),
                            lastDate: DateTime(2100),
                          );
                          if (d != null && context.mounted) {
                            final t = await showTimePicker(
                              context: context,
                              initialTime: TimeOfDay.fromDateTime(_selectedDateTime),
                            );
                            if (t != null) {
                              setState(
                                () => _selectedDateTime = DateTime(d.year, d.month, d.day, t.hour, t.minute),
                              );
                            }
                          }
                        },
                ),
                const SizedBox(height: 8),
                TextField(
                  key: const Key('prod_remarks_field'),
                  controller: _remarksCtrl,
                  enabled: !_saving,
                  minLines: 1,
                  maxLines: 3,
                  textInputAction: TextInputAction.newline,
                  decoration: const InputDecoration(
                    labelText: "Remark (Optional)",
                    hintText: "Enter batch, shift, or quality remark",
                    border: OutlineInputBorder(),
                    isDense: true,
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
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text("Cancel"),
        ),
        ElevatedButton(
          key: const Key('prod_save_btn'),
          onPressed: _saving ? null : _handleSave,
          child: _saving
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
              : Text(_isEdit ? "Update" : "Log Entry"),
        ),
      ],
    );
  }
}
