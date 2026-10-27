import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../providers/company_provider.dart';
import '../../services/api_service.dart';
import '../../services/sync_service.dart';
import '../dashboard_screen.dart';
import '../login_screen.dart';
import '../company_select_screen.dart';
import 'organization_management_screen.dart';
import 'company_management_screen.dart';
import 'user_management_screen.dart';
import 'role_management_screen.dart';
import 'audit_log_screen.dart';

class SuperAdminLandingScreen extends StatefulWidget {
  final List<Map<String, dynamic>>? initialOrganisations;
  final List<Map<String, dynamic>>? initialCompanies;

  const SuperAdminLandingScreen({
    super.key,
    this.initialOrganisations,
    this.initialCompanies,
  });

  @override
  State<SuperAdminLandingScreen> createState() => _SuperAdminLandingScreenState();
}

class _SuperAdminLandingScreenState extends State<SuperAdminLandingScreen> {
  final ApiService _api = ApiService();
  bool _isLoading = true;
  String? _error;

  List<Map<String, dynamic>> _organisations = [];
  List<Map<String, dynamic>> _allCompanies = [];
  Map<int, List<Map<String, dynamic>>> _orgCompaniesMap = {};

  Map<String, dynamic>? _selectedOrg;
  bool _isLoadingOrgCompanies = false;
  String _searchQuery = '';

  @override
  void initState() {
    super.initState();
    if (widget.initialOrganisations != null) {
      _organisations = List<Map<String, dynamic>>.from(widget.initialOrganisations!);
      _allCompanies = List<Map<String, dynamic>>.from(widget.initialCompanies ?? []);
      final map = <int, List<Map<String, dynamic>>>{};
      for (final c in _allCompanies) {
        final rawOid = c['organization_id'] ?? c['organisation_id'];
        final oid = rawOid is int ? rawOid : int.tryParse(rawOid?.toString() ?? '');
        if (oid != null) {
          map.putIfAbsent(oid, () => []).add(c);
        }
      }
      _orgCompaniesMap = map;
      _isLoading = false;
    } else {
      _loadInitialData();
    }
  }

  Future<void> _loadInitialData() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final companyProvider = Provider.of<CompanyProvider>(context, listen: false);

      // Refresh user profile if available to ensure latest permissions and roles
      try {
        final profile = await _api.fetchUserProfile();
        if (profile != null && mounted) {
          final orgs = (profile['organisations'] as List<dynamic>?) ?? [];
          final comps = (profile['companies'] as List<dynamic>?) ?? [];
          companyProvider.setAvailableEntities(
            orgs: orgs,
            companies: comps,
            userRole: profile['role']?.toString(),
            isGlobalAdmin: profile['is_global_admin'] == true,
          );
        }
      } catch (e) {
        debugPrint('[SuperAdminLanding] Error fetching user profile: $e');
      }

      // Fetch all organizations
      final orgList = await _api.fetchOrganisations();
      // Fetch all companies
      final compList = await _api.fetchCompanies();

      final map = <int, List<Map<String, dynamic>>>{};
      for (final c in compList) {
        final rawOid = c['organization_id'] ?? c['organisation_id'];
        final oid = rawOid is int ? rawOid : int.tryParse(rawOid?.toString() ?? '');
        if (oid != null) {
          map.putIfAbsent(oid, () => []).add(c);
        }
      }

      if (mounted) {
        setState(() {
          _organisations = orgList;
          _allCompanies = compList;
          _orgCompaniesMap = map;
          _isLoading = false;

          // If an organization was previously active, pre-select it
          if (companyProvider.currentOrgId != null) {
            final activeOid = companyProvider.currentOrgId!;
            _selectedOrg = orgList.firstWhere(
              (o) => (o['id'] == activeOid || o['organization_id'] == activeOid),
              orElse: () => orgList.isNotEmpty ? orgList.first : {},
            );
            if (_selectedOrg != null && _selectedOrg!.isEmpty) {
              _selectedOrg = null;
            }
          }
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = 'Failed to load organization hierarchy: $e';
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _selectOrganization(Map<String, dynamic> org) async {
    final orgId = org['id'] is int ? org['id'] as int : int.tryParse(org['id']?.toString() ?? '0') ?? 0;
    final hasCached = _orgCompaniesMap.containsKey(orgId) && _orgCompaniesMap[orgId]!.isNotEmpty;
    setState(() {
      _selectedOrg = org;
      if (!hasCached) {
        _isLoadingOrgCompanies = true;
      }
    });
    try {
      // Fetch fresh companies specifically for this organization
      final companies = await _api.fetchCompaniesForOrg(orgId);
      if (mounted) {
        setState(() {
          _orgCompaniesMap[orgId] = companies;
          _isLoadingOrgCompanies = false;
        });
      }
    } catch (e) {
      debugPrint('[SuperAdminLanding] Error fetching org companies: $e');
      if (mounted) {
        setState(() => _isLoadingOrgCompanies = false);
      }
    }
  }

  Future<void> _actAsOrgAdminOrgWide(Map<String, dynamic> org) async {
    final companyProvider = Provider.of<CompanyProvider>(context, listen: false);
    final orgId = org['id'] is int ? org['id'] as int : int.tryParse(org['id']?.toString() ?? '0') ?? 0;
    final orgName = (org['name'] ?? org['org_name'] ?? 'Organization').toString();

    await companyProvider.actAsOrgAdmin(_api, orgId: orgId, orgName: orgName);

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Switched to Org Admin mode for "$orgName" (Org-Wide)'),
          backgroundColor: Colors.teal.shade700,
          behavior: SnackBarBehavior.floating,
        ),
      );
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (_) => const DashboardScreen()),
      );
    }
  }

  Future<void> _actAsOrgAdminInCompany(Map<String, dynamic> org, Map<String, dynamic> company) async {
    final companyProvider = Provider.of<CompanyProvider>(context, listen: false);
    final orgId = org['id'] is int ? org['id'] as int : int.tryParse(org['id']?.toString() ?? '0') ?? 0;
    final orgName = (org['name'] ?? org['org_name'] ?? 'Organization').toString();
    final companyName = (company['name'] ?? 'Company').toString();

    await companyProvider.actAsOrgAdmin(
      _api,
      orgId: orgId,
      orgName: orgName,
      company: company,
    );

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Acting as Org Admin in "$companyName" ($orgName)'),
          backgroundColor: Colors.teal.shade700,
          behavior: SnackBarBehavior.floating,
        ),
      );
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (_) => const DashboardScreen()),
      );
    }
  }

  Future<void> _continueInGlobalMode() async {
    final companyProvider = Provider.of<CompanyProvider>(context, listen: false);
    await companyProvider.clearActiveContext(_api);

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Operating in Global Unscoped Super Admin mode'),
          backgroundColor: Colors.indigo,
          behavior: SnackBarBehavior.floating,
        ),
      );
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (_) => const DashboardScreen()),
      );
    }
  }

  void _logout() async {
    final companyProvider = Provider.of<CompanyProvider>(context, listen: false);
    await _api.logout();
    companyProvider.clear();
    if (mounted) {
      Navigator.pushAndRemoveUntil(
        context,
        MaterialPageRoute(builder: (_) => const LoginScreen()),
        (route) => false,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final companyProvider = Provider.of<CompanyProvider>(context);
    final isDesktop = MediaQuery.of(context).size.width >= 900;

    final filteredOrgs = _organisations.where((o) {
      final name = (o['name'] ?? o['org_name'] ?? '').toString().toLowerCase();
      final code = (o['code'] ?? '').toString().toLowerCase();
      final founder = (o['founder_name'] ?? '').toString().toLowerCase();
      final q = _searchQuery.toLowerCase().trim();
      return q.isEmpty || name.contains(q) || code.contains(q) || founder.contains(q);
    }).toList();

    return Scaffold(
      backgroundColor: const Color(0xFFF4F6F9),
      appBar: AppBar(
        elevation: 0,
        backgroundColor: const Color(0xFF1E293B),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: Colors.teal.shade400.withValues(alpha: 0.2),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Icon(Icons.shield, color: Colors.tealAccent, size: 22),
            ),
            const SizedBox(width: 10),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Super Admin Command Center',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: Colors.white,
                      letterSpacing: 0.3,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    'Global Administrative Workspace',
                    style: TextStyle(
                      fontSize: 11,
                      color: Colors.white70,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Sync Database',
            icon: const Icon(Icons.sync, color: Colors.white70),
            onPressed: () async {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Syncing with Cloud database...'), duration: Duration(seconds: 1)),
              );
              await SyncService().syncAllDetailed();
              _loadInitialData();
            },
          ),
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh, color: Colors.white70),
            onPressed: _loadInitialData,
          ),
          PopupMenuButton<String>(
            tooltip: 'Admin Management Tools',
            icon: const Icon(Icons.settings_outlined, color: Colors.white),
            onSelected: (val) {
              switch (val) {
                case 'create_org':
                  OrganizationManagementScreen.showCreateEditDialog(
                    context,
                    onSaved: _loadInitialData,
                  );
                  break;
                case 'orgs':
                  Navigator.push(context, MaterialPageRoute(builder: (_) => const OrganizationManagementScreen()))
                      .then((_) => _loadInitialData());
                  break;
                case 'companies':
                  Navigator.push(context, MaterialPageRoute(builder: (_) => const CompanyManagementScreen()))
                      .then((_) => _loadInitialData());
                  break;
                case 'users':
                  Navigator.push(context, MaterialPageRoute(builder: (_) => const UserManagementScreen()));
                  break;
                case 'roles':
                  Navigator.push(context, MaterialPageRoute(builder: (_) => const RoleManagementScreen()));
                  break;
                case 'audit':
                  Navigator.push(context, MaterialPageRoute(builder: (_) => const AuditLogScreen()));
                  break;
              }
            },
            itemBuilder: (_) => [
              const PopupMenuItem(
                value: 'create_org',
                child: Row(
                  children: [
                    Icon(Icons.add_business, color: Colors.teal, size: 18),
                    SizedBox(width: 8),
                    Text('Create Organization'),
                  ],
                ),
              ),
              const PopupMenuItem(
                value: 'orgs',
                child: Row(
                  children: [
                    Icon(Icons.corporate_fare, color: Colors.indigo, size: 18),
                    SizedBox(width: 8),
                    Text('Organization Management'),
                  ],
                ),
              ),
              const PopupMenuItem(
                value: 'companies',
                child: Row(
                  children: [
                    Icon(Icons.business, color: Colors.teal, size: 18),
                    SizedBox(width: 8),
                    Text('Company Management'),
                  ],
                ),
              ),
              const PopupMenuItem(
                value: 'users',
                child: Row(
                  children: [
                    Icon(Icons.people, color: Colors.blue, size: 18),
                    SizedBox(width: 8),
                    Text('User Management'),
                  ],
                ),
              ),
              const PopupMenuItem(
                value: 'roles',
                child: Row(
                  children: [
                    Icon(Icons.admin_panel_settings, color: Colors.deepPurple, size: 18),
                    SizedBox(width: 8),
                    Text('Roles & Permissions'),
                  ],
                ),
              ),
              const PopupMenuItem(
                value: 'audit',
                child: Row(
                  children: [
                    Icon(Icons.history, color: Colors.blueGrey, size: 18),
                    SizedBox(width: 8),
                    Text('System Audit Logs'),
                  ],
                ),
              ),
            ],
          ),
          IconButton(
            tooltip: 'Logout',
            icon: const Icon(Icons.logout, color: Colors.redAccent),
            onPressed: _logout,
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? _buildErrorView()
              : RefreshIndicator(
                  onRefresh: _loadInitialData,
                  child: SingleChildScrollView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _buildHeroBanner(companyProvider),
                        const SizedBox(height: 20),
                        _buildKpiStatsRow(),
                        const SizedBox(height: 24),
                        if (isDesktop)
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                flex: 5,
                                child: _buildOrganizationsPanel(filteredOrgs),
                              ),
                              const SizedBox(width: 20),
                              Expanded(
                                flex: 6,
                                child: _buildCompanyHierarchyPanel(),
                              ),
                            ],
                          )
                        else ...[
                          _buildOrganizationsPanel(filteredOrgs),
                          const SizedBox(height: 24),
                          _buildCompanyHierarchyPanel(),
                        ],
                      ],
                    ),
                  ),
                ),
    );
  }

  Widget _buildErrorView() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.warning_amber_rounded, size: 56, color: Colors.amber),
            const SizedBox(height: 16),
            Text(
              _error ?? 'An unexpected error occurred.',
              style: const TextStyle(fontSize: 15, color: Colors.black87),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 20),
            ElevatedButton.icon(
              onPressed: _loadInitialData,
              icon: const Icon(Icons.refresh),
              label: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeroBanner(CompanyProvider company) {
    final currentOrg = company.currentOrgName;
    final currentComp = company.currentCompanyId != null && company.companyName != 'Account Manager'
        ? company.companyName
        : null;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF0F172A), Color(0xFF1E293B), Color(0xFF115E59)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.12),
            blurRadius: 16,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LayoutBuilder(
            builder: (context, heroBox) {
              final actionButtons = Wrap(
                spacing: 10,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.tealAccent.shade400,
                      foregroundColor: const Color(0xFF0F172A),
                      elevation: 2,
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    onPressed: () {
                      OrganizationManagementScreen.showCreateEditDialog(
                        context,
                        onSaved: _loadInitialData,
                      );
                    },
                    icon: const Icon(Icons.add_business, size: 18),
                    label: const Text(
                      'Create Organization',
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                    ),
                  ),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: const BorderSide(color: Colors.white38),
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    onPressed: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => const OrganizationManagementScreen()),
                      ).then((_) => _loadInitialData());
                    },
                    icon: const Icon(Icons.corporate_fare, size: 18, color: Colors.tealAccent),
                    label: const Text(
                      'Manage Organizations',
                      style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                    ),
                  ),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.white,
                      foregroundColor: const Color(0xFF0F172A),
                      elevation: 2,
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    onPressed: _continueInGlobalMode,
                    icon: const Icon(Icons.public, size: 18),
                    label: const Text(
                      'Global Dashboard',
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                    ),
                  ),
                ],
              );

              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: Colors.amber.shade400,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.stars, size: 14, color: Colors.black87),
                            SizedBox(width: 4),
                            Text(
                              'GLOBAL SUPER ADMIN',
                              style: TextStyle(
                                color: Colors.black87,
                                fontWeight: FontWeight.w900,
                                fontSize: 10.5,
                                letterSpacing: 0.8,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (currentOrg != null && currentOrg.trim().isNotEmpty)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: Colors.teal.shade800,
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(color: Colors.tealAccent.withValues(alpha: 0.4)),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.domain_verification, size: 14, color: Colors.tealAccent),
                              const SizedBox(width: 4),
                              Flexible(
                                child: Text(
                                  'Acting in: $currentOrg',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w600,
                                    fontSize: 11,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                  maxLines: 1,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Welcome, Super Administrator',
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.bold,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'As Global Admin, you are not bound to any single company or organization. '
                    'Create, edit, and oversee organizations below, inspect company hierarchies, or select an entity to act as Organization Admin.',
                    style: TextStyle(
                      fontSize: 13,
                      color: Colors.white70,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 16),
                  actionButtons,
                ],
              );
            },
          ),
          if (currentOrg != null || currentComp != null) ...[
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  const Icon(Icons.info_outline, size: 16, color: Colors.tealAccent),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Current Session Context: ${currentOrg ?? "Global"} '
                      '${currentComp != null ? "• Company: $currentComp" : "• Mode: Org-Wide Admin"}',
                      style: const TextStyle(color: Colors.white, fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildKpiStatsRow() {
    final totalOrgs = _organisations.length;
    final totalCompanies = _allCompanies.length;
    final activeCompanies = _allCompanies.where((c) => c['status'] == 'Active' || c['is_active'] == 1).length;
    final selectedOrgName = _selectedOrg != null
        ? (_selectedOrg!['name'] ?? _selectedOrg!['org_name'] ?? 'Selected').toString()
        : null;

    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;

        final orgCard = _buildKpiCard(
          title: 'Organizations',
          value: totalOrgs.toString(),
          subtitle: 'Registered entities',
          icon: Icons.corporate_fare,
          color: Colors.indigo,
        );

        final compCard = _buildKpiCard(
          title: 'Total Companies',
          value: totalCompanies.toString(),
          subtitle: '$activeCompanies active',
          icon: Icons.business,
          color: Colors.teal,
        );

        final scopeCard = _buildKpiCard(
          title: 'Selected Scope',
          value: selectedOrgName ?? 'None (Unscoped)',
          subtitle: selectedOrgName != null ? 'Ready to act as Org Admin' : 'Click an org to drill down',
          icon: Icons.filter_center_focus,
          color: selectedOrgName != null ? Colors.amber.shade800 : Colors.blueGrey,
          isHighlight: selectedOrgName != null,
        );

        if (w >= 850) {
          return Row(
            children: [
              Expanded(child: orgCard),
              const SizedBox(width: 14),
              Expanded(child: compCard),
              const SizedBox(width: 14),
              Expanded(child: scopeCard),
            ],
          );
        } else if (w >= 540) {
          return Column(
            children: [
              Row(
                children: [
                  Expanded(child: orgCard),
                  const SizedBox(width: 12),
                  Expanded(child: compCard),
                ],
              ),
              const SizedBox(height: 12),
              scopeCard,
            ],
          );
        } else {
          return Column(
            children: [
              orgCard,
              const SizedBox(height: 10),
              compCard,
              const SizedBox(height: 10),
              scopeCard,
            ],
          );
        }
      },
    );
  }

  Widget _buildKpiCard({
    required String title,
    required String value,
    required String subtitle,
    required IconData icon,
    required Color color,
    bool isHighlight = false,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isHighlight ? color.withValues(alpha: 0.5) : Colors.grey.shade200,
          width: isHighlight ? 1.5 : 1.0,
        ),
        boxShadow: [
          BoxShadow(
            color: isHighlight ? color.withValues(alpha: 0.08) : Colors.black.withValues(alpha: 0.03),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(icon, color: color, size: 20),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: Colors.grey.shade600,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            value,
            style: const TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.bold,
              color: Color(0xFF0F172A),
              letterSpacing: -0.5,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 3),
          Text(
            subtitle,
            style: TextStyle(
              fontSize: 11,
              color: Colors.grey.shade500,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }

  Widget _buildOrganizationsPanel(List<Map<String, dynamic>> orgs) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.grey.shade200),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LayoutBuilder(
            builder: (context, panelConstraints) {
              final isNarrow = panelConstraints.maxWidth < 520;
              final headerTitle = const Row(
                children: [
                  Icon(Icons.corporate_fare, color: Colors.indigo, size: 22),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '1. Select Organization',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF0F172A),
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              );

              final headerActions = Wrap(
                spacing: 6,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => const OrganizationManagementScreen()),
                      ).then((_) => _loadInitialData());
                    },
                    icon: const Icon(Icons.settings_outlined, size: 14),
                    label: const Text('Manage', style: TextStyle(fontSize: 11.5)),
                  ),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.indigo,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      elevation: 0,
                    ),
                    onPressed: () {
                      OrganizationManagementScreen.showCreateEditDialog(
                        context,
                        onSaved: _loadInitialData,
                      );
                    },
                    icon: const Icon(Icons.add, size: 14),
                    label: const Text('Create Org', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold)),
                  ),
                ],
              );

              if (isNarrow) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    headerTitle,
                    const SizedBox(height: 8),
                    headerActions,
                  ],
                );
              }

              return Row(
                children: [
                  Expanded(child: headerTitle),
                  const SizedBox(width: 8),
                  headerActions,
                ],
              );
            },
          ),
          const SizedBox(height: 4),
          const Text(
            'Choose an organization to view available companies and operate with Org Admin authority.',
            style: TextStyle(fontSize: 12, color: Colors.grey),
          ),
          const SizedBox(height: 12),
          TextField(
            decoration: InputDecoration(
              hintText: 'Search organization by name, code, founder...',
              hintStyle: TextStyle(fontSize: 13, color: Colors.grey.shade400),
              prefixIcon: const Icon(Icons.search, size: 20),
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              filled: true,
              fillColor: const Color(0xFFF8FAFC),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(color: Colors.grey.shade300),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(color: Colors.grey.shade200),
              ),
            ),
            onChanged: (val) => setState(() => _searchQuery = val),
          ),
          const SizedBox(height: 14),
          if (orgs.isEmpty)
            Container(
              padding: const EdgeInsets.all(24),
              alignment: Alignment.center,
              child: Column(
                children: [
                  Icon(Icons.business_outlined, size: 40, color: Colors.grey.shade400),
                  const SizedBox(height: 8),
                  Text(
                    _searchQuery.isEmpty ? 'No organizations registered yet.' : 'No matching organizations found.',
                    style: TextStyle(fontSize: 13, color: Colors.grey.shade600),
                  ),
                ],
              ),
            )
          else
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: orgs.length,
              separatorBuilder: (_, __) => const SizedBox(height: 8),
              itemBuilder: (context, idx) {
                final org = orgs[idx];
                final orgId = org['id'] is int ? org['id'] as int : int.tryParse(org['id']?.toString() ?? '0') ?? 0;
                final orgName = (org['name'] ?? org['org_name'] ?? 'Organization').toString();
                final code = (org['code'] ?? '').toString();
                final founder = (org['founder_name'] ?? '').toString();
                final isSelected = _selectedOrg != null &&
                    (_selectedOrg!['id'] == orgId || _selectedOrg!['organization_id'] == orgId);

                final comps = _orgCompaniesMap[orgId] ?? [];

                return InkWell(
                  onTap: () => _selectOrganization(org),
                  borderRadius: BorderRadius.circular(10),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: isSelected ? Colors.teal.shade50 : Colors.white,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: isSelected ? Colors.teal : Colors.grey.shade200,
                        width: isSelected ? 1.8 : 1.0,
                      ),
                      boxShadow: isSelected
                          ? [
                              BoxShadow(
                                color: Colors.teal.withValues(alpha: 0.12),
                                blurRadius: 8,
                                offset: const Offset(0, 2),
                              )
                            ]
                          : null,
                    ),
                    child: Row(
                      children: [
                        CircleAvatar(
                          radius: 20,
                          backgroundColor: isSelected ? Colors.teal : Colors.indigo.shade50,
                          foregroundColor: isSelected ? Colors.white : Colors.indigo.shade700,
                          child: Text(
                            orgName.isNotEmpty ? orgName[0].toUpperCase() : 'O',
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Wrap(
                                crossAxisAlignment: WrapCrossAlignment.center,
                                spacing: 6,
                                runSpacing: 2,
                                children: [
                                  Text(
                                    orgName,
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.bold,
                                      color: isSelected ? Colors.teal.shade900 : const Color(0xFF0F172A),
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  if (code.isNotEmpty)
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: Colors.grey.shade200,
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: Text(
                                        code,
                                        style: TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w600,
                                          color: Colors.grey.shade800,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 3),
                              Wrap(
                                spacing: 8,
                                runSpacing: 4,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  if (founder.isNotEmpty)
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(Icons.person_outline, size: 12, color: Colors.grey.shade500),
                                        const SizedBox(width: 3),
                                        Text(
                                          founder,
                                          style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                                        ),
                                      ],
                                    ),
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(Icons.business_center_outlined, size: 12, color: Colors.grey.shade500),
                                      const SizedBox(width: 3),
                                      Text(
                                        '${comps.length} ${comps.length == 1 ? "Company" : "Companies"}',
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: isSelected ? Colors.teal.shade700 : Colors.grey.shade600,
                                          fontWeight: isSelected ? FontWeight.w600 : FontWeight.normal,
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              tooltip: 'Edit Organization',
                              icon: const Icon(Icons.edit_outlined, size: 18, color: Colors.blueGrey),
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(),
                              onPressed: () {
                                OrganizationManagementScreen.showCreateEditDialog(
                                  context,
                                  org: org,
                                  onSaved: _loadInitialData,
                                );
                              },
                            ),
                            const SizedBox(width: 8),
                            if (isSelected)
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                  color: Colors.teal,
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: const Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.check, size: 12, color: Colors.white),
                                    SizedBox(width: 4),
                                    Text(
                                      'Selected',
                                      style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold),
                                    ),
                                  ],
                                ),
                              )
                            else
                              Icon(Icons.chevron_right, color: Colors.grey.shade400, size: 20),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
        ],
      ),
    );
  }

  Widget _buildCompanyHierarchyPanel() {
    if (_selectedOrg == null) {
      return Container(
        padding: const EdgeInsets.all(32),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Colors.grey.shade200),
        ),
        alignment: Alignment.center,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: Colors.teal.shade50,
                shape: BoxShape.circle,
              ),
              child: Icon(Icons.touch_app, size: 44, color: Colors.teal.shade600),
            ),
            const SizedBox(height: 16),
            const Text(
              'No Organization Selected',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
            ),
            const SizedBox(height: 6),
            const Text(
              'Click on any organization from the list on the left to inspect its companies and act as Organization Admin.',
              style: TextStyle(fontSize: 13, color: Colors.grey, height: 1.4),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      );
    }

    final org = _selectedOrg!;
    final orgId = org['id'] is int ? org['id'] as int : int.tryParse(org['id']?.toString() ?? '0') ?? 0;
    final orgName = (org['name'] ?? org['org_name'] ?? 'Organization').toString();
    final orgCode = (org['code'] ?? '').toString();
    final companies = _orgCompaniesMap[orgId] ?? [];

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.teal.shade300, width: 1.5),
        boxShadow: [
          BoxShadow(
            color: Colors.teal.withValues(alpha: 0.05),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header with Organization Scope
          LayoutBuilder(
            builder: (context, headerBox) {
              final isNarrow = headerBox.maxWidth < 440;
              final titleSection = Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Colors.teal.shade100,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(Icons.apartment, color: Colors.teal, size: 22),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 6,
                          runSpacing: 2,
                          children: [
                            Text(
                              orgName,
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                                color: Color(0xFF0F172A),
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            if (orgCode.isNotEmpty)
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: Colors.teal.shade50,
                                  borderRadius: BorderRadius.circular(4),
                                  border: Border.all(color: Colors.teal.shade200),
                                ),
                                child: Text(
                                  orgCode,
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.bold,
                                    color: Colors.teal.shade900,
                                  ),
                                ),
                              ),
                          ],
                        ),
                        const Text(
                          'Active Organization Scope',
                          style: TextStyle(fontSize: 11, color: Colors.grey),
                        ),
                      ],
                    ),
                  ),
                ],
              );

              final actionSection = Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.teal.shade800,
                      side: BorderSide(color: Colors.teal.shade200),
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: () {
                      OrganizationManagementScreen.showCreateEditDialog(
                        context,
                        org: _selectedOrg,
                        onSaved: () async {
                          await _loadInitialData();
                          if (_selectedOrg != null) {
                            final updated = _organisations.firstWhere(
                              (o) => (o['id'] ?? o['org_id']).toString() == orgId.toString(),
                              orElse: () => _selectedOrg!,
                            );
                            setState(() => _selectedOrg = updated);
                          }
                        },
                      );
                    },
                    icon: const Icon(Icons.edit_outlined, size: 14),
                    label: const Text('Edit Org', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold)),
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    tooltip: 'Clear selection',
                    icon: const Icon(Icons.close, size: 20, color: Colors.grey),
                    onPressed: () => setState(() => _selectedOrg = null),
                  ),
                ],
              );

              if (isNarrow) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    titleSection,
                    const SizedBox(height: 8),
                    actionSection,
                  ],
                );
              }

              return Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(child: titleSection),
                  const SizedBox(width: 8),
                  actionSection,
                ],
              );
            },
          ),
          const SizedBox(height: 16),

          // Primary Action: Act as Org Admin Org-Wide
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [Colors.teal.shade700, Colors.teal.shade900],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(12),
              boxShadow: [
                BoxShadow(
                  color: Colors.teal.withValues(alpha: 0.25),
                  blurRadius: 10,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: LayoutBuilder(
              builder: (context, bannerBox) {
                final isCompact = bannerBox.maxWidth < 480;
                final button = ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: Colors.teal.shade900,
                    elevation: 1,
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  onPressed: () => _actAsOrgAdminOrgWide(org),
                  child: const Text(
                    'Work Org-Wide',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                  ),
                );

                final desc = Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.15),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(Icons.admin_panel_settings, color: Colors.white, size: 26),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Act as Org Admin (Org-Wide)',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.bold,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            'Manage all companies, users, settings, and ledgers across "$orgName".',
                            style: const TextStyle(
                              fontSize: 12,
                              color: Colors.white70,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                );

                if (isCompact) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      desc,
                      const SizedBox(height: 14),
                      button,
                    ],
                  );
                }

                return Row(
                  children: [
                    Expanded(child: desc),
                    const SizedBox(width: 12),
                    button,
                  ],
                );
              },
            ),
          ),

          const SizedBox(height: 20),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  'Companies in $orgName (${companies.length})',
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF0F172A),
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              TextButton.icon(
                onPressed: () {
                  CompanySelectScreen.showAddCompanyDialog(
                    context,
                    defaultOrgId: orgId,
                    onCompanyAdded: () => _selectOrganization(org),
                  );
                },
                icon: const Icon(Icons.add_business, size: 16),
                label: const Text('Add Company', style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
          const SizedBox(height: 10),

          if (_isLoadingOrgCompanies)
            const Padding(
              padding: EdgeInsets.all(24.0),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (companies.isEmpty)
            Container(
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.grey.shade200),
              ),
              alignment: Alignment.center,
              child: Column(
                children: [
                  Icon(Icons.domain_disabled, size: 36, color: Colors.grey.shade400),
                  const SizedBox(height: 8),
                  Text(
                    'No companies registered yet under "$orgName".',
                    style: TextStyle(fontSize: 13, color: Colors.grey.shade700),
                  ),
                  const SizedBox(height: 12),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.teal,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: () {
                      CompanySelectScreen.showAddCompanyDialog(
                        context,
                        defaultOrgId: orgId,
                        onCompanyAdded: () => _selectOrganization(org),
                      );
                    },
                    icon: const Icon(Icons.add, size: 16),
                    label: const Text('Create First Company'),
                  ),
                ],
              ),
            )
          else
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: companies.length,
              separatorBuilder: (_, __) => const SizedBox(height: 8),
              itemBuilder: (context, idx) {
                final company = companies[idx];
                final compName = (company['name'] ?? 'Company').toString();
                final compCode = (company['code'] ?? '').toString();
                final dbName = (company['db_name'] ?? '').toString();
                final isIsolated = dbName.isNotEmpty && dbName != 'master';
                final status = (company['status'] ?? 'Active').toString();
                final isActive = status == 'Active' || company['is_active'] == 1;

                return Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.grey.shade200),
                  ),
                  child: LayoutBuilder(
                    builder: (context, cardConstraints) {
                      final isCompact = cardConstraints.maxWidth < 480;
                      final actionBtn = ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.teal,
                          foregroundColor: Colors.white,
                          elevation: 0,
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        ),
                        onPressed: () => _actAsOrgAdminInCompany(org, company),
                        icon: const Icon(Icons.login, size: 14),
                        label: const Text('Act as Org Admin', style: TextStyle(fontSize: 11.5)),
                      );

                      final details = Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: isActive ? Colors.teal.shade50 : Colors.red.shade50,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Icon(
                              Icons.business,
                              color: isActive ? Colors.teal : Colors.red,
                              size: 20,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Wrap(
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  spacing: 6,
                                  runSpacing: 2,
                                  children: [
                                    Text(
                                      compName,
                                      style: const TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.bold,
                                        color: Color(0xFF0F172A),
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    if (compCode.isNotEmpty)
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                                        decoration: BoxDecoration(
                                          color: Colors.grey.shade200,
                                          borderRadius: BorderRadius.circular(4),
                                        ),
                                        child: Text(
                                          compCode,
                                          style: TextStyle(
                                            fontSize: 10,
                                            fontWeight: FontWeight.w600,
                                            color: Colors.grey.shade800,
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 5),
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 4,
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: isIsolated ? Colors.blue.shade50 : Colors.teal.shade50,
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: Text(
                                        isIsolated ? 'Dedicated DB ($dbName)' : 'Shared Cloud DB',
                                        style: TextStyle(
                                          fontSize: 10,
                                          color: isIsolated ? Colors.blue.shade800 : Colors.teal.shade800,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                    ),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: isActive ? Colors.green.shade50 : Colors.red.shade50,
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: Text(
                                        status,
                                        style: TextStyle(
                                          fontSize: 10,
                                          color: isActive ? Colors.green.shade800 : Colors.red.shade800,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      );

                      if (isCompact) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            details,
                            const SizedBox(height: 10),
                            actionBtn,
                          ],
                        );
                      }

                      return Row(
                        children: [
                          Expanded(child: details),
                          const SizedBox(width: 8),
                          actionBtn,
                        ],
                      );
                    },
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}
