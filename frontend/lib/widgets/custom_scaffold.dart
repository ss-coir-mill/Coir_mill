import 'dart:io';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/api_service.dart';
import '../services/sync_service.dart';
import '../providers/company_provider.dart';
import '../screens/dashboard_screen.dart';
import '../screens/config_screen.dart';
import '../screens/hr_screen.dart';
import '../screens/inventory_screen.dart';
import '../screens/billing_screen.dart';
import '../screens/login_screen.dart';
import '../screens/asset_management_screen.dart';
import '../screens/company_select_screen.dart';
import '../screens/daily_ledger_screen.dart';
import '../screens/admin/role_management_screen.dart';
import '../screens/admin/organization_management_screen.dart';
import '../screens/admin/company_management_screen.dart';

class CustomScaffold extends StatefulWidget {
  final Widget body;
  final String title;
  final List<Widget>? actions;
  final PreferredSizeWidget? bottom;
  final VoidCallback? onRefresh;

  const CustomScaffold({
    super.key,
    required this.body,
    required this.title,
    this.actions,
    this.bottom,
    this.onRefresh,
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
    if (_dataChangeListener != null) {
      SyncService.dataChangeNotifier.removeListener(_dataChangeListener!);
    }
    super.dispose();
  }

  void _logout(BuildContext context) async {
    final apiService = Provider.of<ApiService>(context, listen: false);
    await apiService.logout();
    if (context.mounted) {
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (context) => const LoginScreen()),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final company = Provider.of<CompanyProvider>(context);
    final logoPath = company.getLogoUrl();

    return Scaffold(
      appBar: AppBar(
        leading: (widget.title == 'Dashboard' || !Navigator.canPop(context))
            ? null
            : const BackButton(),
        centerTitle: true,
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (logoPath != null && logoPath.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(right: 12.0),
                child: CircleAvatar(
                  radius: 24,
                  backgroundImage: logoPath.startsWith('http')
                      ? NetworkImage(logoPath) as ImageProvider
                      : FileImage(File(logoPath)),
                  backgroundColor: Colors.transparent,
                ),
              ),
            Flexible(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Text(
                    company.companyName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 16,
                    ),
                  ),
                  Text(
                    widget.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.normal,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          // ── Logged-in user info button ────────────────────────────────────
          const _UserInfoButton(),
          ValueListenableBuilder<SyncStatus>(
            valueListenable: SyncService.syncStatus,
            builder: (context, status, _) {
              if (status == SyncStatus.syncing) {
                return const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 14.0),
                  child: Center(
                    child: SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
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
                  color = Colors.white;
                  tooltip = "Cloud database connected. Tap to test connection.";
                  break;
              }

              return IconButton(
                icon: Icon(icon, color: color),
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
        ],
        bottom: widget.bottom,
      ),
      drawer: Drawer(
        child: ListView(
          padding: EdgeInsets.zero,
          children: [
            DrawerHeader(
              decoration: BoxDecoration(color: Theme.of(context).primaryColor),
              child: Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (logoPath != null && logoPath.isNotEmpty)
                      CircleAvatar(
                        radius: 36,
                        backgroundImage: logoPath.startsWith('http')
                            ? NetworkImage(logoPath) as ImageProvider
                            : FileImage(File(logoPath)),
                        backgroundColor: Colors.transparent,
                      ),
                    const SizedBox(height: 8),
                    Text(
                      company.companyName,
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
                        company.currentRole ?? "User",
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
            if (company.isCompanyAdmin || company.isSuperAdmin) ...[
              _buildDrawerItem(
                icon: Icons.corporate_fare,
                label: "Organization Management",
                color: Colors.indigo,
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
                icon: Icons.domain,
                label: "Company Management",
                color: Colors.teal.shade800,
                onTap: () {
                  Navigator.pop(context);
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) => const CompanyManagementScreen(),
                    ),
                  );
                },
              ),
              _buildDrawerItem(
                icon: Icons.security,
                label: "Role & Permission",
                color: Colors.blueGrey,
                onTap: () {
                  Navigator.pop(context);
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) => const RoleManagementScreen(),
                    ),
                  );
                },
              ),
            ],
            const Divider(),
            _buildDrawerItem(
              icon: Icons.dashboard,
              label: "Dashboard",
              onTap: () => _navigate(context, const DashboardScreen()),
            ),
            if (company.hasPermission('inventory', 'read'))
              _buildDrawerItem(
                icon: Icons.inventory,
                label: "Inventory Status",
                onTap: () => _navigate(context, const InventoryScreen()),
              ),
            if (company.hasPermission('sales', 'read') || company.hasPermission('billing', 'read'))
              _buildDrawerItem(
                icon: Icons.point_of_sale,
                label: "Billing & Operations",
                onTap: () => _navigate(context, const BillingScreen()),
              ),
            if (company.hasPermission('hr', 'read'))
              _buildDrawerItem(
                icon: Icons.people,
                label: "HR & Employees",
                onTap: () => _navigate(context, const HrEmployeesScreen()),
              ),
            if (company.hasPermission('assets', 'read'))
              _buildDrawerItem(
                icon: Icons.precision_manufacturing,
                label: "Asset Management",
                onTap: () => _navigate(
                  context,
                  const AssetManagementScreen(),
                ),
              ),
            if (company.hasPermission('ledger', 'read'))
              _buildDrawerItem(
                icon: Icons.account_balance_wallet,
                label: "Daily Ledger",
                onTap: () => _navigate(
                  context,
                  const DailyLedgerScreen(),
                ),
              ),
            if (company.hasPermission('config', 'read') || company.isCompanyAdmin)
              _buildDrawerItem(
                icon: Icons.settings,
                label: "Settings & Config",
                onTap: () => _navigate(context, const ConfigScreen()),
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
            color: Colors.white.withValues(alpha: 0.65),
            colorBlendMode: BlendMode.lighten,
            errorBuilder: (context, error, stackTrace) => const SizedBox.shrink(),
          ),
          widget.body,
        ],
      ),
      bottomNavigationBar: BottomAppBar(
        height: 62,
        padding: EdgeInsets.zero,
        color: Theme.of(context).primaryColor,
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
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 8,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: const [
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
                if (widget.onRefresh != null) {
                  widget.onRefresh!();
                }

                if (!context.mounted) return;

                Widget? targetScreen;
                switch (widget.title) {
                  case 'HR & Payroll':
                  case 'HR & Employees':
                    targetScreen = const HrEmployeesScreen();
                    break;
                  case 'Dashboard':
                    targetScreen = const DashboardScreen();
                    break;
                  case 'Inventory Status':
                    targetScreen = const InventoryScreen();
                    break;
                  case 'Billing & Operations':
                    targetScreen = const BillingScreen();
                    break;

                  case 'Settings & Config':
                    targetScreen = const ConfigScreen();
                    break;
                }

                if (targetScreen != null) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted) {
                      Navigator.pushReplacement(
                        context,
                        PageRouteBuilder(
                          pageBuilder: (context, anim1, anim2) => targetScreen!,
                          transitionDuration: Duration.zero,
                        ),
                      );
                    }
                  });
                }

                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('App refreshed!'),
                      duration: Duration(seconds: 1),
                    ),
                  );
                }
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 8,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: const [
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
    );
  }

  Widget _buildDrawerItem({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    Color? color,
  }) {
    return ListTile(
      leading: Icon(icon, color: color),
      title: Text(label, style: color != null ? TextStyle(color: color) : null),
      onTap: onTap,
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

  void _showUserInfoPanel(BuildContext context) {
    final company = Provider.of<CompanyProvider>(context, listen: false);
    final username = _username.isNotEmpty ? _username : 'User';
    final orgName = company.currentOrgName ?? 'N/A';
    final companyName = company.companyName;
    final role = company.currentRole ?? 'User';
    final isSuperAdmin = company.isSuperAdmin;
    final isOrgAdminUser = company.isOrgAdmin;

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
            child: Padding(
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
                      CircleAvatar(
                        radius: 30,
                        backgroundColor: Theme.of(context).primaryColor,
                        child: Text(
                          username.isNotEmpty ? username[0].toUpperCase() : 'U',
                          style: const TextStyle(
                            fontSize: 26,
                            fontWeight: FontWeight.bold,
                            color: Colors.white,
                          ),
                        ),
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
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  const Divider(height: 1),
                  const SizedBox(height: 16),
                  _InfoRow(icon: Icons.person_outline,  label: 'Username',     value: username,     iconColor: Colors.blueGrey),
                  const SizedBox(height: 12),
                  _InfoRow(icon: Icons.corporate_fare,  label: 'Organization', value: orgName,      iconColor: Colors.indigo),
                  const SizedBox(height: 12),
                  _InfoRow(icon: Icons.domain,          label: 'Company',      value: companyName,  iconColor: Colors.teal),
                  const SizedBox(height: 12),
                  _InfoRow(icon: Icons.shield_outlined, label: 'Role',         value: role,         iconColor: roleBadgeColor, valueColor: roleBadgeColor),
                  const SizedBox(height: 20),
                  const Divider(height: 1),
                  const SizedBox(height: 8),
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
  }

  @override
  Widget build(BuildContext context) {
    final initial = _username.isNotEmpty ? _username[0].toUpperCase() : 'U';
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Tooltip(
        message: 'Logged in as: $_username',
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: () => _showUserInfoPanel(context),
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: CircleAvatar(
              radius: 16,
              backgroundColor: Colors.white.withValues(alpha: 0.25),
              child: Text(
                initial,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  color: Colors.white,
                ),
              ),
            ),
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
