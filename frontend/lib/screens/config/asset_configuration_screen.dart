import 'dart:convert';
import 'package:flutter/material.dart';
import '../../services/asset_config_service.dart';
import '../../services/format_service.dart';
import '../../services/inapp_notification_service.dart';
import '../../widgets/styled_tab_bar.dart';
import '../../widgets/app_standard_dropdown.dart';
import '../../widgets/form_validation_helper.dart';
import 'asset_category_create_screen.dart';

/// Unified Asset Configuration Screen
/// Under Settings & Config -> Asset Configuration.
/// Provides a unified, single-destination category management experience.
class AssetConfigurationScreen extends StatefulWidget {
  final int initialTabIndex; // 0: Categories, 1: Asset Fields
  const AssetConfigurationScreen({super.key, this.initialTabIndex = 0});

  @override
  State<AssetConfigurationScreen> createState() => _AssetConfigurationScreenState();
}

class _AssetConfigurationScreenState extends State<AssetConfigurationScreen> {
  final AssetConfigService _configService = AssetConfigService();
  bool _isLoading = true;
  bool _isLoadingCoreFields = false;
  bool _isAdmin = false;
  int? _isDeletingId;
  String _statusFilter = 'active'; // 'active' or 'archived'
  List<Map<String, dynamic>> _assetTypes = [];
  String _searchQuery = '';
  List<Map<String, dynamic>> _coreFields = [];
  List<Map<String, dynamic>> _libraryCatalogFields = [];
  List<Map<String, dynamic>> _allLookupFields = [];
  String _assetFieldFilter = 'All';
  String _assetFieldSearch = '';
  String _selectedIndustryGroupFilter = 'All';
  String _activeStatusFilter = 'Active'; // 'Active', 'Inactive', 'All'
  Set<String> _protectedFieldCodes = {'asset_code', 'name'};

  static const List<String> _industryGroups = [
    'All',
    'Common Asset Fields',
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
  ];

  static const List<Map<String, dynamic>> _defaultFallbackCoreFields = [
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

  @override
  void initState() {
    super.initState();
    _loadCategories();
    _loadCoreFields();
    _checkAdminStatus();
  }

  Future<void> _checkAdminStatus() async {
    if (!mounted) return;
    setState(() => _isAdmin = _configService.checkIsSystemAdminSync(context));

    try {
      final isSys = await _configService.checkIsSystemAdmin(context);
      if (mounted) {
        setState(() => _isAdmin = isSys);
      }
    } catch (e) {
      debugPrint('[AssetConfigurationScreen] Error checking admin status: $e');
      if (mounted) setState(() => _isAdmin = false);
    }
  }

  Future<void> _loadCoreFields() async {
    setState(() => _isLoadingCoreFields = true);
    try {
      final data = await _configService.getDefaultCoreFields();
      if (!mounted) return;
      final rawCodes = (data?['protected_field_codes'] as List?) ?? ['asset_code', 'name'];
      _protectedFieldCodes = rawCodes.map((c) => c.toString().trim().toLowerCase()).toSet();

      final lib = await _configService.getLookupLibrary(includeCore: true, includeInactive: true);
      if (!mounted) return;
      setState(() {
        if (lib.isNotEmpty) {
          _allLookupFields = lib;
          _coreFields = lib.where((f) => (f['source'] == 'core' || f['category'] == 'Core Configuration Fields')).toList();
          _libraryCatalogFields = lib.where((f) => (f['source'] != 'core' && f['category'] != 'Core Configuration Fields')).toList();
        } else {
          final rawFields = (data?['core_fields'] as List?) ?? [];
          if (rawFields.isNotEmpty) {
            _coreFields = rawFields.map((f) => Map<String, dynamic>.from(f as Map)).toList();
          } else {
            _coreFields = _defaultFallbackCoreFields.map((f) {
              final fCopy = Map<String, dynamic>.from(f);
              final code = (fCopy['field_code'] as String).toLowerCase();
              final isProt = _protectedFieldCodes.contains(code);
              fCopy['is_locked'] = isProt;
              fCopy['is_admin_protected'] = isProt;
              if (isProt) fCopy['is_required'] = true;
              return fCopy;
            }).toList();
          }
          _allLookupFields = [..._coreFields];
        }
        _isLoadingCoreFields = false;
      });
    } catch (e) {
      debugPrint('[AssetConfigurationScreen] Error loading lookup fields: $e');
      if (mounted) {
        setState(() {
          _coreFields = _defaultFallbackCoreFields.map((f) => Map<String, dynamic>.from(f)).toList();
          _allLookupFields = [..._coreFields];
          _isLoadingCoreFields = false;
        });
      }
    }
  }

  Future<void> _confirmAndToggleCoreFieldProtection(String code, String name, bool currentlyProtected) async {
    if (!_isAdmin) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Permission denied: Only authorized System Level Administrators can designate or modify protected default fields.'),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }

    if (currentlyProtected) {
      final confirm = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Row(
            children: [
              Icon(Icons.lock_open, color: Colors.orange.shade800),
              const SizedBox(width: 8),
              const Expanded(
                child: Text('Remove Admin Protection?', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
              ),
            ],
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Are you sure you want to remove Admin Protection from "$name"?\n\n'
                  'Once removed from protected defaults, users will be able to remove or omit this core field from asset categories.',
                  style: const TextStyle(fontSize: 13, height: 1.4),
                ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Colors.orange.shade50,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: Colors.orange.shade200),
                ),
                child: Row(
                  children: [
                    Icon(Icons.warning_amber_rounded, size: 16, color: Colors.orange.shade900),
                    const SizedBox(width: 6),
                    const Expanded(
                      child: Text(
                        'This update applies immediately across all companies and asset categories.',
                        style: TextStyle(fontSize: 11, color: Colors.brown, fontWeight: FontWeight.w500),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Colors.orange.shade800),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Remove Admin Protection'),
            ),
          ],
        ),
      );
      if (confirm != true) return;
    } else {
      final confirm = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Row(
            children: [
              Icon(Icons.lock, color: Colors.teal.shade800),
              const SizedBox(width: 8),
              const Expanded(
                child: Text('Make Admin Protected?', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
              ),
            ],
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Designating "$name" as an Admin-Protected Default will make it permanently mandatory for all users across all asset categories.\n\n'
                  'No user will be able to remove or alter its data type in any category configuration.',
                  style: const TextStyle(fontSize: 13, height: 1.4),
                ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Colors.teal.shade50,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: Colors.teal.shade200),
                ),
                child: Row(
                  children: [
                    Icon(Icons.shield_outlined, size: 16, color: Colors.teal.shade900),
                    const SizedBox(width: 6),
                    const Expanded(
                      child: Text(
                        'Enforced in both Flutter UI and FastAPI backend with HTTP 403/400 protection.',
                        style: TextStyle(fontSize: 11, color: Colors.teal, fontWeight: FontWeight.w500),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Colors.teal.shade700),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Make Admin Protected'),
            ),
          ],
        ),
      );
      if (confirm != true) return;
    }

    final newCodes = Set<String>.from(_protectedFieldCodes);
    if (currentlyProtected) {
      newCodes.remove(code);
    } else {
      newCodes.add(code);
    }

    try {
      final success = await _configService.updateDefaultCoreFields(newCodes.toList());
      if (success) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                currentlyProtected
                    ? 'Admin Protection removed from "$name".'
                    : 'Field "$name" is now marked as Admin Protected.',
              ),
              backgroundColor: Colors.teal.shade800,
              duration: const Duration(seconds: 3),
            ),
          );
        }
        await _loadCoreFields();
        await _loadCategories();
      } else {
        throw Exception('Server returned error while updating defaults.');
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to update protection status: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  Future<void> _loadCategories() async {
    setState(() => _isLoading = true);
    final types = await _configService.getAssetTypes(includeInactive: true);
    if (!mounted) return;
    setState(() {
      _assetTypes = types;
      _isLoading = false;
    });
  }

  Future<void> _handleDeleteCategory(Map<String, dynamic> type) async {
    if (_isDeletingId != null) return;
    final catId = type['id'] as int;
    final catName = type['name'] ?? 'Category';
    final isActive = type['is_active'] != false;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            Icon(Icons.warning_amber_rounded, color: Colors.red.shade700, size: 24),
            const SizedBox(width: 8),
            Expanded(child: Text(isActive ? 'Delete / Archive "$catName"?' : 'Permanently Delete "$catName"?')),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Are you sure you want to remove "$catName"?',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.amber.shade50,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.amber.shade200),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: const [
                    Text(
                      '• Operational Safeguard:',
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Colors.brown),
                    ),
                    SizedBox(height: 4),
                    Text(
                      'If this category has registered assets, documents, field values, or operational history, '
                      'it will be safely archived (deactivated) to protect all statutory compliance records and version snapshots.',
                      style: TextStyle(fontSize: 12, color: Colors.black87),
                    ),
                    SizedBox(height: 6),
                    Text(
                      'If it has zero dependent records, it will be permanently deleted from the database.',
                      style: TextStyle(fontSize: 12, color: Colors.black87),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Shared Central Field Library definitions are always protected and never deleted.',
                style: TextStyle(fontSize: 11, fontStyle: FontStyle.italic, color: Colors.grey),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Confirm Remove'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    setState(() => _isDeletingId = catId);
    final res = await _configService.deleteAssetType(catId);
    if (!mounted) return;
    setState(() => _isDeletingId = null);

    if (res['success'] == true) {
      final action = res['action']?.toString().toLowerCase() ?? 'deleted';
      final isArchived = action == 'archived' || action == 'deactivated';
      final msg = res['message'] ?? (isArchived ? 'Category archived successfully.' : 'Category permanently deleted.');

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(msg),
          backgroundColor: isArchived ? Colors.orange.shade800 : Colors.green.shade700,
          duration: const Duration(seconds: 4),
        ),
      );
      await _loadCategories();
    } else {
      final errMsg = res['error'] ?? 'Failed to delete category.';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(errMsg),
          backgroundColor: Colors.red.shade700,
          duration: const Duration(seconds: 5),
        ),
      );
    }
  }

  Future<void> _handleReactivateCategory(Map<String, dynamic> type) async {
    if (_isDeletingId != null) return;
    final catId = type['id'] as int;
    final catName = type['name'] ?? 'Category';

    setState(() => _isDeletingId = catId);
    final res = await _configService.reactivateAssetType(catId);
    if (!mounted) return;
    setState(() => _isDeletingId = null);

    if (res['success'] == true) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res['message'] ?? 'Category "$catName" reactivated successfully.'),
          backgroundColor: Colors.green.shade700,
          duration: const Duration(seconds: 4),
        ),
      );
      await _loadCategories();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res['error'] ?? 'Failed to reactivate category.'),
          backgroundColor: Colors.red.shade700,
          duration: const Duration(seconds: 5),
        ),
      );
    }
  }

  Future<void> _showCategoryDetailsDialog(Map<String, dynamic> type) async {
    final typeId = type['id'] as int;

    showDialog(
      context: context,
      builder: (ctx) => FutureBuilder<Map<String, dynamic>?>(
        future: _configService.getCategoryFullConfig(typeId),
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const AlertDialog(
              content: SizedBox(
                height: 120,
                child: Center(child: CircularProgressIndicator()),
              ),
            );
          }

          final fullConfig = snapshot.data;
          final cat = fullConfig?['category'] ?? type;
          final coreFields = (fullConfig?['core_fields'] as List?) ?? [];
          final assetFields = (fullConfig?['asset_fields'] as List?) ?? [];
          final assetDocs = (fullConfig?['asset_document_requirements'] as List?) ?? [];
          final maintFields = (fullConfig?['maintenance_fields'] as List?) ?? [];
          final maintDocs = (fullConfig?['maintenance_document_requirements'] as List?) ?? [];
          final versions = (fullConfig?['versions'] as List?) ?? [];
          final isMaintEnabled = cat['is_maintenance_enabled'] == true || cat['is_maintenance_enabled'] == 1;

          return AlertDialog(
            title: Row(
              children: [
                CircleAvatar(
                  backgroundColor: Colors.teal.shade50,
                  child: Icon(_getIconData(cat['icon']), color: Colors.teal.shade700),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(cat['name'] ?? 'Category', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                      Text(
                        'Code: ${cat['code'] ?? '-'} • Group: ${cat['category'] ?? 'General'} • Scope: ${cat['scope'] ?? 'organization'}',
                        style: TextStyle(color: Colors.grey.shade600, fontSize: 11),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: Colors.purple.shade50,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: Colors.purple.shade200),
                  ),
                  child: Text('V${cat['current_version'] ?? 1}', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.purple.shade800)),
                ),
              ],
            ),
            content: SizedBox(
              width: 650,
              height: 520,
              child: DefaultTabController(
                length: 4,
                child: Column(
                  children: [
                    const AppStyledTabBar(
                      isSecondary: true,
                      accentColor: Colors.teal,
                      tabs: [
                        Tab(text: 'Asset Fields'),
                        Tab(text: 'Document Rules'),
                        Tab(text: 'Maintenance Config'),
                        Tab(text: 'Version History'),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Expanded(
                      child: TabBarView(
                        children: [
                          // 1. Unified Asset Fields (All Category Fields in ONE list)
                          () {
                            final List<Map<String, dynamic>> unifiedFields = [
                              ...coreFields.map((f) {
                                final m = Map<String, dynamic>.from(f);
                                m['source'] = 'core';
                                return m;
                              }),
                              ...assetFields.map((f) {
                                final m = Map<String, dynamic>.from(f);
                                m['source'] = f['lookup_field_id'] != null ? 'library' : 'custom';
                                return m;
                              }),
                            ];

                            if (unifiedFields.isEmpty) {
                              return const Center(child: Text('No asset fields configured.'));
                            }

                            return ListView(
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                  margin: const EdgeInsets.only(bottom: 8),
                                  decoration: BoxDecoration(
                                    color: Colors.teal.shade50,
                                    borderRadius: BorderRadius.circular(6),
                                    border: Border.all(color: Colors.teal.shade200),
                                  ),
                                  child: Row(
                                    children: [
                                      Icon(Icons.tune, size: 16, color: Colors.teal.shade900),
                                      const SizedBox(width: 8),
                                      Text(
                                        'Asset Fields (${unifiedFields.length})',
                                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.teal.shade900),
                                      ),
                                    ],
                                  ),
                                ),
                                ...unifiedFields.map((f) {
                                  final code = (f['field_code'] as String? ?? '').toLowerCase();
                                  final isLocked = _protectedFieldCodes.contains(code) || f['is_locked'] == true || f['is_admin_protected'] == true;
                                  final source = f['source'] ?? 'custom';
                                  final name = f['field_name'] ?? code;
                                  final type = f['field_type'] ?? 'text';
                                  final unit = f['unit'] != null ? ' (${f['unit']})' : '';

                                  return Card(
                                    margin: const EdgeInsets.only(bottom: 6),
                                    color: isLocked ? Colors.amber.shade50.withValues(alpha: 0.4) : null,
                                    child: ListTile(
                                      dense: true,
                                      leading: CircleAvatar(
                                        radius: 12,
                                        backgroundColor: isLocked
                                            ? Colors.amber.shade100
                                            : (source == 'core' ? Colors.indigo.shade100 : Colors.teal.shade100),
                                        child: isLocked
                                            ? Icon(Icons.lock, size: 12, color: Colors.amber.shade900)
                                            : (source == 'core'
                                                ? Icon(Icons.view_headline, size: 12, color: Colors.indigo.shade800)
                                                : Icon(Icons.tune, size: 12, color: Colors.teal.shade800)),
                                      ),
                                      title: Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              name,
                                              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                                            ),
                                          ),
                                          // Source Pill Badge
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                            margin: const EdgeInsets.only(right: 6),
                                            decoration: BoxDecoration(
                                              color: source == 'core'
                                                  ? Colors.indigo.shade50
                                                  : (source == 'library' ? Colors.teal.shade50 : Colors.purple.shade50),
                                              borderRadius: BorderRadius.circular(4),
                                              border: Border.all(
                                                color: source == 'core'
                                                    ? Colors.indigo.shade200
                                                    : (source == 'library' ? Colors.teal.shade200 : Colors.purple.shade200),
                                              ),
                                            ),
                                            child: Text(
                                              source == 'core' ? 'Core' : (source == 'library' ? 'Library' : 'Custom'),
                                              style: TextStyle(
                                                fontSize: 9,
                                                fontWeight: FontWeight.bold,
                                                color: source == 'core'
                                                    ? Colors.indigo.shade800
                                                    : (source == 'library' ? Colors.teal.shade800 : Colors.purple.shade800),
                                              ),
                                            ),
                                          ),
                                          if ((f['field_type']?.toString().toLowerCase() == 'date') && _isFieldExpiryDate(Map<String, dynamic>.from(f)))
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
                                          if (isLocked)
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
                                      subtitle: Text('Code: $code • Type: $type$unit'),
                                      trailing: _isAdmin
                                          ? (isLocked
                                              ? OutlinedButton.icon(
                                                  icon: Icon(Icons.lock_open, size: 12, color: Colors.orange.shade900),
                                                  label: const Text('Remove Admin Protection', style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold)),
                                                  style: OutlinedButton.styleFrom(
                                                    foregroundColor: Colors.orange.shade900,
                                                    side: BorderSide(color: Colors.orange.shade400),
                                                    backgroundColor: Colors.orange.shade50,
                                                    visualDensity: VisualDensity.compact,
                                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                                  ),
                                                  onPressed: () async {
                                                    await _confirmAndToggleCoreFieldProtection(code, name, true);
                                                    if (ctx.mounted) {
                                                      Navigator.pop(ctx);
                                                      _showCategoryDetailsDialog(type);
                                                    }
                                                  },
                                                )
                                              : FilledButton.icon(
                                                  icon: const Icon(Icons.lock, size: 12),
                                                  label: const Text('Make Admin Protected', style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold)),
                                                  style: FilledButton.styleFrom(
                                                    backgroundColor: Colors.teal.shade700,
                                                    foregroundColor: Colors.white,
                                                    visualDensity: VisualDensity.compact,
                                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                                  ),
                                                  onPressed: () async {
                                                    await _confirmAndToggleCoreFieldProtection(code, name, false);
                                                    if (ctx.mounted) {
                                                      Navigator.pop(ctx);
                                                      _showCategoryDetailsDialog(type);
                                                    }
                                                  },
                                                ))
                                          : (isLocked
                                              ? const Tooltip(
                                                  message: 'Admin Protected: Mandatory',
                                                  child: Padding(
                                                    padding: EdgeInsets.symmetric(horizontal: 6),
                                                    child: Icon(Icons.lock, size: 16, color: Colors.grey),
                                                  ),
                                                )
                                              : (f['is_required'] == true
                                                  ? const Chip(label: Text('Required', style: TextStyle(fontSize: 9, color: Colors.red)), visualDensity: VisualDensity.compact)
                                                  : null)),
                                    ),
                                  );
                                }),
                              ],
                            );
                          }(),

                          // 2. Asset Document Rules
                          assetDocs.isEmpty
                              ? const Center(child: Text('No document rules configured.'))
                              : ListView.builder(
                                  itemCount: assetDocs.length,
                                  itemBuilder: (ctx, i) {
                                    final d = assetDocs[i];
                                    return ListTile(
                                      dense: true,
                                      leading: const Icon(Icons.description_outlined, color: Colors.blue, size: 20),
                                      title: Text(d['document_name'] ?? '', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                                      subtitle: Text('Code: ${d['document_code']} • Expiry tracked: ${d['track_expiry'] == true ? 'Yes' : 'No'}'),
                                      trailing: d['is_required'] == true
                                          ? const Chip(label: Text('Mandatory', style: TextStyle(fontSize: 9, color: Colors.red)), visualDensity: VisualDensity.compact)
                                          : null,
                                    );
                                  },
                                ),

                          // 3. Maintenance Configuration
                          !isMaintEnabled
                              ? Center(
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Icon(Icons.build_circle_outlined, size: 48, color: Colors.grey.shade400),
                                      const SizedBox(height: 12),
                                      const Text('Maintenance Configuration is disabled for this category.', style: TextStyle(color: Colors.grey)),
                                    ],
                                  ),
                                )
                              : ListView(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.all(8),
                                      decoration: BoxDecoration(color: Colors.green.shade50, borderRadius: BorderRadius.circular(6)),
                                      child: Row(
                                        children: [
                                          Icon(Icons.check_circle, size: 16, color: Colors.green.shade700),
                                          const SizedBox(width: 8),
                                          Text('Maintenance Enabled: ${maintFields.length} fields, ${maintDocs.length} document requirements',
                                              style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.green.shade900)),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(height: 8),
                                    const Text('Maintenance Fields:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                                    const SizedBox(height: 4),
                                    ...maintFields.map((mf) => ListTile(
                                          dense: true,
                                          visualDensity: VisualDensity.compact,
                                          leading: const Icon(Icons.handyman, size: 18, color: Colors.orange),
                                          title: Text(mf['field_name'] ?? '', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                                          subtitle: Text('Type: ${mf['field_type']}${mf['unit'] != null ? ' (${mf['unit']})' : ''}'),
                                          trailing: mf['is_required'] == true
                                              ? const Text('Required', style: TextStyle(fontSize: 10, color: Colors.red, fontWeight: FontWeight.bold))
                                              : null,
                                        )),
                                    const Divider(),
                                    const Text('Maintenance Document Requirements:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                                    const SizedBox(height: 4),
                                    ...maintDocs.map((md) => ListTile(
                                          dense: true,
                                          visualDensity: VisualDensity.compact,
                                          leading: const Icon(Icons.receipt_long, size: 18, color: Colors.teal),
                                          title: Text(md['document_name'] ?? '', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                                          subtitle: Text(md['description'] ?? 'Work order document'),
                                          trailing: md['is_required'] == true
                                              ? const Text('Mandatory', style: TextStyle(fontSize: 10, color: Colors.red, fontWeight: FontWeight.bold))
                                              : null,
                                        )),
                                  ],
                                ),

                          // 4. Version History
                          versions.isEmpty
                              ? const Center(child: Text('No version snapshots recorded.'))
                              : ListView.builder(
                                  itemCount: versions.length,
                                  itemBuilder: (ctx, i) {
                                    final v = versions[i];
                                    final isLatest = v['version_number'] == cat['current_version'];
                                    return Card(
                                      margin: const EdgeInsets.only(bottom: 8),
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                      child: ListTile(
                                        leading: CircleAvatar(
                                          radius: 16,
                                          backgroundColor: isLatest ? Colors.green.shade50 : Colors.purple.shade50,
                                          child: Text('V${v['version_number']}',
                                              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: isLatest ? Colors.green.shade800 : Colors.purple.shade800)),
                                        ),
                                        title: Text('Version V${v['version_number']}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                                        subtitle: Text(v['change_summary'] ?? 'Version snapshot', style: const TextStyle(fontSize: 11)),
                                        trailing: IconButton(
                                          icon: const Icon(Icons.code, size: 18),
                                          tooltip: 'Inspect JSON Snapshot',
                                          onPressed: () {
                                            showDialog(
                                              context: context,
                                              builder: (snapCtx) => AlertDialog(
                                                title: Text('Snapshot V${v['version_number']} JSON'),
                                                content: SizedBox(
                                                  width: double.maxFinite,
                                                  child: SingleChildScrollView(
                                                    child: SelectableText(
                                                      v['schema_snapshot_json'] ?? '{}',
                                                      style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
                                                    ),
                                                  ),
                                                ),
                                                actions: [
                                                  TextButton(onPressed: () => Navigator.pop(snapCtx), child: const Text('Close')),
                                                ],
                                              ),
                                            );
                                          },
                                        ),
                                      ),
                                    );
                                  },
                                ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
              FilledButton.icon(
                icon: const Icon(Icons.edit, size: 16),
                label: const Text('Edit Category'),
                onPressed: () {
                  Navigator.pop(ctx);
                  Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => AssetCategoryCreateScreen(categoryToEdit: cat)),
                  ).then((_) => _loadCategories());
                },
              ),
            ],
          );
        },
      ),
    );
  }

  IconData _getIconData(String? icon) {
    switch (icon) {
      case 'precision_manufacturing':
        return Icons.precision_manufacturing;
      case 'directions_car':
      case 'local_shipping':
        return Icons.local_shipping;
      case 'bolt':
        return Icons.bolt;
      case 'computer':
      case 'devices':
        return Icons.computer;
      case 'agriculture':
        return Icons.agriculture;
      case 'warehouse':
      case 'apartment':
        return Icons.apartment;
      case 'construction':
      case 'handyman':
        return Icons.construction;
      default:
        return Icons.category;
    }
  }

  Future<void> _showAdminCoreFieldsDialog() async {
    if (!_isAdmin) return;
    List<Map<String, dynamic>> coreFields = [];
    Set<String> protectedCodes = {};
    bool isLoading = true;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) {
          if (isLoading) {
            _configService.getDefaultCoreFields().then((data) {
              final rawCodes = (data?['protected_field_codes'] as List?) ?? ['asset_code', 'name'];
              final rawFields = (data?['core_fields'] as List?) ?? [];
              if (context.mounted) {
                setDialogState(() {
                  protectedCodes = rawCodes.map((c) => c.toString().trim().toLowerCase()).toSet();
                  coreFields = rawFields.map((f) => Map<String, dynamic>.from(f as Map)).toList();
                  isLoading = false;
                });
              }
            }).catchError((_) {
              if (context.mounted) {
                setDialogState(() => isLoading = false);
              }
            });

            return const AlertDialog(
              content: SizedBox(
                height: 120,
                child: Center(child: CircularProgressIndicator()),
              ),
            );
          }

          return AlertDialog(
            title: Row(
              children: [
                Icon(Icons.admin_panel_settings, color: Colors.amber.shade900),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text('Admin Protected Field Defaults', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                ),
              ],
            ),
            content: SizedBox(
              width: 550,
              height: 480,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.amber.shade50,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.amber.shade300),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.shield_outlined, size: 20, color: Colors.amber.shade900),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Fields marked as "Admin Protected" become permanently mandatory for all users across all asset categories. No non-system user can remove or modify them.',
                            style: TextStyle(fontSize: 12, color: Colors.brown.shade800),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Text('Standard Core Registry Fields:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                  const SizedBox(height: 6),
                  Expanded(
                    child: ListView.builder(
                      itemCount: coreFields.length,
                      itemBuilder: (c, idx) {
                        final cf = coreFields[idx];
                        final code = (cf['field_code'] as String? ?? '').toLowerCase();
                        final isProtected = protectedCodes.contains(code);

                        return Card(
                          margin: const EdgeInsets.only(bottom: 6),
                          color: isProtected ? Colors.amber.shade50.withValues(alpha: 0.4) : null,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                            side: BorderSide(
                              color: isProtected ? Colors.amber.shade300 : Colors.grey.shade300,
                            ),
                          ),
                          child: SwitchListTile(
                            dense: true,
                            secondary: CircleAvatar(
                              radius: 12,
                              backgroundColor: isProtected ? Colors.amber.shade100 : Colors.grey.shade100,
                              child: isProtected
                                  ? Icon(Icons.lock, size: 13, color: Colors.amber.shade900)
                                  : Icon(Icons.lock_open, size: 13, color: Colors.grey.shade600),
                            ),
                            title: Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(cf['field_name'] ?? code, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                                if (isProtected)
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
                                        Text('Admin Protected', style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.amber.shade900)),
                                      ],
                                    ),
                                  ),
                              ],
                            ),
                            subtitle: Text('Code: $code • Type: ${cf['field_type'] ?? 'text'}${cf['unit'] != null ? ' (${cf['unit']})' : ''}'),
                            activeThumbColor: Colors.amber.shade900,
                            value: isProtected,
                            onChanged: (val) {
                              setDialogState(() {
                                if (val) {
                                  protectedCodes.add(code);
                                } else {
                                  protectedCodes.remove(code);
                                }
                              });
                            },
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: Colors.teal.shade700),
                onPressed: () async {
                  try {
                    await _configService.updateDefaultCoreFields(protectedCodes.toList());
                    if (context.mounted) {
                      Navigator.pop(ctx);
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Admin-Protected default core fields updated successfully.'),
                          backgroundColor: Colors.teal,
                        ),
                      );
                    }
                  } catch (e) {
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('Failed to update defaults: $e'), backgroundColor: Colors.red),
                      );
                    }
                  }
                },
                icon: const Icon(Icons.save, size: 16),
                label: const Text('Save Defaults'),
              ),
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final activeCount = _assetTypes.where((t) => t['is_active'] != false).length;
    final archivedCount = _assetTypes.where((t) => t['is_active'] == false).length;

    final filteredCategories = _assetTypes.where((t) {
      final isActive = t['is_active'] != false;
      if (_statusFilter == 'active' && !isActive) return false;
      if (_statusFilter == 'archived' && isActive) return false;

      if (_searchQuery.isEmpty) return true;
      final q = _searchQuery.toLowerCase();
      final name = (t['name'] ?? '').toString().toLowerCase();
      final code = (t['code'] ?? '').toString().toLowerCase();
      final cat = (t['category'] ?? '').toString().toLowerCase();
      return name.contains(q) || code.contains(q) || cat.contains(q);
    }).toList();

    final isCompactBar = MediaQuery.of(context).size.width < 600;
    return DefaultTabController(
      length: 2,
      initialIndex: (widget.initialTabIndex >= 0 && widget.initialTabIndex < 2) ? widget.initialTabIndex : 0,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Asset Configuration', overflow: TextOverflow.ellipsis),
          bottom: const AppStyledTabBar(
            tabs: [
              Tab(icon: Icon(Icons.category_outlined), text: 'Asset Category Configuration'),
              Tab(icon: Icon(Icons.tune), text: 'Field Lookup'),
            ],
          ),
          actions: [
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: 'Refresh Categories & Defaults',
              onPressed: () {
                _loadCategories();
                _loadCoreFields();
                _checkAdminStatus();
              },
            ),
            if (_isAdmin)
              IconButton(
                icon: const Icon(Icons.admin_panel_settings_outlined),
                tooltip: 'Admin Core Field Defaults',
                onPressed: _showAdminCoreFieldsDialog,
              ),
            IconButton(
              icon: const Icon(Icons.notifications_active_outlined),
              tooltip: 'Expiry Reminder Intervals',
              onPressed: _showExpiryReminderIntervalsDialog,
            ),
            if (!isCompactBar)
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: FilledButton.icon(
                  key: const Key('asset_config_appbar_add_category_btn'),
                  style: FilledButton.styleFrom(backgroundColor: Colors.teal.shade700),
                  onPressed: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const AssetCategoryCreateScreen()),
                    ).then((_) => _loadCategories());
                  },
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Add Category'),
                ),
              ),
          ],
        ),
        body: TabBarView(
          children: [
            // Tab 1: Asset Categories
            _isLoading
                ? const Center(child: CircularProgressIndicator())
                : Column(
                    children: [
                      // Top Info, Labeled Add Category CTA & Search Header
                      Container(
                        color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.35),
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Wrap(
                              spacing: 10,
                              runSpacing: 10,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                ConstrainedBox(
                                  constraints: BoxConstraints(
                                    minWidth: 210,
                                    maxWidth: isCompactBar ? double.infinity : 480,
                                  ),
                                  child: TextField(
                                    decoration: InputDecoration(
                                      hintText: 'Search categories by name, code, group...',
                                      prefixIcon: const Icon(Icons.search),
                                      isDense: true,
                                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                                      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                    ),
                                    onChanged: (val) => setState(() => _searchQuery = val.trim()),
                                  ),
                                ),
                                FilledButton.icon(
                                  key: const Key('asset_config_add_category_btn'),
                                  style: FilledButton.styleFrom(
                                    backgroundColor: Colors.teal.shade700,
                                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                                  ),
                                  onPressed: () {
                                    Navigator.push(
                                      context,
                                      MaterialPageRoute(builder: (_) => const AssetCategoryCreateScreen()),
                                    ).then((_) => _loadCategories());
                                  },
                                  icon: const Icon(Icons.add, size: 18),
                                  label: const Text('Add Category'),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              children: [
                                ChoiceChip(
                                  label: Text('Active Categories ($activeCount)'),
                                  selected: _statusFilter == 'active',
                                  selectedColor: Colors.teal.shade100,
                                  labelStyle: TextStyle(
                                    color: _statusFilter == 'active' ? Colors.teal.shade900 : Theme.of(context).colorScheme.onSurface,
                                    fontWeight: _statusFilter == 'active' ? FontWeight.bold : FontWeight.normal,
                                    fontSize: 12,
                                  ),
                                  onSelected: (val) {
                                    if (val) setState(() => _statusFilter = 'active');
                                  },
                                ),
                                ChoiceChip(
                                  label: Text('Archived ($archivedCount)'),
                                  selected: _statusFilter == 'archived',
                                  selectedColor: Colors.amber.shade100,
                                  labelStyle: TextStyle(
                                    color: _statusFilter == 'archived' ? Colors.brown.shade900 : Theme.of(context).colorScheme.onSurface,
                                    fontWeight: _statusFilter == 'archived' ? FontWeight.bold : FontWeight.normal,
                                    fontSize: 12,
                                  ),
                                  onSelected: (val) {
                                    if (val) setState(() => _statusFilter = 'archived');
                                  },
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),

                      // Category List
                      Expanded(
                        child: filteredCategories.isEmpty
                            ? Center(
                                child: Padding(
                                  padding: const EdgeInsets.all(32),
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      CircleAvatar(
                                        radius: 36,
                                        backgroundColor: Colors.teal.shade50,
                                        child: Icon(Icons.category_outlined, size: 40, color: Colors.teal.shade700),
                                      ),
                                      const SizedBox(height: 16),
                                      const Text(
                                        'No Asset Categories Configured',
                                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
                                      ),
                                    ],
                                  ),
                                ),
                              )
                            : ListView.builder(
                                padding: const EdgeInsets.all(16),
                                itemCount: filteredCategories.length,
                                itemBuilder: (context, index) {
                                  final type = filteredCategories[index];
                                  final iconData = _getIconData(type['icon']);
                                  final isMaintenance = type['is_maintenance_enabled'] == true || type['is_maintenance_enabled'] == 1;

                                  return Card(
                                    margin: const EdgeInsets.only(bottom: 12),
                                    elevation: 2,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(12),
                                      side: BorderSide(color: Colors.grey.shade200),
                                    ),
                                    child: Padding(
                                      padding: const EdgeInsets.all(14),
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              CircleAvatar(
                                                backgroundColor: Colors.teal.shade50,
                                                radius: 22,
                                                child: Icon(iconData, color: Colors.teal.shade700, size: 24),
                                              ),
                                              const SizedBox(width: 12),
                                              Expanded(
                                                child: Column(
                                                  crossAxisAlignment: CrossAxisAlignment.start,
                                                  children: [
                                                    Row(
                                                      children: [
                                                        Flexible(
                                                          child: Text(
                                                            type['name'] ?? 'Unnamed Category',
                                                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                                                          ),
                                                        ),
                                                        const SizedBox(width: 6),
                                                        Container(
                                                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                                          decoration: BoxDecoration(
                                                            color: Colors.purple.shade50,
                                                            borderRadius: BorderRadius.circular(4),
                                                            border: Border.all(color: Colors.purple.shade200),
                                                          ),
                                                          child: Text(
                                                            'V${type['current_version'] ?? 1}',
                                                            style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.purple.shade800),
                                                          ),
                                                        ),
                                                        if (type['is_active'] == false) ...[
                                                          const SizedBox(width: 6),
                                                          Container(
                                                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                                            decoration: BoxDecoration(
                                                              color: Colors.red.shade50,
                                                              borderRadius: BorderRadius.circular(4),
                                                              border: Border.all(color: Colors.red.shade200),
                                                            ),
                                                            child: const Text(
                                                              'Archived',
                                                              style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.red),
                                                            ),
                                                          ),
                                                        ],
                                                      ],
                                                    ),
                                                    const SizedBox(height: 3),
                                                    Text(
                                                      'Code: ${type['code'] ?? '-'} • Group: ${type['category'] ?? 'General'}',
                                                      style: TextStyle(color: Colors.grey.shade600, fontSize: 12),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ],
                                          ),
                                          if ((type['description'] ?? '').toString().isNotEmpty) ...[
                                            const SizedBox(height: 8),
                                            Text(
                                              type['description'],
                                              style: TextStyle(color: Colors.grey.shade700, fontSize: 13),
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ],
                                          const SizedBox(height: 10),
                                          Wrap(
                                            spacing: 6,
                                            runSpacing: 4,
                                            children: [
                                              _buildFeatureBadge(
                                                icon: Icons.view_headline,
                                                label: 'Core Fields',
                                                color: Colors.indigo,
                                                isEnabled: type['show_core_specifications'] != false,
                                              ),
                                              _buildFeatureBadge(
                                                icon: Icons.dynamic_form,
                                                label: 'Dynamic Fields',
                                                color: Colors.teal,
                                                isEnabled: true,
                                              ),
                                              _buildFeatureBadge(
                                                icon: Icons.photo_camera_outlined,
                                                label: 'Asset Picture',
                                                color: Colors.teal,
                                                isEnabled: true,
                                              ),
                                              _buildFeatureBadge(
                                                icon: Icons.file_present_outlined,
                                                label: 'Compliance Docs',
                                                color: Colors.blue,
                                                isEnabled: true,
                                              ),
                                              _buildFeatureBadge(
                                                icon: Icons.build_circle_outlined,
                                                label: 'Maintenance',
                                                color: isMaintenance ? Colors.green : Colors.grey,
                                                isEnabled: isMaintenance,
                                              ),
                                            ],
                                          ),
                                          const Divider(height: 18),
                                          SizedBox(
                                            width: double.infinity,
                                            child: Wrap(
                                              alignment: WrapAlignment.end,
                                              crossAxisAlignment: WrapCrossAlignment.center,
                                              spacing: 8,
                                              runSpacing: 8,
                                              children: [
                                                OutlinedButton.icon(
                                                  style: OutlinedButton.styleFrom(
                                                    visualDensity: VisualDensity.compact,
                                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                                  ),
                                                  icon: const Icon(Icons.visibility_outlined, size: 14),
                                                  label: const Text('View Details', style: TextStyle(fontSize: 11)),
                                                  onPressed: () => _showCategoryDetailsDialog(type),
                                                ),
                                                if (type['is_active'] != false)
                                                  FilledButton.icon(
                                                    style: FilledButton.styleFrom(
                                                      backgroundColor: Colors.teal.shade700,
                                                      visualDensity: VisualDensity.compact,
                                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                                    ),
                                                    icon: const Icon(Icons.edit, size: 14),
                                                    label: const Text('Edit Category', style: TextStyle(fontSize: 11)),
                                                    onPressed: () {
                                                      Navigator.push(
                                                        context,
                                                        MaterialPageRoute(builder: (_) => AssetCategoryCreateScreen(categoryToEdit: type)),
                                                      ).then((_) => _loadCategories());
                                                    },
                                                  )
                                                else
                                                  FilledButton.icon(
                                                    style: FilledButton.styleFrom(
                                                      backgroundColor: Colors.green.shade700,
                                                      visualDensity: VisualDensity.compact,
                                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                                    ),
                                                    icon: const Icon(Icons.restore, size: 14),
                                                    label: const Text('Reactivate', style: TextStyle(fontSize: 11)),
                                                    onPressed: () => _handleReactivateCategory(type),
                                                  ),
                                                if (_isDeletingId == type['id'])
                                                  const Padding(
                                                    padding: EdgeInsets.symmetric(horizontal: 8),
                                                    child: SizedBox(
                                                      width: 16,
                                                      height: 16,
                                                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.red),
                                                    ),
                                                  )
                                                else
                                                  IconButton(
                                                    padding: EdgeInsets.zero,
                                                    constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                                                    icon: const Icon(Icons.delete_outline, color: Colors.red, size: 20),
                                                    tooltip: type['is_active'] != false ? 'Delete Category' : 'Permanently Delete Category',
                                                    onPressed: _isDeletingId != null ? null : () => _handleDeleteCategory(type),
                                                  ),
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
                    ],
                  ),

            // Tab 2: Asset Fields (Unified Standard & Library Catalog Fields)
            _buildAssetFieldsTab(),
          ],
        ),
      ),
    );
  }

  Widget _buildFeatureBadge({
    required IconData icon,
    required String label,
    required Color color,
    required bool isEnabled,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: isEnabled ? color.withValues(alpha: 0.1) : Colors.grey.shade100,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: isEnabled ? color.withValues(alpha: 0.3) : Colors.grey.shade300),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 10, color: isEnabled ? color : Colors.grey),
          const SizedBox(width: 3),
          Text(
            label,
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.bold,
              color: isEnabled ? color : Colors.grey.shade600,
            ),
          ),
        ],
      ),
    );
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

  Future<void> _showAddFieldDialog() async {
    final coordinator = FormValidationCoordinator();
    final labelCtrl = TextEditingController();
    final codeCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    final unitCtrl = TextEditingController();
    final optionsCtrl = TextEditingController();
    String fieldSource = 'SUGGESTION'; // 'SUGGESTION' or 'CORE'
    String selectedCategory = 'Common Asset Fields';
    String selectedType = 'text';
    bool isRequired = false;
    bool isExpiryDate = false;
    bool isAdminProtected = false;

    await showDialog<void>(
      context: context,
      builder: (ctx) => _AssetDialogLifecycleScope(
        onDispose: () {
          coordinator.dispose();
          labelCtrl.dispose();
          codeCtrl.dispose();
          descCtrl.dispose();
          unitCtrl.dispose();
          optionsCtrl.dispose();
        },
        child: StatefulBuilder(
          builder: (context, setDialogState) {
          final isDropdown = selectedType == 'dropdown' || selectedType == 'multi_select';
          final isCore = fieldSource == 'CORE';
          return AlertDialog(
            title: Row(
              children: [
                Icon(Icons.add_circle_outline, color: Colors.teal.shade800),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    isCore ? 'Add Core Configuration Field' : 'Add Field / Suggestion',
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            content: SingleChildScrollView(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: Form(
                  key: coordinator.formKey,
                  autovalidateMode: coordinator.autovalidateMode,
                  onChanged: coordinator.onFormChanged,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const AppRequiredLegend(),
                      const SizedBox(height: 8),
                      ValidationSummaryBanner(coordinator: coordinator),
                      if (_isAdmin) ...[
                        const AppRequiredLabel('Field Source', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                        const SizedBox(height: 6),
                        SegmentedButton<String>(
                          segments: const [
                            ButtonSegment<String>(
                              value: 'SUGGESTION',
                              label: Text('Suggestion Field'),
                              icon: Icon(Icons.tune, size: 16),
                            ),
                            ButtonSegment<String>(
                              value: 'CORE',
                              label: Text('Core Field'),
                              icon: Icon(Icons.view_headline, size: 16),
                            ),
                          ],
                          selected: {fieldSource},
                          onSelectionChanged: (Set<String> newSelection) {
                            setDialogState(() {
                              fieldSource = newSelection.first;
                              if (fieldSource == 'CORE') {
                                selectedCategory = 'Core Configuration Fields';
                              } else {
                                selectedCategory = 'Common Asset Fields';
                              }
                            });
                            coordinator.onFormChanged();
                          },
                        ),
                        const SizedBox(height: 12),
                      ],
                      TextFormField(
                        controller: labelCtrl,
                        decoration: appInputDecoration(
                          label: 'Display Label',
                          required: true,
                          hintText: 'e.g. Engine Oil Grade / Chassis VIN',
                        ),
                        validator: (v) => AppValidators.requiredText(v, 'Display Label'),
                        onChanged: (val) {
                          if (codeCtrl.text.isEmpty || codeCtrl.text == val.toLowerCase().replaceAll(RegExp(r'[^a-z0-9_]'), '_')) {
                            final autoCode = val.trim().toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_').replaceAll(RegExp(r'^_+|_+$'), '');
                            codeCtrl.text = autoCode;
                            setDialogState(() {});
                          }
                        },
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: codeCtrl,
                        decoration: appInputDecoration(
                          label: 'Field Key / Code',
                          required: true,
                          hintText: 'e.g. engine_oil_grade',
                        ),
                        validator: (v) => AppValidators.requiredText(v, 'Field Key / Code'),
                      ),
                      const SizedBox(height: 12),
                      if (!isCore) ...[
                        AppStandardDropdown<String>(
                          value: selectedCategory,
                          items: _industryGroups.where((g) => g != 'All').toList(),
                          labelText: 'Industry Group / Category',
                          hintText: 'Select Industry Group',
                          isRequired: true,
                          validator: (v) => AppValidators.requiredDropdown(v, 'Industry Group / Category'),
                          onChanged: (val) {
                            setDialogState(() => selectedCategory = val ?? selectedCategory);
                            coordinator.onFormChanged();
                          },
                        ),
                        const SizedBox(height: 12),
                      ],
                      Row(
                        children: [
                          Expanded(
                            child: AppStandardDropdown<String>(
                              value: selectedType,
                              items: const [
                                'text',
                                'number',
                                'decimal',
                                'currency',
                                'date',
                                'dropdown',
                                'multi_select',
                                'boolean',
                                'textarea',
                                'gps',
                                'asset_picture',
                              ],
                              labelText: 'Data Type',
                              hintText: 'Select Data Type',
                              isRequired: true,
                              itemLabel: (t) {
                                switch (t) {
                                  case 'number':
                                    return 'Number';
                                  case 'decimal':
                                    return 'Decimal';
                                  case 'currency':
                                    return 'Currency (${FormatService.currencySymbol})';
                                  case 'date':
                                    return 'Date';
                                  case 'dropdown':
                                    return 'Dropdown';
                                  case 'multi_select':
                                    return 'Multi-select';
                                  case 'boolean':
                                    return 'Boolean (Yes/No)';
                                  case 'textarea':
                                    return 'Textarea / Long text';
                                  case 'gps':
                                    return 'GPS Coordinates';
                                  case 'asset_picture':
                                    return 'Asset Picture';
                                  default:
                                    return 'Text';
                                }
                              },
                              validator: (v) => AppValidators.requiredDropdown(v, 'Data Type'),
                              onChanged: (val) {
                                setDialogState(() {
                                  selectedType = val ?? 'text';
                                  if (selectedType != 'date') {
                                    isExpiryDate = false;
                                  }
                                });
                                coordinator.onFormChanged();
                              },
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextFormField(
                              controller: unitCtrl,
                              decoration: appInputDecoration(
                                label: 'Unit (optional)',
                                hintText: 'e.g. kg, HP, Ltr, ${FormatService.currencySymbol}',
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (isDropdown) ...[
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: optionsCtrl,
                          decoration: appInputDecoration(
                            label: 'Dropdown Options (comma separated)',
                            required: true,
                            hintText: 'e.g. Grade A, Grade B, Grade C',
                          ),
                          validator: (v) {
                            final opts = (v ?? '').split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
                            if (opts.isEmpty) return 'Enter at least one dropdown option';
                            return null;
                          },
                        ),
                      ],
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: descCtrl,
                        decoration: appInputDecoration(
                          label: 'Description / Help Text',
                          hintText: 'Brief instructions or purpose for this field',
                        ),
                        maxLines: 2,
                      ),
                      const SizedBox(height: 8),
                      if (selectedType == 'date')
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Indicates Expiry Date', style: TextStyle(fontSize: 13)),
                          subtitle: const Text('Mark this date field to track expiry or renewal deadlines', style: TextStyle(fontSize: 11)),
                          value: isExpiryDate,
                          onChanged: (v) => setDialogState(() => isExpiryDate = v),
                        ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Required by Default', style: TextStyle(fontSize: 13)),
                        value: isRequired,
                        onChanged: (v) => setDialogState(() => isRequired = v),
                      ),
                      if (_isAdmin)
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Row(
                            children: [
                              Icon(Icons.shield, size: 16, color: Colors.amber.shade900),
                              const SizedBox(width: 6),
                              const Text('Admin Protected', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                            ],
                          ),
                          subtitle: const Text('Permanently mandatory across all asset categories', style: TextStyle(fontSize: 11)),
                          value: isAdminProtected,
                          onChanged: (v) => setDialogState(() => isAdminProtected = v),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: Colors.teal.shade800),
                onPressed: () async {
                  if (!await coordinator.validateAndFocus()) {
                    setDialogState(() {});
                    return;
                  }
                  final messenger = ScaffoldMessenger.of(context);
                  final nav = Navigator.of(ctx);
                  final label = labelCtrl.text.trim();
                  final code = codeCtrl.text.trim().toLowerCase();

                  final existingPool = [..._allLookupFields, ..._coreFields, ..._libraryCatalogFields];
                  final dupExists = existingPool.any((existing) {
                    final eCode = (existing['field_code'] ?? '').toString().trim().toLowerCase();
                    final eLabel = (existing['display_label'] ?? existing['field_name'] ?? '').toString().trim().toLowerCase();
                    final eName = (existing['field_name'] ?? '').toString().trim().toLowerCase();
                    return eCode == code || eLabel == label.toLowerCase() || eName == label.toLowerCase();
                  });
                  if (dupExists) {
                    messenger.showSnackBar(
                      SnackBar(
                        content: Text('Duplicate field: "$label" ($code) already exists in Field Lookup.'),
                        backgroundColor: Colors.red.shade700,
                      ),
                    );
                    return;
                  }
                  List<String>? optList;
                  if (isDropdown && optionsCtrl.text.trim().isNotEmpty) {
                    optList = optionsCtrl.text.split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
                  }

                  try {
                    final payload = {
                      'field_name': label,
                      'display_label': label,
                      'field_code': code,
                      'category': isCore ? 'Core Configuration Fields' : selectedCategory,
                      'data_type': selectedType,
                      'input_control': isDropdown ? 'dropdown' : (selectedType == 'textarea' ? 'textarea' : 'text'),
                      'unit': unitCtrl.text.trim().isNotEmpty ? unitCtrl.text.trim() : null,
                      'options_json': optList != null ? jsonEncode(optList) : null,
                      'description': descCtrl.text.trim().isNotEmpty ? descCtrl.text.trim() : null,
                      'is_required_by_default': isRequired || isAdminProtected,
                      'is_expiry_date': selectedType == 'date' ? isExpiryDate : false,
                      'is_active': true,
                      'sort_order': (_allLookupFields.length + 1) * 10,
                      'source': isCore ? 'core' : 'suggestion',
                      'is_admin_protected': isAdminProtected,
                    };

                    await _configService.createLookupField(payload);

                    if (isAdminProtected && _isAdmin) {
                      final updated = Set<String>.from(_protectedFieldCodes)..add(code);
                      await _configService.updateDefaultCoreFields(updated.toList());
                    }

                    if (mounted) {
                      nav.pop();
                      messenger.showSnackBar(
                        SnackBar(content: Text('Field "$label" added to Field Lookup.'), backgroundColor: Colors.teal.shade800),
                      );
                      _loadCoreFields();
                    }
                  } catch (e) {
                    if (mounted) {
                      messenger.showSnackBar(
                        SnackBar(content: Text('Failed to add field: $e'), backgroundColor: Colors.red),
                      );
                    }
                  }
                },
                child: const Text('Create Field'),
              ),
            ],
          );
        },
        ),
      ),
    );
  }

  Future<void> _showEditFieldDialog(Map<String, dynamic> field) async {
    final coordinator = FormValidationCoordinator();
    final fieldId = int.tryParse(field['id']?.toString() ?? '') ?? 0;
    final isCore = field['source'] == 'core' || field['category'] == 'Core Configuration Fields';
    final code = (field['field_code'] as String? ?? '').toLowerCase();
    final isCurrentlyProtected = _protectedFieldCodes.contains(code) || field['is_locked'] == true || field['is_admin_protected'] == true;

    final labelCtrl = TextEditingController(text: field['display_label'] ?? field['field_name'] ?? '');
    final descCtrl = TextEditingController(text: field['description'] ?? '');
    final unitCtrl = TextEditingController(text: field['unit'] ?? '');
    
    String rawOptions = '';
    if (field['options_json'] != null) {
      try {
        final decoded = jsonDecode(field['options_json']);
        if (decoded is List) rawOptions = decoded.join(', ');
      } catch (_) {}
    }
    final optionsCtrl = TextEditingController(text: rawOptions);
    String selectedCategory = field['category']?.toString() ?? 'Common Asset Fields';
    if (!_industryGroups.contains(selectedCategory) && selectedCategory != 'Core Configuration Fields') {
      selectedCategory = 'Common Asset Fields';
    }
    String selectedType = field['data_type']?.toString() ?? field['field_type']?.toString() ?? 'text';
    bool isRequired = field['is_required_by_default'] == true || field['is_required'] == true;
    bool isExpiryDate = _isFieldExpiryDate(field);
    bool isActive = field['is_active'] != false;
    bool isAdminProtected = isCurrentlyProtected;

    await showDialog(
      context: context,
      builder: (ctx) => _AssetDialogLifecycleScope(
        onDispose: () {
          coordinator.dispose();
          labelCtrl.dispose();
          descCtrl.dispose();
          unitCtrl.dispose();
          optionsCtrl.dispose();
        },
        child: StatefulBuilder(
          builder: (context, setDialogState) {
          final isDropdown = selectedType == 'dropdown' || selectedType == 'multi_select';
          return AlertDialog(
            title: Row(
              children: [
                Icon(Icons.edit_note, color: Colors.teal.shade800),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Edit Field: ${field['field_name'] ?? code}',
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            content: SingleChildScrollView(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: Form(
                  key: coordinator.formKey,
                  autovalidateMode: coordinator.autovalidateMode,
                  onChanged: coordinator.onFormChanged,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const AppRequiredLegend(),
                      const SizedBox(height: 8),
                      ValidationSummaryBanner(coordinator: coordinator),
                      if (isCore)
                        Container(
                          padding: const EdgeInsets.all(10),
                          margin: const EdgeInsets.only(bottom: 12),
                          decoration: BoxDecoration(
                            color: Colors.indigo.shade50,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: Colors.indigo.shade200),
                          ),
                          child: Row(
                            children: [
                              Icon(Icons.info_outline, size: 18, color: Colors.indigo.shade800),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'Core Configuration Field: Key ($code) and Data Type ($selectedType) are fixed.',
                                  style: TextStyle(fontSize: 11, color: Colors.indigo.shade900),
                                ),
                              ),
                            ],
                          ),
                        ),
                      TextFormField(
                        controller: labelCtrl,
                        decoration: appInputDecoration(
                          label: 'Display Label',
                          required: true,
                          hintText: 'Enter field display label',
                        ),
                        validator: (v) => AppValidators.requiredText(v, 'Display Label'),
                      ),
                      const SizedBox(height: 12),
                      if (isCore) ...[
                        TextFormField(
                          controller: unitCtrl,
                          decoration: appInputDecoration(
                            label: 'Unit (e.g. ${FormatService.currencySymbol}, kg, HP)',
                            hintText: 'Optional unit',
                          ),
                        ),
                        const SizedBox(height: 12),
                      ] else ...[
                        AppStandardDropdown<String>(
                          value: selectedCategory,
                          items: _industryGroups.where((g) => g != 'All').toList(),
                          labelText: 'Industry Group / Category',
                          hintText: 'Select Industry Group',
                          isRequired: true,
                          validator: (v) => AppValidators.requiredDropdown(v, 'Industry Group / Category'),
                          onChanged: (val) {
                            setDialogState(() => selectedCategory = val ?? selectedCategory);
                            coordinator.onFormChanged();
                          },
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: AppStandardDropdown<String>(
                                value: selectedType,
                                items: const [
                                  'text',
                                  'number',
                                  'decimal',
                                  'currency',
                                  'date',
                                  'dropdown',
                                  'multi_select',
                                  'boolean',
                                  'textarea',
                                  'gps',
                                  'asset_picture',
                                ],
                                labelText: 'Data Type',
                                hintText: 'Select Data Type',
                                isRequired: true,
                                itemLabel: (t) {
                                  switch (t) {
                                    case 'number':
                                      return 'Number';
                                    case 'decimal':
                                      return 'Decimal';
                                    case 'currency':
                                      return 'Currency (${FormatService.currencySymbol})';
                                    case 'date':
                                      return 'Date';
                                    case 'dropdown':
                                      return 'Dropdown';
                                    case 'multi_select':
                                      return 'Multi-select';
                                    case 'boolean':
                                      return 'Boolean (Yes/No)';
                                    case 'textarea':
                                      return 'Textarea';
                                    case 'gps':
                                      return 'GPS Coordinates';
                                    case 'asset_picture':
                                      return 'Asset Picture';
                                    default:
                                      return 'Text';
                                  }
                                },
                                validator: (v) => AppValidators.requiredDropdown(v, 'Data Type'),
                                onChanged: (val) {
                                  setDialogState(() => selectedType = val ?? selectedType);
                                  coordinator.onFormChanged();
                                },
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: TextFormField(
                                controller: unitCtrl,
                                decoration: appInputDecoration(
                                  label: 'Unit',
                                  hintText: 'Optional unit',
                                ),
                              ),
                            ),
                          ],
                        ),
                        if (isDropdown) ...[
                          const SizedBox(height: 12),
                          TextFormField(
                            controller: optionsCtrl,
                            decoration: appInputDecoration(
                              label: 'Dropdown Options (comma separated)',
                              required: true,
                              hintText: 'e.g. Grade A, Grade B',
                            ),
                            validator: (v) {
                              final opts = (v ?? '').split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
                              if (opts.isEmpty) return 'Enter at least one dropdown option';
                              return null;
                            },
                          ),
                        ],
                        const SizedBox(height: 12),
                      ],
                      TextFormField(
                        controller: descCtrl,
                        decoration: appInputDecoration(
                          label: 'Description / Help Text',
                          hintText: 'Optional help text',
                        ),
                        maxLines: 2,
                      ),
                    const SizedBox(height: 8),
                    if (!isCore)
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Active Status', style: TextStyle(fontSize: 13)),
                        subtitle: Text(isActive ? 'Field is active and visible in categories' : 'Field is inactive/disabled', style: const TextStyle(fontSize: 11)),
                        value: isActive,
                        onChanged: (v) => setDialogState(() => isActive = v),
                      ),
                    if (selectedType == 'date')
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Indicates Expiry Date', style: TextStyle(fontSize: 13)),
                        subtitle: const Text('Mark this date field to track expiry or renewal deadlines', style: TextStyle(fontSize: 11)),
                        value: isExpiryDate,
                        onChanged: (v) => setDialogState(() => isExpiryDate = v),
                      ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Required by Default', style: TextStyle(fontSize: 13)),
                      value: isRequired,
                      onChanged: (v) => setDialogState(() => isRequired = v),
                    ),
                    if (_isAdmin)
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Row(
                          children: [
                            Icon(Icons.shield, size: 16, color: Colors.amber.shade900),
                            const SizedBox(width: 6),
                            const Text('Admin Protected', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                          ],
                        ),
                        subtitle: const Text('Permanently mandatory across all asset categories', style: TextStyle(fontSize: 11)),
                        value: isAdminProtected,
                        onChanged: (v) => setDialogState(() => isAdminProtected = v),
                      ),
                  ],
                ),
              ),
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: Colors.teal.shade800),
                onPressed: () async {
                  if (!await coordinator.validateAndFocus()) {
                    setDialogState(() {});
                    return;
                  }
                  final messenger = ScaffoldMessenger.of(context);
                  final nav = Navigator.of(ctx);
                  final label = labelCtrl.text.trim();

                  List<String>? optList;
                  if (isDropdown && optionsCtrl.text.trim().isNotEmpty) {
                    optList = optionsCtrl.text.split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
                  }

                  try {
                    final payload = <String, dynamic>{
                      'display_label': label,
                      'description': descCtrl.text.trim(),
                      'unit': unitCtrl.text.trim().isNotEmpty ? unitCtrl.text.trim() : null,
                      'is_required_by_default': isRequired || isAdminProtected,
                      'is_expiry_date': selectedType == 'date' ? isExpiryDate : false,
                    };

                    if (!isCore) {
                      payload['category'] = selectedCategory;
                      payload['data_type'] = selectedType;
                      payload['input_control'] = isDropdown ? 'dropdown' : (selectedType == 'textarea' ? 'textarea' : 'text');
                      payload['options_json'] = optList != null ? jsonEncode(optList) : null;
                      payload['is_active'] = isActive;
                    }

                    if (_isAdmin && isAdminProtected != isCurrentlyProtected) {
                      payload['is_admin_protected'] = isAdminProtected;
                    }

                    if (fieldId > 0) {
                      await _configService.updateLookupField(fieldId, payload);
                    }

                    if (_isAdmin && isAdminProtected != isCurrentlyProtected) {
                      final updated = Set<String>.from(_protectedFieldCodes);
                      if (isAdminProtected) {
                        updated.add(code);
                      } else {
                        updated.remove(code);
                      }
                      await _configService.updateDefaultCoreFields(updated.toList());
                    }

                    if (mounted) {
                      nav.pop();
                      messenger.showSnackBar(
                        SnackBar(content: Text('Field "$label" updated successfully.'), backgroundColor: Colors.teal.shade800),
                      );
                      _loadCoreFields();
                    }
                  } catch (e) {
                    if (mounted) {
                      messenger.showSnackBar(
                        SnackBar(content: Text('Failed to update field: $e'), backgroundColor: Colors.red),
                      );
                    }
                  }
                },
                child: const Text('Save Changes'),
              ),
            ],
          );
        },
        ),
      ),
    );
  }

  Future<void> _toggleFieldActive(Map<String, dynamic> field) async {
    final fieldId = int.tryParse(field['id']?.toString() ?? '') ?? 0;
    final isCore = field['source'] == 'core' || field['category'] == 'Core Configuration Fields';
    final code = (field['field_code'] as String? ?? '').toLowerCase();
    final isProtected = _protectedFieldCodes.contains(code) || field['is_locked'] == true || field['is_admin_protected'] == true;

    if (isCore || isProtected) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Core and Admin Protected fields cannot be deactivated.'), backgroundColor: Colors.orange),
      );
      return;
    }

    final currentActive = field['is_active'] != false;
    final newActive = !currentActive;

    try {
      if (fieldId > 0) {
        await _configService.updateLookupField(fieldId, {'is_active': newActive});
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Field "${field['field_name'] ?? code}" marked as ${newActive ? "Active" : "Inactive"}.'),
            backgroundColor: newActive ? Colors.teal.shade800 : Colors.grey.shade800,
          ),
        );
        _loadCoreFields();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to toggle status: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  Future<void> _showExpiryReminderIntervalsDialog() async {
    final current = await InAppNotificationFeed.instance.getExpiryReminderIntervals();
    if (!mounted) return;
    final selected = Set<int>.from(current);
    final customCtrl = TextEditingController();
    final presets = [60, 45, 30, 15, 7, 3, 1];
    for (final d in current) {
      if (!presets.contains(d) && d > 0) presets.add(d);
    }
    presets.sort((a, b) => b.compareTo(a));

    final saved = await showDialog<List<int>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDlgState) => AlertDialog(
          title: Row(
            children: [
              Icon(Icons.notifications_active_outlined, color: Colors.deepOrange.shade700),
              const SizedBox(width: 8),
              const Expanded(
                child: Text('Expiry Reminder Intervals', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              ),
            ],
          ),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Choose how many days before an asset or document expires Trakly should send reminder notifications (expiry day and overdue reminders are always tracked).',
                  style: TextStyle(fontSize: 12.5, color: Colors.black87),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: presets.map((day) {
                    final on = selected.contains(day);
                    return FilterChip(
                      label: Text('$day day${day == 1 ? '' : 's'} before'),
                      selected: on,
                      selectedColor: Colors.teal.shade100,
                      onSelected: (v) {
                        setDlgState(() {
                          if (v) {
                            selected.add(day);
                          } else {
                            selected.remove(day);
                          }
                        });
                      },
                    );
                  }).toList(),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: customCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Add Custom Days Before',
                          hintText: 'e.g. 10',
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton(
                      onPressed: () {
                        final val = int.tryParse(customCtrl.text.trim());
                        if (val != null && val > 0 && val <= 365) {
                          setDlgState(() {
                            if (!presets.contains(val)) {
                              presets.add(val);
                              presets.sort((a, b) => b.compareTo(a));
                            }
                            selected.add(val);
                            customCtrl.clear();
                          });
                        }
                      },
                      child: const Text('Add'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(
              onPressed: selected.isEmpty
                  ? null
                  : () {
                      final list = selected.toList()..sort((a, b) => b.compareTo(a));
                      Navigator.pop(ctx, list);
                    },
              child: const Text('Save Intervals'),
            ),
          ],
        ),
      ),
    ).whenComplete(() => customCtrl.dispose());

    if (saved != null && mounted) {
      final ok = await InAppNotificationFeed.instance.saveExpiryReminderIntervals(saved);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            ok
                ? 'Expiry reminder intervals saved (${saved.join(', ')} days).'
                : 'Failed to save expiry reminder intervals.',
          ),
          backgroundColor: ok ? Colors.green : Colors.red,
        ),
      );
    }
  }

  Widget _buildAssetFieldsTab() {
    if (_isLoadingCoreFields) {
      return const Center(child: CircularProgressIndicator());
    }

    // Build unified list of standard core fields and library catalog fields
    final List<Map<String, dynamic>> unifiedAll = [];
    final Set<String> seenCodes = {};

    if (_allLookupFields.isNotEmpty) {
      for (final f in _allLookupFields) {
        final code = (f['field_code'] ?? f['code'] ?? '').toString().toLowerCase();
        if (code.isNotEmpty && seenCodes.add(code)) {
          final m = Map<String, dynamic>.from(f);
          m['field_code'] = code;
          final isCore = m['category'] == 'Core Configuration Fields' || m['source'] == 'core';
          m['source'] = isCore ? 'core' : (m['is_custom'] == true ? 'custom' : 'suggestion');
          unifiedAll.add(m);
        }
      }
    } else {
      final coreList = _coreFields.isNotEmpty ? _coreFields : _defaultFallbackCoreFields;
      for (final cf in coreList) {
        final code = (cf['field_code'] ?? cf['code'] ?? '').toString().toLowerCase();
        if (code.isNotEmpty && seenCodes.add(code)) {
          final m = Map<String, dynamic>.from(cf);
          m['field_code'] = code;
          m['source'] = 'core';
          unifiedAll.add(m);
        }
      }
      for (final lf in _libraryCatalogFields) {
        final code = (lf['field_code'] ?? lf['code'] ?? '').toString().toLowerCase();
        if (code.isNotEmpty && seenCodes.add(code)) {
          final m = Map<String, dynamic>.from(lf);
          m['field_code'] = code;
          m['source'] = 'suggestion';
          unifiedAll.add(m);
        }
      }
    }

    // Apply Filters & Search
    final filtered = unifiedAll.where((f) {
      final code = (f['field_code'] as String? ?? '').toLowerCase();
      final name = (f['display_label'] ?? f['field_name'] ?? code).toString().toLowerCase();
      final source = f['source'] ?? 'custom';
      final category = (f['category'] ?? '').toString();
      final isActive = f['is_active'] != false;
      final isProtected = _protectedFieldCodes.contains(code) || f['is_locked'] == true || f['is_admin_protected'] == true;

      // Source Filter
      if (_assetFieldFilter == 'Protected' && !isProtected) return false;
      if (_assetFieldFilter == 'Core' && source != 'core') return false;
      if (_assetFieldFilter == 'Suggestion' && source != 'suggestion' && source != 'custom') return false;

      // Industry Group Filter
      if (_selectedIndustryGroupFilter != 'All' && source != 'core') {
        if (category != _selectedIndustryGroupFilter && category != 'Common Asset Fields') {
          return false;
        }
      }

      // Active / Inactive Status Filter
      if (_activeStatusFilter == 'Active' && !isActive) return false;
      if (_activeStatusFilter == 'Inactive' && isActive) return false;

      // Search Query
      if (_assetFieldSearch.isNotEmpty) {
        final q = _assetFieldSearch.toLowerCase();
        final desc = (f['description'] ?? '').toString().toLowerCase();
        return name.contains(q) || code.contains(q) || desc.contains(q);
      }
      return true;
    }).toList();

    final protectedCount = unifiedAll.where((f) {
      final code = (f['field_code'] as String? ?? '').toLowerCase();
      return _protectedFieldCodes.contains(code) || f['is_locked'] == true || f['is_admin_protected'] == true;
    }).length;

    final coreCount = unifiedAll.where((f) => f['source'] == 'core').length;
    final suggestionCount = unifiedAll.where((f) => f['source'] != 'core').length;

    return RefreshIndicator(
      onRefresh: () async {
        await _loadCoreFields();
        await _checkAdminStatus();
      },
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // Informational Notice Card
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.amber.shade50,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.amber.shade300),
            ),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final addBtn = FilledButton.icon(
                  icon: const Icon(Icons.add, size: 16),
                  label: const Text('Add Field', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.teal.shade800,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  ),
                  onPressed: _showAddFieldDialog,
                );
                final infoCol = Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.tune, size: 24, color: Colors.amber.shade900),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Field Lookup Catalog',
                            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Colors.brown.shade900),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            _isAdmin
                                ? 'Reusable asset fields shared across categories. Add new fields or edit labels, field types, and required settings. Purchase & valuation fields apply only to Asset Valuation/TCO (separate from maintenance expenses).'
                                : 'Reusable asset fields shared across categories. Purchase & valuation fields apply only to Asset Valuation/TCO (separate from maintenance expenses).',
                            style: TextStyle(fontSize: 12, color: Colors.brown.shade800, height: 1.3),
                          ),
                        ],
                      ),
                    ),
                  ],
                );
                if (constraints.maxWidth < 540) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      infoCol,
                      const SizedBox(height: 10),
                      Align(alignment: Alignment.centerRight, child: addBtn),
                    ],
                  );
                }
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: infoCol),
                    const SizedBox(width: 12),
                    addBtn,
                  ],
                );
              },
            ),
          ),
          const SizedBox(height: 14),

          // Search Bar
          TextField(
            decoration: InputDecoration(
              hintText: 'Search fields by name, key, or description...',
              prefixIcon: const Icon(Icons.search, size: 20),
              suffixIcon: _assetFieldSearch.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.clear, size: 18),
                      onPressed: () => setState(() => _assetFieldSearch = ''),
                    )
                  : null,
              isDense: true,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            ),
            onChanged: (v) => setState(() => _assetFieldSearch = v.trim()),
          ),
          const SizedBox(height: 10),

          // Filter Controls
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FilterChip(
                label: Text('All (${unifiedAll.length})'),
                selected: _assetFieldFilter == 'All',
                onSelected: (_) => setState(() => _assetFieldFilter = 'All'),
                visualDensity: VisualDensity.compact,
              ),
              FilterChip(
                label: Text('Core ($coreCount)'),
                selected: _assetFieldFilter == 'Core',
                onSelected: (_) => setState(() => _assetFieldFilter = 'Core'),
                visualDensity: VisualDensity.compact,
              ),
              FilterChip(
                label: Text('Suggestions ($suggestionCount)'),
                selected: _assetFieldFilter == 'Suggestion',
                onSelected: (_) => setState(() => _assetFieldFilter = 'Suggestion'),
                visualDensity: VisualDensity.compact,
              ),
              if (_isAdmin)
                FilterChip(
                  avatar: Icon(Icons.lock, size: 12, color: Colors.amber.shade900),
                  label: Text('Protected ($protectedCount)', style: TextStyle(color: Colors.amber.shade900)),
                  selected: _assetFieldFilter == 'Protected',
                  selectedColor: Colors.amber.shade100,
                  onSelected: (_) => setState(() => _assetFieldFilter = 'Protected'),
                  visualDensity: VisualDensity.compact,
                ),
              const SizedBox(width: 8),
              // Status Filter
              FilterChip(
                label: const Text('Active'),
                selected: _activeStatusFilter == 'Active',
                onSelected: (_) => setState(() => _activeStatusFilter = 'Active'),
                visualDensity: VisualDensity.compact,
              ),
              FilterChip(
                label: const Text('Inactive'),
                selected: _activeStatusFilter == 'Inactive',
                onSelected: (_) => setState(() => _activeStatusFilter = 'Inactive'),
                visualDensity: VisualDensity.compact,
              ),
              FilterChip(
                label: const Text('All Statuses'),
                selected: _activeStatusFilter == 'All',
                onSelected: (_) => setState(() => _activeStatusFilter = 'All'),
                visualDensity: VisualDensity.compact,
              ),
            ],
          ),
          const SizedBox(height: 10),

          // Industry Group Dropdown Filter
          Row(
            children: [
              const Text('Industry Group: ', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
              const SizedBox(width: 8),
              Expanded(
                child: AppStandardDropdown<String>(
                  value: _selectedIndustryGroupFilter,
                  items: _industryGroups,
                  labelText: 'Industry Group',
                  hintText: 'Select Industry Group',
                  onChanged: (v) => setState(() => _selectedIndustryGroupFilter = v ?? 'All'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // Header summary
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Showing ${filtered.length} Fields',
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
              ),
              if (_isAdmin)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: Colors.amber.shade50,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: Colors.amber.shade300),
                  ),
                  child: Text(
                    '$protectedCount Protected Defaults',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.amber.shade900),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),

          // List of all Unified Asset Fields
          if (filtered.isEmpty)
            Container(
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(color: Colors.grey.shade50, borderRadius: BorderRadius.circular(8)),
              child: const Center(child: Text('No matching lookup fields found.', style: TextStyle(color: Colors.grey))),
            )
          else
            ...filtered.map((cf) {
              final code = (cf['field_code'] as String? ?? '').toLowerCase();
              final isProtected = _protectedFieldCodes.contains(code) || cf['is_locked'] == true || cf['is_admin_protected'] == true;
              final name = cf['display_label'] ?? cf['field_name'] ?? code;
              final desc = cf['description'] ?? '';
              final type = cf['data_type'] ?? cf['field_type'] ?? 'text';
              final unit = cf['unit'] != null && cf['unit'].toString().isNotEmpty ? ' (${cf['unit']})' : '';
              final source = cf['source'] ?? 'suggestion';
              final category = cf['category'] ?? '';
              final isActive = cf['is_active'] != false;
              final isExpiryDate = type == 'date' && _isFieldExpiryDate(cf);
              final isCore = source == 'core' || category == 'Core Configuration Fields';
              final isValuationField = code == 'purchase_cost' || code == 'common_landed_cost' || code == 'salvage_value' || code == 'purchase_date';

              String friendlyTypeLabel(String raw) {
                switch (raw.toLowerCase()) {
                  case 'short_text':
                  case 'text':
                    return 'Text';
                  case 'long_text':
                  case 'textarea':
                    return 'Long Text';
                  case 'integer':
                  case 'number':
                    return 'Number';
                  case 'decimal':
                    return 'Decimal';
                  case 'currency':
                    return 'Currency';
                  case 'date':
                    return 'Date';
                  case 'dropdown':
                    return 'Dropdown';
                  case 'multi_select':
                    return 'Multi-Select';
                  case 'boolean':
                  case 'yes_no':
                    return 'Yes / No';
                  case 'employee_lookup':
                    return 'Employee Picker';
                  default:
                    return raw;
                }
              }

              String rawOptions = '';
              if (cf['options_json'] != null) {
                try {
                  final decoded = jsonDecode(cf['options_json']);
                  if (decoded is List && decoded.isNotEmpty) {
                    rawOptions = decoded.take(4).join(', ') + (decoded.length > 4 ? '...' : '');
                  }
                } catch (_) {}
              }

              final actionControls = <Widget>[
                IconButton(
                  icon: const Icon(Icons.edit_outlined, size: 18),
                  tooltip: 'Edit Field Properties',
                  onPressed: () => _showEditFieldDialog(cf),
                ),
                if (!isCore && !isProtected)
                  IconButton(
                    icon: Icon(
                      isActive ? Icons.toggle_on : Icons.toggle_off,
                      color: isActive ? Colors.teal : Colors.grey,
                      size: 26,
                    ),
                    tooltip: isActive ? 'Deactivate field' : 'Activate field',
                    onPressed: () => _toggleFieldActive(cf),
                  ),
                if (_isAdmin)
                  if (isProtected)
                    OutlinedButton.icon(
                      icon: Icon(Icons.lock_open, size: 15, color: Colors.orange.shade900),
                      label: const Text('Remove Protection', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.orange.shade900,
                        side: BorderSide(color: Colors.orange.shade400, width: 1.5),
                        backgroundColor: Colors.orange.shade50,
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      ),
                      onPressed: () => _confirmAndToggleCoreFieldProtection(code, name, true),
                    )
                  else
                    FilledButton.icon(
                      icon: const Icon(Icons.lock, size: 15),
                      label: const Text('Make Protected', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.teal.shade700,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      ),
                      onPressed: () => _confirmAndToggleCoreFieldProtection(code, name, false),
                    ),
              ];

              return Card(
                margin: const EdgeInsets.only(bottom: 8),
                elevation: isProtected && _isAdmin ? 2 : 1,
                color: !isActive
                    ? Colors.grey.shade100
                    : (isProtected && _isAdmin ? Colors.amber.shade50.withValues(alpha: 0.35) : null),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                  side: BorderSide(
                    color: isProtected && _isAdmin
                        ? Colors.amber.shade400
                        : (!isActive ? Colors.grey.shade400 : Colors.grey.shade300),
                    width: isProtected && _isAdmin ? 1.5 : 1,
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final isNarrowCard = constraints.maxWidth < 600;
                      final detailsBlock = Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          CircleAvatar(
                            radius: 20,
                            backgroundColor: !isActive
                                ? Colors.grey.shade300
                                : (isProtected && _isAdmin
                                    ? Colors.amber.shade100
                                    : (source == 'core' ? Colors.indigo.shade50 : Colors.teal.shade50)),
                            child: Icon(
                              isProtected && _isAdmin
                                  ? Icons.lock
                                  : (source == 'core' ? Icons.view_headline : Icons.tune),
                              size: 20,
                              color: !isActive
                                  ? Colors.grey.shade600
                                  : (isProtected && _isAdmin
                                      ? Colors.amber.shade900
                                      : (source == 'core' ? Colors.indigo.shade800 : Colors.teal.shade800)),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Wrap(
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  spacing: 6,
                                  runSpacing: 4,
                                  children: [
                                    Text(
                                      name,
                                      style: TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 14,
                                        color: !isActive ? Colors.grey.shade600 : null,
                                        decoration: !isActive ? TextDecoration.lineThrough : null,
                                      ),
                                    ),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: source == 'core'
                                            ? Colors.indigo.shade50
                                            : (source == 'custom' ? Colors.purple.shade50 : Colors.teal.shade50),
                                        borderRadius: BorderRadius.circular(4),
                                        border: Border.all(
                                          color: source == 'core'
                                              ? Colors.indigo.shade200
                                              : (source == 'custom' ? Colors.purple.shade200 : Colors.teal.shade200),
                                        ),
                                      ),
                                      child: Text(
                                        source == 'core' ? 'Standard Asset' : (source == 'custom' ? 'Custom' : 'Reusable'),
                                        style: TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.bold,
                                          color: source == 'core'
                                              ? Colors.indigo.shade800
                                              : (source == 'custom' ? Colors.purple.shade800 : Colors.teal.shade800),
                                        ),
                                      ),
                                    ),
                                    if (isValuationField)
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                        decoration: BoxDecoration(
                                          color: Colors.indigo.shade50,
                                          borderRadius: BorderRadius.circular(4),
                                          border: Border.all(color: Colors.indigo.shade300),
                                        ),
                                        child: Text(
                                          'Asset Purchase & Valuation',
                                          style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.indigo.shade900),
                                        ),
                                      ),
                                    if (category.isNotEmpty && source != 'core')
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                        decoration: BoxDecoration(
                                          color: Colors.blueGrey.shade50,
                                          borderRadius: BorderRadius.circular(4),
                                          border: Border.all(color: Colors.blueGrey.shade200),
                                        ),
                                        child: Text(
                                          category,
                                          style: TextStyle(fontSize: 10, color: Colors.blueGrey.shade800),
                                        ),
                                      ),
                                    if (isExpiryDate)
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
                                    if (!isActive)
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                        decoration: BoxDecoration(
                                          color: Colors.red.shade50,
                                          borderRadius: BorderRadius.circular(4),
                                          border: Border.all(color: Colors.red.shade200),
                                        ),
                                        child: Text(
                                          'Inactive',
                                          style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.red.shade800),
                                        ),
                                      ),
                                    if (isProtected && _isAdmin)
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
                                const SizedBox(height: 4),
                                Text(
                                  'Type: ${friendlyTypeLabel(type.toString())}$unit • ID: $code',
                                  style: TextStyle(fontSize: 12, color: Colors.grey.shade800, fontWeight: FontWeight.w500),
                                ),
                                if (rawOptions.isNotEmpty) ...[
                                  const SizedBox(height: 2),
                                  Text('Options: $rawOptions', style: TextStyle(fontSize: 11, color: Colors.grey.shade700)),
                                ],
                                if (desc.isNotEmpty) ...[
                                  const SizedBox(height: 2),
                                  Text(desc, style: TextStyle(fontSize: 11, color: Colors.grey.shade600)),
                                ],
                              ],
                            ),
                          ),
                        ],
                      );

                      if (isNarrowCard) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            detailsBlock,
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              alignment: WrapAlignment.end,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: actionControls,
                            ),
                          ],
                        );
                      }

                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Expanded(child: detailsBlock),
                          const SizedBox(width: 8),
                          Wrap(
                            spacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: actionControls,
                          ),
                        ],
                      );
                    },
                  ),
                ),
              );
            }),
        ],
      ),
    );
  }
}

class _AssetDialogLifecycleScope extends StatefulWidget {
  final Widget child;
  final VoidCallback onDispose;

  const _AssetDialogLifecycleScope({
    required this.child,
    required this.onDispose,
  });

  @override
  State<_AssetDialogLifecycleScope> createState() =>
      _AssetDialogLifecycleScopeState();
}

class _AssetDialogLifecycleScopeState extends State<_AssetDialogLifecycleScope> {
  @override
  void dispose() {
    widget.onDispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
