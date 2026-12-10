package io.github.sarahrogue81.rogue_browser.extensions

import android.os.Handler
import android.os.Looper
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import java.util.Collections
import java.util.Locale
import java.util.WeakHashMap
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicLong

/**
 * The source of `chrome.webRequest` events: what tab WebViews request and
 * how it ends, as far as WebView shows it. Nothing is recorded for a
 * profile until Dart says an extension there listens (and only for the
 * events listened to); events go to Dart in batches, which applies the
 * listeners' filters and the extensions' host access, and fills in tab IDs.
 *
 * WebView shows every request as it starts ([onRequest]), but how only the
 * top document's load ends (page started/finished, errors); for other
 * requests only a network error or an HTTP error status. Frame IDs always
 * say the top frame.
 */
object WebRequestObserver {
    /** A recorded event: [name] with Chrome's details, from the app tab [appTabId]. */
    data class Event(val profileId: String, val name: String, val appTabId: String, val details: Map<String, Any?>)

    private class Tab(val appTabId: String) {
        /** The top document's request: its id, URL and what is known of its response. */
        var mainRequestId: String? = null
        var mainUrl: String? = null
        var mainMethod: String = "GET"
        var statusCode: Int = 200
        var statusLine: String = "HTTP/1.1 200 OK"
        var responseHeaders: Map<String, String>? = null
        var failed = false
        var startedSent = false
        var completed = false
        /** A main-frame redirect was seen: the next main-frame request keeps the id, as in Chrome. */
        var redirectedFrom: String? = null
        /** Request ids of recent subresource URLs, for their errors. */
        val recent = object : LinkedHashMap<String, Pair<String, String>>(64, 0.75f, true) {
            override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, Pair<String, String>>?) = size > 256
        }
    }

    /** Tab WebViews (any key in tests) to their state. */
    private val tabs = Collections.synchronizedMap(WeakHashMap<Any, Tab>())
    private val observed = ConcurrentHashMap<String, Set<String>>()
    private val nextId = AtomicLong(1)
    private val mainHandler by lazy { Handler(Looper.getMainLooper()) }
    private val pending = mutableListOf<Event>()
    private var flushScheduled = false

    /** Sends a batch to Dart ("onWebRequestEvents"); set while the extension channel is attached. */
    @Volatile
    var sink: ((profileId: String, events: List<Map<String, Any?>>) -> Unit)? = null

    /** For tests: where batches go instead of being posted to the main thread. */
    @Volatile
    internal var flushNow: Boolean = false

    /** For tests: forgets every tab and profile. */
    internal fun reset() {
        tabs.clear()
        observed.clear()
        synchronized(pending) { pending.clear() }
    }

    /** The events extensions in [profileId] listen to (empty: none). */
    fun setObserved(profileId: String, events: Collection<String>) {
        if (events.isEmpty()) observed.remove(profileId) else observed[profileId] = events.toSet()
    }

    fun registerTab(webView: Any, appTabId: String) {
        tabs[webView] = Tab(appTabId)
    }

    fun unregisterTab(webView: Any) {
        tabs.remove(webView)?.let { DnrActionCounter.forgetTab(it.appTabId) }
    }

    /** The app's ID for the tab showing [webView], if it is a tab. */
    fun appTabIdOf(webView: Any): String? = tabs[webView]?.appTabId

    private fun wants(profileId: String, name: String) = observed[profileId]?.contains(name) == true

    private fun isWeb(url: String?): Boolean {
        val scheme = url?.substringBefore(':', "")?.lowercase(Locale.ROOT)
        return scheme == "http" || scheme == "https"
    }

    /**
     * A tab's request as WebView asked for it ([response]: what Rogue
     * answered it with, if anything): onBeforeRequest, then onErrorOccurred
     * when a DNR rule blocked it, or onBeforeSendHeaders and onSendHeaders.
     */
    fun onRequest(webView: WebView, profileId: String, request: WebResourceRequest, response: WebResourceResponse?) {
        if (observed[profileId] == null) return
        onRequest(
            webView, profileId, request.url?.toString() ?: return, request.isForMainFrame, request.method,
            request.requestHeaders ?: emptyMap(),
            response?.let { Reply(it.statusCode, it.reasonPhrase, it.responseHeaders) },
        )
    }

    /** What Rogue answered a request with: its status and headers. */
    data class Reply(val statusCode: Int, val reason: String?, val headers: Map<String, String>?)

    internal fun onRequest(
        webView: Any,
        profileId: String,
        url: String,
        main: Boolean,
        rawMethod: String?,
        headers: Map<String, String>,
        response: Reply?,
    ) {
        val names = observed[profileId] ?: return
        val tab = tabs[webView] ?: return
        if (!isWeb(url)) return
        val method = (rawMethod ?: "GET").uppercase(Locale.ROOT)
        val type = DnrRequestInterceptor.inferResourceType(main, headers, pathOf(url))
        val requestId: String
        synchronized(tab) {
            requestId = if (main && tab.redirectedFrom != null) tab.mainRequestId!! else nextId.getAndIncrement().toString()
            if (main) {
                tab.redirectedFrom = null
                tab.mainRequestId = requestId
                tab.mainUrl = url
                tab.mainMethod = method
                tab.failed = false
                tab.startedSent = false
                tab.completed = false
                tab.statusCode = response?.statusCode?.takeIf { it > 0 } ?: 200
                tab.statusLine = statusLine(tab.statusCode, response?.reason)
                tab.responseHeaders = response?.headers
            } else {
                tab.recent[url] = requestId to type
            }
        }
        val base = baseDetails(requestId, url, method, type, initiator(headers))
        if ("onBeforeRequest" in names) emit(profileId, "onBeforeRequest", tab, base)
        if (response?.headers?.get("X-Rogue-Dnr") == "block") {
            if (main) synchronized(tab) { tab.failed = true }
            if ("onErrorOccurred" in names) {
                emit(profileId, "onErrorOccurred", tab, base + mapOf("fromCache" to false, "error" to "net::ERR_BLOCKED_BY_CLIENT"))
            }
            return
        }
        val withHeaders = base + mapOf("requestHeaders" to headers.map { (k, v) -> mapOf("name" to k, "value" to v) })
        if ("onBeforeSendHeaders" in names) emit(profileId, "onBeforeSendHeaders", tab, withHeaders)
        if ("onSendHeaders" in names) emit(profileId, "onSendHeaders", tab, withHeaders)
    }

    /** The top document was redirected to [newUrl] (onBeforeRedirect; WebView doesn't give the status). */
    fun onMainFrameRedirect(webView: Any, profileId: String, newUrl: String) {
        val tab = tabs[webView] ?: return
        val details: Map<String, Any?>
        synchronized(tab) {
            val id = tab.mainRequestId ?: return
            val from = tab.mainUrl ?: return
            tab.redirectedFrom = from
            details = baseDetails(id, from, tab.mainMethod, "main_frame", null) +
                mapOf("fromCache" to false, "redirectUrl" to newUrl)
        }
        if (wants(profileId, "onBeforeRedirect")) emit(profileId, "onBeforeRedirect", tab, details)
    }

    /** An HTTP error status for a tab's request (WebView reports only these, 400 and up). */
    fun onHttpError(webView: WebView, profileId: String, request: WebResourceRequest, response: WebResourceResponse) {
        onHttpError(
            webView, profileId, request.url?.toString() ?: return, request.isForMainFrame, request.method,
            Reply(response.statusCode, response.reasonPhrase, response.responseHeaders),
        )
    }

    internal fun onHttpError(webView: Any, profileId: String, url: String, main: Boolean, method: String?, response: Reply) {
        if (response.headers?.get("X-Rogue-Dnr") != null) return
        val tab = tabs[webView] ?: return
        if (main) {
            synchronized(tab) {
                if (url != tab.mainUrl) return
                tab.statusCode = response.statusCode
                tab.statusLine = statusLine(response.statusCode, response.reason)
                tab.responseHeaders = response.headers
            }
            return
        }
        if (observed[profileId] == null) return
        val (id, type) = synchronized(tab) { tab.recent.remove(url) } ?: return
        val details = baseDetails(id, url, method?.uppercase(Locale.ROOT) ?: "GET", type, null) + response(
            response.statusCode, statusLine(response.statusCode, response.reason), response.headers,
        )
        for (name in listOf("onHeadersReceived", "onResponseStarted", "onCompleted")) {
            if (wants(profileId, name)) emit(profileId, name, tab, details)
        }
    }

    /** A network error for a tab's request (onErrorOccurred). */
    fun onError(webView: WebView, profileId: String, request: WebResourceRequest, error: WebResourceError) {
        onError(webView, profileId, request.url?.toString() ?: return, request.isForMainFrame, request.method, netError(error))
    }

    internal fun onError(webView: Any, profileId: String, url: String, main: Boolean, method: String?, errorName: String) {
        val tab = tabs[webView] ?: return
        val details: Map<String, Any?>
        synchronized(tab) {
            if (main) {
                if (url != tab.mainUrl || tab.failed || tab.completed) return
                tab.failed = true
                details = baseDetails(tab.mainRequestId ?: return, url, tab.mainMethod, "main_frame", null)
            } else {
                val (id, type) = tab.recent.remove(url) ?: return
                details = baseDetails(id, url, method?.uppercase(Locale.ROOT) ?: "GET", type, null)
            }
        }
        if (wants(profileId, "onErrorOccurred")) {
            emit(profileId, "onErrorOccurred", tab, details + mapOf("fromCache" to false, "error" to errorName))
        }
    }

    /** The top document started showing: onHeadersReceived and onResponseStarted. */
    fun onPageStarted(webView: Any, profileId: String, url: String) {
        val tab = tabs[webView] ?: return
        val details = synchronized(tab) {
            if (tab.failed || tab.startedSent || !sameDocument(url, tab.mainUrl)) return
            tab.startedSent = true
            mainResponseDetails(tab) ?: return
        }
        for (name in listOf("onHeadersReceived", "onResponseStarted")) {
            if (wants(profileId, name)) emit(profileId, name, tab, details)
        }
    }

    /** The top document finished loading: onCompleted. */
    fun onPageFinished(webView: Any, profileId: String, url: String) {
        val tab = tabs[webView] ?: return
        val details: Map<String, Any?>
        val sendStarted: Boolean
        synchronized(tab) {
            if (tab.failed || tab.completed || !sameDocument(url, tab.mainUrl)) return
            sendStarted = !tab.startedSent
            tab.startedSent = true
            tab.completed = true
            details = mainResponseDetails(tab) ?: return
        }
        if (sendStarted) onPageStartedLate(profileId, tab, details)
        if (wants(profileId, "onCompleted")) emit(profileId, "onCompleted", tab, details)
    }

    private fun onPageStartedLate(profileId: String, tab: Tab, details: Map<String, Any?>) {
        for (name in listOf("onHeadersReceived", "onResponseStarted")) {
            if (wants(profileId, name)) emit(profileId, name, tab, details)
        }
    }

    /** The tab's HTTP sign-in dialog was shown (onAuthRequired; the extension can't answer it). */
    fun onAuthRequired(webView: Any, profileId: String, host: String, realm: String) {
        val tab = tabs[webView] ?: return
        val details = synchronized(tab) {
            val id = tab.mainRequestId ?: return
            val url = tab.mainUrl ?: return
            val port = try { java.net.URI(url) } catch (_: Exception) { null }
                ?.let { u -> if (u.port > 0) u.port else if (u.scheme == "http") 80 else 443 } ?: 443
            baseDetails(id, url, tab.mainMethod, "main_frame", null) + mapOf(
                "challenger" to mapOf("host" to host, "port" to port),
                "isProxy" to false,
                "realm" to realm,
                "statusCode" to 401,
                "statusLine" to statusLine(401, null),
            )
        }
        if (wants(profileId, "onAuthRequired")) emit(profileId, "onAuthRequired", tab, details)
    }

    private fun mainResponseDetails(tab: Tab): Map<String, Any?>? {
        val id = tab.mainRequestId ?: return null
        val url = tab.mainUrl ?: return null
        return baseDetails(id, url, tab.mainMethod, "main_frame", null) +
            response(tab.statusCode, tab.statusLine, tab.responseHeaders)
    }

    private fun response(code: Int, line: String, headers: Map<String, String>?): Map<String, Any?> = buildMap {
        put("statusCode", code)
        put("statusLine", line)
        put("fromCache", false)
        if (headers != null) put("responseHeaders", headers.map { (k, v) -> mapOf("name" to k, "value" to v) })
    }

    private fun baseDetails(requestId: String, url: String, method: String, type: String, initiator: String?): Map<String, Any?> = buildMap {
        put("requestId", requestId)
        put("url", url)
        put("method", method)
        put("frameId", 0)
        put("parentFrameId", -1)
        put("type", type)
        put("timeStamp", System.currentTimeMillis().toDouble())
        put("documentLifecycle", "active")
        put("frameType", "outermost_frame")
        if (initiator != null) put("initiator", initiator)
    }

    private fun initiator(headers: Map<String, String>): String? {
        val origin = headers.entries.firstOrNull { it.key.equals("Origin", ignoreCase = true) }?.value
        if (!origin.isNullOrBlank() && origin != "null") return origin
        val referer = headers.entries.firstOrNull { it.key.equals("Referer", ignoreCase = true) }?.value ?: return null
        val u = try { java.net.URI(referer) } catch (_: Exception) { return null }
        val scheme = u.scheme ?: return null
        val host = u.host ?: return null
        return "$scheme://$host" + if (u.port > 0) ":${u.port}" else ""
    }

    private fun pathOf(url: String): String? = try { java.net.URI(url).rawPath } catch (_: Exception) { null }

    private fun sameDocument(a: String?, b: String?): Boolean =
        a != null && b != null && a.substringBefore('#') == b.substringBefore('#')

    internal fun statusLine(code: Int, reason: String?): String =
        "HTTP/1.1 $code" + (reason?.takeIf { it.isNotBlank() }?.let { " $it" } ?: defaultReason(code)?.let { " $it" } ?: "")

    private fun defaultReason(code: Int): String? = when (code) {
        200 -> "OK"
        401 -> "Unauthorized"
        403 -> "Forbidden"
        404 -> "Not Found"
        500 -> "Internal Server Error"
        else -> null
    }

    /** Chrome's `net::ERR_*` name for a WebView error (WebView usually gives it as the description). */
    private fun netError(error: WebResourceError): String = netError(error.errorCode, error.description?.toString())

    internal fun netError(code: Int, description: String?): String {
        if (description != null && description.startsWith("net::ERR_")) return description
        return when (code) {
            WebViewClient.ERROR_HOST_LOOKUP -> "net::ERR_NAME_NOT_RESOLVED"
            WebViewClient.ERROR_CONNECT -> "net::ERR_CONNECTION_REFUSED"
            WebViewClient.ERROR_TIMEOUT -> "net::ERR_TIMED_OUT"
            WebViewClient.ERROR_FAILED_SSL_HANDSHAKE -> "net::ERR_SSL_PROTOCOL_ERROR"
            WebViewClient.ERROR_BAD_URL -> "net::ERR_INVALID_URL"
            WebViewClient.ERROR_UNSUPPORTED_SCHEME -> "net::ERR_UNKNOWN_URL_SCHEME"
            WebViewClient.ERROR_REDIRECT_LOOP -> "net::ERR_TOO_MANY_REDIRECTS"
            WebViewClient.ERROR_FILE_NOT_FOUND, WebViewClient.ERROR_FILE -> "net::ERR_FILE_NOT_FOUND"
            WebViewClient.ERROR_AUTHENTICATION -> "net::ERR_INVALID_AUTH_CREDENTIALS"
            WebViewClient.ERROR_PROXY_AUTHENTICATION -> "net::ERR_PROXY_AUTH_UNSUPPORTED"
            else -> "net::ERR_FAILED"
        }
    }

    private fun emit(profileId: String, name: String, tab: Tab, details: Map<String, Any?>) {
        val event = Event(profileId, name, tab.appTabId, details)
        if (flushNow) {
            deliver(listOf(event))
            return
        }
        synchronized(pending) {
            pending.add(event)
            if (flushScheduled) return
            flushScheduled = true
        }
        mainHandler.postDelayed(::flush, FLUSH_DELAY_MS)
    }

    private fun flush() {
        val batch = synchronized(pending) {
            flushScheduled = false
            pending.toList().also { pending.clear() }
        }
        deliver(batch)
    }

    private fun deliver(batch: List<Event>) {
        val send = sink ?: return
        for ((profileId, events) in batch.groupBy { it.profileId }) {
            send(profileId, events.map { mapOf("name" to it.name, "appTabId" to it.appTabId, "details" to it.details) })
        }
    }

    private const val FLUSH_DELAY_MS = 50L
}
