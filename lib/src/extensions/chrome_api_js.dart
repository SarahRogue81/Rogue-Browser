/// Generates the Chrome Web Store "Add to Chrome" interception script.
class ChromeApiJs {
  ChromeApiJs._();

  // The chrome.* API shims for extension pages and content scripts are
  // native-only (ChromeShimSupport and ContentScriptBootstrap in
  // android/app/src/main): they carry the per-page tokens that native checks,
  // so there is one copy of that code, not one here and one there.

  /// Generates the Chrome Web Store "Add to Chrome" DOM & click interceptor.
  static String buildCwsInterceptorJs() {
    return r'''
(function () {
  if (window.__rogueCwsInterceptorInstalled) {
    return;
  }
  window.__rogueCwsInterceptorInstalled = true;

  var EXT_ID_REGEX = /([a-p]{32})/;

  function extractExtensionId(el) {
    var node = el;
    while (node && node !== document) {
      if (node.getAttribute) {
        var attrs = ['data-item-id', 'data-extension-id', 'href'];
        for (var i = 0; i < attrs.length; i++) {
          var val = node.getAttribute(attrs[i]);
          if (val) {
            var m = EXT_ID_REGEX.exec(val);
            if (m) return m[1];
          }
        }
      }
      node = node.parentElement;
    }
    var urlMatch = EXT_ID_REGEX.exec(window.location.href || '');
    return urlMatch ? urlMatch[1] : null;
  }

  function buildCrxDownloadUrl(extId) {
    return 'https://clients2.google.com/service/update2/crx?response=redirect' +
      '&prodversion=136.0.7103.0&acceptformat=crx2,crx3&x=id%3D' +
      encodeURIComponent(extId) + '%26installsource%3Dondemand%26uc';
  }

  function isAddToChromeControl(target) {
    var node = target;
    for (var depth = 0; node && depth < 6; depth++) {
      if (node.tagName === 'BUTTON' || node.getAttribute && node.getAttribute('role') === 'button') {
        var label = ((node.innerText || node.textContent || '') + ' ' + (node.getAttribute('aria-label') || '')).trim().toLowerCase();
        if (label.indexOf('add to chrome') !== -1 || label === 'install' || label.indexOf('add extension') !== -1) {
          return node;
        }
      }
      node = node.parentElement;
    }
    return null;
  }

  function onDocumentClick(event) {
    var btn = isAddToChromeControl(event.target);
    if (!btn) {
      return;
    }
    var extId = extractExtensionId(btn);
    if (!extId) {
      return;
    }
    if (window.__rogueNative && typeof window.__rogueNative.requestCwsInstall === 'function') {
      event.preventDefault();
      event.stopPropagation();
      window.__rogueNative.requestCwsInstall(extId, buildCrxDownloadUrl(extId), window.location.href);
    }
  }

  document.addEventListener('click', onDocumentClick, true);
})();
''';
  }
}
