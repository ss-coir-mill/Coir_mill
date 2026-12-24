import 'dart:js_interop';
import 'package:web/web.dart' as web;

/// Unregisters any stale service workers and hard-reloads the Flutter Web tab
/// to activate the latest deployed Hostinger frontend build.
Future<bool> reloadWebClientNow() async {
  try {
    final sw = web.window.navigator.serviceWorker;
    final regs = (await sw.getRegistrations().toDart).toDart;
    for (final reg in regs) {
      await reg.unregister().toDart;
    }
  } catch (_) {}
  web.window.location.reload();
  return true;
}
