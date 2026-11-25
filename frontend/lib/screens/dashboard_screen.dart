import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/sync_service.dart';
import '../widgets/custom_scaffold.dart';
import 'package:intl/intl.dart';
import 'config_screen.dart';
import 'hr_screen.dart';
import 'inventory_screen.dart';
import 'billing_screen.dart';
import 'assets/universal_asset_home_screen.dart';
import 'daily_ledger_screen.dart';
import 'admin/verification_management_screen.dart';
import '../providers/company_provider.dart';

class DashboardScreen extends StatelessWidget {
  const DashboardScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return CustomScaffold(
      title: "Dashboard",
      body: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final int crossAxisCount = width > 900 ? 3 : (width > 600 ? 3 : 2);
          final double childAspectRatio = width > 900 ? 1.4 : (width > 600 ? 1.25 : 1.05);

          return SingleChildScrollView(
            padding: const EdgeInsets.all(16.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildSyncDatabaseBanner(context),
                const SizedBox(height: 14),
                Builder(
                  builder: (context) {
                    final company = Provider.of<CompanyProvider>(context);
                    final List<Widget> permittedCards = [];

                    if (company.hasPermission('hr', 'read') || company.hasModuleAccess('hr')) {
                      permittedCards.add(_buildCard(
                        context,
                        "HR & Employees",
                        Icons.people,
                        const HrEmployeesScreen(),
                        subtitle: "Staff, attendance & payroll",
                        requiredModule: "hr",
                      ));
                    }

                    if (company.hasPermission('inventory', 'read') || company.hasModuleAccess('inventory')) {
                      permittedCards.add(_buildCard(
                        context,
                        "Inventory Status",
                        Icons.inventory,
                        const InventoryScreen(),
                        subtitle: "Raw materials & stock",
                        requiredModule: "inventory",
                      ));
                    }

                    if (company.hasPermission('sales', 'read') ||
                        company.hasPermission('billing', 'read') ||
                        company.hasPermission('purchases', 'read') ||
                        company.hasModuleAccess('sales') ||
                        company.hasModuleAccess('billing')) {
                      permittedCards.add(_buildCard(
                        context,
                        "Billing & Operations",
                        Icons.point_of_sale,
                        const BillingScreen(),
                        subtitle: "Sales, GST invoices & purchases",
                        requiredModule: "sales",
                      ));
                    }

                    if (company.hasPermission('assets', 'read') ||
                        company.hasPermission('universal_assets', 'read') ||
                        company.hasModuleAccess('assets') ||
                        company.hasModuleAccess('universal_assets')) {
                      permittedCards.add(_buildCard(
                        context,
                        "Asset Management",
                        Icons.precision_manufacturing,
                        const UniversalAssetHomeScreen(),
                        subtitle: "All assets, electronics, machinery & maintenance",
                        requiredModule: "assets",
                      ));
                    }

                    if (company.hasPermission('ledger', 'read') || company.hasModuleAccess('ledger')) {
                      permittedCards.add(_buildCard(
                        context,
                        "Daily Ledger",
                        Icons.account_balance_wallet,
                        const DailyLedgerScreen(),
                        subtitle: "Central transactions",
                        requiredModule: "ledger",
                      ));
                    }

                    if (company.canAccessVerificationManagement) {
                      permittedCards.add(_buildCard(
                        context,
                        "Verification Management",
                        Icons.rule_folder_outlined,
                        const VerificationManagementScreen(mode: VerificationScreenMode.adminConfig),
                        subtitle: "Policy rules & verifier assignments",
                        requiredModule: null,
                      ));
                    }

                    if (company.canAccessGovernanceVerification) {
                      permittedCards.add(_buildCard(
                        context,
                        "Governance & Verification",
                        Icons.verified_user_outlined,
                        const GovernanceVerificationScreen(),
                        subtitle: "Record sealing, unlocks & approvals",
                        requiredModule: null,
                      ));
                    }

                    if (company.canAccessSettings) {
                      permittedCards.add(_buildCard(
                        context,
                        "Settings & Config",
                        Icons.settings,
                        const ConfigScreen(),
                        subtitle: "Company profile & configuration",
                        requiredModule: "config",
                      ));
                    }

                    if (permittedCards.isEmpty) {
                      return Card(
                        elevation: 1,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 36),
                          child: Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.shield_outlined, size: 54, color: Colors.grey.shade400),
                                const SizedBox(height: 14),
                                Text(
                                  'No Permitted Home Modules',
                                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.grey.shade800),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  'Your assigned role (${company.currentRole ?? "User"}) has no active permissions for home modules. Please contact an administrator.',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    }

                    return GridView.count(
                      crossAxisCount: crossAxisCount,
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      crossAxisSpacing: 12,
                      mainAxisSpacing: 12,
                      childAspectRatio: childAspectRatio,
                      children: permittedCards,
                    );
                  },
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
                        fontSize: 12.5,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    ValueListenableBuilder<DateTime?>(
                      valueListenable: SyncService.lastSyncTime,
                      builder: (context, lastSync, _) {
                        final timeStr = lastSync != null
                            ? DateFormat('hh:mm a, dd MMM').format(lastSync)
                            : 'Live';
                        return Text(
                          "Direct Cloud Database • $timeStr",
                          style: TextStyle(fontSize: 11, color: Colors.grey.shade700),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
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
                icon: const Icon(Icons.refresh, size: 15),
                label: const Text("Sync", style: TextStyle(fontSize: 11.5)),
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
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
    String? requiredModule,
  }) {
    final theme = Theme.of(context);
    final company = Provider.of<CompanyProvider>(context);
    final bool hasAccess = requiredModule == null ||
        company.isCompanyAdmin ||
        company.hasPermission(requiredModule, 'read');

    return Card(
      elevation: 2,
      shadowColor: Colors.black12,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: hasAccess ? Colors.grey.shade200 : Colors.red.shade100,
          width: 1,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () {
          if (!hasAccess) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text("Access Denied: You do not have permission to view $title."),
                backgroundColor: Colors.red,
              ),
            );
            return;
          }
          Navigator.push(
            context,
            MaterialPageRoute(builder: (context) => targetScreen),
          );
        },
        child: Opacity(
          opacity: hasAccess ? 1.0 : 0.6,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8.0, vertical: 10.0),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Stack(
                  alignment: Alignment.center,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(9),
                      decoration: BoxDecoration(
                        color: hasAccess
                            ? theme.colorScheme.primary.withOpacity(0.08)
                            : Colors.grey.shade200,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        icon,
                        size: 26,
                        color: hasAccess ? theme.colorScheme.primary : Colors.grey,
                      ),
                    ),
                    if (!hasAccess)
                      const Positioned(
                        right: 0,
                        bottom: 0,
                        child: CircleAvatar(
                          radius: 8,
                          backgroundColor: Colors.red,
                          child: Icon(Icons.lock, size: 10, color: Colors.white),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  title,
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 13,
                    color: hasAccess ? Colors.black87 : Colors.grey.shade700,
                  ),
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    hasAccess ? subtitle : "Restricted Access",
                    style: TextStyle(
                      fontSize: 10,
                      color: hasAccess ? Colors.grey.shade600 : Colors.red.shade400,
                    ),
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

