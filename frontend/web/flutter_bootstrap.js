{{flutter_js}}
{{flutter_build_config}}

(function () {
  var verTag = window.__TRAKLY_WEB_VERSION_TAG__;
  if (verTag && window._flutter && _flutter.buildConfig && Array.isArray(_flutter.buildConfig.builds)) {
    var suffix = '?v=' + encodeURIComponent(verTag);
    for (var i = 0; i < _flutter.buildConfig.builds.length; i++) {
      var b = _flutter.buildConfig.builds[i];
      if (!b || typeof b !== 'object') continue;
      if (b.mainJsPath && b.mainJsPath.indexOf('?') === -1) {
        b.mainJsPath = b.mainJsPath + suffix;
      }
      if (b.mainWasmPath && b.mainWasmPath.indexOf('?') === -1) {
        b.mainWasmPath = b.mainWasmPath + suffix;
      }
      if (b.jsSupportRuntimePath && b.jsSupportRuntimePath.indexOf('?') === -1) {
        b.jsSupportRuntimePath = b.jsSupportRuntimePath + suffix;
      }
    }
  }
})();

_flutter.loader.load({
  serviceWorkerSettings: null,
  config: {
    canvasKitBaseUrl: "canvaskit/",
  }
});
