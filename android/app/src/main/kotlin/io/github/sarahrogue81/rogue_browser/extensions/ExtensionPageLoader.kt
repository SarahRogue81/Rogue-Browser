package io.github.sarahrogue81.rogue_browser.extensions

import android.net.Uri
import android.webkit.CookieManager
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import io.github.sarahrogue81.rogue_browser.contracts.WebRequestHook
import java.io.ByteArrayInputStream
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.util.Locale
import java.util.WeakHashMap

/**
 * Loads top-level pages that extensions' content scripts run on, so their
 * Content Security Policy can admit those extensions (see [PageCspRelaxer]).
 *
 * Only GET navigations of http(s) top-level documents matched by an
 * installed extension's content scripts are loaded here; everything else is
 * left to WebView. Cookies go through [CookieManager] both ways. A redirect
 * can't be returned from shouldInterceptRequest, so it is answered with a
 * page that refreshes to the target at once (which WebView then loads, and
 * may load here again). On a network error the request is left to WebView.
 *
 * Not covered: POST navigations (WebView doesn't expose their bodies), HTTP
 * authentication challenges, and policies a page sets in a `<meta>` tag.
 */
class ExtensionPageLoader(
    private val scriptBridge: ExtensionScriptBridge,
) : WebRequestHook {

    override fun intercept(webView: WebView, request: WebResourceRequest, profileId: String): WebResourceResponse? {
        if (!request.isForMainFrame || !request.method.equals("GET", ignoreCase = true)) return null
        val url = request.url?.toString() ?: return null
        val scheme = request.url.scheme?.lowercase(Locale.ROOT)
        if (scheme != "http" && scheme != "https") return null
        val extensionIds = scriptBridge.contentScriptExtensionIds(profileId, url)
        if (extensionIds.isEmpty()) return null
        return try {
            load(webView, request, url, extensionIds)
        } catch (_: IOException) {
            null
        } catch (_: RuntimeException) {
            null
        }
    }

    private fun load(
        webView: WebView,
        request: WebResourceRequest,
        url: String,
        extensionIds: List<String>,
    ): WebResourceResponse {
        val cookies = CookieManager.getInstance()
        val connection = (URL(url).openConnection() as HttpURLConnection).apply {
            instanceFollowRedirects = false
            connectTimeout = 30_000
            readTimeout = 60_000
            useCaches = false
            for ((name, value) in request.requestHeaders) {
                if (name.lowercase(Locale.ROOT) in DROPPED_REQUEST_HEADERS) continue
                setRequestProperty(name, value)
            }
            if (getRequestProperty("User-Agent") == null) {
                userAgentOf(webView)?.let { setRequestProperty("User-Agent", it) }
            }
            for ((name, value) in fetchMetadata(url, request)) setRequestProperty(name, value)
            cookies.getCookie(url)?.takeIf { it.isNotEmpty() }?.let { setRequestProperty("Cookie", it) }
        }
        val status = connection.responseCode
        val headerFields = connection.headerFields
        headerFields.entries.firstOrNull { it.key.equals("Set-Cookie", ignoreCase = true) }
            ?.value?.forEach { cookies.setCookie(url, it) }

        if (status in 300..399) {
            val location = connection.getHeaderField("Location")
            connection.disconnect()
            if (location != null) return redirectPage(URL(URL(url), location).toString())
        }

        val headers = LinkedHashMap<String, String>()
        for ((name, values) in headerFields) {
            if (name == null || values.isNullOrEmpty()) continue
            val lower = name.lowercase(Locale.ROOT)
            if (lower in DROPPED_RESPONSE_HEADERS) continue
            headers[name] = if (PageCspRelaxer.isEnforcedCspHeader(name)) {
                // Several headers are several policies, all enforced.
                values.joinToString(", ") { PageCspRelaxer.relaxHeader(it, extensionIds) }
            } else {
                values.joinToString(", ")
            }
        }
        val contentType = connection.contentType ?: "text/html"
        val mimeType = contentType.substringBefore(';').trim().ifEmpty { "text/html" }
        val charset = Regex("charset=\"?([^\";\\s]+)", RegexOption.IGNORE_CASE)
            .find(contentType)?.groupValues?.get(1)
        val body = if (status >= 400) connection.errorStream else connection.inputStream
        val reason = connection.responseMessage?.takeIf { it.isNotBlank() } ?: reasonFor(status)
        // WebResourceResponse only takes 1xx/2xx/4xx/5xx; anything else
        // (a 3xx without Location) is passed as 200 with its body.
        val code = if (status in 100..299 || status in 400..599) status else 200
        return WebResourceResponse(
            mimeType,
            charset,
            code,
            reason,
            headers,
            body ?: ByteArrayInputStream(ByteArray(0)),
        )
    }

    private fun redirectPage(target: String): WebResourceResponse {
        val escaped = target.replace("&", "&amp;").replace("\"", "&quot;").replace("<", "&lt;")
        val html = "<!DOCTYPE html><meta http-equiv=\"refresh\" content=\"0; url=$escaped\">"
        return WebResourceResponse(
            "text/html",
            "utf-8",
            200,
            "OK",
            mapOf(
                "Cache-Control" to "no-store",
                "Content-Security-Policy" to "default-src 'none'",
                "Referrer-Policy" to "no-referrer-when-downgrade",
            ),
            ByteArrayInputStream(html.toByteArray(Charsets.UTF_8)),
        )
    }

    /** The Sec-Fetch-* headers Chrome sends for a navigation. */
    private fun fetchMetadata(url: String, request: WebResourceRequest): Map<String, String> {
        val referer = request.requestHeaders.entries
            .firstOrNull { it.key.equals("Referer", ignoreCase = true) }?.value
        val site = if (referer == null) "none" else relation(referer, url)
        val out = linkedMapOf(
            "Sec-Fetch-Dest" to "document",
            "Sec-Fetch-Mode" to "navigate",
            "Sec-Fetch-Site" to site,
        )
        if (request.hasGesture()) out["Sec-Fetch-User"] = "?1"
        return out
    }

    private fun relation(from: String, to: String): String {
        val a = try { Uri.parse(from) } catch (_: Exception) { return "cross-site" }
        val b = Uri.parse(to)
        if (a.scheme == b.scheme && a.host == b.host && a.port == b.port) return "same-origin"
        val ha = a.host ?: return "cross-site"
        val hb = b.host ?: return "cross-site"
        return if (a.scheme == b.scheme && registrableTail(ha) == registrableTail(hb)) "same-site" else "cross-site"
    }

    /** The last two labels of a host: a rough registrable domain. */
    private fun registrableTail(host: String): String = host.split('.').takeLast(2).joinToString(".")

    companion object {
        private val userAgents = WeakHashMap<WebView, String>()

        /** The user agent [webView] was given (WebSettings may only be read on the UI thread). */
        fun rememberUserAgent(webView: WebView, userAgent: String) {
            synchronized(userAgents) { userAgents[webView] = userAgent }
        }

        private fun userAgentOf(webView: WebView): String? = synchronized(userAgents) { userAgents[webView] }

        /** Request headers not passed on: set here, or would make the body unreadable or empty. */
        private val DROPPED_REQUEST_HEADERS = setOf(
            "cookie", "accept-encoding", "if-none-match", "if-modified-since", "range", "connection", "host",
        )

        /** Response headers that no longer describe the body handed to WebView. */
        private val DROPPED_RESPONSE_HEADERS = setOf(
            "content-encoding", "content-length", "transfer-encoding", "connection", "keep-alive", "set-cookie",
        )

        private fun reasonFor(status: Int) = when (status) {
            200 -> "OK"
            404 -> "Not Found"
            else -> "Status $status"
        }
    }
}
