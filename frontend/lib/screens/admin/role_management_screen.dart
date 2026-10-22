import 'package:flutter/material.dart';
import '../../services/api_service.dart';
import '../../widgets/custom_scaffold.dart';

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
      setState(() {
        _roles = roles;
        _allPermissions = permissions;
        _isLoading = false;
      });
    } catch (e) {
      setState(() {
        _error = 'Failed to load roles: $e';
        _isLoading = false;
      });
    }
  }

  static const List<Map<String, String>> _canonicalTemplates = [
    {
      'name': 'Custom Role',
      'code': '',
      'scope': 'company',
      'desc': 'Define custom permissions for specialized operational staff.',
    },
    {
      'name': 'SuperAdmin',
      'code': 'super_admin',
      'scope': 'system',
      'desc': 'Unrestricted root administrator across all organisations and companies.',
    },
    {
      'name': 'OrgAdmin',
      'code': 'org_admin',
      'scope': 'organisation',
      'desc': 'Administrator for an organisation managing its affiliated companies.',
    },
    {
      'name': 'CompanyAdmin',
      'code': 'company_admin',
      'scope': 'company',
      'desc': 'Primary manager for a company with access to all internal modules.',
    },
    {
      'name': 'Admin',
      'code': 'admin',
      'scope': 'company',
      'desc': 'Administrative user with full operational, billing, and staff control.',
    },
    {
      'name': 'Manager',
      'code': 'manager',
      'scope': 'company',
      'desc': 'Operations manager overseeing sales, purchases, and factory inventory.',
    },
    {
      'name': 'Accountant',
      'code': 'accountant',
      'scope': 'company',
      'desc': 'Finance officer managing payment ledger, accounts, GST, and invoices.',
    },
    {
      'name': 'SalesUser',
      'code': 'sales_user',
      'scope': 'company',
      'desc': 'Sales representative recording customer orders and dispatch entries.',
    },
    {
      'name': 'PurchaseUser',
      'code': 'purchase_user',
      'scope': 'company',
      'desc': 'Purchasing clerk entering vendor inward raw materials and costs.',
    },
    {
      'name': 'HRUser',
      'code': 'hr_user',
      'scope': 'company',
      'desc': 'HR clerk tracking attendance, wages, and staff documents.',
    },
    {
      'name': 'Staff',
      'code': 'staff',
      'scope': 'company',
      'desc': 'Standard staff member with basic read and entry rights.',
    },
    {
      'name': 'ReadOnly',
      'code': 'read_only',
      'scope': 'company',
      'desc': 'Auditor or inspector with read-only access across modules.',
    },
    {
      'name': 'User',
      'code': 'user',
      'scope': 'company',
      'desc': 'Standard user account.',
    },
  ];

  void _showCreateRoleDialog() {
    String selectedTemplate = 'Custom Role';
    final nameCtrl = TextEditingController();
    final codeCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    String scope = 'company';

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Row(
            children: [
              Icon(Icons.shield, color: Theme.of(context).primaryColor),
              const SizedBox(width: 8),
              const Expanded(child: Text('Create Role from Template')),
            ],
          ),
          content: SingleChildScrollView(
            child: SizedBox(
              width: 500,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  DropdownButtonFormField<String>(
                    value: selectedTemplate,
                    decoration: const InputDecoration(
                      labelText: 'Canonical Role Template',
                      prefixIcon: Icon(Icons.bookmark_outline),
                      border: OutlineInputBorder(),
                    ),
                    items: _canonicalTemplates.map((t) {
                      return DropdownMenuItem<String>(
                        value: t['name'],
                        child: Text('${t['name']} (${t['scope']})'),
                      );
                    }).toList(),
                    onChanged: (val) {
                      if (val != null) {
                        setDialogState(() {
                          selectedTemplate = val;
                          final match = _canonicalTemplates.firstWhere((t) => t['name'] == val);
                          if (val != 'Custom Role') {
                            nameCtrl.text = match['name']!;
                            codeCtrl.text = match['code']!;
                            descCtrl.text = match['desc']!;
                            scope = match['scope']!;
                          } else {
                            nameCtrl.clear();
                            codeCtrl.clear();
                            descCtrl.clear();
                            scope = 'company';
                          }
                        });
                      }
                    },
                  ),
                  const SizedBox(height: 14),

                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Role Name *',
                      hintText: 'e.g. Quality Auditor',
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (val) {
                      if (selectedTemplate == 'Custom Role') {
                        codeCtrl.text = val.trim().toLowerCase().replaceAll(RegExp(r'\s+'), '_');
                      }
                    },
                  ),
                  const SizedBox(height: 12),

                  TextField(
                    controller: codeCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Role Code *',
                      hintText: 'e.g. quality_auditor',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),

                  DropdownButtonFormField<String>(
                    value: scope,
                    decoration: const InputDecoration(
                      labelText: 'Role Scope *',
                      border: OutlineInputBorder(),
                    ),
                    items: const [
                      DropdownMenuItem(value: 'company', child: Text('Company-Level Role')),
                      DropdownMenuItem(value: 'organisation', child: Text('Organisation-Level Role')),
                      DropdownMenuItem(value: 'system', child: Text('System-Level Role')),
                    ],
                    onChanged: (val) {
                      if (val != null) setDialogState(() => scope = val);
                    },
                  ),
                  const SizedBox(height: 12),

                  TextField(
                    controller: descCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Description',
                      hintText: 'Describe responsibilities for this role',
                      border: OutlineInputBorder(),
                    ),
                    maxLines: 2,
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () async {
                final name = nameCtrl.text.trim();
                final code = codeCtrl.text.trim();
                if (name.isEmpty || code.isEmpty) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Name and Code are required.')),
                  );
                  return;
                }
                Navigator.pop(ctx);
                setState(() => _isLoading = true);

                await _api.createRole(
                  name: name,
                  code: code,
                  scope: scope,
                  description: descCtrl.text.trim(),
                );
                await _loadData();
              },
              child: const Text('Create Role'),
            ),
          ],
        ),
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

    // Group permissions by module
    final moduleMap = <String, List<Map<String, dynamic>>>{};
    for (final p in _allPermissions) {
      final mod = p['module']?.toString() ?? 'other';
      moduleMap.putIfAbsent(mod, () => []).add(p);
    }

    if (!mounted) return;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setMatrixState) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Row(
            children: [
              Icon(Icons.security, color: Theme.of(context).primaryColor),
              const SizedBox(width: 8),
              Expanded(
                child: Text('Permission Matrix: $roleName'),
              ),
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
                  width: 720,
                  height: 520,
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
                                  Text(
                                    moduleName.toUpperCase(),
                                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                                  ),
                                  Row(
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
        ),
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
      title: 'Role & Permission Matrix',
      body: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          children: [
            // Header & Action Bar
            Card(
              elevation: 2,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                child: Row(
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
                    ElevatedButton.icon(
                      icon: const Icon(Icons.add_moderator),
                      label: const Text('Create Role'),
                      onPressed: _showCreateRoleDialog,
                    ),
                    const SizedBox(width: 8),
                    IconButton(
                      icon: const Icon(Icons.refresh),
                      tooltip: 'Refresh',
                      onPressed: _loadData,
                    ),
                  ],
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
                                final isSystem = role['is_system_role'] == 1 || role['is_system_role'] == true;
                                final scope = role['scope']?.toString() ?? 'company';
                                final roleName = role['name']?.toString() ?? '';
                                final roleId = role['id'] is int ? role['id'] as int : int.parse(role['id'].toString());

                                return Card(
                                  elevation: 2,
                                  margin: const EdgeInsets.only(bottom: 12),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                  child: Padding(
                                    padding: const EdgeInsets.all(16.0),
                                    child: Row(
                                      children: [
                                        CircleAvatar(
                                          radius: 24,
                                          backgroundColor: isSystem ? Colors.purple.shade50 : Colors.teal.shade50,
                                          child: Icon(
                                            isSystem ? Icons.verified_user : Icons.shield,
                                            color: isSystem ? Colors.purple.shade700 : Colors.teal.shade700,
                                          ),
                                        ),
                                        const SizedBox(width: 16),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              Row(
                                                children: [
                                                  Text(
                                                    roleName,
                                                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 17),
                                                  ),
                                                  const SizedBox(width: 8),
                                                  Container(
                                                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                                    decoration: BoxDecoration(
                                                      color: isSystem ? Colors.purple.shade50 : Colors.teal.shade50,
                                                      borderRadius: BorderRadius.circular(10),
                                                      border: Border.all(
                                                        color: isSystem ? Colors.purple.shade200 : Colors.teal.shade200,
                                                      ),
                                                    ),
                                                    child: Text(
                                                      isSystem ? 'SYSTEM' : 'CUSTOM',
                                                      style: TextStyle(
                                                        fontSize: 10,
                                                        fontWeight: FontWeight.bold,
                                                        color: isSystem ? Colors.purple.shade800 : Colors.teal.shade800,
                                                      ),
                                                    ),
                                                  ),
                                                  const SizedBox(width: 6),
                                                  Container(
                                                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                                    decoration: BoxDecoration(
                                                      color: Colors.blueGrey.shade50,
                                                      borderRadius: BorderRadius.circular(10),
                                                    ),
                                                    child: Text(
                                                      scope.toUpperCase(),
                                                      style: TextStyle(
                                                        fontSize: 10,
                                                        fontWeight: FontWeight.bold,
                                                        color: Colors.blueGrey.shade800,
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                              const SizedBox(height: 4),
                                              Text(
                                                'Code: ${role['code'] ?? 'N/A'}',
                                                style: TextStyle(
                                                  fontFamily: 'monospace',
                                                  fontSize: 13,
                                                  color: Colors.grey.shade700,
                                                ),
                                              ),
                                              if (role['description'] != null && role['description'].toString().isNotEmpty) ...[
                                                const SizedBox(height: 4),
                                                Text(
                                                  role['description'].toString(),
                                                  style: TextStyle(color: Colors.grey.shade600, fontSize: 13),
                                                ),
                                              ],
                                            ],
                                          ),
                                        ),
                                        ElevatedButton.icon(
                                          icon: const Icon(Icons.grid_view, size: 16),
                                          label: const Text('Permissions Matrix'),
                                          style: ElevatedButton.styleFrom(
                                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                                          ),
                                          onPressed: () => _showPermissionMatrixDialog(role),
                                        ),
                                        if (!isSystem) ...[
                                          const SizedBox(width: 6),
                                          IconButton(
                                            icon: const Icon(Icons.delete_outline, color: Colors.red),
                                            tooltip: 'Delete Custom Role',
                                            onPressed: () async {
                                              final confirm = await showDialog<bool>(
                                                context: context,
                                                builder: (dCtx) => AlertDialog(
                                                  title: Text('Delete Role "$roleName"?'),
                                                  content: const Text('This action will delete the role and its permission mappings.'),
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
                                    ),
                                  ),
                                );
                              },
                            ),
            ),
          ],
        ),
      ),
    );
  }
}
