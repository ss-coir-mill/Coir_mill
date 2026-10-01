import os
import re

FRONTEND_DIR = r"c:\work\SampleApps\ssms_account_manager\frontend"

def update_vehicle_management_screen():
    path = os.path.join(FRONTEND_DIR, "lib", "screens", "vehicle_management_screen.dart")
    with open(path, "r", encoding="utf-8") as f:
        content = f.read()

    # Import
    if "vehicle_maintenance_dialog.dart" not in content:
        content = content.replace("import '../widgets/asset_dialogs.dart';", "import '../widgets/asset_dialogs.dart';\nimport '../widgets/vehicle_maintenance_dialog.dart';")

    # Change _vehicleExpenses etc to _vehicleMaintenance
    # In _loadAllData(), we need to call api.getVehicleMaintenances()
    if "api.getVehicleMaintenances()" not in content:
        old_load = """      List<Map<String, dynamic>> expenses = [];
      try {
        expenses = await api.getAssetExpenses(assetType: 'VEHICLE');
      } catch (e) {
        debugPrint('Error getting vehicle expenses: $e');
      }

      List<Map<String, dynamic>> maintenance = [];
      try {
        maintenance = await api.getAssetMaintenance(assetType: 'VEHICLE');
      } catch (e) {
        debugPrint('Error getting vehicle maintenance: $e');
      }

      List<Map<String, dynamic>> docs = [];
      try {
        docs = await api.getAssetDocumentsByType('VEHICLE');
      } catch (e) {
        debugPrint('Error getting vehicle documents: $e');
      }"""
        new_load = """      List<Map<String, dynamic>> maintenance = [];
      try {
        maintenance = await api.getVehicleMaintenances();
      } catch (e) {
        debugPrint('Error getting vehicle maintenance: $e');
      }"""
        content = content.replace(old_load, new_load)
        content = content.replace("_vehicleExpenses = expenses;", "")
        content = content.replace("_vehicleDocuments = docs;", "")

    # Replace the TabBarView children
    content = content.replace("_buildExpensesTab(),\n                      _buildReportsTab(),", "_buildMaintenanceTab(),\n                      _buildReportsTab(),")

    # Replace lines from 591 to 1123 (or whatever it is) with our new _buildMaintenanceTab
    # We will find where `Widget _buildExpensesTab()` starts, and where `Widget _buildReportsTab()` starts.
    start_idx = content.find("// TAB 2: VEHICLE EXPENSES")
    if start_idx == -1:
        start_idx = content.find("Widget _buildExpensesTab()")
    end_idx = content.find("Widget _buildReportsTab()")

    new_tab = """  // ===========================================================================
  // TAB 2: VEHICLE MAINTENANCE
  // ===========================================================================
  Widget _buildMaintenanceTab() {
    final filtered = _vehicleMaintenance.where((m) {
      final matchesSearch = _expenseSearch.isEmpty ||
          (m['vehicle_number']?.toString().toLowerCase().contains(_expenseSearch.toLowerCase()) ?? false) ||
          (m['vehicle_name']?.toString().toLowerCase().contains(_expenseSearch.toLowerCase()) ?? false);
      final matchesVehicle = _expenseVehicleFilter == 'All' ||
          (m['vehicle_id']?.toString() == _expenseVehicleFilter);
      return matchesSearch && matchesVehicle;
    }).toList();

    double totalAmt = 0.0;
    for (final m in filtered) {
      totalAmt += ((m['total_amount'] ?? 0.0) as num).toDouble();
    }

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            children: [
              Wrap(
                spacing: 10,
                runSpacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: 260,
                    child: TextField(
                      decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.search),
                        hintText: "Search vehicle...",
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                      onChanged: (val) => setState(() => _expenseSearch = val),
                    ),
                  ),
                  DropdownButton<String>(
                    value: _vehicleOptionsMap.containsKey(_expenseVehicleFilter) ? _expenseVehicleFilter : 'All',
                    items: _vehicleOptionsMap.entries.map((e) => DropdownMenuItem(value: e.key, child: Text(e.value))).toList(),
                    onChanged: (val) => setState(() => _expenseVehicleFilter = val ?? 'All'),
                  ),
                  ElevatedButton.icon(
                    onPressed: () async {
                      final res = await showDialog(
                        context: context,
                        builder: (_) => const VehicleMaintenanceDialog(),
                      );
                      if (res == true) _loadAllData();
                    },
                    icon: const Icon(Icons.add),
                    label: const Text("Add Maintenance"),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.teal,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: Colors.blueGrey.shade50, borderRadius: BorderRadius.circular(8)),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    Column(
                      children: [
                        const Text("Total Maintenance", style: TextStyle(color: Colors.grey, fontWeight: FontWeight.bold)),
                        Text("₹${totalAmt.toStringAsFixed(2)}", style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.blueGrey)),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: filtered.isEmpty
              ? const Center(child: Text("No maintenance records found."))
              : ListView.builder(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  itemCount: filtered.length,
                  itemBuilder: (context, index) {
                    final m = filtered[index];
                    return Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      child: ListTile(
                        leading: const CircleAvatar(backgroundColor: Colors.teal, child: Icon(Icons.build, color: Colors.white)),
                        title: Text("${m['vehicle_number']} - ${m['maintenance_date']}"),
                        subtitle: Text("Total: ₹${m['total_amount']} | Paid: ₹${m['paid_amount']} | Unpaid: ₹${m['unpaid_amount']}\\nAccount: ${m['payment_account'] ?? '-'} (${m['payment_account_type'] ?? '-'})"),
                        isThreeLine: true,
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              icon: const Icon(Icons.edit, color: Colors.blue),
                              onPressed: () async {
                                final res = await showDialog(
                                  context: context,
                                  builder: (_) => VehicleMaintenanceDialog(initialData: m),
                                );
                                if (res == true) _loadAllData();
                              },
                            ),
                            if (_userRole == 'Admin')
                              IconButton(
                                icon: const Icon(Icons.delete, color: Colors.red),
                                onPressed: () async {
                                  final confirm = await showDialog<bool>(
                                    context: context,
                                    builder: (ctx) => AlertDialog(
                                      title: const Text("Delete"),
                                      content: const Text("Are you sure?"),
                                      actions: [
                                        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text("Cancel")),
                                        ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text("Delete")),
                                      ],
                                    ),
                                  );
                                  if (confirm == true) {
                                     final api = Provider.of<ApiService>(context, listen: false);
                                     await api.deleteVehicleMaintenance(m['id']);
                                     _loadAllData();
                                  }
                                },
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  """
    if start_idx != -1 and end_idx != -1:
        content = content[:start_idx] + new_tab + content[end_idx:]
    
    with open(path, "w", encoding="utf-8") as f:
        f.write(content)
    print("Updated vehicle_management_screen.dart")


if __name__ == "__main__":
    update_vehicle_management_screen()
