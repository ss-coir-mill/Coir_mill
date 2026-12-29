import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:http/http.dart' as http;
import '../services/api_service.dart';
import '../services/sync_service.dart';
import '../providers/company_provider.dart';
import '../widgets/app_standard_dropdown.dart';
import 'dashboard_screen.dart';
import 'login_screen.dart';
import 'admin/organization_management_screen.dart';
import 'admin/super_admin_landing_screen.dart';
import 'admin/company_management_screen.dart';

class CompanySelectScreen extends StatefulWidget {
  final bool isFirstLogin;

  const CompanySelectScreen({
    Key? key,
    this.isFirstLogin = false,
  }) : super(key: key);

  /// Opens the unified Add Company dialog identical to Settings & Config -> Companies -> Add Company
  static Future<void> showAddCompanyDialog(
    BuildContext context, {
    VoidCallback? onCompanyAdded,
    int? defaultOrgId,
  }) async {
    await CompanyManagementScreen.showAddCompanyDialog(
      context,
      defaultOrgId: defaultOrgId,
      onCompanyAdded: onCompanyAdded,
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
    final api = Provider.of<ApiService>(context, listen: false);
    final companyProvider = Provider.of<CompanyProvider>(context, listen: false);

    // Avoid redundant /auth/me roundtrip immediately after LoginScreen already fetched it
    if (widget.isFirstLogin &&
        (companyProvider.availableOrganisations.isNotEmpty ||
            companyProvider.availableCompanies.isNotEmpty)) {
      final orgs = companyProvider.availableOrganisations;
      if (orgs.isNotEmpty && _selectedOrgId == null && !companyProvider.isSuperAdmin) {
        if (companyProvider.currentOrgId != null) {
          _selectedOrgId = companyProvider.currentOrgId;
        } else {
          final firstOrg = orgs.first;
          final rId = firstOrg['id'] ?? firstOrg['organization_id'] ?? firstOrg['organisation_id'];
          _selectedOrgId = rId is int ? rId : int.tryParse(rId?.toString() ?? '');
        }
      }
      if (mounted) setState(() => _isLoading = false);
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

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
          permissions: profile['permissions'] as List<dynamic>?,
        );

        if (companyProvider.isSystemLevelScope && companyProvider.hasSuperAdminAuthority && mounted) {
          Navigator.pushAndRemoveUntil(
            context,
            MaterialPageRoute(builder: (_) => const SuperAdminLandingScreen()),
            (route) => false,
          );
          return;
        }

        if (orgs.isNotEmpty && _selectedOrgId == null) {
          if (!companyProvider.isSuperAdmin && companyProvider.currentOrgId != null) {
            _selectedOrgId = companyProvider.currentOrgId;
          } else if (!companyProvider.isSuperAdmin && orgs.isNotEmpty) {
            final firstOrg = orgs.first as Map;
            final rId = firstOrg['id'] ?? firstOrg['organization_id'] ?? firstOrg['organisation_id'];
            _selectedOrgId = rId is int ? rId : int.tryParse(rId?.toString() ?? '');
          }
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
            Expanded(child: Text("Database Provisioning")),
          ],
        ),
        content: SingleChildScrollView(
          child: Text(
            "The dedicated database for '${company['name']}' is currently being initialized.\n\n"
            "Please wait a few moments and pull to refresh.",
          ),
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
            Expanded(child: Text("Provisioning Failed")),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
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
    final companyProvider = Provider.of<CompanyProvider>(context, listen: false);
    companyProvider.clear();
    final apiService = Provider.of<ApiService>(context, listen: false);
    await apiService.logout();
    if (mounted) {
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (_) => const LoginScreen()),
      );
    }
  }

  void _showServerSettingsDialog() {
    final apiService = Provider.of<ApiService>(context, listen: false);
    final urlController = TextEditingController(text: apiService.baseUrl);
    String? testStatus;
    bool isTesting = false;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Row(
            children: [
              Icon(Icons.dns, color: Colors.teal),
              SizedBox(width: 8),
              Expanded(child: Text("Server & Database Settings")),
            ],
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  "Configure the cloud backend server connected to the Hostinger MySQL database:",
                  style: TextStyle(fontSize: 13, color: Colors.grey),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: urlController,
                  decoration: const InputDecoration(
                    labelText: "Server URL",
                    hintText: "https://api.am.veininfotech.com",
                    border: OutlineInputBorder(),
                    prefixIcon: Icon(Icons.link),
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    ActionChip(
                      avatar: const Icon(Icons.cloud_done, size: 16, color: Colors.teal),
                      label: const Text("Production VPS (Hostinger)"),
                      onPressed: () {
                        setDialogState(() {
                          urlController.text = "https://api.am.veininfotech.com";
                          testStatus = null;
                        });
                      },
                    ),
                    ActionChip(
                      avatar: const Icon(Icons.computer, size: 16, color: Colors.blueGrey),
                      label: const Text("Local Dev (127.0.0.1:8000)"),
                      onPressed: () {
                        setDialogState(() {
                          urlController.text = "http://127.0.0.1:8000";
                          testStatus = null;
                        });
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: isTesting
                      ? null
                      : () async {
                          setDialogState(() {
                            isTesting = true;
                            testStatus = "Testing connection to server...";
                          });
                          final testUrl = urlController.text.trim().replaceAll(RegExp(r'/+$'), '');
                          final stopwatch = Stopwatch()..start();
                          try {
                            final testUri = Uri.parse('$testUrl/docs');
                            final res = await http.get(testUri).timeout(const Duration(seconds: 15));
                            stopwatch.stop();
                            if (res.statusCode == 200) {
                              setDialogState(() {
                                isTesting = false;
                                testStatus = "Success! Server reached (${stopwatch.elapsedMilliseconds}ms)";
                              });
                            } else {
                              setDialogState(() {
                                isTesting = false;
                                testStatus = "Server responded with HTTP ${res.statusCode}";
                              });
                            }
                          } catch (e) {
                            stopwatch.stop();
                            setDialogState(() {
                              isTesting = false;
                              testStatus = "Connection failed: $e";
                            });
                          }
                        },
                  icon: isTesting
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.network_check, size: 18),
                  label: Text(isTesting ? "Checking..." : "Test Connection"),
                ),
                if (testStatus != null) ...[
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: testStatus!.startsWith("Success")
                          ? Colors.green.shade50
                          : Colors.red.shade50,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: testStatus!.startsWith("Success")
                            ? Colors.green.shade300
                            : Colors.red.shade300,
                      ),
                    ),
                    child: Text(
                      testStatus!,
                      style: TextStyle(
                        fontSize: 12,
                        color: testStatus!.startsWith("Success")
                            ? Colors.green.shade900
                            : Colors.red.shade900,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text("Cancel"),
            ),
            ElevatedButton(
              onPressed: () async {
                final newUrl = urlController.text.trim();
                if (newUrl.isNotEmpty) {
                  await apiService.setBaseUrl(newUrl);
                  if (ctx.mounted) {
                    Navigator.pop(ctx);
                  }
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text("Server URL updated: $newUrl")),
                    );
                    _loadEntities();
                  }
                }
              },
              child: const Text("Save"),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final companyProvider = Provider.of<CompanyProvider>(context);
    final api = Provider.of<ApiService>(context, listen: false);
    final orgs = companyProvider.availableOrganisations;
    final allCompanies = companyProvider.availableCompanies;

    final allowedOrgIds = orgs.map((o) {
      final rId = o['id'] ?? o['organization_id'] ?? o['organisation_id'];
      return rId is int ? rId : int.tryParse(rId?.toString() ?? '');
    }).whereType<int>().toSet();

    // Filter companies strictly by selected organization or user's authorized organizations
    final companies = _selectedOrgId != null
        ? allCompanies.where((c) {
            final rawOrg = c['organisation_id'] ?? c['organization_id'];
            final cidOrg = rawOrg is int ? rawOrg : int.tryParse(rawOrg?.toString() ?? '');
            return cidOrg == _selectedOrgId;
          }).toList()
        : (!companyProvider.isSuperAdmin && allowedOrgIds.isNotEmpty
            ? allCompanies.where((c) {
                final rawOrg = c['organisation_id'] ?? c['organization_id'];
                final cidOrg = rawOrg is int ? rawOrg : int.tryParse(rawOrg?.toString() ?? '');
                return cidOrg != null && allowedOrgIds.contains(cidOrg);
              }).toList()
            : allCompanies);

    final canAddCompany = companyProvider.canAddCompany;
    final isVerifiedSystemSuperAdmin =
        companyProvider.isSystemLevelScope && companyProvider.hasSuperAdminAuthority;
    final canViewOrgSelector = isVerifiedSystemSuperAdmin ||
        companyProvider.hasPermission('organisation', 'read') ||
        companyProvider.hasPermission('organisation', 'manage');

    return Scaffold(
      appBar: AppBar(
        title: const Text("Select Company"),
        centerTitle: true,
        actions: [
          if (companyProvider.hasSuperAdminAuthority)
            IconButton(
              icon: const Icon(Icons.shield, color: Colors.amber),
              tooltip: "Super Admin Command Center",
              onPressed: () async {
                await companyProvider.clearActiveContext(api);
                if (!mounted) return;
                Navigator.pushAndRemoveUntil(
                  context,
                  MaterialPageRoute(builder: (_) => const SuperAdminLandingScreen()),
                  (route) => false,
                );
              },
            ),
          if (isVerifiedSystemSuperAdmin)
            IconButton(
              icon: const Icon(Icons.add_business, color: Colors.tealAccent),
              tooltip: "Create Organization",
              onPressed: () {
                OrganizationManagementScreen.showCreateEditDialog(
                  context,
                  onSaved: _loadEntities,
                );
              },
            ),
          if (isVerifiedSystemSuperAdmin)
            IconButton(
              icon: const Icon(Icons.corporate_fare, color: Colors.teal),
              tooltip: "Manage Organisations",
              onPressed: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const OrganizationManagementScreen()),
                ).then((_) => _loadEntities());
              },
            ),
          if (canAddCompany) ...[
            IconButton(
              icon: const Icon(Icons.domain, color: Colors.teal),
              tooltip: "Manage Companies",
              onPressed: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const CompanyManagementScreen()),
                ).then((_) => _loadEntities());
              },
            ),
            IconButton(
              icon: const Icon(Icons.add_business, color: Colors.teal),
              tooltip: "Add Company",
              onPressed: _showAddCompanyDialog,
            ),
          ],
          if (companyProvider.hasSuperAdminAuthority)
            IconButton(
              icon: const Icon(Icons.dns, color: Colors.teal),
              tooltip: "Server Settings",
              onPressed: _showServerSettingsDialog,
            ),
          IconButton(
            icon: const Icon(Icons.refresh, color: Colors.teal),
            tooltip: "Refresh List",
            onPressed: _loadEntities,
          ),
          IconButton(
            icon: const Icon(Icons.logout, color: Colors.redAccent),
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
                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          "If the cloud server was idle, it may take 15-20 seconds to boot up. Please tap Retry or configure server URL.",
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 13, color: Colors.grey.shade600),
                        ),
                        const SizedBox(height: 24),
                        Wrap(
                          spacing: 12,
                          runSpacing: 8,
                          alignment: WrapAlignment.center,
                          children: [
                            ElevatedButton.icon(
                              onPressed: _loadEntities,
                              icon: const Icon(Icons.refresh),
                              label: const Text("Retry"),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: Colors.teal,
                                foregroundColor: Colors.white,
                              ),
                            ),
                            OutlinedButton.icon(
                              onPressed: _showServerSettingsDialog,
                              icon: const Icon(Icons.dns),
                              label: const Text("Server Settings"),
                            ),
                            OutlinedButton.icon(
                              onPressed: _logout,
                              icon: const Icon(Icons.logout, color: Colors.red),
                              label: const Text("Logout"),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: _loadEntities,
                  child: ListView(
                    padding: EdgeInsets.fromLTRB(16, 16, 16, canAddCompany ? 88 : 16),
                    children: [
                      // Show Super Admin Context Control ONLY for verified system SuperAdmin
                      if (isVerifiedSystemSuperAdmin) ...[
                        Card(
                          elevation: 1,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                            side: BorderSide(color: Colors.purple.shade200),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Row(
                                  children: [
                                    Icon(Icons.admin_panel_settings, color: Colors.purple, size: 20),
                                    SizedBox(width: 8),
                                    Expanded(child: Text("Super Admin Context Control", style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13))),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                const Text(
                                  "Operate with unrestricted global access or scope into an authorized organization/company:",
                                  style: TextStyle(fontSize: 11, color: Colors.grey),
                                ),
                                const SizedBox(height: 8),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 6,
                                  children: [
                                    ElevatedButton.icon(
                                      style: ElevatedButton.styleFrom(
                                        backgroundColor: Colors.teal.shade800,
                                        foregroundColor: Colors.white,
                                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                      ),
                                      icon: const Icon(Icons.hub, size: 16),
                                      label: const Text("Super Admin Landing Page", style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                                      onPressed: () async {
                                        await companyProvider.clearActiveContext(api);
                                        if (!mounted) return;
                                        Navigator.pushAndRemoveUntil(
                                          context,
                                          MaterialPageRoute(builder: (_) => const SuperAdminLandingScreen()),
                                          (route) => false,
                                        );
                                      },
                                    ),
                                    ElevatedButton.icon(
                                      style: ElevatedButton.styleFrom(
                                        backgroundColor: Colors.indigo,
                                        foregroundColor: Colors.white,
                                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                      ),
                                      icon: const Icon(Icons.add_business, size: 16),
                                      label: const Text("Create Organization", style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                                      onPressed: () {
                                        OrganizationManagementScreen.showCreateEditDialog(
                                          context,
                                          onSaved: _loadEntities,
                                        );
                                      },
                                    ),
                                    OutlinedButton.icon(
                                      style: OutlinedButton.styleFrom(
                                        foregroundColor: Colors.indigo.shade800,
                                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                      ),
                                      icon: const Icon(Icons.corporate_fare, size: 16),
                                      label: const Text("Manage Organizations", style: TextStyle(fontSize: 12)),
                                      onPressed: () {
                                        Navigator.push(
                                          context,
                                          MaterialPageRoute(builder: (_) => const OrganizationManagementScreen()),
                                        ).then((_) => _loadEntities());
                                      },
                                    ),
                                    ElevatedButton.icon(
                                      style: ElevatedButton.styleFrom(
                                        backgroundColor: Colors.purple.shade700,
                                        foregroundColor: Colors.white,
                                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                      ),
                                      icon: const Icon(Icons.public, size: 16),
                                      label: const Text("Continue in Global Mode", style: TextStyle(fontSize: 12)),
                                      onPressed: () async {
                                        await companyProvider.clearActiveContext(api);
                                        if (!mounted) return;
                                        Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => const DashboardScreen()));
                                      },
                                    ),
                                    if (_selectedOrgId != null) ...[
                                      Builder(
                                        builder: (ctx) {
                                          final matched = orgs.firstWhere((o) => o['id'] == _selectedOrgId, orElse: () => {});
                                          final orgName = matched['name']?.toString() ?? 'Selected Org';
                                          return OutlinedButton.icon(
                                            style: OutlinedButton.styleFrom(
                                              foregroundColor: Colors.indigo.shade700,
                                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                            ),
                                            icon: const Icon(Icons.apartment, size: 16),
                                            label: Text("Open '$orgName' at Org Level", style: const TextStyle(fontSize: 12)),
                                            onPressed: () async {
                                              await companyProvider.setActiveOrganisation(api, _selectedOrgId!, orgName);
                                              if (!mounted) return;
                                              Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => const DashboardScreen()));
                                            },
                                          );
                                        },
                                      ),
                                    ],
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                      ],

                      // Organisation selector if multiple or SuperAdmin (only when user has organisation permissions)
                      if (canViewOrgSelector && orgs.isNotEmpty && (orgs.length > 1 || isVerifiedSystemSuperAdmin)) ...[
                        Card(
                          elevation: 0,
                          color: Theme.of(context).brightness == Brightness.dark
                              ? Colors.teal.withValues(alpha: 0.16)
                              : Colors.teal.shade50,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                            child: Row(
                              children: [
                                const Icon(Icons.apartment, color: Colors.teal),
                                const SizedBox(width: 12),
                                const Text("Organisation: ", style: TextStyle(fontWeight: FontWeight.bold)),
                                Expanded(
                                  child: AppStandardDropdown<int?>(
                                    value: (_selectedOrgId == null || orgs.any((o) => o['id'] == _selectedOrgId))
                                        ? _selectedOrgId
                                        : null,
                                    items: <int?>[
                                      if (isVerifiedSystemSuperAdmin) null,
                                      ...orgs.map((o) => o['id'] as int),
                                    ],
                                    labelText: 'Organisation',
                                    hintText: 'All Organisations',
                                    itemLabel: (id) {
                                      if (id == null) return 'All Organisations';
                                      final m = orgs.firstWhere(
                                        (o) => o['id'] == id,
                                        orElse: () => <String, dynamic>{},
                                      );
                                      return m['name']?.toString() ?? 'Org #$id';
                                    },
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
                          color: Theme.of(context).brightness == Brightness.dark
                              ? Colors.teal.withValues(alpha: 0.16)
                              : Colors.teal.shade50,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                            side: BorderSide(
                              color: Theme.of(context).brightness == Brightness.dark
                                  ? Colors.tealAccent.withValues(alpha: 0.4)
                                  : Colors.teal.shade300,
                            ),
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
                              "Register company under your organisation (same as Settings & Config -> Companies)",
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
                                Icon(
                                  orgs.isEmpty ? Icons.apartment : Icons.business_center,
                                  size: 48,
                                  color: Colors.grey.shade400,
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  orgs.isEmpty
                                      ? "No organisations found in the system."
                                      : "No companies found for this organisation.",
                                  style: const TextStyle(fontWeight: FontWeight.bold),
                                ),
                                const SizedBox(height: 6),
                                if (orgs.isEmpty && isVerifiedSystemSuperAdmin) ...[
                                  const Text(
                                    "Create your first organisation to get started.",
                                    textAlign: TextAlign.center,
                                    style: TextStyle(fontSize: 13, color: Colors.grey),
                                  ),
                                  const SizedBox(height: 16),
                                  ElevatedButton.icon(
                                    onPressed: () {
                                      Navigator.push(
                                        context,
                                        MaterialPageRoute(
                                          builder: (_) => const OrganizationManagementScreen(openAddDialog: true),
                                        ),
                                      ).then((_) => _loadEntities());
                                    },
                                    icon: const Icon(Icons.add_business),
                                    label: const Text("Create First Organisation"),
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: Colors.teal,
                                      foregroundColor: Colors.white,
                                    ),
                                  ),
                                ] else if (orgs.isEmpty) ...[
                                  const Text(
                                    "No companies assigned to your account. Please contact an administrator.",
                                    textAlign: TextAlign.center,
                                    style: TextStyle(fontSize: 13, color: Colors.grey),
                                  ),
                                ] else if (canAddCompany) ...[
                                  const Text(
                                    "Tap 'New Company' below to provision your first company database.",
                                    textAlign: TextAlign.center,
                                    style: TextStyle(fontSize: 13, color: Colors.grey),
                                  ),
                                  const SizedBox(height: 16),
                                  ElevatedButton.icon(
                                    onPressed: _showAddCompanyDialog,
                                    icon: const Icon(Icons.add_business),
                                    label: const Text("Create First Company"),
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: Colors.teal,
                                      foregroundColor: Colors.white,
                                    ),
                                  ),
                                ]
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
