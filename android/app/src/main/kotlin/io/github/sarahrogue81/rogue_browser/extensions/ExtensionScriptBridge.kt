package io.github.sarahrogue81.rogue_browser.extensions

import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.webkit.JavascriptInterface
import android.webkit.WebView
import io.github.sarahrogue81.rogue_browser.contracts.PageLifecycleHook
import org.json.JSONObject
import java.io.File
import java.lang.ref.WeakReference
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
)

/**
 * Bridges WebView JS execution with MV3 content scripts, CSS injection,
 * `chrome.*` JS shims, CWS "Add to Chrome" interception, and `@JavascriptInterface`
 * message passing.
 */
class ExtensionScriptBridge : PageLifecycleHook {
    private val extensionsByProfile = ConcurrentHashMap<String, List<ProfileExtensionConfig>>()
    private val manifestsByExtension = ConcurrentHashMap<String, String>()
    private val assetCache = ConcurrentHashMap<String, String>()
    private val attachments = ConcurrentHashMap<Int, WebViewAttachment>()
    private val mainHandler = Handler(Looper.getMainLooper())

    @Volatile
    var customChromeApiFactoryJs: String? = null

    @Volatile
    var customCwsInterceptorJs: String? = null

    private data class WebViewAttachment(
        val webViewRef: WeakReference<WebView>,
        val profileIdProvider: () -> String,
        val eventEmitter: (Map<String, Any?>) -> Unit,
    )

    private inner class RogueExtensionJsInterface(
        private val attachmentKey: Int,
    ) {
        @JavascriptInterface
        fun postApiCall(
            requestId: String,
            extensionId: String,
            namespace: String,
            method: String,
            argsJson: String?,
        ) {
            val attachment = attachments[attachmentKey] ?: return
            mainHandler.post {
                // The caller names the extension itself, so report the page it
                // really came from; Dart rejects calls that page may not make.
                // WebView.getUrl() must be read on the UI thread.
                val pageUrl = try {
                    attachment.webViewRef.get()?.url
                } catch (_: Exception) {
                    null
                }
                attachment.eventEmitter(
                    mapOf(
                        "type" to "onExtensionApiCall",
                        "requestId" to requestId,
                        "extensionId" to extensionId,
                        "namespace" to namespace,
                        "method" to method,
                        "argsJson" to (argsJson ?: "{}"),
                        "pageUrl" to pageUrl,
                    ),
                )
            }
        }

        @JavascriptInterface
        fun requestCwsInstall(
            extensionId: String,
            crxUrl: String?,
            pageUrl: String?,
        ) {
            val attachment = attachments[attachmentKey] ?: return
            mainHandler.post {
                attachment.eventEmitter(
                    mapOf(
                        "type" to "onCwsInstallRequested",
                        "extensionId" to extensionId,
                        "crxUrl" to crxUrl,
                        "pageUrl" to pageUrl,
                    ),
                )
            }
        }
    }

    fun attachToWebView(
        webView: WebView,
        profileIdProvider: () -> String,
        eventEmitter: (Map<String, Any?>) -> Unit,
    ) {
        val key = System.identityHashCode(webView)
        attachments[key] = WebViewAttachment(
            webViewRef = WeakReference(webView),
            profileIdProvider = profileIdProvider,
            eventEmitter = eventEmitter,
        )
        webView.addJavascriptInterface(RogueExtensionJsInterface(key), JS_INTERFACE_NAME)
    }

    fun detachFromWebView(webView: WebView) {
        val key = System.identityHashCode(webView)
        attachments.remove(key)
        webView.removeJavascriptInterface(JS_INTERFACE_NAME)
    }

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

    fun dispatchExtensionResponse(
        webView: WebView,
        requestId: String,
        result: Any?,
        error: String?,
    ) {
        val resultJson = serializeForJs(result)
        val errorJson = if (error == null) "null" else JSONObject.quote(error)
        val js = "window.__rogueResolveExtensionCall && window.__rogueResolveExtensionCall(${JSONObject.quote(requestId)}, $resultJson, $errorJson);"
        evaluateOnMain(webView, js)
    }

    fun dispatchRuntimeMessage(
        webView: WebView,
        extensionId: String,
        message: Any?,
        senderJson: String? = null,
    ) {
        val msgJson = serializeForJs(message)
        val sender = senderJson ?: "{}"
        val js = "window.__rogueDispatchRuntimeMessage && window.__rogueDispatchRuntimeMessage(${JSONObject.quote(extensionId)}, $msgJson, $sender);"
        evaluateOnMain(webView, js)
    }

    override fun onPageStarted(webView: WebView, url: String, profileId: String) {
        val uri = try {
            Uri.parse(url)
        } catch (_: Exception) {
            return
        }
        val scheme = uri.scheme?.lowercase(Locale.ROOT) ?: return

        if (scheme == "chrome-extension") {
            val extId = uri.host?.lowercase(Locale.ROOT) ?: return
            val manifestJson = manifestsByExtension[extId] ?: return
            val shim = ChromeShimSupport.buildExtensionShimJs(
                extensionId = extId,
                manifestJson = manifestJson,
                factoryOverride = customChromeApiFactoryJs,
            )
            evaluateOnMain(
                webView,
                "if (!window.__rogueChromeShimReady) { $shim }",
            )
            return
        }

        if (scheme != "http" && scheme != "https") {
            return
        }

        if (isChromeWebStoreUrl(uri)) {
            val cwsJs = customCwsInterceptorJs ?: ChromeShimSupport.buildCwsInterceptorJs()
            evaluateOnMain(webView, cwsJs)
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

        if (isChromeWebStoreUrl(uri)) {
            val cwsJs = customCwsInterceptorJs ?: ChromeShimSupport.buildCwsInterceptorJs()
            evaluateOnMain(webView, cwsJs)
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
        val factoryJs = customChromeApiFactoryJs ?: ChromeShimSupport.buildChromeApiFactoryJs()
        var factoryInjected = false

        for (ext in extensions) {
            for (script in ext.contentScripts) {
                if (script.runAt != runAt) continue
                if (!matchesContentScript(script, url)) continue

                if (includeCss && script.cssFiles.isNotEmpty()) {
                    for (cssFile in script.cssFiles) {
                        val css = readExtensionFile(ext.id, ext.installPath, cssFile) ?: continue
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

                if (includeJs && script.jsFiles.isNotEmpty()) {
                    if (!factoryInjected) {
                        evaluateOnMain(webView, factoryJs)
                        factoryInjected = true
                    }
                    for (jsFile in script.jsFiles) {
                        val jsBody = readExtensionFile(ext.id, ext.installPath, jsFile) ?: continue
                        val wrapped = ChromeShimSupport.buildContentScriptWrapperJs(
                            extensionId = ext.id,
                            manifestJson = ext.manifestJson,
                            scriptBody = jsBody,
                            idleCallback = idleCallback,
                            factoryOverride = factoryJs,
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

    private fun isChromeWebStoreUrl(uri: Uri): Boolean {
        val host = uri.host?.lowercase(Locale.ROOT) ?: return false
        if (host == "chromewebstore.google.com") return true
        val path = uri.path?.lowercase(Locale.ROOT) ?: ""
        return host == "chrome.google.com" && path.startsWith("/webstore")
    }

    private fun evaluateOnMain(webView: WebView, script: String) {
        if (Looper.myLooper() == Looper.getMainLooper()) {
            webView.evaluateJavascript(script, null)
        } else {
            mainHandler.post { webView.evaluateJavascript(script, null) }
        }
    }

    companion object {
        const val JS_INTERFACE_NAME = "RogueExtensionBridge"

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
        if (rest.startsWith("//")) {
            rest = rest.substring(2)
            // Chromium also ends the authority at a backslash, so in
            // "a.test<backslash>@b.test" the host is a.test, not b.test.
            val authorityEnd = rest.indexOfAny(charArrayOf('/', '?', '\\')).let {
                if (it < 0) rest.length else it
            }
            val authority = rest.substring(0, authorityEnd).substringAfterLast('@')
            rest = rest.substring(authorityEnd)
            host = if (authority.startsWith('[')) {
                val close = authority.indexOf(']')
                if (close < 0) return null
                authority.substring(0, close + 1)
            } else {
                authority.substringBefore(':')
            }
        }

        val q = rest.indexOf('?')
        val path = if (q >= 0) rest.substring(0, q) else rest
        val query = if (q >= 0) rest.substring(q + 1) else null
        return UrlParts(scheme.lowercase(Locale.ROOT), host, path, query)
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

        val pHostRaw = remainder.substring(0, pathStart).lowercase(Locale.ROOT)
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

  function postToNativeBridge(requestId, extId, namespace, method, argsJson) {
    if (window.RogueExtensionBridge && typeof window.RogueExtensionBridge.postApiCall === 'function') {
      window.RogueExtensionBridge.postApiCall(requestId, extId, namespace, method, argsJson);
      return true;
    }
    if (window.__rogueNative && typeof window.__rogueNative.postExtensionMessage === 'function') {
      window.__rogueNative.postExtensionMessage(requestId, extId, namespace, method, argsJson);
      return true;
    }
    return false;
  }

  window.__rogueCallExtensionApi = function (extId, namespace, method, args) {
    return new Promise(function (resolve, reject) {
      var hasBridge = (window.RogueExtensionBridge && typeof window.RogueExtensionBridge.postApiCall === 'function') ||
        (window.__rogueNative && typeof window.__rogueNative.postExtensionMessage === 'function');
      if (!hasBridge) {
        reject(new Error('RogueExtensionBridge is not available'));
        return;
      }
      var requestId = nextRequestId(extId);
      pendingCalls[requestId] = { resolve: resolve, reject: reject };
      try {
        postToNativeBridge(requestId, String(extId), String(namespace), String(method), JSON.stringify(args || {}));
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

  window.__rogueCreateChromeApi = function (extId, manifestObj) {
    var cleanExtId = String(extId);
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
          return window.__rogueCallExtensionApi(cleanExtId, 'runtime', 'sendMessage', {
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
            return window.__rogueCallExtensionApi(cleanExtId, 'storage', 'get', {
              area: areaName,
              keys: actualKeys === undefined ? null : actualKeys
            });
          }, cb, runtimeApi);
        },
        set: function (items, callback) {
          var payload = items || {};
          return invokeWithCallbackOrPromise(function () {
            return window.__rogueCallExtensionApi(cleanExtId, 'storage', 'set', {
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
            return window.__rogueCallExtensionApi(cleanExtId, 'storage', 'remove', {
              area: areaName,
              keys: keys
            });
          }, callback, runtimeApi);
        },
        clear: function (callback) {
          return invokeWithCallbackOrPromise(function () {
            return window.__rogueCallExtensionApi(cleanExtId, 'storage', 'clear', {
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
          return window.__rogueCallExtensionApi(cleanExtId, 'tabs', 'query', { queryInfo: qi || {} });
        }, cb, runtimeApi);
      },
      create: function (createProperties, callback) {
        return invokeWithCallbackOrPromise(function () {
          return window.__rogueCallExtensionApi(cleanExtId, 'tabs', 'create', { createProperties: createProperties || {} });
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
          return window.__rogueCallExtensionApi(cleanExtId, 'tabs', 'update', {
            tabId: tabId,
            updateProperties: updateProperties
          });
        }, cb, runtimeApi);
      },
      getCurrent: function (callback) {
        return invokeWithCallbackOrPromise(function () {
          return window.__rogueCallExtensionApi(cleanExtId, 'tabs', 'getCurrent', {});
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
          return window.__rogueCallExtensionApi(cleanExtId, 'tabs', 'sendMessage', {
            tabId: tabId,
            message: message === undefined ? null : message,
            options: options
          });
        }, cb, runtimeApi);
      }
    };

    return {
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

    fun buildExtensionShimJs(
        extensionId: String,
        manifestJson: String,
        factoryOverride: String? = null,
    ): String {
        val factory = factoryOverride ?: buildChromeApiFactoryJs()
        val idQuoted = JSONObject.quote(extensionId).replace("</", "<\\/")
        val manifestLiteral = manifestJson.trim().ifEmpty { "{}" }.replace("</", "<\\/")
        return """
$factory
(function () {
  var api = window.__rogueCreateChromeApi($idQuoted, $manifestLiteral);
  window.chrome = api;
  window.__rogueChromeShimReady = true;
})();
""".trimIndent()
    }

    fun buildContentScriptWrapperJs(
        extensionId: String,
        manifestJson: String,
        scriptBody: String,
        idleCallback: Boolean,
        factoryOverride: String? = null,
    ): String {
        val factory = factoryOverride ?: buildChromeApiFactoryJs()
        val idQuoted = JSONObject.quote(extensionId).replace("</", "<\\/")
        val manifestLiteral = manifestJson.trim().ifEmpty { "{}" }.replace("</", "<\\/")
        val inner = """
(function () {
  var chromeApi = window.__rogueCreateChromeApi($idQuoted, $manifestLiteral);
  // Like Chrome, content scripts get no chrome.tabs.
  delete chromeApi.tabs;
  if (!window.chrome) { window.chrome = chromeApi; }
  (function (chrome) {
    try {
$scriptBody
    } catch (err) {
      if (typeof console !== 'undefined' && console.error) console.error('[RogueExt ' + $idQuoted + '] error:', err);
    }
  })(chromeApi);
})();
""".trimIndent()

        return if (idleCallback) {
            """
$factory
(window.requestIdleCallback || function (cb) { setTimeout(cb, 0); })(function () {
$inner
});
""".trimIndent()
        } else {
            """
$factory
$inner
""".trimIndent()
        }
    }

    fun buildCwsInterceptorJs(): String = """
(function () {
  if (window.__rogueCwsInterceptorInstalled) return;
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
    return 'https://clients2.google.com/service/update2/crx?response=redirect&prodversion=136.0.7103.0&acceptformat=crx2,crx3&x=id%3D' +
      encodeURIComponent(extId) + '%26installsource%3Dondemand%26uc';
  }
  function isAddToChromeControl(target) {
    var node = target;
    for (var depth = 0; node && depth < 6; depth++) {
      if (node.tagName === 'BUTTON' || (node.getAttribute && node.getAttribute('role') === 'button')) {
        var label = ((node.innerText || node.textContent || '') + ' ' + (node.getAttribute('aria-label') || '')).trim().toLowerCase();
        if (label.indexOf('add to chrome') !== -1 || label === 'install' || label.indexOf('add extension') !== -1) return node;
      }
      node = node.parentElement;
    }
    return null;
  }
  document.addEventListener('click', function (event) {
    var btn = isAddToChromeControl(event.target);
    if (!btn) return;
    var extId = extractExtensionId(btn);
    if (!extId) return;
    if (window.RogueExtensionBridge && typeof window.RogueExtensionBridge.requestCwsInstall === 'function') {
      event.preventDefault();
      event.stopPropagation();
      window.RogueExtensionBridge.requestCwsInstall(extId, buildCrxDownloadUrl(extId), window.location.href);
    } else if (window.__rogueNative && typeof window.__rogueNative.requestCwsInstall === 'function') {
      event.preventDefault();
      event.stopPropagation();
      window.__rogueNative.requestCwsInstall(extId, buildCrxDownloadUrl(extId), window.location.href);
    }
  }, true);
})();
""".trimIndent()
}
