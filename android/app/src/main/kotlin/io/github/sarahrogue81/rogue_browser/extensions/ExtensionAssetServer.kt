package io.github.sarahrogue81.rogue_browser.extensions

import android.net.Uri
import android.webkit.MimeTypeMap
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import io.github.sarahrogue81.rogue_browser.contracts.WebRequestHook
import java.io.ByteArrayInputStream
import java.io.File
import java.io.FileInputStream
import java.util.Locale
import java.util.concurrent.ConcurrentHashMap

data class WebAccessibleRule(
    val resources: List<String>,
    val matches: List<String> = emptyList(),
    val extensionIds: List<String> = emptyList(),
    val useDynamicUrl: Boolean = false,
)

data class ExtensionAssetEntry(
    val extensionId: String,
    val canonicalRoot: File,
    val webAccessibleRules: List<WebAccessibleRule> = emptyList(),
    val manifestJson: String? = null,
    /** Resolved `chrome.i18n` data from Dart (see [ExtensionI18nSupport]). */
    val i18nJson: String? = null,
)

/**
 * Serves `chrome-extension://<id>/<path>` assets directly from unpacked local extension
 * directories, enforcing canonical path traversal checks, `web_accessible_resources`,
 * and synchronous `<head>` `chrome.*` shim injection on HTML pages.
 */
class ExtensionAssetServer internal constructor(
    private val callers: ExtensionCallerRegistry,
) : WebRequestHook {
    constructor() : this(ExtensionCallerRegistry.shared)

    private val extensions = ConcurrentHashMap<String, ExtensionAssetEntry>()

    internal val navigationGuard = ExtensionNavigationGuard()

    /** The app is about to load [url] in [webView] (user, popup, or chrome.tabs). */
    override fun onAppNavigation(webView: WebView, url: String) {
        navigationGuard.allowAppNavigation(webView, url)
    }

    fun registerExtension(
        extensionId: String,
        installPath: String,
        webAccessibleResources: List<WebAccessibleRule> = emptyList(),
        manifestJson: String? = null,
        i18nJson: String? = null,
    ) {
        val cleanId = extensionId.lowercase(Locale.ROOT)
        val canonicalRoot = File(installPath).canonicalFile
        val existing = extensions[cleanId]
        extensions[cleanId] = ExtensionAssetEntry(
            extensionId = cleanId,
            canonicalRoot = canonicalRoot,
            webAccessibleRules = webAccessibleResources,
            manifestJson = manifestJson ?: existing?.manifestJson,
            i18nJson = i18nJson ?: existing?.i18nJson,
        )
    }

    fun setManifestJson(extensionId: String, manifestJson: String?) {
        val cleanId = extensionId.lowercase(Locale.ROOT)
        val existing = extensions[cleanId] ?: return
        extensions[cleanId] = existing.copy(manifestJson = manifestJson)
    }

    fun unregisterExtension(extensionId: String) {
        extensions.remove(extensionId.lowercase(Locale.ROOT))
    }

    fun clear() {
        extensions.clear()
    }

    override fun intercept(
        webView: WebView,
        request: WebResourceRequest,
        profileId: String,
    ): WebResourceResponse? {
        val uri = request.url ?: return null
        if (!uri.scheme.equals("chrome-extension", ignoreCase = true)) {
            if (request.isForMainFrame) navigationGuard.noteWebMainFrame(webView)
            return null
        }

        val headers = request.requestHeaders
        val initiatorUrl = DnrRequestInterceptor.initiatorFromHeaders(headers)

        return serveExtensionUrl(
            url = uri.toString(),
            isInternalRedirect = false,
            initiatorUrl = initiatorUrl,
            isMainFrame = request.isForMainFrame,
            viewKey = webView,
            fetchDest = DnrRequestInterceptor.fetchDestFromHeaders(headers),
            accept = headers?.entries?.firstOrNull { it.key.equals("Accept", ignoreCase = true) }?.value,
        )
    }

    /**
     * @param fetchDest the request's `Sec-Fetch-Dest` (which pages cannot
     *   forge), used to decide whether an HTML page is being loaded as a
     *   document and so gets an API token.
     */
    fun serveExtensionUrl(
        url: String,
        isInternalRedirect: Boolean = false,
        initiatorUrl: String? = null,
        isMainFrame: Boolean = true,
        viewKey: Any? = null,
        fetchDest: String? = null,
        accept: String? = null,
    ): WebResourceResponse? {
        val uri = try {
            Uri.parse(url)
        } catch (_: Exception) {
            return notFoundResponse()
        }
        if (!uri.scheme.equals("chrome-extension", ignoreCase = true)) {
            return null
        }

        val extensionId = uri.host?.lowercase(Locale.ROOT) ?: return notFoundResponse()
        val entry = extensions[extensionId] ?: return notFoundResponse()

        val rawPath = uri.path ?: ""
        val relativePath = rawPath.trimStart('/')
        if (relativePath.isEmpty() ||
            relativePath.contains('\u0000') ||
            relativePath.contains('\\') ||
            relativePath.split('/').any { it == ".." }
        ) {
            return forbiddenResponse()
        }

        val target = try {
            File(entry.canonicalRoot, relativePath).canonicalFile
        } catch (_: Exception) {
            return forbiddenResponse()
        }

        val rootPath = entry.canonicalRoot.path
        val rootPrefix = if (rootPath.endsWith(File.separator)) {
            rootPath
        } else {
            rootPath + File.separator
        }
        if (!target.path.startsWith(rootPrefix)) {
            return forbiddenResponse()
        }

        if (!isAuthorized(entry, relativePath, url, isInternalRedirect, initiatorUrl, isMainFrame, viewKey)) {
            return forbiddenResponse()
        }
        if (isMainFrame && viewKey != null) {
            navigationGuard.recordMainFrame(viewKey, url, entry.extensionId)
        }

        // The page a background service worker runs in (see
        // ExtensionBackgroundHost); generated, and only as a top-level page.
        val generatedHtml = if (relativePath == ExtensionBackgroundSupport.PAGE_PATH) {
            // As in Chrome, MV3 has no background page a tab could open.
            if (!isMainFrame || !ExtensionBackgroundSupport.isHostView(viewKey)) return notFoundResponse()
            ExtensionBackgroundSupport.pageHtml(entry.manifestJson) ?: return notFoundResponse()
        } else {
            null
        }

        if (generatedHtml == null && (!target.exists() || !target.isFile)) {
            return notFoundResponse()
        }

        val mimeType = detectMimeType(relativePath)
        val headers = mapOf(
            "Access-Control-Allow-Origin" to "*",
            "Cache-Control" to "no-store",
        )

        // Only a page gets the chrome API: HTML fetched as data (a web
        // page or content script fetch()ing a web-accessible template) is
        // served as it is, as in Chrome.
        val isDocument = generatedHtml != null || isFrameLoad(isMainFrame, fetchDest, accept) ||
            isDocumentLoad(isMainFrame, fetchDest, initiatorUrl, entry.extensionId)
        if (mimeType == "text/html" && entry.manifestJson != null && isDocument) {
            val html = generatedHtml ?: target.readText(Charsets.UTF_8)
            // Only a document gets a token: a web page that fetch()es a
            // web-accessible HTML file must not read one out of it. A frame's
            // document is served without CORS, so a page that fetch()es it
            // anyway gets a response it can't read.
            if (!isMainFrame && viewKey != null) navigationGuard.noteExtensionFrame(viewKey, entry.extensionId)
            val token = if (viewKey != null) {
                callers.issuePageToken(viewKey, entry.extensionId, url, inFrame = !isMainFrame)
            } else {
                null
            }
            val shimJs = ChromeShimSupport.buildExtensionShimJs(
                extensionId = entry.extensionId,
                manifestJson = entry.manifestJson,
                token = token,
                i18nJson = entry.i18nJson,
                inFrame = !isMainFrame,
            )
            val injectedHtml = injectHeadShim(html, shimJs)
            val bytes = injectedHtml.toByteArray(Charsets.UTF_8)
            return WebResourceResponse(
                "text/html",
                "utf-8",
                200,
                "OK",
                if (isMainFrame) headers else mapOf("Cache-Control" to "no-store"),
                ByteArrayInputStream(bytes),
            )
        }

        // Chrome replaces __MSG_name__ in the CSS an extension serves.
        if (mimeType == "text/css") {
            val css = ExtensionI18nSupport.localizeCss(target.readText(Charsets.UTF_8), entry.i18nJson)
            return WebResourceResponse(
                mimeType,
                "utf-8",
                200,
                "OK",
                headers,
                ByteArrayInputStream(css.toByteArray(Charsets.UTF_8)),
            )
        }

        val encoding = if (isTextMimeType(mimeType)) "utf-8" else null
        return WebResourceResponse(
            mimeType,
            encoding,
            200,
            "OK",
            headers,
            FileInputStream(target),
        )
    }

    /**
     * The source of a module a content script on [pageUrl] imports, as
     * Chrome allows it: only a `web_accessible_resources` file for that
     * page (or for every site). Null if refused or missing.
     */
    internal fun contentScriptModuleFile(extensionId: String, relativePath: String, pageUrl: String): File? {
        val entry = extensions[extensionId.lowercase(Locale.ROOT)] ?: return null
        val rel = relativePath.trimStart('/')
        if (rel.isEmpty() || rel.contains('\u0000') || rel.contains('\\') ||
            rel.split('/').any { it == ".." }
        ) {
            return null
        }
        val url = "chrome-extension://${entry.extensionId}/$rel"
        if (!isAuthorized(entry, rel, url, false, pageUrl, false, null)) return null
        return ExtensionScriptBridge.resolveInsideInstallDir(entry.canonicalRoot.path, rel)
    }

    /**
     * Whether a request for [relativePath] of [entry] may be served.
     *
     * Allowed: DNR redirects declared by the extension; requests made by the
     * extension's own pages; top-level pages the app opened or that were
     * already allowed in this WebView (see [ExtensionNavigationGuard]);
     * requests with no Origin/Referer while the extension's own page is the
     * top-level document; and `web_accessible_resources` for the initiating
     * site or extension. A request with no initiator from any other context is
     * treated as coming from an unknown web page (a page can strip its
     * Referer), so it only gets resources accessible to every site.
     */
    internal fun isAuthorized(
        entry: ExtensionAssetEntry,
        relativePath: String,
        requestUrl: String,
        isInternalRedirect: Boolean,
        initiatorUrl: String?,
        isMainFrame: Boolean,
        viewKey: Any?,
    ): Boolean {
        if (isInternalRedirect) {
            return true
        }

        val initiator = initiatorUrl?.takeIf { it.isNotBlank() }
            ?.let { ExtensionPatternMatcher.splitUrl(it) }
        val initiatorExtId = initiator
            ?.takeIf { it.scheme == "chrome-extension" }
            ?.host?.lowercase(Locale.ROOT)
        if (initiatorExtId == entry.extensionId) {
            return true
        }

        if (viewKey != null) {
            if (isMainFrame && navigationGuard.isAllowedMainFrame(viewKey, requestUrl)) {
                return true
            }
            // The extension's own page, which may not name itself: its
            // origin is opaque in WebView, so a CORS request (a module
            // script, import(), fetch) carries "Origin: chrome-extension://"
            // or "null" (see initiatorFromHeaders) and a Referer, if any,
            // that may not be a URL. Only a web page or another extension's
            // page (in a frame) that names itself is refused.
            val ownPage = navigationGuard.mainFrameExtensionId(viewKey) == entry.extensionId ||
                ExtensionBackgroundSupport.hostExtensionOf(viewKey) == entry.extensionId
            if (ownPage &&
                (initiator == null || !isWebOrOtherExtension(initiator.scheme))
            ) {
                return true
            }
            // The extension's page in a frame of this view (such as uBlock
            // Origin Lite's element picker on a web page) loading its own
            // files: WebView names no initiator for them, as for its own
            // top-level page. A web page's requests usually carry a Referer.
            if (initiator == null && navigationGuard.hasExtensionFrame(viewKey, entry.extensionId)) {
                return true
            }
        }

        for (rule in entry.webAccessibleRules) {
            val resourceMatches = rule.resources.any { glob ->
                matchesGlob(glob.trimStart('/'), relativePath)
            }
            if (!resourceMatches) continue

            if (initiator != null && initiatorExtId == null) {
                if (rule.matches.any { ExtensionPatternMatcher.matchesPattern(it, initiatorUrl!!) }) {
                    return true
                }
            }
            if (initiator == null && rule.matches.any { it in ALL_SITES_PATTERNS }) {
                return true
            }
            if (initiatorExtId != null && rule.extensionIds.isNotEmpty()) {
                if (rule.extensionIds.contains("*") ||
                    rule.extensionIds.any { it.equals(initiatorExtId, ignoreCase = true) }
                ) {
                    return true
                }
            }
        }
        return false
    }

    /** A scheme web content or another extension's page would have. */
    private fun isWebOrOtherExtension(scheme: String?): Boolean =
        when (scheme?.lowercase(Locale.ROOT)) {
            "http", "https", "ws", "wss", "chrome-extension" -> true
            else -> false
        }

    private fun injectHeadShim(html: String, shimJs: String): String {
        val safeJs = shimJs.replace(Regex("</script", RegexOption.IGNORE_CASE), "<\\/script")
        val scriptTag = "<script data-rogue-chrome-shim=\"1\">$safeJs</script>"
        val headRegex = Regex("<head(?:\\s[^>]*)?>", RegexOption.IGNORE_CASE)
        val headMatch = headRegex.find(html)
        if (headMatch != null) {
            val idx = headMatch.range.last + 1
            return html.substring(0, idx) + scriptTag + html.substring(idx)
        }
        val scriptRegex = Regex("<script\\b", RegexOption.IGNORE_CASE)
        val scriptMatch = scriptRegex.find(html)
        if (scriptMatch != null) {
            val idx = scriptMatch.range.first
            return html.substring(0, idx) + scriptTag + html.substring(idx)
        }
        val htmlRegex = Regex("<html(?:\\s[^>]*)?>", RegexOption.IGNORE_CASE)
        val htmlMatch = htmlRegex.find(html)
        if (htmlMatch != null) {
            val idx = htmlMatch.range.last + 1
            return html.substring(0, idx) + scriptTag + html.substring(idx)
        }
        return scriptTag + html
    }

    private fun matchesGlob(glob: String, value: String): Boolean {
        val sb = StringBuilder("^")
        for (ch in glob) {
            when (ch) {
                '*' -> sb.append(".*")
                '?' -> sb.append('.')
                else -> sb.append(ExtensionPatternMatcher.escapeRegexChar(ch))
            }
        }
        sb.append('$')
        return Regex(sb.toString()).matches(value)
    }

    /** The Content-Type the asset server serves [path] with. */
    internal fun mimeTypeOf(path: String): String = detectMimeType(path)

    private fun detectMimeType(path: String): String {
        val ext = path.substringAfterLast('.', "").lowercase(Locale.ROOT)
        return when (ext) {
            "html", "htm" -> "text/html"
            "js", "mjs" -> "application/javascript"
            "css" -> "text/css"
            "json" -> "application/json"
            "png" -> "image/png"
            "jpg", "jpeg" -> "image/jpeg"
            "gif" -> "image/gif"
            "svg" -> "image/svg+xml"
            "webp" -> "image/webp"
            "ico" -> "image/x-icon"
            "woff" -> "font/woff"
            "woff2" -> "font/woff2"
            "ttf" -> "font/ttf"
            "otf" -> "font/otf"
            "wasm" -> "application/wasm"
            "txt", "md" -> "text/plain"
            else -> MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext)
                ?: "application/octet-stream"
        }
    }

    private fun isTextMimeType(mimeType: String): Boolean {
        return mimeType.startsWith("text/") ||
            mimeType == "application/javascript" ||
            mimeType == "application/json" ||
            mimeType == "image/svg+xml"
    }

    private fun notFoundResponse(): WebResourceResponse {
        return WebResourceResponse(
            "text/plain",
            "utf-8",
            404,
            "Not Found",
            mapOf("Cache-Control" to "no-store"),
            ByteArrayInputStream(ByteArray(0)),
        )
    }

    private fun forbiddenResponse(): WebResourceResponse {
        return WebResourceResponse(
            "text/plain",
            "utf-8",
            403,
            "Forbidden",
            mapOf("Cache-Control" to "no-store"),
            ByteArrayInputStream(ByteArray(0)),
        )
    }

    internal companion object {
        /** web_accessible_resources match patterns that cover every site. */
        private val ALL_SITES_PATTERNS = setOf("<all_urls>", "*://*/*")

        /**
         * Whether an extension page is being loaded into a frame (of a web
         * page, such as uBlock Origin Lite's element picker, or of another
         * page). WebView gives a frame's request no `Sec-Fetch-Dest`,
         * `Origin` or `Referer`; it shows by asking for HTML, which a page's
         * fetch() may also claim, so such documents are served without
         * CORS (see the caller): the page can't read them.
         */
        fun isFrameLoad(
            isMainFrame: Boolean,
            fetchDest: String?,
            accept: String?,
        ): Boolean {
            if (isMainFrame) return false
            return when (fetchDest?.trim()?.lowercase(Locale.ROOT)) {
                "iframe", "frame" -> true
                null, "" -> accept?.trim()?.lowercase(Locale.ROOT)?.startsWith("text/html") == true
                else -> false
            }
        }

        /**
         * Whether a request for an extension HTML page loads it as a document
         * (top-level or frame), as opposed to `fetch()`/XHR reading its text.
         * Without `Sec-Fetch-Dest`, only the extension's own pages qualify.
         */
        fun isDocumentLoad(
            isMainFrame: Boolean,
            fetchDest: String?,
            initiatorUrl: String?,
            extensionId: String,
        ): Boolean {
            if (isMainFrame) return true
            when (fetchDest?.trim()?.lowercase(Locale.ROOT)) {
                "iframe", "frame", "document" -> return true
                null, "" -> Unit
                else -> return false
            }
            val initiator = initiatorUrl?.let { ExtensionPatternMatcher.splitUrl(it) } ?: return false
            return initiator.scheme == "chrome-extension" &&
                initiator.host?.lowercase(Locale.ROOT) == extensionId.lowercase(Locale.ROOT)
        }
    }
}
