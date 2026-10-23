import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../services/api_service.dart';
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

  void _showAddEditAssignmentDialog({Map<String, dynamic>? assignment}) {
    final isEdit = assignment != null;

    // ── Helper: derive org_id from a user record + assignments ─────────────
    int? orgIdForUser(int? uid) {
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

    // ── Initial values ───────────────────────────────────────────────────────
    int? selectedUserId;
    if (assignment != null) {
      final rawUid = assignment['user_id'];
      selectedUserId = rawUid != null ? int.tryParse(rawUid.toString()) : null;
    }
    if (selectedUserId == null && _users.isNotEmpty) {
      selectedUserId = _users.first['id'] is int
          ? _users.first['id'] as int
          : int.parse(_users.first['id'].toString());
    }

    var allowedCompanies = companiesForUser(selectedUserId);

    int? selectedCompanyId;
    if (assignment != null) {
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
    }
    // Ensure selectedCompanyId is within allowedCompanies; default to first allowed company
    if (selectedCompanyId == null ||
        !allowedCompanies.any((c) =>
            (c['id'] is int ? c['id'] : int.tryParse(c['id'].toString())) == selectedCompanyId)) {
      selectedCompanyId = allowedCompanies.isNotEmpty
          ? (allowedCompanies.first['id'] is int
              ? allowedCompanies.first['id'] as int
              : int.tryParse(allowedCompanies.first['id'].toString()))
          : null;
    }

    int? selectedRoleId = assignment != null
        ? (assignment['role_id'] is int ? assignment['role_id'] as int : int.tryParse(assignment['role_id']?.toString() ?? ''))
        : (_roles.isNotEmpty ? (_roles.first['id'] is int ? _roles.first['id'] as int : int.tryParse(_roles.first['id'].toString())) : null);

    bool isOrgAdmin = assignment != null ? (assignment['is_org_admin'] == true || assignment['is_org_admin'] == 1) : false;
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
                      items: _users.map((u) {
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
                                // Re-derive org-scoped companies for the newly selected user
                                allowedCompanies = companiesForUser(val);
                                // Auto-select the user's own company_id if present in allowedCompanies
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
                              });
                            },
                    ),
                    const SizedBox(height: 12),

                    // ── Assign Company (auto-filtered by user's organization) ─
                    const Text('Assign Company *',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                    const SizedBox(height: 4),
                    DropdownButtonFormField<int>(
                      value: selectedCompanyId,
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
                    ),
                    const SizedBox(height: 12),

                    // ── Assign Role ─────────────────────────────────────────
                    const Text('Assign Role *',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                    const SizedBox(height: 4),
                    DropdownButtonFormField<int>(
                      value: selectedRoleId,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.shield, color: Colors.teal),
                        border: OutlineInputBorder(),
                        contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                      ),
                      items: _roles.map((r) {
                        final rid = r['id'] is int ? r['id'] as int : int.parse(r['id'].toString());
                        final rname = r['name']?.toString() ?? 'Role #$rid';
                        final rscope = r['scope']?.toString() ?? '';
                        return DropdownMenuItem<int>(
                          value: rid,
                          child: Text(
                            rscope.isNotEmpty ? '$rname ($rscope)' : rname,
                            overflow: TextOverflow.ellipsis,
                          ),
                        );
                      }).toList(),
                      onChanged: (val) => setDlgState(() => selectedRoleId = val),
                    ),
                    const SizedBox(height: 14),

                    // --- Validity Period (Start / End Date) ---
                    const Text('Validity Period', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: InkWell(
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
                              child: Text(_dateFormat.format(startDate), style: const TextStyle(fontSize: 13)),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: InkWell(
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
                                endDate != null ? _dateFormat.format(endDate!) : 'Indefinite',
                                style: TextStyle(
                                  fontSize: 13,
                                  color: endDate != null ? Colors.black87 : Colors.grey.shade600,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),

                    // --- Organization Admin Status Switch ---
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Organization Administrator Access',
                          style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                      subtitle: const Text(
                          'Grants organization-level administrative oversight across companies in this organization.',
                          style: TextStyle(fontSize: 11)),
                      value: isOrgAdmin,
                      activeColor: Colors.teal,
                      onChanged: (val) => setDlgState(() => isOrgAdmin = val),
                    ),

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
                  if (selectedUserId == null || selectedCompanyId == null) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Please select both User and Company.')),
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
                        isOrgAdmin: isOrgAdmin,
                        startDate: startDate.toIso8601String(),
                        endDate: endDate?.toIso8601String(),
                        isActive: isActive,
                      );
                      if (res == null) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Failed to update assignment.'), backgroundColor: Colors.red),
                        );
                      } else {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Assignment updated successfully.'), backgroundColor: Colors.teal),
                        );
                      }
                    } else {
                      final res = await _api.assignUserRole(
                        companyId: selectedCompanyId!,
                        userId: selectedUserId!,
                        organizationId: orgIdForUser(selectedUserId),
                        roleId: selectedRoleId,
                        isOrgAdmin: isOrgAdmin,
                        startDate: startDate.toIso8601String(),
                        endDate: endDate?.toIso8601String(),
                        isActive: isActive,
                      );
                      if (res == null) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Failed to create assignment.'), backgroundColor: Colors.red),
                        );
                      } else {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('User assigned to company successfully.'), backgroundColor: Colors.teal),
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
                child: Text(isEdit ? 'Save Changes' : 'Assign Company'),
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
        content: Text('Are you sure you want to revoke assignment to "$cname" from user "$uname"?'),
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
    final filtered = _assignments.where((a) {
      if (_filterCompanyId != null) {
        final cid = a['company_id'] is int ? a['company_id'] : int.tryParse(a['company_id']?.toString() ?? '');
        if (cid != _filterCompanyId) return false;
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
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              // Company Filter
                              Expanded(
                                child: DropdownButtonFormField<int?>(
                                  value: _filterCompanyId,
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
                                        child: Text(cname),
                                      );
                                    }).toList(),
                                  ],
                                  onChanged: (val) => setState(() => _filterCompanyId = val),
                                ),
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
                                    _searchQuery.isNotEmpty || _filterCompanyId != null
                                        ? 'No assignments match the filters.'
                                        : 'No user role assignments found.',
                                    style: TextStyle(color: Colors.grey.shade600, fontSize: 15),
                                  ),
                                  const SizedBox(height: 12),
                                  ElevatedButton.icon(
                                    style: ElevatedButton.styleFrom(backgroundColor: Colors.teal, foregroundColor: Colors.white),
                                    onPressed: () => _showAddEditAssignmentDialog(),
                                    icon: const Icon(Icons.add),
                                    label: const Text('Assign User Role'),
                                  ),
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

                                String dateText = 'Indefinite';
                                if (a['start_date'] != null) {
                                  try {
                                    final st = _dateFormat.format(DateTime.parse(a['start_date'].toString()));
                                    if (a['end_date'] != null) {
                                      final ed = _dateFormat.format(DateTime.parse(a['end_date'].toString()));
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
                                        if (isOrgAdmin)
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: Colors.purple.shade50,
                                              borderRadius: BorderRadius.circular(6),
                                              border: Border.all(color: Colors.purple.shade200),
                                            ),
                                            child: const Text(
                                              'ORG ADMIN',
                                              style: TextStyle(fontSize: 9, fontWeight: FontWeight.bold, color: Colors.purple),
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
                                        runSpacing: 2,
                                        children: [
                                          Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(Icons.domain, size: 13, color: Colors.grey.shade600),
                                              const SizedBox(width: 4),
                                              Text(cname, style: TextStyle(fontSize: 12, color: Colors.grey.shade800)),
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
                                        if (val == 'edit') _showAddEditAssignmentDialog(assignment: a);
                                        if (val == 'status') _toggleStatus(a);
                                        if (val == 'delete') _deleteAssignment(a);
                                      },
                                      itemBuilder: (ctx) => [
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
