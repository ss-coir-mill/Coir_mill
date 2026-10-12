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
import '../screens/product_screen.dart';
import '../screens/vehicle_management_screen.dart';
import '../screens/factory_management_screen.dart';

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
        leading: Navigator.canPop(context) ? const BackButton() : null,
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
            Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Text(
                  company.companyName,
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                  ),
                ),
                Text(
                  widget.title,
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.normal,
                  ),
                ),
              ],
            ),
          ],
        ),
        actions: [
          ValueListenableBuilder<SyncStatus>(
            valueListenable: SyncService.syncStatus,
            builder: (context, status, _) {
              Widget iconWidget;
              switch (status) {
                case SyncStatus.syncing:
                  iconWidget = const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.2,
                      valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                    ),
                  );
                  break;
                case SyncStatus.success:
                  iconWidget = const Icon(Icons.cloud_done, color: Colors.greenAccent, size: 26);
                  break;
                case SyncStatus.offline:
                  iconWidget = const Icon(Icons.cloud_off, color: Colors.orangeAccent, size: 26);
                  break;
                case SyncStatus.error:
                  iconWidget = const Icon(Icons.sync_problem, color: Colors.amberAccent, size: 26);
                  break;
                case SyncStatus.idle:
                  iconWidget = const Icon(Icons.cloud_sync, size: 26);
                  break;
              }

              return IconButton(
                icon: iconWidget,
                tooltip: status == SyncStatus.syncing
                    ? 'Syncing in background...'
                    : 'Cloud Sync (${SyncService.syncStatusMessage.value})',
                onPressed: () async {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Starting Cloud Sync...'), duration: Duration(seconds: 1)),
                  );
                  final syncService = SyncService();
                  final result = await syncService.syncAllDetailed();
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(result.message),
                        backgroundColor: result.success ? Colors.green : Colors.red,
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
        child: Column(
          children: [
            DrawerHeader(
              decoration: BoxDecoration(color: Theme.of(context).primaryColor),
              child: Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (logoPath != null && logoPath.isNotEmpty)
                      CircleAvatar(
                        radius: 48,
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
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            _buildDrawerItem(
              icon: Icons.dashboard,
              label: "Dashboard",
              onTap: () => _navigate(context, const DashboardScreen()),
            ),
            _buildDrawerItem(
              icon: Icons.inventory,
              label: "Inventory Status",
              onTap: () => _navigate(context, const InventoryScreen()),
            ),
            _buildDrawerItem(
              icon: Icons.point_of_sale,
              label: "Billing & Operations",
              onTap: () => _navigate(context, const BillingScreen()),
            ),
            _buildDrawerItem(
              icon: Icons.people,
              label: "HR & Employees",
              onTap: () => _navigate(context, const HrEmployeesScreen()),
            ),


            _buildDrawerItem(
              icon: Icons.car_repair,
              label: "Vehicle Maintenance",
              onTap: () => _navigate(
                context,
                const VehicleManagementScreen(initialTabIndex: 2),
              ),
            ),
            _buildDrawerItem(
              icon: Icons.build_circle,
              label: "Asset Maintenance",
              onTap: () => _navigate(
                context,
                const FactoryManagementScreen(initialTabIndex: 2),
              ),
            ),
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
      body: Container(
        decoration: const BoxDecoration(
          image: DecorationImage(
            image: AssetImage("assets/images/background.png"),
            fit: BoxFit.cover,
            colorFilter: ColorFilter.mode(Colors.white54, BlendMode.lighten),
          ),
        ),
        child: widget.body,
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

            InkWell(
              onTap: () async {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Starting Cloud Sync...'), duration: Duration(seconds: 1)),
                );
                final syncService = SyncService();
                final result = await syncService.syncAllDetailed();
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(result.message),
                      backgroundColor: result.success ? Colors.green : Colors.red,
                      duration: const Duration(seconds: 4),
                    ),
                  );
                }
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
                child: ValueListenableBuilder<SyncStatus>(
                  valueListenable: SyncService.syncStatus,
                  builder: (context, status, _) {
                    final isSyncing = status == SyncStatus.syncing;
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (isSyncing)
                          const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                            ),
                          )
                        else
                          Icon(
                            status == SyncStatus.success
                                ? Icons.cloud_done
                                : status == SyncStatus.offline
                                    ? Icons.cloud_off
                                    : Icons.cloud_sync,
                            color: status == SyncStatus.success
                                ? Colors.greenAccent
                                : status == SyncStatus.offline
                                    ? Colors.orangeAccent
                                    : Colors.white,
                            size: 22,
                          ),
                        const SizedBox(height: 2),
                        Text(
                          isSyncing ? 'Syncing...' : 'Sync',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    );
                  },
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
