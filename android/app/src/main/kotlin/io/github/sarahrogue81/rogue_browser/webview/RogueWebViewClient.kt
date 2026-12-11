package io.github.sarahrogue81.rogue_browser.webview

import android.content.Intent
import android.graphics.Bitmap
import android.net.Uri
import android.webkit.HttpAuthHandler
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import io.github.sarahrogue81.rogue_browser.contracts.PageLifecycleHook
import io.github.sarahrogue81.rogue_browser.contracts.WebRequestHook
import io.github.sarahrogue81.rogue_browser.extensions.WebRequestObserver
import java.util.regex.Pattern

class RogueWebViewClient(
    private val profileIdProvider: () -> String,
    private val webRequestHookProvider: () -> WebRequestHook?,
    private val pageLifecycleHookProvider: () -> PageLifecycleHook?,
    private val emitEvent: (Map<String, Any?>) -> Unit,
    /** WebView's HTTP authentication challenges: (handler, host, realm, origin if known). */
    private val onHttpAuthRequest: ((HttpAuthHandler, String, String, String?) -> Unit)? = null,
) : WebViewClient() {

    /**
     * The origin last requested for each host: WebView names only the host
     * when it asks for credentials, and Chrome's dialog shows the origin.
     */
    private val originByHost = java.util.concurrent.ConcurrentHashMap<String, String>()

    override fun shouldInterceptRequest(
        view: WebView,
        request: WebResourceRequest,
    ): WebResourceResponse? {
        request.url?.let { u ->
            val host = u.host
            if (host != null && (u.scheme == "http" || u.scheme == "https")) {
                if (originByHost.size > 500) originByHost.clear()
                originByHost[host.lowercase()] = "${u.scheme}://${host.lowercase()}${if (u.port != -1) ":${u.port}" else ""}"
            }
        }
        val profileId = profileIdProvider()
        val response = webRequestHookProvider()?.intercept(view, request, profileId)
        WebRequestObserver.onRequest(view, profileId, request, response)
        return response
    }

    override fun onReceivedHttpError(view: WebView, request: WebResourceRequest, errorResponse: WebResourceResponse) {
        super.onReceivedHttpError(view, request, errorResponse)
        WebRequestObserver.onHttpError(view, profileIdProvider(), request, errorResponse)
    }

    override fun onReceivedError(view: WebView, request: WebResourceRequest, error: WebResourceError) {
        super.onReceivedError(view, request, error)
        WebRequestObserver.onError(view, profileIdProvider(), request, error)
    }

    override fun onReceivedHttpAuthRequest(view: WebView, handler: HttpAuthHandler, host: String?, realm: String?) {
        val ask = onHttpAuthRequest
        if (ask == null) {
            handler.cancel()
            return
        }
        val h = host ?: ""
        WebRequestObserver.onAuthRequired(view, profileIdProvider(), h, realm ?: "")
        ask(handler, h, realm ?: "", originByHost[h.lowercase()])
    }

    override fun shouldOverrideUrlLoading(
        view: WebView,
        request: WebResourceRequest,
    ): Boolean {
        val uri = request.url ?: return false
        val url = uri.toString()

        if (request.isForMainFrame && request.isRedirect) {
            WebRequestObserver.onMainFrameRedirect(view, profileIdProvider(), url)
        }

        if (isCwsCrxUrl(url)) {
            val extId = extractExtensionId(url) ?: ""
            emitEvent(
                mapOf(
                    "type" to "onCwsInstallRequested",
                    "extensionId" to extId,
                    "crxUrl" to url,
                    "pageUrl" to view.url,
                ),
            )
            return true
        }

        val scheme = uri.scheme?.lowercase() ?: return false
        if (scheme in ALLOWED_INTERNAL_SCHEMES) {
            return false
        }

        return try {
            val intent = if (scheme == "intent") {
                Intent.parseUri(url, Intent.URI_INTENT_SCHEME).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
            } else {
                Intent(Intent.ACTION_VIEW, uri).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
            }
            view.context.startActivity(intent)
            true
        } catch (_: Exception) {
            true
        }
    }

    override fun onPageStarted(view: WebView, url: String?, favicon: Bitmap?) {
        super.onPageStarted(view, url, favicon)
        (view as? RogueWebView)?.onLoadStarted()
        val resolvedUrl = (view as? RogueWebView)?.shownUrl(url) ?: url ?: ""
        WebRequestObserver.onPageStarted(view, profileIdProvider(), resolvedUrl)
        pageLifecycleHookProvider()?.onPageStarted(view, resolvedUrl, profileIdProvider())
        emitEvent(
            mapOf(
                "type" to "onPageStarted",
                "url" to resolvedUrl,
            ),
        )
    }

    /** A key the page didn't take: the browser's shortcut, if it is one ([BrowserShortcuts]). */
    override fun onUnhandledKeyEvent(view: WebView, event: android.view.KeyEvent) {
        (view as? RogueWebView)?.onUnhandledKey(event)
        super.onUnhandledKeyEvent(view, event)
    }

    override fun onPageFinished(view: WebView, url: String?) {
        super.onPageFinished(view, url)
        (view as? RogueWebView)?.onLoadFinished()
        val resolvedUrl = (view as? RogueWebView)?.shownUrl(url) ?: url ?: ""
        WebRequestObserver.onPageFinished(view, profileIdProvider(), resolvedUrl)
        pageLifecycleHookProvider()?.onPageFinished(view, resolvedUrl, profileIdProvider())

        emitEvent(
            mapOf(
                "type" to "onPageFinished",
                "url" to resolvedUrl,
                "title" to view.title,
                "canGoBack" to view.canGoBack(),
                "canGoForward" to view.canGoForward(),
            ),
        )
    }

    companion object {
        private val ALLOWED_INTERNAL_SCHEMES = setOf(
            "http",
            "https",
            "about",
            "data",
            "blob",
            "javascript",
            "chrome-extension",
        )

        private val CWS_ID_QUERY_PATTERN = Pattern.compile("(?:id%3D|id=)([a-p]{32})")
        private val CWS_ID_GENERIC_PATTERN = Pattern.compile("([a-p]{32})")

        fun isCwsCrxUrl(url: String): Boolean {
            val lower = url.lowercase()
            if (lower.contains("clients2.google.com/service/update2/crx")) {
                return true
            }
            val uri = try {
                Uri.parse(url)
            } catch (_: Exception) {
                return false
            }
            val host = uri.host?.lowercase() ?: ""
            val path = uri.path?.lowercase() ?: ""
            return (host.contains("chromewebstore.google.com") || host.contains("chrome.google.com")) &&
                path.endsWith(".crx")
        }

        fun extractExtensionId(url: String): String? {
            val queryMatcher = CWS_ID_QUERY_PATTERN.matcher(url)
            if (queryMatcher.find()) {
                return queryMatcher.group(1)
            }
            val genericMatcher = CWS_ID_GENERIC_PATTERN.matcher(url)
            if (genericMatcher.find()) {
                return genericMatcher.group(1)
            }
            return null
        }

        internal fun isCwsWebPage(url: String): Boolean {
            val uri = try {
                Uri.parse(url)
            } catch (_: Exception) {
                return false
            }
            val host = uri.host?.lowercase() ?: return false
            return host == "chromewebstore.google.com" ||
                (host == "chrome.google.com" && (uri.path?.startsWith("/webstore") == true))
        }
    }
}
