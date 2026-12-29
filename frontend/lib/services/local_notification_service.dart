import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'device_permission_service.dart';
import '../utils/web_permission_stub.dart'
    if (dart.library.js_interop) '../utils/web_permission_web.dart';

/// Cross-platform outside-application notification coordinator for Trakly:
/// - Android: Native NotificationChannel + PendingIntent deep-link via MethodChannel.
/// - Web: ServiceWorker / Browser Notification API with click deep-link listener.
/// - Windows: Non-blocking desktop Toast notification (when enabled and outside tests).
class LocalNotificationService {
  LocalNotificationService._internal();
  static final LocalNotificationService instance = LocalNotificationService._internal();

  static const MethodChannel _androidChannel =
      MethodChannel('com.ssms.accountmanager/local_notifications');
  static const String _prefEnabledKey = 'outside_notifications_enabled_v1';
  static const String _prefSeenIdsKey = 'outside_notif_seen_ids_v1';

  final StreamController<Map<String, dynamic>> _tapController =
      StreamController<Map<String, dynamic>>.broadcast();
  Stream<Map<String, dynamic>> get onNotificationTap => _tapController.stream;

  bool _initialized = false;
  StreamSubscription<Map<String, dynamic>>? _webTapSub;
  final Set<int> _memorySeenIds = {};
  DateTime? _lastWindowsToastAt;

  static bool get _isRunningInTest =>
      !kIsWeb && Platform.environment.containsKey('FLUTTER_TEST');

  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;

    if (kIsWeb) {
      await initWebNotificationService();
      _webTapSub?.cancel();
      _webTapSub = webNotificationTapStream.listen((payload) {
        if (payload.isNotEmpty) {
          _tapController.add(payload);
        }
      });
      return;
    }

    if (DevicePermissionService.isAndroidRuntime()) {
      _androidChannel.setMethodCallHandler((call) async {
        if (call.method == 'onNotificationTapped') {
          final raw = call.arguments?.toString();
          _emitDecodedPayload(raw);
        }
      });
      try {
        final initial = await _androidChannel.invokeMethod<String>('getInitialNotificationPayload');
        if (initial != null && initial.trim().isNotEmpty) {
          Future<void>.delayed(const Duration(milliseconds: 500), () {
            _emitDecodedPayload(initial);
          });
        }
      } catch (_) {}
    }
  }

  void _emitDecodedPayload(String? rawJson) {
    if (rawJson == null || rawJson.trim().isEmpty) return;
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is Map) {
        _tapController.add(Map<String, dynamic>.from(decoded));
      }
    } catch (_) {}
  }

  Future<bool> isOutsideNotificationsEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_prefEnabledKey) ?? true;
  }

  Future<void> setOutsideNotificationsEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefEnabledKey, enabled);
  }

  Future<void> resetForAccountSwitch() async {
    _memorySeenIds.clear();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_prefSeenIdsKey);
    } catch (_) {}
  }

  Future<bool> _hasAlreadyDispatched(int id, {String scopeKey = 'default'}) async {
    if (_memorySeenIds.contains(id)) return true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('${_prefSeenIdsKey}_$scopeKey');
      if (raw == null || raw.isEmpty) return false;
      final list = (jsonDecode(raw) as List<dynamic>).map((e) => int.tryParse('$e')).whereType<int>();
      return list.contains(id);
    } catch (_) {
      return false;
    }
  }

  Future<void> _markDispatched(int id, {String scopeKey = 'default'}) async {
    _memorySeenIds.add(id);
    try {
      final prefs = await SharedPreferences.getInstance();
      final key = '${_prefSeenIdsKey}_$scopeKey';
      final existing = <int>[];
      final raw = prefs.getString(key);
      if (raw != null && raw.isNotEmpty) {
        for (final item in (jsonDecode(raw) as List<dynamic>)) {
          final parsed = int.tryParse('$item');
          if (parsed != null && parsed != id) existing.add(parsed);
        }
      }
      existing.add(id);
      if (existing.length > 100) {
        existing.removeRange(0, existing.length - 100);
      }
      await prefs.setString(key, jsonEncode(existing));
    } catch (_) {}
  }

  Future<void> dispatchIfNew({
    required int notificationId,
    required String title,
    required String body,
    required Map<String, dynamic> payload,
    String scopeKey = 'default',
  }) async {
    if (title.trim().isEmpty) return;
    await initialize();
    if (!await isOutsideNotificationsEnabled()) return;
    if (await _hasAlreadyDispatched(notificationId, scopeKey: scopeKey)) return;

    await _markDispatched(notificationId, scopeKey: scopeKey);

    if (kIsWeb) {
      await showWebBrowserNotification(
        title: title,
        body: body,
        payload: {'id': notificationId, ...payload},
      );
      return;
    }

    if (DevicePermissionService.isAndroidRuntime()) {
      try {
        await _androidChannel.invokeMethod<String>('showNotification', {
          'id': notificationId,
          'title': title,
          'body': body,
          'payloadJson': jsonEncode({'id': notificationId, ...payload}),
        });
      } catch (_) {}
      return;
    }

    if (DevicePermissionService.isWindowsDesktop() && !_isRunningInTest) {
      await _showWindowsDesktopToast(title: title, body: body);
    }
  }

  Future<void> _showWindowsDesktopToast({
    required String title,
    required String body,
  }) async {
    final now = DateTime.now();
    if (_lastWindowsToastAt != null &&
        now.difference(_lastWindowsToastAt!).inSeconds < 5) {
      return;
    }
    _lastWindowsToastAt = now;
    String escXml(String s) => s
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;')
        .replaceAll('"', '&quot;')
        .replaceAll("'", '&apos;');

    final safeTitle = escXml(title.length > 80 ? '${title.substring(0, 77)}...' : title);
    final safeBody = escXml(body.length > 180 ? '${body.substring(0, 177)}...' : body);
    final script = '''
try {
  [Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime] | Out-Null
  [Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType = WindowsRuntime] | Out-Null
  \$xml = New-Object Windows.Data.Xml.Dom.XmlDocument
  \$xml.LoadXml('<toast><visual><binding template="ToastText02"><text id="1">$safeTitle</text><text id="2">$safeBody</text></binding></visual></toast>')
  \$toast = [Windows.UI.Notifications.ToastNotification]::new(\$xml)
  [Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier("Windows PowerShell").Show(\$toast)
} catch {}
''';
    try {
      await Process.start(
        'powershell',
        ['-NoProfile', '-NonInteractive', '-WindowStyle', 'Hidden', '-Command', script],
        mode: ProcessStartMode.detached,
      );
    } catch (_) {}
  }

  static String permissionGuidanceText() {
    if (kIsWeb) {
      return 'Browser notifications are blocked or disabled. Click the lock/site-info icon next to the address bar, set Notifications to Allow, and reload.';
    }
    if (DevicePermissionService.isAndroidRuntime()) {
      return 'Notification permission is denied. Tap Open Device Settings and enable Notifications for Trakly.';
    }
    return 'Windows desktop notifications follow system Focus Assist / Notification settings under Windows Settings > System > Notifications.';
  }
}
