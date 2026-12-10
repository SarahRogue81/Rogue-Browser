package io.github.sarahrogue81.rogue_browser.extensions

import android.content.Context
import android.net.http.HttpEngine
import java.net.HttpURLConnection
import java.net.URL

/**
 * The network stack for requests Rogue sends itself instead of WebView
 * (pages loaded for extensions, DNR redirects): Android's [HttpEngine],
 * which is Chromium's (Cronet). Its TLS handshake, HTTP/2 and QUIC, and
 * `Accept-Encoding` (gzip, deflate, br) are Chrome's, so a server sees the
 * same browser as for WebView's own requests; it also decodes the body.
 * It keeps no cookies and no cache: callers handle cookies through
 * CookieManager, as WebView's own stack does.
 */
internal object RogueHttp {
    @Volatile
    private var engine: HttpEngine? = null

    fun init(context: Context) {
        if (engine != null) return
        synchronized(this) {
            if (engine != null) return
            engine = try {
                HttpEngine.Builder(context.applicationContext)
                    .setEnableHttp2(true)
                    .setEnableQuic(true)
                    .setEnableBrotli(true)
                    .setEnableHttpCache(HttpEngine.Builder.HTTP_CACHE_DISABLED, 0)
                    .build()
            } catch (_: Exception) {
                null
            }
        }
    }

    /** A connection to [url]: through [HttpEngine], or the platform's if it couldn't start. */
    fun open(url: URL): HttpURLConnection =
        (engine?.openConnection(url) ?: url.openConnection()) as HttpURLConnection
}
