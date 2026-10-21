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

  String? userGlobalRole;
  bool isGlobalAdmin = false;

  final Set<String> _permissions = {};
  List<Map<String, dynamic>> availableCompanies = [];
  List<Map<String, dynamic>> availableOrganisations = [];
  bool isInitialized = false;

  Set<String> get permissions => Set.unmodifiable(_permissions);

  bool get isSuperAdmin =>
      userGlobalRole == 'SuperAdmin' ||
      currentRole == 'SuperAdmin' ||
      isGlobalAdmin == true;

  bool get isOrgAdmin =>
      isSuperAdmin ||
      currentRole == 'OrgAdmin' ||
      userGlobalRole == 'OrgAdmin';

  bool get isCompanyAdmin =>
      isSuperAdmin ||
      isOrgAdmin ||
      currentRole == 'CompanyAdmin' ||
      currentRole == 'Manager' ||
      currentRole == 'Owner';

  bool get canAddCompany {
    if (isSuperAdmin || isOrgAdmin) return true;
    if (availableOrganisations.isNotEmpty) return true;
    for (final c in availableCompanies) {
      final r = (c['role'] ?? '').toString().toLowerCase();
      if (r.contains('admin') || r.contains('owner') || r.contains('manager')) {
        return true;
      }
    }
    return false;
  }

  bool hasPermission(String module, String action) {
    if (isCompanyAdmin) return true;
    if (_permissions.contains('*')) return true;
    if (_permissions.contains('$module.*') || _permissions.contains('$module:*')) return true;
    if (_permissions.contains('$module.$action') || _permissions.contains('$module:$action')) return true;
    return false;
  }

  String? getLogoUrl() {
    return logoFilename;
  }

  Future<void> initFromPrefs(ApiService api) async {
    final info = await api.getActiveCompanyInfo();
    currentCompanyId = info['company_id'];
    companyName = info['company_name'] ?? "Account Manager";
    currentCompanyCode = info['company_code'];
    currentRole = info['company_role'] ?? "User";
    currentOrgId = info['organisation_id'];
    currentOrgName = info['organisation_name'];

    _permissions.clear();
    final pList = info['permissions'];
    if (pList is List) {
      for (final p in pList) {
        if (p != null) _permissions.add(p.toString());
      }
    }

    isInitialized = true;
    await fetchCompanyInfo(api);
    notifyListeners();
  }

  void setAvailableEntities({
    List<dynamic>? orgs,
    List<dynamic>? companies,
    String? userRole,
    bool? isGlobalAdmin,
  }) {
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
    currentOrgId = comp['organisation_id'] is int
        ? comp['organisation_id']
        : int.tryParse(comp['organisation_id']?.toString() ?? '');
    currentOrgName = comp['organisation_name']?.toString();

    final permsList = comp['permissions'];
    _permissions.clear();
    if (permsList is List) {
      for (final p in permsList) {
        if (p != null) _permissions.add(p.toString());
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

  Future<void> fetchCompanyInfo(ApiService api) async {
    try {
      final profile = await api.getCompanyProfile();
      if (profile != null) {
        final profileName = profile['company_name'];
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
      setAvailableEntities(orgs: orgs, companies: comps);

      if (currentCompanyId != null) {
        final currentMatch = comps.firstWhere(
          (c) => c['id'] == currentCompanyId,
          orElse: () => null,
        );
        if (currentMatch != null) {
          currentRole = currentMatch['role']?.toString() ?? currentRole;
          final permsList = currentMatch['permissions'];
          _permissions.clear();
          if (permsList is List) {
            for (final p in permsList) {
              if (p != null) _permissions.add(p.toString());
            }
          }
        }
      }
      notifyListeners();
    }
  }
}
