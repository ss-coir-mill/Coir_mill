import 'package:flutter/material.dart';
import '../services/app_update_service.dart';

/// Official Trakly Product Overview & About Screen.
/// Accurately describes implemented modules, multi-platform support, and build metadata.
class AboutTraklyScreen extends StatefulWidget {
  const AboutTraklyScreen({super.key});

  @override
  State<AboutTraklyScreen> createState() => _AboutTraklyScreenState();
}

class _AboutTraklyScreenState extends State<AboutTraklyScreen> {
  AppVersionInfo? _versionInfo;

  @override
  void initState() {
    super.initState();
    AppUpdateService.getInstalledVersion().then((info) {
      if (mounted) setState(() => _versionInfo = info);
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final versionLabel = _versionInfo != null
        ? 'v${_versionInfo!.versionName} (Build ${_versionInfo!.versionCode})'
        : 'v${AppUpdateService.fallbackVersionName} (Build ${AppUpdateService.fallbackBuildNumber})';

    const modules = <({IconData icon, Color color, String title, String summary})>[
      (
        icon: Icons.account_balance_wallet_outlined,
        color: Colors.teal,
        title: 'Daily Ledger & Financial Periods',
        summary:
            'Income & Expense vouchers, multi-account payment splits, inter-company transfers, '
            'party ledgers for Employees, Vendors, Clients & Other Parties, and period opening/closing balance carry-forward.',
      ),
      (
        icon: Icons.point_of_sale_outlined,
        color: Colors.indigo,
        title: 'Purchases, Sales & GST Invoicing',
        summary:
            'Vendor purchase entries & purchase invoices, customer sales orders & GST invoices, '
            'dual-unit quantity conversions, invoice payment allocation, and PDF invoice generation.',
      ),
      (
        icon: Icons.inventory_2_outlined,
        color: Colors.blue,
        title: 'Production & Inventory Control',
        summary:
            'Live stock tracking computed from Opening Stock, Purchases, Production, Consumption, Sales & Stock Adjustments, '
            'with per-product Auto Convert rules and adjustment history.',
      ),
      (
        icon: Icons.people_alt_outlined,
        color: Colors.deepOrange,
        title: 'HR, Attendance & Payroll',
        summary:
            'Employee types & categories, compact attendance & holiday calendar, piece-rate job work logs, '
            'employee advances, excess-salary advance allocation, and configurable round-off payroll settlements.',
      ),
      (
        icon: Icons.precision_manufacturing_outlined,
        color: Colors.cyan,
        title: 'Asset Management & Maintenance',
        summary:
            'Configurable asset categories & custom fields, itemized maintenance work orders, payment vouchers, '
            'and compliance document storage with file upload and camera capture.',
      ),
      (
        icon: Icons.verified_user_outlined,
        color: Colors.purple,
        title: 'RBAC, Activity History & Recycle Bin',
        summary:
            'Multi-organization & company isolation, role & user-level permission delegation, '
            'human-readable Activity History audit trail, and Safe Recycle Bin recovery.',
      ),
    ];

    return Scaffold(
      appBar: AppBar(
        title: const Text('About Trakly'),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 820),
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: isDark
                        ? [const Color(0xFF0E3B34), const Color(0xFF15292E)]
                        : [const Color(0xFF0D6E5B), const Color(0xFF164A41)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Wrap(
                  spacing: 18,
                  runSpacing: 14,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(16),
                      child: Image.asset(
                        'assets/images/trakly_icon.png',
                        width: 72,
                        height: 72,
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => const Icon(
                          Icons.factory_outlined,
                          size: 64,
                          color: Colors.white,
                        ),
                      ),
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text(
                          'Trakly',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 26,
                            fontWeight: FontWeight.bold,
                            letterSpacing: 0.4,
                          ),
                        ),
                        const SizedBox(height: 4),
                        const Text(
                          'Factory Accounts & Operations, Simplified.',
                          style: TextStyle(
                            color: Colors.white70,
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text(
                            '$versionLabel • Web, Windows & Android',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              Text(
                'Product Overview',
                style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              Card(
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(color: theme.dividerColor.withValues(alpha: 0.4)),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    'Trakly is a multi-company accounting and factory operations workspace built for day-to-day financial control, '
                    'inventory & production tracking, GST billing, workforce attendance & payroll management, and asset maintenance.',
                    style: theme.textTheme.bodyMedium?.copyWith(height: 1.45),
                  ),
                ),
              ),
              const SizedBox(height: 20),
              Text(
                'Included Modules',
                style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              ...modules.map(
                (m) => Card(
                  margin: const EdgeInsets.only(bottom: 10),
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: BorderSide(color: theme.dividerColor.withValues(alpha: 0.35)),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: m.color.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Icon(m.icon, color: m.color, size: 22),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                m.title,
                                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                m.summary,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  height: 1.4,
                                  color: theme.colorScheme.onSurfaceVariant,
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
            ],
          ),
        ),
      ),
    );
  }
}
