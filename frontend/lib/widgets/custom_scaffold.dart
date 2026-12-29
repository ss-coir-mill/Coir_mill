import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import '../services/api_service.dart';
import '../services/format_service.dart';
import '../services/app_update_service.dart';
import '../services/inapp_notification_service.dart';
import '../services/sync_service.dart';
import 'app_update_dialog.dart';
import 'styled_tab_bar.dart';
import '../providers/company_provider.dart';
import '../screens/dashboard_screen.dart';
import '../screens/organization_dashboard_screen.dart';
import '../screens/notifications_center_screen.dart';
import '../screens/config_screen.dart';
import '../screens/login_screen.dart';
import '../screens/company_select_screen.dart';
import '../screens/admin/organization_management_screen.dart';
import '../screens/admin/company_management_screen.dart';
import '../screens/admin/role_management_screen.dart';
import '../screens/admin/super_admin_landing_screen.dart';
import '../screens/assets/universal_asset_home_screen.dart';
import '../screens/about_trakly_screen.dart';

Future<void> _navigateToSuperAdminCommandCenter(BuildContext navContext) async {
  final company = Provider.of<CompanyProvider>(navContext, listen: false);
  final apiService = Provider.of<ApiService>(navContext, listen: false);
  await company.clearActiveContext(apiService);
  if (navContext.mounted) {
    Navigator.pushAndRemoveUntil(
      navContext,
      MaterialPageRoute(builder: (_) => const SuperAdminLandingScreen()),
      (route) => false,
    );
  }
}

Future<void> _navigateToGlobalHome(BuildContext navContext) async {
  final company = Provider.of<CompanyProvider>(navContext, listen: false);
  final apiService = Provider.of<ApiService>(navContext, listen: false);
  await company.clearActiveContext(apiService);
  if (navContext.mounted) {
    Navigator.pushAndRemoveUntil(
      navContext,
      MaterialPageRoute(builder: (_) => const DashboardScreen()),
      (route) => false,
    );
  }
}

class CustomScaffold extends StatefulWidget {
  final Widget body;
  final String title;
  final List<Widget>? actions;
  final PreferredSizeWidget? bottom;
  final VoidCallback? onRefresh;
  final String? requiredModule;
  final String? requiredAction;

  const CustomScaffold({
    super.key,
    required this.body,
    required this.title,
    this.actions,
    this.bottom,
    this.onRefresh,
    this.requiredModule,
    this.requiredAction,
  });

  @override
  State<CustomScaffold> createState() => _CustomScaffoldState();
}

class _CustomScaffoldState extends State<CustomScaffold> {
  VoidCallback? _dataChangeListener;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final api = Provider.of<ApiService>(context, listen: false);
      Provider.of<CompanyProvider>(
        context,
        listen: false,
      ).fetchCompanyInfo(api);
      api.loadAppConfigurationsCache();
      final cid = Provider.of<CompanyProvider>(context, listen: false).currentCompanyId;
      InAppNotificationFeed.instance.retainPolling(companyId: cid);
    });

    // Auto-refresh screen when new cloud data is downloaded
    _dataChangeListener = () {
      if (mounted) {
        if (widget.onRefresh != null) {
          widget.onRefresh!();
        }
        setState(() {});
      }
    };
    SyncService.dataChangeNotifier.addListener(_dataChangeListener!);
  }

  @override
  void dispose() {
    InAppNotificationFeed.instance.releasePolling();
    if (_dataChangeListener != null) {
      SyncService.dataChangeNotifier.removeListener(_dataChangeListener!);
    }
    super.dispose();
  }

  void _logout(BuildContext context) async {
    final apiService = Provider.of<ApiService>(context, listen: false);
    final companyProvider = Provider.of<CompanyProvider>(context, listen: false);
    await apiService.logout();
    companyProvider.clear();
    if (context.mounted) {
      Navigator.pushAndRemoveUntil(
        context,
        MaterialPageRoute(builder: (context) => const LoginScreen()),
        (route) => false,
      );
    }
  }

  bool _hasAccessToCurrentScreen(CompanyProvider company) {
    if (widget.title == 'Dashboard') return true;
    if (company.isSuperAdmin || company.hasSuperAdminAuthority) return true;

    if (widget.requiredModule != null) {
      final act = widget.requiredAction ?? 'read';
      return company.hasPermission(widget.requiredModule!, act) ||
          company.hasModuleAccess(widget.requiredModule!);
    }

    switch (widget.title) {
      case 'Inventory Status':
        return company.hasPermission('inventory', 'read') ||
            company.hasModuleAccess('inventory');
      case 'Billing & Operations':
        return company.hasPermission('sales', 'read') ||
            company.hasPermission('billing', 'read') ||
            company.hasPermission('purchases', 'read') ||
            company.hasPermission('production', 'read') ||
            company.hasPermission('inventory', 'read') ||
            company.hasModuleAccess('sales') ||
            company.hasModuleAccess('purchases') ||
            company.hasModuleAccess('production');
      case 'HR & Payroll':
      case 'HR & Employees':
        return company.hasPermission('hr', 'read') ||
            company.hasModuleAccess('hr');
      case 'Asset Management':
      case 'Universal Assets':
        return company.hasPermission('assets', 'read') ||
            company.hasPermission('universal_assets', 'read') ||
            company.hasModuleAccess('assets') ||
            company.hasModuleAccess('universal_assets');
      case 'Daily Ledger':
        return company.hasPermission('ledger', 'read') ||
            company.hasModuleAccess('ledger');
      case 'Settings & Configuration':
      case 'Settings & Config':
        return company.canAccessSettings;
      case 'Organisation Management':
        return company.hasPermission('organisation', 'manage') ||
            company.hasPermission('organisation', 'read');
      case 'Company Management':
        return company.hasPermission('company', 'manage') ||
            company.hasPermission('company', 'read');
      case 'Roles':
      case 'Role & Permission':
      case 'Role Permissions Matrix':
        return company.hasPermission('roles', 'read') ||
            company.hasPermission('settings.roles', 'view') ||
            company.hasPermission('settings.roles', 'manage') ||
            company.hasPermission('users', 'manage');
      case 'User Management':
      case 'User Role Assignment':
        return company.hasPermission('users', 'manage') ||
            company.hasPermission('users', 'read');
      case 'Audit Logs':
        return company.hasPermission('company', 'manage') ||
            company.hasPermission('organisation', 'manage');
      default:
        return true;
    }
  }

  Widget _buildAccessDeniedView(BuildContext context, CompanyProvider company) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32.0, vertical: 24.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: theme.brightness == Brightness.dark
                    ? Colors.red.withValues(alpha: 0.18)
                    : Colors.red.shade50,
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.shield_outlined,
                size: 64,
                color: theme.brightness == Brightness.dark
                    ? Colors.red.shade300
                    : Colors.red.shade700,
              ),
            ),
            const SizedBox(height: 24),
            Text(
              "Access Restricted",
              style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.bold,
                color: theme.colorScheme.onSurface,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 12),
            Text(
              "Your active role '${company.currentRole ?? "User"}' does not have sufficient permissions to access ${widget.title} in ${company.companyName}.",
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.brightness == Brightness.dark
                    ? Colors.grey.shade300
                    : Colors.grey.shade600,
                height: 1.5,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 32),
            ElevatedButton.icon(
              onPressed: () {
                Navigator.pushAndRemoveUntil(
                  context,
                  MaterialPageRoute(builder: (_) => const DashboardScreen()),
                  (route) => false,
                );
              },
              icon: const Icon(Icons.dashboard),
              label: const Text("Return to Dashboard"),
              style: ElevatedButton.styleFrom(
                backgroundColor: theme.colorScheme.primary,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 12,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCompanyLogoAvatar(
    BuildContext context, {
    required ImageProvider? logoImage,
    required String? logoKey,
    double size = 34.0,
    bool isDrawer = false,
  }) {
    final bool hasCompany = Provider.of<CompanyProvider>(context, listen: false).currentCompanyId != null;
    final bool isDark = Theme.of(context).brightness == Brightness.dark;
    final Color bg = isDark
        ? Colors.white.withValues(alpha: 0.92)
        : (isDrawer ? Colors.white : Colors.white.withValues(alpha: 0.18));

    Widget fallbackWidget() {
      if (isDrawer && !hasCompany) {
        return Image.asset(
          'assets/images/trakly_icon.png',
          width: size,
          height: size,
          fit: BoxFit.cover,
        );
      }
      return Icon(
        Icons.business,
        size: size * 0.58,
        color: isDark || isDrawer ? Colors.teal.shade800 : Colors.white,
      );
    }

    return Container(
      key: Key(isDrawer ? 'drawer_company_logo' : 'navbar_company_logo'),
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: bg,
        border: Border.all(
          color: Colors.white.withValues(alpha: isDark ? 0.5 : 0.45),
          width: 1.2,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: logoImage != null
          ? Image(
              key: ValueKey('company_logo_img_${logoKey ?? 'none'}'),
              image: logoImage,
              width: size,
              height: size,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => Center(child: fallbackWidget()),
            )
          : Center(child: fallbackWidget()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final company = Provider.of<CompanyProvider>(context);
    final api = Provider.of<ApiService>(context, listen: false);
    final hasActiveCompany = company.currentCompanyId != null;
    final logoPath = hasActiveCompany ? company.getLogoUrl() : null;
    final logoImage = api.buildMediaImageProvider(logoPath);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final double screenWidth = MediaQuery.sizeOf(context).width;
    final double textScale = MediaQuery.textScalerOf(context).scale(1.0);
    final bool isCompactNav = screenWidth < 600;
    final String navCompanyName = hasActiveCompany &&
            company.companyName.trim().isNotEmpty &&
            company.companyName != 'Account Manager' &&
            company.companyName != 'Trakly'
        ? company.companyName.trim()
        : ((company.currentOrgName != null && company.currentOrgName!.trim().isNotEmpty)
            ? company.currentOrgName!.trim()
            : 'Trakly');
    final String logoCacheKey = '${company.currentCompanyId ?? 0}_${logoPath ?? ''}';

    final List<Widget> navUtilityWidgets = [
      ValueListenableBuilder<SyncStatus>(
        valueListenable: SyncService.syncStatus,
        builder: (context, status, _) {
          if (status == SyncStatus.syncing) {
            return Padding(
              padding: EdgeInsets.symmetric(horizontal: isCompactNav ? 6.0 : 10.0),
              child: Center(
                child: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    valueColor: AlwaysStoppedAnimation<Color>(Colors.tealAccent.shade200),
                  ),
                ),
              ),
            );
          }

          IconData icon;
          Color color;
          String tooltip;

          switch (status) {
            case SyncStatus.error:
              icon = Icons.sync_problem;
              color = Colors.amberAccent;
              tooltip = "Cloud sync issue. Tap to retry sync.";
              break;
            case SyncStatus.offline:
              icon = Icons.cloud_off;
              color = Colors.orangeAccent;
              tooltip = "Offline. Tap to connect.";
              break;
            case SyncStatus.success:
            case SyncStatus.idle:
            default:
              icon = Icons.cloud_done;
              color = Colors.tealAccent.shade200;
              tooltip = "Cloud database connected. Tap to test connection.";
              break;
          }

          return IconButton(
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.all(isCompactNav ? 4 : 8),
            constraints: isCompactNav
                ? const BoxConstraints.tightFor(width: 34, height: 34)
                : null,
            icon: Icon(icon, color: color, size: isCompactNav ? 20 : 22),
            tooltip: tooltip,
            onPressed: () async {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text("Connecting to Hostinger cloud database..."),
                  duration: Duration(seconds: 1),
                ),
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
              }
            },
          );
        },
      ),
      ...?widget.actions,
      if (company.hasSuperAdminAuthority) ...[
        _TopBarActionButton(
          icon: Icons.hub_outlined,
          tooltip: 'Super Admin Command Center',
          iconColor: Colors.teal.shade800,
          backgroundColor: Colors.teal.shade50,
          borderColor: Colors.teal.shade300,
          onPressed: () => _navigateToSuperAdminCommandCenter(context),
        ),
        _TopBarActionButton(
          icon: Icons.home,
          tooltip: 'Global Home (Return to Global Context)',
          iconColor: Colors.indigo.shade800,
          backgroundColor: Colors.indigo.shade50,
          borderColor: Colors.indigo.shade300,
          onPressed: () => _navigateToGlobalHome(context),
        ),
      ],
      if (company.canSwitchCompany || company.hasSuperAdminAuthority)
        _TopBarActionButton(
          icon: Icons.swap_horiz,
          tooltip: 'Switch Company',
          iconColor: Colors.teal.shade800,
          backgroundColor: Colors.teal.shade50,
          borderColor: Colors.teal.shade400,
          onPressed: () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (context) => const CompanySelectScreen(isFirstLogin: false),
              ),
            );
          },
        ),
      const _NotificationBellButton(),
      const _UserInfoButton(),
    ];

    return Scaffold(
      appBar: AppBar(
        leading: (widget.title == 'Dashboard' || !Navigator.canPop(context))
            ? null
            : const BackButton(),
        centerTitle: false,
        titleSpacing: isCompactNav ? 4.0 : 8.0,
        toolbarHeight: (kToolbarHeight * textScale.clamp(1.0, 1.18)).clamp(56.0, 68.0),
        title: Row(
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: isCompactNav ? screenWidth * 0.44 : screenWidth * 0.52,
              ),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: navUtilityWidgets,
                ),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Align(
                alignment: Alignment.centerRight,
                child: Container(
                  key: const Key('navbar_company_branding'),
                  padding: EdgeInsets.symmetric(
                    horizontal: isCompactNav ? 6 : 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: isDark ? 0.08 : 0.14),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.24),
                      width: 0.8,
                    ),
                  ),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerRight,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _buildCompanyLogoAvatar(
                          context,
                          logoImage: logoImage,
                          logoKey: logoCacheKey,
                          size: isCompactNav ? 28.0 : 34.0,
                        ),
                        SizedBox(width: isCompactNav ? 6.0 : 8.0),
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: isCompactNav ? 140.0 : 280.0,
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text(
                                navCompanyName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.right,
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: isCompactNav ? 13 : 15,
                                  height: 1.15,
                                ),
                              ),
                              Text(
                                widget.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.right,
                                style: TextStyle(
                                  fontSize: isCompactNav ? 10 : 11,
                                  fontWeight: FontWeight.w500,
                                  color: Colors.white.withValues(alpha: 0.90),
                                  height: 1.15,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
        bottom: widget.bottom == null
            ? null
            : (widget.bottom is AppStyledTabBar
                ? widget.bottom
                : PreferredSize(
                    preferredSize: widget.bottom!.preferredSize,
                    child: Material(
                      color: Color.alphaBlend(
                        Colors.black.withValues(
                          alpha: Theme.of(context).brightness == Brightness.dark ? 0.36 : 0.20,
                        ),
                        Theme.of(context).appBarTheme.backgroundColor ?? Theme.of(context).primaryColor,
                      ),
                      child: SizedBox(
                        width: double.infinity,
                        child: widget.bottom!,
                      ),
                    ),
                  )),
      ),
      drawer: Drawer(
        width: FormatService.instance.sidebarWidth.clamp(180.0, MediaQuery.of(context).size.width * 0.85),
        child: ListView(
          padding: EdgeInsets.zero,
          children: [
            DrawerHeader(
              decoration: BoxDecoration(color: Theme.of(context).primaryColor),
              child: Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _buildCompanyLogoAvatar(
                      context,
                      logoImage: logoImage,
                      logoKey: logoCacheKey,
                      size: 64,
                      isDrawer: true,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      (company.companyName == 'Account Manager' || company.companyName.trim().isEmpty)
                          ? 'Trakly'
                          : company.companyName,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 4),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.2),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        company.hasSuperAdminAuthority ? 'SuperAdmin' : (company.currentRole ?? "User"),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (company.hasSuperAdminAuthority) ...[
              _buildDrawerItem(
                icon: Icons.hub,
                label: "Super Admin Landing Page",
                color: Colors.amber.shade800,
                onTap: () {
                  Navigator.pop(context);
                  _navigateToSuperAdminCommandCenter(context);
                },
              ),
              _buildDrawerItem(
                icon: Icons.corporate_fare,
                label: "Manage Organizations",
                color: Colors.indigo.shade700,
                onTap: () {
                  Navigator.pop(context);
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) => const OrganizationManagementScreen(),
                    ),
                  );
                },
              ),
              _buildDrawerItem(
                icon: Icons.add_business,
                label: "Create Organization",
                color: Colors.teal.shade700,
                onTap: () {
                  Navigator.pop(context);
                  OrganizationManagementScreen.showCreateEditDialog(context);
                },
              ),
              _buildDrawerItem(
                icon: Icons.home,
                label: "Global Home",
                color: Colors.purple.shade700,
                onTap: () {
                  Navigator.pop(context);
                  _navigateToGlobalHome(context);
                },
              ),
            ],
            if (company.currentCompanyId != null || company.isOrgAdmin || company.hasSuperAdminAuthority)
              _buildDrawerItem(
                icon: Icons.dashboard_outlined,
                label: "Dashboard",
                color: Colors.teal.shade700,
                onTap: () => _navigate(
                  context,
                  company.currentCompanyId != null
                      ? const DashboardScreen()
                      : const OrganizationDashboardScreen(),
                ),
              ),
            if (company.isOrgAdmin || company.hasSuperAdminAuthority)
              _buildDrawerItem(
                icon: Icons.domain_verification_outlined,
                label: "Organization Dashboard",
                color: Colors.indigo.shade700,
                onTap: () => _navigate(context, const OrganizationDashboardScreen()),
              ),
            if (company.canSwitchCompany || company.hasSuperAdminAuthority)
              _buildDrawerItem(
                icon: Icons.swap_horiz,
                label: "Switch Company",
                color: Colors.teal,
                onTap: () {
                  Navigator.pop(context);
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) => const CompanySelectScreen(isFirstLogin: false),
                    ),
                  );
                },
              ),
            if (company.canAddCompany)
              _buildDrawerItem(
                icon: Icons.add_business,
                label: "Add New Company",
                color: Colors.teal.shade700,
                onTap: () {
                  Navigator.pop(context);
                  CompanySelectScreen.showAddCompanyDialog(context);
                },
              ),
            if (company.hasSuperAdminAuthority)
              _buildDrawerItem(
                icon: Icons.add_circle_outline,
                label: "Add Organisation",
                color: Colors.indigo.shade700,
                onTap: () {
                  _navigate(context, const OrganizationManagementScreen(openAddDialog: true));
                },
              ),
            if (company.isSuperAdmin || company.hasPermission('organisation', 'read') || company.hasPermission('organisation', 'manage'))
              _buildDrawerItem(
                icon: Icons.corporate_fare,
                label: "Organisation Management",
                color: Colors.indigo,
                onTap: () => _navigate(context, const OrganizationManagementScreen()),
              ),
            if (company.isSuperAdmin || company.hasPermission('company', 'manage') || company.hasPermission('company', 'read'))
              _buildDrawerItem(
                icon: Icons.domain,
                label: "Company Management",
                color: Colors.teal.shade800,
                onTap: () => _navigate(context, const CompanyManagementScreen()),
              ),
            if (company.isSuperAdmin ||
                company.hasPermission('roles', 'read') ||
                company.hasPermission('settings.roles', 'view') ||
                company.hasPermission('settings.roles', 'manage') ||
                company.hasPermission('users', 'manage'))
              _buildDrawerItem(
                icon: Icons.security,
                label: "Roles",
                color: Colors.blueGrey,
                onTap: () => _navigate(context, const RoleManagementScreen()),
              ),
            if (company.isSuperAdmin ||
                company.hasPermission('assets', 'read') ||
                company.hasPermission('universal_assets', 'read') ||
                company.hasModuleAccess('assets') ||
                company.hasModuleAccess('universal_assets'))
              _buildDrawerItem(
                icon: Icons.precision_manufacturing,
                label: "Asset Management",
                color: Colors.teal.shade700,
                onTap: () => _navigate(context, const UniversalAssetHomeScreen()),
              ),
            if (company.canAccessSettings)
              _buildDrawerItem(
                icon: Icons.settings,
                label: "Settings & Config",
                onTap: () => _navigate(context, const ConfigScreen()),
              ),
            _buildDrawerItem(
              icon: Icons.info_outline,
              label: "About Trakly",
              color: Colors.teal.shade700,
              onTap: () {
                Navigator.pop(context);
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const AboutTraklyScreen()),
                );
              },
            ),
            const Divider(),
            _buildDrawerItem(
              icon: Icons.logout,
              label: "Logout",
              onTap: () => _logout(context),
              color: Colors.red,
            ),
          ],
        ),
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          Container(
            color: Theme.of(context).scaffoldBackgroundColor,
          ),
          Image.asset(
            "assets/images/background.png",
            fit: BoxFit.cover,
            width: double.infinity,
            height: double.infinity,
            color: Theme.of(context).brightness == Brightness.dark
                ? Colors.black.withValues(alpha: 0.78)
                : Colors.white.withValues(alpha: 0.65),
            colorBlendMode: Theme.of(context).brightness == Brightness.dark
                ? BlendMode.darken
                : BlendMode.lighten,
            errorBuilder: (context, error, stackTrace) => const SizedBox.shrink(),
          ),
          _hasAccessToCurrentScreen(company)
              ? widget.body
              : _buildAccessDeniedView(context, company),
        ],
      ),
      bottomNavigationBar: Material(
        color: Theme.of(context).brightness == Brightness.dark
            ? Theme.of(context).appBarTheme.backgroundColor ?? const Color(0xFF0F172A)
            : Theme.of(context).primaryColor,
        child: SafeArea(
          top: false,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                InkWell(
                  onTap: () {
                    if (widget.title == 'Dashboard') return;
                    Navigator.pushAndRemoveUntil(
                      context,
                      MaterialPageRoute(
                        builder: (context) => const DashboardScreen(),
                      ),
                      (route) => false,
                    );
                  },
                  child: const Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 8,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.home, color: Colors.white, size: 22),
                        Text(
                          'Home',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                InkWell(
                  onTap: () async {
                    final api = Provider.of<ApiService>(context, listen: false);
                    await Provider.of<CompanyProvider>(
                      context,
                      listen: false,
                    ).fetchCompanyInfo(api);
                    try {
                      await api.loadAppConfigurationsCache();
                    } catch (_) {}

                    if (!mounted) return;
                    if (widget.onRefresh != null) {
                      widget.onRefresh!();
                    } else {
                      SyncService.notifyDataChanged();
                    }

                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Data refreshed!'),
                          duration: Duration(seconds: 1),
                        ),
                      );
                    }
                  },
                  child: const Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 8,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.refresh, color: Colors.white, size: 22),
                        Text(
                          'Refresh',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDrawerItem({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    Color? color,
  }) {
    return Builder(
      builder: (ctx) {
        final theme = Theme.of(ctx);
        final isDark = theme.brightness == Brightness.dark;
        Color? effectiveColor = color;
        if (isDark && color != null) {
          final hsl = HSLColor.fromColor(color);
          effectiveColor = hsl.lightness < 0.72
              ? hsl.withLightness(0.75).toColor()
              : color;
        }
        return ListTile(
          leading: Icon(icon, color: effectiveColor ?? theme.iconTheme.color),
          title: Text(
            label,
            style: TextStyle(color: effectiveColor ?? theme.colorScheme.onSurface),
          ),
          onTap: onTap,
        );
      },
    );
  }

  void _navigate(BuildContext context, Widget screen) {
    Navigator.pop(context); // Close the drawer
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(builder: (context) => screen),
    );
  }
}


// ─────────────────────────────────────────────────────────────────────────────
// User Info Button — shows logged-in user / org / company / role in AppBar
// ─────────────────────────────────────────────────────────────────────────────
class _NotificationBellButton extends StatelessWidget {
  const _NotificationBellButton();

  @override
  Widget build(BuildContext context) {
    final feed = InAppNotificationFeed.instance;
    return ListenableBuilder(
      listenable: feed,
      builder: (ctx, _) {
        final count = feed.unreadCount;
        return IconButton(
          key: const Key('navbar_notification_bell'),
          tooltip: count > 0 ? 'Notifications ($count unread)' : 'Notifications',
          visualDensity: VisualDensity.compact,
          padding: EdgeInsets.all(MediaQuery.sizeOf(context).width < 600 ? 4 : 8),
          constraints: MediaQuery.sizeOf(context).width < 600
              ? const BoxConstraints.tightFor(width: 34, height: 34)
              : null,
          onPressed: () {
            Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const NotificationsCenterScreen()),
            ).then((_) => feed.refreshUnreadCount(
                  companyId: Provider.of<CompanyProvider>(context, listen: false).currentCompanyId,
                ));
          },
          icon: Stack(
            clipBehavior: Clip.none,
            children: [
              const Icon(Icons.notifications_none, size: 22),
              if (count > 0)
                Positioned(
                  right: -6,
                  top: -5,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                    decoration: BoxDecoration(
                      color: Colors.red.shade600,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: Colors.white, width: 1),
                    ),
                    constraints: const BoxConstraints(minWidth: 16, minHeight: 15),
                    child: Text(
                      count > 99 ? '99+' : '$count',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 9.5,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _UserInfoButton extends StatefulWidget {
  const _UserInfoButton();

  @override
  State<_UserInfoButton> createState() => _UserInfoButtonState();
}

class _UserInfoButtonState extends State<_UserInfoButton> {
  String _username = '';

  @override
  void initState() {
    super.initState();
    _loadUsername();
  }

  Future<void> _loadUsername() async {
    final api = Provider.of<ApiService>(context, listen: false);
    final name = await api.getSavedUsername();
    if (mounted) setState(() => _username = name);
  }

  Future<void> _showPhotoOptionsDialog(
    BuildContext bottomSheetContext,
    void Function(bool loading) setLoading,
    CompanyProvider company,
    ApiService api,
  ) async {
    showModalBottomSheet(
      context: bottomSheetContext,
      backgroundColor: Theme.of(context).cardColor,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (optCtx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 36,
                height: 4,
                margin: const EdgeInsets.only(bottom: 16),
                decoration: BoxDecoration(
                  color: Colors.grey.shade300,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const Text(
                'Profile Photo',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 12),
              ListTile(
                leading: CircleAvatar(
                  backgroundColor: Colors.blue.shade100,
                  child: const Icon(Icons.camera_alt, color: Colors.blue, size: 20),
                ),
                title: const Text('Take Photo with Camera'),
                onTap: () async {
                  Navigator.pop(optCtx);
                  await _pickAndUploadProfilePic(
                    ImageSource.camera,
                    setLoading,
                    company,
                    api,
                  );
                },
              ),
              ListTile(
                leading: CircleAvatar(
                  backgroundColor: Colors.purple.shade100,
                  child: const Icon(Icons.photo_library, color: Colors.purple, size: 20),
                ),
                title: const Text('Choose from Gallery'),
                onTap: () async {
                  Navigator.pop(optCtx);
                  await _pickAndUploadProfilePic(
                    ImageSource.gallery,
                    setLoading,
                    company,
                    api,
                  );
                },
              ),
              if (company.userProfilePic != null && company.userProfilePic!.isNotEmpty)
                ListTile(
                  leading: CircleAvatar(
                    backgroundColor: Colors.red.shade100,
                    child: const Icon(Icons.delete_outline, color: Colors.red, size: 20),
                  ),
                  title: const Text('Remove Profile Photo', style: TextStyle(color: Colors.red)),
                  onTap: () async {
                    Navigator.pop(optCtx);
                    setLoading(true);
                    final ok = await api.deleteProfilePicture();
                    if (ok) {
                      company.updateProfilePic(null);
                      if (context.mounted) {
                        setState(() {});
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Profile picture removed'),
                            backgroundColor: Colors.blueGrey,
                          ),
                        );
                      }
                    }
                    setLoading(false);
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _pickAndUploadProfilePic(
    ImageSource source,
    void Function(bool loading) setLoading,
    CompanyProvider company,
    ApiService api,
  ) async {
    try {
      final picker = ImagePicker();
      final picked = await picker.pickImage(
        source: source,
        imageQuality: 85,
        maxWidth: 1024,
        maxHeight: 1024,
      );
      if (picked == null) return;

      setLoading(true);
      final uploadedUrl = await api.uploadProfilePicture(picked.path);
      if (uploadedUrl != null) {
        company.updateProfilePic(uploadedUrl);
        if (context.mounted) {
          setState(() {});
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Profile picture updated successfully!'),
              backgroundColor: Colors.teal,
            ),
          );
        }
      } else {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Failed to upload profile picture. Please try again.'),
              backgroundColor: Colors.red,
            ),
          );
        }
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error choosing image: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      setLoading(false);
    }
  }

  Future<void> _showUserInfoPanel(BuildContext context) async {
    final api = Provider.of<ApiService>(context, listen: false);
    final freshName = await api.getSavedUsername();
    if (mounted && freshName.isNotEmpty && freshName != _username) {
      setState(() => _username = freshName);
    }
    if (!context.mounted) return;

    final company = Provider.of<CompanyProvider>(context, listen: false);
    final username = (_username.isNotEmpty ? _username : freshName).isNotEmpty
        ? (_username.isNotEmpty ? _username : freshName)
        : 'User';
    final isSuperAdmin = company.hasSuperAdminAuthority;
    final role = isSuperAdmin ? 'SuperAdmin' : (company.currentRole ?? 'User');
    final isOrgAdminUser = company.isOrgAdmin;

    // Dynamic Org and Company context resolution from authoritative CompanyProvider
    final displayOrg = company.displayOrgName;
    final displayCompany = company.displayCompanyName;

    Color roleBadgeColor;
    if (isSuperAdmin) {
      roleBadgeColor = Colors.purple;
    } else if (isOrgAdminUser) {
      roleBadgeColor = Colors.indigo;
    } else {
      roleBadgeColor = Colors.teal;
    }

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        bool isUploadingAvatar = false;

        return StatefulBuilder(
          builder: (sheetCtx, setSheetState) {
            final picUrl = company.userProfilePic;
            final resolvedPicUrl = api.resolveMediaUrl(picUrl);

            return Container(
              decoration: BoxDecoration(
                color: Theme.of(context).scaffoldBackgroundColor,
                borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.15),
                    blurRadius: 20,
                    offset: const Offset(0, -4),
                  ),
                ],
              ),
              child: SafeArea(
                top: false,
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(24, 20, 24, 28),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 40,
                        height: 4,
                        decoration: BoxDecoration(
                          color: Colors.grey.shade300,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                      const SizedBox(height: 20),
                      Row(
                        children: [
                          Stack(
                            clipBehavior: Clip.none,
                            children: [
                              GestureDetector(
                                onTap: isUploadingAvatar
                                    ? null
                                    : () => _showPhotoOptionsDialog(sheetCtx, (l) => setSheetState(() => isUploadingAvatar = l), company, api),
                                child: CircleAvatar(
                                  radius: 34,
                                  backgroundColor: Theme.of(context).primaryColor,
                                  backgroundImage: (picUrl != null && picUrl.isNotEmpty)
                                      ? NetworkImage(resolvedPicUrl)
                                      : null,
                                  child: isUploadingAvatar
                                      ? const SizedBox(
                                          width: 24,
                                          height: 24,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2.5,
                                            valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                                          ),
                                        )
                                      : ((picUrl == null || picUrl.isEmpty)
                                          ? Text(
                                              username.isNotEmpty ? username[0].toUpperCase() : 'U',
                                              style: const TextStyle(
                                                fontSize: 26,
                                                fontWeight: FontWeight.bold,
                                                color: Colors.white,
                                              ),
                                            )
                                          : null),
                                ),
                              ),
                              Positioned(
                                bottom: -2,
                                right: -2,
                                child: GestureDetector(
                                  onTap: isUploadingAvatar
                                      ? null
                                      : () => _showPhotoOptionsDialog(sheetCtx, (l) => setSheetState(() => isUploadingAvatar = l), company, api),
                                  child: Container(
                                    padding: const EdgeInsets.all(5),
                                    decoration: BoxDecoration(
                                      color: Theme.of(context).primaryColor,
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: Theme.of(context).scaffoldBackgroundColor,
                                        width: 2,
                                      ),
                                      boxShadow: [
                                        BoxShadow(
                                          color: Colors.black.withValues(alpha: 0.25),
                                          blurRadius: 4,
                                          offset: const Offset(0, 2),
                                        ),
                                      ],
                                    ),
                                    child: const Icon(
                                      Icons.camera_alt,
                                      size: 13,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  username,
                                  style: const TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.bold,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                                const SizedBox(height: 4),
                                Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                                      decoration: BoxDecoration(
                                        color: roleBadgeColor.withValues(alpha: 0.12),
                                        borderRadius: BorderRadius.circular(20),
                                        border: Border.all(color: roleBadgeColor.withValues(alpha: 0.4)),
                                      ),
                                      child: Text(
                                        role,
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                          color: roleBadgeColor,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    InkWell(
                                      borderRadius: BorderRadius.circular(12),
                                      onTap: isUploadingAvatar
                                          ? null
                                          : () => _showPhotoOptionsDialog(sheetCtx, (l) => setSheetState(() => isUploadingAvatar = l), company, api),
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(
                                              Icons.edit_outlined,
                                              size: 13,
                                              color: Theme.of(context).primaryColor,
                                            ),
                                            const SizedBox(width: 3),
                                            Text(
                                              (picUrl != null && picUrl.isNotEmpty) ? 'Edit Photo' : 'Add Photo',
                                              style: TextStyle(
                                                fontSize: 11,
                                                fontWeight: FontWeight.w600,
                                                color: Theme.of(context).primaryColor,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                  const SizedBox(height: 20),
                  const Divider(height: 1),
                  const SizedBox(height: 16),
                  _InfoRow(icon: Icons.person_outline,  label: 'Username',     value: username,       iconColor: Colors.blueGrey),
                  const SizedBox(height: 12),
                  if (company.hasSuperAdminAuthority || company.hasPermission('organisation', 'read') || company.hasPermission('organisation', 'manage')) ...[
                    _InfoRow(icon: Icons.corporate_fare,  label: 'Organization', value: displayOrg,     iconColor: Colors.indigo),
                    const SizedBox(height: 12),
                  ],
                  _InfoRow(icon: Icons.domain,          label: 'Company',      value: displayCompany, iconColor: Colors.teal),
                  const SizedBox(height: 12),
                  _InfoRow(icon: Icons.shield_outlined, label: 'Role',         value: role,           iconColor: roleBadgeColor, valueColor: roleBadgeColor),
                  const SizedBox(height: 20),
                  const Divider(height: 1),
                  const SizedBox(height: 8),
                  // ── Switch Company (for multi-company users or SuperAdmin) ───
                  if (company.canSwitchCompany || company.hasSuperAdminAuthority)
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: () {
                          Navigator.pop(ctx);
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => const CompanySelectScreen(isFirstLogin: false),
                            ),
                          );
                        },
                        icon: const Icon(Icons.swap_horiz),
                        label: const Text('Switch Company'),
                      ),
                    ),
                  // ── Return to Global Home (for SuperAdmin) ───────────────
                  if (company.hasSuperAdminAuthority)
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.purple.shade700,
                          foregroundColor: Colors.white,
                        ),
                        onPressed: () {
                          Navigator.pop(ctx);
                          _navigateToGlobalHome(context);
                        },
                        icon: const Icon(Icons.home),
                        label: const Text('Return to Global Home'),
                      ),
                    ),
                  if (company.hasSuperAdminAuthority) const SizedBox(height: 8),
                  if (company.canSwitchCompany || company.hasSuperAdminAuthority) const SizedBox(height: 8),
                  // ── Check for App Updates ────────────────────────────────
                  ValueListenableBuilder<AppUpdateInfo?>(
                    valueListenable: AppUpdateService.availableUpdate,
                    builder: (_, updateInfo, __) {
                      final hasUpdate = updateInfo != null;
                      return SizedBox(
                        width: double.infinity,
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: hasUpdate ? Colors.teal.shade800 : Colors.indigo.shade700,
                            backgroundColor: hasUpdate ? Colors.teal.shade50 : null,
                            side: BorderSide(
                              color: hasUpdate ? Colors.teal.shade400 : Colors.indigo.shade200,
                            ),
                          ),
                          onPressed: () {
                            Navigator.pop(ctx);
                            checkAndPromptForAppUpdate(
                              context,
                              forceCheck: true,
                              showUpToDateToast: true,
                            );
                          },
                          icon: Icon(hasUpdate ? Icons.system_update : Icons.update),
                          label: Text(
                            hasUpdate
                                ? 'Update Available (v${updateInfo.latestVersion})'
                                : 'Check for App Updates',
                          ),
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      key: const Key('user_info_about_trakly_btn'),
                      onPressed: () {
                        Navigator.pop(ctx);
                        Navigator.push(
                          context,
                          MaterialPageRoute(builder: (_) => const AboutTraklyScreen()),
                        );
                      },
                      icon: const Icon(Icons.info_outline),
                      label: const Text('About Trakly'),
                    ),
                  ),
                  const SizedBox(height: 8),
                  // ── Logout ────────────────────────────────────────────────
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.red.shade600,
                        foregroundColor: Colors.white,
                      ),
                      onPressed: () {
                        Navigator.pop(ctx);
                        final scaffold = context.findAncestorStateOfType<_CustomScaffoldState>();
                        scaffold?._logout(context);
                      },
                      icon: const Icon(Icons.logout),
                      label: const Text('Logout'),
                    ),
                  ),
                  const SizedBox(height: 4),
                  SizedBox(
                    width: double.infinity,
                    child: TextButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('Close'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  },
);
}

  @override
  Widget build(BuildContext context) {
    final company = Provider.of<CompanyProvider>(context);
    final api = Provider.of<ApiService>(context, listen: false);
    final isSuperAdmin = company.hasSuperAdminAuthority;
    final isOrgAdminUser = company.isOrgAdmin;

    Color roleColor;
    if (isSuperAdmin) {
      roleColor = Colors.purple;
    } else if (isOrgAdminUser) {
      roleColor = Colors.indigo;
    } else {
      roleColor = Colors.teal;
    }

    final displayOrg = company.displayOrgName;
    final displayCompany = company.displayCompanyName;

    final screenWidth = MediaQuery.of(context).size.width;

    return Padding(
      padding: const EdgeInsets.only(right: 8.0),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: () => _showUserInfoPanel(context),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: roleColor.withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: roleColor.withValues(alpha: 0.45), width: 1.1),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Builder(
                builder: (ctx) {
                  final pic = company.userProfilePic;
                  if (pic != null && pic.trim().isNotEmpty) {
                    final resolved = api.resolveMediaUrl(pic);
                    return CircleAvatar(
                      radius: 11,
                      backgroundColor: roleColor.withValues(alpha: 0.2),
                      backgroundImage: NetworkImage(resolved),
                      onBackgroundImageError: (_, __) {},
                    );
                  }
                  return Icon(Icons.account_circle, color: roleColor, size: 22);
                },
              ),
              if (screenWidth >= 650) ...[
                const SizedBox(width: 6),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 160),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        displayOrg,
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          color: Theme.of(context).brightness == Brightness.dark
                              ? Colors.white
                              : Colors.black87,
                          height: 1.1,
                        ),
                        overflow: TextOverflow.ellipsis,
                        maxLines: 1,
                      ),
                      Text(
                        displayCompany,
                        style: TextStyle(
                          fontSize: 9,
                          color: Theme.of(context).brightness == Brightness.dark
                              ? Colors.grey.shade300
                              : Colors.grey.shade700,
                          height: 1.1,
                        ),
                        overflow: TextOverflow.ellipsis,
                        maxLines: 1,
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final Color iconColor;
  final Color? valueColor;

  const _InfoRow({
    required this.icon,
    required this.label,
    required this.value,
    required this.iconColor,
    this.valueColor,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: iconColor.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(icon, size: 18, color: iconColor),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontSize: 11,
                  color: Colors.grey.shade500,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(height: 1),
              Text(
                value.isNotEmpty ? value : 'N/A',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: valueColor ?? Theme.of(context).textTheme.bodyLarge?.color,
                ),
                overflow: TextOverflow.ellipsis,
                maxLines: 2,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _TopBarActionButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final Color iconColor;
  final Color backgroundColor;
  final Color borderColor;
  final VoidCallback onPressed;

  const _TopBarActionButton({
    required this.icon,
    required this.tooltip,
    required this.iconColor,
    required this.backgroundColor,
    required this.borderColor,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3.0),
      child: Tooltip(
        message: tooltip,
        child: Material(
          color: backgroundColor,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(color: borderColor, width: 1.2),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: onPressed,
            child: Padding(
              padding: const EdgeInsets.all(6.0),
              child: Icon(icon, size: 20, color: iconColor),
            ),
          ),
        ),
      ),
    );
  }
}
