import 'package:flutter/material.dart';
import '../services/api_service.dart';
import '../services/format_service.dart';

class CompanyProvider extends ChangeNotifier {
  int? currentCompanyId;
  String companyName = "Trakly";
  String? currentCompanyCode;
  String? currentRole = "User";
  int? currentOrgId;
  String? currentOrgName;
  String? logoFilename;
  String? userProfilePic;
  Map<String, dynamic>? globalFormatSettings;

  int? currentUserId;
  String? currentUsername;
  String? userGlobalRole;
  bool isGlobalAdmin = false;

  final Set<String> _permissions = {};
  List<Map<String, dynamic>> availableCompanies = [];
  List<Map<String, dynamic>> availableOrganisations = [];
  bool isInitialized = false;

  // Verification Access State (Removed/Disabled)
  String _verificationAccessTier = 'none';
  List<String> _verificationAssignedSections = [];
  List<String> _verificationAssignedTables = [];

  bool get canAccessVerificationManagement => false;
  bool get canAccessGovernanceVerification => false;
  String get verificationAccessTier => _verificationAccessTier;
  List<String> get verificationAssignedSections => List.unmodifiable(_verificationAssignedSections);
  List<String> get verificationAssignedTables => List.unmodifiable(_verificationAssignedTables);

  Set<String> get permissions => Set.unmodifiable(_permissions);

  /// Authenticated user's verified System-Level Super Admin authority.
  /// Never derived from selected company role, OrgAdmin role, or temporary actAsOrgAdmin scope.
  bool get hasSuperAdminAuthority {
    final uRole = (userGlobalRole ?? '').toLowerCase().replaceAll(' ', '').replaceAll('_', '');
    final cRole = (currentRole ?? '').toLowerCase().replaceAll(' ', '').replaceAll('_', '');
    const nonSystemRoles = {
      'orgadmin',
      'organizationadmin',
      'organisationadmin',
      'companyadmin',
      'owner',
      'ceo',
      'manager',
      'supervisor',
      'accountant',
      'worker',
      'staff',
      'readonly',
      'viewer',
      'user',
    };
    if (nonSystemRoles.contains(uRole) || uRole.contains('org') || uRole.contains('company')) {
      return false;
    }
    if (isGlobalAdmin == true && (uRole == 'superadmin' || uRole == 'admin' || uRole.isEmpty)) {
      return true;
    }
    if (uRole == 'superadmin') return true;
    if (uRole.isEmpty &&
        (currentCompanyId == null || currentCompanyId! <= 0) &&
        (currentOrgId == null || currentOrgId! <= 0) &&
        cRole == 'superadmin') {
      return true;
    }
    return false;
  }

  /// Strictly true ONLY for verified system-level administrators not scoped inside a company.
  /// Tenant/business roles like 'Owner', 'OrgAdmin', 'CompanyAdmin' or company-scoped users are NOT system SuperAdmins.
  bool get isSuperAdmin {
    if (currentCompanyId != null && currentCompanyId! > 0) return false;
    return hasSuperAdminAuthority;
  }

  bool get isSystemAdmin => isSystemLevelScope;

  /// True if the user is currently scoped to a company or holds a company-level role
  bool get isCompanyLevelUser {
    if (isGlobalAdmin == true) return false;
    if (currentCompanyId != null && currentCompanyId! > 0) return true;
    final cRole = (currentRole ?? '').toLowerCase().replaceAll(' ', '').replaceAll('_', '');
    final uRole = (userGlobalRole ?? '').toLowerCase().replaceAll(' ', '').replaceAll('_', '');
    if (cRole.contains('company') || uRole.contains('company')) return true;
    const companyRoles = {
      'admin',
      'user',
      'manager',
      'accountant',
      'supervisor',
      'worker',
      'readonly',
      'viewer',
      'staff',
    };
    if (uRole == 'admin' &&
        (currentCompanyId == null || currentCompanyId! <= 0) &&
        ((currentOrgId != null && currentOrgId! > 0) || availableOrganisations.isNotEmpty) &&
        availableCompanies.isEmpty) {
      return false;
    }
    if (companyRoles.contains(uRole) || (currentCompanyId != null && companyRoles.contains(cRole))) {
      return true;
    }
    return false;
  }

  /// True if the user is currently scoped to an organisation or holds an organisation-level role
  bool get isOrganisationLevelUser {
    if (isGlobalAdmin == true) return false;
    if (isCompanyLevelUser) return false;
    if (isOrgAdmin) return true;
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
    return hasSuperAdminAuthority;
  }

  bool get isOrgAdmin {
    if (hasSuperAdminAuthority) return true;
    final uRole = (userGlobalRole ?? '').toLowerCase().replaceAll(' ', '').replaceAll('_', '');
    final cRole = (currentRole ?? '').toLowerCase().replaceAll(' ', '').replaceAll('_', '');
    if (uRole.contains('org') || cRole.contains('org') ||
        (!isCompanyLevelUser && (uRole == 'admin' || cRole == 'admin')) ||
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
    if (isSuperAdmin || (isOrganisationLevelUser && isOrgAdmin)) return true;
    return hasPermission('settings.companies', 'create') ||
        hasPermission('company', 'create');
  }

  bool get canSwitchCompany => availableCompanies.length > 1;

  bool get isReadOnly {
    final r = (currentRole ?? userGlobalRole ?? '').toLowerCase().replaceAll('_', '').replaceAll(' ', '');
    return r == 'readonly' || r == 'viewer';
  }

  bool hasLookupPermission(String lookupCategory, String action) {
    if (isSuperAdmin || hasSuperAdminAuthority) return true;
    final aLower = action.toLowerCase().trim();
    if (isReadOnly && aLower != 'read' && aLower != 'view') return false;
    final clean = lookupCategory.trim().toLowerCase().replaceAll(' ', '_').replaceAll('-', '_');
    final specificCode = 'lookup.$clean.$aLower';
    if (_permissions.contains(specificCode) || _permissions.contains(specificCode.replaceAll('.', ':'))) return true;
    if (_permissions.contains('lookup.$clean.*') || _permissions.contains('lookup.$clean:*')) return true;
    if (hasPermission('lookup.$clean', action)) return true;

    // Domain-specific lookup equivalents
    if (clean == 'wage_type') {
      if (hasPermission('hr.wage_based_pay', 'configure') || hasPermission('hr.wages', 'configure')) return true;
      if (aLower == 'view' || aLower == 'read') {
        if (hasPermission('hr.wages', 'read') ||
            hasPermission('hr.wage_based_pay', 'view') ||
            _permissions.contains('hr:read') ||
            _permissions.contains('hr.read')) return true;
      }
    } else if (clean == 'product_type') {
      if (hasPermission('inventory.categories', 'manage')) return true;
      if ((aLower == 'view' || aLower == 'read') && hasPermission('inventory.categories', 'view')) return true;
    } else if (clean == 'unit_of_measurement') {
      if (hasPermission('inventory.units', 'configure') || hasPermission('inventory.units', 'manage')) return true;
      if ((aLower == 'view' || aLower == 'read') && hasPermission('inventory.units', 'view')) return true;
    } else if (clean == 'customer_group') {
      if (hasPermission('sales.customers', 'manage')) return true;
      if ((aLower == 'view' || aLower == 'read') && hasPermission('sales.customers', 'view')) return true;
    } else if (clean == 'vendor_group') {
      if (hasPermission('purchases.vendors', 'manage')) return true;
      if ((aLower == 'view' || aLower == 'read') && hasPermission('purchases.vendors', 'view')) return true;
    } else if (clean == 'payment_account_type' || clean == 'payment_account') {
      if (hasPermission('ledger.accounts', 'manage')) return true;
      if ((aLower == 'view' || aLower == 'read') && hasPermission('ledger.accounts', 'view')) return true;
    } else if (clean == 'job_work_type' || clean == 'job_type') {
      if (hasPermission('hr.job_work', 'manage')) return true;
      if ((aLower == 'view' || aLower == 'read') && hasPermission('hr.job_work', 'view')) return true;
    } else if (clean == 'designation' || clean == 'employee_type') {
      if (hasPermission('hr.employees', 'manage') ||
          hasPermission('hr', 'manage') ||
          hasPermission('hr.config', 'manage')) return true;
      if ((aLower == 'view' || aLower == 'read') &&
          (hasPermission('hr.employees', 'view') ||
              hasPermission('hr', 'read') ||
              hasPermission('hr.attendance', 'view') ||
              hasPermission('hr.payroll', 'view'))) return true;
    } else if (clean == 'payment_mode' ||
        clean == 'general_expense_category' ||
        clean == 'general_income_category' ||
        clean == 'transaction_category') {
      if (hasPermission('ledger.daily', 'manage') ||
          hasPermission('ledger.vouchers', 'manage') ||
          hasPermission('ledger', 'manage')) return true;
      if ((aLower == 'view' || aLower == 'read') &&
          (hasPermission('ledger.daily', 'view') || hasPermission('ledger', 'read'))) return true;
    }

    // Fallback to general settings lookups permissions
    final isReadQuery = (aLower == 'read' || aLower == 'view' || aLower == 'list');
    if (isReadQuery && (hasPermission('settings.lookups', 'view') || hasPermission('settings.lookups', 'manage') || hasPermission('lookup', 'view') || hasPermission('lookup', 'read') || _permissions.contains('lookup.general.view'))) return true;
    if (!isReadQuery && (hasPermission('settings.lookups', 'manage') || hasPermission('lookup', 'manage') || _permissions.contains('lookup.general.create') || _permissions.contains('lookup.general.edit'))) return true;

    if (_permissions.contains('lookup.*') || _permissions.contains('lookup:*')) return true;
    return false;
  }

  /// True if the user has permission to access the Settings & Config module or any of its subsections
  bool get canAccessSettings {
    if (isSuperAdmin) return true;
    if (hasPermission('settings.organisation', 'view') ||
        hasPermission('settings.organisation', 'manage') ||
        hasPermission('organisation', 'read') ||
        hasPermission('organisation', 'manage')) return true;
    if (hasPermission('settings.companies', 'view') ||
        hasPermission('settings.companies', 'manage') ||
        hasPermission('settings.companies', 'create') ||
        hasPermission('company', 'read') ||
        hasPermission('company', 'manage')) return true;
    if (hasPermission('settings.users', 'view') ||
        hasPermission('settings.users', 'create') ||
        hasPermission('settings.users', 'edit') ||
        hasPermission('settings.users', 'assign_role') ||
        hasPermission('settings.users', 'manage') ||
        hasPermission('settings.users', 'delete') ||
        hasPermission('users', 'read') ||
        hasPermission('users', 'manage')) return true;
    if (hasPermission('settings.roles', 'view') ||
        hasPermission('settings.roles', 'manage') ||
        hasPermission('roles', 'read') ||
        hasPermission('roles', 'manage')) return true;
    if (hasPermission('settings.preferences', 'view') ||
        hasPermission('settings.preferences', 'manage') ||
        hasPermission('settings.notification_config', 'view') ||
        hasPermission('settings.notification_config', 'manage') ||
        hasPermission('notifications', 'manage') ||
        hasPermission('settings.round_off', 'view') ||
        hasPermission('settings.round_off', 'manage') ||
        hasPermission('settings.global_preferences', 'manage') ||
        hasPermission('settings.display', 'view') ||
        hasPermission('settings.display', 'edit')) return true;
    if (hasPermission('system.audit', 'view') ||
        hasPermission('system.audit', 'export') ||
        hasPermission('audit', 'read') ||
        hasPermission('audit', 'view')) return true;
    if (hasPermission('settings.lookups', 'view') ||
        hasPermission('settings.lookups', 'manage') ||
        hasPermission('lookup.employee_type', 'view') ||
        hasPermission('lookup.employee_type', 'manage') ||
        hasLookupPermission('all', 'view') ||
        hasPermission('lookup', 'read') ||
        hasPermission('lookup', 'view')) return true;
    if (hasPermission('assets.config', 'view') ||
        hasPermission('assets.config', 'manage') ||
        hasPermission('assets', 'manage')) return true;
    if (hasPermission('inventory.products', 'view') ||
        hasPermission('inventory.products', 'create') ||
        hasPermission('inventory.products', 'edit') ||
        hasPermission('inventory.products', 'manage') ||
        hasPermission('inventory.items', 'manage') ||
        hasPermission('inventory.categories', 'manage') ||
        hasPermission('inventory.ratios', 'configure') ||
        hasPermission('production.ratios', 'view') ||
        hasPermission('inventory.units', 'configure') ||
        hasPermission('inventory.units', 'manage')) return true;
    if (hasPermission('hr.job_work', 'view') ||
        hasPermission('hr.job_work', 'manage')) return true;
    if (hasLookupPermission('Wage Type', 'view') ||
        hasPermission('hr.wage_based_pay', 'configure') ||
        hasPermission('hr.wages', 'read') ||
        hasPermission('hr.wages', 'configure')) return true;
    if (hasPermission('sales.customers', 'view') ||
        hasPermission('purchases.vendors', 'view') ||
        hasPermission('ledger.accounts', 'view') ||
        hasPermission('ledger.periods', 'view') ||
        hasPermission('ledger.periods', 'manage') ||
        hasPermission('ledger.daily', 'view') ||
        hasPermission('ledger', 'manage') ||
        hasLookupPermission('General Expense Category', 'view') ||
        hasLookupPermission('General Income Category', 'view')) return true;
    if (hasPermission('system.database', 'backup') ||
        hasPermission('system.database', 'restore')) return true;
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
      return (currentCompanyId != null && companyName != 'Account Manager' && companyName != 'Trakly') ? companyName : 'Global';
    } else {
      return (currentCompanyId != null && companyName != 'Account Manager' && companyName != 'Trakly') ? companyName : 'No Company';
    }
  }

  void clear() {
    currentCompanyId = null;
    companyName = "Trakly";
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
    } else if (mLower == 'company' || mLower == 'companies' || mLower == 'settings.companies') {
      moduleAliases.addAll(['company', 'companies', 'settings.companies']);
    } else if (mLower == 'users' || mLower == 'user' || mLower == 'settings.users') {
      moduleAliases.addAll(['users', 'user', 'settings.users']);
    } else if (mLower == 'roles' || mLower == 'role' || mLower == 'settings.roles') {
      moduleAliases.addAll(['roles', 'role', 'settings.roles']);
    } else if (mLower == 'config' || mLower == 'settings') {
      moduleAliases.addAll(['config', 'settings']);
    } else if (mLower == 'lookups' || mLower == 'lookup' || mLower == 'settings.lookups') {
      moduleAliases.addAll(['lookups', 'lookup', 'settings.lookups']);
    } else if (mLower == 'audit' || mLower == 'system.audit') {
      moduleAliases.addAll(['audit', 'system.audit']);
    } else if (mLower == 'governance' || mLower.startsWith('governance.')) {
      moduleAliases.addAll(['governance', 'governance.verification', 'governance.requests']);
    } else if (mLower == 'verification' || mLower.startsWith('system.verification')) {
      moduleAliases.addAll(['system.verification', 'verification']);
    } else if (isOrgModule) {
      moduleAliases.addAll(['organisation', 'organization', 'org', 'settings.organisation', 'settings.organization']);
    } else if (mLower == 'inventory.products' || mLower == 'products' || mLower == 'product') {
      moduleAliases.addAll(['inventory.products', 'products', 'product', 'inventory.items']);
    } else if (mLower == 'inventory.categories' || mLower == 'product_types' || mLower == 'product_type') {
      moduleAliases.addAll(['inventory.categories', 'product_types', 'product_type']);
    } else if (mLower == 'inventory.units' || mLower == 'units' || mLower == 'unit_of_measurement') {
      moduleAliases.addAll(['inventory.units', 'units', 'unit_of_measurement']);
    } else if (mLower == 'inventory.ratios' || mLower == 'production.ratios' || mLower == 'ratios') {
      moduleAliases.addAll(['inventory.ratios', 'production.ratios', 'ratios']);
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
    final hasValidToken = (api.token != null && api.token!.trim().isNotEmpty) &&
        (api.token!.startsWith('offline_token_') || ApiService.isJwtValidAndUnexpired(api.token));
    if (!hasValidToken) {
      currentCompanyId = null;
      companyName = "Trakly";
      currentCompanyCode = null;
      currentRole = "User";
      currentOrgId = null;
      currentOrgName = null;
      currentUsername = null;
      userGlobalRole = null;
      isGlobalAdmin = false;
      userProfilePic = null;
      currentUserId = null;
      _permissions.clear();
      isInitialized = true;
      await FormatService.instance.loadForOrg(null);
      notifyListeners();
      return;
    }

    final info = await api.getActiveCompanyInfo();
    currentCompanyId = info['company_id'];
    companyName = currentCompanyId != null
        ? (info['company_name'] ?? "Trakly")
        : "Trakly";
    currentCompanyCode = info['company_code'];
    currentRole = info['company_role'] ?? "User";
    currentOrgId = info['organisation_id'];
    currentOrgName = info['organisation_name'];

    currentUsername = info['username']?.toString();
    if (currentUsername == null || currentUsername!.isEmpty) {
      currentUsername = await api.getSavedUsername();
    }
    userGlobalRole = info['user_global_role']?.toString();
    final uRoleNorm = (userGlobalRole ?? '').toLowerCase().replaceAll(' ', '').replaceAll('_', '');
    final hasTenantScope = (currentCompanyId != null && currentCompanyId! > 0) || (currentOrgId != null && currentOrgId! > 0);
    final roleAllowsSystemAdmin = uRoleNorm.isEmpty || uRoleNorm == 'superadmin' || uRoleNorm == 'admin';
    isGlobalAdmin = !hasTenantScope && roleAllowsSystemAdmin && (info['is_global_admin'] == true);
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
    await FormatService.instance.loadForOrg(currentOrgId);
    if (currentCompanyId != null) {
      await fetchCompanyInfo(api);
    }
    try {
      await refreshProfile(api);
    } catch (e) {
      debugPrint('[CompanyProvider] initFromPrefs refreshProfile fallback: $e');
    }
    await _applyOrgFormatFromAvailable(currentOrgId, api);
    notifyListeners();
  }

  Future<void> _applyOrgFormatFromAvailable(int? orgId, [ApiService? api]) async {
    // 1. Highest priority: Global Admin configuration overrides org settings across the entire app
    if (globalFormatSettings != null && globalFormatSettings!['global_enforced'] == true) {
      await FormatService.instance.applyGlobalSettings(globalFormatSettings!, orgId: orgId);
      return;
    }

    if (api != null && globalFormatSettings == null && await api.hasToken()) {
      try {
        final g = await api.getGlobalFormatSettings();
        if (g['global_enforced'] == true) {
          globalFormatSettings = g;
          await FormatService.instance.applyGlobalSettings(g, orgId: orgId);
          return;
        }
      } catch (_) {}
    }

    if (orgId == null || orgId <= 0) {
      await FormatService.instance.resetToDefaults();
      return;
    }

    bool appliedFromCache = false;
    final matches = availableOrganisations.where((o) {
      final rawId = o['id'] ?? o['organization_id'] ?? o['organisation_id'];
      final parsed = rawId is int ? rawId : int.tryParse(rawId?.toString() ?? '');
      return parsed == orgId;
    });
    if (matches.isNotEmpty) {
      final org = matches.first;
      final orgPrefs = org['format_preferences'] is Map
          ? Map<String, dynamic>.from(org['format_preferences'] as Map)
          : null;
      final gEnf = org['global_format_enforced'] == true;
      if (org['date_format'] != null || org['currency_symbol'] != null || orgPrefs != null) {
        await FormatService.instance.applySettings(
          orgId: orgId,
          dateFormat: org['date_format']?.toString() ?? FormatService.dateFormat,
          currencySymbol: org['currency_symbol']?.toString() ?? FormatService.currencySymbol,
          currencyCode: org['currency_code']?.toString() ?? FormatService.currencyCode,
          preferences: orgPrefs,
          globalEnforced: gEnf,
        );
        appliedFromCache = true;
      }
    }
    if (!appliedFromCache) {
      await FormatService.instance.loadForOrg(orgId);
    }
    if (api != null && await api.hasToken()) {
      try {
        final remote = await api.getOrganizationFormatSettings(orgId);
        final remotePrefs = remote['preferences'] is Map
            ? Map<String, dynamic>.from(remote['preferences'] as Map)
            : null;
        final gEnf = remote['global_enforced'] == true;
        if (gEnf) {
          globalFormatSettings = remote;
          await FormatService.instance.applyGlobalSettings(remote, orgId: orgId);
        } else {
          final idx = availableOrganisations.indexWhere((o) {
            final rawId = o['id'] ?? o['organization_id'] ?? o['organisation_id'];
            final parsed = rawId is int ? rawId : int.tryParse(rawId?.toString() ?? '');
            return parsed == orgId;
          });
          if (idx >= 0) {
            availableOrganisations[idx] = {
              ...availableOrganisations[idx],
              if (remote['date_format'] != null) 'date_format': remote['date_format'],
              if (remote['currency_symbol'] != null) 'currency_symbol': remote['currency_symbol'],
              if (remote['currency_code'] != null) 'currency_code': remote['currency_code'],
              if (remotePrefs != null) 'format_preferences': remotePrefs,
              'global_format_enforced': false,
            };
          }
          await FormatService.instance.applySettings(
            orgId: orgId,
            dateFormat: remote['date_format']?.toString() ?? FormatService.dateFormat,
            currencySymbol: remote['currency_symbol']?.toString() ?? FormatService.currencySymbol,
            currencyCode: remote['currency_code']?.toString() ?? FormatService.currencyCode,
            preferences: remotePrefs,
            globalEnforced: false,
          );
        }
      } catch (_) {}
    }
  }

  /// Refreshes global and organization format + round-off settings from server.
  Future<void> syncActiveFormatSettings(ApiService api, {bool forceRefresh = true}) async {
    if (!forceRefresh && globalFormatSettings != null && globalFormatSettings!['global_enforced'] == true) {
      await FormatService.instance.applyGlobalSettings(globalFormatSettings!, orgId: currentOrgId);
      notifyListeners();
      return;
    }
    if (!await api.hasToken()) return;
    try {
      final g = await api.getGlobalFormatSettings();
      if (g['global_enforced'] == true) {
        globalFormatSettings = g;
        await FormatService.instance.applyGlobalSettings(g, orgId: currentOrgId);
        notifyListeners();
        return;
      }
      globalFormatSettings = null;
    } catch (_) {}
    await _applyOrgFormatFromAvailable(currentOrgId, api);
    notifyListeners();
  }

  Future<bool> updateOrgFormatSettings(
    ApiService api, {
    required int orgId,
    required String dateFormat,
    required String currencySymbol,
    required String currencyCode,
    Map<String, dynamic>? preferences,
    bool applyGlobally = false,
  }) async {
    final res = await api.updateOrganizationFormatSettings(
      orgId,
      dateFormat: dateFormat,
      currencySymbol: currencySymbol,
      currencyCode: currencyCode,
      preferences: preferences,
      applyGlobally: applyGlobally,
    );
    final savedPrefs = res['preferences'] is Map
        ? Map<String, dynamic>.from(res['preferences'] as Map)
        : preferences;
    final gEnf = res['global_enforced'] == true;

    if (applyGlobally || gEnf) {
      globalFormatSettings = {
        ...res,
        'global_enforced': true,
      };
      for (var i = 0; i < availableOrganisations.length; i++) {
        availableOrganisations[i] = {
          ...availableOrganisations[i],
          'date_format': res['date_format'] ?? dateFormat,
          'currency_symbol': res['currency_symbol'] ?? currencySymbol,
          'currency_code': res['currency_code'] ?? currencyCode,
          if (savedPrefs != null) 'format_preferences': savedPrefs,
          'global_format_enforced': true,
        };
      }
      await FormatService.instance.applyGlobalSettings(globalFormatSettings!, orgId: orgId);
      notifyListeners();
      return true;
    }

    final idx = availableOrganisations.indexWhere((o) {
      final rawId = o['id'] ?? o['organization_id'] ?? o['organisation_id'];
      final parsed = rawId is int ? rawId : int.tryParse(rawId?.toString() ?? '');
      return parsed == orgId;
    });
    if (idx >= 0) {
      availableOrganisations[idx] = {
        ...availableOrganisations[idx],
        'date_format': res['date_format'] ?? dateFormat,
        'currency_symbol': res['currency_symbol'] ?? currencySymbol,
        'currency_code': res['currency_code'] ?? currencyCode,
        if (savedPrefs != null) 'format_preferences': savedPrefs,
      };
    }
    if (currentOrgId == null || currentOrgId == orgId) {
      await FormatService.instance.applySettings(
        orgId: orgId,
        dateFormat: res['date_format']?.toString() ?? dateFormat,
        currencySymbol: res['currency_symbol']?.toString() ?? currencySymbol,
        currencyCode: res['currency_code']?.toString() ?? currencyCode,
        preferences: savedPrefs,
        globalEnforced: false,
      );
      notifyListeners();
    }
    return true;
  }

  Future<bool> updateGlobalFormatSettings(
    ApiService api, {
    required String dateFormat,
    required String currencySymbol,
    required String currencyCode,
    Map<String, dynamic>? preferences,
    bool resetToDefault = false,
    List<Map<String, dynamic>>? fallbackOrgs,
  }) async {
    Map<String, dynamic> res;
    try {
      res = await api.updateGlobalFormatSettings(
        dateFormat: dateFormat,
        currencySymbol: currencySymbol,
        currencyCode: currencyCode,
        preferences: preferences,
        resetToDefault: resetToDefault,
      );
    } catch (e) {
      final errLow = e.toString().toLowerCase();
      if (!errLow.contains('404') && !errLow.contains('not found')) {
        rethrow;
      }
      final targets = availableOrganisations.isNotEmpty
          ? availableOrganisations
          : (fallbackOrgs ?? const []);
      for (final org in targets) {
        final rawId = org['id'] ?? org['organization_id'] ?? org['organisation_id'];
        final oid = rawId is int ? rawId : int.tryParse(rawId?.toString() ?? '');
        if (oid != null && oid > 0) {
          try {
            await api.updateOrganizationFormatSettings(
              oid,
              dateFormat: dateFormat,
              currencySymbol: currencySymbol,
              currencyCode: currencyCode,
              preferences: preferences,
            );
          } catch (_) {}
        }
      }
      res = {
        'global_enforced': !resetToDefault,
        'date_format': dateFormat,
        'currency_symbol': currencySymbol,
        'currency_code': currencyCode,
        if (preferences != null) 'preferences': preferences,
      };
    }
    final savedPrefs = res['preferences'] is Map
        ? Map<String, dynamic>.from(res['preferences'] as Map)
        : preferences;
    final enforced = !resetToDefault && (res['global_enforced'] != false);
    globalFormatSettings = resetToDefault
        ? null
        : {
            ...res,
            'global_enforced': enforced,
          };
    for (var i = 0; i < availableOrganisations.length; i++) {
      availableOrganisations[i] = {
        ...availableOrganisations[i],
        'date_format': res['date_format'] ?? dateFormat,
        'currency_symbol': res['currency_symbol'] ?? currencySymbol,
        'currency_code': res['currency_code'] ?? currencyCode,
        if (savedPrefs != null) 'format_preferences': savedPrefs,
        'global_format_enforced': enforced,
      };
    }
    if (resetToDefault) {
      await FormatService.instance.resetToDefaults(orgId: currentOrgId, clearGlobal: true);
    } else {
      await FormatService.instance.applyGlobalSettings(globalFormatSettings!, orgId: currentOrgId);
    }
    notifyListeners();
    return true;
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
    if (userRole != null) {
      userGlobalRole = userRole;
    }
    final uRoleNorm = (userGlobalRole ?? '').toLowerCase().replaceAll(' ', '').replaceAll('_', '');
    if (isGlobalAdmin != null) {
      final isExplicitNonSuper = uRoleNorm.isNotEmpty && uRoleNorm != 'superadmin' && uRoleNorm != 'admin';
      this.isGlobalAdmin = isExplicitNonSuper ? false : isGlobalAdmin;
    } else if (uRoleNorm == 'superadmin' && (orgs == null || orgs.isEmpty)) {
      this.isGlobalAdmin = true;
    }
    if (orgs != null) {
      availableOrganisations =
          orgs.map((e) => Map<String, dynamic>.from(e as Map)).toList();
      final isSysUser = this.isGlobalAdmin == true ||
          (userGlobalRole ?? '').toLowerCase().replaceAll(' ', '').replaceAll('_', '') == 'superadmin';
      if (!isSysUser && availableOrganisations.isNotEmpty && (currentOrgId == null || currentOrgId! <= 0)) {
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
    notifyListeners();
  }

  Future<void> setActiveCompany(
    ApiService api,
    Map<String, dynamic> comp,
  ) async {
    final int resolvedCompanyId = comp['id'] is int
        ? comp['id'] as int
        : (int.tryParse(comp['id']?.toString() ?? '1') ?? 1);
    currentCompanyId = resolvedCompanyId;
    companyName = comp['name']?.toString() ??
        comp['company_name']?.toString() ??
        "Trakly";
    currentCompanyCode = comp['code']?.toString();
    currentRole = comp['role']?.toString() ?? 'User';
    final rawCompLogo = comp['logo_filename']?.toString().trim();
    logoFilename = (rawCompLogo != null && rawCompLogo.isNotEmpty) ? rawCompLogo : null;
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
    if (_permissions.isEmpty && !isSuperAdmin) {
      try {
        final profile = await api.fetchUserProfile();
        final userId = profile?['id'] is int
            ? profile!['id'] as int
            : (int.tryParse(profile?['id']?.toString() ?? '1') ?? 1);
        final resolved = await api.fetchUserEffectivePermissions(
          resolvedCompanyId,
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

    currentCompanyId = resolvedCompanyId;
    await api.setActiveCompany(
      id: resolvedCompanyId,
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
    await _applyOrgFormatFromAvailable(currentOrgId, api);
    if (currentUsername != null && currentUsername!.isNotEmpty) {
      await api.saveLastContextForUser(
        currentUsername!,
        companyId: resolvedCompanyId,
        organisationId: currentOrgId,
      );
    }
    notifyListeners();
  }

  Future<void> setActiveOrganisation(ApiService api, int orgId, String orgName) async {
    currentOrgId = orgId;
    currentOrgName = orgName;
    await api.setActiveOrganisation(id: orgId, name: orgName);
    if (currentUsername != null && currentUsername!.isNotEmpty) {
      await api.saveLastContextForUser(
        currentUsername!,
        organisationId: orgId,
      );
    }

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
    await _applyOrgFormatFromAvailable(orgId, api);
    notifyListeners();
  }

  /// Allows ONLY an authorized System-Level SuperAdmin to act as Org Admin for a specific organization.
  /// If [company] is provided, sets context directly to that company.
  /// If [company] is null, acts Org-wide across all companies in the organization.
  Future<void> actAsOrgAdmin(
    ApiService api, {
    required int orgId,
    required String orgName,
    Map<String, dynamic>? company,
  }) async {
    if (!hasSuperAdminAuthority) {
      debugPrint('[CompanyProvider] Blocked unauthorized actAsOrgAdmin call for role=$userGlobalRole');
      return;
    }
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
      currentRole = hasSuperAdminAuthority ? "SuperAdmin" : "OrgAdmin";
      logoFilename = null;
      _permissions.clear();
      await api.clearActiveCompany();
      await _applyOrgFormatFromAvailable(orgId, api);
      notifyListeners();
    }
  }

  Future<void> clearActiveCompany(ApiService api) async {
    currentCompanyId = null;
    companyName = "Trakly";
    currentCompanyCode = null;
    currentRole = "User";
    logoFilename = null;
    _permissions.clear();
    await api.clearActiveCompany();
    await _applyOrgFormatFromAvailable(currentOrgId, api);
    notifyListeners();
  }

  Future<void> clearActiveContext(ApiService api) async {
    currentCompanyId = null;
    companyName = "Trakly";
    currentCompanyCode = null;
    currentRole = "User";
    currentOrgId = null;
    currentOrgName = null;
    logoFilename = null;
    globalFormatSettings = null;
    _permissions.clear();
    await api.clearActiveContext();
    await FormatService.instance.resetToDefaults(clearGlobal: true);
    notifyListeners();
  }

  Future<void> fetchCompanyInfo(ApiService api) async {
    final int? targetCompId = currentCompanyId;
    if (targetCompId == null) return;
    try {
      final profile = await api.getCompanyProfile();
      if (profile != null && currentCompanyId == targetCompId) {
        final profileName = profile['company_name'] ?? profile['name'];
        if (profileName != null && profileName.toString().trim().isNotEmpty) {
          companyName = profileName.toString();
        }
        final rawLogo = profile['logo_filename']?.toString().trim();
        logoFilename = (rawLogo != null && rawLogo.isNotEmpty) ? rawLogo : null;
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
      globalFormatSettings = profile['global_format_settings'] is Map
          ? Map<String, dynamic>.from(profile['global_format_settings'] as Map)
          : null;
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
          final rawMatchLogo = currentMatch['logo_filename']?.toString().trim();
          if (rawMatchLogo != null && rawMatchLogo.isNotEmpty) {
            logoFilename = rawMatchLogo;
          } else if (currentMatch.containsKey('logo_filename')) {
            logoFilename = null;
          }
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
      if (!isSuperAdmin && (currentOrgId == null || currentOrgId! <= 0) && orgs.isNotEmpty) {
        final rawId = orgs.first['id'] ?? orgs.first['organization_id'] ?? orgs.first['organisation_id'];
        currentOrgId = rawId is int ? rawId : int.tryParse(rawId?.toString() ?? '');
        currentOrgName = orgs.first['name']?.toString() ?? orgs.first['org_name']?.toString();
      }
      await refreshVerificationModuleAccess(api);
      await _applyOrgFormatFromAvailable(currentOrgId, api);
      notifyListeners();
    }
  }

  /// Fetches authoritative verification module access (Disabled - verification removed)
  Future<void> refreshVerificationModuleAccess(ApiService api) async {
    // Verification module removed
  }
}
