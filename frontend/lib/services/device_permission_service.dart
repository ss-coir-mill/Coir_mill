import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/web_permission_stub.dart'
    if (dart.library.js_interop) '../utils/web_permission_web.dart';

enum AppDevicePermStatus {
  granted,
  denied,
  permanentlyDenied,
  notDetermined,
  notRequired,
}

/// Cross-platform device runtime permission checker & coordinator.
/// - Android: uses native MethodChannel (`com.ssms.accountmanager/device_permissions`).
/// - Web: queries/requests browser Notification & MediaDevices permissions only on explicit user interaction.
/// - Windows: reports native desktop capabilities without unnecessary OS runtime prompts.
class DevicePermissionService extends ChangeNotifier {
  DevicePermissionService._internal();
  static final DevicePermissionService instance = DevicePermissionService._internal();

  static const MethodChannel _channel = MethodChannel('com.ssms.accountmanager/device_permissions');

  AppDevicePermStatus photos = AppDevicePermStatus.notRequired;
  AppDevicePermStatus camera = AppDevicePermStatus.notRequired;
  AppDevicePermStatus notifications = AppDevicePermStatus.notRequired;

  static AppDevicePermStatus _parseStatus(String? raw) {
    switch ((raw ?? '').trim()) {
      case 'granted':
        return AppDevicePermStatus.granted;
      case 'denied':
        return AppDevicePermStatus.denied;
      case 'permanentlyDenied':
        return AppDevicePermStatus.permanentlyDenied;
      case 'notDetermined':
        return AppDevicePermStatus.notDetermined;
      default:
        return AppDevicePermStatus.notRequired;
    }
  }

  static bool isAndroidRuntime() =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static bool isWindowsDesktop() =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  Future<void> refreshStatuses() async {
    if (kIsWeb) {
      photos = AppDevicePermStatus.notRequired; // Handled safely per browser file picker
      camera = _parseStatus(await checkWebCameraPermission());
      notifications = _parseStatus(await checkWebNotificationPermission());
      notifyListeners();
      return;
    }
    if (isAndroidRuntime()) {
      try {
        final Map<dynamic, dynamic>? res =
            await _channel.invokeMapMethod<dynamic, dynamic>('checkPermissions');
        if (res != null) {
          photos = _parseStatus(res['photos']?.toString());
          camera = _parseStatus(res['camera']?.toString());
          notifications = _parseStatus(res['notifications']?.toString());
        }
      } catch (_) {}
      notifyListeners();
      return;
    }
    // Windows desktop does not use Android runtime prompts for file picker / in-app alerts
    photos = AppDevicePermStatus.notRequired;
    camera = AppDevicePermStatus.notRequired;
    notifications = AppDevicePermStatus.notRequired;
    notifyListeners();
  }

  Future<AppDevicePermStatus> requestPermission(String logicalKey) async {
    if (kIsWeb) {
      AppDevicePermStatus st = AppDevicePermStatus.notRequired;
      if (logicalKey == 'notifications') {
        st = _parseStatus(await requestWebNotificationPermission());
        notifications = st;
      } else if (logicalKey == 'camera') {
        st = _parseStatus(await requestWebCameraPermission());
        camera = st;
      } else if (logicalKey == 'photos') {
        photos = AppDevicePermStatus.notRequired;
        st = photos;
      }
      await _recordPrompted(logicalKey);
      notifyListeners();
      return st;
    }

    if (isAndroidRuntime()) {
      try {
        final raw = await _channel.invokeMethod<String>(
          'requestPermission',
          {'permission': logicalKey},
        );
        final parsed = _parseStatus(raw);
        if (logicalKey == 'photos') photos = parsed;
        if (logicalKey == 'camera') camera = parsed;
        if (logicalKey == 'notifications') notifications = parsed;
        await _recordPrompted(logicalKey);
        notifyListeners();
        return parsed;
      } catch (_) {}
    }

    return AppDevicePermStatus.notRequired;
  }

  Future<bool> openDeviceAppSettings() async {
    if (!isAndroidRuntime()) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('openAppSettings');
      return ok == true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _recordPrompted(String key) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('perm_prompted_$key', true);
  }

  Future<bool> shouldShowFirstLoginOnboarding(String? username) async {
    if (isWindowsDesktop()) return false; // Never prompt unnecessarily on Windows
    final prefs = await SharedPreferences.getInstance();
    final userKey = (username ?? '').trim().toLowerCase();
    final flagKey = userKey.isEmpty
        ? 'device_perm_onboarding_done'
        : 'device_perm_onboarding_done_$userKey';
    if (prefs.getBool(flagKey) == true) return false;

    await refreshStatuses();
    if (isAndroidRuntime()) {
      return photos != AppDevicePermStatus.granted ||
          camera != AppDevicePermStatus.granted ||
          notifications != AppDevicePermStatus.granted;
    }
    if (kIsWeb) {
      return notifications == AppDevicePermStatus.notDetermined ||
          camera == AppDevicePermStatus.notDetermined;
    }
    return false;
  }

  Future<void> markOnboardingCompleted(String? username) async {
    final prefs = await SharedPreferences.getInstance();
    final userKey = (username ?? '').trim().toLowerCase();
    final flagKey = userKey.isEmpty
        ? 'device_perm_onboarding_done'
        : 'device_perm_onboarding_done_$userKey';
    await prefs.setBool(flagKey, true);
  }

  static String statusLabel(AppDevicePermStatus status) {
    switch (status) {
      case AppDevicePermStatus.granted:
        return 'Granted';
      case AppDevicePermStatus.denied:
        return 'Denied';
      case AppDevicePermStatus.permanentlyDenied:
        return 'Blocked in Settings';
      case AppDevicePermStatus.notDetermined:
        return 'Not Requested';
      case AppDevicePermStatus.notRequired:
        return 'Ready / Browser Managed';
    }
  }
}
