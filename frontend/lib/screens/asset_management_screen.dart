import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/api_service.dart';
import '../widgets/custom_scaffold.dart';
import 'vehicle_management_screen.dart';
import 'machine_management_screen.dart';
import 'spare_parts_management_screen.dart';

class AssetManagementScreen extends StatefulWidget {
  const AssetManagementScreen({super.key});

  @override
  State<AssetManagementScreen> createState() => _AssetManagementScreenState();
}

class _AssetManagementScreenState extends State<AssetManagementScreen> {
  bool _isLoading = true;
  Map<String, dynamic> _summary = {};
  List<Map<String, dynamic>> _upcomingMaintenance = [];

  @override
  void initState() {
    super.initState();
    _loadSummary();
  }

  Future<void> _loadSummary() async {
    setState(() => _isLoading = true);
    final api = Provider.of<ApiService>(context, listen: false);

    await api.loadAppConfigurationsCache();

    try {
      final summary = await api.getAssetDashboardSummary();
      final upcoming = await api.getUpcomingMaintenance();

      if (mounted) {
        setState(() {
          _summary = summary;
          _upcomingMaintenance = upcoming;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isLoading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error loading asset summary: $e')),
        );
      }
    }
  }

  Color _getStatusColor(String status) {
    switch (status.toLowerCase()) {
      case 'active':
      case 'operational':
      case 'completed':
        return Colors.green;
      case 'in maintenance':
      case 'under maintenance':
      case 'due soon':
        return Colors.orange;
      case 'breakdown':
      case 'overdue':
      case 'inactive':
        return Colors.red;
      case 'scheduled':
        return Colors.blue;
      case 'idle':
        return Colors.grey;
      default:
        return Colors.teal;
    }
  }

  @override
  Widget build(BuildContext context) {
    final currency = "₹";
    final totalVehicles = _summary['total_vehicles'] ?? 0;
    final totalMachines = _summary['total_machines'] ?? 0;
    final monthlyVehicleExp =
        ((_summary['monthly_vehicle_expense'] ?? 0.0) as num).toDouble();
    final monthlyMachineExp =
        ((_summary['monthly_machine_expense'] ?? 0.0) as num).toDouble();
    final vehicleMaintCost = ((_summary['total_repair_expense'] ?? 0.0) as num)
        .toDouble();
    final machineMaintCost =
        ((_summary['total_maintenance_expense'] ?? 0.0) as num).toDouble();
    final totalAssetExp = ((_summary['total_expenses'] ?? 0.0) as num)
        .toDouble();

    return CustomScaffold(
      title: "Asset Management",
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _loadSummary,
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                physics: const AlwaysScrollableScrollPhysics(),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Top Hub Cards: Vehicle Management & Machine Management
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final isNarrow = constraints.maxWidth < 750;
                        if (isNarrow) {
                          return Column(
                            children: [
                              _buildModuleCard(
                                title: "Vehicle Management",
                                icon: Icons.local_shipping,
                                color: Colors.teal,
                                subtitle:
                                    "Manage vehicles, expenses, repairs, maintenance and documents.",
                                buttonLabel: "Open Vehicles",
                                countText: "$totalVehicles Registered",
                                onTap: () async {
                                  await Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) =>
                                          const VehicleManagementScreen(),
                                    ),
                                  );
                                  _loadSummary();
                                },
                              ),
                              const SizedBox(height: 12),
                              _buildModuleCard(
                                title: "Machine Management",
                                icon: Icons.precision_manufacturing,
                                color: Colors.blue.shade700,
                                subtitle:
                                    "Manage coir mill machines, repairs, maintenance and documents.",
                                buttonLabel: "Open Machines",
                                countText: "$totalMachines Registered",
                                onTap: () async {
                                  await Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) =>
                                          const MachineManagementScreen(),
                                    ),
                                  );
                                  _loadSummary();
                                },
                              ),
                            ],
                          );
                        }
                        return Row(
                          children: [
                            Expanded(
                              child: _buildModuleCard(
                                title: "Vehicle Management",
                                icon: Icons.local_shipping,
                                color: Colors.teal,
                                subtitle:
                                    "Manage vehicles, expenses, repairs, maintenance and documents.",
                                buttonLabel: "Open Vehicles",
                                countText: "$totalVehicles Registered",
                                onTap: () async {
                                  await Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) =>
                                          const VehicleManagementScreen(),
                                    ),
                                  );
                                  _loadSummary();
                                },
                              ),
                            ),
                            const SizedBox(width: 16),
                            Expanded(
                              child: _buildModuleCard(
                                title: "Machine Management",
                                icon: Icons.precision_manufacturing,
                                color: Colors.blue.shade700,
                                subtitle:
                                    "Manage coir mill machines, repairs, maintenance and documents.",
                                buttonLabel: "Open Machines",
                                countText: "$totalMachines Registered",
                                onTap: () async {
                                  await Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) =>
                                          const MachineManagementScreen(),
                                    ),
                                  );
                                  _loadSummary();
                                },
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 12),
                    // Spare Parts Management
                    _buildModuleCard(
                      title: "Spare Parts Master",
                      icon: Icons.build_circle,
                      color: Colors.deepOrange.shade600,
                      subtitle:
                          "Manage spare part categories and parts for Vehicles and Machines.",
                      buttonLabel: "Manage Spare Parts",
                      countText: "Categories & Parts",
                      onTap: () async {
                        await Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => const SparePartsManagementScreen(),
                          ),
                        );
                      },
                    ),
                    const SizedBox(height: 24),

                    // Section Title: High Level Asset Summary
                    Text(
                      "High-Level Asset Overview",
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 12),

                    // High Level Summary Cards
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final isNarrow = constraints.maxWidth < 650;
                        return GridView.count(
                          crossAxisCount: isNarrow ? 2 : 4,
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          childAspectRatio: 1.8,
                          crossAxisSpacing: 12,
                          mainAxisSpacing: 12,
                          children: [
                            _buildSummaryKpiCard(
                              "Total Vehicles",
                              "$totalVehicles",
                              Icons.directions_car,
                              Colors.teal,
                            ),
                            _buildSummaryKpiCard(
                              "Vehicle Exp (Mo)",
                              "$currency${monthlyVehicleExp.toStringAsFixed(2)}",
                              Icons.local_gas_station,
                              Colors.indigo,
                            ),
                            _buildSummaryKpiCard(
                              "Total Machines",
                              "$totalMachines",
                              Icons.precision_manufacturing,
                              Colors.blue,
                            ),
                            _buildSummaryKpiCard(
                              "Machine Exp (Mo)",
                              "$currency${monthlyMachineExp.toStringAsFixed(2)}",
                              Icons.settings,
                              Colors.deepPurple,
                            ),
                            _buildSummaryKpiCard(
                              "Repair Expenses",
                              "$currency${vehicleMaintCost.toStringAsFixed(2)}",
                              Icons.handyman,
                              Colors.red.shade700,
                            ),
                            _buildSummaryKpiCard(
                              "Maintenance Cost",
                              "$currency${machineMaintCost.toStringAsFixed(2)}",
                              Icons.build_circle,
                              Colors.amber.shade800,
                            ),
                            _buildSummaryKpiCard(
                              "Total Asset Expense",
                              "$currency${totalAssetExp.toStringAsFixed(2)}",
                              Icons.account_balance_wallet,
                              Colors.green.shade800,
                            ),
                            _buildSummaryKpiCard(
                              "Pending Services",
                              "${_upcomingMaintenance.length}",
                              Icons.alarm,
                              _upcomingMaintenance.any(
                                    (m) => m['status'] == 'Overdue',
                                  )
                                  ? Colors.red
                                  : Colors.orange,
                            ),
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 28),

                    // Upcoming Maintenance Schedule Alerts
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Row(
                          children: [
                            const Icon(
                              Icons.notifications_active,
                              color: Colors.orange,
                            ),
                            const SizedBox(width: 8),
                            Text(
                              "Maintenance Alerts & Schedules",
                              style: Theme.of(context).textTheme.titleLarge
                                  ?.copyWith(fontWeight: FontWeight.bold),
                            ),
                          ],
                        ),
                        Text(
                          "${_upcomingMaintenance.length} Pending",
                          style: TextStyle(
                            color: Colors.grey.shade700,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),

                    if (_upcomingMaintenance.isEmpty)
                      Card(
                        elevation: 1,
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Center(
                            child: Column(
                              children: [
                                Icon(
                                  Icons.check_circle_outline,
                                  size: 48,
                                  color: Colors.green.shade600,
                                ),
                                const SizedBox(height: 8),
                                const Text(
                                  "All vehicle and machine maintenance schedules are up to date!",
                                  style: TextStyle(
                                    fontWeight: FontWeight.w500,
                                    fontSize: 15,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      )
                    else
                      ListView.builder(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        itemCount: _upcomingMaintenance.length,
                        itemBuilder: (context, index) {
                          final item = _upcomingMaintenance[index];
                          final status = item['status'] ?? 'Scheduled';
                          final color = _getStatusColor(status);
                          final isVehicle = item['asset_type'] == 'VEHICLE';

                          return Card(
                            margin: const EdgeInsets.only(bottom: 8),
                            elevation: 1,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                              side: BorderSide(
                                color: color.withOpacity(0.4),
                                width: 1.5,
                              ),
                            ),
                            child: ListTile(
                              leading: CircleAvatar(
                                backgroundColor: color.withOpacity(0.15),
                                child: Icon(
                                  isVehicle
                                      ? Icons.directions_car
                                      : Icons.precision_manufacturing,
                                  color: color,
                                ),
                              ),
                              title: Row(
                                children: [
                                  Text(
                                    "${item['title']} - ${item['asset_name']}",
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: Colors.grey.shade200,
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: Text(
                                      isVehicle ? "Vehicle" : "Machine",
                                      style: const TextStyle(fontSize: 11),
                                    ),
                                  ),
                                ],
                              ),
                              subtitle: Text(
                                "Next Due: ${item['next_due_date'] ?? 'N/A'}"
                                "${item['next_due_km'] != null && (item['next_due_km'] as num) > 0 ? ' | Due at: ${item['next_due_km']} KM' : ''}"
                                "${item['next_due_hours'] != null && (item['next_due_hours'] as num) > 0 ? ' | Due at: ${item['next_due_hours']} Hrs' : ''}",
                              ),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 4,
                                    ),
                                    decoration: BoxDecoration(
                                      color: color.withOpacity(0.2),
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: Text(
                                      status,
                                      style: TextStyle(
                                        color: color,
                                        fontWeight: FontWeight.bold,
                                        fontSize: 11,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  ElevatedButton(
                                    onPressed: () async {
                                      final api = Provider.of<ApiService>(
                                        context,
                                        listen: false,
                                      );
                                      await api
                                          .updateAssetMaintenance(item['id'], {
                                            'status': 'Completed',
                                            'performed_date': DateTime.now()
                                                .toIso8601String()
                                                .split('T')
                                                .first,
                                          });
                                      _loadSummary();
                                    },
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: Colors.teal,
                                      foregroundColor: Colors.white,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 6,
                                      ),
                                    ),
                                    child: const Text(
                                      "Done",
                                      style: TextStyle(fontSize: 11),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                  ],
                ),
              ),
            ),
    );
  }

  Widget _buildModuleCard({
    required String title,
    required IconData icon,
    required Color color,
    required String subtitle,
    required String buttonLabel,
    required String countText,
    required VoidCallback onTap,
  }) {
    return Card(
      elevation: 3,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: color.withOpacity(0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(icon, color: color, size: 32),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 18,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        countText,
                        style: TextStyle(
                          color: color,
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              subtitle,
              style: TextStyle(
                color: Colors.grey.shade700,
                fontSize: 13,
                height: 1.3,
              ),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: onTap,
                icon: const Icon(Icons.arrow_forward, size: 18),
                label: Text(
                  buttonLabel,
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: color,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSummaryKpiCard(
    String title,
    String value,
    IconData icon,
    Color color,
  ) {
    return Card(
      elevation: 2,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: color.withOpacity(0.12),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(icon, color: color, size: 24),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    value,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: color,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 11,
                      color: Colors.grey.shade700,
                      fontWeight: FontWeight.w500,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
