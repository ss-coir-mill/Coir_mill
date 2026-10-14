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

    // Active polling: check for cloud updates every 30 seconds
    _pollTimer = Timer.periodic(const Duration(seconds: 30), (_) {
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
      String? token = await service._getToken();
      if (token == null || token.isEmpty || token.startsWith('offline_token_')) {
        // Attempt silent re-authentication with saved credentials
        final api = ApiService();
        final reauthed = await api.reloginWithSavedCredentials();
        if (reauthed) {
          token = await service._getToken();
        }
      }
      if (token == null || token.isEmpty || token.startsWith('offline_token_')) return; // not authenticated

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
    String? stored = prefs.getString('custom_base_url');
    // Sanitize any deprecated or invalid domains (such as am.veininfotech.com)
    if (stored == null || stored.isEmpty || stored.contains('veininfotech.com')) {
      stored = defaultBaseUrl;
      await prefs.setString('custom_base_url', defaultBaseUrl);
    }
    return stored;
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
    final baseUrl = await _getBaseUrl();
    try {
      final uri = Uri.parse('$baseUrl/sync/tables');
      // 45s timeout ensures sleeping Render instances have time to wake up
      final res = await http.get(uri).timeout(const Duration(seconds: 45));
      if (res.statusCode == 200) {
        return null; // OK
      } else if (res.statusCode == 404) {
        return 'Server URL is responding with 404 ($baseUrl). Verify server is running.';
      } else {
        return 'Server returned status ${res.statusCode}.';
      }
    } catch (e) {
      return 'Cannot connect to backend server at $baseUrl. Verify network connection or server status.';
    }
  }

  /// Syncs an individual table: pushes local rows, then pulls cloud rows
  Future<Map<String, int>> syncTable(String tableName, {String? deviceId, bool isInternal = false}) async {
    if (!isInternal && _isSyncing) {
      // Defer or skip standalone sync while a full sync is executing against SQLite
      return {'pushed': 0, 'pulled': 0};
    }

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
    Map<String, String> headers = await _getHeaders();
    final devId = deviceId ?? await _getDeviceId();

    // 0. PUSH deleted records to server
    try {
      final deletedRows = await db.query('deleted_records', where: 'table_name = ?', whereArgs: [tableName]);
      if (deletedRows.isNotEmpty) {
        final delPayload = deletedRows.map((r) => {
          'record_id': r['record_id'],
          'offline_id': r['offline_id'],
          'entity_name': r['entity_name'],
          'product_id': r['product_id'],
          'raw_material_product_id': r['raw_material_product_id'],
        }).toList();

        final delUrl = Uri.parse('$baseUrl/sync/delete/$tableName');
        http.Response delRes = await http.post(
          delUrl,
          headers: headers,
          body: jsonEncode(delPayload),
        ).timeout(const Duration(seconds: 35));

        if (delRes.statusCode == 401) {
          final reauthed = await ApiService().reloginWithSavedCredentials();
          if (reauthed) {
            headers = await _getHeaders();
            delRes = await http.post(
              delUrl,
              headers: headers,
              body: jsonEncode(delPayload),
            ).timeout(const Duration(seconds: 35));
          }
        }

        if (delRes.statusCode == 200) {
          final delIds = deletedRows.map((r) => r['id']).toList();
          final placeholders = List.filled(delIds.length, '?').join(',');
          await db.rawDelete('DELETE FROM deleted_records WHERE id IN ($placeholders)', delIds);
        }
      }
    } catch (e) {
      debugPrint('[SyncService] Failed to push deletions for $tableName: $e');
    }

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
        if (tableName == 'accounts' && (map['extra_data'] == null || map['extra_data'].toString().trim().isEmpty || map['extra_data'].toString().trim() == '{}')) {
          map.remove('extra_data');
        }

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
        http.Response pushRes = await http.post(
          pushUrl,
          headers: headers,
          body: jsonEncode(recordsToPush),
        ).timeout(const Duration(seconds: 45));

        if (pushRes.statusCode == 401) {
          // Token expired or invalid: attempt silent re-authentication and retry push
          final reauthed = await ApiService().reloginWithSavedCredentials();
          if (reauthed) {
            headers = await _getHeaders();
            pushRes = await http.post(
              pushUrl,
              headers: headers,
              body: jsonEncode(recordsToPush),
            ).timeout(const Duration(seconds: 45));
          }
        }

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
    http.Response pullRes = await http.get(pullUrl, headers: headers).timeout(const Duration(seconds: 45));

    if (pullRes.statusCode == 401) {
      final reauthed = await ApiService().reloginWithSavedCredentials();
      if (reauthed) {
        headers = await _getHeaders();
        pullRes = await http.get(pullUrl, headers: headers).timeout(const Duration(seconds: 45));
      }
    }

    if (pullRes.statusCode == 200) {
      final dynamic decoded = jsonDecode(pullRes.body);
      final List<dynamic> cloudRecords = decoded is List ? decoded : [];
      
      final cloudOfflineIds = <String>{};
      final cloudIds = <dynamic>{};

      await db.transaction((txn) async {
        final List<Map<String, dynamic>> allLocal = await txn.query(tableName);
        
        // Active tombstones for this table to prevent resurrection of deleted items
        final activeDeletions = await txn.query('deleted_records', where: 'table_name = ?', whereArgs: [tableName]);
        final deletedOffIds = activeDeletions.map((r) => r['offline_id']?.toString()).whereType<String>().toSet();
        final deletedRecIds = activeDeletions.map((r) => r['record_id']).whereType<int>().toSet();
        final deletedNames = activeDeletions.map((r) => r['entity_name']?.toString().toLowerCase()).whereType<String>().toSet();
        final deletedRatioKeys = activeDeletions
            .where((r) => r['product_id'] != null && r['raw_material_product_id'] != null)
            .map((r) => '${r['product_id']}_${r['raw_material_product_id']}')
            .toSet();

        final localByOfflineId = <String, Map<String, dynamic>>{};
        final localById = <dynamic, Map<String, dynamic>>{};
        final localByAttendanceKey = <String, Map<String, dynamic>>{};
        final localByConfigKey = <String, Map<String, dynamic>>{};
        final localByName = <String, Map<String, dynamic>>{};
        final localByRatioKey = <String, Map<String, dynamic>>{};
        final localByUnitConfigKey = <String, Map<String, dynamic>>{};
        final localByEmployeeKey = <String, Map<String, dynamic>>{};
        final localByClientKey = <String, Map<String, dynamic>>{};
        final localByVendorKey = <String, Map<String, dynamic>>{};
        final localByVehicleKey = <String, Map<String, dynamic>>{};
        final localByCustomerKey = <String, Map<String, dynamic>>{};
        final localByAccountKey = <String, Map<String, dynamic>>{};

        for (final rawRow in allLocal) {
          final row = Map<String, dynamic>.from(rawRow);
          final offId = row['offline_id']?.toString();
          if (offId != null && offId.isNotEmpty) {
            localByOfflineId[offId] = row;
          }
          if (row['id'] != null) {
            localById[row['id']] = row;
          }
          if (tableName == 'attendances' && row['employee_id'] != null && row['date'] != null) {
            final datePrefix = row['date'].toString().split('T').first.split(' ').first;
            localByAttendanceKey['${row['employee_id']}_$datePrefix'] = row;
          }
          if (tableName == 'app_configurations' && row['category'] != null && row['name'] != null) {
            localByConfigKey['${row['category']}_${row['name']}'] = row;
          }
          if ((tableName == 'job_types' || tableName == 'product_types' || tableName == 'products') && row['name'] != null) {
            localByName[row['name'].toString().toLowerCase()] = row;
          }
          if (tableName == 'ratio_configs' && row['product_id'] != null && row['raw_material_product_id'] != null) {
            localByRatioKey['${row['product_id']}_${row['raw_material_product_id']}'] = row;
          }
          if (tableName == 'unit_configs' && row['unit_type'] != null && row['unit_name'] != null) {
            localByUnitConfigKey['${row['unit_type']}_${row['unit_name']}'] = row;
          }
          if (tableName == 'employees' && row['name'] != null) {
            final phoneStr = row['phone']?.toString().replaceAll(RegExp(r'\D'), '') ?? '';
            localByEmployeeKey['${row['name'].toString().toLowerCase()}_$phoneStr'] = row;
          }
          if (tableName == 'clients' && row['name'] != null) {
            localByClientKey[row['name'].toString().toLowerCase()] = row;
          }
          if (tableName == 'vendors' && row['name'] != null) {
            localByVendorKey[row['name'].toString().toLowerCase()] = row;
          }
          if (tableName == 'vehicles' && row['vehicle_number'] != null) {
            localByVehicleKey[row['vehicle_number'].toString().toLowerCase().replaceAll(RegExp(r'\s+'), '')] = row;
          }
          if (tableName == 'gst_customers' && row['name'] != null) {
            localByCustomerKey[row['name'].toString().toLowerCase()] = row;
          }
          if (tableName == 'accounts' && row['name'] != null) {
            localByAccountKey[row['name'].toString().toLowerCase()] = row;
          }
        }

        final batch = txn.batch();

        for (final item in cloudRecords) {
          if (item is Map<String, dynamic>) {
            final offId = item['offline_id']?.toString();
            final cId = item['id'];
            final cName = item['name']?.toString().toLowerCase();
            final ratioKey = (item['product_id'] != null && item['raw_material_product_id'] != null)
                ? '${item['product_id']}_${item['raw_material_product_id']}'
                : null;

            // Never resurrect locally deleted records!
            if ((offId != null && deletedOffIds.contains(offId)) ||
                (cId != null && deletedRecIds.contains(cId)) ||
                (cName != null && deletedNames.contains(cName) && (tableName == 'job_types' || tableName == 'product_types' || tableName == 'products')) ||
                (ratioKey != null && deletedRatioKeys.contains(ratioKey))) {
              continue;
            }

            if (offId != null && offId.isNotEmpty) cloudOfflineIds.add(offId);
            if (cId != null) cloudIds.add(cId);

            // Filter to columns present in local SQLite
            final rowData = <String, dynamic>{};
            for (final entry in item.entries) {
              if (localCols.contains(entry.key)) {
                rowData[entry.key] = entry.value;
              }
            }

            if (rowData.isNotEmpty) {
              Map<String, dynamic>? targetLocalRow;

              // Match 1: By offline_id
              if (localCols.contains('offline_id') && rowData['offline_id'] != null && rowData['offline_id'].toString().isNotEmpty) {
                targetLocalRow = localByOfflineId[rowData['offline_id'].toString()];
              }

              // Match 2: Attendance by employee_id and date
              if (targetLocalRow == null && tableName == 'attendances' && rowData['employee_id'] != null && rowData['date'] != null) {
                final datePrefix = rowData['date'].toString().split('T').first.split(' ').first;
                targetLocalRow = localByAttendanceKey['${rowData['employee_id']}_$datePrefix'];
              }

              // Match 3: App configuration by category and name
              if (targetLocalRow == null && tableName == 'app_configurations' && rowData['category'] != null && rowData['name'] != null) {
                targetLocalRow = localByConfigKey['${rowData['category']}_${rowData['name']}'];
              }

              // Match 4: Named entity by name (job_types, product_types, products)
              if (targetLocalRow == null && (tableName == 'job_types' || tableName == 'product_types' || tableName == 'products') && rowData['name'] != null) {
                targetLocalRow = localByName[rowData['name'].toString().toLowerCase()];
              }

              // Match 5: Production ratio by (product_id, raw_material_product_id)
              if (targetLocalRow == null && tableName == 'ratio_configs' && rowData['product_id'] != null && rowData['raw_material_product_id'] != null) {
                targetLocalRow = localByRatioKey['${rowData['product_id']}_${rowData['raw_material_product_id']}'];
              }

              // Match 6: Unit config by (unit_type, unit_name)
              if (targetLocalRow == null && tableName == 'unit_configs' && rowData['unit_type'] != null && rowData['unit_name'] != null) {
                targetLocalRow = localByUnitConfigKey['${rowData['unit_type']}_${rowData['unit_name']}'];
              }

              // Match 7: Employee by (name, phone)
              if (targetLocalRow == null && tableName == 'employees' && rowData['name'] != null) {
                final phoneStr = rowData['phone']?.toString().replaceAll(RegExp(r'\D'), '') ?? '';
                targetLocalRow = localByEmployeeKey['${rowData['name'].toString().toLowerCase()}_$phoneStr'];
              }

              // Match 8: Client by name
              if (targetLocalRow == null && tableName == 'clients' && rowData['name'] != null) {
                targetLocalRow = localByClientKey[rowData['name'].toString().toLowerCase()];
              }

              // Match 9: Vendor by name
              if (targetLocalRow == null && tableName == 'vendors' && rowData['name'] != null) {
                targetLocalRow = localByVendorKey[rowData['name'].toString().toLowerCase()];
              }

              // Match 10: Vehicle by vehicle_number
              if (targetLocalRow == null && tableName == 'vehicles' && rowData['vehicle_number'] != null) {
                targetLocalRow = localByVehicleKey[rowData['vehicle_number'].toString().toLowerCase().replaceAll(RegExp(r'\s+'), '')];
              }

              // Match 11: GST Customer by name
              if (targetLocalRow == null && tableName == 'gst_customers' && rowData['name'] != null) {
                targetLocalRow = localByCustomerKey[rowData['name'].toString().toLowerCase()];
              }

              // Match 12: Account by name
              if (targetLocalRow == null && tableName == 'accounts' && rowData['name'] != null) {
                targetLocalRow = localByAccountKey[rowData['name'].toString().toLowerCase()];
              }

              // Match 13: By local ID if identical
              if (targetLocalRow == null && rowData['id'] != null) {
                targetLocalRow = localById[rowData['id']];
              }

              if (targetLocalRow != null) {
                final localTargetId = targetLocalRow['id'] as int?;
                bool isDirty = (targetLocalRow['is_dirty'] == 1);

                // Special handling for accounts: if local account has empty/null extra_data but cloud has bank details,
                // prioritize cloud data even if local row was marked dirty
                if (tableName == 'accounts' &&
                    (targetLocalRow['extra_data'] == null || targetLocalRow['extra_data'].toString().trim().isEmpty || targetLocalRow['extra_data'].toString().trim() == '{}') &&
                    (rowData['extra_data'] != null && rowData['extra_data'].toString().trim().isNotEmpty && rowData['extra_data'].toString().trim() != '{}')) {
                  isDirty = false;
                }

                if (!isDirty && localTargetId != null) {
                  bool hasChanges = false;
                  for (final entry in rowData.entries) {
                    final currVal = targetLocalRow[entry.key]?.toString() ?? '';
                    final newVal = entry.value?.toString() ?? '';
                    if (currVal != newVal) {
                      hasChanges = true;
                      break;
                    }
                  }

                  if (hasChanges) {
                    final updateData = Map<String, dynamic>.from(rowData);
                    updateData['id'] = localTargetId;
                    if (localCols.contains('is_dirty')) {
                      updateData['is_dirty'] = 0;
                    }
                    batch.update(
                      tableName,
                      updateData,
                      where: 'id = ?',
                      whereArgs: [localTargetId],
                    );
                    targetLocalRow.addAll(updateData);
                    pulled++;
                  }
                }
              } else {
                // Insert fresh row from cloud
                final insertData = Map<String, dynamic>.from(rowData);
                if (localCols.contains('is_dirty')) {
                  insertData['is_dirty'] = 0;
                }
                if (insertData['id'] != null && localById.containsKey(insertData['id'])) {
                  final existingRowWithId = localById[insertData['id']];
                  final existingOffId = existingRowWithId?['offline_id']?.toString();
                  final newOffId = insertData['offline_id']?.toString();
                  if (existingOffId != null && newOffId != null && existingOffId != newOffId) {
                    insertData.remove('id');
                  }
                }
                batch.insert(
                  tableName,
                  insertData,
                  conflictAlgorithm: ConflictAlgorithm.replace,
                );
                // Register in memory caches so subsequent cloud items update this row instead of inserting duplicates
                if (offId != null && offId.isNotEmpty) localByOfflineId[offId] = insertData;
                if (ratioKey != null) localByRatioKey[ratioKey] = insertData;
                if (cName != null && (tableName == 'job_types' || tableName == 'product_types' || tableName == 'products')) {
                  localByName[cName] = insertData;
                }
                if (cName != null && tableName == 'accounts') {
                  localByAccountKey[cName] = insertData;
                }
                pulled++;
              }
            }
          }
        }

        // Reconcile cloud deletions:
        // NEVER delete user transactional data (attendances, transactions, payrolls, invoices, etc.)
        // and NEVER delete on empty cloud responses.
        const preserveTables = {
          'company_profile',
          'attendances',
          'wage_records',
          'payrolls',
          'transactions',
          'invoices',
          'invoice_items',
          'gst_invoices',
          'gst_invoice_items',
          'product_entries',
          'raw_material_purchases',
          'inventory_ledger',
          'job_work_entries',
          'expenses',
          'expense_cost_items',
          'expense_attachments',
          'asset_expenses',
          'asset_expense_parts',
          'asset_maintenance',
          'asset_maintenance_parts',
          'vehicle_maintenance_records',
          'factory_maintenance_records',
        };

        if (!preserveTables.contains(tableName) && cloudRecords.isNotEmpty) {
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
              batch.delete(tableName, where: 'id = ?', whereArgs: [locId]);
              pulled++;
            }
          }
        }

        await batch.commit(noResult: true);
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

      String? token = await _getToken();
      if (token == null || token.isEmpty || token.startsWith('offline_token_')) {
        final api = ApiService();
        final reauthed = await api.reloginWithSavedCredentials();
        if (reauthed) {
          token = await _getToken();
        }
      }

      if (token == null || token.isEmpty || token.startsWith('offline_token_')) {
        syncStatus.value = SyncStatus.error;
        syncStatusMessage.value = 'Cloud Authentication Required';
        return SyncResult(
          success: false,
          message: 'Cloud authentication required. Please connect to internet and log in to authorize cloud sync.',
        );
      }

      int totalPushed = 0;
      int totalPulled = 0;
      final List<String> failedTables = [];
      final deviceId = await _getDeviceId();

      for (final table in syncTables) {
        try {
          final stats = await syncTable(table, deviceId: deviceId, isInternal: true);
          totalPushed += stats['pushed'] ?? 0;
          totalPulled += stats['pulled'] ?? 0;
        } catch (e) {
          debugPrint("Sync error for table $table: $e");
          failedTables.add(table);
        }
      }

      if (failedTables.length == syncTables.length) {
        final msg = 'Cloud Sync failed: all tables could not be synchronized. Please check server connection.';
        syncStatus.value = SyncStatus.error;
        syncStatusMessage.value = msg;
        return SyncResult(success: false, message: msg);
      }

      String message;
      if (totalPushed > 0 || totalPulled > 0) {
        message = 'Cloud Sync Complete! Uploaded $totalPushed records, updated $totalPulled records.';
      } else if (failedTables.isNotEmpty) {
        message = 'Sync partially completed (${failedTables.length} tables pending retry).';
      } else {
        message = 'Cloud Sync Complete! All data is already up-to-date with cloud database.';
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
