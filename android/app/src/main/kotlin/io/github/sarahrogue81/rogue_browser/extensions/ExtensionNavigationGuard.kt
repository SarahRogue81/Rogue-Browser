package io.github.sarahrogue81.rogue_browser.extensions

import java.util.Locale
import java.util.WeakHashMap

/**
 * Remembers, per WebView, which `chrome-extension://` pages were opened
 * legitimately, so a web page cannot open an extension's private pages
 * (options, popup, ...) by navigating there with its `Referer` stripped.
 *
 * A top-level extension page is legitimate when the app loaded it (the user
 * typed it, or the popup or `chrome.tabs` opened it), when the extension's own
 * page navigated to it, or when the asset server allowed it under
 * `web_accessible_resources`. Once allowed, the URL stays allowed in that
 * WebView, so reload and back/forward keep working.
 *
 * Keys are WebViews (held weakly); typed as Any so the logic runs in JVM
 * unit tests. Called from the UI thread (loads) and WebView's background
 * request thread (intercepts), so all access is synchronized.
 */
internal class ExtensionNavigationGuard {
    private class ViewState {
        val allowedUrls = LinkedHashSet<String>()

        /** Extension whose page is the current top-level document, if any. */
        var mainFrameExtensionId: String? = null

        /** Extensions with a page in a frame of the current top-level document. */
        val framedExtensionIds = HashSet<String>()
    }

    private val states = WeakHashMap<Any, ViewState>()

    private fun state(view: Any): ViewState = states.getOrPut(view) { ViewState() }

    /** The app is about to load [url] itself (never a web page's doing). */
    fun allowAppNavigation(view: Any, url: String) {
        val key = navigationKey(url) ?: return
        synchronized(states) { remember(state(view), key) }
    }

    /** A top-level request for a non-extension URL: the extension page is gone. */
    fun noteWebMainFrame(view: Any) {
        synchronized(states) {
            val s = states[view] ?: return
            s.mainFrameExtensionId = null
            s.framedExtensionIds.clear()
        }
    }

    /** The asset server served a page of [extensionId] as a frame's document in [view]. */
    fun noteExtensionFrame(view: Any, extensionId: String) {
        synchronized(states) { state(view).framedExtensionIds.add(extensionId.lowercase(Locale.ROOT)) }
    }

    /** Whether a page of [extensionId] is in a frame of [view]'s current document. */
    fun hasExtensionFrame(view: Any, extensionId: String): Boolean =
        synchronized(states) { states[view]?.framedExtensionIds?.contains(extensionId.lowercase(Locale.ROOT)) == true }

    fun isAllowedMainFrame(view: Any, url: String): Boolean {
        val key = navigationKey(url) ?: return false
        return synchronized(states) { states[view]?.allowedUrls?.contains(key) == true }
    }

    fun mainFrameExtensionId(view: Any): String? =
        synchronized(states) { states[view]?.mainFrameExtensionId }

    /** The asset server served [url] as the top-level page of [view]. */
    fun recordMainFrame(view: Any, url: String, extensionId: String) {
        val key = navigationKey(url)
        synchronized(states) {
            val s = state(view)
            s.mainFrameExtensionId = extensionId.lowercase(Locale.ROOT)
            s.framedExtensionIds.clear()
            if (key != null) remember(s, key)
        }
    }

    private fun remember(s: ViewState, key: String) {
        s.allowedUrls.remove(key)
        s.allowedUrls.add(key)
        while (s.allowedUrls.size > MAX_URLS_PER_VIEW) {
            s.allowedUrls.remove(s.allowedUrls.first())
        }
    }

    companion object {
        private const val MAX_URLS_PER_VIEW = 128

        /**
         * Normalizes a chrome-extension URL for comparison: lowercase scheme
         * and host, "/" for an empty path, no fragment. Null for other schemes.
         */
        fun navigationKey(url: String): String? {
            val parts = ExtensionPatternMatcher.splitUrl(url) ?: return null
            if (parts.scheme != "chrome-extension") return null
            val host = parts.host?.lowercase(Locale.ROOT)?.ifEmpty { null } ?: return null
            val path = parts.path.ifEmpty { "/" }
            return "chrome-extension://$host$path" + (parts.query?.let { "?$it" } ?: "")
        }
    }
}
