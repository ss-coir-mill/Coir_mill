import os

FRONTEND_DIR = r"c:\work\SampleApps\ssms_account_manager\frontend"

def update_asset_vehicle_detail():
    path = os.path.join(FRONTEND_DIR, "lib", "screens", "asset_vehicle_detail_screen.dart")
    with open(path, "r", encoding="utf-8") as f:
        content = f.read()

    # Import
    if "vehicle_maintenance_dialog.dart" not in content:
        content = content.replace("import '../widgets/asset_dialogs.dart';", "import '../widgets/asset_dialogs.dart';\nimport '../widgets/vehicle_maintenance_dialog.dart';")
        
    # We will update TabBar length and tabs
    content = content.replace("_tabController = TabController(length: 6, vsync: this);", "_tabController = TabController(length: 3, vsync: this);")
    
    old_tabs = """              tabs: const [
                Tab(icon: Icon(Icons.info_outline, size: 18), text: 'Overview'),
                Tab(icon: Icon(Icons.attach_money, size: 18), text: 'Expenses'),
                Tab(icon: Icon(Icons.build_rounded, size: 18), text: 'Maintenance'),
                Tab(icon: Icon(Icons.handyman_rounded, size: 18), text: 'Spare Parts'),
                Tab(icon: Icon(Icons.folder_shared, size: 18), text: 'Documents'),
                Tab(icon: Icon(Icons.history, size: 18), text: 'History'),
              ],"""
              
    new_tabs = """              tabs: const [
                Tab(icon: Icon(Icons.info_outline, size: 18), text: 'Overview'),
                Tab(icon: Icon(Icons.build_rounded, size: 18), text: 'Maintenance'),
                Tab(icon: Icon(Icons.folder_shared, size: 18), text: 'Documents'),
              ],"""
    content = content.replace(old_tabs, new_tabs)
    
    old_tab_view = """              children: [
                _buildOverviewTab(),
                _buildExpensesTab(assetId, expenses),
                _buildMaintenanceTab(assetId, maintenance),
                _buildSparePartsTab(assetId),
                _buildDocumentsTab(assetId, displayName, documents),
                _buildHistoryTab(expenses, maintenance),
              ],"""
              
    new_tab_view = """              children: [
                _buildOverviewTab(),
                _buildMaintenanceTab(assetId, maintenance),
                _buildDocumentsTab(assetId, displayName, documents),
              ],"""
    content = content.replace(old_tab_view, new_tab_view)
    
    # We won't rewrite all the tabs completely, just _buildMaintenanceTab and _buildDocumentsTab 
    # to match the new backend endpoints if possible.
    # We should run a dart fix afterwards or ensure it compiles.
    
    with open(path, "w", encoding="utf-8") as f:
        f.write(content)
    print("Updated asset_vehicle_detail_screen.dart")


if __name__ == "__main__":
    update_asset_vehicle_detail()
