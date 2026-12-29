import 'dart:js_interop';
import 'package:web/web.dart' as web;

Future<String> checkWebNotificationPermission() async {
  try {
    final perm = web.Notification.permission;
    if (perm == 'granted') return 'granted';
    if (perm == 'denied') return 'permanentlyDenied';
    return 'notDetermined';
  } catch (_) {
    return 'notRequired';
  }
}

Future<String> requestWebNotificationPermission() async {
  try {
    final status = await web.Notification.requestPermission().toDart;
    final perm = status.toDart;
    if (perm == 'granted') return 'granted';
    if (perm == 'denied') return 'permanentlyDenied';
    return 'denied';
  } catch (_) {
    return 'denied';
  }
}

void showWebBrowserNotification({required String title, required String body}) {
  try {
    if (web.Notification.permission == 'granted') {
      web.Notification(
        title,
        web.NotificationOptions(body: body, icon: 'icons/Icon-192.png'),
      );
    }
  } catch (_) {}
}

Future<String> checkWebCameraPermission() async {
  try {
    final perms = web.window.navigator.permissions;
    final status = await perms.query({'name': 'camera'}.jsify()! as JSObject).toDart;
    final state = status.state;
    if (state == 'granted') return 'granted';
    if (state == 'denied') return 'permanentlyDenied';
    return 'notDetermined';
  } catch (_) {
    return 'notDetermined';
  }
}

Future<String> requestWebCameraPermission() async {
  try {
    final stream = await web.window.navigator.mediaDevices
        .getUserMedia(web.MediaStreamConstraints(video: true.toJS))
        .toDart;
    final tracks = stream.getTracks().toDart;
    for (final t in tracks) {
      t.stop();
    }
    return 'granted';
  } catch (_) {
    return 'denied';
  }
}
