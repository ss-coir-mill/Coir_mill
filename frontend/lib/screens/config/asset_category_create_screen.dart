import 'dart:convert';
import 'package:flutter/material.dart';
import '../../services/asset_config_service.dart';
import '../../widgets/app_standard_dropdown.dart';
import '../../widgets/form_validation_helper.dart';

/// Single Full-Page Asset Category Creation & Editing Workflow
/// Seamlessly integrates:
/// 1. Category Details
/// 2. Asset Dynamic Fields (Default Library + Custom Fields)
/// 3. Asset Document Compliance Rules
/// 4. Integrated Maintenance Configuration (Fields, Document Requirements & Form Preview)
class AssetCategoryCreateScreen extends StatefulWidget {
  final Map<String, dynamic>? categoryToEdit;
  final AssetConfigService? configService;
  const AssetCategoryCreateScreen({super.key, this.categoryToEdit, this.configService});

  @override
  State<AssetCategoryCreateScreen> createState() => _AssetCategoryCreateScreenState();
}

class _AssetCategoryCreateScreenState extends State<AssetCategoryCreateScreen> {
  final _coordinator = FormValidationCoordinator();
  late final AssetConfigService _configService = widget.configService ?? AssetConfigService();

  bool _isSaving = false;
  bool _isLoadingData = true;
  bool _isSystemAdmin = false;
  Set<String> _protectedFieldCodes = {'asset_code', 'name'};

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
      'field_name': 'Asset Purchase Cost',
      'description': 'Original acquisition price used for Asset Valuation & TCO (NOT maintenance expense)',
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

  final List<Map<String, dynamic>> _dynamicCoreFields = [];
  bool _saveCustomFieldToLibrary = false;

  List<Map<String, dynamic>> get _effectiveCoreFields =>
      _dynamicCoreFields.isNotEmpty ? _dynamicCoreFields : _standardCoreFields;

  final List<Map<String, dynamic>> _selectedCoreFields = [];

  void _toggleStandardCoreField(Map<String, dynamic> sf) {
    final code = (sf['field_code'] ?? sf['code'] ?? '').toString().toLowerCase();
    final isLocked = _protectedFieldCodes.contains(code) || sf['is_locked'] == true || sf['is_admin_protected'] == true;
    if (isLocked) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Row(
            children: const [
              Icon(Icons.lock, color: Colors.white, size: 16),
              SizedBox(width: 8),
              Expanded(child: Text('Admin Protected: This default core field is mandatory and cannot be removed.')),
            ],
          ),
          backgroundColor: Colors.amber.shade900,
          duration: const Duration(seconds: 3),
        ),
      );
      return;
    }
    setState(() {
      if (_selectedCoreFields.any((f) => (f['field_code'] ?? f['code'] ?? '').toString().toLowerCase() == code)) {
        _selectedCoreFields.removeWhere((f) => (f['field_code'] ?? f['code'] ?? '').toString().toLowerCase() == code);
      } else {
        if (_categoryFields.any((f) => (f['field_code'] ?? f['code'] ?? '').toString().toLowerCase() == code)) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Field code "$code" is already present in category fields.'),
              backgroundColor: Colors.orange.shade800,
            ),
          );
          return;
        }
        final copy = Map<String, dynamic>.from(sf);
        copy['field_code'] = (sf['field_code'] ?? sf['code'] ?? '').toString();
        copy['field_name'] = (sf['field_name'] ?? sf['display_label'] ?? sf['name'] ?? '').toString();
        copy['field_type'] = (sf['field_type'] ?? sf['data_type'] ?? 'text').toString();
        copy['source'] = 'core';
        _selectedCoreFields.add(copy);
      }
    });
  }

  List<Map<String, dynamic>> get _unifiedConfiguredFields {
    final list = <Map<String, dynamic>>[];
    for (final cf in _selectedCoreFields) {
      final code = (cf['field_code'] as String? ?? '').toLowerCase();
      final isLocked = _protectedFieldCodes.contains(code) || cf['is_locked'] == true || cf['is_admin_protected'] == true;
      list.add({
        ...cf,
        'source': 'core',
        'is_locked': isLocked,
        'is_admin_protected': isLocked,
        'is_required': isLocked ? true : (cf['is_required'] ?? false),
      });
    }
    for (final f in _categoryFields) {
      final code = (f['field_code'] as String? ?? '').toLowerCase();
      final isLocked = _protectedFieldCodes.contains(code) || f['is_locked'] == true || f['is_admin_protected'] == true;
      final src = f['source'] ?? (f['lookup_field_id'] != null ? 'library' : 'custom');
      list.add({
        ...f,
        'source': src,
        'is_locked': isLocked,
        'is_admin_protected': isLocked,
        'is_required': isLocked ? true : (f['is_required'] ?? false),
      });
    }
    return list;
  }

  String _availableFieldSourceFilter = 'All'; // 'All', 'Core', 'Suggestion', 'Protected'

  List<Map<String, dynamic>> get _unifiedAvailableFields {
    final list = <Map<String, dynamic>>[];
    final seen = <String>{};

    for (final cf in _effectiveCoreFields) {
      final code = (cf['field_code'] ?? cf['code'] ?? '').toString().toLowerCase();
      if (seen.add(code)) {
        final isLocked = _protectedFieldCodes.contains(code) || cf['is_locked'] == true || cf['is_admin_protected'] == true;
        list.add({
          ...cf,
          'field_code': code,
          'code': code,
          'field_name': (cf['display_label'] ?? cf['field_name'] ?? cf['name'] ?? code).toString(),
          'display_label': (cf['display_label'] ?? cf['field_name'] ?? cf['name'] ?? code).toString(),
          'field_type': (cf['field_type'] ?? cf['data_type'] ?? 'text').toString(),
          'source': 'core',
          'category': 'Core Configuration Fields',
          'is_locked': isLocked,
          'is_admin_protected': isLocked,
          'is_required': isLocked || cf['is_required'] == true,
        });
      }
    }

    for (final lf in _libraryFields) {
      final code = (lf['field_code'] ?? lf['code'] ?? '').toString().toLowerCase();
      if (seen.add(code)) {
        final isLocked = _protectedFieldCodes.contains(code) || lf['is_locked'] == true || lf['is_admin_protected'] == true;
        list.add({
          ...lf,
          'field_code': code,
          'code': code,
          'field_name': (lf['display_label'] ?? lf['field_name'] ?? lf['name'] ?? code).toString(),
          'display_label': (lf['display_label'] ?? lf['field_name'] ?? lf['name'] ?? code).toString(),
          'field_type': (lf['field_type'] ?? lf['data_type'] ?? 'text').toString(),
          'source': 'suggestion',
          'category': lf['category'] ?? 'Common Asset Fields',
          'is_locked': isLocked,
          'is_admin_protected': isLocked,
          'is_required': isLocked || lf['is_required_by_default'] == true,
        });
      }
    }
    return list;
  }

  bool _isFieldSelected(Map<String, dynamic> f) {
    final code = (f['field_code'] ?? f['code'] ?? '').toString().toLowerCase();
    final id = f['id'] as int?;
    if (id != null && _selectedLibraryIds.contains(id)) return true;
    if (_selectedCoreFields.any((cf) => (cf['field_code'] ?? cf['code'] ?? '').toString().toLowerCase() == code)) return true;
    if (_categoryFields.any((cf) => (cf['field_code'] ?? cf['code'] ?? '').toString().toLowerCase() == code)) return true;
    return false;
  }

  void _toggleUnifiedField(Map<String, dynamic> f) {
    final src = (f['source'] as String? ?? 'suggestion').toLowerCase();
    final code = (f['field_code'] ?? f['code'] ?? '').toString().toLowerCase();
    final isLocked = _protectedFieldCodes.contains(code) || f['is_locked'] == true || f['is_admin_protected'] == true;

    if (isLocked) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Row(
            children: const [
              Icon(Icons.lock, color: Colors.white, size: 16),
              SizedBox(width: 8),
              Expanded(child: Text('Admin Protected: This field is mandatory and cannot be removed.')),
            ],
          ),
          backgroundColor: Colors.amber.shade900,
          duration: const Duration(seconds: 3),
        ),
      );
      return;
    }

    if (src == 'core') {
      _toggleStandardCoreField(f);
    } else {
      _toggleLibraryField(f);
    }
  }

  void _selectAllFiltered(List<Map<String, dynamic>> filteredList) {
    setState(() {
      for (final f in filteredList) {
        final src = (f['source'] as String? ?? '').toLowerCase();
        final code = (f['field_code'] ?? f['code'] ?? '').toString().toLowerCase();
        if (src == 'core') {
          if (!_selectedCoreFields.any((cf) => (cf['field_code'] ?? cf['code'] ?? '').toString().toLowerCase() == code)) {
            _selectedCoreFields.add(Map<String, dynamic>.from(f));
          }
        } else {
          final id = (f['id'] as num?)?.toInt();
          final dupIdx = _categoryFields.indexWhere(
            (cf) => (cf['field_code'] ?? cf['code'] ?? '').toString().trim().toLowerCase() == code,
          );
          final inCore = _selectedCoreFields.any(
            (cf) => (cf['field_code'] ?? cf['code'] ?? '').toString().trim().toLowerCase() == code,
          );
          if (id != null && !_selectedLibraryIds.contains(id)) {
            _selectedLibraryIds.add(id);
          }
          if (dupIdx < 0 && !inCore) {
            _categoryFields.add({
              'lookup_field_id': id,
              'field_name': f['display_label'] ?? f['field_name'] ?? code,
              'field_code': f['field_code'] ?? code,
              'field_type': f['data_type'] ?? f['field_type'] ?? 'text',
              'unit': f['unit'],
              'options_json': f['options_json'],
              'is_required': f['is_required_by_default'] ?? f['is_required'] ?? false,
              'sort_order': _categoryFields.length,
              'source': 'library',
              'library_category': f['category'],
            });
          } else if (dupIdx >= 0 && id != null && _categoryFields[dupIdx]['lookup_field_id'] == null) {
            _categoryFields[dupIdx]['lookup_field_id'] = id;
          }
        }
      }
    });
  }

  void _deselectAllFiltered(List<Map<String, dynamic>> filteredList) {
    setState(() {
      for (final f in filteredList) {
        final code = (f['field_code'] ?? f['code'] ?? '').toString().toLowerCase();
        final isLocked = _protectedFieldCodes.contains(code) || f['is_locked'] == true || f['is_admin_protected'] == true;
        if (isLocked) continue; // NEVER deselect admin-protected fields!

        final src = (f['source'] as String? ?? '').toLowerCase();
        if (src == 'core') {
          _selectedCoreFields.removeWhere((cf) => (cf['field_code'] ?? cf['code'] ?? '').toString().toLowerCase() == code);
        } else {
          final id = f['id'] as int?;
          if (id != null) {
            _selectedLibraryIds.remove(id);
          }
          _categoryFields.removeWhere((cf) => (cf['field_code'] ?? cf['code'] ?? '').toString().toLowerCase() == code);
        }
      }
    });
  }

  void _removeConfiguredField(Map<String, dynamic> f) {
    final code = (f['field_code'] as String? ?? '').toLowerCase();
    final isLocked = _protectedFieldCodes.contains(code) || f['is_locked'] == true || f['is_admin_protected'] == true;
    if (isLocked) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Row(
            children: const [
              Icon(Icons.lock, color: Colors.white, size: 16),
              SizedBox(width: 8),
              Expanded(child: Text('Admin Protected: This field is mandatory and cannot be removed.')),
            ],
          ),
          backgroundColor: Colors.amber.shade900,
          duration: const Duration(seconds: 3),
        ),
      );
      return;
    }

    setState(() {
      final src = f['source'];
      if (src == 'core') {
        _selectedCoreFields.removeWhere((cf) => (cf['field_code'] as String? ?? '').toLowerCase() == code);
      } else {
        if (f['lookup_field_id'] != null) {
          _selectedLibraryIds.remove(f['lookup_field_id']);
        }
        _categoryFields.removeWhere((item) => (item['field_code'] as String? ?? '').toLowerCase() == code);
      }
    });
  }

  void _toggleFieldRequired(Map<String, dynamic> f, bool value) {
    final code = (f['field_code'] as String? ?? '').toLowerCase();
    final isLocked = _protectedFieldCodes.contains(code) || f['is_locked'] == true || f['is_admin_protected'] == true;
    if (isLocked) return;

    setState(() {
      final src = f['source'];
      if (src == 'core') {
        final match = _selectedCoreFields.firstWhere(
          (cf) => (cf['field_code'] as String? ?? '').toLowerCase() == code,
          orElse: () => {},
        );
        if (match.isNotEmpty) match['is_required'] = value;
      } else {
        final match = _categoryFields.firstWhere(
          (item) => (item['field_code'] as String? ?? '').toLowerCase() == code,
          orElse: () => {},
        );
        if (match.isNotEmpty) match['is_required'] = value;
      }
    });
  }

  bool _isFieldExpiryDate(Map<String, dynamic> f) {
    if (f['is_expiry_date'] == true) return true;
    final raw = f['validation_rules'];
    if (raw is String && raw.isNotEmpty) {
      try {
        final parsed = jsonDecode(raw);
        if (parsed is Map && parsed['is_expiry_date'] == true) return true;
      } catch (_) {}
    }
    return false;
  }

  void _toggleFieldExpiry(Map<String, dynamic> f, bool value) {
    final code = (f['field_code'] as String? ?? '').toLowerCase();
    setState(() {
      final src = f['source'];
      if (src == 'core') {
        final match = _selectedCoreFields.firstWhere(
          (cf) => (cf['field_code'] as String? ?? '').toLowerCase() == code,
          orElse: () => {},
        );
        if (match.isNotEmpty) match['is_expiry_date'] = value;
      } else {
        final match = _categoryFields.firstWhere(
          (item) => (item['field_code'] as String? ?? '').toLowerCase() == code,
          orElse: () => {},
        );
        if (match.isNotEmpty) match['is_expiry_date'] = value;
      }
    });
  }

  Future<void> _toggleLockField(Map<String, dynamic> cf) async {
    if (!_isSystemAdmin) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Permission denied: Only authorized System Level Administrators can designate or modify protected default fields.'),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }

    final code = (cf['field_code'] as String? ?? '').toLowerCase();
    final name = cf['field_name'] ?? code;
    final currentlyLocked = _protectedFieldCodes.contains(code) || cf['is_locked'] == true || cf['is_admin_protected'] == true;

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            Icon(
              currentlyLocked ? Icons.lock_open : Icons.lock,
              color: currentlyLocked ? Colors.orange.shade800 : Colors.amber.shade900,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                currentlyLocked ? 'Remove Admin Protection?' : 'Make Admin Protected?',
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              currentlyLocked
                  ? 'Are you sure you want to remove Admin Protection from "$name"?\n\nOnce removed from protected defaults, users will be able to remove or omit this field from asset categories.'
                  : 'Designating "$name" as an Admin-Protected Field will make it permanently mandatory for all users across all asset categories.\n\nNo user will be able to remove or alter it in any category configuration.',
              style: const TextStyle(fontSize: 13, height: 1.4),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: Colors.amber.shade50,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: Colors.amber.shade200),
              ),
              child: Row(
                children: [
                  Icon(Icons.shield_outlined, size: 16, color: Colors.amber.shade900),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      currentlyLocked
                          ? 'This update will take effect for future category updates.'
                          : 'Rule enforced both in Flutter UI and FastAPI backend RBAC.',
                      style: TextStyle(fontSize: 11, color: Colors.amber.shade900, fontWeight: FontWeight.w500),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: currentlyLocked ? Colors.orange.shade800 : Colors.teal.shade700,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(currentlyLocked ? 'Remove Admin Protection' : 'Make Admin Protected'),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    final newProtectedCodes = Set<String>.from(_protectedFieldCodes);
    if (currentlyLocked) {
      newProtectedCodes.remove(code);
    } else {
      newProtectedCodes.add(code);
    }

    try {
      final success = await _configService.updateDefaultCoreFields(newProtectedCodes.toList());
      if (success) {
        setState(() {
          _protectedFieldCodes = newProtectedCodes;
          for (final sf in _dynamicCoreFields) {
            final sCode = (sf['field_code'] ?? sf['code'] ?? '').toString().toLowerCase();
            sf['is_locked'] = _protectedFieldCodes.contains(sCode);
            sf['is_admin_protected'] = _protectedFieldCodes.contains(sCode);
            if (sf['is_locked'] == true) sf['is_required'] = true;
          }
          for (final sf in _standardCoreFields) {
            final sCode = (sf['field_code'] ?? sf['code'] ?? '').toString().toLowerCase();
            sf['is_locked'] = _protectedFieldCodes.contains(sCode);
            sf['is_admin_protected'] = _protectedFieldCodes.contains(sCode);
            if (sf['is_locked'] == true) sf['is_required'] = true;
          }
          for (final f in _selectedCoreFields) {
            final fCode = (f['field_code'] ?? f['code'] ?? '').toString().toLowerCase();
            final isL = _protectedFieldCodes.contains(fCode);
            f['is_locked'] = isL;
            f['is_admin_protected'] = isL;
            if (isL) f['is_required'] = true;
          }
          for (final f in _categoryFields) {
            final fCode = (f['field_code'] ?? f['code'] ?? '').toString().toLowerCase();
            final isL = _protectedFieldCodes.contains(fCode);
            f['is_locked'] = isL;
            f['is_admin_protected'] = isL;
            if (isL) f['is_required'] = true;
          }
          if (!currentlyLocked &&
              !_selectedCoreFields.any((f) => (f['field_code'] ?? f['code'] ?? '').toString().toLowerCase() == code) &&
              !_categoryFields.any((f) => (f['field_code'] ?? f['code'] ?? '').toString().toLowerCase() == code)) {
            final allAvailable = _dynamicCoreFields.isNotEmpty ? _dynamicCoreFields : _standardCoreFields;
            final std = allAvailable.firstWhere(
              (f) => (f['field_code'] ?? f['code'] ?? '').toString().toLowerCase() == code,
              orElse: () => Map<String, dynamic>.from(cf),
            );
            final copy = Map<String, dynamic>.from(std);
            copy['is_locked'] = true;
            copy['is_admin_protected'] = true;
            copy['is_required'] = true;
            copy['source'] = 'core';
            _selectedCoreFields.insert(0, copy);
          }
        });

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                currentlyLocked
                    ? 'Admin Protection removed from "$name".'
                    : 'Field "$name" is now marked as Admin Protected.',
              ),
              backgroundColor: Colors.teal.shade800,
            ),
          );
        }
      } else {
        throw Exception('Failed to update protected fields.');
      }
    } catch (e) {
      debugPrint('[AssetCategoryCreateScreen] Error updating default fields: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to update protected status: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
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
  bool _customFieldIsExpiryDate = false;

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
    'asset_picture',
  ];

  String _fieldTypeLabel(String type) {
    switch (type) {
      case 'asset_picture':
        return 'Asset Picture';
      case 'gps':
        return 'GPS Coordinates';
      case 'textarea':
        return 'Long Text (Textarea)';
      case 'boolean':
        return 'Yes / No';
      default:
        return type;
    }
  }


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
  bool _customMaintFieldIsExpiryDate = false;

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
        _selectedCoreFields.addAll(_effectiveCoreFields.map((f) => Map<String, dynamic>.from(f)));
      }
    } else {
      _selectedLibraryCategory = _mapGroupToLibraryCategory(_selectedCategoryGroup);
      _selectedCoreFields.addAll(_effectiveCoreFields.map((f) => Map<String, dynamic>.from(f)));
    }
    _loadInitialData();
  }

  Future<void> _loadFieldLibrary() async {
    setState(() {
      _isLibraryLoading = true;
      _libraryError = null;
    });
    try {
      final library = await _configService.getLookupLibrary(includeCore: true, includeInactive: false);
      if (!mounted) return;
      setState(() {
        final coreFromLibrary = library
            .where((f) => f['source'] == 'core' || f['category'] == 'Core Configuration Fields')
            .toList();
        final suggestionFromLibrary = library
            .where((f) => f['source'] != 'core' && f['category'] != 'Core Configuration Fields')
            .toList();

        if (coreFromLibrary.isNotEmpty) {
          _dynamicCoreFields.clear();
          for (final f in coreFromLibrary) {
            final fieldCode = (f['field_code'] ?? f['code'] ?? '').toString();
            final fieldName = (f['field_name'] ?? f['display_label'] ?? f['name'] ?? '').toString();
            final fieldType = (f['field_type'] ?? f['data_type'] ?? 'text').toString();
            final isReq = f['is_required'] == true || f['required'] == true;
            final isProtected = _protectedFieldCodes.contains(fieldCode.toLowerCase()) || f['is_admin_protected'] == true || f['is_locked'] == true;
            _dynamicCoreFields.add({
              ...Map<String, dynamic>.from(f),
              'field_code': fieldCode,
              'code': fieldCode,
              'field_name': fieldName,
              'name': fieldName,
              'display_label': fieldName,
              'field_type': fieldType,
              'data_type': fieldType,
              'is_required': isReq || isProtected,
              'is_locked': isProtected,
              'is_admin_protected': isProtected,
              'source': 'core',
            });
          }
          if (!_isEditMode) {
            for (final scf in _selectedCoreFields) {
              final c = (scf['field_code'] ?? '').toString().toLowerCase();
              final match = _dynamicCoreFields.firstWhere(
                (df) => (df['field_code'] ?? '').toString().toLowerCase() == c,
                orElse: () => {},
              );
              if (match.isNotEmpty) {
                scf['is_expiry_date'] = match['is_expiry_date'] == true;
                scf['validation_rules'] = match['validation_rules'];
              }
            }
          }
        }

        _libraryFields = suggestionFromLibrary.map((f) {
          final fieldCode = (f['field_code'] ?? f['code'] ?? '').toString();
          final fieldName = (f['field_name'] ?? f['display_label'] ?? f['name'] ?? '').toString();
          final fieldType = (f['field_type'] ?? f['data_type'] ?? 'text').toString();
          final isReq = f['is_required'] == true || f['required'] == true;
          final isProtected = _protectedFieldCodes.contains(fieldCode.toLowerCase()) || f['is_admin_protected'] == true || f['is_locked'] == true;
          return {
            ...Map<String, dynamic>.from(f),
            'field_code': fieldCode,
            'code': fieldCode,
            'field_name': fieldName,
            'name': fieldName,
            'display_label': fieldName,
            'field_type': fieldType,
            'data_type': fieldType,
            'is_required': isReq || isProtected,
            'is_locked': isProtected,
            'is_admin_protected': isProtected,
            'source': f['source'] ?? 'suggestion',
          };
        }).toList();
        _isLibraryLoading = false;

        // Auto-select default core fields when creating new category
        if (!_isEditMode && _selectedCoreFields.isEmpty) {
          _selectedCoreFields.addAll(_effectiveCoreFields.map((f) => Map<String, dynamic>.from(f)));
        }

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

      // 1. Authoritative System Level Admin verification
      if (!mounted) return;
      _isSystemAdmin = _configService.checkIsSystemAdminSync(context);

      // 2. Fetch backend-confirmed user scope and Admin-Protected Default Core Fields
      try {
        final isSys = await _configService.checkIsSystemAdmin(context);
        final defRes = await _configService.getDefaultCoreFields();
        _isSystemAdmin = isSys;

        final rawCodes = (defRes?['protected_field_codes'] as List?) ?? ['asset_code', 'name'];
        _protectedFieldCodes = rawCodes.map((c) => c.toString().trim().toLowerCase()).toSet();
      } catch (e) {
        debugPrint('[AssetCategoryCreateScreen] Error loading default core fields: $e');
        _isSystemAdmin = false;
        _protectedFieldCodes = {'asset_code', 'name'};
      }

      // Synchronize core fields with protected status
      for (final sf in _dynamicCoreFields) {
        final code = (sf['field_code'] ?? sf['code'] ?? '').toString().toLowerCase();
        if (_protectedFieldCodes.contains(code)) {
          sf['is_locked'] = true;
          sf['is_admin_protected'] = true;
          sf['is_required'] = true;
        } else {
          sf['is_locked'] = false;
          sf['is_admin_protected'] = false;
        }
      }
      for (final sf in _standardCoreFields) {
        final code = (sf['field_code'] ?? sf['code'] ?? '').toString().toLowerCase();
        if (_protectedFieldCodes.contains(code)) {
          sf['is_locked'] = true;
          sf['is_admin_protected'] = true;
          sf['is_required'] = true;
        } else {
          sf['is_locked'] = false;
          sf['is_admin_protected'] = false;
        }
      }

      // Ensure all Admin-Protected fields are present and marked in _selectedCoreFields
      for (final pCode in _protectedFieldCodes) {
        final existingIdx = _selectedCoreFields.indexWhere((f) => (f['field_code'] ?? f['code'] ?? '').toString().toLowerCase() == pCode);
        if (existingIdx >= 0) {
          _selectedCoreFields[existingIdx]['is_locked'] = true;
          _selectedCoreFields[existingIdx]['is_admin_protected'] = true;
          _selectedCoreFields[existingIdx]['is_required'] = true;
        } else {
          _categoryFields.removeWhere((f) => (f['field_code'] ?? f['code'] ?? '').toString().toLowerCase() == pCode);
          final allAvailable = _dynamicCoreFields.isNotEmpty ? _dynamicCoreFields : _standardCoreFields;
          final std = allAvailable.firstWhere(
            (f) => (f['field_code'] ?? f['code'] ?? '').toString().toLowerCase() == pCode,
            orElse: () => {
              'field_code': pCode,
              'field_name': pCode.replaceAll('_', ' ').toUpperCase(),
              'field_type': 'text',
              'is_required': true,
              'is_locked': true,
              'is_admin_protected': true,
            },
          );
          final stdCopy = Map<String, dynamic>.from(std);
          stdCopy['is_locked'] = true;
          stdCopy['is_admin_protected'] = true;
          stdCopy['is_required'] = true;
          stdCopy['source'] = 'core';
          _selectedCoreFields.insert(0, stdCopy);
        }
      }

      // Also ensure any existing core fields in _selectedCoreFields have lock attributes set correctly
      for (final cf in _selectedCoreFields) {
        final code = (cf['field_code'] as String? ?? '').toLowerCase();
        if (_protectedFieldCodes.contains(code) || cf['is_locked'] == true || cf['is_admin_protected'] == true) {
          cf['is_locked'] = true;
          cf['is_admin_protected'] = true;
          cf['is_required'] = true;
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
    final id = (libField['id'] as num?)?.toInt();
    final code = (libField['field_code'] ?? libField['code'] ?? '').toString().trim().toLowerCase();
    setState(() {
      final existingIdx = _categoryFields.indexWhere((f) {
        final fLookupId = (f['lookup_field_id'] as num?)?.toInt();
        final fCode = (f['field_code'] ?? f['code'] ?? '').toString().trim().toLowerCase();
        return (id != null && fLookupId == id) || (code.isNotEmpty && fCode == code);
      });
      if ((id != null && _selectedLibraryIds.contains(id)) || existingIdx >= 0) {
        if (id != null) _selectedLibraryIds.remove(id);
        _categoryFields.removeWhere((f) {
          final fLookupId = (f['lookup_field_id'] as num?)?.toInt();
          final fCode = (f['field_code'] ?? f['code'] ?? '').toString().trim().toLowerCase();
          return (id != null && fLookupId == id) || (code.isNotEmpty && fCode == code);
        });
      } else {
        if (_selectedCoreFields.any((cf) => (cf['field_code'] ?? cf['code'] ?? '').toString().trim().toLowerCase() == code)) {
          return;
        }
        if (id != null) _selectedLibraryIds.add(id);
        _categoryFields.add({
          'lookup_field_id': id,
          'field_name': libField['display_label'] ?? libField['field_name'],
          'field_code': libField['field_code'],
          'field_type': libField['data_type'] ?? libField['field_type'] ?? 'text',
          'unit': libField['unit'],
          'options_json': libField['options_json'],
          'validation_rules': libField['validation_rules'],
          'is_expiry_date': _isFieldExpiryDate(libField),
          'is_required': libField['is_required_by_default'] ?? libField['is_required'] ?? false,
          'sort_order': _categoryFields.length,
          'source': 'library',
          'library_category': libField['category'],
        });
      }
    });
  }

  bool _fieldExistsInCategory(String name, String code) {
    final lName = name.trim().toLowerCase();
    final lCode = code.trim().toLowerCase();
    bool matches(Map<String, dynamic> f) {
      final fName = (f['field_name'] ?? '').toString().trim().toLowerCase();
      final fCode = (f['field_code'] ?? '').toString().trim().toLowerCase();
      return fName == lName || fCode == lCode;
    }

    return _selectedCoreFields.any(matches) ||
        _categoryFields.any(matches) ||
        _maintenanceFields.any(matches);
  }

  Map<String, dynamic>? _resolveBackingField(Map<String, dynamic> field) {
    final src = (field['source'] ?? '').toString().trim().toLowerCase();
    final fCode = (field['field_code'] ?? '').toString().trim().toLowerCase();
    final fName = (field['field_name'] ?? '').toString().trim().toLowerCase();
    final pool = src == 'core' ? _selectedCoreFields : _categoryFields;
    for (final item in pool) {
      if (identical(item, field)) return item;
    }
    for (final item in pool) {
      final iCode = (item['field_code'] ?? '').toString().trim().toLowerCase();
      final iName = (item['field_name'] ?? '').toString().trim().toLowerCase();
      if ((fCode.isNotEmpty && iCode == fCode) || (fName.isNotEmpty && iName == fName)) {
        return item;
      }
    }
    return null;
  }

  Future<void> _showEditCategoryFieldDialog(Map<String, dynamic> field) async {
    // _unifiedConfiguredFields returns shallow copies; resolve the backing map so self-comparison and updates work.
    final targetField = _resolveBackingField(field) ?? field;
    final nameCtrl = TextEditingController(text: (targetField['field_name'] ?? '').toString());
    final unitCtrl = TextEditingController(text: (targetField['unit'] ?? '').toString());
    String selectedType = (targetField['field_type'] ?? 'text').toString().toLowerCase();
    if (!_fieldTypes.contains(selectedType)) selectedType = 'text';
    bool isReq = targetField['is_required'] == true;
    bool isExpiry = selectedType == 'date' && _isFieldExpiryDate(targetField);
    String initialOpts = '';
    if (targetField['options_json'] != null) {
      try {
        final decoded = jsonDecode(targetField['options_json'].toString());
        if (decoded is List) initialOpts = decoded.join(', ');
      } catch (_) {}
    }
    final optsCtrl = TextEditingController(text: initialOpts);

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDlgState) => AlertDialog(
          title: Text('Edit Field: ${targetField['field_name'] ?? ''}'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Field Label *',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 12),
                AppStandardDropdown<String>(
                  value: _fieldTypes.contains(selectedType) ? selectedType : null,
                  items: _fieldTypes,
                  itemLabel: _fieldTypeLabel,
                  labelText: 'Field Type',
                  isDense: true,
                  enableSearch: false,
                  onChanged: (v) {
                    if (v != null) {
                      setDlgState(() {
                        selectedType = v;
                        if (v != 'date') isExpiry = false;
                      });
                    }
                  },
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: unitCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Unit (Optional)',
                    hintText: 'e.g. HP, kg, km',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                if (selectedType == 'dropdown') ...[
                  const SizedBox(height: 12),
                  TextField(
                    controller: optsCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Dropdown Options (comma separated)',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: isReq,
                  title: const Text('Required Field', style: TextStyle(fontSize: 13)),
                  subtitle: const Text('Must be filled before saving an asset', style: TextStyle(fontSize: 11)),
                  onChanged: (v) => setDlgState(() => isReq = v ?? false),
                ),
                if (selectedType == 'date')
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: isExpiry,
                    title: const Text('Tracks Expiry Date', style: TextStyle(fontSize: 13)),
                    onChanged: (v) => setDlgState(() => isExpiry = v ?? false),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(
              onPressed: () {
                final newName = nameCtrl.text.trim();
                if (newName.isEmpty) return;
                final allCurrentFields = [..._selectedCoreFields, ..._categoryFields, ..._maintenanceFields];
                final dup = allCurrentFields.any((other) {
                  if (identical(other, targetField)) return false;
                  return (other['field_name'] ?? '').toString().trim().toLowerCase() == newName.toLowerCase();
                });
                if (dup) {
                  ScaffoldMessenger.of(this.context).showSnackBar(
                    SnackBar(content: Text('Field "$newName" already exists in this category.'), backgroundColor: Colors.red),
                  );
                  return;
                }
                setState(() {
                  targetField['field_name'] = newName;
                  targetField['field_type'] = selectedType;
                  targetField['unit'] = unitCtrl.text.trim().isNotEmpty ? unitCtrl.text.trim() : null;
                  targetField['is_required'] = isReq;
                  if (selectedType == 'date') {
                    targetField['is_expiry_date'] = isExpiry;
                  } else {
                    targetField['is_expiry_date'] = false;
                  }
                  if (selectedType == 'dropdown') {
                    final opts = optsCtrl.text.split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
                    targetField['options_json'] = jsonEncode(opts);
                  } else {
                    targetField['options_json'] = null;
                  }
                });
                Navigator.pop(ctx);
              },
              child: const Text('Save Field'),
            ),
          ],
        ),
      ),
    );
  }

  bool get _isAssetPictureEnabled {
    return _categoryFields.any((f) =>
        (f['field_type']?.toString().toLowerCase() ?? '') == 'asset_picture' ||
        (f['field_code']?.toString().toLowerCase() ?? '') == 'asset_picture');
  }

  bool get _isAssetPictureRequired {
    for (final f in _categoryFields) {
      if ((f['field_type']?.toString().toLowerCase() ?? '') == 'asset_picture' ||
          (f['field_code']?.toString().toLowerCase() ?? '') == 'asset_picture') {
        return f['is_required'] == true;
      }
    }
    return false;
  }

  void _toggleAssetPictureField(bool enabled) {
    setState(() {
      if (enabled) {
        if (!_isAssetPictureEnabled) {
          _categoryFields.insert(0, {
            'lookup_field_id': null,
            'field_name': 'Asset Picture',
            'field_code': 'asset_picture',
            'field_type': 'asset_picture',
            'unit': null,
            'is_required': false,
            'is_expiry_date': false,
            'sort_order': 0,
            'source': 'custom',
          });
        }
      } else {
        _categoryFields.removeWhere((f) =>
            (f['field_type']?.toString().toLowerCase() ?? '') == 'asset_picture' ||
            (f['field_code']?.toString().toLowerCase() ?? '') == 'asset_picture');
      }
    });
  }

  void _toggleAssetPictureRequired(bool required) {
    setState(() {
      if (required && !_isAssetPictureEnabled) {
        _toggleAssetPictureField(true);
      }
      for (final f in _categoryFields) {
        if ((f['field_type']?.toString().toLowerCase() ?? '') == 'asset_picture' ||
            (f['field_code']?.toString().toLowerCase() ?? '') == 'asset_picture') {
          f['is_required'] = required;
        }
      }
    });
  }

  Widget _buildAssetPictureOptionCard() {
    final enabled = _isAssetPictureEnabled;
    final requiredPic = _isAssetPictureRequired;
    return Card(
      key: const Key('category_asset_picture_config_card'),
      margin: const EdgeInsets.only(bottom: 14),
      elevation: 0,
      color: enabled ? Colors.teal.shade50 : Colors.grey.shade50,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(
          color: enabled ? Colors.teal.shade400 : Colors.grey.shade300,
          width: enabled ? 1.4 : 1.0,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SwitchListTile(
              key: const Key('category_asset_picture_switch'),
              contentPadding: EdgeInsets.zero,
              secondary: CircleAvatar(
                backgroundColor: enabled ? Colors.teal.shade700 : Colors.grey.shade300,
                child: const Icon(Icons.add_a_photo_outlined, color: Colors.white, size: 20),
              ),
              title: const Text(
                'Asset Picture (Camera & Gallery Upload)',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
              ),
              subtitle: const Text(
                'Allow users to take a photo or choose a picture for each asset. Shows thumbnail in Asset List, Details & Expiry Alerts.',
                style: TextStyle(fontSize: 11.5),
              ),
              value: enabled,
              onChanged: _toggleAssetPictureField,
            ),
            if (enabled) ...[
              const Divider(height: 12),
              Row(
                children: [
                  Checkbox(
                    key: const Key('category_asset_picture_required_chk'),
                    value: requiredPic,
                    onChanged: (v) => _toggleAssetPictureRequired(v ?? false),
                  ),
                  const Expanded(
                    child: Text(
                      'Make Asset Picture mandatory when creating/editing an asset',
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _addCustomField() async {
    final name = _customFieldNameCtrl.text.trim();
    if (name.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter a Field Label before adding.'), backgroundColor: Colors.orange),
      );
      return;
    }

    final code = name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_').replaceAll(RegExp(r'^_+|_+$'), '');
    if (_fieldExistsInCategory(name, code)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Duplicate field: "$name" already exists in this category.'),
          backgroundColor: Colors.red.shade700,
        ),
      );
      return;
    }

    String? optionsJson;
    if (_customFieldType == 'dropdown') {
      final opts = _customFieldOptionsCtrl.text.split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
      optionsJson = jsonEncode(opts);
    }

    int? createdLookupId;
    if (_saveCustomFieldToLibrary) {
      try {
        final payload = {
          'field_name': name,
          'display_label': name,
          'field_code': code,
          'category': _selectedLibraryCategory != 'All' ? _selectedLibraryCategory : 'Common Asset Fields',
          'data_type': _customFieldType,
          'input_control': _customFieldType == 'dropdown' ? 'dropdown' : (_customFieldType == 'textarea' ? 'textarea' : 'text'),
          'unit': _customFieldUnitCtrl.text.trim().isNotEmpty ? _customFieldUnitCtrl.text.trim() : null,
          'options_json': optionsJson,
          'is_required_by_default': _customFieldRequired,
          'is_expiry_date': _customFieldType == 'date' ? _customFieldIsExpiryDate : false,
          'is_active': true,
        };
        final res = await _configService.createLookupField(payload);
        if (res != null && res['id'] != null) {
          createdLookupId = (res['id'] as num).toInt();
          _libraryFields.add(Map<String, dynamic>.from(res));
        }
      } catch (e) {
        debugPrint('[AssetCategoryCreateScreen] Error saving custom field to central library: $e');
      }
    }

    setState(() {
      _categoryFields.add({
        'lookup_field_id': createdLookupId,
        'field_name': name,
        'field_code': code,
        'field_type': _customFieldType,
        'unit': _customFieldUnitCtrl.text.trim().isNotEmpty ? _customFieldUnitCtrl.text.trim() : null,
        'options_json': optionsJson,
        'is_required': _customFieldRequired,
        'is_expiry_date': _customFieldType == 'date' ? _customFieldIsExpiryDate : false,
        'sort_order': _categoryFields.length,
        'source': createdLookupId != null ? 'suggestion' : 'custom',
      });
      if (createdLookupId != null) {
        _selectedLibraryIds.add(createdLookupId);
      }
      _customFieldNameCtrl.clear();
      _customFieldUnitCtrl.clear();
      _customFieldOptionsCtrl.clear();
      _customFieldType = 'text';
      _customFieldRequired = false;
      _customFieldIsExpiryDate = false;
      _saveCustomFieldToLibrary = false;
      _showCustomFieldForm = false;
    });

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Field "$name" added to category.'),
          backgroundColor: Colors.teal.shade800,
          duration: const Duration(seconds: 2),
        ),
      );
    }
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
    if (name.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter a Document Name.'), backgroundColor: Colors.orange),
      );
      return;
    }

    final code = name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_').replaceAll(RegExp(r'^_+|_+$'), '');
    if (_docRequirements.any((d) =>
        (d['document_name'] ?? '').toString().trim().toLowerCase() == name.toLowerCase() ||
        (d['document_code'] ?? '').toString().trim().toLowerCase() == code)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Duplicate document rule: "$name" already exists.'), backgroundColor: Colors.red.shade700),
      );
      return;
    }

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
    if (name.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter a Maintenance Field Label.'), backgroundColor: Colors.orange),
      );
      return;
    }

    final code = name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_').replaceAll(RegExp(r'^_+|_+$'), '');
    if (_fieldExistsInCategory(name, code)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Duplicate field: "$name" already exists in this category.'), backgroundColor: Colors.red.shade700),
      );
      return;
    }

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
        'is_expiry_date': _customMaintFieldType == 'date' ? _customMaintFieldIsExpiryDate : false,
        'sort_order': _maintenanceFields.length,
        'source': 'custom',
      });
      _customMaintFieldNameCtrl.clear();
      _customMaintFieldUnitCtrl.clear();
      _customMaintFieldOptionsCtrl.clear();
      _customMaintFieldType = 'text';
      _customMaintFieldRequired = false;
      _customMaintFieldIsExpiryDate = false;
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
    if (!await _coordinator.validateAndFocus()) {
      setState(() {});
      return;
    }

    final name = _nameCtrl.text.trim();
    final code = _codeCtrl.text.trim();
    final desc = _descCtrl.text.trim();

    if (_categoryFields.isEmpty && _selectedCoreFields.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please select or configure at least one asset field for this category.'),
          backgroundColor: Colors.orange,
        ),
      );
      return;
    }

    setState(() => _isSaving = true);

    try {
      // Prevent duplicate category names before submitting
      final existingTypes = await _configService.getAssetTypes(includeInactive: false);
      final currentEditId = _isEditMode ? (widget.categoryToEdit!['id'] as num?)?.toInt() : null;
      final dupCategory = existingTypes.any((t) {
        final tid = (t['id'] as num?)?.toInt();
        if (currentEditId != null && tid == currentEditId) return false;
        final tName = (t['name'] ?? '').toString().trim().toLowerCase();
        final tCode = (t['code'] ?? '').toString().trim().toLowerCase();
        return tName == name.toLowerCase() || (code.isNotEmpty && tCode == code.toLowerCase());
      });
      if (dupCategory) {
        if (!mounted) return;
        setState(() => _isSaving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('A category named "$name" already exists. Please use a unique category name.'),
            backgroundColor: Colors.red.shade700,
          ),
        );
        return;
      }
      final payload = {
        'name': name,
        'code': code.isNotEmpty ? code : null,
        'category': _selectedCategoryGroup,
        'icon': _selectedIcon,
        'description': desc.isNotEmpty ? desc : null,
        'scope': 'organization',
        'show_core_specifications': _selectedCoreFields.isNotEmpty,
        'core_fields': _selectedCoreFields.map((cf) {
          final code = (cf['field_code'] as String? ?? '').toLowerCase();
          final isLocked = _protectedFieldCodes.contains(code) || cf['is_locked'] == true || cf['is_admin_protected'] == true;
          return {
            'field_name': cf['field_name'],
            'field_code': cf['field_code'],
            'field_type': cf['field_type'],
            'unit': cf['unit'],
            'is_required': isLocked ? true : (cf['is_required'] ?? false),
            'is_expiry_date': ((cf['field_type']?.toString().toLowerCase() ?? '') == 'date') ? _isFieldExpiryDate(cf) : false,
            'description': cf['description'],
            'sort_order': cf['sort_order'] ?? 0,
            'is_locked': isLocked,
            'is_admin_protected': isLocked,
          };
        }).toList(),
        'fields': _categoryFields.map((f) => {
          'lookup_field_id': f['lookup_field_id'],
          'field_name': f['field_name'],
          'field_code': f['field_code'],
          'field_type': f['field_type'],
          'unit': f['unit'],
          'is_required': f['is_required'] ?? false,
          'is_expiry_date': ((f['field_type']?.toString().toLowerCase() ?? '') == 'date') ? _isFieldExpiryDate(f) : false,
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
                'is_expiry_date': ((mf['field_type']?.toString().toLowerCase() ?? '') == 'date') ? _isFieldExpiryDate(mf) : false,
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
          TextButton(
            onPressed: _isSaving ? null : () => Navigator.of(context).maybePop(false),
            child: const Text('CANCEL', style: TextStyle(color: Colors.white70, fontWeight: FontWeight.w600)),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: Colors.teal.shade700),
              onPressed: _isSaving ? null : _handleSaveCategory,
              icon: _isSaving
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.check, size: 18),
              label: Text(_isSaving ? 'Saving...' : (_isEditMode ? 'Save Changes' : 'Save Category')),
            ),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surface,
            border: Border(top: BorderSide(color: Theme.of(context).dividerColor)),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              OutlinedButton.icon(
                onPressed: _isSaving ? null : () => Navigator.of(context).maybePop(false),
                icon: const Icon(Icons.close, size: 18),
                label: const Text('Cancel'),
              ),
              const SizedBox(width: 12),
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: Colors.teal.shade700),
                onPressed: _isSaving ? null : _handleSaveCategory,
                icon: _isSaving
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.check_circle_outline, size: 18),
                label: Text(_isSaving
                    ? 'Saving...'
                    : (_isEditMode ? 'Save & Publish Category' : 'Save Asset Category')),
              ),
            ],
          ),
        ),
      ),
      body: Form(
        key: _coordinator.formKey,
        autovalidateMode: _coordinator.autovalidateMode,
        onChanged: _coordinator.onFormChanged,
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            const AppRequiredLegend(),
            const SizedBox(height: 8),
            ValidationSummaryBanner(coordinator: _coordinator),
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
                            _isEditMode ? 'Edit Asset Category' : 'Create Asset Category',
                            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: Colors.teal.shade900),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Define the category name and description, select or add asset fields (required or optional), set document rules, and configure maintenance.',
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
            _buildSectionHeader('1', 'Category Name & Purpose', 'Identify what kind of assets belong in this category and how they are grouped'),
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
                                decoration: appInputDecoration(
                                  label: 'Category Name',
                                  required: true,
                                  hintText: 'e.g. Heavy Earth Movers, Weighbridge Systems',
                                ),
                                validator: (v) => AppValidators.requiredText(v, 'Category Name'),
                              ),
                              const SizedBox(height: 14),
                              TextFormField(
                                controller: _codeCtrl,
                                readOnly: _isEditMode,
                                decoration: appInputDecoration(
                                  label: _isEditMode ? 'Category Code (Locked)' : 'Category Code (Optional)',
                                  hintText: 'e.g. EARTH_MOVERS',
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
                                decoration: appInputDecoration(
                                  label: 'Category Name',
                                  required: true,
                                  hintText: 'e.g. Heavy Earth Movers, Weighbridge Systems',
                                ),
                                validator: (v) => AppValidators.requiredText(v, 'Category Name'),
                              ),
                            ),
                            const SizedBox(width: 16),
                            Expanded(
                              flex: 2,
                              child: TextFormField(
                                controller: _codeCtrl,
                                readOnly: _isEditMode,
                                decoration: appInputDecoration(
                                  label: _isEditMode ? 'Category Code (Locked)' : 'Category Code (Optional)',
                                  hintText: 'e.g. EARTH_MOVERS',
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
                              AppStandardDropdown<String>(
                                value: _categoryGroups.contains(_selectedCategoryGroup) ? _selectedCategoryGroup : null,
                                items: _categoryGroups,
                                labelText: 'Industry Group',
                                isRequired: true,
                                validator: (v) => AppValidators.requiredDropdown(v, 'Industry Group'),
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
                              child: AppStandardDropdown<String>(
                                value: _categoryGroups.contains(_selectedCategoryGroup) ? _selectedCategoryGroup : null,
                                items: _categoryGroups,
                                labelText: 'Industry Group',
                                isRequired: true,
                                validator: (v) => AppValidators.requiredDropdown(v, 'Industry Group'),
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

            // ── STEP 2: ASSET FIELDS & ASSET PICTURE ─────────────────────────
            _buildSectionHeader('2', 'Asset Fields & Asset Picture', 'Enable Asset Picture upload and configure standard, library, or custom attributes'),
            Card(
              elevation: 1,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildAssetPictureOptionCard(),
                    // ── Subsection 2.1: Choose or Add Asset Fields ────────────────
                    _buildSubSectionHeader(
                      icon: Icons.tune,
                      title: '2.1 Choose or Add Asset Fields',
                      subtitle: 'Tap existing fields below to include them in this category, or click Add Field to create a new field',
                    ),
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      margin: const EdgeInsets.only(bottom: 12),
                      decoration: BoxDecoration(
                        color: Colors.amber.shade50,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: Colors.amber.shade300),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.info_outline, size: 18, color: Colors.amber.shade900),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _isSystemAdmin
                                  ? 'Field Usage Guide: Purchase Cost & Salvage Value track Asset Purchase & Valuation (separate from Maintenance Expenses). Locked fields are always required across all categories.'
                                  : 'Field Usage Guide: Select standard and category fields below. Asset Purchase Cost tracks asset valuation (separate from maintenance expenses).',
                              style: TextStyle(fontSize: 12, color: Colors.brown.shade800),
                            ),
                          ),
                        ],
                      ),
                    ),

                    // Active Industry Group Indicator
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
                                  const TextSpan(text: 'Category Industry Group: '),
                                  TextSpan(
                                    text: _selectedCategoryGroup,
                                    style: TextStyle(fontWeight: FontWeight.bold, color: Colors.teal.shade900),
                                  ),
                                  TextSpan(
                                    text: ' (Showing ${_mapGroupToLibraryCategory(_selectedCategoryGroup)} suggestions alongside Core fields)',
                                    style: TextStyle(fontSize: 11, color: Colors.teal.shade700),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),

                    // Central Field Lookup State: Loading / Error / Content
                    if (_isLibraryLoading)
                      Container(
                        padding: const EdgeInsets.all(20),
                        decoration: BoxDecoration(
                          color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.35),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Theme.of(context).dividerColor),
                        ),
                        child: Center(
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
                              const SizedBox(width: 12),
                              Flexible(
                                child: Text(
                                  'Loading Central Field Lookup definitions...',
                                  style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.onSurface),
                                ),
                              ),
                            ],
                          ),
                        ),
                      )
                    else if (_libraryError != null && _effectiveCoreFields.isEmpty)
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
                                    _libraryError ?? 'No lookup fields loaded.',
                                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.brown.shade900),
                                  ),
                                  const Text('Tap retry to reload field definitions.', style: TextStyle(fontSize: 11, color: Colors.black54)),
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
                      // Filter and Search Toolbar
                      LayoutBuilder(
                        builder: (context, constraints) {
                          final isNarrow = constraints.maxWidth < 600;
                          final categoryDropdown = AppStandardDropdown<String>(
                            value: _availableLibraryCategories.contains(_selectedLibraryCategory) ? _selectedLibraryCategory : 'All',
                            items: _availableLibraryCategories,
                            itemLabel: (cat) {
                              final count = cat == 'All'
                                  ? _libraryFields.length
                                  : _libraryFields.where((f) => (f['category'] ?? '') == cat).length;
                              return '$cat ($count)';
                            },
                            labelText: 'Industry Group Filter',
                            isDense: true,
                            onChanged: (v) {
                              if (v != null) setState(() => _selectedLibraryCategory = v);
                            },
                          );

                          final searchField = TextField(
                            decoration: InputDecoration(
                              hintText: 'Search fields (name, label, code, unit)...',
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

                      // Source Filter Chips
                      Builder(builder: (context) {
                        final allAvailable = _unifiedAvailableFields;
                        final coreCount = allAvailable.where((f) => f['source'] == 'core').length;
                        final suggestionCount = allAvailable.where((f) => f['source'] == 'suggestion').length;
                        final protectedCount = allAvailable.where((f) => f['is_locked'] == true || f['is_admin_protected'] == true).length;

                        return Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            FilterChip(
                              label: Text('All (${allAvailable.length})'),
                              selected: _availableFieldSourceFilter == 'All',
                              onSelected: (_) => setState(() => _availableFieldSourceFilter = 'All'),
                              visualDensity: VisualDensity.compact,
                            ),
                            FilterChip(
                              label: Text('Core ($coreCount)'),
                              selected: _availableFieldSourceFilter == 'Core',
                              onSelected: (_) => setState(() => _availableFieldSourceFilter = 'Core'),
                              visualDensity: VisualDensity.compact,
                            ),
                            FilterChip(
                              label: Text('Suggestions ($suggestionCount)'),
                              selected: _availableFieldSourceFilter == 'Suggestion',
                              onSelected: (_) => setState(() => _availableFieldSourceFilter = 'Suggestion'),
                              visualDensity: VisualDensity.compact,
                            ),
                            if (_isSystemAdmin)
                              FilterChip(
                                avatar: Icon(Icons.lock, size: 12, color: Colors.amber.shade900),
                                label: Text('Protected ($protectedCount)', style: TextStyle(color: Colors.amber.shade900)),
                                selected: _availableFieldSourceFilter == 'Protected',
                                selectedColor: Colors.amber.shade100,
                                onSelected: (_) => setState(() => _availableFieldSourceFilter = 'Protected'),
                                visualDensity: VisualDensity.compact,
                              ),
                          ],
                        );
                      }),
                      const SizedBox(height: 8),

                      // Quick Selection Toolbar
                      Builder(builder: (context) {
                        final filtered = _unifiedAvailableFields.where((f) {
                          final code = (f['field_code'] ?? '').toString().toLowerCase();
                          final name = (f['field_name'] ?? '').toString().toLowerCase();
                          final label = (f['display_label'] ?? '').toString().toLowerCase();
                          final desc = (f['description'] ?? '').toString().toLowerCase();
                          final src = f['source'] as String? ?? 'suggestion';
                          final cat = (f['category'] ?? '').toString();
                          final isLocked = f['is_locked'] == true || f['is_admin_protected'] == true;

                          if (_availableFieldSourceFilter == 'Core' && src != 'core') return false;
                          if (_availableFieldSourceFilter == 'Suggestion' && src != 'suggestion') return false;
                          if (_availableFieldSourceFilter == 'Protected' && !isLocked) return false;

                          if (src != 'core' && _selectedLibraryCategory != 'All') {
                            if (cat != _selectedLibraryCategory && cat != 'Common Asset Fields') {
                              return false;
                            }
                          }

                          if (_librarySearch.isNotEmpty) {
                            return name.contains(_librarySearch) ||
                                label.contains(_librarySearch) ||
                                code.contains(_librarySearch) ||
                                desc.contains(_librarySearch) ||
                                cat.toLowerCase().contains(_librarySearch);
                          }
                          return true;
                        }).toList();

                        final selectedInFiltered = filtered.where((f) => _isFieldSelected(f)).length;

                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              alignment: WrapAlignment.spaceBetween,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              spacing: 8,
                              runSpacing: 6,
                              children: [
                                Text(
                                  'Showing ${filtered.length} of ${_unifiedAvailableFields.length} fields ($selectedInFiltered selected)',
                                  style: TextStyle(fontSize: 12, color: Colors.grey.shade700, fontWeight: FontWeight.w500),
                                ),
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 6,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    TextButton(
                                      onPressed: filtered.isEmpty ? null : () => _selectAllFiltered(filtered),
                                      child: const Text('Select All', style: TextStyle(fontSize: 11)),
                                    ),
                                    TextButton(
                                      onPressed: filtered.isEmpty ? null : () => _deselectAllFiltered(filtered),
                                      child: const Text('Deselect All', style: TextStyle(fontSize: 11)),
                                    ),
                                    FilledButton.icon(
                                      icon: Icon(_showCustomFieldForm ? Icons.close : Icons.add, size: 15),
                                      label: Text(_showCustomFieldForm ? 'Close Form' : 'Add Field', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                                      style: FilledButton.styleFrom(
                                        backgroundColor: Colors.teal.shade700,
                                        foregroundColor: Colors.white,
                                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                        visualDensity: VisualDensity.compact,
                                      ),
                                      onPressed: () => setState(() => _showCustomFieldForm = !_showCustomFieldForm),
                                    ),
                                    OutlinedButton.icon(
                                      key: const Key('quick_add_asset_picture_btn'),
                                      icon: Icon(
                                        _isAssetPictureEnabled ? Icons.check_circle : Icons.add_a_photo_outlined,
                                        size: 15,
                                        color: _isAssetPictureEnabled ? Colors.teal.shade800 : Colors.indigo.shade700,
                                      ),
                                      label: Text(
                                        _isAssetPictureEnabled ? 'Asset Picture Added' : 'Add Asset Picture',
                                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                                      ),
                                      onPressed: () => _toggleAssetPictureField(!_isAssetPictureEnabled),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),

                            // Custom Field Form
                            if (_showCustomFieldForm) ...[
                              Container(
                                padding: const EdgeInsets.all(14),
                                margin: const EdgeInsets.only(bottom: 10),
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
                                                    child: AppStandardDropdown<String>(
                                                      value: _fieldTypes.contains(_customFieldType) ? _customFieldType : null,
                                                      items: _fieldTypes,
                                                      itemLabel: _fieldTypeLabel,
                                                      labelText: 'Type',
                                                      isDense: true,
                                                      enableSearch: false,
                                                      onChanged: (v) {
                                                        if (v != null) {
                                                          setState(() {
                                                            _customFieldType = v;
                                                            if (v != 'date') _customFieldIsExpiryDate = false;
                                                          });
                                                        }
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
                                              child: AppStandardDropdown<String>(
                                                value: _fieldTypes.contains(_customFieldType) ? _customFieldType : null,
                                                items: _fieldTypes,
                                                itemLabel: _fieldTypeLabel,
                                                labelText: 'Type',
                                                isDense: true,
                                                enableSearch: false,
                                                onChanged: (v) {
                                                  if (v != null) {
                                                    setState(() {
                                                      _customFieldType = v;
                                                      if (v != 'date') _customFieldIsExpiryDate = false;
                                                    });
                                                  }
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
                                        Wrap(
                                          spacing: 12,
                                          runSpacing: 4,
                                          crossAxisAlignment: WrapCrossAlignment.center,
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
                                            if (_customFieldType == 'date')
                                              InkWell(
                                                onTap: () => setState(() => _customFieldIsExpiryDate = !_customFieldIsExpiryDate),
                                                child: Row(
                                                  mainAxisSize: MainAxisSize.min,
                                                  children: [
                                                    Checkbox(
                                                      value: _customFieldIsExpiryDate,
                                                      onChanged: (v) => setState(() => _customFieldIsExpiryDate = v ?? false),
                                                    ),
                                                    const Text('Indicates Expiry Date', style: TextStyle(fontSize: 13)),
                                                  ],
                                                ),
                                              ),
                                            Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Checkbox(
                                                  value: _saveCustomFieldToLibrary,
                                                  onChanged: (v) => setState(() => _saveCustomFieldToLibrary = v ?? false),
                                                ),
                                                const Text('Save to Central Field Lookup for reuse', style: TextStyle(fontSize: 13)),
                                              ],
                                            ),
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
                            ],

                            // Unified Chips Scrollable Area
                            Container(
                              constraints: const BoxConstraints(maxHeight: 260),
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
                                          children: filtered.map((f) {
                                            final isSel = _isFieldSelected(f);
                                            final isCore = f['source'] == 'core';
                                            final code = (f['field_code'] ?? f['code'] ?? '').toString().toLowerCase();
                                            final isLocked = _protectedFieldCodes.contains(code) || f['is_locked'] == true || f['is_admin_protected'] == true;
                                            final label = (f['display_label'] ?? f['field_name'] ?? f['name'] ?? code).toString();
                                            final type = (f['field_type'] ?? f['data_type'] ?? 'text').toString();
                                            final unit = f['unit'] != null && f['unit'].toString().isNotEmpty ? ' (${f['unit']})' : '';

                                            return Tooltip(
                                              message: isLocked && _isSystemAdmin
                                                  ? 'Admin Protected Default (Mandatory across all categories)'
                                                  : (f['description'] ?? '$label • $type$unit'),
                                              child: FilterChip(
                                                avatar: (isLocked && _isSystemAdmin)
                                                    ? Icon(Icons.lock, size: 14, color: Colors.amber.shade900)
                                                    : Icon(
                                                        isSel ? Icons.check_circle : (isCore ? Icons.view_headline : Icons.tune),
                                                        size: 14,
                                                        color: isSel
                                                            ? (isCore ? Colors.indigo.shade800 : Colors.teal.shade800)
                                                            : Colors.grey.shade600,
                                                      ),
                                                label: Text(
                                                  '${isCore ? "[Core] " : "[Suggestion] "}$label ($type$unit)',
                                                  style: TextStyle(
                                                    fontSize: 12,
                                                    fontWeight: isSel ? FontWeight.bold : FontWeight.normal,
                                                    color: isLocked && _isSystemAdmin
                                                        ? Colors.amber.shade900
                                                        : (isSel ? (isCore ? Colors.indigo.shade900 : Colors.teal.shade900) : Colors.black87),
                                                  ),
                                                ),
                                                selected: isLocked ? true : isSel,
                                                selectedColor: isLocked && _isSystemAdmin
                                                    ? Colors.amber.shade100
                                                    : (isCore ? Colors.indigo.shade100 : Colors.teal.shade100),
                                                checkmarkColor: isCore ? Colors.indigo.shade800 : Colors.teal.shade800,
                                                visualDensity: VisualDensity.compact,
                                                onSelected: (_) => _toggleUnifiedField(f),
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

                    // ── Subsection 2.2: Configured Asset Fields (Unified) ────────────────
                    _buildSubSectionHeader(
                      icon: Icons.list_alt,
                      title: '2.2 Configured Asset Fields (${_unifiedConfiguredFields.length})',
                      subtitle: 'Active fields configured for this category (Core, Suggestion, and Custom)',
                    ),
                    const SizedBox(height: 12),

                    if (_unifiedConfiguredFields.isEmpty)
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(color: Colors.grey.shade100, borderRadius: BorderRadius.circular(8)),
                        child: const Center(
                          child: Text('No asset fields configured yet. Select fields from standard core or library above.', style: TextStyle(color: Colors.grey)),
                        ),
                      )
                    else
                      ..._unifiedConfiguredFields.asMap().entries.map((entry) {
                        final idx = entry.key;
                        final f = entry.value;
                        final code = (f['field_code'] as String? ?? '').toLowerCase();
                        final isLocked = _protectedFieldCodes.contains(code) || f['is_locked'] == true || f['is_admin_protected'] == true;
                        final src = (f['source'] as String? ?? 'custom').toLowerCase();
                        final isReq = isLocked || f['is_required'] == true;

                        Color srcColor;
                        Color srcBg;
                        String srcLabel;
                        if (src == 'core') {
                          srcColor = Colors.indigo.shade800;
                          srcBg = Colors.indigo.shade50;
                          srcLabel = 'Core';
                        } else if (src == 'library' || src == 'suggestion') {
                          srcColor = Colors.teal.shade800;
                          srcBg = Colors.teal.shade50;
                          srcLabel = 'Suggestion';
                        } else {
                          srcColor = Colors.amber.shade900;
                          srcBg = Colors.amber.shade100;
                          srcLabel = 'Custom';
                        }

                        return Card(
                          margin: const EdgeInsets.only(bottom: 8),
                          color: isLocked && _isSystemAdmin ? Colors.amber.shade50.withValues(alpha: 0.35) : null,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                            side: BorderSide(
                              color: isLocked && _isSystemAdmin ? Colors.amber.shade300 : Colors.grey.shade200,
                              width: isLocked && _isSystemAdmin ? 1.2 : 1.0,
                            ),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    CircleAvatar(
                                      radius: 13,
                                      backgroundColor: isLocked && _isSystemAdmin ? Colors.amber.shade100 : srcBg,
                                      child: isLocked && _isSystemAdmin
                                          ? Icon(Icons.lock, size: 13, color: Colors.amber.shade900)
                                          : Text(
                                              '${idx + 1}',
                                              style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: srcColor),
                                            ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Wrap(
                                        spacing: 6,
                                        runSpacing: 4,
                                        crossAxisAlignment: WrapCrossAlignment.center,
                                        children: [
                                          Text(
                                            f['field_name'] ?? '',
                                            style: TextStyle(
                                              fontWeight: FontWeight.w600,
                                              fontSize: 13,
                                              color: isLocked && _isSystemAdmin ? Colors.brown.shade900 : Colors.black87,
                                            ),
                                          ),
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: srcBg,
                                              borderRadius: BorderRadius.circular(4),
                                              border: Border.all(color: srcColor.withValues(alpha: 0.4)),
                                            ),
                                            child: Text(
                                              srcLabel == 'Core' ? 'Standard' : srcLabel,
                                              style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: srcColor),
                                            ),
                                          ),
                                          if ((f['field_code'] ?? '').toString().toLowerCase() == 'purchase_cost' ||
                                              (f['field_code'] ?? '').toString().toLowerCase() == 'common_landed_cost' ||
                                              (f['field_code'] ?? '').toString().toLowerCase() == 'salvage_value')
                                            Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                              decoration: BoxDecoration(
                                                color: Colors.indigo.shade50,
                                                borderRadius: BorderRadius.circular(4),
                                                border: Border.all(color: Colors.indigo.shade200),
                                              ),
                                              child: Text(
                                                'Asset Valuation',
                                                style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.indigo.shade800),
                                              ),
                                            ),
                                          if ((f['field_type']?.toString().toLowerCase() ?? '') == 'date' && _isFieldExpiryDate(f))
                                            Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                              decoration: BoxDecoration(
                                                color: Colors.deepOrange.shade50,
                                                borderRadius: BorderRadius.circular(4),
                                                border: Border.all(color: Colors.deepOrange.shade300),
                                              ),
                                              child: Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  Icon(Icons.event_available, size: 10, color: Colors.deepOrange.shade800),
                                                  const SizedBox(width: 3),
                                                  Text(
                                                    'Expiry Date',
                                                    style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.deepOrange.shade800),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          if (isLocked && _isSystemAdmin)
                                            Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                              decoration: BoxDecoration(
                                                color: Colors.amber.shade100,
                                                borderRadius: BorderRadius.circular(4),
                                                border: Border.all(color: Colors.amber.shade400),
                                              ),
                                              child: Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  Icon(Icons.lock, size: 10, color: Colors.amber.shade900),
                                                  const SizedBox(width: 3),
                                                  Text(
                                                    'Admin Protected',
                                                    style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.amber.shade900),
                                                  ),
                                                ],
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  'Type: ${f['field_type']}${f['unit'] != null && f['unit'].toString().isNotEmpty ? ' (${f['unit']})' : ''} • ${isReq ? 'Required' : 'Optional'}',
                                  style: TextStyle(fontSize: 11, color: Colors.grey.shade700),
                                ),
                                const SizedBox(height: 6),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 6,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Checkbox(
                                          value: isReq,
                                          visualDensity: VisualDensity.compact,
                                          onChanged: isLocked ? null : (v) => _toggleFieldRequired(f, v ?? false),
                                        ),
                                        Text(
                                          'Required',
                                          style: TextStyle(
                                            fontSize: 11,
                                            color: isLocked && _isSystemAdmin ? Colors.amber.shade900 : null,
                                            fontWeight: isLocked ? FontWeight.bold : FontWeight.normal,
                                          ),
                                        ),
                                      ],
                                    ),
                                    if ((f['field_type']?.toString().toLowerCase() ?? '') == 'date')
                                      InkWell(
                                        onTap: () => _toggleFieldExpiry(f, !_isFieldExpiryDate(f)),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Checkbox(
                                              value: _isFieldExpiryDate(f),
                                              visualDensity: VisualDensity.compact,
                                              onChanged: (v) => _toggleFieldExpiry(f, v ?? false),
                                            ),
                                            Text(
                                              'Expiry Date',
                                              style: TextStyle(
                                                fontSize: 11,
                                                fontWeight: _isFieldExpiryDate(f) ? FontWeight.bold : FontWeight.normal,
                                                color: _isFieldExpiryDate(f) ? Colors.deepOrange.shade800 : Colors.grey.shade700,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    if (!isLocked)
                                      OutlinedButton.icon(
                                        icon: const Icon(Icons.edit_outlined, size: 14),
                                        label: const Text('Edit', style: TextStyle(fontSize: 11)),
                                        style: OutlinedButton.styleFrom(
                                          visualDensity: VisualDensity.compact,
                                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                        ),
                                        onPressed: () => _showEditCategoryFieldDialog(f),
                                      ),
                                    if (_isSystemAdmin)
                                      isLocked
                                          ? OutlinedButton.icon(
                                              icon: Icon(Icons.lock_open, size: 14, color: Colors.orange.shade900),
                                              label: const Text('Remove Protection', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                                              style: OutlinedButton.styleFrom(
                                                foregroundColor: Colors.orange.shade900,
                                                side: BorderSide(color: Colors.orange.shade400),
                                                backgroundColor: Colors.orange.shade50,
                                                visualDensity: VisualDensity.compact,
                                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                              ),
                                              onPressed: () => _toggleLockField(f),
                                            )
                                          : FilledButton.icon(
                                              icon: const Icon(Icons.lock, size: 14),
                                              label: const Text('Protect', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                                              style: FilledButton.styleFrom(
                                                backgroundColor: Colors.teal.shade700,
                                                foregroundColor: Colors.white,
                                                visualDensity: VisualDensity.compact,
                                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                              ),
                                              onPressed: () => _toggleLockField(f),
                                            ),
                                    if (!isLocked)
                                      IconButton(
                                        icon: const Icon(Icons.delete_outline, size: 18, color: Colors.red),
                                        tooltip: 'Remove Field',
                                        visualDensity: VisualDensity.compact,
                                        onPressed: () => _removeConfiguredField(f),
                                      ),
                                  ],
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
                                InkWell(
                                  onTap: () => setState(() => _customDocTrackExpiry = !_customDocTrackExpiry),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Checkbox(
                                        value: _customDocTrackExpiry,
                                        onChanged: (v) => setState(() => _customDocTrackExpiry = v ?? false),
                                      ),
                                      const Text('Indicate Expiry Date', style: TextStyle(fontSize: 13)),
                                    ],
                                  ),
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
                            title: Row(
                              children: [
                                Expanded(
                                  child: Text(d['document_name'] ?? '', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                                ),
                                if (d['track_expiry'] == true)
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: Colors.amber.shade50,
                                      borderRadius: BorderRadius.circular(4),
                                      border: Border.all(color: Colors.amber.shade400),
                                    ),
                                    child: Text(
                                      'Expiry Tracked',
                                      style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.amber.shade900),
                                    ),
                                  ),
                              ],
                            ),
                            subtitle: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text('Code: ${d['document_code']} • Indicate Expiry Date: ${d['track_expiry'] == true ? "Yes" : "No"}'),
                                Padding(
                                  padding: const EdgeInsets.only(top: 2),
                                  child: InkWell(
                                    onTap: () => setState(() => d['track_expiry'] = !(d['track_expiry'] == true)),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        SizedBox(
                                          width: 24,
                                          height: 24,
                                          child: Checkbox(
                                            value: d['track_expiry'] == true,
                                            visualDensity: VisualDensity.compact,
                                            onChanged: (v) => setState(() => d['track_expiry'] = v ?? false),
                                          ),
                                        ),
                                        const SizedBox(width: 4),
                                        Text(
                                          'Indicate Expiry Date',
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: d['track_expiry'] == true ? FontWeight.bold : FontWeight.normal,
                                            color: d['track_expiry'] == true ? Colors.amber.shade900 : Colors.grey.shade700,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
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
                      Container(
                        padding: const EdgeInsets.all(10),
                        margin: const EdgeInsets.only(bottom: 12),
                        decoration: BoxDecoration(
                          color: Colors.blue.shade50,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.blue.shade200),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(Icons.info_outline, size: 18, color: Colors.blue.shade800),
                            const SizedBox(width: 8),
                            const Expanded(
                              child: Text(
                                'Maintenance expenses (Service Items & Particulars) are entered and automatically totalled in Log Maintenance. Add only operational/inspection fields here.',
                                style: TextStyle(fontSize: 12, color: Colors.black87),
                              ),
                            ),
                          ],
                        ),
                      ),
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
                                              child: AppStandardDropdown<String>(
                                                value: _fieldTypes.contains(_customMaintFieldType) ? _customMaintFieldType : null,
                                                items: _fieldTypes,
                                                itemLabel: _fieldTypeLabel,
                                                labelText: 'Type',
                                                isDense: true,
                                                enableSearch: false,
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
                                        child: AppStandardDropdown<String>(
                                          value: _fieldTypes.contains(_customMaintFieldType) ? _customMaintFieldType : null,
                                          items: _fieldTypes,
                                          itemLabel: _fieldTypeLabel,
                                          labelText: 'Type',
                                          isDense: true,
                                          enableSearch: false,
                                          onChanged: (v) {
                                            if (v != null) {
                                              setState(() {
                                                _customMaintFieldType = v;
                                                if (v != 'date') _customMaintFieldIsExpiryDate = false;
                                              });
                                            }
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
                                  Wrap(
                                    spacing: 12,
                                    runSpacing: 4,
                                    crossAxisAlignment: WrapCrossAlignment.center,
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
                                      if (_customMaintFieldType == 'date')
                                        InkWell(
                                          onTap: () => setState(() => _customMaintFieldIsExpiryDate = !_customMaintFieldIsExpiryDate),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Checkbox(
                                                value: _customMaintFieldIsExpiryDate,
                                                onChanged: (v) => setState(() => _customMaintFieldIsExpiryDate = v ?? false),
                                              ),
                                              const Text('Indicates Expiry Date', style: TextStyle(fontSize: 13)),
                                            ],
                                          ),
                                        ),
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
                              title: Row(
                                children: [
                                  Expanded(
                                    child: Text(mf['field_name'] ?? '', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                                  ),
                                  if ((mf['field_type']?.toString().toLowerCase() ?? '') == 'date' && _isFieldExpiryDate(mf))
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: Colors.deepOrange.shade50,
                                        borderRadius: BorderRadius.circular(4),
                                        border: Border.all(color: Colors.deepOrange.shade300),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(Icons.event_available, size: 10, color: Colors.deepOrange.shade800),
                                          const SizedBox(width: 3),
                                          Text(
                                            'Expiry Date',
                                            style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.deepOrange.shade800),
                                          ),
                                        ],
                                      ),
                                    ),
                                ],
                              ),
                              subtitle: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text('Code: ${mf['field_code']} • Type: ${mf['field_type']}${mf['unit'] != null ? ' (${mf['unit']})' : ''}'),
                                  if ((mf['field_type']?.toString().toLowerCase() ?? '') == 'date')
                                    Padding(
                                      padding: const EdgeInsets.only(top: 2),
                                      child: InkWell(
                                        onTap: () => setState(() => mf['is_expiry_date'] = !_isFieldExpiryDate(mf)),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            SizedBox(
                                              width: 24,
                                              height: 24,
                                              child: Checkbox(
                                                value: _isFieldExpiryDate(mf),
                                                visualDensity: VisualDensity.compact,
                                                onChanged: (v) => setState(() => mf['is_expiry_date'] = v ?? false),
                                              ),
                                            ),
                                            const SizedBox(width: 4),
                                            Text(
                                              'Indicates Expiry Date',
                                              style: TextStyle(
                                                fontSize: 11,
                                                fontWeight: _isFieldExpiryDate(mf) ? FontWeight.bold : FontWeight.normal,
                                                color: _isFieldExpiryDate(mf) ? Colors.deepOrange.shade800 : Colors.grey.shade700,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                ],
                              ),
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
                                  InkWell(
                                    onTap: () => setState(() => _customMaintDocTrackExpiry = !_customMaintDocTrackExpiry),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Checkbox(
                                          value: _customMaintDocTrackExpiry,
                                          onChanged: (v) => setState(() => _customMaintDocTrackExpiry = v ?? false),
                                        ),
                                        const Text('Indicate Expiry Date', style: TextStyle(fontSize: 13)),
                                      ],
                                    ),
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
                              title: Row(
                                children: [
                                  Expanded(
                                    child: Text(md['document_name'] ?? '', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                                  ),
                                  if (md['track_expiry'] == true)
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: Colors.amber.shade50,
                                        borderRadius: BorderRadius.circular(4),
                                        border: Border.all(color: Colors.amber.shade400),
                                      ),
                                      child: Text(
                                        'Expiry Tracked',
                                        style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.amber.shade900),
                                      ),
                                    ),
                                ],
                              ),
                              subtitle: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text('Code: ${md['document_code']} • Multiple: ${md['allow_multiple'] == true ? "Yes" : "No"} • Indicate Expiry Date: ${md['track_expiry'] == true ? "Yes" : "No"}'),
                                  Padding(
                                    padding: const EdgeInsets.only(top: 2),
                                    child: InkWell(
                                      onTap: () => setState(() => md['track_expiry'] = !(md['track_expiry'] == true)),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          SizedBox(
                                            width: 24,
                                            height: 24,
                                            child: Checkbox(
                                              value: md['track_expiry'] == true,
                                              visualDensity: VisualDensity.compact,
                                              onChanged: (v) => setState(() => md['track_expiry'] = v ?? false),
                                            ),
                                          ),
                                          const SizedBox(width: 4),
                                          Text(
                                            'Indicate Expiry Date',
                                            style: TextStyle(
                                              fontSize: 11,
                                              fontWeight: md['track_expiry'] == true ? FontWeight.bold : FontWeight.normal,
                                              color: md['track_expiry'] == true ? Colors.amber.shade900 : Colors.grey.shade700,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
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
            const SizedBox(height: 24),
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
