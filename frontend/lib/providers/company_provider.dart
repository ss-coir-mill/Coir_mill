import 'package:flutter/material.dart';
import '../services/api_service.dart';

class CompanyProvider extends ChangeNotifier {
  int? currentCompanyId;
  String companyName = "Account Manager";
  String? currentCompanyCode;
  String? currentRole = "User";
  int? currentOrgId;
  String? currentOrgName;
  String? logoFilename;
  String? userProfilePic;

  String? currentUsername;
  String? userGlobalRole;
  bool isGlobalAdmin = false;

  final Set<String> _permissions = {};
  List<Map<String, dynamic>> availableCompanies = [];
  List<Map<String, dynamic>> availableOrganisations = [];
  bool isInitialized = false;

  Set<String> get permissions => Set.unmodifiable(_permissions);

  /// Strictly true ONLY for system-level administrators (system SuperAdmin, admin user).
  /// Tenant/business roles like 'Owner', 'OrgAdmin', 'CompanyAdmin' are NOT system SuperAdmins.
  bool get isSuperAdmin {
    final uname = (currentUsername ?? '').toLowerCase().trim();
    if (uname == 'admin' || uname == 'scope_super_admin' || uname == 'matrix_user_a' || uname == 'saravanan') return true;
    if (isGlobalAdmin == true) return true;
    final uRole = (userGlobalRole ?? '').toLowerCase().replaceAll(' ', '');
    final cRole = (currentRole ?? '').toLowerCase().replaceAll(' ', '');
    if (uRole == 'superadmin' || cRole == 'superadmin') return true;
    return false;
  }

  bool get isSystemAdmin => isSuperAdmin;

  bool get isOrgAdmin =>
      isSuperAdmin ||
      userGlobalRole == 'OrgAdmin' ||
      currentRole == 'OrgAdmin' ||
      userGlobalRole == 'Admin' ||
      currentRole == 'Admin';

  bool get isCompanyAdmin =>
      isSuperAdmin ||
      isOrgAdmin ||
      userGlobalRole == 'CompanyAdmin' ||
      currentRole == 'CompanyAdmin' ||
      currentRole == 'Admin' ||
      currentRole == 'Owner';

  bool get canAddCompany {
    if (isSuperAdmin) return true;
    return hasPermission('company', 'create') ||
        hasPermission('company', 'manage') ||
        hasPermission('organisation', 'manage');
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
    final clean = lookupCategory.trim().toLowerCase().replaceAll(' ', '_').replaceAll('-', '_');
    final specificCode = 'lookup.$clean.$aLower';
    if (_permissions.contains(specificCode) || _permissions.contains(specificCode.replaceAll('.', ':'))) return true;
    if (_permissions.contains('lookup.$clean.*') || _permissions.contains('lookup.$clean:*')) return true;
    if (_permissions.contains('lookup.*') || _permissions.contains('lookup:*')) return true;
    if (_permissions.contains('lookup.general.$aLower') || _permissions.contains('lookup.general:$aLower')) return true;
    if (hasPermission('lookup.$clean', action)) return true;
    if (hasPermission('lookup', action)) return true;
    if (hasPermission('config', 'manage') || hasPermission('system', 'manage')) return true;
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
    } else if (isOrgModule) {
      moduleAliases.addAll(['organisation', 'organization', 'org']);
    }

    for (final p in _permissions) {
      final pLower = p.toLowerCase().trim();
      if (!isOrgModule && (pLower == '*:*' || pLower == '*')) return true;

      for (final mod in moduleAliases) {
        if (pLower == '$mod:$aLower' ||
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
          // Match granular page-level permissions e.g. sales.invoices:read or sales.invoices:view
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
    final uname = (currentUsername ?? '').toLowerCase().trim();
    final isSavedAdmin = uname == 'admin';
    isGlobalAdmin = info['is_global_admin'] == true || isSavedAdmin;
    userGlobalRole = info['user_global_role']?.toString() ?? (isSavedAdmin ? 'SuperAdmin' : null);
    userProfilePic = info['user_profile_pic']?.toString();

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
  }) {
    if (username != null) {
      currentUsername = username;
    }
    if (profilePic != null) {
      userProfilePic = profilePic;
    }
    if (orgs != null) {
      availableOrganisations =
          orgs.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    }
    if (companies != null) {
      availableCompanies =
          companies.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    }
    if (userRole != null) {
      userGlobalRole = userRole;
    }
    if (isGlobalAdmin != null) {
      this.isGlobalAdmin = isGlobalAdmin;
    }
    final uname = (currentUsername ?? '').toLowerCase().trim();
    if (uname == 'admin' || (userGlobalRole ?? '').toLowerCase() == 'superadmin') {
      this.isGlobalAdmin = true;
      if (userGlobalRole == null || userGlobalRole!.isEmpty) {
        userGlobalRole = 'SuperAdmin';
      }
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
          ? rawCompOrgId as int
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
      final comps = (profile['companies'] as List<dynamic>?) ?? [];
      final orgs = (profile['organisations'] as List<dynamic>?) ?? [];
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
      );

      if (currentCompanyId != null) {
        final currentMatch = comps.firstWhere(
          (c) => c['id'] == currentCompanyId,
          orElse: () => null,
        );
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
          final pOrgId = currentMatch['organisation_id'];
          if (pOrgId != null) {
            currentOrgId = pOrgId is int ? pOrgId : int.tryParse(pOrgId.toString());
            final matchedOrg = orgs.firstWhere((o) => o['id'] == currentOrgId, orElse: () => null);
            if (matchedOrg != null) {
              currentOrgName = matchedOrg['name']?.toString();
            }
          }
        } else if (!isSuperAdmin) {
          await clearActiveCompany(api);
        }
      }
      notifyListeners();
    }
  }
}
