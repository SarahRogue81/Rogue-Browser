package io.github.sarahrogue81.rogue_browser.extensions

import java.util.Base64
import java.util.WeakHashMap

/**
 * HTTP authentication the user gave in Rogue's "Sign in" dialog, for the
 * requests Rogue sends itself ([ExtensionPageLoader]); WebView keeps its own
 * copy for the requests it sends. Like Chrome's auth cache it lasts for the
 * session, in memory only, per profile (incognito apart, and forgotten when
 * the last incognito tab closes). Only Basic is answered here: other
 * schemes are left to WebView.
 *
 * As in Chrome, once credentials have worked for a URL they are sent
 * without waiting for a challenge to everything under that URL's
 * directory on the same origin.
 */
internal object HttpAuthCache {
    class Credentials(val username: String, val password: String) {
        /** `Authorization: Basic ...`, UTF-8 as Chromium encodes it. */
        val basic: String
            get() = "Basic " + Base64.getEncoder().encodeToString("$username:$password".toByteArray(Charsets.UTF_8))
    }

    private class Entry(val credentials: Credentials) {
        /** "scheme://host:port/dir/" prefixes the credentials worked under. */
        val prefixes = LinkedHashSet<String>()
    }

    private val lock = Any()
    private val entries = HashMap<String, Entry>()
    private val partitions = WeakHashMap<Any, String>()

    fun partition(profileId: String, incognito: Boolean) = if (incognito) "$profileId|incognito" else profileId

    /** Which cache a WebView's requests use. */
    fun setPartition(view: Any, partition: String) = synchronized(lock) { partitions[view] = partition }

    fun partitionOf(view: Any, profileId: String): String = synchronized(lock) { partitions[view] } ?: profileId

    fun remember(partition: String, host: String, realm: String, credentials: Credentials) = synchronized(lock) {
        entries[key(partition, host, realm)] = Entry(credentials)
    }

    fun lookup(partition: String, host: String, realm: String): Credentials? =
        synchronized(lock) { entries[key(partition, host, realm)]?.credentials }

    /** Credentials to send unasked for [url]: the realm's whose prefix covers it. */
    fun preemptive(partition: String, url: String): Pair<String, Credentials>? = synchronized(lock) {
        val host = hostOf(url) ?: return null
        val prefix = "$partition|$host|"
        for ((k, e) in entries) {
            if (!k.startsWith(prefix)) continue
            if (e.prefixes.any { url.startsWith(it) }) return k.substring(prefix.length) to e.credentials
        }
        null
    }

    /** The credentials for [realm] answered [url]: send them for its directory from now on. */
    fun worked(partition: String, url: String, realm: String) {
        val host = hostOf(url) ?: return
        synchronized(lock) { entries[key(partition, host, realm)]?.prefixes?.add(directoryOf(url)) }
    }

    /** Forgets every incognito partition's credentials (the last incognito tab closed). */
    fun clearIncognito() = synchronized(lock) {
        entries.keys.removeAll { it.substringAfter('|').startsWith("incognito|") }
    }

    /** The realms of the Basic challenges in WWW-Authenticate [headers]. */
    fun basicRealms(headers: List<String>): List<String> =
        headers.flatMap { h ->
            Regex("(?i)(?:^|,)\\s*Basic(?:\\s+[^,]*?realm=(?:\"([^\"]*)\"|([^\\s,]+)))?").findAll(h)
                .map { it.groupValues[1].ifEmpty { it.groupValues[2] } }
                .toList()
        }

    internal fun directoryOf(url: String): String {
        val noQuery = url.substringBefore('#').substringBefore('?')
        val pathStart = noQuery.indexOf('/', noQuery.indexOf("://") + 3)
        if (pathStart < 0) return "$noQuery/"
        return noQuery.substring(0, noQuery.lastIndexOf('/') + 1)
    }

    private fun hostOf(url: String): String? = try {
        java.net.URI(url).host?.lowercase(java.util.Locale.ROOT)
    } catch (_: Exception) {
        null
    }

    private fun key(partition: String, host: String, realm: String) =
        "$partition|${host.lowercase(java.util.Locale.ROOT)}|$realm"
}
