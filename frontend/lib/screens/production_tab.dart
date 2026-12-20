import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/api_service.dart';
import '../services/calculation_service.dart';
import '../services/format_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class ProductionTab extends StatefulWidget {
  const ProductionTab({super.key});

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

  void _showFilterSheet() {
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) => StatefulBuilder(
        builder: (context, setSheetState) => Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    "Filter Production",
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              DropdownButtonFormField<int?>(
                value: (_selectedProductId != null && _products.any((p) => p['id'] == _selectedProductId))
                    ? _selectedProductId
                    : null,
                decoration: const InputDecoration(
                  labelText: "Product",
                  border: OutlineInputBorder(),
                ),
                items: [
                  const DropdownMenuItem(
                    value: null,
                    child: Text("All Products"),
                  ),
                  ..._products
                      .where(
                        (p) =>
                            p['product_type'] == null ||
                            !(p['product_type']['name'] ?? '')
                                    .toString()
                                    .toLowerCase()
                                    .contains('raw material'),
                      )
                      .map(
                        (p) => DropdownMenuItem(
                          value: p['id'] as int?,
                          child: Text(CalculationService.formatProductDisplayName(p['name'], product: p)),
                        ),
                      ),
                ],
                onChanged: (v) {
                  setSheetState(() => _selectedProductId = v);
                  setState(() => _selectedProductId = v);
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
    );
  }

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    final api = Provider.of<ApiService>(context, listen: false);
    final prods = await api.getProducts();
    final emps = await api.getEmployees();
    final entries = await api.getProductionEntries();
    final ratios = await api.getRatios();
    final prefs = await SharedPreferences.getInstance();
    final unitPref = prefs.getString('default_inventory_unit') ?? 'Primary';

    setState(() {
      _products = prods;
      _employees = emps;
      _entries = entries;
      _ratios = ratios;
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
        content: Form(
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
    final isEdit = entry != null;
    final qtyCtrl = TextEditingController(
      text: isEdit ? (entry['quantity_entered']?.toString() ?? '') : '',
    );
    final manualRmQtyCtrl = TextEditingController(text: '1.0');
    bool saveAsPermanentRatio = true;

    // Filter candidate products to produce
    var candidateProducts = _products
        .where(
          (p) =>
              p['product_type'] == null ||
              !(p['product_type']['name'] ?? '')
                  .toString()
                  .toLowerCase()
                  .contains('raw material'),
        )
        .toList();
    if (candidateProducts.isEmpty) {
      candidateProducts = List.from(_products);
    }
    if (isEdit) {
      final editProd = _products.cast<Map<String, dynamic>?>().firstWhere(
        (p) => p?['id'] == entry['product_id'],
        orElse: () => null,
      );
      if (editProd != null && !candidateProducts.any((p) => p['id'] == editProd['id'])) {
        candidateProducts.insert(0, editProd);
      }
    }

    int? selectedProdId = isEdit
        ? entry['product_id']
        : (candidateProducts.isNotEmpty ? candidateProducts.first['id'] : null);
    if (selectedProdId != null && !candidateProducts.any((p) => p['id'] == selectedProdId)) {
      selectedProdId = candidateProducts.isNotEmpty ? candidateProducts.first['id'] : null;
    }

    int? selectedEmpId = isEdit
        ? entry['handled_by_employee_id']
        : (_employees.isNotEmpty ? _employees.first['id'] : null);
    if (selectedEmpId != null && !_employees.any((e) => e['id'] == selectedEmpId)) {
      selectedEmpId = _employees.isNotEmpty ? _employees.first['id'] : null;
    }

    String selectedUnitType = isEdit
        ? (entry['unit_type'] ?? 'Primary').toString()
        : _defaultUnit;
    if (selectedUnitType != 'Primary' && selectedUnitType != 'Secondary') {
      selectedUnitType = 'Primary';
    }

    DateTime selectedDateTime = isEdit
        ? (DateTime.tryParse(entry['date']?.toString() ?? '') ?? DateTime.now())
        : DateTime.now();

    // Raw Material candidate products
    List<dynamic> rawMaterialProducts = _products
        .where(
          (p) =>
              (p['product_type']?['name'] ?? '')
                  .toString()
                  .toLowerCase()
                  .contains('raw material'),
        )
        .toList();
    if (rawMaterialProducts.isEmpty) {
      rawMaterialProducts = List.from(_products);
    }

    int? manualRmId = rawMaterialProducts.isNotEmpty ? rawMaterialProducts.first['id'] : null;

    await showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) {
          final prod = _products
              .cast<Map<String, dynamic>?>()
              .firstWhere(
                (p) => p?['id'] == selectedProdId,
                orElse: () => null,
              );
          final pUnit = prod?['primary_unit'] ?? 'Primary';
          final sUnit = prod?['secondary_unit'] ?? 'Secondary';
          final double ratio =
              (prod?['conversion_factor'] as num?)?.toDouble() ?? 1.0;

          // Check for linked ratio
          final productRatios = _ratios
              .where((r) => r['product_id'] == selectedProdId)
              .toList();

          return AlertDialog(
            title: Text(isEdit ? "Edit Production" : "Log Production"),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  DropdownButtonFormField<int>(
                    value: selectedProdId,
                    decoration: const InputDecoration(labelText: "Product to Produce"),
                    items: candidateProducts
                        .map(
                          (p) => DropdownMenuItem<int>(
                            value: p['id'],
                            child: Text(CalculationService.formatProductDisplayName(p['name'], product: p)),
                          ),
                        )
                        .toList(),
                    onChanged: (v) => setDialogState(() => selectedProdId = v),
                  ),
                  if (sUnit != null && sUnit.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    DropdownButtonFormField<String>(
                      value: selectedUnitType,
                      decoration: const InputDecoration(
                        labelText: "Produce In",
                      ),
                      items: [
                        DropdownMenuItem(
                          value: 'Primary',
                          child: Text("Primary Unit ($pUnit)"),
                        ),
                        DropdownMenuItem(
                          value: 'Secondary',
                          child: Text("Secondary Unit ($sUnit)"),
                        ),
                      ],
                      onChanged: (v) =>
                          setDialogState(() => selectedUnitType = v ?? 'Primary'),
                    ),
                  ],
                  const SizedBox(height: 8),
                  TextField(
                    controller: qtyCtrl,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                      labelText:
                          "Quantity (${selectedUnitType == 'Secondary' && sUnit != null && sUnit.isNotEmpty ? sUnit : pUnit})",
                      hintText: "Enter amount Produced",
                      prefixIcon: const Icon(
                        Icons.production_quantity_limits,
                      ),
                    ),
                    onChanged: (_) => setDialogState(() {}),
                  ),
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.blue.withOpacity(0.08),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.blue.withOpacity(0.2)),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.add_box_outlined,
                          color: Colors.blue,
                          size: 18,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            "Finished Stock Impact: ${(() {
                              final double val = double.tryParse(qtyCtrl.text) ?? 0.0;
                              final double finalVal = (selectedUnitType == 'Secondary' && ratio > 0) ? (val * ratio) : val;
                              return "${finalVal.toStringAsFixed(2)} $pUnit";
                            })()} will be added to inventory.",
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              color: Colors.blue,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  // Raw Material Section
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
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  color: Colors.green.shade900,
                                  fontSize: 13,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          ...productRatios.map((r) {
                            final double fgRatio = (r['fg_qty'] as num?)?.toDouble() ?? 1.0;
                            final double rmRatio = (r['rm_qty'] as num?)?.toDouble() ?? 1.0;
                            final double enteredQty = double.tryParse(qtyCtrl.text) ?? 0.0;
                            final double deductQty = fgRatio > 0 ? (enteredQty / fgRatio * rmRatio) : 0.0;
                            final rmName = r['rm_name'] ?? 'Raw Material';
                            final rmUnit = r['rm_unit_type'] ?? 'Units';

                            final rmProd = _products.cast<Map<String, dynamic>?>().firstWhere(
                              (p) => p?['id'] == r['raw_material_product_id'],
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
                                          style: TextStyle(
                                            fontWeight: FontWeight.w600,
                                            color: Colors.green.shade900,
                                            fontSize: 12,
                                          ),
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
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    color: Colors.orange.shade900,
                                    fontSize: 13,
                                  ),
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
                          if (rawMaterialProducts.isEmpty) ...[
                            const Text(
                              "No raw material products exist in catalog.",
                              style: TextStyle(fontSize: 12, color: Colors.red),
                            ),
                            const SizedBox(height: 6),
                            OutlinedButton.icon(
                              icon: const Icon(Icons.add, size: 16),
                              label: const Text("Create Raw Material"),
                              onPressed: () async {
                                final newId = await _showQuickAddRawMaterialDialog();
                                if (newId != null) {
                                  setDialogState(() {
                                    rawMaterialProducts = _products.where((p) =>
                                      (p['product_type']?['name'] ?? '').toString().toLowerCase().contains('raw material')
                                    ).toList();
                                    if (rawMaterialProducts.isEmpty) rawMaterialProducts = List.from(_products);
                                    manualRmId = newId;
                                  });
                                }
                              },
                            ),
                          ] else ...[
                            Row(
                              children: [
                                Expanded(
                                  child: DropdownButtonFormField<int>(
                                    value: (manualRmId != null && rawMaterialProducts.any((p) => p['id'] == manualRmId))
                                        ? manualRmId
                                        : (rawMaterialProducts.isNotEmpty ? rawMaterialProducts.first['id'] : null),
                                    decoration: const InputDecoration(
                                      labelText: "Raw Material",
                                      isDense: true,
                                      contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                    ),
                                    items: rawMaterialProducts.map((p) => DropdownMenuItem<int>(
                                      value: p['id'],
                                      child: Text(
                                        "${CalculationService.formatProductDisplayName(p['name'], product: p)} (${(p['stock_primary'] as num?)?.toStringAsFixed(1) ?? '0'} in stock)",
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    )).toList(),
                                    onChanged: (v) => setDialogState(() => manualRmId = v),
                                  ),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.add_circle, color: Colors.blue),
                                  tooltip: "Create New Raw Material",
                                  onPressed: () async {
                                    final newId = await _showQuickAddRawMaterialDialog();
                                    if (newId != null) {
                                      setDialogState(() {
                                        rawMaterialProducts = _products.where((p) =>
                                          (p['product_type']?['name'] ?? '').toString().toLowerCase().contains('raw material')
                                        ).toList();
                                        if (rawMaterialProducts.isEmpty) rawMaterialProducts = List.from(_products);
                                        manualRmId = newId;
                                      });
                                    }
                                  },
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            TextField(
                              controller: manualRmQtyCtrl,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              decoration: InputDecoration(
                                labelText: "Raw Material consumed per 1 ${selectedUnitType == 'Secondary' && sUnit != null && sUnit.isNotEmpty ? sUnit : pUnit}",
                                hintText: "1.0",
                                isDense: true,
                              ),
                              onChanged: (_) => setDialogState(() {}),
                            ),
                            CheckboxListTile(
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
                              value: saveAsPermanentRatio,
                              onChanged: (v) => setDialogState(() => saveAsPermanentRatio = v ?? false),
                            ),
                          ],
                        ],
                      ),
                    ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<int>(
                    value: selectedEmpId,
                    decoration: const InputDecoration(labelText: "Handled by Employee"),
                    items: _employees
                        .map(
                          (e) => DropdownMenuItem<int>(
                            value: e['id'],
                            child: Text(e['name']),
                          ),
                        )
                        .toList(),
                    onChanged: (v) => setDialogState(() => selectedEmpId = v),
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text("Date & Time"),
                    subtitle: Text("${selectedDateTime.toLocal()}".split('.')[0]),
                    trailing: const Icon(Icons.calendar_month),
                    onTap: () async {
                      final d = await showDatePicker(
                        context: context,
                        initialDate: selectedDateTime,
                        firstDate: DateTime(2000),
                        lastDate: DateTime(2100),
                      );
                      if (d != null) {
                        final t = await showTimePicker(
                          context: context,
                          initialTime: TimeOfDay.fromDateTime(selectedDateTime),
                        );
                        if (t != null) {
                          setDialogState(
                            () => selectedDateTime = DateTime(
                              d.year,
                              d.month,
                              d.day,
                              t.hour,
                              t.minute,
                            ),
                          );
                        }
                      }
                    },
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text("Cancel"),
              ),
              ElevatedButton(
                onPressed: () async {
                  Navigator.pop(context);
                  setState(() => _isLoading = true);
                  try {
                    final api = Provider.of<ApiService>(context, listen: false);
                    final double qty = double.tryParse(qtyCtrl.text) ?? 0;
                    final double ratioFactor = (prod?['conversion_factor'] as num?)?.toDouble() ?? 1.0;
                    final double qtyPrimary = (selectedUnitType == 'Secondary' && ratioFactor > 0)
                        ? (qty * ratioFactor)
                        : qty;

                    if (productRatios.isEmpty && manualRmId != null) {
                      final double perUnitConsumption = double.tryParse(manualRmQtyCtrl.text) ?? 1.0;
                      if (saveAsPermanentRatio && selectedProdId != null) {
                        await api.addRatio({
                          'product_id': selectedProdId,
                          'fg_qty': 1.0,
                          'fg_unit_type': selectedUnitType,
                          'raw_material_product_id': manualRmId,
                          'rm_qty': perUnitConsumption,
                          'rm_unit_type': 'Primary',
                        });
                      }
                    }

                    final double manualRmDeduct = (double.tryParse(manualRmQtyCtrl.text) ?? 1.0) * qty;
                    final data = <String, dynamic>{
                      'product_id': selectedProdId,
                      'quantity_entered': qty,
                      'unit_type': selectedUnitType,
                      'quantity_primary_produced': qtyPrimary,
                      'handled_by_employee_id': selectedEmpId,
                      'date': selectedDateTime.toIso8601String(),
                      if (productRatios.isEmpty && manualRmId != null) 'manual_rm_id': manualRmId,
                      if (productRatios.isEmpty && manualRmId != null) 'manual_rm_qty': manualRmDeduct,
                    };

                    if (isEdit) {
                      await api.updateProduction(entry['id'], data);
                    } else {
                      await api.logProduction(data);
                    }
                    _loadData();
                  } catch (e) {
                    setState(() => _isLoading = false);
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text("Error saving production: $e")),
                      );
                    }
                  }
                },
                child: Text(isEdit ? "Update" : "Log Entry"),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _deleteEntry(int id) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text("Delete Production Record?"),
        content: const Text("This will reverse the stock addition. Proceed?"),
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
        // Filter & Action Row
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12.0, vertical: 8.0),
          child: Row(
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
                Padding(
                  padding: const EdgeInsets.only(left: 8.0),
                  child: IconButton(
                    icon: const Icon(Icons.refresh, color: Colors.red),
                    onPressed: () => setState(() {
                      _startDate = null;
                      _endDate = null;
                      _selectedProductId = null;
                    }),
                    tooltip: "Clear Filters",
                  ),
                ),
              const Spacer(),
              IconButton(
                onPressed: _showAddEditDialog,
                icon: const Icon(
                  Icons.add_circle,
                  size: 40,
                  color: Colors.blue,
                ),
                tooltip: "Add Production Entry",
              ),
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
                            if (value == 'edit') _showAddEditDialog(entry);
                            if (value == 'delete') _deleteEntry(entry['id']);
                          },
                          itemBuilder: (context) => [
                            const PopupMenuItem(
                              value: 'edit',
                              child: ListTile(
                                leading: Icon(Icons.edit),
                                title: Text("Edit"),
                              ),
                            ),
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

                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                if (_defaultUnit == 'Secondary' &&
                                    prod['secondary_unit'] != null) ...[
                                  Text(
                                    "${(qtyProd / safeConv).toStringAsFixed(2)} ${prod['secondary_unit']}",
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  Text(
                                    "($qtyProd ${prod['primary_unit']})",
                                    style: const TextStyle(
                                      fontSize: 10,
                                      color: Colors.grey,
                                    ),
                                  ),
                                ] else ...[
                                  Text(
                                    "$qtyProd ${prod['primary_unit']}",
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  if (prod['secondary_unit'] != null)
                                    Text(
                                      "(${(qtyProd / safeConv).toStringAsFixed(2)} ${prod['secondary_unit']})",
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
