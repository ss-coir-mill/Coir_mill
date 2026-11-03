import 'dart:convert';
import 'package:flutter/material.dart';
import '../../services/asset_config_service.dart';

class AssetCategoryCreateScreen extends StatefulWidget {
  const AssetCategoryCreateScreen({super.key});

  @override
  State<AssetCategoryCreateScreen> createState() => _AssetCategoryCreateScreenState();
}

class _AssetCategoryCreateScreenState extends State<AssetCategoryCreateScreen> {
  final _formKey = GlobalKey<FormState>();
  final AssetConfigService _configService = AssetConfigService();

  bool _isSaving = false;
  bool _isLoadingLibrary = true;

  // ── Step 1: Category Details ──────────────────────────────────────────────
  final TextEditingController _nameCtrl = TextEditingController();
  final TextEditingController _codeCtrl = TextEditingController();
  final TextEditingController _descCtrl = TextEditingController();
  String _selectedCategoryGroup = 'Machinery';
  String _selectedIcon = 'precision_manufacturing';

  final List<String> _categoryGroups = [
    'Machinery',
    'Vehicle',
    'Electrical',
    'Electronic',
    'Agriculture',
    'Furniture',
    'Building',
    'General',
  ];

  final List<Map<String, dynamic>> _availableIcons = [
    {'name': 'precision_manufacturing', 'icon': Icons.precision_manufacturing, 'label': 'Machine'},
    {'name': 'directions_car', 'icon': Icons.directions_car, 'label': 'Vehicle'},
    {'name': 'bolt', 'icon': Icons.bolt, 'label': 'Electrical'},
    {'name': 'computer', 'icon': Icons.computer, 'label': 'IT & Tech'},
    {'name': 'agriculture', 'icon': Icons.agriculture, 'label': 'Agri'},
    {'name': 'warehouse', 'icon': Icons.warehouse, 'label': 'Building'},
    {'name': 'local_shipping', 'icon': Icons.local_shipping, 'label': 'Logistics'},
    {'name': 'construction', 'icon': Icons.construction, 'label': 'Equipment'},
    {'name': 'devices', 'icon': Icons.devices, 'label': 'Electronics'},
    {'name': 'category', 'icon': Icons.category, 'label': 'General'},
  ];

  // ── Step 2: Field Configuration ───────────────────────────────────────────
  List<Map<String, dynamic>> _libraryFields = [];
  String _librarySearch = '';
  String _libraryCategoryFilter = 'All';
  final Set<int> _selectedLibraryIds = {};

  // Configured fields for this new category
  final List<Map<String, dynamic>> _categoryFields = [];

  // Inline Custom Field Form
  bool _showCustomFieldForm = false;
  final TextEditingController _customFieldNameCtrl = TextEditingController();
  final TextEditingController _customFieldUnitCtrl = TextEditingController();
  final TextEditingController _customFieldOptionsCtrl = TextEditingController();
  String _customFieldType = 'text';
  bool _customFieldRequired = false;

  final List<String> _fieldTypes = [
    'text',
    'number',
    'decimal',
    'currency',
    'date',
    'dropdown',
    'boolean',
    'textarea',
    'gps',
  ];

  bool _showFormPreview = false;

  // ── Step 3: Document Requirements ─────────────────────────────────────────
  final List<Map<String, dynamic>> _documentRequirements = [];

  // Inline Custom Document Form
  final TextEditingController _docNameCtrl = TextEditingController();
  final TextEditingController _docDescCtrl = TextEditingController();
  bool _docRequired = true;
  bool _docAllowMultiple = false;
  bool _docTrackExpiry = true;
  int _docAlertDays = 30;

  final List<Map<String, dynamic>> _commonDocTemplates = [
    {'name': 'Registration Certificate (RC)', 'required': true, 'multiple': false, 'expiry': true, 'alert': 30},
    {'name': 'Commercial Insurance Policy', 'required': true, 'multiple': false, 'expiry': true, 'alert': 45},
    {'name': 'Fitness Certificate (FC)', 'required': true, 'multiple': false, 'expiry': true, 'alert': 30},
    {'name': 'Pollution Under Control (PUC)', 'required': false, 'multiple': false, 'expiry': true, 'alert': 15},
    {'name': 'Road Tax Receipt', 'required': false, 'multiple': false, 'expiry': true, 'alert': 30},
    {'name': 'Warranty & Guarantee Card', 'required': false, 'multiple': false, 'expiry': true, 'alert': 60},
    {'name': 'OEM Operation Manual', 'required': false, 'multiple': true, 'expiry': false, 'alert': 0},
    {'name': 'Calibration / Inspection Certificate', 'required': false, 'multiple': true, 'expiry': true, 'alert': 30},
  ];

  @override
  void initState() {
    super.initState();
    _loadFieldLibrary();
    _nameCtrl.addListener(_autoGenerateCode);
  }

  @override
  void dispose() {
    _nameCtrl.removeListener(_autoGenerateCode);
    _nameCtrl.dispose();
    _codeCtrl.dispose();
    _descCtrl.dispose();
    _customFieldNameCtrl.dispose();
    _customFieldUnitCtrl.dispose();
    _customFieldOptionsCtrl.dispose();
    _docNameCtrl.dispose();
    _docDescCtrl.dispose();
    super.dispose();
  }

  void _autoGenerateCode() {
    final text = _nameCtrl.text.trim();
    if (text.isNotEmpty && (_codeCtrl.text.isEmpty || _codeCtrl.text == _slugify(text.substring(0, text.length - 1)))) {
      _codeCtrl.text = _slugify(text);
    }
  }

  String _slugify(String input) {
    return input.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]+'), '_').replaceAll(RegExp(r'^_+|_+$'), '');
  }

  Future<void> _loadFieldLibrary() async {
    try {
      final lib = await _configService.getLookupLibrary();
      if (mounted) {
        setState(() {
          _libraryFields = lib;
          _isLoadingLibrary = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isLoadingLibrary = false);
      }
    }
  }

  // ── Actions: Fields ───────────────────────────────────────────────────────
  void _addSelectedLibraryFields() {
    for (final id in _selectedLibraryIds) {
      final libItem = _libraryFields.firstWhere((f) => f['id'] == id, orElse: () => {});
      if (libItem.isNotEmpty) {
        final alreadyAdded = _categoryFields.any((f) => f['lookup_field_id'] == id);
        if (!alreadyAdded) {
          _categoryFields.add({
            'lookup_field_id': id,
            'field_name': libItem['display_label'] ?? libItem['field_name'],
            'field_code': libItem['field_code'],
            'field_type': libItem['data_type'] ?? 'text',
            'unit': libItem['unit'],
            'is_required': false,
            'options_json': libItem['options_json'] != null ? jsonEncode(libItem['options_json']) : null,
            'sort_order': _categoryFields.length,
          });
        }
      }
    }
    setState(() {
      _selectedLibraryIds.clear();
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Selected fields added to category.'), duration: Duration(seconds: 1)),
    );
  }

  void _addCustomField() {
    final name = _customFieldNameCtrl.text.trim();
    if (name.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Field name cannot be empty.')));
      return;
    }
    final code = _slugify(name).toLowerCase();
    String? optionsJson;
    if (_customFieldType == 'dropdown') {
      final raw = _customFieldOptionsCtrl.text.trim();
      if (raw.isNotEmpty) {
        final opts = raw.split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
        optionsJson = jsonEncode(opts);
      }
    }

    setState(() {
      _categoryFields.add({
        'lookup_field_id': null,
        'field_name': name,
        'field_code': code,
        'field_type': _customFieldType,
        'unit': _customFieldUnitCtrl.text.trim().isEmpty ? null : _customFieldUnitCtrl.text.trim(),
        'is_required': _customFieldRequired,
        'options_json': optionsJson,
        'sort_order': _categoryFields.length,
      });
      _customFieldNameCtrl.clear();
      _customFieldUnitCtrl.clear();
      _customFieldOptionsCtrl.clear();
      _customFieldRequired = false;
      _customFieldType = 'text';
      _showCustomFieldForm = false;
    });

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Custom field "$name" added.'), duration: const Duration(seconds: 1)),
    );
  }

  void _removeField(int index) {
    setState(() {
      _categoryFields.removeAt(index);
      for (int i = 0; i < _categoryFields.length; i++) {
        _categoryFields[i]['sort_order'] = i;
      }
    });
  }

  void _moveField(int index, int direction) {
    final target = index + direction;
    if (target < 0 || target >= _categoryFields.length) return;
    setState(() {
      final item = _categoryFields.removeAt(index);
      _categoryFields.insert(target, item);
      for (int i = 0; i < _categoryFields.length; i++) {
        _categoryFields[i]['sort_order'] = i;
      }
    });
  }

  // ── Actions: Document Requirements ────────────────────────────────────────
  void _addCommonDoc(Map<String, dynamic> doc) {
    final name = doc['name'] as String;
    if (_documentRequirements.any((d) => d['document_name'] == name)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('"$name" is already added.')),
      );
      return;
    }
    setState(() {
      _documentRequirements.add({
        'document_name': name,
        'document_code': _slugify(name).toLowerCase(),
        'description': 'Mandatory compliance requirement',
        'is_required': doc['required'] ?? false,
        'allow_multiple': doc['multiple'] ?? false,
        'track_expiry': doc['expiry'] ?? true,
        'lead_days_critical': 7,
        'lead_days_warning': doc['alert'] ?? 30,
        'lead_days_upcoming': 60,
        'sort_order': _documentRequirements.length,
      });
    });
  }

  void _addCustomDoc() {
    final name = _docNameCtrl.text.trim();
    if (name.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Document name cannot be empty.')));
      return;
    }
    if (_documentRequirements.any((d) => d['document_name'] == name)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Document rule already exists.')));
      return;
    }

    setState(() {
      _documentRequirements.add({
        'document_name': name,
        'document_code': _slugify(name).toLowerCase(),
        'description': _docDescCtrl.text.trim().isEmpty ? 'Statutory document requirement' : _docDescCtrl.text.trim(),
        'is_required': _docRequired,
        'allow_multiple': _docAllowMultiple,
        'track_expiry': _docTrackExpiry,
        'lead_days_critical': 7,
        'lead_days_warning': _docAlertDays,
        'lead_days_upcoming': 60,
        'sort_order': _documentRequirements.length,
      });
      _docNameCtrl.clear();
      _docDescCtrl.clear();
      _docRequired = true;
      _docAllowMultiple = false;
      _docTrackExpiry = true;
      _docAlertDays = 30;
    });

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Document requirement "$name" added.'), duration: const Duration(seconds: 1)),
    );
  }

  void _removeDoc(int index) {
    setState(() {
      _documentRequirements.removeAt(index);
      for (int i = 0; i < _documentRequirements.length; i++) {
        _documentRequirements[i]['sort_order'] = i;
      }
    });
  }

  // ── Final Submission ──────────────────────────────────────────────────────
  Future<void> _submitUnifiedCategory() async {
    if (!_formKey.currentState!.validate()) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please resolve validation errors in Step 1 (Category Details).'),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }

    if (_categoryFields.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Step 2: Please configure at least one field for this category.'),
          backgroundColor: Colors.orange,
        ),
      );
      return;
    }

    setState(() => _isSaving = true);

    try {
      final payload = {
        'name': _nameCtrl.text.trim(),
        'code': _codeCtrl.text.trim().toUpperCase(),
        'category': _selectedCategoryGroup,
        'icon': _selectedIcon,
        'description': _descCtrl.text.trim().isEmpty ? null : _descCtrl.text.trim(),
        'scope': 'organization',
        'fields': _categoryFields.map((f) => {
          'lookup_field_id': f['lookup_field_id'],
          'field_name': f['field_name'],
          'field_code': f['field_code'],
          'field_type': f['field_type'],
          'unit': f['unit'],
          'is_required': f['is_required'] ?? false,
          'options_json': f['options_json'],
          'sort_order': f['sort_order'],
        }).toList(),
        'document_requirements': _documentRequirements.map((d) => {
          'document_name': d['document_name'],
          'document_code': d['document_code'],
          'description': d['description'],
          'is_required': d['is_required'] ?? false,
          'allow_multiple': d['allow_multiple'] ?? false,
          'track_expiry': d['track_expiry'] ?? true,
          'lead_days_critical': d['lead_days_critical'] ?? 7,
          'lead_days_warning': d['lead_days_warning'] ?? 30,
          'lead_days_upcoming': d['lead_days_upcoming'] ?? 60,
          'sort_order': d['sort_order'],
        }).toList(),
      };

      final result = await _configService.createUnifiedAssetCategory(payload);

      if (mounted) {
        setState(() => _isSaving = false);
        if (result != null) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Asset Category "${result['name']}" created successfully with initial Version V1!'),
              backgroundColor: Colors.green.shade700,
            ),
          );
          Navigator.pop(context, true);
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Failed to create category. Please try again.'), backgroundColor: Colors.red),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isSaving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  // ── UI Builder ────────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('New Asset Category'),
        actions: [
          TextButton.icon(
            onPressed: _isSaving ? null : _submitUnifiedCategory,
            icon: _isSaving
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : const Icon(Icons.check_circle_outline, color: Colors.white),
            label: const Text('Save Category', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
      bottomNavigationBar: _buildStickyBottomBar(),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
          children: [
            _buildOrgScopeBanner(),
            const SizedBox(height: 16),
            _buildStep1CategoryDetails(),
            const SizedBox(height: 24),
            _buildStep2ConfigureFields(),
            const SizedBox(height: 24),
            _buildStep3ConfigureDocuments(),
          ],
        ),
      ),
    );
  }

  Widget _buildOrgScopeBanner() {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.indigo.shade50,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.indigo.shade200),
      ),
      child: Row(
        children: [
          Icon(Icons.corporate_fare, color: Colors.indigo.shade700, size: 26),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Organization-Scope Asset Category',
                  style: TextStyle(fontWeight: FontWeight.bold, color: Colors.indigo.shade900, fontSize: 14),
                ),
                const SizedBox(height: 2),
                Text(
                  'This category will be established at organization level and inherited across all companies. Initial configuration Version V1 will be published.',
                  style: TextStyle(color: Colors.indigo.shade800, fontSize: 12),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ── STEP 1: Category Details ──────────────────────────────────────────────
  Widget _buildStep1CategoryDetails() {
    return Card(
      elevation: 2,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildSectionHeader('1', 'Create Asset Category', Icons.category, Colors.teal),
            const SizedBox(height: 16),
            TextFormField(
              controller: _nameCtrl,
              decoration: const InputDecoration(
                labelText: 'Category Name *',
                hintText: 'e.g. Heavy Earth Movers, Solar Power Plants',
                border: OutlineInputBorder(),
                prefixIcon: Icon(Icons.title),
              ),
              validator: (v) => v == null || v.trim().isEmpty ? 'Category Name is required' : null,
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  flex: 3,
                  child: TextFormField(
                    controller: _codeCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Category Code *',
                      hintText: 'e.g. HEAVY_EARTH_MOVERS',
                      border: OutlineInputBorder(),
                      prefixIcon: Icon(Icons.qr_code),
                    ),
                    validator: (v) => v == null || v.trim().isEmpty ? 'Category Code is required' : null,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 2,
                  child: DropdownButtonFormField<String>(
                    value: _selectedCategoryGroup,
                    decoration: const InputDecoration(
                      labelText: 'Industry Group',
                      border: OutlineInputBorder(),
                    ),
                    items: _categoryGroups.map((g) => DropdownMenuItem(value: g, child: Text(g))).toList(),
                    onChanged: (v) {
                      if (v != null) setState(() => _selectedCategoryGroup = v);
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            const Text('Category Icon', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.black87)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: _availableIcons.map((ic) {
                final isSel = _selectedIcon == ic['name'];
                return ChoiceChip(
                  avatar: Icon(ic['icon'] as IconData, size: 18, color: isSel ? Colors.white : Colors.teal),
                  label: Text(ic['label'] as String),
                  selected: isSel,
                  selectedColor: Colors.teal,
                  labelStyle: TextStyle(color: isSel ? Colors.white : Colors.black87, fontSize: 12),
                  onSelected: (val) {
                    if (val) setState(() => _selectedIcon = ic['name'] as String);
                  },
                );
              }).toList(),
            ),
            const SizedBox(height: 14),
            TextFormField(
              controller: _descCtrl,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: 'Description (Optional)',
                hintText: 'Specify asset scope, applicable plant machines, or fleet types',
                border: OutlineInputBorder(),
                prefixIcon: Icon(Icons.notes),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── STEP 2: Configure Fields ──────────────────────────────────────────────
  Widget _buildStep2ConfigureFields() {
    final filteredLib = _libraryFields.where((f) {
      final name = (f['display_label'] ?? f['field_name'] ?? '').toString().toLowerCase();
      final code = (f['field_code'] ?? '').toString().toLowerCase();
      final cat = (f['category'] ?? '').toString();
      final matchesSearch = _librarySearch.isEmpty || name.contains(_librarySearch.toLowerCase()) || code.contains(_librarySearch.toLowerCase());
      final matchesCat = _libraryCategoryFilter == 'All' || cat == _libraryCategoryFilter;
      return matchesSearch && matchesCat;
    }).toList();

    final categories = ['All', ...{..._libraryFields.map((f) => (f['category'] ?? 'General').toString())}];

    return Card(
      elevation: 2,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildSectionHeader('2', 'Configure Fields', Icons.tune, Colors.indigo),
            const SizedBox(height: 8),
            const Text(
              'Select fields from the Central Reusable Field Library or create new custom fields specific to this category.',
              style: TextStyle(color: Colors.grey, fontSize: 13),
            ),
            const SizedBox(height: 16),

            // Reusable Library Selector
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.grey.shade50,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.grey.shade300),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.library_books, size: 20, color: Colors.indigo),
                      const SizedBox(width: 8),
                      const Text('Reusable Default Field Library', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                      const Spacer(),
                      if (_selectedLibraryIds.isNotEmpty)
                        FilledButton.tonalIcon(
                          onPressed: _addSelectedLibraryFields,
                          icon: const Icon(Icons.add, size: 16),
                          label: Text('Add Selected (${_selectedLibraryIds.length})'),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  // Library Search & Category Filter
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          decoration: InputDecoration(
                            hintText: 'Search 94+ library fields...',
                            prefixIcon: const Icon(Icons.search, size: 18),
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                          onChanged: (v) => setState(() => _librarySearch = v),
                        ),
                      ),
                      const SizedBox(width: 10),
                      DropdownButton<String>(
                        value: _libraryCategoryFilter,
                        items: categories.map((c) => DropdownMenuItem(value: c, child: Text(c, style: const TextStyle(fontSize: 12)))).toList(),
                        onChanged: (v) {
                          if (v != null) setState(() => _libraryCategoryFilter = v);
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  // Library Fields Multi-select Chips
                  _isLoadingLibrary
                      ? const Center(child: Padding(padding: EdgeInsets.all(12), child: CircularProgressIndicator()))
                      : filteredLib.isEmpty
                          ? const Padding(
                              padding: EdgeInsets.all(8),
                              child: Text('No matching library fields found.', style: TextStyle(color: Colors.grey, fontSize: 12)),
                            )
                          : Container(
                              constraints: const BoxConstraints(maxHeight: 180),
                              child: SingleChildScrollView(
                                child: Wrap(
                                  spacing: 6,
                                  runSpacing: 6,
                                  children: filteredLib.map((f) {
                                    final id = f['id'] as int;
                                    final label = f['display_label'] ?? f['field_name'];
                                    final type = f['data_type'] ?? 'text';
                                    final isAdded = _categoryFields.any((cf) => cf['lookup_field_id'] == id);
                                    final isSelected = _selectedLibraryIds.contains(id);

                                    return FilterChip(
                                      label: Text('$label ($type)'),
                                      selected: isSelected || isAdded,
                                      selectedColor: isAdded ? Colors.grey.shade300 : Colors.indigo.shade100,
                                      labelStyle: TextStyle(
                                        fontSize: 11,
                                        color: isAdded ? Colors.grey.shade700 : (isSelected ? Colors.indigo.shade900 : Colors.black87),
                                      ),
                                      onSelected: isAdded
                                          ? null
                                          : (val) {
                                              setState(() {
                                                if (val) {
                                                  _selectedLibraryIds.add(id);
                                                } else {
                                                  _selectedLibraryIds.remove(id);
                                                }
                                              });
                                            },
                                    );
                                  }).toList(),
                                ),
                              ),
                            ),
                ],
              ),
            ),

            const SizedBox(height: 14),

            // Inline Custom Field Section
            OutlinedButton.icon(
              onPressed: () => setState(() => _showCustomFieldForm = !_showCustomFieldForm),
              icon: Icon(_showCustomFieldForm ? Icons.remove : Icons.add),
              label: Text(_showCustomFieldForm ? 'Cancel Custom Field' : '+ Create Custom Field Inline'),
            ),

            if (_showCustomFieldForm) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Colors.indigo.shade50.withOpacity(0.5),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: Colors.indigo.shade200),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Custom Field Definition', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          flex: 3,
                          child: TextField(
                            controller: _customFieldNameCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Field Label *',
                              hintText: 'e.g. Hydraulic Pressure',
                              isDense: true,
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          flex: 2,
                          child: DropdownButtonFormField<String>(
                            value: _customFieldType,
                            decoration: const InputDecoration(
                              labelText: 'Type',
                              isDense: true,
                              border: OutlineInputBorder(),
                            ),
                            items: _fieldTypes.map((t) => DropdownMenuItem(value: t, child: Text(t))).toList(),
                            onChanged: (v) {
                              if (v != null) setState(() => _customFieldType = v);
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          flex: 2,
                          child: TextField(
                            controller: _customFieldUnitCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Unit',
                              hintText: 'PSI, kW, Ltr',
                              isDense: true,
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (_customFieldType == 'dropdown') ...[
                      const SizedBox(height: 8),
                      TextField(
                        controller: _customFieldOptionsCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Dropdown Options (comma-separated)',
                          hintText: 'e.g. Low, Medium, High, Critical',
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ],
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Checkbox(
                          value: _customFieldRequired,
                          onChanged: (v) => setState(() => _customFieldRequired = v ?? false),
                        ),
                        const Text('Mark as Mandatory / Required Field'),
                        const Spacer(),
                        FilledButton(
                          onPressed: _addCustomField,
                          child: const Text('Add Field'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],

            const SizedBox(height: 16),
            const Divider(),
            const SizedBox(height: 8),

            // Configured Category Fields List
            Row(
              children: [
                Text(
                  'Configured Category Fields (${_categoryFields.length})',
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                ),
                const Spacer(),
                TextButton.icon(
                  onPressed: () => setState(() => _showFormPreview = !_showFormPreview),
                  icon: Icon(_showFormPreview ? Icons.visibility_off : Icons.visibility, size: 16),
                  label: Text(_showFormPreview ? 'Hide Form Preview' : 'Preview Asset Form'),
                ),
              ],
            ),
            const SizedBox(height: 8),

            _categoryFields.isEmpty
                ? Container(
                    padding: const EdgeInsets.all(20),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: Colors.amber.shade50,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.amber.shade200),
                    ),
                    child: const Text(
                      'No fields added yet. Select fields from the library above or add a custom field.',
                      style: TextStyle(color: Colors.black87, fontSize: 13),
                    ),
                  )
                : ListView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: _categoryFields.length,
                    itemBuilder: (context, index) {
                      final f = _categoryFields[index];
                      final isReq = f['is_required'] == true;

                      return Card(
                        margin: const EdgeInsets.symmetric(vertical: 4),
                        shape: RoundedRectangleBorder(
                          side: BorderSide(color: Colors.grey.shade300),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: ListTile(
                          dense: true,
                          leading: CircleAvatar(
                            radius: 14,
                            backgroundColor: Colors.indigo.shade100,
                            child: Text('${index + 1}', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                          ),
                          title: Row(
                            children: [
                              Text(f['field_name'] as String, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                              const SizedBox(width: 8),
                              Chip(
                                label: Text(f['field_type'] as String),
                                padding: EdgeInsets.zero,
                                visualDensity: VisualDensity.compact,
                                labelStyle: const TextStyle(fontSize: 10),
                              ),
                              if (f['unit'] != null) ...[
                                const SizedBox(width: 4),
                                Chip(
                                  label: Text(f['unit'] as String),
                                  backgroundColor: Colors.blueGrey.shade100,
                                  padding: EdgeInsets.zero,
                                  visualDensity: VisualDensity.compact,
                                  labelStyle: const TextStyle(fontSize: 10),
                                ),
                              ],
                            ],
                          ),
                          subtitle: Text('Code: ${f['field_code']}'),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(isReq ? 'Required' : 'Optional', style: TextStyle(fontSize: 11, color: isReq ? Colors.red : Colors.grey)),
                                  Switch(
                                    value: isReq,
                                    activeColor: Colors.red,
                                    onChanged: (val) {
                                      setState(() => f['is_required'] = val);
                                    },
                                  ),
                                ],
                              ),
                              IconButton(
                                icon: const Icon(Icons.arrow_upward, size: 18),
                                tooltip: 'Move Up',
                                onPressed: index > 0 ? () => _moveField(index, -1) : null,
                              ),
                              IconButton(
                                icon: const Icon(Icons.arrow_downward, size: 18),
                                tooltip: 'Move Down',
                                onPressed: index < _categoryFields.length - 1 ? () => _moveField(index, 1) : null,
                              ),
                              IconButton(
                                icon: const Icon(Icons.delete_outline, size: 18, color: Colors.red),
                                tooltip: 'Remove Field',
                                onPressed: () => _removeField(index),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),

            // Live Asset Form Preview
            if (_showFormPreview && _categoryFields.isNotEmpty) ...[
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Colors.blueGrey.shade50,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: Colors.blueGrey.shade300),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.preview, size: 20, color: Colors.blueGrey),
                        const SizedBox(width: 8),
                        Text(
                          'Live Dynamic Asset Form Preview (${_nameCtrl.text.isEmpty ? "New Category" : _nameCtrl.text})',
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    ..._categoryFields.map((f) {
                      final name = f['field_name'] as String;
                      final isReq = f['is_required'] == true;
                      final type = f['field_type'] as String;
                      final unit = f['unit'] != null ? ' (${f['unit']})' : '';

                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: TextField(
                          enabled: false,
                          decoration: InputDecoration(
                            labelText: '$name$unit ${isReq ? "*" : "(Optional)"}',
                            hintText: 'Input for $type',
                            isDense: true,
                            border: const OutlineInputBorder(),
                            prefixIcon: Icon(
                              type == 'date'
                                  ? Icons.calendar_today
                                  : type == 'dropdown'
                                      ? Icons.arrow_drop_down_circle
                                      : Icons.edit_note,
                              size: 18,
                            ),
                          ),
                        ),
                      );
                    }),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  // ── STEP 3: Configure Documents ───────────────────────────────────────────
  Widget _buildStep3ConfigureDocuments() {
    return Card(
      elevation: 2,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildSectionHeader('3', 'Configure Documents & Expiry Rules', Icons.policy, Colors.orange.shade800),
            const SizedBox(height: 8),
            const Text(
              'Define statutory certificates, compliance documents, and automated multi-stage expiry monitoring alerts.',
              style: TextStyle(color: Colors.grey, fontSize: 13),
            ),
            const SizedBox(height: 16),

            // Quick-Add Common Compliance Templates
            const Text('Quick-Add Common Documents:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: _commonDocTemplates.map((doc) {
                final name = doc['name'] as String;
                final isAdded = _documentRequirements.any((d) => d['document_name'] == name);

                return ActionChip(
                  avatar: Icon(isAdded ? Icons.check : Icons.add, size: 16, color: isAdded ? Colors.green : Colors.orange.shade800),
                  label: Text(name),
                  labelStyle: TextStyle(fontSize: 11, color: isAdded ? Colors.green.shade800 : Colors.black87),
                  backgroundColor: isAdded ? Colors.green.shade50 : Colors.orange.shade50,
                  onPressed: isAdded ? null : () => _addCommonDoc(doc),
                );
              }).toList(),
            ),

            const SizedBox(height: 16),
            const Divider(),
            const SizedBox(height: 8),

            // Inline Custom Document Builder
            const Text('Add Custom Document Requirement:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  flex: 3,
                  child: TextField(
                    controller: _docNameCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Document Name *',
                      hintText: 'e.g. Factory Emission License',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 2,
                  child: DropdownButtonFormField<int>(
                    value: _docAlertDays,
                    decoration: const InputDecoration(
                      labelText: 'Alert Before',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                    items: const [
                      DropdownMenuItem(value: 15, child: Text('15 Days')),
                      DropdownMenuItem(value: 30, child: Text('30 Days')),
                      DropdownMenuItem(value: 45, child: Text('45 Days')),
                      DropdownMenuItem(value: 60, child: Text('60 Days')),
                      DropdownMenuItem(value: 90, child: Text('90 Days')),
                    ],
                    onChanged: (v) {
                      if (v != null) setState(() => _docAlertDays = v);
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 16,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Checkbox(
                      value: _docRequired,
                      onChanged: (v) => setState(() => _docRequired = v ?? false),
                    ),
                    const Text('Mandatory Document'),
                  ],
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Checkbox(
                      value: _docAllowMultiple,
                      onChanged: (v) => setState(() => _docAllowMultiple = v ?? false),
                    ),
                    const Text('Allow Multiple Files'),
                  ],
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Checkbox(
                      value: _docTrackExpiry,
                      onChanged: (v) => setState(() => _docTrackExpiry = v ?? true),
                    ),
                    const Text('Track Expiry Date'),
                  ],
                ),
                FilledButton.tonalIcon(
                  onPressed: _addCustomDoc,
                  icon: const Icon(Icons.add, size: 16),
                  label: const Text('Add Document Rule'),
                ),
              ],
            ),

            const SizedBox(height: 16),
            const Divider(),
            const SizedBox(height: 8),

            // Configured Document Requirements List
            Text(
              'Configured Document Requirements (${_documentRequirements.length})',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
            ),
            const SizedBox(height: 8),

            _documentRequirements.isEmpty
                ? Container(
                    padding: const EdgeInsets.all(16),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: Colors.grey.shade50,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.grey.shade300),
                    ),
                    child: const Text(
                      'No statutory document requirements configured. Assets in this category can be created without mandatory documents.',
                      style: TextStyle(color: Colors.grey, fontSize: 12),
                    ),
                  )
                : ListView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: _documentRequirements.length,
                    itemBuilder: (context, index) {
                      final d = _documentRequirements[index];
                      final isReq = d['is_required'] == true;
                      final multi = d['allow_multiple'] == true;
                      final expiry = d['track_expiry'] == true;
                      final alertDays = d['lead_days_warning'] ?? 30;

                      return Card(
                        margin: const EdgeInsets.symmetric(vertical: 4),
                        shape: RoundedRectangleBorder(
                          side: BorderSide(color: Colors.grey.shade300),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: ListTile(
                          dense: true,
                          leading: const Icon(Icons.description, color: Colors.orange),
                          title: Text(d['document_name'] as String, style: const TextStyle(fontWeight: FontWeight.bold)),
                          subtitle: Wrap(
                            spacing: 6,
                            children: [
                              Chip(
                                label: Text(isReq ? 'Mandatory' : 'Optional'),
                                backgroundColor: isReq ? Colors.red.shade50 : Colors.grey.shade100,
                                labelStyle: TextStyle(fontSize: 10, color: isReq ? Colors.red : Colors.grey.shade800),
                                visualDensity: VisualDensity.compact,
                                padding: EdgeInsets.zero,
                              ),
                              Chip(
                                label: Text(multi ? 'Multiple Files' : 'Single File'),
                                visualDensity: VisualDensity.compact,
                                padding: EdgeInsets.zero,
                                labelStyle: const TextStyle(fontSize: 10),
                              ),
                              if (expiry)
                                Chip(
                                  label: Text('Alert ${alertDays}d before'),
                                  backgroundColor: Colors.amber.shade100,
                                  visualDensity: VisualDensity.compact,
                                  padding: EdgeInsets.zero,
                                  labelStyle: const TextStyle(fontSize: 10, color: Colors.brown),
                                ),
                            ],
                          ),
                          trailing: IconButton(
                            icon: const Icon(Icons.delete_outline, color: Colors.red, size: 20),
                            onPressed: () => _removeDoc(index),
                          ),
                        ),
                      );
                    },
                  ),
          ],
        ),
      ),
    );
  }

  // ── Header Widget Helper ──────────────────────────────────────────────────
  Widget _buildSectionHeader(String stepNum, String title, IconData icon, Color color) {
    return Row(
      children: [
        CircleAvatar(
          radius: 14,
          backgroundColor: color,
          child: Text(stepNum, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13)),
        ),
        const SizedBox(width: 10),
        Icon(icon, color: color, size: 22),
        const SizedBox(width: 8),
        Text(title, style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: color)),
      ],
    );
  }

  // ── Sticky Bottom Action Bar ──────────────────────────────────────────────
  Widget _buildStickyBottomBar() {
    final catName = _nameCtrl.text.trim();
    final displayName = catName.isEmpty ? 'New Category' : catName;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        boxShadow: [
          BoxShadow(color: Colors.black.withOpacity(0.1), blurRadius: 10, offset: const Offset(0, -3)),
        ],
      ),
      child: SafeArea(
        child: Row(
          children: [
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    displayName,
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${_categoryFields.length} Fields • ${_documentRequirements.length} Document Rules',
                    style: const TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            FilledButton.icon(
              onPressed: _isSaving ? null : _submitUnifiedCategory,
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              icon: _isSaving
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.check_circle),
              label: Text(_isSaving ? 'Creating...' : 'Create Asset Category', style: const TextStyle(fontWeight: FontWeight.bold)),
            ),
          ],
        ),
      ),
    );
  }
}

