import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'package:web/web.dart' as web;

final StreamController<Map<String, dynamic>> _webNotifTapCtrl =
    StreamController<Map<String, dynamic>>.broadcast();

Stream<Map<String, dynamic>> get webNotificationTapStream => _webNotifTapCtrl.stream;

bool _swInitialized = false;
web.ServiceWorkerRegistration? _swReg;

Future<void> initWebNotificationService() async {
  if (_swInitialized) return;
  _swInitialized = true;
  try {
    final sw = web.window.navigator.serviceWorker;
    sw.addEventListener(
      'message',
      ((web.MessageEvent event) {
        try {
          final data = event.data.dartify();
          if (data is Map && data['type'] == 'TRAKLY_NOTIFICATION_CLICK') {
            final p = data['payload'];
            if (p is Map) {
              _webNotifTapCtrl.add(Map<String, dynamic>.from(p));
            }
          }
        } catch (_) {}
      }).toJS,
    );
    _swReg = await sw.register('trakly_sw.js'.toJS).toDart;
  } catch (_) {}
}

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
    if (perm == 'granted') {
      await initWebNotificationService();
      return 'granted';
    }
    if (perm == 'denied') return 'permanentlyDenied';
    return 'denied';
  } catch (_) {
    return 'denied';
  }
}

Future<void> showWebBrowserNotification({
  required String title,
  required String body,
  Map<String, dynamic>? payload,
}) async {
  try {
    if (web.Notification.permission != 'granted') return;
    await initWebNotificationService();
    final encodedTag = 'trakly_${payload?['id'] ?? DateTime.now().millisecondsSinceEpoch}';
    if (_swReg != null) {
      await _swReg!
          .showNotification(
            title,
            web.NotificationOptions(
              body: body,
              icon: 'icons/Icon-192.png',
              tag: encodedTag,
              data: (payload ?? <String, dynamic>{}).jsify(),
            ),
          )
          .toDart;
      return;
    }
    final n = web.Notification(
      title,
      web.NotificationOptions(
        body: body,
        icon: 'icons/Icon-192.png',
        tag: encodedTag,
      ),
    );
    n.onclick = ((web.Event _) {
      web.window.focus();
      if (payload != null) {
        _webNotifTapCtrl.add(Map<String, dynamic>.from(payload));
      } else {
        _webNotifTapCtrl.add({'title': title, 'message': body});
      }
      n.close();
    }).toJS;
  } catch (_) {
    try {
      jsonEncode(payload ?? {});
    } catch (_) {}
  }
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
