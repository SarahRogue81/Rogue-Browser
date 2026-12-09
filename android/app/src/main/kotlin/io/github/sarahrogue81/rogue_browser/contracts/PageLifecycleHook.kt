package io.github.sarahrogue81.rogue_browser.contracts

import android.webkit.WebView

/**
 * Lifecycle hook invoked by RogueWebViewClient on navigation start and finish.
 * Used by extension bridges to inject content scripts, CSS, and chrome.* polyfills
 * without coupling M2 WebView code to M3 extension code.
 */
interface PageLifecycleHook {
    fun onPageStarted(
        webView: WebView,
        url: String,
        profileId: String,
    )

    fun onPageFinished(
        webView: WebView,
        url: String,
        profileId: String,
    )
}
