import 'dart:io';
import 'dart:convert';
import 'dart:math' as math;
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/api_service.dart';
import '../services/sync_service.dart';
import '../widgets/custom_scaffold.dart';
import 'package:image_picker/image_picker.dart';
import '../providers/company_provider.dart';
import '../services/database_helper.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'payment_account_screen.dart';
import 'product_screen.dart';
import 'company_select_screen.dart';
import 'admin/organization_management_screen.dart';
import 'admin/company_management_screen.dart';
import 'admin/role_management_screen.dart';
import 'admin/audit_log_screen.dart';

class ConfigScreen extends StatelessWidget {
  const ConfigScreen({super.key});

  void _push(BuildContext context, String title, Widget child) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => Scaffold(
          appBar: AppBar(title: Text(title)),
          body: child,
        ),
      ),
    );
  }

  void _pushAppConfig(BuildContext context, String title, String category) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => Scaffold(
          appBar: AppBar(title: Text(title)),
          body: AppConfigList(category: category),
        ),
      ),
    );
  }

  Widget _buildCategoryCard(
    BuildContext context,
    String title,
    String subtitle,
    IconData icon,
    List<Widget> children,
  ) {
    return Card(
      elevation: 2,
      margin: const EdgeInsets.only(bottom: 16),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: ExpansionTile(
        leading: CircleAvatar(
          backgroundColor: Theme.of(context).primaryColor.withOpacity(0.1),
          child: Icon(icon, color: Theme.of(context).primaryColor),
        ),
        title: Text(
          title,
          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
        ),
        subtitle: Text(
          subtitle,
          style: TextStyle(color: Colors.grey.shade600, fontSize: 12),
        ),
        childrenPadding: EdgeInsets.zero,
        children: children,
      ),
    );
  }

  Widget _buildConfigItem(String title, IconData icon, VoidCallback onTap) {
    return ListTile(
      leading: Icon(icon, color: Colors.blueGrey),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w500)),
      trailing: const Icon(Icons.chevron_right, color: Colors.grey),
      onTap: onTap,
    );
  }

  @override
  Widget build(BuildContext context) {
    return CustomScaffold(
      title: 'Settings & Configuration',
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _buildCategoryCard(
            context,
            'System',
            'General application configuration',
            Icons.settings_system_daydream,
            [
              _buildConfigItem(
                'Organization Management',
                Icons.corporate_fare,
                () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const OrganizationManagementScreen()),
                ),
              ),
              _buildConfigItem(
                'Company Management',
                Icons.domain,
                () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const CompanyManagementScreen()),
                ),
              ),

              _buildConfigItem(
                'Role & Permission',
                Icons.security,
                () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const RoleManagementScreen()),
                ),
              ),
              _buildConfigItem(
                'User Profile',
                Icons.person,
                () => _push(context, 'User Profile', const CredentialsTab()),
              ),
              _buildConfigItem(
                'Audit Trail & Logs',
                Icons.history_edu,
                () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const AuditLogScreen()),
                ),
              ),
              _buildConfigItem(
                'Switch Company',
                Icons.swap_horiz,
                () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const CompanySelectScreen(isFirstLogin: false)),
                ),
              ),
              _buildConfigItem(
                'Display Prefs',
                Icons.settings_display,
                () => _push(context, 'Display Prefs', const DisplayPrefsTab()),
              ),
              _buildConfigItem(
                'Cloud Database & Sync',
                Icons.cloud_sync,
                () => _push(
                  context,
                  'Cloud Database & Sync',
                  const CloudSyncTab(),
                ),
              ),
            ],
          ),
          _buildCategoryCard(
            context,
            'Product',
            'Product and manufacturing configuration',
            Icons.category,
            [
              _buildConfigItem(
                'Product Types',
                Icons.category,
                () => _push(context, 'Product Types', const ProductTypesTab()),
              ),
              _buildConfigItem(
                'Products',
                Icons.inventory_2,
                () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const ProductScreen()),
                ),
              ),
              _buildConfigItem(
                'Job Types',
                Icons.work_history,
                () => _push(context, 'Job Types', const JobTypesTab()),
              ),
              _buildConfigItem(
                'Production Ratios',
                Icons.calculate,
                () => _push(
                  context,
                  'Production Ratios',
                  const ProductionRatiosTab(),
                ),
              ),
              _buildConfigItem(
                'Units of Measurement',
                Icons.straighten,
                () => _pushAppConfig(
                  context,
                  'Units of Measurement',
                  'Unit of Measurement',
                ),
              ),
            ],
          ),
          _buildCategoryCard(
            context,
            'Vehicle',
            'Vehicle-related configuration',
            Icons.directions_car,
            [
              _buildConfigItem(
                'Vehicle Types',
                Icons.local_shipping,
                () => _pushAppConfig(context, 'Vehicle Types', 'Vehicle Type'),
              ),
              _buildConfigItem(
                'Document Types',
                Icons.description,
                () => _pushAppConfig(
                  context,
                  'Vehicle Document Types',
                  'Vehicle Document Type',
                ),
              ),
              _buildConfigItem(
                'Maintenance Types',
                Icons.build,
                () => _pushAppConfig(
                  context,
                  'Maintenance Types',
                  'Maintenance Type',
                ),
              ),
              _buildConfigItem(
                'Maintenance Spares',
                Icons.build_circle,
                () => _pushAppConfig(
                  context,
                  'Spares Particulars',
                  'Maintenance Particular Spare',
                ),
              ),
              _buildConfigItem(
                'Maintenance Services',
                Icons.home_repair_service,
                () => _pushAppConfig(
                  context,
                  'Service Particulars',
                  'Maintenance Particular Service',
                ),
              ),
              _buildConfigItem(
                'Maintenance Repairs',
                Icons.car_repair,
                () => _pushAppConfig(
                  context,
                  'Repair Particulars',
                  'Maintenance Particular Repair',
                ),
              ),
              _buildConfigItem(
                'Maintenance Taxes',
                Icons.account_balance,
                () => _pushAppConfig(
                  context,
                  'Tax Particulars',
                  'Maintenance Particular Tax',
                ),
              ),
            ],
          ),
          _buildCategoryCard(
            context,
            'Contacts & Parties',
            'Customer and Vendor groups',
            Icons.people,
            [
              _buildConfigItem(
                'Customer Groups',
                Icons.groups,
                () => _pushAppConfig(
                  context,
                  'Customer Groups',
                  'Customer Group',
                ),
              ),
              _buildConfigItem(
                'Vendor Groups',
                Icons.business_center,
                () => _pushAppConfig(
                  context,
                  'Vendor Groups',
                  'Vendor Group',
                ),
              ),
            ],
          ),
          _buildCategoryCard(
            context,
            'Finance',
            'Finance-related configuration',
            Icons.attach_money,
            [
              _buildConfigItem(
                'Payment Accounts',
                Icons.account_balance_wallet,
                () => _push(
                  context,
                  'Payment Accounts',
                  const PaymentAccountScreen(),
                ),
              ),
              _buildConfigItem(
                'Payment Account Types',
                Icons.credit_card,
                () => _pushAppConfig(
                  context,
                  'Payment Account Types',
                  'Payment Account Type',
                ),
              ),
            ],
          ),
          _buildCategoryCard(
            context,
                        'Factory',
            'Factory-related configuration',
            Icons.precision_manufacturing,
            [
              _buildConfigItem(
                'Factory Asset Types',
                Icons.settings,
                () => _pushAppConfig(context, 'Factory Asset Types', 'Factory Asset Type'),
              ),
              _buildConfigItem(
                'Machinery Particulars',
                Icons.settings,
                () => _pushAppConfig(context, 'Machinery Particulars', 'Factory Asset Particular Machinery'),
              ),
              _buildConfigItem(
                'Electronics Particulars',
                Icons.settings,
                () => _pushAppConfig(context, 'Electronics Particulars', 'Factory Asset Particular Electronics'),
              ),
              _buildConfigItem(
                'Others Particulars',
                Icons.settings,
                () => _pushAppConfig(context, 'Others Particulars', 'Factory Asset Particular Others'),
              ),
              _buildConfigItem(
                'Factory Document Types',
                Icons.settings,
                () => _pushAppConfig(context, 'Factory Document Types', 'Factory Document Type'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// --- Dynamic App Configuration Component ---
class AppConfigList extends StatefulWidget {
  final String category;
  const AppConfigList({super.key, required this.category});

  @override
  State<AppConfigList> createState() => _AppConfigListState();
}

class _AppConfigListState extends State<AppConfigList> {
  List<Map<String, dynamic>> _configs = [];
  bool _isLoading = true;
  String _search = '';

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    setState(() => _isLoading = true);
    final api = Provider.of<ApiService>(context, listen: false);
    final data = await api.getAppConfigurations(category: widget.category);
    if (mounted) {
      setState(() {
        _configs = data;
        _isLoading = false;
      });
    }
  }

  Future<void> _showAddEditDialog([Map<String, dynamic>? item]) async {
    final nameCtrl = TextEditingController(text: item?['name']);
    bool isActive = (item?['status'] ?? 'Active') == 'Active';

    final res = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(item == null ? 'Add Option' : 'Edit Option'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameCtrl,
                decoration: const InputDecoration(
                  labelText: 'Name',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 16),
              SwitchListTile(
                title: const Text('Status (Active / Inactive)'),
                value: isActive,
                onChanged: (val) => setDialogState(() => isActive = val),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () async {
                if (nameCtrl.text.trim().isEmpty) return;
                final api = Provider.of<ApiService>(context, listen: false);
                final data = {
                  'category': widget.category,
                  'name': nameCtrl.text.trim(),
                  'status': isActive ? 'Active' : 'Inactive',
                };
                if (item == null) {
                  await api.addAppConfiguration(data);
                } else {
                  await api.updateAppConfiguration(item['id'], data);
                }
                if (context.mounted) Navigator.pop(ctx, true);
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );

    if (res == true) _loadData();
  }

  Future<void> _deleteConfig(Map<String, dynamic> item) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete Option'),
        content: Text('Are you sure you want to delete "${item['name']}"?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );

    if (confirm == true) {
      setState(() => _isLoading = true);
      final api = Provider.of<ApiService>(context, listen: false);
      await api.deleteAppConfiguration(item['id']);
      _loadData();
    }
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _configs
        .where(
          (c) => (c['name'] ?? '').toString().toLowerCase().contains(
            _search.toLowerCase(),
          ),
        )
        .toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    hintText: 'Search...',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (v) => setState(() => _search = v),
                ),
              ),
              const SizedBox(width: 12),
              ElevatedButton.icon(
                onPressed: () => _showAddEditDialog(),
                icon: const Icon(Icons.add),
                label: const Text('Add'),
              ),
            ],
          ),
        ),
        Expanded(
          child: _isLoading
              ? const Center(child: CircularProgressIndicator())
              : ListView.builder(
                  itemCount: filtered.length,
                  itemBuilder: (ctx, i) {
                    final item = filtered[i];
                    final isActive = item['status'] == 'Active';
                    return Card(
                      margin: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 4,
                      ),
                      child: ListTile(
                        title: Text(item['name'] ?? ''),
                        subtitle: Text('Status: ${item['status']}'),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              icon: const Icon(Icons.edit, color: Colors.blue),
                              onPressed: () => _showAddEditDialog(item),
                            ),
                            IconButton(
                              icon: const Icon(Icons.delete, color: Colors.red),
                              onPressed: () => _deleteConfig(item),
                            ),
                          ],
                        ),
                        leading: CircleAvatar(
                          backgroundColor: isActive
                              ? Colors.green.shade100
                              : Colors.red.shade100,
                          child: Icon(
                            isActive ? Icons.check : Icons.close,
                            color: isActive ? Colors.green : Colors.red,
                          ),
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

// --- Company Profile ---
class CompanyProfileTab extends StatefulWidget {
  const CompanyProfileTab({super.key});

  @override
  State<CompanyProfileTab> createState() => _CompanyProfileTabState();
}

class _CompanyProfileTabState extends State<CompanyProfileTab> {
  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final _ownerCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _gstCtrl = TextEditingController();
  final _addressCtrl = TextEditingController();
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadProfile();
  }

  Future<void> _loadProfile() async {
    final api = Provider.of<ApiService>(context, listen: false);
    final profile = await api.getCompanyProfile();
    if (profile != null) {
      _nameCtrl.text = profile['company_name'] ?? '';
      _ownerCtrl.text = profile['owner'] ?? '';
      _phoneCtrl.text = profile['phone'] ?? '';
      _emailCtrl.text = profile['email'] ?? '';
      _gstCtrl.text = profile['gst'] ?? '';
      _addressCtrl.text = profile['address'] ?? '';
    }
    setState(() => _isLoading = false);
  }

  Future<void> _saveProfile() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _isLoading = true);
    final api = Provider.of<ApiService>(context, listen: false);
    bool ok = await api.updateCompanyProfile({
      'company_name': _nameCtrl.text,
      'owner': _ownerCtrl.text,
      'phone': _phoneCtrl.text,
      'email': _emailCtrl.text,
      'gst': _gstCtrl.text,
      'address': _addressCtrl.text,
    });
    if (ok) {
      // refresh global state
      await Provider.of<CompanyProvider>(
        context,
        listen: false,
      ).fetchCompanyInfo(api);
    }
    setState(() => _isLoading = false);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ok ? 'Profile Updated' : 'Error updating')),
      );
    }
  }

  Future<void> _pickAndUploadLogo() async {
    final ImagePicker picker = ImagePicker();
    final XFile? image = await picker.pickImage(source: ImageSource.gallery);
    if (image != null) {
      setState(() => _isLoading = true);
      final api = Provider.of<ApiService>(context, listen: false);
      bool ok = await api.uploadLogo(image.path);
      if (ok) {
        // refresh global state
        await Provider.of<CompanyProvider>(
          context,
          listen: false,
        ).fetchCompanyInfo(api);
      }
      setState(() => _isLoading = false);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(ok ? 'Logo uploaded' : 'Upload failed')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) return const Center(child: CircularProgressIndicator());
    final company = Provider.of<CompanyProvider>(context);
    final logoPath = company.getLogoUrl();

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Form(
        key: _formKey,
        child: Column(
          children: [
            Card(
              color: Colors.teal.shade50,
              elevation: 0,
              margin: const EdgeInsets.only(bottom: 16),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
                side: BorderSide(color: Colors.teal.shade200),
              ),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 12,
                  runSpacing: 8,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.apartment, color: Colors.teal, size: 28),
                        const SizedBox(width: 12),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              "Organization Details",
                              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                            ),
                            Text(
                              "Active Company: ${company.companyName} (${company.currentCompanyCode ?? ''})",
                              style: TextStyle(fontSize: 11, color: Colors.grey.shade800),
                            ),
                          ],
                        ),
                      ],
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.teal,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          ),
                          icon: const Icon(Icons.add, size: 16),
                          label: const Text("Add Company", style: TextStyle(fontSize: 11)),
                          onPressed: () {
                            CompanySelectScreen.showAddCompanyDialog(context);
                          },
                        ),
                        const SizedBox(width: 8),
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.teal.shade800,
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          ),
                          icon: const Icon(Icons.swap_horiz, size: 16),
                          label: const Text("Switch", style: TextStyle(fontSize: 11)),
                          onPressed: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => const CompanySelectScreen(isFirstLogin: false),
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            GestureDetector(
              onTap: _pickAndUploadLogo,
              child: CircleAvatar(
                radius: 40,
                backgroundImage: (logoPath != null && logoPath.isNotEmpty)
                    ? (logoPath.startsWith('http')
                          ? NetworkImage(logoPath) as ImageProvider
                          : FileImage(File(logoPath)))
                    : null,
                child: (logoPath == null || logoPath.isEmpty)
                    ? const Icon(Icons.add_a_photo, size: 40)
                    : null,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              "Tap to upload logo",
              style: TextStyle(fontSize: 12, color: Colors.grey),
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _nameCtrl,
              decoration: const InputDecoration(labelText: 'Organisation / Company Name'),
            ),
            TextFormField(
              controller: _ownerCtrl,
              decoration: const InputDecoration(labelText: 'Owner / Administrator Name'),
            ),
            TextFormField(
              controller: _phoneCtrl,
              decoration: const InputDecoration(labelText: 'Phone'),
            ),
            TextFormField(
              controller: _emailCtrl,
              decoration: const InputDecoration(labelText: 'Email'),
            ),
            TextFormField(
              controller: _gstCtrl,
              decoration: const InputDecoration(labelText: 'GST Number'),
            ),
            TextFormField(
              controller: _addressCtrl,
              decoration: const InputDecoration(labelText: 'Address'),
            ),
            const SizedBox(height: 20),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                minimumSize: const Size(double.infinity, 44),
                backgroundColor: Colors.teal,
                foregroundColor: Colors.white,
              ),
              onPressed: _saveProfile,
              child: const Text('Save Profile'),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(double.infinity, 44),
                foregroundColor: Colors.teal,
              ),
              icon: const Icon(Icons.add_business),
              label: const Text("Manage Companies & Add New Company"),
              onPressed: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const CompanySelectScreen(isFirstLogin: false),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

// --- Credentials (formerly System Users) ---
typedef SystemUsersTab = CredentialsTab;

class CredentialsTab extends StatefulWidget {
  const CredentialsTab({super.key});

  @override
  State<CredentialsTab> createState() => _CredentialsTabState();
}

class _CredentialsTabState extends State<CredentialsTab> {
  List<dynamic> _users = [];
  List<Map<String, dynamic>> _accounts = [];
  List<Map<String, dynamic>> _roles = [];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    final api = Provider.of<ApiService>(context, listen: false);
    final users = await api.getUsers();
    final accounts = await api.fetchAccounts();
    List<Map<String, dynamic>> roles = [];
    try {
      roles = await api.fetchRoles();
    } catch (e) {
      debugPrint('[CredentialsTab] fetchRoles error: $e');
    }
    if (mounted) {
      setState(() {
        _users = users;
        _accounts = accounts;
        _roles = roles;
        _isLoading = false;
      });
    }
  }

  Future<void> _ensureRolesLoaded() async {
    try {
      final api = Provider.of<ApiService>(context, listen: false);
      final roles = await api.fetchRoles();
      if (roles.isNotEmpty && mounted) {
        setState(() {
          _roles = roles;
        });
      }
    } catch (e) {
      debugPrint('[CredentialsTab] _ensureRolesLoaded error: $e');
    }
  }

  List<DropdownMenuItem<String>> _buildRoleDropdownItems(String currentVal) {
    final items = <DropdownMenuItem<String>>[];
    final seen = <String>{};

    for (final r in _roles) {
      final name = r['name']?.toString() ?? '';
      if (name.isEmpty) continue;
      if (seen.add(name)) {
        final scope = r['scope']?.toString() ?? '';
        final scopeLabel = scope.isNotEmpty ? ' (${scope[0].toUpperCase()}${scope.substring(1)})' : '';
        items.add(
          DropdownMenuItem<String>(
            value: name,
            child: Text(
              '$name$scopeLabel',
              overflow: TextOverflow.ellipsis,
            ),
          ),
        );
      }
    }

    if (items.isEmpty) {
      for (final r in _standardRoles) {
        if (seen.add(r)) {
          items.add(DropdownMenuItem<String>(
            value: r,
            child: Text(r, overflow: TextOverflow.ellipsis),
          ));
        }
      }
    }

    if (currentVal.isNotEmpty && seen.add(currentVal)) {
      items.add(DropdownMenuItem<String>(
        value: currentVal,
        child: Text(currentVal, overflow: TextOverflow.ellipsis),
      ));
    }

    return items;
  }

  String? _getAccountName(dynamic accountId) {
    if (accountId == null) return null;
    final idInt = accountId is int ? accountId : int.tryParse(accountId.toString());
    if (idInt == null) return null;
    for (final a in _accounts) {
      if (a['id'] == idInt) {
        return a['name']?.toString();
      }
    }
    return null;
  }

  void _showAddDialog() async {
    await _ensureRolesLoaded();
    if (!mounted) return;

    final fullNameCtrl = TextEditingController();
    final unameCtrl = TextEditingController();
    final passCtrl = TextEditingController();
    final phoneCtrl = TextEditingController();
    final desigCtrl = TextEditingController();
    int? selectedAccountId;
    String roleValue = _roles.isNotEmpty ? (_roles.first['name']?.toString() ?? 'User') : 'User';

    showDialog(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            final screenWidth = MediaQuery.of(context).size.width;
            final dialogWidth = math.min(480.0, math.max(260.0, screenWidth - 72.0));

            return AlertDialog(
              insetPadding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 24.0),
              contentPadding: const EdgeInsets.fromLTRB(16.0, 16.0, 16.0, 12.0),
              titlePadding: const EdgeInsets.fromLTRB(16.0, 16.0, 16.0, 0),
              actionsPadding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 12.0),
              actionsOverflowButtonSpacing: 8,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              title: const Row(
                children: [
                  Icon(Icons.person, color: Colors.teal),
                  SizedBox(width: 8),
                  Expanded(child: Text('Add User Profile', overflow: TextOverflow.ellipsis)),
                ],
              ),
              content: SizedBox(
                width: dialogWidth,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextField(
                        controller: fullNameCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Person Name (Full Name) *',
                          hintText: 'e.g. Saravanan Ganesan',
                          prefixIcon: Icon(Icons.person_outline),
                          border: OutlineInputBorder(),
                          contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: unameCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Login Username *',
                          hintText: 'e.g. saravanan',
                          prefixIcon: Icon(Icons.account_circle_outlined),
                          border: OutlineInputBorder(),
                          contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: passCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Password *',
                          prefixIcon: Icon(Icons.lock_outline),
                          border: OutlineInputBorder(),
                          contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                        ),
                        obscureText: true,
                      ),
                      const SizedBox(height: 12),
                      DropdownButtonFormField<int?>(
                        value: selectedAccountId,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Relevant Account',
                          prefixIcon: Icon(Icons.account_balance_wallet_outlined),
                          border: OutlineInputBorder(),
                          contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                        ),
                        items: [
                          const DropdownMenuItem<int?>(
                            value: null,
                            child: Text('None / General Account', overflow: TextOverflow.ellipsis),
                          ),
                          ..._accounts.map((a) {
                            final aid = a['id'] is int ? a['id'] as int : int.parse(a['id'].toString());
                            final aname = a['name']?.toString() ?? 'Account';
                            final atype = a['type']?.toString() ?? '';
                            return DropdownMenuItem<int?>(
                              value: aid,
                              child: Text(
                                atype.isNotEmpty ? '$aname ($atype)' : aname,
                                overflow: TextOverflow.ellipsis,
                              ),
                            );
                          }),
                        ],
                        onChanged: (v) => setDialogState(() => selectedAccountId = v),
                      ),
                      const SizedBox(height: 12),
                      LayoutBuilder(
                        builder: (ctx, constraints) {
                          if (constraints.maxWidth < 360) {
                            return Column(
                              children: [
                                TextField(
                                  controller: phoneCtrl,
                                  decoration: const InputDecoration(
                                    labelText: 'Phone',
                                    prefixIcon: Icon(Icons.phone_outlined),
                                    border: OutlineInputBorder(),
                                    contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                                  ),
                                ),
                                const SizedBox(height: 12),
                                TextField(
                                  controller: desigCtrl,
                                  decoration: const InputDecoration(
                                    labelText: 'Designation',
                                    prefixIcon: Icon(Icons.badge_outlined),
                                    border: OutlineInputBorder(),
                                    contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                                  ),
                                ),
                              ],
                            );
                          }
                          return Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: phoneCtrl,
                                  decoration: const InputDecoration(
                                    labelText: 'Phone',
                                    prefixIcon: Icon(Icons.phone_outlined),
                                    border: OutlineInputBorder(),
                                    contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: TextField(
                                  controller: desigCtrl,
                                  decoration: const InputDecoration(
                                    labelText: 'Designation',
                                    prefixIcon: Icon(Icons.badge_outlined),
                                    border: OutlineInputBorder(),
                                    contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                                  ),
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                      const SizedBox(height: 12),
                      DropdownButtonFormField<String>(
                        value: roleValue,
                        isExpanded: true,
                        items: _buildRoleDropdownItems(roleValue),
                        onChanged: (v) {
                          if (v != null) setDialogState(() => roleValue = v);
                        },
                        decoration: const InputDecoration(
                          labelText: 'Assigned Role',
                          prefixIcon: Icon(Icons.shield_outlined),
                          border: OutlineInputBorder(),
                          contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                onPressed: () async {
                  final fullName = fullNameCtrl.text.trim();
                  final uname = unameCtrl.text.trim();
                  final pass = passCtrl.text;
                  if (uname.isEmpty) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Username cannot be empty')),
                    );
                    return;
                  }
                  if (pass.isEmpty) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Password cannot be empty')),
                    );
                    return;
                  }
                  final messenger = ScaffoldMessenger.of(context);
                  final api = Provider.of<ApiService>(context, listen: false);
                  Navigator.pop(context);
                  setState(() => _isLoading = true);
                  try {
                    final matchingRole = _roles.firstWhere(
                      (r) => r['name']?.toString() == roleValue || r['code']?.toString() == roleValue,
                      orElse: () => <String, dynamic>{},
                    );
                    final roleId = matchingRole['id'] is int
                        ? matchingRole['id'] as int
                        : int.tryParse(matchingRole['id']?.toString() ?? '');

                    await api.addUser({
                      'username': uname,
                      'name': fullName.isNotEmpty ? fullName : uname,
                      'relevant_account_id': selectedAccountId,
                      'hashed_password': pass,
                      'phone': phoneCtrl.text.trim(),
                      'designation': desigCtrl.text.trim(),
                      'role': roleValue,
                      if (roleId != null) 'role_id': roleId,
                    });
                    if (mounted) {
                      messenger.showSnackBar(
                        const SnackBar(content: Text('User profile created successfully'), backgroundColor: Colors.teal),
                      );
                    }
                  } catch (e) {
                    if (mounted) {
                      messenger.showSnackBar(
                        SnackBar(content: Text('Failed to add user profile: $e'), backgroundColor: Colors.red),
                      );
                    }
                  } finally {
                    if (mounted) {
                      await _loadData();
                    }
                  }
                },
                child: const Text('Add User Profile'),
              ),
            ],
          );
        },
      );
    },
  );
}

  void _showEditDialog(Map<String, dynamic> user) async {
    await _ensureRolesLoaded();
    if (!mounted) return;

    final fullNameCtrl = TextEditingController(text: user['name']?.toString() ?? user['username']?.toString() ?? '');
    final unameCtrl = TextEditingController(text: user['username']?.toString() ?? '');
    final passCtrl = TextEditingController(); // Never expose existing password or hash
    final phoneCtrl = TextEditingController(text: user['phone']?.toString() ?? '');
    final desigCtrl = TextEditingController(text: user['designation']?.toString() ?? '');
    int? selectedAccountId = user['relevant_account_id'] != null
        ? int.tryParse(user['relevant_account_id'].toString())
        : null;
    String roleValue = user['role']?.toString() ?? 'User';

    showDialog(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            final screenWidth = MediaQuery.of(context).size.width;
            final dialogWidth = math.min(480.0, math.max(260.0, screenWidth - 72.0));

            return AlertDialog(
              insetPadding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 24.0),
              contentPadding: const EdgeInsets.fromLTRB(16.0, 16.0, 16.0, 12.0),
              titlePadding: const EdgeInsets.fromLTRB(16.0, 16.0, 16.0, 0),
              actionsPadding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 12.0),
              actionsOverflowButtonSpacing: 8,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              title: const Row(
                children: [
                  Icon(Icons.edit, color: Colors.teal),
                  SizedBox(width: 8),
                  Expanded(child: Text('Edit User Profile', overflow: TextOverflow.ellipsis)),
                ],
              ),
              content: SizedBox(
                width: dialogWidth,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextField(
                        controller: fullNameCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Person Name (Full Name)',
                          prefixIcon: Icon(Icons.person_outline),
                          border: OutlineInputBorder(),
                          contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: unameCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Username',
                          prefixIcon: Icon(Icons.account_circle_outlined),
                          border: OutlineInputBorder(),
                          contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: passCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Password (leave blank to keep unchanged)',
                          prefixIcon: Icon(Icons.lock_outline),
                          border: OutlineInputBorder(),
                          contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                        ),
                        obscureText: true,
                      ),
                      const SizedBox(height: 12),
                      DropdownButtonFormField<int?>(
                        value: selectedAccountId,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Relevant Account',
                          prefixIcon: Icon(Icons.account_balance_wallet_outlined),
                          border: OutlineInputBorder(),
                          contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                        ),
                        items: [
                          const DropdownMenuItem<int?>(
                            value: null,
                            child: Text('None / General Account', overflow: TextOverflow.ellipsis),
                          ),
                          ..._accounts.map((a) {
                            final aid = a['id'] is int ? a['id'] as int : int.parse(a['id'].toString());
                            final aname = a['name']?.toString() ?? 'Account';
                            final atype = a['type']?.toString() ?? '';
                            return DropdownMenuItem<int?>(
                              value: aid,
                              child: Text(
                                atype.isNotEmpty ? '$aname ($atype)' : aname,
                                overflow: TextOverflow.ellipsis,
                              ),
                            );
                          }),
                        ],
                        onChanged: (v) => setDialogState(() => selectedAccountId = v),
                      ),
                      const SizedBox(height: 12),
                      LayoutBuilder(
                        builder: (ctx, constraints) {
                          if (constraints.maxWidth < 360) {
                            return Column(
                              children: [
                                TextField(
                                  controller: phoneCtrl,
                                  decoration: const InputDecoration(
                                    labelText: 'Phone',
                                    prefixIcon: Icon(Icons.phone_outlined),
                                    border: OutlineInputBorder(),
                                    contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                                  ),
                                ),
                                const SizedBox(height: 12),
                                TextField(
                                  controller: desigCtrl,
                                  decoration: const InputDecoration(
                                    labelText: 'Designation',
                                    prefixIcon: Icon(Icons.badge_outlined),
                                    border: OutlineInputBorder(),
                                    contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                                  ),
                                ),
                              ],
                            );
                          }
                          return Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: phoneCtrl,
                                  decoration: const InputDecoration(
                                    labelText: 'Phone',
                                    prefixIcon: Icon(Icons.phone_outlined),
                                    border: OutlineInputBorder(),
                                    contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: TextField(
                                  controller: desigCtrl,
                                  decoration: const InputDecoration(
                                    labelText: 'Designation',
                                    prefixIcon: Icon(Icons.badge_outlined),
                                    border: OutlineInputBorder(),
                                    contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                                  ),
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                      const SizedBox(height: 12),
                      DropdownButtonFormField<String>(
                        value: roleValue,
                        isExpanded: true,
                        items: _buildRoleDropdownItems(roleValue),
                        onChanged: (v) {
                          if (v != null) setDialogState(() => roleValue = v);
                        },
                        decoration: const InputDecoration(
                          labelText: 'Assigned Role',
                          prefixIcon: Icon(Icons.shield_outlined),
                          border: OutlineInputBorder(),
                          contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                onPressed: () async {
                  final uname = unameCtrl.text.trim();
                  if (uname.isEmpty) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Username cannot be empty')),
                    );
                    return;
                  }
                  final messenger = ScaffoldMessenger.of(context);
                  final api = Provider.of<ApiService>(context, listen: false);
                  Navigator.pop(context);
                  setState(() => _isLoading = true);
                  try {
                    final matchingRole = _roles.firstWhere(
                      (r) => r['name']?.toString() == roleValue || r['code']?.toString() == roleValue,
                      orElse: () => <String, dynamic>{},
                    );
                    final roleId = matchingRole['id'] is int
                        ? matchingRole['id'] as int
                        : int.tryParse(matchingRole['id']?.toString() ?? '');

                    final updateData = <String, dynamic>{
                      'username': uname,
                      'name': fullNameCtrl.text.trim(),
                      'relevant_account_id': selectedAccountId,
                      'phone': phoneCtrl.text.trim(),
                      'designation': desigCtrl.text.trim(),
                      'role': roleValue,
                      if (roleId != null) 'role_id': roleId,
                    };
                    if (passCtrl.text.isNotEmpty) {
                      updateData['hashed_password'] = passCtrl.text;
                      updateData['password'] = passCtrl.text;
                    }
                    final userId = user['id'] is int ? user['id'] as int : int.parse(user['id'].toString());
                    await api.updateUser(userId, updateData);
                    if (mounted) {
                      messenger.showSnackBar(
                        const SnackBar(content: Text('User profile updated successfully'), backgroundColor: Colors.teal),
                      );
                    }
                  } catch (e) {
                    if (mounted) {
                      messenger.showSnackBar(
                        SnackBar(content: Text('Failed to update user profile: $e'), backgroundColor: Colors.red),
                      );
                    }
                  } finally {
                    if (mounted) {
                      await _loadData();
                    }
                  }
                },
                child: const Text('Save Changes'),
              ),
            ],
          );
        },
      );
    },
  );
}

  Future<void> _deleteUser(dynamic rawId) async {
    final messenger = ScaffoldMessenger.of(context);
    final api = Provider.of<ApiService>(context, listen: false);
    final userId = rawId is int ? rawId : int.parse(rawId.toString());
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete User'),
        content: const Text('Are you sure you want to delete this user?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            child: const Text('Delete', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    if (confirm == true) {
      setState(() => _isLoading = true);
      try {
        await api.deleteUser(userId);
        if (mounted) {
          messenger.showSnackBar(
            const SnackBar(content: Text('User deleted successfully'), backgroundColor: Colors.teal),
          );
        }
      } catch (e) {
        if (mounted) {
          messenger.showSnackBar(
            SnackBar(content: Text('Failed to delete user: $e'), backgroundColor: Colors.red),
          );
        }
      } finally {
        if (mounted) {
          await _loadData();
        }
      }
    }
  }

  static const List<String> _standardRoles = [
    'SuperAdmin',
    'OrgAdmin',
    'CompanyAdmin',
    'Admin',
    'Manager',
    'Accountant',
    'SalesUser',
    'PurchaseUser',
    'HRUser',
    'Staff',
    'ReadOnly',
    'User',
  ];

  Future<void> _toggleUserStatus(Map<String, dynamic> user) async {
    final currentStatus = user['status']?.toString() ?? 'Active';
    final newStatus = currentStatus == 'Active' ? 'Inactive' : 'Active';
    final userId = user['id'] is int ? user['id'] as int : int.parse(user['id'].toString());

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${newStatus == 'Active' ? 'Activate' : 'Deactivate'} User Profile?'),
        content: Text('Are you sure you want to set status of "${user['username']}" to $newStatus?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: newStatus == 'Active' ? Colors.green : Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(newStatus, style: const TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );

    if (confirm == true) {
      setState(() => _isLoading = true);
      final api = Provider.of<ApiService>(context, listen: false);
      await api.updateUserStatus(userId, newStatus);
      await _loadData();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) return const Center(child: CircularProgressIndicator());
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12.0),
          child: Row(
            children: [
              ElevatedButton.icon(
                onPressed: _showAddDialog,
                icon: const Icon(Icons.person_add),
                label: const Text('Add User Profile'),
                style: ElevatedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                ),
              ),
              const Spacer(),
              IconButton(
                icon: const Icon(Icons.refresh),
                tooltip: 'Refresh',
                onPressed: _loadData,
              ),
            ],
          ),
        ),
        Expanded(
          child: _users.isEmpty
              ? const Center(
                  child: Text(
                    'No user profiles found. Tap "Add User Profile" to create one.',
                    style: TextStyle(color: Colors.grey),
                  ),
                )
              : ListView.builder(
                  itemCount: _users.length,
                  itemBuilder: (context, idx) {
                    final user = _users[idx];
                    final rawUname = user['username']?.toString() ?? 'User';
                    final fullName = user['name']?.toString();
                    final displayName = (fullName != null && fullName.isNotEmpty) ? fullName : rawUname;
                    final initial = displayName.isNotEmpty ? displayName[0].toUpperCase() : 'U';
                    final status = user['status']?.toString() ?? 'Active';
                    final isActive = status.toLowerCase() == 'active';
                    final accountName = _getAccountName(user['relevant_account_id']);

                    return Card(
                      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                      elevation: 1,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      child: ListTile(
                        leading: CircleAvatar(
                          backgroundColor: isActive ? Colors.teal.shade50 : Colors.grey.shade200,
                          child: Text(
                            initial,
                            style: TextStyle(
                              color: isActive ? Colors.teal.shade800 : Colors.grey,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        title: Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 8,
                          runSpacing: 2,
                          children: [
                            Text(
                              displayName,
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                            ),
                            if (displayName != rawUname)
                              Text(
                                '(@$rawUname)',
                                style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                              ),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: isActive ? Colors.green.shade50 : Colors.red.shade50,
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: isActive ? Colors.green.shade200 : Colors.red.shade200),
                              ),
                              child: Text(
                                status.toUpperCase(),
                                style: TextStyle(
                                  fontSize: 10,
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
                              Text('${user['designation'] ?? 'Staff'} • Role: ${user['role'] ?? 'User'}'),
                              if (accountName != null)
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.account_balance_wallet, size: 12, color: Colors.teal.shade700),
                                    const SizedBox(width: 4),
                                    Text(
                                      'Account: $accountName',
                                      style: TextStyle(fontSize: 12, color: Colors.teal.shade900, fontWeight: FontWeight.w500),
                                    ),
                                  ],
                                ),
                              if (user['phone'] != null && user['phone'].toString().isNotEmpty)
                                Text('Phone: ${user['phone']}', style: TextStyle(fontSize: 12, color: Colors.grey.shade600)),
                            ],
                          ),
                        ),
                        trailing: PopupMenuButton<String>(
                          icon: const Icon(Icons.more_vert),
                          tooltip: 'Actions',
                          onSelected: (val) {
                            if (val == 'edit') _showEditDialog(user);
                            if (val == 'status') _toggleUserStatus(user);
                            if (val == 'delete') _deleteUser(user['id']);
                          },
                          itemBuilder: (ctx) => [
                            const PopupMenuItem(
                              value: 'edit',
                              child: Row(
                                children: [
                                  Icon(Icons.edit, color: Colors.blue, size: 18),
                                  SizedBox(width: 8),
                                  Text('Edit User'),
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
                                  Text('Delete User'),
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
    );
  }
}

// --- Production Ratios ---
class ProductionRatiosTab extends StatefulWidget {
  const ProductionRatiosTab({super.key});

  @override
  State<ProductionRatiosTab> createState() => _ProductionRatiosTabState();
}

class _ProductionRatiosTabState extends State<ProductionRatiosTab> {
  List<dynamic> _ratios = [];
  List<dynamic> _products = [];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    final api = Provider.of<ApiService>(context, listen: false);
    final ratios = await api.getRatios();
    final prods = await api.getProducts();

    // Products are now the source for both manufactured items and raw materials
    setState(() {
      _ratios = ratios;
      _products = prods;
      _isLoading = false;
    });
  }

  void _showAddEditDialog([dynamic ratio]) {
    final isEdit = ratio != null;
    final fgQtyCtrl = TextEditingController(
      text: isEdit ? ratio['fg_qty'].toString() : '1.0',
    );
    final rmQtyCtrl = TextEditingController(
      text: isEdit ? ratio['rm_qty'].toString() : '1.0',
    );

    var finishedGoods = _products.where((p) {
      final name = p['product_type']?['name']?.toString().toLowerCase() ?? '';
      return name.contains('finished') ||
          name.contains('good') ||
          name.contains('fg');
    }).toList();
    if (finishedGoods.isEmpty)
      finishedGoods = _products; // Fallback if no specific type found

    var rawMaterials = _products.where((p) {
      final name = p['product_type']?['name']?.toString().toLowerCase() ?? '';
      return name.contains('raw') ||
          name.contains('material') ||
          name.contains('rm');
    }).toList();
    if (rawMaterials.isEmpty) rawMaterials = _products; // Fallback

    int? selectedProduct = (isEdit)
        ? ratio['product_id']
        : (finishedGoods.isNotEmpty ? finishedGoods.first['id'] : null);
    int? selectedMaterial = (isEdit)
        ? ratio['raw_material_product_id']
        : (rawMaterials.isNotEmpty ? rawMaterials.first['id'] : null);

    String fgUnit = isEdit ? (ratio['fg_unit_type'] ?? 'Primary') : 'Primary';
    String rmUnit = isEdit ? (ratio['rm_unit_type'] ?? 'Primary') : 'Primary';

    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) {
          final fg = selectedProduct != null
              ? _products.cast<Map<String, dynamic>?>().firstWhere(
                  (p) => p?['id'] == selectedProduct,
                  orElse: () => null,
                )
              : null;
          final rm = selectedMaterial != null
              ? _products.cast<Map<String, dynamic>?>().firstWhere(
                  (p) => p?['id'] == selectedMaterial,
                  orElse: () => null,
                )
              : null;

          List<String> fgUnits = ['Primary'];
          if (fg != null &&
              fg['secondary_unit'] != null &&
              fg['secondary_unit'].toString().isNotEmpty)
            fgUnits.add('Secondary');
          if (!fgUnits.contains(fgUnit)) fgUnit = fgUnits.first;

          List<String> rmUnits = ['Primary'];
          if (rm != null &&
              rm['secondary_unit'] != null &&
              rm['secondary_unit'].toString().isNotEmpty)
            rmUnits.add('Secondary');
          if (!rmUnits.contains(rmUnit)) rmUnit = rmUnits.first;

          return AlertDialog(
            title: Text(isEdit ? "Edit Ratio" : "Add Production Ratio"),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    "Finished Good",
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                  DropdownButtonFormField<int>(
                    value: selectedProduct,
                    isExpanded: true,
                    items: finishedGoods
                        .map(
                          (p) => DropdownMenuItem<int>(
                            value: p['id'],
                            child: Text(p['name']),
                          ),
                        )
                        .toList(),
                    onChanged: (v) => setDialogState(() => selectedProduct = v),
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: fgQtyCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: "Quantity",
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          value: fgUnit,
                          items: fgUnits.map((u) {
                            String label = u;
                            if (u == 'Primary')
                              label = fg?['primary_unit'] ?? 'Primary';
                            if (u == 'Secondary')
                              label = fg?['secondary_unit'] ?? 'Secondary';
                            return DropdownMenuItem(
                              value: u,
                              child: Text(label),
                            );
                          }).toList(),
                          onChanged: (v) => setDialogState(() => fgUnit = v!),
                          decoration: const InputDecoration(labelText: "Unit"),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  const Divider(),
                  const Text(
                    "Requires Raw Material",
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                  DropdownButtonFormField<int>(
                    value: selectedMaterial,
                    isExpanded: true,
                    items: rawMaterials
                        .map(
                          (p) => DropdownMenuItem<int>(
                            value: p['id'],
                            child: Text(p['name']),
                          ),
                        )
                        .toList(),
                    onChanged: (v) =>
                        setDialogState(() => selectedMaterial = v),
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: rmQtyCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: "Quantity",
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          value: rmUnit,
                          items: rmUnits.map((u) {
                            String label = u;
                            if (u == 'Primary')
                              label = rm?['primary_unit'] ?? 'Primary';
                            if (u == 'Secondary')
                              label = rm?['secondary_unit'] ?? 'Secondary';
                            return DropdownMenuItem(
                              value: u,
                              child: Text(label),
                            );
                          }).toList(),
                          onChanged: (v) => setDialogState(() => rmUnit = v!),
                          decoration: const InputDecoration(labelText: "Unit"),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text("Cancel"),
              ),
              ElevatedButton(
                onPressed: () async {
                  if (selectedProduct == null || selectedMaterial == null)
                    return;
                  final api = Provider.of<ApiService>(context, listen: false);
                  final data = {
                    'product_id': selectedProduct,
                    'raw_material_product_id': selectedMaterial,
                    'fg_qty': double.tryParse(fgQtyCtrl.text) ?? 1.0,
                    'fg_unit_type': fgUnit,
                    'rm_qty': double.tryParse(rmQtyCtrl.text) ?? 1.0,
                    'rm_unit_type': rmUnit,
                  };
                  Navigator.pop(context);
                  setState(() => _isLoading = true);
                  if (isEdit) {
                    await api.updateRatio(ratio['id'], data);
                  } else {
                    await api.addRatio(data);
                  }
                  _loadData();
                },
                child: Text(isEdit ? "Update" : "Add"),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _deleteRatio(int id) async {
    final messenger = ScaffoldMessenger.of(context);
    final api = Provider.of<ApiService>(context, listen: false);
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text("Delete Ratio?"),
        content: const Text(
          "Are you sure? This will stop automatic raw material deduction for this product.",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text("Cancel"),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text("Delete", style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );

    if (confirm == true) {
      setState(() => _isLoading = true);
      try {
        await api.deleteRatio(id);
        if (mounted) {
          messenger.showSnackBar(
            const SnackBar(content: Text('Production ratio deleted successfully'), backgroundColor: Colors.teal),
          );
        }
      } catch (e) {
        if (mounted) {
          messenger.showSnackBar(
            SnackBar(content: Text('Failed to delete ratio: $e'), backgroundColor: Colors.red),
          );
        }
      } finally {
        if (mounted) {
          await _loadData();
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) return const Center(child: CircularProgressIndicator());

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(16.0),
          child: ElevatedButton.icon(
            onPressed: () => _showAddEditDialog(),
            icon: const Icon(Icons.add),
            label: const Text("Define New Ratio"),
          ),
        ),
        Expanded(
          child: ListView.builder(
            itemCount: _ratios.length,
            itemBuilder: (context, index) {
              final r = _ratios[index];
              final fg = r['product'] ?? {};
              final rm = r['raw_material'] ?? {};

              String fgUnitLabel = r['fg_unit_type'] == 'Secondary'
                  ? (fg['secondary_unit'] ?? 'Secondary')
                  : (fg['primary_unit'] ?? 'Primary');
              String rmUnitLabel = r['rm_unit_type'] == 'Secondary'
                  ? (rm['secondary_unit'] ?? 'Secondary')
                  : (rm['primary_unit'] ?? 'Primary');

              return Card(
                margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: ListTile(
                  leading: const CircleAvatar(
                    child: Icon(Icons.compare_arrows),
                  ),
                  title: Text(fg['name'] ?? 'Unknown Product'),
                  subtitle: Text(
                    "${r['rm_qty']} $rmUnitLabel of ${rm['name'] ?? 'Unknown Material'} per ${r['fg_qty']} $fgUnitLabel",
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        icon: const Icon(Icons.edit, color: Colors.blue),
                        onPressed: () => _showAddEditDialog(r),
                      ),
                      IconButton(
                        icon: const Icon(Icons.delete, color: Colors.red),
                        onPressed: () => _deleteRatio(r['id']),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

// --- Product Types ---
class ProductTypesTab extends StatefulWidget {
  const ProductTypesTab({super.key});

  @override
  State<ProductTypesTab> createState() => _ProductTypesTabState();
}

class _ProductTypesTabState extends State<ProductTypesTab> {
  List<dynamic> _types = [];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadTypes();
  }

  Future<void> _loadTypes() async {
    final api = Provider.of<ApiService>(context, listen: false);
    final types = await api.getProductTypes();
    setState(() {
      _types = types;
      _isLoading = false;
    });
  }

  void _showAddEditDialog([dynamic type]) {
    final isEdit = type != null;
    final nameCtrl = TextEditingController(text: isEdit ? type['name'] : '');

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(isEdit ? "Edit Product Type" : "Add Product Type"),
        content: TextField(
          controller: nameCtrl,
          decoration: const InputDecoration(
            labelText: "Type Name",
            hintText: "e.g. Raw Material",
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text("Cancel"),
          ),
          ElevatedButton(
            onPressed: () async {
              if (nameCtrl.text.isEmpty) return;
              final api = Provider.of<ApiService>(context, listen: false);
              Navigator.pop(context);
              setState(() => _isLoading = true);
              if (isEdit) {
                await api.updateProductType(type['id'], {
                  'name': nameCtrl.text,
                });
              } else {
                await api.addProductType({'name': nameCtrl.text});
              }
              _loadTypes();
            },
            child: Text(isEdit ? "Update" : "Add"),
          ),
        ],
      ),
    );
  }

  Future<void> _deleteType(int id) async {
    final api = Provider.of<ApiService>(context, listen: false);
    setState(() => _isLoading = true);
    bool ok = await api.deleteProductType(id);
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Cannot delete type linked to products")),
      );
    }
    _loadTypes();
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) return const Center(child: CircularProgressIndicator());

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(16.0),
          child: ElevatedButton.icon(
            onPressed: () => _showAddEditDialog(),
            icon: const Icon(Icons.add),
            label: const Text("Add New Product Type"),
          ),
        ),
        Expanded(
          child: ListView.builder(
            itemCount: _types.length,
            itemBuilder: (context, index) {
              final t = _types[index];
              return ListTile(
                leading: const Icon(Icons.label),
                title: Text(t['name']),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.edit, color: Colors.blue),
                      onPressed: () => _showAddEditDialog(t),
                    ),
                    IconButton(
                      icon: const Icon(Icons.delete, color: Colors.red),
                      onPressed: () => _deleteType(t['id']),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

// --- Display Preferences ---
class DisplayPrefsTab extends StatefulWidget {
  const DisplayPrefsTab({super.key});

  @override
  State<DisplayPrefsTab> createState() => _DisplayPrefsTabState();
}

class _DisplayPrefsTabState extends State<DisplayPrefsTab> {
  String _selectedUnit = 'Primary';
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadPreference();
  }

  Future<void> _loadPreference() async {
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      _selectedUnit = prefs.getString('default_inventory_unit') ?? 'Primary';
      _isLoading = false;
    });
  }

  Future<void> _savePreference(String? value) async {
    if (value == null) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('default_inventory_unit', value);
    setState(() {
      _selectedUnit = value;
    });
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Preference saved: $value unit will be primary'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) return const Center(child: CircularProgressIndicator());

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const ListTile(
          title: Text(
            "Inventory Display Settings",
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
          ),
          subtitle: Text(
            "Configure how units are displayed across Stock and Production screens.",
          ),
        ),
        const Divider(),
        const Padding(
          padding: EdgeInsets.all(16.0),
          child: Text(
            "Default Display Unit",
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
        ),
        RadioListTile<String>(
          title: const Text("Primary Unit"),
          subtitle: const Text(
            "Show the main product unit (e.g., KG, Numbers) as the primary value.",
          ),
          value: 'Primary',
          groupValue: _selectedUnit,
          onChanged: _savePreference,
        ),
        RadioListTile<String>(
          title: const Text("Secondary Unit"),
          subtitle: const Text(
            "Show the secondary unit (e.g., Load, Bundle) as the primary value where applicable.",
          ),
          value: 'Secondary',
          groupValue: _selectedUnit,
          onChanged: _savePreference,
        ),
        const SizedBox(height: 20),
        const Card(
          color: Colors.blueGrey,
          child: Padding(
            padding: EdgeInsets.all(16.0),
            child: Text(
              "Note: This setting will swap the display order. The selected unit will appear in bold at the top, and the alternative unit will appear below it in a smaller font.",
              style: TextStyle(color: Colors.white, fontSize: 13),
            ),
          ),
        ),
      ],
    );
  }
}

// --- Job Types ---
class JobTypesTab extends StatefulWidget {
  const JobTypesTab({super.key});

  @override
  State<JobTypesTab> createState() => _JobTypesTabState();
}

class _JobTypesTabState extends State<JobTypesTab> {
  List<dynamic> _types = [];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadTypes();
  }

  Future<void> _loadTypes() async {
    final api = Provider.of<ApiService>(context, listen: false);
    final list = await api.getJobTypes();
    setState(() {
      _types = list;
      _isLoading = false;
    });
  }

  void _showAddEditDialog([Map<String, dynamic>? type]) {
    final isEdit = type != null;
    final nameCtrl = TextEditingController(text: isEdit ? type['name'] : '');

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(isEdit ? "Edit Job Type" : "Add Job Type"),
        content: TextField(
          controller: nameCtrl,
          decoration: const InputDecoration(labelText: "Job Type Name"),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text("Cancel"),
          ),
          ElevatedButton(
            onPressed: () async {
              final name = nameCtrl.text.trim();
              if (name.isEmpty) return;
              final messenger = ScaffoldMessenger.of(context);
              final api = Provider.of<ApiService>(context, listen: false);
              Navigator.pop(context);
              setState(() => _isLoading = true);
              try {
                if (isEdit) {
                  await api.updateJobType(type['id'], {'name': name});
                  if (mounted) {
                    messenger.showSnackBar(
                      const SnackBar(content: Text('Job type updated successfully'), backgroundColor: Colors.teal),
                    );
                  }
                } else {
                  await api.addJobType({'name': name});
                  if (mounted) {
                    messenger.showSnackBar(
                      const SnackBar(content: Text('Job type added successfully'), backgroundColor: Colors.teal),
                    );
                  }
                }
              } catch (e) {
                if (mounted) {
                  messenger.showSnackBar(
                    SnackBar(content: Text('Failed to save job type: $e'), backgroundColor: Colors.red),
                  );
                }
              } finally {
                if (mounted) {
                  await _loadTypes();
                }
              }
            },
            child: Text(isEdit ? "Update" : "Add"),
          ),
        ],
      ),
    );
  }

  Future<void> _deleteType(int id) async {
    final messenger = ScaffoldMessenger.of(context);
    final api = Provider.of<ApiService>(context, listen: false);
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("Delete Job Type?"),
        content: const Text("Are you sure you want to delete this job type?"),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text("Cancel"),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            child: const Text("Delete"),
          ),
        ],
      ),
    );

    if (confirm == true) {
      setState(() => _isLoading = true);
      try {
        await api.deleteJobType(id);
        if (mounted) {
          messenger.showSnackBar(
            const SnackBar(content: Text('Job type deleted successfully'), backgroundColor: Colors.teal),
          );
        }
      } catch (e) {
        if (mounted) {
          messenger.showSnackBar(
            SnackBar(content: Text('Failed to delete job type: $e'), backgroundColor: Colors.red),
          );
        }
      } finally {
        if (mounted) {
          await _loadTypes();
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) return const Center(child: CircularProgressIndicator());

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(16.0),
          child: ElevatedButton.icon(
            onPressed: () => _showAddEditDialog(),
            icon: const Icon(Icons.add),
            label: const Text("Add New Job Type"),
          ),
        ),
        Expanded(
          child: _types.isEmpty
              ? const Center(
                  child: Text(
                    "No Job Types configured. Add one to get started.",
                  ),
                )
              : ListView.builder(
                  itemCount: _types.length,
                  itemBuilder: (context, index) {
                    final t = _types[index];
                    return ListTile(
                      leading: const Icon(Icons.work),
                      title: Text(t['name']),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            icon: const Icon(Icons.edit, color: Colors.blue),
                            onPressed: () => _showAddEditDialog(t),
                          ),
                          IconButton(
                            icon: const Icon(Icons.delete, color: Colors.red),
                            onPressed: () => _deleteType(t['id']),
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

// --- Cloud Database & Sync Tab ---
class CloudSyncTab extends StatefulWidget {
  const CloudSyncTab({super.key});

  @override
  State<CloudSyncTab> createState() => _CloudSyncTabState();
}

class _CloudSyncTabState extends State<CloudSyncTab> {
  bool _isTesting = false;
  String? _testMessage;
  bool _testSuccess = false;
  Map<String, dynamic> _cloudStats = {};
  bool _loadingStats = false;
  String _activeDbName = CloudDatabaseConfig.defaultDatabase;
  String _activeHost = CloudDatabaseConfig.defaultHost;
  int _activePort = CloudDatabaseConfig.defaultPort;

  @override
  void initState() {
    super.initState();
    _loadDbConfig();
    _fetchCloudStats();
  }

  Future<void> _loadDbConfig() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (mounted) {
        setState(() {
          _activeDbName = prefs.getString('cloud_mysql_db') ?? CloudDatabaseConfig.defaultDatabase;
          _activeHost = prefs.getString('cloud_mysql_host') ?? CloudDatabaseConfig.defaultHost;
          _activePort = prefs.getInt('cloud_mysql_port') ?? CloudDatabaseConfig.defaultPort;
        });
      }
    } catch (_) {}
  }

  Future<void> _fetchCloudStats() async {
    setState(() => _loadingStats = true);
    final api = Provider.of<ApiService>(context, listen: false);
    final companyProvider = Provider.of<CompanyProvider>(context, listen: false);
    final compId = companyProvider.currentCompanyId ?? 1;
    try {
      final token = await api.loadToken().then((_) => api.token);
      final uri = Uri.parse('${api.baseUrl}/sync/stats');
      final res = await http.get(uri, headers: {
        'Authorization': 'Bearer $token',
        'X-Company-ID': compId.toString(),
      }).timeout(const Duration(seconds: 15));

      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body);
        if (decoded is Map<String, dynamic>) {
          setState(() {
            _cloudStats = decoded;
            _loadingStats = false;
          });
          return;
        }
      }
    } catch (_) {}
    if (mounted) setState(() => _loadingStats = false);
  }

  Future<void> _testConnection() async {
    setState(() {
      _isTesting = true;
      _testMessage = "Testing connection to cloud backend & database...";
    });
    final api = Provider.of<ApiService>(context, listen: false);
    final stopwatch = Stopwatch()..start();
    try {
      final uri = Uri.parse('${api.baseUrl}/sync/tables');
      final res = await http.get(uri).timeout(const Duration(seconds: 35));
      stopwatch.stop();
      if (res.statusCode == 200) {
        setState(() {
          _isTesting = false;
          _testSuccess = true;
          _testMessage = "Connected successfully! Hostinger MySQL backend reachable via ${api.baseUrl} in ${stopwatch.elapsedMilliseconds}ms.";
        });
        _fetchCloudStats();
      } else {
        setState(() {
          _isTesting = false;
          _testSuccess = false;
          _testMessage = "Server responded with HTTP ${res.statusCode} (${res.reasonPhrase}).";
        });
      }
    } catch (e) {
      stopwatch.stop();
      setState(() {
        _isTesting = false;
        _testSuccess = false;
        _testMessage = "Connection failed: $e";
      });
    }
  }

  void _showChangeServerDialog() {
    final api = Provider.of<ApiService>(context, listen: false);
    final urlCtrl = TextEditingController(text: api.baseUrl);

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("Change Cloud Server URL"),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: urlCtrl,
              decoration: const InputDecoration(
                labelText: "Server Base URL",
                hintText: "https://coir-mill.onrender.com",
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              children: [
                ActionChip(
                  label: const Text("Hostinger via Render"),
                  onPressed: () => urlCtrl.text = "https://coir-mill.onrender.com",
                ),
                ActionChip(
                  label: const Text("Android Emulator"),
                  onPressed: () => urlCtrl.text = "http://10.0.2.2:8000",
                ),
                ActionChip(
                  label: const Text("Localhost"),
                  onPressed: () => urlCtrl.text = "http://127.0.0.1:8000",
                ),
              ],
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text("Cancel")),
          ElevatedButton(
            onPressed: () async {
              final newUrl = urlCtrl.text.trim();
              if (newUrl.isNotEmpty) {
                await api.setBaseUrl(newUrl);
                if (mounted) {
                  setState(() {});
                  Navigator.pop(ctx);
                  _testConnection();
                }
              }
            },
            child: const Text("Save & Connect"),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final api = Provider.of<ApiService>(context);
    final companyProvider = Provider.of<CompanyProvider>(context);
    final compName = companyProvider.companyName;
    final compId = companyProvider.currentCompanyId ?? 1;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // Card 1: Cloud Server & DB Information
        Card(
          elevation: 2,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.cloud, color: Colors.teal, size: 28),
                    const SizedBox(width: 10),
                    const Expanded(
                      child: Text(
                        "Cloud Database Configuration",
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.edit, color: Colors.blue),
                      tooltip: "Edit Server URL",
                      onPressed: _showChangeServerDialog,
                    ),
                  ],
                ),
                const Divider(),
                const SizedBox(height: 6),
                _buildInfoRow("Active Company", "$compName (ID: $compId)"),
                const SizedBox(height: 6),
                _buildInfoRow("Backend Gateway", api.baseUrl),
                const SizedBox(height: 6),
                _buildInfoRow("Target Database", _activeDbName),
                const SizedBox(height: 6),
                _buildInfoRow("Database Host", "$_activeHost:$_activePort"),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _isTesting ? null : _testConnection,
                        icon: _isTesting
                            ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                            : const Icon(Icons.network_check),
                        label: Text(_isTesting ? "Testing..." : "Test Cloud Connection"),
                      ),
                    ),
                  ],
                ),
                if (_testMessage != null) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: _testSuccess ? Colors.green.shade50 : Colors.red.shade50,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: _testSuccess ? Colors.green.shade300 : Colors.red.shade300),
                    ),
                    child: Text(
                      _testMessage!,
                      style: TextStyle(
                        fontSize: 12,
                        color: _testSuccess ? Colors.green.shade900 : Colors.red.shade900,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),

        const SizedBox(height: 16),

        // Card 2: Manual Sync Control
        Card(
          elevation: 2,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Icon(Icons.sync, color: Colors.teal, size: 28),
                    SizedBox(width: 10),
                    Text(
                      "Data Synchronization",
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                    ),
                  ],
                ),
                const Divider(),
                const SizedBox(height: 6),
                ValueListenableBuilder<SyncStatus>(
                  valueListenable: SyncService.syncStatus,
                  builder: (context, status, _) {
                    return ValueListenableBuilder<DateTime?>(
                      valueListenable: SyncService.lastSyncTime,
                      builder: (context, lastSync, _) {
                        final timeStr = lastSync != null
                            ? DateFormat('hh:mm:ss a, dd MMM yyyy').format(lastSync)
                            : 'Not yet synchronized in this session';
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _buildInfoRow("Sync Status", status.name.toUpperCase()),
                            const SizedBox(height: 6),
                            _buildInfoRow("Last Sync Time", timeStr),
                          ],
                        );
                      },
                    );
                  },
                ),
                const SizedBox(height: 14),
                ValueListenableBuilder<SyncStatus>(
                  valueListenable: SyncService.syncStatus,
                  builder: (context, status, _) {
                    final isSyncing = status == SyncStatus.syncing;
                    return SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.teal,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 12),
                        ),
                        onPressed: isSyncing
                            ? null
                            : () async {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(content: Text("Connecting directly to Hostinger cloud database...")),
                                );
                                final res = await SyncService().syncAllDetailed();
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(res.message),
                                      backgroundColor: res.success ? Colors.teal : Colors.red,
                                      duration: const Duration(seconds: 4),
                                    ),
                                  );
                                  _fetchCloudStats();
                                }
                              },
                        icon: isSyncing
                            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                            : const Icon(Icons.cloud_done),
                        label: Text(isSyncing ? "Connecting..." : "Test Cloud Database Connection"),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        ),

        const SizedBox(height: 16),

        // Card 3: Cloud Database Row Counts
        Card(
          elevation: 2,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Row(
                      children: [
                        Icon(Icons.table_chart, color: Colors.teal, size: 24),
                        SizedBox(width: 10),
                        Text(
                          "Hostinger Cloud Row Counts",
                          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                        ),
                      ],
                    ),
                    IconButton(
                      icon: const Icon(Icons.refresh, size: 20),
                      tooltip: "Refresh Cloud Table Counts",
                      onPressed: _loadingStats ? null : _fetchCloudStats,
                    ),
                  ],
                ),
                const Divider(),
                if (_loadingStats)
                  const Center(
                    child: Padding(
                      padding: EdgeInsets.all(16.0),
                      child: CircularProgressIndicator(),
                    ),
                  )
                else if (_cloudStats.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8.0),
                    child: Text(
                      "Could not load cloud statistics. Ensure server is online and you are logged in.",
                      style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                    ),
                  )
                else
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: _cloudStats.entries
                        .where((e) => (e.value as int? ?? 0) > 0)
                        .map((e) => Chip(
                              label: Text("${e.key}: ${e.value}"),
                              backgroundColor: Colors.teal.shade50,
                              labelStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
                            ))
                        .toList(),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildInfoRow(String label, String value) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 130,
          child: Text(
            label,
            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13, color: Colors.black87),
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: TextStyle(fontSize: 13, color: Colors.grey.shade800),
          ),
        ),
      ],
    );
  }
}

