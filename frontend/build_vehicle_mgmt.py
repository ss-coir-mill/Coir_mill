import os
import re

FRONTEND_DIR = r"c:\work\SampleApps\ssms_account_manager\frontend"

def apply_database_helper():
    path = os.path.join(FRONTEND_DIR, "lib", "services", "database_helper.dart")
    with open(path, "r", encoding="utf-8") as f:
        content = f.read()
    
    # We will just append the new tables creation to _createAssetManagementTables or a new method.
    new_tables_sql = """
    await db.execute('''
      CREATE TABLE IF NOT EXISTS vehicle_documents (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        vehicle_id INTEGER NOT NULL,
        document_type TEXT NOT NULL,
        provider TEXT,
        document_number TEXT,
        effective_date TEXT,
        expiry_date TEXT,
        status TEXT,
        comments TEXT,
        file_path TEXT,
        created_at TEXT,
        FOREIGN KEY (vehicle_id) REFERENCES vehicles (id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS vehicle_maintenance_records (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        vehicle_id INTEGER NOT NULL,
        maintenance_date TEXT NOT NULL,
        total_amount REAL DEFAULT 0.0,
        paid_amount REAL DEFAULT 0.0,
        unpaid_amount REAL DEFAULT 0.0,
        payment_account TEXT,
        payment_account_type TEXT,
        created_at TEXT,
        FOREIGN KEY (vehicle_id) REFERENCES vehicles (id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS vehicle_maintenance_particulars (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        maintenance_id INTEGER NOT NULL,
        type TEXT NOT NULL,
        particular TEXT,
        description TEXT,
        amount REAL DEFAULT 0.0,
        FOREIGN KEY (maintenance_id) REFERENCES vehicle_maintenance_records (id) ON DELETE CASCADE
      )
    ''');
    
    await db.execute('''
      CREATE TABLE IF NOT EXISTS vehicle_maintenance_documents (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        maintenance_id INTEGER NOT NULL,
        file_path TEXT NOT NULL,
        file_name TEXT,
        upload_date TEXT,
        FOREIGN KEY (maintenance_id) REFERENCES vehicle_maintenance_records (id) ON DELETE CASCADE
      )
    ''');
"""
    if "vehicle_maintenance_records" not in content:
        content = content.replace("Future<void> _createAssetManagementTables(Database db) async {", 
                                  "Future<void> _createAssetManagementTables(Database db) async {" + new_tables_sql)
        with open(path, "w", encoding="utf-8") as f:
            f.write(content)
        print("Updated database_helper.dart")
    else:
        print("database_helper.dart already updated")

def apply_api_service():
    path = os.path.join(FRONTEND_DIR, "lib", "services", "api_service.dart")
    with open(path, "r", encoding="utf-8") as f:
        content = f.read()

    new_api_methods = """
  // --- New Vehicle Documents ---
  Future<List<Map<String, dynamic>>> getVehicleDocuments(int vehicleId) async {
    final db = await _db.database;
    return await db.query('vehicle_documents', where: 'vehicle_id = ?', whereArgs: [vehicleId], orderBy: 'id DESC');
  }

  Future<bool> addVehicleDocument(Map<String, dynamic> data) async {
    final db = await _db.database;
    await db.insert('vehicle_documents', data);
    return true;
  }
  
  Future<bool> updateVehicleDocument(int id, Map<String, dynamic> data) async {
    final db = await _db.database;
    await db.update('vehicle_documents', data, where: 'id = ?', whereArgs: [id]);
    return true;
  }
  
  Future<bool> deleteVehicleDocument(int id) async {
    final db = await _db.database;
    await db.delete('vehicle_documents', where: 'id = ?', whereArgs: [id]);
    return true;
  }

  // --- New Vehicle Maintenance ---
  Future<List<Map<String, dynamic>>> getVehicleMaintenances({String? vehicleId}) async {
    final db = await _db.database;
    String q = '''
      SELECT m.*, v.vehicle_number, v.vehicle_name 
      FROM vehicle_maintenance_records m
      JOIN vehicles v ON m.vehicle_id = v.id
    ''';
    List<dynamic> args = [];
    if (vehicleId != null && vehicleId != 'All') {
      q += ' WHERE m.vehicle_id = ?';
      args.add(int.parse(vehicleId));
    }
    q += ' ORDER BY m.maintenance_date DESC, m.id DESC';
    final records = await db.rawQuery(q, args);
    return List<Map<String, dynamic>>.from(records);
  }
  
  Future<Map<String, dynamic>?> getVehicleMaintenanceById(int id) async {
    final db = await _db.database;
    final records = await db.query('vehicle_maintenance_records', where: 'id = ?', whereArgs: [id]);
    if (records.isEmpty) return null;
    final data = Map<String, dynamic>.from(records.first);
    
    data['particulars'] = await db.query('vehicle_maintenance_particulars', where: 'maintenance_id = ?', whereArgs: [id]);
    data['documents'] = await db.query('vehicle_maintenance_documents', where: 'maintenance_id = ?', whereArgs: [id]);
    return data;
  }
  
  Future<bool> saveVehicleMaintenance(Map<String, dynamic> data, List<Map<String, dynamic>> particulars, List<Map<String, dynamic>> documents) async {
    final db = await _db.database;
    await db.transaction((txn) async {
      final mId = data['id'];
      int newId;
      if (mId != null) {
        await txn.update('vehicle_maintenance_records', data, where: 'id = ?', whereArgs: [mId]);
        await txn.delete('vehicle_maintenance_particulars', where: 'maintenance_id = ?', whereArgs: [mId]);
        newId = mId;
      } else {
        newId = await txn.insert('vehicle_maintenance_records', data);
      }
      
      for (var p in particulars) {
        p['maintenance_id'] = newId;
        await txn.insert('vehicle_maintenance_particulars', p);
      }
      for (var d in documents) {
        d['maintenance_id'] = newId;
        await txn.insert('vehicle_maintenance_documents', d);
      }
    });
    return true;
  }
  
  Future<bool> deleteVehicleMaintenance(int id) async {
    final db = await _db.database;
    await db.delete('vehicle_maintenance_records', where: 'id = ?', whereArgs: [id]);
    return true;
  }
"""
    if "getVehicleMaintenances" not in content:
        content = content.replace("// --- Vehicles ---", "// --- Vehicles ---\n" + new_api_methods)
        with open(path, "w", encoding="utf-8") as f:
            f.write(content)
        print("Updated api_service.dart")
    else:
        print("api_service.dart already updated")


if __name__ == "__main__":
    apply_database_helper()
    apply_api_service()
