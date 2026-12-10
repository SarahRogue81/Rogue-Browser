package io.github.sarahrogue81.rogue_browser.extensions

import java.util.WeakHashMap

/**
 * The pages Rogue shows in place of a redirect it can't hand to WebView
 * (see [ExtensionPageLoader.redirectPage] and [ExtensionPageLoader.repost]).
 * In Chrome a redirect makes no document, so no content script runs for it;
 * [ExtensionScriptBridge] runs none in these pages either. (LanguageTool's
 * editor gets its text once, by an ID in the URL its sign-in page redirects
 * to the editor with: a content script on the stand-in took it first.)
 *
 * Keyed by WebView (weakly); [answered] is called from the request thread,
 * the rest from the main thread.
 */
internal object RedirectStandIns {
    /** WebView → URL answered with a stand-in whose page hasn't started. */
    private val answered = WeakHashMap<Any, String>()

    /** WebView → URL of the stand-in it's showing. */
    private val showing = WeakHashMap<Any, String>()

    /** [webView]'s request for [url] was answered with a stand-in page. */
    @Synchronized
    fun answered(webView: Any, url: String) {
        answered[webView] = withoutFragment(url)
    }

    /** A page started in [webView]: whether it's the stand-in answered for [url]. */
    @Synchronized
    fun started(webView: Any, url: String): Boolean {
        val key = withoutFragment(url)
        val standIn = answered.remove(webView) == key
        if (standIn) showing[webView] = key else showing.remove(webView)
        return standIn
    }

    /** Whether [webView]'s page at [url] is a stand-in. */
    @Synchronized
    fun isShowing(webView: Any, url: String): Boolean = showing[webView] == withoutFragment(url)

    private fun withoutFragment(url: String): String = url.substringBefore('#')
}
