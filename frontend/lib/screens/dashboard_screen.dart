import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/api_service.dart';
import '../widgets/custom_scaffold.dart';
import 'login_screen.dart';
import 'config_screen.dart';
import 'hr_screen.dart';
import 'inventory_screen.dart';
import 'billing_screen.dart';
import 'vehicle_management_screen.dart';
import 'factory_management_screen.dart';
import 'asset_management_screen.dart';
import 'product_screen.dart';
import 'daily_ledger_screen.dart';

class DashboardScreen extends StatelessWidget {
  const DashboardScreen({super.key});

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
                      const VehicleManagementScreen(),
                      subtitle: "Vehicles, fuel, repairs & documents",
                    ),
                    _buildCard(
                      context,
                      "Factory Management",
                      Icons.precision_manufacturing,
                      const FactoryManagementScreen(),
                      subtitle: "Factory assets & maintenance",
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
