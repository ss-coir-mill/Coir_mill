import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/api_service.dart';
import '../services/calculation_service.dart';
import '../services/format_service.dart';
import '../providers/company_provider.dart';
import '../widgets/custom_scaffold.dart';
import '../widgets/contextual_lookup_dropdown.dart';
import '../widgets/form_validation_helper.dart';

class ProductScreen extends StatefulWidget {
  const ProductScreen({super.key});

  @override
  State<ProductScreen> createState() => _ProductScreenState();
}

class _ProductScreenState extends State<ProductScreen> {
  List<Map<String, dynamic>> _products = [];
  List<Map<String, dynamic>> _types = [];
  List<Map<String, dynamic>> _subTypes = [];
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
    final results = await Future.wait<dynamic>([
      api.getProducts(),
      api.getProductTypes(),
      api.getProductSubTypes().catchError((_) => <Map<String, dynamic>>[]),
      api.getAppConfigurations(category: 'Unit of Measurement', status: 'Active'),
    ]);
    final rawProducts = (results[0] as List?) ?? [];
    var rawTypes = (results[1] as List?) ?? [];
    final preloadedSubs = ((results[2] as List?) ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final uomConfigs = (results[3] as List?) ?? [];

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

    final mergedSubs = <Map<String, dynamic>>[...preloadedSubs];
    if (mergedSubs.isEmpty) {
      for (final t in types) {
        if (t['sub_types'] is List) {
          for (final st in (t['sub_types'] as List)) {
            if (st is Map) mergedSubs.add(Map<String, dynamic>.from(st));
          }
        }
      }
    }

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
      _subTypes = mergedSubs;
      _unitTypes = units;
      _isLoading = false;
    });
  }

  Future<List<Map<String, dynamic>>?> _manageSubTypesForType(
    int typeId,
    String typeName, {
    List<Map<String, dynamic>>? initialSubTypes,
  }) async {
    final api = Provider.of<ApiService>(context, listen: false);
    List<Map<String, dynamic>> subTypes = initialSubTypes != null
        ? initialSubTypes.map((e) => Map<String, dynamic>.from(e)).toList()
        : [];
    bool loading = initialSubTypes == null;
    bool initialized = false;
    String? err;

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) {
          if (!initialized) {
            initialized = true;
            api.getProductSubTypes(typeId: typeId).then((fetched) {
              if (ctx.mounted) {
                setDlgState(() {
                  subTypes = fetched;
                  loading = false;
                });
              }
            }).catchError((e) {
              if (ctx.mounted) {
                setDlgState(() {
                  if (subTypes.isEmpty) {
                    err = e.toString().replaceFirst('Exception: ', '');
                  }
                  loading = false;
                });
              }
            });
          }

          Future<void> openSubForm([Map<String, dynamic>? existing]) async {
            final isEditSub = existing != null;
            final ctrl = TextEditingController(
              text: isEditSub ? (existing['name'] ?? '').toString() : '',
            );
            String? formErr;
            bool saving = false;

            await showDialog<void>(
              context: ctx,
              barrierDismissible: false,
              builder: (fCtx) => StatefulBuilder(
                builder: (fCtx, setFormState) => AlertDialog(
                  title: Text(isEditSub ? 'Edit Sub-Type ($typeName)' : 'Add Sub-Type ($typeName)'),
                  content: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 380),
                    child: SingleChildScrollView(
                      child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (formErr != null)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Text(formErr!, style: TextStyle(color: Colors.red.shade800, fontSize: 12)),
                          ),
                        TextField(
                          controller: ctrl,
                          autofocus: true,
                          decoration: const InputDecoration(
                            labelText: 'Sub-Type Name *',
                            hintText: 'e.g. Grade A / Export Quality',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ],
                    ),
                    ),
                  ),
                  actions: [
                    TextButton(
                      onPressed: saving ? null : () => Navigator.pop(fCtx),
                      child: const Text('Cancel'),
                    ),
                    ElevatedButton(
                      onPressed: saving
                          ? null
                          : () async {
                              final clean = ctrl.text.trim();
                              if (clean.isEmpty) {
                                setFormState(() => formErr = 'Sub-Type Name is required.');
                                return;
                              }
                              setFormState(() {
                                saving = true;
                                formErr = null;
                              });
                              try {
                                if (isEditSub) {
                                  final sid = _toInt(existing['id']);
                                  if (sid != null) {
                                    await api.updateProductSubType(sid, {'name': clean});
                                  }
                                } else {
                                  await api.addProductSubType(typeId, {'name': clean});
                                }
                                final refreshed = await api.getProductSubTypes(typeId: typeId);
                                if (ctx.mounted) setDlgState(() => subTypes = refreshed);
                                if (fCtx.mounted) Navigator.pop(fCtx);
                              } catch (e) {
                                setFormState(() {
                                  saving = false;
                                  formErr = e.toString().replaceFirst('Exception: ', '');
                                });
                              }
                            },
                      child: Text(saving ? 'Saving...' : 'Save'),
                    ),
                  ],
                ),
              ),
            );
          }

          return AlertDialog(
            title: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 6,
              children: [
                Text('Sub-Types — $typeName', style: const TextStyle(fontSize: 16)),
                ElevatedButton.icon(
                  onPressed: () => openSubForm(),
                  icon: const Icon(Icons.add, size: 16),
                  label: const Text('Add Sub-Type'),
                ),
              ],
            ),
            content: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: 420,
                maxHeight: MediaQuery.sizeOf(context).height * 0.72,
              ),
              child: SingleChildScrollView(
                child: SizedBox(
                  width: double.maxFinite,
                  child: loading
                    ? const Center(child: Padding(padding: EdgeInsets.all(20), child: CircularProgressIndicator()))
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (err != null)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: Text(err!, style: const TextStyle(color: Colors.red, fontSize: 12)),
                            ),
                          if (subTypes.isEmpty)
                            const Padding(
                              padding: EdgeInsets.symmetric(vertical: 20),
                              child: Text(
                                'No sub-types configured for this product type.\nTap Add Sub-Type to add one.',
                                textAlign: TextAlign.center,
                                style: TextStyle(color: Colors.grey),
                              ),
                            )
                          else
                            Flexible(
                              child: ListView.separated(
                                shrinkWrap: true,
                                itemCount: subTypes.length,
                                separatorBuilder: (_, __) => const Divider(height: 1),
                                itemBuilder: (_, idx) {
                                  final st = subTypes[idx];
                                  return ListTile(
                                    dense: true,
                                    leading: const Icon(Icons.subdirectory_arrow_right, size: 18),
                                    title: Text((st['name'] ?? '').toString()),
                                    trailing: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        IconButton(
                                          icon: const Icon(Icons.edit, size: 18, color: Colors.blue),
                                          onPressed: () => openSubForm(st),
                                        ),
                                        IconButton(
                                          icon: const Icon(Icons.delete, size: 18, color: Colors.red),
                                          onPressed: () async {
                                            final sid = _toInt(st['id']);
                                            if (sid == null) return;
                                            try {
                                              await api.deleteProductSubType(sid);
                                              final refreshed = await api.getProductSubTypes(typeId: typeId);
                                              if (ctx.mounted) setDlgState(() => subTypes = refreshed);
                                            } catch (e) {
                                              if (ctx.mounted) {
                                                setDlgState(() => err = e.toString().replaceFirst('Exception: ', ''));
                                              }
                                            }
                                          },
                                        ),
                                      ],
                                    ),
                                  );
                                },
                              ),
                            ),
                        ],
                      ),
              ),
            ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Done'),
              ),
            ],
          );
        },
      ),
    );

    try {
      return await api.getProductSubTypes();
    } catch (_) {
      return null;
    }
  }

  void _showAddEditDialog([Map<String, dynamic>? product]) {
    final isEdit = product != null;
    final nameCtrl = TextEditingController(text: isEdit ? (product['name']?.toString() ?? '') : '');
    final convCtrl = TextEditingController(
      text: isEdit ? (product['conversion_factor'] ?? 1.0).toString() : '',
    );
    final hsnCtrl = TextEditingController(text: isEdit ? (product['hsn_code']?.toString() ?? '') : '');
    final gstCtrl = TextEditingController(
      text: isEdit ? ((product['gst_rate'] ?? 0.0) > 0 ? product['gst_rate'].toString() : '') : '',
    );
    final sellingPriceCtrl = TextEditingController(
      text: isEdit ? ((product['default_selling_price'] ?? 0.0) > 0 ? product['default_selling_price'].toString() : '') : '',
    );
    final purchasePriceCtrl = TextEditingController(
      text: isEdit ? ((product['default_purchase_price'] ?? 0.0) > 0 ? product['default_purchase_price'].toString() : '') : '',
    );

    int? selectedType = isEdit
        ? _toInt(product['type_id'])
        : (_types.isNotEmpty ? _toInt(_types.first['id']) : null);
    if (selectedType != null && _findTypeById(selectedType) == null) {
      selectedType = _types.isNotEmpty ? _toInt(_types.first['id']) : null;
    }
    int? selectedSubType = isEdit ? _toInt(product['sub_type_id']) : null;

    List<Map<String, dynamic>> allSubTypes =
        _subTypes.map((e) => Map<String, dynamic>.from(e)).toList();
    if (allSubTypes.isEmpty) {
      for (final t in _types) {
        if (t['sub_types'] is List) {
          for (final st in (t['sub_types'] as List)) {
            if (st is Map) allSubTypes.add(Map<String, dynamic>.from(st));
          }
        }
      }
    }
    bool fetchedSubTypes = _subTypes.isNotEmpty;

    List<Map<String, dynamic>> subTypesFor(int? typeId) {
      if (typeId == null) return [];
      return allSubTypes.where((st) => _toInt(st['product_type_id']) == typeId).toList();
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
    final coordinator = FormValidationCoordinator();

    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) {
          if (!fetchedSubTypes) {
            fetchedSubTypes = true;
            Provider.of<ApiService>(context, listen: false).getProductSubTypes().then((rows) {
              if (context.mounted && rows.isNotEmpty) {
                setDialogState(() {
                  allSubTypes = rows;
                });
              }
            }).catchError((_) {});
          }
          final typeSubTypes = subTypesFor(selectedType);
          final effectiveSubType = typeSubTypes.any((s) => _toInt(s['id']) == selectedSubType)
              ? selectedSubType
              : null;
          final selectedTypeObj = _findTypeById(selectedType);
          final selectedTypeName = (selectedTypeObj?['name'] ?? 'Type').toString();
          final companyProv = Provider.of<CompanyProvider>(context, listen: false);
          final canManageSubTypes = companyProv.isSuperAdmin ||
              companyProv.hasPermission('inventory.categories', 'manage') ||
              companyProv.hasPermission('inventory.items', 'manage') ||
              companyProv.hasPermission('inventory.products', 'manage') ||
              companyProv.hasPermission('inventory.products', 'create') ||
              companyProv.hasPermission('inventory.products', 'edit') ||
              companyProv.hasPermission('settings.lookups', 'manage') ||
              companyProv.hasLookupPermission('Product Type', 'manage');
          return AlertDialog(
          title: Text(isEdit ? "Edit Product" : "Add Product"),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: SingleChildScrollView(
              child: Form(
                key: coordinator.formKey,
                autovalidateMode: coordinator.autovalidateMode,
                onChanged: coordinator.onFormChanged,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(bottom: 8),
                      child: AppRequiredLegend(),
                    ),
                    ValidationSummaryBanner(coordinator: coordinator),
                    TextFormField(
                      controller: nameCtrl,
                      decoration: appInputDecoration(
                        label: "Product Name",
                        required: true,
                        hintText: "e.g. Brown Fiber",
                      ),
                      validator: (v) => AppValidators.requiredText(v, 'Product Name'),
                    ),
                    const SizedBox(height: 12),
                    ContextualLookupDropdown(
                      value: _findTypeById(selectedType)?['name']?.toString(),
                      labelText: "Product Type",
                      isRequired: true,
                      hintText: "Select product type",
                      items: _types.map((t) => t['name']?.toString() ?? '').where((n) => n.isNotEmpty).toList(),
                      lookupCategory: "Product Type",
                      validator: (v) => (v == null || v.trim().isEmpty || selectedType == null) ? 'Product Type is required' : null,
                  onRefreshRequested: () async {
                    final api = Provider.of<ApiService>(context, listen: false);
                    final rawNewTypes = await api.getProductTypes();
                    final freshSubs = await api.getProductSubTypes();
                    final newTypes = rawNewTypes
                        .whereType<Map>()
                        .map((e) => Map<String, dynamic>.from(e))
                        .toList();
                    setDialogState(() {
                      _types = newTypes;
                      if (freshSubs.isNotEmpty) allSubTypes = freshSubs;
                    });
                  },
                  onChanged: (v) {
                    if (v != null) {
                      setDialogState(() {
                        final match = _findTypeByName(v);
                        if (match != null) {
                          selectedType = _toInt(match['id']);
                          final nextSubs = subTypesFor(selectedType);
                          if (!nextSubs.any((s) => _toInt(s['id']) == selectedSubType)) {
                            selectedSubType = null;
                          }
                        }
                      });
                    }
                  },
                ),
                if (typeSubTypes.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  DropdownButtonFormField<int?>(
                    key: const Key('product_subtype_dropdown'),
                    initialValue: effectiveSubType,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: "Sub-Type",
                      border: OutlineInputBorder(),
                    ),
                    items: [
                      const DropdownMenuItem<int?>(
                        value: null,
                        child: Text("None"),
                      ),
                      ...typeSubTypes.map((st) {
                        final sid = _toInt(st['id']);
                        return DropdownMenuItem<int?>(
                          value: sid,
                          child: Text(
                            (st['name'] ?? '').toString(),
                            overflow: TextOverflow.ellipsis,
                          ),
                        );
                      }),
                    ],
                    onChanged: (val) {
                      setDialogState(() => selectedSubType = val);
                    },
                  ),
                ],
                if (selectedType != null && canManageSubTypes) ...[
                  const SizedBox(height: 6),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 6,
                      children: [
                        TextButton.icon(
                          key: const Key('manage_product_subtypes_btn'),
                          icon: const Icon(Icons.account_tree_outlined, size: 16),
                          label: Text(
                            typeSubTypes.isEmpty
                                ? '+ Add / Manage Sub-Types ($selectedTypeName)'
                                : 'Manage Sub-Types ($selectedTypeName: ${typeSubTypes.length})',
                            overflow: TextOverflow.ellipsis,
                          ),
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                          ),
                          onPressed: () async {
                            final tId = selectedType;
                            if (tId == null) return;
                            final updatedAll = await _manageSubTypesForType(
                              tId,
                              selectedTypeName,
                              initialSubTypes: typeSubTypes,
                            );
                            if (updatedAll != null && context.mounted) {
                              setDialogState(() {
                                allSubTypes = updatedAll;
                                _subTypes = updatedAll;
                                final freshForType = subTypesFor(selectedType);
                                if (!freshForType.any((s) => _toInt(s['id']) == selectedSubType)) {
                                  selectedSubType = null;
                                }
                              });
                              _loadProducts();
                            }
                          },
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                ContextualLookupDropdown(
                  value: selectedPrimary,
                  labelText: "Primary Unit",
                  isRequired: true,
                  items: _unitTypes.where((u) => u != 'None').toList(),
                  lookupCategory: "Unit of Measurement",
                  validator: (v) => AppValidators.requiredDropdown(v, 'Primary Unit'),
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
                TextFormField(
                  controller: convCtrl,
                  decoration: appInputDecoration(
                    label: "Conversion Factor",
                    hintText: "Enter factor (default 1.0)",
                    helperText: "1 Secondary unit = X Primary units",
                  ),
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  validator: (v) => AppValidators.numberField(
                    v,
                    'Conversion Factor',
                    required: false,
                    allowZero: false,
                  ),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: hsnCtrl,
                  decoration: appInputDecoration(
                    label: "HSN Code",
                    hintText: "Enter HSN / SAC code",
                    helperText: "Harmonized System of Nomenclature code",
                  ),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: gstCtrl,
                  decoration: appInputDecoration(
                    label: "GST Rate (%)",
                    hintText: "e.g. 5.0, 12.0, 18.0",
                  ),
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  validator: (v) => AppValidators.numberField(
                    v,
                    'GST Rate',
                    required: false,
                    allowZero: true,
                    max: 100,
                  ),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: sellingPriceCtrl,
                  decoration: appInputDecoration(
                    label: "Default Selling Price",
                    hintText: "Enter default selling price",
                    prefixText: "${FormatService.currencySymbol} ",
                  ),
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  validator: (v) => AppValidators.numberField(
                    v,
                    'Default Selling Price',
                    required: false,
                    allowZero: true,
                  ),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: purchasePriceCtrl,
                  decoration: appInputDecoration(
                    label: "Default Purchase Price",
                    hintText: "Enter default purchase price",
                    prefixText: "${FormatService.currencySymbol} ",
                  ),
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  validator: (v) => AppValidators.numberField(
                    v,
                    'Default Purchase Price',
                    required: false,
                    allowZero: true,
                  ),
                ),
              ],
            ),
            ),
          ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text("Cancel"),
            ),
            ElevatedButton(
              onPressed: () async {
                if (!await coordinator.validateAndFocus()) return;
                if (!context.mounted) return;
                final trimmedName = nameCtrl.text.trim();
                if (trimmedName.isEmpty || selectedType == null) return;
                final validSubTypeId = subTypesFor(selectedType).any((s) => _toInt(s['id']) == selectedSubType)
                    ? selectedSubType
                    : null;
                final api = Provider.of<ApiService>(context, listen: false);
                final data = {
                  'name': trimmedName,
                  'type_id': selectedType,
                  'sub_type_id': validSubTypeId,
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
                  if (!isEdit) 'stock_primary': 0.0,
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
        );
        },
      ),
    );
  }

  Future<void> _deleteProduct(int id) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text("Delete Product"),
        content: const SingleChildScrollView(
          child: Text(
            "Are you sure? This will remove the configuration. Existing production records will remain but may cause issues if the product is missing.",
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
                            CalculationService.formatProductDisplayName(p['name'], product: p),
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
                                  "Type: ${p['product_type']['name']}${(p['sub_type'] is Map && p['sub_type']['name'] != null) ? ' • Sub-Type: ${p['sub_type']['name']}' : ((p['sub_type_name'] ?? '').toString().isNotEmpty ? ' • Sub-Type: ${p['sub_type_name']}' : '')}",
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
