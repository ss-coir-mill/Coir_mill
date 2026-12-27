import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../providers/company_provider.dart';
import '../../services/api_service.dart';
import '../../widgets/custom_scaffold.dart';
import '../../widgets/form_validation_helper.dart';

class PermissionManagementScreen extends StatefulWidget {
  const PermissionManagementScreen({Key? key}) : super(key: key);

  @override
  State<PermissionManagementScreen> createState() => _PermissionManagementScreenState();
}

class _PermissionManagementScreenState extends State<PermissionManagementScreen> {
  final ApiService _api = ApiService();
  bool _isLoading = true;
  String? _error;

  List<Map<String, dynamic>> _permissions = [];
  String _searchQuery = '';

  @override
  void initState() {
    super.initState();
    _loadPermissions();
  }

  Future<void> _loadPermissions() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final perms = await _api.fetchSystemPermissions();
      setState(() {
        _permissions = perms;
        _isLoading = false;
      });
    } catch (e) {
      setState(() {
        _error = 'Failed to load permissions: $e';
        _isLoading = false;
      });
    }
  }

  static const List<String> _standardModules = [
    'sales',
    'purchases',
    'hr',
    'inventory',
    'assets',
    'ledger',
    'config',
    'users',
    'company',
    'organisation',
  ];

  static const List<String> _standardActions = [
    'read',
    'create',
    'update',
    'delete',
    'approve',
    'export',
    'manage',
  ];

  void _showAddEditDialog({Map<String, dynamic>? permission}) {
    final isEdit = permission != null;
    final initialModule = (permission?['page_name']?.toString() ?? permission?['module']?.toString() ?? 'sales')
        .toLowerCase()
        .trim();
    final initialAction = (permission?['action']?.toString() ?? 'read').toLowerCase().trim();

    // Collect distinct sorted modules
    final allModules = <String>{..._standardModules};
    for (final p in _permissions) {
      final m = (p['page_name']?.toString() ?? p['module']?.toString() ?? '').toLowerCase().trim();
      if (m.isNotEmpty) allModules.add(m);
    }
    if (initialModule.isNotEmpty) allModules.add(initialModule);

    // Collect distinct sorted actions
    final allActions = <String>{..._standardActions};
    for (final p in _permissions) {
      final a = (p['action']?.toString() ?? '').toLowerCase().trim();
      if (a.isNotEmpty) allActions.add(a);
    }
    if (initialAction.isNotEmpty) allActions.add(initialAction);

    String selectedModule = allModules.contains(initialModule) ? initialModule : allModules.first;
    String selectedAction = allActions.contains(initialAction) ? initialAction : allActions.first;
    final coordinator = FormValidationCoordinator();

    showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Colors.teal.shade50,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(isEdit ? Icons.edit : Icons.add_moderator, color: Colors.teal),
              ),
              const SizedBox(width: 10),
              Expanded(child: Text(isEdit ? 'Edit Permission' : 'Add Permission')),
            ],
          ),
          content: SingleChildScrollView(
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

                  // Module Name Dropdown
                  DropdownButtonFormField<String>(
                    value: selectedModule,
                    isExpanded: true,
                    decoration: appInputDecoration(
                      label: 'Module Name',
                      required: true,
                      prefixIcon: const Icon(Icons.view_module, color: Colors.teal),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                    ),
                    items: allModules.map((m) {
                      final displayName = m[0].toUpperCase() + m.substring(1);
                      return DropdownMenuItem<String>(
                        value: m,
                        child: Text(displayName, overflow: TextOverflow.ellipsis),
                      );
                    }).toList(),
                    validator: (v) => AppValidators.requiredDropdown(v, 'Module Name'),
                    onChanged: (newMod) {
                      if (newMod != null) {
                        setDialogState(() => selectedModule = newMod);
                        coordinator.onFormChanged();
                      }
                    },
                  ),
                  const SizedBox(height: 16),

                  // Action Dropdown
                  DropdownButtonFormField<String>(
                    value: selectedAction,
                    isExpanded: true,
                    decoration: appInputDecoration(
                      label: 'Action',
                      required: true,
                      prefixIcon: const Icon(Icons.touch_app, color: Colors.teal),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                    ),
                    items: allActions.map((a) {
                      final displayName = a[0].toUpperCase() + a.substring(1);
                      return DropdownMenuItem<String>(
                        value: a,
                        child: Text(displayName, overflow: TextOverflow.ellipsis),
                      );
                    }).toList(),
                    validator: (v) => AppValidators.requiredDropdown(v, 'Action'),
                    onChanged: (newAct) {
                      if (newAct != null) {
                        setDialogState(() => selectedAction = newAct);
                        coordinator.onFormChanged();
                      }
                    },
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.teal,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              ),
              onPressed: () async {
                if (!await coordinator.validateAndFocus()) {
                  setDialogState(() {});
                  return;
                }
                final pageName = selectedModule.trim();
                final action = selectedAction.trim();

                Navigator.pop(ctx);
                setState(() => _isLoading = true);

                if (isEdit) {
                  final pid = permission['id'] is int ? permission['id'] as int : int.parse(permission['id'].toString());
                  final res = await _api.updatePermission(
                    pid,
                    pageName: pageName,
                    action: action,
                  );
                  if (res != null) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Permission updated successfully.'), backgroundColor: Colors.teal),
                    );
                  } else {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Failed to update permission.'), backgroundColor: Colors.red),
                    );
                  }
                } else {
                  final res = await _api.createPermission(
                    pageName: pageName,
                    action: action,
                  );
                  if (res != null) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Permission created successfully.'), backgroundColor: Colors.teal),
                    );
                  } else {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Failed to create permission.'), backgroundColor: Colors.red),
                    );
                  }
                }

                await _loadPermissions();
              },
              child: Text(isEdit ? 'Save Changes' : 'Create Permission'),
            ),
          ],
        ),
      ),
    ).whenComplete(coordinator.dispose);
  }

  Future<void> _deletePermission(Map<String, dynamic> perm) async {
    final pid = perm['id'] is int ? perm['id'] as int : int.parse(perm['id'].toString());
    final pageName = perm['page_name'] ?? perm['module'] ?? 'Module';
    final action = perm['action'] ?? 'action';

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Permission'),
        content: Text('Are you sure you want to delete permission "$pageName - $action"?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      setState(() => _isLoading = true);
      final ok = await _api.deletePermission(pid);
      if (ok) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Permission deleted successfully.'), backgroundColor: Colors.teal),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Failed to delete permission.'), backgroundColor: Colors.red),
        );
      }
      await _loadPermissions();
    }
  }

  @override
  Widget build(BuildContext context) {
    final company = Provider.of<CompanyProvider>(context);
    if (!company.isSuperAdmin) {
      return const CustomScaffold(
        title: 'Permissions',
        body: Center(
          child: Padding(
            padding: EdgeInsets.all(24.0),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.lock_outline, size: 56, color: Colors.redAccent),
                SizedBox(height: 12),
                Text(
                  'Access Denied: Only System Level Administrators can manage system permissions.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final filtered = _permissions.where((p) {
      if (_searchQuery.trim().isEmpty) return true;
      final q = _searchQuery.trim().toLowerCase();
      final page = (p['page_name'] ?? p['module'] ?? '').toString().toLowerCase();
      final action = (p['action'] ?? '').toString().toLowerCase();
      final desc = (p['description'] ?? '').toString().toLowerCase();
      return page.contains(q) || action.contains(q) || desc.contains(q);
    }).toList();

    return CustomScaffold(
      title: 'Permissions',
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
                        onPressed: _loadPermissions,
                        icon: const Icon(Icons.refresh),
                        label: const Text('Retry'),
                      ),
                    ],
                  ),
                )
              : Column(
                  children: [
                    // Search & Actions Bar (Responsive)
                    Container(
                      padding: const EdgeInsets.all(12),
                      color: Theme.of(context).brightness == Brightness.dark
                          ? Colors.white.withValues(alpha: 0.04)
                          : Colors.grey.shade50,
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          if (constraints.maxWidth < 500) {
                            return Column(
                              children: [
                                TextField(
                                  decoration: InputDecoration(
                                    hintText: 'Search page or action...',
                                    prefixIcon: const Icon(Icons.search, size: 20),
                                    isDense: true,
                                    contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                                  ),
                                  onChanged: (val) => setState(() => _searchQuery = val),
                                ),
                                const SizedBox(height: 8),
                                SizedBox(
                                  width: double.infinity,
                                  child: ElevatedButton.icon(
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: Colors.teal,
                                      foregroundColor: Colors.white,
                                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                    ),
                                    onPressed: () => _showAddEditDialog(),
                                    icon: const Icon(Icons.add, size: 18),
                                    label: const Text('Add Permission'),
                                  ),
                                ),
                              ],
                            );
                          }
                          return Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  decoration: InputDecoration(
                                    hintText: 'Search page or action...',
                                    prefixIcon: const Icon(Icons.search, size: 20),
                                    isDense: true,
                                    contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                                  ),
                                  onChanged: (val) => setState(() => _searchQuery = val),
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
                                onPressed: () => _showAddEditDialog(),
                                icon: const Icon(Icons.add, size: 18),
                                label: const Text('Add Permission'),
                              ),
                            ],
                          );
                        },
                      ),
                    ),

                    // Permission List
                    Expanded(
                      child: filtered.isEmpty
                          ? const Center(
                              child: Text('No permissions found.', style: TextStyle(color: Colors.grey)),
                            )
                          : ListView.builder(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                              itemCount: filtered.length,
                              itemBuilder: (context, idx) {
                                final p = filtered[idx];
                                final pageName = p['page_name'] ?? p['module'] ?? 'General';
                                final action = p['action']?.toString() ?? 'access';
                                final pid = p['id']?.toString() ?? '$idx';

                                return Card(
                                  margin: const EdgeInsets.only(bottom: 8),
                                  elevation: 1,
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                  child: ListTile(
                                    leading: CircleAvatar(
                                      backgroundColor: Colors.teal.shade50,
                                      child: Text(
                                        action.isNotEmpty ? action[0].toUpperCase() : 'P',
                                        style: TextStyle(fontWeight: FontWeight.bold, color: Colors.teal.shade800),
                                      ),
                                    ),
                                    title: Wrap(
                                      spacing: 8,
                                      runSpacing: 4,
                                      crossAxisAlignment: WrapCrossAlignment.center,
                                      children: [
                                        Text(
                                          pageName.toString().toUpperCase(),
                                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                                        ),
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: Colors.teal.shade50,
                                            borderRadius: BorderRadius.circular(4),
                                            border: Border.all(color: Colors.teal.shade200),
                                          ),
                                          child: Text(
                                            action,
                                            style: TextStyle(
                                              fontSize: 11,
                                              fontWeight: FontWeight.bold,
                                              color: Colors.teal.shade900,
                                            ),
                                          ),
                                        ),
                                        Text(
                                          'ID: $pid',
                                          style: TextStyle(fontSize: 11, color: Colors.grey.shade500),
                                        ),
                                      ],
                                    ),

                                    trailing: PopupMenuButton<String>(
                                      icon: const Icon(Icons.more_vert),
                                      onSelected: (val) {
                                        if (val == 'edit') _showAddEditDialog(permission: p);
                                        if (val == 'delete') _deletePermission(p);
                                      },
                                      itemBuilder: (ctx) => [
                                        const PopupMenuItem(
                                          value: 'edit',
                                          child: Row(
                                            children: [
                                              Icon(Icons.edit, color: Colors.blue, size: 18),
                                              SizedBox(width: 8),
                                              Text('Edit Permission'),
                                            ],
                                          ),
                                        ),
                                        const PopupMenuItem(
                                          value: 'delete',
                                          child: Row(
                                            children: [
                                              Icon(Icons.delete, color: Colors.red, size: 18),
                                              SizedBox(width: 8),
                                              Text('Delete Permission'),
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
