import os

FRONTEND_DIR = r"c:\work\SampleApps\ssms_account_manager\frontend"

def update_api():
    path = os.path.join(FRONTEND_DIR, "lib", "services", "api_service.dart")
    with open(path, "r", encoding="utf-8") as f:
        content = f.read()

    # In getVehicleById
    old_load = """    // Load maintenance
    final maintenance = await db.query(
      'asset_maintenance',
      where: 'asset_id = ?',
      whereArgs: [assetId],
      orderBy: 'maintenance_date DESC, id DESC',
    );
    result['maintenance'] = maintenance;

    // Load documents
    final docs = await db.query(
      'asset_documents',
      where: 'asset_id = ?',
      whereArgs: [assetId],
      orderBy: 'id DESC',
    );
    result['documents'] = docs;"""
    
    new_load = """    // Load maintenance
    final maintenance = await db.query(
      'vehicle_maintenance_records',
      where: 'vehicle_id = ?',
      whereArgs: [vehicleId],
      orderBy: 'maintenance_date DESC, id DESC',
    );
    result['maintenance'] = maintenance;

    // Load documents
    final docs = await db.query(
      'vehicle_documents',
      where: 'vehicle_id = ?',
      whereArgs: [vehicleId],
      orderBy: 'id DESC',
    );
    result['documents'] = docs;"""
    
    if old_load in content:
        content = content.replace(old_load, new_load)
        with open(path, "w", encoding="utf-8") as f:
            f.write(content)
        print("Updated getVehicleById in api_service.dart")
    else:
        print("Could not find old_load")

if __name__ == "__main__":
    update_api()
