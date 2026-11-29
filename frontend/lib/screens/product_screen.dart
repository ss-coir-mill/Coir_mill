import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/api_service.dart';
import '../widgets/custom_scaffold.dart';
import '../widgets/contextual_lookup_dropdown.dart';

class ProductScreen extends StatefulWidget {
  const ProductScreen({super.key});

  @override
  State<ProductScreen> createState() => _ProductScreenState();
}

class _ProductScreenState extends State<ProductScreen> {
  List<dynamic> _products = [];
  List<dynamic> _types = [];
  bool _isLoading = true;

  List<String> _unitTypes = [];

  @override
  void initState() {
    super.initState();
    _loadProducts();
  }

  Future<void> _loadProducts() async {
    final api = Provider.of<ApiService>(context, listen: false);
    final products = await api.getProducts();
    var types = await api.getProductTypes();
    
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
      types = await api.getProductTypes();
    }

    final uomConfigs = await api.getAppConfigurations(category: 'Unit of Measurement', status: 'Active');
    
    List<String> units = ['None'];
    for (var u in uomConfigs) {
      if (u['name'] != null && u['name'].toString().isNotEmpty && u['name'] != 'None') {
        units.add(u['name'].toString());
      }
    }

    setState(() {
      _products = products;
      _types = types;
      _unitTypes = units;
      _isLoading = false;
    });
  }

  void _showAddEditDialog([dynamic product]) {
    final isEdit = product != null;
    final nameCtrl = TextEditingController(text: isEdit ? product['name'] : '');
    final convCtrl = TextEditingController(
      text: isEdit ? product['conversion_factor'].toString() : '1.0',
    );
    final hsnCtrl = TextEditingController(text: isEdit ? (product['hsn_code'] ?? '') : '');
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
        ? product['type_id']
        : (_types.isNotEmpty ? _types.first['id'] : null);
    if (selectedType != null && !_types.any((t) => t['id'] == selectedType)) {
      selectedType = _types.isNotEmpty ? _types.first['id'] as int? : null;
    }
    String selectedPrimary =
        (isEdit && _unitTypes.contains(product['primary_unit']))
        ? product['primary_unit']
        : 'KG';
    String selectedSecondary =
        (isEdit &&
            product['secondary_unit'] != null &&
            _unitTypes.contains(product['secondary_unit']))
        ? product['secondary_unit']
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
                  value: _types.firstWhere((t) => t['id'] == selectedType, orElse: () => null)?['name']?.toString(),
                  labelText: "Product Type",
                  items: _types.map((t) => t['name']?.toString() ?? '').where((n) => n.isNotEmpty).toList(),
                  lookupCategory: "Product Type",
                  onRefreshRequested: () async {
                    final newTypes = await Provider.of<ApiService>(context, listen: false).getProductTypes();
                    setDialogState(() {
                      _types = newTypes;
                    });
                  },
                  onChanged: (v) {
                    if (v != null) {
                      setDialogState(() {
                        final match = _types.firstWhere((t) => t['name'] == v, orElse: () => null);
                        if (match != null) {
                          selectedType = match['id'];
                        }
                      });
                    }
                  },
                ),
                const SizedBox(height: 12),
                ContextualLookupDropdown(
                  value: selectedPrimary,
                  labelText: "Primary Unit",
                  items: _unitTypes,
                  lookupCategory: "Unit of Measurement",
                  onRefreshRequested: () async {
                    final uomConfigs = await Provider.of<ApiService>(context, listen: false)
                        .getAppConfigurations(category: 'Unit of Measurement', status: 'Active');
                    final fresh = uomConfigs.map((c) => c['name']?.toString() ?? '').where((n) => n.isNotEmpty).toList();
                    if (fresh.isNotEmpty) {
                      setDialogState(() {
                        _unitTypes = fresh;
                      });
                    }
                  },
                  onChanged: (v) {
                    if (v != null) {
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
                    final fresh = uomConfigs.map((c) => c['name']?.toString() ?? '').where((n) => n.isNotEmpty).toList();
                    if (fresh.isNotEmpty) {
                      setDialogState(() {
                        _unitTypes = fresh;
                      });
                    }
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
                  'name': nameCtrl.text,
                  'type_id': selectedType,
                  'primary_unit': selectedPrimary,
                  'secondary_unit': selectedSecondary == 'None'
                      ? null
                      : selectedSecondary,
                  'conversion_factor': selectedSecondary == 'None'
                      ? 1.0
                      : (double.tryParse(convCtrl.text) ?? 1.0),
                  'auto_convert': autoConvert ? 1 : 0,
                  'hsn_code': hsnCtrl.text.isEmpty ? null : hsnCtrl.text,
                  'gst_rate': double.tryParse(gstCtrl.text) ?? 0.0,
                  'default_selling_price': double.tryParse(sellingPriceCtrl.text) ?? 0.0,
                  'default_purchase_price': double.tryParse(purchasePriceCtrl.text) ?? 0.0,
                  'stock_primary': isEdit
                      ? (product['stock_primary'] ?? 0.0)
                      : 0.0,
                };

                Navigator.pop(context);
                setState(() => _isLoading = true);

                bool success;
                if (isEdit) {
                  success = await api.updateProduct(product['id'], data);
                } else {
                  success = await api.addProduct(data);
                }

                if (!success && mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text(
                        "Failed to save product. Please ensure the name is unique and all fields are valid.",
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
      setState(() => _isLoading = true);
      final api = Provider.of<ApiService>(context, listen: false);
      await api.deleteProduct(id);
      _loadProducts();
    }
  }

  @override
  Widget build(BuildContext context) {
    return CustomScaffold(
      title: "Product Master",
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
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
                            p['name'],
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 16,
                            ),
                          ),
                          subtitle: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (p['product_type'] != null)
                                Text(
                                  "Type: ${p['product_type']['name']}",
                                  style: const TextStyle(
                                    color: Colors.orange,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              Text(
                                "Primary: ${p['primary_unit']}${p['secondary_unit'] != null ? ' | Secondary: ${p['secondary_unit']}' : ''}",
                              ),
                              if (p['secondary_unit'] != null)
                                Text(
                                  "Conversion: 1 ${p['secondary_unit']} = ${p['conversion_factor']} ${p['primary_unit']} | Auto Convert: ${(p['auto_convert'] == 1 || p['auto_convert'] == true || p['auto_convert'] == '1') ? 'Yes' : 'No'}",
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: Colors.blueGrey,
                                  ),
                                ),
                            ],
                          ),
                          isThreeLine: true,
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                icon: const Icon(
                                  Icons.edit,
                                  color: Colors.blue,
                                ),
                                onPressed: () => _showAddEditDialog(p),
                              ),
                              IconButton(
                                icon: const Icon(
                                  Icons.delete,
                                  color: Colors.red,
                                ),
                                onPressed: () => _deleteProduct(p['id']),
                              ),
                            ],
                          ),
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
