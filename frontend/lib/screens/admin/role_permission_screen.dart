import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../providers/company_provider.dart';
import '../../services/api_service.dart';
import '../../services/governance_service.dart';
import '../../widgets/app_standard_dropdown.dart';
import '../../widgets/custom_scaffold.dart';
import '../../widgets/styled_tab_bar.dart';

class RolePermissionScreen extends StatefulWidget {
  final int? initialRoleId;
  final ApiService? apiService;

  const RolePermissionScreen({super.key, this.initialRoleId, this.apiService});

  static String formatModuleName(String module) => _formatGroupTitle(module);
  static String formatProcessName(String proc) => proc.replaceAll('_', ' ').toUpperCase();
  static IconData getModuleIcon(String module) => _getGroupIcon(module);

  static IconData _getGroupIcon(String group) {
    switch (group.toLowerCase()) {
      case 'dashboard':
      case 'home':
        return Icons.dashboard_outlined;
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
      case 'dashboard':
      case 'home':
        return 'Home & Dashboard';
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
  late final ApiService _api = widget.apiService ?? ApiService();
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
  List<Map<String, dynamic>> _userRoles = [];
  Set<int> _authorizedVerifierUserIds = {};

  // Selected Role & User State
  String _selectorMode = 'role'; // 'role' (Role only) or 'user' (User with Role)
  int? _selectedUserId;
  Map<String, dynamic>? _selectedUser;
  int? _selectedRoleId;
  Map<String, dynamic>? _selectedRole;
  final Set<int> _selectedPermissionIds = {};
  final Set<int> _initialPermissionIds = {};
  final Set<int> _nonDelegableGrantedIds = {};
  final Set<int> _userBasePermissionIds = {};
  final Set<int> _userGrantedOverrideIds = {};
  final Set<int> _userRevokedOverrideIds = {};
  bool _hasUserOverrides = false;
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
  String _effUserSearchQuery = '';
  bool _showTechnicalPermCodes = false;

  // Group Definitions (Canonical 9 Groups)
  // Group Definitions (Canonical Top-Level Modules)
  final List<Map<String, dynamic>> _groupMetadata = [
    {'key': 'all', 'title': 'All Modules', 'icon': Icons.apps_outlined, 'color': Colors.blueGrey},
    {'key': 'dashboard', 'title': 'Home & Dashboard', 'icon': Icons.dashboard_outlined, 'color': Colors.deepPurple},
    {'key': 'hr', 'title': 'HR & Employee', 'icon': Icons.people_alt_outlined, 'color': Colors.blue},
    {'key': 'inventory', 'title': 'Inventory Status', 'icon': Icons.warehouse_outlined, 'color': Colors.amber},
    {'key': 'billing', 'title': 'Billing & Operations', 'icon': Icons.point_of_sale_outlined, 'color': Colors.teal},
    {'key': 'assets', 'title': 'Asset Management', 'icon': Icons.business_center_outlined, 'color': Colors.purple},
    {'key': 'ledger', 'title': 'Daily Ledger', 'icon': Icons.account_balance_wallet_outlined, 'color': Colors.green},
    {'key': 'settings', 'title': 'Settings & config', 'icon': Icons.tune_outlined, 'color': Colors.cyan},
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

  bool get _isUserModeActive => _selectorMode == 'user' && _selectedUserId != null && _selectedUser != null;

  int? _parseIntId(dynamic raw) {
    if (raw == null) return null;
    if (raw is int) return raw;
    return int.tryParse(raw.toString());
  }

  int _resolveTargetCompanyIdForUser(dynamic user) {
    final cp = Provider.of<CompanyProvider>(context, listen: false);
    final role = _findRoleForUser(user);
    final rScope = (role?['scope'] ?? '').toString().toLowerCase();
    if (cp.currentCompanyId != null && cp.currentCompanyId! > 0) {
      if ((rScope == 'organisation' || rScope == 'organization') && user['company_id'] == null) {
        return 0;
      }
      return cp.currentCompanyId!;
    }
    final uCompId = (user is Map) ? _parseIntId(user['company_id']) : null;
    return (uCompId != null && uCompId > 0) ? uCompId : 0;
  }

  void _clearUserOverrideState() {
    _userBasePermissionIds.clear();
    _userGrantedOverrideIds.clear();
    _userRevokedOverrideIds.clear();
    _hasUserOverrides = false;
  }

  Map<String, dynamic>? _findRoleForUser(dynamic user) {
    if (user == null || _roles.isEmpty || user is! Map) return null;

    // 0. Canonical UserRole lookup (matches runtime RBAC assignment in user_roles table)
    final uid = _parseIntId(user['id']);
    if (uid != null && _userRoles.isNotEmpty) {
      final cp = Provider.of<CompanyProvider>(context, listen: false);
      final targetCid = cp.currentCompanyId ?? _parseIntId(user['company_id']);
      final activeUrs = _userRoles.where((ur) {
        final urUid = _parseIntId(ur['user_id']);
        final isActive = ur['is_active'] != false && (ur['status'] ?? 'Active').toString().toLowerCase() != 'inactive';
        return urUid == uid && isActive && ur['role_id'] != null;
      }).toList();

      Map<String, dynamic>? preferredUr;
      if (targetCid != null && targetCid > 0) {
        preferredUr = activeUrs.firstWhere(
          (ur) => _parseIntId(ur['company_id']) == targetCid,
          orElse: () => <String, dynamic>{},
        );
      }
      if (preferredUr == null || preferredUr.isEmpty) {
        preferredUr = activeUrs.isNotEmpty ? activeUrs.first : <String, dynamic>{};
      }
      final canonicalRoleId = _parseIntId(preferredUr['role_id']);
      if (canonicalRoleId != null) {
        final urMatch = _roles.firstWhere(
          (r) => r['id'] == canonicalRoleId,
          orElse: () => <String, dynamic>{},
        );
        if (urMatch.isNotEmpty) return urMatch;
      }
    }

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
      final userRolesFuture = _api.fetchUserRoleAssignments().catchError((_) => <Map<String, dynamic>>[]);
      final verifiersFuture = _governanceService.getAuthorizedVerifierUserIds().catchError((_) => <int>{});

      _roles = List<Map<String, dynamic>>.from(await rolesFuture);
      _allPermissions = List<Map<String, dynamic>>.from(await permsFuture);
      _companies = List<Map<String, dynamic>>.from(await compFuture);
      _users = List<dynamic>.from(await usersFuture);
      _userRoles = List<Map<String, dynamic>>.from(await userRolesFuture);
      _authorizedVerifierUserIds = await verifiersFuture;

      // Hierarchical delegation: non-superadmin users can only view and delegate permissions they currently possess
      if (!mounted) return;
      final cp = Provider.of<CompanyProvider>(context, listen: false);
      final isSuper = cp.hasSuperAdminAuthority || cp.isSystemLevelScope || cp.isGlobalAdmin;
      if (!isSuper) {
        try {
          await cp.refreshProfile(_api);
        } catch (_) {}
      }
      if (!mounted) return;
      final userOrgId = cp.currentOrgId;
      final currentCompanyId = cp.currentCompanyId;
      final isCompanyLevel = !isSuper && !cp.isOrgAdmin && (cp.isCompanyLevelUser || currentCompanyId != null);

      if (!isSuper) {
        // 1. Filter permissions to authorized scope (caller possesses and not system-scoped)
        final userPerms = cp.permissions.map((e) => e.toLowerCase().trim()).toSet();
        _allPermissions = _allPermissions.where((p) {
          final pScope = (p['scope'] ?? '').toString().toLowerCase();
          if (pScope == 'system') return false;
          if (isCompanyLevel && (pScope == 'organisation' || pScope == 'organization')) return false;
          if (userPerms.contains('*') || userPerms.contains('*:*')) return true;
          final code = (p['permission_code'] ?? '').toString().toLowerCase().trim();
          final mod = (p['module'] ?? '').toString().toLowerCase().trim();
          final act = (p['action'] ?? '').toString().toLowerCase().trim();
          return userPerms.contains(code) ||
              userPerms.contains(code.replaceAll('.', ':')) ||
              userPerms.contains('$mod.*') ||
              userPerms.contains('$mod:*') ||
              userPerms.contains('$mod:$act') ||
              userPerms.contains('$mod.$act');
        }).toList();

        // 2. Filter roles: strictly hide system-level roles and foreign org roles
        _roles = _roles.where((r) {
          if (_isSystemRole(r)) return false;
          final rScope = (r['scope'] ?? '').toString().toLowerCase();
          final rOrgId = r['organisation_id'] ?? r['organization_id'];
          if (userOrgId != null && rOrgId != null && rOrgId != userOrgId) return false;
          if (isCompanyLevel && (rScope == 'organisation' || rScope == 'organization')) return false;
          return true;
        }).toList();

        // 3. Filter users: include all eligible child/assigned users within the user's org/company scope,
        // while excluding global/system SuperAdmin and parent/unrelated org accounts.
        _users = _users.where((u) {
          if (u is! Map) return false;
          if (_isGlobalSuperUser(u)) return false;
          final uid = _parseIntId(u['id']);
          final uOrgId = _parseIntId(u['organization_id'] ?? u['organisation_id']);
          if (userOrgId != null && uOrgId != null && uOrgId != userOrgId) return false;
          final rStr = (u['role'] ?? '').toString().toLowerCase().replaceAll(' ', '');
          if (rStr == 'orgadmin' || rStr == 'owner' || rStr == 'ceo') return false;
          if (isCompanyLevel && currentCompanyId != null) {
            final uCompId = _parseIntId(u['company_id']);
            final hasCompRole = uid != null &&
                _userRoles.any((ur) =>
                    _parseIntId(ur['user_id']) == uid &&
                    _parseIntId(ur['company_id']) == currentCompanyId &&
                    ur['is_active'] != false);
            if (!hasCompRole && uCompId != null && uCompId != currentCompanyId) return false;
            if (!hasCompRole && uCompId == null) return false;
          }
          return true;
        }).toList();

        // 4. Filter companies to authorized tenant scope
        if (userOrgId != null) {
          _companies = _companies.where((c) {
            final cOrgId = c['organization_id'] ?? c['organisation_id'];
            return cOrgId == userOrgId;
          }).toList();
        }
        if (isCompanyLevel && currentCompanyId != null) {
          _companies = _companies.where((c) => c['id'] == currentCompanyId).toList();
        }
      }

      // Select initial role (Role Only mode default) or fallback to initial user with role
      if (_roles.isNotEmpty) {
        final dynamic defaultRole = widget.initialRoleId != null
            ? _roles.firstWhere((r) => r['id'] == widget.initialRoleId, orElse: () => _roles.first)
            : _roles.firstWhere(
                (r) => !_isSystemRole(r),
                orElse: () => _roles.first,
              );
        _selectedUserId = null;
        _selectedUser = null;
        _clearUserOverrideState();
        await _selectRole(defaultRole['id'] as int);
      } else if (_users.isNotEmpty) {
        final firstValidUser = _users.firstWhere(
          (u) => _findRoleForUser(u) != null,
          orElse: () => _users.first,
        );
        if (firstValidUser is Map) {
          await _selectUser(Map<String, dynamic>.from(firstValidUser), skipUnsavedPrompt: true);
        }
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

  bool get _isSuperUser {
    final cp = Provider.of<CompanyProvider>(context, listen: false);
    return cp.isSuperAdmin || cp.isSystemLevelScope || cp.isGlobalAdmin || cp.hasSuperAdminAuthority;
  }

  bool _isSystemRole(dynamic role) {
    if (role == null || role is! Map) return false;
    final scope = (role['scope'] ?? '').toString().toLowerCase();
    final name = (role['name'] ?? '').toString().toLowerCase();
    final code = (role['code'] ?? role['role_code'] ?? '').toString().toLowerCase();
    final isSys = role['is_system_role'] == true;
    final rid = role['id'];
    if (scope == 'system' ||
        rid == 1 ||
        name.contains('superadmin') ||
        name.contains('super admin') ||
        name.contains('system admin') ||
        code.contains('superadmin') ||
        code.contains('super_admin') ||
        code.contains('system_admin')) {
      return true;
    }
    // Non-SuperAdmins treat flagged system template roles (e.g. OrgAdmin) as system-protected; SuperAdmin can manage them
    return !_isSuperUser && isSys;
  }

  bool _isGlobalSuperUser(dynamic user) {
    if (user == null || user is! Map) return false;
    final isGlobalAdmin = user['is_global_admin'] == true;
    final roleStr = (user['role'] ?? '').toString().toLowerCase().replaceAll('_', '').replaceAll(' ', '');
    final uname = (user['username'] ?? '').toString().toLowerCase().trim();
    final uid = _parseIntId(user['id']);
    return isGlobalAdmin ||
        roleStr == 'superadmin' ||
        roleStr == 'systemadmin' ||
        uname == 'admin' ||
        uid == 1 ||
        uid == 16;
  }

  bool _isSystemUser(dynamic user) {
    if (_isGlobalSuperUser(user)) return true;
    final matchedRole = _findRoleForUser(user);
    return _isSystemRole(matchedRole);
  }

  Future<void> _selectRole(int roleId) async {
    final cp = Provider.of<CompanyProvider>(context, listen: false);
    final isSuper = cp.hasSuperAdminAuthority || cp.isSystemLevelScope || cp.isGlobalAdmin;
    final role = _roles.firstWhere((r) => r['id'] == roleId, orElse: () => <String, dynamic>{});

    if (!isSuper && _isSystemRole(role)) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Access Denied: System Level Admin roles are restricted to System SuperAdmin.')),
        );
      }
      return;
    }

    if (_hasUnsavedChanges) {
      final discard = await _showDiscardChangesDialog();
      if (!discard) return;
    }

    setState(() {
      _selectedRoleId = roleId;
      _selectedRole = role;
      _selectedPermissionIds.clear();
      _initialPermissionIds.clear();
    });

    try {
      final grantedIds = await _api.fetchRolePermissions(roleId);
      if (mounted) {
        final visibleIds = _allPermissions.map<int>((p) => p['id'] as int).toSet();
        final nonDelegable = grantedIds.where((id) => !visibleIds.contains(id)).toSet();
        setState(() {
          _clearUserOverrideState();
          _nonDelegableGrantedIds
            ..clear()
            ..addAll(nonDelegable);
          _selectedPermissionIds.clear();
          _selectedPermissionIds.addAll(grantedIds);
          _initialPermissionIds.clear();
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

  Future<void> _selectUser(Map<String, dynamic> user, {bool skipUnsavedPrompt = false}) async {
    final uid = _parseIntId(user['id']);
    if (uid == null) return;

    if (!skipUnsavedPrompt && _hasUnsavedChanges) {
      final discard = await _showDiscardChangesDialog();
      if (!discard) return;
    }

    final matchedRole = _findRoleForUser(user);
    final matchedRoleId = matchedRole?['id'] as int?;
    final targetCid = _resolveTargetCompanyIdForUser(user);

    setState(() {
      _selectedUserId = uid;
      _selectedUser = Map<String, dynamic>.from(user);
      _selectedRoleId = matchedRoleId;
      _selectedRole = matchedRole;
      _selectedPermissionIds.clear();
      _initialPermissionIds.clear();
      _clearUserOverrideState();
    });

    try {
      final cfg = await _api.fetchUserPermissionConfig(uid, companyId: targetCid);
      if (cfg != null && mounted) {
        final effIds = (cfg['effective_permission_ids'] as List? ?? [])
            .map((e) => _parseIntId(e))
            .whereType<int>()
            .toSet();
        final baseIds = (cfg['base_permission_ids'] as List? ?? [])
            .map((e) => _parseIntId(e))
            .whereType<int>()
            .toSet();
        final grantedOv = (cfg['granted_override_ids'] as List? ?? [])
            .map((e) => _parseIntId(e))
            .whereType<int>()
            .toSet();
        final revokedOv = (cfg['revoked_override_ids'] as List? ?? [])
            .map((e) => _parseIntId(e))
            .whereType<int>()
            .toSet();
        final cfgRoleId = _parseIntId(cfg['base_role_id']) ?? matchedRoleId;
        final cfgRole = cfgRoleId != null
            ? _roles.firstWhere((r) => r['id'] == cfgRoleId, orElse: () => matchedRole ?? <String, dynamic>{})
            : matchedRole;

        setState(() {
          if (cfgRoleId != null) _selectedRoleId = cfgRoleId;
          if (cfgRole != null && cfgRole.isNotEmpty) _selectedRole = cfgRole;
          _selectedPermissionIds
            ..clear()
            ..addAll(effIds);
          _initialPermissionIds
            ..clear()
            ..addAll(effIds);
          _userBasePermissionIds
            ..clear()
            ..addAll(baseIds);
          _userGrantedOverrideIds
            ..clear()
            ..addAll(grantedOv);
          _userRevokedOverrideIds
            ..clear()
            ..addAll(revokedOv);
          _hasUserOverrides = cfg['has_custom_overrides'] == true || grantedOv.isNotEmpty || revokedOv.isNotEmpty;
        });
        return;
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Note loading per-user overrides (using role defaults): $e')),
        );
      }
    }

    if (matchedRoleId != null) {
      try {
        final rolePermIds = await _api.fetchRolePermissions(matchedRoleId);
        if (mounted) {
          setState(() {
            _selectedPermissionIds
              ..clear()
              ..addAll(rolePermIds);
            _initialPermissionIds
              ..clear()
              ..addAll(rolePermIds);
            _userBasePermissionIds
              ..clear()
              ..addAll(rolePermIds);
          });
        }
      } catch (_) {}
    }
  }

  Future<void> _resetSelectedUserOverrides() async {
    if (_selectedUserId == null || _selectedUser == null || _isSaving) return;
    setState(() => _isSaving = true);
    try {
      final targetCid = _resolveTargetCompanyIdForUser(_selectedUser!);
      final ok = await _api.resetUserPermissions(_selectedUserId!, companyId: targetCid, clearAll: true);
      if (ok && mounted) {
        await _selectUser(_selectedUser!, skipUnsavedPrompt: true);
        if (mounted) {
          final uname = _selectedUser!['name'] ?? _selectedUser!['username'] ?? 'User';
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: Colors.green.shade700,
              content: Text('Reset $uname back to Role default permissions.'),
            ),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(backgroundColor: Colors.red.shade700, content: Text('Error resetting permissions: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<bool> _showDiscardChangesDialog() async {
    final targetDesc = _isUserModeActive
        ? 'this user (${_selectedUser?['name'] ?? _selectedUser?['username'] ?? 'User'})'
        : 'this role';
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Discard Unsaved Changes?'),
        content: Text('You have modified permission selections for $targetDesc. Switching will discard those changes.'),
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
    if (cp.isReadOnly) return false;

    if (_isUserModeActive) {
      if (_isSystemUser(_selectedUser)) return false;
      if (_isSuperUser) return true;
      if (_selectedUserId != null && cp.currentUserId != null && _selectedUserId == cp.currentUserId) {
        return false;
      }
      final uOrgId = _parseIntId(_selectedUser?['organization_id'] ?? _selectedUser?['organisation_id']);
      if (cp.currentOrgId != null && uOrgId != null && uOrgId != cp.currentOrgId) return false;
      return true;
    }

    if (_selectedRole == null) return false;

    final roleName = (_selectedRole!['name'] ?? '').toString();
    final roleScope = (_selectedRole!['scope'] ?? '').toString().toLowerCase();
    final roleOrgId = _selectedRole!['organisation_id'] ?? _selectedRole!['organization_id'];

    if (_isSuperUser) {
      // Immutable SuperAdmin role itself cannot be modified
      if (roleScope == 'system' ||
          _selectedRole!['id'] == 1 ||
          roleName.toLowerCase().contains('superadmin') ||
          roleName.toLowerCase().contains('super admin')) {
        return false;
      }
      return true;
    }

    // 1. Cannot edit system-scoped or platform template roles
    if (roleScope == 'system' || roleOrgId == null) return false;

    // 2. Cannot edit roles of other organisations
    if (cp.currentOrgId != null && roleOrgId != null && roleOrgId != cp.currentOrgId) return false;

    // 3. Self-modification prohibited: cannot edit own assigned role
    if (roleName.toLowerCase() == (cp.currentRole ?? '').toLowerCase() ||
        roleName.toLowerCase() == (cp.userGlobalRole ?? '').toLowerCase()) {
      return false;
    }

    return true;
  }

  String? get _editDisabledReason {
    final cp = Provider.of<CompanyProvider>(context, listen: false);
    if (cp.isReadOnly) return 'Read-Only Mode: You do not have permission to alter roles or permissions.';

    if (_isUserModeActive) {
      if (_isSystemUser(_selectedUser)) {
        return 'System SuperAdmin user always holds full platform permissions and cannot be restricted here.';
      }
      if (_isSuperUser) return null;
      if (_selectedUserId != null && cp.currentUserId != null && _selectedUserId == cp.currentUserId) {
        return 'Self-Modification Prohibited: You cannot modify your own permissions.';
      }
      final uOrgId = _parseIntId(_selectedUser?['organization_id'] ?? _selectedUser?['organisation_id']);
      if (cp.currentOrgId != null && uOrgId != null && uOrgId != cp.currentOrgId) {
        return 'Cross-Organisation Isolation: You cannot modify users belonging to another organisation.';
      }
      return null;
    }

    if (_selectedRole == null) return null;

    final roleName = (_selectedRole!['name'] ?? '').toString();
    final roleScope = (_selectedRole!['scope'] ?? '').toString().toLowerCase();
    final roleOrgId = _selectedRole!['organisation_id'] ?? _selectedRole!['organization_id'];

    if (_isSuperUser) {
      if (roleScope == 'system' ||
          _selectedRole!['id'] == 1 ||
          roleName.toLowerCase().contains('superadmin') ||
          roleName.toLowerCase().contains('super admin')) {
        return 'System SuperAdmin Role: System SuperAdmin holds full platform permissions automatically.';
      }
      return null;
    }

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
    if ((!_isUserModeActive && _selectedRoleId == null) || _isSaving) return;
    if (!_canEditCurrentRole) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: Colors.red.shade700,
          content: Text(_editDisabledReason ?? 'You do not have permission to modify this configuration.'),
        ),
      );
      return;
    }

    setState(() {
      _isSaving = true;
    });

    final Set<int> toPersist = Set<int>.from(_selectedPermissionIds);
    if (!_isSuperUser) {
      // Hierarchical delegation: only allow persisting delegable permissions + preserved pre-existing role permissions
      final availableIds = _allPermissions.map<int>((p) => p['id'] as int).toSet();
      toPersist.retainAll(availableIds);
      if (!_isUserModeActive) {
        toPersist.addAll(_nonDelegableGrantedIds);
      }
    }

    try {
      if (_isUserModeActive && _selectedUserId != null) {
        final targetCid = _resolveTargetCompanyIdForUser(_selectedUser!);
        final resp = await _api.updateUserPermissions(
          _selectedUserId!,
          toPersist.toList(),
          companyId: targetCid,
        );
        if (resp != null && mounted) {
          final companyProvider = Provider.of<CompanyProvider>(context, listen: false);
          await companyProvider.fetchCompanyInfo(_api);

          final grantedOv = (resp['granted_override_ids'] as List? ?? [])
              .map((e) => _parseIntId(e))
              .whereType<int>()
              .toSet();
          final revokedOv = (resp['revoked_override_ids'] as List? ?? [])
              .map((e) => _parseIntId(e))
              .whereType<int>()
              .toSet();

          setState(() {
            _initialPermissionIds
              ..clear()
              ..addAll(_selectedPermissionIds);
            _userGrantedOverrideIds
              ..clear()
              ..addAll(grantedOv);
            _userRevokedOverrideIds
              ..clear()
              ..addAll(revokedOv);
            _hasUserOverrides = grantedOv.isNotEmpty || revokedOv.isNotEmpty;
          });

          if (_effUserId == _selectedUserId) {
            _loadUserEffectiveReport();
          }

          final userLabel = _selectedUser!['name'] ?? _selectedUser!['username'] ?? 'User';
          final roleLabel = _selectedRole?['name'] ?? _selectedUser!['role'] ?? 'role';
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                backgroundColor: Colors.green.shade700,
                content: Text(
                  'Saved custom permissions for $userLabel only (${_selectedPermissionIds.length} active; shared "$roleLabel" role unchanged).',
                ),
              ),
            );
          }
          return;
        }
        throw Exception('Failed to persist user permission overrides.');
      }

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

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: Colors.green.shade700,
              content: Text('Successfully updated permissions (${_selectedPermissionIds.length} granted) for ${_selectedRole?['name'] ?? 'role'}.'),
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
      bottom: AppStyledTabBar(
        controller: _tabController,
        tabs: const [
          Tab(
            height: 44,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.security_outlined, size: 18),
                SizedBox(width: 8),
                Flexible(child: Text('Role Permissions', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w600))),
              ],
            ),
          ),
          Tab(
            height: 44,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.manage_accounts_outlined, size: 18),
                SizedBox(width: 8),
                Flexible(child: Text('User Effective Capabilities', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w600))),
              ],
            ),
          ),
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
    final isSuper = cp.isSuperAdmin || cp.isSystemLevelScope || cp.isGlobalAdmin;
    final userOrgId = cp.currentOrgId;

    // Filter available users based on scope/permissions
    final availableUsers = _users.where((u) {
      if (u is! Map) return false;
      final roleStr = (u['role'] ?? '').toString().toLowerCase();
      final uname = (u['username'] ?? '').toString().toLowerCase();
      final uOrgId = u['organization_id'] ?? u['organisation_id'];

      // Non-superadmin cannot view or configure system/superadmin users
      if (!isSuper && (_isSystemUser(u) || uname == 'admin' || roleStr == 'superadmin' || roleStr == 'super_admin' || u['is_global_admin'] == true)) {
        return false;
      }
      if (cp.isCompanyLevelUser && (roleStr.contains('org') || roleStr.contains('ceo'))) {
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
                    value: 'role',
                    icon: Icon(Icons.shield_outlined, size: 16),
                    label: Text('Role Only', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13), overflow: TextOverflow.ellipsis),
                  ),
                  ButtonSegment<String>(
                    value: 'user',
                    icon: Icon(Icons.person, size: 16),
                    label: Text('User with Role', style: TextStyle(fontSize: 13), overflow: TextOverflow.ellipsis),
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
                      _clearUserOverrideState();
                    }
                  });
                  if (newMode == 'role' && _selectedRoleId != null) {
                    _selectRole(_selectedRoleId!);
                  } else if (newMode == 'user') {
                    if (_selectedUser != null) {
                      _selectUser(_selectedUser!, skipUnsavedPrompt: true);
                    } else if (availableUsers.isNotEmpty && availableUsers.first is Map) {
                      _selectUser(Map<String, dynamic>.from(availableUsers.first), skipUnsavedPrompt: true);
                    }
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
          AppStandardDropdown<int>(
            value: availableUsers.any((u) => ((u['id'] is int) ? u['id'] : int.tryParse(u['id'].toString())) == _selectedUserId)
                ? _selectedUserId
                : null,
            items: availableUsers
                .map((u) => (u['id'] is int) ? u['id'] as int : (int.tryParse(u['id'].toString()) ?? 0))
                .toList(),
            labelText: 'User with Role',
            hintText: 'Select Specific User with Role',
            prefixIcon: Icons.person_search_outlined,
            itemLabel: (uid) {
              final u = availableUsers.firstWhere(
                (e) => ((e['id'] is int) ? e['id'] : int.tryParse(e['id'].toString())) == uid,
                orElse: () => <String, dynamic>{},
              );
              final uName = (u['name'] ?? u['full_name'] ?? '').toString().trim();
              final uUsername = (u['username'] ?? '').toString().trim();
              final displayName = uName.isNotEmpty ? uName : (uUsername.isNotEmpty ? uUsername : 'User $uid');
              final roleStr = (u['role'] ?? 'No role').toString();
              final matchedRole = _findRoleForUser(u);
              final scope = (matchedRole?['scope'] ?? 'company').toString().toUpperCase();
              final verifTag = _isUserAuthorizedVerifier(uid) ? ' [VERIFIER • GOV ON]' : '';
              return '$displayName (@$uUsername) — $roleStr ($scope)$verifTag';
            },
            onChanged: (val) {
              if (val != null) {
                final targetUser = availableUsers.firstWhere(
                  (u) => ((u['id'] is int) ? u['id'] : int.tryParse(u['id'].toString())) == val,
                  orElse: () => null,
                );
                if (targetUser != null && targetUser is Map) {
                  _selectUser(Map<String, dynamic>.from(targetUser));
                }
              }
            },
          ),
        ] else ...[
          Builder(
            builder: (_) {
              final filteredRoles = _roles.where((r) {
                if (!isSuper && _isSystemRole(r)) return false;
                if (!isSuper && (r['scope'] ?? '').toString().toLowerCase() == 'system') return false;
                if (cp.isCompanyLevelUser && ((r['scope'] ?? '').toString().toLowerCase() == 'organisation' || (r['scope'] ?? '').toString().toLowerCase() == 'organization')) return false;
                return true;
              }).toList();
              return AppStandardDropdown<int>(
                value: filteredRoles.any((r) => r['id'] == _selectedRoleId) ? _selectedRoleId : null,
                items: filteredRoles.map((r) => r['id'] as int).toList(),
                labelText: 'Select Role to Configure',
                hintText: 'Select Role',
                prefixIcon: Icons.shield_outlined,
                itemLabel: (rid) {
                  final r = filteredRoles.firstWhere(
                    (e) => e['id'] == rid,
                    orElse: () => <String, dynamic>{},
                  );
                  final name = r['name'] ?? 'Role $rid';
                  final scope = (r['scope'] ?? 'company').toString().toUpperCase();
                  return '$name ($scope)';
                },
                onChanged: (val) {
                  if (val != null) {
                    setState(() {
                      _selectedUserId = null;
                      _selectedUser = null;
                    });
                    _selectRole(val);
                  }
                },
              );
            },
          ),
        ],
      ],
    );
  }

  Widget _buildRoleDirectorySidebar() {
    final cp = Provider.of<CompanyProvider>(context, listen: false);
    final isSuper = cp.isSuperAdmin || cp.isSystemLevelScope || cp.isGlobalAdmin;
    final userOrgId = cp.currentOrgId;
    final currentRole = cp.currentRole;
    final userGlobalRole = cp.userGlobalRole;

    final filteredRoles = _roles.where((r) {
      final name = (r['name'] ?? '').toString().toLowerCase();
      final code = (r['code'] ?? '').toString().toLowerCase();
      final scope = (r['scope'] ?? '').toString().toLowerCase();
      final roleOrgId = r['organisation_id'] ?? r['organization_id'];

      // Non-superadmin cannot view or modify system-scoped roles
      if (!isSuper && (_isSystemRole(r) || scope == 'system' || roleOrgId == null)) {
        return false;
      }

      // Company-level user cannot view or modify organisation-level roles
      if (cp.isCompanyLevelUser && (scope == 'organisation' || scope == 'organization')) {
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
      if (!isSuper && (_isSystemUser(u) || uUsername == 'admin' || roleStr == 'superadmin' || roleStr == 'super_admin' || u['is_global_admin'] == true)) {
        return false;
      }

      // Company-level users cannot view organisation-level users
      if (cp.isCompanyLevelUser && (roleStr.contains('org') || roleStr.contains('ceo'))) {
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
                    value: 'role',
                    icon: Icon(Icons.shield_outlined, size: 15),
                    label: Text('Role Only', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12), overflow: TextOverflow.ellipsis),
                  ),
                  ButtonSegment<String>(
                    value: 'user',
                    icon: Icon(Icons.person, size: 15),
                    label: Text('User with Role', style: TextStyle(fontSize: 12), overflow: TextOverflow.ellipsis),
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
                      _clearUserOverrideState();
                    }
                  });
                  if (newMode == 'role' && _selectedRoleId != null) {
                    _selectRole(_selectedRoleId!);
                  } else if (newMode == 'user') {
                    if (_selectedUser != null) {
                      _selectUser(_selectedUser!, skipUnsavedPrompt: true);
                    } else if (filteredUsers.isNotEmpty && filteredUsers.first is Map) {
                      _selectUser(Map<String, dynamic>.from(filteredUsers.first), skipUnsavedPrompt: true);
                    }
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
                        if (isSuper) ...[
                          const SizedBox(width: 4),
                          _buildUserScopeFilterChip('system', 'System'),
                        ],
                        if (isSuper || !cp.isCompanyLevelUser) ...[
                          const SizedBox(width: 4),
                          _buildUserScopeFilterChip('organisation', 'Org'),
                        ],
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

                        return Material(
                          type: MaterialType.transparency,
                          child: ListTile(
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
                            if (u is Map) {
                              _selectUser(Map<String, dynamic>.from(u));
                            }
                          },
                        ),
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
                        if (isSuper) ...[
                          const SizedBox(width: 4),
                          _buildScopeFilterChip('system', 'System'),
                        ],
                        if (isSuper || !cp.isCompanyLevelUser) ...[
                          const SizedBox(width: 4),
                          _buildScopeFilterChip('organisation', 'Org'),
                        ],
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

                        return Material(
                          type: MaterialType.transparency,
                          child: ListTile(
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
                        ),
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
    if (_selectedRole == null && !_isUserModeActive) {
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
              const Text('Select a role or user to inspect and configure permissions.', style: TextStyle(fontSize: 15, color: Colors.grey)),
            ],
          ),
        ),
      );
    }

    final role = _selectedRole ?? {
      'name': _selectedUser?['role'] ?? 'Custom User Role',
      'scope': 'company',
      'description': 'Customizing per-user permissions only.',
    };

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
    final roleName = role['name'] ?? 'Role';
    final roleScope = (role['scope'] ?? 'company').toString().toUpperCase();
    final uName = (_selectedUser?['name'] ?? _selectedUser?['full_name'] ?? '').toString().trim();
    final uUsername = (_selectedUser?['username'] ?? '').toString().trim();
    final userDisplayName = uName.isNotEmpty ? uName : (uUsername.isNotEmpty ? uUsername : 'User ${_selectedUser?['id']}');

    Color badgeBgColor = Colors.blueGrey.shade50;
    Color badgeBorderColor = Colors.blueGrey.shade300;
    Color badgeTextColor = Colors.blueGrey.shade900;
    if (roleScope == 'SYSTEM') {
      badgeBgColor = Colors.purple.shade50;
      badgeBorderColor = Colors.purple.shade300;
      badgeTextColor = Colors.purple.shade900;
    } else if (roleScope == 'ORGANISATION' || roleScope == 'ORGANIZATION') {
      badgeBgColor = Colors.blue.shade50;
      badgeBorderColor = Colors.blue.shade300;
      badgeTextColor = Colors.blue.shade900;
    } else if (roleScope == 'READ_ONLY' || roleScope == 'READONLY') {
      badgeBgColor = Colors.teal.shade50;
      badgeBorderColor = Colors.teal.shade300;
      badgeTextColor = Colors.teal.shade900;
    }

    final String badgeText = '$roleScope SCOPE';
    final String explanationText = hasSelectedUser
        ? 'Customizing permissions ONLY for "$userDisplayName" (Base Role: $roleName). Other users with "$roleName" remain unaffected.'
        : 'Configuring shared permissions for role "$roleName". Changes apply to all users with this role.';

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
                  backgroundColor: badgeBorderColor,
                  child: Icon(hasSelectedUser ? Icons.person : Icons.shield, color: badgeTextColor, size: 20),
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
                            hasSelectedUser ? '$userDisplayName — $roleName' : roleName,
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
                          if (hasSelectedUser && _hasUserOverrides)
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: Colors.deepPurple.shade50,
                                borderRadius: BorderRadius.circular(4),
                                border: Border.all(color: Colors.deepPurple.shade300),
                              ),
                              child: Text(
                                'USER OVERRIDE (+${_userGrantedOverrideIds.length} / -${_userRevokedOverrideIds.length})',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.deepPurple.shade800,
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
                          _selectorMode = 'role';
                          _selectedUserId = null;
                          _selectedUser = null;
                          _clearUserOverrideState();
                        });
                        if (_selectedRoleId != null) {
                          _selectRole(_selectedRoleId!);
                        }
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
                if (_isUserModeActive && _hasUserOverrides && _canEditCurrentRole)
                  OutlinedButton.icon(
                    icon: const Icon(Icons.restore, size: 16),
                    label: const Text('Reset to Role'),
                    onPressed: _isSaving ? null : _resetSelectedUserOverrides,
                  ),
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
                  AppStandardDropdown<String>(
                    value: const ['all', 'critical', 'operational', 'config', 'standard'].contains(_selectedRiskFilter)
                        ? _selectedRiskFilter
                        : 'all',
                    items: const ['all', 'critical', 'operational', 'config', 'standard'],
                    labelText: 'Risk Level Filter',
                    hintText: 'All Risk Levels',
                    enableSearch: false,
                    itemLabel: (r) {
                      switch (r) {
                        case 'critical':
                          return '🔴 Critical / Financial';
                        case 'operational':
                          return '🟡 Operational';
                        case 'config':
                          return '🟣 Master Config';
                        case 'standard':
                          return '🟢 Standard Read';
                        default:
                          return 'All Risk Levels';
                      }
                    },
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
                SizedBox(
                  width: 190,
                  child: AppStandardDropdown<String>(
                    value: const ['all', 'critical', 'operational', 'config', 'standard'].contains(_selectedRiskFilter)
                        ? _selectedRiskFilter
                        : 'all',
                    items: const ['all', 'critical', 'operational', 'config', 'standard'],
                    labelText: 'Risk Level',
                    hintText: 'All Risk Levels',
                    enableSearch: false,
                    itemLabel: (r) {
                      switch (r) {
                        case 'critical':
                          return '🔴 Critical';
                        case 'operational':
                          return '🟡 Operational';
                        case 'config':
                          return '🟣 Config';
                        case 'standard':
                          return '🟢 Standard';
                        default:
                          return 'All Risk Levels';
                      }
                    },
                    onChanged: (v) {
                      if (v != null) setState(() => _selectedRiskFilter = v);
                    },
                  ),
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
                              if (key == 'settings') return pMod == 'settings' || pMod == 'config' || pMod == 'system';
                              if (key == 'ledger') return pMod == 'ledger' || pMod == 'treasury';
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
      case 'dashboard':
        return rootNode.key == 'mod_dashboard';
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
    final availableIds = _allPermissions.map<int>((p) => p['id'] as int).toSet();
    bool isDelegable(int id) => _isSuperUser || availableIds.contains(id);

    setState(() {
      if (!enable) {
        if (node.children.isEmpty) {
          // Leaf node: Remove this leaf node's permission ID
          if (node.permissionId != null) {
            _selectedPermissionIds.remove(node.permissionId!);
          }
          // Parent .view permission controls child action permissions within the same branch
          final code = (node.permissionCode ?? '').toLowerCase();
          if (code.endsWith('.view') && node.parent != null) {
            for (final sibling in node.parent!.children) {
              final sCode = (sibling.permissionCode ?? '').toLowerCase();
              if (sibling.key == node.key) continue;
              if (sibling.children.isEmpty) {
                if (sibling.permissionId != null && !sCode.endsWith('.view')) {
                  _selectedPermissionIds.remove(sibling.permissionId!);
                }
              } else {
                for (final id in sibling.allDescendantPermissionIds) {
                  _selectedPermissionIds.remove(id);
                }
              }
            }
          }
        } else {
          // Branch node: remove all descendant permission IDs
          final descendantIds = node.allDescendantPermissionIds;
          _selectedPermissionIds.removeAll(descendantIds);
        }
      } else {
        if (node.children.isEmpty) {
          // Leaf node: Add this leaf node's permission ID (if delegable)
          if (node.permissionId != null && isDelegable(node.permissionId!)) {
            _selectedPermissionIds.add(node.permissionId!);
          }
          // Enabling a non-view child permission ensures parent .view leaves in ancestor branches are active
          final code = (node.permissionCode ?? '').toLowerCase();
          if (!code.endsWith('.view')) {
            PermissionTreeNode? ancestor = node.parent;
            while (ancestor != null) {
              for (final sibling in ancestor.children) {
                final sCode = (sibling.permissionCode ?? '').toLowerCase();
                if (sibling.children.isEmpty && sCode.endsWith('.view') && sibling.permissionId != null && isDelegable(sibling.permissionId!)) {
                  _selectedPermissionIds.add(sibling.permissionId!);
                }
              }
              ancestor = ancestor.parent;
            }
          }
        } else {
          // Branch node: add its delegable descendant permission IDs
          for (final id in node.allDescendantPermissionIds) {
            if (isDelegable(id)) {
              _selectedPermissionIds.add(id);
            }
          }
        }

        // Unfold / expand this node and its ancestor folders
        _expandedNodeStates[node.key] = true;
        PermissionTreeNode? curr = node.parent;
        while (curr != null) {
          _expandedNodeStates[curr.key] = true;
          curr = curr.parent;
        }
      }
    });
  }

  bool _canToggleNode(PermissionTreeNode node) {
    if (!_canEditCurrentRole) return false;
    if (!_isSuperUser) {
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
      final isFully = node.isFullyGranted(_selectedPermissionIds);
      final hasAny = granted > 0;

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
                      color: isFully
                          ? Colors.green.shade50
                          : (hasAny ? Colors.amber.shade50 : Colors.grey.shade100),
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(
                        color: isFully
                            ? Colors.green.shade400
                            : (hasAny ? Colors.amber.shade500 : Colors.grey.shade400),
                      ),
                    ),
                    child: Text(
                      isFully ? 'ACTIVE' : (hasAny ? 'PARTIAL' : 'OFF'),
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                        color: isFully
                            ? Colors.green.shade800
                            : (hasAny ? Colors.amber.shade900 : Colors.grey.shade600),
                      ),
                    ),
                  ),
                  _buildNodeSwitch(node, isFully || hasAny, isFully ? rootColor : Colors.amber.shade800),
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
      final isFully = node.isFullyGranted(_selectedPermissionIds);
      final hasAny = granted > 0;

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
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                            decoration: BoxDecoration(
                              color: isFully
                                  ? Colors.green.shade50
                                  : (hasAny ? Colors.amber.shade50 : Colors.grey.shade100),
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(
                                color: isFully
                                    ? Colors.green.shade400
                                    : (hasAny ? Colors.amber.shade500 : Colors.grey.shade300),
                              ),
                            ),
                            child: Text(
                              isFully ? 'ACTIVE' : (hasAny ? 'PARTIAL' : 'OFF'),
                              style: TextStyle(
                                fontSize: 9,
                                fontWeight: FontWeight.bold,
                                color: isFully
                                    ? Colors.green.shade800
                                    : (hasAny ? Colors.amber.shade900 : Colors.grey.shade600),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  _buildNodeSwitch(node, isFully || hasAny, isFully ? Theme.of(context).primaryColor : Colors.amber.shade800),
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
      final total = node.totalCount();
      final granted = node.grantedCount(_selectedPermissionIds);
      final isFully = node.isFullyGranted(_selectedPermissionIds);
      final hasAny = granted > 0;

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
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            node.title,
                            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                          ),
                        ),
                        Text(
                          '($granted / $total)',
                          style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                        ),
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1.5),
                          decoration: BoxDecoration(
                            color: isFully
                                ? Colors.green.shade50
                                : (hasAny ? Colors.amber.shade50 : Colors.grey.shade100),
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(
                              color: isFully
                                  ? Colors.green.shade400
                                  : (hasAny ? Colors.amber.shade500 : Colors.grey.shade300),
                            ),
                          ),
                          child: Text(
                            isFully ? 'ACTIVE' : (hasAny ? 'PARTIAL' : 'OFF'),
                            style: TextStyle(
                              fontSize: 8,
                              fontWeight: FontWeight.bold,
                              color: isFully
                                  ? Colors.green.shade800
                                  : (hasAny ? Colors.amber.shade900 : Colors.grey.shade600),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 4),
                  _buildNodeSwitch(node, isFully || hasAny, isFully ? Theme.of(context).primaryColor : Colors.amber.shade800),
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
    final permsById = <int, Map<String, dynamic>>{};
    for (final p in _allPermissions) {
      final code = p['permission_code'] as String?;
      if (code != null) permsByCode[code] = p;
      final id = p['id'] as int?;
      if (id != null) permsById[id] = p;
    }

    final usedPermissionIds = <int>{};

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
      if (id != null) usedPermissionIds.add(id);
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
      if (id != null) usedPermissionIds.add(id);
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
      // 0. Home & Dashboard
      branch(
        'mod_dashboard',
        'Home & Dashboard',
        icon: Icons.dashboard_outlined,
        color: Colors.deepPurple,
        children: [
          branch(
            'dash_home_branch',
            'Dashboard & Alerts',
            children: [
              leaf('system.dashboard.view', customTitle: 'View Company Dashboard & KPIs'),
              leaf('system.dashboard.org.view', customTitle: 'View Organization Dashboard & Summary'),
              leaf('system.dashboard.org.select_company', customTitle: 'Select Company from Organization Dashboard'),
              leaf('notifications.view', customTitle: 'View Notifications Center & Alerts'),
              leaf('notifications.mark_read', customTitle: 'Mark Notifications Read / Unread'),
              leaf('notifications.manage', customTitle: 'Manage & Dismiss Notifications'),
              leaf(
                'assets.expiry_notifications.view',
                customTitle: 'View Expiry Date Notifications (1M, 15d, 7d, 3/2/1d & Expiry Day)',
              ),
              leaf('app.download', customTitle: 'Download Trakly Application (Android APK)'),
              leaf('system.reports.view', customTitle: 'View Analytical Business Reports'),
              leaf('system.reports.export', customTitle: 'Export Management Reports'),
            ],
          ),
        ],
      ),

      // 1. HR & Employee
      branch(
        'mod_hr',
        'HR & Employee',
        icon: Icons.people_outline,
        color: Colors.indigo,
        children: [
          branch(
            'hr_emp_directory_branch',
            'Employees',
            children: [
              leaf('hr.employees.view', customTitle: 'View Employees List'),
              leaf('hr.employees.create', customTitle: 'Add Employee'),
              leaf('hr.employees.delete', customTitle: 'Delete Employee', sensitive: true),
              branch(
                'hr_emp_details_branch',
                'View Employee Details',
                children: [
                  branch(
                    'hr_emp_ledger_branch',
                    'Account Ledger',
                    children: [
                      leaf('hr.advances.view', customTitle: 'View Employee Account Ledger & Advances'),
                      leaf('hr.advances.create', customTitle: 'Add Advance / Account Ledger Entry'),
                      leaf('hr.advances.disburse', customTitle: 'Disburse / Edit Employee Advance'),
                      leaf('hr.advances.delete', customTitle: 'Delete Employee Account Ledger / Advance', sensitive: true),
                    ],
                  ),
                  branch(
                    'hr_emp_payroll_hist_branch',
                    'Payroll History',
                    children: [
                      leaf('hr.payroll.view', customTitle: 'View Payroll & Payment History'),
                    ],
                  ),
                  branch(
                    'hr_emp_info_branch',
                    'Employee Info',
                    children: [
                      leaf('hr.employees.view_sensitive', customTitle: 'View Employee Info', sensitive: true),
                      leaf('hr.employees.edit', customTitle: 'Edit & Update Employee Info'),
                      leaf('hr.employees.photo.view', customTitle: 'View & Download Employee Profile Picture'),
                      leaf('hr.employees.photo.upload', customTitle: 'Upload / Replace / Remove Employee Profile Picture'),
                      leaf('hr.employees.configure_compensation', customTitle: 'Configure Working Hours, Wage Type & Base Salary'),
                      leaf('hr.employees.override_conversion_rate', customTitle: 'Override Conversion Rate & Allow Zero Wage', sensitive: true),
                    ],
                  ),
                  branch(
                    'hr_emp_reports_branch',
                    'Employee Reports',
                    children: [
                      leaf(
                        'hr.employees.reports.view',
                        customTitle: 'View Report (Attendance & Permissions, Job Work, Advances & Payroll)',
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
          branch(
            'hr_attendance_branch',
            'Attendance',
            children: [
              branch(
                'hr_att_view_branch',
                'View Employees Attendance',
                children: [
                  leaf('hr.attendance.view', customTitle: 'View All Employees Attendance'),
                  leaf('hr.attendance.view_hourly', customTitle: 'View Only Hourly Employees'),
                  leaf('hr.attendance.view_daily', customTitle: 'View Only Daily Employees'),
                  leaf('hr.attendance.view_monthly', customTitle: 'View Only Monthly Employees'),
                ],
              ),
              branch(
                'hr_att_update_branch',
                'Update Employee Attendance',
                children: [
                  leaf('hr.attendance.mark', customTitle: 'Mark / Update All Attendance'),
                  leaf('hr.attendance.permission_entry', customTitle: 'Enter / Edit Permission Hours & Reasons'),
                  leaf('hr.attendance.adjust_salary', customTitle: 'Adjust Permission Day Salary & Deductions', sensitive: true),
                  leaf('hr.attendance.edit_hourly', customTitle: 'Update Only Hourly Wage Type'),
                  leaf('hr.attendance.edit_daily', customTitle: 'Update Only Daily Wage Type'),
                  leaf('hr.attendance.edit_monthly', customTitle: 'Update Only Monthly Wage Type'),
                ],
              ),
              branch(
                'hr_att_holidays_branch',
                'Holidays',
                children: [
                  leaf('hr.holidays.view', customTitle: 'View Holidays'),
                  leaf('hr.holidays.create', customTitle: 'Add Holiday'),
                  leaf('hr.holidays.edit', customTitle: 'Edit Holiday'),
                  leaf('hr.holidays.delete', customTitle: 'Delete Holiday', sensitive: true),
                ],
              ),
            ],
          ),
          branch(
            'hr_job_work_branch',
            'Job Work',
            children: [
              leaf('hr.job_work.view', customTitle: 'View Job Work'),
              leaf('hr.job_work.create', customTitle: 'Add Job Work Entry'),
              leaf('hr.job_work.edit', customTitle: 'Edit Job Work'),
              leaf('hr.job_work.delete', customTitle: 'Delete Job Work', sensitive: true),
            ],
          ),
          branch(
            'hr_payroll_branch',
            'Payroll',
            children: [
              leaf('hr.payroll.view', key: 'hr_payroll_view_leaf', customTitle: 'View Payroll'),
              leaf('hr.payroll.calculate', customTitle: 'Create Payroll'),
              leaf('hr.payroll.disburse', customTitle: 'Access and Make Payment to Employees in Payroll List', sensitive: true),
              leaf('hr.payroll.delete', customTitle: 'Delete Payroll', sensitive: true),
              leaf('hr.payroll.clear', customTitle: 'Clear Payroll Data', sensitive: true),
            ],
          ),
        ],
      ),

      // 2. Inventory Status
      branch(
        'mod_inventory',
        'Inventory Status',
        icon: Icons.inventory_2_outlined,
        color: Colors.teal,
        children: [
          branch(
            'inv_stock_branch',
            'Stock & Reconciliation',
            children: [
              leaf('inventory.stock.view', customTitle: 'View Current Stock List (Primary & Secondary)'),
              leaf('inventory.movements.view', customTitle: 'View Historical Stock As Of Date & Movements'),
              leaf('inventory.adjustments.view', customTitle: 'View Stock Adjustments & Sync Status'),
              leaf('inventory.adjustments.create', customTitle: 'Adjust Stock & Reconcile (Opening & Current Stock)'),
              leaf('inventory.transfers.manage', customTitle: 'Manage Stock Transfers'),
              leaf('inventory.valuation.view', customTitle: 'View Financial Stock Valuation'),
            ],
          ),
        ],
      ),

      // 3. Billing & Operations
      branch(
        'mod_billing',
        'Billing & Operations',
        icon: Icons.receipt_long_outlined,
        color: Colors.blue,
        children: [
          branch(
            'bill_purchases_branch',
            'Purchases',
            children: [
              branch(
                'bill_purch_orders_branch',
                'Purchases',
                children: [
                  leaf('purchases.orders.view', customTitle: 'View Purchases List'),
                  leaf('purchases.orders.create', customTitle: 'Add Purchase Entry (Auto Convert & Sub-Type)'),
                  leaf('purchases.details.view', customTitle: 'View Purchase Details'),
                  leaf('purchases.orders.edit', customTitle: 'Edit Purchase Entry'),
                  leaf('purchases.payments.disburse', customTitle: 'Pay Vendor (Individual & Bulk Payment)', sensitive: true),
                  leaf('purchases.orders.cancel', customTitle: 'Delete Purchase Entry', sensitive: true),
                ],
              ),
              branch(
                'bill_purch_invoices_branch',
                'Purchases Invoices & Bulk Payment',
                children: [
                  leaf('purchases.invoices.view', customTitle: 'View Purchase Invoices List & PDFs'),
                  leaf('purchases.invoices.create', customTitle: 'Create Purchase Invoice'),
                  leaf('purchases.invoices.view_details', customTitle: 'View Purchase Invoice Details'),
                  leaf('purchases.invoices.print', customTitle: 'Print / PDF Purchase Invoice'),
                  leaf('purchases.invoices.edit', customTitle: 'Edit Purchase Invoice'),
                  leaf('purchases.invoices.delete', customTitle: 'Delete Purchase Invoice', sensitive: true),
                ],
              ),
              branch(
                'bill_purch_vendors_branch',
                'Vendors',
                children: [
                  leaf('purchases.vendors.view', customTitle: 'View Vendors List'),
                  leaf('purchases.vendors.create', customTitle: 'Add Vendor'),
                  leaf('purchases.vendors.view_details', customTitle: 'View Vendor Info'),
                  leaf('purchases.vendors.edit', customTitle: 'Edit & Update Vendor Info'),
                  leaf('purchases.vendors.delete', customTitle: 'Delete Vendor', sensitive: true),
                ],
              ),
            ],
          ),
          branch(
            'bill_production_branch',
            'Production',
            children: [
              leaf('production.logs.view', customTitle: 'View Production Batches'),
              leaf('production.logs.create', customTitle: 'Add Production Batch Entry'),
              leaf('production.logs.edit', customTitle: 'Edit Production Batch Entry'),
              leaf('production.logs.delete', customTitle: 'Delete Production Batch Entry', sensitive: true),
              leaf('production.reports.view', customTitle: 'View Production Yield Reports'),
            ],
          ),
          branch(
            'bill_sales_branch',
            'Sales',
            children: [
              branch(
                'bill_sales_orders_branch',
                'Sales Orders, GST Invoices & Bulk Payment',
                children: [
                  leaf('sales.invoices.view', customTitle: 'View Sales Orders & Sales Invoices List'),
                  leaf('sales.invoices.create', customTitle: 'Create Sales Entry / GST Tax Invoice'),
                  leaf('sales.invoice.details.view', customTitle: 'View Sales Details'),
                  leaf('sales.invoices.edit', customTitle: 'Edit Sales Entry / GST Tax Invoice'),
                  leaf('sales.receipts.collect', customTitle: 'Collect Customer Payment (Individual & Bulk Payment)', sensitive: true),
                  leaf('sales.invoices.cancel', customTitle: 'Delete Sales Entry / GST Invoice', sensitive: true),
                ],
              ),
              branch(
                'bill_sales_invoices_branch',
                'Sales Invoices (Legacy Overrides)',
                children: [
                  leaf('sales.gst_invoices.view', customTitle: 'View Sales Invoices List'),
                  leaf('sales.gst_invoices.print', customTitle: 'View / Print GST Tax Invoice'),
                  leaf('sales.gst_invoices.edit', customTitle: 'Edit GST Tax Invoice'),
                  leaf('sales.gst_invoices.delete', customTitle: 'Delete GST Tax Invoice', sensitive: true),
                ],
              ),
              branch(
                'bill_sales_clients_branch',
                'Clients',
                children: [
                  leaf('sales.customers.view', customTitle: 'View Clients List'),
                  leaf('sales.customers.create', customTitle: 'Add Client'),
                  leaf('sales.customers.view_details', customTitle: 'View Client Info'),
                  leaf('sales.customers.edit', customTitle: 'Edit & Update Client Info'),
                  leaf('sales.customers.delete', customTitle: 'Delete Client', sensitive: true),
                  leaf('sales.clients.delete', customTitle: 'Delete Client (Legacy)', sensitive: true),
                ],
              ),
            ],
          ),
        ],
      ),

      // 4. Asset Management
      branch(
        'mod_assets',
        'Asset Management',
        icon: Icons.precision_manufacturing_outlined,
        color: Colors.deepOrange,
        children: [
          branch(
            'asset_list_branch',
            'Asset List',
            children: [
              leaf('assets.registry.view', customTitle: 'View Assets List'),
              leaf('assets.registry.create', customTitle: 'Add Asset'),
              leaf('assets.registry.edit', customTitle: 'Edit Asset'),
              leaf('assets.registry.delete', customTitle: 'Delete Asset', sensitive: true),
              leaf('assets.registry.view_details', customTitle: 'View Asset Details'),
              leaf('assets.picture.view', customTitle: 'View & Download Asset Picture'),
              leaf('assets.picture.upload', customTitle: 'Upload / Replace / Remove Asset Picture'),
              branch(
                'asset_docs_branch',
                'Asset & Compliance Documents',
                children: [
                  leaf('assets.documents.view', customTitle: 'View Asset & Statutory Documents'),
                  leaf(
                    'assets.documents.upload',
                    customTitle: 'Upload Compliance / Service Document (with Expiry Date)',
                  ),
                  leaf('assets.documents.delete', customTitle: 'Delete Asset Document', sensitive: true),
                ],
              ),
            ],
          ),
          branch(
            'asset_maint_branch',
            'Asset Maintenance / Log Maint',
            children: [
              leaf('assets.maintenance.view', customTitle: 'View Maintenance Records'),
              leaf('assets.maintenance.create', customTitle: 'Add Maintenance Ticket'),
              leaf('assets.maintenance.edit', customTitle: 'Edit Maintenance Ticket'),
              leaf('assets.maintenance.delete', customTitle: 'Delete Maintenance Record', sensitive: true),
              leaf('assets.maintenance.pay', customTitle: 'Pay Maintenance Bill', sensitive: true),
            ],
          ),
          branch(
            'asset_overview_branch',
            'Overview',
            children: [
              leaf('assets.overview.view', customTitle: 'View Asset Overview & Metrics'),
              leaf('assets.reminders.view', customTitle: 'View Statutory Compliance Reminders'),
              leaf('assets.reports.export', customTitle: 'Export Asset Register Report'),
            ],
          ),
        ],
      ),

      // 5. Daily Ledger
      branch(
        'mod_ledger',
        'Daily Ledger',
        icon: Icons.account_balance_wallet_outlined,
        color: Colors.green,
        children: [
          branch(
            'ledger_main_branch',
            'Ledger & Account Transfers',
            children: [
              leaf('ledger.daily.view', customTitle: 'View Daily Ledger Entries & General Balances'),
              leaf('ledger.vouchers.view', customTitle: 'View Transaction Details'),
              leaf('ledger.vouchers.document.view', customTitle: 'View & Download Transaction Supporting Documents'),
              leaf('ledger.vouchers.create', customTitle: 'Add Transaction & Available Transaction Modules Based on Respective Section Permission'),
              leaf('ledger.vouchers.document.upload', customTitle: 'Upload / Replace Transaction Supporting Documents'),
              leaf('ledger.transfers.create', customTitle: 'Transfer Between Same Company Payment Accounts'),
              leaf('ledger.intercompany.transfer', customTitle: 'Transaction Between Companies (Same Organization)', sensitive: true),
              leaf('ledger.vouchers.edit', customTitle: 'Edit Transaction'),
              leaf('ledger.vouchers.reverse', customTitle: 'Delete / Reverse Transaction', sensitive: true),
              leaf('ledger.reconciliation.perform', customTitle: 'Perform Book / Bank Reconciliation', sensitive: true),
              leaf('ledger.balance.recalculate', customTitle: 'Recalculate Payment Account Balances', sensitive: true),
              leaf('ledger.reports.export', customTitle: 'Download / Export Daily Ledger & Reports'),
            ],
          ),
          branch(
            'ledger_periods_branch',
            'Financial Periods & Opening/Closing Balances',
            children: [
              leaf('ledger.periods.view', customTitle: 'View Financial Periods, Opening/Closing & As-Of Balances'),
              leaf('ledger.periods.manage', customTitle: 'Create Financial Periods & Set Initial Opening Balances'),
              leaf('ledger.periods.close', customTitle: 'Close Financial Period & Carry Forward Balances', sensitive: true),
              leaf('ledger.periods.reopen', customTitle: 'Reopen Closed Period & Adjust Historical Opening Balances', sensitive: true),
            ],
          ),
        ],
      ),

      // 6. Settings & Config
      branch(
        'mod_settings',
        'Settings & Config',
        icon: Icons.settings_outlined,
        color: Colors.blueGrey,
        children: [
          branch(
            'set_system_branch',
            'System',
            children: [
              branch(
                'set_orgs_branch',
                'Organization (System Level User only)',
                children: [
                  leaf('settings.organisation.view', customTitle: 'View & Access Organization'),
                  leaf('settings.organisation.create', customTitle: 'Add Organization'),
                  leaf('settings.organisation.manage', customTitle: 'Edit & Update Organization'),
                  leaf('settings.organisation.logo.view', customTitle: 'View & Download Organization Logo'),
                  leaf('settings.organisation.logo.upload', customTitle: 'Upload / Replace Organization Logo'),
                  leaf('settings.organisation.status', customTitle: 'Active and Deactive Organization'),
                  leaf('settings.organisation.delete', customTitle: 'Delete Organization', sensitive: true),
                ],
              ),
              branch(
                'set_companies_branch',
                'Companies (Own Org Related)',
                children: [
                  leaf('settings.companies.view', customTitle: 'View & Access Companies'),
                  leaf('settings.companies.create', customTitle: 'Add Company'),
                  leaf('settings.companies.manage', customTitle: 'Edit & Update Company'),
                  leaf('settings.companies.status', customTitle: 'Active and Deactive Company'),
                  leaf('settings.companies.delete', customTitle: 'Delete Company', sensitive: true),
                ],
              ),
              branch(
                'set_users_branch',
                'Users',
                children: [
                  leaf('settings.users.view', customTitle: 'View & Access Users'),
                  leaf('settings.users.create', customTitle: 'Add User'),
                  leaf('settings.users.edit', customTitle: 'Edit User'),
                  leaf('settings.users.delete', customTitle: 'Delete User', sensitive: true),
                ],
              ),
              branch(
                'set_roles_branch',
                'Role',
                children: [
                  leaf('settings.roles.view', customTitle: 'View Roles'),
                  leaf('settings.roles.create', customTitle: 'Create Role'),
                  leaf('settings.roles.edit', customTitle: 'Edit Role'),
                  leaf('settings.roles.delete', customTitle: 'Delete Role', sensitive: true),
                ],
              ),
              branch(
                'set_role_perms_branch',
                'Role Permissions',
                children: [
                  leaf('permissions.view', customTitle: 'View Role Permission'),
                  leaf('settings.roles.manage', customTitle: 'Update or Edit Role Permission', sensitive: true),
                ],
              ),
              branch(
                'set_user_roles_branch',
                'User Roles',
                children: [
                  leaf('settings.users.view_roles', customTitle: 'View Roles'),
                  leaf('settings.users.assign_role', customTitle: 'Assign Role'),
                  leaf('settings.users.edit_role', customTitle: 'Edit Role'),
                  leaf('settings.users.toggle_role', customTitle: 'Active/Deactive User Role'),
                  leaf('settings.users.delete_role', customTitle: 'Delete Role', sensitive: true),
                ],
              ),
              branch(
                'set_audit_branch',
                'Audit Trail & Recycle Bin',
                children: [
                  leaf('system.audit.view', customTitle: 'View Activity History & Audit Trail'),
                  leaf('system.audit.export', customTitle: 'Export Activity History (CSV)'),
                  leaf('system.recycle_bin.view', customTitle: 'View Safe Recycle Bin'),
                  leaf('system.recycle_bin.restore', customTitle: 'Restore Deleted Records from Recycle Bin', sensitive: true),
                  leaf('system.recycle_bin.reverse', customTitle: 'Create Compensating Reversals for Transactions / Invoices / Stock', sensitive: true),
                  leaf('system.recycle_bin.purge', customTitle: 'Permanently Purge Recycle Bin Snapshots (SuperAdmin Only)', sensitive: true),
                ],
              ),
              branch(
                'set_switch_company_branch',
                'Switch Company',
                children: [
                  leaf('settings.companies.switch', customTitle: 'Switch Company'),
                ],
              ),
              branch(
                'set_format_appearance_branch',
                'Format & Appearance',
                children: [
                  leaf('settings.preferences.view', customTitle: 'View Data, Currency, Font, Colour & Theme Settings'),
                  leaf('settings.preferences.manage', customTitle: 'Edit Data & Currency Format, Font, Colour, Layout & Dark/Light Mode'),
                  branch(
                    'set_round_off_settings_branch',
                    'Round-Off Settings',
                    children: [
                      leaf('settings.round_off.view', customTitle: 'View Round-Off Settings (Conversion Rate, Payroll, Purchases, Sales)'),
                      leaf('settings.round_off.manage', customTitle: 'Configure Round-Off Mode, Precision & Method', sensitive: true),
                    ],
                  ),
                  leaf('settings.global_preferences.manage', customTitle: 'Enforce Global Format & Appearance (System SuperAdmin Only)', sensitive: true),
                ],
              ),
              branch(
                'set_notif_config_branch',
                'Notification Configuration',
                children: [
                  leaf('settings.notification_config.view', customTitle: 'View Notification Action Configuration'),
                  leaf('settings.notification_config.manage', customTitle: 'Enable / Disable Module & Action Notifications'),
                ],
              ),
              branch(
                'set_display_prefs_branch',
                'Display Prefs',
                children: [
                  leaf('settings.display.view', customTitle: 'View Display Preferences'),
                  leaf('settings.display.edit', customTitle: 'Update Default Inventory Unit'),
                ],
              ),
              branch(
                'set_notifications_branch',
                'Notification Providers',
                children: [
                  leaf('system.notifications.providers.view', customTitle: 'View Notification Providers'),
                  leaf('system.notifications.providers.manage', customTitle: 'Add Notification Provider', key: 'notif_add'),
                  leaf('system.notifications.providers.edit', customTitle: 'Edit Notification Provider'),
                  leaf('system.notifications.providers.status', customTitle: 'Active and Deactive Notification Provider'),
                  leaf('system.notifications.providers.delete', customTitle: 'Delete Notification Provider', sensitive: true),
                  leaf('system.notifications.recovery.manage', customTitle: 'Test Provider Channel'),
                ],
              ),
              branch(
                'set_cloud_sync_branch',
                'Cloud Database, Backups & Sync',
                children: [
                  leaf('database.status.view', customTitle: 'View Cloud Database Status'),
                  leaf('sync.status.view', customTitle: 'Test Connection'),
                  leaf('database.provision', customTitle: 'Update Server Base URL', sensitive: true),
                  leaf('sync.manage', customTitle: 'Sync All Data'),
                  leaf('system.database.backup', customTitle: 'Create Database Snapshot Backup', sensitive: true),
                  leaf('system.database.restore', customTitle: 'Restore Database Snapshot', sensitive: true),
                ],
              ),
            ],
          ),
          branch(
            'set_asset_config_branch',
            'Asset Configuration',
            children: [
              branch(
                'set_asset_categories_branch',
                'Asset Categories (Fields & Document Expiry)',
                children: [
                  leaf('assets.config.view', customTitle: 'View Asset Categories'),
                  leaf('assets.config.create', customTitle: 'Add Asset Category (with Date & Document Expiry Options)'),
                  leaf('assets.config.manage', customTitle: 'Edit Asset Category (Fields, Documents & Expiry Rules)'),
                  leaf('assets.config.picture', customTitle: 'Configure Asset Picture Field in Asset Categories'),
                  leaf('assets.config.status', customTitle: 'Active and Deactive Asset Category'),
                  leaf('assets.config.delete', customTitle: 'Delete Asset Category', sensitive: true),
                ],
              ),
              branch(
                'set_field_lookup_branch',
                'Field Lookup (Default Core & Custom Date Expiry)',
                children: [
                  leaf('assets.lookup.view', customTitle: 'View Field Lookups (Core & Suggestion)'),
                  leaf('assets.lookup.create', customTitle: 'Add Custom / Core Field (with Expiry Date Option)'),
                  leaf('assets.lookup.edit', customTitle: 'Edit Custom / Core Field (with Expiry Date Option)'),
                  leaf('assets.lookup.status', customTitle: 'Active and Deactive Custom Field'),
                ],
              ),
            ],
          ),
          branch(
            'set_product_branch',
            'Product & Master Lookups',
            children: [
              branch(
                'set_master_lookups_branch',
                'Master Lookups & Sub-Types',
                children: [
                  leaf('settings.lookups.view', customTitle: 'View Master Lookups, Product Types, Sub-Types & Units'),
                  leaf('settings.lookups.manage', customTitle: 'Add / Edit Master Lookups, Product Sub-Types & Ratios'),
                ],
              ),
              branch(
                'set_product_types_branch',
                'Product Types & Sub-Types',
                children: [
                  leaf('lookup.product_type.view', customTitle: 'View Product Types & Sub-Types'),
                  leaf('lookup.product_type.create', customTitle: 'Add Product Type & Sub-Type'),
                  leaf('lookup.product_type.edit', customTitle: 'Edit Product Type & Sub-Type'),
                  leaf('lookup.product_type.delete', customTitle: 'Delete Product Type & Sub-Type', sensitive: true),
                ],
              ),
              branch(
                'set_products_list_branch',
                'Products (Auto Convert ON/OFF)',
                children: [
                  leaf('inventory.items.view', customTitle: 'View Products List'),
                  leaf('inventory.items.create', customTitle: 'Add Product'),
                  leaf('inventory.items.manage', customTitle: 'Add / Edit Products, Auto Convert & Units'),
                  leaf('inventory.items.delete', customTitle: 'Delete Product', sensitive: true),
                ],
              ),
              branch(
                'set_prod_ratios_branch',
                'Production Ratios',
                children: [
                  leaf('production.ratios.view', customTitle: 'View Production Ratios'),
                  leaf('production.ratios.create', customTitle: 'Add Production Ratio'),
                  leaf('production.ratios.edit', customTitle: 'Edit Production Ratio'),
                  leaf('production.ratios.delete', customTitle: 'Delete Production Ratio', sensitive: true),
                ],
              ),
              branch(
                'set_uom_branch',
                'Units of Measurement',
                children: [
                  leaf('lookup.unit_of_measurement.view', customTitle: 'View Units of Measurement'),
                  leaf('lookup.unit_of_measurement.create', customTitle: 'Add Unit of Measurement'),
                  leaf('lookup.unit_of_measurement.edit', customTitle: 'Edit Unit of Measurement'),
                  leaf('lookup.unit_of_measurement.status', customTitle: 'Active and Deactive Unit of Measurement'),
                  leaf('lookup.unit_of_measurement.delete', customTitle: 'Delete Unit of Measurement', sensitive: true),
                ],
              ),
            ],
          ),
          branch(
            'set_contacts_parties_branch',
            'Party Management',
            children: [
              branch(
                'set_other_parties_branch',
                'Other Parties',
                children: [
                  leaf('parties.other.view', customTitle: 'View Other Parties'),
                  leaf('parties.other.create', customTitle: 'Add Other Party'),
                  leaf('parties.other.edit', customTitle: 'Edit Other Party'),
                  leaf('parties.other.delete', customTitle: 'Delete Other Party', sensitive: true),
                ],
              ),
              branch(
                'set_cust_groups_branch',
                'Customer Groups',
                children: [
                  leaf('lookup.customer_group.view', customTitle: 'View Customer Groups'),
                  leaf('lookup.customer_group.create', customTitle: 'Add Customer Group'),
                  leaf('lookup.customer_group.edit', customTitle: 'Edit Customer Group'),
                  leaf('lookup.customer_group.status', customTitle: 'Active and Deactive Customer Group'),
                  leaf('lookup.customer_group.delete', customTitle: 'Delete Customer Group', sensitive: true),
                ],
              ),
              branch(
                'set_vend_groups_branch',
                'Vendor Groups',
                children: [
                  leaf('lookup.vendor_group.view', customTitle: 'View Vendor Groups'),
                  leaf('lookup.vendor_group.create', customTitle: 'Add Vendor Group'),
                  leaf('lookup.vendor_group.edit', customTitle: 'Edit Vendor Group'),
                  leaf('lookup.vendor_group.status', customTitle: 'Active and Deactive Vendor Group'),
                  leaf('lookup.vendor_group.delete', customTitle: 'Delete Vendor Group', sensitive: true),
                ],
              ),
            ],
          ),
          branch(
            'set_finance_branch',
            'Finance',
            children: [
              branch(
                'set_pay_accounts_branch',
                'Payment Accounts',
                children: [
                  leaf('ledger.accounts.view',
                      customTitle: 'View Payment Accounts',
                      customSubtitle: 'View Payment Accounts & balances (also controls Daily Ledger → View Payment Account)'),
                  leaf('ledger.accounts.create', customTitle: 'Add Payment Account'),
                  leaf('ledger.accounts.manage', customTitle: 'Edit Payment Account'),
                  leaf('ledger.accounts.set_default', customTitle: 'Set Default Payment Account'),
                  leaf('ledger.accounts.delete', customTitle: 'Delete Payment Account', sensitive: true),
                ],
              ),
              branch(
                'set_pay_acc_types_branch',
                'Payment Account Types',
                children: [
                  leaf('lookup.payment_account_type.view', customTitle: 'View Payment Account Types'),
                  leaf('lookup.payment_account_type.create', customTitle: 'Add Payment Account Type'),
                  leaf('lookup.payment_account_type.edit', customTitle: 'Edit Payment Account Type'),
                  leaf('lookup.payment_account_type.status', customTitle: 'Active and Deactive Payment Account Type'),
                  leaf('lookup.payment_account_type.delete', customTitle: 'Delete Payment Account Type', sensitive: true),
                ],
              ),
              branch(
                'set_pay_modes_branch',
                'Payment Modes',
                children: [
                  leaf('lookup.payment_mode.view', customTitle: 'View Payment Modes'),
                  leaf('lookup.payment_mode.create', customTitle: 'Add Payment Mode'),
                  leaf('lookup.payment_mode.edit', customTitle: 'Edit Payment Mode'),
                  leaf('lookup.payment_mode.status', customTitle: 'Active and Deactive Payment Mode'),
                  leaf('lookup.payment_mode.delete', customTitle: 'Delete Payment Mode', sensitive: true),
                ],
              ),
            ],
          ),
          branch(
            'set_daily_ledger_branch',
            'Daily Ledger',
            children: [
              branch(
                'set_general_transactions_branch',
                'General Transactions',
                children: [
                  branch(
                    'set_gen_expense_cat_branch',
                    'Expense Categories',
                    children: [
                      leaf('lookup.general_expense_category.view', customTitle: 'View General Expense Categories'),
                      leaf('lookup.general_expense_category.create', customTitle: 'Add General Expense Category'),
                      leaf('lookup.general_expense_category.edit', customTitle: 'Edit General Expense Category'),
                      leaf('lookup.general_expense_category.status', customTitle: 'Active and Deactive General Expense Category'),
                      leaf('lookup.general_expense_category.delete', customTitle: 'Delete General Expense Category', sensitive: true),
                    ],
                  ),
                  branch(
                    'set_gen_income_cat_branch',
                    'Income Categories',
                    children: [
                      leaf('lookup.general_income_category.view', customTitle: 'View General Income Categories'),
                      leaf('lookup.general_income_category.create', customTitle: 'Add General Income Category'),
                      leaf('lookup.general_income_category.edit', customTitle: 'Edit General Income Category'),
                      leaf('lookup.general_income_category.status', customTitle: 'Active and Deactive General Income Category'),
                      leaf('lookup.general_income_category.delete', customTitle: 'Delete General Income Category', sensitive: true),
                    ],
                  ),
                ],
              ),
            ],
          ),
          branch(
            'set_hr_payroll_branch',
            'HR & Payroll',
            children: [
              branch(
                'set_designations_branch',
                'Designations',
                children: [
                  leaf('lookup.designation.view', customTitle: 'View Designations'),
                  leaf('lookup.designation.create', customTitle: 'Add Designation'),
                  leaf('lookup.designation.edit', customTitle: 'Edit Designation'),
                  leaf('lookup.designation.delete', customTitle: 'Delete Designation', sensitive: true),
                ],
              ),
              branch(
                'set_employee_types_branch',
                'Employee Types',
                children: [
                  leaf('lookup.employee_type.view', customTitle: 'View Employee Types & Collapsible Groups'),
                  leaf('lookup.employee_type.create', customTitle: 'Add Employee Type (+ Add Employee Type Navigation)'),
                  leaf('lookup.employee_type.edit', customTitle: 'Edit Employee Type'),
                  leaf('lookup.employee_type.status', customTitle: 'Active and Deactive Employee Type'),
                ],
              ),
              branch(
                'set_wage_types_branch',
                'Wage Types',
                children: [
                  leaf('lookup.wage_type.view', customTitle: 'View Wage Types'),
                  leaf('lookup.wage_type.create', customTitle: 'Add Wage Type'),
                  leaf('lookup.wage_type.edit', customTitle: 'Edit Wage Type'),
                  leaf('lookup.wage_type.status', customTitle: 'Active and Deactive Wage Type'),
                  leaf('lookup.wage_type.delete', customTitle: 'Delete Wage Type', sensitive: true),
                ],
              ),
              branch(
                'set_job_types_branch',
                'Job Work Types',
                children: [
                  leaf('lookup.job_type.view', customTitle: 'View Job Work Types'),
                  leaf('lookup.job_type.create', customTitle: 'Add Job Work Type'),
                  leaf('lookup.job_type.edit', customTitle: 'Edit Job Work Type'),
                  leaf('lookup.job_type.status', customTitle: 'Active and Deactive Job Work Type'),
                  leaf('lookup.job_type.delete', customTitle: 'Delete Job Work Type', sensitive: true),
                ],
              ),
            ],
          ),
        ],
      ),
    ];

    // Helper: Find branch recursively by predicate
    PermissionTreeNode? findBranch(List<PermissionTreeNode> nodes, bool Function(PermissionTreeNode) predicate) {
      for (final n in nodes) {
        if (predicate(n)) return n;
        final found = findBranch(n.children, predicate);
        if (found != null) return found;
      }
      return null;
    }

    // Dynamic Catch-All: Collect any unmapped permissions from _allPermissions
    // and intelligently merge into matching canonical sections or add new branches
    final unmappedByModuleScreen = <String, Map<String, List<Map<String, dynamic>>>>{};
    for (final p in _allPermissions) {
      final pid = p['id'] as int?;
      if (pid != null && !usedPermissionIds.contains(pid)) {
        final mod = (p['module'] ?? 'general').toString().toLowerCase();
        // Billing & Operations (purchases, sales, production) hierarchy is explicitly defined above.
        if (mod == 'purchases' || mod == 'sales' || mod == 'production') {
          continue;
        }
        final screen = (p['screen'] ?? p['page_name'] ?? 'General').toString();
        unmappedByModuleScreen.putIfAbsent(mod, () => <String, List<Map<String, dynamic>>>{});
        unmappedByModuleScreen[mod]!.putIfAbsent(screen, () => <Map<String, dynamic>>[]);
        unmappedByModuleScreen[mod]![screen]!.add(p);
      }
    }

    // Helper map of module roots in rawTree
    final rootMap = <String, PermissionTreeNode>{
      for (final r in rawTree) r.key: r,
    };

    unmappedByModuleScreen.forEach((mod, screenMap) {
      String rootKey = 'mod_$mod';
      if (mod == 'settings' || mod == 'config' || mod == 'system' || mod == 'company' || mod == 'roles' || mod == 'users' || mod == 'audit' || mod == 'database' || mod == 'sync' || mod == 'documents' || mod == 'organisation' || mod == 'permissions' || mod == 'notifications') {
        rootKey = 'mod_settings';
      } else if (mod == 'purchases' || mod == 'sales' || mod == 'production') {
        rootKey = 'mod_billing';
      } else if (mod == 'hr' || mod == 'payroll') {
        rootKey = 'mod_hr';
      }

      PermissionTreeNode? targetRoot = rootMap[rootKey];
      if (targetRoot == null) {
        targetRoot = branch(
          rootKey,
          mod.toUpperCase(),
          icon: Icons.extension_outlined,
          color: Colors.blueGrey,
          children: [],
        );
        rawTree.add(targetRoot);
        rootMap[rootKey] = targetRoot;
      }

      screenMap.forEach((screenName, pList) {
        final leaves = <PermissionTreeNode>[];
        for (final p in pList) {
          final id = p['id'] as int;
          if (usedPermissionIds.contains(id)) continue;
          usedPermissionIds.add(id);
          final code = (p['permission_code'] ?? 'perm_${p['id']}').toString();
          leaves.add(PermissionTreeNode(
            key: code,
            title: p['name'] ?? code,
            subtitle: p['description'],
            permissionCode: code,
            permissionId: id,
            riskLevel: _deriveRiskLevel(p),
          ));
        }
        if (leaves.isEmpty) return;

        final normScreen = screenName.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

        // Check if an existing branch in targetRoot already matches this screen/topic
        PermissionTreeNode? existingBranch = findBranch(targetRoot!.children, (b) {
          final normTitle = b.title.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
          final normKey = b.key.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
          return normTitle == normScreen ||
              normKey.contains(normScreen) ||
              (normScreen.length > 4 && normTitle.contains(normScreen)) ||
              (normTitle.length > 4 && normScreen.contains(normTitle));
        });

        if (existingBranch != null) {
          existingBranch.children.addAll(leaves);
        } else {
          final branchKey = '${rootKey}_${screenName.toLowerCase().replaceAll(' ', '_')}_branch';
          targetRoot.children.add(
            branch(branchKey, screenName, children: leaves),
          );
        }
      });
    });

    // Dynamic Scope & Delegation Pruning
    final cp = Provider.of<CompanyProvider>(context, listen: false);
    final isSuper = cp.isSuperAdmin || cp.isSystemLevelScope || cp.isGlobalAdmin;
    final isCompanyLevel = !isSuper && !cp.isOrgAdmin && cp.currentCompanyId != null;
    final availableIds = _allPermissions.map<int>((p) => p['id'] as int).toSet();

    final systemOnlyBranches = {'set_orgs_branch', 'set_cloud_sync_branch', 'set_system_health_branch', 'set_notifications_branch'};
    final systemOnlyCodes = {
      'permissions.manage',
      'permissions.view',
      'database.provision',
      'database.status.view',
      'company.database.provision',
      'sync.manage',
      'sync.status.view',
      'system.database.backup',
      'system.database.restore',
      'company.migration.status.view',
      'settings.global_preferences.manage',
      'system.notifications.providers.view',
      'system.notifications.providers.manage',
      'system.notifications.providers.edit',
      'system.notifications.providers.status',
      'system.notifications.providers.delete',
      'system.notifications.recovery.manage',
    };

    List<PermissionTreeNode> pruneTree(List<PermissionTreeNode> nodes) {
      final pruned = <PermissionTreeNode>[];
      for (final n in nodes) {
        if (!isSuper) {
          if (systemOnlyBranches.contains(n.key)) continue;
          if (n.permissionCode != null && systemOnlyCodes.contains(n.permissionCode)) continue;
        }
        if (isCompanyLevel || !cp.isOrgAdmin) {
          if (n.key == 'set_orgs_branch') continue;
        }

        if (n.children.isEmpty) {
          // Leaf node: keep ONLY if authorized in availableIds (caller possesses and can delegate)
          if (n.permissionId != null && (isSuper || availableIds.contains(n.permissionId))) {
            final p = permsById[n.permissionId];
            final pScope = (p?['scope'] ?? '').toString().toLowerCase();

            // Organization-level user: omit System-level only permissions
            if (!isSuper && (pScope == 'system' || (n.permissionCode != null && systemOnlyCodes.contains(n.permissionCode)))) {
              continue;
            }

            // Company-level user: omit System-level and Organization-level administrative permissions
            if ((isCompanyLevel || !cp.isOrgAdmin) && (pScope == 'organisation' || pScope == 'organization')) {
              continue;
            }

            pruned.add(n);
          }
        } else {
          // Branch node: prune children recursively
          final validChildren = pruneTree(n.children);
          // If a section or subsection has no authorized child permissions remaining, hide it completely!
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
    final cp = Provider.of<CompanyProvider>(context, listen: false);
    final isSuper = cp.isSuperAdmin || cp.isSystemLevelScope || cp.isGlobalAdmin;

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
            Flexible(
              child: Text(
                'Load Preset Template',
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Theme.of(context).primaryColor),
              ),
            ),
            const Icon(Icons.arrow_drop_down, size: 18),
          ],
        ),
      ),
      onSelected: (preset) => _applyRolePreset(preset),
      itemBuilder: (ctx) => [
        if (isSuper)
          const PopupMenuItem(
            value: 'super_admin',
            child: Text('System Level: SuperAdmin (All permissions)'),
          ),
        if (isSuper || !cp.isCompanyLevelUser)
          const PopupMenuItem(
            value: 'ceo',
            child: Text('Organisation Level: CEO / OrgAdmin'),
          ),
        const PopupMenuItem(
          value: 'admin',
          child: Text('Company Level: Company Admin'),
        ),
        const PopupMenuItem(
          value: 'manager',
          child: Text('Company Level: Operations Manager'),
        ),
        const PopupMenuItem(
          value: 'accountant',
          child: Text('Company Level: Accountant / Treasury'),
        ),
        const PopupMenuItem(
          value: 'read_only',
          child: Text('Read Only: Auditor / Read Only Profile'),
        ),
        const PopupMenuItem(
          value: 'supervisor',
          child: Text('Operational: Plant Supervisor'),
        ),
        const PopupMenuItem(
          value: 'worker',
          child: Text('Operational: Job Work Logger'),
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
                        'Unsaved modifications: $modifiedCount capability toggle(s) changed for ${_isUserModeActive ? (_selectedUser?['name'] ?? _selectedUser?['username'] ?? 'User') : (_selectedRole?['name'] ?? 'Role')}.',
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
                  'Unsaved modifications: $modifiedCount capability toggle(s) changed for ${_isUserModeActive ? (_selectedUser?['name'] ?? _selectedUser?['username'] ?? 'User') : (_selectedRole?['name'] ?? 'Role')}.',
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
    final cp = Provider.of<CompanyProvider>(context, listen: false);
    final isSuper = cp.hasSuperAdminAuthority || cp.isSystemLevelScope || cp.isGlobalAdmin;
    final effectiveUsers = _users.where((u) {
      if (u is! Map) return false;
      final roleStr = (u['role'] ?? '').toString().toLowerCase().replaceAll(' ', '');
      if (!isSuper && _isGlobalSuperUser(u)) {
        return false;
      }
      if (cp.isCompanyLevelUser && !isSuper && (roleStr.contains('org') || roleStr.contains('ceo'))) {
        return false;
      }
      return true;
    }).toList();

    // Auto-select company context & first eligible user so User Effective Capabilities populates immediately
    final validCompanyId = _companies.any((c) => _parseIntId(c['id']) == _effCompanyId)
        ? _effCompanyId
        : (cp.currentCompanyId != null && _companies.any((c) => _parseIntId(c['id']) == cp.currentCompanyId)
            ? cp.currentCompanyId
            : (_companies.isNotEmpty ? _parseIntId(_companies.first['id']) : null));
    if (validCompanyId != _effCompanyId && validCompanyId != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        setState(() => _effCompanyId = validCompanyId);
        if (_effUserId != null) _loadUserEffectiveReport();
      });
    }

    final validUserId = effectiveUsers.any((u) => _parseIntId(u['id']) == _effUserId)
        ? _effUserId
        : (effectiveUsers.isNotEmpty ? _parseIntId(effectiveUsers.first['id']) : null);
    if (validUserId != _effUserId && validUserId != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        setState(() => _effUserId = validUserId);
        _loadUserEffectiveReport();
      });
    }

    final q = _effUserSearchQuery.trim().toLowerCase();
    final filteredEligibleUsers = q.isEmpty
        ? effectiveUsers
        : effectiveUsers.where((u) {
            final fullName = (u['name'] ?? '').toString().toLowerCase();
            final uname = (u['username'] ?? '').toString().toLowerCase();
            final matchedRole = (_findRoleForUser(u)?['name'] ?? u['role'] ?? '').toString().toLowerCase();
            return fullName.contains(q) || uname.contains(q) || matchedRole.contains(q);
          }).toList();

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
                  Row(
                    children: [
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Eligible Users & Assigned Roles',
                              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                            ),
                            SizedBox(height: 4),
                            Text(
                              'Select any eligible user below to inspect their resolved roles and understandable business capabilities for a company.',
                              style: TextStyle(fontSize: 12.5, color: Colors.black54),
                            ),
                          ],
                        ),
                      ),
                      Chip(
                        label: Text('${effectiveUsers.length} Eligible Users', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                        backgroundColor: Colors.teal.shade50,
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  LayoutBuilder(builder: (context, box) {
                    final isNarrow = box.maxWidth < 680;
                    final userDropdown = AppStandardDropdown<int>(
                      value: effectiveUsers.any((u) => _parseIntId(u['id']) == validUserId) ? validUserId : null,
                      items: effectiveUsers.map((u) => _parseIntId(u['id']) ?? 0).toList(),
                      labelText: 'Selected User',
                      hintText: 'Select User',
                      itemLabel: (uid) {
                        final u = effectiveUsers.firstWhere(
                          (e) => (_parseIntId(e['id']) ?? 0) == uid,
                          orElse: () => <String, dynamic>{},
                        );
                        final fullName = (u['name'] ?? '').toString().trim();
                        final uname = (u['username'] ?? 'User $uid').toString();
                        final matchedRole = _findRoleForUser(u);
                        final role = (matchedRole?['name'] ?? u['role'] ?? 'Unassigned').toString();
                        return fullName.isNotEmpty && fullName != uname
                            ? '$fullName (@$uname) — $role'
                            : '$uname — $role';
                      },
                      onChanged: (v) {
                        setState(() => _effUserId = v);
                        _loadUserEffectiveReport();
                      },
                    );
                    final companyDropdown = AppStandardDropdown<int>(
                      value: _companies.any((c) => _parseIntId(c['id']) == validCompanyId) ? validCompanyId : null,
                      items: _companies.map((c) => _parseIntId(c['id']) ?? 0).toList(),
                      labelText: 'Company Context',
                      hintText: 'Select Company',
                      itemLabel: (cid) {
                        final c = _companies.firstWhere(
                          (e) => (_parseIntId(e['id']) ?? 0) == cid,
                          orElse: () => <String, dynamic>{},
                        );
                        return (c['name'] ?? 'Company $cid').toString();
                      },
                      onChanged: (v) {
                        setState(() => _effCompanyId = v);
                        _loadUserEffectiveReport();
                      },
                    );
                    final searchField = TextField(
                      decoration: InputDecoration(
                        hintText: 'Filter eligible users or roles...',
                        prefixIcon: const Icon(Icons.search, size: 18),
                        isDense: true,
                        border: const OutlineInputBorder(),
                        suffixIcon: _effUserSearchQuery.isNotEmpty
                            ? IconButton(
                                icon: const Icon(Icons.clear, size: 16),
                                onPressed: () => setState(() => _effUserSearchQuery = ''),
                              )
                            : null,
                      ),
                      onChanged: (v) => setState(() => _effUserSearchQuery = v),
                    );
                    if (isNarrow) {
                      return Column(
                        children: [
                          userDropdown,
                          const SizedBox(height: 10),
                          companyDropdown,
                          const SizedBox(height: 10),
                          searchField,
                        ],
                      );
                    }
                    return Row(
                      children: [
                        Expanded(flex: 3, child: userDropdown),
                        const SizedBox(width: 10),
                        Expanded(flex: 2, child: companyDropdown),
                        const SizedBox(width: 10),
                        Expanded(flex: 2, child: searchField),
                      ],
                    );
                  }),
                  if (filteredEligibleUsers.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    SizedBox(
                      height: 68,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: filteredEligibleUsers.length,
                        separatorBuilder: (_, __) => const SizedBox(width: 8),
                        itemBuilder: (context, idx) {
                          final u = filteredEligibleUsers[idx];
                          final uid = _parseIntId(u['id']) ?? 0;
                          final fullName = (u['name'] ?? '').toString().trim();
                          final uname = (u['username'] ?? '').toString();
                          final display = fullName.isNotEmpty ? fullName : uname;
                          final matchedRole = _findRoleForUser(u);
                          final roleLabel = (matchedRole?['name'] ?? u['role'] ?? 'Unassigned').toString();
                          final isSelected = uid == validUserId;
                          return InkWell(
                            onTap: () {
                              setState(() => _effUserId = uid);
                              _loadUserEffectiveReport();
                            },
                            borderRadius: BorderRadius.circular(10),
                            child: Container(
                              width: 210,
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                              decoration: BoxDecoration(
                                color: isSelected ? Colors.teal.shade50 : Colors.grey.shade50,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: isSelected ? Colors.teal : Colors.grey.shade300,
                                  width: isSelected ? 1.5 : 1,
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text(
                                    display,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.bold,
                                      color: isSelected ? Colors.teal.shade900 : Colors.black87,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    'Role: $roleLabel',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 11.5, color: Colors.grey.shade700),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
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
                child: Text('Select an eligible user above to preview their effective capabilities.'),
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
    final roleName = (data['assigned_role_name'] ?? data['role_name'] ?? 'None').toString();
    final scope = (data['role_scope'] ?? 'company').toString();
    final displayName = (data['name']?.toString().trim().isNotEmpty == true)
        ? data['name'].toString().trim()
        : (data['username']?.toString() ?? 'User');
    final isSuper = data['is_system_admin'] == true;
    final isReadOnly = data['is_read_only'] == true;
    final assignedRoles = (data['assigned_roles'] as List?)?.whereType<Map>().toList() ?? [];

    // Prefer structured human-readable capabilities from backend, falling back to local permission registry
    final Map<String, Map<String, dynamic>> localPermByCode = {
      for (final p in _allPermissions)
        if ((p['permission_code'] ?? '').toString().isNotEmpty)
          p['permission_code'].toString(): p,
    };
    final rawCaps = (data['capabilities'] as List?)?.whereType<Map>().toList() ?? [];
    final List<Map<String, dynamic>> caps = rawCaps.isNotEmpty
        ? rawCaps.map((c) => Map<String, dynamic>.from(c)).toList()
        : permissions.map((code) {
            final local = localPermByCode[code];
            if (local != null) {
              return {
                'code': code,
                'name': local['name'] ?? code,
                'module': local['module'] ?? 'General',
                'screen': local['screen'] ?? 'General',
                'action': local['action'] ?? 'access',
                'description': local['description'] ?? '',
              };
            }
            final parts = code.split(':');
            final modPart = parts.first.replaceAll('_', ' ').replaceAll('.', ' / ');
            final actPart = parts.length > 1 ? parts[1].replaceAll('_', ' ') : 'access';
            return {
              'code': code,
              'name': '${actPart[0].toUpperCase()}${actPart.substring(1)} $modPart',
              'module': modPart,
              'screen': modPart,
              'action': actPart,
              'description': 'Authorized to $actPart in $modPart.',
            };
          }).toList();

    final Map<String, List<Map<String, dynamic>>> groupedCaps = {};
    for (final cap in caps) {
      final rawMod = (cap['module'] ?? 'General').toString().trim();
      final modTitle = rawMod.isEmpty
          ? 'General'
          : rawMod.split(RegExp(r'[\s_]+')).map((w) => w.isEmpty ? '' : '${w[0].toUpperCase()}${w.substring(1)}').join(' ');
      groupedCaps.putIfAbsent(modTitle, () => []).add(cap);
    }
    final sortedModules = groupedCaps.keys.toList()..sort();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Card(
          color: Colors.blue.shade50,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.shield, color: Colors.blue.shade800, size: 34),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '$displayName — Primary Role: $roleName (${scope.toUpperCase()})',
                            style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.bold, color: Colors.blue.shade900),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Granted Business Capabilities: ${caps.length}${isSuper ? ' (System SuperAdmin - Full Access)' : ''}',
                            style: TextStyle(fontSize: 13, color: Colors.blue.shade800),
                          ),
                          if (isReadOnly)
                            const Padding(
                              padding: EdgeInsets.only(top: 4),
                              child: Text(
                                'Read-Only Access: Modifications are restricted across modules.',
                                style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.orange),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
                if (assignedRoles.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: assignedRoles.map((ar) {
                      final rName = (ar['role_name'] ?? 'Role').toString();
                      final cName = (ar['company_name'] ?? 'Global').toString();
                      return Chip(
                        avatar: const Icon(Icons.verified_user_outlined, size: 15, color: Colors.teal),
                        label: Text('$rName • $cName', style: const TextStyle(fontSize: 12)),
                        backgroundColor: Colors.white,
                      );
                    }).toList(),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            const Expanded(
              child: Text(
                'Granted Business Capabilities (Plain-Language Breakdown)',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15.5),
              ),
            ),
            TextButton.icon(
              icon: Icon(_showTechnicalPermCodes ? Icons.visibility_off : Icons.code, size: 16),
              label: Text(_showTechnicalPermCodes ? 'Hide Codes' : 'Show Codes', style: const TextStyle(fontSize: 12)),
              onPressed: () => setState(() => _showTechnicalPermCodes = !_showTechnicalPermCodes),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (groupedCaps.isEmpty)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(20),
              child: Text('No explicit capabilities assigned for this user in the selected company.'),
            ),
          )
        else
          ...sortedModules.map((mod) {
            final list = groupedCaps[mod]!;
            return Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: ExpansionTile(
                initiallyExpanded: sortedModules.length <= 4,
                leading: const Icon(Icons.folder_shared_outlined, color: Colors.teal),
                title: Text(
                  '$mod (${list.length})',
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                ),
                childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                children: list.map((cap) {
                  final title = (cap['name'] ?? cap['screen'] ?? cap['code'] ?? '').toString();
                  final screen = (cap['screen'] ?? '').toString();
                  final action = (cap['action'] ?? '').toString();
                  final desc = (cap['description'] ?? '').toString();
                  final code = (cap['code'] ?? '').toString();
                  return ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.check_circle_outline, color: Colors.green, size: 18),
                    title: Text(title, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (desc.isNotEmpty)
                          Text(desc, style: TextStyle(fontSize: 12, color: Colors.grey.shade700)),
                        if (screen.isNotEmpty && screen != title)
                          Text('Area: $screen${action.isNotEmpty ? ' • Action: ${action.toUpperCase()}' : ''}',
                              style: TextStyle(fontSize: 11.5, color: Colors.teal.shade700)),
                        if (_showTechnicalPermCodes && code.isNotEmpty)
                          Text(code, style: const TextStyle(fontSize: 11, fontFamily: 'monospace', color: Colors.blueGrey)),
                      ],
                    ),
                  );
                }).toList(),
              ),
            );
          }),
      ],
    );
  }
}
