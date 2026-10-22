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
