package io.github.sarahrogue81.rogue_browser.contracts

import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView

/**
 * Synchronous request interception hook evaluated in WebViewClient.shouldInterceptRequest.
 * Implementations MUST be thread-safe and never await Dart platform channels, because
 * Android WebView invokes shouldInterceptRequest on a background thread. Blocking network
 * I/O is allowed: that is what WebView expects of a hook that serves the response itself.
 */
interface WebRequestHook {
    fun intercept(
        webView: WebView,
        request: WebResourceRequest,
        profileId: String,
    ): WebResourceResponse?

    /**
     * The app itself is about to load [url] in [webView] (user navigation,
     * extension popup, `chrome.tabs`), as opposed to a page navigating.
     * Called on the UI thread before `WebView.loadUrl`.
     */
    fun onAppNavigation(webView: WebView, url: String) {}
}
