import 'dart:async';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'database_helper.dart';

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

  static final ValueNotifier<SyncStatus> syncStatus =
      ValueNotifier<SyncStatus>(SyncStatus.success);
  static final ValueNotifier<DateTime?> lastSyncTime =
      ValueNotifier<DateTime?>(DateTime.now());
  static final ValueNotifier<String> syncStatusMessage =
      ValueNotifier<String>('Connected to Cloud Database');

  /// Global notifier that increments whenever any cloud data changes
  static final ValueNotifier<int> dataChangeNotifier = ValueNotifier<int>(0);

  static bool _isSyncing = false;
  static bool get isSyncing => _isSyncing;

  static StreamSubscription<List<ConnectivityResult>>?
      _connectivitySubscription;
  static Timer? _heartbeatTimer;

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

  /// Initializes cloud connection monitoring:
  /// 1. Listens to connectivity changes
  /// 2. Verifies direct MySQL cloud database connection
  static void initAutoSync() {
    _connectivitySubscription?.cancel();
    _heartbeatTimer?.cancel();

    try {
      _connectivitySubscription = Connectivity().onConnectivityChanged.listen((
        List<ConnectivityResult> results,
      ) {
        final hasNetwork = results.any((r) => r != ConnectivityResult.none);
        if (hasNetwork) {
          syncStatus.value = SyncStatus.success;
          syncStatusMessage.value = 'Connected to Cloud Database';
          notifyDataChanged();
        } else {
          syncStatus.value = SyncStatus.offline;
          syncStatusMessage.value = 'Offline - No Internet Connection';
        }
      });
    } catch (e) {
      debugPrint('[CloudSync] Failed to setup connectivity listener: $e');
    }

    // Periodic heartbeat to ensure cloud database connection is alive and data stays refreshed
    _heartbeatTimer = Timer.periodic(const Duration(seconds: 45), (_) async {
      try {
        final healthy = await DatabaseHelper().pingCloudDatabase();
        if (healthy) {
          syncStatus.value = SyncStatus.success;
          syncStatusMessage.value = 'Connected to Cloud Database';
        } else {
          syncStatus.value = SyncStatus.error;
          syncStatusMessage.value = 'Cloud Database Connection Error';
        }
      } catch (e) {
        debugPrint('[CloudSync] Heartbeat ping caught: $e');
      }
    });

    // Initial ping on startup (catch any early socket exceptions)
    DatabaseHelper().pingCloudDatabase().catchError((e) {
      debugPrint('[CloudSync] Initial ping caught: $e');
      return false;
    });
  }

  static void stopAutoSync() {
    _connectivitySubscription?.cancel();
    _heartbeatTimer?.cancel();
  }

  /// Triggers screen refresh across open listeners
  static void triggerAutoSync({int debounceSeconds = 0}) {
    notifyDataChanged();
  }

  /// Broadcasts that cloud data was inserted/updated/deleted so screens update immediately
  static void notifyDataChanged() {
    dataChangeNotifier.value++;
    lastSyncTime.value = DateTime.now();
  }

  /// Verifies cloud database connection and triggers refresh
  Future<SyncResult> syncAllDetailed() async {
    if (_isSyncing) {
      return SyncResult(
        success: true,
        message: 'Cloud Database is currently active.',
      );
    }
    _isSyncing = true;
    syncStatus.value = SyncStatus.syncing;
    syncStatusMessage.value = 'Connecting to Cloud Database...';

    try {
      final isHealthy = await DatabaseHelper().pingCloudDatabase();
      if (isHealthy) {
        syncStatus.value = SyncStatus.success;
        lastSyncTime.value = DateTime.now();
        syncStatusMessage.value = 'Direct Cloud Database Connected';
        notifyDataChanged();
        return SyncResult(
          success: true,
          message:
              'Connected directly to Hostinger Cloud Database (Live & Synchronized).',
        );
      } else {
        syncStatus.value = SyncStatus.error;
        syncStatusMessage.value = 'Cannot connect to Cloud Database';
        return SyncResult(
          success: false,
          message:
              'Could not connect to Cloud MySQL Database. Please check your internet connection.',
        );
      }
    } catch (e) {
      syncStatus.value = SyncStatus.error;
      syncStatusMessage.value = 'Connection error: $e';
      return SyncResult(
        success: false,
        message: 'Cloud database connection error: $e',
      );
    } finally {
      _isSyncing = false;
    }
  }

  Future<bool> syncDailyLedger() async {
    final result = await syncAllDetailed();
    return result.success;
  }

  Future<bool> syncAll() async {
    final result = await syncAllDetailed();
    return result.success;
  }

  static Future<String> getDeviceIdStatic() async {
    final prefs = await SharedPreferences.getInstance();
    String? id = prefs.getString('client_device_id');
    if (id == null) {
      id = 'client_${DateTime.now().millisecondsSinceEpoch}';
      await prefs.setString('client_device_id', id);
    }
    return id;
  }
}
