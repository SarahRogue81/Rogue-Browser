package io.github.sarahrogue81.rogue_browser.extensions

import org.json.JSONObject

/**
 * Lets the Chrome Web Store's own "Add to Chrome" / "Remove from Chrome"
 * buttons work, by providing the two Chrome-only APIs the store uses:
 * `chrome.webstorePrivate` (status, install) and `chrome.management`
 * (installed list, uninstall, install events).
 *
 * The store checks for these before offering an install and calls
 * `beginInstallWithManifest3` / `completeInstall` when the button is
 * pressed; without them it shows "Item currently unavailable".
 *
 * Runs as a document-start script limited to [ORIGIN], and talks to the app
 * over a WebMessageListener limited to the same origin; native also requires
 * the message to come from the top frame. The app, not the page, decides
 * what is installed. As in Chrome, the user confirms the permissions the
 * store's copy of the manifest asks for, and the downloaded package is
 * refused if it is another extension or asks for more.
 */
internal object CwsInstallShim {
    const val ORIGIN = "https://chromewebstore.google.com"
    const val CHANNEL_NAME = "__rogueCws"

    /** [chromeVersion] is reported by `webstorePrivate.getFullChromeVersion`. */
    fun buildJs(chromeVersion: String): String = """
(function () {
  'use strict';
  var channel = window.$CHANNEL_NAME;
  if (!channel || window.__rogueCwsShimInstalled) return;
  window.__rogueCwsShimInstalled = true;

  var pending = {};
  var seq = 0;
  channel.onmessage = function (event) {
    var msg;
    try { msg = JSON.parse(event.data); } catch (e) { return; }
    var entry = pending[msg.id];
    if (!entry) return;
    delete pending[msg.id];
    entry(msg.error === undefined ? null : msg.error, msg.result);
  };
  function call(method, args) {
    return new Promise(function (resolve) {
      seq += 1;
      var id = 'w' + seq;
      pending[id] = function (error, result) { resolve({ error: error, result: result }); };
      channel.postMessage(JSON.stringify({ id: id, m: method, a: args || {} }));
    });
  }

  var chromeObj = window.chrome || {};
  var runtime = chromeObj.runtime || {};
  chromeObj.runtime = runtime;
  function withLastError(error, fn) {
    runtime.lastError = error ? { message: String(error) } : undefined;
    try { fn(); } finally { runtime.lastError = undefined; }
  }
  function makeEvent() {
    var listeners = [];
    return {
      addListener: function (fn) { if (typeof fn === 'function' && listeners.indexOf(fn) < 0) listeners.push(fn); },
      removeListener: function (fn) { var i = listeners.indexOf(fn); if (i >= 0) listeners.splice(i, 1); },
      hasListener: function (fn) { return listeners.indexOf(fn) >= 0; },
      fire: function (arg) { listeners.slice().forEach(function (fn) { try { fn(arg); } catch (e) {} }); }
    };
  }
  var onInstalled = makeEvent();
  var onUninstalled = makeEvent();
  function cb(fn) { return typeof fn === 'function' ? fn : function () {}; }

  chromeObj.webstorePrivate = {
    getFullChromeVersion: function (callback) {
      cb(callback)({ version_number: ${JSONObject.quote(chromeVersion)} });
    },
    isInIncognitoMode: function (callback) {
      call('isInIncognitoMode').then(function (r) { cb(callback)(r.result === true); });
    },
    getExtensionStatus: function (id, manifest, callback) {
      call('getExtensionStatus', { id: String(id), manifest: typeof manifest === 'string' ? manifest : '' }).then(function (r) {
        cb(callback)(r.error ? 'installable' : r.result);
      });
    },
    // Result "" means the user accepted; the store then calls completeInstall.
    beginInstallWithManifest3: function (details, callback) {
      var d = details || {};
      call('beginInstall', {
        id: String(d.id || ''),
        manifest: typeof d.manifest === 'string' ? d.manifest : '',
        localizedName: String(d.localizedName || '')
      }).then(function (r) {
        var result = r.error ? 'manifest_error' : r.result;
        withLastError(r.error, function () { cb(callback)(result); });
      });
    },
    completeInstall: function (id, callback) {
      call('completeInstall', { id: String(id) }).then(function (r) {
        withLastError(r.error, function () { cb(callback)(); });
        if (!r.error) onInstalled.fire(r.result);
      });
    }
  };
  chromeObj.management = {
    getAll: function (callback) {
      call('getAll').then(function (r) { cb(callback)(r.error ? [] : r.result); });
    },
    uninstall: function (id, options, callback) {
      if (typeof options === 'function') { callback = options; options = {}; }
      call('uninstall', { id: String(id) }).then(function (r) {
        withLastError(r.error, function () { cb(callback)(); });
        if (!r.error) onUninstalled.fire(String(id));
      });
    },
    onInstalled: onInstalled,
    onUninstalled: onUninstalled
  };
  window.chrome = chromeObj;
})();
""".trimIndent()
}
