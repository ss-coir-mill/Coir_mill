import 'dart:convert';
import 'package:flutter/material.dart';
import '../../services/asset_config_service.dart';

/// Single Full-Page Asset Category Creation & Editing Workflow
/// Seamlessly integrates:
/// 1. Category Details
/// 2. Asset Dynamic Fields (Default Library + Custom Fields)
/// 3. Asset Document Compliance Rules
/// 4. Integrated Maintenance Configuration (Fields, Document Requirements & Form Preview)
class AssetCategoryCreateScreen extends StatefulWidget {
  final Map<String, dynamic>? categoryToEdit;
  const AssetCategoryCreateScreen({super.key, this.categoryToEdit});

  @override
  State<AssetCategoryCreateScreen> createState() => _AssetCategoryCreateScreenState();
}

class _AssetCategoryCreateScreenState extends State<AssetCategoryCreateScreen> {
  final _formKey = GlobalKey<FormState>();
  final AssetConfigService _configService = AssetConfigService();

  bool _isSaving = false;
  bool _isLoadingData = true;

  bool get _isEditMode => widget.categoryToEdit != null;

  // ── Step 1: Category Details ──────────────────────────────────────────────
  final TextEditingController _nameCtrl = TextEditingController();
  final TextEditingController _codeCtrl = TextEditingController();
  final TextEditingController _descCtrl = TextEditingController();
  String _selectedCategoryGroup = 'Machinery';
  String _selectedIcon = 'precision_manufacturing';

  final List<String> _categoryGroups = [
    'Agriculture & Coconut Plantation',
    'Factory & Manufacturing Machinery',
    'Logistics & Transport Vehicles',
    'Electrical & Power Equipment',
    'Electronics, IT & Surveillance',
    'Material Handling & Storage Equipment',
    'Pipelines, Pumps & Utility Networks',
    'Real Estate, Land & Facilities',
    'Safety, Fire & Security Equipment',
    'Water, Waste & Environmental Equipment',
    'Furniture, Tools & Yard Equipment',
    'Laboratory & Quality Control Equipment',
    'Common Asset Fields',
    'Machinery',
    'Vehicle',
    'Electrical',
    'Electronic',
    'Agriculture',
    'Furniture',
    'Building',
    'General',
  ];


  // ── Standard Core Configuration Fields ────────────────────────────────────
  final List<Map<String, dynamic>> _standardCoreFields = [
    {
      'field_code': 'asset_code',
      'field_name': 'Asset Code / Registration No',
      'description': 'Unique asset identifier or vehicle registration number',
      'field_type': 'text',
      'is_required': true,
    },
    {
      'field_code': 'name',
      'field_name': 'Asset Name / Title',
      'description': 'Primary name, model title, or equipment designation',
      'field_type': 'text',
      'is_required': true,
    },
    {
      'field_code': 'model',
      'field_name': 'Model / Make',
      'description': 'Manufacturer name, machine make, or brand model',
      'field_type': 'text',
      'is_required': false,
    },
    {
      'field_code': 'serial_number',
      'field_name': 'Serial / Engine No',
      'description': 'Chassis number, engine number, or equipment serial',
      'field_type': 'text',
      'is_required': false,
    },
    {
      'field_code': 'location',
      'field_name': 'Physical Location / Shed',
      'description': 'Physical installation location, mill floor, or department shed',
      'field_type': 'text',
      'is_required': false,
    },
    {
      'field_code': 'status',
      'field_name': 'Lifecycle Status',
      'description': 'Operational status (Active, Maintenance, Breakdown, etc.)',
      'field_type': 'dropdown',
      'is_required': true,
    },
    {
      'field_code': 'purchase_date',
      'field_name': 'Purchase / Acquisition Date',
      'description': 'Acquisition, commissioning, or purchase invoice date',
      'field_type': 'date',
      'is_required': false,
    },
    {
      'field_code': 'purchase_cost',
      'field_name': 'Purchase Cost',
      'description': 'Original purchase invoice cost or capitalization amount',
      'field_type': 'currency',
      'unit': '₹',
      'is_required': false,
    },
    {
      'field_code': 'salvage_value',
      'field_name': 'Salvage / Scrap Value',
      'description': 'Estimated residual or scrap recovery value',
      'field_type': 'currency',
      'unit': '₹',
      'is_required': false,
    },
    {
      'field_code': 'assigned_to_id',
      'field_name': 'Assigned Custodian / Operator',
      'description': 'Employee or technician assigned as custodian',
      'field_type': 'employee_lookup',
      'is_required': false,
    },
    {
      'field_code': 'notes',
      'field_name': 'Notes / Remarks',
      'description': 'Special handling instructions, remarks, or observations',
      'field_type': 'textarea',
      'is_required': false,
    },
  ];

  final List<Map<String, dynamic>> _selectedCoreFields = [];

  void _toggleStandardCoreField(Map<String, dynamic> sf) {
    final code = sf['field_code'] as String;
    setState(() {
      if (_selectedCoreFields.any((f) => f['field_code'] == code)) {
        _selectedCoreFields.removeWhere((f) => f['field_code'] == code);
      } else {
        _selectedCoreFields.add(Map<String, dynamic>.from(sf));
      }
    });
  }

  void _removeCoreField(int index) {
    if (index >= 0 && index < _selectedCoreFields.length) {
      setState(() {
        _selectedCoreFields.removeAt(index);
      });
    }
  }

  Widget _buildSubSectionHeader({required IconData icon, required String title, required String subtitle}) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 20, color: Colors.teal.shade800),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
              const SizedBox(height: 2),
              Text(subtitle, style: TextStyle(color: Colors.grey.shade600, fontSize: 11)),
            ],
          ),
        ),
      ],
    );
  }

  String _mapGroupToLibraryCategory(String group) {
    final g = group.toLowerCase().trim();
    if (g.contains('agri') || g.contains('coconut')) return 'Agriculture & Coconut Plantation';
    if (g.contains('machin') || g.contains('factory')) return 'Factory & Manufacturing Machinery';
    if (g.contains('vehic') || g.contains('transport') || g.contains('logistics')) return 'Logistics & Transport Vehicles';
    if (g.contains('electr') && !g.contains('electron')) return 'Electrical & Power Equipment';
    if (g.contains('electron') || g.contains('it') || g.contains('surveil')) return 'Electronics, IT & Surveillance';
    if (g.contains('material') || g.contains('storage')) return 'Material Handling & Storage Equipment';
    if (g.contains('pipe') || g.contains('pump') || g.contains('util')) return 'Pipelines, Pumps & Utility Networks';
    if (g.contains('real') || g.contains('land') || g.contains('build') || g.contains('facil')) return 'Real Estate, Land & Facilities';
    if (g.contains('safe') || g.contains('fire') || g.contains('secur')) return 'Safety, Fire & Security Equipment';
    if (g.contains('water') || g.contains('waste') || g.contains('environ')) return 'Water, Waste & Environmental Equipment';
    if (g.contains('furn') || g.contains('tool') || g.contains('yard')) return 'Furniture, Tools & Yard Equipment';
    if (g.contains('lab') || g.contains('qual')) return 'Laboratory & Quality Control Equipment';
    return 'Common Asset Fields';
  }

  void _onCategoryGroupChanged(String newGroup) {
    setState(() {
      _selectedCategoryGroup = newGroup;
      final mapped = _mapGroupToLibraryCategory(newGroup);
      _selectedLibraryCategory = mapped;
    });
  }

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

  // ── Step 2: Asset Fields ──────────────────────────────────────────────────
  List<Map<String, dynamic>> _libraryFields = [];
  String _librarySearch = '';
  final Set<int> _selectedLibraryIds = {};
  bool _isLibraryLoading = false;
  String? _libraryError;
  String _selectedLibraryCategory = 'All';

  List<String> get _availableLibraryCategories {
    final cats = _libraryFields
        .map((f) => (f['category'] ?? 'General Information').toString().trim())
        .where((c) => c.isNotEmpty)
        .toSet()
        .toList();
    cats.sort();
    return ['All', ...cats];
  }

  final List<Map<String, dynamic>> _categoryFields = [];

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


  // ── Step 3: Asset Document Requirements ────────────────────────────────────
  final List<Map<String, dynamic>> _docRequirements = [];

  bool _showCustomDocForm = false;
  final TextEditingController _customDocNameCtrl = TextEditingController();
  final TextEditingController _customDocDescCtrl = TextEditingController();
  bool _customDocRequired = false;
  bool _customDocMultiple = false;
  bool _customDocTrackExpiry = true;
  int _customDocCriticalDays = 7;
  int _customDocWarningDays = 30;

  final List<Map<String, dynamic>> _standardDocs = [
    {'name': 'RC / Registration Certificate', 'code': 'rc_certificate', 'track_expiry': true, 'crit': 7, 'warn': 30},
    {'name': 'Comprehensive Insurance Policy', 'code': 'insurance_policy', 'track_expiry': true, 'crit': 7, 'warn': 30},
    {'name': 'Fitness Certificate (FC)', 'code': 'fitness_cert', 'track_expiry': true, 'crit': 7, 'warn': 30},
    {'name': 'Pollution Under Control (PUC)', 'code': 'puc_certificate', 'track_expiry': true, 'crit': 7, 'warn': 30},
    {'name': 'Tax Token / Receipt', 'code': 'tax_receipt', 'track_expiry': true, 'crit': 7, 'warn': 30},
    {'name': 'Purchase Invoice', 'code': 'purchase_invoice', 'track_expiry': false, 'crit': 7, 'warn': 30},
    {'name': 'Warranty Card / Guarantee Card', 'code': 'warranty_card', 'track_expiry': true, 'crit': 15, 'warn': 45},
    {'name': 'Calibration Certificate', 'code': 'calibration_cert', 'track_expiry': true, 'crit': 15, 'warn': 45},
    {'name': 'Safety & CEIG Inspection Certificate', 'code': 'safety_certificate', 'track_expiry': true, 'crit': 15, 'warn': 45},
    {'name': 'Factory Layout & DTCP Approval', 'code': 'dtcp_approval', 'track_expiry': false, 'crit': 7, 'warn': 30},
  ];

  // ── Step 4: Maintenance Configuration ──────────────────────────────────────
  bool _isMaintenanceEnabled = true;

  final List<Map<String, dynamic>> _standardMaintenanceFields = [
    {
      'field_name': 'Maintenance Type',
      'field_code': 'maintenance_type',
      'field_type': 'dropdown',
      'options_json': jsonEncode(['Periodic Service', 'Breakdown Repair', 'Preventive Maintenance', 'Safety Inspection', 'Overhaul']),
      'is_required': true,
      'unit': null,
    },
    {
      'field_name': 'Maintenance Date',
      'field_code': 'maintenance_date',
      'field_type': 'date',
      'options_json': null,
      'is_required': true,
      'unit': null,
    },
    {
      'field_name': 'Service Center / Workshop',
      'field_code': 'service_center',
      'field_type': 'text',
      'options_json': null,
      'is_required': false,
      'unit': null,
    },
    {
      'field_name': 'Technician Name',
      'field_code': 'technician_name',
      'field_type': 'text',
      'options_json': null,
      'is_required': false,
      'unit': null,
    },
    {
      'field_name': 'Meter Reading / Operating Hours',
      'field_code': 'meter_reading',
      'field_type': 'number',
      'options_json': null,
      'is_required': false,
      'unit': 'km / hrs',
    },
    {
      'field_name': 'Labour Cost',
      'field_code': 'labour_cost',
      'field_type': 'currency',
      'options_json': null,
      'is_required': false,
      'unit': '₹',
    },
    {
      'field_name': 'Parts Cost',
      'field_code': 'parts_cost',
      'field_type': 'currency',
      'options_json': null,
      'is_required': false,
      'unit': '₹',
    },
    {
      'field_name': 'Next Service Date',
      'field_code': 'next_service_date',
      'field_type': 'date',
      'options_json': null,
      'is_required': false,
      'unit': null,
    },
    {
      'field_name': 'Work Order Number',
      'field_code': 'work_order_number',
      'field_type': 'text',
      'options_json': null,
      'is_required': false,
      'unit': null,
    },
    {
      'field_name': 'Maintenance Remarks / Findings',
      'field_code': 'maintenance_remarks',
      'field_type': 'textarea',
      'options_json': null,
      'is_required': false,
      'unit': null,
    },
  ];

  final List<Map<String, dynamic>> _maintenanceFields = [];

  bool _showCustomMaintFieldForm = false;
  final TextEditingController _customMaintFieldNameCtrl = TextEditingController();
  final TextEditingController _customMaintFieldUnitCtrl = TextEditingController();
  final TextEditingController _customMaintFieldOptionsCtrl = TextEditingController();
  String _customMaintFieldType = 'text';
  bool _customMaintFieldRequired = false;

  final List<Map<String, dynamic>> _standardMaintenanceDocs = [
    {'name': 'Service Inspection Report', 'code': 'service_report', 'required': true, 'multiple': true, 'track_expiry': false},
    {'name': 'Maintenance Invoice / Workshop Bill', 'code': 'maint_invoice', 'required': false, 'multiple': true, 'track_expiry': false},
    {'name': 'Repair Estimate / Quotation', 'code': 'repair_estimate', 'required': false, 'multiple': true, 'track_expiry': false},
    {'name': 'Inspection Certificate', 'code': 'inspection_certificate', 'required': false, 'multiple': false, 'track_expiry': true},
    {'name': 'Warranty Document', 'code': 'warranty_doc', 'required': false, 'multiple': false, 'track_expiry': true},
    {'name': 'Parts Replacement Report', 'code': 'parts_replacement_report', 'required': false, 'multiple': true, 'track_expiry': false},
  ];

  final List<Map<String, dynamic>> _maintenanceDocRequirements = [];

  bool _showCustomMaintDocForm = false;
  final TextEditingController _customMaintDocNameCtrl = TextEditingController();
  final TextEditingController _customMaintDocDescCtrl = TextEditingController();
  bool _customMaintDocRequired = false;
  bool _customMaintDocMultiple = true;
  bool _customMaintDocTrackExpiry = false;


  @override
  void initState() {
    super.initState();
    // Synchronously preload all existing values from widget.categoryToEdit
    if (widget.categoryToEdit != null) {
      final cat = widget.categoryToEdit!;
      _nameCtrl.text = cat['name']?.toString() ?? '';
      _codeCtrl.text = cat['code']?.toString() ?? '';
      _descCtrl.text = cat['description']?.toString() ?? '';
      _selectedCategoryGroup = cat['category']?.toString() ?? 'Machinery';
      _selectedIcon = cat['icon']?.toString() ?? 'precision_manufacturing';
      _isMaintenanceEnabled = cat['is_maintenance_enabled'] == true || cat['is_maintenance_enabled'] == 1;
      _selectedLibraryCategory = _mapGroupToLibraryCategory(_selectedCategoryGroup);

      final dynamic rawCore = cat['core_fields'];
      if (rawCore is List && rawCore.isNotEmpty) {
        _selectedCoreFields.clear();
        for (final item in rawCore) {
          if (item is Map) _selectedCoreFields.add(Map<String, dynamic>.from(item));
        }
      } else if (cat['show_core_specifications'] == false) {
        _selectedCoreFields.clear();
      } else {
        _selectedCoreFields.addAll(_standardCoreFields.map((f) => Map<String, dynamic>.from(f)));
      }
    } else {
      _selectedLibraryCategory = _mapGroupToLibraryCategory(_selectedCategoryGroup);
      _selectedCoreFields.addAll(_standardCoreFields.map((f) => Map<String, dynamic>.from(f)));
    }
    _loadInitialData();
  }

  Future<void> _loadFieldLibrary() async {
    setState(() {
      _isLibraryLoading = true;
      _libraryError = null;
    });
    try {
      final library = await _configService.getLookupLibrary();
      if (!mounted) return;
      setState(() {
        _libraryFields = library;
        _isLibraryLoading = false;
        if (library.isEmpty) {
          _libraryError = 'No fields found in Central Field Library.';
        }
      });
    } catch (e) {
      debugPrint('[AssetCategoryCreateScreen] Error loading library: $e');
      if (!mounted) return;
      setState(() {
        _isLibraryLoading = false;
        _libraryError = 'Failed to load library suggestions: $e';
      });
    }
  }

  Future<void> _loadInitialData() async {
    setState(() => _isLoadingData = true);
    _loadFieldLibrary();
    try {

      if (_isEditMode) {
        final catId = int.tryParse(widget.categoryToEdit!['id']?.toString() ?? '') ?? 0;
        if (catId > 0) {
          Map<String, dynamic>? fullConfig;
          try {
            fullConfig = await _configService.getCategoryFullConfig(catId);
          } catch (e) {
            debugPrint('[AssetCategoryCreateScreen] getCategoryFullConfig error: $e');
          }

          if (fullConfig != null) {
            final cat = fullConfig['category'] ?? widget.categoryToEdit!;
            _nameCtrl.text = cat['name']?.toString() ?? _nameCtrl.text;
            _codeCtrl.text = cat['code']?.toString() ?? _codeCtrl.text;
            _descCtrl.text = cat['description']?.toString() ?? _descCtrl.text;
            _selectedCategoryGroup = cat['category']?.toString() ?? _selectedCategoryGroup;
            _selectedIcon = cat['icon']?.toString() ?? _selectedIcon;
            _isMaintenanceEnabled = cat['is_maintenance_enabled'] == true || cat['is_maintenance_enabled'] == 1;
            _selectedLibraryCategory = _mapGroupToLibraryCategory(_selectedCategoryGroup);

            final dynamic rawCore = fullConfig['core_fields'] ?? cat['core_fields'];
            if (rawCore is List && rawCore.isNotEmpty) {
              _selectedCoreFields.clear();
              for (final item in rawCore) {
                if (item is Map) _selectedCoreFields.add(Map<String, dynamic>.from(item));
              }
            } else if (cat['show_core_specifications'] == false) {
              _selectedCoreFields.clear();
            } else if (_selectedCoreFields.isEmpty) {
              _selectedCoreFields.addAll(_standardCoreFields.map((f) => Map<String, dynamic>.from(f)));
            }

            _categoryFields.clear();
            _selectedLibraryIds.clear();
            final assetFields = (fullConfig['asset_fields'] as List?) ?? [];
            for (final f in assetFields) {
              _categoryFields.add(Map<String, dynamic>.from(f));
              if (f['lookup_field_id'] != null) {
                _selectedLibraryIds.add((f['lookup_field_id'] as num).toInt());
              }
            }

            _docRequirements.clear();
            final assetDocs = (fullConfig['asset_document_requirements'] as List?) ?? [];
            for (final d in assetDocs) {
              _docRequirements.add(Map<String, dynamic>.from(d));
            }

            _maintenanceFields.clear();
            final maintFields = (fullConfig['maintenance_fields'] as List?) ?? [];
            for (final mf in maintFields) {
              _maintenanceFields.add(Map<String, dynamic>.from(mf));
            }

            _maintenanceDocRequirements.clear();
            final maintDocs = (fullConfig['maintenance_document_requirements'] as List?) ?? [];
            for (final md in maintDocs) {
              _maintenanceDocRequirements.add(Map<String, dynamic>.from(md));
            }
          } else {
            // Fallback: load form schema and maintenance config directly
            try {
              final schema = await _configService.getFormSchema(catId);
              if (schema != null) {
                _categoryFields.clear();
                _selectedLibraryIds.clear();
                final unsectioned = (schema['unsectioned_fields'] as List?) ?? [];
                for (final f in unsectioned) {
                  _categoryFields.add(Map<String, dynamic>.from(f));
                  if (f['lookup_field_id'] != null) {
                    _selectedLibraryIds.add((f['lookup_field_id'] as num).toInt());
                  }
                }
                final docs = (schema['document_requirements'] as List?) ?? [];
                _docRequirements.clear();
                for (final d in docs) {
                  _docRequirements.add(Map<String, dynamic>.from(d));
                }
              }
              final maintCfg = await _configService.getCategoryMaintenanceConfig(catId);
              if (maintCfg != null) {
                _isMaintenanceEnabled = maintCfg['is_maintenance_enabled'] != false;
                _maintenanceFields.clear();
                for (final mf in (maintCfg['fields'] as List? ?? [])) {
                  _maintenanceFields.add(Map<String, dynamic>.from(mf));
                }
                _maintenanceDocRequirements.clear();
                for (final md in (maintCfg['document_requirements'] as List? ?? [])) {
                  _maintenanceDocRequirements.add(Map<String, dynamic>.from(md));
                }
              }
            } catch (fallbackErr) {
              debugPrint('[AssetCategoryCreateScreen] Fallback schema loading error: $fallbackErr');
            }
          }
        }
      } else {
        // Default initial maintenance fields for new category
        if (_maintenanceFields.isEmpty) {
          for (final mf in _standardMaintenanceFields.take(6)) {
            _maintenanceFields.add(Map<String, dynamic>.from(mf));
          }
        }
        if (_maintenanceDocRequirements.isEmpty) {
          _maintenanceDocRequirements.add({
            'document_name': 'Service Inspection Report',
            'document_code': 'service_report',
            'description': 'Work order and inspection report',
            'is_required': true,
            'allow_multiple': true,
            'track_expiry': false,
            'lead_days_critical': 7,
            'lead_days_warning': 30,
          });
        }
      }
    } catch (e) {
      debugPrint('[AssetCategoryCreateScreen] Error loading initial data: $e');
    } finally {
      if (mounted) setState(() => _isLoadingData = false);
    }
  }

  // ── Asset Field Helpers ───────────────────────────────────────────────────
  void _toggleLibraryField(Map<String, dynamic> libField) {
    final id = libField['id'] as int;
    setState(() {
      if (_selectedLibraryIds.contains(id)) {
        _selectedLibraryIds.remove(id);
        _categoryFields.removeWhere((f) => f['lookup_field_id'] == id);
      } else {
        _selectedLibraryIds.add(id);
        _categoryFields.add({
          'lookup_field_id': id,
          'field_name': libField['display_label'] ?? libField['field_name'],
          'field_code': libField['field_code'],
          'field_type': libField['data_type'] ?? 'text',
          'unit': libField['unit'],
          'options_json': libField['options_json'],
          'is_required': libField['is_required_by_default'] ?? false,
          'sort_order': _categoryFields.length,
          'source': 'library',
          'library_category': libField['category'],
        });
      }
    });
  }

  void _addCustomField() {
    final name = _customFieldNameCtrl.text.trim();
    if (name.isEmpty) return;

    final code = name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_').replaceAll(RegExp(r'^_+|_+$'), '');

    String? optionsJson;
    if (_customFieldType == 'dropdown') {
      final opts = _customFieldOptionsCtrl.text.split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
      optionsJson = jsonEncode(opts);
    }

    setState(() {
      _categoryFields.add({
        'lookup_field_id': null,
        'field_name': name,
        'field_code': code,
        'field_type': _customFieldType,
        'unit': _customFieldUnitCtrl.text.trim().isNotEmpty ? _customFieldUnitCtrl.text.trim() : null,
        'options_json': optionsJson,
        'is_required': _customFieldRequired,
        'sort_order': _categoryFields.length,
        'source': 'custom',
      });
      _customFieldNameCtrl.clear();
      _customFieldUnitCtrl.clear();
      _customFieldOptionsCtrl.clear();
      _customFieldType = 'text';
      _customFieldRequired = false;
      _showCustomFieldForm = false;
    });
  }

  // ── Asset Doc Helpers ─────────────────────────────────────────────────────
  void _addStandardDoc(Map<String, dynamic> doc) {
    final code = doc['code'] as String;
    if (_docRequirements.any((d) => d['document_code'] == code)) return;

    setState(() {
      _docRequirements.add({
        'document_name': doc['name'],
        'document_code': code,
        'description': 'Mandatory compliance requirement for ${_nameCtrl.text.trim().isNotEmpty ? _nameCtrl.text.trim() : "asset"}',
        'is_required': false,
        'allow_multiple': false,
        'track_expiry': doc['track_expiry'] as bool,
        'lead_days_critical': doc['crit'] as int,
        'lead_days_warning': doc['warn'] as int,
        'sort_order': _docRequirements.length,
      });
    });
  }

  void _addCustomDoc() {
    final name = _customDocNameCtrl.text.trim();
    if (name.isEmpty) return;

    final code = name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_').replaceAll(RegExp(r'^_+|_+$'), '');

    setState(() {
      _docRequirements.add({
        'document_name': name,
        'document_code': code,
        'description': _customDocDescCtrl.text.trim(),
        'is_required': _customDocRequired,
        'allow_multiple': _customDocMultiple,
        'track_expiry': _customDocTrackExpiry,
        'lead_days_critical': _customDocCriticalDays,
        'lead_days_warning': _customDocWarningDays,
        'sort_order': _docRequirements.length,
      });
      _customDocNameCtrl.clear();
      _customDocDescCtrl.clear();
      _customDocRequired = false;
      _customDocMultiple = false;
      _customDocTrackExpiry = true;
      _showCustomDocForm = false;
    });
  }

  // ── Maintenance Field Helpers ─────────────────────────────────────────────
  void _toggleStandardMaintField(Map<String, dynamic> sf) {
    final code = sf['field_code'] as String;
    setState(() {
      if (_maintenanceFields.any((f) => f['field_code'] == code)) {
        _maintenanceFields.removeWhere((f) => f['field_code'] == code);
      } else {
        _maintenanceFields.add(Map<String, dynamic>.from(sf));
      }
    });
  }

  void _addCustomMaintField() {
    final name = _customMaintFieldNameCtrl.text.trim();
    if (name.isEmpty) return;

    final code = name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_').replaceAll(RegExp(r'^_+|_+$'), '');

    String? optionsJson;
    if (_customMaintFieldType == 'dropdown') {
      final opts = _customMaintFieldOptionsCtrl.text.split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
      optionsJson = jsonEncode(opts);
    }

    setState(() {
      _maintenanceFields.add({
        'field_name': name,
        'field_code': code,
        'field_type': _customMaintFieldType,
        'unit': _customMaintFieldUnitCtrl.text.trim().isNotEmpty ? _customMaintFieldUnitCtrl.text.trim() : null,
        'options_json': optionsJson,
        'is_required': _customMaintFieldRequired,
        'sort_order': _maintenanceFields.length,
        'source': 'custom',
      });
      _customMaintFieldNameCtrl.clear();
      _customMaintFieldUnitCtrl.clear();
      _customMaintFieldOptionsCtrl.clear();
      _customMaintFieldType = 'text';
      _customMaintFieldRequired = false;
      _showCustomMaintFieldForm = false;
    });
  }

  void _addStandardMaintDoc(Map<String, dynamic> doc) {
    final code = doc['code'] as String;
    if (_maintenanceDocRequirements.any((d) => d['document_code'] == code)) return;

    setState(() {
      _maintenanceDocRequirements.add({
        'document_name': doc['name'],
        'document_code': code,
        'description': 'Maintenance document for ${_nameCtrl.text.trim()}',
        'is_required': doc['required'] as bool,
        'allow_multiple': doc['multiple'] as bool,
        'track_expiry': doc['track_expiry'] as bool,
        'lead_days_critical': 7,
        'lead_days_warning': 30,
        'sort_order': _maintenanceDocRequirements.length,
      });
    });
  }

  void _addCustomMaintDoc() {
    final name = _customMaintDocNameCtrl.text.trim();
    if (name.isEmpty) return;

    final code = name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_').replaceAll(RegExp(r'^_+|_+$'), '');

    setState(() {
      _maintenanceDocRequirements.add({
        'document_name': name,
        'document_code': code,
        'description': _customMaintDocDescCtrl.text.trim(),
        'is_required': _customMaintDocRequired,
        'allow_multiple': _customMaintDocMultiple,
        'track_expiry': _customMaintDocTrackExpiry,
        'lead_days_critical': 7,
        'lead_days_warning': 30,
        'sort_order': _maintenanceDocRequirements.length,
      });
      _customMaintDocNameCtrl.clear();
      _customMaintDocDescCtrl.clear();
      _customMaintDocRequired = false;
      _customMaintDocMultiple = true;
      _customMaintDocTrackExpiry = false;
      _showCustomMaintDocForm = false;
    });
  }

  // ── Unified Submit ────────────────────────────────────────────────────────
  Future<void> _handleSaveCategory() async {
    if (!_formKey.currentState!.validate()) return;

    final name = _nameCtrl.text.trim();
    final code = _codeCtrl.text.trim();
    final desc = _descCtrl.text.trim();

    if (_categoryFields.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please select or configure at least one dynamic asset field.'),
          backgroundColor: Colors.orange,
        ),
      );
      return;
    }

    setState(() => _isSaving = true);

    try {
      final payload = {
        'name': name,
        'code': code.isNotEmpty ? code : null,
        'category': _selectedCategoryGroup,
        'icon': _selectedIcon,
        'description': desc.isNotEmpty ? desc : null,
        'scope': 'organization',
        'show_core_specifications': _selectedCoreFields.isNotEmpty,
        'core_fields': _selectedCoreFields.map((cf) => {
          'field_name': cf['field_name'],
          'field_code': cf['field_code'],
          'field_type': cf['field_type'],
          'unit': cf['unit'],
          'is_required': cf['is_required'] ?? false,
          'description': cf['description'],
          'sort_order': cf['sort_order'] ?? 0,
        }).toList(),
        'fields': _categoryFields.map((f) => {
          'lookup_field_id': f['lookup_field_id'],
          'field_name': f['field_name'],
          'field_code': f['field_code'],
          'field_type': f['field_type'],
          'unit': f['unit'],
          'is_required': f['is_required'] ?? false,
          'options_json': f['options_json'],
          'sort_order': f['sort_order'] ?? 0,
        }).toList(),
        'document_requirements': _docRequirements.map((d) => {
          'document_name': d['document_name'],
          'document_code': d['document_code'],
          'description': d['description'],
          'is_required': d['is_required'] ?? false,
          'allow_multiple': d['allow_multiple'] ?? false,
          'track_expiry': d['track_expiry'] ?? true,
          'lead_days_critical': d['lead_days_critical'] ?? 7,
          'lead_days_warning': d['lead_days_warning'] ?? 30,
          'lead_days_upcoming': 60,
          'sort_order': d['sort_order'] ?? 0,
        }).toList(),
        'is_maintenance_enabled': _isMaintenanceEnabled,
        'maintenance_fields': _isMaintenanceEnabled
            ? _maintenanceFields.map((mf) => {
                'lookup_field_id': mf['lookup_field_id'],
                'field_name': mf['field_name'],
                'field_code': mf['field_code'],
                'field_type': mf['field_type'],
                'unit': mf['unit'],
                'is_required': mf['is_required'] ?? false,
                'options_json': mf['options_json'],
                'sort_order': mf['sort_order'] ?? 0,
              }).toList()
            : [],
        'maintenance_document_requirements': _isMaintenanceEnabled
            ? _maintenanceDocRequirements.map((md) => {
                'document_name': md['document_name'],
                'document_code': md['document_code'],
                'description': md['description'],
                'is_required': md['is_required'] ?? false,
                'allow_multiple': md['allow_multiple'] ?? true,
                'track_expiry': md['track_expiry'] ?? false,
                'lead_days_critical': md['lead_days_critical'] ?? 7,
                'lead_days_warning': md['lead_days_warning'] ?? 30,
                'lead_days_upcoming': 60,
                'sort_order': md['sort_order'] ?? 0,
              }).toList()
            : [],
      };

      Map<String, dynamic>? result;
      if (_isEditMode) {
        final catId = widget.categoryToEdit!['id'] as int;
        result = await _configService.updateUnifiedAssetCategory(catId, payload);
      } else {
        result = await _configService.createUnifiedAssetCategory(payload);
      }

      if (!mounted) return;
      setState(() => _isSaving = false);

      if (result != null) {
        final action = _isEditMode ? 'updated to V${result['current_version']}' : 'created successfully with V1 snapshot';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Asset Category "$name" $action!'),
            backgroundColor: Colors.green,
          ),
        );
        Navigator.pop(context, true);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSaving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Save failed: $e'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }


  @override
  Widget build(BuildContext context) {
    if (_isLoadingData) {
      return Scaffold(
        appBar: AppBar(title: Text(_isEditMode ? 'Edit Asset Category' : 'Create Asset Category')),
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(_isEditMode ? 'Edit Asset Category' : 'Create Asset Category'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: Colors.teal.shade700),
              onPressed: _isSaving ? null : _handleSaveCategory,
              icon: _isSaving
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.check, size: 18),
              label: Text(_isSaving ? 'Saving...' : (_isEditMode ? 'Publish New Version' : 'Save Category')),
            ),
          ),
        ],
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            // Header Banner
            Card(
              color: Colors.teal.shade50,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    Icon(Icons.layers, size: 32, color: Colors.teal.shade700),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _isEditMode ? 'Unified Category Editor & Versioning' : 'Unified Asset Category Builder',
                            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: Colors.teal.shade900),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Configure Category Metadata, Dynamic Asset Fields, Statutory Document Rules, and Category Maintenance on this single page.',
                            style: TextStyle(fontSize: 12, color: Colors.teal.shade800),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 24),

            // ── STEP 1: CATEGORY DETAILS ─────────────────────────────────────
            _buildSectionHeader('1', 'Category Details', 'Core category naming, classification, and organization scope'),
            Card(
              elevation: 1,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final isNarrow = constraints.maxWidth < 600;
                        if (isNarrow) {
                          return Column(
                            children: [
                              TextFormField(
                                controller: _nameCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'Category Name *',
                                  hintText: 'e.g. Heavy Earth Movers, Weighbridge Systems',
                                  border: OutlineInputBorder(),
                                ),
                                validator: (v) => v == null || v.trim().isEmpty ? 'Category name is required' : null,
                              ),
                              const SizedBox(height: 14),
                              TextFormField(
                                controller: _codeCtrl,
                                readOnly: _isEditMode,
                                decoration: InputDecoration(
                                  labelText: _isEditMode ? 'Category Code (Locked)' : 'Category Code (Optional)',
                                  hintText: 'e.g. EARTH_MOVERS',
                                  border: const OutlineInputBorder(),
                                ),
                              ),
                            ],
                          );
                        }
                        return Row(
                          children: [
                            Expanded(
                              flex: 3,
                              child: TextFormField(
                                controller: _nameCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'Category Name *',
                                  hintText: 'e.g. Heavy Earth Movers, Weighbridge Systems',
                                  border: OutlineInputBorder(),
                                ),
                                validator: (v) => v == null || v.trim().isEmpty ? 'Category name is required' : null,
                              ),
                            ),
                            const SizedBox(width: 16),
                            Expanded(
                              flex: 2,
                              child: TextFormField(
                                controller: _codeCtrl,
                                readOnly: _isEditMode,
                                decoration: InputDecoration(
                                  labelText: _isEditMode ? 'Category Code (Locked)' : 'Category Code (Optional)',
                                  hintText: 'e.g. EARTH_MOVERS',
                                  border: const OutlineInputBorder(),
                                ),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 16),

                    LayoutBuilder(
                      builder: (context, constraints) {
                        final isNarrow = constraints.maxWidth < 600;
                        final orgScopeWidget = Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          decoration: BoxDecoration(
                            color: Colors.indigo.shade50,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: Colors.indigo.shade200),
                          ),
                          child: Row(
                            children: [
                              Icon(Icons.business, color: Colors.indigo.shade700, size: 24),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text('Organization Scope', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.indigo.shade900)),
                                    const Text('Standardized across all companies in SS Coir Mill', style: TextStyle(fontSize: 11, color: Colors.black54)),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        );

                        if (isNarrow) {
                          return Column(
                            children: [
                              DropdownButtonFormField<String>(
                                value: _selectedCategoryGroup,
                                isExpanded: true,
                                decoration: const InputDecoration(
                                  labelText: 'Industry Group *',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                  contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                                ),
                                items: _categoryGroups.map((g) => DropdownMenuItem(value: g, child: Text(g, overflow: TextOverflow.ellipsis, maxLines: 1))).toList(),
                                onChanged: (v) {
                                  if (v != null) _onCategoryGroupChanged(v);
                                },
                              ),
                              const SizedBox(height: 14),
                              orgScopeWidget,
                            ],
                          );
                        }
                        return Row(
                          children: [
                            Expanded(
                              child: DropdownButtonFormField<String>(
                                value: _selectedCategoryGroup,
                                isExpanded: true,
                                decoration: const InputDecoration(
                                  labelText: 'Industry Group *',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                  contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                                ),
                                items: _categoryGroups.map((g) => DropdownMenuItem(value: g, child: Text(g, overflow: TextOverflow.ellipsis, maxLines: 1))).toList(),
                                onChanged: (v) {
                                  if (v != null) _onCategoryGroupChanged(v);
                                },
                              ),
                            ),
                            const SizedBox(width: 16),
                            Expanded(child: orgScopeWidget),
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 16),

                    const Text('Category Icon:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: _availableIcons.map((item) {
                        final isSel = item['name'] == _selectedIcon;
                        return ChoiceChip(
                          avatar: Icon(item['icon'] as IconData, size: 16, color: isSel ? Colors.white : Colors.black87),
                          label: Text(item['label'] as String),
                          selected: isSel,
                          selectedColor: Colors.teal.shade700,
                          labelStyle: TextStyle(color: isSel ? Colors.white : Colors.black87),
                          onSelected: (_) => setState(() => _selectedIcon = item['name'] as String),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 16),

                    TextFormField(
                      controller: _descCtrl,
                      maxLines: 2,
                      decoration: const InputDecoration(
                        labelText: 'Description (Optional)',
                        hintText: 'Purpose, technical scope, and equipment profile for this category...',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 28),

            // ── STEP 2: ASSET FIELDS ─────────────────────────────────────────
            _buildSectionHeader('2', 'Asset Form Fields', 'Select reusable fields from the Central Library or add custom attributes'),
            Card(
              elevation: 1,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // ── Subsection 2.1: Core Configuration Fields ────────────────────────
                    _buildSubSectionHeader(
                      icon: Icons.view_headline,
                      title: '2.1 Core Configuration Fields',
                      subtitle: 'Select standard asset identity & registry fields to include in the registration form',
                    ),
                    const SizedBox(height: 10),
                    const Text('Quick Add / Toggle Standard Core Fields:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: _standardCoreFields.map((sf) {
                        final isAdded = _selectedCoreFields.any((f) => f['field_code'] == sf['field_code']);
                        return FilterChip(
                          label: Text(sf['field_name'] as String),
                          selected: isAdded,
                          selectedColor: Colors.indigo.shade100,
                          visualDensity: VisualDensity.compact,
                          onSelected: (_) => _toggleStandardCoreField(sf),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Configured Core Fields (${_selectedCoreFields.length})',
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                    ),
                    const SizedBox(height: 8),
                    if (_selectedCoreFields.isEmpty)
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(color: Colors.grey.shade100, borderRadius: BorderRadius.circular(8)),
                        child: const Center(
                          child: Text(
                            'No core fields selected. Standard specifications will be bypassed during registration.',
                            style: TextStyle(color: Colors.grey),
                          ),
                        ),
                      )
                    else
                      ..._selectedCoreFields.asMap().entries.map((entry) {
                        final idx = entry.key;
                        final cf = entry.value;
                        return Card(
                          margin: const EdgeInsets.only(bottom: 6),
                          child: ListTile(
                            dense: true,
                            leading: CircleAvatar(
                              radius: 12,
                              backgroundColor: Colors.indigo.shade50,
                              child: Text('${idx + 1}', style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.indigo.shade800)),
                            ),
                            title: Row(
                              children: [
                                Expanded(child: Text(cf['field_name'] ?? '', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13))),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: Colors.indigo.shade50,
                                    borderRadius: BorderRadius.circular(4),
                                    border: Border.all(color: Colors.indigo.shade200),
                                  ),
                                  child: Text('Core Field', style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.indigo.shade800)),
                                ),
                              ],
                            ),
                            subtitle: Text('Code: ${cf['field_code']} • Type: ${cf['field_type']}${cf['unit'] != null ? ' (${cf['unit']})' : ''} • ${cf['description'] ?? ''}'),
                            trailing: IconButton(
                              icon: const Icon(Icons.delete_outline, size: 18, color: Colors.red),
                              tooltip: 'Remove Field',
                              onPressed: () => _removeCoreField(idx),
                            ),
                          ),
                        );
                      }),
                    const Divider(height: 32),

                    // ── Subsection 2.2: Central Field Library Suggestions ─────────────────
                    _buildSubSectionHeader(
                      icon: Icons.hub_outlined,
                      title: '2.2 Central Field Library Suggestions',
                      subtitle: 'Select industry-specific attribute fields filtered for $_selectedCategoryGroup',
                    ),
                    const SizedBox(height: 12),

                    // Active Industry Group Suggestions Indicator
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      margin: const EdgeInsets.only(bottom: 14),
                      decoration: BoxDecoration(
                        color: Colors.teal.shade50,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: Colors.teal.shade200),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.hub_outlined, size: 18, color: Colors.teal.shade800),
                          const SizedBox(width: 8),
                          Expanded(
                            child: RichText(
                              text: TextSpan(
                                style: const TextStyle(fontSize: 12, color: Colors.black87),
                                children: [
                                  const TextSpan(text: 'Current Category Industry: '),
                                  TextSpan(
                                    text: _selectedCategoryGroup,
                                    style: TextStyle(fontWeight: FontWeight.bold, color: Colors.teal.shade900),
                                  ),
                                  TextSpan(
                                    text: ' (Showing ${_mapGroupToLibraryCategory(_selectedCategoryGroup)} suggestions)',
                                    style: TextStyle(fontSize: 11, color: Colors.teal.shade700),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    // Library Selector Header
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        Text(
                          'Central Field Library (${_libraryFields.length} Reusable Suggestions)',
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                        ),
                        OutlinedButton.icon(
                          icon: Icon(_showCustomFieldForm ? Icons.close : Icons.add, size: 16),
                          label: Text(_showCustomFieldForm ? 'Cancel Custom Field' : 'Add Custom Field'),
                          onPressed: () => setState(() => _showCustomFieldForm = !_showCustomFieldForm),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),

                    // Custom Field Form
                    if (_showCustomFieldForm) ...[
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: Colors.amber.shade50,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.amber.shade300),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('Add Custom Asset Field:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                            const SizedBox(height: 10),
                            LayoutBuilder(
                              builder: (context, constraints) {
                                final isNarrow = constraints.maxWidth < 550;
                                if (isNarrow) {
                                  return Column(
                                    children: [
                                      TextField(
                                        controller: _customFieldNameCtrl,
                                        decoration: const InputDecoration(labelText: 'Field Label *', isDense: true, border: OutlineInputBorder()),
                                      ),
                                      const SizedBox(height: 10),
                                      Row(
                                        children: [
                                          Expanded(
                                            child: DropdownButtonFormField<String>(
                                              value: _customFieldType,
                                              decoration: const InputDecoration(labelText: 'Type', isDense: true, border: OutlineInputBorder()),
                                              items: _fieldTypes.map((t) => DropdownMenuItem(value: t, child: Text(t))).toList(),
                                              onChanged: (v) {
                                                if (v != null) setState(() => _customFieldType = v);
                                              },
                                            ),
                                          ),
                                          const SizedBox(width: 10),
                                          Expanded(
                                            child: TextField(
                                              controller: _customFieldUnitCtrl,
                                              decoration: const InputDecoration(labelText: 'Unit (e.g. HP, kg)', isDense: true, border: OutlineInputBorder()),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  );
                                }
                                return Row(
                                  children: [
                                    Expanded(
                                      flex: 3,
                                      child: TextField(
                                        controller: _customFieldNameCtrl,
                                        decoration: const InputDecoration(labelText: 'Field Label *', isDense: true, border: OutlineInputBorder()),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      flex: 2,
                                      child: DropdownButtonFormField<String>(
                                        value: _customFieldType,
                                        decoration: const InputDecoration(labelText: 'Type', isDense: true, border: OutlineInputBorder()),
                                        items: _fieldTypes.map((t) => DropdownMenuItem(value: t, child: Text(t))).toList(),
                                        onChanged: (v) {
                                          if (v != null) setState(() => _customFieldType = v);
                                        },
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      flex: 2,
                                      child: TextField(
                                        controller: _customFieldUnitCtrl,
                                        decoration: const InputDecoration(labelText: 'Unit (e.g. HP, kg)', isDense: true, border: OutlineInputBorder()),
                                      ),
                                    ),
                                  ],
                                );
                              },
                            ),
                            if (_customFieldType == 'dropdown') ...[
                              const SizedBox(height: 10),
                              TextField(
                                controller: _customFieldOptionsCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'Dropdown Options (comma separated)',
                                  hintText: 'Option 1, Option 2, Option 3',
                                  isDense: true,
                                  border: OutlineInputBorder(),
                                ),
                              ),
                            ],
                            const SizedBox(height: 10),
                            Wrap(
                              alignment: WrapAlignment.spaceBetween,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Checkbox(
                                      value: _customFieldRequired,
                                      onChanged: (v) => setState(() => _customFieldRequired = v ?? false),
                                    ),
                                    const Text('Required Field', style: TextStyle(fontSize: 13)),
                                  ],
                                ),
                                FilledButton(
                                  onPressed: _addCustomField,
                                  child: const Text('Add Field to Category'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                    ],

                    // Central Field Library State: Loading / Error / Content
                    if (_isLibraryLoading)
                      Container(
                        padding: const EdgeInsets.all(20),
                        decoration: BoxDecoration(
                          color: Colors.grey.shade50,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.grey.shade300),
                        ),
                        child: const Center(
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
                              SizedBox(width: 12),
                              Text('Loading Central Field Library suggestions...', style: TextStyle(fontSize: 13, color: Colors.black87)),
                            ],
                          ),
                        ),
                      )
                    else if (_libraryError != null || _libraryFields.isEmpty)
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Colors.amber.shade50,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.amber.shade300),
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.warning_amber_rounded, color: Colors.amber.shade800, size: 24),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    _libraryError ?? 'No library fields loaded.',
                                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.brown.shade900),
                                  ),
                                  const Text('Tap retry to reload suggestions from the backend.', style: TextStyle(fontSize: 11, color: Colors.black54)),
                                ],
                              ),
                            ),
                            FilledButton.tonalIcon(
                              onPressed: _loadFieldLibrary,
                              icon: const Icon(Icons.refresh, size: 16),
                              label: const Text('Retry'),
                            ),
                          ],
                        ),
                      )
                    else ...[
                      // Search and Industrial Category Filter
                      LayoutBuilder(
                        builder: (context, constraints) {
                          final isNarrow = constraints.maxWidth < 600;
                          final categoryDropdown = DropdownButtonFormField<String>(
                            value: _availableLibraryCategories.contains(_selectedLibraryCategory) ? _selectedLibraryCategory : 'All',
                            decoration: InputDecoration(
                              labelText: 'Industrial Group Filter',
                              isDense: true,
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                              contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                            ),
                            items: _availableLibraryCategories.map((cat) {
                              final count = cat == 'All'
                                  ? _libraryFields.length
                                  : _libraryFields.where((f) => (f['category'] ?? '') == cat).length;
                              return DropdownMenuItem(
                                value: cat,
                                child: Text('$cat ($count)', style: const TextStyle(fontSize: 12), overflow: TextOverflow.ellipsis),
                              );
                            }).toList(),
                            onChanged: (v) {
                              if (v != null) setState(() => _selectedLibraryCategory = v);
                            },
                          );

                          final searchField = TextField(
                            decoration: InputDecoration(
                              hintText: 'Search default library fields (name, label, code)...',
                              prefixIcon: const Icon(Icons.search, size: 20),
                              suffixIcon: _librarySearch.isNotEmpty
                                  ? IconButton(
                                      icon: const Icon(Icons.clear, size: 16),
                                      onPressed: () => setState(() => _librarySearch = ''),
                                    )
                                  : null,
                              isDense: true,
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            ),
                            onChanged: (v) => setState(() => _librarySearch = v.trim().toLowerCase()),
                          );

                          if (isNarrow) {
                            return Column(
                              children: [
                                categoryDropdown,
                                const SizedBox(height: 8),
                                searchField,
                              ],
                            );
                          }
                          return Row(
                            children: [
                              Expanded(flex: 3, child: categoryDropdown),
                              const SizedBox(width: 10),
                              Expanded(flex: 4, child: searchField),
                            ],
                          );
                        },
                      ),
                      const SizedBox(height: 8),

                      // Quick Selection Toolbar
                      Builder(builder: (context) {
                        final filtered = _libraryFields.where((f) {
                          final cat = (f['category'] ?? '').toString();
                          if (_selectedLibraryCategory != 'All' && cat != _selectedLibraryCategory) {
                            return false;
                          }
                          if (_librarySearch.isNotEmpty) {
                            final name = (f['field_name'] ?? '').toString().toLowerCase();
                            final label = (f['display_label'] ?? '').toString().toLowerCase();
                            final code = (f['field_code'] ?? '').toString().toLowerCase();
                            final desc = (f['description'] ?? '').toString().toLowerCase();
                            final c = cat.toLowerCase();
                            return name.contains(_librarySearch) ||
                                label.contains(_librarySearch) ||
                                code.contains(_librarySearch) ||
                                desc.contains(_librarySearch) ||
                                c.contains(_librarySearch);
                          }
                          return true;
                        }).toList();

                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              alignment: WrapAlignment.spaceBetween,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              spacing: 8,
                              children: [
                                Text(
                                  'Showing ${filtered.length} of ${_libraryFields.length} reusable fields (${_selectedLibraryIds.length} added to category)',
                                  style: TextStyle(fontSize: 12, color: Colors.grey.shade700, fontWeight: FontWeight.w500),
                                ),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    TextButton(
                                      onPressed: filtered.isEmpty
                                          ? null
                                          : () {
                                              setState(() {
                                                for (final f in filtered) {
                                                  final id = f['id'] as int;
                                                  if (!_selectedLibraryIds.contains(id)) {
                                                    _selectedLibraryIds.add(id);
                                                    _categoryFields.add({
                                                      'lookup_field_id': id,
                                                      'field_name': f['display_label'] ?? f['field_name'],
                                                      'field_code': f['field_code'],
                                                      'field_type': f['data_type'] ?? 'text',
                                                      'unit': f['unit'],
                                                      'options_json': f['options_json'],
                                                      'is_required': f['is_required_by_default'] ?? false,
                                                      'sort_order': _categoryFields.length,
                                                      'source': 'library',
                                                    });
                                                  }
                                                }
                                              });
                                            },
                                      child: const Text('Select All', style: TextStyle(fontSize: 11)),
                                    ),
                                    TextButton(
                                      onPressed: filtered.isEmpty
                                          ? null
                                          : () {
                                              setState(() {
                                                for (final f in filtered) {
                                                  final id = f['id'] as int;
                                                  _selectedLibraryIds.remove(id);
                                                  _categoryFields.removeWhere((cf) => cf['lookup_field_id'] == id);
                                                }
                                              });
                                            },
                                      child: const Text('Deselect All', style: TextStyle(fontSize: 11)),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),

                            // Library Chips Scrollable Area with Category Grouping
                            Container(
                              constraints: const BoxConstraints(maxHeight: 220),
                              decoration: BoxDecoration(
                                border: Border.all(color: Colors.grey.shade300),
                                borderRadius: BorderRadius.circular(8),
                                color: Colors.grey.shade50,
                              ),
                              child: filtered.isEmpty
                                  ? const Center(
                                      child: Padding(
                                        padding: EdgeInsets.all(16),
                                        child: Text('No fields match the selected filter/search.', style: TextStyle(color: Colors.black54, fontSize: 12)),
                                      ),
                                    )
                                  : ListView(
                                      padding: const EdgeInsets.all(8),
                                      children: [
                                        Wrap(
                                          spacing: 8,
                                          runSpacing: 6,
                                          children: filtered.map((lf) {
                                            final id = lf['id'] as int;
                                            final isSel = _selectedLibraryIds.contains(id);
                                            final label = lf['display_label'] ?? lf['field_name'];
                                            final type = lf['data_type'] ?? 'text';
                                            final unit = lf['unit'] != null ? ' (${lf['unit']})' : '';
                                            return Tooltip(
                                              message: lf['description'] ?? '$label • $type$unit',
                                              child: FilterChip(
                                                avatar: Icon(
                                                  isSel ? Icons.check_circle : Icons.add_circle_outline,
                                                  size: 15,
                                                  color: isSel ? Colors.teal.shade800 : Colors.teal.shade600,
                                                ),
                                                label: Text('$label ($type$unit)'),
                                                selected: isSel,
                                                selectedColor: Colors.teal.shade100,
                                                checkmarkColor: Colors.teal.shade800,
                                                labelStyle: TextStyle(
                                                  fontSize: 12,
                                                  fontWeight: isSel ? FontWeight.bold : FontWeight.normal,
                                                  color: isSel ? Colors.teal.shade900 : Colors.black87,
                                                ),
                                                visualDensity: VisualDensity.compact,
                                                onSelected: (_) => _toggleLibraryField(lf),
                                              ),
                                            );
                                          }).toList(),
                                        ),
                                      ],
                                    ),
                            ),
                          ],
                        );
                      }),
                    ],
                    const SizedBox(height: 16),

                    const Divider(height: 32),

                    // ── Subsection 2.4: Configured Dynamic Category Fields ──────────────
                    _buildSubSectionHeader(
                      icon: Icons.list_alt,
                      title: '2.4 Configured Dynamic Category Fields',
                      subtitle: 'All dynamic attributes selected from library or added custom (${_categoryFields.length})',
                    ),
                    const SizedBox(height: 12),
                    const SizedBox(height: 8),

                    if (_categoryFields.isEmpty)
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(color: Colors.grey.shade100, borderRadius: BorderRadius.circular(8)),
                        child: const Center(
                          child: Text('No fields added yet. Select fields from the library above or add custom fields.', style: TextStyle(color: Colors.grey)),
                        ),
                      )
                    else
                      ..._categoryFields.asMap().entries.map((entry) {
                        final idx = entry.key;
                        final f = entry.value;
                        return Card(
                          margin: const EdgeInsets.only(bottom: 6),
                          child: ListTile(
                            dense: true,
                            leading: CircleAvatar(
                              radius: 12,
                              backgroundColor: Colors.teal.shade50,
                              child: Text('${idx + 1}', style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold)),
                            ),
                            title: Row(
                              children: [
                                Expanded(child: Text(f['field_name'] ?? '', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13))),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: (f['source'] == 'custom' || f['lookup_field_id'] == null) ? Colors.amber.shade100 : Colors.teal.shade50,
                                    borderRadius: BorderRadius.circular(4),
                                    border: Border.all(color: (f['source'] == 'custom' || f['lookup_field_id'] == null) ? Colors.amber.shade400 : Colors.teal.shade300),
                                  ),
                                  child: Text(
                                    (f['source'] == 'custom' || f['lookup_field_id'] == null) ? 'Custom Field' : 'Central Library',
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.bold,
                                      color: (f['source'] == 'custom' || f['lookup_field_id'] == null) ? Colors.amber.shade900 : Colors.teal.shade800,
                                    ),
                                  ),
                                ),
                                if (f['library_category'] != null &&
                                    f['library_category'] != 'Common Asset Fields' &&
                                    f['library_category'] != _mapGroupToLibraryCategory(_selectedCategoryGroup))
                                  Container(
                                    margin: const EdgeInsets.only(left: 6),
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: Colors.purple.shade50,
                                      borderRadius: BorderRadius.circular(4),
                                      border: Border.all(color: Colors.purple.shade300),
                                    ),
                                    child: Text(
                                      'From ${f['library_category']}',
                                      style: TextStyle(
                                        fontSize: 9,
                                        fontWeight: FontWeight.bold,
                                        color: Colors.purple.shade800,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                            subtitle: Text('Code: ${f['field_code']} • Type: ${f['field_type']}${f['unit'] != null ? ' (${f['unit']})' : ''}'),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Checkbox(
                                  value: f['is_required'] ?? false,
                                  visualDensity: VisualDensity.compact,
                                  onChanged: (v) => setState(() => f['is_required'] = v ?? false),
                                ),
                                const Text('Req', style: TextStyle(fontSize: 11)),
                                IconButton(
                                  icon: const Icon(Icons.delete_outline, size: 18, color: Colors.red),
                                  onPressed: () {
                                    setState(() {
                                      if (f['lookup_field_id'] != null) {
                                        _selectedLibraryIds.remove(f['lookup_field_id']);
                                      }
                                      _categoryFields.removeAt(idx);
                                    });
                                  },
                                ),
                              ],
                            ),
                          ),
                        );
                      }),


                  ],
                ),
              ),
            ),
            const SizedBox(height: 28),

            // ── STEP 3: ASSET DOCUMENT REQUIREMENTS ──────────────────────────
            _buildSectionHeader('3', 'Asset Document Requirements', 'Configure mandatory and statutory compliance certificates'),
            Card(
              elevation: 1,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Quick Add Standard Documents:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: _standardDocs.map((doc) {
                        final isAdded = _docRequirements.any((d) => d['document_code'] == doc['code']);
                        return ActionChip(
                          avatar: Icon(isAdded ? Icons.check : Icons.add, size: 16, color: isAdded ? Colors.green : Colors.teal),
                          label: Text(doc['name'] as String),
                          onPressed: isAdded ? null : () => _addStandardDoc(doc),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 14),

                    // Add Custom Doc Form
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        Text('Category Document Rules (${_docRequirements.length})', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                        OutlinedButton.icon(
                          icon: Icon(_showCustomDocForm ? Icons.close : Icons.add, size: 16),
                          label: Text(_showCustomDocForm ? 'Cancel Custom Doc' : 'Add Custom Document'),
                          onPressed: () => setState(() => _showCustomDocForm = !_showCustomDocForm),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),

                    if (_showCustomDocForm) ...[
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: Colors.amber.shade50,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.amber.shade300),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('Custom Document Rule:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                            const SizedBox(height: 10),
                            TextField(
                              controller: _customDocNameCtrl,
                              decoration: const InputDecoration(labelText: 'Document Name *', isDense: true, border: OutlineInputBorder()),
                            ),
                            const SizedBox(height: 10),
                            TextField(
                              controller: _customDocDescCtrl,
                              decoration: const InputDecoration(labelText: 'Description / Instructions', isDense: true, border: OutlineInputBorder()),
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
                                      value: _customDocRequired,
                                      onChanged: (v) => setState(() => _customDocRequired = v ?? false),
                                    ),
                                    const Text('Mandatory Document', style: TextStyle(fontSize: 13)),
                                  ],
                                ),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Checkbox(
                                      value: _customDocMultiple,
                                      onChanged: (v) => setState(() => _customDocMultiple = v ?? false),
                                    ),
                                    const Text('Allow Multiple Uploads', style: TextStyle(fontSize: 13)),
                                  ],
                                ),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Checkbox(
                                      value: _customDocTrackExpiry,
                                      onChanged: (v) => setState(() => _customDocTrackExpiry = v ?? false),
                                    ),
                                    const Text('Track Expiry Alerts', style: TextStyle(fontSize: 13)),
                                  ],
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Align(
                              alignment: Alignment.centerRight,
                              child: FilledButton(
                                onPressed: _addCustomDoc,
                                child: const Text('Add Document Rule'),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                    ],

                    if (_docRequirements.isEmpty)
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(color: Colors.grey.shade100, borderRadius: BorderRadius.circular(8)),
                        child: const Center(
                          child: Text('No document rules configured yet. Quick add from above or create custom rules.', style: TextStyle(color: Colors.grey)),
                        ),
                      )
                    else
                      ..._docRequirements.asMap().entries.map((entry) {
                        final idx = entry.key;
                        final d = entry.value;
                        return Card(
                          margin: const EdgeInsets.only(bottom: 6),
                          child: ListTile(
                            dense: true,
                            leading: const Icon(Icons.description_outlined, color: Colors.blue, size: 20),
                            title: Text(d['document_name'] ?? '', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                            subtitle: Text('Code: ${d['document_code']} • Track Expiry: ${d['track_expiry'] == true ? "Yes" : "No"}'),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Row(
                                  children: [
                                    Checkbox(
                                      value: d['is_required'] ?? false,
                                      visualDensity: VisualDensity.compact,
                                      onChanged: (v) => setState(() => d['is_required'] = v ?? false),
                                    ),
                                    const Text('Mandatory', style: TextStyle(fontSize: 11)),
                                  ],
                                ),
                                IconButton(
                                  icon: const Icon(Icons.delete_outline, size: 18, color: Colors.red),
                                  onPressed: () => setState(() => _docRequirements.removeAt(idx)),
                                ),
                              ],
                            ),
                          ),
                        );
                      }),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 28),

            // ── STEP 4: MAINTENANCE CONFIGURATION ────────────────────────────
            _buildSectionHeader('4', 'Integrated Maintenance Configuration', 'Category-driven maintenance fields, service logs, and maintenance document rules'),
            Card(
              elevation: 1,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Enable Toggle
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Enable Maintenance Configuration', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                      subtitle: const Text('When enabled, assets in this category will use dynamic category-specific maintenance fields and document requirements.'),
                      value: _isMaintenanceEnabled,
                      activeColor: Colors.teal.shade700,
                      onChanged: (v) => setState(() => _isMaintenanceEnabled = v),
                    ),

                    if (_isMaintenanceEnabled) ...[
                      const Divider(height: 24),

                      // Maintenance Fields Header & Quick Selector
                      const Text('Quick Add Standard Maintenance Fields:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: _standardMaintenanceFields.map((sf) {
                          final isAdded = _maintenanceFields.any((f) => f['field_code'] == sf['field_code']);
                          return FilterChip(
                            label: Text(sf['field_name'] as String),
                            selected: isAdded,
                            selectedColor: Colors.orange.shade100,
                            visualDensity: VisualDensity.compact,
                            onSelected: (_) => _toggleStandardMaintField(sf),
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 14),

                      // Custom Maintenance Field Form Toggle
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          Text('Configured Maintenance Fields (${_maintenanceFields.length})', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                          OutlinedButton.icon(
                            icon: Icon(_showCustomMaintFieldForm ? Icons.close : Icons.add, size: 16),
                            label: Text(_showCustomMaintFieldForm ? 'Cancel Custom' : 'Add Custom Field'),
                            onPressed: () => setState(() => _showCustomMaintFieldForm = !_showCustomMaintFieldForm),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),

                      if (_showCustomMaintFieldForm) ...[
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: Colors.amber.shade50,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: Colors.amber.shade300),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('Add Custom Maintenance Field:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                              const SizedBox(height: 10),
                              LayoutBuilder(
                                builder: (context, constraints) {
                                  final isNarrow = constraints.maxWidth < 550;
                                  if (isNarrow) {
                                    return Column(
                                      children: [
                                        TextField(
                                          controller: _customMaintFieldNameCtrl,
                                          decoration: const InputDecoration(labelText: 'Field Label *', isDense: true, border: OutlineInputBorder()),
                                        ),
                                        const SizedBox(height: 10),
                                        Row(
                                          children: [
                                            Expanded(
                                              child: DropdownButtonFormField<String>(
                                                value: _customMaintFieldType,
                                                decoration: const InputDecoration(labelText: 'Type', isDense: true, border: OutlineInputBorder()),
                                                items: _fieldTypes.map((t) => DropdownMenuItem(value: t, child: Text(t))).toList(),
                                                onChanged: (v) {
                                                  if (v != null) setState(() => _customMaintFieldType = v);
                                                },
                                              ),
                                            ),
                                            const SizedBox(width: 10),
                                            Expanded(
                                              child: TextField(
                                                controller: _customMaintFieldUnitCtrl,
                                                decoration: const InputDecoration(labelText: 'Unit (e.g. Ltr, Bar)', isDense: true, border: OutlineInputBorder()),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ],
                                    );
                                  }
                                  return Row(
                                    children: [
                                      Expanded(
                                        flex: 3,
                                        child: TextField(
                                          controller: _customMaintFieldNameCtrl,
                                          decoration: const InputDecoration(labelText: 'Field Label *', isDense: true, border: OutlineInputBorder()),
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        flex: 2,
                                        child: DropdownButtonFormField<String>(
                                          value: _customMaintFieldType,
                                          decoration: const InputDecoration(labelText: 'Type', isDense: true, border: OutlineInputBorder()),
                                          items: _fieldTypes.map((t) => DropdownMenuItem(value: t, child: Text(t))).toList(),
                                          onChanged: (v) {
                                            if (v != null) setState(() => _customMaintFieldType = v);
                                          },
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        flex: 2,
                                        child: TextField(
                                          controller: _customMaintFieldUnitCtrl,
                                          decoration: const InputDecoration(labelText: 'Unit (e.g. Ltr, Bar)', isDense: true, border: OutlineInputBorder()),
                                        ),
                                      ),
                                    ],
                                  );
                                },
                              ),
                              if (_customMaintFieldType == 'dropdown') ...[
                                const SizedBox(height: 10),
                                TextField(
                                  controller: _customMaintFieldOptionsCtrl,
                                  decoration: const InputDecoration(
                                    labelText: 'Dropdown Options (comma separated)',
                                    hintText: 'Option 1, Option 2',
                                    isDense: true,
                                    border: OutlineInputBorder(),
                                  ),
                                ),
                              ],
                              const SizedBox(height: 10),
                              Wrap(
                                alignment: WrapAlignment.spaceBetween,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Checkbox(
                                        value: _customMaintFieldRequired,
                                        onChanged: (v) => setState(() => _customMaintFieldRequired = v ?? false),
                                      ),
                                      const Text('Required Field', style: TextStyle(fontSize: 13)),
                                    ],
                                  ),
                                  FilledButton(
                                    onPressed: _addCustomMaintField,
                                    child: const Text('Add Maintenance Field'),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),
                      ],

                      // Configured Maintenance Fields List
                      if (_maintenanceFields.isEmpty)
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(color: Colors.grey.shade100, borderRadius: BorderRadius.circular(8)),
                          child: const Center(
                            child: Text('No maintenance fields configured. Use quick add above or add custom fields.', style: TextStyle(color: Colors.grey)),
                          ),
                        )
                      else
                        ..._maintenanceFields.asMap().entries.map((entry) {
                          final idx = entry.key;
                          final mf = entry.value;
                          return Card(
                            margin: const EdgeInsets.only(bottom: 6),
                            child: ListTile(
                              dense: true,
                              leading: CircleAvatar(
                                radius: 12,
                                backgroundColor: Colors.orange.shade50,
                                child: Text('${idx + 1}', style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.orange.shade800)),
                              ),
                              title: Text(mf['field_name'] ?? '', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                              subtitle: Text('Code: ${mf['field_code']} • Type: ${mf['field_type']}${mf['unit'] != null ? ' (${mf['unit']})' : ''}'),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Row(
                                    children: [
                                      Checkbox(
                                        value: mf['is_required'] ?? false,
                                        visualDensity: VisualDensity.compact,
                                        onChanged: (v) => setState(() => mf['is_required'] = v ?? false),
                                      ),
                                      const Text('Required', style: TextStyle(fontSize: 11)),
                                    ],
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.delete_outline, size: 18, color: Colors.red),
                                    onPressed: () => setState(() => _maintenanceFields.removeAt(idx)),
                                  ),
                                ],
                              ),
                            ),
                          );
                        }),
                      const SizedBox(height: 20),

                      // Maintenance Documents Header & Quick Selector
                      const Text('Quick Add Maintenance Document Requirements:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: _standardMaintenanceDocs.map((doc) {
                          final isAdded = _maintenanceDocRequirements.any((d) => d['document_code'] == doc['code']);
                          return ActionChip(
                            avatar: Icon(isAdded ? Icons.check : Icons.add, size: 16, color: isAdded ? Colors.green : Colors.teal),
                            label: Text(doc['name'] as String),
                            onPressed: isAdded ? null : () => _addStandardMaintDoc(doc),
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 14),

                      // Maintenance Document Requirements List
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          Text('Maintenance Document Requirements (${_maintenanceDocRequirements.length})', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                          OutlinedButton.icon(
                            icon: Icon(_showCustomMaintDocForm ? Icons.close : Icons.add, size: 16),
                            label: Text(_showCustomMaintDocForm ? 'Cancel Custom' : 'Add Custom Doc'),
                            onPressed: () => setState(() => _showCustomMaintDocForm = !_showCustomMaintDocForm),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),

                      if (_showCustomMaintDocForm) ...[
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: Colors.amber.shade50,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: Colors.amber.shade300),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('Custom Maintenance Document Rule:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                              const SizedBox(height: 10),
                              TextField(
                                controller: _customMaintDocNameCtrl,
                                decoration: const InputDecoration(labelText: 'Document Name *', isDense: true, border: OutlineInputBorder()),
                              ),
                              const SizedBox(height: 10),
                              TextField(
                                controller: _customMaintDocDescCtrl,
                                decoration: const InputDecoration(labelText: 'Description', isDense: true, border: OutlineInputBorder()),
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
                                        value: _customMaintDocRequired,
                                        onChanged: (v) => setState(() => _customMaintDocRequired = v ?? false),
                                      ),
                                      const Text('Mandatory Document', style: TextStyle(fontSize: 13)),
                                    ],
                                  ),
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Checkbox(
                                        value: _customMaintDocMultiple,
                                        onChanged: (v) => setState(() => _customMaintDocMultiple = v ?? false),
                                      ),
                                      const Text('Multiple Uploads', style: TextStyle(fontSize: 13)),
                                    ],
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Align(
                                alignment: Alignment.centerRight,
                                child: FilledButton(
                                  onPressed: _addCustomMaintDoc,
                                  child: const Text('Add Maintenance Doc'),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),
                      ],

                      if (_maintenanceDocRequirements.isEmpty)
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(color: Colors.grey.shade100, borderRadius: BorderRadius.circular(8)),
                          child: const Center(
                            child: Text('No maintenance documents configured. Quick add from above or add custom.', style: TextStyle(color: Colors.grey)),
                          ),
                        )
                      else
                        ..._maintenanceDocRequirements.asMap().entries.map((entry) {
                          final idx = entry.key;
                          final md = entry.value;
                          return Card(
                            margin: const EdgeInsets.only(bottom: 6),
                            child: ListTile(
                              dense: true,
                              leading: const Icon(Icons.receipt_long, color: Colors.teal, size: 20),
                              title: Text(md['document_name'] ?? '', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                              subtitle: Text('Code: ${md['document_code']} • Multiple: ${md['allow_multiple'] == true ? "Yes" : "No"}'),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Row(
                                    children: [
                                      Checkbox(
                                        value: md['is_required'] ?? false,
                                        visualDensity: VisualDensity.compact,
                                        onChanged: (v) => setState(() => md['is_required'] = v ?? false),
                                      ),
                                      const Text('Mandatory', style: TextStyle(fontSize: 11)),
                                    ],
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.delete_outline, size: 18, color: Colors.red),
                                    onPressed: () => setState(() => _maintenanceDocRequirements.removeAt(idx)),
                                  ),
                                ],
                              ),
                            ),
                          );
                        }),


                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 32),

            // Bottom Save Button
            SizedBox(
              height: 50,
              child: FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: Colors.teal.shade700),
                onPressed: _isSaving ? null : _handleSaveCategory,
                icon: _isSaving
                    ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.check_circle_outline),
                label: Text(
                  _isSaving
                      ? 'Saving Category & Workflows...'
                      : (_isEditMode ? 'Save & Publish Category Version' : 'Save Complete Asset Category'),
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
              ),
            ),
            const SizedBox(height: 40),
          ],
        ),
      ),
    );
  }

  Widget _buildSectionHeader(String number, String title, String subtitle) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: 14,
            backgroundColor: Colors.teal.shade700,
            child: Text(number, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                Text(subtitle, style: TextStyle(color: Colors.grey.shade600, fontSize: 12)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
