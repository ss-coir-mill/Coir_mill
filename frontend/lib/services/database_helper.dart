import 'dart:async';
import 'package:path/path.dart';
import 'package:sqflite/sqflite.dart';
import 'package:path_provider/path_provider.dart';
import 'sync_service.dart';

class DatabaseHelper {
  static final DatabaseHelper _instance = DatabaseHelper._internal();
  static Database? _database;

  factory DatabaseHelper() => _instance;

  DatabaseHelper._internal();

  Future<Database> get database async {
    if (_database != null) return _database!;
    _database = await _initDatabase();
    return _database!;
  }

  Future<Database> _initDatabase() async {
    final documentsDirectory = await getApplicationDocumentsDirectory();
    final path = join(documentsDirectory.path, 'ssms_account_manager.db');
    return await openDatabase(
      path,
      version: 30,
      onCreate: _onCreate,
      onUpgrade: _onUpgrade,
      onOpen: (db) async {
        try { await db.execute('ALTER TABLE transactions ADD COLUMN source_module TEXT'); } catch (_) {}
        try { await db.execute('ALTER TABLE transactions ADD COLUMN source_section TEXT'); } catch (_) {}
        try { await db.execute('ALTER TABLE transactions ADD COLUMN source_record_id INTEGER'); } catch (_) {}
        try { await db.execute('ALTER TABLE transactions ADD COLUMN source_transaction_type TEXT'); } catch (_) {}
        await _ensureAllAssetManagementTablesAndColumns(db);
        await _ensureWageAndPayrollColumns(db);
        await _ensureInvoiceItemsSecondaryUnitColumns(db);
        await _ensureProductAutoConvertColumn(db);
        await _ensureGstInvoiceItemColumns(db);
        await _upgradeInvoiceModule(db);
        await _createAccountsTableAndMigrate(db); // Guarantee it exists
        try { await db.execute('ALTER TABLE accounts ADD COLUMN extra_data TEXT'); } catch (_) {}
        await _createInventoryLedgerTable(db); // Guarantee inventory_ledger exists
        await populateInitialConfigDefaults(db);
        
        for (final table in SyncService.syncTables) {
          try {
            await db.execute('ALTER TABLE $table ADD COLUMN offline_id TEXT');
          } catch (_) {}
          try {
            await db.execute('ALTER TABLE $table ADD COLUMN is_dirty INTEGER DEFAULT 0');
          } catch (_) {}
        }

        // Ensure Petty Cash exists in accounts table
        final pettyCashCount = Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM accounts WHERE name = "Petty Cash"'));
        if (pettyCashCount != null && pettyCashCount == 0) {
          await db.insert('accounts', {
            'name': 'Petty Cash',
            'type': 'Cash',
            'opening_balance': 0.0,
            'current_balance': 0.0,
            'active': 1,
            'created_at': DateTime.now().toIso8601String()
          });
        }
      },
    );

  }

  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      await db.execute('ALTER TABLE invoices ADD COLUMN paid_amount REAL DEFAULT 0.0');
      await db.execute('ALTER TABLE invoices ADD COLUMN discount REAL DEFAULT 0.0');
      await db.execute('ALTER TABLE invoices ADD COLUMN payment_status TEXT DEFAULT "Unpaid"');
      await db.execute('ALTER TABLE invoices ADD COLUMN payment_date TEXT');

      await db.execute('ALTER TABLE raw_material_purchases ADD COLUMN paid_amount REAL DEFAULT 0.0');
      await db.execute('ALTER TABLE raw_material_purchases ADD COLUMN discount REAL DEFAULT 0.0');
      await db.execute('ALTER TABLE raw_material_purchases ADD COLUMN payment_status TEXT DEFAULT "Unpaid"');
      await db.execute('ALTER TABLE raw_material_purchases ADD COLUMN payment_date TEXT');
    }
    if (oldVersion < 3) {
      await _createGstTables(db);
    }
    if (oldVersion < 4) {
      await _createAttendanceTable(db);
    }
    if (oldVersion < 5) {
      await db.execute('ALTER TABLE attendances ADD COLUMN is_closed INTEGER DEFAULT 0');
    }
    if (oldVersion < 6) {
      await _createJobWorkTables(db);
    }
    if (oldVersion < 7) {
      await _createPayrollTables(db);
    }
    if (oldVersion < 8) {
      // One-time cleanup: clear stale attendance, job work, and wage data
      await db.delete('attendances');
      await db.delete('job_work_entries');
      await db.delete('wage_records');
      await db.delete('payrolls');
    }
    if (oldVersion < 9) {
      await db.execute('ALTER TABLE vendors ADD COLUMN gstin TEXT');
      await db.execute('ALTER TABLE vendors ADD COLUMN state TEXT');
      await db.execute('ALTER TABLE clients ADD COLUMN gstin TEXT');
      await db.execute('ALTER TABLE clients ADD COLUMN state TEXT');
    }
    if (oldVersion < 10) {
      try {
        await db.execute('ALTER TABLE gst_invoices ADD COLUMN sale_id INTEGER');
      } catch (_) {}
    }
    if (oldVersion < 11) {
      await _createAssetManagementTables(db);
    }
    if (oldVersion < 12) {
      await _upgradeToVersion12(db);
    }
    if (oldVersion < 13) {
      await _ensureAllAssetManagementTablesAndColumns(db);
    }
    if (oldVersion < 14) {
      await _createSparePartsMasterTables(db);
    }
    if (oldVersion < 15) {
      await _createAppConfigTable(db);
    }
        if (oldVersion < 19) {
      try { await db.execute('ALTER TABLE expenses ADD COLUMN base_cost REAL DEFAULT 0.0'); } catch (_) {}
      try { await db.execute('ALTER TABLE expenses ADD COLUMN labour_cost REAL DEFAULT 0.0'); } catch (_) {}
      try { await db.execute('ALTER TABLE expenses ADD COLUMN service_charges REAL DEFAULT 0.0'); } catch (_) {}
      try { await db.execute('ALTER TABLE expenses ADD COLUMN transportation_cost REAL DEFAULT 0.0'); } catch (_) {}
      try { await db.execute('ALTER TABLE expenses ADD COLUMN other_charges REAL DEFAULT 0.0'); } catch (_) {}
      try { await db.execute('ALTER TABLE expenses ADD COLUMN other_details TEXT'); } catch (_) {}
    }
    if (oldVersion < 18) {
      try { await db.execute('ALTER TABLE expense_cost_fields ADD COLUMN expense_type TEXT'); } catch (_) {}
    }
    if (oldVersion < 17) {
      await _createVMExpenseTables(db);
    }
    if (oldVersion < 16) {
      try { await db.execute('ALTER TABLE asset_maintenance_parts ADD COLUMN unit TEXT'); } catch (_) {}
      await db.execute('''
        CREATE TABLE IF NOT EXISTS asset_expense_parts (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          expense_id INTEGER NOT NULL,
          category TEXT,
          spare_part TEXT,
          custom_part_name TEXT,
          unit TEXT,
          quantity REAL DEFAULT 1.0,
          unit_price REAL DEFAULT 0.0,
          total_cost REAL DEFAULT 0.0,
          created_at TEXT,
          FOREIGN KEY (expense_id) REFERENCES asset_expenses (id) ON DELETE CASCADE
        )
      ''');
    }
    if (oldVersion < 20) {
      await _ensureWageAndPayrollColumns(db);
    }
    if (oldVersion < 21) {
      try { await db.execute('ALTER TABLE employees ADD COLUMN address TEXT'); } catch (_) {}
      try { await db.execute('ALTER TABLE employees ADD COLUMN joining_date TEXT'); } catch (_) {}
      try { await db.execute('ALTER TABLE employees ADD COLUMN blood_group TEXT'); } catch (_) {}
      try { await db.execute('ALTER TABLE employees ADD COLUMN emergency_contact TEXT'); } catch (_) {}
      try { await db.execute('ALTER TABLE employees ADD COLUMN aadhaar_number TEXT'); } catch (_) {}
    }
    if (oldVersion < 22) {
      try { await db.execute('ALTER TABLE products ADD COLUMN hsn_code TEXT'); } catch (_) {}
      try { await db.execute('ALTER TABLE products ADD COLUMN gst_rate REAL DEFAULT 0.0'); } catch (_) {}
    }
    if (oldVersion < 23) {
      try { await db.execute('ALTER TABLE products ADD COLUMN default_selling_price REAL DEFAULT 0.0'); } catch (_) {}
      try { await db.execute('ALTER TABLE products ADD COLUMN default_purchase_price REAL DEFAULT 0.0'); } catch (_) {}
    }
    if (oldVersion < 24) {
      try { await db.execute('ALTER TABLE clients ADD COLUMN customer_group TEXT'); } catch (_) {}
      try { await db.execute('ALTER TABLE vendors ADD COLUMN vendor_group TEXT'); } catch (_) {}
    }
    if (oldVersion < 25) {
      try { await db.execute('ALTER TABLE machines RENAME TO factory_assets'); } catch (_) {}
      try { await db.execute('ALTER TABLE factory_assets RENAME COLUMN machine_number TO asset_number'); } catch (_) {}
      try { await db.execute('ALTER TABLE factory_assets RENAME COLUMN machine_type TO asset_type'); } catch (_) {}

      try { await db.execute('ALTER TABLE machine_maintenance_records RENAME TO factory_maintenance_records'); } catch (_) {}
      try { await db.execute('ALTER TABLE factory_maintenance_records RENAME COLUMN machine_id TO factory_asset_id'); } catch (_) {}

      try { await db.execute('ALTER TABLE machine_maintenance_particulars RENAME TO factory_maintenance_particulars'); } catch (_) {}
    }
    if (oldVersion < 26) {
      try { await db.execute('ALTER TABLE app_configurations ADD COLUMN extra_data TEXT'); } catch (_) {}
    }
    if (oldVersion < 27) {
      try { await _createTransactionsTable(db); } catch (_) {}
    }
    if (oldVersion < 28) {
      try { await _createAccountsTableAndMigrate(db); } catch (e) { print('Error migrating accounts: \$e'); }
      try { await _createInventoryLedgerTable(db); } catch (e) { print('Error creating inventory: \$e'); }
    }
    if (oldVersion < 29) {
      try { await _migrateMaintenanceToAssetMaintenance(db); } catch (e) { print('Error migrating maintenance: \$e'); }
    }
    if (oldVersion < 30) {
      try { await db.execute('ALTER TABLE vehicle_maintenance_records ADD COLUMN status TEXT DEFAULT "Completed"'); } catch (e) {}
      try { await db.execute('ALTER TABLE factory_maintenance_records ADD COLUMN status TEXT DEFAULT "Completed"'); } catch (e) {}
    }
  }

  Future<void> _ensureWageAndPayrollColumns(Database db) async {
    // 1. Ensure payrolls table exists
    await _createPayrollTables(db);

    // 2. Ensure columns in payrolls
    final payrollCols = [
      'ALTER TABLE payrolls ADD COLUMN wage_type TEXT',
      'ALTER TABLE payrolls ADD COLUMN wage_rate REAL',
      'ALTER TABLE payrolls ADD COLUMN permission_rate REAL DEFAULT 0.0',
      'ALTER TABLE payrolls ADD COLUMN payable_hours REAL DEFAULT 0.0',
      'ALTER TABLE payrolls ADD COLUMN payable_days REAL DEFAULT 0.0',
      'ALTER TABLE payrolls ADD COLUMN base_wage REAL DEFAULT 0.0',
      'ALTER TABLE payrolls ADD COLUMN allowances REAL DEFAULT 0.0',
      'ALTER TABLE payrolls ADD COLUMN deductions REAL DEFAULT 0.0',
      'ALTER TABLE payrolls ADD COLUMN permission_hours REAL DEFAULT 0.0',
      'ALTER TABLE payrolls ADD COLUMN hourly_based_salary REAL DEFAULT 0.0',
      'ALTER TABLE payrolls ADD COLUMN permission_deduction REAL DEFAULT 0.0',
      'ALTER TABLE payrolls ADD COLUMN round_off REAL DEFAULT 0.0',
    ];
    for (final colSql in payrollCols) {
      try {
        await db.execute(colSql);
      } catch (_) {}
    }

    // 3. Ensure columns in employees
    try {
      await db.execute('ALTER TABLE employees ADD COLUMN wage_type TEXT DEFAULT "Daily"');
    } catch (_) {}
    try {
      await db.execute('ALTER TABLE employees ADD COLUMN wage_rate REAL'); } catch (_) {} try { await db.execute('ALTER TABLE employees ADD COLUMN permission_rate REAL DEFAULT 0.0');
    } catch (_) {}
  }

  Future<void> _ensureProductAutoConvertColumn(Database db) async {
    try {
      await db.execute('ALTER TABLE products ADD COLUMN auto_convert INTEGER DEFAULT 0');
    } catch (_) {}
  }

  Future<void> _ensureInvoiceItemsSecondaryUnitColumns(Database db) async {
    try {
      await db.execute('ALTER TABLE invoice_items ADD COLUMN secondary_unit TEXT');
    } catch (_) {}
    try {
      await db.execute('ALTER TABLE invoice_items ADD COLUMN secondary_quantity REAL');
    } catch (_) {}
    try {
      await db.execute('ALTER TABLE invoice_items ADD COLUMN secondary_price_per_unit REAL');
    } catch (_) {}
  }

    Future<void> _upgradeInvoiceModule(Database db) async {
    try { await db.execute('ALTER TABLE accounts ADD COLUMN extra_data TEXT'); } catch (_) {}
    // Upgrade Sales Orders (invoices) with GST invoice fields
    try { await db.execute('ALTER TABLE invoices ADD COLUMN remarks TEXT'); } catch (_) {}
    try { await db.execute('ALTER TABLE invoices ADD COLUMN vehicle_no TEXT'); } catch (_) {}
    try { await db.execute('ALTER TABLE invoices ADD COLUMN lr_no TEXT'); } catch (_) {}
    try { await db.execute('ALTER TABLE invoices ADD COLUMN transporter TEXT'); } catch (_) {}
    try { await db.execute('ALTER TABLE invoices ADD COLUMN freight_charges REAL DEFAULT 0.0'); } catch (_) {}
    try { await db.execute('ALTER TABLE invoices ADD COLUMN freight_gst REAL DEFAULT 0.0'); } catch (_) {}
    try { await db.execute('ALTER TABLE invoices ADD COLUMN bank_details TEXT'); } catch (_) {}
    
    // Upgrade invoice_items
    try { await db.execute('ALTER TABLE invoice_items ADD COLUMN gst_rate REAL DEFAULT 0.0'); } catch (_) {}

    // gst_customers
    try { await db.execute('ALTER TABLE gst_customers ADD COLUMN email TEXT'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_customers ADD COLUMN state_code TEXT'); } catch (_) {}

    // gst_invoices
    try { await db.execute('ALTER TABLE gst_invoices ADD COLUMN due_date TEXT'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoices ADD COLUMN place_of_supply TEXT'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoices ADD COLUMN reverse_charge INTEGER DEFAULT 0'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoices ADD COLUMN irn TEXT'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoices ADD COLUMN ack_no TEXT'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoices ADD COLUMN ack_date TEXT'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoices ADD COLUMN qr_code TEXT'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoices ADD COLUMN e_way_bill_no TEXT'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoices ADD COLUMN ship_name TEXT'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoices ADD COLUMN ship_address TEXT'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoices ADD COLUMN ship_gstin TEXT'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoices ADD COLUMN ship_state TEXT'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoices ADD COLUMN ship_state_code TEXT'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoices ADD COLUMN ship_contact TEXT'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoices ADD COLUMN ship_phone TEXT'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoices ADD COLUMN transport_mode TEXT'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoices ADD COLUMN delivery_date TEXT'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoices ADD COLUMN payment_terms TEXT'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoices ADD COLUMN payment_due_date TEXT'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoices ADD COLUMN payment_method TEXT'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoices ADD COLUMN payment_account_id INTEGER'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoices ADD COLUMN terms_conditions TEXT'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoices ADD COLUMN declaration TEXT'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoices ADD COLUMN status TEXT DEFAULT "Draft"'); } catch (_) {}
        try { await db.execute('ALTER TABLE gst_invoices ADD COLUMN weight REAL DEFAULT 0.0'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoices ADD COLUMN weight_adj REAL DEFAULT 0.0'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoices ADD COLUMN total_weight REAL DEFAULT 0.0'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoices ADD COLUMN loading_charges REAL DEFAULT 0.0'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoices ADD COLUMN freight_charges REAL DEFAULT 0.0'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoices ADD COLUMN freight_paid_by TEXT DEFAULT "Buyer"'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoices ADD COLUMN vehicle_no TEXT'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoices ADD COLUMN lr_no TEXT'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoices ADD COLUMN transporter TEXT'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoices ADD COLUMN gst_rate REAL DEFAULT 18.0'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoices ADD COLUMN is_inter_state INTEGER DEFAULT 0'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoices ADD COLUMN subtotal REAL DEFAULT 0.0'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoices ADD COLUMN taxable_amount REAL DEFAULT 0.0'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoices ADD COLUMN cgst_amount REAL DEFAULT 0.0'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoices ADD COLUMN sgst_amount REAL DEFAULT 0.0'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoices ADD COLUMN igst_amount REAL DEFAULT 0.0'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoices ADD COLUMN round_off REAL DEFAULT 0.0'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoices ADD COLUMN grand_total REAL DEFAULT 0.0'); } catch (_) {}
try { await db.execute('ALTER TABLE gst_invoices ADD COLUMN remarks TEXT'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoices ADD COLUMN bank_details TEXT'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoices ADD COLUMN paid_amount REAL DEFAULT 0.0'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoices ADD COLUMN balance_amount REAL DEFAULT 0.0'); } catch (_) {}
    
    // gst_invoice_items
    try { await db.execute('ALTER TABLE gst_invoice_items ADD COLUMN unit TEXT'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoice_items ADD COLUMN discount REAL DEFAULT 0.0'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoice_items ADD COLUMN taxable_amount REAL DEFAULT 0.0'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoice_items ADD COLUMN cgst_rate REAL DEFAULT 0.0'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoice_items ADD COLUMN cgst_amount REAL DEFAULT 0.0'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoice_items ADD COLUMN sgst_rate REAL DEFAULT 0.0'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoice_items ADD COLUMN sgst_amount REAL DEFAULT 0.0'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoice_items ADD COLUMN igst_rate REAL DEFAULT 0.0'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoice_items ADD COLUMN igst_amount REAL DEFAULT 0.0'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoice_items ADD COLUMN item_total REAL DEFAULT 0.0'); } catch (_) {}
  }

  Future<void> _ensureGstInvoiceItemColumns(Database db) async {
    try { await db.execute('ALTER TABLE gst_invoice_items ADD COLUMN description TEXT'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoice_items ADD COLUMN hsn TEXT'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoice_items ADD COLUMN qty REAL DEFAULT 0.0'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoice_items ADD COLUMN rate REAL DEFAULT 0.0'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoice_items ADD COLUMN amount REAL DEFAULT 0.0'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoice_items ADD COLUMN gst_rate REAL DEFAULT 0.0'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoice_items ADD COLUMN unit_type TEXT'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoice_items ADD COLUMN secondary_quantity TEXT'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoice_items ADD COLUMN secondary_unit TEXT'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoice_items ADD COLUMN discount REAL DEFAULT 0.0'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoice_items ADD COLUMN taxable_amount REAL DEFAULT 0.0'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoice_items ADD COLUMN cgst_rate REAL DEFAULT 0.0'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoice_items ADD COLUMN cgst_amount REAL DEFAULT 0.0'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoice_items ADD COLUMN sgst_rate REAL DEFAULT 0.0'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoice_items ADD COLUMN sgst_amount REAL DEFAULT 0.0'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoice_items ADD COLUMN igst_rate REAL DEFAULT 0.0'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoice_items ADD COLUMN igst_amount REAL DEFAULT 0.0'); } catch (_) {}
    try { await db.execute('ALTER TABLE gst_invoice_items ADD COLUMN item_total REAL DEFAULT 0.0'); } catch (_) {}
  }

  Future<void> _upgradeToVersion12(Database db) async {
    await _ensureAllAssetManagementTablesAndColumns(db);
  }


  Future<void> _ensureAllAssetManagementTablesAndColumns(Database db) async {
    // 1. Ensure all base tables exist
    await _createAssetManagementTables(db);

    // 2. Ensure columns in asset_expenses
    final expenseCols = [
      'ALTER TABLE asset_expenses ADD COLUMN parts_cost REAL DEFAULT 0.0',
      'ALTER TABLE asset_expenses ADD COLUMN labour_cost REAL DEFAULT 0.0',
      'ALTER TABLE asset_expenses ADD COLUMN amount REAL DEFAULT 0.0',
      'ALTER TABLE asset_expenses ADD COLUMN vendor TEXT',
      'ALTER TABLE asset_expenses ADD COLUMN bill_number TEXT',
      'ALTER TABLE asset_expenses ADD COLUMN payment_method TEXT DEFAULT "Cash"',
      'ALTER TABLE asset_expenses ADD COLUMN bill_photo_path TEXT',
      'ALTER TABLE asset_expenses ADD COLUMN spare_part_category TEXT',
      'ALTER TABLE asset_expenses ADD COLUMN spare_part_name TEXT',
      'ALTER TABLE asset_expenses ADD COLUMN custom_spare_part_name TEXT',
      'ALTER TABLE asset_expenses ADD COLUMN quantity REAL DEFAULT 1.0',
      'ALTER TABLE asset_expenses ADD COLUMN unit_price REAL DEFAULT 0.0',
      'ALTER TABLE asset_expenses ADD COLUMN notes TEXT',
      'ALTER TABLE asset_expenses ADD COLUMN created_at TEXT',
      'ALTER TABLE asset_expenses ADD COLUMN updated_at TEXT',
    ];
    for (final colSql in expenseCols) {
      try {
        await db.execute(colSql);
      } catch (_) {}
    }

    // 3. Ensure columns in asset_maintenance
    final maintCols = [
      'ALTER TABLE asset_maintenance ADD COLUMN parts_cost REAL DEFAULT 0.0',
      'ALTER TABLE asset_maintenance ADD COLUMN labour_cost REAL DEFAULT 0.0',
      'ALTER TABLE asset_maintenance ADD COLUMN cost REAL DEFAULT 0.0',
      'ALTER TABLE asset_maintenance ADD COLUMN vendor TEXT',
      'ALTER TABLE asset_maintenance ADD COLUMN bill_number TEXT',
      'ALTER TABLE asset_maintenance ADD COLUMN spare_part_category TEXT',
      'ALTER TABLE asset_maintenance ADD COLUMN spare_part_name TEXT',
      'ALTER TABLE asset_maintenance ADD COLUMN custom_spare_part_name TEXT',
      'ALTER TABLE asset_maintenance ADD COLUMN quantity REAL DEFAULT 1.0',
      'ALTER TABLE asset_maintenance ADD COLUMN unit_price REAL DEFAULT 0.0',
      'ALTER TABLE asset_maintenance ADD COLUMN invoice_photo_path TEXT',
      'ALTER TABLE asset_maintenance ADD COLUMN next_due_date TEXT',
      'ALTER TABLE asset_maintenance ADD COLUMN next_due_km REAL DEFAULT 0.0',
      'ALTER TABLE asset_maintenance ADD COLUMN next_due_hours REAL DEFAULT 0.0',
      'ALTER TABLE asset_maintenance ADD COLUMN status TEXT DEFAULT "Scheduled"',
      'ALTER TABLE asset_maintenance ADD COLUMN notes TEXT',
      'ALTER TABLE asset_maintenance ADD COLUMN created_at TEXT',
      'ALTER TABLE asset_maintenance ADD COLUMN updated_at TEXT',
    ];
    for (final colSql in maintCols) {
      try {
        await db.execute(colSql);
      } catch (_) {}
    }

    // 4. Ensure columns in vehicles
    final vehicleCols = [
      'ALTER TABLE vehicles ADD COLUMN vehicle_name TEXT',
      'ALTER TABLE vehicles ADD COLUMN vehicle_type TEXT',
      'ALTER TABLE vehicles ADD COLUMN current_km REAL DEFAULT 0.0',
      'ALTER TABLE vehicles ADD COLUMN driver TEXT',
      'ALTER TABLE vehicles ADD COLUMN insurance_expiry TEXT',
      'ALTER TABLE vehicles ADD COLUMN fc_expiry TEXT',
      'ALTER TABLE vehicles ADD COLUMN pollution_expiry TEXT',
      'ALTER TABLE vehicles ADD COLUMN notes TEXT',
    ];
    for (final colSql in vehicleCols) {
      try {
        await db.execute(colSql);
      } catch (_) {}
    }

    // 5. Ensure columns in factory_assets
    final machineCols = [
      'ALTER TABLE factory_assets ADD COLUMN machine_type TEXT',
      'ALTER TABLE factory_assets ADD COLUMN serial_number TEXT',
      'ALTER TABLE factory_assets ADD COLUMN installation_date TEXT',
      'ALTER TABLE factory_assets ADD COLUMN current_hours REAL DEFAULT 0.0',
      'ALTER TABLE factory_assets ADD COLUMN notes TEXT',
      'ALTER TABLE factory_assets ADD COLUMN particulars TEXT',
    ];
    for (final colSql in machineCols) {
      try {
        await db.execute(colSql);
      } catch (_) {}
    }

    // 6. Ensure columns in assets
    final assetCols = [
      'ALTER TABLE assets ADD COLUMN company TEXT',
      'ALTER TABLE assets ADD COLUMN model TEXT',
      'ALTER TABLE assets ADD COLUMN purchase_date TEXT',
      'ALTER TABLE assets ADD COLUMN purchase_cost REAL DEFAULT 0.0',
      'ALTER TABLE assets ADD COLUMN location TEXT',
      'ALTER TABLE assets ADD COLUMN status TEXT DEFAULT "Active"',
      'ALTER TABLE assets ADD COLUMN created_at TEXT',
      'ALTER TABLE assets ADD COLUMN updated_at TEXT',
    ];
    for (final colSql in assetCols) {
      try {
        await db.execute(colSql);
      } catch (_) {}
    }

    try {
      await db.execute('ALTER TABLE vehicle_documents ADD COLUMN file_name TEXT');
    } catch (_) {}

    // Ensure columns in asset_expenses
    final otherExpenseCols = [
      'ALTER TABLE asset_expenses ADD COLUMN other_cost REAL DEFAULT 0.0',
      'ALTER TABLE asset_expenses ADD COLUMN other_cost_desc TEXT',
    ];
    for (final colSql in otherExpenseCols) {
      try {
        await db.execute(colSql);
      } catch (_) {}
    }

    // 7. Ensure table asset_maintenance_parts exists
    await db.execute('''
      CREATE TABLE IF NOT EXISTS asset_maintenance_parts (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        maintenance_id INTEGER NOT NULL,
        category TEXT,
        spare_part TEXT,
        custom_part_name TEXT,
        unit TEXT,
        quantity REAL DEFAULT 1.0,
        unit_price REAL DEFAULT 0.0,
        total_cost REAL DEFAULT 0.0,
        created_at TEXT,
        FOREIGN KEY (maintenance_id) REFERENCES asset_maintenance (id) ON DELETE CASCADE
      )
    ''');
    
    // Add unit column to maintenance parts if it doesn't exist
    try {
      await db.execute('ALTER TABLE asset_maintenance_parts ADD COLUMN unit TEXT');
    } catch (_) {}
    
    // 7.5 Create asset_expense_parts
    await db.execute('''
      CREATE TABLE IF NOT EXISTS asset_expense_parts (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        expense_id INTEGER NOT NULL,
        category TEXT,
        spare_part TEXT,
        custom_part_name TEXT,
        unit TEXT,
        quantity REAL DEFAULT 1.0,
        unit_price REAL DEFAULT 0.0,
        total_cost REAL DEFAULT 0.0,
        created_at TEXT,
        FOREIGN KEY (expense_id) REFERENCES asset_expenses (id) ON DELETE CASCADE
      )
    ''');

    // 8. Ensure spare parts master tables exist
    await _createSparePartsMasterTables(db);

    // 9. Ensure table asset_documents exists
    await db.execute('''
      CREATE TABLE IF NOT EXISTS asset_documents (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        asset_id INTEGER NOT NULL,
        document_type TEXT NOT NULL,
        file_path TEXT NOT NULL,
        file_name TEXT,
        description TEXT,
        upload_date TEXT,
        created_at TEXT,
        FOREIGN KEY (asset_id) REFERENCES assets (id) ON DELETE CASCADE
      )
    ''');

    // 10. Ensure app_configurations table exists
    await _createAppConfigTable(db);
  }

  Future<void> _onCreate(Database db, int version) async {
    // ... (rest of the creation code updated with new columns)
    await db.execute('''
      CREATE TABLE users (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        username TEXT UNIQUE,
        hashed_password TEXT,
        designation TEXT,
        phone TEXT,
        role TEXT DEFAULT 'User'
      )
    ''');

    await db.execute('''
      CREATE TABLE company_profile (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        company_name TEXT,
        address TEXT,
        phone TEXT,
        gst TEXT,
        email TEXT,
        owner TEXT,
        logo_filename TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE employees (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT,
        designation TEXT,
        phone TEXT,
        wage_type TEXT,
        wage_rate REAL,
          permission_rate REAL DEFAULT 0.0,
        address TEXT,
        joining_date TEXT,
        blood_group TEXT,
        emergency_contact TEXT,
        aadhaar_number TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE product_types (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT UNIQUE
      )
    ''');

    await db.execute('''
      CREATE TABLE products (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT UNIQUE,
        type_id INTEGER,
        primary_unit TEXT,
        secondary_unit TEXT,
        conversion_factor REAL DEFAULT 1.0,
        stock_primary REAL DEFAULT 0.0,
        hsn_code TEXT,
        gst_rate REAL DEFAULT 0.0,
        default_selling_price REAL DEFAULT 0.0,
        default_purchase_price REAL DEFAULT 0.0,
        auto_convert INTEGER DEFAULT 0,
        FOREIGN KEY (type_id) REFERENCES product_types (id)
      )
    ''');

    await db.execute('''
      CREATE TABLE ratio_configs (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        product_id INTEGER,
        raw_material_product_id INTEGER,
        fg_qty REAL DEFAULT 1.0,
        fg_unit_type TEXT DEFAULT 'Primary',
        rm_qty REAL DEFAULT 1.0,
        rm_unit_type TEXT DEFAULT 'Primary',
        raw_material_qty_required REAL DEFAULT 1.0,
        FOREIGN KEY (product_id) REFERENCES products (id),
        FOREIGN KEY (raw_material_product_id) REFERENCES products (id)
      )
    ''');

    await db.execute('''
      CREATE TABLE vendors (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT,
        contact_person TEXT,
        phone TEXT,
        address TEXT,
        bank_accounts TEXT,
        upi_ids TEXT,
        gstin TEXT,
        state TEXT,
        vendor_group TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE raw_material_purchases (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        product_id INTEGER,
        quantity_primary REAL,
        quantity_secondary REAL,
        unit_type TEXT,
        price_per_unit REAL DEFAULT 0.0,
        handled_by_employee_id INTEGER,
        vendor_id INTEGER,
        date TEXT,
        supplier TEXT,
        cost REAL DEFAULT 0.0,
        paid_amount REAL DEFAULT 0.0,
        discount REAL DEFAULT 0.0,
        payment_status TEXT DEFAULT 'Unpaid',
        payment_date TEXT,
        FOREIGN KEY (product_id) REFERENCES products (id),
        FOREIGN KEY (handled_by_employee_id) REFERENCES employees (id),
        FOREIGN KEY (vendor_id) REFERENCES vendors (id)
      )
    ''');

    await db.execute('''
      CREATE TABLE product_entries (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        product_id INTEGER,
        quantity_entered REAL,
        unit_type TEXT DEFAULT 'Primary',
        quantity_primary_produced REAL,
        date TEXT,
        handled_by_employee_id INTEGER,
        FOREIGN KEY (product_id) REFERENCES products (id),
        FOREIGN KEY (handled_by_employee_id) REFERENCES employees (id)
      )
    ''');

    await db.execute('''
      CREATE TABLE clients (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        company_name TEXT,
        contact_person TEXT,
        phone TEXT,
        address TEXT,
        bank_accounts TEXT,
        upi_ids TEXT,
        gstin TEXT,
        state TEXT,
        customer_group TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE invoices (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        client_id INTEGER,
        date TEXT,
        total_amount REAL DEFAULT 0.0,
        paid_amount REAL DEFAULT 0.0,
        discount REAL DEFAULT 0.0,
        payment_status TEXT DEFAULT 'Unpaid',
        payment_date TEXT,
        additional_notes TEXT,
        FOREIGN KEY (client_id) REFERENCES clients (id)
      )
    ''');

    await db.execute('''
      CREATE TABLE invoice_items (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        invoice_id INTEGER,
        product_id INTEGER,
        quantity REAL,
        unit_type TEXT DEFAULT 'Primary',
        price_per_unit REAL,
        amount REAL,
        secondary_unit TEXT,
        secondary_quantity REAL,
        secondary_price_per_unit REAL,
        FOREIGN KEY (invoice_id) REFERENCES invoices (id),
        FOREIGN KEY (product_id) REFERENCES products (id)
      )
    ''');

    await db.execute('''
      CREATE TABLE wage_records (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        employee_id INTEGER,
        date TEXT,
        description TEXT,
        amount REAL,
        is_paid INTEGER DEFAULT 0,
        FOREIGN KEY (employee_id) REFERENCES employees (id)
      )
    ''');

    // Create default admin user
    await db.insert('users', {
      'username': 'admin',
      'hashed_password': 'admin',
      'role': 'Admin'
    });

    await _createGstTables(db);
    await _createAttendanceTable(db);
    await _createJobWorkTables(db);
    await _createPayrollTables(db);
    await _createAssetManagementTables(db);
    await _createAppConfigTable(db);
    await _createTransactionsTable(db);
  }

  Future<void> _createTransactionsTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS transactions (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        txn_date TEXT,
        txn_type TEXT,
        module TEXT,
        category TEXT,
        subcategory TEXT,
        detail TEXT,
        amount REAL,
        payment_account TEXT,
        related_record_id INTEGER,
        reference TEXT,
        description TEXT,
        attachment_path TEXT,
        source_module TEXT,
        source_section TEXT,
        source_record_id INTEGER,
        source_transaction_type TEXT,
        created_at TEXT,
        updated_at TEXT
      )
    ''');
    try {
      await db.execute('CREATE INDEX IF NOT EXISTS idx_txn_module ON transactions (module)');
      await db.execute('CREATE INDEX IF NOT EXISTS idx_txn_date ON transactions (txn_date)');
    } catch (_) {}
  }
  Future<void> _createAccountsTableAndMigrate(Database db) async {
    // 1. Create accounts master table
    await db.execute('''
      CREATE TABLE IF NOT EXISTS accounts (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT UNIQUE NOT NULL,
        type TEXT DEFAULT 'Cash',
        opening_balance REAL DEFAULT 0.0,
        current_balance REAL DEFAULT 0.0,
        active INTEGER DEFAULT 1,
        created_at TEXT,
        updated_at TEXT
      )
    ''');

    // 2. Add account_id to transactions
    try {
      await db.execute('ALTER TABLE transactions ADD COLUMN account_id INTEGER');
    } catch (_) {} // Column might already exist if ran previously

    // 3. Migrate distinct payment_account strings to accounts table
    List<Map<String, dynamic>> distinctAccounts = await db.rawQuery('''
      SELECT DISTINCT payment_account FROM transactions 
      WHERE payment_account IS NOT NULL AND payment_account != ''
    ''');

    for (var row in distinctAccounts) {
      String accName = row['payment_account'];
      // Try to insert, ignore if already exists (UNIQUE constraint on name)
      try {
        await db.insert('accounts', {
          'name': accName,
          'type': accName.toLowerCase().contains('bank') ? 'Bank' : 'Cash',
          'created_at': DateTime.now().toIso8601String()
        });
      } catch (_) {}
    }

    // 4. Update transactions with the new account_id
    await db.execute('''
      UPDATE transactions 
      SET account_id = (SELECT id FROM accounts WHERE accounts.name = transactions.payment_account)
      WHERE payment_account IS NOT NULL AND payment_account != ''
    ''');
  }

  Future<void> _createInventoryLedgerTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS inventory_ledger (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        date TEXT,
        item_id INTEGER,
        item_type TEXT, -- e.g., 'RawMaterial', 'Product', 'SparePart'
        transaction_type TEXT, -- e.g., 'StockIn', 'StockOut', 'Adjustment'
        quantity REAL,
        source_module TEXT,
        source_record_id INTEGER,
        notes TEXT,
        created_at TEXT
      )
    ''');
  }

  Future<void> _migrateMaintenanceToAssetMaintenance(Database db) async {
    // 1. Migrate vehicle_maintenance_records
    final vRecords = await db.query('vehicle_maintenance_records');
    for (var rec in vRecords) {
      final oldId = rec['id'] as int;
      final vehicleId = rec['vehicle_id'] as int;
      
      // Look up asset_id from vehicles
      final vQuery = await db.query('vehicles', where: 'id = ?', whereArgs: [vehicleId], limit: 1);
      if (vQuery.isEmpty) continue;
      final assetId = vQuery.first['asset_id'] as int;
      
      final newId = await db.insert('asset_maintenance', {
        'asset_id': assetId,
        'maintenance_date': rec['maintenance_date'],
        'maintenance_type': 'Service',
        'cost': rec['total_amount'],
        'status': 'Completed',
        'created_at': rec['created_at'],
        'updated_at': rec['created_at']
      });

      // Migrate particulars
      final vParts = await db.query('vehicle_maintenance_particulars', where: 'maintenance_id = ?', whereArgs: [oldId]);
      for (var p in vParts) {
        await db.insert('asset_maintenance_parts', {
          'maintenance_id': newId,
          'category': 'Other',
          'spare_part': p['type'],
          'custom_part_name': p['particular'],
          'quantity': 1.0,
          'unit_price': p['amount'],
          'total_cost': p['amount'],
        });
      }
    }

    // 2. Migrate factory_maintenance_records
    final fRecords = await db.query('factory_maintenance_records');
    for (var rec in fRecords) {
      final oldId = rec['id'] as int;
      final factoryAssetId = rec['factory_asset_id'] as int;
      
      // Look up asset_id from factory_assets
      final fQuery = await db.query('factory_assets', where: 'id = ?', whereArgs: [factoryAssetId], limit: 1);
      if (fQuery.isEmpty) continue;
      final assetId = fQuery.first['asset_id'] as int;
      
      final newId = await db.insert('asset_maintenance', {
        'asset_id': assetId,
        'maintenance_date': rec['maintenance_date'],
        'maintenance_type': 'Service',
        'cost': rec['total_amount'],
        'description': rec['other_description'],
        'status': 'Completed',
        'created_at': rec['created_at'],
        'updated_at': rec['created_at']
      });

      // Migrate particulars
      final fParts = await db.query('factory_maintenance_particulars', where: 'record_id = ?', whereArgs: [oldId]);
      for (var p in fParts) {
        await db.insert('asset_maintenance_parts', {
          'maintenance_id': newId,
          'category': 'Other',
          'spare_part': p['type'],
          'custom_part_name': p['particular'],
          'unit': p['unit'],
          'quantity': p['count'],
          'unit_price': p['amount'],
          'total_cost': ((p['count'] as num?)?.toDouble() ?? 1.0) * ((p['amount'] as num?)?.toDouble() ?? 0.0),
        });
      }
    }
  }

  Future<void> _createAppConfigTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS app_configurations (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        category TEXT NOT NULL,
        name TEXT NOT NULL,
        parent_id INTEGER,
        asset_type TEXT,
        status TEXT DEFAULT 'Active',
        sort_order INTEGER DEFAULT 0,
        description TEXT,
        extra_data TEXT,
        created_at TEXT,
        updated_at TEXT
      )
    ''');
    
    // Create an index for faster lookups
    try {
      await db.execute('CREATE INDEX IF NOT EXISTS idx_app_config_cat ON app_configurations (category)');
    } catch (_) {}

    // Populate initial defaults
    await populateInitialConfigDefaults(db);
  }

  Future<void> populateInitialConfigDefaults(Database db) async {
    final now = DateTime.now().toIso8601String();
    
    Future<void> seedCategory(String category, List<String> names) async {
      final count = Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM app_configurations WHERE category = ?', [category]));
      if (count != null && count > 0) return;
      final batch = db.batch();
      for (final name in names) {
        batch.insert('app_configurations', {
          'category': category,
          'name': name,
          'status': 'Active',
          'created_at': now
        });
      }
      await batch.commit(noResult: true);
    }

    await seedCategory('Vehicle Type', ['Lorry', 'Car', 'Auto', 'Two-Wheeler', 'Tractor', 'Pickup', 'Mini Truck', 'Other']);
    await seedCategory('Vehicle Expense Type', ['Fuel', 'Engine Oil', 'Service', 'Repair', 'Tyre', 'Battery', 'Insurance', 'Tax', 'Permit', 'Driver Expense', 'Spare Parts', 'Other Expense']);
    await seedCategory('Machine Type', ['Defibering Machine', 'Cleaning Machine', 'Spinning Machine', 'Rope Making Machine', 'Bristle / Fiber Processing', 'Conveyor', 'Hydraulic / Pneumatic', 'Other']);
    await seedCategory('Machine Expense Type', ['Service', 'Repair', 'Spare Parts', 'Electricity', 'Maintenance', 'Other Expense']);

    await seedCategory('Unit of Measurement', ['None', 'KG', 'Gram', 'Litre', 'Metric Tonne', 'Numbers', 'Pieces', 'Bundle', 'Load', 'Packet', 'Sack', 'Box', 'Bucket', 'Cubic Foot', 'Sacks']);
    await seedCategory('Customer Group', ['Retailer', 'Wholesaler', 'Distributor', 'Corporate', 'Other']);
    await seedCategory('Vendor Group', ['Raw Material Supplier', 'Service Provider', 'Logistics', 'General', 'Other']);
    
    // New additions for missing lookups
    await seedCategory('Vehicle Maintenance Type', ['Preventive', 'Corrective', 'Breakdown', 'Inspection']);
    await seedCategory('Machine Maintenance Type', ['Preventive', 'Corrective', 'Breakdown', 'Inspection']);
    await seedCategory('Vehicle Document Type', ['Insurance', 'RC Book', 'FC', 'Pollution', 'Permit', 'Manual', 'Warranty', 'Other']);
    await seedCategory('Machine Document Type', ['Manual', 'Warranty', 'Service Record', 'Other']);
    await seedCategory('Vehicle Spare Part Category', ['Engine & Mechanical', 'Clutch & Gearbox', 'Brakes & Suspension', 'Electrical & Battery', 'Body & Accessories', 'Filters & Fluids', 'Tyres & Wheels', 'Common Parts', 'Other Categories']);
    await seedCategory('Machine Spare Part Category', ['Cleaning & Roller Parts', 'Motor & Drive', 'Spinning & Spindle Parts', 'Electrical & Motor', 'Rope & Twisting Parts', 'Cutting & Processing Parts', 'Conveyor & Rollers', 'Hydraulic & Pneumatic Components', 'Machine Specific Parts', 'Common Machine Parts', 'Other Categories']);
    await seedCategory('Vehicle Spare Part Name', ['Engine Oil', 'Oil Filter', 'Air Filter', 'Fuel Filter', 'Brake Pad', 'Brake Shoe', 'Clutch Plate', 'Battery', 'Tyre', 'Headlight Bulb', 'Wiper Blade', 'Coolant', 'Others']);
    await seedCategory('Machine Spare Part Name', ['Bearing', 'V-Belt', 'Electric Motor', 'Gearbox Oil', 'Sensor', 'Limit Switch', 'Coupling', 'Sprocket', 'Chain', 'Pulley', 'Others']);
    
    
    await seedCategory('Factory Asset Type', ['Machinery', 'Electronics', 'Others']);
    await seedCategory('Factory Asset Particular Machinery', ['Spinning Machine 1', 'Spinning Machine 2', 'Fiber Extractor', '16 ft Screener', 'Pith Screener']);
    await seedCategory('Factory Asset Particular Electronics', ['TV', 'Internet', 'Camera']);
    await seedCategory('Factory Asset Particular Others', ['Pipeline', 'wiring', 'construction', 'compound']);
    
    // Additional maintenance lookups
    await seedCategory('Maintenance Type', ['Service', 'Repair', 'Spare', 'Tax', 'Other']);
    await seedCategory('Maintenance Particular Spare', ['Tyre', 'Air Filter', 'Battery', 'Engine Oil', 'Brake Pad', 'Other Spare']);
    await seedCategory('Maintenance Particular Service', ['General Service', 'Oil Service', 'AC Service', 'Brake Service', 'Other Service']);
    await seedCategory('Maintenance Particular Repair', ['Engine Repair', 'Brake Repair', 'Electrical Repair', 'Body Repair', 'Other Repair']);
    await seedCategory('Maintenance Particular Tax', ['Road Tax', 'Permit', 'Registration Tax', 'Other Tax']);
    await seedCategory('Payment Account', ['Petty Cash', 'Default Bank', 'Cash Desk']);
    await seedCategory('Payment Account Type', ['UPI', 'Cash', 'Bank Transfer', 'Card', 'Cheque', 'Other']);
    
    // Wage-Based Pay configuration lookup
    await seedCategory('Wage Type', ['Hourly', 'Daily', 'Monthly']);
  }


  Future<void> _createPayrollTables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS payrolls (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        employee_id INTEGER,
        from_date TEXT,
        to_date TEXT,
        create_date TEXT,
        wage_type TEXT,
        wage_rate REAL,
          permission_rate REAL DEFAULT 0.0,
        payable_hours REAL DEFAULT 0.0,
        payable_days REAL DEFAULT 0.0,
        base_wage REAL DEFAULT 0.0,
        attendance_salary REAL DEFAULT 0.0,
        jobwork_salary REAL DEFAULT 0.0,
        gross_salary REAL DEFAULT 0.0,
        allowances REAL DEFAULT 0.0,
        deductions REAL DEFAULT 0.0,
        advance_received REAL DEFAULT 0.0,
        advance_deduction REAL DEFAULT 0.0,
        net_salary REAL DEFAULT 0.0,
        paid_amount REAL DEFAULT 0.0,
        balance REAL DEFAULT 0.0,
        status TEXT DEFAULT 'Unpaid',
        permission_hours REAL DEFAULT 0.0,
        hourly_based_salary REAL DEFAULT 0.0,
        permission_deduction REAL DEFAULT 0.0,
        round_off REAL DEFAULT 0.0,
        FOREIGN KEY (employee_id) REFERENCES employees (id)
      )
    ''');

    try {
      await db.execute('ALTER TABLE wage_records ADD COLUMN payroll_id INTEGER DEFAULT 0');
    } catch (_) {}
  }

  Future<void> _createJobWorkTables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS job_types (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT UNIQUE
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS job_work_entries (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        job_type TEXT,
        price_per_unit REAL DEFAULT 0.0,
        quantity REAL DEFAULT 0.0,
        total_amount REAL DEFAULT 0.0,
        date TEXT,
        employee_ids TEXT,
        employee_names TEXT,
        share_per_employee REAL DEFAULT 0.0
      )
    ''');
  }

  Future<void> _createGstTables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS gst_customers (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name_board TEXT,
        gstin TEXT,
        state TEXT,
        address TEXT,
        contact_person TEXT,
        phone TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS gst_invoices (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        sale_id INTEGER,
        invoice_no TEXT UNIQUE,
        date TEXT,
        customer_id INTEGER,
        customer_snapshot TEXT,
        weight REAL DEFAULT 0.0,
        weight_adj REAL DEFAULT 0.0,
        total_weight REAL DEFAULT 0.0,
        loading_charges REAL DEFAULT 0.0,
        freight_charges REAL DEFAULT 0.0,
        freight_paid_by TEXT DEFAULT 'Buyer',
        vehicle_no TEXT,
        lr_no TEXT,
        transporter TEXT,
        gst_rate REAL DEFAULT 18.0,
        is_inter_state INTEGER DEFAULT 0,
        subtotal REAL DEFAULT 0.0,
        taxable_amount REAL DEFAULT 0.0,
        cgst_amount REAL DEFAULT 0.0,
        sgst_amount REAL DEFAULT 0.0,
        igst_amount REAL DEFAULT 0.0,
        round_off REAL DEFAULT 0.0,
        grand_total REAL DEFAULT 0.0,
        remarks TEXT,
        bank_details TEXT,
        created_at TEXT,
        FOREIGN KEY (customer_id) REFERENCES gst_customers (id)
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS gst_invoice_items (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        invoice_id INTEGER,
        s_no INTEGER,
        description TEXT,
        hsn TEXT,
        qty REAL DEFAULT 0.0,
        rate REAL DEFAULT 0.0,
        amount REAL DEFAULT 0.0,
        FOREIGN KEY (invoice_id) REFERENCES gst_invoices (id)
      )
    ''');
  }

  Future<void> _createAttendanceTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS attendances (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        employee_id INTEGER,
        date TEXT,
        status TEXT DEFAULT 'Present',
        hours_worked REAL DEFAULT 0.0,
        notes TEXT,
        is_closed INTEGER DEFAULT 0,
        permission_hours REAL DEFAULT 0.0,
        permission_reason TEXT,
        FOREIGN KEY (employee_id) REFERENCES employees (id)
      )
    ''');
  }

  Future<void> _createAssetManagementTables(Database db) async {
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
        file_name TEXT,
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
        status TEXT DEFAULT 'Completed',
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

    await db.execute('''
      CREATE TABLE IF NOT EXISTS assets (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        asset_type TEXT NOT NULL,
        asset_code TEXT UNIQUE,
        name TEXT NOT NULL,
        description TEXT,
        company TEXT,
        model TEXT,
        purchase_date TEXT,
        purchase_cost REAL DEFAULT 0.0,
        location TEXT,
        status TEXT DEFAULT 'Active',
        created_at TEXT,
        updated_at TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS vehicles (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        asset_id INTEGER UNIQUE,
        vehicle_number TEXT UNIQUE NOT NULL,
        vehicle_name TEXT,
        vehicle_type TEXT,
        current_km REAL DEFAULT 0.0,
        driver TEXT,
        insurance_expiry TEXT,
        fc_expiry TEXT,
        pollution_expiry TEXT,
        notes TEXT,
        FOREIGN KEY (asset_id) REFERENCES assets (id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS factory_maintenance_records (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        factory_asset_id INTEGER NOT NULL,
        maintenance_date TEXT NOT NULL,
        payment_account TEXT,
        payment_account_type TEXT,
        other_description TEXT,
        other_amount REAL DEFAULT 0.0,
        total_amount REAL DEFAULT 0.0,
        status TEXT DEFAULT 'Completed',
        created_at TEXT,
        FOREIGN KEY (factory_asset_id) REFERENCES factory_assets (id) ON DELETE CASCADE
      )
    ''');
    
    await db.execute('''
      CREATE TABLE IF NOT EXISTS factory_maintenance_particulars (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        record_id INTEGER NOT NULL,
        type TEXT NOT NULL,
        particular TEXT,
        unit TEXT,
        count REAL DEFAULT 1.0,
        amount REAL DEFAULT 0.0,
        FOREIGN KEY (record_id) REFERENCES factory_maintenance_records (id) ON DELETE CASCADE
      )
    
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS factory_assets (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        asset_id INTEGER UNIQUE,
        asset_number TEXT UNIQUE NOT NULL,
        asset_type TEXT,
        particulars TEXT,
        serial_number TEXT,
        installation_date TEXT,
        current_hours REAL DEFAULT 0.0,
        notes TEXT,
        FOREIGN KEY (asset_id) REFERENCES assets (id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS asset_expenses (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        asset_id INTEGER NOT NULL,
        expense_date TEXT NOT NULL,
        expense_type TEXT NOT NULL,
        description TEXT,
        parts_cost REAL DEFAULT 0.0,
        labour_cost REAL DEFAULT 0.0,
        other_cost REAL DEFAULT 0.0,
        other_cost_desc TEXT,
        amount REAL DEFAULT 0.0,
        vendor TEXT,
        bill_number TEXT,
        payment_method TEXT DEFAULT 'Cash',
        bill_photo_path TEXT,
        spare_part_category TEXT,
        spare_part_name TEXT,
        custom_spare_part_name TEXT,
        quantity REAL DEFAULT 1.0,
        unit_price REAL DEFAULT 0.0,
        notes TEXT,
        created_at TEXT,
        updated_at TEXT,
        FOREIGN KEY (asset_id) REFERENCES assets (id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS asset_maintenance (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        asset_id INTEGER NOT NULL,
        maintenance_date TEXT NOT NULL,
        maintenance_type TEXT NOT NULL,
        description TEXT,
        parts_cost REAL DEFAULT 0.0,
        labour_cost REAL DEFAULT 0.0,
        cost REAL DEFAULT 0.0,
        vendor TEXT,
        bill_number TEXT,
        spare_part_category TEXT,
        spare_part_name TEXT,
        custom_spare_part_name TEXT,
        quantity REAL DEFAULT 1.0,
        unit_price REAL DEFAULT 0.0,
        invoice_photo_path TEXT,
        next_due_date TEXT,
        next_due_km REAL DEFAULT 0.0,
        next_due_hours REAL DEFAULT 0.0,
        status TEXT DEFAULT 'Scheduled',
        notes TEXT,
        created_at TEXT,
        updated_at TEXT,
        FOREIGN KEY (asset_id) REFERENCES assets (id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS asset_maintenance_parts (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        maintenance_id INTEGER NOT NULL,
        category TEXT,
        spare_part TEXT,
        custom_part_name TEXT,
        quantity REAL DEFAULT 1.0,
        unit_price REAL DEFAULT 0.0,
        total_cost REAL DEFAULT 0.0,
        created_at TEXT,
        FOREIGN KEY (maintenance_id) REFERENCES asset_maintenance (id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS asset_documents (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        asset_id INTEGER NOT NULL,
        document_type TEXT NOT NULL,
        file_path TEXT NOT NULL,
        file_name TEXT,
        description TEXT,
        upload_date TEXT,
        created_at TEXT,
        FOREIGN KEY (asset_id) REFERENCES assets (id) ON DELETE CASCADE
      )
    ''');
  }

  
  Future<void> _createVMExpenseTables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS expense_types (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        description TEXT,
        active INTEGER DEFAULT 1,
        display_order INTEGER DEFAULT 0,
        created_at TEXT,
        updated_at TEXT
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS expenses (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        expense_number TEXT,
        asset_type TEXT NOT NULL,
        asset_id INTEGER NOT NULL,
        expense_type_id INTEGER NOT NULL,
        expense_date TEXT NOT NULL,
        expense_time TEXT,
        status TEXT DEFAULT 'Draft',
        description TEXT,
        vendor_id INTEGER,
        invoice_number TEXT,
        invoice_date TEXT,
        po_number TEXT,
        work_order_number TEXT,
        remarks TEXT,
        base_cost REAL DEFAULT 0.0,
        labour_cost REAL DEFAULT 0.0,
        service_charges REAL DEFAULT 0.0,
        transportation_cost REAL DEFAULT 0.0,
        other_charges REAL DEFAULT 0.0,
        other_details TEXT,
        subtotal REAL DEFAULT 0.0,
        discount REAL DEFAULT 0.0,
        taxable_amount REAL DEFAULT 0.0,
        tax_amount REAL DEFAULT 0.0,
        total_amount REAL DEFAULT 0.0,
        paid_amount REAL DEFAULT 0.0,
        pending_amount REAL DEFAULT 0.0,
        payment_status TEXT DEFAULT 'Unpaid',
        created_at TEXT,
        updated_at TEXT
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS expense_cost_fields (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        description TEXT,
        field_type TEXT,
        calculation_type TEXT,
        active INTEGER DEFAULT 1,
        required INTEGER DEFAULT 0,
        display_order INTEGER DEFAULT 0
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS expense_cost_items (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        expense_id INTEGER NOT NULL,
        cost_field_id INTEGER NOT NULL,
        value TEXT,
        calculation_type TEXT,
        FOREIGN KEY (expense_id) REFERENCES expenses (id) ON DELETE CASCADE
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS expense_attachments (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        expense_id INTEGER NOT NULL,
        file_name TEXT,
        file_path TEXT,
        file_type TEXT,
        uploaded_at TEXT,
        FOREIGN KEY (expense_id) REFERENCES expenses (id) ON DELETE CASCADE
      )
    ''');
  }

  Future<void> _createSparePartsMasterTables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS spare_part_categories (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        asset_type TEXT NOT NULL,
        vehicle_type TEXT,
        machine_type TEXT,
        status TEXT DEFAULT 'Active',
        created_at TEXT,
        updated_at TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS spare_parts (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        category_id INTEGER NOT NULL,
        name TEXT NOT NULL,
        asset_type TEXT NOT NULL,
        vehicle_type TEXT,
        machine_type TEXT,
        status TEXT DEFAULT 'Active',
        created_at TEXT,
        updated_at TEXT,
        FOREIGN KEY (category_id) REFERENCES spare_part_categories (id) ON DELETE CASCADE
      )
    ''');

    // Ensure the unique constraint doesn't block — we handle duplicates in the service
    try {
      await db.execute('CREATE INDEX IF NOT EXISTS idx_spc_name_type ON spare_part_categories (name, asset_type, vehicle_type, machine_type)');
    } catch (_) {}
    try {
      await db.execute('CREATE INDEX IF NOT EXISTS idx_sp_name_cat ON spare_parts (name, category_id)');
    } catch (_) {}
  }

  // Helper methods for CRUD operations
  Future<int> insert(String table, Map<String, dynamic> data) async {
    final db = await database;
    final row = Map<String, dynamic>.from(data);
    if (!row.containsKey('offline_id') || row['offline_id'] == null || row['offline_id'].toString().isEmpty) {
      try {
        final devId = await SyncService.getDeviceIdStatic();
        row['offline_id'] = '${devId}_${table}_${DateTime.now().microsecondsSinceEpoch}';
      } catch (_) {}
    }
    try {
      final tableInfo = await db.rawQuery("PRAGMA table_info($table)");
      final cols = tableInfo.map((c) => c['name'].toString()).toSet();
      if (cols.contains('is_dirty')) {
        row['is_dirty'] = 1;
      }
    } catch (_) {}
    final id = await db.insert(table, row);
    // Immediately sync the affected table directly in the background
    SyncService().syncTable(table).then((_) {
      SyncService.triggerAutoSync(debounceSeconds: 2);
    }).catchError((_) {
      SyncService.triggerAutoSync(debounceSeconds: 2);
    });
    return id;
  }

  Future<List<Map<String, dynamic>>> queryAll(String table) async {
    final db = await database;
    return await db.query(table);
  }

  Future<int> update(String table, Map<String, dynamic> data, int id) async {
    final db = await database;
    final updateData = Map<String, dynamic>.from(data);
    try {
      final tableInfo = await db.rawQuery("PRAGMA table_info($table)");
      final cols = tableInfo.map((c) => c['name'].toString()).toSet();
      if (cols.contains('is_dirty')) {
        updateData['is_dirty'] = 1;
      }
    } catch (_) {}
    final count = await db.update(table, updateData, where: 'id = ?', whereArgs: [id]);
    // Immediately sync the updated table directly in the background
    SyncService().syncTable(table).then((_) {
      SyncService.triggerAutoSync(debounceSeconds: 2);
    }).catchError((_) {
      SyncService.triggerAutoSync(debounceSeconds: 2);
    });
    return count;
  }

  Future<int> delete(String table, int id) async {
    final db = await database;
    final count = await db.delete(table, where: 'id = ?', whereArgs: [id]);
    SyncService().syncTable(table).then((_) {
      SyncService.triggerAutoSync(debounceSeconds: 2);
    }).catchError((_) {
      SyncService.triggerAutoSync(debounceSeconds: 2);
    });
    return count;
  }

  Future<Map<String, dynamic>?> queryById(String table, int id) async {
    final db = await database;
    final results = await db.query(table, where: 'id = ?', whereArgs: [id]);
    return results.isNotEmpty ? results.first : null;
  }
}


