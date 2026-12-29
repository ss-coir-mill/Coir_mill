import 'dart:async';

Stream<Map<String, dynamic>> get webNotificationTapStream => const Stream.empty();
Future<void> initWebNotificationService() async {}
Future<String> checkWebNotificationPermission() async => 'notRequired';
Future<String> requestWebNotificationPermission() async => 'notRequired';
Future<void> showWebBrowserNotification({
  required String title,
  required String body,
  Map<String, dynamic>? payload,
}) async {}
Future<String> checkWebCameraPermission() async => 'notRequired';
Future<String> requestWebCameraPermission() async => 'notRequired';
