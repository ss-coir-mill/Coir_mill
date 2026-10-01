import os

FRONTEND_DIR = r"c:\work\SampleApps\ssms_account_manager\frontend"

def update_detail_tabs():
    path = os.path.join(FRONTEND_DIR, "lib", "screens", "asset_vehicle_detail_screen.dart")
    with open(path, "r", encoding="utf-8") as f:
        content = f.read()

    # Import
    if "vehicle_document_dialog.dart" not in content:
        content = content.replace("import '../widgets/vehicle_maintenance_dialog.dart';", "import '../widgets/vehicle_maintenance_dialog.dart';\nimport '../widgets/vehicle_document_dialog.dart';")

    # In _loadVehicle, we need to load documents and maintenance from the new tables!
    old_load_str = """    final data = await api.getVehicleById(widget.vehicleId);"""
    
    # Wait, the _loadVehicle is calling getVehicleById(widget.vehicleId) which returns vehicle + expenses + maintenance + documents.
    # So we should modify api_service.dart getVehicleById to fetch from new tables!
    # Let's do that in a different place if needed. For now, in update_detail_tabs.py:
    
    # The new tabs
    start_idx = content.find("  // ── Expenses Tab")
    if start_idx == -1:
        start_idx = content.find("Widget _buildExpensesTab")
        
    end_idx = content.find("Widget _buildHistoryTab")
    
    new_tabs = """  // ── Maintenance Tab ───────────────────────────────────────────────────────────
  Widget _buildMaintenanceTab(int assetId, List maintenance) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('Maintenance Records (${maintenance.length})', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
              ElevatedButton.icon(
                onPressed: () {
                  showDialog(
                    context: context,
                    builder: (_) => VehicleMaintenanceDialog(preselectedVehicleId: _vehicle!['id'], onSaved: _loadVehicle),
                  );
                },
                icon: const Icon(Icons.add),
                label: const Text('Add Maintenance'),
                style: ElevatedButton.styleFrom(backgroundColor: Colors.teal.shade50),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(
            itemCount: maintenance.length,
            itemBuilder: (ctx, idx) {
              final m = maintenance[idx];
              return Card(
                margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: ListTile(
                  title: Text(m['maintenance_date'] ?? ''),
                  subtitle: Text("Total: ₹${m['total_amount']} | Paid: ₹${m['paid_amount']} | Unpaid: ₹${m['unpaid_amount']}\\nAccount: ${m['payment_account']} (${m['payment_account_type']})"),
                  trailing: IconButton(
                    icon: const Icon(Icons.edit, color: Colors.blue),
                    onPressed: () {
                      showDialog(
                        context: context,
                        builder: (_) => VehicleMaintenanceDialog(initialData: m, onSaved: _loadVehicle),
                      );
                    },
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  // ── Documents Tab ───────────────────────────────────────────────────────────
  Widget _buildDocumentsTab(int assetId, String displayName, List documents) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('Documents (${documents.length})', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
              ElevatedButton.icon(
                onPressed: () {
                  showDialog(
                    context: context,
                    builder: (_) => VehicleDocumentDialog(vehicleId: _vehicle!['id'], onSaved: _loadVehicle),
                  );
                },
                icon: const Icon(Icons.add),
                label: const Text('Add Document'),
                style: ElevatedButton.styleFrom(backgroundColor: Colors.teal.shade50),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(
            itemCount: documents.length,
            itemBuilder: (ctx, idx) {
              final d = documents[idx];
              return Card(
                margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: ListTile(
                  title: Text("${d['document_type']} - ${d['document_number'] ?? ''}"),
                  subtitle: Text("Provider: ${d['provider'] ?? ''}\\nValid: ${d['effective_date'] ?? '-'} to ${d['expiry_date'] ?? '-'}\\nStatus: ${d['status']}"),
                  trailing: IconButton(
                    icon: const Icon(Icons.edit, color: Colors.blue),
                    onPressed: () {
                      showDialog(
                        context: context,
                        builder: (_) => VehicleDocumentDialog(vehicleId: _vehicle!['id'], initialData: d, onSaved: _loadVehicle),
                      );
                    },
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
        content = content[:start_idx] + new_tabs + content[end_idx:]
        
    with open(path, "w", encoding="utf-8") as f:
        f.write(content)
    print("Updated asset_vehicle_detail_screen.dart")

if __name__ == "__main__":
    update_detail_tabs()
