import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/api_service.dart';
import '../widgets/custom_scaffold.dart';
import 'vehicle_management_screen.dart';
import 'factory_management_screen.dart';
import 'spare_parts_management_screen.dart';
import 'asset_vehicle_detail_screen.dart';
import 'daily_ledger_screen.dart';

class AssetManagementScreen extends StatefulWidget {
  final int initialTabIndex;
  const AssetManagementScreen({super.key, this.initialTabIndex = 0});

  @override
  State<AssetManagementScreen> createState() => _AssetManagementScreenState();
}

class _AssetManagementScreenState extends State<AssetManagementScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  bool _isLoading = true;
  Map<String, dynamic> _summary = {};
  List<Map<String, dynamic>> _upcomingMaintenance = [];
  List<Map<String, dynamic>> _statutoryAlerts = [];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 4,
      vsync: this,
      initialIndex: (widget.initialTabIndex >= 0 && widget.initialTabIndex < 4)
          ? widget.initialTabIndex
          : 0,
    );
    _loadSummary();
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _loadSummary() async {
    setState(() => _isLoading = true);
    final api = Provider.of<ApiService>(context, listen: false);

    await api.loadAppConfigurationsCache();

    try {
      final summary = await api.getAssetDashboardSummary();
      final upcoming = await api.getUpcomingMaintenance();
      final vehicles = await api.getVehicles();

      final List<Map<String, dynamic>> alerts = [];
      final now = DateTime.now();
      for (var v in vehicles) {
        final docs = (v['documents'] as List?) ?? [];
        for (var doc in docs) {
          final expStr = doc['expiry_date']?.toString();
          if (expStr != null && expStr.isNotEmpty) {
            final expDate = DateTime.tryParse(expStr);
            if (expDate != null) {
              final diff = expDate.difference(now).inDays;
              if (diff <= 30) {
                alerts.add({
                  'vehicle_id': v['id'],
                  'vehicle_number': v['vehicle_number'] ?? 'Vehicle #${v['id']}',
                  'document_type': doc['document_type'] ?? 'Compliance Doc',
                  'expiry_date': expStr,
                  'days_left': diff,
                  'is_expired': diff < 0,
                });
              }
            }
          }
        }
      }
      alerts.sort((a, b) => (a['days_left'] as int).compareTo(b['days_left'] as int));

      if (mounted) {
        setState(() {
          _summary = summary;
          _upcomingMaintenance = upcoming;
          _statutoryAlerts = alerts;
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
    return CustomScaffold(
      title: "Asset Management",
      body: Column(
        children: [
          Material(
            color: Theme.of(context).cardColor,
            elevation: 2,
            child: TabBar(
              controller: _tabController,
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              labelColor: Theme.of(context).colorScheme.primary,
              unselectedLabelColor: Colors.grey,
              indicatorColor: Theme.of(context).colorScheme.primary,
              indicatorWeight: 3,
              tabs: const [
                Tab(
                  icon: Icon(Icons.analytics_outlined),
                  text: "Overview",
                ),
                Tab(
                  icon: Icon(Icons.local_shipping),
                  text: "Vehicles",
                ),
                Tab(
                  icon: Icon(Icons.precision_manufacturing),
                  text: "Factory Machinery",
                ),
                Tab(
                  icon: Icon(Icons.build_circle),
                  text: "Spare Parts Master",
                ),
              ],
            ),
          ),
          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [
                _buildOverviewTab(),
                const VehicleManagementScreen(embedded: true),
                const FactoryManagementScreen(embedded: true),
                const SparePartsManagementScreen(embedded: true),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOverviewTab() {
    if (_isLoading) {
      return const Center(child: CircularProgressIndicator());
    }

    final currency = "₹";
    final totalVehicles = _summary['total_vehicles'] ?? 0;
    final totalMachines = _summary['total_machines'] ?? 0;
    final monthlyVehicleExp = ((_summary['vehicle_expenses_this_month'] ??
            _summary['monthly_vehicle_expense'] ??
            0.0) as num)
        .toDouble();
    final monthlyMachineExp = ((_summary['machine_expenses_this_month'] ??
            _summary['monthly_machine_expense'] ??
            0.0) as num)
        .toDouble();
    final vehicleMaintCost = ((_summary['repair_expenses'] ??
            _summary['total_repair_expense'] ??
            0.0) as num)
        .toDouble();
    final machineMaintCost = ((_summary['maintenance_expenses'] ??
            _summary['total_maintenance_expense'] ??
            0.0) as num)
        .toDouble();
    final totalAssetExp = ((_summary['total_asset_expense'] ??
            _summary['total_expenses'] ??
            0.0) as num)
        .toDouble();

    return RefreshIndicator(
      onRefresh: _loadSummary,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        physics: const AlwaysScrollableScrollPhysics(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Top Section Switcher Cards
            LayoutBuilder(
              builder: (context, constraints) {
                final isNarrow = constraints.maxWidth < 750;
                if (isNarrow) {
                  return Column(
                    children: [
                      _buildModuleCard(
                        title: "Vehicle Fleet",
                        icon: Icons.local_shipping,
                        color: Colors.teal,
                        subtitle:
                            "Fleet registry, mileage, insurance, tax, fuel, and service logs.",
                        buttonLabel: "View Vehicles Sub-section",
                        countText: "$totalVehicles Registered",
                        onTap: () => _tabController.animateTo(1),
                      ),
                      const SizedBox(height: 12),
                      _buildModuleCard(
                        title: "Factory Machinery",
                        icon: Icons.precision_manufacturing,
                        color: Colors.blue.shade700,
                        subtitle:
                            "Plant machinery, motors, maintenance logs, and breakdown reports.",
                        buttonLabel: "View Machinery Sub-section",
                        countText: "$totalMachines Registered",
                        onTap: () => _tabController.animateTo(2),
                      ),
                    ],
                  );
                }
                return Row(
                  children: [
                    Expanded(
                      child: _buildModuleCard(
                        title: "Vehicle Fleet",
                        icon: Icons.local_shipping,
                        color: Colors.teal,
                        subtitle:
                            "Fleet registry, mileage, insurance, tax, fuel, and service logs.",
                        buttonLabel: "View Vehicles Sub-section",
                        countText: "$totalVehicles Registered",
                        onTap: () => _tabController.animateTo(1),
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: _buildModuleCard(
                        title: "Factory Machinery",
                        icon: Icons.precision_manufacturing,
                        color: Colors.blue.shade700,
                        subtitle:
                            "Plant machinery, motors, maintenance logs, and breakdown reports.",
                        buttonLabel: "View Machinery Sub-section",
                        countText: "$totalMachines Registered",
                        onTap: () => _tabController.animateTo(2),
                      ),
                    ),
                  ],
                );
              },
            ),
            const SizedBox(height: 12),
            // Spare Parts Management
            _buildModuleCard(
              title: "Spare Parts Catalog & History",
              icon: Icons.build_circle,
              color: Colors.deepOrange.shade600,
              subtitle:
                  "Parts inventory, replacement consumption records, and supplier catalogs.",
              buttonLabel: "View Spare Parts Master",
              countText: "Universal Parts Directory",
              onTap: () => _tabController.animateTo(3),
            ),
            const SizedBox(height: 24),

            // High Level Asset KPI Summary
            Text(
              "High-Level Asset Overview",
              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
            ),
            const SizedBox(height: 12),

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
                      "Total Asset Spend",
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

            // Maintenance Alerts & Schedules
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
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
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
                          Expanded(
                            child: Text(
                              "${item['maintenance_type'] ?? item['title'] ?? 'Service'} - ${item['asset_name'] ?? item['asset_identifier'] ?? ''}",
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                              ),
                              overflow: TextOverflow.ellipsis,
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
                              await api.updateAssetMaintenance(item['id'], {
                                'status': 'Completed',
                                'maintenance_date': DateTime.now()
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

            const SizedBox(height: 28),
            // Fleet Statutory Compliance Reminders
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    const Icon(
                      Icons.verified_user_outlined,
                      color: Colors.blueAccent,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      "Fleet Statutory Compliance (Insurance, FC, PUC)",
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                    ),
                  ],
                ),
                Text(
                  "${_statutoryAlerts.length} Attention Required",
                  style: TextStyle(
                    color: _statutoryAlerts.any((a) => a['is_expired'] == true)
                        ? Colors.red
                        : Colors.grey.shade700,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),

            if (_statutoryAlerts.isEmpty)
              Card(
                elevation: 1,
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Center(
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.check_circle_outline,
                          size: 32,
                          color: Colors.green.shade600,
                        ),
                        const SizedBox(width: 12),
                        const Text(
                          "All fleet compliance documents (Insurance, FC, PUC) are valid!",
                          style: TextStyle(
                            fontWeight: FontWeight.w500,
                            fontSize: 14,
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
                itemCount: _statutoryAlerts.length,
                itemBuilder: (context, index) {
                  final alert = _statutoryAlerts[index];
                  final isExpired = alert['is_expired'] == true;
                  final daysLeft = alert['days_left'] as int;
                  final Color alertColor = isExpired
                      ? Colors.red
                      : (daysLeft <= 15 ? Colors.deepOrange : Colors.amber.shade800);

                  final statusLabel = isExpired
                      ? "EXPIRED (${-daysLeft} days ago)"
                      : "Expires in $daysLeft days";

                  return Card(
                    margin: const EdgeInsets.only(bottom: 8),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                      side: BorderSide(
                        color: alertColor.withOpacity(0.5),
                        width: 1.5,
                      ),
                    ),
                    child: ListTile(
                      leading: CircleAvatar(
                        backgroundColor: alertColor.withOpacity(0.15),
                        child: Icon(
                          isExpired ? Icons.warning_amber_rounded : Icons.timer,
                          color: alertColor,
                        ),
                      ),
                      title: Text(
                        "${alert['vehicle_number']} • ${alert['document_type']}",
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      subtitle: Text(
                        "Expiry Date: ${alert['expiry_date']} • Status: $statusLabel",
                        style: TextStyle(color: alertColor, fontWeight: FontWeight.w600, fontSize: 12),
                      ),
                      trailing: ElevatedButton(
                        onPressed: () async {
                          await Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => AssetVehicleDetailScreen(
                                vehicleId: alert['vehicle_id'] as int,
                              ),
                            ),
                          );
                          _loadSummary();
                        },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: alertColor,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                        ),
                        child: const Text("Renew / View", style: TextStyle(fontSize: 11)),
                      ),
                    ),
                  );
                },
              ),

            const SizedBox(height: 28),
            // Financial Ledger & Expenditure Breakdown Card
            Card(
              elevation: 2,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(
                                color: Colors.teal.shade50,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: const Icon(Icons.account_balance_wallet, color: Colors.teal),
                            ),
                            const SizedBox(width: 10),
                            Text(
                              "Financial & Daily Ledger Reconciliation",
                              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                                    fontWeight: FontWeight.bold,
                                  ),
                            ),
                          ],
                        ),
                        TextButton.icon(
                          onPressed: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(builder: (_) => const DailyLedgerScreen()),
                            );
                          },
                          icon: const Icon(Icons.open_in_new, size: 16),
                          label: const Text("Open Ledger"),
                        ),
                      ],
                    ),
                    const Divider(height: 24),
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                "Fleet Vehicle Spend",
                                style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                "$currency${monthlyVehicleExp.toStringAsFixed(2)}",
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.teal,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                "Factory Machinery Spend",
                                style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                "$currency${monthlyMachineExp.toStringAsFixed(2)}",
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.blue.shade800,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                "Total Capital / Expense",
                                style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                "$currency${totalAssetExp.toStringAsFixed(2)}",
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.black87,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: (monthlyVehicleExp + monthlyMachineExp) > 0
                            ? (monthlyVehicleExp / (monthlyVehicleExp + monthlyMachineExp))
                            : 0.5,
                        minHeight: 8,
                        backgroundColor: Colors.blue.shade200,
                        valueColor: const AlwaysStoppedAnimation<Color>(Colors.teal),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          "Vehicles: ${(monthlyVehicleExp + monthlyMachineExp) > 0 ? ((monthlyVehicleExp / (monthlyVehicleExp + monthlyMachineExp)) * 100).toStringAsFixed(0) : 50}%",
                          style: const TextStyle(fontSize: 11, color: Colors.teal, fontWeight: FontWeight.bold),
                        ),
                        Text(
                          "Machinery: ${(monthlyVehicleExp + monthlyMachineExp) > 0 ? ((monthlyMachineExp / (monthlyVehicleExp + monthlyMachineExp)) * 100).toStringAsFixed(0) : 50}%",
                          style: TextStyle(fontSize: 11, color: Colors.blue.shade800, fontWeight: FontWeight.bold),
                        ),
                      ],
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
