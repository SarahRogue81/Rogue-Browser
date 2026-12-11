package io.github.sarahrogue81.rogue_browser.webview

import java.io.ByteArrayOutputStream
import java.net.HttpURLConnection
import java.net.URL
import java.nio.charset.Charset

/**
 * "View page source": the page's HTML as the server sends it, as Chrome's
 * view-source: re-requests the page. WebView can't open view-source: URLs,
 * so Rogue asks for the page itself, with the tab's cookies and user agent.
 */
object PageSource {
    /** Pages bigger than this are cut, so one huge page can't fill memory. */
    const val MAX_BYTES = 8 * 1024 * 1024

    fun isFetchable(url: String?): Boolean =
        url != null && (url.startsWith("http://") || url.startsWith("https://"))

    /** A view-source: address of a web page, as Chrome's address bar shows it. */
    fun isViewSource(url: String?): Boolean =
        url != null && url.startsWith(VIEW_SOURCE) && isFetchable(url.substring(VIEW_SOURCE.length))

    const val VIEW_SOURCE = "view-source:"

    /** What the source view shows when the page couldn't be fetched. */
    fun unavailable(url: String) = "<!-- Rogue Browser couldn't get the source of $url -->"

    /** The charset a Content-Type names, or UTF-8. */
    fun charsetOf(contentType: String?): Charset {
        val name = contentType?.split(';')
            ?.map { it.trim() }
            ?.firstOrNull { it.startsWith("charset=", ignoreCase = true) }
            ?.substringAfter('=')?.trim('"', '\'', ' ')
        return try {
            if (name.isNullOrEmpty()) Charsets.UTF_8 else Charset.forName(name)
        } catch (_: Exception) {
            Charsets.UTF_8
        }
    }

    /** Fetches [url]'s source; call it off the main thread. */
    fun fetch(url: String, cookies: String?, userAgent: String?): String {
        val connection = URL(url).openConnection() as HttpURLConnection
        try {
            connection.instanceFollowRedirects = true
            connection.connectTimeout = 15_000
            connection.readTimeout = 30_000
            if (!cookies.isNullOrEmpty()) connection.setRequestProperty("Cookie", cookies)
            if (!userAgent.isNullOrEmpty()) connection.setRequestProperty("User-Agent", userAgent)
            connection.setRequestProperty("Accept", "text/html,application/xhtml+xml,*/*;q=0.8")
            val stream = if (connection.responseCode >= 400) connection.errorStream else connection.inputStream
            val out = ByteArrayOutputStream()
            stream?.use { input ->
                val buffer = ByteArray(64 * 1024)
                while (out.size() < MAX_BYTES) {
                    val n = input.read(buffer)
                    if (n < 0) break
                    out.write(buffer, 0, minOf(n, MAX_BYTES - out.size()))
                }
            }
            return String(out.toByteArray(), charsetOf(connection.contentType))
        } finally {
            connection.disconnect()
        }
    }
}
