import 'package:flutter/material.dart';
import '../../services/api_service.dart';
import '../../widgets/custom_scaffold.dart';
import '../access_specifier_screen.dart';

class CompanyManagementScreen extends StatefulWidget {
  final int? filterOrgId;

  const CompanyManagementScreen({Key? key, this.filterOrgId}) : super(key: key);

  @override
  State<CompanyManagementScreen> createState() => _CompanyManagementScreenState();
}

class _CompanyManagementScreenState extends State<CompanyManagementScreen> {
  final ApiService _api = ApiService();
  bool _isLoading = true;
  String? _error;

  List<Map<String, dynamic>> _organisations = [];
  List<Map<String, dynamic>> _companies = [];
  int? _selectedOrgId;
  String _searchQuery = '';

  @override
  void initState() {
    super.initState();
    _selectedOrgId = widget.filterOrgId;
    _loadData();
  }

  Future<void> _loadData() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final orgs = await _api.fetchOrganisations();
      _organisations = orgs;

      if (_selectedOrgId != null) {
        _companies = await _api.fetchCompaniesForOrg(_selectedOrgId!);
      } else {
        // Fetch all companies across all orgs
        List<Map<String, dynamic>> allComps = [];
        for (final o in orgs) {
          final orgId = o['id'] is int ? o['id'] as int : int.parse(o['id'].toString());
          final comps = await _api.fetchCompaniesForOrg(orgId);
          allComps.addAll(comps);
        }
        // Deduplicate by company ID
        final seen = <int>{};
        final uniqueComps = <Map<String, dynamic>>[];
        for (final c in allComps) {
          final cid = c['id'] is int ? c['id'] as int : int.tryParse(c['id']?.toString() ?? '0') ?? 0;
          if (!seen.contains(cid)) {
            seen.add(cid);
            uniqueComps.add(c);
          }
        }
        _companies = uniqueComps;
      }

      setState(() => _isLoading = false);
    } catch (e) {
      setState(() {
        _error = 'Failed to load company data: $e';
        _isLoading = false;
      });
    }
  }

  void _showAddCompanyDialog() {
    final nameCtrl = TextEditingController();
    final codeCtrl = TextEditingController();
    final dbNameCtrl = TextEditingController(text: 'u528000132_ssms_db');
    int selectedOrg = _selectedOrgId ?? (_organisations.isNotEmpty ? (_organisations.first['id'] as int) : 1);

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Row(
            children: [
              Icon(Icons.add_business, color: Theme.of(context).primaryColor),
              const SizedBox(width: 8),
              const Text('Create New Company'),
            ],
          ),
          content: SingleChildScrollView(
            child: SizedBox(
              width: 480,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<int>(
                    value: selectedOrg,
                    decoration: const InputDecoration(
                      labelText: 'Parent Organisation *',
                      border: OutlineInputBorder(),
                    ),
                    items: _organisations.map((o) {
                      final oid = o['id'] is int ? o['id'] as int : int.parse(o['id'].toString());
                      return DropdownMenuItem<int>(
                        value: oid,
                        child: Text('${o['name']} (${o['code']})'),
                      );
                    }).toList(),
                    onChanged: (val) {
                      if (val != null) setDialogState(() => selectedOrg = val);
                    },
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Company Name *',
                      hintText: 'e.g. SS Coir Exports',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: codeCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Company Code *',
                      hintText: 'e.g. SSCE',
                      border: OutlineInputBorder(),
                    ),
                    textCapitalization: TextCapitalization.characters,
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: dbNameCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Database Name',
                      hintText: 'e.g. u528000132_ssms_db',
                      border: OutlineInputBorder(),
                    ),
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
                    const SnackBar(content: Text('Company Name and Code are required.')),
                  );
                  return;
                }
                Navigator.pop(ctx);
                setState(() => _isLoading = true);

                final res = await _api.createCompany(
                  orgId: selectedOrg,
                  name: name,
                  code: code,
                  dbName: dbNameCtrl.text.trim(),
                );

                if (res != null && res.containsKey('error')) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(res['error'].toString()), backgroundColor: Colors.red),
                  );
                } else {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Company "$name" created successfully!'), backgroundColor: Colors.green),
                  );
                }
                await _loadData();
              },
              child: const Text('Create Company'),
            ),
          ],
        ),
      ),
    );
  }

  void _showEditCompanyDialog(Map<String, dynamic> comp) {
    final compId = comp['id'] is int ? comp['id'] as int : int.parse(comp['id'].toString());
    final nameCtrl = TextEditingController(text: comp['name']?.toString() ?? '');
    final codeCtrl = TextEditingController(text: comp['code']?.toString() ?? '');
    int? currentOrg = comp['organisation_id'] is int
        ? comp['organisation_id'] as int
        : int.tryParse(comp['organisation_id']?.toString() ?? '');

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Row(
            children: [
              Icon(Icons.edit_note, color: Theme.of(context).primaryColor),
              const SizedBox(width: 8),
              const Text('Edit Company'),
            ],
          ),
          content: SingleChildScrollView(
            child: SizedBox(
              width: 480,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<int>(
                    value: currentOrg,
                    decoration: const InputDecoration(
                      labelText: 'Parent Organisation',
                      border: OutlineInputBorder(),
                    ),
                    items: _organisations.map((o) {
                      final oid = o['id'] is int ? o['id'] as int : int.parse(o['id'].toString());
                      return DropdownMenuItem<int>(
                        value: oid,
                        child: Text('${o['name']} (${o['code']})'),
                      );
                    }).toList(),
                    onChanged: (val) {
                      setDialogState(() => currentOrg = val);
                    },
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Company Name *',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: codeCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Company Code *',
                      border: OutlineInputBorder(),
                    ),
                    textCapitalization: TextCapitalization.characters,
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
                if (name.isEmpty) return;
                Navigator.pop(ctx);
                setState(() => _isLoading = true);

                await _api.updateCompany(
                  compId,
                  name: name,
                  code: code,
                  organisationId: currentOrg,
                );
                await _loadData();
              },
              child: const Text('Save Changes'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _toggleCompanyStatus(Map<String, dynamic> comp) async {
    final currentStatus = comp['status']?.toString() ?? 'Active';
    final newStatus = currentStatus == 'Active' ? 'Inactive' : 'Active';
    final compId = comp['id'] is int ? comp['id'] as int : int.parse(comp['id'].toString());

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${newStatus == 'Active' ? 'Activate' : 'Deactivate'} Company?'),
        content: Text(
          'Are you sure you want to change status of "${comp['name']}" to $newStatus?\n'
          '${newStatus == 'Inactive' ? 'Users belonging to this company will not be able to log in or post transactions.' : ''}',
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
      await _api.setCompanyStatus(compId, newStatus);
      await _loadData();
    }
  }

  Color _getStatusColor(String status) {
    switch (status.toLowerCase()) {
      case 'active':
        return Colors.green;
      case 'provisioning':
        return Colors.orange;
      case 'provisioning-failed':
        return Colors.red;
      case 'suspended':
      case 'inactive':
      default:
        return Colors.grey;
    }
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _companies.where((c) {
      final q = _searchQuery.toLowerCase();
      final n = (c['name']?.toString() ?? '').toLowerCase();
      final cd = (c['code']?.toString() ?? '').toLowerCase();
      return n.contains(q) || cd.contains(q);
    }).toList();

    return CustomScaffold(
      title: 'Company Management',
      body: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          children: [
            // Filter Bar
            Card(
              elevation: 2,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Row(
                  children: [
                    // Organisation selector
                    DropdownButton<int?>(
                      value: _selectedOrgId,
                      hint: const Text('All Organisations'),
                      underline: const SizedBox(),
                      items: [
                        const DropdownMenuItem<int?>(
                          value: null,
                          child: Text('All Organisations', style: TextStyle(fontWeight: FontWeight.bold)),
                        ),
                        ..._organisations.map((o) {
                          final oid = o['id'] is int ? o['id'] as int : int.parse(o['id'].toString());
                          return DropdownMenuItem<int?>(
                            value: oid,
                            child: Text(o['name']?.toString() ?? 'Org #$oid'),
                          );
                        }),
                      ],
                      onChanged: (val) {
                        setState(() => _selectedOrgId = val);
                        _loadData();
                      },
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: TextField(
                        decoration: const InputDecoration(
                          hintText: 'Search companies by name or code...',
                          prefixIcon: Icon(Icons.search),
                          border: InputBorder.none,
                        ),
                        onChanged: (val) => setState(() => _searchQuery = val),
                      ),
                    ),
                    ElevatedButton.icon(
                      icon: const Icon(Icons.add_business),
                      label: const Text('Add Company'),
                      onPressed: _showAddCompanyDialog,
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

            // Company Cards List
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
                                  Icon(Icons.domain_disabled, size: 64, color: Colors.grey.shade400),
                                  const SizedBox(height: 12),
                                  const Text('No companies found.', style: TextStyle(fontSize: 16, color: Colors.grey)),
                                ],
                              ),
                            )
                          : ListView.builder(
                              itemCount: filtered.length,
                              itemBuilder: (ctx, idx) {
                                final comp = filtered[idx];
                                final status = comp['status']?.toString() ?? 'Active';
                                final isActive = status.toLowerCase() == 'active';
                                final isFailed = status.toLowerCase() == 'provisioning-failed';
                                final compId = comp['id'] is int ? comp['id'] as int : int.parse(comp['id'].toString());
                                final statusColor = _getStatusColor(status);

                                return Card(
                                  elevation: 2,
                                  margin: const EdgeInsets.only(bottom: 12),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                  child: Padding(
                                    padding: const EdgeInsets.all(16.0),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            CircleAvatar(
                                              radius: 24,
                                              backgroundColor: statusColor.withOpacity(0.12),
                                              child: Icon(Icons.domain, color: statusColor, size: 26),
                                            ),
                                            const SizedBox(width: 16),
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment: CrossAxisAlignment.start,
                                                children: [
                                                  Row(
                                                    children: [
                                                      Text(
                                                        comp['name']?.toString() ?? 'Unnamed Company',
                                                        style: const TextStyle(
                                                          fontWeight: FontWeight.bold,
                                                          fontSize: 18,
                                                        ),
                                                      ),
                                                      const SizedBox(width: 8),
                                                      Container(
                                                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                                        decoration: BoxDecoration(
                                                          color: statusColor.withOpacity(0.1),
                                                          borderRadius: BorderRadius.circular(12),
                                                          border: Border.all(color: statusColor.withOpacity(0.4)),
                                                        ),
                                                        child: Text(
                                                          status.toUpperCase(),
                                                          style: TextStyle(
                                                            fontSize: 11,
                                                            fontWeight: FontWeight.bold,
                                                            color: statusColor,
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
                                                          'ID: $compId',
                                                          style: TextStyle(fontSize: 11, color: Colors.blueGrey.shade700),
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                  const SizedBox(height: 4),
                                                  Row(
                                                    children: [
                                                      Text(
                                                        'Code: ${comp['code'] ?? 'N/A'}',
                                                        style: TextStyle(
                                                          fontFamily: 'monospace',
                                                          fontWeight: FontWeight.w600,
                                                          color: Colors.grey.shade700,
                                                        ),
                                                      ),
                                                      const SizedBox(width: 16),
                                                      Text(
                                                        'DB: ${comp['db_name'] ?? 'Shared'}',
                                                        style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                                                      ),
                                                      if (comp['organisation_id'] != null) ...[
                                                        const SizedBox(width: 16),
                                                        Text(
                                                          'Org ID: ${comp['organisation_id']}',
                                                          style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                                                        ),
                                                      ],
                                                    ],
                                                  ),
                                                ],
                                              ),
                                            ),
                                            Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                OutlinedButton.icon(
                                                  icon: const Icon(Icons.people, size: 16),
                                                  label: const Text('Access & Roles'),
                                                  onPressed: () {
                                                    Navigator.push(
                                                      context,
                                                      MaterialPageRoute(
                                                        builder: (_) => AccessSpecifierScreen(initialCompanyId: compId),
                                                      ),
                                                    );
                                                  },
                                                ),
                                                const SizedBox(width: 6),
                                                IconButton(
                                                  icon: const Icon(Icons.edit, size: 20),
                                                  tooltip: 'Edit details',
                                                  onPressed: () => _showEditCompanyDialog(comp),
                                                ),
                                                IconButton(
                                                  icon: Icon(
                                                    isActive ? Icons.toggle_on : Icons.toggle_off,
                                                    size: 32,
                                                    color: isActive ? Colors.green : Colors.grey,
                                                  ),
                                                  tooltip: isActive ? 'Deactivate Company' : 'Activate Company',
                                                  onPressed: () => _toggleCompanyStatus(comp),
                                                ),
                                              ],
                                            ),
                                          ],
                                        ),
                                        if (isFailed && comp['provisioning_error'] != null) ...[
                                          const SizedBox(height: 10),
                                          Container(
                                            padding: const EdgeInsets.all(8),
                                            decoration: BoxDecoration(
                                              color: Colors.red.shade50,
                                              borderRadius: BorderRadius.circular(8),
                                              border: Border.all(color: Colors.red.shade200),
                                            ),
                                            child: Row(
                                              children: [
                                                const Icon(Icons.warning, color: Colors.red, size: 18),
                                                const SizedBox(width: 8),
                                                Expanded(
                                                  child: Text(
                                                    'Provisioning Error: ${comp['provisioning_error']}',
                                                    style: TextStyle(color: Colors.red.shade900, fontSize: 12),
                                                  ),
                                                ),
                                                ElevatedButton.icon(
                                                  style: ElevatedButton.styleFrom(
                                                    backgroundColor: Colors.red,
                                                    foregroundColor: Colors.white,
                                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                                  ),
                                                  icon: const Icon(Icons.refresh, size: 14),
                                                  label: const Text('Retry', style: TextStyle(fontSize: 12)),
                                                  onPressed: () async {
                                                    setState(() => _isLoading = true);
                                                    await _api.retryProvisionCompany(compId);
                                                    await _loadData();
                                                  },
                                                ),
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
      ),
    );
  }
}
