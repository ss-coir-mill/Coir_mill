import 'dart:async';
import 'dart:convert';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:sqflite/sqflite.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'database_helper.dart';
import 'api_service.dart';

enum SyncStatus { idle, syncing, success, error, offline }

class SyncResult {
  final bool success;
  final String message;
  final int recordsPushed;
  final int recordsPulled;

  SyncResult({
    required this.success,
    required this.message,
    this.recordsPushed = 0,
    this.recordsPulled = 0,
  });
}

class SyncService {
  static final SyncService _instance = SyncService._internal();
  factory SyncService() => _instance;
  SyncService._internal();

  static const String defaultBaseUrl = ApiService.defaultBaseUrl;

  static final ValueNotifier<SyncStatus> syncStatus = ValueNotifier<SyncStatus>(SyncStatus.idle);
  static final ValueNotifier<DateTime?> lastSyncTime = ValueNotifier<DateTime?>(null);
  static final ValueNotifier<String> syncStatusMessage = ValueNotifier<String>('Idle');
  
  /// Global notifier that increments whenever new cloud data is pulled
  static final ValueNotifier<int> dataChangeNotifier = ValueNotifier<int>(0);

  static bool _isSyncing = false;
  static bool get isSyncing => _isSyncing;

  static Timer? _pollTimer;
  static StreamSubscription<List<ConnectivityResult>>? _connectivitySubscription;
  static Timer? _debounceTimer;

  /// Initializes automatic background sync:
  /// 1. Immediately whenever internet connection transitions to online
  /// 2. Fast background polling (every 7 seconds) so updates made on any device appear immediately on other devices
  /// 3. When the app is launched or resumed
  static void initAutoSync() {
    _pollTimer?.cancel();
    _connectivitySubscription?.cancel();

    try {
      _connectivitySubscription = Connectivity().onConnectivityChanged.listen((List<ConnectivityResult> results) {
        final hasNetwork = results.any((r) => r != ConnectivityResult.none);
        if (hasNetwork) {
          debugPrint("[AutoSync] Connectivity changed to online -> triggering sync");
          triggerAutoSync(debounceSeconds: 1);
        } else {
          syncStatus.value = SyncStatus.offline;
          syncStatusMessage.value = 'Offline - No Internet';
        }
      });
    } catch (e) {
      debugPrint("[AutoSync] Failed to setup connectivity listener: $e");
    }

    // Active polling: check for cloud updates every 7 seconds
    _pollTimer = Timer.periodic(const Duration(seconds: 7), (_) {
      triggerAutoSync(debounceSeconds: 0);
    });

    // Trigger initial sync on startup
    triggerAutoSync(debounceSeconds: 1);
  }

  static void stopAutoSync() {
    _pollTimer?.cancel();
    _connectivitySubscription?.cancel();
    _debounceTimer?.cancel();
  }

  /// Triggers a debounced background sync when device has network
  static void triggerAutoSync({int debounceSeconds = 1}) {
    _debounceTimer?.cancel();
    if (debounceSeconds <= 0) {
      _executeAutoSync();
    } else {
      _debounceTimer = Timer(Duration(seconds: debounceSeconds), _executeAutoSync);
    }
  }

  static Future<void> _executeAutoSync() async {
    if (_isSyncing) return;
    try {
      final results = await Connectivity().checkConnectivity();
      if (!results.any((r) => r != ConnectivityResult.none)) {
        syncStatus.value = SyncStatus.offline;
        syncStatusMessage.value = 'Offline - No Internet';
        return;
      }

      final service = SyncService();
      final token = await service._getToken();
      if (token == null || token.isEmpty) return; // not logged in

      final result = await service.syncAllDetailed();
      // If any new rows were pulled from the cloud, notify UI screens to refresh immediately
      if (result.recordsPulled > 0) {
        dataChangeNotifier.value++;
      }
    } catch (e) {
      debugPrint("[AutoSync] Error triggering sync: $e");
    }
  }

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

  Future<String> _getDeviceId() async {
    final prefs = await SharedPreferences.getInstance();
    String? deviceId = prefs.getString('sync_device_id');
    if (deviceId == null) {
      deviceId = 'mob_${DateTime.now().millisecondsSinceEpoch % 100000}';
      await prefs.setString('sync_device_id', deviceId);
    }
    return deviceId;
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

  // Ordered list: parents / lookup tables first, children / foreign key tables second
  static const List<String> syncTables = [
    'company_profile',
    'app_configurations',
    'product_types',
    'unit_configs',
    'clients',
    'vendors',
    'products',
    'ratio_configs',
    'employees',
    'job_types',
    'accounts',
    'assets',
    'vehicles',
    'spare_part_categories',
    'spare_parts',
    'expense_types',
    'expense_cost_fields',
    'product_entries',
    'raw_material_purchases',
    'invoices',
    'invoice_items',
    'gst_customers',
    'gst_invoices',
    'gst_invoice_items',
    'attendances',
    'wage_records',
    'payrolls',
    'job_work_entries',
    'transactions',
    'inventory_ledger',
    'expenses',
    'expense_cost_items',
    'expense_attachments',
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
  ];

  /// Check server connectivity before attempting sync
  Future<String?> checkServerHealth() async {
    try {
      final baseUrl = await _getBaseUrl();
      final uri = Uri.parse('$baseUrl/sync/tables');
      final res = await http.get(uri).timeout(const Duration(seconds: 5));
      if (res.statusCode == 200) {
        return null; // OK
      } else if (res.statusCode == 404) {
        return 'Server URL is responding with 404. Ensure backend is running and URL includes correct port (current: $baseUrl).';
      } else {
        return 'Server returned status ${res.statusCode}.';
      }
    } catch (e) {
      final baseUrl = await _getBaseUrl();
      return 'Cannot connect to backend server at $baseUrl. Please verify Wi-Fi / IP settings.';
    }
  }

  /// Syncs an individual table: pushes local rows, then pulls cloud rows
  Future<Map<String, int>> syncTable(String tableName, {String? deviceId}) async {
    int pushed = 0;
    int pulled = 0;

    final db = await _db.database;

    // Check if table exists in local SQLite
    final tableCheck = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type='table' AND name=?",
      [tableName],
    );
    if (tableCheck.isEmpty) {
      return {'pushed': 0, 'pulled': 0};
    }

    // Get local columns to prevent crashes on schema differences
    final tableInfo = await db.rawQuery("PRAGMA table_info($tableName)");
    final localCols = tableInfo.map((c) => c['name'].toString()).toSet();

    final baseUrl = await _getBaseUrl();
    final headers = await _getHeaders();
    final devId = deviceId ?? await _getDeviceId();

    // 1. PUSH local records
    final localRecords = await db.query(tableName);
    if (localRecords.isNotEmpty) {
      final recordsToPush = localRecords.map((r) {
        final map = Map<String, dynamic>.from(r);
        if (!map.containsKey('offline_id') || map['offline_id'] == null || map['offline_id'].toString().isEmpty) {
          map['offline_id'] = '${devId}_${tableName}_${map['id']}';
        }
        return map;
      }).toList();

      final pushUrl = Uri.parse('$baseUrl/sync/push/$tableName');
      final pushRes = await http.post(
        pushUrl,
        headers: headers,
        body: jsonEncode(recordsToPush),
      ).timeout(const Duration(seconds: 30));

      if (pushRes.statusCode == 200) {
        final resData = jsonDecode(pushRes.body);
        pushed = (resData['processed'] ?? recordsToPush.length) as int;
      } else {
        throw Exception("Server rejected push for $tableName: ${pushRes.statusCode} - ${pushRes.body}");
      }
    }

    // 2. PULL cloud records
    final pullUrl = Uri.parse('$baseUrl/sync/pull/$tableName');
    final pullRes = await http.get(pullUrl, headers: headers).timeout(const Duration(seconds: 30));

    if (pullRes.statusCode == 200) {
      final List<dynamic> cloudRecords = jsonDecode(pullRes.body);
      if (cloudRecords.isNotEmpty) {
        await db.transaction((txn) async {
          for (final item in cloudRecords) {
            if (item is Map<String, dynamic>) {
              // Filter to columns present in local SQLite
              final rowData = <String, dynamic>{};
              for (final entry in item.entries) {
                if (localCols.contains(entry.key)) {
                  rowData[entry.key] = entry.value;
                }
              }

              if (rowData.isNotEmpty) {
                try {
                  await txn.insert(
                    tableName,
                    rowData,
                    conflictAlgorithm: ConflictAlgorithm.replace,
                  );
                  pulled++;
                } catch (e) {
                  final idVal = rowData['id'];
                  if (idVal != null) {
                    await txn.update(
                      tableName,
                      rowData,
                      where: 'id = ?',
                      whereArgs: [idVal],
                    );
                    pulled++;
                  }
                }
              }
            }
          }
        });
      }
    } else {
      throw Exception("Server rejected pull for $tableName: ${pullRes.statusCode}");
    }

    return {'pushed': pushed, 'pulled': pulled};
  }

  /// Full synchronization across all application modules
  Future<SyncResult> syncAllDetailed() async {
    if (_isSyncing) {
      return SyncResult(
        success: false,
        message: 'Sync is already in progress.',
      );
    }

    _isSyncing = true;
    syncStatus.value = SyncStatus.syncing;
    syncStatusMessage.value = 'Syncing data with cloud...';

    try {
      final healthError = await checkServerHealth();
      if (healthError != null) {
        syncStatus.value = SyncStatus.error;
        syncStatusMessage.value = healthError;
        return SyncResult(success: false, message: healthError);
      }

      final token = await _getToken();
      if (token == null || token.isEmpty) {
        syncStatus.value = SyncStatus.error;
        syncStatusMessage.value = 'Not logged in';
        return SyncResult(
          success: false,
          message: 'You are not logged in. Please log in first to sync data with the cloud.',
        );
      }

      int totalPushed = 0;
      int totalPulled = 0;
      final deviceId = await _getDeviceId();

      for (final table in syncTables) {
        try {
          final stats = await syncTable(table, deviceId: deviceId);
          totalPushed += stats['pushed'] ?? 0;
          totalPulled += stats['pulled'] ?? 0;
        } catch (e) {
          debugPrint("Sync error for table $table: $e");
          // Continue syncing other tables so partial sync succeeds
        }
      }

      String message;
      if (totalPushed > 0 || totalPulled > 0) {
        message = 'Cloud Sync Complete! Uploaded $totalPushed records, updated $totalPulled records.';
      } else {
        message = 'Cloud Sync Complete! All data is already up-to-date.';
      }

      syncStatus.value = SyncStatus.success;
      lastSyncTime.value = DateTime.now();
      syncStatusMessage.value = message;

      return SyncResult(
        success: true,
        message: message,
        recordsPushed: totalPushed,
        recordsPulled: totalPulled,
      );
    } catch (e) {
      syncStatus.value = SyncStatus.error;
      syncStatusMessage.value = 'Cloud Sync error: $e';
      return SyncResult(
        success: false,
        message: 'Cloud Sync encountered an error: $e',
      );
    } finally {
      _isSyncing = false;
    }
  }

  /// Convenience method for syncing daily ledger
  Future<bool> syncDailyLedger() async {
    final result = await syncAllDetailed();
    return result.success;
  }

  /// Convenience method for syncing all data (returns bool for simple callers)
  Future<bool> syncAll() async {
    final result = await syncAllDetailed();
    return result.success;
  }
}
