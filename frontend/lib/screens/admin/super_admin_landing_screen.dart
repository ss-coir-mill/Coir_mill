import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../providers/company_provider.dart';
import '../../services/api_service.dart';
import '../../services/inapp_notification_service.dart';
import '../../services/sync_service.dart';
import '../../widgets/app_update_dialog.dart';
import '../../widgets/device_permission_onboarding_dialog.dart';
import '../dashboard_screen.dart';
import '../organization_dashboard_screen.dart';
import '../notifications_center_screen.dart';
import '../login_screen.dart';
import '../company_select_screen.dart';
import 'organization_management_screen.dart';
import 'company_management_screen.dart';
import 'user_management_screen.dart';
import 'role_management_screen.dart';
import 'audit_log_screen.dart';
import 'notification_provider_dashboard_screen.dart';
import 'system_dashboard_screen.dart';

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
  bool _checkedOnboarding = false;
  String _searchQuery = '';

  @override
  void initState() {
    super.initState();
    final cp = Provider.of<CompanyProvider>(context, listen: false);
    if (!cp.hasSuperAdminAuthority || !cp.isSystemLevelScope) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          Navigator.pushAndRemoveUntil(
            context,
            MaterialPageRoute(
              builder: (_) => cp.currentCompanyId != null
                  ? const DashboardScreen()
                  : const CompanySelectScreen(isFirstLogin: true),
            ),
            (route) => false,
          );
        }
      });
      _isLoading = false;
      return;
    }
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
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      checkAndPromptForAppUpdate(context);
      InAppNotificationFeed.instance.retainPolling();
      if (!_checkedOnboarding) {
        _checkedOnboarding = true;
        DevicePermissionOnboardingDialog.maybeShowOnFirstLogin(
          context,
          username: cp.currentUsername,
        );
      }
    });
  }

  @override
  void dispose() {
    InAppNotificationFeed.instance.releasePolling();
    super.dispose();
  }

  Future<void> _loadInitialData() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final companyProvider = Provider.of<CompanyProvider>(context, listen: false);

      // Only System Super Admin is authorized to access the Super Admin Landing Page
      if ((!companyProvider.hasSuperAdminAuthority || !companyProvider.isSystemLevelScope) && mounted) {
        Navigator.pushAndRemoveUntil(
          context,
          MaterialPageRoute(
            builder: (_) => companyProvider.currentCompanyId != null
                ? const DashboardScreen()
                : const CompanySelectScreen(isFirstLogin: true),
          ),
          (route) => false,
        );
        return;
      }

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
            permissions: profile['permissions'] as List<dynamic>?,
          );
        }
      } catch (e) {
        debugPrint('[SuperAdminLanding] Error fetching user profile: $e');
      }

      // Re-verify strictly after authoritative profile refresh
      if ((!companyProvider.hasSuperAdminAuthority || !companyProvider.isSystemLevelScope) && mounted) {
        Navigator.pushAndRemoveUntil(
          context,
          MaterialPageRoute(
            builder: (_) => companyProvider.currentCompanyId != null
                ? const DashboardScreen()
                : const CompanySelectScreen(isFirstLogin: true),
          ),
          (route) => false,
        );
        return;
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
    if (!companyProvider.hasSuperAdminAuthority) return;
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
        MaterialPageRoute(
          builder: (_) => OrganizationDashboardScreen(initialOrganisationId: orgId),
        ),
      );
    }
  }

  Future<void> _actAsOrgAdminInCompany(Map<String, dynamic> org, Map<String, dynamic> company) async {
    final companyProvider = Provider.of<CompanyProvider>(context, listen: false);
    if (!companyProvider.hasSuperAdminAuthority) return;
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
        MaterialPageRoute(
          builder: (_) => const DashboardScreen(),
        ),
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
        MaterialPageRoute(
          builder: (_) => const DashboardScreen(),
        ),
      );
    }
  }

  void _logout() async {
    final companyProvider = Provider.of<CompanyProvider>(context, listen: false);
    InAppNotificationFeed.instance.stopPolling();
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
    if (!companyProvider.hasSuperAdminAuthority || !companyProvider.isSystemLevelScope) {
      return Scaffold(
        appBar: AppBar(title: const Text('Access Denied')),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24.0),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.lock_outline, size: 56, color: Colors.redAccent),
                const SizedBox(height: 16),
                const Text(
                  'System-Level Super Admin access required.',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 16),
                ElevatedButton(
                  onPressed: () {
                    Navigator.pushAndRemoveUntil(
                      context,
                      MaterialPageRoute(
                        builder: (_) => companyProvider.currentCompanyId != null
                            ? const DashboardScreen()
                            : const CompanySelectScreen(isFirstLogin: true),
                      ),
                      (route) => false,
                    );
                  },
                  child: const Text('Go to Home'),
                ),
              ],
            ),
          ),
        ),
      );
    }
    final isDesktop = MediaQuery.of(context).size.width >= 900;

    final filteredOrgs = _organisations.where((o) {
      final name = (o['name'] ?? o['org_name'] ?? '').toString().toLowerCase();
      final code = (o['code'] ?? '').toString().toLowerCase();
      final founder = (o['founder_name'] ?? '').toString().toLowerCase();
      final q = _searchQuery.toLowerCase().trim();
      return q.isEmpty || name.contains(q) || code.contains(q) || founder.contains(q);
    }).toList();

    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        elevation: 0,
        backgroundColor: isDark ? (theme.appBarTheme.backgroundColor ?? const Color(0xFF0F172A)) : const Color(0xFF1E293B),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.white),
          tooltip: 'Back to Dashboard',
          onPressed: () {
            if (Navigator.canPop(context)) {
              Navigator.pop(context);
            } else {
              _continueInGlobalMode();
            }
          },
        ),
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
          ListenableBuilder(
            listenable: InAppNotificationFeed.instance,
            builder: (ctx, _) {
              final cnt = InAppNotificationFeed.instance.unreadCount;
              return IconButton(
                key: const Key('superadmin_notification_bell'),
                tooltip: cnt > 0 ? 'Notifications ($cnt unread)' : 'Notifications',
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const NotificationsCenterScreen()),
                  ).then((_) => InAppNotificationFeed.instance.refreshUnreadCount());
                },
                icon: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    const Icon(Icons.notifications_outlined, color: Colors.white),
                    if (cnt > 0)
                      Positioned(
                        right: -5,
                        top: -4,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                          decoration: BoxDecoration(
                            color: Colors.red.shade600,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            cnt > 99 ? '99+' : '$cnt',
                            style: const TextStyle(fontSize: 9, color: Colors.white, fontWeight: FontWeight.bold),
                          ),
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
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
                case 'notifications':
                  Navigator.push(context, MaterialPageRoute(builder: (_) => const NotificationProviderDashboardScreen()));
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
              const PopupMenuItem(
                value: 'notifications',
                child: Row(
                  children: [
                    Icon(Icons.notifications_active_outlined, color: Colors.teal, size: 18),
                    SizedBox(width: 8),
                    Text('Notification Providers'),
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
                        const AppUpdateBanner(),
                        _buildHeroBanner(companyProvider),
                        const SizedBox(height: 20),
                        _buildKpiStatsRow(),
                        const SizedBox(height: 24),
                        _buildQuickNavigationSection(),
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
              style: TextStyle(fontSize: 15, color: Theme.of(context).colorScheme.onSurface),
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
    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;

        final orgCard = _buildKpiCard(
          title: 'Organizations Directory',
          value: 'Organizations',
          subtitle: 'Tap to browse & manage organizations ->',
          icon: Icons.corporate_fare,
          color: Colors.indigo,
          onTap: () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => SuperAdminOrganizationsPage(
                  initialOrganisations: _organisations,
                  initialCompanies: _allCompanies,
                ),
              ),
            ).then((_) => _loadInitialData());
          },
        );

        final compCard = _buildKpiCard(
          title: 'Companies Directory',
          value: 'Companies',
          subtitle: 'Tap to browse & open any company ->',
          icon: Icons.business,
          color: Colors.teal,
          onTap: () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => SuperAdminCompaniesPage(
                  initialCompanies: _allCompanies,
                  initialOrganisations: _organisations,
                ),
              ),
            ).then((_) => _loadInitialData());
          },
        );

        final sysDashCard = Card(
          elevation: 1.5,
          color: Colors.indigo.shade900,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          child: InkWell(
            key: const Key('system_home_open_dashboard_btn'),
            borderRadius: BorderRadius.circular(14),
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const SystemDashboardScreen()),
              );
            },
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(
                children: [
                  CircleAvatar(
                    backgroundColor: Colors.white24,
                    child: Icon(Icons.insights, color: Colors.tealAccent),
                  ),
                  SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'System Dashboard',
                          style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.bold),
                        ),
                        Text(
                          'Open system-wide analytics, organization & asset charts',
                          style: TextStyle(color: Colors.white70, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                  Icon(Icons.arrow_forward_ios, size: 16, color: Colors.tealAccent),
                ],
              ),
            ),
          ),
        );

        final Widget dirGrid = w >= 520
            ? Row(
                children: [
                  Expanded(child: orgCard),
                  const SizedBox(width: 14),
                  Expanded(child: compCard),
                ],
              )
            : Column(
                children: [
                  orgCard,
                  const SizedBox(height: 12),
                  compCard,
                ],
              );

        return Column(
          children: [
            sysDashCard,
            const SizedBox(height: 12),
            dirGrid,
          ],
        );
      },
    );
  }

  Widget _buildQuickNavigationSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 2, bottom: 12),
          child: Text(
            'System Management & Tools',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.bold,
              color: Theme.of(context).colorScheme.onSurface,
              letterSpacing: -0.2,
            ),
          ),
        ),
        LayoutBuilder(
          builder: (context, constraints) {
            final isDesktop = constraints.maxWidth >= 720;
            final isTablet = constraints.maxWidth >= 480;
            final crossAxisCount = isDesktop ? 3 : (isTablet ? 2 : 1);
            final textScale = MediaQuery.textScalerOf(context).scale(1.0).clamp(1.0, 1.45);
            final baseAspect = isDesktop ? 2.4 : (isTablet ? 2.5 : 2.8);

            return GridView.count(
              crossAxisCount: crossAxisCount,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
              childAspectRatio: (baseAspect / textScale).clamp(1.6, 2.8),
              children: [
                _buildToolCard(
                  title: 'Organizations Directory',
                  subtitle: 'Manage client organizations & founders',
                  icon: Icons.corporate_fare,
                  color: Colors.indigo,
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => SuperAdminOrganizationsPage(
                          initialOrganisations: _organisations,
                          initialCompanies: _allCompanies,
                        ),
                      ),
                    ).then((_) => _loadInitialData());
                  },
                ),
                _buildToolCard(
                  title: 'Companies Directory',
                  subtitle: 'Browse and open any company unit',
                  icon: Icons.business,
                  color: Colors.teal,
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => SuperAdminCompaniesPage(
                          initialCompanies: _allCompanies,
                          initialOrganisations: _organisations,
                        ),
                      ),
                    ).then((_) => _loadInitialData());
                  },
                ),
                _buildToolCard(
                  title: 'User Management',
                  subtitle: 'Manage global & tenant user accounts',
                  icon: Icons.people_outline,
                  color: Colors.blue.shade700,
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const UserManagementScreen()),
                    );
                  },
                ),
                _buildToolCard(
                  title: 'Roles & Permissions',
                  subtitle: 'Configure RBAC matrices & module access',
                  icon: Icons.admin_panel_settings_outlined,
                  color: Colors.deepPurple,
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const RoleManagementScreen()),
                    );
                  },
                ),
                _buildToolCard(
                  title: 'Audit & Activity Logs',
                  subtitle: 'Inspect system events & security logs',
                  icon: Icons.history,
                  color: Colors.blueGrey,
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const AuditLogScreen()),
                    );
                  },
                ),
                _buildToolCard(
                  title: 'System Dashboard',
                  subtitle: 'View system-wide statistics & charts',
                  icon: Icons.insights,
                  color: Colors.deepPurple,
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const SystemDashboardScreen()),
                    );
                  },
                ),
                _buildToolCard(
                  title: 'Global Home',
                  subtitle: 'Open global workspace without company filter',
                  icon: Icons.home_outlined,
                  color: Colors.amber.shade800,
                  onTap: _continueInGlobalMode,
                ),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _buildToolCard({
    required String title,
    required String subtitle,
    required IconData icon,
    required Color color,
    required VoidCallback onTap,
  }) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final effectiveColor = isDark ? Color.lerp(color, Colors.white, 0.35)! : color;
    return Material(
      color: theme.colorScheme.surface,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        hoverColor: effectiveColor.withValues(alpha: 0.08),
        splashColor: effectiveColor.withValues(alpha: 0.14),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: isDark ? Colors.white12 : Colors.grey.shade200),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.15 : 0.02),
                blurRadius: 6,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: effectiveColor.withValues(alpha: isDark ? 0.22 : 0.1),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, color: effectiveColor, size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.bold,
                        color: theme.colorScheme.onSurface,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 11,
                        color: isDark ? Colors.grey.shade300 : Colors.grey.shade600,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right, size: 18, color: isDark ? Colors.grey.shade400 : Colors.grey.shade400),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildKpiCard({
    required String title,
    required String value,
    required String subtitle,
    required IconData icon,
    required Color color,
    VoidCallback? onTap,
    bool isHighlight = false,
  }) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final effectiveColor = isDark ? Color.lerp(color, Colors.white, 0.35)! : color;
    return Material(
      color: theme.colorScheme.surface,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        hoverColor: effectiveColor.withValues(alpha: 0.06),
        splashColor: effectiveColor.withValues(alpha: 0.12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: isHighlight
                  ? effectiveColor.withValues(alpha: 0.6)
                  : (isDark ? Colors.white12 : Colors.grey.shade200),
              width: isHighlight ? 1.5 : 1.0,
            ),
            boxShadow: [
              BoxShadow(
                color: isHighlight
                    ? effectiveColor.withValues(alpha: 0.12)
                    : Colors.black.withValues(alpha: isDark ? 0.18 : 0.03),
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
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: effectiveColor.withValues(alpha: isDark ? 0.22 : 0.12),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(icon, color: effectiveColor, size: 22),
                  ),
                  if (onTap != null)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: effectiveColor.withValues(alpha: isDark ? 0.2 : 0.08),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'Open',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: effectiveColor,
                            ),
                          ),
                          const SizedBox(width: 3),
                          Icon(Icons.arrow_forward_ios, size: 10, color: effectiveColor),
                        ],
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                value,
                style: TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.bold,
                  color: theme.colorScheme.onSurface,
                  letterSpacing: -0.5,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 4),
              Text(
                title,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.bold,
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.9),
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: TextStyle(
                  fontSize: 11.5,
                  color: isDark ? Colors.grey.shade300 : Colors.grey.shade600,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildOrganizationsPanel(List<Map<String, dynamic>> orgs) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: isDark ? Colors.white12 : Colors.grey.shade200),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.16 : 0.03),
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
              final headerTitle = Row(
                children: [
                  Icon(
                    Icons.corporate_fare,
                    color: isDark ? Colors.indigo.shade200 : Colors.indigo,
                    size: 22,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '1. Select Organization',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: theme.colorScheme.onSurface,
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
              fillColor: isDark ? Colors.white.withValues(alpha: 0.06) : const Color(0xFFF8FAFC),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(color: isDark ? Colors.white24 : Colors.grey.shade300),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(color: isDark ? Colors.white12 : Colors.grey.shade200),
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
                      color: isSelected
                          ? (isDark ? Colors.teal.withValues(alpha: 0.22) : Colors.teal.shade50)
                          : (isDark ? Colors.white.withValues(alpha: 0.04) : Colors.white),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: isSelected ? Colors.teal : (isDark ? Colors.white12 : Colors.grey.shade200),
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
                          backgroundColor: isSelected
                              ? Colors.teal
                              : (isDark ? Colors.indigo.withValues(alpha: 0.3) : Colors.indigo.shade50),
                          foregroundColor: isSelected
                              ? Colors.white
                              : (isDark ? Colors.indigo.shade100 : Colors.indigo.shade700),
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
                                      color: isSelected
                                          ? (isDark ? Colors.tealAccent.shade100 : Colors.teal.shade900)
                                          : theme.colorScheme.onSurface,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  if (code.isNotEmpty)
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: isDark ? Colors.white12 : Colors.grey.shade200,
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: Text(
                                        code,
                                        style: TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w600,
                                          color: isDark ? Colors.grey.shade200 : Colors.grey.shade800,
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
                                        Icon(Icons.person_outline, size: 12, color: isDark ? Colors.grey.shade400 : Colors.grey.shade500),
                                        const SizedBox(width: 3),
                                        Text(
                                          founder,
                                          style: TextStyle(fontSize: 11, color: isDark ? Colors.grey.shade300 : Colors.grey.shade600),
                                        ),
                                      ],
                                    ),
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(Icons.business_center_outlined, size: 12, color: isDark ? Colors.grey.shade400 : Colors.grey.shade500),
                                      const SizedBox(width: 3),
                                      Text(
                                        '${comps.length} ${comps.length == 1 ? "Company" : "Companies"}',
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: isSelected
                                              ? (isDark ? Colors.tealAccent : Colors.teal.shade700)
                                              : (isDark ? Colors.grey.shade300 : Colors.grey.shade600),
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
                              icon: Icon(
                                Icons.edit_outlined,
                                size: 18,
                                color: isDark ? Colors.grey.shade300 : Colors.blueGrey,
                              ),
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
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    if (_selectedOrg == null) {
      return Container(
        padding: const EdgeInsets.all(32),
        decoration: BoxDecoration(
          color: theme.colorScheme.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: isDark ? Colors.white12 : Colors.grey.shade200),
        ),
        alignment: Alignment.center,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: isDark ? Colors.teal.withValues(alpha: 0.2) : Colors.teal.shade50,
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.touch_app,
                size: 44,
                color: isDark ? Colors.tealAccent.shade200 : Colors.teal.shade600,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'No Organization Selected',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.bold,
                color: theme.colorScheme.onSurface,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Click on any organization from the list on the left to inspect its companies and act as Organization Admin.',
              style: TextStyle(
                fontSize: 13,
                color: isDark ? Colors.grey.shade300 : Colors.grey,
                height: 1.4,
              ),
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
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isDark ? Colors.tealAccent.withValues(alpha: 0.5) : Colors.teal.shade300,
          width: 1.5,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.teal.withValues(alpha: isDark ? 0.12 : 0.05),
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
                      color: isDark ? Colors.teal.withValues(alpha: 0.25) : Colors.teal.shade100,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(
                      Icons.apartment,
                      color: isDark ? Colors.tealAccent.shade200 : Colors.teal,
                      size: 22,
                    ),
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
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                                color: theme.colorScheme.onSurface,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            if (orgCode.isNotEmpty)
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: isDark ? Colors.teal.withValues(alpha: 0.22) : Colors.teal.shade50,
                                  borderRadius: BorderRadius.circular(4),
                                  border: Border.all(
                                    color: isDark ? Colors.tealAccent.withValues(alpha: 0.4) : Colors.teal.shade200,
                                  ),
                                ),
                                child: Text(
                                  orgCode,
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.bold,
                                    color: isDark ? Colors.tealAccent.shade100 : Colors.teal.shade900,
                                  ),
                                ),
                              ),
                          ],
                        ),
                        Text(
                          'Active Organization Scope',
                          style: TextStyle(
                            fontSize: 11,
                            color: isDark ? Colors.grey.shade300 : Colors.grey,
                          ),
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
                      foregroundColor: isDark ? Colors.tealAccent.shade200 : Colors.teal.shade800,
                      side: BorderSide(
                        color: isDark ? Colors.tealAccent.withValues(alpha: 0.45) : Colors.teal.shade200,
                      ),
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
          if (Provider.of<CompanyProvider>(context).hasSuperAdminAuthority)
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
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                    color: theme.colorScheme.onSurface,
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
                color: isDark ? Colors.white.withValues(alpha: 0.04) : const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: isDark ? Colors.white12 : Colors.grey.shade200),
              ),
              alignment: Alignment.center,
              child: Column(
                children: [
                  Icon(Icons.domain_disabled, size: 36, color: Colors.grey.shade400),
                  const SizedBox(height: 8),
                  Text(
                    'No companies registered yet under "$orgName".',
                    style: TextStyle(
                      fontSize: 13,
                      color: isDark ? Colors.grey.shade300 : Colors.grey.shade700,
                    ),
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
                    color: isDark ? Colors.white.withValues(alpha: 0.04) : const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: isDark ? Colors.white12 : Colors.grey.shade200),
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
                              color: isDark
                                  ? (isActive ? Colors.teal.withValues(alpha: 0.22) : Colors.red.withValues(alpha: 0.22))
                                  : (isActive ? Colors.teal.shade50 : Colors.red.shade50),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Icon(
                              Icons.business,
                              color: isDark
                                  ? (isActive ? Colors.tealAccent.shade200 : Colors.red.shade300)
                                  : (isActive ? Colors.teal : Colors.red),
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
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.bold,
                                        color: theme.colorScheme.onSurface,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    if (compCode.isNotEmpty)
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                                        decoration: BoxDecoration(
                                          color: isDark ? Colors.white12 : Colors.grey.shade200,
                                          borderRadius: BorderRadius.circular(4),
                                        ),
                                        child: Text(
                                          compCode,
                                          style: TextStyle(
                                            fontSize: 10,
                                            fontWeight: FontWeight.w600,
                                            color: isDark ? Colors.grey.shade200 : Colors.grey.shade800,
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

// ══════════════════════════════════════════════════════════════════════════════
// 1. DEDICATED ORGANIZATIONS PAGE
// ══════════════════════════════════════════════════════════════════════════════

class SuperAdminOrganizationsPage extends StatefulWidget {
  final List<Map<String, dynamic>>? initialOrganisations;
  final List<Map<String, dynamic>>? initialCompanies;

  const SuperAdminOrganizationsPage({
    super.key,
    this.initialOrganisations,
    this.initialCompanies,
  });

  @override
  State<SuperAdminOrganizationsPage> createState() => _SuperAdminOrganizationsPageState();
}

class _SuperAdminOrganizationsPageState extends State<SuperAdminOrganizationsPage> {
  final ApiService _api = ApiService();
  bool _isLoading = true;
  String? _error;
  List<Map<String, dynamic>> _organisations = [];
  List<Map<String, dynamic>> _allCompanies = [];
  Map<int, List<Map<String, dynamic>>> _orgCompaniesMap = {};
  String _searchQuery = '';

  @override
  void initState() {
    super.initState();
    final cp = Provider.of<CompanyProvider>(context, listen: false);
    if (!cp.hasSuperAdminAuthority) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          Navigator.pushAndRemoveUntil(
            context,
            MaterialPageRoute(
              builder: (_) => cp.currentCompanyId != null
                  ? const DashboardScreen()
                  : const CompanySelectScreen(isFirstLogin: true),
            ),
            (route) => false,
          );
        }
      });
      _isLoading = false;
      return;
    }
    if (widget.initialOrganisations != null && widget.initialOrganisations!.isNotEmpty) {
      _organisations = List<Map<String, dynamic>>.from(widget.initialOrganisations!);
      _allCompanies = List<Map<String, dynamic>>.from(widget.initialCompanies ?? []);
      _buildMap();
      _isLoading = false;
    } else {
      _loadData();
    }
  }

  void _buildMap() {
    final map = <int, List<Map<String, dynamic>>>{};
    for (final c in _allCompanies) {
      final rawOid = c['organization_id'] ?? c['organisation_id'];
      final oid = rawOid is int ? rawOid : int.tryParse(rawOid?.toString() ?? '');
      if (oid != null) {
        map.putIfAbsent(oid, () => []).add(c);
      }
    }
    _orgCompaniesMap = map;
  }

  Future<void> _loadData() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final orgList = await _api.fetchOrganisations();
      final compList = await _api.fetchCompanies();
      if (mounted) {
        setState(() {
          _organisations = orgList;
          _allCompanies = compList;
          _buildMap();
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = 'Failed to load organizations: $e';
          _isLoading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final cp = Provider.of<CompanyProvider>(context);
    if (!cp.hasSuperAdminAuthority) {
      return const Scaffold(
        body: Center(child: Text('System-Level Super Admin access required.')),
      );
    }
    final filteredOrgs = _organisations.where((org) {
      if (_searchQuery.trim().isEmpty) return true;
      final q = _searchQuery.toLowerCase();
      final name = (org['name'] ?? org['org_name'] ?? '').toString().toLowerCase();
      final code = (org['code'] ?? '').toString().toLowerCase();
      final founder = (org['founder_name'] ?? '').toString().toLowerCase();
      return name.contains(q) || code.contains(q) || founder.contains(q);
    }).toList();

    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        elevation: 0,
        backgroundColor: isDark ? (theme.appBarTheme.backgroundColor ?? const Color(0xFF0F172A)) : const Color(0xFF1E293B),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.white),
          tooltip: 'Back to Command Center',
          onPressed: () => Navigator.pop(context),
        ),
        title: const Text(
          'Organizations',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: Colors.white),
        ),
        actions: [
          IconButton(
            tooltip: 'Create Organization',
            icon: const Icon(Icons.add_business, color: Colors.tealAccent),
            onPressed: () {
              OrganizationManagementScreen.showCreateEditDialog(
                context,
                onSaved: _loadData,
              );
            },
          ),
          IconButton(
            tooltip: 'Manage Organizations',
            icon: const Icon(Icons.settings_outlined, color: Colors.white70),
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const OrganizationManagementScreen()),
              ).then((_) => _loadData());
            },
          ),
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh, color: Colors.white70),
            onPressed: _loadData,
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24.0),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.warning_amber_rounded, size: 48, color: Colors.amber),
                        const SizedBox(height: 12),
                        Text(_error!, textAlign: TextAlign.center),
                        const SizedBox(height: 16),
                        ElevatedButton.icon(
                          onPressed: _loadData,
                          icon: const Icon(Icons.refresh),
                          label: const Text('Retry'),
                        ),
                      ],
                    ),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: _loadData,
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      // Header Card
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            colors: [Color(0xFF0F172A), Color(0xFF1E293B)],
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                          ),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: Colors.indigo.shade500.withValues(alpha: 0.25),
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(Icons.corporate_fare, color: Colors.tealAccent, size: 28),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '${_organisations.length} Organizations Registered',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.bold,
                                      fontSize: 16,
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  const Text(
                                    'Select an organization below to view and manage its companies.',
                                    style: TextStyle(color: Colors.white70, fontSize: 12),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),

                      // Search bar
                      TextField(
                        decoration: InputDecoration(
                          hintText: 'Search organization by name, code, founder...',
                          hintStyle: TextStyle(fontSize: 13, color: Colors.grey.shade400),
                          prefixIcon: const Icon(Icons.search, size: 20),
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                          filled: true,
                          fillColor: isDark ? theme.colorScheme.surface : Colors.white,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide: BorderSide(color: isDark ? Colors.white24 : Colors.grey.shade300),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide: BorderSide(color: isDark ? Colors.white12 : Colors.grey.shade200),
                          ),
                        ),
                        onChanged: (val) => setState(() => _searchQuery = val),
                      ),
                      const SizedBox(height: 14),

                      if (filteredOrgs.isEmpty)
                        Container(
                          padding: const EdgeInsets.all(32),
                          alignment: Alignment.center,
                          child: Column(
                            children: [
                              Icon(Icons.business_outlined, size: 48, color: Colors.grey.shade400),
                              const SizedBox(height: 12),
                              Text(
                                _searchQuery.isEmpty ? 'No organizations registered yet.' : 'No matching organizations found.',
                                style: TextStyle(fontSize: 14, color: Colors.grey.shade600),
                              ),
                              const SizedBox(height: 16),
                              ElevatedButton.icon(
                                style: ElevatedButton.styleFrom(backgroundColor: Colors.indigo, foregroundColor: Colors.white),
                                onPressed: () {
                                  OrganizationManagementScreen.showCreateEditDialog(context, onSaved: _loadData);
                                },
                                icon: const Icon(Icons.add),
                                label: const Text('Create Organization'),
                              ),
                            ],
                          ),
                        )
                      else
                        ListView.separated(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          itemCount: filteredOrgs.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 10),
                          itemBuilder: (context, idx) {
                            final org = filteredOrgs[idx];
                            final orgId = org['id'] is int ? org['id'] as int : int.tryParse(org['id']?.toString() ?? '0') ?? 0;
                            final orgName = (org['name'] ?? org['org_name'] ?? 'Organization').toString();
                            final code = (org['code'] ?? '').toString();
                            final founder = (org['founder_name'] ?? '').toString();
                            final comps = _orgCompaniesMap[orgId] ?? [];

                            return Material(
                              color: theme.colorScheme.surface,
                              borderRadius: BorderRadius.circular(12),
                              elevation: 1,
                              child: InkWell(
                                borderRadius: BorderRadius.circular(12),
                                onTap: () {
                                  Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) => SuperAdminOrgCompaniesPage(
                                        org: org,
                                        allCompanies: _allCompanies,
                                      ),
                                    ),
                                  ).then((_) => _loadData());
                                },
                                child: Padding(
                                  padding: const EdgeInsets.all(14),
                                  child: Row(
                                    children: [
                                      CircleAvatar(
                                        radius: 22,
                                        backgroundColor: isDark ? Colors.indigo.withValues(alpha: 0.3) : Colors.indigo.shade50,
                                        foregroundColor: isDark ? Colors.indigo.shade100 : Colors.indigo.shade700,
                                        child: Text(
                                          orgName.isNotEmpty ? orgName[0].toUpperCase() : 'O',
                                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
                                        ),
                                      ),
                                      const SizedBox(width: 14),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Wrap(
                                              crossAxisAlignment: WrapCrossAlignment.center,
                                              spacing: 8,
                                              runSpacing: 4,
                                              children: [
                                                Text(
                                                  orgName,
                                                  style: TextStyle(
                                                    fontSize: 15,
                                                    fontWeight: FontWeight.bold,
                                                    color: theme.colorScheme.onSurface,
                                                  ),
                                                  maxLines: 1,
                                                  overflow: TextOverflow.ellipsis,
                                                ),
                                                if (code.isNotEmpty)
                                                  Container(
                                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                                    decoration: BoxDecoration(
                                                      color: isDark ? Colors.white12 : Colors.grey.shade100,
                                                      borderRadius: BorderRadius.circular(4),
                                                      border: Border.all(color: isDark ? Colors.white24 : Colors.grey.shade300),
                                                    ),
                                                    child: Text(
                                                      code,
                                                      style: TextStyle(
                                                        fontSize: 10.5,
                                                        fontWeight: FontWeight.bold,
                                                        color: isDark ? Colors.grey.shade200 : Colors.grey.shade800,
                                                      ),
                                                    ),
                                                  ),
                                              ],
                                            ),
                                            const SizedBox(height: 5),
                                            Wrap(
                                              spacing: 10,
                                              runSpacing: 4,
                                              children: [
                                                if (founder.isNotEmpty)
                                                  Row(
                                                    mainAxisSize: MainAxisSize.min,
                                                    children: [
                                                      Icon(Icons.person_outline, size: 13, color: isDark ? Colors.grey.shade400 : Colors.grey.shade500),
                                                      const SizedBox(width: 3),
                                                      Text(
                                                        founder,
                                                        style: TextStyle(fontSize: 11.5, color: isDark ? Colors.grey.shade300 : Colors.grey.shade600),
                                                      ),
                                                    ],
                                                  ),
                                                Container(
                                                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                                  decoration: BoxDecoration(
                                                    color: isDark ? Colors.teal.withValues(alpha: 0.22) : Colors.teal.shade50,
                                                    borderRadius: BorderRadius.circular(10),
                                                  ),
                                                  child: Row(
                                                    mainAxisSize: MainAxisSize.min,
                                                    children: [
                                                      Icon(Icons.business_center_outlined, size: 12, color: isDark ? Colors.tealAccent.shade200 : Colors.teal.shade800),
                                                      const SizedBox(width: 4),
                                                      Text(
                                                        '${comps.length} ${comps.length == 1 ? "Company" : "Companies"}',
                                                        style: TextStyle(
                                                          fontSize: 11,
                                                          color: isDark ? Colors.tealAccent.shade100 : Colors.teal.shade900,
                                                          fontWeight: FontWeight.bold,
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ],
                                        ),
                                      ),
                                      IconButton(
                                        tooltip: 'Edit Organization',
                                        icon: const Icon(Icons.edit_outlined, size: 20, color: Colors.blueGrey),
                                        onPressed: () {
                                          OrganizationManagementScreen.showCreateEditDialog(
                                            context,
                                            org: org,
                                            onSaved: _loadData,
                                          );
                                        },
                                      ),
                                      const Icon(Icons.arrow_forward_ios, size: 14, color: Colors.grey),
                                    ],
                                  ),
                                ),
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

// ══════════════════════════════════════════════════════════════════════════════
// 2. DEDICATED COMPANIES LIST FOR SPECIFIC ORGANIZATION
// ══════════════════════════════════════════════════════════════════════════════

class SuperAdminOrgCompaniesPage extends StatefulWidget {
  final Map<String, dynamic> org;
  final List<Map<String, dynamic>>? allCompanies;

  const SuperAdminOrgCompaniesPage({
    super.key,
    required this.org,
    this.allCompanies,
  });

  @override
  State<SuperAdminOrgCompaniesPage> createState() => _SuperAdminOrgCompaniesPageState();
}

class _SuperAdminOrgCompaniesPageState extends State<SuperAdminOrgCompaniesPage> {
  final ApiService _api = ApiService();
  bool _isLoading = true;
  List<Map<String, dynamic>> _companies = [];
  String _searchQuery = '';

  int get _orgId {
    final raw = widget.org['id'] ?? widget.org['organisation_id'] ?? widget.org['organization_id'];
    return raw is int ? raw : int.tryParse(raw?.toString() ?? '0') ?? 0;
  }

  String get _orgName {
    return (widget.org['name'] ?? widget.org['org_name'] ?? 'Organization').toString();
  }

  String get _orgCode {
    return (widget.org['code'] ?? '').toString();
  }

  @override
  void initState() {
    super.initState();
    final cp = Provider.of<CompanyProvider>(context, listen: false);
    if (!cp.hasSuperAdminAuthority) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          Navigator.pushAndRemoveUntil(
            context,
            MaterialPageRoute(
              builder: (_) => cp.currentCompanyId != null
                  ? const DashboardScreen()
                  : const CompanySelectScreen(isFirstLogin: true),
            ),
            (route) => false,
          );
        }
      });
      _isLoading = false;
      return;
    }
    if (widget.allCompanies != null && widget.allCompanies!.isNotEmpty) {
      _companies = widget.allCompanies!.where((c) {
        final rawOid = c['organization_id'] ?? c['organisation_id'];
        final oid = rawOid is int ? rawOid : int.tryParse(rawOid?.toString() ?? '');
        return oid == _orgId;
      }).toList();
      _isLoading = false;
    } else {
      _loadCompanies();
    }
  }

  Future<void> _loadCompanies() async {
    setState(() => _isLoading = true);
    try {
      final list = await _api.fetchCompaniesForOrg(_orgId);
      if (mounted) {
        setState(() {
          _companies = list;
          _isLoading = false;
        });
      }
    } catch (e) {
      debugPrint('[SuperAdminOrgCompaniesPage] Error loading companies: $e');
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _actAsOrgAdminOrgWide() async {
    final companyProvider = Provider.of<CompanyProvider>(context, listen: false);
    if (!companyProvider.hasSuperAdminAuthority) return;
    await companyProvider.actAsOrgAdmin(_api, orgId: _orgId, orgName: _orgName);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Acting as Org Admin for "$_orgName" (Org-Wide)'),
          backgroundColor: Colors.teal.shade700,
          behavior: SnackBarBehavior.floating,
        ),
      );
      Navigator.pushAndRemoveUntil(
        context,
        MaterialPageRoute(builder: (_) => const DashboardScreen()),
        (route) => false,
      );
    }
  }

  Future<void> _actAsOrgAdminInCompany(Map<String, dynamic> company) async {
    final companyProvider = Provider.of<CompanyProvider>(context, listen: false);
    if (!companyProvider.hasSuperAdminAuthority) return;
    final companyName = (company['name'] ?? 'Company').toString();
    await companyProvider.actAsOrgAdmin(
      _api,
      orgId: _orgId,
      orgName: _orgName,
      company: company,
    );
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Acting as Org Admin in "$companyName" ($_orgName)'),
          backgroundColor: Colors.teal.shade700,
          behavior: SnackBarBehavior.floating,
        ),
      );
      Navigator.pushAndRemoveUntil(
        context,
        MaterialPageRoute(builder: (_) => const DashboardScreen()),
        (route) => false,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final cp = Provider.of<CompanyProvider>(context);
    if (!cp.hasSuperAdminAuthority) {
      return const Scaffold(
        body: Center(child: Text('System-Level Super Admin access required.')),
      );
    }
    final filtered = _companies.where((c) {
      if (_searchQuery.trim().isEmpty) return true;
      final q = _searchQuery.toLowerCase();
      final name = (c['name'] ?? '').toString().toLowerCase();
      final code = (c['code'] ?? '').toString().toLowerCase();
      return name.contains(q) || code.contains(q);
    }).toList();

    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        elevation: 0,
        backgroundColor: isDark ? (theme.appBarTheme.backgroundColor ?? const Color(0xFF0F172A)) : const Color(0xFF1E293B),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.white),
          tooltip: 'Back to Organizations',
          onPressed: () => Navigator.pop(context),
        ),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _orgName,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white),
              overflow: TextOverflow.ellipsis,
            ),
            const Text(
              'Organization Companies',
              style: TextStyle(fontSize: 11, color: Colors.white70),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Add Company',
            icon: const Icon(Icons.add_business, color: Colors.tealAccent),
            onPressed: () {
              CompanySelectScreen.showAddCompanyDialog(
                context,
                defaultOrgId: _orgId,
                onCompanyAdded: _loadCompanies,
              );
            },
          ),
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh, color: Colors.white70),
            onPressed: _loadCompanies,
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _loadCompanies,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            // Org Scope Banner & Org-Wide Action
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [Colors.teal.shade700, Colors.teal.shade900],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(14),
                boxShadow: [
                  BoxShadow(
                    color: Colors.teal.withValues(alpha: 0.2),
                    blurRadius: 10,
                    offset: const Offset(0, 3),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.15),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(Icons.admin_panel_settings, color: Colors.white, size: 24),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              crossAxisAlignment: WrapCrossAlignment.center,
                              spacing: 8,
                              children: [
                                Text(
                                  _orgName,
                                  style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
                                  overflow: TextOverflow.ellipsis,
                                ),
                                if (_orgCode.isNotEmpty)
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: Colors.white.withValues(alpha: 0.2),
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: Text(
                                      _orgCode,
                                      style: const TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.bold),
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 2),
                            const Text(
                              'Act as Org Admin across the entire organization:',
                              style: TextStyle(color: Colors.white70, fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  if (Provider.of<CompanyProvider>(context).hasSuperAdminAuthority)
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: Colors.teal.shade900,
                        elevation: 1,
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                      onPressed: _actAsOrgAdminOrgWide,
                      icon: const Icon(Icons.public, size: 16),
                      label: const Text(
                        'Work Org-Wide as Org Admin',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 18),

            // Companies header & Add button
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    'Companies in $_orgName (${_companies.length})',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: theme.colorScheme.onSurface),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                TextButton.icon(
                  onPressed: () {
                    CompanySelectScreen.showAddCompanyDialog(
                      context,
                      defaultOrgId: _orgId,
                      onCompanyAdded: _loadCompanies,
                    );
                  },
                  icon: const Icon(Icons.add_business, size: 16),
                  label: const Text('Add Company', style: TextStyle(fontSize: 12)),
                ),
              ],
            ),
            const SizedBox(height: 10),

            // Search filter
            TextField(
              decoration: InputDecoration(
                hintText: 'Search companies in $_orgName...',
                hintStyle: TextStyle(fontSize: 13, color: Colors.grey.shade400),
                prefixIcon: const Icon(Icons.search, size: 20),
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                filled: true,
                fillColor: isDark ? theme.colorScheme.surface : Colors.white,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide(color: isDark ? Colors.white24 : Colors.grey.shade300),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide(color: isDark ? Colors.white12 : Colors.grey.shade200),
                ),
              ),
              onChanged: (val) => setState(() => _searchQuery = val),
            ),
            const SizedBox(height: 14),

            if (_isLoading)
              const Center(child: Padding(padding: EdgeInsets.all(32), child: CircularProgressIndicator()))
            else if (filtered.isEmpty)
              Container(
                padding: const EdgeInsets.all(32),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: theme.colorScheme.surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: isDark ? Colors.white12 : Colors.grey.shade200),
                ),
                child: Column(
                  children: [
                    Icon(Icons.business_center_outlined, size: 48, color: Colors.grey.shade400),
                    const SizedBox(height: 12),
                    Text(
                      _searchQuery.isEmpty ? 'No companies created in $_orgName yet.' : 'No matching companies found.',
                      style: TextStyle(fontSize: 14, color: Colors.grey.shade600),
                    ),
                    const SizedBox(height: 16),
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(backgroundColor: Colors.teal, foregroundColor: Colors.white),
                      onPressed: () {
                        CompanySelectScreen.showAddCompanyDialog(
                          context,
                          defaultOrgId: _orgId,
                          onCompanyAdded: _loadCompanies,
                        );
                      },
                      icon: const Icon(Icons.add_business),
                      label: const Text('Add Company'),
                    ),
                  ],
                ),
              )
            else
              ListView.separated(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: filtered.length,
                separatorBuilder: (_, __) => const SizedBox(height: 10),
                itemBuilder: (context, idx) {
                  final company = filtered[idx];
                  final compName = (company['name'] ?? 'Company').toString();
                  final compCode = (company['code'] ?? '').toString();
                  final status = (company['status'] ?? 'Active').toString();
                  final isActive = status == 'Active' || company['is_active'] == 1;
                  final dbName = (company['db_name'] ?? company['database_name'] ?? '').toString();
                  final isIsolated = dbName.isNotEmpty && dbName != 'default';

                  return Card(
                    elevation: 1,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: BorderSide(color: isDark ? Colors.white12 : Colors.grey.shade200),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: LayoutBuilder(
                        builder: (context, box) {
                          final isCompact = box.maxWidth < 440;

                          final infoSection = Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.all(8),
                                decoration: BoxDecoration(
                                  color: isDark
                                      ? (isActive ? Colors.teal.withValues(alpha: 0.22) : Colors.red.withValues(alpha: 0.22))
                                      : (isActive ? Colors.teal.shade50 : Colors.red.shade50),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Icon(
                                  Icons.business,
                                  color: isDark
                                      ? (isActive ? Colors.tealAccent.shade200 : Colors.red.shade300)
                                      : (isActive ? Colors.teal : Colors.red),
                                  size: 22,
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
                                      children: [
                                        Text(
                                          compName,
                                          style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.bold, color: theme.colorScheme.onSurface),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                        if (compCode.isNotEmpty)
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                                            decoration: BoxDecoration(
                                              color: isDark ? Colors.white12 : Colors.grey.shade200,
                                              borderRadius: BorderRadius.circular(4),
                                            ),
                                            child: Text(
                                              compCode,
                                              style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: isDark ? Colors.grey.shade200 : Colors.grey.shade800),
                                            ),
                                          ),
                                      ],
                                    ),
                                    const SizedBox(height: 4),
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
                                            style: TextStyle(fontSize: 10, color: isIsolated ? Colors.blue.shade800 : Colors.teal.shade800, fontWeight: FontWeight.w600),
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
                                            style: TextStyle(fontSize: 10, color: isActive ? Colors.green.shade800 : Colors.red.shade800, fontWeight: FontWeight.w600),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          );

                          final actionBtn = ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.teal.shade800,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                            ),
                            onPressed: () => _actAsOrgAdminInCompany(company),
                            icon: const Icon(Icons.login, size: 15),
                            label: const Text('Open Company', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                          );

                          if (isCompact) {
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                infoSection,
                                const SizedBox(height: 10),
                                actionBtn,
                              ],
                            );
                          }

                          return Row(
                            children: [
                              Expanded(child: infoSection),
                              const SizedBox(width: 10),
                              actionBtn,
                            ],
                          );
                        },
                      ),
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

// ══════════════════════════════════════════════════════════════════════════════
// 3. DEDICATED ALL COMPANIES PAGE
// ══════════════════════════════════════════════════════════════════════════════

class SuperAdminCompaniesPage extends StatefulWidget {
  final List<Map<String, dynamic>>? initialCompanies;
  final List<Map<String, dynamic>>? initialOrganisations;

  const SuperAdminCompaniesPage({
    super.key,
    this.initialCompanies,
    this.initialOrganisations,
  });

  @override
  State<SuperAdminCompaniesPage> createState() => _SuperAdminCompaniesPageState();
}

class _SuperAdminCompaniesPageState extends State<SuperAdminCompaniesPage> {
  final ApiService _api = ApiService();
  bool _isLoading = true;
  String? _error;
  List<Map<String, dynamic>> _allCompanies = [];
  List<Map<String, dynamic>> _organisations = [];
  int? _filterOrgId;
  String _searchQuery = '';

  @override
  void initState() {
    super.initState();
    final cp = Provider.of<CompanyProvider>(context, listen: false);
    if (!cp.hasSuperAdminAuthority) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          Navigator.pushAndRemoveUntil(
            context,
            MaterialPageRoute(
              builder: (_) => cp.currentCompanyId != null
                  ? const DashboardScreen()
                  : const CompanySelectScreen(isFirstLogin: true),
            ),
            (route) => false,
          );
        }
      });
      _isLoading = false;
      return;
    }
    if (widget.initialCompanies != null && widget.initialCompanies!.isNotEmpty) {
      _allCompanies = List<Map<String, dynamic>>.from(widget.initialCompanies!);
      _organisations = List<Map<String, dynamic>>.from(widget.initialOrganisations ?? []);
      _isLoading = false;
    } else {
      _loadData();
    }
  }

  Future<void> _loadData() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final compList = await _api.fetchCompanies();
      final orgList = await _api.fetchOrganisations();
      if (mounted) {
        setState(() {
          _allCompanies = compList;
          _organisations = orgList;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = 'Failed to load companies: $e';
          _isLoading = false;
        });
      }
    }
  }

  String _getOrgName(int? orgId) {
    if (orgId == null) return 'Global';
    final match = _organisations.firstWhere(
      (o) => (o['id'] == orgId || o['organization_id'] == orgId),
      orElse: () => {},
    );
    return (match['name'] ?? match['org_name'] ?? 'Org $orgId').toString();
  }

  Future<void> _openCompany(Map<String, dynamic> company) async {
    final companyProvider = Provider.of<CompanyProvider>(context, listen: false);
    if (!companyProvider.hasSuperAdminAuthority) return;
    final rawOid = company['organization_id'] ?? company['organisation_id'];
    final orgId = rawOid is int ? rawOid : (int.tryParse(rawOid?.toString() ?? '1') ?? 1);
    final orgName = _getOrgName(orgId);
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
      Navigator.pushAndRemoveUntil(
        context,
        MaterialPageRoute(builder: (_) => const DashboardScreen()),
        (route) => false,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final cp = Provider.of<CompanyProvider>(context);
    if (!cp.hasSuperAdminAuthority) {
      return const Scaffold(
        body: Center(child: Text('System-Level Super Admin access required.')),
      );
    }
    final filtered = _allCompanies.where((c) {
      final rawOid = c['organization_id'] ?? c['organisation_id'];
      final oid = rawOid is int ? rawOid : int.tryParse(rawOid?.toString() ?? '');
      if (_filterOrgId != null && oid != _filterOrgId) {
        return false;
      }
      if (_searchQuery.trim().isEmpty) return true;
      final q = _searchQuery.toLowerCase();
      final name = (c['name'] ?? '').toString().toLowerCase();
      final code = (c['code'] ?? '').toString().toLowerCase();
      final orgName = _getOrgName(oid).toLowerCase();
      return name.contains(q) || code.contains(q) || orgName.contains(q);
    }).toList();

    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        elevation: 0,
        backgroundColor: isDark ? (theme.appBarTheme.backgroundColor ?? const Color(0xFF0F172A)) : const Color(0xFF1E293B),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.white),
          tooltip: 'Back to Command Center',
          onPressed: () => Navigator.pop(context),
        ),
        title: const Text(
          'Companies',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: Colors.white),
        ),
        actions: [
          IconButton(
            tooltip: 'Add Company',
            icon: const Icon(Icons.add_business, color: Colors.tealAccent),
            onPressed: () {
              CompanySelectScreen.showAddCompanyDialog(
                context,
                defaultOrgId: _filterOrgId,
                onCompanyAdded: _loadData,
              );
            },
          ),
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh, color: Colors.white70),
            onPressed: _loadData,
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24.0),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.warning_amber_rounded, size: 48, color: Colors.amber),
                        const SizedBox(height: 12),
                        Text(_error!, textAlign: TextAlign.center),
                        const SizedBox(height: 16),
                        ElevatedButton.icon(onPressed: _loadData, icon: const Icon(Icons.refresh), label: const Text('Retry')),
                      ],
                    ),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: _loadData,
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      // Header Summary
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            colors: [Color(0xFF0F172A), Color(0xFF115E59)],
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                          ),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: Colors.teal.shade400.withValues(alpha: 0.25),
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(Icons.business, color: Colors.tealAccent, size: 28),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '${_allCompanies.length} Companies Across All Organizations',
                                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16),
                                  ),
                                  const SizedBox(height: 3),
                                  const Text(
                                    'Tap "Open Company" on any entity to act as Org Admin for that company.',
                                    style: TextStyle(color: Colors.white70, fontSize: 12),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),

                      // Search
                      TextField(
                        decoration: InputDecoration(
                          hintText: 'Search by company name, code, or organization...',
                          hintStyle: TextStyle(fontSize: 13, color: Colors.grey.shade400),
                          prefixIcon: const Icon(Icons.search, size: 20),
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                          filled: true,
                          fillColor: isDark ? theme.colorScheme.surface : Colors.white,
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: isDark ? Colors.white24 : Colors.grey.shade300)),
                          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: isDark ? Colors.white12 : Colors.grey.shade200)),
                        ),
                        onChanged: (val) => setState(() => _searchQuery = val),
                      ),
                      const SizedBox(height: 12),

                      // Filter chips by organization
                      if (_organisations.isNotEmpty) ...[
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: ChoiceChip(
                                  label: Text('All Orgs (${_allCompanies.length})'),
                                  selected: _filterOrgId == null,
                                  onSelected: (_) => setState(() => _filterOrgId = null),
                                ),
                              ),
                              ..._organisations.map((org) {
                                final oid = org['id'] is int ? org['id'] as int : int.tryParse(org['id']?.toString() ?? '0') ?? 0;
                                final oname = (org['name'] ?? org['org_name'] ?? 'Org').toString();
                                final count = _allCompanies.where((c) {
                                  final raw = c['organization_id'] ?? c['organisation_id'];
                                  final cid = raw is int ? raw : int.tryParse(raw?.toString() ?? '');
                                  return cid == oid;
                                }).length;

                                return Padding(
                                  padding: const EdgeInsets.only(right: 6),
                                  child: ChoiceChip(
                                    label: Text('$oname ($count)'),
                                    selected: _filterOrgId == oid,
                                    onSelected: (sel) => setState(() => _filterOrgId = sel ? oid : null),
                                  ),
                                );
                              }),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),
                      ],

                      if (filtered.isEmpty)
                        Container(
                          padding: const EdgeInsets.all(32),
                          alignment: Alignment.center,
                          child: Column(
                            children: [
                              Icon(Icons.business_outlined, size: 48, color: Colors.grey.shade400),
                              const SizedBox(height: 12),
                              Text(
                                _searchQuery.isEmpty ? 'No companies found.' : 'No matching companies found.',
                                style: TextStyle(fontSize: 14, color: Colors.grey.shade600),
                              ),
                              const SizedBox(height: 16),
                              ElevatedButton.icon(
                                style: ElevatedButton.styleFrom(backgroundColor: Colors.teal, foregroundColor: Colors.white),
                                onPressed: () {
                                  CompanySelectScreen.showAddCompanyDialog(context, defaultOrgId: _filterOrgId, onCompanyAdded: _loadData);
                                },
                                icon: const Icon(Icons.add_business),
                                label: const Text('Add Company'),
                              ),
                            ],
                          ),
                        )
                      else
                        ListView.separated(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          itemCount: filtered.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 10),
                          itemBuilder: (context, idx) {
                            final comp = filtered[idx];
                            final compName = (comp['name'] ?? 'Company').toString();
                            final compCode = (comp['code'] ?? '').toString();
                            final rawOid = comp['organization_id'] ?? comp['organisation_id'];
                            final oid = rawOid is int ? rawOid : int.tryParse(rawOid?.toString() ?? '');
                            final orgName = _getOrgName(oid);
                            final status = (comp['status'] ?? 'Active').toString();
                            final isActive = status == 'Active' || comp['is_active'] == 1;
                            final dbName = (comp['db_name'] ?? comp['database_name'] ?? '').toString();
                            final isIsolated = dbName.isNotEmpty && dbName != 'default';

                            return Card(
                              elevation: 1,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                                side: BorderSide(color: isDark ? Colors.white12 : Colors.grey.shade200),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.all(14),
                                child: LayoutBuilder(
                                  builder: (context, box) {
                                    final isCompact = box.maxWidth < 440;

                                    final details = Row(
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.all(8),
                                          decoration: BoxDecoration(
                                            color: isDark
                                                ? (isActive ? Colors.teal.withValues(alpha: 0.22) : Colors.red.withValues(alpha: 0.22))
                                                : (isActive ? Colors.teal.shade50 : Colors.red.shade50),
                                            borderRadius: BorderRadius.circular(8),
                                          ),
                                          child: Icon(
                                            Icons.business,
                                            color: isDark
                                                ? (isActive ? Colors.tealAccent.shade200 : Colors.red.shade300)
                                                : (isActive ? Colors.teal : Colors.red),
                                            size: 22,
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
                                                children: [
                                                  Text(
                                                    compName,
                                                    style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.bold, color: theme.colorScheme.onSurface),
                                                    maxLines: 1,
                                                    overflow: TextOverflow.ellipsis,
                                                  ),
                                                  if (compCode.isNotEmpty)
                                                    Container(
                                                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                                                      decoration: BoxDecoration(
                                                        color: isDark ? Colors.white12 : Colors.grey.shade200,
                                                        borderRadius: BorderRadius.circular(4),
                                                      ),
                                                      child: Text(
                                                        compCode,
                                                        style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: isDark ? Colors.grey.shade200 : Colors.grey.shade800),
                                                      ),
                                                    ),
                                                ],
                                              ),
                                              const SizedBox(height: 4),
                                              Wrap(
                                                spacing: 6,
                                                runSpacing: 4,
                                                children: [
                                                  Container(
                                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                                    decoration: BoxDecoration(
                                                      color: Colors.indigo.shade50,
                                                      borderRadius: BorderRadius.circular(4),
                                                    ),
                                                    child: Text(
                                                      'Org: $orgName',
                                                      style: TextStyle(fontSize: 10.5, color: Colors.indigo.shade800, fontWeight: FontWeight.w600),
                                                    ),
                                                  ),
                                                  Container(
                                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                                    decoration: BoxDecoration(
                                                      color: isIsolated ? Colors.blue.shade50 : Colors.teal.shade50,
                                                      borderRadius: BorderRadius.circular(4),
                                                    ),
                                                    child: Text(
                                                      isIsolated ? 'Dedicated DB' : 'Shared DB',
                                                      style: TextStyle(fontSize: 10, color: isIsolated ? Colors.blue.shade800 : Colors.teal.shade800, fontWeight: FontWeight.w600),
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
                                                      style: TextStyle(fontSize: 10, color: isActive ? Colors.green.shade800 : Colors.red.shade800, fontWeight: FontWeight.w600),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    );

                                    final openBtn = ElevatedButton.icon(
                                      style: ElevatedButton.styleFrom(
                                        backgroundColor: Colors.teal.shade800,
                                        foregroundColor: Colors.white,
                                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                      ),
                                      onPressed: () => _openCompany(comp),
                                      icon: const Icon(Icons.login, size: 15),
                                      label: const Text('Open Company', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                                    );

                                    if (isCompact) {
                                      return Column(
                                        crossAxisAlignment: CrossAxisAlignment.stretch,
                                        children: [
                                          details,
                                          const SizedBox(height: 10),
                                          openBtn,
                                        ],
                                      );
                                    }

                                    return Row(
                                      children: [
                                        Expanded(child: details),
                                        const SizedBox(width: 10),
                                        openBtn,
                                      ],
                                    );
                                  },
                                ),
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

