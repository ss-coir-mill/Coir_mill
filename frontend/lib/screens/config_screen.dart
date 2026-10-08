import 'dart:io';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/api_service.dart';
import '../widgets/custom_scaffold.dart';
import 'package:image_picker/image_picker.dart';
import '../providers/company_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'payment_account_screen.dart';
import 'product_screen.dart';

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
                'Company Profile',
                Icons.business,
                () => _push(
                  context,
                  'Company Profile',
                  const CompanyProfileTab(),
                ),
              ),
              _buildConfigItem(
                'System Users',
                Icons.manage_accounts,
                () => _push(context, 'System Users', const SystemUsersTab()),
              ),
              _buildConfigItem(
                'Display Prefs',
                Icons.settings_display,
                () => _push(context, 'Display Prefs', const DisplayPrefsTab()),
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
              decoration: const InputDecoration(labelText: 'Company Name'),
            ),
            TextFormField(
              controller: _ownerCtrl,
              decoration: const InputDecoration(labelText: 'Owner Name'),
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
              onPressed: _saveProfile,
              child: const Text('Save Profile'),
            ),
          ],
        ),
      ),
    );
  }
}

// --- System Users ---
class SystemUsersTab extends StatefulWidget {
  const SystemUsersTab({super.key});

  @override
  State<SystemUsersTab> createState() => _SystemUsersTabState();
}

class _SystemUsersTabState extends State<SystemUsersTab> {
  List<dynamic> _users = [];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadUsers();
  }

  Future<void> _loadUsers() async {
    final api = Provider.of<ApiService>(context, listen: false);
    final users = await api.getUsers();
    setState(() {
      _users = users;
      _isLoading = false;
    });
  }

  void _showAddDialog() {
    final nameCtrl = TextEditingController();
    final passCtrl = TextEditingController();
    final phoneCtrl = TextEditingController();
    final desigCtrl = TextEditingController();
    String roleValue = 'User';

    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Add User'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(labelText: 'Username'),
                ),
                TextField(
                  controller: passCtrl,
                  decoration: const InputDecoration(labelText: 'Password'),
                  obscureText: true,
                ),
                TextField(
                  controller: phoneCtrl,
                  decoration: const InputDecoration(labelText: 'Phone'),
                ),
                TextField(
                  controller: desigCtrl,
                  decoration: const InputDecoration(labelText: 'Designation'),
                ),
                DropdownButtonFormField<String>(
                  value: roleValue,
                  items: ['Admin', 'Manager', 'User']
                      .map((r) => DropdownMenuItem(value: r, child: Text(r)))
                      .toList(),
                  onChanged: (v) => roleValue = v!,
                  decoration: const InputDecoration(labelText: 'Role'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () async {
                Navigator.pop(context);
                setState(() => _isLoading = true);
                final api = Provider.of<ApiService>(context, listen: false);
                await api.addUser({
                  'username': nameCtrl.text,
                  'hashed_password': passCtrl.text,
                  'phone': phoneCtrl.text,
                  'designation': desigCtrl.text,
                  'role': roleValue,
                });
                _loadUsers();
              },
              child: const Text('Add'),
            ),
          ],
        );
      },
    );
  }

  void _showEditDialog(Map<String, dynamic> user) {
    final nameCtrl = TextEditingController(text: user['username']);
    final passCtrl = TextEditingController(text: user['hashed_password'] ?? '');
    final phoneCtrl = TextEditingController(text: user['phone'] ?? '');
    final desigCtrl = TextEditingController(text: user['designation'] ?? '');
    String roleValue = user['role'] ?? 'User';
    if (!['Admin', 'Manager', 'User'].contains(roleValue)) roleValue = 'User';

    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Edit User'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(labelText: 'Username'),
                ),
                TextField(
                  controller: passCtrl,
                  decoration: const InputDecoration(labelText: 'Password'),
                  obscureText: true,
                ),
                TextField(
                  controller: phoneCtrl,
                  decoration: const InputDecoration(labelText: 'Phone'),
                ),
                TextField(
                  controller: desigCtrl,
                  decoration: const InputDecoration(labelText: 'Designation'),
                ),
                DropdownButtonFormField<String>(
                  value: roleValue,
                  items: ['Admin', 'Manager', 'User']
                      .map((r) => DropdownMenuItem(value: r, child: Text(r)))
                      .toList(),
                  onChanged: (v) => roleValue = v!,
                  decoration: const InputDecoration(labelText: 'Role'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () async {
                Navigator.pop(context);
                setState(() => _isLoading = true);
                final api = Provider.of<ApiService>(context, listen: false);
                await api.updateUser(user['id'], {
                  'username': nameCtrl.text,
                  'hashed_password': passCtrl.text,
                  'phone': phoneCtrl.text,
                  'designation': desigCtrl.text,
                  'role': roleValue,
                });
                _loadUsers();
              },
              child: const Text('Save'),
            ),
          ],
        );
      },
    );
  }

  Future<void> _deleteUser(int id) async {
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
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirm == true) {
      setState(() => _isLoading = true);
      final api = Provider.of<ApiService>(context, listen: false);
      await api.deleteUser(id);
      _loadUsers();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) return const Center(child: CircularProgressIndicator());
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(8.0),
          child: ElevatedButton.icon(
            onPressed: _showAddDialog,
            icon: const Icon(Icons.add),
            label: const Text('Add User'),
          ),
        ),
        Expanded(
          child: ListView.builder(
            itemCount: _users.length,
            itemBuilder: (context, idx) {
              final user = _users[idx];
              return ListTile(
                leading: CircleAvatar(
                  child: Text(user['username'][0].toUpperCase()),
                ),
                title: Text(user['username']),
                subtitle: Text(
                  '${user['designation'] ?? ''} - ${user['role']}',
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(user['phone'] ?? ''),
                    IconButton(
                      icon: const Icon(Icons.edit, color: Colors.blue),
                      onPressed: () => _showEditDialog(user),
                    ),
                    IconButton(
                      icon: const Icon(Icons.delete, color: Colors.red),
                      onPressed: () => _deleteUser(user['id']),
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
      await Provider.of<ApiService>(context, listen: false).deleteRatio(id);
      _loadData();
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
              if (nameCtrl.text.trim().isEmpty) return;
              final api = Provider.of<ApiService>(context, listen: false);
              Navigator.pop(context);
              setState(() => _isLoading = true);
              if (isEdit) {
                await api.updateJobType(type['id'], {
                  'name': nameCtrl.text.trim(),
                });
              } else {
                await api.addJobType({'name': nameCtrl.text.trim()});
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
    await api.deleteJobType(id);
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
