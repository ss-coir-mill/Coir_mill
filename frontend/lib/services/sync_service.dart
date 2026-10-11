import 'dart:convert';
import 'package:sqflite/sqflite.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'database_helper.dart';
import 'package:shared_preferences/shared_preferences.dart';

class SyncService {
  static const String defaultBaseUrl = 'https://coir-mill.onrender.com';

  Future<String> _getBaseUrl() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('custom_base_url') ?? defaultBaseUrl;
  }

  final DatabaseHelper _db = DatabaseHelper();
  
  Future<String?> _getToken() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('jwt_token');
  }

  Future<int?> _getCompanyId() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt('company_id') ?? 1;
  }

  Future<Map<String, String>> _getHeaders() async {
    final token = await _getToken();
    final companyId = await _getCompanyId();
    return {
      'Content-Type': 'application/json',
      'Authorization': 'Bearer $token',
      'X-Company-ID': companyId.toString(),
    };
  }

  // All tables synchronized between local SQLite and Hostinger MySQL
  static const List<String> syncTables = [
    'company_profile',
    'app_configurations',
    'employees',
    'attendances',
    'wage_records',
    'payrolls',
    'job_types',
    'job_work_entries',
    'product_types',
    'products',
    'ratio_configs',
    'product_entries',
    'unit_configs',
    'vendors',
    'raw_material_purchases',
    'clients',
    'invoices',
    'invoice_items',
    'gst_customers',
    'gst_invoices',
    'gst_invoice_items',
    'accounts',
    'transactions',
    'inventory_ledger',
    'assets',
    'vehicles',
    'vehicle_documents',
    'vehicle_maintenance_records',
    'vehicle_maintenance_particulars',
    'vehicle_maintenance_documents',
    'factory_assets',
    'factory_maintenance_records',
    'factory_maintenance_particulars',
    'asset_expenses',
    'asset_expense_parts',
    'asset_maintenance',
    'asset_maintenance_parts',
    'asset_documents',
    'expense_types',
    'expenses',
    'expense_cost_fields',
    'expense_cost_items',
    'expense_attachments',
    'spare_part_categories',
    'spare_parts',
  ];

  /// Push local changes to cloud, then pull cloud data into local SQLite
  Future<bool> syncTable(String tableName) async {
    try {
      final baseUrl = await _getBaseUrl();
      final headers = await _getHeaders();
      final token = await _getToken();

      if (token == null || token.isEmpty) {
        debugPrint("Sync skipped for $tableName: User not logged in");
        return false;
      }

      final db = await _db.database;

      // 1. PUSH: upload local records
      final localRecords = await _db.queryAll(tableName);
      if (localRecords.isNotEmpty) {
        final pushUrl = Uri.parse('$baseUrl/sync/push/$tableName');
        final pushRes = await http.post(
          pushUrl,
          headers: headers,
          body: jsonEncode(localRecords),
        ).timeout(const Duration(seconds: 40));

        if (pushRes.statusCode != 200) {
          debugPrint("Failed to push $tableName: ${pushRes.statusCode} - ${pushRes.body}");
        }
      }

      // 2. PULL: fetch all current records from Hostinger MySQL
      final pullUrl = Uri.parse('$baseUrl/sync/pull/$tableName');
      final pullRes = await http.get(pullUrl, headers: headers).timeout(const Duration(seconds: 40));

      if (pullRes.statusCode == 200) {
        final List<dynamic> cloudRecords = jsonDecode(pullRes.body);
        if (cloudRecords.isNotEmpty) {
          await db.transaction((txn) async {
            for (final item in cloudRecords) {
              if (item is Map<String, dynamic>) {
                final Map<String, dynamic> rowData = Map<String, dynamic>.from(item);
                // Strip server-specific company_id or offline_id if table doesn't have it locally
                // Use INSERT OR REPLACE / update by id
                try {
                  await txn.insert(
                    tableName,
                    rowData,
                    conflictAlgorithm: sqfliteConflictAlgorithm(tableName),
                  );
                } catch (e) {
                  // Fallback: try update if conflict on primary key
                  final idVal = rowData['id'];
                  if (idVal != null) {
                    await txn.update(
                      tableName,
                      rowData,
                      where: 'id = ?',
                      whereArgs: [idVal],
                    );
                  }
                }
              }
            }
          });
        }
      }

      return true;
    } catch (e) {
      debugPrint("Error syncing table $tableName: $e");
      return false;
    }
  }

  ConflictAlgorithm sqfliteConflictAlgorithm(String tableName) {
    return ConflictAlgorithm.replace;
  }

  /// Two-way sync for Daily Ledger (accounts and transactions)
  Future<bool> syncDailyLedger() async {
    try {
      final accSuccess = await syncTable('accounts');
      final txnSuccess = await syncTable('transactions');
      debugPrint("Daily Ledger synced: accounts=$accSuccess, txns=$txnSuccess");
      return accSuccess && txnSuccess;
    } catch (e) {
      debugPrint("Daily Ledger sync error: $e");
      return false;
    }
  }

  /// Complete bidirectional synchronization of all sections
  Future<bool> syncAll() async {
    bool allSuccess = true;
    for (final table in syncTables) {
      final ok = await syncTable(table);
      if (!ok) allSuccess = false;
    }
    return allSuccess;
  }
}
