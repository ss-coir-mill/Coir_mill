import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:mysql_client/mysql_client.dart';
import 'package:path/path.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'sync_service.dart';

/// Configuration for Hostinger Cloud MySQL Database
class CloudDatabaseConfig {
  static const String defaultHost = String.fromEnvironment('DB_HOST', defaultValue: '193.203.184.96');
  static const int defaultPort = int.fromEnvironment('DB_PORT', defaultValue: 3306);
  static const String defaultUser = String.fromEnvironment('DB_USER', defaultValue: 'u528000132_ssms_user');
  static const String defaultPassword = String.fromEnvironment('DB_PASS', defaultValue: 'Saravaa100%');
  static const String defaultDatabase = String.fromEnvironment('DB_NAME', defaultValue: 'u528000132_ssms_db');
}

/// Helper to provide drop-in compatibility for Sqflite.firstIntValue
class Sqflite {
  static int? firstIntValue(List<Map<String, dynamic>> rows) {
    if (rows.isEmpty) return null;
    final val = rows.first.values.first;
    if (val == null) return null;
    if (val is int) return val;
    if (val is num) return val.toInt();
    return int.tryParse(val.toString());
  }
}

/// Direct Cloud MySQL Database Helper replacing local SQLite
class DatabaseHelper {
  static final DatabaseHelper _instance = DatabaseHelper._internal();
  factory DatabaseHelper() => _instance;
  DatabaseHelper._internal();

  static MySQLConnectionPool? _pool;
  static final Map<String, Set<String>> _tableColumnsCache = {};
  static bool _initialized = false;
  static Completer<void>? _initCompleter;

  static const Set<String> knownTenantTables = {
    'accounts', 'app_configurations', 'asset_documents', 'asset_expense_parts',
    'asset_expenses', 'asset_maintenance', 'asset_maintenance_parts', 'assets',
    'attendances', 'audit_logs', 'clients', 'companies',
    'employees', 'expense_attachments', 'expense_cost_fields', 'expense_cost_items',
    'expense_types', 'expenses', 'factory_assets', 'factory_maintenance_particulars',
    'factory_maintenance_records', 'gst_customers', 'gst_invoice_items', 'gst_invoices',
    'inventory_ledger', 'invoice_items', 'invoices', 'job_types', 'job_work_entries',
    'organizations',
    'payrolls', 'permissions', 'product_entries', 'product_types', 'products', 'ratio_configs',
    'raw_material_purchases', 'role_permissions', 'roles',
    'spare_part_categories', 'spare_parts', 'transactions',
    'unit_configs', 'user_roles', 'users', 'vehicle_documents',
    'vehicle_maintenance_documents', 'vehicle_maintenance_particulars',
    'vehicle_maintenance_records', 'vehicles', 'vendors', 'wage_records',
  };

  static MySQLConnectionPool? get currentPool => _pool;
  static bool get isInitialized => _initialized && _pool != null;
  static Future<void> ensureInitialized() => _ensureInitialized();

  static DateTime _lastResetTime = DateTime.fromMillisecondsSinceEpoch(0);
  static bool _isResetting = false;

  /// Explicitly switches the database pool to a dedicated per-company database (or resets connection)
  static Future<void> switchCompanyDatabase({
    required String dbName,
    String? host,
    int? port,
    String? user,
    String? pass,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('cloud_mysql_db', dbName);
      if (host != null && host.isNotEmpty) await prefs.setString('cloud_mysql_host', host);
      if (port != null && port > 0) await prefs.setInt('cloud_mysql_port', port);
      if (user != null && user.isNotEmpty) await prefs.setString('cloud_mysql_user', user);
      if (pass != null && pass.isNotEmpty) await prefs.setString('cloud_mysql_pass', pass);
    } catch (_) {}

    _lastResetTime = DateTime.fromMillisecondsSinceEpoch(0); // bypass debounce
    final oldPool = _pool;
    _pool = null;
    _initialized = false;
    _initCompleter = null;
    _tableColumnsCache.clear();
    try {
      if (oldPool != null) {
        await oldPool.close();
      }
    } catch (_) {}
  }

  /// Safely closes and resets the connection pool so fresh sockets can be spawned (debounced)
  static Future<void> resetPool() async {
    final now = DateTime.now();
    // Debounce resets within 2 seconds to avoid cascading resets when multiple sockets drop at once
    if (now.difference(_lastResetTime).inMilliseconds < 2000) {
      return;
    }
    _lastResetTime = now;
    if (_isResetting) return;
    _isResetting = true;

    final oldPool = _pool;
    _pool = null;
    _initialized = false;
    _initCompleter = null;

    try {
      if (oldPool != null) {
        try {
          await oldPool.close();
        } catch (_) {}
      }
    } finally {
      _isResetting = false;
    }
  }

  /// Determines whether an exception is related to socket/TCP disconnects or server timeouts
  static bool isConnectionOrSocketError(dynamic e) {
    if (e == null) return false;
    if (e is SocketException || e is HttpException) return true;
    final s = e.toString().toLowerCase();
    return s.contains('socketexception') ||
        s.contains('connection reset') ||
        s.contains('connection refused') ||
        s.contains('broken pipe') ||
        s.contains('errno = 104') ||
        s.contains('errno = 32') ||
        s.contains('errno = 111') ||
        s.contains('errno = 110') ||
        s.contains('connection closed') ||
        s.contains('connection is closed') ||
        s.contains('cannot connect') ||
        s.contains('can not connect') ||
        s.contains('status is not fresh') ||
        s.contains('bad state') ||
        s.contains('closed socket') ||
        s.contains('handshake') ||
        s.contains('timed out');
  }

  /// Returns the CloudDatabaseExecutor interface (compatible with legacy db methods)
  Future<CloudDatabaseExecutor> get database async {
    await _ensureInitialized();
    final pool = _pool!;
    final companyId = await _getCompanyId();
    return CloudDatabaseExecutor._(
      pool: pool,
      tableColumns: _tableColumnsCache,
      companyId: companyId,
    );
  }

  static Future<int?> _getCompanyId() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getInt('company_id');
    } catch (_) {
      return null;
    }
  }

  /// Initializes cloud connection pool and removes any legacy local SQLite database
  static Future<void> _ensureInitialized() async {
    if (_pool != null && _initialized) return;

    if (_initCompleter != null) {
      await _initCompleter!.future;
      return;
    }

    _initCompleter = Completer<void>();

    try {
      // 1. Physically delete any legacy local SQLite file from user storage
      await removeLocalDatabaseFiles();

      // 2. Read connection settings (defaults to Hostinger VPS)
      String host = CloudDatabaseConfig.defaultHost;
      int port = CloudDatabaseConfig.defaultPort;
      String user = CloudDatabaseConfig.defaultUser;
      String pass = CloudDatabaseConfig.defaultPassword;
      String dbName = CloudDatabaseConfig.defaultDatabase;

      try {
        final prefs = await SharedPreferences.getInstance();
        host = prefs.getString('cloud_mysql_host') ?? host;
        port = prefs.getInt('cloud_mysql_port') ?? port;
        user = prefs.getString('cloud_mysql_user') ?? user;
        pass = prefs.getString('cloud_mysql_pass') ?? pass;
        dbName = prefs.getString('cloud_mysql_db') ?? dbName;
      } catch (_) {}

      debugPrint(
        '[DatabaseHelper] Connecting directly to Cloud MySQL database: $host:$port/$dbName',
      );

      _pool = MySQLConnectionPool(
        host: host,
        port: port,
        userName: user,
        password: pass,
        databaseName: dbName,
        maxConnections: 3,
        secure: false,
        timeoutMs: 10000,
      );

      // 3. Introspect all table columns from MySQL information_schema once
      if (_tableColumnsCache.isEmpty) {
        try {
          final res = await _pool!.execute(
            'SELECT table_name, column_name FROM information_schema.columns WHERE table_schema = :db',
            {'db': dbName},
          );
          for (final r in res.rows) {
            final tbl = r.assoc()['table_name']?.toString().toLowerCase();
            final col = r.assoc()['column_name']?.toString().toLowerCase();
            if (tbl != null && col != null) {
              _tableColumnsCache.putIfAbsent(tbl, () => <String>{}).add(col);
            }
          }
          debugPrint(
            '[DatabaseHelper] Cloud DB introspected: ${_tableColumnsCache.keys.length} tables cached.',
          );
        } catch (e) {
          debugPrint('[DatabaseHelper] Note loading schema columns: $e');
        }
      }

      _initialized = true;
      _initCompleter?.complete();
    } catch (e) {
      debugPrint('[DatabaseHelper] Initialization error: $e');
      _initCompleter?.completeError(e);
      _initCompleter = null;
      rethrow;
    } finally {
      _initCompleter = null;
    }
  }

  /// Ping the Cloud MySQL database to verify live connectivity
  Future<bool> pingCloudDatabase() async {
    try {
      await ensureInitialized();
      final p = _pool;
      if (p == null) return false;
      final res = await p.execute('SELECT 1 as ping');
      return res.rows.isNotEmpty;
    } catch (e) {
      debugPrint('[DatabaseHelper] Cloud DB ping error: $e');
      if (isConnectionOrSocketError(e)) {
        await resetPool();
      }
      return false;
    }
  }

  /// Removes any old local SQLite database file to guarantee data is stored only in the cloud
  static Future<void> removeLocalDatabaseFiles() async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final localDb = File(join(dir.path, 'ssms_account_manager.db'));
      if (await localDb.exists()) {
        await localDb.delete();
        debugPrint(
          '[DatabaseHelper] Legacy local SQLite database file removed.',
        );
      }
      final wal = File(join(dir.path, 'ssms_account_manager.db-wal'));
      if (await wal.exists()) await wal.delete();
      final shm = File(join(dir.path, 'ssms_account_manager.db-shm'));
      if (await shm.exists()) await shm.delete();
    } catch (e) {
      // Ignore directory lookup exceptions on testing environments
    }
  }

  // ── Helper methods matching legacy DatabaseHelper API ───────────────────────

  Future<List<Map<String, dynamic>>> query(
    String table, {
    bool? distinct,
    List<String>? columns,
    String? where,
    List<Object?>? whereArgs,
    String? groupBy,
    String? having,
    String? orderBy,
    int? limit,
    int? offset,
  }) async {
    final effectiveTable = table == 'organisations' ? 'organizations' : table;
    final db = await database;
    final rows = await db.query(
      effectiveTable,
      distinct: distinct,
      columns: columns,
      where: where,
      whereArgs: whereArgs,
      groupBy: groupBy,
      having: having,
      orderBy: orderBy,
      limit: limit,
      offset: offset,
    );
    if (table == 'organisations' || effectiveTable == 'organizations') {
      return rows.map((r) {
        final m = Map<String, dynamic>.from(r);
        if (m.containsKey('organization_id') && !m.containsKey('id')) {
          m['id'] = m['organization_id'];
        }
        if (m.containsKey('org_name') && !m.containsKey('name')) {
          m['name'] = m['org_name'];
        }
        return m;
      }).toList();
    }
    return rows;
  }

  Future<List<Map<String, dynamic>>> queryAll(String table) async {
    return await query(table);
  }

  Future<Map<String, dynamic>?> queryById(String table, int id) async {
    final db = await database;
    final results = await db.query(
      table,
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return results.isNotEmpty ? results.first : null;
  }

  Future<int> insert(String table, Map<String, dynamic> data) async {
    final db = await database;
    return await db.insert(table, data);
  }

  Future<int> update(String table, Map<String, dynamic> data, int id) async {
    final db = await database;
    final pk = (table.toLowerCase() == 'organizations' || table.toLowerCase() == 'organisations') ? 'organization_id' : 'id';
    return await db.update(table, data, where: '$pk = ?', whereArgs: [id]);
  }

  Future<int> delete(String table, int id) async {
    final db = await database;
    final pk = (table.toLowerCase() == 'organizations' || table.toLowerCase() == 'organisations') ? 'organization_id' : 'id';
    return await db.delete(table, where: '$pk = ?', whereArgs: [id]);
  }

  Future<List<Map<String, dynamic>>> rawQuery(String sql, [List<Object?>? arguments]) async {
    final db = await database;
    return await db.rawQuery(sql, arguments);
  }


  Future<void> populateInitialConfigDefaults([dynamic db]) async {
    try {
      final executor = (db is CloudDatabaseExecutor) ? db : (await database);
      final categories = [
        'Wage Type',
        'Payment Account',
        'Maintenance Type',
        'Expense Type',
        'Unit of Measurement',
        'Unit Type',
        'Vehicle Type',
        'Machine Type',
        'Customer Group',
        'Vendor Group',
      ];
      for (final cat in categories) {
        final existing = await executor.query(
          'app_configurations',
          where: 'category = ?',
          whereArgs: [cat],
          limit: 1,
        );
        if (existing.isEmpty) {
          final defaults = _getDefaultsForCategory(cat);
          for (final item in defaults) {
            await executor.insert('app_configurations', {
              'category': cat,
              'name': item,
              'status': 'Active',
              'created_at': DateTime.now().toIso8601String(),
            });
          }
        }
      }
    } catch (_) {}
  }

  static List<String> getDefaultsForCategory(String category) {
    switch (category) {
      case 'Wage Type':
        return ['Monthly', 'Daily', 'Per Unit', 'Hourly'];
      case 'Payment Account':
        return ['Petty Cash', 'Cash', 'Bank Account'];
      case 'Payment Account Type':
        return ['Cash', 'Bank Account', 'Petty Cash', 'Current Account', 'Savings Account'];
      case 'Maintenance Type':
        return [
          'Preventive Maintenance',
          'Breakdown Maintenance',
          'General Service',
          'Repair',
        ];
      case 'Expense Type':
        return ['Spare Part', 'Service', 'Repair', 'Fuel', 'Lubricant', 'Other'];
      case 'Unit of Measurement':
        return ['KG', 'Bags', 'Pieces', 'Bundles', 'Loads', 'Tons', 'Meters'];
      case 'Unit Type':
        return ['KGs', 'Bags', 'Pieces', 'Bundles', 'Loads'];
      case 'Vehicle Type':
        return ['Lorry', 'Tractor', 'Van', 'Pickup', 'Auto', 'Forklift', 'Tipper'];
      case 'Vehicle Expense Type':
        return ['Diesel', 'Driver Bata', 'Toll', 'Oil & Lubricant', 'Tyre', 'Tax & Permit', 'Insurance', 'FC & Fitness', 'Service', 'Repair', 'Other'];
      case 'Vehicle Maintenance Type':
        return ['Preventive Maintenance', 'Breakdown Maintenance', 'Periodic Service', 'Inspection', 'Oil Change', 'Tyre Alignment'];
      case 'Vehicle Document Type':
        return ['RC Book', 'Insurance', 'FC Certificate', 'Pollution Certificate', 'Road Tax', 'National Permit', 'State Permit'];
      case 'Machine Type':
        return ['Decorticator', 'Baling Press', 'Conveyor', 'Crusher', 'Sieving Machine', 'Auto Feeder', 'Generator'];
      case 'Machine Expense Type':
        return ['Electricity', 'Grease & Oil', 'Spare Part', 'Operator Bata', 'Service Labor', 'Belt Replacement', 'Other'];
      case 'Machine Maintenance Type':
        return ['Preventive Maintenance', 'Breakdown Maintenance', 'Weekly Greasing', 'Blade Sharpening', 'Motor Overhaul'];
      case 'Machine Document Type':
        return ['Invoice', 'Warranty Card', 'AMC Contract', 'Service Manual', 'Test Certificate'];
      case 'System Settings':
        return ['Standard Working Hours/Day', 'Working Days/Month'];
      case 'Customer Group':
        return ['Wholesale', 'Retail', 'Interstate', 'Export', 'Corporate'];
      case 'Vendor Group':
        return ['Raw Material', 'Spare Parts', 'Transporter', 'Service Provider', 'Packaging'];
      default:
        return [];
    }
  }

  static List<String> _getDefaultsForCategory(String category) => getDefaultsForCategory(category);
}

/// Executor class that translates query/insert/update/delete/transaction directly to MySQL Cloud queries
class CloudDatabaseExecutor {
  final MySQLConnectionPool? pool;
  final MySQLConnection? conn;
  final Map<String, Set<String>> tableColumns;
  final int? companyId;

  CloudDatabaseExecutor._({
    this.pool,
    this.conn,
    required this.tableColumns,
    this.companyId,
  }) : assert(pool != null || conn != null);

  Future<IResultSet> _executeSql(
    String sql,
    Map<String, dynamic> params,
  ) async {
    int attempts = 0;
    const int maxAttempts = 3;

    while (true) {
      attempts++;
      try {
        if (conn != null) {
          return await conn!.execute(sql, params);
        } else {
          var activePool = DatabaseHelper.currentPool ?? pool;
          if (activePool == null || !DatabaseHelper.isInitialized) {
            await DatabaseHelper.ensureInitialized();
            activePool = DatabaseHelper.currentPool ?? pool;
          }
          if (activePool == null) {
            throw StateError('Cloud MySQL connection pool is not available.');
          }
          return await activePool.execute(sql, params);
        }
      } catch (e) {
        final isConnErr = DatabaseHelper.isConnectionOrSocketError(e);
        if (conn == null && isConnErr && attempts < maxAttempts) {
          debugPrint(
            '[DatabaseHelper] Cloud DB connection error ($e). Reconnecting pool (attempt $attempts/$maxAttempts)...',
          );
          await DatabaseHelper.resetPool();
          await DatabaseHelper.ensureInitialized();
          await Future.delayed(Duration(milliseconds: 200 * attempts));
          continue;
        }
        rethrow;
      }
    }
  }

  /// Converts '?' placeholders in SQL to ':p0', ':p1', etc. for mysql_client
  String _convertPositionalToNamed(
    String sql,
    List<dynamic>? args,
    Map<String, dynamic> outParams, {
    String prefix = 'p',
  }) {
    if (args == null || args.isEmpty) return sql;
    int idx = 0;
    final buffer = StringBuffer();
    for (int i = 0; i < sql.length; i++) {
      if (sql[i] == '?' && idx < args.length) {
        final paramName = '$prefix$idx';
        buffer.write(':$paramName');
        outParams[paramName] = _sanitizeParam(args[idx]);
        idx++;
      } else {
        buffer.write(sql[i]);
      }
    }
    return buffer.toString();
  }

  dynamic _sanitizeParam(dynamic val) {
    if (val == null) return null;
    if (val is bool) return val ? 1 : 0;
    if (val is DateTime) {
      return val.toIso8601String().replaceAll('T', ' ').split('.').first;
    }
    if (val is Map || val is List) {
      return jsonEncode(val);
    }
    return val;
  }

  String _resolveTable(String table) {
    if (table.toLowerCase() == 'organisations') return 'organizations';
    return table;
  }

  /// Executes SELECT query directly against MySQL cloud database
  Future<List<Map<String, dynamic>>> query(
    String table, {
    bool? distinct,
    List<String>? columns,
    String? where,
    List<Object?>? whereArgs,
    String? groupBy,
    String? having,
    String? orderBy,
    int? limit,
    int? offset,
  }) async {
    table = _resolveTable(table);
    String sql = 'SELECT ';
    if (distinct == true) sql += 'DISTINCT ';
    if (columns != null && columns.isNotEmpty) {
      sql += columns
          .map((c) => c.contains('(') || c.contains('*') ? c : '`$c`')
          .join(', ');
    } else {
      sql += '*';
    }
    sql += ' FROM `$table`';

    final params = <String, dynamic>{};
    final whereParts = <String>[];

    // Multi-tenant check: if table has company_id, enforce it if not explicitly in where
    final cols = tableColumns[table.toLowerCase()];
    final isTenantTable = (cols != null && cols.contains('company_id')) ||
        DatabaseHelper.knownTenantTables.contains(table.toLowerCase());
    if (isTenantTable &&
        table != 'companies' &&
        table != 'organisations' &&
        table != 'organizations' &&
        table != 'permissions' &&
        table != 'role_permissions' &&
        table != 'roles' &&
        table != 'role_companies' &&
        table != 'users') {
      final hasExplicitCompany =
          where != null && where.toLowerCase().contains('company_id');
      if (!hasExplicitCompany && companyId != null) {
        whereParts.add('company_id = :comp_id');
        params['comp_id'] = companyId;
      }
    }

    if (where != null && where.trim().isNotEmpty) {
      whereParts.add(
        '(${_convertPositionalToNamed(where, whereArgs, params, prefix: 'w')})',
      );
    }

    if (whereParts.isNotEmpty) {
      sql += ' WHERE ${whereParts.join(' AND ')}';
    }

    if (groupBy != null && groupBy.isNotEmpty) {
      sql += ' GROUP BY $groupBy';
    }
    if (having != null && having.isNotEmpty) {
      sql += ' HAVING $having';
    }
    if (orderBy != null && orderBy.isNotEmpty) {
      sql += ' ORDER BY $orderBy';
    }
    if (limit != null) {
      sql += ' LIMIT $limit';
    }
    if (offset != null) {
      sql += ' OFFSET $offset';
    }

    final res = await _executeSql(sql, params);
    if (table == 'organizations') {
      return res.rows.map((r) {
        final m = Map<String, dynamic>.from(r.typedAssoc());
        return {
          ...m,
          'id': m['organization_id'] ?? m['id'],
          'name': m['org_name'] ?? m['name'],
          'status': m['status'] ?? (m['is_active'] == 0 ? 'Inactive' : 'Active'),
        };
      }).toList();
    }
    return res.rows
        .map((r) => Map<String, dynamic>.from(r.typedAssoc()))
        .toList();
  }

  /// Executes INSERT directly into MySQL cloud database table
  Future<int> insert(
    String table,
    Map<String, dynamic> values, {
    String? nullColumnHack,
    dynamic conflictAlgorithm,
  }) async {
    table = _resolveTable(table);
    final data = Map<String, dynamic>.from(values);

    if (table == 'organizations') {
      if (data.containsKey('name') && !data.containsKey('org_name')) {
        data['org_name'] = data['name'];
      }
      if (data.containsKey('status') && !data.containsKey('is_active')) {
        data['is_active'] = (data['status'].toString().toLowerCase() == 'active' ? 1 : 0);
      }
    }

    // Introspect table columns and strip unsupported keys
    final cols = tableColumns[table.toLowerCase()];
    if (cols != null && cols.isNotEmpty) {
      data.removeWhere((k, _) => !cols.contains(k.toLowerCase()));
    }

    // Drop auto-increment null/0 ID
    if (data.containsKey('id') &&
        (data['id'] == null || data['id'] == 0 || data['id'] == '0')) {
      data.remove('id');
    }

    // Auto-populate company_id if table supports it
    final isTenant = (cols != null && cols.contains('company_id')) ||
        DatabaseHelper.knownTenantTables.contains(table.toLowerCase());
    if (isTenant && !data.containsKey('company_id') && companyId != null) {
      data['company_id'] = companyId;
    }

    if (data.isEmpty) return 0;

    final fieldNames = data.keys.toList();
    final params = <String, dynamic>{};
    for (int i = 0; i < fieldNames.length; i++) {
      final key = fieldNames[i];
      final paramName = 'ins_$i';
      params[paramName] = _sanitizeParam(data[key]);
    }

    final colList = fieldNames.map((c) => '`$c`').join(', ');
    final valList = List.generate(fieldNames.length, (i) => ':ins_$i').join(', ');
    final sql = 'INSERT INTO `$table` ($colList) VALUES ($valList)';

    final res = await _executeSql(sql, params);
    SyncService.notifyDataChanged();
    final lastId = res.lastInsertID.toInt();
    if (lastId == 0 && data.containsKey('id') && data['id'] is num && (data['id'] as num) > 0) {
      return (data['id'] as num).toInt();
    }
    return lastId;
  }

  /// Executes UPDATE directly in MySQL cloud database table
  Future<int> update(
    String table,
    Map<String, dynamic> values, {
    String? where,
    List<Object?>? whereArgs,
    dynamic conflictAlgorithm,
  }) async {
    table = _resolveTable(table);
    final data = Map<String, dynamic>.from(values);
    data.remove('id'); // Do not alter primary key

    if (table == 'organizations') {
      if (data.containsKey('name') && !data.containsKey('org_name')) {
        data['org_name'] = data['name'];
      }
      if (data.containsKey('status') && !data.containsKey('is_active')) {
        data['is_active'] = (data['status'].toString().toLowerCase() == 'active' ? 1 : 0);
      }
      if (where != null && where.contains('id =')) {
        where = where.replaceAll('id =', 'organization_id =');
      }
    }

    final cols = tableColumns[table.toLowerCase()];
    if (cols != null && cols.isNotEmpty) {
      data.removeWhere((k, _) => !cols.contains(k.toLowerCase()));
    }

    if (data.isEmpty) return 0;

    final params = <String, dynamic>{};
    final setList = <String>[];
    int idx = 0;
    for (final entry in data.entries) {
      final paramName = 'upd_$idx';
      setList.add('`${entry.key}` = :$paramName');
      params[paramName] = _sanitizeParam(entry.value);
      idx++;
    }

    String sql = 'UPDATE `$table` SET ${setList.join(', ')}';
    final whereParts = <String>[];

    // Multi-tenant enforcement for updates
    final isTenantTable = (cols != null && cols.contains('company_id')) ||
        DatabaseHelper.knownTenantTables.contains(table.toLowerCase());
    if (isTenantTable &&
        table != 'companies' &&
        table != 'organisations' &&
        table != 'organizations' &&
        table != 'permissions' &&
        table != 'role_permissions' &&
        table != 'roles' &&
        table != 'role_companies' &&
        table != 'users') {
      final hasExplicitCompany =
          where != null && where.toLowerCase().contains('company_id');
      if (!hasExplicitCompany && companyId != null) {
        whereParts.add('company_id = :comp_id');
        params['comp_id'] = companyId;
      }
    }

    if (where != null && where.trim().isNotEmpty) {
      whereParts.add(
        '(${_convertPositionalToNamed(where, whereArgs, params, prefix: 'w')})',
      );
    }
    if (whereParts.isNotEmpty) {
      sql += ' WHERE ${whereParts.join(' AND ')}';
    }

    final res = await _executeSql(sql, params);
    SyncService.notifyDataChanged();
    return res.affectedRows.toInt();
  }

  /// Executes DELETE directly from MySQL cloud database table
  Future<int> delete(
    String table, {
    String? where,
    List<Object?>? whereArgs,
  }) async {
    table = _resolveTable(table);
    if (table == 'organizations') {
      if (where != null && where.contains('id =')) {
        where = where.replaceAll('id =', 'organization_id =');
      }
    }

    final params = <String, dynamic>{};
    String sql = 'DELETE FROM `$table`';
    final whereParts = <String>[];

    final cols = tableColumns[table.toLowerCase()];
    final isTenantTable = (cols != null && cols.contains('company_id')) ||
        DatabaseHelper.knownTenantTables.contains(table.toLowerCase());
    if (isTenantTable &&
        table != 'companies' &&
        table != 'organisations' &&
        table != 'organizations' &&
        table != 'permissions' &&
        table != 'role_permissions' &&
        table != 'roles' &&
        table != 'role_companies' &&
        table != 'users') {
      final hasExplicitCompany =
          where != null && where.toLowerCase().contains('company_id');
      if (!hasExplicitCompany && companyId != null) {
        whereParts.add('company_id = :comp_id');
        params['comp_id'] = companyId;
      }
    }

    if (where != null && where.trim().isNotEmpty) {
      whereParts.add(
        '(${_convertPositionalToNamed(where, whereArgs, params, prefix: 'd')})',
      );
    }
    if (whereParts.isNotEmpty) {
      sql += ' WHERE ${whereParts.join(' AND ')}';
    }

    final res = await _executeSql(sql, params);
    SyncService.notifyDataChanged();
    return res.affectedRows.toInt();
  }


  /// Executes raw SQL query directly on MySQL cloud database
  Future<List<Map<String, dynamic>>> rawQuery(
    String sql, [
    List<Object?>? arguments,
  ]) async {
    final trimmed = sql.trim();

    // Emulate PRAGMA table_info(table) for backwards compatibility
    final pragmaMatch = RegExp(
      r'^PRAGMA\s+table_info\s*\(\s*([a-zA-Z0-9_]+)\s*\)',
      caseSensitive: false,
    ).firstMatch(trimmed);
    if (pragmaMatch != null) {
      final tbl = pragmaMatch.group(1)!;
      final res = await _executeSql('SHOW COLUMNS FROM `$tbl`', {});
      return res.rows.map((r) => {'name': r.assoc()['Field']}).toList();
    }

    final params = <String, dynamic>{};
    final convertedSql = _convertPositionalToNamed(sql, arguments, params);
    final res = await _executeSql(convertedSql, params);
    return res.rows
        .map((r) => Map<String, dynamic>.from(r.typedAssoc()))
        .toList();
  }

  /// Executes raw INSERT query directly on MySQL cloud database
  Future<int> rawInsert(String sql, [List<Object?>? arguments]) async {
    final params = <String, dynamic>{};
    final convertedSql = _convertPositionalToNamed(sql, arguments, params);
    final res = await _executeSql(convertedSql, params);
    SyncService.notifyDataChanged();
    return res.lastInsertID.toInt();
  }

  /// Executes raw UPDATE query directly on MySQL cloud database
  Future<int> rawUpdate(String sql, [List<Object?>? arguments]) async {
    final params = <String, dynamic>{};
    final convertedSql = _convertPositionalToNamed(sql, arguments, params);
    final res = await _executeSql(convertedSql, params);
    SyncService.notifyDataChanged();
    return res.affectedRows.toInt();
  }

  /// Executes raw DELETE query directly on MySQL cloud database
  Future<int> rawDelete(String sql, [List<Object?>? arguments]) async {
    return rawUpdate(sql, arguments);
  }

  /// Executes generic SQL command
  Future<void> execute(String sql, [List<Object?>? arguments]) async {
    final params = <String, dynamic>{};
    final convertedSql = _convertPositionalToNamed(sql, arguments, params);
    await _executeSql(convertedSql, params);
  }

  /// Executes multiple SQL commands inside an atomic MySQL transaction directly on cloud database
  Future<T> transaction<T>(
    Future<T> Function(CloudDatabaseExecutor txn) action, {
    bool? exclusive,
  }) async {
    if (conn != null) {
      // Already inside a transaction
      return await action(this);
    }

    int attempts = 0;
    const int maxAttempts = 2;

    while (true) {
      attempts++;
      try {
        if (DatabaseHelper.currentPool == null || !DatabaseHelper.isInitialized) {
          await DatabaseHelper.ensureInitialized();
        }
        final p = DatabaseHelper.currentPool ?? pool ?? DatabaseHelper._pool!;
        return await p.transactional((txConn) async {
          final txn = CloudDatabaseExecutor._(
            conn: txConn,
            tableColumns: tableColumns,
            companyId: companyId,
          );
          return await action(txn);
        });
      } catch (e) {
        if (DatabaseHelper.isConnectionOrSocketError(e)) {
          debugPrint('[DatabaseHelper] Transaction failed due to connection reset: $e');
          await DatabaseHelper.resetPool();
          if (attempts < maxAttempts) {
            debugPrint('[DatabaseHelper] Retrying transaction (attempt $attempts/$maxAttempts)...');
            await DatabaseHelper.ensureInitialized();
            await Future.delayed(Duration(milliseconds: 250 * attempts));
            continue;
          }
        }
        rethrow;
      }
    }
  }
}
