import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../../services/api_service.dart';
import '../../services/format_service.dart';
import '../../providers/company_provider.dart';
import '../../widgets/custom_scaffold.dart';

class UserRoleAssignmentScreen extends StatefulWidget {
  const UserRoleAssignmentScreen({Key? key}) : super(key: key);

  @override
  State<UserRoleAssignmentScreen> createState() => _UserRoleAssignmentScreenState();
}

class _UserRoleAssignmentScreenState extends State<UserRoleAssignmentScreen> {
  final ApiService _api = ApiService();
  bool _isLoading = true;
  String? _error;

  List<Map<String, dynamic>> _assignments = [];
  List<Map<String, dynamic>> _users = [];
  List<Map<String, dynamic>> _companies = [];
  List<Map<String, dynamic>> _roles = [];

  String _searchQuery = '';
  int? _filterCompanyId;
  int? _filterUserId;

  final DateFormat _dateFormat = DateFormat('yyyy-MM-dd');

  @override
  void initState() {
    super.initState();
    _loadAllData();
  }

  Future<void> _loadAllData() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final userRoles = await _api.fetchUserRoles();
      final users = await _api.getUsers();
      final companies = await _api.fetchCompanies();
      final roles = await _api.fetchRoles();

      setState(() {
        _assignments = userRoles;
        _users = users.map((u) => Map<String, dynamic>.from(u as Map)).toList();
        _companies = companies;
        _roles = roles;
        _isLoading = false;
      });
    } catch (e) {
      setState(() {
        _error = 'Failed to load user role assignments: $e';
        _isLoading = false;
      });
    }
  }

  // ── Helper: derive org_id from a user record + assignments ─────────────
  int? _orgIdForUser(int? uid) {
    if (uid == null) return null;
    final u = _users.firstWhere(
      (u) => (u['id'] is int ? u['id'] : int.tryParse(u['id']?.toString() ?? '')) == uid,
      orElse: () => <String, dynamic>{},
    );
    // 1. user.organization_id
    final rawUOrg = u['organization_id'] ?? u['org_id'];
    if (rawUOrg != null) {
      final orgId = int.tryParse(rawUOrg.toString());
      if (orgId != null) return orgId;
    }
    // 2. derive from user.company_id → companies table
    final rawUComp = u['company_id'];
    final uCompId = rawUComp != null ? int.tryParse(rawUComp.toString()) : null;
    if (uCompId != null) {
      final comp = _companies.firstWhere(
        (c) => (c['id'] is int ? c['id'] : int.tryParse(c['id'].toString())) == uCompId,
        orElse: () => <String, dynamic>{},
      );
      final rawCOrg = comp['organization_id'] ?? comp['organisation_id'];
      if (rawCOrg != null) return int.tryParse(rawCOrg.toString());
    }
    // 3. derive from existing user_roles assignment
    for (final a in _assignments) {
      final aUid = a['user_id'] is int ? a['user_id'] : int.tryParse(a['user_id']?.toString() ?? '');
      if (aUid != uid) continue;
      final aOrg = a['organization_id'] is int ? a['organization_id'] : int.tryParse(a['organization_id']?.toString() ?? '');
      if (aOrg != null) return aOrg;
      final aCid = a['company_id'] is int ? a['company_id'] : int.tryParse(a['company_id']?.toString() ?? '');
      if (aCid != null) {
        final comp = _companies.firstWhere(
          (c) => (c['id'] is int ? c['id'] : int.tryParse(c['id'].toString())) == aCid,
          orElse: () => <String, dynamic>{},
        );
        final rawCOrg = comp['organization_id'] ?? comp['organisation_id'];
        if (rawCOrg != null) return int.tryParse(rawCOrg.toString());
      }
    }
    return null;
  }

  Future<void> _showEffectivePermissionsDialog(Map<String, dynamic> item) async {
    final urId = item['user_role_id'] is int ? item['user_role_id'] as int : int.parse(item['user_role_id'].toString());
    final uname = item['username'] ?? 'User';
    final rname = item['role_name'] ?? 'Role';
    final cname = item['company_name'] ?? 'Company';

    showDialog(
      context: context,
      builder: (ctx) => FutureBuilder<List<Map<String, dynamic>>>(
        future: _api.fetchUserRolePermissions(urId),
        builder: (ctx, snapshot) {
          final screenWidth = MediaQuery.of(context).size.width;
          final dialogWidth = math.min(520.0, math.max(280.0, screenWidth - 48.0));

          if (snapshot.connectionState == ConnectionState.waiting) {
            return AlertDialog(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              title: Text('Permissions: $uname ($rname)'),
              content: const SizedBox(
                height: 120,
                child: Center(child: CircularProgressIndicator()),
              ),
            );
          }

          final permissions = snapshot.data ?? [];
          return AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: Row(
              children: [
                const Icon(Icons.security, color: Colors.teal),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Effective Permissions',
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                      ),
                      Text(
                        '$uname • $rname @ $cname',
                        style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            content: SizedBox(
              width: dialogWidth,
              child: permissions.isEmpty
                  ? const Padding(
                      padding: EdgeInsets.symmetric(vertical: 24),
                      child: Center(
                        child: Text('No active permissions granted for this assignment.'),
                      ),
                    )
                  : SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Granted permissions (${permissions.length}):',
                            style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.grey.shade700),
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: permissions.map((p) {
                              final code = p['code']?.toString() ?? p['permission_code']?.toString() ?? p.toString();
                              return Chip(
                                label: Text(code, style: const TextStyle(fontSize: 11)),
                                backgroundColor: Colors.teal.shade50,
                                side: BorderSide(color: Colors.teal.shade200),
                              );
                            }).toList(),
                          ),
                        ],
                      ),
                    ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Close'),
              ),
            ],
          );
        },
      ),
    );
  }

  void _showAddEditAssignmentDialog({Map<String, dynamic>? assignment}) {
    final isEdit = assignment != null;
    final orgIdForUser = _orgIdForUser;

    // ── Helper: all active companies in the user's organization ─────────────
    List<Map<String, dynamic>> companiesForUser(int? uid) {
      if (uid == null) {
        // No user selected — return all active companies
        return _companies.where((c) {
          final active = c['is_active'];
          return active == null || active == 1 || active == true;
        }).toList();
      }

      // Derive the user's organization_id
      final userOrgId = orgIdForUser(uid);

      if (userOrgId != null) {
        // Return all active companies that belong to the user's organization
        final orgComps = _companies.where((c) {
          final raw = c['organization_id'] ?? c['organisation_id'];
          final cOrg = raw != null ? int.tryParse(raw.toString()) : null;
          if (cOrg != userOrgId) return false;
          // Exclude inactive companies
          final active = c['is_active'];
          return active == null || active == 1 || active == true;
        }).toList();
        if (orgComps.isNotEmpty) return orgComps;
      }

      // Fallback: return all active companies
      return _companies.where((c) {
        final active = c['is_active'];
        return active == null || active == 1 || active == true;
      }).toList();
    }

    // ── Helper: roles valid for the selected company + its org ──────────────
    // Rules:
    //   - system-scoped roles (SuperAdmin) → excluded from ordinary user role assignment
    //   - org-scoped roles   → include if role.organization_id matches company's org (or role has no org)
    //   - company-scoped     → include if role.company_id matches selectedCompanyId OR belongs to same org
    //   - inactive roles     → excluded
    List<Map<String, dynamic>> rolesForCompanyAndOrg(int? cid, int? userOrgId) {
      final cp = Provider.of<CompanyProvider>(context, listen: false);

      // Determine target organization ID from selected company, selected user, or current provider
      int? targetOrgId = userOrgId;
      if (cid != null) {
        final comp = _companies.firstWhere(
          (c) => (c['id'] is int ? c['id'] : int.tryParse(c['id'].toString())) == cid,
          orElse: () => <String, dynamic>{},
        );
        final raw = comp['organization_id'] ?? comp['organisation_id'];
        if (raw != null) {
          targetOrgId = int.tryParse(raw.toString()) ?? targetOrgId;
        }
      }
      targetOrgId ??= cp.currentOrgId;

      return _roles.where((r) {
        // Exclude inactive roles
        final rActive = r['is_active'] ?? r['status'];
        final isActive = rActive == null || rActive == 1 || rActive == true ||
            rActive.toString().toLowerCase() == 'active';
        if (!isActive) return false;

        final rName = r['name']?.toString() ?? '';
        final rCode = r['code']?.toString() ?? '';
        final rScope = (r['scope'] ?? '').toString().toLowerCase();

        // Never allow ordinary assignment of system-level SuperAdmin
        if (rName == 'SuperAdmin' || rCode == 'super_admin' || (r['is_system_role'] == true && (rScope == 'system' || rScope == 'global'))) {
          return false;
        }

        final rOrgId = r['organization_id'] is int
            ? r['organization_id'] as int
            : int.tryParse(r['organization_id']?.toString() ?? '');
        final rCompId = r['company_id'] is int
            ? r['company_id'] as int
            : int.tryParse(r['company_id']?.toString() ?? '');

        // Non-superadmins cannot assign system-level roles
        if (!cp.isSuperAdmin && (rScope == 'system' || rScope == 'global')) {
          return false;
        }

        // Company Admins cannot assign org-level roles
        if (!cp.isSuperAdmin && !cp.isOrgAdmin && (rScope == 'organisation' || rScope == 'organization')) {
          return false;
        }

        // Org-scoped — include if role belongs to this organization (or is a general org role)
        if (rScope == 'organisation' || rScope == 'organization') {
          return rOrgId == null || targetOrgId == null || rOrgId == targetOrgId;
        }

        // Company-scoped:
        // A role is valid for this company if:
        // 1. Directly matches selected company ID (rCompId == cid)
        // 2. rCompId is null and role belongs to the organization (rOrgId == targetOrgId)
        // 3. Role was created in another company belonging to the same organization
        if (rScope == 'company') {
          if (rCompId == null || rCompId == cid) return true;
          if (rOrgId != null && targetOrgId != null && rOrgId == targetOrgId) return true;
          if (targetOrgId != null) {
            final roleComp = _companies.firstWhere(
              (c) => (c['id'] is int ? c['id'] : int.tryParse(c['id'].toString())) == rCompId,
              orElse: () => <String, dynamic>{},
            );
            final roleCompOrg = roleComp['organization_id'] ?? roleComp['organisation_id'];
            if (roleCompOrg != null && int.tryParse(roleCompOrg.toString()) == targetOrgId) {
              return true;
            }
          }
          return false;
        }

        // Unknown scope — include if matches company or org
        return rCompId == null || rCompId == cid || (rOrgId != null && rOrgId == targetOrgId);
      }).toList();
    }

    final cp = Provider.of<CompanyProvider>(context, listen: false);
    final visibleUsers = _users.where((u) {
      if (cp.isSuperAdmin || cp.currentOrgId == null) return true;
      final uid = u['id'] is int ? u['id'] as int : int.tryParse(u['id']?.toString() ?? '');
      return orgIdForUser(uid) == cp.currentOrgId;
    }).toList();

    // ── Initial values ───────────────────────────────────────────────────────
    int? selectedUserId;
    if (assignment != null) {
      final rawUid = assignment['user_id'];
      selectedUserId = rawUid != null ? int.tryParse(rawUid.toString()) : null;
    }
    if (selectedUserId == null && visibleUsers.isNotEmpty) {
      selectedUserId = visibleUsers.first['id'] is int
          ? visibleUsers.first['id'] as int
          : int.parse(visibleUsers.first['id'].toString());
    }

    var allowedCompanies = companiesForUser(selectedUserId);

    int? selectedRoleId = assignment != null
        ? (assignment['role_id'] is int ? assignment['role_id'] as int : int.tryParse(assignment['role_id']?.toString() ?? ''))
        : null; // New assignments: no default — require explicit role selection

    final initialUserOrgId = orgIdForUser(selectedUserId);
    final initialRoles = rolesForCompanyAndOrg(null, initialUserOrgId);
    final initialRoleMap = initialRoles.firstWhere(
      (r) => (r['id'] is int ? r['id'] : int.tryParse(r['id']?.toString() ?? '')) == selectedRoleId,
      orElse: () => <String, dynamic>{},
    );
    final initialScope = (initialRoleMap['scope'] ?? '').toString().toLowerCase();
    final isInitialOrgRole = initialScope == 'organisation' || initialScope == 'organization' || initialScope == 'system' || initialScope == 'global';

    int? selectedCompanyId;
    if (isInitialOrgRole) {
      selectedCompanyId = null;
    } else if (assignment != null) {
      final rawCid = assignment['company_id'];
      selectedCompanyId = rawCid != null ? int.tryParse(rawCid.toString()) : null;
    } else {
      // New assignment: auto-select user's own company_id as default
      final selUser = _users.firstWhere(
        (u) => (u['id'] is int ? u['id'] : int.tryParse(u['id']?.toString() ?? '')) == selectedUserId,
        orElse: () => <String, dynamic>{},
      );
      final rawUComp = selUser['company_id'];
      final uCompId = rawUComp != null ? int.tryParse(rawUComp.toString()) : null;
      if (uCompId != null &&
          allowedCompanies.any((c) =>
              (c['id'] is int ? c['id'] : int.tryParse(c['id'].toString())) == uCompId)) {
        selectedCompanyId = uCompId;
      }
      if (selectedCompanyId == null ||
          !allowedCompanies.any((c) =>
              (c['id'] is int ? c['id'] : int.tryParse(c['id'].toString())) == selectedCompanyId)) {
        selectedCompanyId = allowedCompanies.isNotEmpty
            ? (allowedCompanies.first['id'] is int
                ? allowedCompanies.first['id'] as int
                : int.tryParse(allowedCompanies.first['id'].toString()))
            : null;
      }
    }

    bool isActive = assignment != null ? (assignment['is_active'] == true || assignment['is_active'] == 1) : true;

    DateTime startDate = DateTime.now();
    if (assignment?['start_date'] != null) {
      try { startDate = DateTime.parse(assignment!['start_date'].toString()); } catch (_) {}
    }
    DateTime? endDate;
    if (assignment?['end_date'] != null) {
      try { endDate = DateTime.parse(assignment!['end_date'].toString()); } catch (_) {}
    }

    final screenWidth = MediaQuery.of(context).size.width;
    final dialogWidth = math.min(520.0, math.max(280.0, screenWidth - 48.0));

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) {
          return AlertDialog(
            insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
            contentPadding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
            titlePadding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
            actionsPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: Row(
              children: [
                Icon(isEdit ? Icons.edit_attributes : Icons.assignment_ind, color: Colors.teal),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    isEdit ? 'Edit User Role Assignment' : 'Assign User Role',
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            content: SizedBox(
              width: dialogWidth,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // ── Select User ─────────────────────────────────────────
                    const Text('Select User *',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                    const SizedBox(height: 4),
                    DropdownButtonFormField<int>(
                      value: selectedUserId,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.person, color: Colors.teal),
                        border: OutlineInputBorder(),
                        contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                      ),
                      items: visibleUsers.map((u) {
                        final uid = u['id'] is int ? u['id'] as int : int.parse(u['id'].toString());
                        final uname = u['username']?.toString() ?? 'User #$uid';
                        final fullName = u['name']?.toString() ?? '';
                        final label = fullName.isNotEmpty ? '$fullName (@$uname)' : uname;
                        return DropdownMenuItem<int>(
                          value: uid,
                          child: Text(label, overflow: TextOverflow.ellipsis),
                        );
                      }).toList(),
                      onChanged: isEdit
                          ? null
                          : (val) {
                              setDlgState(() {
                                selectedUserId = val;
                                allowedCompanies = companiesForUser(val);
                                final uOrg = orgIdForUser(val);
                                final uRoles = rolesForCompanyAndOrg(null, uOrg);
                                // If selected role is not valid for new user's org, reset it
                                if (selectedRoleId != null && !uRoles.any((r) =>
                                    (r['id'] is int ? r['id'] : int.tryParse(r['id'].toString())) == selectedRoleId)) {
                                  selectedRoleId = null;
                                }
                                final pickedRole = uRoles.firstWhere(
                                  (r) => (r['id'] is int ? r['id'] : int.tryParse(r['id'].toString())) == selectedRoleId,
                                  orElse: () => <String, dynamic>{},
                                );
                                final pScope = (pickedRole['scope'] ?? '').toString().toLowerCase();
                                final isOrg = pScope == 'organisation' || pScope == 'organization' || pScope == 'system' || pScope == 'global';
                                if (isOrg) {
                                  selectedCompanyId = null;
                                } else {
                                  final selUserMap = _users.firstWhere(
                                    (u) => (u['id'] is int ? u['id'] : int.tryParse(u['id']?.toString() ?? '')) == val,
                                    orElse: () => <String, dynamic>{},
                                  );
                                  final rawComp = selUserMap['company_id'];
                                  final prefCompId = rawComp != null ? int.tryParse(rawComp.toString()) : null;
                                  if (prefCompId != null &&
                                      allowedCompanies.any((c) =>
                                          (c['id'] is int ? c['id'] : int.tryParse(c['id'].toString())) == prefCompId)) {
                                    selectedCompanyId = prefCompId;
                                  } else {
                                    selectedCompanyId = allowedCompanies.isNotEmpty
                                        ? (allowedCompanies.first['id'] is int
                                            ? allowedCompanies.first['id'] as int
                                            : int.tryParse(allowedCompanies.first['id'].toString()))
                                        : null;
                                  }
                                }
                              });
                            },
                    ),
                    const SizedBox(height: 12),

                    // ── Step 2: Assign Role (filtered by user's organization) ─
                    const Text('Assign Role *',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                    const SizedBox(height: 4),
                    Builder(builder: (context) {
                      final userOrgId = orgIdForUser(selectedUserId);
                      final filteredRoles = rolesForCompanyAndOrg(null, userOrgId);
                      final validRoleId = filteredRoles.any((r) =>
                          (r['id'] is int ? r['id'] as int : int.tryParse(r['id'].toString())) == selectedRoleId)
                          ? selectedRoleId
                          : null;
                      return DropdownButtonFormField<int>(
                        value: validRoleId,
                        isExpanded: true,
                        hint: const Text('Select a role...', style: TextStyle(color: Colors.grey)),
                        decoration: const InputDecoration(
                          prefixIcon: Icon(Icons.shield, color: Colors.teal),
                          border: OutlineInputBorder(),
                          contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                        ),
                        items: filteredRoles.map((r) {
                          final rid = r['id'] is int ? r['id'] as int : int.parse(r['id'].toString());
                          final rname = r['name']?.toString() ?? 'Role #$rid';
                          final rscope = (r['scope'] ?? '').toString().toLowerCase();
                          final isSys = rscope == 'system' || rscope == 'global';
                          final isOrg = rscope == 'organisation' || rscope == 'organization';
                          final badgeText = isSys ? 'System' : (isOrg ? 'Org Level' : 'Company');
                          final badgeBg = isSys ? Colors.purple.shade50 : (isOrg ? Colors.indigo.shade50 : Colors.teal.shade50);
                          final badgeBorder = isSys ? Colors.purple.shade200 : (isOrg ? Colors.indigo.shade200 : Colors.teal.shade200);
                          final badgeFg = isSys ? Colors.purple.shade800 : (isOrg ? Colors.indigo.shade800 : Colors.teal.shade800);
                          final icon = isSys ? Icons.public : (isOrg ? Icons.corporate_fare : Icons.domain);

                          return DropdownMenuItem<int>(
                            value: rid,
                            child: Row(
                              children: [
                                Icon(icon, size: 16, color: badgeFg),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    rname,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: badgeBg,
                                    borderRadius: BorderRadius.circular(4),
                                    border: Border.all(color: badgeBorder, width: 0.8),
                                  ),
                                  child: Text(
                                    badgeText,
                                    style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: badgeFg),
                                  ),
                                ),
                              ],
                            ),
                          );
                        }).toList(),
                        onChanged: (val) {
                          setDlgState(() {
                            selectedRoleId = val;
                            final pickedRole = filteredRoles.firstWhere(
                              (r) => (r['id'] is int ? r['id'] : int.tryParse(r['id'].toString())) == val,
                              orElse: () => <String, dynamic>{},
                            );
                            final rscope = (pickedRole['scope'] ?? '').toString().toLowerCase();
                            final isOrg = rscope == 'organisation' || rscope == 'organization' || rscope == 'system' || rscope == 'global';
                            if (isOrg) {
                              selectedCompanyId = null;
                            } else {
                              if (selectedCompanyId == null ||
                                  !allowedCompanies.any((c) =>
                                      (c['id'] is int ? c['id'] : int.tryParse(c['id'].toString())) == selectedCompanyId)) {
                                final selUserMap = _users.firstWhere(
                                  (u) => (u['id'] is int ? u['id'] : int.tryParse(u['id']?.toString() ?? '')) == selectedUserId,
                                  orElse: () => <String, dynamic>{},
                                );
                                final rawComp = selUserMap['company_id'];
                                final prefCompId = rawComp != null ? int.tryParse(rawComp.toString()) : null;
                                if (prefCompId != null &&
                                    allowedCompanies.any((c) =>
                                        (c['id'] is int ? c['id'] : int.tryParse(c['id'].toString())) == prefCompId)) {
                                  selectedCompanyId = prefCompId;
                                } else {
                                  selectedCompanyId = allowedCompanies.isNotEmpty
                                      ? (allowedCompanies.first['id'] is int
                                          ? allowedCompanies.first['id'] as int
                                          : int.tryParse(allowedCompanies.first['id'].toString()))
                                      : null;
                                }
                              }
                            }
                          });
                        },
                      );
                    }),
                    const SizedBox(height: 12),

                    // ── Step 3: Assign Company (only for Company-level user/role) ─
                    Builder(builder: (context) {
                      final userOrgId = orgIdForUser(selectedUserId);
                      final filteredRoles = rolesForCompanyAndOrg(null, userOrgId);
                      final selectedRoleMap = filteredRoles.firstWhere(
                        (r) => (r['id'] is int ? r['id'] as int : int.tryParse(r['id'].toString())) == selectedRoleId,
                        orElse: () => <String, dynamic>{},
                      );
                      final rname = selectedRoleMap['name']?.toString() ?? 'Role';
                      final rscope = (selectedRoleMap['scope'] ?? '').toString().toLowerCase();
                      final isOrgScope = rscope == 'organisation' || rscope == 'organization';
                      final isSysScope = rscope == 'system' || rscope == 'global';
                      final isRoleSelected = selectedRoleId != null && selectedRoleMap.isNotEmpty;

                      String? orgName;
                      if (userOrgId != null) {
                        final compWithOrg = _companies.firstWhere(
                          (c) => (c['organization_id'] ?? c['organisation_id'])?.toString() == userOrgId.toString(),
                          orElse: () => <String, dynamic>{},
                        );
                        orgName = compWithOrg['organization_name']?.toString() ?? compWithOrg['organisation_name']?.toString() ?? 'Org #$userOrgId';
                      }

                      if (!isRoleSelected) {
                        return Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: Colors.blueGrey.shade50,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: Colors.blueGrey.shade200),
                          ),
                          child: Row(
                            children: [
                              Icon(Icons.info_outline, size: 16, color: Colors.blueGrey.shade700),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'Select a role above to configure company assignment.',
                                  style: TextStyle(fontSize: 12, color: Colors.blueGrey.shade800),
                                ),
                              ),
                            ],
                          ),
                        );
                      }

                      if (isOrgScope || isSysScope) {
                        return Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                          decoration: BoxDecoration(
                            color: isSysScope ? Colors.purple.shade50 : Colors.indigo.shade50,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: isSysScope ? Colors.purple.shade200 : Colors.indigo.shade200),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Icon(
                                    isSysScope ? Icons.public : Icons.corporate_fare,
                                    size: 18,
                                    color: isSysScope ? Colors.purple.shade800 : Colors.indigo.shade800,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      isSysScope ? 'System-Wide Role: $rname' : 'Organization-Wide Role: $rname',
                                      style: TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 13,
                                        color: isSysScope ? Colors.purple.shade900 : Colors.indigo.shade900,
                                      ),
                                    ),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: Colors.white,
                                      borderRadius: BorderRadius.circular(4),
                                      border: Border.all(color: isSysScope ? Colors.purple.shade300 : Colors.indigo.shade300),
                                    ),
                                    child: Text(
                                      isSysScope ? 'SYSTEM LEVEL' : 'ORG LEVEL',
                                      style: TextStyle(
                                        fontSize: 9,
                                        fontWeight: FontWeight.bold,
                                        color: isSysScope ? Colors.purple.shade800 : Colors.indigo.shade800,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Text(
                                isSysScope
                                    ? 'This role applies system-wide across all organizations and companies. No company assignment is required.'
                                    : 'This role automatically applies across ALL companies in ${orgName ?? 'the organization'} (including present and future companies). No company assignment is required.',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: isSysScope ? Colors.purple.shade900 : Colors.indigo.shade900,
                                ),
                              ),
                            ],
                          ),
                        );
                      }

                      // Company-Level role: Render Assign Company dropdown
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Assign Company *',
                              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                          const SizedBox(height: 4),
                          Builder(builder: (context) {
                            final validCompId = allowedCompanies.any((c) =>
                                (c['id'] is int ? c['id'] : int.tryParse(c['id'].toString())) == selectedCompanyId)
                                ? selectedCompanyId
                                : (allowedCompanies.isNotEmpty
                                    ? (allowedCompanies.first['id'] is int
                                        ? allowedCompanies.first['id'] as int
                                        : int.tryParse(allowedCompanies.first['id'].toString()))
                                    : null);
                            return DropdownButtonFormField<int>(
                              value: validCompId,
                            isExpanded: true,
                            decoration: const InputDecoration(
                              prefixIcon: Icon(Icons.domain, color: Colors.teal),
                              border: OutlineInputBorder(),
                              contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                            ),
                            items: allowedCompanies.map((c) {
                              final cid = c['id'] is int ? c['id'] as int : int.parse(c['id'].toString());
                              final cname = c['name']?.toString() ?? c['company_name']?.toString() ?? 'Company #$cid';
                              return DropdownMenuItem<int>(
                                value: cid,
                                child: Text(cname, overflow: TextOverflow.ellipsis),
                              );
                            }).toList(),
                            onChanged: isEdit
                                ? null
                                : (val) => setDlgState(() => selectedCompanyId = val),
                          );
                        }),
                          if (selectedCompanyId != null) ...[
                            const SizedBox(height: 4),
                            Builder(builder: (context) {
                              final comp = _companies.firstWhere(
                                (c) => (c['id'] is int ? c['id'] : int.tryParse(c['id'].toString())) == selectedCompanyId,
                                orElse: () => <String, dynamic>{},
                              );
                              final rawOrg = comp['organization_id'] ?? comp['organisation_id'];
                              final compOrgName = comp['organization_name']?.toString() ?? comp['organisation_name']?.toString() ?? (rawOrg != null ? 'Org #$rawOrg' : null);
                              final cpAssign = Provider.of<CompanyProvider>(context, listen: false);
                              final hasOrgAccess = cpAssign.isSuperAdmin || cpAssign.hasPermission('organisation', 'read') || cpAssign.hasPermission('organisation', 'manage');
                              final cid = comp['id'] ?? selectedCompanyId;
                              return Padding(
                                padding: const EdgeInsets.only(left: 2, top: 2),
                                child: Text(
                                  'Company ID: #$cid${(hasOrgAccess && compOrgName != null) ? ' • Organization: $compOrgName' : ''}',
                                  style: TextStyle(fontSize: 11, color: Colors.teal.shade700, fontWeight: FontWeight.w500),
                                ),
                              );
                            }),
                          ],
                        ],
                      );
                    }),
                    const SizedBox(height: 12),

                    // --- Role Scope & Details Card (derived from selected role) ---
                    Builder(builder: (context) {
                      final userOrgId = orgIdForUser(selectedUserId);
                      final filteredRoles = rolesForCompanyAndOrg(null, userOrgId);
                      final selectedRoleMap = filteredRoles.firstWhere(
                        (r) => (r['id'] is int ? r['id'] as int : int.tryParse(r['id'].toString())) == selectedRoleId,
                        orElse: () => <String, dynamic>{},
                      );

                      if (selectedRoleId == null || selectedRoleMap.isEmpty) {
                        return const SizedBox.shrink();
                      }

                      final selComp = _companies.firstWhere(
                        (c) => (c['id'] is int ? c['id'] : int.tryParse(c['id'].toString())) == selectedCompanyId,
                        orElse: () => <String, dynamic>{},
                      );
                      final compName = selComp['name']?.toString() ?? selComp['company_name']?.toString() ?? 'Selected Company';
                      final rawOrg = selComp['organization_id'] ?? selComp['organisation_id'] ?? userOrgId;
                      final orgName = selComp['organization_name']?.toString() ?? (rawOrg != null ? 'Org #$rawOrg' : 'Organization');

                      final rname = selectedRoleMap['name']?.toString() ?? 'Role';
                      final rscope = (selectedRoleMap['scope'] ?? 'company').toString().toLowerCase();
                      final isOrgScope = rscope == 'organisation' || rscope == 'organization';
                      final isSysScope = rscope == 'system' || rscope == 'global';
                      final rdesc = selectedRoleMap['description']?.toString() ?? '';
                      final permsCount = selectedRoleMap['permissions_count'] ?? (selectedRoleMap['permissions'] as List?)?.length ?? 0;

                      final chipColor = isSysScope
                          ? Colors.purple.shade50
                          : isOrgScope
                              ? Colors.indigo.shade50
                              : Colors.teal.shade50;
                      final borderColor = isSysScope
                          ? Colors.purple.shade300
                          : isOrgScope
                              ? Colors.indigo.shade300
                              : Colors.teal.shade300;
                      final textColor = isSysScope
                          ? Colors.purple.shade800
                          : isOrgScope
                              ? Colors.indigo.shade800
                              : Colors.teal.shade800;
                      final icon = isSysScope
                          ? Icons.public
                          : isOrgScope
                              ? Icons.corporate_fare
                              : Icons.domain;

                      return Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        decoration: BoxDecoration(
                          color: chipColor,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: borderColor),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(icon, size: 18, color: textColor),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    rname,
                                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: textColor),
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(4),
                                    border: Border.all(color: borderColor),
                                  ),
                                  child: Text(
                                    isSysScope ? 'SYSTEM LEVEL' : (isOrgScope ? 'ORGANISATION LEVEL' : 'COMPANY LEVEL'),
                                    style: TextStyle(fontSize: 9, fontWeight: FontWeight.bold, color: textColor),
                                  ),
                                ),
                              ],
                            ),
                            if (rdesc.isNotEmpty) ...[
                              const SizedBox(height: 6),
                              Text(
                                rdesc,
                                style: TextStyle(fontSize: 11, fontStyle: FontStyle.italic, color: textColor.withOpacity(0.9)),
                              ),
                            ],
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 12,
                              runSpacing: 4,
                              children: [
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.business, size: 12, color: textColor.withOpacity(0.8)),
                                    const SizedBox(width: 4),
                                    Text(
                                      isOrgScope
                                          ? 'Applies to: All Companies ($orgName)'
                                          : 'Applies to: $compName',
                                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: textColor),
                                    ),
                                  ],
                                ),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.security, size: 12, color: textColor.withOpacity(0.8)),
                                    const SizedBox(width: 4),
                                    Text(
                                      '$permsCount Permissions Assigned',
                                      style: TextStyle(fontSize: 11, color: textColor),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ],
                        ),
                      );
                    }),

                    const Text('Validity Period', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                    const SizedBox(height: 6),
                    LayoutBuilder(
                      builder: (ctx, box) {
                        final startField = InkWell(
                          onTap: () async {
                            final picked = await showDatePicker(
                              context: context,
                              initialDate: startDate,
                              firstDate: DateTime(2020),
                              lastDate: DateTime(2040),
                            );
                            if (picked != null) {
                              setDlgState(() => startDate = picked);
                            }
                          },
                          child: InputDecorator(
                            decoration: const InputDecoration(
                              labelText: 'Start Date *',
                              prefixIcon: Icon(Icons.calendar_today, size: 18),
                              border: OutlineInputBorder(),
                              contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                            ),
                            child: Text(FormatService.formatDate(startDate), style: const TextStyle(fontSize: 13)),
                          ),
                        );
                        final endField = InkWell(
                          onTap: () async {
                            final picked = await showDatePicker(
                              context: context,
                              initialDate: endDate ?? startDate.add(const Duration(days: 365)),
                              firstDate: DateTime(2020),
                              lastDate: DateTime(2040),
                            );
                            if (picked != null) {
                              setDlgState(() => endDate = picked);
                            }
                          },
                          child: InputDecorator(
                            decoration: InputDecoration(
                              labelText: 'End Date (Optional)',
                              prefixIcon: const Icon(Icons.event, size: 18),
                              suffixIcon: endDate != null
                                  ? IconButton(
                                      icon: const Icon(Icons.clear, size: 16),
                                      onPressed: () => setDlgState(() => endDate = null),
                                    )
                                  : null,
                              border: const OutlineInputBorder(),
                              contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                            ),
                            child: Text(
                              endDate != null ? FormatService.formatDate(endDate!) : 'Indefinite',
                              style: TextStyle(
                                fontSize: 13,
                                color: endDate != null
                                    ? Theme.of(context).colorScheme.onSurface
                                    : Theme.of(context).colorScheme.onSurfaceVariant,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        );
                        if (box.maxWidth < 320) {
                          return Column(
                            children: [
                              startField,
                              const SizedBox(height: 8),
                              endField,
                            ],
                          );
                        }
                        return Row(
                          children: [
                            Expanded(child: startField),
                            const SizedBox(width: 8),
                            Expanded(child: endField),
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 12),

                    // --- Active / Inactive Status Switch ---
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Active Status', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                      subtitle: Text(
                        isActive ? 'Assignment is currently active' : 'Assignment is inactive or suspended',
                        style: TextStyle(fontSize: 11, color: isActive ? Colors.teal : Colors.red),
                      ),
                      value: isActive,
                      activeColor: Colors.teal,
                      onChanged: (val) => setDlgState(() => isActive = val),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
              ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: Colors.teal, foregroundColor: Colors.white),
                onPressed: () async {
                  if (selectedUserId == null) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Please select a User.')),
                    );
                    return;
                  }
                  if (selectedRoleId == null) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Please select a Role for this assignment.'),
                        backgroundColor: Colors.orange,
                      ),
                    );
                    return;
                  }

                  final userOrgId = orgIdForUser(selectedUserId);
                  final allRoles = rolesForCompanyAndOrg(null, userOrgId);
                  final pickedRole = allRoles.firstWhere(
                    (r) => (r['id'] is int ? r['id'] : int.tryParse(r['id'].toString())) == selectedRoleId,
                    orElse: () => <String, dynamic>{},
                  );
                  final pickedScope = (pickedRole['scope'] ?? '').toString().toLowerCase();
                  final isOrgLevel = pickedScope == 'organisation' || pickedScope == 'organization' || pickedScope == 'system' || pickedScope == 'global';

                  if (!isOrgLevel && selectedCompanyId == null) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Please select a Company for this company-level role.')),
                    );
                    return;
                  }

                  Navigator.pop(ctx);
                  setState(() => _isLoading = true);

                  try {
                    if (assignment != null) {
                      final urId = assignment['user_role_id'] is int
                          ? assignment['user_role_id'] as int
                          : int.parse(assignment['user_role_id'].toString());
                      final res = await _api.updateUserRole(
                        urId,
                        roleId: selectedRoleId,
                        startDate: startDate.toIso8601String(),
                        endDate: endDate?.toIso8601String(),
                        isActive: isActive,
                      );
                      if (res == null) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Failed to update assignment.'), backgroundColor: Colors.red),
                        );
                      } else {
                        try {
                          await Provider.of<CompanyProvider>(context, listen: false).refreshProfile(_api);
                        } catch (_) {}
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Assignment updated successfully.'), backgroundColor: Colors.teal),
                        );
                      }
                    } else {
                      int? assignOrgId = orgIdForUser(selectedUserId);
                      if (assignOrgId == null && selectedCompanyId != null) {
                        final comp = _companies.firstWhere(
                          (c) => (c['id'] is int ? c['id'] : int.tryParse(c['id'].toString())) == selectedCompanyId,
                          orElse: () => <String, dynamic>{},
                        );
                        final rawOrg = comp['organization_id'] ?? comp['organisation_id'];
                        if (rawOrg != null) assignOrgId = int.tryParse(rawOrg.toString());
                      }
                      assignOrgId ??= Provider.of<CompanyProvider>(context, listen: false).currentOrgId;

                      final res = await _api.assignUserRole(
                        companyId: isOrgLevel ? null : selectedCompanyId,
                        userId: selectedUserId!,
                        organizationId: assignOrgId,
                        roleId: selectedRoleId,
                        startDate: startDate.toIso8601String(),
                        endDate: endDate?.toIso8601String(),
                        isActive: isActive,
                      );
                      if (res == null) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Failed to create assignment.'), backgroundColor: Colors.red),
                        );
                      } else {
                        try {
                          await Provider.of<CompanyProvider>(context, listen: false).refreshProfile(_api);
                        } catch (_) {}
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(isOrgLevel
                                ? 'User assigned to all companies in the organization.'
                                : 'User assigned to company successfully.'),
                            backgroundColor: Colors.teal,
                          ),
                        );
                      }
                    }
                  } catch (e) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Error: $e'), backgroundColor: Colors.red),
                    );
                  }
                  await _loadAllData();
                },
                child: Text(isEdit ? 'Save Changes' : 'Save Assignment'),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _toggleStatus(Map<String, dynamic> item) async {
    final urId = item['user_role_id'] is int ? item['user_role_id'] as int : int.parse(item['user_role_id'].toString());
    final currentStatus = item['is_active'] == true || item['is_active'] == 1;
    final newStatus = !currentStatus;

    setState(() => _isLoading = true);
    final res = await _api.updateUserRole(urId, isActive: newStatus);
    if (res != null) {
      try {
        await Provider.of<CompanyProvider>(context, listen: false).refreshProfile(_api);
      } catch (_) {}
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Assignment set to ${newStatus ? "Active" : "Inactive"}.'),
          backgroundColor: newStatus ? Colors.teal : Colors.orange,
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Failed to toggle status.'), backgroundColor: Colors.red),
      );
    }
    await _loadAllData();
  }

  Future<void> _deleteAssignment(Map<String, dynamic> item) async {
    final urId = item['user_role_id'] is int ? item['user_role_id'] as int : int.parse(item['user_role_id'].toString());
    final uname = item['username'] ?? 'User';
    final cname = item['company_name'] ?? 'Company';

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Revoke Company Assignment'),
        content: SingleChildScrollView(
          child: Text('Are you sure you want to revoke assignment to "$cname" from user "$uname"?'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Revoke'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      setState(() => _isLoading = true);
      final ok = await _api.deleteUserRole(urId);
      if (ok) {
        try {
          await Provider.of<CompanyProvider>(context, listen: false).refreshProfile(_api);
        } catch (_) {}
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Role assignment revoked successfully.'), backgroundColor: Colors.teal),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Failed to revoke role assignment.'), backgroundColor: Colors.red),
        );
      }
      await _loadAllData();
    }
  }

  @override
  Widget build(BuildContext context) {
    final cp = Provider.of<CompanyProvider>(context);
    final canAssignRole = cp.isSuperAdmin ||
        cp.hasPermission('settings.users', 'assign_role') ||
        cp.hasPermission('settings.users', 'manage') ||
        cp.hasPermission('users', 'manage') ||
        cp.hasPermission('settings.roles', 'manage');

    final visibleUsers = _users.where((u) {
      if (cp.isSuperAdmin || cp.currentOrgId == null) return true;
      final uid = u['id'] is int ? u['id'] as int : int.tryParse(u['id']?.toString() ?? '');
      return _orgIdForUser(uid) == cp.currentOrgId;
    }).toList();

    final filtered = _assignments.where((a) {
      if (!cp.isSuperAdmin && cp.currentOrgId != null) {
        final aOrgId = a['organization_id'] is int ? a['organization_id'] : int.tryParse(a['organization_id']?.toString() ?? '');
        if (aOrgId != null && aOrgId != cp.currentOrgId) return false;
      }
      if (!cp.isSuperAdmin && !cp.isOrgAdmin && cp.currentCompanyId != null) {
        final aCompId = a['company_id'] is int ? a['company_id'] : int.tryParse(a['company_id']?.toString() ?? '');
        if (aCompId != null && aCompId != cp.currentCompanyId) return false;
      }
      if (_filterUserId != null) {
        final uid = a['user_id'] is int ? a['user_id'] : int.tryParse(a['user_id']?.toString() ?? '');
        if (uid != _filterUserId) return false;
      }
      if (_filterCompanyId != null) {
        final cid = a['company_id'] is int ? a['company_id'] : int.tryParse(a['company_id']?.toString() ?? '');
        if (cid != _filterCompanyId) {
          // If assignment is org-level (cid == null), show it if it belongs to the same org as _filterCompanyId
          final aOrgId = a['organization_id'] is int ? a['organization_id'] : int.tryParse(a['organization_id']?.toString() ?? '');
          final compMatch = _companies.firstWhere(
            (c) => (c['id'] is int ? c['id'] : int.tryParse(c['id'].toString())) == _filterCompanyId,
            orElse: () => <String, dynamic>{},
          );
          final rawCompOrg = compMatch['organization_id'] ?? compMatch['organisation_id'];
          final compOrgId = rawCompOrg != null ? int.tryParse(rawCompOrg.toString()) : null;
          final isOrgLevelForSameOrg = cid == null && aOrgId != null && compOrgId != null && aOrgId == compOrgId;
          if (!isOrgLevelForSameOrg) return false;
        }
      }
      if (_searchQuery.trim().isNotEmpty) {
        final q = _searchQuery.trim().toLowerCase();
        final uname = a['username']?.toString().toLowerCase() ?? '';
        final rname = a['role_name']?.toString().toLowerCase() ?? '';
        final cname = a['company_name']?.toString().toLowerCase() ?? '';
        if (!uname.contains(q) && !rname.contains(q) && !cname.contains(q)) {
          return false;
        }
      }
      return true;
    }).toList();

    return CustomScaffold(
      title: 'User Role Assignments',
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(_error!, style: const TextStyle(color: Colors.red)),
                      const SizedBox(height: 12),
                      ElevatedButton.icon(
                        onPressed: _loadAllData,
                        icon: const Icon(Icons.refresh),
                        label: const Text('Retry'),
                      ),
                    ],
                  ),
                )
              : Column(
                  children: [
                    // --- Search and Filters Header ---
                    Container(
                      padding: const EdgeInsets.all(12),
                      color: Colors.grey.shade50,
                      child: Column(
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: SizedBox(
                                  height: 40,
                                  child: TextField(
                                    decoration: InputDecoration(
                                      hintText: 'Search user, role, company...',
                                      prefixIcon: const Icon(Icons.search, size: 20),
                                      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 0),
                                      border: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      filled: true,
                                      fillColor: Colors.white,
                                    ),
                                    onChanged: (val) => setState(() => _searchQuery = val),
                                  ),
                                ),
                              ),
                              if (canAssignRole) ...[
                                const SizedBox(width: 8),
                                ElevatedButton.icon(
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: Colors.teal,
                                    foregroundColor: Colors.white,
                                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                  ),
                                  onPressed: () => _showAddEditAssignmentDialog(),
                                  icon: const Icon(Icons.assignment_ind, size: 18),
                                  label: const Text('Assign User Role'),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              // User Filter
                              Expanded(
                                child: Builder(builder: (context) {
                                  final validUId = visibleUsers.any((u) =>
                                      (u['id'] is int ? u['id'] : int.tryParse(u['id'].toString())) == _filterUserId)
                                      ? _filterUserId
                                      : null;
                                  return DropdownButtonFormField<int?>(
                                    value: validUId,
                                    isExpanded: true,
                                    decoration: InputDecoration(
                                      labelText: 'Filter User',
                                      isDense: true,
                                      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                                      filled: true,
                                      fillColor: Colors.white,
                                    ),
                                    items: [
                                      const DropdownMenuItem<int?>(
                                        value: null,
                                        child: Text('All Users', style: TextStyle(fontWeight: FontWeight.bold)),
                                      ),
                                      ...visibleUsers.map((u) {
                                        final uid = u['id'] is int ? u['id'] as int : int.parse(u['id'].toString());
                                        final uname = u['username']?.toString() ?? 'User #$uid';
                                        return DropdownMenuItem<int?>(
                                          value: uid,
                                          child: Text(uname, overflow: TextOverflow.ellipsis),
                                        );
                                      }).toList(),
                                    ],
                                    onChanged: (val) => setState(() => _filterUserId = val),
                                  );
                                }),
                              ),
                              const SizedBox(width: 8),
                              // Company Filter
                              Expanded(
                                child: Builder(builder: (context) {
                                  final validCId = _companies.any((c) =>
                                      (c['id'] is int ? c['id'] : int.tryParse(c['id'].toString())) == _filterCompanyId)
                                      ? _filterCompanyId
                                      : null;
                                  return DropdownButtonFormField<int?>(
                                    value: validCId,
                                    isExpanded: true,
                                    decoration: InputDecoration(
                                      labelText: 'Filter Company',
                                      isDense: true,
                                      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                                      filled: true,
                                      fillColor: Colors.white,
                                    ),
                                    items: [
                                      const DropdownMenuItem<int?>(
                                        value: null,
                                        child: Text('All Companies', style: TextStyle(fontWeight: FontWeight.bold)),
                                      ),
                                      ..._companies.map((c) {
                                        final cid = c['id'] is int ? c['id'] as int : int.parse(c['id'].toString());
                                        final cname = c['name']?.toString() ?? c['company_name']?.toString() ?? 'Company #$cid';
                                        return DropdownMenuItem<int?>(
                                          value: cid,
                                          child: Text(cname, overflow: TextOverflow.ellipsis),
                                        );
                                      }).toList(),
                                    ],
                                    onChanged: (val) => setState(() => _filterCompanyId = val),
                                  );
                                }),
                              ),
                              const SizedBox(width: 8),
                              IconButton(
                                icon: const Icon(Icons.refresh, color: Colors.teal),
                                tooltip: 'Reload',
                                onPressed: _loadAllData,
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),

                    // --- Assignment List ---
                    Expanded(
                      child: filtered.isEmpty
                          ? Center(
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(Icons.assignment_ind_outlined, size: 64, color: Colors.grey.shade400),
                                  const SizedBox(height: 12),
                                  Text(
                                    _searchQuery.isNotEmpty || _filterCompanyId != null || _filterUserId != null
                                        ? 'No assignments match the filters.'
                                        : 'No user role assignments found.',
                                    style: TextStyle(color: Colors.grey.shade600, fontSize: 15),
                                  ),
                                  if (canAssignRole) ...[
                                    const SizedBox(height: 12),
                                    ElevatedButton.icon(
                                      style: ElevatedButton.styleFrom(backgroundColor: Colors.teal, foregroundColor: Colors.white),
                                      onPressed: () => _showAddEditAssignmentDialog(),
                                      icon: const Icon(Icons.add),
                                      label: const Text('Assign User Role'),
                                    ),
                                  ],
                                ],
                              ),
                            )
                          : ListView.builder(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                              itemCount: filtered.length,
                              itemBuilder: (context, idx) {
                                final a = filtered[idx];
                                final uname = a['username']?.toString() ?? 'User';
                                final rname = a['role_name']?.toString() ?? 'Role';
                                final cname = a['company_name']?.toString() ?? 'Company';
                                final isOrgAdmin = a['is_org_admin'] == true || a['is_org_admin'] == 1;
                                final isActive = a['is_active'] == true || a['is_active'] == 1;
                                final initial = uname.isNotEmpty ? uname[0].toUpperCase() : 'U';

                                final roleId = a['role_id'] is int ? a['role_id'] as int : int.tryParse(a['role_id']?.toString() ?? '');
                                final roleMap = _roles.firstWhere(
                                  (r) => (r['id'] is int ? r['id'] : int.tryParse(r['id']?.toString() ?? '')) == roleId ||
                                         r['name']?.toString().toLowerCase() == rname.toLowerCase(),
                                  orElse: () => <String, dynamic>{},
                                );
                                final rscope = (roleMap['scope'] ?? (isOrgAdmin ? 'organisation' : 'company')).toString().toLowerCase();
                                final isOrgScope = rscope == 'organisation' || rscope == 'organization';
                                final isSysScope = rscope == 'system' || rscope == 'global';
                                final permsCount = roleMap['permissions_count'] ?? (roleMap['permissions'] as List?)?.length ?? 0;

                                final cid = a['company_id'] is int ? a['company_id'] as int : int.tryParse(a['company_id']?.toString() ?? '');
                                final compMap = _companies.firstWhere(
                                  (c) => (c['id'] is int ? c['id'] : int.tryParse(c['id'].toString())) == cid,
                                  orElse: () => <String, dynamic>{},
                                );
                                final rawOrg = compMap['organization_id'] ?? compMap['organisation_id'] ?? a['organization_id'];
                                final orgName = compMap['organization_name']?.toString() ?? (rawOrg != null ? 'Org #$rawOrg' : null);

                                String dateText = 'Indefinite';
                                if (a['start_date'] != null) {
                                  try {
                                    final st = FormatService.formatDate(a['start_date'].toString());
                                    if (a['end_date'] != null) {
                                      final ed = FormatService.formatDate(a['end_date'].toString());
                                      dateText = '$st to $ed';
                                    } else {
                                      dateText = 'From $st';
                                    }
                                  } catch (_) {}
                                }

                                return Card(
                                  margin: const EdgeInsets.only(bottom: 8),
                                  elevation: 1,
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                  child: ListTile(
                                    leading: CircleAvatar(
                                      backgroundColor: isActive ? Colors.teal.shade50 : Colors.grey.shade200,
                                      child: Text(
                                        initial,
                                        style: TextStyle(
                                          fontWeight: FontWeight.bold,
                                          color: isActive ? Colors.teal.shade800 : Colors.grey.shade600,
                                        ),
                                      ),
                                    ),
                                    title: Wrap(
                                      crossAxisAlignment: WrapCrossAlignment.center,
                                      spacing: 8,
                                      runSpacing: 4,
                                      children: [
                                        Text(
                                          uname,
                                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                                        ),
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: Colors.blue.shade50,
                                            borderRadius: BorderRadius.circular(6),
                                            border: Border.all(color: Colors.blue.shade200),
                                          ),
                                          child: Text(
                                            rname,
                                            style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.blue.shade900),
                                          ),
                                        ),
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: isSysScope
                                                ? Colors.purple.shade50
                                                : isOrgScope
                                                    ? Colors.indigo.shade50
                                                    : Colors.teal.shade50,
                                            borderRadius: BorderRadius.circular(6),
                                            border: Border.all(
                                              color: isSysScope
                                                  ? Colors.purple.shade200
                                                  : isOrgScope
                                                      ? Colors.indigo.shade200
                                                      : Colors.teal.shade200,
                                            ),
                                          ),
                                          child: Text(
                                            isSysScope ? 'SYSTEM' : (isOrgScope ? 'ORG LEVEL' : 'COMPANY LEVEL'),
                                            style: TextStyle(
                                              fontSize: 9,
                                              fontWeight: FontWeight.bold,
                                              color: isSysScope
                                                  ? Colors.purple.shade800
                                                  : isOrgScope
                                                      ? Colors.indigo.shade800
                                                      : Colors.teal.shade800,
                                            ),
                                          ),
                                        ),
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: isActive ? Colors.green.shade50 : Colors.red.shade50,
                                            borderRadius: BorderRadius.circular(6),
                                            border: Border.all(color: isActive ? Colors.green.shade200 : Colors.red.shade200),
                                          ),
                                          child: Text(
                                            isActive ? 'ACTIVE' : 'INACTIVE',
                                            style: TextStyle(
                                              fontSize: 9,
                                              fontWeight: FontWeight.bold,
                                              color: isActive ? Colors.green.shade800 : Colors.red.shade800,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    subtitle: Padding(
                                      padding: const EdgeInsets.only(top: 4.0),
                                      child: Wrap(
                                        spacing: 12,
                                        runSpacing: 4,
                                        children: [
                                          Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(cid == null ? Icons.corporate_fare : Icons.domain, size: 13, color: Colors.grey.shade600),
                                              const SizedBox(width: 4),
                                              Text(
                                                cid == null ? 'All Companies (${orgName ?? 'Org Level'})' : cname,
                                                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: Colors.grey.shade800),
                                              ),
                                            ],
                                          ),
                                          Builder(builder: (context) {
                                            final cpAssign = Provider.of<CompanyProvider>(context, listen: false);
                                            final hasOrgAccess = cpAssign.isSuperAdmin || cpAssign.hasPermission('organisation', 'read') || cpAssign.hasPermission('organisation', 'manage');
                                            if (!hasOrgAccess || orgName == null || cid == null) return const SizedBox.shrink();
                                            return Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Icon(Icons.corporate_fare, size: 13, color: Colors.grey.shade600),
                                                const SizedBox(width: 4),
                                                Text(orgName, style: TextStyle(fontSize: 11, color: Colors.grey.shade700)),
                                              ],
                                            );
                                          }),
                                          Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(Icons.security, size: 13, color: Colors.grey.shade600),
                                              const SizedBox(width: 4),
                                              Text('$permsCount perms', style: TextStyle(fontSize: 11, color: Colors.grey.shade700)),
                                            ],
                                          ),
                                          Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(Icons.date_range, size: 13, color: Colors.grey.shade600),
                                              const SizedBox(width: 4),
                                              Text(dateText, style: TextStyle(fontSize: 11, color: Colors.grey.shade600)),
                                            ],
                                          ),
                                        ],
                                      ),
                                    ),
                                    trailing: PopupMenuButton<String>(
                                      icon: const Icon(Icons.more_vert),
                                      onSelected: (val) {
                                        if (val == 'permissions') _showEffectivePermissionsDialog(a);
                                        if (val == 'edit') _showAddEditAssignmentDialog(assignment: a);
                                        if (val == 'status') _toggleStatus(a);
                                        if (val == 'delete') _deleteAssignment(a);
                                      },
                                      itemBuilder: (ctx) => [
                                        const PopupMenuItem(
                                          value: 'permissions',
                                          child: Row(
                                            children: [
                                              Icon(Icons.security, color: Colors.teal, size: 18),
                                              SizedBox(width: 8),
                                              Text('View Permissions'),
                                            ],
                                          ),
                                        ),
                                        if (canAssignRole) ...[
                                          const PopupMenuItem(
                                            value: 'edit',
                                            child: Row(
                                              children: [
                                                Icon(Icons.edit, color: Colors.blue, size: 18),
                                                SizedBox(width: 8),
                                                Text('Edit Assignment'),
                                              ],
                                            ),
                                          ),
                                          PopupMenuItem(
                                            value: 'status',
                                            child: Row(
                                              children: [
                                                Icon(
                                                  isActive ? Icons.toggle_on : Icons.toggle_off,
                                                  color: isActive ? Colors.orange : Colors.green,
                                                  size: 18,
                                                ),
                                                SizedBox(width: 8),
                                                Text(isActive ? 'Deactivate' : 'Activate'),
                                              ],
                                            ),
                                          ),
                                          const PopupMenuDivider(),
                                          const PopupMenuItem(
                                            value: 'delete',
                                            child: Row(
                                              children: [
                                                Icon(Icons.delete, color: Colors.red, size: 18),
                                                SizedBox(width: 8),
                                                Text('Revoke Assignment'),
                                              ],
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                );
                              },
                            ),
                    ),
                  ],
                ),
    );
  }
}
