package io.github.sarahrogue81.rogue_browser.extensions

import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.webkit.WebView
import io.github.sarahrogue81.rogue_browser.contracts.PageLifecycleHook
import org.json.JSONObject
import java.io.File
import java.util.Locale
import java.util.concurrent.ConcurrentHashMap

data class ContentScriptConfig(
    val matches: List<String>,
    val excludeMatches: List<String> = emptyList(),
    val jsFiles: List<String> = emptyList(),
    val cssFiles: List<String> = emptyList(),
    val runAt: String = "document_idle",
    val allFrames: Boolean = false,
)

data class ProfileExtensionConfig(
    val id: String,
    val name: String,
    val version: String,
    val installPath: String,
    val manifestJson: String,
    val contentScripts: List<ContentScriptConfig> = emptyList(),
    /** Resolved `chrome.i18n` data from Dart (see [ExtensionI18nSupport]). */
    val i18nJson: String? = null,
)

/**
 * Injects MV3 content scripts and CSS into pages. (The Chrome Web Store's
 * install buttons are served by [CwsInstallShim].)
 *
 * Content scripts run through the document-start bootstrap
 * ([ContentScriptBootstrap]) with a per-document token from [callers], so
 * the page can neither use their `chrome` API nor read or fake their
 * messages. A WebView without the bootstrap gets no content-script JS.
 */
class ExtensionScriptBridge internal constructor(
    private val callers: ExtensionCallerRegistry,
) : PageLifecycleHook {
    constructor() : this(ExtensionCallerRegistry.shared)

    private val extensionsByProfile = ConcurrentHashMap<String, List<ProfileExtensionConfig>>()
    private val manifestsByExtension = ConcurrentHashMap<String, String>()
    private val assetCache = ConcurrentHashMap<String, String>()
    private val mainHandler = Handler(Looper.getMainLooper())

    fun replaceProfileExtensions(profileId: String, extensions: List<ProfileExtensionConfig>) {
        extensionsByProfile[profileId] = extensions.toList()
        for (ext in extensions) {
            manifestsByExtension[ext.id.lowercase(Locale.ROOT)] = ext.manifestJson
            invalidateCacheForExtension(ext.id)
        }
    }

    fun registerManifest(extensionId: String, manifestJson: String) {
        manifestsByExtension[extensionId.lowercase(Locale.ROOT)] = manifestJson
    }

    fun unregisterExtension(extensionId: String, profileId: String? = null) {
        val cleanId = extensionId.lowercase(Locale.ROOT)
        if (profileId != null) {
            extensionsByProfile.computeIfPresent(profileId) { _, list ->
                list.filterNot { it.id.equals(cleanId, ignoreCase = true) }
            }
        } else {
            for (key in extensionsByProfile.keys) {
                extensionsByProfile.computeIfPresent(key) { _, list ->
                    list.filterNot { it.id.equals(cleanId, ignoreCase = true) }
                }
            }
            manifestsByExtension.remove(cleanId)
        }
        invalidateCacheForExtension(cleanId)
    }

    override fun onPageStarted(webView: WebView, url: String, profileId: String) {
        // A new document: the previous one's content-script tokens are void.
        callers.newDocument(webView)

        val uri = try {
            Uri.parse(url)
        } catch (_: Exception) {
            return
        }
        val scheme = uri.scheme?.lowercase(Locale.ROOT) ?: return

        // Extension pages get their chrome shim (with their token) from the
        // asset server, inside the HTML itself.
        if (scheme != "http" && scheme != "https") {
            return
        }

        val extensions = extensionsByProfile[profileId] ?: return
        injectMatchingScripts(
            webView = webView,
            extensions = extensions,
            url = url,
            runAt = "document_start",
            includeCss = true,
            idleCallback = false,
        )
    }

    override fun onPageFinished(webView: WebView, url: String, profileId: String) {
        val uri = try {
            Uri.parse(url)
        } catch (_: Exception) {
            return
        }
        val scheme = uri.scheme?.lowercase(Locale.ROOT) ?: return
        if (scheme != "http" && scheme != "https") {
            return
        }

        val extensions = extensionsByProfile[profileId] ?: return
        injectMatchingScripts(
            webView = webView,
            extensions = extensions,
            url = url,
            runAt = "document_start",
            includeCss = true,
            includeJs = false,
            idleCallback = false,
        )
        injectMatchingScripts(
            webView = webView,
            extensions = extensions,
            url = url,
            runAt = "document_end",
            includeCss = true,
            includeJs = true,
            idleCallback = false,
        )
        injectMatchingScripts(
            webView = webView,
            extensions = extensions,
            url = url,
            runAt = "document_idle",
            includeCss = true,
            includeJs = true,
            idleCallback = true,
        )
    }

    private fun injectMatchingScripts(
        webView: WebView,
        extensions: List<ProfileExtensionConfig>,
        url: String,
        runAt: String,
        includeCss: Boolean,
        includeJs: Boolean = true,
        idleCallback: Boolean,
    ) {
        // Without the document-start bootstrap the page could intercept the
        // token, so content-script JS is not run at all.
        val canRunJs = includeJs && callers.isIsolationReady(webView)

        for (ext in extensions) {
            for (script in ext.contentScripts) {
                if (script.runAt != runAt) continue
                if (!matchesContentScript(script, url)) continue

                if (includeCss && script.cssFiles.isNotEmpty()) {
                    for (cssFile in script.cssFiles) {
                        val css = readExtensionFile(ext.id, ext.installPath, cssFile)
                            ?.let { ExtensionI18nSupport.localizeCss(it, ext.i18nJson) } ?: continue
                        val cssId = JSONObject.quote("${ext.id}:$cssFile")
                        val cssLiteral = JSONObject.quote(css)
                        val cssJs = """
                            (function () {
                              if (document.querySelector('style[data-rogue-ext-css=' + JSON.stringify($cssId) + ']')) return;
                              var parent = document.head || document.documentElement;
                              if (!parent) return;
                              var style = document.createElement('style');
                              style.setAttribute('data-rogue-ext-css', $cssId);
                              style.textContent = $cssLiteral;
                              parent.appendChild(style);
                            })();
                        """.trimIndent()
                        evaluateOnMain(webView, cssJs)
                    }
                }

                if (canRunJs && script.jsFiles.isNotEmpty()) {
                    val token = callers.contentScriptToken(webView, ext.id, url)
                    for (jsFile in script.jsFiles) {
                        val jsBody = readExtensionFile(ext.id, ext.installPath, jsFile) ?: continue
                        val wrapped = ContentScriptBootstrap.buildContentScriptJs(
                            token = token,
                            extensionId = ext.id.lowercase(Locale.ROOT),
                            manifestJson = ext.manifestJson,
                            scriptBody = jsBody,
                            idleCallback = idleCallback,
                            i18nJson = ext.i18nJson,
                        )
                        evaluateOnMain(webView, wrapped)
                    }
                }
            }
        }
    }

    private fun matchesContentScript(script: ContentScriptConfig, url: String): Boolean {
        val included = script.matches.any { ExtensionPatternMatcher.matchesPattern(it, url) }
        if (!included) return false
        val excluded = script.excludeMatches.any { ExtensionPatternMatcher.matchesPattern(it, url) }
        return !excluded
    }

    private fun readExtensionFile(
        extensionId: String,
        installPath: String,
        relativePath: String,
    ): String? {
        val cleanRel = relativePath.trim().replace('\\', '/').trimStart('/')
        if (cleanRel.isEmpty() ||
            cleanRel.contains('\u0000') ||
            cleanRel.split('/').any { it == ".." }
        ) {
            return null
        }

        val cacheKey = "${extensionId.lowercase(Locale.ROOT)}::$cleanRel"
        assetCache[cacheKey]?.let { return it }

        val target = resolveInsideInstallDir(installPath, cleanRel) ?: return null
        val content = target.readText(Charsets.UTF_8)
        assetCache[cacheKey] = content
        return content
    }

    private fun invalidateCacheForExtension(extensionId: String) {
        val prefix = "${extensionId.lowercase(Locale.ROOT)}::"
        for (key in assetCache.keys) {
            if (key.startsWith(prefix)) {
                assetCache.remove(key)
            }
        }
    }

    private fun evaluateOnMain(webView: WebView, script: String) {
        if (Looper.myLooper() == Looper.getMainLooper()) {
            webView.evaluateJavascript(script, null)
        } else {
            mainHandler.post { webView.evaluateJavascript(script, null) }
        }
    }

    companion object {
        /**
         * Resolves [relativePath] to an existing regular file under
         * [installPath], or null if it escapes the install directory (`..`,
         * absolute paths, NUL bytes, symlinks pointing outside).
         */
        internal fun resolveInsideInstallDir(installPath: String, relativePath: String): File? {
            val cleanRel = relativePath.trim().replace('\\', '/').trimStart('/')
            if (cleanRel.isEmpty() ||
                cleanRel.contains('\u0000') ||
                cleanRel.split('/').any { it == ".." }
            ) {
                return null
            }
            val rootCanonical = File(installPath).canonicalFile
            val target = File(rootCanonical, cleanRel).canonicalFile
            val rootPrefix = if (rootCanonical.path.endsWith(File.separator)) {
                rootCanonical.path
            } else {
                rootCanonical.path + File.separator
            }
            if (!target.path.startsWith(rootPrefix) || !target.exists() || !target.isFile) {
                return null
            }
            return target
        }

        internal fun serializeForJs(value: Any?): String {
            return when (value) {
                null -> "null"
                is String -> JSONObject.quote(value)
                is Char -> JSONObject.quote(value.toString())
                is Boolean, is Number -> value.toString()
                else -> JSONObject.wrap(value)?.toString() ?: "null"
            }
        }
    }
}

internal object ExtensionPatternMatcher {
    private val DEFAULT_PORTS = mapOf("http" to 80, "https" to 443, "ftp" to 21)

    fun escapeRegexChar(ch: Char): String {
        return when (ch) {
            '\\', '.', '+', '*', '?', '^', '$', '(', ')', '[', ']', '{', '}', '|' -> "\\$ch"
            else -> ch.toString()
        }
    }

    private fun normalizeHost(host: String): String {
        val lower = host.lowercase(Locale.ROOT)
        return if (lower.startsWith('[') && lower.endsWith(']') && lower.length > 2) {
            lower.substring(1, lower.length - 1)
        } else {
            lower
        }
    }

    /** The parts of a URL that match patterns look at, still percent-encoded. */
    data class UrlParts(
        val scheme: String,
        val host: String?,
        val path: String,
        val query: String?,
        /** The URL's port, or null if it has none (the scheme's default). */
        val port: Int? = null,
    )

    private val schemeRegex = Regex("^[A-Za-z][A-Za-z0-9+.-]*$")

    /**
     * Splits [url] without android.net.Uri, so matching runs on the JVM in unit
     * tests. Path and query stay percent-encoded, as in Chrome and the Dart
     * `MatchPattern`, so both sides agree on URLs like `/a%2Fb`.
     */
    fun splitUrl(url: String): UrlParts? {
        val trimmed = url.trim()
        val colon = trimmed.indexOf(':')
        if (colon <= 0) return null
        val scheme = trimmed.substring(0, colon)
        if (!schemeRegex.matches(scheme)) return null
        var rest = trimmed.substring(colon + 1)
        val hash = rest.indexOf('#')
        if (hash >= 0) rest = rest.substring(0, hash)

        var host: String? = null
        var port: Int? = null
        if (rest.startsWith("//")) {
            rest = rest.substring(2)
            // Chromium also ends the authority at a backslash, so in
            // "a.test<backslash>@b.test" the host is a.test, not b.test.
            val authorityEnd = rest.indexOfAny(charArrayOf('/', '?', '\\')).let {
                if (it < 0) rest.length else it
            }
            val authority = rest.substring(0, authorityEnd).substringAfterLast('@')
            rest = rest.substring(authorityEnd)
            val portSpec: String?
            if (authority.startsWith('[')) {
                val close = authority.indexOf(']')
                if (close < 0) return null
                host = authority.substring(0, close + 1)
                portSpec = authority.substring(close + 1).takeIf { it.startsWith(':') }?.substring(1)
            } else {
                host = authority.substringBefore(':')
                portSpec = if (authority.contains(':')) authority.substringAfter(':') else null
            }
            if (!portSpec.isNullOrEmpty()) {
                port = portSpec.toIntOrNull()?.takeIf { it in 0..65535 } ?: return null
            }
        }

        val q = rest.indexOf('?')
        val path = if (q >= 0) rest.substring(0, q) else rest
        val query = if (q >= 0) rest.substring(q + 1) else null
        return UrlParts(scheme.lowercase(Locale.ROOT), host, path, query, port)
    }

    fun matchesPattern(pattern: String, url: String): Boolean {
        val uri = splitUrl(url) ?: return false
        val scheme = uri.scheme
        if (scheme != "http" && scheme != "https" && scheme != "file" && scheme != "ftp") {
            return false
        }
        if (pattern == "<all_urls>") {
            return true
        }

        val schemeSep = pattern.indexOf("://")
        if (schemeSep <= 0) return false
        val pScheme = pattern.substring(0, schemeSep).lowercase(Locale.ROOT)
        if (pScheme == "*") {
            if (scheme != "http" && scheme != "https") return false
        } else if (pScheme != scheme) {
            return false
        }

        val remainder = pattern.substring(schemeSep + 3)
        val pathStart = remainder.indexOf('/')
        if (pathStart < 0) return false

        var pHostRaw = remainder.substring(0, pathStart).lowercase(Locale.ROOT)
        // Chrome allows host:port, where port is digits or "*" (any port).
        var pPort: Int? = null
        val portColon = pHostRaw.lastIndexOf(':')
        if (pScheme != "file" && portColon >= 0 && portColon > pHostRaw.lastIndexOf(']')) {
            val spec = pHostRaw.substring(portColon + 1)
            if (spec != "*") {
                if (spec.isEmpty() || spec.length > 5 || !spec.all { it in '0'..'9' }) return false
                pPort = spec.toInt().takeIf { it <= 65535 } ?: return false
            }
            pHostRaw = pHostRaw.substring(0, portColon)
        }
        val isBracketedIpv6 =
            pHostRaw.startsWith('[') && pHostRaw.endsWith(']') && pHostRaw.length > 2
        if (pScheme == "file") {
            if (pHostRaw.isNotEmpty()) return false
        } else {
            if (pHostRaw.isEmpty() ||
                pHostRaw == "[]" ||
                (pHostRaw.contains(':') && !isBracketedIpv6)
            ) {
                return false
            }
        }
        val pHost = normalizeHost(pHostRaw)
        val pPath = remainder.substring(pathStart)

        if (pScheme != "file") {
            val uHostRaw = uri.host ?: return false
            val uHost = normalizeHost(uHostRaw)
            if (uHost.isEmpty()) return false
            if (pHost != "*") {
                if (pHost.startsWith("*.")) {
                    val base = pHost.substring(2)
                    if (uHost != base && !uHost.endsWith(".$base")) return false
                } else if (uHost != pHost) {
                    return false
                }
            }
            if (pPort != null) {
                val uPort = uri.port ?: DEFAULT_PORTS[scheme]
                if (uPort != pPort) return false
            }
        }

        val uPath = uri.path.ifEmpty { "/" }
        val pathAndQuery = if (uri.query != null) "$uPath?${uri.query}" else uPath

        val sb = StringBuilder("^")
        for (ch in pPath) {
            if (ch == '*') {
                sb.append(".*")
            } else {
                sb.append(escapeRegexChar(ch))
            }
        }
        sb.append('$')
        return Regex(sb.toString()).matches(pathAndQuery)
    }
}

internal object ChromeShimSupport {
    fun buildChromeApiFactoryJs(): String = """
(function () {
  if (window.__rogueChromeFactoryReady && typeof window.__rogueCreateChromeApi === 'function') {
    return;
  }
  var pendingCalls = window.__roguePendingApiCalls || {};
  window.__roguePendingApiCalls = pendingCalls;
  var runtimeListeners = window.__rogueRuntimeListeners || {};
  window.__rogueRuntimeListeners = runtimeListeners;
  var storageChangeListeners = window.__rogueStorageChangeListeners || {};
  window.__rogueStorageChangeListeners = storageChangeListeners;
  var requestSeq = window.__rogueApiSeq || 0;

  function nextRequestId(extId) {
    requestSeq += 1;
    window.__rogueApiSeq = requestSeq;
    return 'rogue_ext_' + extId + '_' + Date.now() + '_' + requestSeq;
  }

  // Extension pages call native with the token embedded in their HTML; the
  // extension ID and page URL Dart sees come from that token, not from here.
  window.__rogueCallExtensionApi = function (token, extId, namespace, method, args) {
    return new Promise(function (resolve, reject) {
      var bridge = window.__rogueNative;
      if (!bridge || typeof bridge.postExtensionCall !== 'function') {
        reject(new Error('Extension messaging is not available'));
        return;
      }
      if (typeof token !== 'string' || token.length === 0) {
        reject(new Error('This page may not use extension APIs'));
        return;
      }
      var requestId = nextRequestId(extId);
      pendingCalls[requestId] = { resolve: resolve, reject: reject };
      try {
        bridge.postExtensionCall(token, requestId, String(namespace), String(method), JSON.stringify(args || {}));
      } catch (err) {
        delete pendingCalls[requestId];
        reject(err instanceof Error ? err : new Error(String(err)));
      }
    });
  };

  window.__rogueResolveExtensionCall = function (requestId, result, errorMessage) {
    var entry = pendingCalls[requestId];
    if (!entry) return;
    delete pendingCalls[requestId];
    if (errorMessage !== null && errorMessage !== undefined) {
      entry.reject(new Error(String(errorMessage)));
    } else {
      entry.resolve(result);
    }
  };

  window.__rogueDispatchRuntimeMessage = function (extId, message, sender) {
    var set = runtimeListeners[extId];
    if (!set || set.length === 0) return undefined;
    var responseValue;
    var resolved = false;
    var sendResponse = function (val) {
      if (!resolved) { resolved = true; responseValue = val; }
    };
    for (var i = 0; i < set.length; i++) {
      try { set[i](message, sender || { id: extId }, sendResponse); } catch (e) {}
    }
    return responseValue;
  };

  function emitStorageChanged(extId, areaName, changes) {
    var set = storageChangeListeners[extId];
    if (!set || set.length === 0) return;
    for (var i = 0; i < set.length; i++) {
      try { set[i](changes, areaName); } catch (e) {}
    }
  }

  function makeEventTarget(bucket, extId) {
    if (!bucket[extId]) bucket[extId] = [];
    return {
      addListener: function (fn) {
        if (typeof fn === 'function' && bucket[extId].indexOf(fn) === -1) bucket[extId].push(fn);
      },
      removeListener: function (fn) {
        var idx = bucket[extId].indexOf(fn);
        if (idx !== -1) bucket[extId].splice(idx, 1);
      },
      hasListener: function (fn) { return bucket[extId].indexOf(fn) !== -1; }
    };
  }

  function invokeWithCallbackOrPromise(promiseFactory, callback, runtimeObj) {
    var promise = promiseFactory();
    if (typeof callback === 'function') {
      promise.then(
        function (res) {
          runtimeObj.lastError = undefined;
          try { callback(res); } finally { runtimeObj.lastError = undefined; }
        },
        function (err) {
          runtimeObj.lastError = { message: err && err.message ? String(err.message) : String(err) };
          try { callback(undefined); } finally { runtimeObj.lastError = undefined; }
        }
      );
      return undefined;
    }
    return promise;
  }

  var i18nFactory = ${ExtensionI18nSupport.FACTORY_JS};
  window.__rogueCreateChromeApi = function (extId, manifestObj, token, i18nData) {
    var cleanExtId = String(extId);
    function callApi(namespace, method, args) {
      return window.__rogueCallExtensionApi(token, cleanExtId, namespace, method, args);
    }
    var manifestCopy = manifestObj || { manifest_version: 3, name: cleanExtId, version: '1.0.0' };
    var runtimeApi = {
      id: cleanExtId,
      lastError: undefined,
      getManifest: function () { return manifestCopy; },
      getURL: function (path) {
        return 'chrome-extension://' + cleanExtId + '/' + String(path || '').replace(/^\/+/, '');
      },
      sendMessage: function () {
        var argList = Array.prototype.slice.call(arguments);
        var callback;
        if (argList.length > 0 && typeof argList[argList.length - 1] === 'function') callback = argList.pop();
        var targetExtensionId = cleanExtId;
        var message;
        var options = {};
        if (argList.length >= 2 && typeof argList[0] === 'string') {
          targetExtensionId = argList[0];
          message = argList[1];
          if (argList.length >= 3 && typeof argList[2] === 'object' && argList[2] !== null) options = argList[2];
        } else if (argList.length >= 1) {
          message = argList[0];
          if (argList.length >= 2 && typeof argList[1] === 'object' && argList[1] !== null) options = argList[1];
        }
        return invokeWithCallbackOrPromise(function () {
          return callApi('runtime', 'sendMessage', {
            targetExtensionId: targetExtensionId,
            message: message === undefined ? null : message,
            options: options
          });
        }, callback, runtimeApi);
      },
      onMessage: makeEventTarget(runtimeListeners, cleanExtId)
    };

    function createStorageArea(areaName) {
      return {
        get: function (keys, callback) {
          var actualKeys = keys;
          var cb = callback;
          if (typeof keys === 'function') { cb = keys; actualKeys = null; }
          return invokeWithCallbackOrPromise(function () {
            return callApi('storage', 'get', {
              area: areaName,
              keys: actualKeys === undefined ? null : actualKeys
            });
          }, cb, runtimeApi);
        },
        set: function (items, callback) {
          var payload = items || {};
          return invokeWithCallbackOrPromise(function () {
            return callApi('storage', 'set', {
              area: areaName,
              items: payload
            }).then(function (res) {
              var changes = {};
              var keys = Object.keys(payload);
              for (var i = 0; i < keys.length; i++) changes[keys[i]] = { newValue: payload[keys[i]] };
              if (keys.length > 0) emitStorageChanged(cleanExtId, areaName, changes);
              return res;
            });
          }, callback, runtimeApi);
        },
        remove: function (keys, callback) {
          return invokeWithCallbackOrPromise(function () {
            return callApi('storage', 'remove', {
              area: areaName,
              keys: keys
            });
          }, callback, runtimeApi);
        },
        clear: function (callback) {
          return invokeWithCallbackOrPromise(function () {
            return callApi('storage', 'clear', {
              area: areaName
            });
          }, callback, runtimeApi);
        }
      };
    }

    var tabsApi = {
      query: function (queryInfo, callback) {
        var qi = queryInfo;
        var cb = callback;
        if (typeof queryInfo === 'function') { cb = queryInfo; qi = {}; }
        return invokeWithCallbackOrPromise(function () {
          return callApi('tabs', 'query', { queryInfo: qi || {} });
        }, cb, runtimeApi);
      },
      create: function (createProperties, callback) {
        return invokeWithCallbackOrPromise(function () {
          return callApi('tabs', 'create', { createProperties: createProperties || {} });
        }, callback, runtimeApi);
      },
      update: function () {
        var argList = Array.prototype.slice.call(arguments);
        var cb;
        if (argList.length > 0 && typeof argList[argList.length - 1] === 'function') cb = argList.pop();
        var tabId = null;
        var updateProperties = {};
        if (argList.length >= 2 && typeof argList[0] === 'number') {
          tabId = argList[0];
          updateProperties = argList[1] || {};
        } else if (argList.length >= 1) {
          updateProperties = argList[0] || {};
        }
        return invokeWithCallbackOrPromise(function () {
          return callApi('tabs', 'update', {
            tabId: tabId,
            updateProperties: updateProperties
          });
        }, cb, runtimeApi);
      },
      getCurrent: function (callback) {
        return invokeWithCallbackOrPromise(function () {
          return callApi('tabs', 'getCurrent', {});
        }, callback, runtimeApi);
      },
      sendMessage: function () {
        var argList = Array.prototype.slice.call(arguments);
        var cb;
        if (argList.length > 0 && typeof argList[argList.length - 1] === 'function') cb = argList.pop();
        var tabId = argList.length >= 1 ? argList[0] : null;
        var message = argList.length >= 2 ? argList[1] : null;
        var options = (argList.length >= 3 && typeof argList[2] === 'object' && argList[2] !== null) ? argList[2] : {};
        return invokeWithCallbackOrPromise(function () {
          return callApi('tabs', 'sendMessage', {
            tabId: tabId,
            message: message === undefined ? null : message,
            options: options
          });
        }, cb, runtimeApi);
      }
    };

    var i18nCore = i18nFactory(i18nData || {}, {
      hasOwn: Object.prototype.hasOwnProperty, keys: Object.keys, create: Object.create,
      apply: Reflect.apply, StringCtor: String, isArray: Array.isArray, TypeErrorCtor: TypeError
    });
    var i18nApi = {
      getMessage: function () { return i18nCore.getMessage.apply(null, arguments); },
      getUILanguage: function () { return i18nCore.getUILanguage(); },
      getAcceptLanguages: function (callback) {
        var langs = i18nCore.acceptLanguages();
        var out = [];
        for (var i = 0; i < langs.length; i++) out.push(langs.list[i]);
        return invokeWithCallbackOrPromise(function () { return Promise.resolve(out); }, callback, runtimeApi);
      },
      detectLanguage: function (text, callback) {
        return invokeWithCallbackOrPromise(function () {
          return Promise.resolve({ isReliable: false, languages: [] });
        }, callback, runtimeApi);
      }
    };

    return {
      i18n: i18nApi,
      runtime: runtimeApi,
      storage: {
        local: createStorageArea('local'),
        sync: createStorageArea('sync'),
        onChanged: makeEventTarget(storageChangeListeners, cleanExtId)
      },
      tabs: tabsApi
    };
  };
  window.__rogueChromeFactoryReady = true;
})();
""".trimIndent()

    /**
     * The `chrome` shim put into an extension page's HTML. [token] comes from
     * [ExtensionCallerRegistry.issuePageToken]; without one the page's API
     * calls are refused.
     */
    fun buildExtensionShimJs(
        extensionId: String,
        manifestJson: String,
        token: String?,
        i18nJson: String? = null,
    ): String {
        val factory = buildChromeApiFactoryJs()
        val idQuoted = JSONObject.quote(extensionId).replace("</", "<\\/")
        val manifestLiteral = manifestJson.trim().ifEmpty { "{}" }.replace("</", "<\\/")
        val tokenLiteral = token?.let { JSONObject.quote(it) } ?: "null"
        return """
$factory
(function () {
  var api = window.__rogueCreateChromeApi($idQuoted, $manifestLiteral, $tokenLiteral, ${ExtensionI18nSupport.literal(i18nJson)});
  window.chrome = api;
  window.__rogueChromeShimReady = true;
})();
""".trimIndent()
    }
}
