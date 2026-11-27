import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../providers/company_provider.dart';
import '../../services/api_service.dart';
import '../../services/governance_service.dart';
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
      case 'inventory':
        return Icons.warehouse_outlined;
      case 'billing':
      case 'purchases':
      case 'sales':
      case 'production':
        return Icons.point_of_sale_outlined;
      case 'assets':
        return Icons.business_center_outlined;
      case 'treasury':
      case 'ledger':
        return Icons.account_balance_wallet_outlined;
      case 'settings':
      case 'system':
        return Icons.tune_outlined;
      default:
        return Icons.folder_outlined;
    }
  }

  static String _formatGroupTitle(String group) {
    switch (group.toLowerCase()) {
      case 'hr':
        return 'HR & Employee';
      case 'inventory':
        return 'Inventory Status';
      case 'billing':
      case 'purchases':
      case 'sales':
      case 'production':
        return 'Billing & Operations';
      case 'assets':
        return 'Asset Management';
      case 'treasury':
      case 'ledger':
        return 'Daily Ledger';
      case 'settings':
      case 'system':
        return 'Settings & config';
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
  late final GovernanceService _governanceService = GovernanceService(_api);
  late TabController _tabController;

  bool _isLoading = true;
  bool _isSaving = false;
  String? _errorMessage;

  // Metadata
  List<Map<String, dynamic>> _roles = [];
  List<Map<String, dynamic>> _allPermissions = [];
  List<Map<String, dynamic>> _companies = [];
  List<dynamic> _users = [];
  Set<int> _authorizedVerifierUserIds = {};

  // Selected Role & User State
  String _selectorMode = 'user'; // 'user' (User with Role) or 'role' (Role only)
  int? _selectedUserId;
  Map<String, dynamic>? _selectedUser;
  int? _selectedRoleId;
  Map<String, dynamic>? _selectedRole;
  final Set<int> _selectedPermissionIds = {};
  final Set<int> _initialPermissionIds = {};
  final Map<String, bool> _expandedNodeStates = {};

  // Filtering & Search
  String _roleSearchQuery = '';
  String _roleScopeFilter = 'all'; // 'all', 'system', 'organisation', 'company', 'read_only'
  String _userSearchQuery = '';
  String _userScopeFilter = 'all'; // 'all', 'system', 'organisation', 'company'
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
  // Group Definitions (Canonical Top-Level Modules)
  final List<Map<String, dynamic>> _groupMetadata = [
    {'key': 'all', 'title': 'All Modules', 'icon': Icons.apps_outlined, 'color': Colors.blueGrey},
    {'key': 'hr', 'title': 'HR & Employee', 'icon': Icons.people_alt_outlined, 'color': Colors.blue},
    {'key': 'inventory', 'title': 'Inventory Status', 'icon': Icons.warehouse_outlined, 'color': Colors.amber},
    {'key': 'billing', 'title': 'Billing & Operations', 'icon': Icons.point_of_sale_outlined, 'color': Colors.teal},
    {'key': 'assets', 'title': 'Asset Management', 'icon': Icons.business_center_outlined, 'color': Colors.purple},
    {'key': 'ledger', 'title': 'Daily Ledger', 'icon': Icons.account_balance_wallet_outlined, 'color': Colors.green},
    {'key': 'settings', 'title': 'Settings & config', 'icon': Icons.tune_outlined, 'color': Colors.cyan},
    {'key': 'governance', 'title': 'Governance & Verification', 'icon': Icons.verified_user_outlined, 'color': Colors.teal.shade800},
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

  Map<String, dynamic>? _findRoleForUser(dynamic user) {
    if (user == null || _roles.isEmpty || user is! Map) return null;

    // 1. Direct role_id match
    final rawRoleId = user['role_id'];
    if (rawRoleId != null) {
      final parsedId = (rawRoleId is int) ? rawRoleId : int.tryParse(rawRoleId.toString());
      if (parsedId != null) {
        final match = _roles.firstWhere(
          (r) => r['id'] == parsedId,
          orElse: () => <String, dynamic>{},
        );
        if (match.isNotEmpty) return match;
      }
    }

    // 2. Exact role name or code match
    final userRoleName = (user['role'] ?? '').toString().trim();
    if (userRoleName.isNotEmpty) {
      final nameMatch = _roles.firstWhere(
        (r) => (r['name'] ?? '').toString().trim().toLowerCase() == userRoleName.toLowerCase(),
        orElse: () => <String, dynamic>{},
      );
      if (nameMatch.isNotEmpty) return nameMatch;

      final codeMatch = _roles.firstWhere(
        (r) => (r['code'] ?? '').toString().trim().toLowerCase() == userRoleName.toLowerCase(),
        orElse: () => <String, dynamic>{},
      );
      if (codeMatch.isNotEmpty) return codeMatch;

      // 3. Normalized match (ignoring spaces, underscores, dashes)
      final normRole = userRoleName.replaceAll(RegExp(r'[\s_\-]+'), '').toLowerCase();
      final normMatch = _roles.firstWhere(
        (r) {
          final rName = (r['name'] ?? '').toString().replaceAll(RegExp(r'[\s_\-]+'), '').toLowerCase();
          final rCode = (r['code'] ?? '').toString().replaceAll(RegExp(r'[\s_\-]+'), '').toLowerCase();
          return rName == normRole || rCode == normRole;
        },
        orElse: () => <String, dynamic>{},
      );
      if (normMatch.isNotEmpty) return normMatch;
    }

    // 4. Scope-based fallbacks for common user designations
    final normUserRole = userRoleName.toLowerCase();
    if (normUserRole == 'user' || normUserRole.contains('staff') || normUserRole.contains('operator') || normUserRole.contains('worker')) {
      final compRole = _roles.firstWhere(
        (r) => (r['name'] ?? '').toString().toLowerCase() == 'user' ||
               (r['name'] ?? '').toString().toLowerCase() == 'staff' ||
               (r['scope'] ?? '').toString().toLowerCase() == 'company',
        orElse: () => <String, dynamic>{},
      );
      if (compRole.isNotEmpty) return compRole;
    }

    if (normUserRole.contains('admin') && !normUserRole.contains('super')) {
      final orgRole = _roles.firstWhere(
        (r) => (r['scope'] ?? '').toString().toLowerCase() == 'organisation' ||
               (r['scope'] ?? '').toString().toLowerCase() == 'organization',
        orElse: () => <String, dynamic>{},
      );
      if (orgRole.isNotEmpty) return orgRole;
    }

    return null;
  }

  Future<void> _loadInitialData() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final rolesFuture = _api.fetchRoles();
      final permsFuture = _api.fetchSystemPermissions();
      final compFuture = _api.fetchCompanies().catchError((_) => <Map<String, dynamic>>[]);
      final usersFuture = _api.getUsers().catchError((_) => <dynamic>[]);
      final verifiersFuture = _governanceService.getAuthorizedVerifierUserIds().catchError((_) => <int>{});

      _roles = List<Map<String, dynamic>>.from(await rolesFuture);
      _allPermissions = List<Map<String, dynamic>>.from(await permsFuture);
      _companies = List<Map<String, dynamic>>.from(await compFuture);
      _users = List<dynamic>.from(await usersFuture);
      _authorizedVerifierUserIds = await verifiersFuture;

      // Hierarchical delegation: non-superadmin users can only view and delegate permissions they currently possess
      if (!mounted) return;
      final cp = Provider.of<CompanyProvider>(context, listen: false);
      if (!cp.isSuperAdmin && !cp.isSystemLevelScope && !cp.isGlobalAdmin) {
        final userPerms = cp.permissions;
        _allPermissions = _allPermissions.where((p) {
          final code = (p['permission_code'] ?? '').toString().toLowerCase();
          final mod = (p['module'] ?? '').toString().toLowerCase();
          final act = (p['action'] ?? '').toString().toLowerCase();
          return userPerms.contains(code) ||
              userPerms.contains(code.replaceAll('.', ':')) ||
              userPerms.contains('$mod:$act') ||
              userPerms.contains('$mod.$act');
        }).toList();
      }

      // Select initial user with role, or fallback to initial role
      if (_users.isNotEmpty) {
        final firstValidUser = _users.firstWhere(
          (u) => _findRoleForUser(u) != null,
          orElse: () => null,
        );
        if (firstValidUser != null) {
          final matched = _findRoleForUser(firstValidUser);
          if (matched != null) {
            _selectedUserId = (firstValidUser['id'] is int)
                ? firstValidUser['id'] as int
                : int.tryParse(firstValidUser['id'].toString());
            _selectedUser = Map<String, dynamic>.from(firstValidUser);
            await _selectRole(matched['id'] as int);
          }
        }
      }

      if (_selectedRoleId == null && _roles.isNotEmpty) {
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

  bool _isUserAuthorizedVerifier(int? userId) {
    if (userId == null) return false;
    return _authorizedVerifierUserIds.contains(userId);
  }

  bool _isSystemRole(Map<String, dynamic>? role) {
    if (role == null) return false;
    final scope = (role['scope'] ?? '').toString().toLowerCase();
    final name = (role['name'] ?? '').toString().toLowerCase();
    final code = (role['code'] ?? '').toString().toLowerCase();
    final isSys = role['is_system_role'] == true;
    final rid = role['id'];
    return scope == 'system' ||
        isSys ||
        name == 'superadmin' ||
        name == 'super_admin' ||
        code == 'super_admin' ||
        code == 'superadmin' ||
        rid == 1;
  }

  bool _isSystemUser(Map<String, dynamic>? user) {
    if (user == null) return false;
    final isGlobalAdmin = user['is_global_admin'] == true;
    final roleStr = (user['role'] ?? '').toString().toLowerCase();
    final uname = (user['username'] ?? '').toString().toLowerCase();
    final uid = user['id'];
    if (isGlobalAdmin || roleStr == 'superadmin' || roleStr == 'super_admin' || uname == 'admin' || uid == 1 || uid == 16) {
      return true;
    }
    final matchedRole = _findRoleForUser(user);
    return _isSystemRole(matchedRole);
  }

  bool _isSystemContext(Map<String, dynamic>? role, Map<String, dynamic>? user) {
    if (_selectorMode == 'role' || user == null) {
      return _isSystemRole(role);
    }
    return _isSystemUser(user);
  }

  bool _isOrgContext(Map<String, dynamic>? role, Map<String, dynamic>? user) {
    if (_isSystemContext(role, user)) return false;
    if (_selectorMode == 'role' || user == null) {
      final scope = (role?['scope'] ?? '').toString().toLowerCase();
      return scope == 'organisation' || scope == 'organization';
    }
    final uRole = _findRoleForUser(user);
    final uScope = (uRole?['scope'] ?? '').toString().toLowerCase();
    final uRoleName = (user['role'] ?? '').toString().toLowerCase();
    if (uScope == 'organisation' || uScope == 'organization' || uRoleName.contains('org') || uRoleName == 'owner' || uRoleName == 'ceo') {
      return true;
    }
    final scope = (role?['scope'] ?? '').toString().toLowerCase();
    return scope == 'organisation' || scope == 'organization';
  }

  bool _isCompanyContext(Map<String, dynamic>? role, Map<String, dynamic>? user) {
    if (_isSystemContext(role, user) || _isOrgContext(role, user)) return false;
    return true;
  }

  Future<void> _selectRole(int roleId) async {
    if (_hasUnsavedChanges) {
      final discard = await _showDiscardChangesDialog();
      if (!discard) return;
    }

    final role = _roles.firstWhere((r) => r['id'] == roleId, orElse: () => <String, dynamic>{});
    final isSystemLevel = _isSystemContext(role, _selectedUser);
    final isOrgLevel = _isOrgContext(role, _selectedUser);
    final isCompanyLevel = _isCompanyContext(role, _selectedUser);
    final isVerifier = _isUserAuthorizedVerifier(_selectedUserId);

    setState(() {
      _selectedRoleId = roleId;
      _selectedRole = role;
      _selectedPermissionIds.clear();
      _initialPermissionIds.clear();

      // System Level User has ALL permissions by default in Role Permission
      if (isSystemLevel) {
        final allPermIds = _allPermissions.map<int>((p) => p['id'] as int).toSet();
        _selectedPermissionIds.addAll(allPermIds);
        _initialPermissionIds.addAll(allPermIds);
      }
    });

    try {
      final grantedIds = await _api.fetchRolePermissions(roleId);
      if (mounted) {
        setState(() {
          if (isSystemLevel) {
            // Guarantee all permissions remain enabled by default for System-level user
            final allPermIds = _allPermissions.map<int>((p) => p['id'] as int).toSet();
            _selectedPermissionIds.clear();
            _selectedPermissionIds.addAll(allPermIds);
            _initialPermissionIds.clear();
            _initialPermissionIds.addAll(allPermIds);
          } else if (isOrgLevel) {
            // Organization Level User:
            // 1. System-level permissions are strictly excluded
            final sysPermIds = _allPermissions
                .where((p) => (p['scope'] ?? '').toString().toLowerCase() == 'system')
                .map<int>((p) => p['id'] as int)
                .toSet();

            Set<int> resolvedIds = grantedIds.toSet();
            // If role has no permissions configured yet, default based on organization level
            if (resolvedIds.isEmpty) {
              final defaultOrgPerms = _allPermissions
                  .where((p) {
                    final sc = (p['scope'] ?? '').toString().toLowerCase();
                    if (sc == 'system') return false;
                    if (sc == 'organisation' || sc == 'organization') return true;
                    final act = (p['action'] ?? '').toString().toLowerCase();
                    return act == 'view' || act == 'read' || act == 'list' || act == 'manage' || act == 'export';
                  })
                  .map<int>((p) => p['id'] as int)
                  .toSet();
              resolvedIds.addAll(defaultOrgPerms);
            } else {
              resolvedIds.removeAll(sysPermIds);
            }

            _selectedPermissionIds.clear();
            _selectedPermissionIds.addAll(resolvedIds);
            _initialPermissionIds.clear();
            _initialPermissionIds.addAll(resolvedIds);
          } else if (isCompanyLevel) {
            // Company Level User:
            // 1. System permissions are strictly excluded
            // 2. Organisation permissions are strictly excluded
            final nonCompanyPermIds = _allPermissions
                .where((p) {
                  final sc = (p['scope'] ?? '').toString().toLowerCase();
                  return sc == 'system' || sc == 'organisation' || sc == 'organization';
                })
                .map<int>((p) => p['id'] as int)
                .toSet();

            // 3. Verification Management is ALWAYS OFF for company level
            final verifMgmtIds = _allPermissions
                .where((p) => (p['permission_code'] ?? '').toString().toLowerCase() == 'system.verification.manage')
                .map<int>((p) => p['id'] as int)
                .toSet();

            // 4. Governance & Verification:
            // Automatically ON if designated as authorized person in verification management, otherwise OFF
            final govVerifIds = _allPermissions
                .where((p) {
                  final code = (p['permission_code'] ?? '').toString().toLowerCase();
                  return code.startsWith('governance.verification') || code.startsWith('governance.requests');
                })
                .map<int>((p) => p['id'] as int)
                .toSet();

            Set<int> resolvedIds = grantedIds.toSet();
            // If company role has no permissions configured yet, default based on company level
            if (resolvedIds.isEmpty) {
              final roleNameLower = (role['name'] ?? '').toString().toLowerCase();
              final isSupervisor = roleNameLower.contains('supervisor');
              final isManager = roleNameLower.contains('manager');

              final defaultCoPerms = _allPermissions
                  .where((p) {
                    final sc = (p['scope'] ?? '').toString().toLowerCase();
                    if (sc != 'company') return false;
                    final code = (p['permission_code'] ?? '').toString().toLowerCase();
                    if (code == 'system.verification.manage' || code.startsWith('governance.')) return false;
                    final act = (p['action'] ?? '').toString().toLowerCase();
                    if (isManager) {
                      return act == 'view' || act == 'read' || act == 'create' || act == 'edit' || act == 'mark';
                    } else if (isSupervisor) {
                      return act == 'view' || act == 'read' || act == 'create' || act == 'mark';
                    } else {
                      return act == 'view' || act == 'read' || act == 'list';
                    }
                  })
                  .map<int>((p) => p['id'] as int)
                  .toSet();
              resolvedIds.addAll(defaultCoPerms);
            }

            resolvedIds.removeAll(nonCompanyPermIds);

            // By default Verification Management is NOT ALLOWED (OFF) until allowed by an authorized user
            if (!grantedIds.any((id) => verifMgmtIds.contains(id))) {
              resolvedIds.removeAll(verifMgmtIds);
            }

            if (isVerifier) {
              // When user is set as authorized person for verification configuration in verification management,
              // automatically set Governance & Verification to ALLOW to access and view
              resolvedIds.addAll(govVerifIds);
            } else if (!grantedIds.any((id) => govVerifIds.contains(id))) {
              // Otherwise, Governance & Verification is NOT ALLOWED (OFF) until allowed by an authorized user
              resolvedIds.removeAll(govVerifIds);
            }

            _selectedPermissionIds.clear();
            _selectedPermissionIds.addAll(resolvedIds);
            _initialPermissionIds.clear();
            _initialPermissionIds.addAll(resolvedIds);
          } else {
            // Fallback for custom or unassigned roles
            _selectedPermissionIds.clear();
            _selectedPermissionIds.addAll(grantedIds);
            _initialPermissionIds.clear();
            _initialPermissionIds.addAll(grantedIds);
          }
        });
      }
    } catch (e) {
      if (mounted && !isSystemLevel) {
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

    final isComp = _isCompanyContext(_selectedRole, _selectedUser);

    final Set<int> toPersist = Set<int>.from(_selectedPermissionIds);
    final cp = Provider.of<CompanyProvider>(context, listen: false);
    if (!cp.isSuperAdmin) {
      // Hierarchical delegation: only allow persisting permissions within the user's available set
      final availableIds = _allPermissions.map<int>((p) => p['id'] as int).toSet();
      toPersist.retainAll(availableIds);
    }

    if (isComp) {
      final isVerifier = _isUserAuthorizedVerifier(_selectedUserId);
      final govVerifIds = _allPermissions
          .where((p) {
            final code = (p['permission_code'] ?? '').toString().toLowerCase();
            return code.startsWith('governance.verification') || code.startsWith('governance.requests');
          })
          .map<int>((p) => p['id'] as int)
          .toSet();

      // If user is a verifier in "User with Role" mode, do not pollute the generic company role in DB
      // unless explicitly configured in role mode.
      if (isVerifier && _selectorMode == 'user') {
        toPersist.removeAll(govVerifIds);
      }
    }

    try {
      final success = await _api.updateRolePermissions(
        _selectedRoleId!,
        toPersist.toList(),
      );

      if (success && mounted) {
        final companyProvider = Provider.of<CompanyProvider>(context, listen: false);
        await companyProvider.fetchCompanyInfo(_api);

        setState(() {
          _initialPermissionIds.clear();
          _initialPermissionIds.addAll(_selectedPermissionIds);
          if (_selectedRole != null) {
            _selectedRole!['permissions_count'] = _selectedPermissionIds.length;
          }
        });

        final userContextMsg = _selectedUser != null
            ? ' for ${_selectedUser!['name'] ?? _selectedUser!['username']} (${_selectedRole?['name'] ?? 'role'})'
            : ' for ${_selectedRole?['name'] ?? 'role'}';

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: Colors.green.shade700,
              content: Text('Successfully updated permissions (${_selectedPermissionIds.length} granted)$userContextMsg.'),
            ),
          );
        }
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

        if (!mounted) return;
        final cp = Provider.of<CompanyProvider>(context, listen: false);
        if (!cp.isSuperAdmin) {
          final availableIds = _allPermissions.map<int>((p) => p['id'] as int).toSet();
          newSet.retainAll(availableIds);
        }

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

  bool get _hasRolePermissionAccess {
    final cp = Provider.of<CompanyProvider>(context, listen: false);
    if (cp.isSuperAdmin || cp.isSystemLevelScope || cp.isGlobalAdmin) return true;
    if (cp.currentUsername != null && cp.currentUsername!.toLowerCase() == 'admin') return true;
    return cp.hasPermission('settings.roles', 'view') ||
        cp.hasPermission('settings.roles', 'manage') ||
        cp.hasPermission('roles', 'view') ||
        cp.hasPermission('roles', 'manage') ||
        cp.permissions.contains('settings.roles.view') ||
        cp.permissions.contains('settings.roles.manage') ||
        cp.permissions.contains('settings.roles:view') ||
        cp.permissions.contains('settings.roles:manage') ||
        cp.permissions.contains('roles.manage') ||
        cp.permissions.contains('roles:manage') ||
        cp.permissions.contains('roles.view') ||
        cp.permissions.contains('roles:view');
  }

  @override
  Widget build(BuildContext context) {
    if (!_hasRolePermissionAccess) {
      return CustomScaffold(
        title: 'Access Control Center',
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24.0),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.gpp_bad_outlined, size: 64, color: Colors.red.shade400),
                const SizedBox(height: 16),
                const Text(
                  'Access Denied',
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: Colors.red),
                ),
                const SizedBox(height: 8),
                const Text(
                  'You do not possess permission to access or manage Role Permissions. Please contact your system administrator.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 14, color: Colors.grey),
                ),
                const SizedBox(height: 20),
                ElevatedButton.icon(
                  icon: const Icon(Icons.arrow_back),
                  label: const Text('Go Back'),
                  onPressed: () => Navigator.of(context).maybePop(),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return CustomScaffold(
      title: 'Access Control Center',
      bottom: TabBar(
        controller: _tabController,
        isScrollable: true,
        tabAlignment: TabAlignment.start,
        tabs: const [
          Tab(icon: Icon(Icons.security_outlined), text: 'Role Permissions'),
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
                          width: 350,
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
    final cp = Provider.of<CompanyProvider>(context, listen: false);
    final isSuper = cp.isSuperAdmin;
    final userOrgId = cp.currentOrgId;

    // Filter available users based on scope/permissions
    final availableUsers = _users.where((u) {
      if (u is! Map) return false;
      final roleStr = (u['role'] ?? '').toString().toLowerCase();
      final uOrgId = u['organization_id'] ?? u['organisation_id'];

      // Non-superadmin cannot view or configure system/superadmin users
      if (!isSuper && (roleStr == 'superadmin' || roleStr == 'super_admin')) {
        return false;
      }
      if (!isSuper && userOrgId != null && uOrgId != null && uOrgId != userOrgId) {
        return false;
      }
      return true;
    }).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: SegmentedButton<String>(
                segments: const [
                  ButtonSegment<String>(
                    value: 'user',
                    icon: Icon(Icons.person, size: 16),
                    label: Text('User with Role', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                  ),
                  ButtonSegment<String>(
                    value: 'role',
                    icon: Icon(Icons.shield_outlined, size: 16),
                    label: Text('Role Only', style: TextStyle(fontSize: 13)),
                  ),
                ],
                selected: {_selectorMode},
                onSelectionChanged: (Set<String> newSelection) {
                  final newMode = newSelection.first;
                  setState(() {
                    _selectorMode = newMode;
                    if (newMode == 'role') {
                      _selectedUserId = null;
                      _selectedUser = null;
                    }
                  });
                  if (_selectedRoleId != null) {
                    _selectRole(_selectedRoleId!);
                  }
                },
                style: const ButtonStyle(
                  visualDensity: VisualDensity.compact,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        if (_selectorMode == 'user') ...[
          DropdownButtonFormField<int>(
            initialValue: _selectedUserId,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: 'User with Role',
              hintText: 'Select Specific User with Role',
              prefixIcon: const Icon(Icons.person_search_outlined),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            ),
            items: availableUsers.map<DropdownMenuItem<int>>((u) {
              final uid = (u['id'] is int) ? u['id'] as int : (int.tryParse(u['id'].toString()) ?? 0);
              final uName = (u['name'] ?? u['full_name'] ?? '').toString().trim();
              final uUsername = (u['username'] ?? '').toString().trim();
              final displayName = uName.isNotEmpty ? uName : (uUsername.isNotEmpty ? uUsername : 'User $uid');
              final roleStr = (u['role'] ?? 'No role').toString();
              final matchedRole = _findRoleForUser(u);
              final scope = (matchedRole?['scope'] ?? 'company').toString().toUpperCase();

              final isVerif = _isUserAuthorizedVerifier(uid);
              final verifTag = isVerif ? ' [VERIFIER • GOV ON]' : '';

              return DropdownMenuItem<int>(
                value: uid,
                child: Text(
                  '$displayName (@$uUsername) — $roleStr ($scope)$verifTag',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
                ),
              );
            }).toList(),
            onChanged: (val) {
              if (val != null) {
                final targetUser = availableUsers.firstWhere(
                  (u) => ((u['id'] is int) ? u['id'] : int.tryParse(u['id'].toString())) == val,
                  orElse: () => null,
                );
                if (targetUser != null) {
                  final matchedRole = _findRoleForUser(targetUser);
                  if (matchedRole != null) {
                    setState(() {
                      _selectedUserId = val;
                      _selectedUser = Map<String, dynamic>.from(targetUser);
                    });
                    _selectRole(matchedRole['id'] as int);
                  } else {
                    setState(() {
                      _selectedUserId = val;
                      _selectedUser = Map<String, dynamic>.from(targetUser);
                      _selectedRoleId = null;
                      _selectedRole = null;
                      _selectedPermissionIds.clear();
                      _initialPermissionIds.clear();
                    });
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('No role definition found for: ${targetUser['role']}')),
                    );
                  }
                }
              }
            },
          ),
        ] else ...[
          DropdownButtonFormField<int>(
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
              if (val != null) {
                setState(() {
                  _selectedUserId = null;
                  _selectedUser = null;
                });
                _selectRole(val);
              }
            },
          ),
        ],
      ],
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

    final filteredUsers = _users.where((u) {
      if (u is! Map) return false;
      final roleStr = (u['role'] ?? '').toString().toLowerCase();
      final uName = (u['name'] ?? u['full_name'] ?? '').toString().toLowerCase();
      final uUsername = (u['username'] ?? '').toString().toLowerCase();
      final uOrgId = u['organization_id'] ?? u['organisation_id'];

      // Non-superadmin cannot view or modify system-scoped users
      if (!isSuper && (roleStr == 'superadmin' || roleStr == 'super_admin')) {
        return false;
      }

      // Non-superadmin cannot view or modify users of other organisations
      if (!isSuper && userOrgId != null && uOrgId != null && uOrgId != userOrgId) {
        return false;
      }

      final matchesQuery = _userSearchQuery.isEmpty ||
          uName.contains(_userSearchQuery.toLowerCase()) ||
          uUsername.contains(_userSearchQuery.toLowerCase()) ||
          roleStr.contains(_userSearchQuery.toLowerCase());

      if (!matchesQuery) return false;

      if (_userScopeFilter != 'all') {
        final matchedRole = _findRoleForUser(u);
        final scope = (matchedRole?['scope'] ?? 'company').toString().toLowerCase();
        if (_userScopeFilter == 'organisation') {
          if (scope != 'organisation' && scope != 'organization') return false;
        } else if (scope != _userScopeFilter.toLowerCase()) {
          return false;
        }
      }

      return true;
    }).toList();

    return Container(
      color: Theme.of(context).cardColor,
      child: Column(
        children: [
          // Top Mode Switcher: User with Role vs All Roles
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
            child: SizedBox(
              width: double.infinity,
              child: SegmentedButton<String>(
                segments: const [
                  ButtonSegment<String>(
                    value: 'user',
                    icon: Icon(Icons.person, size: 15),
                    label: Text('User with Role', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                  ),
                  ButtonSegment<String>(
                    value: 'role',
                    icon: Icon(Icons.shield_outlined, size: 15),
                    label: Text('All Roles', style: TextStyle(fontSize: 12)),
                  ),
                ],
                selected: {_selectorMode},
                onSelectionChanged: (Set<String> newSelection) {
                  final newMode = newSelection.first;
                  setState(() {
                    _selectorMode = newMode;
                    if (newMode == 'role') {
                      _selectedUserId = null;
                      _selectedUser = null;
                    }
                  });
                  if (_selectedRoleId != null) {
                    _selectRole(_selectedRoleId!);
                  }
                },
                style: const ButtonStyle(
                  visualDensity: VisualDensity.compact,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
            ),
          ),

          if (_selectorMode == 'user') ...[
            Padding(
              padding: const EdgeInsets.all(12.0),
              child: Column(
                children: [
                  TextField(
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.search, size: 20),
                      hintText: 'Search user name, role...',
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                    onChanged: (v) => setState(() => _userSearchQuery = v),
                  ),
                  const SizedBox(height: 8),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        _buildUserScopeFilterChip('all', 'All'),
                        const SizedBox(width: 4),
                        _buildUserScopeFilterChip('system', 'System'),
                        const SizedBox(width: 4),
                        _buildUserScopeFilterChip('organisation', 'Org'),
                        const SizedBox(width: 4),
                        _buildUserScopeFilterChip('company', 'Company'),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: filteredUsers.isEmpty
                  ? const Center(child: Text('No users found.'))
                  : ListView.separated(
                      itemCount: filteredUsers.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (ctx, idx) {
                        final u = filteredUsers[idx];
                        final uid = (u['id'] is int) ? u['id'] as int : (int.tryParse(u['id'].toString()) ?? 0);
                        final isSelected = uid == _selectedUserId;
                        final uName = (u['name'] ?? u['full_name'] ?? '').toString().trim();
                        final uUsername = (u['username'] ?? '').toString().trim();
                        final displayName = uName.isNotEmpty ? uName : (uUsername.isNotEmpty ? uUsername : 'User $uid');
                        final roleStr = (u['role'] ?? 'No role').toString();
                        final matchedRole = _findRoleForUser(u);
                        final scope = (matchedRole?['scope'] ?? 'company').toString().toLowerCase();

                        Color scopeColor = Colors.green;
                        if (scope == 'system') scopeColor = Colors.purple;
                        if (scope == 'organisation' || scope == 'organization') scopeColor = Colors.blue;
                        if (scope == 'read_only' || scope == 'readonly') scopeColor = Colors.teal;

                        return ListTile(
                          selected: isSelected,
                          selectedTileColor: Theme.of(context).primaryColor.withValues(alpha: 0.08),
                          leading: CircleAvatar(
                            radius: 16,
                            backgroundColor: isSelected
                                ? Theme.of(context).primaryColor
                                : Theme.of(context).primaryColor.withValues(alpha: 0.15),
                            child: Text(
                              (displayName.isNotEmpty ? displayName[0] : 'U').toUpperCase(),
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                                color: isSelected ? Colors.white : Theme.of(context).primaryColor,
                              ),
                            ),
                          ),
                          title: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  displayName,
                                  style: TextStyle(
                                    fontWeight: isSelected ? FontWeight.bold : FontWeight.w600,
                                    fontSize: 13,
                                    color: isSelected ? Theme.of(context).primaryColor : null,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              if (isSelected)
                                Icon(Icons.check_circle, size: 16, color: Theme.of(context).primaryColor),
                            ],
                          ),
                          subtitle: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const SizedBox(height: 2),
                              Text('@$uUsername', style: TextStyle(fontSize: 11, color: Colors.grey.shade600)),
                              const SizedBox(height: 4),
                              Wrap(
                                spacing: 6,
                                runSpacing: 4,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: Theme.of(context).primaryColor.withValues(alpha: 0.08),
                                      borderRadius: BorderRadius.circular(4),
                                      border: Border.all(color: Theme.of(context).primaryColor.withValues(alpha: 0.2)),
                                    ),
                                    child: Text(
                                      roleStr,
                                      style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: Theme.of(context).primaryColor),
                                    ),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: scopeColor.withValues(alpha: 0.12),
                                      borderRadius: BorderRadius.circular(4),
                                      border: Border.all(color: scopeColor.withValues(alpha: 0.4)),
                                    ),
                                    child: Text(
                                      scope.toUpperCase(),
                                      style: TextStyle(fontSize: 9, fontWeight: FontWeight.bold, color: scopeColor),
                                    ),
                                  ),
                                  if (_isSystemUser(u))
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: Colors.purple.shade50,
                                        borderRadius: BorderRadius.circular(4),
                                        border: Border.all(color: Colors.purple.shade300),
                                      ),
                                      child: Text(
                                        'ALL PERMISSIONS',
                                        style: TextStyle(fontSize: 8, fontWeight: FontWeight.bold, color: Colors.purple.shade900),
                                      ),
                                    )
                                  else if (_isUserAuthorizedVerifier(uid))
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: Colors.teal.shade50,
                                        borderRadius: BorderRadius.circular(4),
                                        border: Border.all(color: Colors.teal.shade400),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(Icons.verified, size: 9, color: Colors.teal.shade800),
                                          const SizedBox(width: 2),
                                          Text(
                                            'VERIFIER (GOV ON)',
                                            style: TextStyle(fontSize: 8, fontWeight: FontWeight.bold, color: Colors.teal.shade900),
                                          ),
                                        ],
                                      ),
                                    ),
                                ],
                              ),
                            ],
                          ),
                          onTap: () {
                            if (matchedRole != null) {
                              setState(() {
                                _selectedUserId = uid;
                                _selectedUser = Map<String, dynamic>.from(u);
                              });
                              _selectRole(matchedRole['id'] as int);
                            } else {
                              setState(() {
                                _selectedUserId = uid;
                                _selectedUser = Map<String, dynamic>.from(u);
                                _selectedRoleId = null;
                                _selectedRole = null;
                                _selectedPermissionIds.clear();
                                _initialPermissionIds.clear();
                              });
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text('No role definition found in registry for role: $roleStr')),
                              );
                            }
                          },
                        );
                      },
                    ),
            ),
          ] else ...[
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
                        final isSelected = r['id'] == _selectedRoleId && _selectedUserId == null;
                        final scope = (r['scope'] ?? 'company').toString().toLowerCase();
                        final userCount = r['assigned_users_count'] ?? 0;
                        final isSys = _isSystemRole(r);
                        final totalCapCount = _allPermissions.isNotEmpty ? _allPermissions.length : 88;
                        final permCount = isSys ? totalCapCount : (r['permissions_count'] ?? (isSelected ? _selectedPermissionIds.length : 0));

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
                              Wrap(
                                spacing: 8,
                                runSpacing: 4,
                                crossAxisAlignment: WrapCrossAlignment.center,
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
                                  Text('$userCount users', style: TextStyle(fontSize: 11, color: Colors.grey.shade600)),
                                  Text('$permCount / $totalCapCount', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600)),
                                ],
                              ),
                            ],
                          ),
                          onTap: () {
                            setState(() {
                              _selectedUserId = null;
                              _selectedUser = null;
                            });
                            _selectRole(r['id'] as int);
                          },
                        );
                      },
                    ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildUserScopeFilterChip(String scopeKey, String label) {
    final isSelected = _userScopeFilter == scopeKey;
    return ChoiceChip(
      label: Text(label, style: TextStyle(fontSize: 11, color: isSelected ? Colors.white : null)),
      selected: isSelected,
      onSelected: (val) {
        if (val) setState(() => _userScopeFilter = scopeKey);
      },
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
    final hasSelectedUser = _selectedUser != null;
    final isSystemLevel = _isSystemContext(role, _selectedUser);
    final isOrgLevel = _isOrgContext(role, _selectedUser);
    final isCompanyLevel = _isCompanyContext(role, _selectedUser);
    final isVerifier = _isUserAuthorizedVerifier(_selectedUserId);
    final uName = (_selectedUser?['name'] ?? _selectedUser?['full_name'] ?? '').toString().trim();
    final uUsername = (_selectedUser?['username'] ?? '').toString().trim();
    final userDisplayName = uName.isNotEmpty ? uName : (uUsername.isNotEmpty ? uUsername : 'User ${_selectedUser?['id']}');

    Color badgeBgColor;
    Color badgeBorderColor;
    Color badgeTextColor;
    String badgeText;
    String explanationText;

    if (isSystemLevel) {
      badgeBgColor = Colors.purple.shade50;
      badgeBorderColor = Colors.purple.shade300;
      badgeTextColor = Colors.purple.shade900;
      badgeText = 'SYSTEM LEVEL • ALL PERMISSIONS';
      explanationText = 'System Level User has universal full access granted across all modules, Verification Management, and Governance.';
    } else if (isOrgLevel) {
      badgeBgColor = Colors.indigo.shade50;
      badgeBorderColor = Colors.indigo.shade300;
      badgeTextColor = Colors.indigo.shade900;
      badgeText = 'ORGANIZATION LEVEL • CONFIGURABLE';
      explanationText = 'Organization Level role. Verification Management and Governance & Verification are independently configurable by System Admin.';
    } else if (isCompanyLevel && isVerifier) {
      badgeBgColor = Colors.teal.shade50;
      badgeBorderColor = Colors.teal.shade300;
      badgeTextColor = Colors.teal.shade900;
      badgeText = 'COMPANY LEVEL • AUTHORIZED VERIFIER (GOVERNANCE AUTO-ALLOWED)';
      explanationText = 'Designated as an Authorized Verifier in Verification Management. Governance & Verification view & access is automatically set to ALLOW. Verification Management is not allowed by default.';
    } else {
      badgeBgColor = Colors.blueGrey.shade50;
      badgeBorderColor = Colors.blueGrey.shade300;
      badgeTextColor = Colors.blueGrey.shade900;
      badgeText = 'COMPANY LEVEL USER (DEFAULT NOT ALLOWED)';
      explanationText = 'Company Level: Verification Management and Governance & Verification are set as not allowed (OFF) by default until allowed by an authorized administrator. When assigned as an authorized person in Verification Management, Governance & Verification is automatically turned ON.';
    }

    return Container(
      padding: const EdgeInsets.all(16.0),
      color: Theme.of(context).cardColor,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            margin: const EdgeInsets.only(bottom: 14),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: badgeBgColor,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: badgeBorderColor, width: 1.2),
            ),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 18,
                  backgroundColor: isSystemLevel
                      ? Colors.purple.shade700
                      : (isVerifier
                          ? Colors.teal.shade700
                          : (isOrgLevel ? Colors.indigo.shade700 : Colors.blue.shade700)),
                  child: isSystemLevel
                      ? const Icon(Icons.shield, color: Colors.white, size: 20)
                      : (isVerifier
                          ? const Icon(Icons.verified, color: Colors.white, size: 20)
                          : Text(
                              (userDisplayName.isNotEmpty ? userDisplayName[0] : 'U').toUpperCase(),
                              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16),
                            )),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            hasSelectedUser ? userDisplayName : (role['name'] ?? 'Role Permissions'),
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                          ),
                          if (hasSelectedUser && uUsername.isNotEmpty)
                            Text(
                              '@$uUsername',
                              style: TextStyle(color: Colors.grey.shade700, fontSize: 13, fontWeight: FontWeight.w500),
                            ),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: badgeBgColor,
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(color: badgeBorderColor),
                            ),
                            child: Text(
                              badgeText,
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                                color: badgeTextColor,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        explanationText,
                        style: TextStyle(
                          fontSize: 12,
                          color: badgeTextColor,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
                if (hasSelectedUser)
                  Tooltip(
                    message: 'Clear User Selection (Switch to Role View)',
                    child: IconButton(
                      icon: const Icon(Icons.close, size: 20),
                      onPressed: () {
                        setState(() {
                          _selectedUserId = null;
                          _selectedUser = null;
                        });
                      },
                    ),
                  ),
              ],
            ),
          ),

          // Role Title + Preset Loader & Save Action
          LayoutBuilder(builder: (context, box) {
            final isNarrow = box.maxWidth < 720;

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
                    hasSelectedUser ? '$userDisplayName — ${role['name']}' : (role['name'] ?? 'Role Details'),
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
                        hasSelectedUser ? '$userDisplayName — ${role['name']}' : (role['name'] ?? 'Role Details'),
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
            final isNarrow = box.maxWidth < 720;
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
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 4,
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
                              if (key == 'billing') return pMod == 'purchases' || pMod == 'sales' || pMod == 'production';
                              if (key == 'settings') return pMod == 'settings' || pMod == 'config';
                              if (key == 'ledger') return pMod == 'ledger' || pMod == 'treasury';
                              if (key == 'governance') return pMod == 'governance' || pMod == 'verification' || pMod == 'system';
                              return pMod == key;
                            }).length;

                      if (key != 'all' && count == 0) {
                        return const SizedBox.shrink();
                      }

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
          child: LayoutBuilder(
            builder: (context, constraints) {
              final isNarrow = constraints.maxWidth < 750;
              final buttons = Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  TextButton.icon(
                    icon: const Icon(Icons.unfold_more, size: 14),
                    label: const Text('Expand All', style: TextStyle(fontSize: 11)),
                    onPressed: () => _setAllExpanded(true),
                  ),
                  TextButton.icon(
                    icon: const Icon(Icons.unfold_less, size: 14),
                    label: const Text('Collapse All', style: TextStyle(fontSize: 11)),
                    onPressed: () => _setAllExpanded(false),
                  ),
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
              );

              if (isNarrow) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Role Permissions Tree (${_selectedPermissionIds.length} of ${_allPermissions.length} granted)',
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 6),
                    buttons,
                  ],
                );
              }

              return Row(
                children: [
                  Expanded(
                    child: Text(
                      'Role Permissions Tree (${_selectedPermissionIds.length} of ${_allPermissions.length} granted)',
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                    ),
                  ),
                  const SizedBox(width: 8),
                  buttons,
                ],
              );
            },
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
      case 'billing':
      case 'purchases':
      case 'sales':
      case 'production':
        return rootNode.key == 'mod_billing' || rootNode.key == 'mod_operations';
      case 'assets':
        return rootNode.key == 'mod_assets';
      case 'ledger':
        return rootNode.key == 'mod_ledger';
      case 'settings':
      case 'system':
        return rootNode.key == 'mod_settings';
      case 'governance':
      case 'verification':
        return rootNode.key == 'mod_governance_verification';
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
    final isCompany = _isCompanyContext(_selectedRole, _selectedUser);

    if (isCompany && !enable) {
      if (node.key == 'mod_governance_verification' ||
          node.key == 'set_governance_branch' ||
          (node.permissionCode != null && node.permissionCode!.startsWith('governance.verification'))) {
        final isVerifier = _isUserAuthorizedVerifier(_selectedUserId);
        if (isVerifier) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              backgroundColor: Colors.teal,
              content: Text('Governance & Verification remains active because this user is designated as an Authorized Verifier in Verification Management.'),
            ),
          );
          return;
        }
      }
    }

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
    final isCompany = _isCompanyContext(_selectedRole, _selectedUser);
    for (final child in parent.children) {
      if (isCompany && (child.key == 'set_verification_mgmt_branch' || child.permissionCode == 'system.verification.manage')) {
        continue;
      }
      if (isCompany && (child.key == 'mod_governance_verification' || child.key == 'set_governance_branch' || (child.permissionCode != null && child.permissionCode!.startsWith('governance.')))) {
        final isVerifier = _isUserAuthorizedVerifier(_selectedUserId);
        if (!isVerifier) {
          continue;
        }
      }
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

  bool _canToggleNode(PermissionTreeNode node) {
    if (!_canEditCurrentRole) return false;
    final cp = Provider.of<CompanyProvider>(context, listen: false);
    if (!cp.isSuperAdmin) {
      final availableIds = _allPermissions.map<int>((p) => p['id'] as int).toSet();
      if (node.permissionId != null && !availableIds.contains(node.permissionId)) {
        return false;
      }
      if (node.children.isNotEmpty) {
        final hasAny = node.allDescendantPermissionIds.any((id) => availableIds.contains(id));
        if (!hasAny) return false;
      }
    }
    return true;
  }

  String? _getToggleTooltip(PermissionTreeNode node) {
    final isCompany = _isCompanyContext(_selectedRole, _selectedUser);
    if (isCompany) {
      if (node.key == 'set_verification_mgmt_branch' || node.permissionCode == 'system.verification.manage') {
        return 'Verification Management is not allowed (OFF) by default for Company Level until allowed by an authorized administrator.';
      }
      if (node.key == 'mod_governance_verification' ||
          node.key == 'set_governance_branch' ||
          (node.permissionCode != null && node.permissionCode!.startsWith('governance.'))) {
        final isVerifier = _isUserAuthorizedVerifier(_selectedUserId);
        return isVerifier
            ? 'Assignment-Derived Access: Automatically enabled because this user is designated as an Authorized Verifier in Verification Management.'
            : 'Governance & Verification is not allowed (OFF) by default. It is automatically enabled when this user is designated as an Authorized Verifier in Verification Management, or when allowed by an authorized administrator.';
      }
    }
    return null;
  }

  Widget _buildNodeSwitch(PermissionTreeNode node, bool isGranted, Color activeColor) {
    final canToggle = _canToggleNode(node);
    final tooltip = _getToggleTooltip(node);

    final switchWidget = Switch.adaptive(
      value: isGranted,
      activeThumbColor: activeColor,
      onChanged: canToggle ? (val) => _onToggleNode(node, val) : null,
    );

    if (tooltip != null) {
      return Tooltip(
        message: tooltip,
        child: switchWidget,
      );
    }
    return switchWidget;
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
                  _buildNodeSwitch(node, isGranted, rootColor),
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
                          Expanded(
                            child: Text(
                              node.title,
                              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                            ),
                          ),
                          if (node.key == 'set_governance_branch' && _isUserAuthorizedVerifier(_selectedUserId)) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                              decoration: BoxDecoration(
                                color: Colors.teal.shade50,
                                borderRadius: BorderRadius.circular(4),
                                border: Border.all(color: Colors.teal.shade400, width: 0.8),
                              ),
                              child: Text(
                                'AUTO-ALLOWED',
                                style: TextStyle(
                                  fontSize: 9,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.teal.shade800,
                                ),
                              ),
                            ),
                          ],
                          const SizedBox(width: 8),
                          Text(
                            '($granted / $total)',
                            style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                          ),
                        ],
                      ),
                    ),
                  ),
                  _buildNodeSwitch(node, isGranted, Theme.of(context).primaryColor),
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
                  _buildNodeSwitch(node, isGranted, Theme.of(context).primaryColor),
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
                    Expanded(
                      child: Text(
                        node.title,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: isGranted ? Colors.grey.shade900 : Colors.grey.shade700,
                        ),
                      ),
                    ),
                    if (node.isSensitive) ...[
                      const SizedBox(width: 6),
                      const Tooltip(
                        message: 'Sensitive / Destructive Capability',
                        child: Icon(Icons.star, size: 12, color: Colors.red),
                      ),
                    ],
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
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      Text(
                        node.permissionCode!,
                        style: TextStyle(fontSize: 10, fontFamily: 'monospace', color: Colors.grey.shade500),
                      ),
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
          _buildNodeSwitch(node, isGranted, Theme.of(context).primaryColor),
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
      String? key,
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
        key: key ?? code,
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

    final rawTree = [
      // 1. HR & Employee – View & Access if yes -
      branch(
        'mod_hr',
        'HR & Employee - View & Access if yes -',
        permissionCode: 'hr.employees.view',
        icon: Icons.people_alt_outlined,
        color: Colors.blue,
        children: [
          branch(
            'hr_employees_branch',
            'Employees view if yes -',
            permissionCode: 'hr.employees.view',
            children: [
              leaf('hr.employees.view', key: 'hr_emp_view_list', customTitle: 'View Employees List'),
              leaf('hr.employees.create', key: 'hr_emp_add', customTitle: 'Add Employee'),
              leaf('hr.employees.delete', key: 'hr_emp_delete', customTitle: 'Delete Employee', risk: 'critical', sensitive: true),
              branch(
                'hr_emp_details_branch',
                'View Employee Details if yes -',
                permissionCode: 'hr.employees.edit',
                children: [
                  branch(
                    'hr_account_ledger_branch',
                    'Account Ledger -',
                    permissionCode: 'hr.advances.view',
                    children: [
                      leaf('hr.advances.view', key: 'hr_acc_ledger_view', customTitle: 'View Employee Account Ledger'),
                      leaf('hr.advances.disburse', key: 'hr_acc_ledger_pay_advance', customTitle: 'Pay Employee Advance', risk: 'critical', sensitive: true),
                    ],
                  ),
                  branch(
                    'hr_payroll_hist_branch',
                    'Payroll History -',
                    permissionCode: 'hr.payroll.view',
                    children: [
                      leaf('hr.payroll.view', key: 'hr_pay_hist_view', customTitle: 'View & Access'),
                    ],
                  ),
                  branch(
                    'hr_emp_info_branch',
                    'Employee Info -',
                    permissionCode: 'hr.employees.view',
                    children: [
                      leaf('hr.employees.view', key: 'hr_emp_info_view', customTitle: 'View Employee Info'),
                      leaf('hr.employees.edit', key: 'hr_emp_info_edit', customTitle: 'Edit & Update Employee Info'),
                    ],
                  ),
                ],
              ),
            ],
          ),
          branch(
            'hr_attendance_branch',
            'Attendance view if yes -',
            permissionCode: 'hr.attendance.view',
            children: [
              branch(
                'hr_att_view_branch',
                'View Employees Attendance if yes -',
                permissionCode: 'hr.attendance.view',
                children: [
                  leaf('hr.attendance.view', key: 'hr_att_view_all', customTitle: 'View All Employees Attendance'),
                  leaf('hr.attendance.view', key: 'hr_att_view_hourly', customTitle: 'View Hourly Employees'),
                  leaf('hr.attendance.view', key: 'hr_att_view_daily', customTitle: 'View Daily Employees'),
                  leaf('hr.attendance.view', key: 'hr_att_view_monthly', customTitle: 'View Monthly Employees'),
                ],
              ),
              branch(
                'hr_att_update_branch',
                'Update Employee Attendance if yes -',
                permissionCode: 'hr.attendance.mark',
                children: [
                  leaf('hr.attendance.mark', key: 'hr_att_upd_all', customTitle: 'Update All Wage Type'),
                  leaf('hr.attendance.mark', key: 'hr_att_upd_hourly', customTitle: 'Update Hourly Wage Type'),
                  leaf('hr.attendance.mark', key: 'hr_att_upd_daily', customTitle: 'Update Daily Wage Type'),
                  leaf('hr.attendance.mark', key: 'hr_att_upd_monthly', customTitle: 'Update Monthly Wage Type'),
                ],
              ),
            ],
          ),
          branch(
            'hr_job_work_branch',
            'Job Work view if yes -',
            permissionCode: 'hr.job_work.view',
            children: [
              leaf('hr.job_work.view', key: 'hr_jw_view', customTitle: 'View Job Work'),
              leaf('hr.job_work.create', key: 'hr_jw_add', customTitle: 'Add Job Work Entry'),
              leaf('hr.job_work.edit', key: 'hr_jw_edit', customTitle: 'Edit Job Work'),
            ],
          ),
          branch(
            'hr_payroll_branch',
            'Payroll view if yes -',
            permissionCode: 'hr.payroll.view',
            children: [
              leaf('hr.payroll.view', key: 'hr_payroll_view', customTitle: 'View Payroll'),
              leaf('hr.payroll.calculate', key: 'hr_payroll_create', customTitle: 'Create Payroll', risk: 'critical', sensitive: true),
              leaf('hr.payroll.calculate', key: 'hr_payroll_edit', customTitle: 'Edit Payroll', risk: 'critical', sensitive: true),
              leaf('hr.payroll.disburse', key: 'hr_payroll_delete', customTitle: 'Delete Payroll', risk: 'critical', sensitive: true),
              leaf('hr.payroll.calculate', key: 'hr_payroll_clear', customTitle: 'Clear Payroll Data', risk: 'critical', sensitive: true),
            ],
          ),
        ],
      ),

      // 2. Inventory Status - View & Access if yes -
      branch(
        'mod_inventory',
        'Inventory Status - View & Access if yes -',
        permissionCode: 'inventory.stock.view',
        icon: Icons.warehouse_outlined,
        color: Colors.amber.shade800,
        children: [
          branch(
            'inv_stock_branch',
            'Stock view if yes -',
            permissionCode: 'inventory.stock.view',
            children: [
              leaf('inventory.stock.view', key: 'inv_stock_current', customTitle: 'View Current Stock List'),
              leaf('inventory.stock.view', key: 'inv_stock_historical', customTitle: 'View Historical Stock As Of Date'),
              leaf('inventory.adjustments.create', key: 'inv_stock_adjust', customTitle: 'Adjust Stock & Reconcile', risk: 'operational'),
            ],
          ),
        ],
      ),

      // 3. Billing & Operations - View & Access if yes -
      branch(
        'mod_billing',
        'Billing & Operations - View & Access if yes -',
        permissionCode: 'purchases.orders.view',
        icon: Icons.point_of_sale_outlined,
        color: Colors.teal,
        children: [
          branch(
            'ops_purchases_branch',
            'Purchases view if yes -',
            permissionCode: 'purchases.orders.view',
            children: [
              branch(
                'ops_purchases_list_branch',
                'Purchases -',
                permissionCode: 'purchases.orders.view',
                children: [
                  leaf('purchases.orders.view', key: 'pur_view_list', customTitle: 'View Purchases List'),
                  leaf('purchases.orders.create', key: 'pur_add_entry', customTitle: 'Add Purchase Entry', risk: 'operational'),
                  leaf('purchases.orders.edit', key: 'pur_edit_entry', customTitle: 'Edit Purchase Entry', risk: 'operational'),
                  leaf('purchases.orders.cancel', key: 'pur_delete_entry', customTitle: 'Delete Purchase Entry', risk: 'critical', sensitive: true),
                  leaf('purchases.orders.view', key: 'pur_view_details', customTitle: 'View Purchase Details'),
                  leaf('purchases.payments.disburse', key: 'pur_pay_vendor', customTitle: 'Pay Vendor', risk: 'critical', sensitive: true),
                ],
              ),
              branch(
                'ops_purchases_inv_branch',
                'Purchases Invoices -',
                permissionCode: 'purchases.orders.view',
                children: [
                  leaf('purchases.orders.view', key: 'pur_inv_list', customTitle: 'View Purchase Invoices List'),
                  leaf('purchases.orders.view', key: 'pur_inv_details', customTitle: 'View Purchase Invoice Details'),
                ],
              ),
              branch(
                'ops_vendors_branch',
                'Vendors -',
                permissionCode: 'purchases.vendors.view',
                children: [
                  leaf('purchases.vendors.view', key: 'pur_vendor_list', customTitle: 'View Vendors List'),
                  leaf('purchases.vendors.create', key: 'pur_vendor_add', customTitle: 'Add Vendor'),
                  leaf('purchases.vendors.edit', key: 'pur_vendor_edit', customTitle: 'Edit & Update Vendor Info'),
                  leaf('purchases.vendors.edit', key: 'pur_vendor_delete', customTitle: 'Delete Vendor', risk: 'critical', sensitive: true),
                ],
              ),
            ],
          ),
          branch(
            'ops_production_branch',
            'Production view if yes -',
            permissionCode: 'production.logs.view',
            children: [
              leaf('production.logs.view', key: 'prod_batch_list', customTitle: 'View Production Batches'),
              leaf('production.logs.create', key: 'prod_batch_add', customTitle: 'Add Production Batch Entry'),
              leaf('production.logs.edit', key: 'prod_batch_edit', customTitle: 'Edit Production Batch Entry'),
              leaf('production.logs.delete', key: 'prod_batch_delete', customTitle: 'Delete Production Batch Entry', risk: 'critical', sensitive: true),
            ],
          ),
          branch(
            'ops_sales_branch',
            'Sales view if yes -',
            permissionCode: 'sales.invoices.view',
            children: [
              branch(
                'ops_sales_orders_branch',
                'Sales Order -',
                permissionCode: 'sales.invoices.view',
                children: [
                  leaf('sales.invoices.view', key: 'sales_order_list', customTitle: 'View Sales Orders List'),
                  leaf('sales.invoices.create', key: 'sales_order_add', customTitle: 'Add Sales Entry', risk: 'critical'),
                  leaf('sales.invoices.edit', key: 'sales_order_edit', customTitle: 'Edit Sales Entry', risk: 'critical'),
                  leaf('sales.invoices.cancel', key: 'sales_order_delete', customTitle: 'Delete Sales Entry', risk: 'critical', sensitive: true),
                  leaf('sales.invoices.view', key: 'sales_order_details', customTitle: 'View Sales Details'),
                  leaf('sales.receipts.collect', key: 'sales_collect_pay', customTitle: 'Collect Customer Payment', risk: 'critical', sensitive: true),
                ],
              ),
              branch(
                'ops_sales_inv_branch',
                'Sales Invoices -',
                permissionCode: 'sales.invoices.view',
                children: [
                  leaf('sales.invoices.view', key: 'sales_inv_list', customTitle: 'View Sales Invoices List'),
                  leaf('sales.invoices.view', key: 'sales_inv_details', customTitle: 'View Sales Invoice Details'),
                  leaf('sales.invoices.view', key: 'sales_print_gst', customTitle: 'Print GST Tax Invoice'),
                ],
              ),
              branch(
                'ops_clients_branch',
                'Clients -',
                permissionCode: 'sales.customers.view',
                children: [
                  leaf('sales.customers.view', key: 'client_list', customTitle: 'View Clients List'),
                  leaf('sales.customers.create', key: 'client_add', customTitle: 'Add Client'),
                  leaf('sales.customers.edit', key: 'client_edit', customTitle: 'Edit & Update Client Info'),
                  leaf('sales.customers.edit', key: 'client_delete', customTitle: 'Delete Client', risk: 'critical', sensitive: true),
                ],
              ),
            ],
          ),
        ],
      ),

      // 4. Asset Management - View & Access if yes -
      branch(
        'mod_assets',
        'Asset Management - View & Access if yes -',
        permissionCode: 'assets.registry.view',
        icon: Icons.business_center_outlined,
        color: Colors.purple,
        children: [
          branch(
            'ast_list_branch',
            'Asset List view if yes -',
            permissionCode: 'assets.registry.view',
            children: [
              leaf('assets.registry.view', key: 'ast_view_list', customTitle: 'View Assets List'),
              leaf('assets.registry.create', key: 'ast_add', customTitle: 'Add Asset'),
              leaf('assets.registry.edit', key: 'ast_edit', customTitle: 'Edit Asset'),
              leaf('assets.registry.delete', key: 'ast_delete', customTitle: 'Delete Asset', risk: 'critical', sensitive: true),
              leaf('assets.registry.view', key: 'ast_details', customTitle: 'View Asset Details'),
            ],
          ),
          branch(
            'ast_maint_branch',
            'Asset Maintenance view if yes -',
            permissionCode: 'assets.maintenance.view',
            children: [
              leaf('assets.maintenance.view', key: 'ast_maint_records', customTitle: 'View Maintenance Records'),
              leaf('assets.maintenance.create', key: 'ast_maint_add', customTitle: 'Add Maintenance Ticket'),
              leaf('assets.maintenance.edit', key: 'ast_maint_edit', customTitle: 'Edit Maintenance Ticket'),
              leaf('assets.maintenance.edit', key: 'ast_maint_delete', customTitle: 'Delete Maintenance Record', risk: 'critical', sensitive: true),
              leaf('assets.maintenance.pay', key: 'ast_maint_pay', customTitle: 'Pay Maintenance Bill', risk: 'critical', sensitive: true),
            ],
          ),
          branch(
            'ast_overview_branch',
            'Overview view if yes -',
            permissionCode: 'assets.registry.view',
            children: [
              leaf('assets.registry.view', key: 'ast_ovw_metrics', customTitle: 'View Asset Overview & Metrics'),
              leaf('assets.registry.view', key: 'ast_ovw_statutory', customTitle: 'View Statutory Compliance Reminders'),
              leaf('assets.documents.view', key: 'ast_ovw_export', customTitle: 'Export Asset Register Report'),
            ],
          ),
        ],
      ),

      // 5. Daily Ledger - View & Access if yes -
      branch(
        'mod_ledger',
        'Daily Ledger - View & Access if yes -',
        permissionCode: 'ledger.daily.view',
        icon: Icons.account_balance_wallet_outlined,
        color: Colors.green.shade800,
        children: [
          branch(
            'ldg_view_branch',
            'Ledger view if yes -',
            permissionCode: 'ledger.daily.view',
            children: [
              leaf('ledger.daily.view', key: 'ldg_view_entries', customTitle: 'View Daily Ledger Entries'),
              leaf('ledger.daily.view', key: 'ldg_view_details', customTitle: 'View Transaction Details'),
              leaf('ledger.vouchers.create', key: 'ldg_add_voucher', customTitle: 'Add Financial Voucher', risk: 'critical', sensitive: true),
              leaf('ledger.vouchers.edit', key: 'ldg_edit_voucher', customTitle: 'Edit Financial Voucher', risk: 'critical', sensitive: true),
              leaf('ledger.vouchers.reverse', key: 'ldg_reverse_voucher', customTitle: 'Reverse Financial Voucher', risk: 'critical', sensitive: true),
            ],
          ),
        ],
      ),

      // 6. Settings & config - View & Access -
      branch(
        'mod_settings',
        'Settings & config - View & Access -',
        permissionCode: 'settings.organisation.view',
        icon: Icons.tune_outlined,
        color: Colors.cyan.shade800,
        children: [
          branch(
            'set_system_branch',
            'System - View & Access -',
            permissionCode: 'settings.organisation.view',
            children: [
              branch(
                'set_org_branch',
                'Organization - View & Access Organization -',
                permissionCode: 'settings.organisation.view',
                children: [
                  branch(
                    'set_org_all_branch',
                    'ALL Organization -',
                    permissionCode: 'settings.organisation.manage',
                    children: [
                      leaf('settings.organisation.manage', key: 'set_org_all_add', customTitle: 'Add Organization', risk: 'config'),
                      leaf('settings.organisation.manage', key: 'set_org_all_edit', customTitle: 'Edit & Update Organization', risk: 'config'),
                      leaf('settings.organisation.manage', key: 'set_org_all_toggle', customTitle: 'Active and Deactive Organization', risk: 'config'),
                      leaf('settings.organisation.manage', key: 'set_org_all_delete', customTitle: 'Delete Organization', risk: 'critical', sensitive: true),
                    ],
                  ),
                  branch(
                    'set_org_own_branch',
                    'Own Organization -',
                    permissionCode: 'settings.organisation.manage',
                    children: [
                      leaf('settings.organisation.manage', key: 'set_org_own_edit', customTitle: 'Edit & Update Organization', risk: 'config'),
                    ],
                  ),
                ],
              ),
              branch(
                'set_comp_branch',
                'Companies - View & Access Companies -',
                permissionCode: 'settings.companies.view',
                children: [
                  branch(
                    'set_comp_all_branch',
                    'Who View & Access All Organization also can view & Access All Companies -',
                    permissionCode: 'settings.companies.create',
                    children: [
                      leaf('settings.companies.create', key: 'set_comp_all_add', customTitle: 'Add Company', risk: 'config'),
                      leaf('settings.companies.manage', key: 'set_comp_all_edit', customTitle: 'Edit & Update Company', risk: 'config'),
                      leaf('settings.companies.manage', key: 'set_comp_all_toggle', customTitle: 'Active and Deactive Company', risk: 'config'),
                      leaf('settings.companies.manage', key: 'set_comp_all_delete', customTitle: 'Delete Company', risk: 'critical', sensitive: true),
                    ],
                  ),
                  branch(
                    'set_comp_own_branch',
                    'View and access Own Companies related to Own Organization -',
                    permissionCode: 'settings.companies.create',
                    children: [
                      leaf('settings.companies.create', key: 'set_comp_own_add', customTitle: 'Add Company', risk: 'config'),
                      leaf('settings.companies.manage', key: 'set_comp_own_edit', customTitle: 'Edit & Update Company', risk: 'config'),
                      leaf('settings.companies.manage', key: 'set_comp_own_toggle', customTitle: 'Active and Deactive Company', risk: 'config'),
                      leaf('settings.companies.manage', key: 'set_comp_own_delete', customTitle: 'Delete Company', risk: 'critical', sensitive: true),
                    ],
                  ),
                ],
              ),
              branch(
                'set_users_branch',
                'Users -',
                permissionCode: 'settings.users.view',
                children: [
                  branch(
                    'set_users_scope_branch',
                    'Who View & Access All Organization also can view & Access All Organization User else view and access only the Own Organization Related users -',
                    permissionCode: 'settings.users.view',
                    children: [
                      leaf('settings.users.view', key: 'set_users_view_access', customTitle: 'View & Access'),
                      leaf('settings.users.create', key: 'set_users_add', customTitle: 'Add User', risk: 'config'),
                      leaf('settings.users.edit', key: 'set_users_edit', customTitle: 'Edit user', risk: 'config'),
                      leaf('settings.users.delete', key: 'set_users_delete', customTitle: 'Delete User', risk: 'critical', sensitive: true),
                    ],
                  ),
                ],
              ),
              branch(
                'set_roles_branch',
                'Role -',
                permissionCode: 'settings.roles.view',
                children: [
                  branch(
                    'set_roles_scope_branch',
                    'Who View & Access All Organization also can view & Access All Organization Role else view and access only the Own Organization Related Role -',
                    permissionCode: 'settings.roles.view',
                    children: [
                      leaf('settings.roles.view', key: 'set_roles_view_access', customTitle: 'View & Access'),
                      leaf('settings.roles.view', key: 'set_roles_view_roles', customTitle: 'View Roles'),
                      leaf('settings.roles.manage', key: 'set_roles_create', customTitle: 'Create Role', risk: 'critical', sensitive: true),
                      leaf('settings.roles.manage', key: 'set_roles_edit', customTitle: 'Edit Role', risk: 'critical', sensitive: true),
                      leaf('settings.roles.manage', key: 'set_roles_delete', customTitle: 'Delete Role', risk: 'critical', sensitive: true),
                    ],
                  ),
                ],
              ),
              branch(
                'set_user_roles_branch',
                'User Roles -',
                permissionCode: 'settings.roles.view',
                children: [
                  branch(
                    'set_user_roles_scope_branch',
                    'Who View & Access All Organization also can view & Access All Organization User Role else view and access only the Own Organization Related users Role -',
                    permissionCode: 'settings.roles.view',
                    children: [
                      leaf('settings.roles.view', key: 'set_ur_view_access', customTitle: 'View & Access'),
                      leaf('settings.roles.view', key: 'set_ur_view_roles', customTitle: 'View Roles'),
                      leaf('settings.users.assign_role', key: 'set_ur_assign', customTitle: 'Assign Role', risk: 'config'),
                      leaf('settings.users.assign_role', key: 'set_ur_edit', customTitle: 'Edit Role', risk: 'config'),
                      leaf('settings.users.assign_role', key: 'set_ur_toggle', customTitle: 'Active/Deactive User Role', risk: 'config'),
                      leaf('settings.users.assign_role', key: 'set_ur_delete', customTitle: 'Delete Role', risk: 'critical', sensitive: true),
                    ],
                  ),
                ],
              ),
              branch(
                'set_role_perms_branch',
                'Role Permissions -',
                permissionCode: 'settings.roles.view',
                children: [
                  branch(
                    'set_rp_scope_branch',
                    'Who View & Access All Organization also can view & Access All Organization User Role Permisssion else view and access only the Own Organization Related users Role Permission -',
                    permissionCode: 'settings.roles.view',
                    children: [
                      leaf('settings.roles.view', key: 'set_rp_view_access', customTitle: 'View & Access'),
                      leaf('settings.roles.view', key: 'set_rp_view_perm', customTitle: 'View Role Permission'),
                      leaf('settings.roles.manage', key: 'set_rp_update', customTitle: 'Update or Edit Role Permisssion', risk: 'critical', sensitive: true),
                    ],
                  ),
                ],
              ),
              branch(
                'set_audit_branch',
                'Audit Trail & Logs -',
                permissionCode: 'system.audit.view',
                children: [
                  leaf('system.audit.view', key: 'set_audit_scope_leaf', customTitle: 'Who View & Access All Organization also can view & Access All Organization related Audit Trail & Logs else view and access only the Own Organization Related Audit Trail & Logs'),
                ],
              ),
              branch(
                'set_switch_comp_branch',
                'Switch Company -',
                permissionCode: 'settings.companies.view',
                children: [
                  leaf('settings.companies.view', key: 'set_switch_comp_leaf', customTitle: 'Who View & Access All Organization also can view & Access All Organization Related Companies else view and access only the Own Organization Related Companies'),
                ],
              ),
              branch(
                'set_display_prefs_branch',
                'Display Prefs - View & Access -',
                permissionCode: 'settings.organisation.view',
                children: [
                  leaf('settings.organisation.view', key: 'set_disp_pref_view', customTitle: 'View Display Preferences'),
                  leaf('settings.organisation.manage', key: 'set_disp_pref_update', customTitle: 'Update Default Inventory Unit', risk: 'config'),
                ],
              ),
              branch(
                'set_notif_providers_branch',
                'Notification Providers - View & Access -',
                permissionCode: 'settings.organisation.view',
                children: [
                  leaf('settings.organisation.view', key: 'set_notif_view', customTitle: 'View Notification Providers'),
                  leaf('settings.organisation.manage', key: 'set_notif_add', customTitle: 'Add Notification Provider', risk: 'config'),
                  leaf('settings.organisation.manage', key: 'set_notif_edit', customTitle: 'Edit Notification Provider', risk: 'config'),
                  leaf('settings.organisation.manage', key: 'set_notif_toggle', customTitle: 'Active and Deactive Notification Provider', risk: 'config'),
                  leaf('settings.organisation.manage', key: 'set_notif_delete', customTitle: 'Delete Notification Provider', risk: 'critical', sensitive: true),
                  leaf('settings.organisation.manage', key: 'set_notif_test', customTitle: 'Test Provider Channel', risk: 'config'),
                ],
              ),
              branch(
                'set_cloud_sync_branch',
                'Cloud Database & Sync - View & Access -',
                permissionCode: 'system.dashboard.view',
                children: [
                  leaf('system.dashboard.view', key: 'set_cloud_view', customTitle: 'View Cloud Database Status'),
                  leaf('system.dashboard.view', key: 'set_cloud_test', customTitle: 'Test Connection'),
                  leaf('settings.organisation.manage', key: 'set_cloud_url', customTitle: 'Update Server Base URL', risk: 'config'),
                  leaf('system.database.backup', key: 'set_cloud_sync_all', customTitle: 'Sync All Data', risk: 'critical', sensitive: true),
                ],
              ),
            ],
          ),
          branch(
            'set_ast_config_branch',
            'Asset Configuration - View & Access -',
            permissionCode: 'assets.config.view',
            children: [
              branch(
                'set_ast_cats_branch',
                'Asset Categories view if yes -',
                permissionCode: 'assets.config.view',
                children: [
                  leaf('assets.config.view', key: 'set_ast_cat_view', customTitle: 'View Asset Categories'),
                  leaf('assets.config.manage', key: 'set_ast_cat_add', customTitle: 'Add Asset Category', risk: 'config'),
                  leaf('assets.config.manage', key: 'set_ast_cat_edit', customTitle: 'Edit Asset Category', risk: 'config'),
                  leaf('assets.config.manage', key: 'set_ast_cat_toggle', customTitle: 'Active and Deactive Asset Category', risk: 'config'),
                  leaf('assets.config.manage', key: 'set_ast_cat_delete', customTitle: 'Delete Asset Category', risk: 'critical', sensitive: true),
                ],
              ),
              branch(
                'set_ast_lookups_branch',
                'Field Lookup view if yes -',
                permissionCode: 'assets.config.view',
                children: [
                  leaf('assets.config.view', key: 'set_ast_fld_view', customTitle: 'View Field Lookups'),
                  leaf('assets.config.manage', key: 'set_ast_fld_add', customTitle: 'Add Custom Field', risk: 'config'),
                  leaf('assets.config.manage', key: 'set_ast_fld_edit', customTitle: 'Edit Custom Field', risk: 'config'),
                  leaf('assets.config.manage', key: 'set_ast_fld_toggle', customTitle: 'Active and Deactive Custom Field', risk: 'config'),
                ],
              ),
            ],
          ),
          branch(
            'set_product_branch',
            'Product - View & Access -',
            permissionCode: 'settings.lookups.view',
            children: [
              branch(
                'set_prod_types_branch',
                'Product Types view if yes -',
                permissionCode: 'settings.lookups.view',
                children: [
                  leaf('settings.lookups.view', key: 'set_ptype_view', customTitle: 'View Product Types'),
                  leaf('settings.lookups.manage', key: 'set_ptype_add', customTitle: 'Add Product Type', risk: 'config'),
                  leaf('settings.lookups.manage', key: 'set_ptype_edit', customTitle: 'Edit Product Type', risk: 'config'),
                  leaf('settings.lookups.manage', key: 'set_ptype_delete', customTitle: 'Delete Product Type', risk: 'config'),
                ],
              ),
              branch(
                'set_products_branch',
                'Products view if yes -',
                permissionCode: 'inventory.items.manage',
                children: [
                  leaf('inventory.items.manage', key: 'set_prod_view', customTitle: 'View Products List'),
                  leaf('inventory.items.manage', key: 'set_prod_add', customTitle: 'Add Product', risk: 'operational'),
                  leaf('inventory.items.manage', key: 'set_prod_edit', customTitle: 'Edit Product', risk: 'operational'),
                  leaf('inventory.items.manage', key: 'set_prod_delete', customTitle: 'Delete Product', risk: 'critical', sensitive: true),
                ],
              ),
              branch(
                'set_job_types_branch',
                'Job Types view if yes -',
                permissionCode: 'settings.lookups.view',
                children: [
                  leaf('settings.lookups.view', key: 'set_jtype_view', customTitle: 'View Job Types'),
                  leaf('settings.lookups.manage', key: 'set_jtype_add', customTitle: 'Add Job Type', risk: 'config'),
                  leaf('settings.lookups.manage', key: 'set_jtype_edit', customTitle: 'Edit Job Type', risk: 'config'),
                  leaf('settings.lookups.manage', key: 'set_jtype_delete', customTitle: 'Delete Job Type', risk: 'config'),
                ],
              ),
              branch(
                'set_prod_ratios_branch',
                'Production Ratios view if yes -',
                permissionCode: 'settings.lookups.view',
                children: [
                  leaf('settings.lookups.view', key: 'set_pratio_view', customTitle: 'View Production Ratios'),
                  leaf('settings.lookups.manage', key: 'set_pratio_add', customTitle: 'Add Production Ratio', risk: 'config'),
                  leaf('settings.lookups.manage', key: 'set_pratio_edit', customTitle: 'Edit Production Ratio', risk: 'config'),
                  leaf('settings.lookups.manage', key: 'set_pratio_delete', customTitle: 'Delete Production Ratio', risk: 'config'),
                ],
              ),
              branch(
                'set_uom_branch',
                'Units of Measurement view if yes -',
                permissionCode: 'settings.lookups.view',
                children: [
                  leaf('settings.lookups.view', key: 'set_uom_view', customTitle: 'View Units of Measurement'),
                  leaf('settings.lookups.manage', key: 'set_uom_add', customTitle: 'Add Unit of Measurement', risk: 'config'),
                  leaf('settings.lookups.manage', key: 'set_uom_edit', customTitle: 'Edit Unit of Measurement', risk: 'config'),
                  leaf('settings.lookups.manage', key: 'set_uom_toggle', customTitle: 'Active and Deactive Unit of Measurement', risk: 'config'),
                  leaf('settings.lookups.manage', key: 'set_uom_delete', customTitle: 'Delete Unit of Measurement', risk: 'config'),
                ],
              ),
            ],
          ),
          branch(
            'set_contacts_branch',
            'Contacts & Parties - View & Access -',
            permissionCode: 'settings.lookups.view',
            children: [
              branch(
                'set_cust_groups_branch',
                'Customer Groups view if yes -',
                permissionCode: 'settings.lookups.view',
                children: [
                  leaf('settings.lookups.view', key: 'set_cgrp_view', customTitle: 'View Customer Groups'),
                  leaf('settings.lookups.manage', key: 'set_cgrp_add', customTitle: 'Add Customer Group', risk: 'config'),
                  leaf('settings.lookups.manage', key: 'set_cgrp_edit', customTitle: 'Edit Customer Group', risk: 'config'),
                  leaf('settings.lookups.manage', key: 'set_cgrp_toggle', customTitle: 'Active and Deactive Customer Group', risk: 'config'),
                  leaf('settings.lookups.manage', key: 'set_cgrp_delete', customTitle: 'Delete Customer Group', risk: 'config'),
                ],
              ),
              branch(
                'set_vend_groups_branch',
                'Vendor Groups view if yes -',
                permissionCode: 'settings.lookups.view',
                children: [
                  leaf('settings.lookups.view', key: 'set_vgrp_view', customTitle: 'View Vendor Groups'),
                  leaf('settings.lookups.manage', key: 'set_vgrp_add', customTitle: 'Add Vendor Group', risk: 'config'),
                  leaf('settings.lookups.manage', key: 'set_vgrp_edit', customTitle: 'Edit Vendor Group', risk: 'config'),
                  leaf('settings.lookups.manage', key: 'set_vgrp_toggle', customTitle: 'Active and Deactive Vendor Group', risk: 'config'),
                  leaf('settings.lookups.manage', key: 'set_vgrp_delete', customTitle: 'Delete Vendor Group', risk: 'config'),
                ],
              ),
            ],
          ),
          branch(
            'set_finance_branch',
            'Finance - View & Access -',
            permissionCode: 'ledger.accounts.view',
            children: [
              branch(
                'set_pay_accounts_branch',
                'Payment Accounts view if yes -',
                permissionCode: 'ledger.accounts.view',
                children: [
                  leaf('ledger.accounts.view', key: 'set_pacc_view', customTitle: 'View Payment Accounts'),
                  leaf('ledger.accounts.manage', key: 'set_pacc_add', customTitle: 'Add Payment Account', risk: 'critical', sensitive: true),
                  leaf('ledger.accounts.manage', key: 'set_pacc_edit', customTitle: 'Edit Payment Account', risk: 'critical', sensitive: true),
                  leaf('ledger.accounts.manage', key: 'set_pacc_delete', customTitle: 'Delete Payment Account', risk: 'critical', sensitive: true),
                ],
              ),
              branch(
                'set_pay_types_branch',
                'Payment Account Types view if yes -',
                permissionCode: 'settings.lookups.view',
                children: [
                  leaf('settings.lookups.view', key: 'set_patype_view', customTitle: 'View Payment Account Types'),
                  leaf('settings.lookups.manage', key: 'set_patype_add', customTitle: 'Add Payment Account Type', risk: 'config'),
                  leaf('settings.lookups.manage', key: 'set_patype_edit', customTitle: 'Edit Payment Account Type', risk: 'config'),
                  leaf('settings.lookups.manage', key: 'set_patype_toggle', customTitle: 'Active and Deactive Payment Account Type', risk: 'config'),
                  leaf('settings.lookups.manage', key: 'set_patype_delete', customTitle: 'Delete Payment Account Type', risk: 'config'),
                ],
              ),
              branch(
                'set_pay_modes_branch',
                'Payment Modes view if yes -',
                permissionCode: 'settings.lookups.view',
                children: [
                  leaf('settings.lookups.view', key: 'set_pmode_view', customTitle: 'View Payment Modes'),
                  leaf('settings.lookups.manage', key: 'set_pmode_add', customTitle: 'Add Payment Mode', risk: 'config'),
                  leaf('settings.lookups.manage', key: 'set_pmode_edit', customTitle: 'Edit Payment Mode', risk: 'config'),
                  leaf('settings.lookups.manage', key: 'set_pmode_toggle', customTitle: 'Active and Deactive Payment Mode', risk: 'config'),
                  leaf('settings.lookups.manage', key: 'set_pmode_delete', customTitle: 'Delete Payment Mode', risk: 'config'),
                ],
              ),
            ],
          ),
          branch(
            'set_hr_payroll_branch',
            'HR & Payroll - View & Access -',
            permissionCode: 'settings.lookups.view',
            children: [
              branch(
                'set_wage_types_branch',
                'Wage Types view if yes -',
                permissionCode: 'settings.lookups.view',
                children: [
                  leaf('settings.lookups.view', key: 'set_wtype_view', customTitle: 'View Wage Types'),
                  leaf('settings.lookups.manage', key: 'set_wtype_add', customTitle: 'Add Wage Type', risk: 'config'),
                  leaf('settings.lookups.manage', key: 'set_wtype_edit', customTitle: 'Edit Wage Type', risk: 'config'),
                  leaf('settings.lookups.manage', key: 'set_wtype_toggle', customTitle: 'Active and Deactive Wage Type', risk: 'config'),
                  leaf('settings.lookups.manage', key: 'set_wtype_delete', customTitle: 'Delete Wage Type', risk: 'config'),
                ],
              ),
            ],
          ),
        ],
      ),

      // 7. Governance & Verification - View & Access -
      branch(
        'mod_governance_verification',
        'Governance & Verification - View & Access -',
        permissionCode: 'governance.verification.view',
        icon: Icons.verified_user_outlined,
        color: Colors.teal.shade800,
        children: [
          branch(
            'set_verification_mgmt_branch',
            'Verification Management — View & Access',
            permissionCode: 'system.verification.manage',
            children: [
              leaf('system.verification.manage', key: 'set_verif_mgmt_view', customTitle: 'View & Access Verification Management', risk: 'config'),
              leaf('system.verification.manage', key: 'set_verif_mgmt_config', customTitle: 'Configure Verification Policies (Global, Section, Action)', risk: 'config'),
              leaf('system.verification.manage', key: 'set_verif_mgmt_assign', customTitle: 'Assign Verifiers & Validity Dates', risk: 'config'),
              leaf('system.verification.manage', key: 'set_verif_mgmt_history', customTitle: 'View Grants & Policy Version History', risk: 'standard'),
            ],
          ),
          branch(
            'set_governance_branch',
            'Governance & Verification — View & Access',
            permissionCode: 'governance.verification.view',
            children: [
              leaf('governance.verification.view', key: 'set_gov_view_ledger', customTitle: 'View & Access Record Verification Ledger'),
              leaf('governance.verification.action', key: 'set_gov_verify_records', customTitle: 'Verify and Seal Operational Records', risk: 'operational'),
              leaf('governance.verification.action', key: 'set_gov_reject_records', customTitle: 'Reject Unapproved Records with Reason', risk: 'operational'),
              leaf('governance.verification.action', key: 'set_gov_unlock_records', customTitle: 'Rollback Verified (Unlock for Correction)', risk: 'critical', sensitive: true),
              leaf('governance.requests.decide', key: 'set_gov_decide_requests', customTitle: 'Approve / Reject Edit & Deletion Requests', risk: 'critical'),
            ],
          ),
        ],
      ),
    ];

    List<PermissionTreeNode> pruneTree(List<PermissionTreeNode> nodes) {
      final pruned = <PermissionTreeNode>[];
      for (final n in nodes) {
        if (n.children.isEmpty) {
          // Leaf node: keep ONLY if it has an authorized permissionId in _allPermissions
          if (n.permissionId != null) {
            pruned.add(n);
          }
        } else {
          // Branch / Module node: keep ONLY if it has valid children remaining
          final validChildren = pruneTree(n.children);
          if (validChildren.isNotEmpty) {
            pruned.add(PermissionTreeNode(
              key: n.key,
              title: n.title,
              subtitle: n.subtitle,
              permissionCode: n.permissionCode,
              permissionId: n.permissionId,
              riskLevel: n.riskLevel,
              isSensitive: n.isSensitive,
              icon: n.icon,
              color: n.color,
              children: validChildren,
            ));
          }
        }
      }
      return pruned;
    }

    return pruneTree(rawTree);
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
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isNarrow = constraints.maxWidth < 650;
          if (isNarrow) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(Icons.warning_amber_rounded, color: Colors.amber.shade900),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Unsaved modifications: $modifiedCount capability toggle(s) changed for ${_selectedRole?['name']}.',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.amber.shade900),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 12,
                  runSpacing: 8,
                  children: [
                    OutlinedButton(
                      onPressed: () {
                        setState(() {
                          _selectedPermissionIds.clear();
                          _selectedPermissionIds.addAll(_initialPermissionIds);
                        });
                      },
                      child: const Text('Reset Changes'),
                    ),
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
              ],
            );
          }

          return Row(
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
          );
        },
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
