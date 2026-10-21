import 'package:flutter/material.dart';
import '../../services/api_service.dart';
import '../../widgets/custom_scaffold.dart';
import 'company_management_screen.dart';

class OrganizationManagementScreen extends StatefulWidget {
  const OrganizationManagementScreen({Key? key}) : super(key: key);

  @override
  State<OrganizationManagementScreen> createState() => _OrganizationManagementScreenState();
}

class _OrganizationManagementScreenState extends State<OrganizationManagementScreen> {
  final ApiService _api = ApiService();
  bool _isLoading = true;
  String? _error;
  List<Map<String, dynamic>> _organisations = [];
  String _searchQuery = '';

  @override
  void initState() {
    super.initState();
    _loadOrganisations();
  }

  Future<void> _loadOrganisations() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final orgs = await _api.fetchOrganisations();
      setState(() {
        _organisations = orgs;
        _isLoading = false;
      });
    } catch (e) {
      setState(() {
        _error = 'Failed to load organisations: $e';
        _isLoading = false;
      });
    }
  }

  void _showCreateEditDialog({Map<String, dynamic>? org}) {
    final isEdit = org != null;
    final nameCtrl = TextEditingController(text: org?['name']?.toString() ?? '');
    final codeCtrl = TextEditingController(text: org?['code']?.toString() ?? '');
    final descCtrl = TextEditingController(text: org?['description']?.toString() ?? '');
    final phoneCtrl = TextEditingController(text: org?['phone']?.toString() ?? '');
    final emailCtrl = TextEditingController(text: org?['email']?.toString() ?? '');
    final addressCtrl = TextEditingController(text: org?['address']?.toString() ?? '');
    String status = org?['status']?.toString() ?? 'Active';

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Row(
            children: [
              Icon(isEdit ? Icons.edit_note : Icons.add_business, color: Theme.of(context).primaryColor),
              const SizedBox(width: 8),
              Text(isEdit ? 'Edit Organisation' : 'Create New Organisation'),
            ],
          ),
          content: SingleChildScrollView(
            child: SizedBox(
              width: 480,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Organisation Name *',
                      hintText: 'e.g. SS Coir Group',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: codeCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Organisation Code *',
                      hintText: 'e.g. SS_COIR_GROUP',
                      border: OutlineInputBorder(),
                    ),
                    textCapitalization: TextCapitalization.characters,
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    value: status,
                    decoration: const InputDecoration(
                      labelText: 'Status',
                      border: OutlineInputBorder(),
                    ),
                    items: const [
                      DropdownMenuItem(value: 'Active', child: Text('Active')),
                      DropdownMenuItem(value: 'Inactive', child: Text('Inactive')),
                      DropdownMenuItem(value: 'Suspended', child: Text('Suspended')),
                    ],
                    onChanged: (val) {
                      if (val != null) setDialogState(() => status = val);
                    },
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: descCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Description',
                      hintText: 'Brief summary of the organisation',
                      border: OutlineInputBorder(),
                    ),
                    maxLines: 2,
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: phoneCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Phone',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: emailCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Email',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: addressCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Address',
                      border: OutlineInputBorder(),
                    ),
                    maxLines: 2,
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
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

                if (isEdit) {
                  final orgId = org!['id'] as int;
                  await _api.updateOrganisation(
                    orgId,
                    name: name,
                    code: code,
                    status: status,
                    description: descCtrl.text.trim(),
                    phone: phoneCtrl.text.trim(),
                    email: emailCtrl.text.trim(),
                    address: addressCtrl.text.trim(),
                  );
                } else {
                  await _api.createOrganisation(name: name, code: code);
                }
                await _loadOrganisations();
              },
              child: Text(isEdit ? 'Save Changes' : 'Create Organisation'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _toggleOrgStatus(Map<String, dynamic> org) async {
    final currentStatus = org['status']?.toString() ?? 'Active';
    final newStatus = currentStatus == 'Active' ? 'Inactive' : 'Active';
    final orgId = org['id'] is int ? org['id'] as int : int.parse(org['id'].toString());

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${newStatus == 'Active' ? 'Activate' : 'Deactivate'} Organisation?'),
        content: Text(
          'Are you sure you want to change status of "${org['name']}" to $newStatus?\n'
          '${newStatus == 'Inactive' ? 'All affiliated companies will also become inaccessible to users.' : ''}',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: newStatus == 'Active' ? Colors.green : Colors.red,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(newStatus, style: const TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );

    if (confirm == true) {
      setState(() => _isLoading = true);
      await _api.setOrganisationStatus(orgId, newStatus);
      await _loadOrganisations();
    }
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _organisations.where((o) {
      final q = _searchQuery.toLowerCase();
      final n = (o['name']?.toString() ?? '').toLowerCase();
      final c = (o['code']?.toString() ?? '').toLowerCase();
      return n.contains(q) || c.contains(q);
    }).toList();

    return CustomScaffold(
      title: 'Organisation Management',
      body: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          children: [
            // Top Action & Search Bar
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
                          hintText: 'Search organisations by name or code...',
                          prefixIcon: Icon(Icons.search),
                          border: InputBorder.none,
                        ),
                        onChanged: (val) => setState(() => _searchQuery = val),
                      ),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton.icon(
                      icon: const Icon(Icons.add_business),
                      label: const Text('Add Organisation'),
                      style: ElevatedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                      onPressed: () => _showCreateEditDialog(),
                    ),
                    const SizedBox(width: 8),
                    IconButton(
                      icon: const Icon(Icons.refresh),
                      tooltip: 'Refresh',
                      onPressed: _loadOrganisations,
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),

            // Content List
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
                              ElevatedButton(onPressed: _loadOrganisations, child: const Text('Retry')),
                            ],
                          ),
                        )
                      : filtered.isEmpty
                          ? Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.apartment, size: 64, color: Colors.grey.shade400),
                                  const SizedBox(height: 12),
                                  const Text('No organisations found.', style: TextStyle(fontSize: 16, color: Colors.grey)),
                                ],
                              ),
                            )
                          : ListView.builder(
                              itemCount: filtered.length,
                              itemBuilder: (ctx, idx) {
                                final org = filtered[idx];
                                final status = org['status']?.toString() ?? 'Active';
                                final isActive = status.toLowerCase() == 'active';
                                final orgId = org['id'] is int ? org['id'] as int : int.parse(org['id'].toString());

                                return Card(
                                  elevation: 2,
                                  margin: const EdgeInsets.only(bottom: 12),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                  child: Padding(
                                    padding: const EdgeInsets.all(16.0),
                                    child: Row(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        CircleAvatar(
                                          radius: 26,
                                          backgroundColor: isActive
                                              ? Colors.blue.shade50
                                              : Colors.grey.shade200,
                                          child: Icon(
                                            Icons.apartment,
                                            size: 28,
                                            color: isActive ? Colors.blue.shade700 : Colors.grey,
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
                                                    org['name']?.toString() ?? 'Unnamed Organisation',
                                                    style: const TextStyle(
                                                      fontWeight: FontWeight.bold,
                                                      fontSize: 18,
                                                    ),
                                                  ),
                                                  const SizedBox(width: 8),
                                                  Container(
                                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                                    decoration: BoxDecoration(
                                                      color: isActive ? Colors.green.shade50 : Colors.red.shade50,
                                                      borderRadius: BorderRadius.circular(12),
                                                      border: Border.all(
                                                        color: isActive ? Colors.green.shade300 : Colors.red.shade300,
                                                      ),
                                                    ),
                                                    child: Text(
                                                      status.toUpperCase(),
                                                      style: TextStyle(
                                                        fontSize: 11,
                                                        fontWeight: FontWeight.bold,
                                                        color: isActive ? Colors.green.shade800 : Colors.red.shade800,
                                                      ),
                                                    ),
                                                  ),
                                                  const SizedBox(width: 8),
                                                  Container(
                                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                                    decoration: BoxDecoration(
                                                      color: Colors.blueGrey.shade50,
                                                      borderRadius: BorderRadius.circular(6),
                                                    ),
                                                    child: Text(
                                                      'ID: $orgId',
                                                      style: TextStyle(fontSize: 11, color: Colors.blueGrey.shade700),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                              const SizedBox(height: 4),
                                              Text(
                                                'Code: ${org['code'] ?? 'N/A'}',
                                                style: TextStyle(
                                                  fontFamily: 'monospace',
                                                  fontWeight: FontWeight.w600,
                                                  color: Colors.grey.shade700,
                                                ),
                                              ),
                                              if (org['description'] != null && org['description'].toString().isNotEmpty) ...[
                                                const SizedBox(height: 4),
                                                Text(
                                                  org['description'].toString(),
                                                  style: TextStyle(color: Colors.grey.shade600, fontSize: 13),
                                                ),
                                              ],
                                              if (org['phone'] != null || org['email'] != null) ...[
                                                const SizedBox(height: 6),
                                                Row(
                                                  children: [
                                                    if (org['phone'] != null && org['phone'].toString().isNotEmpty) ...[
                                                      Icon(Icons.phone, size: 14, color: Colors.grey.shade600),
                                                      const SizedBox(width: 4),
                                                      Text(org['phone'].toString(), style: TextStyle(fontSize: 12, color: Colors.grey.shade700)),
                                                      const SizedBox(width: 12),
                                                    ],
                                                    if (org['email'] != null && org['email'].toString().isNotEmpty) ...[
                                                      Icon(Icons.email, size: 14, color: Colors.grey.shade600),
                                                      const SizedBox(width: 4),
                                                      Text(org['email'].toString(), style: TextStyle(fontSize: 12, color: Colors.grey.shade700)),
                                                    ],
                                                  ],
                                                ),
                                              ],
                                            ],
                                          ),
                                        ),
                                        Column(
                                          crossAxisAlignment: CrossAxisAlignment.end,
                                          children: [
                                            Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                OutlinedButton.icon(
                                                  icon: const Icon(Icons.domain, size: 16),
                                                  label: const Text('Companies'),
                                                  onPressed: () {
                                                    Navigator.push(
                                                      context,
                                                      MaterialPageRoute(
                                                        builder: (_) => CompanyManagementScreen(filterOrgId: orgId),
                                                      ),
                                                    );
                                                  },
                                                ),
                                                const SizedBox(width: 6),
                                                IconButton(
                                                  icon: const Icon(Icons.edit, size: 20),
                                                  tooltip: 'Edit details',
                                                  onPressed: () => _showCreateEditDialog(org: org),
                                                ),
                                                IconButton(
                                                  icon: Icon(
                                                    isActive ? Icons.toggle_on : Icons.toggle_off,
                                                    size: 32,
                                                    color: isActive ? Colors.green : Colors.grey,
                                                  ),
                                                  tooltip: isActive ? 'Deactivate Organisation' : 'Activate Organisation',
                                                  onPressed: () => _toggleOrgStatus(org),
                                                ),
                                              ],
                                            ),
                                          ],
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
      ),
    );
  }
}
