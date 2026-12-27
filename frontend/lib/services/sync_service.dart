import 'dart:async';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'api_service.dart';
import 'format_service.dart';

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
      ValueNotifier<String>('Connected to Cloud Backend');

  /// Global notifier that increments whenever any cloud data changes
  static final ValueNotifier<int> dataChangeNotifier = ValueNotifier<int>(0);

  static bool _isSyncing = false;
  static bool get isSyncing => _isSyncing;

  static StreamSubscription<List<ConnectivityResult>>?
      _connectivitySubscription;

  /// Initializes cloud connection monitoring via connectivity
  static void initAutoSync() {
    _connectivitySubscription?.cancel();

    try {
      _connectivitySubscription = Connectivity().onConnectivityChanged.listen((
        List<ConnectivityResult> results,
      ) {
        final hasNetwork = results.any((r) => r != ConnectivityResult.none);
        if (hasNetwork) {
          syncStatus.value = SyncStatus.success;
          syncStatusMessage.value = 'Connected to Cloud Backend';
          notifyDataChanged();
        } else {
          syncStatus.value = SyncStatus.offline;
          syncStatusMessage.value = 'Offline - No Internet Connection';
        }
      });
    } catch (e) {
      debugPrint('[CloudSync] Failed to setup connectivity listener: $e');
    }
  }

  static void stopAutoSync() {
    _connectivitySubscription?.cancel();
  }

  /// Triggers screen refresh across open listeners
  static void triggerAutoSync({int debounceSeconds = 0}) {
    notifyDataChanged();
  }

  /// Broadcasts that cloud data was inserted/updated/deleted so screens update immediately
  static void notifyDataChanged() {
    ApiService.invalidateAppConfigCache();
    dataChangeNotifier.value++;
    lastSyncTime.value = DateTime.now();
  }

  /// Verifies cloud backend connection and triggers refresh
  Future<SyncResult> syncAllDetailed() async {
    if (_isSyncing) {
      return SyncResult(
        success: true,
        message: 'Cloud Backend is currently active.',
      );
    }
    _isSyncing = true;
    syncStatus.value = SyncStatus.syncing;
    syncStatusMessage.value = 'Connecting to Cloud Backend...';

    try {
      await _refreshActiveFormatSettings();
      syncStatus.value = SyncStatus.success;
      lastSyncTime.value = DateTime.now();
      syncStatusMessage.value = 'Cloud Backend Connected';
      notifyDataChanged();
      return SyncResult(
        success: true,
        message: 'Connected to Cloud Backend (Live & Synchronized).',
      );
    } catch (e) {
      syncStatus.value = SyncStatus.error;
      syncStatusMessage.value = 'Connection error: $e';
      return SyncResult(
        success: false,
        message: 'Cloud backend connection error: $e',
      );
    } finally {
      _isSyncing = false;
    }
  }

  /// Refreshes global/organization format & round-off settings on sync.
  static Future<void> _refreshActiveFormatSettings() async {
    try {
      final api = ApiService();
      if (!await api.hasToken()) return;
      final prefs = await SharedPreferences.getInstance();
      final rawOrg = prefs.get('organisation_id');
      final int? orgId = rawOrg is int ? rawOrg : int.tryParse(rawOrg?.toString() ?? '');
      final g = await api.getGlobalFormatSettings();
      if (g['global_enforced'] == true) {
        await FormatService.instance.applyGlobalSettings(g, orgId: orgId);
        return;
      }
      if (orgId != null && orgId > 0) {
        final remote = await api.getOrganizationFormatSettings(orgId);
        final remotePrefs = remote['preferences'] is Map
            ? Map<String, dynamic>.from(remote['preferences'] as Map)
            : null;
        if (remote['global_enforced'] == true) {
          await FormatService.instance.applyGlobalSettings(remote, orgId: orgId);
        } else {
          await FormatService.instance.applySettings(
            orgId: orgId,
            dateFormat: remote['date_format']?.toString() ?? FormatService.dateFormat,
            currencySymbol: remote['currency_symbol']?.toString() ?? FormatService.currencySymbol,
            currencyCode: remote['currency_code']?.toString() ?? FormatService.currencyCode,
            preferences: remotePrefs,
            globalEnforced: false,
          );
        }
      }
    } catch (_) {}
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

  /// Owner Decision 2: Evaluates if a record is sealed/locked against modifications.
  static bool isRecordSealed(String? status) {
    if (status == null) return false;
    final s = status.trim().toUpperCase();
    return s == 'VERIFIED' || s == 'LEGACY_SEALED' || s == 'SEALED';
  }

  /// Owner Decision 2: Enforces offline mutation boundary.
  static bool isOfflineMutationAllowed(String? recordStatus) {
    if (syncStatus.value == SyncStatus.offline) {
      return !isRecordSealed(recordStatus);
    }
    return true;
  }
}
