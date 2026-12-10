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
 * Only navigations of http(s) top-level documents matched by an installed
 * extension's content scripts are loaded here; everything else is left to
 * WebView. A POST is loaded here only with the body its form submission
 * reported ([FormPostBodies]); without one WebView sends it. Cookies go
 * through [CookieManager] both ways. A redirect can't be returned from
 * shouldInterceptRequest: one that becomes a GET (301/302/303) is answered
 * with a page that refreshes to the target at once, and a 307/308 after a
 * POST is sent again, with its body, through a page that starts that POST
 * as it loads (see [repost]). On a network error the request is left to
 * WebView.
 *
 * Not covered: HTTP authentication challenges, and policies a page sets in
 * a `<meta>` tag.
 */
class ExtensionPageLoader(
    private val scriptBridge: ExtensionScriptBridge,
) : WebRequestHook {

    override fun intercept(webView: WebView, request: WebResourceRequest, profileId: String): WebResourceResponse? {
        if (!request.isForMainFrame) return null
        val method = request.method?.uppercase(Locale.ROOT) ?: return null
        if (method != "GET" && method != "POST") return null
        val url = request.url?.toString() ?: return null
        val scheme = request.url.scheme?.lowercase(Locale.ROOT)
        if (scheme != "http" && scheme != "https") return null
        val extensionIds = scriptBridge.contentScriptExtensionIds(profileId, url)
        val post = if (method == "POST") {
            // Rogue's own resubmissions are recorded before they start; a
            // page's report may still be on its way.
            val wait = if (extensionIds.isEmpty()) 0L else FormPostBodies.WAIT_MS
            val body = FormPostBodies.take(webView, url, wait) ?: return null
            if (extensionIds.isEmpty() && !body.forced) return null
            body
        } else {
            null
        }
        if (post == null && extensionIds.isEmpty()) return null
        return try {
            load(webView, request, url, extensionIds, post, profileId)
        } catch (_: IOException) {
            // For Rogue's resubmission WebView would send the hop form's empty body.
            if (post?.forced == true) errorPage("This page couldn't be loaded") else null
        } catch (_: RuntimeException) {
            if (post?.forced == true) errorPage("This page couldn't be loaded") else null
        }
    }

    private fun load(
        webView: WebView,
        request: WebResourceRequest,
        url: String,
        extensionIds: List<String>,
        post: FormPostBodies.Body?,
        profileId: String,
    ): WebResourceResponse? {
        val cookies = CookieManager.getInstance()
        fun send(authorization: String?): HttpURLConnection = RogueHttp.open(URL(url)).apply {
            instanceFollowRedirects = false
            connectTimeout = 30_000
            readTimeout = 60_000
            useCaches = false
            for ((name, value) in request.requestHeaders) {
                if (name.lowercase(Locale.ROOT) in DROPPED_REQUEST_HEADERS) continue
                setRequestProperty(name, value)
            }
            if (post?.referer != null && getRequestProperty("Referer") == null) {
                setRequestProperty("Referer", post.referer)
            }
            // WebView adds these below shouldInterceptRequest; Chrome's values.
            if (getRequestProperty("Accept-Language") == null) {
                setRequestProperty("Accept-Language", acceptLanguage(android.os.LocaleList.getDefault().toLanguageTags()))
            }
            setRequestProperty("Accept-Encoding", "gzip, deflate, br, zstd")
            setRequestProperty("Priority", "u=0, i")
            if (getRequestProperty("User-Agent") == null) {
                userAgentOf(webView)?.let { setRequestProperty("User-Agent", it) }
            }
            for ((name, value) in fetchMetadata(url, request, post)) setRequestProperty(name, value)
            cookies.getCookie(url)?.takeIf { it.isNotEmpty() }?.let { setRequestProperty("Cookie", it) }
            if (authorization != null) setRequestProperty("Authorization", authorization)
            if (post != null) {
                // As Chrome sends a form POST.
                requestMethod = "POST"
                doOutput = true
                setRequestProperty("Content-Type", post.contentType)
                setRequestProperty("Origin", post.origin)
                setRequestProperty("Cache-Control", "max-age=0")
                setFixedLengthStreamingMode(post.bytes.size)
                outputStream.use { it.write(post.bytes) }
            }
        }
        fun storeCookies(c: HttpURLConnection) {
            c.headerFields.entries.firstOrNull { it.key.equals("Set-Cookie", ignoreCase = true) }
                ?.value?.forEach { cookies.setCookie(url, it) }
        }

        // HTTP authentication: what the user gave in the Sign in dialog
        // (HttpAuthCache), sent unasked where it worked before, or once in
        // answer to a Basic challenge. Anything else goes to WebView, which
        // asks the user.
        val partition = HttpAuthCache.partitionOf(webView, profileId)
        var auth = HttpAuthCache.preemptive(partition, url)
        var connection = send(auth?.second?.basic)
        var status = connection.responseCode
        storeCookies(connection)
        if (status == 401) {
            val host = URL(url).host
            val challenges = connection.headerFields.entries
                .filter { it.key.equals("WWW-Authenticate", ignoreCase = true) }
                .flatMap { it.value }
            val retry = HttpAuthCache.basicRealms(challenges).firstNotNullOfOrNull { realm ->
                if (auth?.first == realm) null else HttpAuthCache.lookup(partition, host, realm)?.let { realm to it }
            }
            if (retry != null) {
                connection.disconnect()
                auth = retry
                connection = send(retry.second.basic)
                status = connection.responseCode
                storeCookies(connection)
            }
        }
        if ((status == 401 || status == 407) && post?.forced != true) {
            connection.disconnect()
            return null
        }
        if (auth != null && status != 401) HttpAuthCache.worked(partition, url, auth.first)
        val headerFields = connection.headerFields

        if (status in 300..399) {
            val location = connection.getHeaderField("Location")
            connection.disconnect()
            if (location != null) {
                val target = URL(URL(url), location).toString()
                if (post != null && (status == 307 || status == 308)) {
                    val referer = post.referer ?: request.requestHeaders.entries
                        .firstOrNull { it.key.equals("Referer", ignoreCase = true) }?.value
                    return resubmit(webView, url, target, post, referer)
                }
                return redirectPage(webView, url, target)
            }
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
        val raw = if (status >= 400) connection.errorStream else connection.inputStream
        val isHtml = mimeType.equals("text/html", ignoreCase = true) ||
            mimeType.equals("application/xhtml+xml", ignoreCase = true)
        val asciiCompatible = charset == null || !charset.lowercase(Locale.ROOT).startsWith("utf-16")
        val body = if (raw != null && isHtml && asciiCompatible) withRelaxedMetaCsp(raw, extensionIds) else raw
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

    /** A 307/308 after a POST: the same POST to [target], as Chrome follows it. */
    private fun resubmit(
        webView: WebView,
        from: String,
        target: String,
        post: FormPostBodies.Body,
        referer: String?,
    ): WebResourceResponse {
        if (post.redirects >= FormPostBodies.MAX_REDIRECTS) return errorPage("Too many redirects")
        return repost(webView, from, target, post, referer)
    }

    /**
     * [body] with `<meta>` policies in the document's head relaxed (see
     * [PageCspRelaxer.relaxMetaTags]): the start of the document, up to
     * `<body` or [HEAD_LIMIT] bytes, is read and rewritten; the rest
     * streams as it comes. A UTF-16 document (byte-order mark) is left as is.
     */
    private fun withRelaxedMetaCsp(body: java.io.InputStream, extensionIds: List<String>): java.io.InputStream {
        val head = java.io.ByteArrayOutputStream()
        val buf = ByteArray(16 * 1024)
        while (head.size() < HEAD_LIMIT) {
            val n = body.read(buf)
            if (n < 0) break
            head.write(buf, 0, n)
            if (String(head.toByteArray(), Charsets.ISO_8859_1).contains("<body", ignoreCase = true)) break
        }
        val bytes = head.toByteArray()
        val utf16 = bytes.size >= 2 &&
            ((bytes[0] == 0xFE.toByte() && bytes[1] == 0xFF.toByte()) || (bytes[0] == 0xFF.toByte() && bytes[1] == 0xFE.toByte()))
        val out = if (utf16) {
            bytes
        } else {
            PageCspRelaxer.relaxMetaTags(String(bytes, Charsets.ISO_8859_1), extensionIds).toByteArray(Charsets.ISO_8859_1)
        }
        return java.io.SequenceInputStream(ByteArrayInputStream(out), body)
    }

    private fun errorPage(message: String): WebResourceResponse {
        val html = "<!DOCTYPE html><title>$message</title><p>$message</p>"
        return WebResourceResponse(
            "text/html",
            "utf-8",
            200,
            "OK",
            mapOf("Cache-Control" to "no-store", "Content-Security-Policy" to "default-src 'none'"),
            ByteArrayInputStream(html.toByteArray(Charsets.UTF_8)),
        )
    }

    /** The Sec-Fetch-* headers Chrome sends for a navigation. */
    private fun fetchMetadata(url: String, request: WebResourceRequest, post: FormPostBodies.Body?): Map<String, String> {
        val referer = request.requestHeaders.entries
            .firstOrNull { it.key.equals("Referer", ignoreCase = true) }?.value
        val site = when {
            // A form POST's initiator is the submitting origin ("null" once
            // a redirect went cross-origin).
            post != null -> if (post.origin == "null") "cross-site" else relation(post.origin, url)
            referer == null -> "none"
            else -> relation(referer, url)
        }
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

        /**
         * The response to a request redirected to [target] as a GET: a page
         * that refreshes to it at once. A refresh during load replaces the
         * page's history entry, so Back skips it, as with Chrome's redirects.
         * No content script runs in it ([RedirectStandIns]).
         */
        internal fun redirectPage(webView: WebView, from: String, target: String): WebResourceResponse {
            RedirectStandIns.answered(webView, from)
            val html = "<!DOCTYPE html><meta http-equiv=\"refresh\" content=\"0; url=${attr(target)}\">"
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

        /**
         * The response to a POST redirected to [target] keeping its method
         * and body (a 307/308, or an extension's redirect). [post]'s body is
         * recorded for [target] as forced, so the loader sends it there
         * itself, even where no content script runs. The page returned
         * submits an empty POST form to [target] while it loads: that starts
         * the navigation and, being during load, replaces this page's
         * history entry, so Back skips it as in Chrome.
         */
        internal fun repost(
            webView: WebView,
            from: String,
            target: String,
            post: FormPostBodies.Body,
            referer: String?,
        ): WebResourceResponse {
            RedirectStandIns.answered(webView, from)
            FormPostBodies.record(
                webView,
                target,
                FormPostBodies.Body(
                    post.contentType,
                    post.bytes,
                    redirectedOrigin(post.origin, from, target),
                    forced = true,
                    redirects = post.redirects + 1,
                    referer = referer,
                ),
            )
            val nonce = FormPostEncoder.newBoundary().takeLast(16)
            val html = "<!DOCTYPE html><form method=\"post\" action=\"${attr(target)}\"></form>" +
                "<script nonce=\"$nonce\">document.forms[0].submit()</script>"
            return WebResourceResponse(
                "text/html",
                "utf-8",
                200,
                "OK",
                mapOf(
                    "Cache-Control" to "no-store",
                    "Content-Security-Policy" to "default-src 'none'; script-src 'nonce-$nonce'",
                ),
                ByteArrayInputStream(html.toByteArray(Charsets.UTF_8)),
            )
        }

        private fun attr(s: String) = s.replace("&", "&amp;").replace("\"", "&quot;").replace("<", "&lt;")

        /**
         * WebView's Accept-Language for the device's locale list, e.g.
         * "en-GB": "en-US" is added if missing (as android_webview's
         * GetAcceptLangsImpl does), each base language follows its run of
         * regional variants, then q-values fall by 0.1 from the second
         * entry, down to 0.1 ("en-GB,en-US;q=0.9,en;q=0.8").
         */
        internal fun acceptLanguage(tags: String): String {
            val list = tags.split(',').map { it.trim() }.filter { it.isNotEmpty() }.toMutableList()
            if (!tags.contains("en-US")) list.add("en-US")
            val expanded = ArrayList<String>()
            var i = 0
            while (i < list.size) {
                val base = list[i].substringBefore('-')
                var j = i
                while (j < list.size && list[j].substringBefore('-').equals(base, ignoreCase = true)) {
                    if (expanded.none { it.equals(list[j], ignoreCase = true) }) expanded.add(list[j])
                    j++
                }
                if (expanded.none { it.equals(base, ignoreCase = true) }) expanded.add(base)
                i = j
            }
            var q = 10
            return expanded.joinToString(",") { lang ->
                val out = if (q == 10) lang else "$lang;q=0.$q"
                if (q > 1) q--
                out
            }
        }

        /**
         * The Origin a request keeps across a redirect from [from] to
         * [target]: once it has gone cross-origin, Chrome sends "null".
         */
        internal fun redirectedOrigin(origin: String, from: String, target: String): String {
            val a = originOf(from)
            val b = originOf(target)
            return if (origin == "null" || (a != b && origin != b)) "null" else origin
        }

        private fun originOf(url: String): String? = try {
            val u = URL(url)
            val port = if (u.port == -1 || u.port == u.defaultPort) "" else ":${u.port}"
            "${u.protocol}://${u.host.lowercase(Locale.ROOT)}$port"
        } catch (_: Exception) {
            null
        }

        /** How much of an HTML document is read for `<meta>` policies at most. */
        private const val HEAD_LIMIT = 256 * 1024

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
