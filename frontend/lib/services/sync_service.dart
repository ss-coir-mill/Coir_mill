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

  static Future<String> getDeviceIdStatic() async {
    final prefs = await SharedPreferences.getInstance();
    String? deviceId = prefs.getString('sync_device_id');
    if (deviceId == null) {
      deviceId = 'mob_${DateTime.now().millisecondsSinceEpoch % 100000}';
      await prefs.setString('sync_device_id', deviceId);
    }
    return deviceId;
  }

  Future<String> _getDeviceId() async => await getDeviceIdStatic();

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

    // 1. PUSH local records first (only dirty or un-identified records)
    final List<Map<String, dynamic>> localRecords;
    if (localCols.contains('is_dirty')) {
      localRecords = await db.query(
        tableName,
        where: "is_dirty = 1 OR offline_id IS NULL OR offline_id = ''",
      );
    } else {
      localRecords = await db.query(tableName);
    }

    if (localRecords.isNotEmpty) {
      final recordsToPush = <Map<String, dynamic>>[];
      for (final r in localRecords) {
        final map = Map<String, dynamic>.from(r);
        // Exclude local-only SQLite column 'is_dirty' before pushing to backend
        map.remove('is_dirty');

        if (!map.containsKey('offline_id') || map['offline_id'] == null || map['offline_id'].toString().isEmpty) {
          final genId = '${devId}_${tableName}_${map['id']}';
          map['offline_id'] = genId;
          if (localCols.contains('offline_id')) {
            try {
              await db.update(tableName, {'offline_id': genId}, where: 'id = ?', whereArgs: [map['id']]);
            } catch (_) {}
          }
        }
        recordsToPush.add(map);
      }

      if (recordsToPush.isNotEmpty) {
        final pushUrl = Uri.parse('$baseUrl/sync/push/$tableName');
        final pushRes = await http.post(
          pushUrl,
          headers: headers,
          body: jsonEncode(recordsToPush),
        ).timeout(const Duration(seconds: 15));

        if (pushRes.statusCode == 200) {
          final resData = jsonDecode(pushRes.body);
          pushed = (resData is Map ? (resData['processed'] ?? recordsToPush.length) : recordsToPush.length) as int;

          // Reset is_dirty for pushed records in local SQLite
          if (localCols.contains('is_dirty')) {
            try {
              final pushedIds = localRecords.map((r) => r['id']).whereType<int>().toList();
              if (pushedIds.isNotEmpty) {
                final placeholders = List.filled(pushedIds.length, '?').join(',');
                await db.rawUpdate('UPDATE $tableName SET is_dirty = 0 WHERE id IN ($placeholders)', pushedIds);
              }
            } catch (_) {}
          }
        } else {
          throw Exception("Server rejected push for $tableName: ${pushRes.statusCode} - ${pushRes.body}");
        }
      }
    }

    // 2. PULL cloud records
    final pullUrl = Uri.parse('$baseUrl/sync/pull/$tableName');
    final pullRes = await http.get(pullUrl, headers: headers).timeout(const Duration(seconds: 15));

    if (pullRes.statusCode == 200) {
      final dynamic decoded = jsonDecode(pullRes.body);
      final List<dynamic> cloudRecords = decoded is List ? decoded : [];
      
      final cloudOfflineIds = <String>{};
      final cloudIds = <dynamic>{};

      await db.transaction((txn) async {
        for (final item in cloudRecords) {
          if (item is Map<String, dynamic>) {
            final offId = item['offline_id']?.toString();
            if (offId != null && offId.isNotEmpty) cloudOfflineIds.add(offId);
            if (item['id'] != null) cloudIds.add(item['id']);

            // Filter to columns present in local SQLite
            final rowData = <String, dynamic>{};
            for (final entry in item.entries) {
              if (localCols.contains(entry.key)) {
                rowData[entry.key] = entry.value;
              }
            }

            if (rowData.isNotEmpty) {
              int? localTargetId;

              // Match 1: By offline_id
              if (localCols.contains('offline_id') && rowData['offline_id'] != null && rowData['offline_id'].toString().isNotEmpty) {
                final match = await txn.query(tableName, columns: ['id'], where: 'offline_id = ?', whereArgs: [rowData['offline_id']], limit: 1);
                if (match.isNotEmpty) {
                  localTargetId = match.first['id'] as int?;
                }
              }

              // Match 2: Attendance by employee_id and date
              if (localTargetId == null && tableName == 'attendances' && rowData['employee_id'] != null && rowData['date'] != null) {
                final datePrefix = rowData['date'].toString().split('T').first.split(' ').first;
                final match = await txn.query(tableName, columns: ['id'], where: 'employee_id = ? AND date LIKE ?', whereArgs: [rowData['employee_id'], '$datePrefix%'], limit: 1);
                if (match.isNotEmpty) {
                  localTargetId = match.first['id'] as int?;
                }
              }

              // Match 3: App configuration by category and name
              if (localTargetId == null && tableName == 'app_configurations' && rowData['category'] != null && rowData['name'] != null) {
                final match = await txn.query(tableName, columns: ['id'], where: 'category = ? AND name = ?', whereArgs: [rowData['category'], rowData['name']], limit: 1);
                if (match.isNotEmpty) {
                  localTargetId = match.first['id'] as int?;
                }
              }

              // Match 4: Named entity by name (job_types, product_types, products)
              if (localTargetId == null && (tableName == 'job_types' || tableName == 'product_types' || tableName == 'products') && rowData['name'] != null) {
                final match = await txn.query(tableName, columns: ['id'], where: 'name = ?', whereArgs: [rowData['name']], limit: 1);
                if (match.isNotEmpty) {
                  localTargetId = match.first['id'] as int?;
                }
              }

              // Match 5: By local ID if identical
              if (localTargetId == null && rowData['id'] != null) {
                final match = await txn.query(tableName, columns: ['id'], where: 'id = ?', whereArgs: [rowData['id']], limit: 1);
                if (match.isNotEmpty) {
                  localTargetId = match.first['id'] as int?;
                }
              }

              if (localTargetId != null) {
                // If local record has is_dirty == 1, it has pending unpushed local changes.
                // DO NOT overwrite it with stale cloud data!
                final existingLocal = await txn.query(tableName, where: 'id = ?', whereArgs: [localTargetId], limit: 1);
                final bool isDirty = existingLocal.isNotEmpty && (existingLocal.first['is_dirty'] == 1);

                if (!isDirty) {
                  bool hasChanges = false;
                  if (existingLocal.isEmpty) {
                    hasChanges = true;
                  } else {
                    final curr = existingLocal.first;
                    for (final entry in rowData.entries) {
                      final currVal = curr[entry.key]?.toString() ?? '';
                      final newVal = entry.value?.toString() ?? '';
                      if (currVal != newVal) {
                        hasChanges = true;
                        break;
                      }
                    }
                  }

                  if (hasChanges) {
                    final updateData = Map<String, dynamic>.from(rowData);
                    updateData['id'] = localTargetId;
                    if (localCols.contains('is_dirty')) {
                      updateData['is_dirty'] = 0;
                    }
                    await txn.update(
                      tableName,
                      updateData,
                      where: 'id = ?',
                      whereArgs: [localTargetId],
                    );
                    pulled++;
                  }
                }
              } else {
                // Insert fresh row from cloud
                final insertData = Map<String, dynamic>.from(rowData);
                if (localCols.contains('is_dirty')) {
                  insertData['is_dirty'] = 0;
                }
                await txn.insert(
                  tableName,
                  insertData,
                  conflictAlgorithm: ConflictAlgorithm.replace,
                );
                pulled++;
              }
            }
          }
        }

        // Reconcile cloud deletions: if record was deleted in cloud, delete it locally
        if (tableName != 'company_profile') {
          final allLocal = await txn.query(tableName);
          for (final localRow in allLocal) {
            final locOffId = localRow['offline_id']?.toString();
            final locId = localRow['id'];
            final bool isDirty = (localRow['is_dirty'] == 1);

            // Never delete a locally dirty record (newly created or modified and awaiting push)
            if (isDirty) continue;

            bool existsInCloud = false;
            if (locOffId != null && locOffId.isNotEmpty && cloudOfflineIds.contains(locOffId)) {
              existsInCloud = true;
            } else if (locId != null && cloudIds.contains(locId)) {
              existsInCloud = true;
            }

            // If this clean record was previously synced to cloud but is no longer in cloud, it was deleted in Hostinger
            if (!existsInCloud && (locOffId != null && locOffId.isNotEmpty)) {
              await txn.delete(tableName, where: 'id = ?', whereArgs: [locId]);
              pulled++;
            }
          }
        }
      });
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
