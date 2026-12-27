import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../providers/company_provider.dart';
import '../../services/api_service.dart';
import '../../widgets/custom_scaffold.dart';
import '../../widgets/form_validation_helper.dart';

class RoleManagementScreen extends StatefulWidget {
  const RoleManagementScreen({Key? key}) : super(key: key);

  @override
  State<RoleManagementScreen> createState() => _RoleManagementScreenState();
}

class _RoleManagementScreenState extends State<RoleManagementScreen> {
  final ApiService _api = ApiService();
  bool _isLoading = true;
  String? _error;

  List<Map<String, dynamic>> _roles = [];
  List<Map<String, dynamic>> _allPermissions = [];
  List<Map<String, dynamic>> _organisations = [];
  String _searchQuery = '';

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final roles = await _api.fetchRoles();
      final permissions = await _api.fetchSystemPermissions();
      final orgs = await _api.fetchOrganisations();
      setState(() {
        _roles = roles;
        _allPermissions = permissions;
        _organisations = orgs;
        _isLoading = false;
      });
    } catch (e) {
      setState(() {
        _error = 'Failed to load roles: $e';
        _isLoading = false;
      });
    }
  }

  void _showCreateRoleDialog() {
    if (_organisations.isEmpty) {
      _api.fetchOrganisations().then((orgs) {
        if (mounted) setState(() => _organisations = orgs);
      }).catchError((_) {});
    }
    final cp = Provider.of<CompanyProvider>(context, listen: false);
    final hasOrgManage = cp.isSuperAdmin || cp.hasPermission('organisation', 'manage');
    final isSuperAdmin = cp.isSuperAdmin;

    final nameCtrl = TextEditingController();
    String selectedScope = isSuperAdmin
        ? (_organisations.isNotEmpty ? 'organisation' : 'system')
        : (hasOrgManage ? 'organisation' : 'company');
    int? selectedOrgId = _organisations.isNotEmpty
        ? (_organisations.first['id'] is int ? _organisations.first['id'] as int : int.tryParse(_organisations.first['id'].toString()))
        : cp.currentOrgId;
    bool isActive = true;
    final coordinator = FormValidationCoordinator();

    showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          if (_organisations.isEmpty) {
            _api.fetchOrganisations().then((orgs) {
              if (mounted) setState(() => _organisations = orgs);
              if (ctx.mounted && selectedOrgId == null && orgs.isNotEmpty) {
                setDialogState(() {
                  selectedOrgId = orgs.first['id'] is int ? orgs.first['id'] as int : int.tryParse(orgs.first['id'].toString());
                });
              }
            }).catchError((_) {});
          }
          final screenWidth = MediaQuery.of(context).size.width;
          final dialogWidth = math.min(500.0, math.max(260.0, screenWidth - 72.0));

          return AlertDialog(
            insetPadding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 24.0),
            contentPadding: const EdgeInsets.fromLTRB(16.0, 16.0, 16.0, 12.0),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: Row(
              children: [
                Icon(Icons.shield, color: Theme.of(context).primaryColor),
                const SizedBox(width: 8),
                const Expanded(child: Text('Create Role', overflow: TextOverflow.ellipsis)),
              ],
            ),
            content: SizedBox(
              width: dialogWidth,
              child: SingleChildScrollView(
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
                      TextFormField(
                        controller: nameCtrl,
                        decoration: appInputDecoration(
                          label: 'Role Name',
                          required: true,
                          hintText: 'e.g. Sales Manager, Quality Auditor',
                          prefixIcon: const Icon(Icons.badge_outlined),
                          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                        ),
                        validator: (v) => (v == null || v.trim().isEmpty) ? 'Role Name is required.' : null,
                      ),
                      const SizedBox(height: 12),
                      // Scope Selection Dropdown (includes System, Organisation, and Company)
                      DropdownButtonFormField<String>(
                        value: selectedScope,
                        isExpanded: true,
                        decoration: appInputDecoration(
                          label: 'Scope',
                          required: true,
                          prefixIcon: const Icon(Icons.layers_outlined, color: Colors.teal),
                          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                        ),
                        items: [
                          if (isSuperAdmin)
                            const DropdownMenuItem(
                              value: 'system',
                              child: Text('System Level (Global / Platform-wide)', overflow: TextOverflow.ellipsis),
                            ),
                          if (hasOrgManage)
                            const DropdownMenuItem(
                              value: 'organisation',
                              child: Text('Organisation Level (All companies in Org)', overflow: TextOverflow.ellipsis),
                            ),
                          const DropdownMenuItem(
                            value: 'company',
                            child: Text('Company Level (Company-specific)', overflow: TextOverflow.ellipsis),
                          ),
                          const DropdownMenuItem(
                            value: 'read_only',
                            child: Text('Read Only (View-only access)', overflow: TextOverflow.ellipsis),
                          ),
                        ],
                        validator: (v) => AppValidators.requiredDropdown(v, 'Scope'),
                        onChanged: (val) {
                          if (val != null) {
                            setDialogState(() {
                              selectedScope = val;
                              if (val != 'system' && selectedOrgId == null && _organisations.isNotEmpty) {
                                selectedOrgId = _organisations.first['id'] is int
                                    ? _organisations.first['id'] as int
                                    : int.tryParse(_organisations.first['id'].toString());
                              }
                            });
                            coordinator.onFormChanged();
                          }
                        },
                      ),
                      const SizedBox(height: 12),
                      if (hasOrgManage && selectedScope != 'system') ...[
                        if (_organisations.isEmpty)
                          Container(
                            padding: const EdgeInsets.all(10),
                            margin: const EdgeInsets.only(bottom: 12),
                            decoration: BoxDecoration(
                              color: Colors.amber.shade50,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: Colors.amber.shade300),
                            ),
                            child: const Row(
                              children: [
                                Icon(Icons.warning_amber_rounded, color: Colors.orange, size: 20),
                                SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    'No organizations found. Please select System Level scope or create an Organization first.',
                                    style: TextStyle(fontSize: 12, color: Colors.black87),
                                  ),
                                ),
                              ],
                            ),
                          )
                        else ...[
                          DropdownButtonFormField<int>(
                            value: _organisations.any((o) => (o['id'] is int ? o['id'] : int.tryParse(o['id'].toString())) == selectedOrgId)
                                ? selectedOrgId
                                : (_organisations.first['id'] is int
                                    ? _organisations.first['id'] as int
                                    : int.tryParse(_organisations.first['id'].toString())),
                            isExpanded: true,
                            decoration: appInputDecoration(
                              label: 'Organization',
                              required: true,
                              prefixIcon: const Icon(Icons.corporate_fare, color: Colors.teal),
                              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                            ),
                            items: _organisations.map((org) {
                              final id = org['id'] is int ? org['id'] as int : int.parse(org['id'].toString());
                              return DropdownMenuItem<int>(
                                value: id,
                                child: Text(
                                  org['name']?.toString() ?? 'Org #$id',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              );
                            }).toList(),
                            validator: (v) => AppValidators.requiredDropdown(v, 'Organization'),
                            onChanged: (val) {
                              if (val != null) {
                                setDialogState(() => selectedOrgId = val);
                                coordinator.onFormChanged();
                              }
                            },
                          ),
                          const SizedBox(height: 12),
                        ],
                      ],
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Is Active', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                        subtitle: const Text('Enable or disable this role for assignments', style: TextStyle(fontSize: 12)),
                        value: isActive,
                        activeColor: Colors.teal,
                        onChanged: (val) => setDialogState(() => isActive = val),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
              ElevatedButton(
                onPressed: () async {
                  if (!await coordinator.validateAndFocus()) {
                    setDialogState(() {});
                    return;
                  }
                  final name = nameCtrl.text.trim();
                  if (selectedScope != 'system') {
                    if (_organisations.isEmpty) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('No organizations found. Please select System Level scope or create an Organization first.'),
                          backgroundColor: Colors.orange,
                        ),
                      );
                      return;
                    }
                    selectedOrgId ??= (_organisations.first['id'] is int
                        ? _organisations.first['id'] as int
                        : int.tryParse(_organisations.first['id'].toString()));
                    if (selectedOrgId == null) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Please select an organization.')),
                      );
                      return;
                    }
                  }
                  final messenger = ScaffoldMessenger.of(context);
                  Navigator.pop(ctx);
                  setState(() => _isLoading = true);

                  try {
                    final res = await _api.createRole(
                      name: name,
                      code: name.toLowerCase().replaceAll(RegExp(r'\s+'), '_'),
                      scope: selectedScope,
                      organisationId: selectedScope != 'system' ? selectedOrgId : null,
                      companyId: null,
                      companyIds: null,
                      isActive: isActive,
                    );
                    if (res != null) {
                      messenger.showSnackBar(
                        SnackBar(content: Text('Role "$name" created successfully.'), backgroundColor: Colors.teal),
                      );
                    } else {
                      messenger.showSnackBar(
                        const SnackBar(content: Text('Failed to create role.'), backgroundColor: Colors.red),
                      );
                    }
                  } catch (e) {
                    final msg = e.toString().replaceFirst(RegExp(r'^Exception:\s*'), '');
                    messenger.showSnackBar(
                      SnackBar(content: Text('Failed to create role: $msg'), backgroundColor: Colors.red),
                    );
                  } finally {
                    await _loadData();
                  }
                },
                child: const Text('Create Role'),
              ),
            ],
          );
        },
      ),
    ).whenComplete(() {
      coordinator.dispose();
      nameCtrl.dispose();
    });
  }

  void _showEditRoleDialog(Map<String, dynamic> role) async {
    final cp = Provider.of<CompanyProvider>(context, listen: false);
    final hasOrgManage = cp.isSuperAdmin || cp.hasPermission('organisation', 'manage');
    if (_organisations.isEmpty) {
      _organisations = await _api.fetchOrganisations();
    }
    final roleId = role['id'] is int ? role['id'] as int : int.parse(role['id'].toString());
    final nameCtrl = TextEditingController(text: role['role_name']?.toString() ?? role['name']?.toString() ?? '');
    int? selectedOrgId = role['organisation_id'] is int
        ? role['organisation_id'] as int
        : int.tryParse(role['organisation_id']?.toString() ?? '');

    if (selectedOrgId == null && _organisations.isNotEmpty) {
      selectedOrgId = _organisations.first['id'] is int
          ? _organisations.first['id'] as int
          : int.parse(_organisations.first['id'].toString());
    }

    bool isActive = (role['is_active'] != false && role['isactive'] != false);

    if (!mounted) {
      nameCtrl.dispose();
      return;
    }
    final coordinator = FormValidationCoordinator();

    showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final screenWidth = MediaQuery.of(context).size.width;
          final dialogWidth = math.min(500.0, math.max(260.0, screenWidth - 72.0));

          return AlertDialog(
            insetPadding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 24.0),
            contentPadding: const EdgeInsets.fromLTRB(16.0, 16.0, 16.0, 12.0),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: Row(
              children: [
                Icon(Icons.edit, color: Theme.of(context).primaryColor),
                const SizedBox(width: 8),
                Expanded(child: Text('Edit Role: ${role['name'] ?? ''}', overflow: TextOverflow.ellipsis)),
              ],
            ),
            content: SizedBox(
              width: dialogWidth,
              child: SingleChildScrollView(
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
                      if (hasOrgManage && _organisations.isNotEmpty && role['scope'] != 'system') ...[
                        DropdownButtonFormField<int>(
                          value: _organisations.any((o) => (o['id'] is int ? o['id'] : int.tryParse(o['id'].toString())) == selectedOrgId)
                              ? selectedOrgId
                              : (_organisations.first['id'] is int
                                  ? _organisations.first['id'] as int
                                  : int.tryParse(_organisations.first['id'].toString())),
                          isExpanded: true,
                          decoration: appInputDecoration(
                            label: 'Organization',
                            required: true,
                            prefixIcon: const Icon(Icons.corporate_fare, color: Colors.teal),
                            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                          ),
                          items: _organisations.map((org) {
                            final id = org['id'] is int ? org['id'] as int : int.parse(org['id'].toString());
                            return DropdownMenuItem<int>(
                              value: id,
                              child: Text(
                                org['name']?.toString() ?? 'Org #$id',
                                overflow: TextOverflow.ellipsis,
                              ),
                            );
                          }).toList(),
                          validator: (v) => AppValidators.requiredDropdown(v, 'Organization'),
                          onChanged: (val) {
                            if (val != null) {
                              setDialogState(() => selectedOrgId = val);
                              coordinator.onFormChanged();
                            }
                          },
                        ),
                        const SizedBox(height: 12),
                      ],
                      TextFormField(
                        controller: nameCtrl,
                        decoration: appInputDecoration(
                          label: 'Role Name',
                          required: true,
                          hintText: 'Enter role name',
                          prefixIcon: const Icon(Icons.badge_outlined),
                          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                        ),
                        validator: (v) => (v == null || v.trim().isEmpty) ? 'Role Name is required.' : null,
                      ),
                      const SizedBox(height: 12),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Is Active', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                        subtitle: const Text('Enable or disable this role for assignments', style: TextStyle(fontSize: 12)),
                        value: isActive,
                        activeColor: Colors.teal,
                        onChanged: (val) => setDialogState(() => isActive = val),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
              ElevatedButton(
                onPressed: () async {
                  if (!await coordinator.validateAndFocus()) {
                    setDialogState(() {});
                    return;
                  }
                  final name = nameCtrl.text.trim();
                  if (selectedOrgId == null && role['scope'] != 'system') {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Please select an organization.')),
                    );
                    return;
                  }
                  Navigator.pop(ctx);
                  setState(() => _isLoading = true);

                  final res = await _api.updateRole(
                    roleId,
                    name: name,
                    organisationId: selectedOrgId,
                    isActive: isActive,
                  );
                  if (res == null) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Failed to update role.'), backgroundColor: Colors.red),
                    );
                  } else {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Role "$name" updated successfully.'), backgroundColor: Colors.teal),
                    );
                  }
                  await _loadData();
                },
                child: const Text('Save Changes'),
              ),
            ],
          );
        },
      ),
    );
  }

  void _showPermissionMatrixDialog(Map<String, dynamic> role) async {
    final roleId = role['id'] is int ? role['id'] as int : int.parse(role['id'].toString());
    final roleName = role['name']?.toString() ?? 'Role';
    final isSuperAdmin = roleName == 'SuperAdmin';

    // Fetch existing granted permission IDs
    final grantedIds = await _api.fetchRolePermissions(roleId);
    final selectedPermissionIds = Set<int>.from(grantedIds);

    // Group permissions by module (excluding export action)
    final moduleMap = <String, List<Map<String, dynamic>>>{};
    final cpMatrix = Provider.of<CompanyProvider>(context, listen: false);
    final hasOrgManageMatrix = cpMatrix.isSuperAdmin || cpMatrix.hasPermission('organisation', 'manage');
    for (final p in _allPermissions) {
      final act = p['action']?.toString().toLowerCase() ?? '';
      final code = p['permission_code']?.toString().toLowerCase() ?? p['code']?.toString().toLowerCase() ?? '';
      if (act == 'export' || code.contains('.export')) continue;
      final mod = p['module']?.toString() ?? 'other';
      final modLower = mod.toLowerCase();
      if (!hasOrgManageMatrix && (modLower == 'organisation' || modLower == 'organization' || modLower == 'org')) {
        continue;
      }
      moduleMap.putIfAbsent(mod, () => []).add(p);
    }

    if (!mounted) return;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setMatrixState) {
        final screenWidth = MediaQuery.of(context).size.width;
        final dialogWidth = math.min(720.0, math.max(260.0, screenWidth - 72.0));

        return AlertDialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 24.0),
          contentPadding: const EdgeInsets.fromLTRB(16.0, 16.0, 16.0, 8.0),
          titlePadding: const EdgeInsets.fromLTRB(16.0, 16.0, 16.0, 0),
          actionsPadding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 12.0),
          actionsOverflowButtonSpacing: 8,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Row(
            children: [
              Icon(Icons.security, color: Theme.of(context).primaryColor),
              const SizedBox(width: 8),
              Expanded(
                child: Text('Permission Matrix: $roleName', overflow: TextOverflow.ellipsis),
              ),
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.blue.shade50,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '${selectedPermissionIds.length} granted',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.blue.shade800),
                ),
              ),
            ],
          ),
          content: isSuperAdmin
              ? const SizedBox(
                  height: 120,
                  child: Center(
                    child: Text(
                      'SuperAdmin has unrestricted access (*:*) across all modules and cannot be modified.',
                      style: TextStyle(fontWeight: FontWeight.bold, color: Colors.indigo),
                      textAlign: TextAlign.center,
                    ),
                  ),
                )
              : SizedBox(
                  width: dialogWidth,
                  height: math.min(520.0, MediaQuery.of(context).size.height * 0.7),
                  child: ListView(
                    children: moduleMap.entries.map((entry) {
                      final moduleName = entry.key;
                      final perms = entry.value;

                      return Card(
                        margin: const EdgeInsets.only(bottom: 8),
                        elevation: 1,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        child: Padding(
                          padding: const EdgeInsets.all(12.0),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Expanded(
                                    child: Text(
                                      moduleName.toUpperCase(),
                                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      TextButton(
                                        onPressed: () {
                                          setMatrixState(() {
                                            for (final p in perms) {
                                              selectedPermissionIds.add(p['id'] as int);
                                            }
                                          });
                                        },
                                        child: const Text('Select All', style: TextStyle(fontSize: 12)),
                                      ),
                                      TextButton(
                                        onPressed: () {
                                          setMatrixState(() {
                                            for (final p in perms) {
                                              selectedPermissionIds.remove(p['id'] as int);
                                            }
                                          });
                                        },
                                        child: const Text('Clear', style: TextStyle(fontSize: 12)),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                              const Divider(height: 8),
                              Wrap(
                                spacing: 8,
                                runSpacing: 4,
                                children: perms.map((p) {
                                  final pid = p['id'] as int;
                                  final action = p['action']?.toString() ?? '';
                                  final isChecked = selectedPermissionIds.contains(pid);

                                  return FilterChip(
                                    label: Text(action),
                                    selected: isChecked,
                                    selectedColor: Colors.blue.shade100,
                                    checkmarkColor: Colors.blue.shade900,
                                    onSelected: (selected) {
                                      setMatrixState(() {
                                        if (selected) {
                                          selectedPermissionIds.add(pid);
                                        } else {
                                          selectedPermissionIds.remove(pid);
                                        }
                                      });
                                    },
                                  );
                                }).toList(),
                              ),
                            ],
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
            if (!isSuperAdmin)
              ElevatedButton.icon(
                icon: const Icon(Icons.save),
                label: const Text('Save Permissions'),
                onPressed: () async {
                  Navigator.pop(ctx);
                  setState(() => _isLoading = true);
                  final ok = await _api.updateRolePermissions(roleId, selectedPermissionIds.toList());
                  setState(() => _isLoading = false);
                  if (ok) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Permissions updated for "$roleName"!'), backgroundColor: Colors.green),
                    );
                  }
                },
              ),
          ],
        );
      },
    ),
  );
}

  @override
  Widget build(BuildContext context) {
    final filtered = _roles.where((r) {
      final q = _searchQuery.toLowerCase();
      final n = (r['name']?.toString() ?? '').toLowerCase();
      final c = (r['code']?.toString() ?? '').toLowerCase();
      final s = (r['scope']?.toString() ?? '').toLowerCase();
      return n.contains(q) || c.contains(q) || s.contains(q);
    }).toList();

    return CustomScaffold(
      title: 'Role & Permission',
      body: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          children: [
            // Responsive Top Action & Search Bar (Prevents Overflow)
            Card(
              elevation: 2,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final cpNav = Provider.of<CompanyProvider>(context, listen: false);
                    final canManageRoles = cpNav.isSuperAdmin ||
                        cpNav.hasPermission('settings.roles', 'manage') ||
                        cpNav.hasPermission('roles', 'manage');

                    if (constraints.maxWidth < 600) {
                      return Column(
                        children: [
                          TextField(
                            decoration: const InputDecoration(
                              hintText: 'Search roles...',
                              prefixIcon: Icon(Icons.search),
                              border: InputBorder.none,
                            ),
                            onChanged: (val) => setState(() => _searchQuery = val),
                          ),
                          const Divider(height: 8),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              if (canManageRoles)
                                ElevatedButton.icon(
                                  icon: const Icon(Icons.add_moderator),
                                  label: const Text('Create Role'),
                                  onPressed: _showCreateRoleDialog,
                                )
                              else
                                const SizedBox.shrink(),
                              IconButton(
                                icon: const Icon(Icons.refresh),
                                tooltip: 'Refresh',
                                onPressed: _loadData,
                              ),
                            ],
                          ),
                        ],
                      );
                    }
                    return Row(
                      children: [
                        Expanded(
                          child: TextField(
                            decoration: const InputDecoration(
                              hintText: 'Search roles by name, code or scope...',
                              prefixIcon: Icon(Icons.search),
                              border: InputBorder.none,
                            ),
                            onChanged: (val) => setState(() => _searchQuery = val),
                          ),
                        ),
                        if (canManageRoles) ...[
                          ElevatedButton.icon(
                            icon: const Icon(Icons.add_moderator),
                            label: const Text('Create Role'),
                            onPressed: _showCreateRoleDialog,
                          ),
                          const SizedBox(width: 8),
                        ],
                        IconButton(
                          icon: const Icon(Icons.refresh),
                          tooltip: 'Refresh',
                          onPressed: _loadData,
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
            const SizedBox(height: 16),

            // Role Cards List
            Expanded(
              child: _isLoading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(_error!, style: const TextStyle(color: Colors.red)),
                              const SizedBox(height: 12),
                              ElevatedButton(onPressed: _loadData, child: const Text('Retry')),
                            ],
                          ),
                        )
                      : filtered.isEmpty
                          ? Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.shield_outlined, size: 64, color: Colors.grey.shade400),
                                  const SizedBox(height: 12),
                                  const Text('No roles found.', style: TextStyle(fontSize: 16, color: Colors.grey)),
                                ],
                              ),
                            )
                          : ListView.builder(
                              itemCount: filtered.length,
                              itemBuilder: (ctx, idx) {
                                final role = filtered[idx];
                                final roleName = role['role_name']?.toString() ?? role['name']?.toString() ?? 'Role';
                                final roleId = role['id'] is int ? role['id'] as int : int.parse(role['id'].toString());
                                final isActive = (role['is_active'] != false && role['isactive'] != false);
                                final orgId = role['organisation_id'] is int
                                    ? role['organisation_id'] as int
                                    : int.tryParse(role['organisation_id']?.toString() ?? '');
                                final orgMap = _organisations.firstWhere(
                                  (o) => (o['id'] is int ? o['id'] : int.tryParse(o['id'].toString())) == orgId,
                                  orElse: () => <String, dynamic>{},
                                );
                                final orgName = orgMap['name']?.toString() ?? (orgId != null ? 'Org #$orgId' : 'Global');

                                return Card(
                                  elevation: 2,
                                  margin: const EdgeInsets.only(bottom: 12),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                  child: Padding(
                                    padding: const EdgeInsets.all(16.0),
                                    child: LayoutBuilder(
                                      builder: (context, cardConstraints) {
                                        final isCompact = cardConstraints.maxWidth < 580;
                                        final roleInfo = Row(
                                          crossAxisAlignment: CrossAxisAlignment.center,
                                          children: [
                                            CircleAvatar(
                                              radius: 22,
                                              backgroundColor: isActive ? Colors.teal.shade50 : Colors.grey.shade100,
                                              child: Icon(
                                                Icons.shield,
                                                color: isActive ? Colors.teal.shade700 : Colors.grey,
                                                size: 22,
                                              ),
                                            ),
                                            const SizedBox(width: 14),
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment: CrossAxisAlignment.start,
                                                children: [
                                                  Wrap(
                                                    crossAxisAlignment: WrapCrossAlignment.center,
                                                    spacing: 8,
                                                    runSpacing: 4,
                                                    children: [
                                                      Text(
                                                        roleName,
                                                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                                                      ),
                                                      Container(
                                                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                                        decoration: BoxDecoration(
                                                          color: isActive ? Colors.green.shade50 : Colors.red.shade50,
                                                          borderRadius: BorderRadius.circular(10),
                                                          border: Border.all(
                                                            color: isActive ? Colors.green.shade200 : Colors.red.shade200,
                                                          ),
                                                        ),
                                                        child: Text(
                                                          isActive ? 'ACTIVE' : 'INACTIVE',
                                                          style: TextStyle(
                                                            fontSize: 10,
                                                            fontWeight: FontWeight.bold,
                                                            color: isActive ? Colors.green.shade800 : Colors.red.shade800,
                                                          ),
                                                        ),
                                                      ),
                                                      Builder(builder: (_) {
                                                        final scopeStr = (role['scope'] ?? 'company').toString().toLowerCase();
                                                        Color bg;
                                                        Color fg;
                                                        String lbl;
                                                        if (scopeStr == 'system') {
                                                          bg = Colors.purple.shade50;
                                                          fg = Colors.purple.shade700;
                                                          lbl = 'System Level';
                                                        } else if (scopeStr == 'organisation' || scopeStr == 'organization') {
                                                          bg = Colors.indigo.shade50;
                                                          fg = Colors.indigo.shade700;
                                                          lbl = 'Organization Level';
                                                        } else if (scopeStr == 'read_only' || scopeStr == 'readonly') {
                                                          bg = Colors.orange.shade50;
                                                          fg = Colors.orange.shade800;
                                                          lbl = 'Read Only';
                                                        } else {
                                                          bg = Colors.teal.shade50;
                                                          fg = Colors.teal.shade700;
                                                          lbl = 'Company Level';
                                                        }
                                                        return Container(
                                                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                                          decoration: BoxDecoration(
                                                            color: bg,
                                                            borderRadius: BorderRadius.circular(10),
                                                            border: Border.all(color: fg.withOpacity(0.3)),
                                                          ),
                                                          child: Text(
                                                            lbl,
                                                            style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: fg),
                                                          ),
                                                        );
                                                      }),
                                                    ],
                                                  ),
                                                  const SizedBox(height: 6),
                                                  Builder(builder: (context) {
                                                    final cpCard = Provider.of<CompanyProvider>(context, listen: false);
                                                    final hasOrgAccessCard = cpCard.isSuperAdmin || cpCard.hasPermission('organisation', 'read') || cpCard.hasPermission('organisation', 'manage');
                                                    if (!hasOrgAccessCard) return const SizedBox.shrink();
                                                    return Row(
                                                      children: [
                                                        const Icon(Icons.corporate_fare, size: 14, color: Colors.blueGrey),
                                                        const SizedBox(width: 4),
                                                        Expanded(
                                                          child: Text(
                                                            'Organization: $orgName',
                                                            style: TextStyle(fontSize: 12, color: Colors.blueGrey.shade800, fontWeight: FontWeight.w500),
                                                            overflow: TextOverflow.ellipsis,
                                                          ),
                                                        ),
                                                      ],
                                                    );
                                                  }),
                                                ],
                                              ),
                                            ),
                                          ],
                                        );

                                        final cp = Provider.of<CompanyProvider>(context, listen: false);
                                        final isSuper = cp.isSuperAdmin;
                                        final rScope = (role['scope'] ?? '').toString().toLowerCase();
                                        final rOrgId = role['organisation_id'] ?? role['organization_id'];
                                        final isSystemRole = rScope == 'system' || rOrgId == null;
                                        final isSelfRole = !isSuper && (
                                          roleName.toLowerCase() == (cp.currentRole ?? '').toLowerCase() ||
                                          roleName.toLowerCase() == (cp.userGlobalRole ?? '').toLowerCase()
                                        );
                                        final canManageRoles = isSuper ||
                                          cp.hasPermission('settings.roles', 'manage') ||
                                          cp.hasPermission('roles', 'manage');
                                        final canModifyThisRole = canManageRoles && (!isSystemRole && !isSelfRole && !cp.isReadOnly);

                                        final actions = Wrap(
                                          spacing: 6,
                                          runSpacing: 4,
                                          crossAxisAlignment: WrapCrossAlignment.center,
                                          children: [
                                            if (canModifyThisRole)
                                              ElevatedButton.icon(
                                                icon: const Icon(Icons.grid_view, size: 15),
                                                label: const Text('Permissions'),
                                                style: ElevatedButton.styleFrom(
                                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                                ),
                                                onPressed: () => _showPermissionMatrixDialog(role),
                                              )
                                            else
                                              Container(
                                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                                decoration: BoxDecoration(
                                                  color: Colors.amber.shade50,
                                                  borderRadius: BorderRadius.circular(6),
                                                  border: Border.all(color: Colors.amber.shade300),
                                                ),
                                                child: Row(
                                                  mainAxisSize: MainAxisSize.min,
                                                  children: [
                                                    Icon(Icons.lock, size: 14, color: Colors.amber.shade900),
                                                    const SizedBox(width: 4),
                                                    Text(
                                                      isSelfRole ? 'Your Role (Locked)' : 'System Protected',
                                                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.amber.shade900),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            if (canModifyThisRole) ...[
                                              IconButton(
                                                icon: const Icon(Icons.edit, color: Colors.blue, size: 20),
                                                tooltip: 'Edit Role',
                                                onPressed: () => _showEditRoleDialog(role),
                                              ),
                                              IconButton(
                                                icon: const Icon(Icons.delete_outline, color: Colors.red, size: 20),
                                                tooltip: 'Delete Role',
                                                onPressed: () async {
                                                  final confirm = await showDialog<bool>(
                                                    context: context,
                                                    builder: (dCtx) => AlertDialog(
                                                      title: Text('Delete Role "$roleName"?'),
                                                      content: const SingleChildScrollView(
                                                        child: Text('This action will delete the role and its permission mappings.'),
                                                      ),
                                                      actions: [
                                                        TextButton(onPressed: () => Navigator.pop(dCtx, false), child: const Text('Cancel')),
                                                        ElevatedButton(
                                                          style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
                                                          onPressed: () => Navigator.pop(dCtx, true),
                                                          child: const Text('Delete', style: TextStyle(color: Colors.white)),
                                                        ),
                                                      ],
                                                    ),
                                                  );
                                                  if (confirm == true) {
                                                    setState(() => _isLoading = true);
                                                    await _api.deleteRole(roleId);
                                                    await _loadData();
                                                  }
                                                },
                                              ),
                                            ],
                                          ],
                                        );

                                        if (isCompact) {
                                          return Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              roleInfo,
                                              const SizedBox(height: 10),
                                              const Divider(height: 1),
                                              const SizedBox(height: 8),
                                              actions,
                                            ],
                                          );
                                        }

                                        return Row(
                                          crossAxisAlignment: CrossAxisAlignment.center,
                                          children: [
                                            Expanded(child: roleInfo),
                                            const SizedBox(width: 12),
                                            actions,
                                          ],
                                        );
                                      },
                                    ),
                                  ),
                                );
                              },
                            )
            ),
          ],
        ),
      ),
    );
  }
}
