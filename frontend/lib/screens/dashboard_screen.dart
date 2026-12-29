import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/sync_service.dart';
import '../services/api_service.dart';
import '../widgets/custom_scaffold.dart';
import '../widgets/device_permission_onboarding_dialog.dart';
import 'package:intl/intl.dart';
import 'config_screen.dart';
import 'hr_screen.dart';
import 'inventory_screen.dart';
import 'billing_screen.dart';
import 'assets/universal_asset_home_screen.dart';
import 'daily_ledger_screen.dart';
import 'organization_dashboard_screen.dart';
import '../providers/company_provider.dart';
import '../services/asset_report_service.dart';
import '../services/format_service.dart';
import '../widgets/app_update_dialog.dart';
import '../widgets/expiry_notifications_panel.dart';

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  final AssetReportService _assetReportService = AssetReportService();
  Map<String, dynamic>? _expiryData;
  Map<String, dynamic>? _companySummary;
  bool _isLoadingExpiries = false;
  bool _isLoadingSummary = false;
  int? _lastLoadedCompanyId;
  bool _loadedOnce = false;
  bool _checkedOnboarding = false;
  VoidCallback? _syncListener;

  @override
  void initState() {
    super.initState();
    _syncListener = () {
      if (mounted) {
        _loadExpiryNotifications();
        _loadCompanySummary();
      }
    };
    SyncService.dataChangeNotifier.addListener(_syncListener!);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        checkAndPromptForAppUpdate(context);
        final cp = Provider.of<CompanyProvider>(context, listen: false);
        if (!_checkedOnboarding) {
          _checkedOnboarding = true;
          DevicePermissionOnboardingDialog.maybeShowOnFirstLogin(
            context,
            username: cp.currentUsername,
          );
        }
      }
    });
  }

  @override
  void dispose() {
    if (_syncListener != null) {
      SyncService.dataChangeNotifier.removeListener(_syncListener!);
    }
    super.dispose();
  }

  bool _canViewAssetExpiries(CompanyProvider company) {
    return company.hasSuperAdminAuthority ||
        company.isSuperAdmin ||
        company.hasPermission('assets.expiry_notifications', 'view') ||
        company.hasPermission('assets.reminders', 'view');
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final company = Provider.of<CompanyProvider>(context);
    final cid = company.currentCompanyId;
    if (!_loadedOnce || _lastLoadedCompanyId != cid) {
      _loadedOnce = true;
      _lastLoadedCompanyId = cid;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _loadCompanySummary();
        if (_canViewAssetExpiries(company)) {
          _loadExpiryNotifications();
        }
      });
    }
  }

  Future<void> _loadCompanySummary() async {
    if (!mounted) return;
    final company = Provider.of<CompanyProvider>(context, listen: false);
    final cid = company.currentCompanyId;
    if (cid == null) return;
    setState(() => _isLoadingSummary = true);
    try {
      final api = Provider.of<ApiService>(context, listen: false);
      final data = await api.getCompanyDashboardSummary(companyId: cid);
      if (!mounted) return;
      setState(() {
        if (data != null) _companySummary = data;
        _isLoadingSummary = false;
      });
    } catch (_) {
      if (mounted) setState(() => _isLoadingSummary = false);
    }
  }

  Future<void> _loadExpiryNotifications() async {
    if (!mounted) return;
    final company = Provider.of<CompanyProvider>(context, listen: false);
    if (!_canViewAssetExpiries(company)) return;

    setState(() => _isLoadingExpiries = true);
    final todayStr = DateFormat('yyyy-MM-dd').format(DateTime.now());
    final res = await _assetReportService.getExpiryNotifications(
      maxDaysAhead: 31,
      referenceDate: todayStr,
    );
    if (!mounted) return;
    setState(() {
      if (res != null) _expiryData = res;
      _isLoadingExpiries = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final company = Provider.of<CompanyProvider>(context);
    final canViewAssets = _canViewAssetExpiries(company);
    final totalAlerts = (_expiryData?['total_alerts'] as num?)?.toInt() ?? 0;

    return CustomScaffold(
      title: "Dashboard",
      actions: [
        if (canViewAssets)
          IconButton(
            tooltip: 'Expiry Date Notifications',
            onPressed: () => ExpiryNotificationsPanel.showFullDialog(
              context,
              expiryData: _expiryData,
              onRefresh: _loadExpiryNotifications,
              onAssetUpdated: _loadExpiryNotifications,
            ),
            icon: Stack(
              clipBehavior: Clip.none,
              children: [
                Icon(
                  totalAlerts > 0 ? Icons.notifications_active : Icons.notifications_outlined,
                ),
                if (totalAlerts > 0)
                  Positioned(
                    right: -6,
                    top: -4,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                      decoration: BoxDecoration(
                        color: Colors.red.shade600,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      constraints: const BoxConstraints(minWidth: 16, minHeight: 16),
                      child: Text(
                        totalAlerts > 99 ? '99+' : '$totalAlerts',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 9.5,
                          fontWeight: FontWeight.bold,
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ),
              ],
            ),
          ),
      ],
      body: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final int crossAxisCount = width > 900 ? 3 : (width > 600 ? 3 : 2);
          final textScale = MediaQuery.textScalerOf(context).scale(1.0).clamp(1.0, 1.5);
          final double baseRatio = width > 900 ? 1.4 : (width > 600 ? 1.25 : 1.05);
          final double childAspectRatio = (baseRatio / textScale).clamp(0.75, 1.4);

          return RefreshIndicator(
            onRefresh: _loadExpiryNotifications,
            child: SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(16.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const AppUpdateBanner(),
                  _buildSyncDatabaseBanner(context),
                  _buildCompanyKpiSummarySection(context, company),
                  if (canViewAssets && totalAlerts > 0) ...[
                    const SizedBox(height: 12),
                    ExpiryNotificationsPanel(
                      expiryData: _expiryData,
                      isLoading: _isLoadingExpiries,
                      onRefresh: _loadExpiryNotifications,
                      onAssetUpdated: _loadExpiryNotifications,
                    ),
                  ],
                  const SizedBox(height: 14),
                  Builder(
                    builder: (context) {
                      final company = Provider.of<CompanyProvider>(context);
                    final List<Widget> permittedCards = [];

                    if (company.hasPermission('hr', 'read') || company.hasModuleAccess('hr')) {
                      permittedCards.add(_buildCard(
                        context,
                        "HR & Payroll",
                        Icons.people,
                        const HrEmployeesScreen(),
                        subtitle: "Employees, attendance, job work & payroll",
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
                        company.hasPermission('production', 'read') ||
                        company.hasPermission('inventory', 'read') ||
                        company.hasModuleAccess('sales') ||
                        company.hasModuleAccess('billing') ||
                        company.hasModuleAccess('purchases') ||
                        company.hasModuleAccess('production')) {
                      permittedCards.add(_buildCard(
                        context,
                        "Billing & Operations",
                        Icons.point_of_sale,
                        const BillingScreen(),
                        subtitle: "Purchases, production & sales",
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
                                Icon(
                                  Icons.shield_outlined,
                                  size: 54,
                                  color: Theme.of(context).brightness == Brightness.dark
                                      ? Colors.grey.shade500
                                      : Colors.grey.shade400,
                                ),
                                const SizedBox(height: 14),
                                Text(
                                  'No Permitted Home Modules',
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.bold,
                                    color: Theme.of(context).colorScheme.onSurface,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  'Your assigned role (${company.currentRole ?? "User"}) has no active permissions for home modules. Please contact an administrator.',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: Theme.of(context).brightness == Brightness.dark
                                        ? Colors.grey.shade300
                                        : Colors.grey.shade600,
                                  ),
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
        final isDark = Theme.of(context).brightness == Brightness.dark;
        final isSyncing = status == SyncStatus.syncing;
        final isError = status == SyncStatus.error;
        final isOffline = status == SyncStatus.offline;

        Color bannerColor;
        Color borderColor;
        IconData statusIcon;
        String statusLabel;

        if (isSyncing) {
          bannerColor = isDark ? Colors.blue.withValues(alpha: 0.16) : Colors.blue.shade50;
          borderColor = isDark ? Colors.blue.shade400.withValues(alpha: 0.45) : Colors.blue.shade200;
          statusIcon = Icons.sync;
          statusLabel = "Syncing with Cloud Database...";
        } else if (isError) {
          bannerColor = isDark ? Colors.amber.withValues(alpha: 0.16) : Colors.amber.shade50;
          borderColor = isDark ? Colors.amber.shade400.withValues(alpha: 0.45) : Colors.amber.shade300;
          statusIcon = Icons.warning_amber_rounded;
          statusLabel = "Sync issue - Tap Sync Now to retry";
        } else if (isOffline) {
          bannerColor = isDark ? Colors.orange.withValues(alpha: 0.16) : Colors.orange.shade50;
          borderColor = isDark ? Colors.orange.shade400.withValues(alpha: 0.45) : Colors.orange.shade300;
          statusIcon = Icons.cloud_off;
          statusLabel = "Offline - No Internet Connection";
        } else {
          bannerColor = isDark ? Colors.teal.withValues(alpha: 0.16) : Colors.teal.shade50;
          borderColor = isDark ? Colors.teal.shade300.withValues(alpha: 0.45) : Colors.teal.shade200;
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
                  : Icon(statusIcon, color: Theme.of(context).colorScheme.primary, size: 26),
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
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    ValueListenableBuilder<DateTime?>(
                      valueListenable: SyncService.lastSyncTime,
                      builder: (context, lastSync, _) {
                        final timeStr = lastSync != null
                            ? FormatService.formatDateTime(lastSync)
                            : 'Live';
                        return Text(
                          "Direct Cloud Database • $timeStr",
                          style: TextStyle(
                            fontSize: 11,
                            color: isDark ? Colors.grey.shade300 : Colors.grey.shade700,
                          ),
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

  Widget _buildCompanyKpiSummarySection(
    BuildContext context,
    CompanyProvider company,
  ) {
    final summary = _companySummary;
    final showOrgBtn = company.isOrgAdmin || company.hasSuperAdminAuthority;
    if (summary == null && !_isLoadingSummary && !showOrgBtn) {
      return const SizedBox.shrink();
    }
    final fin = summary?['finance'] is Map ? Map<String, dynamic>.from(summary!['finance']) : null;
    final hr = summary?['hr'] is Map ? Map<String, dynamic>.from(summary!['hr']) : null;
    final inv = summary?['inventory'] is Map ? Map<String, dynamic>.from(summary!['inventory']) : null;
    final ast = summary?['assets'] is Map ? Map<String, dynamic>.from(summary!['assets']) : null;

    final tiles = <Widget>[
      if (fin != null)
        _buildMiniKpiCard(
          'Sales / Outstanding',
          FormatService.formatCurrency(fin['sales_total'] ?? 0),
          'Due: ${FormatService.formatCurrency(fin['sales_outstanding'] ?? 0)}',
          Icons.trending_up,
          Colors.green.shade700,
        ),
      if (fin != null)
        _buildMiniKpiCard(
          'Purchases / Cash & Bank',
          FormatService.formatCurrency(fin['purchases_total'] ?? 0),
          'Cash & Bank: ${FormatService.formatCurrency(fin['cash_bank_balance'] ?? 0)}',
          Icons.account_balance_wallet,
          Colors.teal.shade700,
        ),
      if (hr != null)
        _buildMiniKpiCard(
          'HR & Payroll',
          '${hr['active_employees'] ?? 0} Employees',
          'Present today: ${hr['present_today'] ?? 0} • Payroll Due: ${FormatService.formatCurrency(hr['payroll_balance_due'] ?? 0)}',
          Icons.people,
          Colors.indigo.shade700,
        ),
      if (inv != null)
        _buildMiniKpiCard(
          'Inventory & Production',
          '${inv['products_count'] ?? 0} Products',
          'Stock: ${FormatService.formatNumber(inv['total_primary_stock'] ?? 0)} • Month Prod: ${inv['production_entries_this_month'] ?? 0}',
          Icons.inventory_2,
          Colors.blueGrey.shade700,
        ),
      if (ast != null)
        _buildMiniKpiCard(
          'Assets & Compliance',
          '${ast['total_assets'] ?? 0} Assets',
          'Maint: ${ast['under_maintenance'] ?? 0} • Alerts: ${ast['expiring_or_expired_docs'] ?? 0}',
          Icons.precision_manufacturing,
          Colors.deepOrange.shade700,
        ),
    ];

    if (tiles.isEmpty && !showOrgBtn) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Company Overview',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
              ),
              if (showOrgBtn)
                TextButton.icon(
                  icon: const Icon(Icons.domain_verification_outlined, size: 17),
                  label: const Text('Organization Dashboard'),
                  onPressed: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const OrganizationDashboardScreen()),
                    );
                  },
                ),
            ],
          ),
          if (_isLoadingSummary && tiles.isEmpty)
            const LinearProgressIndicator(minHeight: 2)
          else if (tiles.isNotEmpty)
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: tiles,
            ),
        ],
      ),
    );
  }

  Widget _buildMiniKpiCard(
    String title,
    String value,
    String subtitle,
    IconData icon,
    Color color,
  ) {
    return SizedBox(
      width: 245,
      child: Card(
        elevation: 1,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              CircleAvatar(
                radius: 17,
                backgroundColor: color.withValues(alpha: 0.12),
                child: Icon(icon, size: 18, color: color),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: TextStyle(fontSize: 11, color: Colors.grey.shade700)),
                    Text(
                      value,
                      style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.bold, color: color),
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      subtitle,
                      style: TextStyle(fontSize: 10.5, color: Colors.grey.shade600),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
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
        company.isSuperAdmin ||
        company.hasPermission(requiredModule, 'read') ||
        company.hasModuleAccess(requiredModule);

    final isDark = theme.brightness == Brightness.dark;
    return Card(
      elevation: isDark ? 1 : 2,
      shadowColor: Colors.black12,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: hasAccess
              ? (isDark ? Colors.white12 : Colors.grey.shade200)
              : (isDark ? Colors.red.shade400.withValues(alpha: 0.45) : Colors.red.shade100),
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
                  clipBehavior: Clip.none,
                  alignment: Alignment.center,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(9),
                      decoration: BoxDecoration(
                        color: hasAccess
                            ? theme.colorScheme.primary.withValues(alpha: isDark ? 0.18 : 0.08)
                            : (isDark ? Colors.white10 : Colors.grey.shade200),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        icon,
                        size: 26,
                        color: hasAccess
                            ? theme.colorScheme.primary
                            : (isDark ? Colors.grey.shade400 : Colors.grey),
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
                    color: hasAccess
                        ? theme.colorScheme.onSurface
                        : (isDark ? Colors.grey.shade400 : Colors.grey.shade700),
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
                      color: hasAccess
                          ? (isDark ? Colors.grey.shade300 : Colors.grey.shade600)
                          : Colors.red.shade400,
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

