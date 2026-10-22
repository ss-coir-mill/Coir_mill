import 'dart:math' as math;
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

  Future<Set<int>?> _showCompanySelectionDialog({
    required BuildContext parentContext,
    required int organisationId,
    required String organisationName,
    required Set<int> initialSelectedIds,
    required List<Map<String, dynamic>> availableCompanies,
  }) async {
    final tempSelected = Set<int>.from(initialSelectedIds);
    String searchQuery = '';

    return showDialog<Set<int>>(
      context: parentContext,
      builder: (dlgCtx) => StatefulBuilder(
        builder: (dlgCtx, setDlgState) {
          final filteredCompanies = searchQuery.trim().isEmpty
              ? availableCompanies
              : availableCompanies.where((c) {
                  final name = c['name']?.toString().toLowerCase() ?? '';
                  final code = c['code']?.toString().toLowerCase() ?? '';
                  final q = searchQuery.trim().toLowerCase();
                  return name.contains(q) || code.contains(q);
                }).toList();

          final screenWidth = MediaQuery.of(parentContext).size.width;
          final dialogWidth = math.min(480.0, math.max(260.0, screenWidth - 72.0));

          return AlertDialog(
            insetPadding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 24.0),
            contentPadding: const EdgeInsets.fromLTRB(16.0, 16.0, 16.0, 8.0),
            titlePadding: const EdgeInsets.fromLTRB(16.0, 16.0, 16.0, 0),
            actionsPadding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 12.0),
            actionsOverflowButtonSpacing: 8,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: Row(
              children: [
                Icon(Icons.domain, color: Theme.of(parentContext).primaryColor),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text(
                        'Select Companies',
                        style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Organisation: $organisationName',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: Colors.grey.shade600, fontWeight: FontWeight.normal),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.teal.shade50,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    '${tempSelected.length} selected',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.teal.shade800),
                  ),
                ),
              ],
            ),
            content: SizedBox(
              width: dialogWidth,
              height: 380,
              child: availableCompanies.isEmpty
                  ? const Padding(
                      padding: EdgeInsets.all(24.0),
                      child: Center(
                        child: Text(
                          'No companies found in this organisation.',
                          style: TextStyle(color: Colors.grey, fontSize: 13),
                        ),
                      ),
                    )
                  : Column(
                      children: [
                        TextField(
                          decoration: InputDecoration(
                            hintText: 'Search companies...',
                            prefixIcon: const Icon(Icons.search, size: 18),
                            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                            isDense: true,
                          ),
                          onChanged: (val) {
                            setDlgState(() {
                              searchQuery = val;
                            });
                          },
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          spacing: 8,
                          runSpacing: 4,
                          children: [
                            TextButton(
                              onPressed: () {
                                setDlgState(() {
                                  for (final c in filteredCompanies) {
                                    final cid = c['id'] is int ? c['id'] as int : int.parse(c['id'].toString());
                                    tempSelected.add(cid);
                                  }
                                });
                              },
                              child: const Text('Select All Visible', style: TextStyle(fontSize: 12)),
                            ),
                            TextButton(
                              onPressed: () {
                                setDlgState(() {
                                  tempSelected.clear();
                                });
                              },
                              child: const Text('Clear All', style: TextStyle(fontSize: 12)),
                            ),
                          ],
                        ),
                        const Divider(height: 8),
                        Expanded(
                          child: filteredCompanies.isEmpty
                              ? const Center(
                                  child: Text('No matching companies found.', style: TextStyle(fontSize: 12, color: Colors.grey)),
                                )
                              : ListView.builder(
                                  itemCount: filteredCompanies.length,
                                  itemBuilder: (ctx, idx) {
                                    final comp = filteredCompanies[idx];
                                    final cid = comp['id'] is int ? comp['id'] as int : int.parse(comp['id'].toString());
                                    final cname = comp['name']?.toString() ?? 'Company #$cid';
                                    final ccode = comp['code']?.toString() ?? '';
                                    final isChecked = tempSelected.contains(cid);

                                    return CheckboxListTile(
                                      dense: true,
                                      value: isChecked,
                                      title: Text(
                                        cname,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                                      ),
                                      subtitle: Text(
                                        ccode.isNotEmpty ? 'Code: $ccode  (ID: $cid)' : 'ID: $cid',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                                      ),
                                      activeColor: Colors.teal,
                                      onChanged: (bool? val) {
                                        setDlgState(() {
                                          if (val == true) {
                                            tempSelected.add(cid);
                                          } else {
                                            tempSelected.remove(cid);
                                          }
                                        });
                                      },
                                    );
                                  },
                                ),
                        ),
                      ],
                    ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dlgCtx, null),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                onPressed: () => Navigator.pop(dlgCtx, tempSelected),
                child: const Text('Confirm Selection'),
              ),
            ],
          );
        },
      ),
    );
  }

  void _showCreateRoleDialog() async {
    if (_organisations.isEmpty) {
      _organisations = await _api.fetchOrganisations();
    }
    final nameCtrl = TextEditingController();
    final codeCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    String scope = 'company';
    int? selectedOrgId = _organisations.isNotEmpty
        ? (_organisations.first['id'] is int ? _organisations.first['id'] as int : int.parse(_organisations.first['id'].toString()))
        : null;
    List<Map<String, dynamic>> orgCompanies = [];
    final Set<int> selectedCompanyIds = {};
    bool isLoadingCompanies = false;

    if (selectedOrgId != null) {
      orgCompanies = await _api.fetchCompaniesForOrg(selectedOrgId);
    }
    if (!mounted) return;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          Future<void> openCompanyPicker() async {
            if (selectedOrgId == null) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Please select an organisation first.')),
              );
              return;
            }
            if (orgCompanies.isEmpty && !isLoadingCompanies) {
              setDialogState(() => isLoadingCompanies = true);
              orgCompanies = await _api.fetchCompaniesForOrg(selectedOrgId!);
              setDialogState(() => isLoadingCompanies = false);
            }
            final orgName = _organisations.firstWhere(
              (o) => (o['id'] is int ? o['id'] : int.parse(o['id'].toString())) == selectedOrgId,
              orElse: () => {'name': 'Organisation #$selectedOrgId'},
            )['name']?.toString() ?? 'Organisation #$selectedOrgId';

            final result = await _showCompanySelectionDialog(
              parentContext: ctx,
              organisationId: selectedOrgId!,
              organisationName: orgName,
              initialSelectedIds: selectedCompanyIds,
              availableCompanies: orgCompanies,
            );

            if (result != null) {
              setDialogState(() {
                selectedCompanyIds.clear();
                selectedCompanyIds.addAll(result);
              });
            }
          }

          final screenWidth = MediaQuery.of(context).size.width;
          final dialogWidth = math.min(500.0, math.max(260.0, screenWidth - 72.0));

          return AlertDialog(
            insetPadding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 24.0),
            contentPadding: const EdgeInsets.fromLTRB(16.0, 16.0, 16.0, 12.0),
            titlePadding: const EdgeInsets.fromLTRB(16.0, 16.0, 16.0, 0),
            actionsPadding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 12.0),
            actionsOverflowButtonSpacing: 8,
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
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: nameCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Role Name *',
                        hintText: 'e.g. Quality Auditor',
                        border: OutlineInputBorder(),
                        contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                      ),
                      onChanged: (val) {
                        codeCtrl.text = val.trim().toLowerCase().replaceAll(RegExp(r'\s+'), '_');
                      },
                    ),
                    const SizedBox(height: 12),

                    TextField(
                      controller: codeCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Role Code *',
                        hintText: 'e.g. quality_auditor',
                        border: OutlineInputBorder(),
                        contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                      ),
                    ),
                    const SizedBox(height: 12),

                    DropdownButtonFormField<String>(
                      value: scope,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Role Scope *',
                        border: OutlineInputBorder(),
                        contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: 'company',
                          child: Text(
                            'Company-Level Role (Specific Companies)',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        DropdownMenuItem(
                          value: 'organisation',
                          child: Text(
                            'Organisation-Level Role (All Companies in Org)',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        DropdownMenuItem(
                          value: 'system',
                          child: Text(
                            'System-Level Role (Cross-Organisation)',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                      onChanged: (val) {
                        if (val != null) {
                          setDialogState(() {
                            scope = val;
                            selectedCompanyIds.clear();
                          });
                          if (val == 'company') {
                            Future.microtask(() => openCompanyPicker());
                          }
                        }
                      },
                    ),
                    const SizedBox(height: 4),
                    Padding(
                      padding: const EdgeInsets.only(left: 4.0),
                      child: Text(
                        scope == 'system'
                            ? 'Applies system-wide across all organisations (unrestricted administration).'
                            : scope == 'organisation'
                                ? 'Applies to all companies within the selected organisation.'
                                : 'Applies only to selected companies within the selected organisation.',
                        style: TextStyle(fontSize: 11, color: Colors.blueGrey.shade600, fontStyle: FontStyle.italic),
                      ),
                    ),

                    if (scope == 'organisation' || scope == 'company') ...[
                      const SizedBox(height: 12),
                      DropdownButtonFormField<int>(
                        value: selectedOrgId,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Organisation *',
                          prefixIcon: Icon(Icons.corporate_fare),
                          border: OutlineInputBorder(),
                          contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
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
                        onChanged: (val) async {
                          if (val != null) {
                            setDialogState(() {
                              selectedOrgId = val;
                              selectedCompanyIds.clear();
                              orgCompanies = [];
                              isLoadingCompanies = true;
                            });
                            final comps = await _api.fetchCompaniesForOrg(val);
                            setDialogState(() {
                              orgCompanies = comps;
                              isLoadingCompanies = false;
                            });
                          }
                        },
                      ),
                    ],

                    if (scope == 'company') ...[
                      const SizedBox(height: 12),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Colors.grey.shade50,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: selectedCompanyIds.isEmpty ? Colors.orange.shade300 : Colors.teal.shade300,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              alignment: WrapAlignment.spaceBetween,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              spacing: 8,
                              runSpacing: 4,
                              children: [
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.business,
                                      size: 16,
                                      color: selectedCompanyIds.isEmpty ? Colors.orange.shade800 : Colors.teal.shade800,
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      'Assigned Companies *',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.bold,
                                        color: selectedCompanyIds.isEmpty ? Colors.orange.shade900 : Colors.teal.shade900,
                                      ),
                                    ),
                                  ],
                                ),
                                TextButton.icon(
                                  icon: Icon(
                                    selectedCompanyIds.isEmpty ? Icons.add_business : Icons.edit,
                                    size: 14,
                                    color: Colors.teal.shade800,
                                  ),
                                  label: Text(
                                    selectedCompanyIds.isEmpty ? 'Select Companies' : 'Modify (${selectedCompanyIds.length})',
                                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.teal.shade800),
                                  ),
                                  onPressed: openCompanyPicker,
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            if (isLoadingCompanies)
                              const Padding(
                                padding: EdgeInsets.all(8.0),
                                child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
                              )
                            else if (selectedCompanyIds.isEmpty)
                              InkWell(
                                onTap: openCompanyPicker,
                                child: Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(color: Colors.orange.shade200),
                                  ),
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Icon(Icons.add_circle_outline, size: 16, color: Colors.orange.shade800),
                                      const SizedBox(width: 6),
                                      Flexible(
                                        child: Text(
                                          'No companies selected. Tap here to select companies.',
                                          style: TextStyle(fontSize: 12, color: Colors.orange.shade800, fontWeight: FontWeight.w500),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              )
                            else
                              Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children: selectedCompanyIds.map((cid) {
                                  final comp = orgCompanies.firstWhere(
                                    (c) => (c['id'] is int ? c['id'] : int.parse(c['id'].toString())) == cid,
                                    orElse: () => {'name': 'Company #$cid'},
                                  );
                                  final cname = comp['name']?.toString() ?? 'Company #$cid';
                                  return Chip(
                                    backgroundColor: Colors.teal.shade50,
                                    side: BorderSide(color: Colors.teal.shade200),
                                    avatar: const CircleAvatar(
                                      backgroundColor: Colors.teal,
                                      radius: 9,
                                      child: Icon(Icons.check, size: 10, color: Colors.white),
                                    ),
                                    label: ConstrainedBox(
                                      constraints: BoxConstraints(maxWidth: math.max(140.0, dialogWidth - 90.0)),
                                      child: Text(
                                        cname,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
                                      ),
                                    ),
                                    deleteIcon: const Icon(Icons.close, size: 14),
                                    onDeleted: () {
                                      setDialogState(() {
                                        selectedCompanyIds.remove(cid);
                                      });
                                    },
                                  );
                                }).toList(),
                              ),
                          ],
                        ),
                      ),
                    ],

                    const SizedBox(height: 12),
                    TextField(
                      controller: descCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Description',
                        hintText: 'Describe responsibilities for this role',
                        border: OutlineInputBorder(),
                        contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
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
                  if ((scope == 'company' || scope == 'organisation') && selectedOrgId == null) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Please select an organisation.')),
                    );
                    return;
                  }
                  if (scope == 'company' && selectedCompanyIds.isEmpty) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Please select at least one company for Company-Level Role.')),
                    );
                    return;
                  }
                  Navigator.pop(ctx);
                  setState(() => _isLoading = true);

                  final res = await _api.createRole(
                    name: name,
                    code: code,
                    scope: scope,
                    organisationId: (scope == 'system') ? null : selectedOrgId,
                    companyIds: (scope == 'company' && selectedCompanyIds.isNotEmpty) ? selectedCompanyIds.toList() : null,
                    companyId: (scope == 'company' && selectedCompanyIds.isNotEmpty) ? selectedCompanyIds.first : null,
                    description: descCtrl.text.trim(),
                  );
                  if (res == null) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Failed to create role. Please check the inputs or code uniqueness.'), backgroundColor: Colors.red),
                    );
                  }
                  await _loadData();
                },
                child: const Text('Create Role'),
              ),
            ],
          );
        },
      ),
    );
  }

  void _showEditRoleDialog(Map<String, dynamic> role) async {
    if (_organisations.isEmpty) {
      _organisations = await _api.fetchOrganisations();
    }
    final roleId = role['id'] is int ? role['id'] as int : int.parse(role['id'].toString());
    final nameCtrl = TextEditingController(text: role['name']?.toString() ?? '');
    final codeCtrl = TextEditingController(text: role['code']?.toString() ?? '');
    final descCtrl = TextEditingController(text: role['description']?.toString() ?? '');
    String scope = role['scope']?.toString() ?? 'company';
    int? selectedOrgId = role['organisation_id'] is int
        ? role['organisation_id'] as int
        : int.tryParse(role['organisation_id']?.toString() ?? '');

    if (selectedOrgId == null && _organisations.isNotEmpty) {
      selectedOrgId = _organisations.first['id'] is int
          ? _organisations.first['id'] as int
          : int.parse(_organisations.first['id'].toString());
    }

    final Set<int> selectedCompanyIds = {};
    if (role['company_ids'] is List) {
      for (final e in (role['company_ids'] as List)) {
        final cid = e is int ? e : int.tryParse(e.toString());
        if (cid != null) selectedCompanyIds.add(cid);
      }
    }
    if (selectedCompanyIds.isEmpty && role['company_id'] != null) {
      final cid = role['company_id'] is int ? role['company_id'] as int : int.tryParse(role['company_id'].toString());
      if (cid != null) selectedCompanyIds.add(cid);
    }

    List<Map<String, dynamic>> orgCompanies = [];
    bool isLoadingCompanies = false;

    if (selectedOrgId != null) {
      orgCompanies = await _api.fetchCompaniesForOrg(selectedOrgId);
    }
    if (!mounted) return;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          Future<void> openCompanyPicker() async {
            if (selectedOrgId == null) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Please select an organisation first.')),
              );
              return;
            }
            if (orgCompanies.isEmpty && !isLoadingCompanies) {
              setDialogState(() => isLoadingCompanies = true);
              orgCompanies = await _api.fetchCompaniesForOrg(selectedOrgId!);
              setDialogState(() => isLoadingCompanies = false);
            }
            final orgName = _organisations.firstWhere(
              (o) => (o['id'] is int ? o['id'] : int.parse(o['id'].toString())) == selectedOrgId,
              orElse: () => {'name': 'Organisation #$selectedOrgId'},
            )['name']?.toString() ?? 'Organisation #$selectedOrgId';

            final result = await _showCompanySelectionDialog(
              parentContext: ctx,
              organisationId: selectedOrgId!,
              organisationName: orgName,
              initialSelectedIds: selectedCompanyIds,
              availableCompanies: orgCompanies,
            );

            if (result != null) {
              setDialogState(() {
                selectedCompanyIds.clear();
                selectedCompanyIds.addAll(result);
              });
            }
          }

          final screenWidth = MediaQuery.of(context).size.width;
          final dialogWidth = math.min(500.0, math.max(260.0, screenWidth - 72.0));

          return AlertDialog(
            insetPadding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 24.0),
            contentPadding: const EdgeInsets.fromLTRB(16.0, 16.0, 16.0, 12.0),
            titlePadding: const EdgeInsets.fromLTRB(16.0, 16.0, 16.0, 0),
            actionsPadding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 12.0),
            actionsOverflowButtonSpacing: 8,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: Row(
              children: [
                Icon(Icons.edit, color: Theme.of(context).primaryColor),
                const SizedBox(width: 8),
                Expanded(child: Text('Edit Role: ${role['name']}', overflow: TextOverflow.ellipsis)),
              ],
            ),
            content: SizedBox(
              width: dialogWidth,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: nameCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Role Name *',
                        border: OutlineInputBorder(),
                        contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                      ),
                    ),
                    const SizedBox(height: 12),

                    TextField(
                      controller: codeCtrl,
                      readOnly: true,
                      decoration: const InputDecoration(
                        labelText: 'Role Code (Immutable)',
                        border: OutlineInputBorder(),
                        filled: true,
                        contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                      ),
                    ),
                    const SizedBox(height: 12),

                    DropdownButtonFormField<String>(
                      value: scope,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Role Scope *',
                        border: OutlineInputBorder(),
                        contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: 'company',
                          child: Text(
                            'Company-Level Role (Specific Companies)',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        DropdownMenuItem(
                          value: 'organisation',
                          child: Text(
                            'Organisation-Level Role (All Companies in Org)',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        DropdownMenuItem(
                          value: 'system',
                          child: Text(
                            'System-Level Role (Cross-Organisation)',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                      onChanged: (val) {
                        if (val != null) {
                          setDialogState(() {
                            scope = val;
                          });
                          if (val == 'company') {
                            Future.microtask(() => openCompanyPicker());
                          }
                        }
                      },
                    ),
                    const SizedBox(height: 4),
                    Padding(
                      padding: const EdgeInsets.only(left: 4.0),
                      child: Text(
                        scope == 'system'
                            ? 'Applies system-wide across all organisations (unrestricted administration).'
                            : scope == 'organisation'
                                ? 'Applies to all companies within the selected organisation.'
                                : 'Applies only to selected companies within the selected organisation.',
                        style: TextStyle(fontSize: 11, color: Colors.blueGrey.shade600, fontStyle: FontStyle.italic),
                      ),
                    ),

                    if (scope == 'organisation' || scope == 'company') ...[
                      const SizedBox(height: 12),
                      DropdownButtonFormField<int>(
                        value: selectedOrgId,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Organisation *',
                          prefixIcon: Icon(Icons.corporate_fare),
                          border: OutlineInputBorder(),
                          contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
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
                        onChanged: (val) async {
                          if (val != null) {
                            setDialogState(() {
                              selectedOrgId = val;
                              selectedCompanyIds.clear();
                              orgCompanies = [];
                              isLoadingCompanies = true;
                            });
                            final comps = await _api.fetchCompaniesForOrg(val);
                            setDialogState(() {
                              orgCompanies = comps;
                              isLoadingCompanies = false;
                            });
                          }
                        },
                      ),
                    ],

                    if (scope == 'company') ...[
                      const SizedBox(height: 12),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Colors.grey.shade50,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: selectedCompanyIds.isEmpty ? Colors.orange.shade300 : Colors.teal.shade300,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              alignment: WrapAlignment.spaceBetween,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              spacing: 8,
                              runSpacing: 4,
                              children: [
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.business,
                                      size: 16,
                                      color: selectedCompanyIds.isEmpty ? Colors.orange.shade800 : Colors.teal.shade800,
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      'Assigned Companies *',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.bold,
                                        color: selectedCompanyIds.isEmpty ? Colors.orange.shade900 : Colors.teal.shade900,
                                      ),
                                    ),
                                  ],
                                ),
                                TextButton.icon(
                                  icon: Icon(
                                    selectedCompanyIds.isEmpty ? Icons.add_business : Icons.edit,
                                    size: 14,
                                    color: Colors.teal.shade800,
                                  ),
                                  label: Text(
                                    selectedCompanyIds.isEmpty ? 'Select Companies' : 'Modify (${selectedCompanyIds.length})',
                                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.teal.shade800),
                                  ),
                                  onPressed: openCompanyPicker,
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            if (isLoadingCompanies)
                              const Padding(
                                padding: EdgeInsets.all(8.0),
                                child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
                              )
                            else if (selectedCompanyIds.isEmpty)
                              InkWell(
                                onTap: openCompanyPicker,
                                child: Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(color: Colors.orange.shade200),
                                  ),
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Icon(Icons.add_circle_outline, size: 16, color: Colors.orange.shade800),
                                      const SizedBox(width: 6),
                                      Flexible(
                                        child: Text(
                                          'No companies selected. Tap here to select companies.',
                                          style: TextStyle(fontSize: 12, color: Colors.orange.shade800, fontWeight: FontWeight.w500),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              )
                            else
                              Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children: selectedCompanyIds.map((cid) {
                                  final comp = orgCompanies.firstWhere(
                                    (c) => (c['id'] is int ? c['id'] : int.parse(c['id'].toString())) == cid,
                                    orElse: () => {'name': 'Company #$cid'},
                                  );
                                  final cname = comp['name']?.toString() ?? 'Company #$cid';
                                  return Chip(
                                    backgroundColor: Colors.teal.shade50,
                                    side: BorderSide(color: Colors.teal.shade200),
                                    avatar: const CircleAvatar(
                                      backgroundColor: Colors.teal,
                                      radius: 9,
                                      child: Icon(Icons.check, size: 10, color: Colors.white),
                                    ),
                                    label: ConstrainedBox(
                                      constraints: BoxConstraints(maxWidth: math.max(140.0, dialogWidth - 90.0)),
                                      child: Text(
                                        cname,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
                                      ),
                                    ),
                                    deleteIcon: const Icon(Icons.close, size: 14),
                                    onDeleted: () {
                                      setDialogState(() {
                                        selectedCompanyIds.remove(cid);
                                      });
                                    },
                                  );
                                }).toList(),
                              ),
                          ],
                        ),
                      ),
                    ],

                    const SizedBox(height: 12),
                    TextField(
                      controller: descCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Description',
                        border: OutlineInputBorder(),
                        contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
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
                  if (name.isEmpty) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Name is required.')),
                    );
                    return;
                  }
                  if ((scope == 'company' || scope == 'organisation') && selectedOrgId == null) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Please select an organisation.')),
                    );
                    return;
                  }
                  if (scope == 'company' && selectedCompanyIds.isEmpty) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Please select at least one company for Company-Level Role.')),
                    );
                    return;
                  }
                  Navigator.pop(ctx);
                  setState(() => _isLoading = true);

                  final res = await _api.updateRole(
                    roleId,
                    name: name,
                    description: descCtrl.text.trim(),
                    scope: scope,
                    companyIds: (scope == 'company') ? selectedCompanyIds.toList() : null,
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
                              ElevatedButton.icon(
                                icon: const Icon(Icons.add_moderator),
                                label: const Text('Create Role'),
                                onPressed: _showCreateRoleDialog,
                              ),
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
                                    child: LayoutBuilder(
                                      builder: (context, cardConstraints) {
                                        final isNarrow = cardConstraints.maxWidth < 650;

                                        final titleAndBadges = Wrap(
                                          crossAxisAlignment: WrapCrossAlignment.center,
                                          spacing: 8,
                                          runSpacing: 4,
                                          children: [
                                            Text(
                                              roleName,
                                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 17),
                                            ),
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
                                        );

                                        final actionButtons = Wrap(
                                          spacing: 8,
                                          runSpacing: 4,
                                          crossAxisAlignment: WrapCrossAlignment.center,
                                          children: [
                                            ElevatedButton.icon(
                                              icon: const Icon(Icons.grid_view, size: 16),
                                              label: const Text('Permissions Matrix'),
                                              style: ElevatedButton.styleFrom(
                                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                                              ),
                                              onPressed: () => _showPermissionMatrixDialog(role),
                                            ),
                                            if (!isSystem) ...[
                                              IconButton(
                                                icon: const Icon(Icons.edit, color: Colors.blue),
                                                tooltip: 'Edit Role',
                                                onPressed: () => _showEditRoleDialog(role),
                                              ),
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
                                        );

                                        if (isNarrow) {
                                          return Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              Row(
                                                crossAxisAlignment: CrossAxisAlignment.start,
                                                children: [
                                                  CircleAvatar(
                                                    radius: 22,
                                                    backgroundColor: isSystem ? Colors.purple.shade50 : Colors.teal.shade50,
                                                    child: Icon(
                                                      isSystem ? Icons.verified_user : Icons.shield,
                                                      color: isSystem ? Colors.purple.shade700 : Colors.teal.shade700,
                                                      size: 22,
                                                    ),
                                                  ),
                                                  const SizedBox(width: 12),
                                                  Expanded(child: titleAndBadges),
                                                ],
                                              ),
                                              const SizedBox(height: 8),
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
                                              const SizedBox(height: 12),
                                              actionButtons,
                                            ],
                                          );
                                        }

                                        return Row(
                                          crossAxisAlignment: CrossAxisAlignment.center,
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
                                                  titleAndBadges,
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
                                            const SizedBox(width: 12),
                                            actionButtons,
                                          ],
                                        );
                                      },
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
