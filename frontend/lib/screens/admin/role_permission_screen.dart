import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../providers/company_provider.dart';
import '../../services/api_service.dart';
import '../../widgets/custom_scaffold.dart';

class RolePermissionScreen extends StatefulWidget {
  final int? initialRoleId;

  const RolePermissionScreen({super.key, this.initialRoleId});

  static String formatModuleName(String module) => _formatGroupTitle(module);
  static String formatProcessName(String proc) => proc.replaceAll('_', ' ').toUpperCase();
  static IconData getModuleIcon(String module) => _getGroupIcon(module);

  static IconData _getGroupIcon(String group) {
    switch (group.toLowerCase()) {
      case 'hr':
        return Icons.people_alt_outlined;
      case 'purchases':
        return Icons.shopping_cart_outlined;
      case 'sales':
        return Icons.point_of_sale_outlined;
      case 'inventory':
        return Icons.warehouse_outlined;
      case 'production':
        return Icons.precision_manufacturing_outlined;
      case 'assets':
        return Icons.business_center_outlined;
      case 'treasury':
      case 'ledger':
        return Icons.account_balance_wallet_outlined;
      case 'settings':
        return Icons.tune_outlined;
      case 'system':
        return Icons.admin_panel_settings_outlined;
      default:
        return Icons.folder_outlined;
    }
  }

  static String _formatGroupTitle(String group) {
    switch (group.toLowerCase()) {
      case 'hr':
        return 'HR & Labor';
      case 'purchases':
        return 'Purchases & Suppliers';
      case 'sales':
        return 'Sales & Billing';
      case 'inventory':
        return 'Inventory & Warehouse';
      case 'production':
        return 'Production & Manufacturing';
      case 'assets':
        return 'Universal Asset Management';
      case 'treasury':
      case 'ledger':
        return 'Treasury & Daily Ledger';
      case 'settings':
        return 'Settings & Master Config';
      case 'system':
        return 'Analytics & Administration';
      default:
        return group.toUpperCase();
    }
  }

  @override
  State<RolePermissionScreen> createState() => _RolePermissionScreenState();
}

/// Node representation for the hierarchical role permissions tree
class PermissionTreeNode {
  final String key;
  final String title;
  final String? subtitle;
  final String? permissionCode;
  int? permissionId;
  final String riskLevel; // 'critical', 'operational', 'config', 'standard'
  final bool isSensitive;
  final IconData? icon;
  final Color? color;
  final List<PermissionTreeNode> children;
  PermissionTreeNode? parent;

  PermissionTreeNode({
    required this.key,
    required this.title,
    this.subtitle,
    this.permissionCode,
    this.permissionId,
    this.riskLevel = 'standard',
    this.isSensitive = false,
    this.icon,
    this.color,
    List<PermissionTreeNode>? children,
  }) : children = children ?? [] {
    for (final child in this.children) {
      child.parent = this;
    }
  }

  Set<int> get allDescendantPermissionIds {
    final ids = <int>{};
    if (permissionId != null) ids.add(permissionId!);
    for (final c in children) {
      ids.addAll(c.allDescendantPermissionIds);
    }
    return ids;
  }

  bool isGranted(Set<int> grantedIds) {
    if (permissionId != null) {
      return grantedIds.contains(permissionId);
    }
    return children.isNotEmpty && children.any((c) => c.isGranted(grantedIds));
  }

  bool isFullyGranted(Set<int> grantedIds) {
    final allIds = allDescendantPermissionIds;
    if (allIds.isEmpty) return false;
    return grantedIds.containsAll(allIds);
  }

  int grantedCount(Set<int> grantedIds) {
    final allIds = allDescendantPermissionIds;
    return allIds.where((id) => grantedIds.contains(id)).length;
  }

  int totalCount() {
    return allDescendantPermissionIds.length;
  }
}

class _RolePermissionScreenState extends State<RolePermissionScreen>
    with SingleTickerProviderStateMixin {
  final ApiService _api = ApiService();
  late TabController _tabController;

  bool _isLoading = true;
  bool _isSaving = false;
  String? _errorMessage;

  // Metadata
  List<Map<String, dynamic>> _roles = [];
  List<Map<String, dynamic>> _allPermissions = [];
  List<Map<String, dynamic>> _companies = [];
  List<dynamic> _users = [];

  // Selected Role State
  int? _selectedRoleId;
  Map<String, dynamic>? _selectedRole;
  final Set<int> _selectedPermissionIds = {};
  final Set<int> _initialPermissionIds = {};
  final Map<String, bool> _expandedNodeStates = {};

  // Filtering & Search
  String _roleSearchQuery = '';
  String _roleScopeFilter = 'all'; // 'all', 'system', 'organisation', 'company', 'read_only'
  String _permissionSearchQuery = '';
  String _selectedGroupFilter = 'all'; // 'all' or module group key
  String _selectedRiskFilter = 'all'; // 'all', 'critical', 'operational', 'standard', 'config'
  final ScrollController _groupScrollController = ScrollController();

  // Tab 2: User Effective Permissions
  int? _effUserId;
  int? _effCompanyId;
  Map<String, dynamic>? _userEffectiveData;
  bool _loadingEffective = false;
  String? _effError;

  // Group Definitions (Canonical 9 Groups)
  final List<Map<String, dynamic>> _groupMetadata = [
    {'key': 'all', 'title': 'All Capabilities', 'icon': Icons.apps_outlined, 'color': Colors.blueGrey},
    {'key': 'hr', 'title': 'HR & Labor', 'icon': Icons.people_alt_outlined, 'color': Colors.blue},
    {'key': 'purchases', 'title': 'Purchases & Suppliers', 'icon': Icons.shopping_cart_outlined, 'color': Colors.indigo},
    {'key': 'sales', 'title': 'Sales & Billing', 'icon': Icons.point_of_sale_outlined, 'color': Colors.teal},
    {'key': 'inventory', 'title': 'Inventory & Warehouse', 'icon': Icons.warehouse_outlined, 'color': Colors.amber},
    {'key': 'production', 'title': 'Production & Manufacturing', 'icon': Icons.precision_manufacturing_outlined, 'color': Colors.orange},
    {'key': 'assets', 'title': 'Universal Assets', 'icon': Icons.business_center_outlined, 'color': Colors.purple},
    {'key': 'ledger', 'title': 'Treasury & Ledger', 'icon': Icons.account_balance_wallet_outlined, 'color': Colors.green},
    {'key': 'settings', 'title': 'Settings & Config', 'icon': Icons.tune_outlined, 'color': Colors.cyan},
    {'key': 'system', 'title': 'Administration', 'icon': Icons.admin_panel_settings_outlined, 'color': Colors.deepPurple},
  ];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _tabController.addListener(() {
      if (mounted) setState(() {});
    });
    _loadInitialData();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _groupScrollController.dispose();
    super.dispose();
  }

  bool get _hasUnsavedChanges {
    if (_selectedPermissionIds.length != _initialPermissionIds.length) return true;
    return !_selectedPermissionIds.containsAll(_initialPermissionIds);
  }

  Future<void> _loadInitialData() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final results = await Future.wait([
        _api.fetchRoles(),
        _api.fetchSystemPermissions(),
        _api.fetchCompanies().catchError((_) => <Map<String, dynamic>>[]),
        _api.getUsers().catchError((_) => <dynamic>[]),
      ]);

      _roles = List<Map<String, dynamic>>.from(results[0]);
      _allPermissions = List<Map<String, dynamic>>.from(results[1]);
      _companies = List<Map<String, dynamic>>.from(results[2]);
      _users = List<dynamic>.from(results[3]);

      // Select initial role
      if (_roles.isNotEmpty) {
        int targetId = widget.initialRoleId ?? _roles.first['id'] as int;
        final match = _roles.firstWhere((r) => r['id'] == targetId, orElse: () => _roles.first);
        await _selectRole(match['id'] as int);
      }
    } catch (e) {
      _errorMessage = 'Failed to load access control registry: $e';
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _selectRole(int roleId) async {
    if (_hasUnsavedChanges) {
      final discard = await _showDiscardChangesDialog();
      if (!discard) return;
    }

    final role = _roles.firstWhere((r) => r['id'] == roleId, orElse: () => <String, dynamic>{});
    setState(() {
      _selectedRoleId = roleId;
      _selectedRole = role;
      _selectedPermissionIds.clear();
      _initialPermissionIds.clear();
    });

    try {
      final grantedIds = await _api.fetchRolePermissions(roleId);
      if (mounted) {
        setState(() {
          _selectedPermissionIds.addAll(grantedIds);
          _initialPermissionIds.addAll(grantedIds);
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to load permissions for role: $e')),
        );
      }
    }
  }

  Future<bool> _showDiscardChangesDialog() async {
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Discard Unsaved Changes?'),
        content: const Text('You have modified permission selections for this role. Switching roles will discard those changes.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Discard Changes'),
          ),
        ],
      ),
    );
    return result ?? false;
  }

  bool get _canEditCurrentRole {
    final cp = Provider.of<CompanyProvider>(context, listen: false);
    if (cp.isSuperAdmin) return true;
    if (cp.isReadOnly) return false;
    if (_selectedRole == null) return false;

    final roleName = (_selectedRole!['name'] ?? '').toString();
    final roleScope = (_selectedRole!['scope'] ?? '').toString().toLowerCase();
    final roleOrgId = _selectedRole!['organisation_id'] ?? _selectedRole!['organization_id'];

    // 1. Cannot edit system-scoped or platform template roles
    if (roleScope == 'system' || roleOrgId == null) return false;

    // 2. Cannot edit roles of other organisations
    if (cp.currentOrgId != null && roleOrgId != null && roleOrgId != cp.currentOrgId) return false;

    // 3. Issue 2: Self-modification prohibited: cannot edit own assigned role
    if (roleName.toLowerCase() == (cp.currentRole ?? '').toLowerCase() ||
        roleName.toLowerCase() == (cp.userGlobalRole ?? '').toLowerCase()) {
      return false;
    }

    return true;
  }

  String? get _editDisabledReason {
    final cp = Provider.of<CompanyProvider>(context, listen: false);
    if (cp.isSuperAdmin) return null;
    if (cp.isReadOnly) return 'Read-Only Mode: You do not have permission to alter roles or permissions.';
    if (_selectedRole == null) return null;

    final roleName = (_selectedRole!['name'] ?? '').toString();
    final roleScope = (_selectedRole!['scope'] ?? '').toString().toLowerCase();
    final roleOrgId = _selectedRole!['organisation_id'] ?? _selectedRole!['organization_id'];

    if (roleScope == 'system' || roleOrgId == null) {
      return 'System Platform Role: Only System SuperAdmin can modify system-level template roles.';
    }
    if (cp.currentOrgId != null && roleOrgId != null && roleOrgId != cp.currentOrgId) {
      return 'Cross-Organisation Isolation: You cannot modify roles belonging to another organisation.';
    }
    if (roleName.toLowerCase() == (cp.currentRole ?? '').toLowerCase() ||
        roleName.toLowerCase() == (cp.userGlobalRole ?? '').toLowerCase()) {
      return 'Self-Modification Prohibited: This is your active role. You cannot modify your own assigned permissions.';
    }
    return null;
  }

  Future<void> _savePermissions() async {
    if (_selectedRoleId == null || _isSaving) return;
    if (!_canEditCurrentRole) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: Colors.red.shade700,
          content: Text(_editDisabledReason ?? 'You do not have permission to modify this role.'),
        ),
      );
      return;
    }

    setState(() {
      _isSaving = true;
    });

    try {
      final success = await _api.updateRolePermissions(
        _selectedRoleId!,
        _selectedPermissionIds.toList(),
      );

      if (success && mounted) {
        setState(() {
          _initialPermissionIds.clear();
          _initialPermissionIds.addAll(_selectedPermissionIds);
          if (_selectedRole != null) {
            _selectedRole!['permissions_count'] = _selectedPermissionIds.length;
          }
        });

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: Colors.green.shade700,
            content: Text('Successfully updated permissions (${_selectedPermissionIds.length} granted) for ${_selectedRole?['name'] ?? 'role'}.'),
          ),
        );
      } else {
        throw Exception('Failed to persist permissions.');
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(backgroundColor: Colors.red.shade700, content: Text('Error saving permissions: $e')),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isSaving = false;
        });
      }
    }
  }

  Future<void> _applyRolePreset(String presetKey) async {
    setState(() {
      _isLoading = true;
    });

    try {
      final defaults = await _api.fetchRoleDefaults(presetKey);
      if (defaults != null && defaults['permission_ids'] != null) {
        final List<dynamic> pids = defaults['permission_ids'];
        final Set<int> newSet = pids.map((e) => e as int).toSet();

        if (mounted) {
          setState(() {
            _selectedPermissionIds.clear();
            _selectedPermissionIds.addAll(newSet);
          });
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Applied "${defaults['preset_name'] ?? presetKey}" preset template (${newSet.length} permissions). Click Save Changes to commit.'),
            ),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to load preset: $e')),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  String _deriveRiskLevel(Map<String, dynamic> perm) {
    final code = (perm['permission_code'] ?? '').toString().toLowerCase();
    final action = (perm['action'] ?? '').toString().toLowerCase();

    if (code.contains('disburse') || code.contains('cancel') || code.contains('reverse') ||
        code.contains('delete') || code.contains('purge') || code.contains('database') ||
        code.contains('core_fields') || code.contains('reset')) {
      return 'critical';
    }
    if (action.contains('create') || action.contains('edit') || action.contains('mark') ||
        action.contains('calculate') || action.contains('adjust') || action.contains('transfer')) {
      return 'operational';
    }
    if (code.contains('manage') || code.contains('config') || code.contains('lookups') || code.contains('fields')) {
      return 'config';
    }
    return 'standard';
  }

  Color _getRiskColor(String risk) {
    switch (risk) {
      case 'critical':
        return Colors.red.shade700;
      case 'operational':
        return Colors.orange.shade800;
      case 'config':
        return Colors.purple.shade700;
      case 'standard':
      default:
        return Colors.green.shade700;
    }
  }

  String _getRiskLabel(String risk) {
    switch (risk) {
      case 'critical':
        return 'CRITICAL / FINANCIAL';
      case 'operational':
        return 'OPERATIONAL';
      case 'config':
        return 'MASTER CONFIG';
      case 'standard':
      default:
        return 'STANDARD READ';
    }
  }

  @override
  Widget build(BuildContext context) {
    return CustomScaffold(
      title: 'Access Control Center',
      bottom: TabBar(
        controller: _tabController,
        tabs: const [
          Tab(icon: Icon(Icons.security_outlined), text: 'Role Permissions Matrix'),
          Tab(icon: Icon(Icons.manage_accounts_outlined), text: 'User Effective Capabilities'),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _errorMessage != null
              ? Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(Icons.error_outline, size: 48, color: Colors.red),
                      const SizedBox(height: 12),
                      Text(_errorMessage!, style: const TextStyle(color: Colors.red)),
                      const SizedBox(height: 16),
                      ElevatedButton(
                        onPressed: _loadInitialData,
                        child: const Text('Retry'),
                      ),
                    ],
                  ),
                )
              : TabBarView(
                  controller: _tabController,
                  children: [
                    _buildRolePermissionsTab(),
                    _buildUserEffectiveTab(),
                  ],
                ),
    );
  }

  // ══════════════════════════════════════════════════════════════════════════
  // TAB 1: ROLE PERMISSIONS MATRIX (FULLY SCROLLABLE)
  // ══════════════════════════════════════════════════════════════════════════

  Widget _buildRolePermissionsTab() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isDesktop = constraints.maxWidth >= 900;

        return Column(
          children: [
            Expanded(
              child: isDesktop
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: 320,
                          child: _buildRoleDirectorySidebar(),
                        ),
                        const VerticalDivider(width: 1),
                        Expanded(
                          child: _buildUnifiedScrollableEditor(isDesktop: true),
                        ),
                      ],
                    )
                  : _buildUnifiedScrollableEditor(isDesktop: false),
            ),
            if (_hasUnsavedChanges) _buildStickyActionBar(),
          ],
        );
      },
    );
  }

  Widget _buildRoleDropdownSelector() {
    return DropdownButtonFormField<int>(
      initialValue: _selectedRoleId,
      isExpanded: true,
      decoration: InputDecoration(
        labelText: 'Select Role to Configure',
        prefixIcon: const Icon(Icons.shield_outlined),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      ),
      items: _roles.map((r) {
        final name = r['name'] ?? 'Role ${r['id']}';
        final scope = (r['scope'] ?? 'company').toString().toUpperCase();
        return DropdownMenuItem<int>(
          value: r['id'] as int,
          child: Text('$name ($scope)', overflow: TextOverflow.ellipsis),
        );
      }).toList(),
      onChanged: (val) {
        if (val != null) _selectRole(val);
      },
    );
  }

  Widget _buildRoleDirectorySidebar() {
    final cp = Provider.of<CompanyProvider>(context, listen: false);
    final isSuper = cp.isSuperAdmin;
    final userOrgId = cp.currentOrgId;
    final currentRole = cp.currentRole;
    final userGlobalRole = cp.userGlobalRole;

    final filteredRoles = _roles.where((r) {
      final name = (r['name'] ?? '').toString().toLowerCase();
      final code = (r['code'] ?? '').toString().toLowerCase();
      final scope = (r['scope'] ?? '').toString().toLowerCase();
      final roleOrgId = r['organisation_id'] ?? r['organization_id'];

      // Non-superadmin cannot view or modify system-scoped roles
      if (!isSuper && (scope == 'system' || roleOrgId == null)) {
        return false;
      }

      // Non-superadmin cannot view or modify roles of other organisations
      if (!isSuper && userOrgId != null && roleOrgId != null && roleOrgId != userOrgId) {
        return false;
      }

      final matchesQuery = _roleSearchQuery.isEmpty ||
          name.contains(_roleSearchQuery.toLowerCase()) ||
          code.contains(_roleSearchQuery.toLowerCase());

      final matchesScope = _roleScopeFilter == 'all' ||
          scope == _roleScopeFilter.toLowerCase() ||
          (_roleScopeFilter == 'organisation' && (scope == 'organization' || scope == 'organisation'));

      return matchesQuery && matchesScope;
    }).toList();

    return Container(
      color: Theme.of(context).cardColor,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12.0),
            child: Column(
              children: [
                TextField(
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search, size: 20),
                    hintText: 'Search roles...',
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  onChanged: (v) => setState(() => _roleSearchQuery = v),
                ),
                const SizedBox(height: 8),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      _buildScopeFilterChip('all', 'All'),
                      const SizedBox(width: 4),
                      _buildScopeFilterChip('system', 'System'),
                      const SizedBox(width: 4),
                      _buildScopeFilterChip('organisation', 'Org'),
                      const SizedBox(width: 4),
                      _buildScopeFilterChip('company', 'Company'),
                      const SizedBox(width: 4),
                      _buildScopeFilterChip('read_only', 'Read Only'),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: filteredRoles.isEmpty
                ? const Center(child: Text('No roles found.'))
                : ListView.separated(
                    itemCount: filteredRoles.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (ctx, idx) {
                      final r = filteredRoles[idx];
                      final isSelected = r['id'] == _selectedRoleId;
                      final scope = (r['scope'] ?? 'company').toString().toLowerCase();
                      final userCount = r['assigned_users_count'] ?? 0;
                      final permCount = r['permissions_count'] ?? (isSelected ? _selectedPermissionIds.length : 0);

                      Color scopeColor = Colors.green;
                      if (scope == 'system') scopeColor = Colors.purple;
                      if (scope == 'organisation' || scope == 'organization') scopeColor = Colors.blue;
                      if (scope == 'read_only' || scope == 'readonly') scopeColor = Colors.teal;

                      final isSelfRole = !isSuper && (
                        (r['name'] ?? '').toString().toLowerCase() == (currentRole ?? '').toLowerCase() ||
                        (r['name'] ?? '').toString().toLowerCase() == (userGlobalRole ?? '').toLowerCase()
                      );

                      return ListTile(
                        selected: isSelected,
                        selectedTileColor: Theme.of(context).primaryColor.withValues(alpha: 0.08),
                        title: Row(
                          children: [
                            Expanded(
                              child: Text(
                                r['name'] ?? 'Unnamed',
                                style: TextStyle(
                                  fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                                  color: isSelected ? Theme.of(context).primaryColor : null,
                                ),
                              ),
                            ),
                            if (isSelfRole)
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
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
                                      'YOUR ROLE',
                                      style: TextStyle(fontSize: 9, fontWeight: FontWeight.bold, color: Colors.amber.shade900),
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const SizedBox(height: 4),
                            Row(
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: scopeColor.withValues(alpha: 0.12),
                                    borderRadius: BorderRadius.circular(4),
                                    border: Border.all(color: scopeColor.withValues(alpha: 0.4)),
                                  ),
                                  child: Text(
                                    scope.toUpperCase(),
                                    style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: scopeColor),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text('$userCount users', style: TextStyle(fontSize: 11, color: Colors.grey.shade600)),
                                const Spacer(),
                                Text('$permCount / 88', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600)),
                              ],
                            ),
                          ],
                        ),
                        onTap: () => _selectRole(r['id'] as int),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildScopeFilterChip(String scopeKey, String label) {
    final isSelected = _roleScopeFilter == scopeKey;
    return ChoiceChip(
      label: Text(label, style: TextStyle(fontSize: 11, color: isSelected ? Colors.white : null)),
      selected: isSelected,
      onSelected: (val) {
        if (val) setState(() => _roleScopeFilter = scopeKey);
      },
    );
  }

  /// Unified scrollable container: the entire page scrolls seamlessly from top to bottom
  Widget _buildUnifiedScrollableEditor({required bool isDesktop}) {
    if (_selectedRole == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24.0),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (!isDesktop) ...[
                _buildRoleDropdownSelector(),
                const SizedBox(height: 24),
              ],
              const Icon(Icons.touch_app_outlined, size: 48, color: Colors.grey),
              const SizedBox(height: 12),
              const Text('Select a role to inspect and configure permissions.', style: TextStyle(fontSize: 15, color: Colors.grey)),
            ],
          ),
        ),
      );
    }

    final role = _selectedRole!;

    return SingleChildScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.only(bottom: 40),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // On mobile, show Role Dropdown right at the top
          if (!isDesktop)
            Container(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              color: Theme.of(context).cardColor,
              child: _buildRoleDropdownSelector(),
            ),

          // Role Header & Controls
          _buildRoleHeaderControls(role),

          const Divider(height: 1),

          // Hierarchical Tree Editor
          _buildHierarchicalTreeEditor(),
        ],
      ),
    );
  }

  Widget _buildRoleHeaderControls(Map<String, dynamic> role) {
    return Container(
      padding: const EdgeInsets.all(16.0),
      color: Theme.of(context).cardColor,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Role Title + Preset Loader & Save Action
          LayoutBuilder(builder: (context, box) {
            final isNarrow = box.maxWidth < 600;

            final actionControls = Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (_canEditCurrentRole) _buildPresetDropdown(),
                ElevatedButton.icon(
                  icon: _isSaving
                      ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : Icon(!_canEditCurrentRole ? Icons.lock : (_hasUnsavedChanges ? Icons.save : Icons.check_circle_outline), size: 16),
                  label: Text(_isSaving
                      ? 'Saving...'
                      : (!_canEditCurrentRole
                          ? 'Role Locked'
                          : (_hasUnsavedChanges ? 'Save Permissions *' : 'Set Permissions'))),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: !_canEditCurrentRole
                        ? Colors.grey.shade400
                        : (_hasUnsavedChanges ? Theme.of(context).primaryColor : Colors.teal.shade700),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  onPressed: (_isSaving || !_canEditCurrentRole)
                      ? null
                      : (_hasUnsavedChanges ? _savePermissions : null),
                ),
              ],
            );

            if (isNarrow) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    role['name'] ?? 'Role Details',
                    style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    role['description'] ?? 'No description provided.',
                    style: TextStyle(fontSize: 13, color: Colors.grey.shade600),
                  ),
                  const SizedBox(height: 10),
                  actionControls,
                ],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        role['name'] ?? 'Role Details',
                        style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        role['description'] ?? 'No description provided.',
                        style: TextStyle(fontSize: 13, color: Colors.grey.shade600),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                actionControls,
              ],
            );
          }),
          if (_editDisabledReason != null)
            Container(
              margin: const EdgeInsets.only(top: 8, bottom: 4),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.amber.shade50,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.amber.shade300),
              ),
              child: Row(
                children: [
                  Icon(Icons.lock, size: 16, color: Colors.amber.shade900),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _editDisabledReason!,
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Colors.amber.shade900),
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 12),

          // Search & Risk Filter Toolbar
          LayoutBuilder(builder: (context, box) {
            final isNarrow = box.maxWidth < 600;
            if (isNarrow) {
              return Column(
                children: [
                  TextField(
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.search, size: 20),
                      hintText: 'Search capabilities by name, description...',
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                    onChanged: (v) => setState(() => _permissionSearchQuery = v),
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    initialValue: _selectedRiskFilter,
                    isDense: true,
                    decoration: InputDecoration(
                      labelText: 'Risk Level Filter',
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    ),
                    items: const [
                      DropdownMenuItem(value: 'all', child: Text('All Risk Levels')),
                      DropdownMenuItem(value: 'critical', child: Text('🔴 Critical / Financial')),
                      DropdownMenuItem(value: 'operational', child: Text('🟡 Operational')),
                      DropdownMenuItem(value: 'config', child: Text('🟣 Master Config')),
                      DropdownMenuItem(value: 'standard', child: Text('🟢 Standard Read')),
                    ],
                    onChanged: (v) {
                      if (v != null) setState(() => _selectedRiskFilter = v);
                    },
                  ),
                ],
              );
            }
            return Row(
              children: [
                Expanded(
                  child: TextField(
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.search, size: 20),
                      hintText: 'Search capabilities by name, description, or action...',
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                    onChanged: (v) => setState(() => _permissionSearchQuery = v),
                  ),
                ),
                const SizedBox(width: 8),
                DropdownButton<String>(
                  value: _selectedRiskFilter,
                  underline: const SizedBox(),
                  items: const [
                    DropdownMenuItem(value: 'all', child: Text('All Risk Levels')),
                    DropdownMenuItem(value: 'critical', child: Text('🔴 Critical')),
                    DropdownMenuItem(value: 'operational', child: Text('🟡 Operational')),
                    DropdownMenuItem(value: 'config', child: Text('🟣 Config')),
                    DropdownMenuItem(value: 'standard', child: Text('🟢 Standard')),
                  ],
                  onChanged: (v) {
                    if (v != null) setState(() => _selectedRiskFilter = v);
                  },
                ),
              ],
            );
          }),
          const SizedBox(height: 12),

          // Access Sub Topics Header & Horizontal Scroll Row with Left/Right Arrows
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Access Sub Topics',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: Colors.grey.shade700,
                  letterSpacing: 0.3,
                ),
              ),
              Text(
                'Click arrows or swipe to navigate',
                style: TextStyle(fontSize: 11, color: Colors.grey.shade500),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              IconButton(
                icon: const Icon(Icons.arrow_back_ios_new, size: 16),
                tooltip: 'Scroll Sub Topics Left',
                style: IconButton.styleFrom(
                  backgroundColor: Colors.grey.shade100,
                  foregroundColor: Colors.blueGrey.shade800,
                  padding: EdgeInsets.zero,
                  minimumSize: const Size(32, 32),
                  visualDensity: VisualDensity.compact,
                ),
                onPressed: () {
                  if (!_groupScrollController.hasClients) return;
                  final target = (_groupScrollController.offset - 250).clamp(
                    0.0,
                    _groupScrollController.position.maxScrollExtent,
                  );
                  _groupScrollController.animateTo(
                    target,
                    duration: const Duration(milliseconds: 250),
                    curve: Curves.easeInOut,
                  );
                },
              ),
              const SizedBox(width: 4),
              Expanded(
                child: SingleChildScrollView(
                  controller: _groupScrollController,
                  scrollDirection: Axis.horizontal,
                  physics: const BouncingScrollPhysics(),
                  child: Row(
                    children: _groupMetadata.map((g) {
                      final key = g['key'] as String;
                      final isSel = _selectedGroupFilter == key;
                      final count = key == 'all'
                          ? _allPermissions.length
                          : _allPermissions.where((p) {
                              final pMod = (p['module'] ?? '').toString().toLowerCase();
                              if (key == 'ledger') return pMod == 'ledger' || pMod == 'treasury';
                              if (key == 'settings') return pMod == 'settings' || pMod == 'config';
                              return pMod == key;
                            }).length;

                      return Padding(
                        padding: const EdgeInsets.only(right: 6.0),
                        child: FilterChip(
                          avatar: Icon(g['icon'] as IconData, size: 16, color: isSel ? Colors.white : (g['color'] as Color)),
                          label: Text('${g['title']} ($count)'),
                          selected: isSel,
                          selectedColor: Theme.of(context).primaryColor,
                          labelStyle: TextStyle(
                            fontSize: 12,
                            color: isSel ? Colors.white : null,
                            fontWeight: isSel ? FontWeight.bold : FontWeight.normal,
                          ),
                          onSelected: (val) {
                            if (val) setState(() => _selectedGroupFilter = key);
                          },
                        ),
                      );
                    }).toList(),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              IconButton(
                icon: const Icon(Icons.arrow_forward_ios, size: 16),
                tooltip: 'Scroll Sub Topics Right',
                style: IconButton.styleFrom(
                  backgroundColor: Colors.grey.shade100,
                  foregroundColor: Colors.blueGrey.shade800,
                  padding: EdgeInsets.zero,
                  minimumSize: const Size(32, 32),
                  visualDensity: VisualDensity.compact,
                ),
                onPressed: () {
                  if (!_groupScrollController.hasClients) return;
                  final target = (_groupScrollController.offset + 250).clamp(
                    0.0,
                    _groupScrollController.position.maxScrollExtent,
                  );
                  _groupScrollController.animateTo(
                    target,
                    duration: const Duration(milliseconds: 250),
                    curve: Curves.easeInOut,
                  );
                },
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildHierarchicalTreeEditor() {
    final tree = _buildPermissionTree();
    final matchingRoots = tree.where((r) => _matchesModuleGroup(r) && (_matchesFilter(r) || r.children.any((c) => _matchesFilter(c)))).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Action toolbar: Expand / Collapse All & Grant / Revoke
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          color: Colors.grey.shade50,
          child: Row(
            children: [
              Text(
                'Role Permissions Tree (${_selectedPermissionIds.length} of ${_allPermissions.length} granted)',
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
              ),
              const Spacer(),
              TextButton.icon(
                icon: const Icon(Icons.unfold_more, size: 14),
                label: const Text('Expand All', style: TextStyle(fontSize: 11)),
                onPressed: () => _setAllExpanded(true),
              ),
              const SizedBox(width: 4),
              TextButton.icon(
                icon: const Icon(Icons.unfold_less, size: 14),
                label: const Text('Collapse All', style: TextStyle(fontSize: 11)),
                onPressed: () => _setAllExpanded(false),
              ),
              const SizedBox(width: 6),
              OutlinedButton.icon(
                icon: const Icon(Icons.done_all, size: 13),
                label: const Text('Grant All', style: TextStyle(fontSize: 11)),
                onPressed: () {
                  setState(() {
                    for (final p in _allPermissions) {
                      _selectedPermissionIds.add(p['id'] as int);
                    }
                  });
                },
              ),
              const SizedBox(width: 4),
              OutlinedButton.icon(
                icon: const Icon(Icons.remove_done, size: 13),
                label: const Text('Revoke All', style: TextStyle(fontSize: 11)),
                onPressed: () {
                  setState(() {
                    _selectedPermissionIds.clear();
                  });
                },
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.all(16.0),
          child: matchingRoots.isEmpty
              ? Container(
                  padding: const EdgeInsets.all(32),
                  alignment: Alignment.center,
                  child: const Text('No modules match your search query or filter.'),
                )
              : Column(
                  children: matchingRoots.map((r) => _buildTreeNodeWidget(r, 0)).toList(),
                ),
        ),
      ],
    );
  }

  bool _matchesModuleGroup(PermissionTreeNode rootNode) {
    if (_selectedGroupFilter == 'all') return true;
    switch (_selectedGroupFilter) {
      case 'hr':
        return rootNode.key == 'mod_hr';
      case 'inventory':
        return rootNode.key == 'mod_inventory';
      case 'purchases':
      case 'sales':
      case 'production':
        return rootNode.key == 'mod_operations';
      case 'assets':
        return rootNode.key == 'mod_assets';
      case 'ledger':
        return rootNode.key == 'mod_ledger';
      case 'settings':
      case 'system':
        return rootNode.key == 'mod_settings';
      default:
        return true;
    }
  }

  bool _matchesFilter(PermissionTreeNode node) {
    if (_permissionSearchQuery.isNotEmpty) {
      final q = _permissionSearchQuery.toLowerCase();
      final tMatch = node.title.toLowerCase().contains(q);
      final sMatch = (node.subtitle ?? '').toLowerCase().contains(q);
      final cMatch = (node.permissionCode ?? '').toLowerCase().contains(q);
      if (tMatch || sMatch || cMatch) return true;
    }

    if (_selectedRiskFilter != 'all') {
      if (node.permissionId != null && node.riskLevel == _selectedRiskFilter) {
        return true;
      }
    }

    if (_permissionSearchQuery.isEmpty && _selectedRiskFilter == 'all') {
      return true;
    }

    return node.children.any((c) => _matchesFilter(c));
  }

  void _setAllExpanded(bool expanded) {
    final tree = _buildPermissionTree();
    setState(() {
      void recurse(PermissionTreeNode n) {
        _expandedNodeStates[n.key] = expanded;
        for (final c in n.children) {
          recurse(c);
        }
      }
      for (final root in tree) {
        recurse(root);
      }
    });
  }

  void _onToggleNode(PermissionTreeNode node, bool enable) {
    setState(() {
      if (!enable) {
        // Cascading disable: turn off this node and ALL descendant permissions
        final descendantIds = node.allDescendantPermissionIds;
        _selectedPermissionIds.removeAll(descendantIds);
      } else {
        // Selective activation:
        if (node.permissionId != null) {
          _selectedPermissionIds.add(node.permissionId!);
        }

        // Unfold / expand this node
        _expandedNodeStates[node.key] = true;

        // Ensure ancestors view permissions and expansion are turned ON
        PermissionTreeNode? curr = node.parent;
        while (curr != null) {
          _expandedNodeStates[curr.key] = true;
          if (curr.permissionId != null) {
            _selectedPermissionIds.add(curr.permissionId!);
          }
          curr = curr.parent;
        }

        // If parent branch, enable safe child view permissions, leaving sensitive/critical OFF
        if (node.children.isNotEmpty) {
          final anyChildGranted = node.children.any((c) => c.isGranted(_selectedPermissionIds));
          if (!anyChildGranted) {
            _enableSafeChildViewPermissions(node);
          }
        }
      }
    });
  }

  void _enableSafeChildViewPermissions(PermissionTreeNode parent) {
    for (final child in parent.children) {
      if (!child.isSensitive && child.riskLevel != 'critical') {
        if (child.permissionId != null) {
          _selectedPermissionIds.add(child.permissionId!);
        }
        if (child.children.isNotEmpty) {
          _enableSafeChildViewPermissions(child);
        }
      }
    }
  }

  Widget _buildTreeNodeWidget(PermissionTreeNode node, int level) {
    final isExpanded = _expandedNodeStates[node.key] ?? true;
    final isGranted = node.isGranted(_selectedPermissionIds);
    final hasChildren = node.children.isNotEmpty;
    final isRoot = level == 0;
    final isGroup = level == 1;

    final riskColor = _getRiskColor(node.riskLevel);
    final riskLabel = _getRiskLabel(node.riskLevel);
    final double leftIndent = level * 16.0;

    final visibleChildren = node.children.where((c) => _matchesFilter(c)).toList();
    if (!_matchesFilter(node) && visibleChildren.isEmpty) {
      return const SizedBox.shrink();
    }

    if (isRoot) {
      final total = node.totalCount();
      final granted = node.grantedCount(_selectedPermissionIds);
      final rootColor = node.color ?? Theme.of(context).primaryColor;

      return Card(
        margin: const EdgeInsets.only(bottom: 12),
        elevation: 1,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(
            color: isGranted ? rootColor.withValues(alpha: 0.4) : Colors.grey.shade300,
            width: isGranted ? 1.5 : 1.0,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: isGranted ? rootColor.withValues(alpha: 0.06) : Colors.grey.shade50,
                borderRadius: BorderRadius.vertical(
                  top: const Radius.circular(10),
                  bottom: Radius.circular(isExpanded ? 0 : 10),
                ),
              ),
              child: Row(
                children: [
                  IconButton(
                    icon: Icon(isExpanded ? Icons.keyboard_arrow_down : Icons.keyboard_arrow_right, size: 22),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                    onPressed: () {
                      setState(() {
                        _expandedNodeStates[node.key] = !isExpanded;
                      });
                    },
                  ),
                  const SizedBox(width: 4),
                  CircleAvatar(
                    radius: 14,
                    backgroundColor: rootColor.withValues(alpha: 0.15),
                    child: Icon(node.icon ?? Icons.folder_outlined, size: 16, color: rootColor),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: InkWell(
                      onTap: () {
                        setState(() {
                          _expandedNodeStates[node.key] = !isExpanded;
                        });
                      },
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            node.title,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.bold,
                              color: isGranted ? Colors.grey.shade900 : Colors.grey.shade600,
                            ),
                          ),
                          Text(
                            '$granted / $total capabilities enabled',
                            style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    margin: const EdgeInsets.only(right: 8),
                    decoration: BoxDecoration(
                      color: isGranted ? Colors.green.shade50 : Colors.grey.shade100,
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(color: isGranted ? Colors.green.shade400 : Colors.grey.shade400),
                    ),
                    child: Text(
                      isGranted ? 'ACTIVE' : 'OFF',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                        color: isGranted ? Colors.green.shade800 : Colors.grey.shade600,
                      ),
                    ),
                  ),
                  Switch.adaptive(
                    value: isGranted,
                    activeThumbColor: rootColor,
                    onChanged: _canEditCurrentRole ? (val) => _onToggleNode(node, val) : null,
                  ),
                ],
              ),
            ),
            if (isExpanded) ...[
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.all(10.0),
                child: Column(
                  children: visibleChildren.map((c) => _buildTreeNodeWidget(c, level + 1)).toList(),
                ),
              ),
            ],
          ],
        ),
      );
    }

    if (isGroup) {
      final total = node.totalCount();
      final granted = node.grantedCount(_selectedPermissionIds);

      return Container(
        margin: const EdgeInsets.only(bottom: 8),
        decoration: BoxDecoration(
          color: Colors.grey.shade50,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: Colors.grey.shade200),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Row(
                children: [
                  if (hasChildren)
                    IconButton(
                      icon: Icon(isExpanded ? Icons.keyboard_arrow_down : Icons.keyboard_arrow_right, size: 20),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                      onPressed: () {
                        setState(() {
                          _expandedNodeStates[node.key] = !isExpanded;
                        });
                      },
                    )
                  else
                    const SizedBox(width: 28),
                  Expanded(
                    child: InkWell(
                      onTap: hasChildren
                          ? () => setState(() => _expandedNodeStates[node.key] = !isExpanded)
                          : null,
                      child: Row(
                        children: [
                          Text(
                            node.title,
                            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            '($granted / $total)',
                            style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Switch.adaptive(
                    value: isGranted,
                    activeThumbColor: Theme.of(context).primaryColor,
                    onChanged: _canEditCurrentRole ? (val) => _onToggleNode(node, val) : null,
                  ),
                ],
              ),
            ),
            if (isExpanded && hasChildren) ...[
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8.0, vertical: 6.0),
                child: Column(
                  children: visibleChildren.map((c) => _buildTreeNodeWidget(c, level + 1)).toList(),
                ),
              ),
            ],
          ],
        ),
      );
    }

    // Level 2 (Section with children)
    if (hasChildren) {
      return Container(
        margin: const EdgeInsets.only(left: 12, bottom: 6),
        decoration: BoxDecoration(
          border: Border(left: BorderSide(color: Colors.grey.shade300, width: 2)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Row(
                children: [
                  IconButton(
                    icon: Icon(isExpanded ? Icons.keyboard_arrow_down : Icons.keyboard_arrow_right, size: 18),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
                    onPressed: () {
                      setState(() {
                        _expandedNodeStates[node.key] = !isExpanded;
                      });
                    },
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      node.title,
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                    ),
                  ),
                  Switch.adaptive(
                    value: isGranted,
                    activeThumbColor: Theme.of(context).primaryColor,
                    onChanged: _canEditCurrentRole ? (val) => _onToggleNode(node, val) : null,
                  ),
                ],
              ),
            ),
            if (isExpanded)
              Padding(
                padding: const EdgeInsets.only(left: 12),
                child: Column(
                  children: visibleChildren.map((c) => _buildTreeNodeWidget(c, level + 1)).toList(),
                ),
              ),
          ],
        ),
      );
    }

    // Leaf Capability Node (Level 3 or terminal capability)
    return Container(
      margin: EdgeInsets.only(left: leftIndent > 24 ? 24 : leftIndent, bottom: 4),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: isGranted ? Colors.blue.withValues(alpha: 0.02) : Colors.white,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: isGranted ? Theme.of(context).primaryColor.withValues(alpha: 0.2) : Colors.grey.shade200,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        node.title,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: isGranted ? Colors.grey.shade900 : Colors.grey.shade700,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    if (node.isSensitive)
                      const Tooltip(
                        message: 'Sensitive / Destructive Capability',
                        child: Icon(Icons.star, size: 12, color: Colors.red),
                      ),
                  ],
                ),
                if (node.subtitle != null && node.subtitle!.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    node.subtitle!,
                    style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                  ),
                ],
                if (node.permissionCode != null) ...[
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      Text(
                        node.permissionCode!,
                        style: TextStyle(fontSize: 10, fontFamily: 'monospace', color: Colors.grey.shade500),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                        decoration: BoxDecoration(
                          color: riskColor.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(3),
                          border: Border.all(color: riskColor.withValues(alpha: 0.3)),
                        ),
                        child: Text(
                          riskLabel,
                          style: TextStyle(fontSize: 8, fontWeight: FontWeight.bold, color: riskColor),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
            decoration: BoxDecoration(
              color: isGranted ? Colors.green.shade50 : Colors.grey.shade100,
              borderRadius: BorderRadius.circular(4),
              border: Border.all(color: isGranted ? Colors.green.shade400 : Colors.grey.shade300),
            ),
            child: Text(
              isGranted ? 'ALLOWED' : 'DENIED',
              style: TextStyle(
                fontSize: 9,
                fontWeight: FontWeight.bold,
                color: isGranted ? Colors.green.shade800 : Colors.grey.shade600,
              ),
            ),
          ),
          const SizedBox(width: 4),
          Switch.adaptive(
            value: isGranted,
            activeThumbColor: Theme.of(context).primaryColor,
            onChanged: _canEditCurrentRole ? (val) => _onToggleNode(node, val) : null,
          ),
        ],
      ),
    );
  }

  List<PermissionTreeNode> _buildPermissionTree() {
    final permsByCode = <String, Map<String, dynamic>>{};
    for (final p in _allPermissions) {
      final code = p['permission_code'] as String?;
      if (code != null) permsByCode[code] = p;
    }

    PermissionTreeNode leaf(
      String code, {
      String? customTitle,
      String? customSubtitle,
      String? risk,
      bool sensitive = false,
    }) {
      final p = permsByCode[code];
      final id = p?['id'] as int?;
      final title = customTitle ?? p?['name'] ?? code;
      final subtitle = customSubtitle ?? p?['description'];
      final derivedRisk = risk ?? (p != null ? _deriveRiskLevel(p) : 'standard');
      return PermissionTreeNode(
        key: code,
        title: title,
        subtitle: subtitle,
        permissionCode: code,
        permissionId: id,
        riskLevel: derivedRisk,
        isSensitive: sensitive,
      );
    }

    PermissionTreeNode branch(
      String key,
      String title, {
      String? permissionCode,
      String? subtitle,
      String? risk,
      bool sensitive = false,
      IconData? icon,
      Color? color,
      required List<PermissionTreeNode> children,
    }) {
      final p = permissionCode != null ? permsByCode[permissionCode] : null;
      final id = p?['id'] as int?;
      final derivedRisk = risk ?? (p != null ? _deriveRiskLevel(p) : 'standard');
      return PermissionTreeNode(
        key: key,
        title: title,
        subtitle: subtitle ?? p?['description'],
        permissionCode: permissionCode,
        permissionId: id,
        riskLevel: derivedRisk,
        isSensitive: sensitive,
        icon: icon,
        color: color,
        children: children,
      );
    }

    return [
      // 1. HR & Employee – View & Access
      branch(
        'mod_hr',
        '1. HR & Employee – View & Access',
        permissionCode: 'hr.employees.view',
        icon: Icons.people_alt_outlined,
        color: Colors.blue,
        children: [
          branch(
            'hr_emp_group',
            '1.1 Employees – View & Access',
            children: [
              branch(
                'hr_emp_view_branch',
                'Employees – View',
                permissionCode: 'hr.employees.view',
                children: [
                  leaf('hr.employees.view', customTitle: 'View Employees List'),
                  leaf('hr.employees.create', customTitle: 'Add Employee'),
                  leaf('hr.employees.delete', customTitle: 'Delete Employee', risk: 'critical', sensitive: true),
                  branch(
                    'hr_emp_details_branch',
                    'View Employee Details',
                    permissionCode: 'hr.employees.edit',
                    children: [
                      branch(
                        'hr_acc_ledger_branch',
                        'Account Ledger',
                        permissionCode: 'hr.advances.view',
                        children: [
                          leaf('hr.advances.view', customTitle: 'View Employee Account Ledger'),
                          leaf('hr.advances.disburse', customTitle: 'Pay Employee Advance', risk: 'critical', sensitive: true),
                          leaf('hr.advances.create', customTitle: 'Record Advance Request', risk: 'operational'),
                        ],
                      ),
                      branch(
                        'hr_pay_hist_branch',
                        'Payroll History',
                        permissionCode: 'hr.payroll.view',
                        children: [
                          leaf('hr.payroll.view', customTitle: 'View & Access Payroll History'),
                        ],
                      ),
                      branch(
                        'hr_emp_info_branch',
                        'Employee Info',
                        permissionCode: 'hr.employees.view',
                        children: [
                          leaf('hr.employees.view', customTitle: 'View Employee Info'),
                          leaf('hr.employees.edit', customTitle: 'Edit & Update Employee Info'),
                        ],
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
          branch(
            'hr_att_group',
            '1.2 Attendance – View & Access',
            children: [
              branch(
                'hr_att_view_branch',
                'Attendance – View',
                permissionCode: 'hr.attendance.view',
                children: [
                  branch(
                    'hr_att_view_sub',
                    'View Employees Attendance',
                    permissionCode: 'hr.attendance.view',
                    children: [
                      leaf('hr.attendance.view', customTitle: 'View All Employees Attendance (Hourly, Daily, Monthly)'),
                    ],
                  ),
                  branch(
                    'hr_att_update_sub',
                    'Update Employee Attendance',
                    permissionCode: 'hr.attendance.mark',
                    children: [
                      leaf('hr.attendance.mark', customTitle: 'Update All Wage Types (Hourly, Daily, Monthly)'),
                    ],
                  ),
                ],
              ),
            ],
          ),
          branch(
            'hr_job_group',
            '1.3 Job Work – View & Access',
            children: [
              branch(
                'hr_job_view_branch',
                'Job Work – View',
                permissionCode: 'hr.job_work.view',
                children: [
                  leaf('hr.job_work.view', customTitle: 'View Job Work'),
                  leaf('hr.job_work.create', customTitle: 'Add Job Work Entry'),
                  leaf('hr.job_work.edit', customTitle: 'Edit Job Work'),
                  leaf('hr.job_work.delete', customTitle: 'Delete Job Work Entry', risk: 'critical', sensitive: true),
                ],
              ),
            ],
          ),
          branch(
            'hr_payroll_group',
            '1.4 Payroll – View & Access',
            children: [
              branch(
                'hr_payroll_view_branch',
                'Payroll – View',
                permissionCode: 'hr.payroll.view',
                children: [
                  leaf('hr.payroll.view', customTitle: 'View Payroll'),
                  leaf('hr.payroll.calculate', customTitle: 'Create Payroll', risk: 'critical', sensitive: true),
                  leaf('hr.payroll.disburse', customTitle: 'Disburse Salary Payments', risk: 'critical', sensitive: true),
                ],
              ),
            ],
          ),
        ],
      ),

      // 2. Inventory Status – View & Access
      branch(
        'mod_inventory',
        '2. Inventory Status – View & Access',
        permissionCode: 'inventory.stock.view',
        icon: Icons.warehouse_outlined,
        color: Colors.amber.shade800,
        children: [
          branch(
            'inv_stock_overview',
            '2.1 Stock Overview – View',
            permissionCode: 'inventory.stock.view',
            children: [
              leaf('inventory.stock.view', customTitle: 'View Real-Time Stock Balances'),
              leaf('inventory.valuation.view', customTitle: 'View Financial Stock Valuation', risk: 'critical'),
            ],
          ),
          branch(
            'inv_items_master',
            '2.2 Inventory Items – View & Manage',
            permissionCode: 'inventory.items.manage',
            children: [
              leaf('inventory.items.manage', customTitle: 'Manage Inventory Item Master (Add, Edit, Units)', risk: 'operational'),
            ],
          ),
          branch(
            'inv_movements_group',
            '2.3 Stock Movements & Adjustments – View & Access',
            permissionCode: 'inventory.movements.view',
            children: [
              branch(
                'inv_mov_sub',
                'Stock Movements & Ledger – View',
                permissionCode: 'inventory.movements.view',
                children: [
                  leaf('inventory.movements.view', customTitle: 'View Stock Movement Ledger'),
                ],
              ),
              branch(
                'inv_adj_sub',
                'Stock Adjustments – View & Record',
                permissionCode: 'inventory.adjustments.view',
                children: [
                  leaf('inventory.adjustments.view', customTitle: 'View Stock Adjustment History'),
                  leaf('inventory.adjustments.create', customTitle: 'Record Stock Adjustment (Add / Create)', risk: 'operational'),
                ],
              ),
              branch(
                'inv_trans_sub',
                'Inter-Branch Transfers – Manage',
                permissionCode: 'inventory.transfers.manage',
                children: [
                  leaf('inventory.transfers.manage', customTitle: 'Manage Inter-Branch Transfers', risk: 'operational'),
                ],
              ),
            ],
          ),
        ],
      ),

      // 3. Billing & Operations – View & Access
      branch(
        'mod_operations',
        '3. Billing & Operations – View & Access',
        permissionCode: 'purchases.orders.view',
        icon: Icons.point_of_sale_outlined,
        color: Colors.teal,
        children: [
          branch(
            'ops_purchases_group',
            '3.1 Purchases & Suppliers – View & Access',
            permissionCode: 'purchases.orders.view',
            children: [
              branch(
                'ops_vendors_branch',
                'Suppliers – View',
                permissionCode: 'purchases.vendors.view',
                children: [
                  leaf('purchases.vendors.view', customTitle: 'View Vendor / Supplier Directory'),
                  leaf('purchases.vendors.create', customTitle: 'Add Supplier'),
                  leaf('purchases.vendors.edit', customTitle: 'Edit Supplier Details & Terms'),
                ],
              ),
              branch(
                'ops_orders_branch',
                'Purchase Inward Orders – View',
                permissionCode: 'purchases.orders.view',
                children: [
                  leaf('purchases.orders.view', customTitle: 'View Purchase Inward Orders List'),
                  leaf('purchases.orders.create', customTitle: 'Record Raw Material Purchase (Create)', risk: 'operational'),
                  leaf('purchases.orders.edit', customTitle: 'Edit Purchase Order', risk: 'operational'),
                  leaf('purchases.orders.cancel', customTitle: 'Cancel / Reverse Purchase Order', risk: 'critical', sensitive: true),
                ],
              ),
              branch(
                'ops_pay_branch',
                'Vendor Payments',
                permissionCode: 'purchases.payments.disburse',
                children: [
                  leaf('purchases.payments.disburse', customTitle: 'Disburse Vendor Payment (Pay)', risk: 'critical', sensitive: true),
                ],
              ),
            ],
          ),
          branch(
            'ops_sales_group',
            '3.2 Sales & Customer Invoicing – View & Access',
            permissionCode: 'sales.invoices.view',
            children: [
              branch(
                'ops_cust_branch',
                'Customers – View',
                permissionCode: 'sales.customers.view',
                children: [
                  leaf('sales.customers.view', customTitle: 'View Customer Directory'),
                  leaf('sales.customers.create', customTitle: 'Add Customer'),
                  leaf('sales.customers.edit', customTitle: 'Edit Customer Details & Limits'),
                ],
              ),
              branch(
                'ops_invoices_branch',
                'Sales Invoices & Orders – View',
                permissionCode: 'sales.invoices.view',
                children: [
                  leaf('sales.invoices.view', customTitle: 'View Sales Invoices & Orders List'),
                  leaf('sales.invoices.create', customTitle: 'Create Sales Invoice & Dispatch', risk: 'critical'),
                  leaf('sales.invoices.edit', customTitle: 'Edit Sales Invoice', risk: 'critical'),
                  leaf('sales.invoices.cancel', customTitle: 'Cancel Sales Invoice / Issue Credit Note', risk: 'critical', sensitive: true),
                ],
              ),
              branch(
                'ops_receipts_branch',
                'Customer Payment Receipts',
                permissionCode: 'sales.receipts.collect',
                children: [
                  leaf('sales.receipts.collect', customTitle: 'Collect Customer Payment Receipt', risk: 'critical', sensitive: true),
                ],
              ),
            ],
          ),
          branch(
            'ops_production_group',
            '3.3 Production & Processing – View & Access',
            permissionCode: 'production.logs.view',
            children: [
              branch(
                'ops_prod_logs_branch',
                'Production Yield Logs – View',
                permissionCode: 'production.logs.view',
                children: [
                  leaf('production.logs.view', customTitle: 'View Daily Production Yield Logs'),
                  leaf('production.logs.create', customTitle: 'Record Daily Processing Batch (Create)'),
                  leaf('production.logs.edit', customTitle: 'Edit Production Batch Entry'),
                  leaf('production.logs.delete', customTitle: 'Delete Production Batch Entry', risk: 'critical', sensitive: true),
                ],
              ),
              branch(
                'ops_prod_analytics_branch',
                'Yield & Analytics – View',
                permissionCode: 'production.reports.view',
                children: [
                  leaf('production.reports.view', customTitle: 'View Yield & Wastage Analytics'),
                ],
              ),
            ],
          ),
        ],
      ),

      // 4. Asset Management – View & Access
      branch(
        'mod_assets',
        '4. Asset Management – View & Access',
        permissionCode: 'assets.registry.view',
        icon: Icons.business_center_outlined,
        color: Colors.purple,
        children: [
          branch(
            'ast_registry_group',
            '4.1 Asset Registry – View & Access',
            permissionCode: 'assets.registry.view',
            children: [
              leaf('assets.registry.view', customTitle: 'View Plant & Vehicle Asset Register'),
              leaf('assets.registry.create', customTitle: 'Register New Asset (Add)'),
              leaf('assets.registry.edit', customTitle: 'Edit & Update Asset Details'),
              leaf('assets.registry.delete', customTitle: 'Decommission / Retire Asset (Delete)', risk: 'critical', sensitive: true),
            ],
          ),
          branch(
            'ast_maintenance_group',
            '4.2 Asset Maintenance – View & Access',
            permissionCode: 'assets.maintenance.view',
            children: [
              branch(
                'ast_maint_hist_branch',
                'Maintenance Records & Tickets – View',
                permissionCode: 'assets.maintenance.view',
                children: [
                  leaf('assets.maintenance.view', customTitle: 'View Maintenance Records & History'),
                  leaf('assets.maintenance.create', customTitle: 'Log Maintenance Ticket & Service (Create)'),
                  leaf('assets.maintenance.edit', customTitle: 'Edit Maintenance Ticket'),
                ],
              ),
              branch(
                'ast_maint_pay_branch',
                'Maintenance Bills Payment',
                permissionCode: 'assets.maintenance.pay',
                children: [
                  leaf('assets.maintenance.pay', customTitle: 'Pay Maintenance Bills (Disburse)', risk: 'critical', sensitive: true),
                ],
              ),
            ],
          ),
          branch(
            'ast_documents_group',
            '4.3 Asset Documents – View & Upload',
            permissionCode: 'assets.documents.view',
            children: [
              leaf('assets.documents.view', customTitle: 'View Asset Documents & Bills'),
              leaf('assets.documents.upload', customTitle: 'Upload Compliance / Service Document (Add)'),
              leaf('assets.documents.delete', customTitle: 'Delete Asset Document', risk: 'critical', sensitive: true),
            ],
          ),
          branch(
            'ast_config_group',
            '4.4 Asset Configuration – View & Edit',
            permissionCode: 'assets.config.view',
            children: [
              leaf('assets.config.view', customTitle: 'View Dynamic Category Schemas & Fields'),
              leaf('assets.config.manage', customTitle: 'Configure Dynamic Category Schemas & Fields (Edit)', risk: 'config'),
            ],
          ),
        ],
      ),

      // 5. Daily Ledger – View & Access
      branch(
        'mod_ledger',
        '5. Daily Ledger – View & Access',
        permissionCode: 'ledger.daily.view',
        icon: Icons.account_balance_wallet_outlined,
        color: Colors.green.shade800,
        children: [
          branch(
            'ldg_vouchers_group',
            '5.1 Daily Ledger & Vouchers – View & Post',
            permissionCode: 'ledger.daily.view',
            children: [
              leaf('ledger.daily.view', customTitle: 'View Daily Ledger & Cash Book'),
              leaf('ledger.vouchers.create', customTitle: 'Post Financial Voucher (Create / Add)', risk: 'critical', sensitive: true),
              leaf('ledger.vouchers.edit', customTitle: 'Edit Financial Voucher', risk: 'critical', sensitive: true),
              leaf('ledger.vouchers.reverse', customTitle: 'Reverse Financial Voucher (Delete)', risk: 'critical', sensitive: true),
            ],
          ),
          branch(
            'ldg_accounts_group',
            '5.2 Payment Accounts – View & Manage',
            permissionCode: 'ledger.accounts.view',
            children: [
              leaf('ledger.accounts.view', customTitle: 'View Payment Accounts & Balances'),
              leaf('ledger.accounts.manage', customTitle: 'Manage Bank Accounts & Opening Balances (Add/Edit)', risk: 'critical', sensitive: true),
            ],
          ),
          branch(
            'ldg_transfers_group',
            '5.3 Transfers & Liquidity',
            permissionCode: 'ledger.transfers.create',
            children: [
              leaf('ledger.transfers.create', customTitle: 'Transfer Liquidity Between Accounts (Create)', risk: 'critical', sensitive: true),
            ],
          ),
          branch(
            'ldg_reconciliation_group',
            '5.4 Reconciliation & Balance Sync',
            permissionCode: 'ledger.reconciliation.perform',
            children: [
              leaf('ledger.reconciliation.perform', customTitle: 'Reconcile Daily Cash & Bank Books', risk: 'critical', sensitive: true),
              leaf('ledger.balance.recalculate', customTitle: 'Force Balance Synchronization (CTE Engine)', risk: 'critical', sensitive: true),
            ],
          ),
          branch(
            'ldg_reports_group',
            '5.5 Financial Reports – Export',
            permissionCode: 'ledger.reports.export',
            children: [
              leaf('ledger.reports.export', customTitle: 'View & Export Ledger & Cash Books'),
            ],
          ),
        ],
      ),

      // 6. Settings & Config – View & Access
      branch(
        'mod_settings',
        '6. Settings & Config – View & Access',
        permissionCode: 'settings.organisation.view',
        icon: Icons.tune_outlined,
        color: Colors.cyan.shade800,
        children: [
          branch(
            'set_org_group',
            '6.1 Organisation Settings – View & Edit',
            permissionCode: 'settings.organisation.view',
            children: [
              leaf('settings.organisation.view', customTitle: 'View Organization Profile'),
              leaf('settings.organisation.manage', customTitle: 'Edit & Update Organization Profile & Settings', risk: 'config'),
            ],
          ),
          branch(
            'set_companies_group',
            '6.2 Company Management – View & Manage',
            permissionCode: 'settings.companies.view',
            children: [
              leaf('settings.companies.view', customTitle: 'View Operating Companies & Branches List'),
              leaf('settings.companies.create', customTitle: 'Provision New Operating Company (Add)', risk: 'config'),
              leaf('settings.companies.manage', customTitle: 'Edit & Update Company Details & Profile', risk: 'config'),
            ],
          ),
          branch(
            'set_users_group',
            '6.3 User Management – View & Access',
            permissionCode: 'settings.users.view',
            children: [
              leaf('settings.users.view', customTitle: 'View System Users Directory'),
              leaf('settings.users.create', customTitle: 'Add New System User (Create)', risk: 'config'),
              leaf('settings.users.edit', customTitle: 'Edit User Credentials & Reset Password (Update)', risk: 'config'),
              leaf('settings.users.assign_role', customTitle: 'Assign or Change User Roles', risk: 'config'),
              leaf('settings.users.delete', customTitle: 'Deactivate / Delete User', risk: 'critical', sensitive: true),
            ],
          ),
          branch(
            'set_roles_group',
            '6.4 Role & Permission Management – View & Manage',
            permissionCode: 'settings.roles.view',
            children: [
              leaf('settings.roles.view', customTitle: 'View Roles & Permission Matrix'),
              leaf('settings.roles.manage', customTitle: 'Manage & Toggle Role Permissions (Create/Edit)', risk: 'critical', sensitive: true),
            ],
          ),
          branch(
            'set_lookups_group',
            '6.5 Lookup & Master Data Configuration – View & Manage',
            permissionCode: 'settings.lookups.view',
            children: [
              leaf('settings.lookups.view', customTitle: 'View All Dropdown Categories & Values'),
              leaf('settings.lookups.manage', customTitle: 'Manage Lookups & Conversion Ratios (Add/Edit/Delete)', risk: 'config'),
            ],
          ),
          branch(
            'set_sys_admin_group',
            '6.6 System Administration & Security',
            permissionCode: 'system.audit.view',
            children: [
              branch(
                'set_audit_sub',
                'Audit Logs – View',
                permissionCode: 'system.audit.view',
                children: [
                  leaf('system.audit.view', customTitle: 'View System Audit Trail Logs'),
                  leaf('system.audit.export', customTitle: 'Export Security & Access Audit Records'),
                ],
              ),
              branch(
                'set_reports_sub',
                'Executive Dashboards & Reports – View',
                permissionCode: 'system.dashboard.view',
                children: [
                  leaf('system.dashboard.view', customTitle: 'View Executive Dashboard & KPIs'),
                  leaf('system.reports.view', customTitle: 'View Analytical Business Reports'),
                  leaf('system.reports.export', customTitle: 'Export Management Reports'),
                ],
              ),
              branch(
                'set_db_sub',
                'Database Backup & Recovery',
                permissionCode: 'system.database.backup',
                children: [
                  leaf('system.database.backup', customTitle: 'Create Database Snapshot Backup', risk: 'critical', sensitive: true),
                  leaf('system.database.restore', customTitle: 'Restore Database Snapshot', risk: 'critical', sensitive: true),
                ],
              ),
            ],
          ),
        ],
      ),
    ];
  }

  Widget _buildPresetDropdown() {
    return PopupMenuButton<String>(
      tooltip: 'Apply Baseline Preset Template',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: Theme.of(context).primaryColor.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: Theme.of(context).primaryColor.withValues(alpha: 0.3)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.auto_fix_high, size: 16, color: Theme.of(context).primaryColor),
            const SizedBox(width: 6),
            Text(
              'Load Preset Template',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Theme.of(context).primaryColor),
            ),
            const Icon(Icons.arrow_drop_down, size: 18),
          ],
        ),
      ),
      onSelected: (preset) => _applyRolePreset(preset),
      itemBuilder: (ctx) => [
        const PopupMenuItem(
          value: 'super_admin',
          child: Text('System Level: SuperAdmin (All 88 permissions)'),
        ),
        const PopupMenuItem(
          value: 'ceo',
          child: Text('Organisation Level: CEO / OrgAdmin (41 permissions)'),
        ),
        const PopupMenuItem(
          value: 'admin',
          child: Text('Company Level: Company Admin (73 permissions)'),
        ),
        const PopupMenuItem(
          value: 'manager',
          child: Text('Company Level: Operations Manager (39 permissions)'),
        ),
        const PopupMenuItem(
          value: 'accountant',
          child: Text('Company Level: Accountant / Treasury (30 permissions)'),
        ),
        const PopupMenuItem(
          value: 'read_only',
          child: Text('Read Only: Auditor / Read Only Profile (25 permissions)'),
        ),
        const PopupMenuItem(
          value: 'supervisor',
          child: Text('Operational: Plant Supervisor (14 permissions)'),
        ),
        const PopupMenuItem(
          value: 'worker',
          child: Text('Operational: Job Work Logger (2 permissions)'),
        ),
      ],
    );
  }

  Widget _buildStickyActionBar() {
    final modifiedCount = (_selectedPermissionIds.difference(_initialPermissionIds).length +
        _initialPermissionIds.difference(_selectedPermissionIds).length);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.amber.shade50,
        border: Border(top: BorderSide(color: Colors.amber.shade300, width: 1.5)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.08),
            offset: const Offset(0, -2),
            blurRadius: 4,
          ),
        ],
      ),
      child: Row(
        children: [
          Icon(Icons.warning_amber_rounded, color: Colors.amber.shade900),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Unsaved modifications: $modifiedCount capability toggle(s) changed for ${_selectedRole?['name']}.',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.amber.shade900),
            ),
          ),
          OutlinedButton(
            onPressed: () {
              setState(() {
                _selectedPermissionIds.clear();
                _selectedPermissionIds.addAll(_initialPermissionIds);
              });
            },
            child: const Text('Reset Changes'),
          ),
          const SizedBox(width: 12),
          ElevatedButton.icon(
            icon: _isSaving
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : const Icon(Icons.check, size: 18),
            label: Text(_isSaving ? 'Saving...' : 'Save Permissions'),
            style: ElevatedButton.styleFrom(
              backgroundColor: Theme.of(context).primaryColor,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
            ),
            onPressed: _isSaving ? null : _savePermissions,
          ),
        ],
      ),
    );
  }

  // ══════════════════════════════════════════════════════════════════════════
  // TAB 2: USER EFFECTIVE CAPABILITIES
  // ══════════════════════════════════════════════════════════════════════════

  Widget _buildUserEffectiveTab() {
    return SingleChildScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Audit User Permissions', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 8),
                  const Text('Inspect the resolved business capabilities for an authenticated user within a specific company scope.'),
                  const SizedBox(height: 16),
                  LayoutBuilder(builder: (context, box) {
                    final isNarrow = box.maxWidth < 600;
                    if (isNarrow) {
                      return Column(
                        children: [
                          DropdownButtonFormField<int>(
                            initialValue: _effUserId,
                            isExpanded: true,
                            decoration: const InputDecoration(labelText: 'Select User', border: OutlineInputBorder()),
                            items: _users.map<DropdownMenuItem<int>>((u) {
                              final uid = u['id'] as int;
                              final uname = u['username'] ?? 'User $uid';
                              final role = u['role'] ?? 'No role';
                              return DropdownMenuItem<int>(
                                value: uid,
                                child: Text('$uname ($role)', overflow: TextOverflow.ellipsis),
                              );
                            }).toList(),
                            onChanged: (v) {
                              setState(() => _effUserId = v);
                              _loadUserEffectiveReport();
                            },
                          ),
                          const SizedBox(height: 12),
                          DropdownButtonFormField<int>(
                            initialValue: _effCompanyId,
                            isExpanded: true,
                            decoration: const InputDecoration(labelText: 'Company Context', border: OutlineInputBorder()),
                            items: _companies.map<DropdownMenuItem<int>>((c) {
                              final cid = c['id'] as int;
                              final cname = c['name'] ?? 'Company $cid';
                              return DropdownMenuItem<int>(
                                value: cid,
                                child: Text(cname, overflow: TextOverflow.ellipsis),
                              );
                            }).toList(),
                            onChanged: (v) {
                              setState(() => _effCompanyId = v);
                              _loadUserEffectiveReport();
                            },
                          ),
                        ],
                      );
                    }
                    return Row(
                      children: [
                        Expanded(
                          child: DropdownButtonFormField<int>(
                            initialValue: _effUserId,
                            isExpanded: true,
                            decoration: const InputDecoration(labelText: 'Select User', border: OutlineInputBorder()),
                            items: _users.map<DropdownMenuItem<int>>((u) {
                              final uid = u['id'] as int;
                              final uname = u['username'] ?? 'User $uid';
                              final role = u['role'] ?? 'No role';
                              return DropdownMenuItem<int>(
                                value: uid,
                                child: Text('$uname ($role)', overflow: TextOverflow.ellipsis),
                              );
                            }).toList(),
                            onChanged: (v) {
                              setState(() => _effUserId = v);
                              _loadUserEffectiveReport();
                            },
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: DropdownButtonFormField<int>(
                            initialValue: _effCompanyId,
                            isExpanded: true,
                            decoration: const InputDecoration(labelText: 'Company Context', border: OutlineInputBorder()),
                            items: _companies.map<DropdownMenuItem<int>>((c) {
                              final cid = c['id'] as int;
                              final cname = c['name'] ?? 'Company $cid';
                              return DropdownMenuItem<int>(
                                value: cid,
                                child: Text(cname, overflow: TextOverflow.ellipsis),
                              );
                            }).toList(),
                            onChanged: (v) {
                              setState(() => _effCompanyId = v);
                              _loadUserEffectiveReport();
                            },
                          ),
                        ),
                      ],
                    );
                  }),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          if (_loadingEffective)
            const Center(child: CircularProgressIndicator())
          else if (_effError != null)
            Center(child: Text(_effError!, style: const TextStyle(color: Colors.red)))
          else if (_userEffectiveData != null)
            _buildEffectiveReportContent()
          else
            const Center(
              child: Padding(
                padding: EdgeInsets.all(32.0),
                child: Text('Select a user and company above to preview their effective capabilities.'),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _loadUserEffectiveReport() async {
    if (_effUserId == null) return;

    setState(() {
      _loadingEffective = true;
      _effError = null;
    });

    try {
      final report = await _api.fetchUserEffectivePermissionsReport(
        _effUserId!,
        companyId: _effCompanyId,
      );
      if (mounted) {
        setState(() {
          _userEffectiveData = report;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _effError = 'Failed to load report: $e';
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _loadingEffective = false;
        });
      }
    }
  }

  Widget _buildEffectiveReportContent() {
    final data = _userEffectiveData!;
    final permissions = List<String>.from(data['effective_permissions'] ?? []);
    final roleName = data['assigned_role_name'] ?? 'None';
    final scope = data['role_scope'] ?? 'None';
    final isSuper = data['is_system_admin'] ?? false;
    final isReadOnly = data['is_read_only'] ?? false;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Card(
          color: Colors.blue.shade50,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Icon(Icons.shield, color: Colors.blue.shade800, size: 36),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Assigned Role: $roleName ($scope)', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.blue.shade900)),
                      const SizedBox(height: 4),
                      Text(
                        'Total Granted Capabilities: ${permissions.length} ${isSuper ? '(Platform SuperAdmin - Universal Wildcard)' : ''}',
                        style: TextStyle(fontSize: 13, color: Colors.blue.shade800),
                      ),
                      if (isReadOnly)
                        const Text('Strictly READ ONLY: Mutations blocked platform-wide', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.orange)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        const Text('Granted Business Capabilities:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: permissions.map((p) {
            return Chip(
              label: Text(p, style: const TextStyle(fontSize: 11)),
              backgroundColor: Colors.grey.shade100,
            );
          }).toList(),
        ),
      ],
    );
  }
}
