package io.github.sarahrogue81.rogue_browser.extensions

import android.os.Handler
import android.os.Looper

/**
 * How many requests each extension's `declarativeNetRequest` rules acted on
 * in each tab, as Chrome's ActionTracker counts them: every block, redirect
 * or upgrade (allow rules take no action and aren't counted), reset when the
 * tab starts a new page. Dart shows the count as the extension's badge when
 * it asked for that (`setExtensionActionOptions`).
 *
 * Counts go to Dart ("onDnrActionCounts") in batches, as the latest count
 * for each tab and extension, so a page that blocks hundreds of requests
 * sends a few updates rather than hundreds.
 */
object DnrActionCounter {
    private data class Key(val profileId: String, val appTabId: String, val extensionId: String)

    private val counts = HashMap<Key, Int>()
    private val dirty = LinkedHashSet<Key>()
    private var flushScheduled = false
    private val mainHandler by lazy { Handler(Looper.getMainLooper()) }

    /** Sends a batch to Dart; set while the extension channel is attached. */
    @Volatile
    var sink: ((updates: List<Map<String, Any?>>) -> Unit)? = null

    /** For tests: batches are delivered at once instead of on the main thread. */
    @Volatile
    internal var flushNow: Boolean = false

    /** For tests: forgets every count. */
    internal fun reset() {
        synchronized(counts) {
            counts.clear()
            dirty.clear()
        }
    }

    /** The tab [appTabId] started loading a new page: its counts start again. */
    fun onNewPage(profileId: String, appTabId: String) {
        synchronized(counts) {
            val stale = counts.keys.filter { it.profileId == profileId && it.appTabId == appTabId }
            if (stale.isEmpty()) return
            for (key in stale) {
                counts[key] = 0
                dirty.add(key)
            }
        }
        schedule()
    }

    /** A rule of [extensionId] blocked, redirected or upgraded a request of the tab [appTabId]. */
    fun record(profileId: String, appTabId: String, extensionId: String) {
        val key = Key(profileId, appTabId, extensionId)
        synchronized(counts) {
            counts[key] = (counts[key] ?: 0) + 1
            dirty.add(key)
        }
        schedule()
    }

    /** The tab is gone: nothing more to send for it. */
    fun forgetTab(appTabId: String) {
        synchronized(counts) {
            counts.keys.removeAll { it.appTabId == appTabId }
            dirty.removeAll { it.appTabId == appTabId }
        }
    }

    internal fun countFor(profileId: String, appTabId: String, extensionId: String): Int =
        synchronized(counts) { counts[Key(profileId, appTabId, extensionId)] ?: 0 }

    private fun schedule() {
        if (flushNow) {
            flush()
            return
        }
        synchronized(counts) {
            if (flushScheduled) return
            flushScheduled = true
        }
        mainHandler.postDelayed(::flush, FLUSH_DELAY_MS)
    }

    private fun flush() {
        val batch = synchronized(counts) {
            flushScheduled = false
            val out = dirty.map {
                mapOf(
                    "profileId" to it.profileId,
                    "appTabId" to it.appTabId,
                    "extensionId" to it.extensionId,
                    "count" to (counts[it] ?: 0),
                )
            }
            dirty.clear()
            // A tab's zeroed counts have been sent: no need to keep them.
            counts.entries.removeAll { it.value == 0 }
            out
        }
        if (batch.isNotEmpty()) sink?.invoke(batch)
    }

    private const val FLUSH_DELAY_MS = 250L
}
