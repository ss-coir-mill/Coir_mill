import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/api_service.dart';
import '../providers/company_provider.dart';
import '../widgets/custom_scaffold.dart';

class AccessSpecifierScreen extends StatefulWidget {
  final int? initialCompanyId;

  const AccessSpecifierScreen({
    Key? key,
    this.initialCompanyId,
  }) : super(key: key);

  @override
  State<AccessSpecifierScreen> createState() => _AccessSpecifierScreenState();
}

class _AccessSpecifierScreenState extends State<AccessSpecifierScreen> {
  bool _isLoading = true;
  String? _errorMessage;

  int? _selectedCompanyId;
  String _selectedCompanyName = "";

  List<Map<String, dynamic>> _companyUsers = [];
  List<Map<String, dynamic>> _allSystemUsers = [];
  List<Map<String, dynamic>> _systemPermissions = [];
  List<Map<String, dynamic>> _availableRoles = [];

  // User currently being inspected/edited in access specifier
  Map<String, dynamic>? _selectedUser;
  Map<String, bool> _permissionState = {};
  bool _isSavingPermissions = false;

  final List<String> _modules = [
    'ledger',
    'billing',
    'sales',
    'vendor',
    'hr',
    'inventory',
    'assets',
    'config',
  ];

  final Map<String, String> _moduleLabels = {
    'ledger': 'Daily Ledger & Accounts',
    'billing': 'Billing & GST Invoices',
    'sales': 'Sales & Customer Orders',
    'vendor': 'Vendors & Raw Material Purchases',
    'hr': 'HR, Employees & Payroll',
    'inventory': 'Inventory & Stock Status',
    'assets': 'Asset & Vehicle Management',
    'config': 'Settings & Configurations',
  };

  final Map<String, IconData> _moduleIcons = {
    'ledger': Icons.account_balance_wallet,
    'billing': Icons.point_of_sale,
    'sales': Icons.shopping_bag,
    'vendor': Icons.local_shipping,
    'hr': Icons.people,
    'inventory': Icons.inventory,
    'assets': Icons.precision_manufacturing,
    'config': Icons.settings,
  };

  @override
  void initState() {
    super.initState();
    final companyProvider = Provider.of<CompanyProvider>(context, listen: false);
    _selectedCompanyId = widget.initialCompanyId ?? companyProvider.currentCompanyId ?? 1;
    _selectedCompanyName = companyProvider.companyName;
    _loadData();
  }

  Future<void> _loadData() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    final api = Provider.of<ApiService>(context, listen: false);

    try {
      final perms = await api.fetchSystemPermissions();
      final allUsers = await api.getUsers();
      final roles = await api.fetchRoles(companyId: _selectedCompanyId);
      final compUsers = _selectedCompanyId != null
          ? await api.fetchCompanyUsers(_selectedCompanyId!)
          : <Map<String, dynamic>>[];

      setState(() {
        _systemPermissions = perms;
        _allSystemUsers = allUsers.map((u) => Map<String, dynamic>.from(u as Map)).toList();
        _availableRoles = roles;
        _companyUsers = compUsers;
        _isLoading = false;

        // Auto-select first user if none selected
        if (_companyUsers.isNotEmpty && _selectedUser == null) {
          _selectUserForSpecifier(_companyUsers.first);
        }
      });
    } catch (e) {
      setState(() {
        _errorMessage = "Failed to load access specifier data: $e";
        _isLoading = false;
      });
    }
  }

  Future<void> _selectUserForSpecifier(Map<String, dynamic> user) async {
    final api = Provider.of<ApiService>(context, listen: false);
    final userId = user['user_id'] is int
        ? user['user_id'] as int
        : int.tryParse(user['user_id']?.toString() ?? '') ??
            (user['id'] is int ? user['id'] as int : 1);
    final role = user['role']?.toString() ?? 'User';

    setState(() {
      _selectedUser = user;
      _permissionState.clear();
    });

    List<String> effectivePerms = [];
    if (_selectedCompanyId != null) {
      effectivePerms = await api.fetchUserEffectivePermissions(
        _selectedCompanyId!,
        userId,
        role,
      );
    }

    final permSet = effectivePerms.toSet();
    final isFull = role == 'CompanyAdmin' || role == 'SuperAdmin' || permSet.contains('*');

    setState(() {
      for (final p in _systemPermissions) {
        final permKey = "${p['module']}.${p['action']}";
        if (isFull) {
          _permissionState[permKey] = true;
        } else {
          _permissionState[permKey] = permSet.contains(permKey) ||
              permSet.contains("${p['module']}:${p['action']}") ||
              permSet.contains("${p['module']}.*") ||
              permSet.contains("${p['module']}:*");
        }
      }
    });
  }

  void _applyPreset(String preset) {
    setState(() {
      for (final p in _systemPermissions) {
        final permKey = "${p['module']}.${p['action']}";
        switch (preset) {
          case 'full_admin':
            _permissionState[permKey] = true;
            break;
          case 'accountant':
            _permissionState[permKey] = p['module'] == 'ledger' ||
                p['module'] == 'billing' ||
                p['module'] == 'sales' ||
                p['module'] == 'vendor' ||
                p['action'] == 'read';
            break;
          case 'operations':
            _permissionState[permKey] = p['module'] == 'sales' ||
                p['module'] == 'inventory' ||
                p['module'] == 'assets' ||
                p['action'] == 'read';
            break;
          case 'read_only':
            _permissionState[permKey] = p['action'] == 'read';
            break;
          case 'deny_all':
            _permissionState[permKey] = false;
            break;
        }
      }
    });
  }

  Future<void> _savePermissions() async {
    if (_selectedUser == null || _selectedCompanyId == null) return;

    setState(() => _isSavingPermissions = true);
    final api = Provider.of<ApiService>(context, listen: false);

    final overrides = <Map<String, dynamic>>[];
    for (final p in _systemPermissions) {
      final permKey = "${p['module']}.${p['action']}";
      final isGranted = _permissionState[permKey] ?? false;
      overrides.add({
        'permission_id': p['id'],
        'is_granted': isGranted,
      });
    }

    final userId = _selectedUser!['user_id'] is int
        ? _selectedUser!['user_id'] as int
        : int.tryParse(_selectedUser!['user_id']?.toString() ?? '') ??
            (_selectedUser!['id'] is int ? _selectedUser!['id'] as int : 0);

    final res = await api.updateUserCompanyPermissions(
      companyId: _selectedCompanyId!,
      userId: userId,
      overrides: overrides,
    );

    setState(() => _isSavingPermissions = false);

    if (mounted) {
      if (res != null && res['status'] == 'success') {
        final companyProvider = Provider.of<CompanyProvider>(context, listen: false);
        await companyProvider.refreshProfile(api);

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              "Access specifications saved for ${_selectedUser!['username'] ?? 'User'}!",
            ),
            backgroundColor: Colors.teal,
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text("Failed to save access specifications."),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  void _showAssignUserDialog() {
    final companyProvider = Provider.of<CompanyProvider>(context, listen: false);
    int? selectedUserId;
    String selectedRole = 'OrgAdmin';

    // Filter out users already assigned to this company
    final assignedIds = _companyUsers.map((cu) => cu['user_id']).toSet();
    final availableUsers = _allSystemUsers.where((u) => !assignedIds.contains(u['id'])).toList();

    if (availableUsers.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("All system users are already assigned to this company.")),
      );
      return;
    }

    selectedUserId = availableUsers.first['id'] as int?;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDlgState) => AlertDialog(
          title: const Row(
            children: [
              Icon(Icons.person_add, color: Colors.teal),
              SizedBox(width: 8),
              Expanded(child: Text("Assign User to Company")),
            ],
          ),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<int>(
                    value: selectedUserId,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: "Select User", border: OutlineInputBorder()),
                    items: availableUsers.map((u) {
                      return DropdownMenuItem<int>(
                        value: u['id'] as int,
                        child: Text("${u['username']} (${u['role'] ?? 'User'})", overflow: TextOverflow.ellipsis),
                      );
                    }).toList(),
                    onChanged: (val) => setDlgState(() => selectedUserId = val),
                  ),
                  const SizedBox(height: 16),
                  DropdownButtonFormField<String>(
                    value: selectedRole,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: "Company Role", border: OutlineInputBorder()),
                    items: (_availableRoles.isNotEmpty
                            ? _availableRoles.map((r) => r['name']?.toString() ?? 'OrgAdmin').toSet().toList()
                            : ['OrgAdmin', 'SuperAdmin'])
                        .map((r) => DropdownMenuItem(value: r, child: Text(r, overflow: TextOverflow.ellipsis)))
                        .toList(),
                    onChanged: (val) => setDlgState(() => selectedRole = val ?? 'OrgAdmin'),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text("Cancel"),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: Colors.teal, foregroundColor: Colors.white),
              onPressed: () async {
                if (selectedUserId == null || _selectedCompanyId == null) return;
                Navigator.pop(ctx);
                final api = Provider.of<ApiService>(context, listen: false);
                await api.assignCompanyUser(
                  companyId: _selectedCompanyId!,
                  userId: selectedUserId!,
                  role: selectedRole,
                );
                _loadData();
              },
              child: const Text("Assign Access"),
            ),
          ],
        ),
      ),
    );
  }

  void _showChangeRoleDialog(Map<String, dynamic> user) {
    String currentRole = user['role']?.toString() ?? 'User';
    String newRole = currentRole;
    final userId = user['user_id'] is int
        ? user['user_id'] as int
        : int.tryParse(user['user_id']?.toString() ?? '') ?? (user['id'] is int ? user['id'] as int : 0);

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDlgState) => AlertDialog(
          title: Row(
            children: [
              const Icon(Icons.manage_accounts, color: Colors.teal),
              const SizedBox(width: 8),
              Expanded(child: Text("Change Role: ${user['username'] ?? 'User'}")),
            ],
          ),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<String>(
                    value: newRole,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: "Company Role", border: OutlineInputBorder()),
                    items: (_availableRoles.isNotEmpty
                            ? _availableRoles.map((r) => r['name']?.toString() ?? 'User').toSet().toList()
                            : ['CompanyAdmin', 'Admin', 'Manager', 'Accountant', 'SalesUser', 'PurchaseUser', 'HRUser', 'Staff', 'ReadOnly', 'User'])
                        .map((r) => DropdownMenuItem(value: r, child: Text(r, overflow: TextOverflow.ellipsis)))
                        .toList(),
                    onChanged: (val) => setDlgState(() => newRole = val ?? currentRole),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text("Cancel"),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: Colors.teal, foregroundColor: Colors.white),
              onPressed: () async {
                if (_selectedCompanyId == null || userId == 0) return;
                Navigator.pop(ctx);
                final api = Provider.of<ApiService>(context, listen: false);
                await api.assignCompanyUser(
                  companyId: _selectedCompanyId!,
                  userId: userId,
                  role: newRole,
                );
                await _loadData();
              },
              child: const Text("Update Role"),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final companyProvider = Provider.of<CompanyProvider>(context);
    final companies = companyProvider.availableCompanies;

    return CustomScaffold(
      title: "Access Specifier",
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _errorMessage != null
              ? Center(child: Text(_errorMessage!, style: const TextStyle(color: Colors.red)))
              : Column(
                  children: [
                    // Top Company Bar
                    Container(
                      color: Theme.of(context).brightness == Brightness.dark
                          ? Colors.teal.withValues(alpha: 0.16)
                          : Colors.teal.shade50,
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                      child: Row(
                        children: [
                          const Icon(Icons.business, color: Colors.teal),
                          const SizedBox(width: 8),
                          const Text("Company: ", style: TextStyle(fontWeight: FontWeight.bold)),
                          Expanded(
                            child: DropdownButton<int>(
                              value: _selectedCompanyId,
                              isExpanded: true,
                              underline: const SizedBox.shrink(),
                              items: companies.map((c) {
                                return DropdownMenuItem<int>(
                                  value: c['id'] as int,
                                  child: Text("${c['name']} (${c['code'] ?? ''})", overflow: TextOverflow.ellipsis),
                                );
                              }).toList(),
                              onChanged: (val) {
                                if (val != null) {
                                  setState(() {
                                    _selectedCompanyId = val;
                                    final match = companies.firstWhere((c) => c['id'] == val, orElse: () => {});
                                    _selectedCompanyName = match['name'] ?? '';
                                    _selectedUser = null;
                                  });
                                  _loadData();
                                }
                              },
                            ),
                          ),
                          const SizedBox(width: 8),
                          ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.teal,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            ),
                            icon: const Icon(Icons.person_add, size: 16),
                            label: const Text("Add User", style: TextStyle(fontSize: 12)),
                            onPressed: _showAssignUserDialog,
                          ),
                        ],
                      ),
                    ),

                    // User selector chips
                    Container(
                      constraints: const BoxConstraints(minHeight: 48),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: _companyUsers.map((cu) {
                            final isSelected = _selectedUser?['id'] == cu['id'];
                            return Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: ChoiceChip(
                                avatar: Icon(
                                  Icons.person,
                                  size: 16,
                                  color: isSelected ? Colors.white : Colors.teal,
                                ),
                                label: Text(
                                  "${cu['username'] ?? 'User'} (${cu['role'] ?? 'User'})",
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                                    color: isSelected
                                        ? Colors.white
                                        : Theme.of(context).colorScheme.onSurface,
                                  ),
                                ),
                                selected: isSelected,
                                selectedColor: Colors.teal,
                                onSelected: (_) => _selectUserForSpecifier(cu),
                              ),
                            );
                          }).toList(),
                        ),
                      ),
                    ),

                    const Divider(height: 1),

                    // Access Specifier Matrix for selected user
                    if (_selectedUser != null) ...[
                      // Quick Presets Bar
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                        child: Row(
                          children: [
                            Flexible(
                              child: Text(
                                "Role: ${_selectedUser!['role'] ?? 'User'}",
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Colors.teal),
                              ),
                            ),
                            const SizedBox(width: 8),
                            InkWell(
                              onTap: () => _showChangeRoleDialog(_selectedUser!),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: Theme.of(context).brightness == Brightness.dark
                                      ? Colors.teal.withValues(alpha: 0.2)
                                      : Colors.teal.shade50,
                                  borderRadius: BorderRadius.circular(4),
                                  border: Border.all(color: Colors.teal.shade200),
                                ),
                                child: const Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.edit, size: 12, color: Colors.teal),
                                    SizedBox(width: 2),
                                    Text("Change Role", style: TextStyle(fontSize: 10, color: Colors.teal, fontWeight: FontWeight.bold)),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            const Text("Presets: ", style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11)),
                            const SizedBox(width: 6),
                            Expanded(
                              child: SingleChildScrollView(
                                scrollDirection: Axis.horizontal,
                                child: Row(
                                  children: [
                                    _buildPresetButton("Full Admin", () => _applyPreset('full_admin')),
                                    const SizedBox(width: 6),
                                    _buildPresetButton("Accountant", () => _applyPreset('accountant')),
                                    const SizedBox(width: 6),
                                    _buildPresetButton("Operations", () => _applyPreset('operations')),
                                    const SizedBox(width: 6),
                                    _buildPresetButton("Read Only", () => _applyPreset('read_only')),
                                    const SizedBox(width: 6),
                                    _buildPresetButton("Deny All", () => _applyPreset('deny_all')),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),

                      // Permissions List by Module
                      Expanded(
                        child: ListView.builder(
                          padding: const EdgeInsets.all(12),
                          itemCount: _modules.length,
                          itemBuilder: (context, idx) {
                            final module = _modules[idx];
                            return _buildModuleCard(module);
                          },
                        ),
                      ),

                      // Bottom Save Button
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Theme.of(context).colorScheme.surface,
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.05),
                              blurRadius: 4,
                              offset: const Offset(0, -2),
                            ),
                          ],
                        ),
                        child: SafeArea(
                          top: false,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 46),
                            child: SizedBox(
                              width: double.infinity,
                              child: ElevatedButton.icon(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: Colors.teal,
                                  foregroundColor: Colors.white,
                                ),
                                icon: _isSavingPermissions
                                    ? const SizedBox(
                                        width: 18,
                                        height: 18,
                                        child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                                      )
                                    : const Icon(Icons.check_circle),
                                label: Text(
                                  _isSavingPermissions
                                      ? "Saving Access Specifier..."
                                      : "Save Permissions for ${_selectedUser!['username'] ?? 'User'}",
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontWeight: FontWeight.bold),
                                ),
                                onPressed: _isSavingPermissions ? null : _savePermissions,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ] else
                      const Expanded(
                        child: Center(
                          child: Text("No users assigned to this company. Tap 'Add User' above."),
                        ),
                      ),
                  ],
                ),
    );
  }

  Widget _buildPresetButton(String title, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: Colors.grey.shade200,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(title, style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold)),
      ),
    );
  }

  Widget _buildModuleCard(String module) {
    final label = _moduleLabels[module] ?? module;
    final icon = _moduleIcons[module] ?? Icons.lock;

    final actions = ['read', 'create', 'update', 'delete'];
    if (module == 'config') {
      actions.remove('delete');
    }

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      elevation: 1,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 14,
                  backgroundColor: Colors.teal.shade100,
                  child: Icon(icon, size: 16, color: Colors.teal.shade900),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    label,
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                TextButton(
                  onPressed: () {
                    final allOn = actions.every((a) => _permissionState["$module.$a"] == true);
                    setState(() {
                      for (final a in actions) {
                        _permissionState["$module.$a"] = !allOn;
                      }
                    });
                  },
                  child: const Text("Toggle All", style: TextStyle(fontSize: 11)),
                ),
              ],
            ),
            const Divider(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: actions.map((act) {
                final permKey = "$module.$act";
                final isGranted = _permissionState[permKey] ?? false;
                return FilterChip(
                  label: Text(_formatAction(act)),
                  selected: isGranted,
                  selectedColor: Colors.teal.shade100,
                  checkmarkColor: Colors.teal.shade800,
                  labelStyle: TextStyle(
                    fontSize: 12,
                    fontWeight: isGranted ? FontWeight.bold : FontWeight.normal,
                    color: isGranted
                        ? (Theme.of(context).brightness == Brightness.dark ? Colors.tealAccent : Colors.teal.shade900)
                        : Theme.of(context).colorScheme.onSurface,
                  ),
                  onSelected: (val) {
                    setState(() {
                      _permissionState[permKey] = val;
                    });
                  },
                );
              }).toList(),
            ),
          ],
        ),
      ),
    );
  }

  String _formatAction(String action) {
    switch (action) {
      case 'read':
        return 'View (Read)';
      case 'create':
        return 'Create / Add';
      case 'update':
        return 'Edit (Update)';
      case 'delete':
        return 'Delete';
      default:
        return action;
    }
  }
}
