package io.github.sarahrogue81.rogue_browser.extensions

import android.annotation.SuppressLint
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.webkit.ConsoleMessage
import android.webkit.JavascriptInterface
import android.webkit.RenderProcessGoneDetail
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject
import java.security.SecureRandom
import java.util.Locale

/** What Dart asks to run for one extension in one profile. */
internal data class BackgroundConfig(
    val extensionId: String,
    val version: String,
    val installPath: String,
    val serviceWorker: String,
    val isModule: Boolean,
    /** Events to fire once the worker has run, e.g. runtime.onInstalled. */
    val events: List<Pair<String, String>> = emptyList(),
)

/**
 * Runs extensions' background service workers.
 *
 * Android WebView cannot register a service worker for chrome-extension://,
 * so, like Chrome's MV2 background pages, each worker runs as the script of
 * a hidden extension page, `chrome-extension://<id>/_generated_background_page.html`,
 * one per extension and profile, for as long as the extension is enabled.
 * The page gets the extension-page `chrome` API (with a token, as any
 * extension page), plus the worker globals scripts expect
 * ([ExtensionBackgroundSupport]).
 *
 * Events (runtime.onInstalled, onStartup, alarms.onAlarm, ...) and runtime
 * messages are queued until the worker's top-level code has run, as Chrome
 * waits for a worker to start. API calls go to Dart over the extensions
 * channel of an attached Flutter engine.
 */
internal class ExtensionBackgroundHost(
    private val assetServer: ExtensionAssetServer,
    private val callers: ExtensionCallerRegistry = ExtensionCallerRegistry.shared,
) {
    private val main = Handler(Looper.getMainLooper())
    private val random = SecureRandom()
    private var appContext: Context? = null
    private val pages = HashMap<String, Page>()

    private fun key(profileId: String, extensionId: String) =
        "$profileId/${extensionId.lowercase(Locale.ROOT)}"

    fun attach(context: Context) {
        appContext = context.applicationContext
    }

    /** The engine behind [channel] went away: its workers have no one to call. */
    fun detach(channel: MethodChannel) = onMain {
        for (k in pages.filterValues { it.channel === channel }.keys) stop(k)
    }

    /**
     * Runs exactly [configs]' workers for [profileId]; others are stopped.
     * Their API calls go to Dart over [channel].
     */
    fun sync(profileId: String, configs: List<BackgroundConfig>, channel: MethodChannel) = onMain {
        val wanted = configs.associateBy { key(profileId, it.extensionId) }
        for (k in pages.keys.filter { it.startsWith("$profileId/") && it !in wanted }) {
            stop(k)
        }
        for ((k, config) in wanted) {
            val page = pages[k]
            if (page != null && (page.channel !== channel || page.config.version != config.version ||
                    page.config.installPath != config.installPath ||
                    page.config.serviceWorker != config.serviceWorker)
            ) {
                // Updated: Chrome reloads the extension.
                stop(k)
            }
            val running = pages[k] ?: start(profileId, config, channel) ?: continue
            for ((name, argsJson) in config.events) running.fire(name, argsJson)
        }
    }

    fun stopExtension(extensionId: String) = onMain {
        val suffix = "/" + extensionId.lowercase(Locale.ROOT)
        for (k in pages.keys.filter { it.endsWith(suffix) }) stop(k)
    }

    /** Restarts a worker (chrome.runtime.reload). */
    fun reload(profileId: String, extensionId: String) = onMain {
        val page = pages[key(profileId, extensionId)] ?: return@onMain
        val config = page.config.copy(events = emptyList())
        stop(page.key)
        start(profileId, config, page.channel)
    }

    /** A chrome.storage change, for the worker's storage.onChanged listeners. */
    fun storageChanged(profileId: String, extensionId: String, area: String, changesJson: String) = onMain {
        pages[key(profileId, extensionId)]?.storageChanged(extensionId, area, changesJson)
    }

    fun fireEvent(profileId: String, extensionId: String, name: String, argsJson: String) = onMain {
        pages[key(profileId, extensionId)]?.fire(name, argsJson)
    }

    /**
     * Delivers a runtime message to the worker's runtime.onMessage
     * listeners. [reply] gets `{kind: response|noResponse|noReceiver|error,
     * value|message}`.
     */
    fun dispatchMessage(
        profileId: String,
        extensionId: String,
        messageJson: String,
        senderJson: String,
        reply: (Map<String, Any?>) -> Unit,
    ) = onMain {
        val page = pages[key(profileId, extensionId)]
        if (page == null) {
            reply(mapOf("kind" to "noReceiver"))
        } else {
            page.deliverMessage(messageJson, senderJson, reply)
        }
    }

    fun isRunning(profileId: String, extensionId: String): Boolean = pages.containsKey(key(profileId, extensionId))

    private fun onMain(block: () -> Unit) {
        if (Looper.myLooper() == Looper.getMainLooper()) block() else main.post(block)
    }

    private fun stop(k: String) {
        pages.remove(k)?.destroy()
    }

    private fun start(profileId: String, config: BackgroundConfig, channel: MethodChannel): Page? {
        val context = appContext ?: return null
        return try {
            Page(context, profileId, config, channel).also { pages[it.key] = it }
        } catch (e: Exception) {
            Log.w(TAG, "Could not start background for ${config.extensionId}", e)
            null
        }
    }

    private fun newId(): String {
        val bytes = ByteArray(16)
        random.nextBytes(bytes)
        return bytes.joinToString("") { "%02x".format(it) }
    }

    @SuppressLint("SetJavaScriptEnabled", "JavascriptInterface")
    private inner class Page(
        context: Context,
        val profileId: String,
        val config: BackgroundConfig,
        val channel: MethodChannel,
    ) {
        val key = key(profileId, config.extensionId)
        val extensionId = config.extensionId.lowercase(Locale.ROOT)
        val url = "chrome-extension://$extensionId/${ExtensionBackgroundSupport.PAGE_PATH}"
        val webView = WebView(context)
        var ready = false
        var destroyed = false
        private val queued = mutableListOf<String>()
        private val replies = HashMap<String, (Map<String, Any?>) -> Unit>()

        init {
            ExtensionBackgroundSupport.registerHostView(webView, extensionId)
            webView.settings.javaScriptEnabled = true
            webView.settings.domStorageEnabled = true
            io.github.sarahrogue81.rogue_browser.webview.BrowserIdentity.apply(
                webView.settings,
                io.github.sarahrogue81.rogue_browser.webview.RogueWebViewController.DEFAULT_DESKTOP_USER_AGENT,
                context,
            )
            webView.addJavascriptInterface(Bridge(), "__rogueNative")
            webView.webViewClient = object : WebViewClient() {
                override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest): WebResourceResponse? =
                    assetServer.intercept(view, request, profileId)

                override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean =
                    request.url.toString() != url

                override fun onReceivedHttpError(
                    view: WebView,
                    request: WebResourceRequest,
                    errorResponse: WebResourceResponse,
                ) {
                    val status = "${errorResponse.statusCode} ${errorResponse.reasonPhrase ?: ""}".trim()
                    // Who asked: what decides a 403 from the asset server.
                    val from = DnrRequestInterceptor.initiatorFromHeaders(request.requestHeaders)
                    reportLoadFailure(request.url.toString(), if (from != null) "$status; requested by $from" else status)
                }

                override fun onReceivedError(
                    view: WebView,
                    request: WebResourceRequest,
                    error: android.webkit.WebResourceError,
                ) {
                    reportLoadFailure(request.url.toString(), error.description?.toString() ?: "error ${error.errorCode}")
                }

                override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
                    // Like a crashed worker: start it again on its next event.
                    main.post {
                        if (pages[key] === this@Page) {
                            stop(key)
                            start(profileId, config.copy(events = emptyList()), channel)
                        }
                    }
                    return true
                }
            }
            webView.webChromeClient = object : WebChromeClient() {
                override fun onConsoleMessage(message: ConsoleMessage): Boolean {
                    Log.d(TAG, "[$extensionId] ${message.message()} (${message.sourceId()}:${message.lineNumber()})")
                    // For the Errors view on the extensions page, as in Chrome:
                    // console.error, uncaught exceptions and failed loads.
                    if (message.messageLevel() == ConsoleMessage.MessageLevel.ERROR) {
                        reportError(message.message(), message.sourceId(), message.lineNumber())
                    }
                    return true
                }
            }
            assetServer.onAppNavigation(webView, url)
            webView.loadUrl(url)
            // A worker that never finishes starting holds its events and
            // messages forever: say so where Chrome would.
            main.postDelayed({
                if (!destroyed && !ready && pages[key] === this) {
                    reportError(
                        "Service worker registration failed: the service worker didn't finish " +
                            "starting within ${START_TIMEOUT_MS / 1000} seconds.",
                        "chrome-extension://$extensionId/${config.serviceWorker}",
                        0,
                    )
                }
            }, START_TIMEOUT_MS)
        }

        /** For the Errors view on the extensions page (see ExtensionErrorLog). */
        fun reportError(message: String, source: String, line: Int) {
            if (destroyed) return
            channel.invokeMethod(
                "onExtensionError",
                mapOf(
                    "profileId" to profileId,
                    "extensionId" to extensionId,
                    "message" to message,
                    "source" to source,
                    "line" to line,
                    "context" to url,
                ),
            )
        }

        private fun reportLoadFailure(requestUrl: String, reason: String) {
            val what = if (requestUrl == url) "the service worker's page" else requestUrl
            reportError("Service worker registration failed: couldn't load $what ($reason).", requestUrl, 0)
        }

        fun fire(name: String, argsJson: String) {
            run(
                "window.__rogueFireExtensionEvent && window.__rogueFireExtensionEvent(" +
                    JSONObject.quote(name) + ", " + argsJson + ");",
            )
        }

        fun storageChanged(extensionId: String, area: String, changesJson: String) {
            run(
                "window.__rogueStorageChanged && window.__rogueStorageChanged(" +
                    JSONObject.quote(extensionId.lowercase(java.util.Locale.ROOT)) + ", " +
                    JSONObject.quote(area) + ", " + changesJson + ");",
            )
        }

        fun deliverMessage(messageJson: String, senderJson: String, reply: (Map<String, Any?>) -> Unit) {
            val replyId = newId()
            replies[replyId] = reply
            // A listener that promised an answer and never gave one: Chrome
            // closes the channel when the worker stops; give up after 5 min.
            main.postDelayed({ replies.remove(replyId)?.invoke(mapOf("kind" to "noResponse")) }, REPLY_TIMEOUT_MS)
            run(
                "window.__rogueDeliverRuntimeMessage ? window.__rogueDeliverRuntimeMessage(" +
                    JSONObject.quote(replyId) + ", " + messageJson + ", " + senderJson + ") : " +
                    "window.__rogueNative.postRuntimeReply(" + JSONObject.quote(replyId) + ", 'noReceiver', null);",
            )
        }

        private fun run(js: String) {
            if (destroyed) return
            if (ready) webView.evaluateJavascript(js, null) else queued.add(js)
        }

        fun destroy() {
            destroyed = true
            for (r in replies.values) r(mapOf("kind" to "noReceiver"))
            replies.clear()
            queued.clear()
            try {
                webView.stopLoading()
                webView.destroy()
            } catch (_: Exception) {
            }
        }

        private fun answer(requestId: String, value: Any?, error: String?) {
            if (destroyed) return
            val result = if (error == null) jsLiteral(value) else "null"
            val err = error?.let { JSONObject.quote(it) } ?: "null"
            webView.evaluateJavascript(
                "window.__rogueResolveExtensionCall && window.__rogueResolveExtensionCall(" +
                    JSONObject.quote(requestId) + ", " + result + ", " + err + ");",
                null,
            )
        }

        inner class Bridge {
            @JavascriptInterface
            fun postExtensionCall(token: String?, requestId: String?, namespace: String?, method: String?, argsJson: String?) {
                main.post {
                    if (destroyed) return@post
                    val caller = callers.resolve(webView, token, ExtensionCallerRegistry.Kind.EXTENSION_PAGE)
                        ?: return@post
                    if (caller.extensionId != extensionId) return@post
                    val id = requestId ?: return@post
                    if (namespace == ChromeShimSupport.SIZE_NAMESPACE) return@post
                    if (namespace == ContentScriptModuleLoader.RESOURCE_NAMESPACE) {
                        val url = try { org.json.JSONObject(argsJson ?: "{}").optString("url") } catch (_: Exception) { "" }
                        ContentScriptModuleLoader.resourceAsync(caller.pageUrl, url) { resource ->
                            main.post { answer(id, resource?.toAnswer(), if (resource == null) "Failed to fetch" else null) }
                        }
                        return@post
                    }
                    channel.invokeMethod(
                        "onBackgroundApiCall",
                        mapOf(
                            "profileId" to profileId,
                            "extensionId" to extensionId,
                            "pageUrl" to caller.pageUrl,
                            "namespace" to (namespace ?: ""),
                            "method" to (method ?: ""),
                            "argsJson" to (argsJson ?: "{}"),
                        ),
                        object : MethodChannel.Result {
                            override fun success(result: Any?) = answer(id, result, null)
                            override fun error(code: String, message: String?, details: Any?) =
                                answer(id, null, message ?: code)
                            override fun notImplemented() = answer(id, null, "Not supported")
                        },
                    )
                }
            }

            /** The worker's answer to a runtime message (see deliverMessage). */
            @JavascriptInterface
            fun postRuntimeReply(replyId: String?, kind: String?, payload: String?) {
                main.post {
                    val reply = replies.remove(replyId ?: return@post) ?: return@post
                    reply(
                        when (kind) {
                            "response" -> mapOf("kind" to "response", "valueJson" to (payload ?: "null"))
                            "error" -> mapOf("kind" to "error", "message" to (payload ?: "Error"))
                            "noReceiver" -> mapOf("kind" to "noReceiver")
                            else -> mapOf("kind" to "noResponse")
                        },
                    )
                }
            }

            /** The worker's top-level code has run: deliver what was queued. */
            @JavascriptInterface
            fun backgroundReady() {
                main.post {
                    if (destroyed || ready) return@post
                    ready = true
                    for (js in queued) webView.evaluateJavascript(js, null)
                    queued.clear()
                }
            }
        }
    }

    companion object {
        private const val TAG = "RogueExtBackground"
        private const val REPLY_TIMEOUT_MS = 5 * 60 * 1000L
        private const val START_TIMEOUT_MS = 10_000L

        /** A JavaScript literal for a value from Dart (maps, lists, scalars). */
        fun jsLiteral(value: Any?): String = when (value) {
            null -> "null"
            is String -> JSONObject.quote(value)
            is Map<*, *> -> JSONObject(value).toString()
            is List<*> -> JSONArray(value).toString()
            else -> JSONObject.wrap(value)?.toString() ?: "null"
        }
    }
}
