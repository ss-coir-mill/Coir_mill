import 'dart:js_interop';
import 'package:web/web.dart' as web;

/// Unregisters any stale service workers, clears CacheStorage asset caches
/// while preserving localStorage login/settings, and hard-reloads the Web tab
/// to activate the latest deployed Hostinger frontend build.
Future<bool> reloadWebClientNow() async {
  try {
    final sw = web.window.navigator.serviceWorker;
    final regs = (await sw.getRegistrations().toDart).toDart;
    for (final reg in regs) {
      await reg.unregister().toDart;
    }
  } catch (_) {}
  try {
    final cacheKeys = (await web.window.caches.keys().toDart).toDart;
    for (final key in cacheKeys) {
      await web.window.caches.delete(key.toDart).toDart;
    }
  } catch (_) {}
  web.window.location.reload();
  return true;
}
