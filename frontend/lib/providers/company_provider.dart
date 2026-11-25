import 'package:flutter/material.dart';
import '../services/api_service.dart';
import '../services/governance_service.dart';

class CompanyProvider extends ChangeNotifier {
  int? currentCompanyId;
  String companyName = "Account Manager";
  String? currentCompanyCode;
  String? currentRole = "User";
  int? currentOrgId;
  String? currentOrgName;
  String? logoFilename;
  String? userProfilePic;

  int? currentUserId;
  String? currentUsername;
  String? userGlobalRole;
  bool isGlobalAdmin = false;

  final Set<String> _permissions = {};
  List<Map<String, dynamic>> availableCompanies = [];
  List<Map<String, dynamic>> availableOrganisations = [];
  bool isInitialized = false;

  // Authoritative Verification Access State (Section 7)
  bool _canAccessVerificationManagement = false;
  bool _canAccessGovernanceVerification = false;
  String _verificationAccessTier = 'none';
  List<String> _verificationAssignedSections = [];
  List<String> _verificationAssignedTables = [];

  bool get canAccessVerificationManagement {
    if (isSuperAdmin || isSystemLevelScope || isGlobalAdmin || (currentUsername != null && currentUsername!.toLowerCase() == 'admin')) {
      return true;
    }
    if (_canAccessVerificationManagement) return true;
    return hasPermission('system.verification', 'manage') ||
        hasPermission('system.verification.manage', 'manage') ||
        hasPermission('system', 'manage') ||
        hasPermission('settings', 'manage') ||
        _permissions.contains('system.verification.manage') ||
        _permissions.contains('system.verification:manage') ||
        _permissions.contains('system.verification') ||
        _permissions.contains('*') ||
        _permissions.contains('*:*');
  }

  bool get canAccessGovernanceVerification {
    if (isSuperAdmin || isSystemLevelScope || isGlobalAdmin || (currentUsername != null && currentUsername!.toLowerCase() == 'admin')) {
      return true;
    }
    if (_canAccessGovernanceVerification) return true;
    return hasPermission('governance.verification', 'view') ||
        hasPermission('governance.verification.view', 'view') ||
        hasPermission('governance.verification.action', 'verify') ||
        hasPermission('governance', 'view') ||
        _permissions.contains('governance.verification.view') ||
        _permissions.contains('governance.verification:view') ||
        _permissions.contains('governance.verification.action') ||
        _permissions.contains('governance.verification') ||
        _permissions.contains('governance') ||
        _permissions.contains('*') ||
        _permissions.contains('*:*');
  }
  String get verificationAccessTier => _verificationAccessTier;
  List<String> get verificationAssignedSections => List.unmodifiable(_verificationAssignedSections);
  List<String> get verificationAssignedTables => List.unmodifiable(_verificationAssignedTables);

  Set<String> get permissions => Set.unmodifiable(_permissions);

  /// Strictly true ONLY for system-level administrators in global mode.
  /// Tenant/business roles like 'Owner', 'OrgAdmin', 'CompanyAdmin' or scoped users are NOT system SuperAdmins.
  bool get isSuperAdmin {
    if (currentCompanyId != null && currentCompanyId! > 0) return false;
    if (isGlobalAdmin == true) return true;
    final uRole = (userGlobalRole ?? '').toLowerCase().replaceAll(' ', '').replaceAll('_', '');
    final cRole = (currentRole ?? '').toLowerCase().replaceAll(' ', '').replaceAll('_', '');
    if (uRole == 'superadmin' || cRole == 'superadmin') return true;
    return false;
  }

  bool get isSystemAdmin => isSystemLevelScope;

  /// True if the user is currently scoped to a company or holds a company-level role
  bool get isCompanyLevelUser {
    if (currentCompanyId != null && currentCompanyId! > 0) return true;
    final cRole = (currentRole ?? '').toLowerCase().replaceAll(' ', '');
    final uRole = (userGlobalRole ?? '').toLowerCase().replaceAll(' ', '');
    if (cRole.contains('company') || uRole.contains('company')) return true;
    if (currentCompanyId != null && (cRole == 'admin' || cRole == 'user' || cRole == 'manager' || cRole == 'accountant' || cRole == 'staff')) {
      return true;
    }
    return false;
  }

  /// True if the user is currently scoped to an organisation or holds an organisation-level role
  bool get isOrganisationLevelUser {
    if (isSuperAdmin) return true;
    if (isOrgAdmin) return true;
    if (currentOrgId != null && currentOrgId! > 0) return true;
    if (availableOrganisations.isNotEmpty && (currentCompanyId == null || availableCompanies.isEmpty)) return true;
    final cRole = (currentRole ?? '').toLowerCase().replaceAll(' ', '').replaceAll('_', '');
    final uRole = (userGlobalRole ?? '').toLowerCase().replaceAll(' ', '').replaceAll('_', '');
    if (cRole.contains('org') || uRole.contains('org') ||
        cRole == 'ceo' || uRole == 'ceo' ||
        cRole == 'owner' || uRole == 'owner' ||
        cRole.contains('director') || uRole.contains('director')) {
      return true;
    }
    return false;
  }

  /// Strictly true ONLY when user is an authorized System Level Administrator
  /// operating in global scope (NOT scoped to a specific company or organisation).
  bool get isSystemLevelScope {
    if (currentCompanyId != null && currentCompanyId! > 0) return false;
    if (currentOrgId != null && currentOrgId! > 0) return false;
    if (isCompanyLevelUser || isOrganisationLevelUser) return false;

    final uRole = (userGlobalRole ?? '').toLowerCase().replaceAll(' ', '');
    final cRole = (currentRole ?? '').toLowerCase().replaceAll(' ', '');
    if (cRole.contains('org') || cRole.contains('company') || uRole.contains('org') || uRole.contains('company')) {
      return false;
    }

    if (isGlobalAdmin == true && (uRole == 'superadmin' || cRole == 'superadmin' || uRole.isEmpty)) {
      return true;
    }
    if (uRole == 'superadmin') return true;

    return false;
  }

  bool get isOrgAdmin {
    if (isSuperAdmin) return true;
    final uRole = (userGlobalRole ?? '').toLowerCase().replaceAll(' ', '').replaceAll('_', '');
    final cRole = (currentRole ?? '').toLowerCase().replaceAll(' ', '').replaceAll('_', '');
    if (uRole.contains('org') || cRole.contains('org') ||
        uRole == 'admin' || cRole == 'admin' ||
        uRole == 'owner' || cRole == 'owner' ||
        uRole == 'ceo' || cRole == 'ceo' ||
        uRole.contains('director') || cRole.contains('director') ||
        uRole.contains('executive') || cRole.contains('executive')) {
      return true;
    }
    return false;
  }

  bool get isCompanyAdmin =>
      isSuperAdmin ||
      isOrgAdmin ||
      userGlobalRole == 'CompanyAdmin' ||
      currentRole == 'CompanyAdmin' ||
      currentRole == 'Admin' ||
      currentRole == 'Owner';

  bool get canAddCompany {
    if (isSuperAdmin || isOrgAdmin || isOrganisationLevelUser) return true;
    if (availableOrganisations.isNotEmpty) {
      final uRole = (userGlobalRole ?? '').toLowerCase().replaceAll(' ', '').replaceAll('_', '');
      final cRole = (currentRole ?? '').toLowerCase().replaceAll(' ', '').replaceAll('_', '');
      if (uRole.contains('admin') ||
          uRole.contains('owner') ||
          uRole.contains('org') ||
          uRole.contains('ceo') ||
          uRole.contains('manager') ||
          cRole.contains('admin') ||
          cRole.contains('org') ||
          cRole.contains('ceo')) {
        return true;
      }
    }
    return hasPermission('company', 'create') ||
        hasPermission('company', 'manage') ||
        hasPermission('settings.companies', 'create') ||
        hasPermission('settings.companies', 'manage') ||
        hasPermission('organisation', 'manage') ||
        hasPermission('settings.organisation', 'manage');
  }

  bool get canSwitchCompany => availableCompanies.length > 1;

  bool get isReadOnly {
    final r = (currentRole ?? userGlobalRole ?? '').toLowerCase().replaceAll('_', '').replaceAll(' ', '');
    return r == 'readonly' || r == 'viewer';
  }

  bool hasLookupPermission(String lookupCategory, String action) {
    if (isSuperAdmin) return true;
    final aLower = action.toLowerCase().trim();
    if (isReadOnly && aLower != 'read' && aLower != 'view') return false;
    final isReadQuery = (aLower == 'read' || aLower == 'view' || aLower == 'list');
    if (isReadQuery && (hasPermission('settings.lookups', 'view') || hasPermission('settings.lookups', 'manage') || hasPermission('lookup', 'view') || hasPermission('lookup', 'read'))) return true;
    if (!isReadQuery && (hasPermission('settings.lookups', 'manage') || hasPermission('lookup', 'manage'))) return true;
    final clean = lookupCategory.trim().toLowerCase().replaceAll(' ', '_').replaceAll('-', '_');
    final specificCode = 'lookup.$clean.$aLower';
    if (_permissions.contains(specificCode) || _permissions.contains(specificCode.replaceAll('.', ':'))) return true;
    if (_permissions.contains('lookup.$clean.*') || _permissions.contains('lookup.$clean:*')) return true;
    if (_permissions.contains('lookup.*') || _permissions.contains('lookup:*')) return true;
    if (_permissions.contains('lookup.general.$aLower') || _permissions.contains('lookup.general:$aLower')) return true;
    if (hasPermission('lookup.$clean', action)) return true;
    if (hasPermission('lookup', action)) return true;
    if (hasPermission('config', 'manage') || hasPermission('system', 'manage') || hasPermission('settings', 'manage')) return true;
    return false;
  }

  /// True if the user has permission to access the Settings & Config module or any of its subsections
  bool get canAccessSettings {
    if (isSuperAdmin) return true;
    if (isOrgAdmin || isOrganisationLevelUser) return true;
    if (hasPermission('settings.organisation', 'view') ||
        hasPermission('settings.organisation', 'manage') ||
        hasPermission('organisation', 'read') ||
        hasPermission('organisation', 'manage')) return true;
    if (isCompanyAdmin || canAddCompany ||
        hasPermission('settings.companies', 'view') ||
        hasPermission('settings.companies', 'manage') ||
        hasPermission('settings.companies', 'create') ||
        hasPermission('company', 'read') ||
        hasPermission('company', 'manage')) return true;
    if (hasPermission('settings.users', 'view') ||
        hasPermission('settings.users', 'create') ||
        hasPermission('settings.users', 'edit') ||
        hasPermission('settings.users', 'assign_role') ||
        hasPermission('settings.users', 'delete') ||
        hasPermission('users', 'read') ||
        hasPermission('users', 'manage')) return true;
    if (hasPermission('settings.roles', 'view') ||
        hasPermission('settings.roles', 'manage') ||
        hasPermission('roles', 'read') ||
        hasPermission('roles', 'manage')) return true;
    if (hasPermission('system.audit', 'view') ||
        hasPermission('system.audit', 'export') ||
        hasPermission('audit', 'read')) return true;
    if (hasPermission('settings.lookups', 'view') ||
        hasPermission('settings.lookups', 'manage') ||
        hasLookupPermission('all', 'view') ||
        hasPermission('lookup', 'read') ||
        hasPermission('lookup', 'view')) return true;
    if (hasPermission('assets.config', 'manage') ||
        hasPermission('assets', 'read') ||
        hasPermission('assets', 'manage')) return true;
    if (hasPermission('ledger.accounts', 'view') ||
        hasPermission('ledger.accounts', 'manage') ||
        hasPermission('ledger', 'read')) return true;
    if (hasPermission('inventory.items', 'manage') ||
        hasPermission('inventory', 'read')) return true;
    if (hasPermission('production.batches', 'manage') ||
        hasPermission('production', 'read')) return true;
    if (hasLookupPermission('Wage Type', 'view') ||
        hasPermission('hr.wage_based_pay', 'configure') ||
        hasPermission('hr.wages', 'read') ||
        hasPermission('hr.wages', 'configure')) return true;
    if (hasPermission('system.database', 'backup') ||
        hasPermission('system.database', 'restore')) return true;
    if (hasPermission('config', 'read') ||
        hasPermission('settings', 'read') ||
        hasModuleAccess('config') ||
        hasModuleAccess('settings')) return true;
    return false;
  }

  String get displayOrgName {
    if (isSuperAdmin) {
      return (currentOrgName != null && currentOrgName!.trim().isNotEmpty) ? currentOrgName! : 'Global';
    } else {
      if (currentOrgName != null && currentOrgName!.trim().isNotEmpty) return currentOrgName!;
      if (availableOrganisations.isNotEmpty) return availableOrganisations.first['name']?.toString() ?? 'Organization';
      return 'No Organization';
    }
  }

  String get displayCompanyName {
    if (isSuperAdmin) {
      return (currentCompanyId != null && companyName != 'Account Manager') ? companyName : 'Global';
    } else {
      return (currentCompanyId != null && companyName != 'Account Manager') ? companyName : 'No Company';
    }
  }

  void clear() {
    currentCompanyId = null;
    companyName = "Account Manager";
    currentCompanyCode = null;
    currentRole = "User";
    currentOrgId = null;
    currentOrgName = null;
    logoFilename = null;
    currentUserId = null;
    currentUsername = null;
    userGlobalRole = null;
    isGlobalAdmin = false;
    _permissions.clear();
    availableCompanies = [];
    availableOrganisations = [];
    isInitialized = false;
    notifyListeners();
  }

  bool hasPermission(String module, String action) {
    if (isSuperAdmin) return true;

    final mLower = module.toLowerCase().trim();
    final aLower = action.toLowerCase().trim();
    final isOrgModule = (mLower == 'organisation' || mLower == 'organization' || mLower == 'org');

    // Direct exact matches against permission set
    if (_permissions.contains(module) || _permissions.contains(mLower)) return true;
    if (_permissions.contains('$mLower.$aLower') || _permissions.contains('$mLower:$aLower')) return true;
    if (_permissions.contains('$module.$action') || _permissions.contains('$module:$action')) return true;

    // Wildcards are strictly restricted for organization module (only verified system SuperAdmin can bypass)
    if (!isOrgModule) {
      if (_permissions.contains('*') || _permissions.contains('*:*')) return true;
      if (_permissions.contains('$module.*') || _permissions.contains('$module:*')) return true;
      if (_permissions.contains('$module.$action') || _permissions.contains('$module:$action')) return true;
    }

    final isReadQuery = (aLower == 'read' || aLower == 'view' || aLower == 'list' || aLower == 'details_view');

    // Module aliases
    final moduleAliases = <String>{mLower};
    if (mLower == 'sales' || mLower == 'billing') {
      moduleAliases.addAll(['sales', 'billing']);
    } else if (mLower == 'hr' || mLower == 'payroll') {
      moduleAliases.addAll(['hr', 'payroll']);
    } else if (mLower == 'ledger' || mLower == 'accounts' || mLower == 'finance') {
      moduleAliases.addAll(['ledger', 'accounts', 'finance']);
    } else if (mLower == 'assets' || mLower == 'vehicles' || mLower == 'machines') {
      moduleAliases.addAll(['assets', 'vehicles', 'machines']);
    } else if (mLower == 'company' || mLower == 'companies') {
      moduleAliases.addAll(['company', 'companies', 'settings.companies', 'settings']);
    } else if (mLower == 'users' || mLower == 'user') {
      moduleAliases.addAll(['users', 'user', 'settings.users', 'settings']);
    } else if (mLower == 'roles' || mLower == 'role') {
      moduleAliases.addAll(['roles', 'role', 'settings.roles', 'settings']);
    } else if (mLower == 'config' || mLower == 'settings') {
      moduleAliases.addAll(['config', 'settings', 'settings.organisation', 'settings.companies', 'settings.users', 'settings.roles', 'settings.lookups', 'system']);
    } else if (mLower == 'lookups' || mLower == 'lookup' || mLower == 'settings.lookups') {
      moduleAliases.addAll(['lookups', 'lookup', 'settings.lookups', 'settings']);
    } else if (mLower == 'audit' || mLower == 'system.audit') {
      moduleAliases.addAll(['audit', 'system.audit', 'system']);
    } else if (mLower == 'governance' || mLower.startsWith('governance.')) {
      moduleAliases.addAll(['governance', 'governance.verification', 'governance.requests']);
    } else if (mLower == 'verification' || mLower.startsWith('system.verification')) {
      moduleAliases.addAll(['system.verification', 'verification']);
    } else if (isOrgModule) {
      moduleAliases.addAll(['organisation', 'organization', 'org', 'settings.organisation', 'settings.organization', 'settings']);
    }

    for (final p in _permissions) {
      final pLower = p.toLowerCase().trim();
      if (!isOrgModule && (pLower == '*:*' || pLower == '*')) return true;

      for (final mod in moduleAliases) {
        if (pLower == mod ||
            pLower == '$mod:$aLower' ||
            pLower == '$mod.$aLower' ||
            pLower == '$mod:*' ||
            pLower == '$mod.*') {
          return true;
        }

        // Interoperability between read, view, and list actions
        if (isReadQuery) {
          if (pLower == '$mod:view' ||
              pLower == '$mod.view' ||
              pLower == '$mod:read' ||
              pLower == '$mod.read' ||
              pLower == '$mod:list' ||
              pLower == '$mod.list' ||
              pLower == '$mod:details_view' ||
              pLower == '$mod.details_view') {
            return true;
          }
          // Match granular page-level permissions e.g. sales.invoices:read or settings.companies:view
          if (pLower.startsWith('$mod.') || pLower.startsWith('$mod:')) {
            if (pLower.endsWith(':read') ||
                pLower.endsWith('.read') ||
                pLower.endsWith(':view') ||
                pLower.endsWith('.view') ||
                pLower.endsWith(':list') ||
                pLower.endsWith('.list') ||
                pLower.endsWith(':details_view') ||
                pLower.endsWith('.details_view')) {
              return true;
            }
          }
        }

        // Interoperability between create and add actions
        if (aLower == 'create' || aLower == 'add') {
          if (pLower == '$mod:create' || pLower == '$mod.create' || pLower == '$mod:add' || pLower == '$mod.add') {
            return true;
          }
          if (pLower == '$mod:manage' || pLower == '$mod.manage') {
            // Multi-tenant provisioning (companies & organisation) requires explicit create permission
            if (!mod.contains('companies') && !mod.contains('organisation') && !mod.contains('organization')) {
              return true;
            }
          }
          if (pLower.startsWith('$mod.') || pLower.startsWith('$mod:')) {
            if (pLower.endsWith(':create') || pLower.endsWith('.create') || pLower.endsWith(':add') || pLower.endsWith('.add')) {
              return true;
            }
            if ((pLower.endsWith(':manage') || pLower.endsWith('.manage')) &&
                !mod.contains('companies') && !mod.contains('organisation') && !mod.contains('organization')) {
              return true;
            }
          }
        }

        // Interoperability for manage action
        if (aLower == 'manage' || aLower == 'configure') {
          if (pLower.startsWith('$mod.') || pLower.startsWith('$mod:')) {
            if (pLower.endsWith(':manage') || pLower.endsWith('.manage') || pLower.endsWith(':edit') || pLower.endsWith('.edit') || pLower.endsWith(':create') || pLower.endsWith('.create')) {
              return true;
            }
          }
        }
      }
    }
    return false;
  }

  bool hasModuleAccess(String module) {
    if (isSuperAdmin) return true;
    final mLower = module.toLowerCase().trim();
    final isOrgModule = (mLower == 'organisation' || mLower == 'organization' || mLower == 'org');

    if (!isOrgModule) {
      if (_permissions.contains('*') || _permissions.contains('*:*')) return true;
      if (_permissions.contains('$mLower.*') || _permissions.contains('$mLower:*')) return true;
    }

    final moduleAliases = <String>{mLower};
    if (mLower == 'sales' || mLower == 'billing') {
      moduleAliases.addAll(['sales', 'billing']);
    } else if (mLower == 'hr' || mLower == 'payroll') {
      moduleAliases.addAll(['hr', 'payroll']);
    } else if (mLower == 'ledger' || mLower == 'accounts' || mLower == 'finance') {
      moduleAliases.addAll(['ledger', 'accounts', 'finance']);
    } else if (mLower == 'assets' || mLower == 'vehicles' || mLower == 'machines') {
      moduleAliases.addAll(['assets', 'vehicles', 'machines']);
    } else if (isOrgModule) {
      moduleAliases.addAll(['organisation', 'organization', 'org']);
    } else if (mLower == 'config' || mLower == 'settings') {
      moduleAliases.addAll(['config', 'settings', 'settings.organisation', 'settings.companies', 'settings.users', 'settings.roles', 'settings.lookups', 'system']);
    }

    for (final p in _permissions) {
      final pLower = p.toLowerCase().trim();
      for (final mod in moduleAliases) {
        if (pLower.startsWith('$mod:') || pLower.startsWith('$mod.')) {
          return true;
        }
      }
    }
    return false;
  }

  String? getLogoUrl() {
    return logoFilename;
  }

  String? get profilePicUrl => userProfilePic;

  void updateProfilePic(String? newPicUrl) {
    userProfilePic = newPicUrl;
    notifyListeners();
  }

  Future<void> initFromPrefs(ApiService api) async {
    final info = await api.getActiveCompanyInfo();
    currentCompanyId = info['company_id'];
    companyName = currentCompanyId != null
        ? (info['company_name'] ?? "Account Manager")
        : "Account Manager";
    currentCompanyCode = info['company_code'];
    currentRole = info['company_role'] ?? "User";
    currentOrgId = info['organisation_id'];
    currentOrgName = info['organisation_name'];

    currentUsername = info['username']?.toString();
    if (currentUsername == null || currentUsername!.isEmpty) {
      currentUsername = await api.getSavedUsername();
    }
    final hasTenantScope = (currentCompanyId != null && currentCompanyId! > 0) || (currentOrgId != null && currentOrgId! > 0);
    isGlobalAdmin = !hasTenantScope && (info['is_global_admin'] == true);
    userGlobalRole = info['user_global_role']?.toString();
    userProfilePic = info['user_profile_pic']?.toString();
    if (info['id'] != null) {
      currentUserId = info['id'] is int ? info['id'] as int : int.tryParse(info['id'].toString());
    }

    _permissions.clear();
    final pList = info['permissions'];
    if (pList is List) {
      for (final p in pList) {
        if (p != null) {
          final pStr = p.toString();
          if (!isSuperAdmin && (pStr == '*' || pStr == '*:*')) {
            continue; // Ignore stale wildcard for non-superadmin
          }
          _permissions.add(pStr);
        }
      }
    }

    isInitialized = true;
    if (currentCompanyId != null) {
      await fetchCompanyInfo(api);
    }
    try {
      await refreshProfile(api);
    } catch (e) {
      debugPrint('[CompanyProvider] initFromPrefs refreshProfile fallback: $e');
    }
    notifyListeners();
  }

  void setAvailableEntities({
    List<dynamic>? orgs,
    List<dynamic>? companies,
    String? userRole,
    bool? isGlobalAdmin,
    String? username,
    String? profilePic,
    List<dynamic>? permissions,
    int? userId,
  }) {
    if (userId != null) {
      currentUserId = userId;
    }
    if (username != null) {
      currentUsername = username;
    }
    if (profilePic != null) {
      userProfilePic = profilePic;
    }
    if (orgs != null) {
      availableOrganisations =
          orgs.map((e) => Map<String, dynamic>.from(e as Map)).toList();
      if (availableOrganisations.isNotEmpty && (currentOrgId == null || currentOrgId! <= 0)) {
        final firstOrg = availableOrganisations.first;
        final rawId = firstOrg['id'] ?? firstOrg['organization_id'] ?? firstOrg['organisation_id'];
        currentOrgId = rawId is int ? rawId : int.tryParse(rawId?.toString() ?? '');
        currentOrgName = firstOrg['name']?.toString() ?? firstOrg['org_name']?.toString();
      }
    }
    if (permissions != null) {
      _permissions.clear();
    }
    if (companies != null) {
      availableCompanies =
          companies.map((e) => Map<String, dynamic>.from(e as Map)).toList();
      for (final c in availableCompanies) {
        final cPerms = c['permissions'];
        if (cPerms is List) {
          for (final p in cPerms) {
            if (p != null) {
              final pStr = p.toString().trim();
              if (pStr.startsWith('company.') || pStr.startsWith('company:') ||
                  pStr.startsWith('organisation.') || pStr.startsWith('organisation:') ||
                  pStr.startsWith('organization.') || pStr.startsWith('organization:')) {
                _permissions.add(pStr);
              }
            }
          }
        }
      }
    }
    if (permissions != null) {
      for (final p in permissions) {
        if (p != null) {
          final pStr = p.toString().trim();
          if (pStr.isNotEmpty) {
            _permissions.add(pStr);
          }
        }
      }
    }
    if (userRole != null) {
      userGlobalRole = userRole;
    }
    if (isGlobalAdmin != null) {
      this.isGlobalAdmin = isGlobalAdmin;
    }
    if ((userGlobalRole ?? '').toLowerCase() == 'superadmin') {
      this.isGlobalAdmin = true;
    }
    notifyListeners();
  }

  Future<void> setActiveCompany(
    ApiService api,
    Map<String, dynamic> comp,
  ) async {
    currentCompanyId = comp['id'] is int
        ? comp['id']
        : int.tryParse(comp['id']?.toString() ?? '1') ?? 1;
    companyName = comp['name']?.toString() ??
        comp['company_name']?.toString() ??
        "Account Manager";
    currentCompanyCode = comp['code']?.toString();
    currentRole = comp['role']?.toString() ?? 'User';
    final rawCompOrgId = comp['organization_id'] ?? comp['organisation_id'];
    if (rawCompOrgId != null) {
      currentOrgId = rawCompOrgId is int
          ? rawCompOrgId
          : int.tryParse(rawCompOrgId.toString());
    }
    final rawCompOrgName = comp['organization_name'] ?? comp['organisation_name'];
    if (rawCompOrgName != null && rawCompOrgName.toString().trim().isNotEmpty) {
      currentOrgName = rawCompOrgName.toString();
    }

    // Look up parent organisation name if not populated
    if (currentOrgId != null && (currentOrgName == null || currentOrgName!.trim().isEmpty)) {
      final matchedOrg = availableOrganisations.firstWhere(
        (o) => o['id'] == currentOrgId,
        orElse: () => {},
      );
      if (matchedOrg.isNotEmpty) {
        currentOrgName = matchedOrg['name']?.toString();
      }
    }

    final permsList = comp['permissions'];
    _permissions.clear();
    if (permsList is List && permsList.isNotEmpty) {
      for (final p in permsList) {
        if (p != null) {
          final pStr = p.toString();
          if (!isSuperAdmin && (pStr == '*' || pStr == '*:*')) {
            continue;
          }
          _permissions.add(pStr);
        }
      }
    }

    // Dynamic resolution fallback: If permissions are empty for non-superadmin, resolve directly
    if (_permissions.isEmpty && !isSuperAdmin && currentCompanyId != null) {
      try {
        final profile = await api.fetchUserProfile();
        final userId = profile?['id'] is int
            ? profile!['id'] as int
            : (int.tryParse(profile?['id']?.toString() ?? '1') ?? 1);
        final resolved = await api.fetchUserEffectivePermissions(
          currentCompanyId!,
          userId,
          currentRole ?? 'User',
        );
        for (final p in resolved) {
          if (p != '*' && p != '*:*') {
            _permissions.add(p);
          }
        }
      } catch (e) {
        debugPrint('[CompanyProvider] setActiveCompany dynamic resolution fallback error: $e');
      }
    }

    await api.setActiveCompany(
      id: currentCompanyId!,
      name: companyName,
      code: currentCompanyCode,
      role: currentRole,
      permissions: _permissions.toList(),
      organisationId: currentOrgId,
      organisationName: currentOrgName,
      dbName: comp['db_name']?.toString(),
      dbHost: comp['db_host']?.toString(),
      dbPort: comp['db_port'] is int ? comp['db_port'] as int : int.tryParse(comp['db_port']?.toString() ?? ''),
      dbUser: comp['db_user']?.toString(),
      dbPassword: comp['db_password']?.toString() ?? comp['db_password_encrypted']?.toString(),
    );

    await fetchCompanyInfo(api);
    notifyListeners();
  }

  Future<void> setActiveOrganisation(ApiService api, int orgId, String orgName) async {
    currentOrgId = orgId;
    currentOrgName = orgName;
    await api.setActiveOrganisation(id: orgId, name: orgName);

    // If current company does not belong to newly selected organisation, clear company selection
    if (currentCompanyId != null) {
      final currentMatch = availableCompanies.firstWhere(
        (c) => c['id'] == currentCompanyId,
        orElse: () => {},
      );
      final matchOrg = currentMatch['organization_id'] ?? currentMatch['organisation_id'];
      if (currentMatch.isEmpty || matchOrg != orgId) {
        await clearActiveCompany(api);
      }
    }
    notifyListeners();
  }

  /// Allows a SuperAdmin or authorized administrator to act as Org Admin for a specific organization.
  /// If [company] is provided, sets context directly to that company.
  /// If [company] is null, acts Org-wide across all companies in the organization.
  Future<void> actAsOrgAdmin(
    ApiService api, {
    required int orgId,
    required String orgName,
    Map<String, dynamic>? company,
  }) async {
    currentOrgId = orgId;
    currentOrgName = orgName;
    await api.setActiveOrganisation(id: orgId, name: orgName);

    if (company != null) {
      final compWithOrg = {
        ...company,
        'organization_id': orgId,
        'organisation_id': orgId,
        'organization_name': orgName,
        'organisation_name': orgName,
      };
      await setActiveCompany(api, compWithOrg);
    } else {
      currentCompanyId = null;
      companyName = "All Companies ($orgName)";
      currentCompanyCode = null;
      currentRole = isSuperAdmin ? "SuperAdmin" : "OrgAdmin";
      logoFilename = null;
      _permissions.clear();
      await api.clearActiveCompany();
      notifyListeners();
    }
  }

  Future<void> clearActiveCompany(ApiService api) async {
    currentCompanyId = null;
    companyName = "Account Manager";
    currentCompanyCode = null;
    currentRole = "User";
    logoFilename = null;
    _permissions.clear();
    await api.clearActiveCompany();
    notifyListeners();
  }

  Future<void> clearActiveContext(ApiService api) async {
    currentCompanyId = null;
    companyName = "Account Manager";
    currentCompanyCode = null;
    currentRole = "User";
    currentOrgId = null;
    currentOrgName = null;
    logoFilename = null;
    _permissions.clear();
    await api.clearActiveContext();
    notifyListeners();
  }

  Future<void> fetchCompanyInfo(ApiService api) async {
    if (currentCompanyId == null) return;
    try {
      final profile = await api.getCompanyProfile();
      if (profile != null) {
        final profileName = profile['company_name'] ?? profile['name'];
        if (profileName != null && profileName.toString().trim().isNotEmpty) {
          companyName = profileName.toString();
        }
        logoFilename = profile['logo_filename'];
        notifyListeners();
      }
    } catch (e) {
      debugPrint('[CompanyProvider] fetchCompanyInfo error: $e');
    }
  }

  Future<void> refreshProfile(ApiService api) async {
    final profile = await api.fetchUserProfile();
    if (profile != null) {
      final comps = (profile['companies'] as List<dynamic>?)?.map((e) => Map<String, dynamic>.from(e as Map)).toList() ?? [];
      final orgs = (profile['organisations'] as List<dynamic>?)?.map((e) => Map<String, dynamic>.from(e as Map)).toList() ?? [];
      if (orgs.isEmpty) {
        try {
          final freshOrgs = await api.fetchOrganisations();
          if (freshOrgs.isNotEmpty) {
            orgs.addAll(freshOrgs);
          }
        } catch (_) {}
      }
      if (comps.isEmpty && isSuperAdmin) {
        try {
          final freshComps = await api.fetchCompanies();
          if (freshComps.isNotEmpty) {
            comps.addAll(freshComps);
          }
        } catch (_) {}
      }
      final pic = profile['profile_pic']?.toString();
      if (pic != null && pic.isNotEmpty) {
        userProfilePic = pic;
      }
      setAvailableEntities(
        orgs: orgs,
        companies: comps,
        userRole: profile['role']?.toString(),
        isGlobalAdmin: profile['is_global_admin'] == true,
        profilePic: pic,
        permissions: profile['permissions'] as List<dynamic>?,
      );

      if (currentCompanyId != null) {
        final matches = comps.where((c) => c['id'] == currentCompanyId);
        final currentMatch = matches.isNotEmpty ? matches.first : null;
        if (currentMatch != null) {
          companyName = currentMatch['name']?.toString() ?? currentMatch['company_name']?.toString() ?? companyName;
          currentRole = currentMatch['role']?.toString() ?? currentRole;
          final permsList = currentMatch['permissions'];
          _permissions.clear();
          if (permsList is List) {
            for (final p in permsList) {
              if (p != null) _permissions.add(p.toString());
            }
          }
          final pOrgId = currentMatch['organisation_id'] ?? currentMatch['organization_id'];
          if (pOrgId != null) {
            currentOrgId = pOrgId is int ? pOrgId : int.tryParse(pOrgId.toString());
            final orgMatches = orgs.where((o) => o['id'] == currentOrgId || o['organization_id'] == currentOrgId);
            final matchedOrg = orgMatches.isNotEmpty ? orgMatches.first : null;
            if (matchedOrg != null) {
              currentOrgName = matchedOrg['name']?.toString() ?? matchedOrg['org_name']?.toString();
            }
          }
        } else if (!isSuperAdmin) {
          await clearActiveCompany(api);
        }
      }
      if ((currentOrgId == null || currentOrgId! <= 0) && orgs.isNotEmpty) {
        final rawId = orgs.first['id'] ?? orgs.first['organization_id'] ?? orgs.first['organisation_id'];
        currentOrgId = rawId is int ? rawId : int.tryParse(rawId?.toString() ?? '');
        currentOrgName = orgs.first['name']?.toString() ?? orgs.first['org_name']?.toString();
      }
      await refreshVerificationModuleAccess(api);
      notifyListeners();
    }
  }

  /// Fetches authoritative verification module access and sets navigation flags (Section 7)
  Future<void> refreshVerificationModuleAccess(ApiService api) async {
    try {
      final gov = GovernanceService(api);
      final res = await gov.getModuleAccess(companyId: currentCompanyId);
      _canAccessVerificationManagement = res['can_access_verification_management'] == true;
      _canAccessGovernanceVerification = res['can_access_governance_verification'] == true;
      _verificationAccessTier = res['access_tier']?.toString() ?? 'none';
      _verificationAssignedSections = (res['assigned_sections'] as List<dynamic>? ?? []).map((e) => e.toString()).toList();
      _verificationAssignedTables = (res['assigned_tables'] as List<dynamic>? ?? []).map((e) => e.toString()).toList();
      notifyListeners();
    } catch (e) {
      debugPrint('[CompanyProvider] refreshVerificationModuleAccess error: $e');
    }
  }
}
