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
    /** "ISOLATED" (as the extension's content script) or "MAIN" (as the page's own script). */
    val world: String = "ISOLATED",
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

/** Builds what chrome.scripting.executeScript runs in a page (see [ExtensionScriptBridge.buildInjection]). */
interface ExtensionScriptInjector {
    fun buildInjection(
        webView: WebView,
        profileId: String,
        extensionId: String,
        url: String,
        files: List<String>,
        funcSource: String?,
        argsJson: String,
        world: String,
        resultId: String,
    ): ExtensionScriptBridge.Injection

    fun buildCssInjection(
        profileId: String,
        extensionId: String,
        files: List<String>,
        css: String?,
        origin: String,
        remove: Boolean,
    ): ExtensionScriptBridge.Injection
}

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
) : PageLifecycleHook, ExtensionScriptInjector {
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
        // No document stands for a redirect in Chrome, so nothing runs there.
        if (RedirectStandIns.started(webView, url)) return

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
        if (RedirectStandIns.isShowing(webView, url)) return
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

                if (includeJs && script.world == "MAIN") {
                    // The page's own world: run as a script of the page,
                    // with no chrome and no token to protect.
                    for (jsFile in script.jsFiles) {
                        val jsBody = readExtensionFile(ext.id, ext.installPath, jsFile) ?: continue
                        evaluateOnMain(webView, "$jsBody\n;void 0;")
                    }
                    continue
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
                            scriptPath = jsFile,
                        )
                        evaluateOnMain(webView, wrapped)
                    }
                }
            }
        }
    }

    /** What chrome.scripting.executeScript runs in a page: the scripts in order, or why not. */
    sealed class Injection {
        /**
         * [scripts] to evaluate in order. In the isolated world the last one
         * reports its result through the page's channel under the result id;
         * in the main world the last one's value is the result.
         */
        data class Ready(val scripts: List<String>, val isolated: Boolean) : Injection()
        data class Refused(val error: String) : Injection()
    }

    /**
     * The scripts for an executeScript call of [extensionId] in [webView]
     * showing [url]: [files] of the extension, or [funcSource] applied to
     * [argsJson]. "ISOLATED" runs them as the extension's content scripts
     * (its chrome, its token); "MAIN" runs them in the page's own world.
     */
    override fun buildInjection(
        webView: WebView,
        profileId: String,
        extensionId: String,
        url: String,
        files: List<String>,
        funcSource: String?,
        argsJson: String,
        world: String,
        resultId: String,
    ): Injection {
        val ext = extensionsByProfile[profileId]?.firstOrNull { it.id.equals(extensionId, ignoreCase = true) }
            ?: return Injection.Refused("No extension with id: $extensionId.")
        val scheme = try { Uri.parse(url).scheme?.lowercase(Locale.ROOT) } catch (_: Exception) { null }
        if (scheme != "http" && scheme != "https") {
            return Injection.Refused("Cannot access contents of url \"$url\".")
        }
        val sources: List<Pair<String, String>> = if (funcSource != null) {
            listOf("" to "return ($funcSource).apply(this, $argsJson);")
        } else {
            files.map { file ->
                file to (readExtensionFile(ext.id, ext.installPath, file) ?: return Injection.Refused("Could not load file: '$file'."))
            }
        }
        if (sources.isEmpty()) return Injection.Refused("No script source given.")
        if (world == "MAIN") {
            val scripts = sources.mapIndexed { i, (_, body) ->
                val last = i == sources.lastIndex
                when {
                    funcSource != null -> "(function () { $body\n})();"
                    // A file's completion value is its result; only the last one's counts.
                    last -> body
                    else -> "$body\n;void 0;"
                }
            }
            return Injection.Ready(scripts, isolated = false)
        }
        // Without the document-start bootstrap the page could take the token.
        if (!callers.isIsolationReady(webView)) {
            return Injection.Refused("Cannot access contents of the page. Extension manifest must request permission to access the respective host.")
        }
        val token = callers.contentScriptToken(webView, ext.id, url)
        val scripts = sources.mapIndexed { i, (file, body) ->
            ContentScriptBootstrap.buildContentScriptJs(
                token = token,
                extensionId = ext.id.lowercase(Locale.ROOT),
                manifestJson = ext.manifestJson,
                scriptBody = body,
                idleCallback = false,
                i18nJson = ext.i18nJson,
                scriptPath = file,
                resultId = if (i == sources.lastIndex) resultId else null,
            )
        }
        return Injection.Ready(scripts, isolated = true)
    }

    /**
     * The script for chrome.scripting.insertCSS (or removeCSS, when
     * [remove]) of [extensionId]: [css], or its [files] localized as
     * Chrome does. Each insertion is a style element keyed by the
     * extension, the origin and the CSS, which removeCSS takes away.
     */
    override fun buildCssInjection(
        profileId: String,
        extensionId: String,
        files: List<String>,
        css: String?,
        origin: String,
        remove: Boolean,
    ): Injection {
        val ext = extensionsByProfile[profileId]?.firstOrNull { it.id.equals(extensionId, ignoreCase = true) }
            ?: return Injection.Refused("No extension with id: $extensionId.")
        val text = css ?: buildString {
            for (file in files) {
                val body = readExtensionFile(ext.id, ext.installPath, file)
                    ?: return Injection.Refused("Could not load file: '$file'.")
                append(ExtensionI18nSupport.localizeCss(body, ext.i18nJson)).append('\n')
            }
        }
        val digest = java.security.MessageDigest.getInstance("SHA-256")
            .digest("$origin\u0000${css != null}\u0000${css ?: files.joinToString("\u0000")}".toByteArray())
            .joinToString("") { "%02x".format(it) }
        val key = JSONObject.quote("${ext.id.lowercase(Locale.ROOT)}:$digest")
        val js = if (remove) {
            """
            (function () {
              var all = document.querySelectorAll('style[data-rogue-ext-inserted]');
              for (var i = 0; i < all.length; i++) {
                if (all[i].getAttribute('data-rogue-ext-inserted') === $key) { all[i].remove(); return; }
              }
            })();
            """.trimIndent()
        } else {
            """
            (function () {
              var style = document.createElement('style');
              style.setAttribute('data-rogue-ext-inserted', $key);
              style.textContent = ${JSONObject.quote(text)};
              var add = function () { (document.head || document.documentElement).appendChild(style); };
              if (document.documentElement) add();
              else document.addEventListener('readystatechange', add, { once: true });
            })();
            """.trimIndent()
        }
        // User CSS reaches into shadow trees, as Chrome's does (see UserStyleSheets).
        val script = if (origin == "USER") {
            UserStyleSheets.injectionJs("${ext.id.lowercase(Locale.ROOT)}:$digest", text, remove, js)
        } else {
            js
        }
        return Injection.Ready(listOf(script), isolated = false)
    }

    /** IDs of the extensions with content scripts (JS or CSS) for [url] in [profileId]. */
    fun contentScriptExtensionIds(profileId: String, url: String): List<String> {
        val extensions = extensionsByProfile[profileId] ?: return emptyList()
        return extensions.filter { ext ->
            ext.contentScripts.any { (it.jsFiles.isNotEmpty() || it.cssFiles.isNotEmpty()) && matchesContentScript(it, url) }
        }.map { it.id.lowercase(Locale.ROOT) }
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

  // Events fired by native (ExtensionBackgroundHost): runtime.onInstalled,
  // alarms.onAlarm, ... keyed by "namespace.event".
  var namedEvents = window.__rogueNamedEvents || {};
  window.__rogueNamedEvents = namedEvents;
  var ownExtId = null;
  function namedEvent(name) {
    var target = makeEventTarget(namedEvents, name);
    target.hasListeners = function () { return namedEvents[name].length > 0; };
    return target;
  }
  // storage.onChanged, from native for every change any context of the
  // extension made (this page's own writes included), as in Chrome.
  window.__rogueStorageChanged = function (extId, areaName, changes) {
    emitStorageChanged(extId, areaName, changes);
  };
  window.__rogueFireExtensionEvent = function (name, args) {
    var set = namedEvents[name];
    if (!set) return;
    var list = set.slice();
    for (var i = 0; i < list.length; i++) {
      try { list[i].apply(null, args || []); } catch (e) { console.error(e); }
    }
  };

  // A runtime message for this page's runtime.onMessage listeners, answered
  // as in Chrome: sendResponse, or a listener returning true (answer later)
  // or a Promise (its value is the answer); no listeners, no receiver.
  window.__rogueDeliverRuntimeMessage = function (replyId, message, sender) {
    var bridge = window.__rogueNative;
    function post(kind, payload) {
      try { bridge.postRuntimeReply(replyId, kind, payload); } catch (e) {}
    }
    var set = (runtimeListeners[ownExtId] || []).slice();
    if (set.length === 0) { post('noReceiver', null); return; }
    var done = false;
    var willReply = false;
    function respond(value) {
      if (done) return;
      done = true;
      var json;
      try { json = JSON.stringify(value === undefined ? null : value); } catch (e) { json = 'null'; }
      post('response', json === undefined ? 'null' : json);
    }
    function fail(err) {
      if (done) return;
      done = true;
      post('error', err instanceof Error ? String(err.message)
        : "A runtime.onMessage listener's promise rejected without an Error");
    }
    for (var i = 0; i < set.length; i++) {
      var result;
      try { result = set[i](message, sender, respond); } catch (e) { console.error(e); continue; }
      if (result === true) willReply = true;
      if (result instanceof Promise) { willReply = true; result.then(respond, fail); }
    }
    if (!done && !willReply) { done = true; post('noResponse', null); }
  };

  // Namespaces beyond runtime/storage/tabs/i18n, exposed only where Chrome
  // exposes them ("perm": a permission; "key": a manifest key; neither:
  // always). Methods go to native; ones the app does not implement yet
  // reject with a "not supported" error instead of being missing, so a
  // background script's top-level listener registration still works.
  var API_TABLE = {
    action: { key: 'action', methods: ['setIcon', 'setTitle', 'getTitle', 'setBadgeText', 'getBadgeText',
      'setBadgeBackgroundColor', 'getBadgeBackgroundColor', 'setBadgeTextColor', 'getBadgeTextColor',
      'setPopup', 'getPopup', 'enable', 'disable', 'isEnabled', 'getUserSettings', 'openPopup'],
      events: ['onClicked', 'onUserSettingsChanged'] },
    alarms: { perm: 'alarms', methods: ['create', 'get', 'getAll', 'clear', 'clearAll'], events: ['onAlarm'] },
    commands: { key: 'commands', methods: ['getAll'], events: ['onCommand'] },
    contextMenus: { perm: 'contextMenus', methods: ['create', 'update', 'remove', 'removeAll'], events: ['onClicked'] },
    cookies: { perm: 'cookies', methods: ['get', 'getAll', 'set', 'remove', 'getAllCookieStores'], events: ['onChanged'] },
    declarativeNetRequest: { perm: ['declarativeNetRequest', 'declarativeNetRequestWithHostAccess'],
      methods: ['updateDynamicRules', 'getDynamicRules', 'updateSessionRules', 'getSessionRules',
        'getEnabledRulesets', 'updateEnabledRulesets', 'getMatchedRules', 'isRegexSupported',
        'setExtensionActionOptions', 'getAvailableStaticRuleCount', 'updateStaticRules', 'getDisabledRuleIds',
        'testMatchOutcome'], events: ['onRuleMatchedDebug'] },
    extension: { methods: ['isAllowedIncognitoAccess', 'isAllowedFileSchemeAccess'], events: [] },
    identity: { perm: 'identity', methods: ['getAuthToken', 'launchWebAuthFlow', 'getProfileUserInfo',
      'removeCachedAuthToken', 'clearAllCachedAuthTokens'], events: ['onSignInChanged'] },
    idle: { perm: 'idle', methods: ['queryState', 'setDetectionInterval', 'getAutoLockDelay'], events: ['onStateChanged'] },
    management: { methods: ['getSelf', 'uninstallSelf', 'getPermissionWarningsByManifest'], events: [] },
    notifications: { perm: 'notifications', methods: ['create', 'update', 'clear', 'getAll', 'getPermissionLevel'],
      events: ['onClosed', 'onClicked', 'onButtonClicked', 'onPermissionLevelChanged'] },
    offscreen: { perm: 'offscreen', methods: ['createDocument', 'closeDocument', 'hasDocument'], events: [] },
    permissions: { methods: ['contains', 'getAll', 'request', 'remove'], events: ['onAdded', 'onRemoved'] },
    scripting: { perm: 'scripting', methods: ['executeScript', 'insertCSS', 'removeCSS', 'registerContentScripts',
      'getRegisteredContentScripts', 'unregisterContentScripts', 'updateContentScripts'], events: [] },
    sidePanel: { perm: 'sidePanel', methods: ['setOptions', 'getOptions', 'setPanelBehavior', 'getPanelBehavior', 'open'], events: [] },
    webNavigation: { perm: 'webNavigation', methods: ['getFrame', 'getAllFrames'],
      events: ['onBeforeNavigate', 'onCommitted', 'onDOMContentLoaded', 'onCompleted', 'onErrorOccurred',
        'onCreatedNavigationTarget', 'onReferenceFragmentUpdated', 'onTabReplaced', 'onHistoryStateUpdated'] },
    windows: { methods: ['get', 'getCurrent', 'getLastFocused', 'getAll', 'create', 'update', 'remove'],
      events: ['onCreated', 'onRemoved', 'onFocusChanged', 'onBoundsChanged'] }
  };
  function hasAny(list, wanted) {
    if (!Array.isArray(list)) return false;
    var w = Array.isArray(wanted) ? wanted : [wanted];
    for (var i = 0; i < w.length; i++) if (list.indexOf(w[i]) !== -1) return true;
    return false;
  }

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

  // chrome.webRequest: listeners are registered with Dart (with their
  // filter), which sends this page the events that match them in batches,
  // as [listenerId, details] pairs. Only watching: Chrome lets no MV3
  // extension without policy install block requests.
  var WEB_REQUEST_EVENTS = ['onBeforeRequest', 'onBeforeSendHeaders', 'onSendHeaders', 'onHeadersReceived',
    'onAuthRequired', 'onResponseStarted', 'onBeforeRedirect', 'onCompleted', 'onErrorOccurred'];
  var WEB_REQUEST_TYPES = ['main_frame', 'sub_frame', 'stylesheet', 'script', 'image', 'font', 'object',
    'xmlhttprequest', 'ping', 'csp_report', 'media', 'websocket', 'webbundle', 'other'];
  function makeWebRequestApi(callApi, generic) {
    var doc = Math.random().toString(36).slice(2) + Date.now().toString(36);
    var seq = 0;
    var byId = {};
    namedEvent('webRequest.__batch').addListener(function (batch) {
      for (var i = 0; i < (batch || []).length; i++) {
        var entry = byId[batch[i][0]];
        if (!entry) continue;
        try { entry.fn(batch[i][1]); } catch (e) { console.error(e); }
      }
    });
    function register(name, entry, filter, spec) {
      callApi('webRequest', 'addListener', { args: [doc, entry.id, name, filter, spec || []] })
        .then(undefined, function (e) { console.error(e && e.message ? e.message : String(e)); });
    }
    function makeEvent(name) {
      var list = [];
      function signature() {
        return 'Error in invocation of webRequest.' + name +
          '.addListener(function callback, webRequest.RequestFilter filter, optional array extraInfoSpec): ';
      }
      return {
        addListener: function (fn, filter, spec) {
          if (typeof fn !== 'function') throw new TypeError(signature() + "No matching signature.");
          if (!filter || typeof filter !== 'object') throw new TypeError(signature() + "No matching signature.");
          if (!Array.isArray(filter.urls)) {
            throw new TypeError(signature() + "Error at parameter 'filter': Missing required property 'urls'.");
          }
          if (filter.types !== undefined) {
            if (!Array.isArray(filter.types)) throw new TypeError(signature() + "Error at parameter 'filter': Error at property 'types': Invalid type: expected array.");
            for (var t = 0; t < filter.types.length; t++) {
              if (WEB_REQUEST_TYPES.indexOf(filter.types[t]) === -1) {
                throw new TypeError(signature() + "Error at parameter 'filter': Error at property 'types': Error at index " + t +
                  ': Value must be one of ' + WEB_REQUEST_TYPES.join(', ') + '.');
              }
            }
          }
          if (spec !== undefined && !Array.isArray(spec)) throw new TypeError(signature() + "No matching signature.");
          for (var k = 0; k < list.length; k++) if (list[k].fn === fn) return;
          var entry = { fn: fn, id: ++seq };
          list.push(entry);
          if ((spec || []).indexOf('blocking') !== -1 || (spec || []).indexOf('asyncBlocking') !== -1) {
            // Chrome: no webRequestBlocking (policy-installed only), no listener.
            console.error('You do not have permission to use blocking webRequest listeners. ' +
              'Be sure to declare the webRequestBlocking permission in your manifest. ' +
              'Note that webRequestBlocking is only allowed for extensions that are installed using ExtensionInstallForcelist.');
            return;
          }
          byId[entry.id] = entry;
          var copy = { urls: filter.urls.slice() };
          if (filter.types) copy.types = filter.types.slice();
          if (typeof filter.tabId === 'number') copy.tabId = filter.tabId;
          if (typeof filter.windowId === 'number') copy.windowId = filter.windowId;
          register(name, entry, copy, spec);
        },
        removeListener: function (fn) {
          for (var k = 0; k < list.length; k++) {
            if (list[k].fn !== fn) continue;
            var id = list[k].id;
            list.splice(k, 1);
            if (byId[id]) {
              delete byId[id];
              callApi('webRequest', 'removeListener', { args: [doc, id] }).then(undefined, function () {});
            }
            return;
          }
        },
        hasListener: function (fn) {
          for (var k = 0; k < list.length; k++) if (list[k].fn === fn) return true;
          return false;
        },
        hasListeners: function () { return list.length > 0; }
      };
    }
    var api = {
      MAX_HANDLER_BEHAVIOR_CHANGED_CALLS_PER_10_MINUTES: 20,
      handlerBehaviorChanged: generic('webRequest', 'handlerBehaviorChanged'),
      ResourceType: {},
      onActionIgnored: namedEvent('webRequest.onActionIgnored')
    };
    WEB_REQUEST_TYPES.forEach(function (t) { api.ResourceType[t.toUpperCase()] = t; });
    WEB_REQUEST_EVENTS.forEach(function (name) { api[name] = makeEvent(name); });
    return api;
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
    ownExtId = cleanExtId;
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
          var p = callApi('runtime', 'sendMessage', {
            targetExtensionId: targetExtensionId,
            message: message === undefined ? null : message,
            options: options
          });
          // Chrome: with no answer, a callback sees lastError; a promise
          // resolves to undefined.
          if (typeof callback === 'function') return p;
          return p.catch(function (e) {
            if (e && e.message === 'The message port closed before a response was received.') return undefined;
            throw e;
          });
        }, callback, runtimeApi);
      },
      onMessage: makeEventTarget(runtimeListeners, cleanExtId)
    };
    function generic(ns, method) {
      return function () {
        var args = Array.prototype.slice.call(arguments);
        var cb;
        if (args.length > 0 && typeof args[args.length - 1] === 'function') cb = args.pop();
        // Omitted optional arguments, as Chrome's bindings drop them.
        while (args.length > 0 && args[args.length - 1] === undefined) args.pop();
        return invokeWithCallbackOrPromise(function () {
          return callApi(ns, method, { args: args });
        }, cb, runtimeApi);
      };
    }
    ['setUninstallURL', 'reload', 'getPlatformInfo', 'openOptionsPage', 'requestUpdateCheck',
      'getContexts', 'sendNativeMessage'].forEach(function (m) {
      runtimeApi[m] = generic('runtime', m);
    });
    ['onInstalled', 'onStartup', 'onSuspend', 'onSuspendCanceled', 'onUpdateAvailable', 'onConnect',
      'onMessageExternal', 'onConnectExternal', 'onRestartRequired', 'onUserScriptMessage'].forEach(function (e) {
      runtimeApi[e] = namedEvent('runtime.' + e);
    });
    runtimeApi.reload = function () { callApi('runtime', 'reload', { args: [] }); };

    // Chrome's quotas, as constants on each area.
    var storageQuotas = {
      local: { QUOTA_BYTES: 10485760 },
      session: { QUOTA_BYTES: 10485760 },
      sync: {
        QUOTA_BYTES: 102400, QUOTA_BYTES_PER_ITEM: 8192, MAX_ITEMS: 512,
        MAX_WRITE_OPERATIONS_PER_HOUR: 1800, MAX_WRITE_OPERATIONS_PER_MINUTE: 120,
        MAX_SUSTAINED_WRITE_OPERATIONS_PER_MINUTE: 1000000
      }
    };
    function createStorageArea(areaName) {
      var area = createStorageAreaMethods(areaName);
      var quotas = storageQuotas[areaName];
      if (quotas) Object.keys(quotas).forEach(function (k) { area[k] = quotas[k]; });
      return area;
    }
    function createStorageAreaMethods(areaName) {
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
            // onChanged comes from native (__rogueStorageChanged).
            return callApi('storage', 'set', {
              area: areaName,
              items: payload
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

    var tabsApi0 = {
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

    var tabsApi = tabsApi0;
    ['get', 'remove', 'reload', 'duplicate', 'highlight', 'move', 'discard', 'goBack', 'goForward',
      'captureVisibleTab', 'detectLanguage', 'getZoom', 'setZoom', 'getZoomSettings', 'group', 'ungroup',
      'connect'].forEach(function (m) {
      tabsApi[m] = generic('tabs', m);
    });
    ['onCreated', 'onUpdated', 'onMoved', 'onActivated', 'onHighlighted', 'onDetached', 'onAttached',
      'onRemoved', 'onReplaced', 'onZoomChange'].forEach(function (e) {
      tabsApi[e] = namedEvent('tabs.' + e);
    });
    tabsApi.TAB_ID_NONE = -1;

    var api = {
      i18n: i18nApi,
      runtime: runtimeApi,
      storage: {
        local: createStorageArea('local'),
        sync: createStorageArea('sync'),
        session: createStorageArea('session'),
        managed: createStorageArea('managed'),
        onChanged: makeEventTarget(storageChangeListeners, cleanExtId)
      },
      tabs: tabsApi
    };
    var perms = manifestCopy && manifestCopy.permissions;
    Object.keys(API_TABLE).forEach(function (ns) {
      var spec = API_TABLE[ns];
      if (spec.perm && !hasAny(perms, spec.perm)) return;
      if (spec.key && !(manifestCopy && manifestCopy[spec.key])) return;
      var obj = {};
      spec.methods.forEach(function (m) { obj[m] = generic(ns, m); });
      spec.events.forEach(function (e) { obj[e] = namedEvent(ns + '.' + e); });
      api[ns] = obj;
    });
    if (api.extension) {
      api.extension.getURL = runtimeApi.getURL;
      api.extension.inIncognitoContext = false;
      api.extension.getViews = function () { return []; };
    }
    if (hasAny(perms, ['webRequest'])) api.webRequest = makeWebRequestApi(callApi, generic);
    if (api.action) {
      // As Chrome's set_icon.js: ImageData, or image files loaded and drawn,
      // become images keyed by width; here each is sent as a PNG data URL.
      var looksLikeImageData = function (v) {
        return v !== null && typeof v === 'object' && typeof v.width === 'number' &&
          typeof v.height === 'number' && v.data !== undefined && typeof v.data.length === 'number';
      };
      var drawToPng = function (source, isImageData) {
        var canvas = document.createElement('canvas');
        canvas.width = source.width;
        canvas.height = source.height;
        var ctx = canvas.getContext('2d');
        if (isImageData) {
          var img = source instanceof ImageData ? source
            : new ImageData(new Uint8ClampedArray(source.data), source.width, source.height);
          ctx.putImageData(img, 0, 0);
        } else {
          ctx.drawImage(source, 0, 0, source.width, source.height);
        }
        return canvas.toDataURL('image/png');
      };
      var checkImageData = function (v) {
        if (!looksLikeImageData(v) || v.width <= 0 || v.height <= 0 ||
            v.data.length !== v.width * v.height * 4) {
          throw new TypeError('Error in invocation of action.setIcon: invalid imageData.');
        }
      };
      var loadIconPath = function (path) {
        return fetch(path).then(function (response) {
          if (!response.ok) throw new Error('Response from fetching icon not ok.');
          return response.blob();
        }).then(function (blob) {
          return createImageBitmap(blob);
        }).then(function (bitmap) {
          return { size: bitmap.width, url: drawToPng(bitmap, false) };
        }).catch(function (e) {
          throw new Error("Failed to set icon '" + path + "': " + (e && e.message ? e.message : String(e)));
        });
      };
      api.action.setIcon = function (details, callback) {
        return invokeWithCallbackOrPromise(function () {
          return Promise.resolve().then(function () {
            if (details === null || typeof details !== 'object') {
              throw new TypeError('Error in invocation of action.setIcon.');
            }
            var out = {};
            if (details.tabId !== undefined) out.tabId = details.tabId;
            if ('imageData' in details) {
              var images = {};
              if (looksLikeImageData(details.imageData)) {
                checkImageData(details.imageData);
                images[String(details.imageData.width)] = drawToPng(details.imageData, true);
              } else if (details.imageData && typeof details.imageData === 'object' &&
                  Object.getOwnPropertyNames(details.imageData).length !== 0) {
                Object.keys(details.imageData).forEach(function (size) {
                  checkImageData(details.imageData[size]);
                  images[size] = drawToPng(details.imageData[size], true);
                });
              } else {
                checkImageData(false);
              }
              out.imageData = images;
              return out;
            }
            if ('path' in details) {
              if (typeof details.path === 'string') {
                return loadIconPath(details.path).then(function (img) {
                  out.imageData = {};
                  out.imageData[String(img.size)] = img.url;
                  return out;
                });
              }
              if (details.path && typeof details.path === 'object') {
                var sizes = Object.keys(details.path);
                if (sizes.length === 0) throw new Error('The path property must not be empty.');
                return Promise.all(sizes.map(function (size) {
                  return loadIconPath(details.path[size]).then(function (img) { return [size, img.url]; });
                })).then(function (pairs) {
                  out.imageData = {};
                  pairs.forEach(function (p) { out.imageData[p[0]] = p[1]; });
                  return out;
                });
              }
            }
            throw new Error('Either the path or imageData property must be specified.');
          }).then(function (normalized) {
            return callApi('action', 'setIcon', { args: [normalized] });
          });
        }, callback, runtimeApi);
      };
    }
    if (api.declarativeNetRequest) {
      var dnr = api.declarativeNetRequest;
      var dnrEnum = function (values) {
        var out = {};
        values.forEach(function (v) { out[v.replace(/([a-z])([A-Z])/g, '$1_$2').toUpperCase()] = v; });
        return out;
      };
      dnr.GUARANTEED_MINIMUM_STATIC_RULES = 30000;
      dnr.MAX_NUMBER_OF_DYNAMIC_AND_SESSION_RULES = 5000;
      dnr.MAX_NUMBER_OF_DYNAMIC_RULES = 30000;
      dnr.MAX_NUMBER_OF_UNSAFE_DYNAMIC_RULES = 5000;
      dnr.MAX_NUMBER_OF_SESSION_RULES = 5000;
      dnr.MAX_NUMBER_OF_UNSAFE_SESSION_RULES = 5000;
      dnr.GETMATCHEDRULES_QUOTA_INTERVAL = 10;
      dnr.MAX_GETMATCHEDRULES_CALLS_PER_INTERVAL = 20;
      dnr.MAX_NUMBER_OF_REGEX_RULES = 1000;
      dnr.MAX_NUMBER_OF_STATIC_RULESETS = 100;
      dnr.MAX_NUMBER_OF_ENABLED_STATIC_RULESETS = 50;
      dnr.DYNAMIC_RULESET_ID = '_dynamic';
      dnr.SESSION_RULESET_ID = '_session';
      dnr.ResourceType = dnrEnum(['main_frame', 'sub_frame', 'stylesheet', 'script', 'image', 'font', 'object',
        'xmlhttprequest', 'ping', 'csp_report', 'media', 'websocket', 'webtransport', 'webbundle', 'other']);
      dnr.RequestMethod = dnrEnum(['connect', 'delete', 'get', 'head', 'options', 'patch', 'post', 'put', 'other']);
      dnr.DomainType = dnrEnum(['firstParty', 'thirdParty']);
      dnr.HeaderOperation = dnrEnum(['append', 'set', 'remove']);
      dnr.RuleActionType = dnrEnum(['block', 'redirect', 'allow', 'upgradeScheme', 'modifyHeaders',
        'allowAllRequests']);
      dnr.UnsupportedRegexReason = dnrEnum(['syntaxError', 'memoryLimitExceeded']);
    }
    if (api.scripting) {
      // A function can't cross to native as JSON: Chrome sends its source
      // (and its arguments) to the page, so this does too.
      api.scripting.ExecutionWorld = { ISOLATED: 'ISOLATED', MAIN: 'MAIN' };
      api.scripting.StyleOrigin = { AUTHOR: 'AUTHOR', USER: 'USER' };
      var execute = api.scripting.executeScript;
      api.scripting.executeScript = function (injection, callback) {
        var copy = {};
        var src = injection || {};
        for (var k in src) if (Object.prototype.hasOwnProperty.call(src, k)) copy[k] = src[k];
        ['func', 'function'].forEach(function (key) {
          if (typeof copy[key] === 'function') copy[key] = Function.prototype.toString.call(copy[key]);
        });
        return execute(copy, typeof callback === 'function' ? callback : undefined);
      };
    }
    if (api.contextMenus) {
      // Chrome returns the item's ID synchronously.
      var menuSeq = 0;
      var createMenu = api.contextMenus.create;
      api.contextMenus.create = function (props, callback) {
        var p = props || {};
        var id = p.id !== undefined ? p.id : ++menuSeq;
        var copy = {};
        for (var k in p) if (Object.prototype.hasOwnProperty.call(p, k) && typeof p[k] !== 'function') copy[k] = p[k];
        copy.id = id;
        var r = createMenu(copy, typeof callback === 'function' ? callback : undefined);
        if (r && typeof r.catch === 'function') r.catch(function () {});
        return id;
      };
    }
    return api;
  };
  window.__rogueChromeFactoryReady = true;
})();
""".trimIndent()

    /**
     * The `chrome` shim put into an extension page's HTML. [token] comes from
     * [ExtensionCallerRegistry.issuePageToken]; without one the page's API
     * calls are refused.
     */
    /** The namespace an extension page reports its content size with (handled natively). */
    const val SIZE_NAMESPACE = "__size"

    fun buildExtensionShimJs(
        extensionId: String,
        manifestJson: String,
        token: String?,
        i18nJson: String? = null,
        inFrame: Boolean = false,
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
  // Chrome's extension pages are secure contexts; WebView doesn't know the
  // chrome-extension: scheme and treats them as insecure, so it leaves out
  // what only secure contexts get. crypto.randomUUID needs nothing more
  // than getRandomValues, so it is given here (a version 4 UUID).
  var cryptoObj = window.crypto;
  if (cryptoObj && typeof cryptoObj.randomUUID !== 'function' && typeof cryptoObj.getRandomValues === 'function') {
    cryptoObj.randomUUID = function randomUUID() {
      var b = cryptoObj.getRandomValues(new Uint8Array(16));
      b[6] = (b[6] & 0x0f) | 0x40;
      b[8] = (b[8] & 0x3f) | 0x80;
      var h = '';
      for (var i = 0; i < 16; i++) h += (b[i] < 16 ? '0' : '') + b[i].toString(16);
      return h.slice(0, 8) + '-' + h.slice(8, 12) + '-' + h.slice(12, 16) + '-' + h.slice(16, 20) + '-' + h.slice(20);
    };
  }
  // WebView's fetch rejects the chrome-extension: scheme ("URL scheme is
  // not supported"); Chrome serves an extension page its own files (and
  // other extensions' web_accessible_resources). Native reads them.
  var token = $tokenLiteral;
  // In a frame, native can't run script here, so this page collects its
  // answers itself while any call is waiting.
  if (${if (inFrame) "true" else "false"} && token) {
    var frameBridge = window.__rogueNative;
    var pendingApiCalls = window.__roguePendingApiCalls || {};
    var polling = false;
    var pollAnswers = function () {
      var raw = '[]';
      try { raw = frameBridge.pollExtensionFrame(token); } catch (e) {}
      var answers = [];
      try { answers = JSON.parse(raw || '[]'); } catch (e) {}
      for (var i = 0; i < answers.length; i++) {
        var a = answers[i];
        window.__rogueResolveExtensionCall(a.id, a.result, a.error === undefined ? null : a.error);
      }
    };
    var poll = function () {
      if (polling) return;
      polling = true;
      var tick = function () {
        pollAnswers();
        if (Object.keys(pendingApiCalls).length === 0) { polling = false; return; }
        setTimeout(tick, 16);
      };
      setTimeout(tick, 0);
    };
    var callNative = window.__rogueCallExtensionApi;
    window.__rogueCallExtensionApi = function () {
      var p = callNative.apply(this, arguments);
      poll();
      return p;
    };
  }
  var nativeFetch = window.fetch;
  if (token && typeof nativeFetch === 'function') {
    var RequestCtor = window.Request;
    var ResponseCtor = window.Response;
    window.fetch = function fetch(input, init) {
      var raw = typeof RequestCtor === 'function' && input instanceof RequestCtor ? input.url : String(input);
      var url = '';
      try { url = new URL(raw, document.baseURI).href; } catch (e) { url = ''; }
      if (url.slice(0, 19) !== 'chrome-extension://') return nativeFetch.apply(window, arguments);
      return window.__rogueCallExtensionApi(token, $idQuoted, '${ContentScriptBootstrap.RESOURCE_NAMESPACE}', 'get', { url: url }).then(function (r) {
        var bin = atob(r.body);
        var bytes = new Uint8Array(bin.length);
        for (var i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
        return new ResponseCtor(bytes, { status: 200, headers: { 'Content-Type': r.type } });
      }, function () {
        throw new TypeError('Failed to fetch');
      });
    };
  }
  // The size the page's content wants, as Chrome sizes a popup to it: its
  // max-content width (at most 800 CSS px), then its height at that width.
  // Reported whenever it changes; only a popup's host uses it.
  var bridge = window.__rogueNative;
  if (token && window.top === window && bridge && typeof bridge.postExtensionCall === 'function' &&
      location.pathname !== '/${ExtensionBackgroundSupport.PAGE_PATH}') {
    var last = '';
    var scheduled = false;
    var measure = function () {
      scheduled = false;
      var de = document.documentElement;
      if (!de || !document.body) return;
      var style = de.style;
      var saved = [style.getPropertyValue('width'), style.getPropertyPriority('width'),
        style.getPropertyValue('height'), style.getPropertyPriority('height')];
      style.setProperty('width', 'max-content', 'important');
      style.setProperty('height', 'auto', 'important');
      var width = Math.min(800, Math.ceil(de.getBoundingClientRect().width));
      style.setProperty('width', width + 'px', 'important');
      style.setProperty('height', 'max-content', 'important');
      var height = Math.ceil(Math.max(de.getBoundingClientRect().height, document.body.scrollHeight));
      if (saved[0]) style.setProperty('width', saved[0], saved[1]); else style.removeProperty('width');
      if (saved[2]) style.setProperty('height', saved[2], saved[3]); else style.removeProperty('height');
      var size = width + 'x' + height;
      if (size === last || !(width > 0) || !(height > 0)) return;
      last = size;
      try {
        bridge.postExtensionCall(token, 'size', '$SIZE_NAMESPACE', 'set', JSON.stringify({ width: width, height: height }));
      } catch (e) {}
    };
    var schedule = function () {
      if (scheduled) return;
      scheduled = true;
      requestAnimationFrame(measure);
    };
    var watch = function () {
      schedule();
      if (typeof ResizeObserver === 'function') new ResizeObserver(schedule).observe(document.body);
      new MutationObserver(schedule).observe(document.documentElement,
        { subtree: true, childList: true, attributes: true, characterData: true });
      window.addEventListener('load', schedule);
      if (document.fonts && document.fonts.ready) document.fonts.ready.then(schedule);
    };
    if (document.body) watch(); else document.addEventListener('DOMContentLoaded', watch);
  }
})();
""".trimIndent()
    }
}
