package io.github.sarahrogue81.rogue_browser.extensions

import org.json.JSONObject

/**
 * The page an extension's background service worker runs in (see
 * [ExtensionBackgroundHost]).
 */
internal object ExtensionBackgroundSupport {
    /** The name Chrome reserves for generated background pages. */
    const val PAGE_PATH = "_generated_background_page.html"

    private val hostViews = java.util.Collections.synchronizedMap(java.util.WeakHashMap<Any, String>())

    /**
     * Marks [view] as [extensionId]'s background host, the only kind of
     * view served [PAGE_PATH]. It shows only that extension's worker page.
     */
    fun registerHostView(view: Any, extensionId: String) {
        hostViews[view] = extensionId.lowercase(java.util.Locale.ROOT)
    }

    fun isHostView(view: Any?): Boolean = view != null && hostViews.containsKey(view)

    /** The extension whose worker [view] hosts, if it is a background host. */
    fun hostExtensionOf(view: Any?): String? = view?.let { hostViews[it] }

    /** The worker's script path and whether it is a module, from the manifest. */
    fun workerOf(manifestJson: String?): Pair<String, Boolean>? {
        val manifest = try {
            JSONObject(manifestJson ?: return null)
        } catch (_: Exception) {
            return null
        }
        val background = manifest.optJSONObject("background") ?: return null
        val raw = background.optString("service_worker", "").trim().trimStart('/')
        if (raw.isEmpty() || raw.contains('\\') || raw.contains('\u0000') ||
            raw.split('/').any { it == ".." || it == "." } || raw.contains("://")
        ) {
            return null
        }
        return raw to (background.optString("type", "classic") == "module")
    }

    /** Percent-encodes everything but unreserved characters and '/'. */
    private fun encodePath(path: String): String {
        val sb = StringBuilder()
        for (b in path.toByteArray(Charsets.UTF_8)) {
            val c = b.toInt() and 0xff
            val ch = c.toChar()
            if (ch in 'A'..'Z' || ch in 'a'..'z' || ch in '0'..'9' || ch in "-._~/") {
                sb.append(ch)
            } else {
                sb.append('%').append("%02X".format(c))
            }
        }
        return sb.toString()
    }

    /** The generated page for [manifestJson]'s worker, or null if it has none. */
    fun pageHtml(manifestJson: String?): String? {
        val (script, isModule) = workerOf(manifestJson) ?: return null
        val type = if (isModule) " type=\"module\"" else ""
        return """<!DOCTYPE html>
<html><head><meta charset="utf-8"></head><body>
<script>${preludeJs(isModule)}</script>
<script src="/${encodePath(script)}"$type></script>
<script$type>window.__rogueBackgroundLoaded();</script>
</body></html>
"""
    }

    /**
     * Service-worker globals a worker script expects: importScripts (classic
     * workers only, as in Chrome), registration, clients, skipWaiting, and
     * the install and activate events, fired once the script has run.
     */
    fun preludeJs(isModule: Boolean): String = """
(function () {
  var g = window;
  // A script that fails to load (the worker, or one it imports) shows in
  // the extension's Errors, as Chrome's "Service worker registration failed".
  g.addEventListener('error', function (e) {
    var el = e && e.target;
    if (el && el !== g && el.tagName === 'SCRIPT') {
      console.error('Service worker registration failed: the script at \'' + el.src + '\' failed to load.');
    }
  }, true);
  function load(url) {
    var abs = new URL(String(url), location.href).href;
    var xhr = new XMLHttpRequest();
    xhr.open('GET', abs, false);
    xhr.send(null);
    if (xhr.status !== 200) {
      throw new DOMException("Failed to execute 'importScripts' on 'WorkerGlobalScope': The script at '" +
        abs + "' failed to load.", 'NetworkError');
    }
    (0, eval)(xhr.responseText + '\n//# sourceURL=' + abs);
  }
  g.importScripts = $isModule ? function () {
    throw new TypeError("Failed to execute 'importScripts' on 'WorkerGlobalScope': Module scripts don't support importScripts().");
  } : function () {
    for (var i = 0; i < arguments.length; i++) load(arguments[i]);
  };
  function resolved(v) { return function () { return Promise.resolve(v); }; }
  g.registration = {
    scope: location.origin + '/', active: null, installing: null, waiting: null,
    showNotification: function () {
      return Promise.reject(new TypeError('No notification permission has been granted for this origin.'));
    },
    getNotifications: resolved([]), update: resolved(undefined), unregister: resolved(false),
    addEventListener: function () {}, removeEventListener: function () {}
  };
  g.clients = { matchAll: resolved([]), claim: resolved(undefined), get: resolved(undefined), openWindow: resolved(null) };
  g.skipWaiting = resolved(undefined);
  g.__rogueBackgroundLoaded = function () {
    ['install', 'activate'].forEach(function (type) {
      var e = new Event(type);
      e.waitUntil = function () {};
      try { g.dispatchEvent(e); } catch (err) { console.error(err); }
    });
    if (g.__rogueNative && typeof g.__rogueNative.backgroundReady === 'function') {
      g.__rogueNative.backgroundReady();
    } else {
      console.error('Service worker registration failed: the browser bridge is missing.');
    }
  };
})();
""".trimIndent()
}
