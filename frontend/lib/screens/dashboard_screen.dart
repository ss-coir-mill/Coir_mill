import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/api_service.dart';
import '../services/sync_service.dart';
import '../widgets/custom_scaffold.dart';
import 'package:intl/intl.dart';
import 'login_screen.dart';
import 'config_screen.dart';
import 'hr_screen.dart';
import 'inventory_screen.dart';
import 'billing_screen.dart';
import 'vehicle_management_screen.dart';
import 'factory_management_screen.dart';
import 'asset_management_screen.dart';
import 'daily_ledger_screen.dart';

class DashboardScreen extends StatelessWidget {
  const DashboardScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return CustomScaffold(
      title: "Dashboard",
      body: LayoutBuilder(
        builder: (context, constraints) {
          final isWide = constraints.maxWidth > 900;
          return SingleChildScrollView(
            padding: const EdgeInsets.all(16.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildSyncDatabaseBanner(context),
                const SizedBox(height: 14),
                GridView.count(
                  crossAxisCount: isWide ? 3 : 2,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 12,
                  childAspectRatio: isWide ? 1.35 : 1.15,
                  children: [
                    _buildCard(
                      context,
                      "HR & Employees",
                      Icons.people,
                      const HrEmployeesScreen(),
                      subtitle: "Staff, attendance & payroll",
                    ),
                    _buildCard(
                      context,
                      "Inventory Status",
                      Icons.inventory,
                      const InventoryScreen(),
                      subtitle: "Raw materials & stock",
                    ),
                    _buildCard(
                      context,
                      "Billing & Operations",
                      Icons.point_of_sale,
                      const BillingScreen(),
                      subtitle: "Sales, GST invoices & purchases",
                    ),

                    _buildCard(
                      context,
                      "Vehicle Management",
                      Icons.local_shipping,
                      const AssetManagementScreen(initialTabIndex: 1),
                      subtitle: "Vehicles, fuel, repairs & documents",
                    ),
                    _buildCard(
                      context,
                      "Factory Management",
                      Icons.precision_manufacturing,
                      const AssetManagementScreen(initialTabIndex: 2),
                      subtitle: "Factory machinery & maintenance",
                    ),
                    _buildCard(
                      context,
                      "Daily Ledger",
                      Icons.account_balance_wallet,
                      const DailyLedgerScreen(),
                      subtitle: "Central transactions",
                    ),
                    _buildCard(
                      context,
                      "Settings & Config",
                      Icons.settings,
                      const ConfigScreen(),
                      subtitle: "Company profile & configuration",
                    ),
                  ],
                ),
                const SizedBox(height: 20),

                // Asset Management Summary Quick Banner
                Card(
                  elevation: 2,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                  color: Colors.teal.shade50,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const AssetManagementScreen(),
                        ),
                      );
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 14,
                      ),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: Colors.teal.shade700,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: const Icon(
                              Icons.analytics_outlined,
                              color: Colors.white,
                              size: 24,
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  "Asset Management Overview",
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 15,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  "High-level combined expense summary & urgent maintenance alerts",
                                  style: TextStyle(
                                    color: Colors.grey.shade700,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const Icon(
                            Icons.arrow_forward_ios,
                            size: 16,
                            color: Colors.teal,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildSyncDatabaseBanner(BuildContext context) {
    return ValueListenableBuilder<SyncStatus>(
      valueListenable: SyncService.syncStatus,
      builder: (context, status, _) {
        final isSyncing = status == SyncStatus.syncing;
        final isError = status == SyncStatus.error;
        final isOffline = status == SyncStatus.offline;

        Color bannerColor;
        Color borderColor;
        IconData statusIcon;
        String statusLabel;

        if (isSyncing) {
          bannerColor = Colors.blue.shade50;
          borderColor = Colors.blue.shade200;
          statusIcon = Icons.sync;
          statusLabel = "Syncing with Cloud Database...";
        } else if (isError) {
          bannerColor = Colors.amber.shade50;
          borderColor = Colors.amber.shade300;
          statusIcon = Icons.warning_amber_rounded;
          statusLabel = "Sync issue - Tap Sync Now to retry";
        } else if (isOffline) {
          bannerColor = Colors.orange.shade50;
          borderColor = Colors.orange.shade300;
          statusIcon = Icons.cloud_off;
          statusLabel = "Offline - No Internet Connection";
        } else {
          bannerColor = Colors.teal.shade50;
          borderColor = Colors.teal.shade200;
          statusIcon = Icons.cloud_done;
          statusLabel = "Hostinger Cloud Database Connected";
        }

        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: bannerColor,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: borderColor, width: 1.2),
          ),
          child: Row(
            children: [
              isSyncing
                  ? const SizedBox(
                      width: 24,
                      height: 24,
                      child: CircularProgressIndicator(strokeWidth: 2.5),
                    )
                  : Icon(statusIcon, color: Theme.of(context).primaryColor, size: 26),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      statusLabel,
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: 2),
                    ValueListenableBuilder<DateTime?>(
                      valueListenable: SyncService.lastSyncTime,
                      builder: (context, lastSync, _) {
                        final timeStr = lastSync != null
                            ? DateFormat('hh:mm a, dd MMM').format(lastSync)
                            : 'Live';
                        return Text(
                          "Direct Cloud Database | Live ($timeStr)",
                          style: TextStyle(fontSize: 11, color: Colors.grey.shade700),
                        );
                      },
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.tonalIcon(
                onPressed: isSyncing
                    ? null
                    : () async {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text("Checking Hostinger cloud database connection..."),
                            duration: Duration(seconds: 1),
                          ),
                        );
                        final result = await SyncService().syncAllDetailed();
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(result.message),
                              backgroundColor: result.success ? Colors.teal : Colors.red,
                              duration: const Duration(seconds: 3),
                            ),
                          );
                        }
                      },
                icon: const Icon(Icons.refresh, size: 16),
                label: const Text("Refresh", style: TextStyle(fontSize: 12)),
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildCard(
    BuildContext context,
    String title,
    IconData icon,
    Widget targetScreen, {
    String? subtitle,
  }) {
    return Card(
      elevation: 4,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () {
          Navigator.push(
            context,
            MaterialPageRoute(builder: (context) => targetScreen),
          );
        },
        child: Padding(
          padding: const EdgeInsets.all(12.0),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 40,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(height: 8),
              Text(
                title,
                style: Theme.of(
                  context,
                ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold),
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              if (subtitle != null) ...[
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: TextStyle(fontSize: 10, color: Colors.grey.shade600),
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

