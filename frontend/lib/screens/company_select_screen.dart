import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/api_service.dart';
import '../services/sync_service.dart';
import '../providers/company_provider.dart';
import 'dashboard_screen.dart';
import 'login_screen.dart';
import 'access_specifier_screen.dart';

class CompanySelectScreen extends StatefulWidget {
  final bool isFirstLogin;

  const CompanySelectScreen({
    Key? key,
    this.isFirstLogin = false,
  }) : super(key: key);

  static Future<void> showAddCompanyDialog(
    BuildContext context, {
    VoidCallback? onCompanyAdded,
    int? defaultOrgId,
  }) async {
    final companyProvider = Provider.of<CompanyProvider>(context, listen: false);
    final api = Provider.of<ApiService>(context, listen: false);

    if (companyProvider.availableOrganisations.isEmpty) {
      try {
        final profile = await api.fetchUserProfile();
        if (profile != null) {
          final orgs = (profile['organisations'] as List<dynamic>?) ?? [];
          final companies = (profile['companies'] as List<dynamic>?) ?? [];
          companyProvider.setAvailableEntities(
            orgs: orgs,
            companies: companies,
            userRole: profile['role']?.toString(),
            isGlobalAdmin: profile['is_global_admin'] == true,
          );
        }
      } catch (e) {
        debugPrint("[showAddCompanyDialog] Error pre-fetching user profile: $e");
      }
    }

    final orgs = companyProvider.availableOrganisations;
    final nameCtrl = TextEditingController();
    final codeCtrl = TextEditingController();
    final dbNameCtrl = TextEditingController();
    bool isDedicatedDb = false;
    int? selectedOrg = defaultOrgId ?? (orgs.isNotEmpty ? orgs.first['id'] as int? : 1);
    bool isSubmitting = false;
    String? dialogError;

    if (!context.mounted) return;

    await showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Row(
            children: [
              Icon(Icons.business, color: Colors.teal),
              SizedBox(width: 8),
              Text("Add New Company"),
            ],
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(
                      value: false,
                      icon: Icon(Icons.cloud_done, size: 16),
                      label: Text("Isolated Workspace", style: TextStyle(fontSize: 11)),
                    ),
                    ButtonSegment(
                      value: true,
                      icon: Icon(Icons.storage, size: 16),
                      label: Text("Dedicated Database", style: TextStyle(fontSize: 11)),
                    ),
                  ],
                  selected: {isDedicatedDb},
                  onSelectionChanged: (val) {
                    setDialogState(() => isDedicatedDb = val.first);
                  },
                ),
                const SizedBox(height: 8),
                Text(
                  isDedicatedDb
                      ? "Connects to a dedicated database created in your Hostinger control panel with separate tables."
                      : "Instantly creates an isolated workspace with 100% separate inventory, billing, ledger, and settings.",
                  style: const TextStyle(fontSize: 11, color: Colors.grey),
                ),
                const SizedBox(height: 14),
                if (orgs.length > 1) ...[
                  DropdownButtonFormField<int>(
                    value: selectedOrg,
                    decoration: const InputDecoration(
                      labelText: "Organisation",
                      border: OutlineInputBorder(),
                    ),
                    items: orgs.map((o) {
                      return DropdownMenuItem<int>(
                        value: o['id'] as int,
                        child: Text("${o['name']} (${o['code']})"),
                      );
                    }).toList(),
                    onChanged: (val) {
                      setDialogState(() => selectedOrg = val);
                    },
                  ),
                  const SizedBox(height: 12),
                ],
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(
                    labelText: "Company Name *",
                    hintText: "e.g. SS Coir Exports",
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (val) {
                    if (val.trim().isNotEmpty) {
                      final words = val.trim().split(RegExp(r'\s+'));
                      final initials = words.map((w) => w.isNotEmpty ? w[0].toUpperCase() : '').join('');
                      if (initials.length >= 2) {
                        codeCtrl.text = initials;
                      }
                    }
                  },
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: codeCtrl,
                  textCapitalization: TextCapitalization.characters,
                  decoration: const InputDecoration(
                    labelText: "Company Code *",
                    hintText: "e.g. SSCE",
                    border: OutlineInputBorder(),
                  ),
                ),
                if (isDedicatedDb) ...[
                  const SizedBox(height: 12),
                  TextField(
                    controller: dbNameCtrl,
                    decoration: const InputDecoration(
                      labelText: "Hostinger Database Name *",
                      hintText: "e.g. u528000132_company2",
                      helperText: "Pre-create this database in Hostinger hPanel -> MySQL Databases.",
                      border: OutlineInputBorder(),
                    ),
                  ),
                ],
                if (dialogError != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    dialogError!,
                    style: const TextStyle(color: Colors.red, fontSize: 12),
                  ),
                ],
                if (isSubmitting) ...[
                  const SizedBox(height: 16),
                  const Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      SizedBox(width: 12),
                      Text("Provisioning company...", style: TextStyle(fontSize: 13, color: Colors.teal)),
                    ],
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: isSubmitting ? null : () => Navigator.pop(ctx),
              child: const Text("Cancel"),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.teal,
                foregroundColor: Colors.white,
              ),
              onPressed: isSubmitting
                  ? null
                  : () async {
                      final name = nameCtrl.text.trim();
                      final code = codeCtrl.text.trim().toUpperCase();
                      if (name.isEmpty || code.isEmpty) {
                        setDialogState(() => dialogError = "Name and Code are required.");
                        return;
                      }

                      if (isDedicatedDb && dbNameCtrl.text.trim().isEmpty) {
                        setDialogState(() => dialogError = "Database Name is required for dedicated database.");
                        return;
                      }

                      setDialogState(() {
                        isSubmitting = true;
                        dialogError = null;
                      });

                      final res = await api.createCompany(
                        orgId: selectedOrg ?? 1,
                        name: name,
                        code: code,
                        dbName: isDedicatedDb ? dbNameCtrl.text.trim() : null,
                      );

                      if (res != null && res['error'] == null) {
                        try {
                          final profile = await api.fetchUserProfile();
                          if (profile != null) {
                            final orgs = (profile['organisations'] as List<dynamic>?) ?? [];
                            final companies = (profile['companies'] as List<dynamic>?) ?? [];
                            companyProvider.setAvailableEntities(
                              orgs: orgs,
                              companies: companies,
                              userRole: profile['role']?.toString(),
                              isGlobalAdmin: profile['is_global_admin'] == true,
                            );
                          }
                        } catch (e) {
                          debugPrint("[showAddCompanyDialog] Error refreshing profile: $e");
                        }

                        if (context.mounted) {
                          Navigator.pop(ctx);
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text("Company '$name' created successfully!"),
                              backgroundColor: Colors.teal,
                            ),
                          );
                          if (onCompanyAdded != null) {
                            onCompanyAdded();
                          }
                        }
                      } else {
                        setDialogState(() {
                          isSubmitting = false;
                          dialogError = res?['error']?.toString() ?? "Failed to provision company.";
                        });
                      }
                    },
              child: const Text("Create Company"),
            ),
          ],
        ),
      ),
    );
  }

  @override
  State<CompanySelectScreen> createState() => _CompanySelectScreenState();
}

class _CompanySelectScreenState extends State<CompanySelectScreen> {
  bool _isLoading = true;
  String? _errorMessage;
  int? _selectedOrgId;

  @override
  void initState() {
    super.initState();
    _loadEntities();
  }

  Future<void> _loadEntities() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    final api = Provider.of<ApiService>(context, listen: false);
    final companyProvider = Provider.of<CompanyProvider>(context, listen: false);

    try {
      final profile = await api.fetchUserProfile();
      if (profile != null) {
        final orgs = (profile['organisations'] as List<dynamic>?) ?? [];
        final companies = (profile['companies'] as List<dynamic>?) ?? [];
        companyProvider.setAvailableEntities(
          orgs: orgs,
          companies: companies,
          userRole: profile['role']?.toString(),
          isGlobalAdmin: profile['is_global_admin'] == true,
        );

        if (orgs.isNotEmpty && _selectedOrgId == null) {
          _selectedOrgId = orgs.first['id'] as int?;
        }
      } else {
        _errorMessage = "Could not load organisations. Please check server connection.";
      }
    } catch (e) {
      _errorMessage = "Error connecting to registry: $e";
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  Future<void> _selectCompany(Map<String, dynamic> company) async {
    final status = company['status']?.toString() ?? 'Active';
    if (status != 'Active') {
      if (status == 'Provisioning') {
        _showProvisioningNotice(company);
        return;
      } else if (status == 'Failed') {
        _promptRetryProvision(company);
        return;
      }
    }

    final api = Provider.of<ApiService>(context, listen: false);
    final companyProvider = Provider.of<CompanyProvider>(context, listen: false);

    await companyProvider.setActiveCompany(api, company);
    SyncService.triggerAutoSync(debounceSeconds: 1);

    if (!mounted) return;

    if (widget.isFirstLogin) {
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (_) => const DashboardScreen()),
      );
    } else {
      Navigator.pushAndRemoveUntil(
        context,
        MaterialPageRoute(builder: (_) => const DashboardScreen()),
        (route) => false,
      );
    }
  }

  void _showProvisioningNotice(Map<String, dynamic> company) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: [
            SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2.5),
            ),
            SizedBox(width: 12),
            Text("Database Provisioning"),
          ],
        ),
        content: Text(
          "The dedicated database for '${company['name']}' is currently being initialized.\n\n"
          "Please wait a few moments and pull to refresh.",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text("OK"),
          ),
          ElevatedButton(
            onPressed: () {
              Navigator.pop(ctx);
              _loadEntities();
            },
            child: const Text("Refresh Status"),
          ),
        ],
      ),
    );
  }

  void _promptRetryProvision(Map<String, dynamic> company) {
    final companyId = company['id'] as int? ?? 0;
    final errorMsg = company['provisioning_error']?.toString() ?? "Unknown provisioning error";

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.error_outline, color: Colors.red),
            SizedBox(width: 8),
            Text("Provisioning Failed"),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              "Provisioning for '${company['name']}' encountered an error:\n",
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: Colors.red.shade50,
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                errorMsg,
                style: TextStyle(fontSize: 12, color: Colors.red.shade900),
              ),
            ),
            const SizedBox(height: 12),
            const Text("Would you like to retry provisioning now?"),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text("Cancel"),
          ),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.teal, foregroundColor: Colors.white),
            icon: const Icon(Icons.refresh, size: 18),
            label: const Text("Retry Provisioning"),
            onPressed: () async {
              Navigator.pop(ctx);
              final api = Provider.of<ApiService>(context, listen: false);
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text("Retrying database provisioning...")),
              );
              final res = await api.retryProvisionCompany(companyId);
              if (res != null && res['status'] == 'Active') {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text("Database for '${company['name']}' provisioned successfully!"),
                    backgroundColor: Colors.teal,
                  ),
                );
              }
              _loadEntities();
            },
          ),
        ],
      ),
    );
  }

  void _showAddCompanyDialog() {
    CompanySelectScreen.showAddCompanyDialog(
      context,
      onCompanyAdded: _loadEntities,
      defaultOrgId: _selectedOrgId,
    );
  }

  void _logout() async {
    final apiService = Provider.of<ApiService>(context, listen: false);
    await apiService.logout();
    if (mounted) {
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (_) => const LoginScreen()),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final companyProvider = Provider.of<CompanyProvider>(context);
    final orgs = companyProvider.availableOrganisations;
    final allCompanies = companyProvider.availableCompanies;

    // Filter companies by selected organization if applicable
    final companies = _selectedOrgId != null
        ? allCompanies.where((c) => c['organisation_id'] == _selectedOrgId).toList()
        : allCompanies;

    final canAddCompany = companyProvider.canAddCompany;

    return Scaffold(
      appBar: AppBar(
        title: const Text("Select Company"),
        centerTitle: true,
        actions: [
          if (canAddCompany)
            IconButton(
              icon: const Icon(Icons.add_business, color: Colors.teal),
              tooltip: "Add Company",
              onPressed: _showAddCompanyDialog,
            ),
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: "Refresh List",
            onPressed: _loadEntities,
          ),
          IconButton(
            icon: const Icon(Icons.logout),
            tooltip: "Logout",
            onPressed: _logout,
          ),
        ],
      ),
      floatingActionButton: canAddCompany
          ? FloatingActionButton.extended(
              onPressed: _showAddCompanyDialog,
              icon: const Icon(Icons.add_business),
              label: const Text("New Company"),
              backgroundColor: Colors.teal,
              foregroundColor: Colors.white,
            )
          : null,
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _errorMessage != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24.0),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(Icons.cloud_off, size: 64, color: Colors.orange),
                        const SizedBox(height: 16),
                        Text(
                          _errorMessage!,
                          textAlign: TextAlign.center,
                          style: const TextStyle(fontSize: 16),
                        ),
                        const SizedBox(height: 24),
                        ElevatedButton.icon(
                          onPressed: _loadEntities,
                          icon: const Icon(Icons.refresh),
                          label: const Text("Retry"),
                        ),
                      ],
                    ),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: _loadEntities,
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      // Organisation selector if multiple
                      if (orgs.length > 1) ...[
                        Card(
                          elevation: 0,
                          color: Colors.teal.shade50,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                            child: Row(
                              children: [
                                const Icon(Icons.apartment, color: Colors.teal),
                                const SizedBox(width: 12),
                                const Text("Organisation: ", style: TextStyle(fontWeight: FontWeight.bold)),
                                Expanded(
                                  child: DropdownButton<int>(
                                    value: _selectedOrgId,
                                    isExpanded: true,
                                    underline: const SizedBox.shrink(),
                                    items: orgs.map((o) {
                                      return DropdownMenuItem<int>(
                                        value: o['id'] as int,
                                        child: Text(o['name']?.toString() ?? ''),
                                      );
                                    }).toList(),
                                    onChanged: (val) {
                                      setState(() => _selectedOrgId = val);
                                    },
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                      ],

                      if (canAddCompany) ...[
                        Card(
                          color: Colors.teal.shade50,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                            side: BorderSide(color: Colors.teal.shade300),
                          ),
                          child: ListTile(
                            leading: CircleAvatar(
                              backgroundColor: Colors.teal,
                              foregroundColor: Colors.white,
                              radius: 18,
                              child: const Icon(Icons.add_business, size: 20),
                            ),
                            title: const Text(
                              "Add New Company",
                              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                            ),
                            subtitle: const Text(
                              "Create company & provision separate database",
                              style: TextStyle(fontSize: 11),
                            ),
                            trailing: ElevatedButton(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: Colors.teal,
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                              ),
                              onPressed: _showAddCompanyDialog,
                              child: const Text("Add", style: TextStyle(fontWeight: FontWeight.bold)),
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                      ],

                      // Header guidance
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Text(
                          "Select a company to open its financial books, daily ledgers, and operations:",
                          style: TextStyle(fontSize: 13, color: Colors.grey.shade700),
                        ),
                      ),
                      const SizedBox(height: 8),

                      if (companies.isEmpty)
                        Card(
                          elevation: 1,
                          child: Padding(
                            padding: const EdgeInsets.all(32.0),
                            child: Column(
                              children: [
                                Icon(Icons.business_center, size: 48, color: Colors.grey.shade400),
                                const SizedBox(height: 12),
                                const Text(
                                  "No companies found for this organisation.",
                                  style: TextStyle(fontWeight: FontWeight.bold),
                                ),
                                const SizedBox(height: 6),
                                if (canAddCompany)
                                  const Text(
                                    "Tap 'New Company' below to provision your first company database.",
                                    textAlign: TextAlign.center,
                                    style: TextStyle(fontSize: 13, color: Colors.grey),
                                  )
                                else
                                  const Text(
                                    "Please contact your organisation administrator for access.",
                                    textAlign: TextAlign.center,
                                    style: TextStyle(fontSize: 13, color: Colors.grey),
                                  ),
                              ],
                            ),
                          ),
                        )
                      else
                        ...companies.map((c) => _buildCompanyCard(c, companyProvider)),
                    ],
                  ),
                ),
    );
  }

  Widget _buildCompanyCard(Map<String, dynamic> comp, CompanyProvider companyProvider) {
    final compId = comp['id'] as int?;
    final name = comp['name']?.toString() ?? 'Unnamed Company';
    final code = comp['code']?.toString() ?? '';
    final status = comp['status']?.toString() ?? 'Active';
    final role = comp['role']?.toString() ?? 'User';
    final isCurrent = compId == companyProvider.currentCompanyId;

    Color statusColor;
    IconData statusIcon;
    switch (status) {
      case 'Active':
        statusColor = Colors.green.shade700;
        statusIcon = Icons.check_circle_outline;
        break;
      case 'Provisioning':
        statusColor = Colors.orange.shade700;
        statusIcon = Icons.timelapse;
        break;
      case 'Failed':
        statusColor = Colors.red.shade700;
        statusIcon = Icons.error_outline;
        break;
      default:
        statusColor = Colors.grey;
        statusIcon = Icons.help_outline;
    }

    return Card(
      elevation: isCurrent ? 3 : 1,
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: isCurrent
            ? const BorderSide(color: Colors.teal, width: 2)
            : BorderSide(color: Colors.grey.shade300),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => _selectCompany(comp),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CircleAvatar(
                    radius: 22,
                    backgroundColor: isCurrent ? Colors.teal : Colors.teal.shade100,
                    foregroundColor: isCurrent ? Colors.white : Colors.teal.shade900,
                    child: Text(
                      code.isNotEmpty ? (code.length > 3 ? code.substring(0, 3) : code) : name.substring(0, 1).toUpperCase(),
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: Colors.grey.shade200,
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                code,
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: Colors.grey.shade800,
                                ),
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: Colors.blue.shade50,
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                role,
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w500,
                                  color: Colors.blue.shade800,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: statusColor.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: statusColor.withValues(alpha: 0.5)),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(statusIcon, size: 13, color: statusColor),
                            const SizedBox(width: 4),
                            Text(
                              status,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                                color: statusColor,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (isCurrent) ...[
                        const SizedBox(height: 6),
                        const Text(
                          "Active Now",
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            color: Colors.teal,
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                alignment: WrapAlignment.end,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 4,
                children: [
                  if (companyProvider.isCompanyAdmin || companyProvider.isSuperAdmin)
                    TextButton.icon(
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        foregroundColor: Colors.teal.shade800,
                      ),
                      icon: const Icon(Icons.admin_panel_settings, size: 16),
                      label: const Text("Access & Roles", style: TextStyle(fontSize: 12)),
                      onPressed: () {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => AccessSpecifierScreen(initialCompanyId: compId),
                          ),
                        );
                      },
                    ),
                  if (status == 'Failed')
                    TextButton.icon(
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      ),
                      onPressed: () => _promptRetryProvision(comp),
                      icon: const Icon(Icons.refresh, size: 16, color: Colors.red),
                      label: const Text(
                        "Retry Provisioning",
                        style: TextStyle(color: Colors.red, fontSize: 12),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
