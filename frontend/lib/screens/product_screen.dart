import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/api_service.dart';
import '../providers/company_provider.dart';
import '../widgets/custom_scaffold.dart';
import '../widgets/contextual_lookup_dropdown.dart';

class ProductScreen extends StatefulWidget {
  const ProductScreen({super.key});

  @override
  State<ProductScreen> createState() => _ProductScreenState();
}

class _ProductScreenState extends State<ProductScreen> {
  List<Map<String, dynamic>> _products = [];
  List<Map<String, dynamic>> _types = [];
  bool _isLoading = true;

  List<String> _unitTypes = [];

  int? _toInt(dynamic val) {
    if (val == null) return null;
    if (val is int) return val;
    if (val is num) return val.toInt();
    return int.tryParse(val.toString());
  }

  Map<String, dynamic>? _findTypeById(int? id) {
    if (id == null) return null;
    for (final t in _types) {
      if (_toInt(t['id']) == id) return t;
    }
    return null;
  }

  Map<String, dynamic>? _findTypeByName(String? name) {
    if (name == null) return null;
    for (final t in _types) {
      if (t['name']?.toString() == name) return t;
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    _loadProducts();
  }

  Future<void> _loadProducts() async {
    final api = Provider.of<ApiService>(context, listen: false);
    final rawProducts = await api.getProducts();
    var rawTypes = await api.getProductTypes();
    var types = rawTypes
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();

    // Ensure default product types (Raw Material, Finished Good, By-Product) always exist
    final defaultRequired = ['Raw Material', 'Finished Good', 'By-Product'];
    bool addedAny = false;
    for (final def in defaultRequired) {
      final hasType = types.any((t) {
        final n = (t['name'] ?? '').toString().trim().toLowerCase();
        if (n == def.toLowerCase()) return true;
        if (def == 'By-Product' && n == 'byproduct') return true;
        return false;
      });
      if (!hasType) {
        try {
          await api.addProductType({'name': def});
          addedAny = true;
        } catch (_) {}
      }
    }
    if (addedAny) {
      rawTypes = await api.getProductTypes();
      types = rawTypes
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    }

    final uomConfigs = await api.getAppConfigurations(category: 'Unit of Measurement', status: 'Active');

    List<String> units = ['None'];
    for (var u in uomConfigs) {
      if (u['name'] != null && u['name'].toString().isNotEmpty && u['name'] != 'None') {
        units.add(u['name'].toString());
      }
    }
    const defaultUnits = ['KG', 'Ton', 'Bags', 'Pieces', 'Bundles', 'Loads'];
    for (var du in defaultUnits) {
      if (!units.contains(du)) {
        units.add(du);
      }
    }

    if (!mounted) return;
    setState(() {
      _products = rawProducts
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      _types = types;
      _unitTypes = units;
      _isLoading = false;
    });
  }

  void _showAddEditDialog([Map<String, dynamic>? product]) {
    final isEdit = product != null;
    final nameCtrl = TextEditingController(text: isEdit ? (product['name']?.toString() ?? '') : '');
    final convCtrl = TextEditingController(
      text: isEdit ? (product['conversion_factor'] ?? 1.0).toString() : '1.0',
    );
    final hsnCtrl = TextEditingController(text: isEdit ? (product['hsn_code']?.toString() ?? '') : '');
    final gstCtrl = TextEditingController(
      text: isEdit ? (product['gst_rate'] ?? 0.0).toString() : '0.0',
    );
    final sellingPriceCtrl = TextEditingController(
      text: isEdit ? (product['default_selling_price'] ?? 0.0).toString() : '0.0',
    );
    final purchasePriceCtrl = TextEditingController(
      text: isEdit ? (product['default_purchase_price'] ?? 0.0).toString() : '0.0',
    );

    int? selectedType = isEdit
        ? _toInt(product['type_id'])
        : (_types.isNotEmpty ? _toInt(_types.first['id']) : null);
    if (selectedType != null && _findTypeById(selectedType) == null) {
      selectedType = _types.isNotEmpty ? _toInt(_types.first['id']) : null;
    }

    final validPrimaryUnits = _unitTypes.where((u) => u != 'None').toList();
    if (validPrimaryUnits.isEmpty) validPrimaryUnits.add('KG');

    final rawPrimary = product?['primary_unit']?.toString();
    String selectedPrimary =
        (isEdit && rawPrimary != null && validPrimaryUnits.contains(rawPrimary))
        ? rawPrimary
        : (validPrimaryUnits.contains('KG') ? 'KG' : validPrimaryUnits.first);
    final rawSecondary = product?['secondary_unit']?.toString();
    String selectedSecondary =
        (isEdit && rawSecondary != null && _unitTypes.contains(rawSecondary))
        ? rawSecondary
        : 'None';
    bool autoConvert = isEdit
        ? (product['auto_convert'] == 1 || product['auto_convert'] == true || product['auto_convert'] == '1')
        : false;

    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(isEdit ? "Edit Product" : "Add Product"),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(
                    labelText: "Product Name (e.g. Brown Fiber)",
                  ),
                ),
                const SizedBox(height: 12),
                ContextualLookupDropdown(
                  value: _findTypeById(selectedType)?['name']?.toString(),
                  labelText: "Product Type",
                  items: _types.map((t) => t['name']?.toString() ?? '').where((n) => n.isNotEmpty).toList(),
                  lookupCategory: "Product Type",
                  onRefreshRequested: () async {
                    final rawNewTypes = await Provider.of<ApiService>(context, listen: false).getProductTypes();
                    final newTypes = rawNewTypes
                        .whereType<Map>()
                        .map((e) => Map<String, dynamic>.from(e))
                        .toList();
                    setDialogState(() {
                      _types = newTypes;
                    });
                  },
                  onChanged: (v) {
                    if (v != null) {
                      setDialogState(() {
                        final match = _findTypeByName(v);
                        if (match != null) {
                          selectedType = _toInt(match['id']);
                        }
                      });
                    }
                  },
                ),
                const SizedBox(height: 12),
                ContextualLookupDropdown(
                  value: selectedPrimary,
                  labelText: "Primary Unit",
                  items: _unitTypes.where((u) => u != 'None').toList(),
                  lookupCategory: "Unit of Measurement",
                  onRefreshRequested: () async {
                    final uomConfigs = await Provider.of<ApiService>(context, listen: false)
                        .getAppConfigurations(category: 'Unit of Measurement', status: 'Active');
                    final fresh = uomConfigs.map((c) => c['name']?.toString() ?? '').where((n) => n.isNotEmpty && n != 'None').toList();
                    const defaultUnits = ['KG', 'Ton', 'Bags', 'Pieces', 'Bundles', 'Loads'];
                    for (var du in defaultUnits) {
                      if (!fresh.contains(du)) fresh.add(du);
                    }
                    if (fresh.isNotEmpty) {
                      setDialogState(() {
                        _unitTypes = ['None', ...fresh];
                      });
                    }
                  },
                  onChanged: (v) {
                    if (v != null && v.isNotEmpty) {
                      setDialogState(() {
                        if (!_unitTypes.contains(v)) _unitTypes.add(v);
                        selectedPrimary = v;
                      });
                    }
                  },
                ),
                const SizedBox(height: 12),
                ContextualLookupDropdown(
                  value: selectedSecondary,
                  labelText: "Secondary Unit",
                  items: _unitTypes,
                  lookupCategory: "Unit of Measurement",
                  onRefreshRequested: () async {
                    final uomConfigs = await Provider.of<ApiService>(context, listen: false)
                        .getAppConfigurations(category: 'Unit of Measurement', status: 'Active');
                    final fresh = uomConfigs.map((c) => c['name']?.toString() ?? '').where((n) => n.isNotEmpty && n != 'None').toList();
                    const defaultUnits = ['KG', 'Ton', 'Bags', 'Pieces', 'Bundles', 'Loads'];
                    for (var du in defaultUnits) {
                      if (!fresh.contains(du)) fresh.add(du);
                    }
                    setDialogState(() {
                      _unitTypes = ['None', ...fresh];
                    });
                  },
                  onChanged: (v) {
                    if (v != null) {
                      setDialogState(() {
                        if (!_unitTypes.contains(v)) _unitTypes.add(v);
                        selectedSecondary = v;
                      });
                    }
                  },
                ),
                const SizedBox(height: 8),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text("Auto Convert"),
                  subtitle: const Text("Automatically convert between primary and secondary unit"),
                  value: autoConvert,
                  controlAffinity: ListTileControlAffinity.leading,
                  onChanged: (val) {
                    setDialogState(() => autoConvert = val ?? false);
                  },
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: convCtrl,
                  decoration: const InputDecoration(
                    labelText: "Conversion Factor",
                    helperText: "1 Secondary unit = X Primary units",
                  ),
                  keyboardType: TextInputType.number,
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: hsnCtrl,
                  decoration: const InputDecoration(
                    labelText: "HSN Code",
                    helperText: "Harmonized System of Nomenclature code",
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: gstCtrl,
                  decoration: const InputDecoration(
                    labelText: "GST Rate (%)",
                    helperText: "e.g. 5.0, 12.0, 18.0",
                  ),
                  keyboardType: TextInputType.number,
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: sellingPriceCtrl,
                  decoration: const InputDecoration(
                    labelText: "Default Selling Price",
                    prefixText: "₹ ",
                  ),
                  keyboardType: TextInputType.number,
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: purchasePriceCtrl,
                  decoration: const InputDecoration(
                    labelText: "Default Purchase Price",
                    prefixText: "₹ ",
                  ),
                  keyboardType: TextInputType.number,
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
                final trimmedName = nameCtrl.text.trim();
                if (trimmedName.isEmpty) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text("Please enter a Product Name"),
                    ),
                  );
                  return;
                }
                if (selectedType == null) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text("Please select a Product Type"),
                    ),
                  );
                  return;
                }
                final api = Provider.of<ApiService>(context, listen: false);
                final data = {
                  'name': trimmedName,
                  'type_id': selectedType,
                  'primary_unit': selectedPrimary,
                  'secondary_unit': selectedSecondary == 'None'
                      ? null
                      : selectedSecondary,
                  'conversion_factor': selectedSecondary == 'None'
                      ? 1.0
                      : (double.tryParse(convCtrl.text) ?? 1.0),
                  'auto_convert': autoConvert ? 1 : 0,
                  'hsn_code': hsnCtrl.text.trim().isEmpty ? null : hsnCtrl.text.trim(),
                  'gst_rate': double.tryParse(gstCtrl.text) ?? 0.0,
                  'default_selling_price': double.tryParse(sellingPriceCtrl.text) ?? 0.0,
                  'default_purchase_price': double.tryParse(purchasePriceCtrl.text) ?? 0.0,
                  'stock_primary': isEdit
                      ? (product['stock_primary'] ?? 0.0)
                      : 0.0,
                };

                final messenger = ScaffoldMessenger.of(context);
                Navigator.pop(context);
                setState(() => _isLoading = true);

                bool success = false;
                String? errorMsg;
                try {
                  if (isEdit) {
                    final pid = _toInt(product['id']);
                    if (pid == null) {
                      throw Exception('Invalid product ID');
                    }
                    success = await api.updateProduct(pid, data);
                  } else {
                    success = await api.addProduct(data);
                  }
                } catch (e) {
                  success = false;
                  errorMsg = e.toString().replaceAll('Exception:', '').trim();
                }

                if (!success && mounted) {
                  messenger.showSnackBar(
                    SnackBar(
                      backgroundColor: Colors.red.shade700,
                      content: Text(
                        errorMsg != null && errorMsg.isNotEmpty
                            ? "Failed to save product: $errorMsg"
                            : "Failed to save product. Please ensure the name is unique and all fields are valid.",
                      ),
                    ),
                  );
                }
                _loadProducts();
              },
              child: Text(isEdit ? "Update" : "Add"),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _deleteProduct(int id) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text("Delete Product"),
        content: const Text(
          "Are you sure? This will remove the configuration. Existing production records will remain but may cause issues if the product is missing.",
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
      if (!mounted) return;
      setState(() => _isLoading = true);
      final api = Provider.of<ApiService>(context, listen: false);
      bool success = false;
      String? errorMsg;
      try {
        success = await api.deleteProduct(id);
      } catch (e) {
        success = false;
        errorMsg = e.toString().replaceAll('Exception:', '').trim();
      }
      if (!success && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: Colors.red.shade700,
            content: Text(
              errorMsg != null && errorMsg.isNotEmpty
                  ? "Failed to delete product: $errorMsg"
                  : "Failed to delete product. Please check if it is referenced in transactions or entries.",
            ),
          ),
        );
      }
      _loadProducts();
    }
  }

  @override
  Widget build(BuildContext context) {
    final cp = Provider.of<CompanyProvider>(context);
    final canCreate = cp.isSuperAdmin ||
        cp.hasPermission('inventory.products', 'create') ||
        cp.hasPermission('inventory.products', 'manage') ||
        cp.hasPermission('inventory.items', 'manage');
    final canEdit = cp.isSuperAdmin ||
        cp.hasPermission('inventory.products', 'edit') ||
        cp.hasPermission('inventory.products', 'manage') ||
        cp.hasPermission('inventory.items', 'manage');
    final canDelete = cp.isSuperAdmin ||
        cp.hasPermission('inventory.products', 'delete') ||
        cp.hasPermission('inventory.products', 'manage');

    return CustomScaffold(
      title: "Product Master",
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                if (canCreate)
                  Padding(
                    padding: const EdgeInsets.all(16.0),
                    child: ElevatedButton.icon(
                      onPressed: () => _showAddEditDialog(),
                      icon: const Icon(Icons.add),
                      label: const Text("Add Product"),
                    ),
                  ),
                Expanded(
                  child: ListView.builder(
                    itemCount: _products.length,
                    itemBuilder: (context, index) {
                      final p = _products[index];
                      return Card(
                        margin: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 4,
                        ),
                        child: ListTile(
                          title: Text(
                            p['name']?.toString() ?? '',
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 16,
                            ),
                          ),
                          subtitle: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (p['product_type'] is Map && p['product_type']['name'] != null)
                                Text(
                                  "Type: ${p['product_type']['name']}",
                                  style: const TextStyle(
                                    color: Colors.orange,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              Text(
                                "Primary: ${p['primary_unit'] ?? ''}${p['secondary_unit'] != null ? ' | Secondary: ${p['secondary_unit']}' : ''}",
                              ),
                              if (p['secondary_unit'] != null)
                                Text(
                                  "Conversion: 1 ${p['secondary_unit']} = ${p['conversion_factor'] ?? 1.0} ${p['primary_unit'] ?? ''} | Auto Convert: ${(p['auto_convert'] == 1 || p['auto_convert'] == true || p['auto_convert'] == '1') ? 'Yes' : 'No'}",
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: Colors.blueGrey,
                                  ),
                                ),
                            ],
                          ),
                          isThreeLine: true,
                          trailing: (canEdit || canDelete)
                              ? Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (canEdit)
                                      IconButton(
                                        icon: const Icon(
                                          Icons.edit,
                                          color: Colors.blue,
                                        ),
                                        onPressed: () => _showAddEditDialog(p),
                                      ),
                                    if (canDelete)
                                      IconButton(
                                        icon: const Icon(
                                          Icons.delete,
                                          color: Colors.red,
                                        ),
                                        onPressed: () {
                                          final pid = _toInt(p['id']);
                                          if (pid != null) _deleteProduct(pid);
                                        },
                                      ),
                                  ],
                                )
                              : null,
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
    );
  }
}
