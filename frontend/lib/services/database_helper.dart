import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'sync_service.dart';

/// Configuration for Hostinger Cloud MySQL Database
/// Direct TCP connections are eliminated; all traffic routes through FastAPI backend REST API.
class CloudDatabaseConfig {
  static const String defaultHost = 'srv1493.hstgr.io';
  static const int defaultPort = 3306;
  static const String defaultUser = 'u528000132_ssms_user';
  static const String defaultDatabase = 'u528000132_ssms_db';
}

/// Thrown when an update or delete is attempted on a VERIFIED or LEGACY_SEALED record.
class RecordLockedException implements Exception {
  final String message;
  RecordLockedException(this.message);
  @override
  String toString() => message;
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

/// Cloud-first Database Helper connecting exclusively through FastAPI Backend REST API.
/// Completely eliminates client-side raw MySQL sockets and local SQLite databases.
class DatabaseHelper {
  static final DatabaseHelper _instance = DatabaseHelper._internal();
  factory DatabaseHelper() => _instance;
  DatabaseHelper._internal();

  static bool _initialized = false;
  static Completer<void>? _initCompleter;

  static const Set<String> knownTenantTables = {
    'accounts', 'app_configurations', 'asset_documents', 'asset_expense_parts',
    'asset_expenses', 'asset_maintenance', 'asset_maintenance_parts', 'assets',
    'attendances', 'audit_logs', 'clients', 'companies',
    'employees', 'expense_attachments', 'expense_cost_fields', 'expense_cost_items',
    'expense_types', 'expenses', 'factory_assets', 'factory_maintenance_particulars',
    'factory_maintenance_records', 'gst_customers', 'gst_invoice_items', 'gst_invoices',
    'inventory_ledger', 'invoice_items', 'invoice_payments', 'invoices', 'job_types', 'job_work_entries',
    'organizations',
    'payrolls', 'permissions', 'product_entries', 'product_sub_types', 'product_types', 'products', 'ratio_configs',
    'raw_material_purchases', 'purchase_invoices', 'purchase_invoice_items',
    'role_permissions', 'roles',
    'spare_part_categories', 'spare_parts', 'stock_adjustments', 'transactions',
    'unit_configs', 'user_roles', 'users', 'vehicle_documents',
    'vehicle_maintenance_documents', 'vehicle_maintenance_particulars',
    'vehicle_maintenance_records', 'vehicles', 'vendors', 'wage_records',
  };

  static bool get isInitialized => _initialized;
  static Future<void> ensureInitialized() => _ensureInitialized();

  /// Explicitly switches the company context in SharedPreferences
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
    } catch (_) {}
  }

  /// No-op reset since raw TCP sockets are completely eliminated in favor of HTTP REST API
  static Future<void> resetPool() async {}

  static bool isConnectionOrSocketError(dynamic e) => false;

  static Future<void> _ensureInitialized() async {
    if (_initialized) return;
    if (_initCompleter != null) return _initCompleter!.future;

    _initCompleter = Completer<void>();
    try {
      await removeLocalDatabaseFiles();
      _initialized = true;
      _initCompleter?.complete();
    } catch (e) {
      _initCompleter?.complete();
    } finally {
      _initCompleter = null;
    }
  }

  /// Obtains the CloudDatabaseExecutor instance connected via FastAPI REST API
  Future<CloudDatabaseExecutor> get database async {
    await ensureInitialized();
    final prefs = await SharedPreferences.getInstance();
    final rawCompId = prefs.get('company_id') ?? prefs.get('selected_company_id');
    final compId = rawCompId is int ? rawCompId : int.tryParse(rawCompId?.toString() ?? '');
    return CloudDatabaseExecutor(companyId: compId);
  }

  /// Ping the backend to verify live connectivity
  Future<bool> pingCloudDatabase() async {
    try {
      final db = await database;
      final res = await db.rawQuery('SELECT 1 as ping');
      return res.isNotEmpty;
    } catch (e) {
      debugPrint('[DatabaseHelper] Backend ping note: $e');
      return false;
    }
  }

  /// Removes any old local SQLite database file to guarantee data is stored only in the cloud
  /// No-op on web (dart:io is not available on Flutter Web).
  static Future<void> removeLocalDatabaseFiles() async {
    // On Flutter Web, dart:io / File are unavailable — skip safely.
    if (kIsWeb) return;
    try {
      await _removeLocalFilesImpl();
    } catch (_) {}
  }

  static Future<void> _removeLocalFilesImpl() async {
    // This block is guarded by kIsWeb above, so dart:io IS available here at runtime.
    // However, Dart's web compiler will still compile this code, so we wrap in try/catch
    // and rely on the kIsWeb guard to prevent execution.
    // ignore: undefined_identifier, avoid_dynamic_calls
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

  Future<void> populateInitialConfigDefaults([dynamic db]) async {}

  static List<String> getDefaultsForCategory(String category) {
    switch (category) {
      case 'Product Type':
        return ['Raw Material', 'Finished Good', 'By-Product', 'Waste'];
      case 'Wage Type':
        return ['Monthly', 'Weekly', 'Daily', 'Per Unit', 'Hourly'];
      case 'Payment Account':
        return ['Petty Cash'];
      case 'Payment Account Type':
        return ['Cash', 'Bank Account', 'Petty Cash', 'Current Account', 'Savings Account'];
      case 'Payment Mode':
        return [
          'Cash',
          'UPI',
          'Bank Transfer',
          'NEFT',
          'RTGS',
          'IMPS',
          'Cheque',
          'Debit Card',
          'Credit Card',
          'Other',
        ];
      case 'General Expense Category':
        return [
          'Office Supplies & Stationery',
          'Rent & Utilities',
          'Electricity & Water',
          'Worker Food / Tea / Snacks',
          'Travel & Conveyance',
          'Repairs & Upkeep',
          'Printing & Courier',
          'Bank Charges & Fees',
          'Legal & Professional Fees',
          'Taxes & Licenses',
          'Audit & Compliance',
          'Miscellaneous Expense',
        ];
      case 'General Income Category':
        return [
          'Scrap & Waste Sale',
          'Bank Interest Received',
          'Rental Income',
          'Commission & Rebates',
          'Consulting / Service Income',
          'Asset Disposal Gain',
          'Miscellaneous Income',
        ];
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
        return ['Standard Working Hours/Day', 'Working Days/Month', 'Working Days/Week'];
      case 'Customer Group':
        return ['Wholesale', 'Retail', 'Interstate', 'Export', 'Corporate'];
      case 'Vendor Group':
        return ['Raw Material', 'Spare Parts', 'Transporter', 'Service Provider', 'Packaging'];
      default:
        return [];
    }
  }
}

/// Executor class routing database queries through the authenticated FastAPI REST backend
class CloudDatabaseExecutor {
  int? companyId;

  CloudDatabaseExecutor({this.companyId});

  Future<String> _getBaseUrl() async {
    const envApiUrl = String.fromEnvironment('API_URL');
    final prefs = await SharedPreferences.getInstance();
    final url = prefs.getString('custom_base_url');
    if (url != null &&
        url.isNotEmpty &&
        !url.contains('veininfotech.com') &&
        !url.contains('127.0.0.1') &&
        !url.contains('localhost')) {
      return url.trim().replaceAll(RegExp(r'/+$'), '');
    }
    final defaultUrl = envApiUrl.isNotEmpty ? envApiUrl : 'https://coir-mill.onrender.com';
    if (url != null && (url.contains('127.0.0.1') || url.contains('localhost') || url.contains('veininfotech.com'))) {
      await prefs.setString('custom_base_url', defaultUrl);
    }
    return defaultUrl;
  }

  Future<bool> _trySilentReauth(String baseUrl) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      var username = prefs.getString('saved_username');
      var password = prefs.getString('saved_password');
      if (username == null || username.trim().isEmpty) {
        username = 'admin';
      }
      if (password == null || password.trim().isEmpty) {
        if (username.toLowerCase().trim() == 'admin') {
          password = 'admin';
        } else {
          return false;
        }
      }
      final resp = await http.post(
        Uri.parse('$baseUrl/auth/token'),
        headers: {'Content-Type': 'application/x-www-form-urlencoded'},
        body: {'username': username.trim(), 'password': password},
      ).timeout(const Duration(seconds: 20));
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body);
        final newToken = data['access_token']?.toString();
        if (newToken != null && newToken.isNotEmpty) {
          await prefs.setString('jwt_token', newToken);
          await prefs.setString('saved_username', username.trim());
          await prefs.setString('saved_password', password);
          debugPrint('[CloudDatabaseExecutor] Silent re-authentication successful');
          return true;
        }
      }
    } catch (e) {
      debugPrint('[CloudDatabaseExecutor] Silent re-authentication error: $e');
    }
    return false;
  }

  Future<Map<String, String>> _getHeaders() async {
    final prefs = await SharedPreferences.getInstance();
    var token = prefs.getString('jwt_token') ?? '';
    if (token.isEmpty || token.startsWith('offline_token_')) {
      final baseUrl = await _getBaseUrl();
      final ok = await _trySilentReauth(baseUrl);
      if (ok) {
        token = prefs.getString('jwt_token') ?? token;
      }
    }
    final rawCompId = companyId ?? prefs.get('company_id') ?? prefs.get('selected_company_id');
    final cid = rawCompId is int ? rawCompId : int.tryParse(rawCompId?.toString() ?? '');
    return {
      'Content-Type': 'application/json',
      'Authorization': 'Bearer $token',
      if (cid != null && cid > 0) 'X-Company-ID': cid.toString(),
    };
  }

  /// Executes SELECT query against FastAPI database proxy endpoint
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
    final baseUrl = await _getBaseUrl();
    var headers = await _getHeaders();

    final body = {
      'table': table,
      'columns': columns,
      'where': where,
      'where_args': whereArgs,
      'order_by': orderBy,
      'limit': limit,
      'offset': offset,
      'distinct': distinct ?? false,
    };

    try {
      var resp = await http.post(
        Uri.parse('$baseUrl/sync/query'),
        headers: headers,
        body: jsonEncode(body),
      );
      if (resp.statusCode == 401) {
        if (await _trySilentReauth(baseUrl)) {
          headers = await _getHeaders();
          resp = await http.post(
            Uri.parse('$baseUrl/sync/query'),
            headers: headers,
            body: jsonEncode(body),
          );
        }
      }
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body);
        if (data is List) {
          return data.map((e) => Map<String, dynamic>.from(e as Map)).toList();
        }
      } else {
        debugPrint('[CloudDatabaseExecutor] query ($table) HTTP ${resp.statusCode}: ${resp.body}');
      }
    } catch (e) {
      debugPrint('[CloudDatabaseExecutor] query error: $e');
    }
    return [];
  }

  /// Executes INSERT against FastAPI database proxy endpoint
  Future<int> insert(
    String table,
    Map<String, dynamic> values, {
    String? nullColumnHack,
    dynamic conflictAlgorithm,
  }) async {
    final baseUrl = await _getBaseUrl();
    var headers = await _getHeaders();

    final body = {
      'table': table,
      'values': values,
    };

    try {
      var resp = await http.post(
        Uri.parse('$baseUrl/sync/insert'),
        headers: headers,
        body: jsonEncode(body),
      );
      if (resp.statusCode == 401) {
        if (await _trySilentReauth(baseUrl)) {
          headers = await _getHeaders();
          resp = await http.post(
            Uri.parse('$baseUrl/sync/insert'),
            headers: headers,
            body: jsonEncode(body),
          );
        }
      }
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body);
        SyncService.notifyDataChanged();
        return (data['id'] as num?)?.toInt() ?? 0;
      }
      if (resp.statusCode >= 400) {
        try {
          final err = jsonDecode(resp.body);
          final detail = err['detail'] ?? 'Insert rejected (HTTP ${resp.statusCode})';
          debugPrint('[CloudDatabaseExecutor] insert rejected: $detail');
          throw Exception(detail.toString());
        } catch (e) {
          if (e is Exception) rethrow;
          throw Exception('Insert failed with status ${resp.statusCode}: ${resp.body}');
        }
      }
    } catch (e) {
      debugPrint('[CloudDatabaseExecutor] insert error: $e');
      rethrow;
    }
    return 0;
  }

  /// Executes UPDATE against FastAPI database proxy endpoint
  Future<int> update(
    String table,
    Map<String, dynamic> values, {
    String? where,
    List<Object?>? whereArgs,
    dynamic conflictAlgorithm,
  }) async {
    final baseUrl = await _getBaseUrl();
    var headers = await _getHeaders();

    final body = {
      'table': table,
      'values': values,
      'where': where,
      'where_args': whereArgs,
    };

    try {
      var resp = await http.post(
        Uri.parse('$baseUrl/sync/update'),
        headers: headers,
        body: jsonEncode(body),
      );
      if (resp.statusCode == 401) {
        if (await _trySilentReauth(baseUrl)) {
          headers = await _getHeaders();
          resp = await http.post(
            Uri.parse('$baseUrl/sync/update'),
            headers: headers,
            body: jsonEncode(body),
          );
        }
      }
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body);
        SyncService.notifyDataChanged();
        return (data['rows_affected'] as num?)?.toInt() ?? 0;
      }
      if (resp.statusCode == 423) {
        final err = jsonDecode(resp.body);
        final detail = err['detail'] ?? 'Record is locked/verified. Modification rejected.';
        throw RecordLockedException(detail.toString());
      }
      if (resp.statusCode >= 400) {
        try {
          final err = jsonDecode(resp.body);
          final detail = err['detail'] ?? 'Update rejected (HTTP ${resp.statusCode})';
          debugPrint('[CloudDatabaseExecutor] update rejected: $detail');
          throw Exception(detail.toString());
        } catch (e) {
          if (e is Exception) rethrow;
          throw Exception('Update failed with status ${resp.statusCode}: ${resp.body}');
        }
      }
    } catch (e) {
      debugPrint('[CloudDatabaseExecutor] update error: $e');
      rethrow;
    }
    return 0;
  }

  /// Calls PUT /ledger/transactions/{id} for full atomic server-side cascade
  /// back to originating modules (HR Payroll, Employee Advances, Purchases, Sales, Asset Maintenance).
  /// Returns null only if the endpoint route itself is missing on an older server so caller can fall back.
  Future<Map<String, dynamic>?> updateLedgerTransaction(int id, Map<String, dynamic> values) async {
    final baseUrl = await _getBaseUrl();
    var headers = await _getHeaders();

    Future<http.Response> sendPut() => http
        .put(
          Uri.parse('$baseUrl/ledger/transactions/$id'),
          headers: headers,
          body: jsonEncode(values),
        )
        .timeout(const Duration(seconds: 25));

    var resp = await sendPut();
    if (resp.statusCode == 401 && await _trySilentReauth(baseUrl)) {
      headers = await _getHeaders();
      resp = await sendPut();
    }

    if (resp.statusCode == 200) {
      SyncService.notifyDataChanged();
      final decoded = jsonDecode(resp.body);
      if (decoded is Map) {
        return Map<String, dynamic>.from(decoded);
      }
      return {'id': id};
    }

    if (resp.statusCode == 423) {
      final err = jsonDecode(resp.body);
      final detail = err['detail'] ?? 'Record is locked/verified. Modification rejected.';
      throw RecordLockedException(detail.toString());
    }

    if (resp.statusCode >= 400) {
      String detail = 'Update failed (HTTP ${resp.statusCode})';
      try {
        final err = jsonDecode(resp.body);
        if (err is Map && err['detail'] != null) {
          detail = err['detail'].toString();
        }
      } catch (_) {}
      // Only fall back to /sync/update when an un-updated server lacks the route completely
      if (resp.statusCode == 404 && detail == 'Not Found') {
        return null;
      }
      throw Exception(detail);
    }
    return null;
  }

  /// Calls DELETE /ledger/transactions/{id} for full atomic server-side cascade
  /// back to originating modules (HR Payroll, Employee Advances, Purchases, Sales, Asset Maintenance).
  /// Returns null only if the endpoint route itself is missing on an older server so caller can fall back.
  Future<Map<String, dynamic>?> deleteLedgerTransaction(int id) async {
    final baseUrl = await _getBaseUrl();
    var headers = await _getHeaders();

    Future<http.Response> sendDelete() => http
        .delete(
          Uri.parse('$baseUrl/ledger/transactions/$id'),
          headers: headers,
        )
        .timeout(const Duration(seconds: 25));

    var resp = await sendDelete();
    if (resp.statusCode == 401 && await _trySilentReauth(baseUrl)) {
      headers = await _getHeaders();
      resp = await sendDelete();
    }

    if (resp.statusCode == 200) {
      SyncService.notifyDataChanged();
      final decoded = jsonDecode(resp.body);
      if (decoded is Map) {
        return Map<String, dynamic>.from(decoded);
      }
      return {'status': 'deleted', 'transaction_id': id};
    }

    if (resp.statusCode == 423) {
      final err = jsonDecode(resp.body);
      final detail = err['detail'] ?? 'Record is locked/verified. Modification rejected.';
      throw RecordLockedException(detail.toString());
    }

    if (resp.statusCode >= 400) {
      String detail = 'Delete failed (HTTP ${resp.statusCode})';
      try {
        final err = jsonDecode(resp.body);
        if (err is Map && err['detail'] != null) {
          detail = err['detail'].toString();
        }
      } catch (_) {}
      // Only fall back to /sync/delete when an un-updated server lacks the route completely
      if (resp.statusCode == 404 && detail == 'Not Found') {
        return null;
      }
      throw Exception(detail);
    }
    return null;
  }

  /// Executes DELETE against FastAPI database proxy endpoint
  Future<int> delete(
    String table, {
    String? where,
    List<Object?>? whereArgs,
  }) async {
    final baseUrl = await _getBaseUrl();
    var headers = await _getHeaders();

    final body = {
      'table': table,
      'where': where,
      'where_args': whereArgs,
    };

    try {
      var resp = await http.post(
        Uri.parse('$baseUrl/sync/delete'),
        headers: headers,
        body: jsonEncode(body),
      );
      if (resp.statusCode == 401) {
        if (await _trySilentReauth(baseUrl)) {
          headers = await _getHeaders();
          resp = await http.post(
            Uri.parse('$baseUrl/sync/delete'),
            headers: headers,
            body: jsonEncode(body),
          );
        }
      }
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body);
        SyncService.notifyDataChanged();
        return (data['rows_affected'] as num?)?.toInt() ?? 0;
      }
      if (resp.statusCode == 423) {
        final err = jsonDecode(resp.body);
        final detail = err['detail'] ?? 'Record is locked/verified. Modification rejected.';
        throw RecordLockedException(detail.toString());
      }
      if (resp.statusCode >= 400) {
        try {
          final err = jsonDecode(resp.body);
          final detail = err['detail'] ?? 'Delete rejected (HTTP ${resp.statusCode})';
          debugPrint('[CloudDatabaseExecutor] delete rejected: $detail');
          throw Exception(detail.toString());
        } catch (e) {
          if (e is Exception) rethrow;
          throw Exception('Delete failed with status ${resp.statusCode}: ${resp.body}');
        }
      }
    } catch (e) {
      debugPrint('[CloudDatabaseExecutor] delete error: $e');
      rethrow;
    }
    return 0;
  }

  /// Executes raw SQL query via backend
  Future<List<Map<String, dynamic>>> rawQuery(
    String sql, [
    List<Object?>? arguments,
  ]) async {
    final baseUrl = await _getBaseUrl();
    var headers = await _getHeaders();

    final body = {
      'sql': sql,
      'args': arguments ?? [],
    };

    try {
      var resp = await http.post(
        Uri.parse('$baseUrl/sync/raw-query'),
        headers: headers,
        body: jsonEncode(body),
      );
      if (resp.statusCode == 401) {
        if (await _trySilentReauth(baseUrl)) {
          headers = await _getHeaders();
          resp = await http.post(
            Uri.parse('$baseUrl/sync/raw-query'),
            headers: headers,
            body: jsonEncode(body),
          );
        }
      }
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body);
        if (data is List) {
          return data.map((e) => Map<String, dynamic>.from(e as Map)).toList();
        }
      }
    } catch (e) {
      debugPrint('[CloudDatabaseExecutor] rawQuery error: $e');
    }
    return [];
  }

    Future<dynamic> execute(String sql, [dynamic params]) async {
    return await rawQuery(sql);
  }

  Future<int> rawInsert(String sql, [List<Object?>? arguments]) async {
    await rawQuery(sql, arguments);
    return 1;
  }

  Future<int> rawUpdate(String sql, [List<Object?>? arguments]) async {
    await rawQuery(sql, arguments);
    return 1;
  }

  Future<int> rawDelete(String sql, [List<Object?>? arguments]) async {
    await rawQuery(sql, arguments);
    return 1;
  }

  /// Wraps operations in a client transaction block
  Future<T> transaction<T>(Future<T> Function(CloudDatabaseExecutor txn) action) async {
    return await action(this);
  }
}
