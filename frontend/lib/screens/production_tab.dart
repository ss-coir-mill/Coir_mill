import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/api_service.dart';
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
                value: _selectedProductId,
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
                            (p['product_type']['name'] ?? '')
                                    .toString()
                                    .toLowerCase() !=
                                'raw material',
                      )
                      .map(
                        (p) => DropdownMenuItem(
                          value: p['id'] as int?,
                          child: Text(p['name']),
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
                      : "${_startDate!.day}/${_startDate!.month}/${_startDate!.year} - ${_endDate!.day}/${_endDate!.month}/${_endDate!.year}",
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
    final prefs = await SharedPreferences.getInstance();
    final unitPref = prefs.getString('default_inventory_unit') ?? 'Primary';

    setState(() {
      _products = prods;
      _employees = emps;
      _entries = entries;
      _defaultUnit = unitPref;
      _isLoading = false;
    });
  }

  Future<void> _showAddEditDialog([dynamic entry]) async {
    final isEdit = entry != null;
    final qtyCtrl = TextEditingController(
      text: isEdit ? entry['quantity_entered'].toString() : '',
    );

    final productionProducts = _products
        .where(
          (p) =>
              p['product_type'] == null ||
              (p['product_type']['name'] ?? '').toString().toLowerCase() !=
                  'raw material',
        )
        .toList();

    int? selectedProdId = isEdit
        ? entry['product_id']
        : (productionProducts.isNotEmpty
              ? productionProducts.first['id']
              : null);
    int? selectedEmpId = isEdit
        ? entry['handled_by_employee_id']
        : (_employees.isNotEmpty ? _employees.first['id'] : null);
    String selectedUnitType = isEdit
        ? (entry['unit_type'] ?? 'Primary')
        : _defaultUnit;
    DateTime selectedDateTime = isEdit
        ? DateTime.parse(entry['date'])
        : DateTime.now();

    await showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(isEdit ? "Edit Production" : "Log Production"),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<int>(
                  value: selectedProdId,
                  decoration: const InputDecoration(labelText: "Product"),
                  items: productionProducts
                      .map(
                        (p) => DropdownMenuItem<int>(
                          value: p['id'],
                          child: Text(p['name']),
                        ),
                      )
                      .toList(),
                  onChanged: (v) => setDialogState(() => selectedProdId = v),
                ),
                StatefulBuilder(
                  builder: (context, setSubState) {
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

                    return Column(
                      children: [
                        if (sUnit != null && sUnit.isNotEmpty)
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
                                setDialogState(() => selectedUnitType = v!),
                          ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: qtyCtrl,
                          keyboardType: TextInputType.number,
                          decoration: InputDecoration(
                            labelText:
                                "Quantity (${selectedUnitType == 'Secondary' ? sUnit : pUnit})",
                            hintText: "Enter amount Produced",
                            prefixIcon: const Icon(
                              Icons.production_quantity_limits,
                            ),
                          ),
                          onChanged: (_) => setDialogState(
                            () {},
                          ), // Trigger rebuild for preview
                        ),
                        const SizedBox(height: 12),
                        if (sUnit != null && sUnit.isNotEmpty)
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: Colors.blue.withOpacity(0.1),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Row(
                              children: [
                                const Icon(
                                  Icons.calculate,
                                  color: Colors.blue,
                                  size: 20,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    "Stock Impact: ${(() {
                                      final double val = double.tryParse(qtyCtrl.text) ?? 0.0;
                                      final double finalVal = selectedUnitType == 'Secondary' ? (val * ratio) : val;
                                      return "${finalVal.toStringAsFixed(2)} $pUnit";
                                    })()} will be added.",
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                      color: Colors.blue,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        if (selectedUnitType == 'Secondary' &&
                            sUnit != null &&
                            sUnit.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 8.0),
                            child: Text(
                              "Conversion: 1 $sUnit = $ratio $pUnit",
                              style: const TextStyle(
                                fontSize: 11,
                                color: Colors.grey,
                                fontStyle: FontStyle.italic,
                              ),
                            ),
                          ),
                      ],
                    );
                  },
                ),
                DropdownButtonFormField<int>(
                  value: selectedEmpId,
                  decoration: const InputDecoration(labelText: "Employee"),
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
                      if (t != null)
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
                  final prod = _products.firstWhere(
                    (p) => p['id'] == selectedProdId,
                  );
                  final double qty = double.tryParse(qtyCtrl.text) ?? 0;
                  final double ratio =
                      (prod['conversion_factor'] as num?)?.toDouble() ?? 1.0;
                  final double qtyPrimary = selectedUnitType == 'Secondary'
                      ? (qty * ratio)
                      : qty;

                  final data = {
                    'product_id': selectedProdId,
                    'quantity_entered': qty,
                    'unit_type': selectedUnitType,
                    'quantity_primary_produced': qtyPrimary,
                    'handled_by_employee_id': selectedEmpId,
                    'date': selectedDateTime.toIso8601String(),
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
                      SnackBar(content: Text("Error logging production: $e")),
                    );
                  }
                }
              },
              child: Text(isEdit ? "Update" : "Log Entry"),
            ),
          ],
        ),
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
                          "${dt.day}/${dt.month}/${dt.year}",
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
                              prod['name'],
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
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            if (_defaultUnit == 'Secondary' &&
                                prod['secondary_unit'] != null) ...[
                              Text(
                                "${(entry['quantity_primary_produced'] / (prod['conversion_factor'] ?? 1.0)).toStringAsFixed(2)} ${prod['secondary_unit']}",
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              Text(
                                "(${entry['quantity_primary_produced']} ${prod['primary_unit']})",
                                style: const TextStyle(
                                  fontSize: 10,
                                  color: Colors.grey,
                                ),
                              ),
                            ] else ...[
                              Text(
                                "${entry['quantity_primary_produced']} ${prod['primary_unit']}",
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              if (prod['secondary_unit'] != null)
                                Text(
                                  "(${(entry['quantity_primary_produced'] / (prod['conversion_factor'] ?? 1.0)).toStringAsFixed(2)} ${prod['secondary_unit']})",
                                  style: const TextStyle(
                                    fontSize: 10,
                                    color: Colors.grey,
                                  ),
                                ),
                            ],
                          ],
                        ),
                      ),
                      Expanded(
                        flex: 2,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            if (_defaultUnit == 'Secondary' &&
                                prod['secondary_unit'] != null) ...[
                              Text(
                                "${(prod['stock_primary'] / (prod['conversion_factor'] ?? 1.0)).toStringAsFixed(2)} ${prod['secondary_unit']}",
                                style: const TextStyle(
                                  color: Colors.blue,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 13,
                                ),
                              ),
                              Text(
                                "${prod['stock_primary']} ${prod['primary_unit']}",
                                style: const TextStyle(
                                  fontSize: 10,
                                  color: Colors.grey,
                                ),
                              ),
                            ] else ...[
                              Text(
                                "${prod['stock_primary']} ${prod['primary_unit']}",
                                style: const TextStyle(
                                  color: Colors.blue,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 13,
                                ),
                              ),
                              if (prod['secondary_unit'] != null)
                                Text(
                                  "${(prod['stock_primary'] / (prod['conversion_factor'] ?? 1.0)).toStringAsFixed(2)} ${prod['secondary_unit']}",
                                  style: const TextStyle(
                                    fontSize: 10,
                                    color: Colors.grey,
                                  ),
                                ),
                            ],
                          ],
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
                "Total Qty: ${filtered.fold<double>(0, (sum, item) => sum + (item['quantity_primary_produced'] ?? 0)).toStringAsFixed(2)} Units",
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
