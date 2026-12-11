package io.github.sarahrogue81.rogue_browser.webview

import android.annotation.SuppressLint
import android.app.Activity
import android.app.PictureInPictureParams
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.print.PrintManager
import android.util.Rational
import android.view.KeyEvent
import android.view.View
import android.view.ViewGroup
import android.webkit.CookieManager
import android.webkit.HttpAuthHandler
import android.webkit.JavascriptInterface
import android.webkit.URLUtil
import android.webkit.WebSettings
import android.webkit.WebView
import androidx.webkit.JavaScriptReplyProxy
import androidx.webkit.ScriptHandler
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature
import io.github.sarahrogue81.rogue_browser.contracts.PageLifecycleHook
import io.github.sarahrogue81.rogue_browser.extensions.ContentScriptBootstrap
import io.github.sarahrogue81.rogue_browser.extensions.ChromeShimSupport
import io.github.sarahrogue81.rogue_browser.extensions.ExtensionContextMenus
import io.github.sarahrogue81.rogue_browser.extensions.ContentScriptModuleLoader
import io.github.sarahrogue81.rogue_browser.extensions.ExtensionScriptBridge
import io.github.sarahrogue81.rogue_browser.extensions.UserStyleSheets
import io.github.sarahrogue81.rogue_browser.extensions.ExtensionScriptInjector
import io.github.sarahrogue81.rogue_browser.extensions.WebRequestObserver
import io.github.sarahrogue81.rogue_browser.extensions.FormPostBodies
import io.github.sarahrogue81.rogue_browser.extensions.HttpAuthCache
import io.github.sarahrogue81.rogue_browser.extensions.ExtensionPageLoader
import io.github.sarahrogue81.rogue_browser.extensions.CwsInstallShim
import io.github.sarahrogue81.rogue_browser.extensions.ExtensionCallerRegistry
import io.github.sarahrogue81.rogue_browser.contracts.WebRequestHook
import io.github.sarahrogue81.rogue_browser.media.MediaSessionCoordinator
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.platform.PlatformView
import org.json.JSONObject
import org.json.JSONTokener
import java.io.File

@SuppressLint("SetJavaScriptEnabled")
class RogueWebViewController(
    private val context: Context,
    private val messenger: BinaryMessenger,
    /** Flutter's view ID, or -1 for a window [createChildWindow] made, until [bind]. */
    viewId: Int,
    val tabId: String,
    initialProfileId: String,
    initialIncognito: Boolean,
    initialUrl: String,
    initialUserAgent: String,
    val isPwa: Boolean,
    private val activityProvider: () -> Activity?,
    private val webRequestHookProvider: () -> WebRequestHook?,
    private val pageLifecycleHookProvider: () -> PageLifecycleHook?,
    onDisposed: () -> Unit,
    /**
     * Whether window.open opens a new tab (see [createChildWindow]); when
     * false, the opened page loads in this WebView instead.
     */
    private val supportsNewWindows: Boolean = false,
    /**
     * An extension's toolbar popup: laid out as wide as the view at 100%,
     * never zoomed. With the tab settings, WebView zooms in when the view
     * grows to the size the popup's page asked for.
     */
    private val isExtensionPopup: Boolean = false,
    /** The origins whose sound is muted (see [SiteMute]). */
    initialMutedSites: List<String> = emptyList(),
) : PlatformView, MethodChannel.MethodCallHandler, EventChannel.StreamHandler {
    /** The origins whose sound is muted (see [SiteMute]). */
    private var mutedSites: List<String> = initialMutedSites
    private var siteMuteScript: ScriptHandler? = null


    private val mainHandler = Handler(Looper.getMainLooper())
    private val moduleExecutor = java.util.concurrent.Executors.newSingleThreadExecutor()
    var viewId: Int = viewId
        private set
    private var methodChannel: MethodChannel? = null
    private var eventChannel: EventChannel? = null

    /** Called once disposed; the factory replaces it when it adopts a child window. */
    var onDisposed: () -> Unit = onDisposed

    /** Events emitted before Dart listened (a child window loads before its tab exists). */
    private val earlyEvents = ArrayList<Map<String, Any?>>()
    private var everListened = false

    @Volatile
    private var userAgent: String = initialUserAgent

    init {
        synchronized(live) { live.add(this) }
    }

    // Declared before init, which installs content-script isolation and the
    // Chrome Web Store shim: an initializer further down would run after
    // init, leaving callers null there and resetting these flags.
    private val callers = ExtensionCallerRegistry.shared
    private var contentScriptIsolation = false
    private var cwsShimInstalled = false

    /** Chrome Web Store calls waiting for Dart, by the request ID Dart sees. */
    private val pendingCwsCalls = object : LinkedHashMap<String, Pair<String, JavaScriptReplyProxy>>() {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, Pair<String, JavaScriptReplyProxy>>?) =
            size > 64
    }
    private var cwsCallSeq = 0

    @Volatile
    private var profileId: String = initialProfileId

    @Volatile
    private var incognito: Boolean = initialIncognito

    @Volatile
    private var eventSink: EventChannel.EventSink? = null

    @Volatile
    private var disposed: Boolean = false

    /** The page a selection is printed from, kept until the next print or dispose. */
    private var printSelection: WebView? = null

    val webView: WebView = RogueWebView(context)

    private val mediaSessionCoordinator = MediaSessionCoordinator(
        context = context,
        controlAction = { action ->
            mainHandler.post {
                if (!disposed) {
                    webView.evaluateJavascript(PageIdentity.mediaControlJs(action), null)
                }
            }
        },
        onStateChanged = { state ->
            emitEvent(
                mapOf(
                    "type" to "onMediaStateChanged",
                    "state" to state,
                ),
            )
        },
    )

    private val chromeClient = RogueWebChromeClient(
        activityProvider = { resolveActivity() },
        mediaSessionCoordinator = mediaSessionCoordinator,
        emitEvent = { event -> emitEvent(event) },
        createWindow = if (supportsNewWindows) {
            { isDialog, isUserGesture -> createChildWindow(isDialog, isUserGesture) }
        } else {
            null
        },
    )

    /** HTTP authentication waiting for the user's answer, by request id (main thread). */
    private class PendingAuth(val handler: HttpAuthHandler, val host: String, val realm: String)

    private val pendingAuth = HashMap<String, PendingAuth>()

    /** chrome.scripting.executeScript calls waiting for their script's result, by result id (main thread). */
    private class PendingInjection(val extensionId: String, val result: MethodChannel.Result)

    private val pendingInjections = HashMap<String, PendingInjection>()
    private var injectionSeq = 0

    /** The page went away before an injected script answered (Chrome's error for it). */
    private fun failPendingInjections() {
        if (pendingInjections.isEmpty()) return
        val pending = pendingInjections.values.toList()
        pendingInjections.clear()
        for (p in pending) p.result.error("injection", "Frame with ID 0 was removed.", null)
    }

    private val webViewClient = RogueWebViewClient(
        profileIdProvider = { profileId },
        webRequestHookProvider = webRequestHookProvider,
        pageLifecycleHookProvider = pageLifecycleHookProvider,
        emitEvent = { event ->
            if (event["type"] == "onPageStarted") failPendingInjections()
            emitEvent(event)
        },
        onHttpAuthRequest = { handler, host, realm, origin -> askForHttpAuth(handler, host, realm, origin) },
    )

    /**
     * Shows Chrome's "Sign in" dialog (in Flutter) for a challenge WebView
     * received; answered by "respondHttpAuth". Credentials the user gives
     * also go to [HttpAuthCache] for the requests Rogue sends itself.
     */
    private fun askForHttpAuth(handler: HttpAuthHandler, host: String, realm: String, origin: String?) {
        if (disposed) {
            handler.cancel()
            return
        }
        val id = java.util.UUID.randomUUID().toString()
        pendingAuth[id] = PendingAuth(handler, host, realm)
        emitEvent(
            mapOf(
                "type" to "onHttpAuthRequest",
                "requestId" to id,
                "host" to host,
                "realm" to realm,
                "origin" to origin,
            ),
        )
    }

    init {
        if (viewId >= 0) bind(viewId)
        // A tab's requests are chrome.webRequest events (a popup is no tab).
        if (tabId.isNotEmpty() && !isExtensionPopup) WebRequestObserver.registerTab(webView, tabId)

        webView.layoutParams = ViewGroup.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT,
            ViewGroup.LayoutParams.MATCH_PARENT,
        )

        @Suppress("DEPRECATION")
        webView.settings.apply {
            javaScriptEnabled = true
            domStorageEnabled = true
            databaseEnabled = true
            mediaPlaybackRequiresUserGesture = false
            mixedContentMode = WebSettings.MIXED_CONTENT_COMPATIBILITY_MODE
            useWideViewPort = true
            loadWithOverviewMode = true
            setSupportZoom(true)
            builtInZoomControls = true
            displayZoomControls = false
            javaScriptCanOpenWindowsAutomatically = true
            setSupportMultipleWindows(true)
            allowContentAccess = true
            allowFileAccess = false
            if (isExtensionPopup) {
                useWideViewPort = false
                loadWithOverviewMode = false
                setSupportZoom(false)
                builtInZoomControls = false
            }
        }
        ExtensionPageLoader.rememberUserAgent(
            webView,
            BrowserIdentity.apply(webView.settings, initialUserAgent, context),
        )
        HttpAuthCache.setPartition(webView, HttpAuthCache.partition(profileId, incognito))

        CookieManager.getInstance().apply {
            setAcceptCookie(true)
            setAcceptThirdPartyCookies(webView, !incognito)
        }

        webView.webChromeClient = chromeClient
        webView.webViewClient = webViewClient

        // Chrome's context menu has extensions' items; an extension's popup
        // and incognito (where extensions are off by default) have none.
        if (!isExtensionPopup) {
            (webView as RogueWebView).onBrowserShortcut = { command ->
                emitEvent(mapOf("type" to "onBrowserShortcut", "command" to command))
            }
            webView.selectionMenu = ExtensionSelectionMenu(
                webView = webView,
                items = { if (incognito) emptyList() else ExtensionContextMenus.itemsFor(profileId) },
                onClick = { item, selectionText, editable ->
                    emitEvent(
                        mapOf(
                            "type" to "onExtensionMenuItemClicked",
                            "extensionId" to item.extensionId,
                            "itemKey" to item.key,
                            "pageUrl" to webView.url,
                            "selectionText" to selectionText,
                            "editable" to editable,
                        ),
                    )
                },
            )
        }

        webView.setFindListener { activeMatchOrdinal, numberOfMatches, isDoneCounting ->
            emitEvent(
                mapOf(
                    "type" to "onFindResult",
                    "activeMatchOrdinal" to activeMatchOrdinal,
                    "numberOfMatches" to numberOfMatches,
                    "isDoneCounting" to isDoneCounting,
                ),
            )
        }

        webView.setDownloadListener { url, userAgent, contentDisposition, mimetype, contentLength ->
            if (RogueWebViewClient.isCwsCrxUrl(url)) {
                val extId = RogueWebViewClient.extractExtensionId(url) ?: ""
                emitEvent(
                    mapOf(
                        "type" to "onCwsInstallRequested",
                        "extensionId" to extId,
                        "crxUrl" to url,
                        "pageUrl" to webView.url,
                    ),
                )
            } else {
                val guessed = URLUtil.guessFileName(url, contentDisposition, mimetype)
                emitEvent(
                    mapOf(
                        "type" to "onDownloadRequested",
                        "url" to url,
                        "suggestedFilename" to guessed,
                        "mimeType" to mimetype,
                        "contentDisposition" to contentDisposition,
                        "contentLength" to if (contentLength >= 0) contentLength else null,
                        "userAgent" to userAgent,
                    ),
                )
            }
        }

        webView.addJavascriptInterface(NativeJsBridge(), PageIdentity.BRIDGE_NAME)
        // First, so the bridge is gone and window.chrome is Chrome's before
        // any other script runs.
        installPageIdentity()
        installSiteMute()
        installContentScriptIsolation()
        installCwsShim()
        installPageContextMenu()

        if (PageSource.isViewSource(initialUrl)) {
            loadViewSource(initialUrl)
        } else if (initialUrl.isNotBlank() && initialUrl != "about:blank") {
            webRequestHookProvider()?.onAppNavigation(webView, initialUrl)
            webView.loadUrl(initialUrl)
        }
    }

    override fun getView(): View = webView

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
        if (!everListened && events != null) {
            everListened = true
            for (e in earlyEvents) events.success(e)
            earlyEvents.clear()
        }
    }

    /** Connects this controller to Flutter's view [id]: its method and event channels. */
    fun bind(id: Int) {
        if (methodChannel != null) return
        viewId = id
        methodChannel = MethodChannel(messenger, "rogue_browser/webview/$id").also { it.setMethodCallHandler(this) }
        eventChannel = EventChannel(messenger, "rogue_browser/webview/$id/events").also { it.setStreamHandler(this) }
    }

    /**
     * window.open: a new WebView, set up like this one (profile, incognito,
     * user agent, request and page hooks), for WebView to load the opened
     * page into, so it keeps its opener (window.opener, the handle
     * window.open returned, postMessage). It waits in [PendingWindows] until
     * Dart opens a tab for it (the onCreateWindow event).
     */
    private fun createChildWindow(isDialog: Boolean, isUserGesture: Boolean): WebView? {
        if (disposed) return null
        val child = RogueWebViewController(
            context = context,
            messenger = messenger,
            viewId = -1,
            tabId = "",
            initialProfileId = profileId,
            initialIncognito = incognito,
            initialUrl = "about:blank",
            initialUserAgent = userAgent,
            isPwa = false,
            activityProvider = activityProvider,
            webRequestHookProvider = webRequestHookProvider,
            pageLifecycleHookProvider = pageLifecycleHookProvider,
            onDisposed = {},
            supportsNewWindows = true,
            initialMutedSites = mutedSites,
        )
        val windowId = PendingWindows.park(child)
        emitEvent(
            mapOf(
                "type" to "onCreateWindow",
                "windowId" to windowId,
                "isDialog" to isDialog,
                "isUserGesture" to isUserGesture,
            ),
        )
        return child.webView
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (disposed && call.method != "dispose") {
            result.error("DISPOSED", "WebView($viewId) has been disposed", null)
            return
        }

        when (call.method) {
            "loadUrl" -> {
                val url = call.argument<String>("url")
                if (url.isNullOrBlank()) {
                    result.error("INVALID_ARGS", "url is required", null)
                    return
                }
                if (PageSource.isViewSource(url)) {
                    loadViewSource(url)
                    result.success(null)
                    return
                }
                val headers = call.argument<Map<String, String>>("headers")
                webRequestHookProvider()?.onAppNavigation(webView, url)
                if (!headers.isNullOrEmpty()) {
                    webView.loadUrl(url, headers)
                } else {
                    webView.loadUrl(url)
                }
                result.success(null)
            }
            "reload" -> {
                webView.reload()
                result.success(null)
            }
            "focusPage" -> {
                (webView as RogueWebView).focusPage()
                result.success(null)
            }
            "setMutedSites" -> {
                mutedSites = (call.argument<List<*>>("sites") ?: emptyList<Any>())
                    .filterIsInstance<String>()
                installSiteMute()
                webView.evaluateJavascript(SiteMute.updateJs(mutedSites), null)
                result.success(null)
            }
            "captureVisibleTab" -> {
                // What the tab shows, as a JPEG at most 1600 px wide: for
                // "Search this tab with image search", as Chrome sends one.
                val w = webView.width
                val h = webView.height
                if (w <= 0 || h <= 0) {
                    result.success(null)
                    return
                }
                val scale = minOf(1f, 1600f / w)
                val bitmap = android.graphics.Bitmap.createBitmap(
                    (w * scale).toInt().coerceAtLeast(1),
                    (h * scale).toInt().coerceAtLeast(1),
                    android.graphics.Bitmap.Config.ARGB_8888,
                )
                val canvas = android.graphics.Canvas(bitmap)
                canvas.scale(scale, scale)
                canvas.translate(-webView.scrollX.toFloat(), -webView.scrollY.toFloat())
                webView.draw(canvas)
                val out = java.io.ByteArrayOutputStream()
                bitmap.compress(android.graphics.Bitmap.CompressFormat.JPEG, 85, out)
                bitmap.recycle()
                result.success(out.toByteArray())
            }
            "reloadBypassingCache" -> {
                (webView as RogueWebView).reloadBypassingCache()
                result.success(null)
            }
            "stopLoading" -> {
                webView.stopLoading()
                result.success(null)
            }
            "goBack" -> {
                if (webView.canGoBack()) {
                    webView.goBack()
                }
                result.success(null)
            }
            "goForward" -> {
                if (webView.canGoForward()) {
                    webView.goForward()
                }
                result.success(null)
            }
            "dispatchExtensionMessage" -> {
                val extensionId = call.argument<String>("extensionId") ?: ""
                val messageJson = call.argument<String>("messageJson") ?: "null"
                dispatchExtensionMessage(extensionId, messageJson) { result.success(it) }
            }
            "respondCwsCall" -> {
                respondCwsCall(
                    call.argument<String>("requestId") ?: "",
                    call.argument<Any?>("result"),
                    call.argument<String>("error"),
                )
                result.success(null)
            }
            "evaluateJavascript" -> {
                val script = call.argument<String>("script") ?: ""
                webView.evaluateJavascript(script) { value ->
                    result.success(value)
                }
            }
            "setUserAgent" -> {
                val requested = call.argument<String>("userAgent") ?: DEFAULT_DESKTOP_USER_AGENT
                userAgent = requested
                ExtensionPageLoader.rememberUserAgent(
                    webView,
                    BrowserIdentity.apply(webView.settings, requested, context),
                )
                result.success(null)
            }
            "setProfileContext" -> {
                val newProfileId = call.argument<String>("profileId") ?: profileId
                val newIncognito = call.argument<Boolean>("incognito") ?: false
                profileId = newProfileId
                incognito = newIncognito
                HttpAuthCache.setPartition(webView, HttpAuthCache.partition(newProfileId, newIncognito))
                CookieManager.getInstance().setAcceptThirdPartyCookies(webView, !newIncognito)
                result.success(null)
            }
            "findAllAsync" -> {
                val query = call.argument<String>("query") ?: ""
                webView.findAllAsync(query)
                result.success(null)
            }
            "findNext" -> {
                val forward = call.argument<Boolean>("forward") ?: true
                webView.findNext(forward)
                result.success(null)
            }
            "clearMatches" -> {
                webView.clearMatches()
                result.success(null)
            }
            "printPage" -> {
                val activity = resolveActivity()
                if (activity == null) {
                    result.error("NO_ACTIVITY", "Cannot print without an attached Activity", null)
                    return
                }
                val jobName = call.argument<String>("jobName")?.takeIf { it.isNotBlank() }
                    ?: webView.title?.takeIf { it.isNotBlank() }
                    ?: "Rogue Browser"
                val printManager = activity.getSystemService(Context.PRINT_SERVICE) as? PrintManager
                if (printManager == null) {
                    result.error("UNAVAILABLE", "PrintManager service unavailable", null)
                    return
                }
                // With text selected, only the selection, as the user asked;
                // otherwise the page.
                webView.evaluateJavascript(PrintSelection.SELECTION_HTML_JS) { value ->
                    if (disposed) {
                        result.success(null)
                        return@evaluateJavascript
                    }
                    val html = PrintSelection.decode(value)
                    if (html == null) {
                        printManager.print(jobName, webView.createPrintDocumentAdapter(jobName), null)
                    } else {
                        printSelection?.destroy()
                        printSelection = PrintSelection.print(
                            activity,
                            printManager,
                            jobName,
                            PrintSelection.document(html, webView.title),
                            webView.url,
                        )
                    }
                    result.success(null)
                }
            }
            "restorePageMenuSelection" -> {
                (webView as RogueWebView).restorePageMenuSelection { result.success(null) }
            }
            "keepSelectionForMenu" -> {
                val hadKeyboard = webView.hasFocus()
                if (hadKeyboard) (webView as RogueWebView).savePageMenuSelection()
                result.success(hadKeyboard)
            }
            "sendEditKey" -> {
                val key = PageContextMenu.editKey(call.argument<String>("command") ?: "")
                if (key != null) {
                    webView.requestFocus()
                    dispatchCtrlKey(key.first, shift = key.second)
                }
                result.success(key != null)
            }
            "execEditCommand" -> {
                val command = call.argument<String>("command") ?: ""
                handleEditCommand(command)
                result.success(null)
            }
            "saveWebArchive" -> {
                val filePath = call.argument<String>("filePath")
                if (filePath.isNullOrBlank()) {
                    result.error("INVALID_ARGS", "filePath is required", null)
                    return
                }
                File(filePath).parentFile?.mkdirs()
                webView.saveWebArchive(filePath, false) { savedPath ->
                    result.success(savedPath)
                }
            }
            "captureHtml" -> {
                webView.evaluateJavascript(
                    "(function(){return document.documentElement?document.documentElement.outerHTML:'';})();",
                ) { raw ->
                    val decoded = decodeEvaluateJsString(raw)
                    result.success(decoded)
                }
            }
            "enterPip" -> {
                val activity = resolveActivity()
                if (activity == null) {
                    result.success(false)
                    return
                }
                val entered = try {
                    val params = PictureInPictureParams.Builder()
                        .setAspectRatio(Rational(16, 9))
                        .build()
                    activity.enterPictureInPictureMode(params)
                } catch (_: Exception) {
                    false
                }
                if (entered) {
                    mediaSessionCoordinator.setInPip(true)
                }
                result.success(entered)
            }
            "respondExtensionMessage" -> {
                val requestId = call.argument<String>("requestId") ?: ""
                val responseValue = call.argument<Any?>("result")
                val error = call.argument<String>("error")
                respondExtensionCall(requestId, responseValue, error)
                result.success(null)
            }
            "executeExtensionScript" -> executeExtensionScript(call, result)
            "injectExtensionCss" -> injectExtensionCss(call, result)
            "respondHttpAuth" -> {
                val pending = pendingAuth.remove(call.argument<String>("requestId") ?: "")
                val username = call.argument<String>("username")
                val password = call.argument<String>("password")
                if (pending != null) {
                    if (username == null || password == null) {
                        pending.handler.cancel()
                    } else {
                        HttpAuthCache.remember(
                            HttpAuthCache.partition(profileId, incognito),
                            pending.host,
                            pending.realm,
                            HttpAuthCache.Credentials(username, password),
                        )
                        pending.handler.proceed(username, password)
                    }
                }
                result.success(null)
            }
            "dispose" -> {
                dispose()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        return chromeClient.handleActivityResult(requestCode, resultCode, data)
    }

    fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ): Boolean {
        return chromeClient.handleRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    fun onPictureInPictureModeChanged(isInPip: Boolean) {
        mediaSessionCoordinator.setInPip(isInPip)
    }

    fun hasActiveVideo(): Boolean = mediaSessionCoordinator.hasActiveVideo()

    override fun dispose() {
        printSelection?.destroy()
        printSelection = null
        if (disposed) return
        disposed = true
        WebRequestObserver.unregisterTab(webView)
        moduleExecutor.shutdownNow()
        for (p in pendingAuth.values) p.handler.cancel()
        pendingAuth.clear()
        failPendingInjections()
        val incognitoLeft = synchronized(live) {
            live.remove(this)
            live.any { it.incognito }
        }
        // Chrome forgets incognito's credentials with its last window.
        if (incognito && !incognitoLeft) HttpAuthCache.clearIncognito()
        methodChannel?.setMethodCallHandler(null)
        eventChannel?.setStreamHandler(null)
        mainHandler.post {
            eventSink?.endOfStream()
            eventSink = null
        }
        chromeClient.dispose()
        mediaSessionCoordinator.dispose()
        webView.stopLoading()
        webView.removeJavascriptInterface(PageIdentity.BRIDGE_NAME)
        if (contentScriptIsolation) {
            try {
                WebViewCompat.removeWebMessageListener(webView, ContentScriptBootstrap.CHANNEL_NAME)
            } catch (_: Exception) {
            }
        }
        if (cwsShimInstalled) {
            try {
                WebViewCompat.removeWebMessageListener(webView, CwsInstallShim.CHANNEL_NAME)
            } catch (_: Exception) {
            }
        }
        pendingCwsCalls.clear()
        webView.destroy()
        onDisposed()
    }

    /**
     * Opens a view-source: address as Chrome does. WebView can't load one,
     * so the page is requested again with the tab's cookies and user agent
     * ([PageSource]), and handed to Blink with the page as its base and the
     * view-source: address as its URL: Blink then shows Chrome's own source
     * view (line numbers, colours, Line wrap, links to the page's files).
     */
    private fun loadViewSource(viewSourceUrl: String) {
        val pageUrl = viewSourceUrl.removePrefix(PageSource.VIEW_SOURCE)
        val cookies = CookieManager.getInstance().getCookie(pageUrl)
        val userAgent = webView.settings.userAgentString
        val main = Handler(Looper.getMainLooper())
        Thread {
            val source = try {
                PageSource.fetch(pageUrl, cookies, userAgent)
            } catch (_: Exception) {
                null
            }
            main.post {
                if (!disposed) {
                    (webView as RogueWebView).showSource(
                        source ?: PageSource.unavailable(pageUrl),
                        pageUrl,
                        viewSourceUrl,
                    )
                }
            }
        }.start()
    }

    private fun resolveActivity(): Activity? {
        return activityProvider() ?: (context as? Activity)
    }

    private fun handleEditCommand(command: String) {
        webView.requestFocus()
        when (command) {
            "selectAll" -> {
                dispatchCtrlKey(KeyEvent.KEYCODE_A)
                webView.evaluateJavascript(
                    "(function(){var el=document.activeElement;if(el&&(el.tagName==='INPUT'||el.tagName==='TEXTAREA')&&el.select){el.select();return;}if(document.execCommand){document.execCommand('selectAll');}})();",
                    null,
                )
            }
            "copy" -> {
                webView.evaluateJavascript(READ_SELECTION_JS) { raw ->
                    val selected = decodeEvaluateJsString(raw)
                    if (selected.isNotEmpty()) {
                        copyTextToClipboard(selected)
                    }
                    dispatchKeyTap(KeyEvent.KEYCODE_COPY)
                }
            }
            "cut" -> {
                webView.evaluateJavascript(CUT_SELECTION_JS) { raw ->
                    val decoded = decodeEvaluateJsString(raw)
                    try {
                        val obj = if (decoded.isNotEmpty()) JSONObject(decoded) else null
                        val text = obj?.optString("text", "") ?: ""
                        val handledInJs = obj?.optBoolean("spliced", false) ?: false
                        if (text.isNotEmpty()) {
                            copyTextToClipboard(text)
                        }
                        if (!handledInJs) {
                            dispatchKeyTap(KeyEvent.KEYCODE_CUT)
                        }
                    } catch (_: Exception) {
                        if (decoded.isNotEmpty()) {
                            copyTextToClipboard(decoded)
                        }
                        dispatchKeyTap(KeyEvent.KEYCODE_CUT)
                    }
                }
            }
            "paste" -> {
                val clipboard =
                    context.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
                val clipText = clipboard?.primaryClip
                    ?.takeIf { it.itemCount > 0 }
                    ?.getItemAt(0)
                    ?.coerceToText(context)
                    ?.toString()
                if (!clipText.isNullOrEmpty()) {
                    val quoted = JSONObject.quote(clipText)
                    val pasteJs = """
                        (function(txt){
                          var el = document.activeElement;
                          if (el && (el.tagName === 'INPUT' || el.tagName === 'TEXTAREA') && typeof el.selectionStart === 'number') {
                            var start = el.selectionStart;
                            var end = el.selectionEnd || start;
                            var val = el.value || '';
                            el.value = val.slice(0, start) + txt + val.slice(end);
                            el.selectionStart = el.selectionEnd = start + txt.length;
                            el.dispatchEvent(new Event('input', { bubbles: true }));
                            return true;
                          }
                          if (document.execCommand) {
                            return document.execCommand('insertText', false, txt);
                          }
                          return false;
                        })($quoted);
                    """.trimIndent()
                    webView.evaluateJavascript(pasteJs) { res ->
                        if (res != "true") {
                            dispatchKeyTap(KeyEvent.KEYCODE_PASTE)
                        }
                    }
                } else {
                    dispatchKeyTap(KeyEvent.KEYCODE_PASTE)
                }
            }
        }
    }

    private fun copyTextToClipboard(text: String) {
        val clipboard = context.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
        clipboard?.setPrimaryClip(ClipData.newPlainText("Rogue Browser", text))
    }

    private fun dispatchKeyTap(keyCode: Int) {
        val now = SystemClock.uptimeMillis()
        webView.dispatchKeyEvent(KeyEvent(now, now, KeyEvent.ACTION_DOWN, keyCode, 0))
        webView.dispatchKeyEvent(KeyEvent(now, now, KeyEvent.ACTION_UP, keyCode, 0))
    }

    private fun dispatchCtrlKey(keyCode: Int, shift: Boolean = false) {
        val now = SystemClock.uptimeMillis()
        val meta = KeyEvent.META_CTRL_ON or KeyEvent.META_CTRL_LEFT_ON or
            if (shift) KeyEvent.META_SHIFT_ON or KeyEvent.META_SHIFT_LEFT_ON else 0
        webView.dispatchKeyEvent(KeyEvent(now, now, KeyEvent.ACTION_DOWN, keyCode, 0, meta))
        webView.dispatchKeyEvent(KeyEvent(now, now, KeyEvent.ACTION_UP, keyCode, 0, meta))
    }

    private fun emitEvent(payload: Map<String, Any?>) {
        if (disposed) return
        mainHandler.post {
            if (!disposed) {
                val sink = eventSink
                if (sink != null) {
                    sink.success(payload)
                } else if (!everListened && earlyEvents.size < MAX_EARLY_EVENTS) {
                    earlyEvents.add(payload)
                }
            }
        }
    }

    /**
     * Content scripts share the page's JavaScript world; this is what keeps
     * their `chrome` API away from the page (see [ContentScriptBootstrap]).
     * The bootstrap must run before any page script, so it is a
     * document-start script, and content scripts reach native through a
     * WebMessageListener, which reports the real origin and frame of each
     * message. Without both features no content-script JS is run.
     */
    private fun installContentScriptIsolation() {
        if (!WebViewFeature.isFeatureSupported(WebViewFeature.WEB_MESSAGE_LISTENER) ||
            !WebViewFeature.isFeatureSupported(WebViewFeature.DOCUMENT_START_SCRIPT)
        ) {
            return
        }
        try {
            WebViewCompat.addWebMessageListener(
                webView,
                ContentScriptBootstrap.CHANNEL_NAME,
                setOf("*"),
            ) { _, message, sourceOrigin, isMainFrame, _ ->
                onContentScriptMessage(message.data, sourceOrigin.toString(), isMainFrame)
            }
            WebViewCompat.addDocumentStartJavaScript(webView, ContentScriptBootstrap.JS, setOf("*"))
            contentScriptIsolation = true
            callers.markIsolationReady(webView)
        } catch (_: Exception) {
            // Leave content scripts off rather than run them unprotected.
        }
    }

    /** Replaces the [SiteMute] script, for the pages loaded from now on. */
    private fun installSiteMute() {
        if (!WebViewFeature.isFeatureSupported(WebViewFeature.DOCUMENT_START_SCRIPT)) return
        try {
            siteMuteScript?.remove()
            siteMuteScript = WebViewCompat.addDocumentStartJavaScript(
                webView,
                SiteMute.buildJs(mutedSites),
                setOf("*"),
            )
        } catch (_: Exception) {
        }
    }

    /** See [PageIdentity], [UserStyleSheets] and [AltArrowKeys]. */
    private fun installPageIdentity() {
        if (!WebViewFeature.isFeatureSupported(WebViewFeature.DOCUMENT_START_SCRIPT)) return
        try {
            WebViewCompat.addDocumentStartJavaScript(webView, PageIdentity.JS, setOf("*"))
            WebViewCompat.addDocumentStartJavaScript(webView, UserStyleSheets.JS, setOf("*"))
            WebViewCompat.addDocumentStartJavaScript(webView, AltArrowKeys.JS, setOf("*"))
        } catch (_: Exception) {
        }
    }


    /**
     * Gives the Chrome Web Store the `chrome.webstorePrivate` and
     * `chrome.management` APIs it installs through (see [CwsInstallShim]).
     * Both the script and its channel exist only in documents from the
     * store's origin.
     */
    private fun installCwsShim() {
        if (!WebViewFeature.isFeatureSupported(WebViewFeature.WEB_MESSAGE_LISTENER) ||
            !WebViewFeature.isFeatureSupported(WebViewFeature.DOCUMENT_START_SCRIPT)
        ) {
            return
        }
        try {
            val origins = setOf(CwsInstallShim.ORIGIN)
            WebViewCompat.addWebMessageListener(webView, CwsInstallShim.CHANNEL_NAME, origins) {
                    _, message, sourceOrigin, isMainFrame, replyProxy ->
                onCwsMessage(message.data, sourceOrigin.toString(), isMainFrame, replyProxy)
            }
            WebViewCompat.addDocumentStartJavaScript(webView, CwsInstallShim.buildJs(chromeVersion()), origins)
            cwsShimInstalled = true
        } catch (_: Exception) {
        }
    }

    /** See [PageContextMenu]. An extension's popup keeps WebView's menu. */
    private fun installPageContextMenu() {
        if (isExtensionPopup ||
            !WebViewFeature.isFeatureSupported(WebViewFeature.WEB_MESSAGE_LISTENER) ||
            !WebViewFeature.isFeatureSupported(WebViewFeature.DOCUMENT_START_SCRIPT)
        ) {
            return
        }
        try {
            WebViewCompat.addWebMessageListener(webView, PageContextMenu.CHANNEL_NAME, setOf("*")) {
                    _, message, _, isMainFrame, _ ->
                if (isMainFrame) onPageContextMenu(message.data)
            }
            WebViewCompat.addDocumentStartJavaScript(webView, PageContextMenu.JS, setOf("*"))
        } catch (_: Exception) {
        }
    }

    /** Asks Dart for Rogue's menu at the right-click, with the extensions' items that match. */
    private fun onPageContextMenu(data: String?) {
        if (disposed) return
        val press = (webView as RogueWebView).takeSecondaryPress() ?: return
        val request = PageContextMenu.parse(data) ?: return
        val text = request.selectionText
        (webView as RogueWebView).savePageMenuSelection()
        val pageUrl = webView.url
        val density = webView.resources.displayMetrics.density
        val items = if (incognito) {
            emptyList()
        } else {
            ExtensionContextMenus.pick(ExtensionContextMenus.itemsFor(profileId), text, request.editable, pageUrl)
        }
        emitEvent(
            mapOf(
                "type" to "onPageContextMenu",
                "x" to (press.x / density).toDouble(),
                "y" to (press.y / density).toDouble(),
                "selectionText" to text,
                "pageUrl" to pageUrl,
                "pageTitle" to webView.title,
                "hasArticle" to request.hasArticle,
                "editable" to request.editable,
                "extensionItems" to items.map {
                    mapOf(
                        "extensionId" to it.extensionId,
                        "itemKey" to it.key,
                        "title" to it.title,
                        "enabled" to it.enabled,
                        "checkable" to it.checkable,
                        "checked" to it.checked,
                        "iconFile" to it.iconFile,
                    )
                },
            ),
        )
    }

    /** The version of Chrome this WebView is, as Chrome reports itself. */
    private fun chromeVersion(): String = BrowserIdentity.chromeVersion(context)

    private fun onCwsMessage(
        data: String?,
        sourceOrigin: String,
        isMainFrame: Boolean,
        replyProxy: JavaScriptReplyProxy,
    ) {
        if (disposed || data == null || !isMainFrame) return
        if (!sourceOrigin.equals(CwsInstallShim.ORIGIN, ignoreCase = true)) return
        val msg = try {
            JSONObject(data)
        } catch (_: Exception) {
            return
        }
        cwsCallSeq += 1
        val requestId = "cws_$cwsCallSeq"
        pendingCwsCalls[requestId] = msg.optString("id") to replyProxy
        eventSink?.success(
            mapOf(
                "type" to "onCwsApiCall",
                "requestId" to requestId,
                "method" to msg.optString("m"),
                "argsJson" to (msg.optJSONObject("a")?.toString() ?: "{}"),
                "pageUrl" to sourceOrigin,
            ),
        )
    }

    private fun respondCwsCall(requestId: String, value: Any?, error: String?) {
        val (jsId, proxy) = pendingCwsCalls.remove(requestId) ?: return
        val reply = JSONObject().put("id", jsId)
        if (error != null) {
            reply.put("error", error)
        } else {
            reply.put("result", JSONObject.wrap(value) ?: JSONObject.NULL)
        }
        try {
            proxy.postMessage(reply.toString())
        } catch (_: Exception) {
            // The page has gone.
        }
    }

    /** A content script's API call, posted by the bootstrap (UI thread). */
    private fun onContentScriptMessage(data: String?, sourceOrigin: String, isMainFrame: Boolean) {
        if (disposed || data == null) return
        val msg = try {
            JSONObject(data)
        } catch (_: Exception) {
            return
        }
        if (msg.optString("k") == "form") {
            // A POST form submission of the top document (no token: it's
            // the page's own navigation, which the page could make anyway).
            if (isMainFrame) FormPostBodies.recordReport(webView, msg, sourceOrigin)
            return
        }
        val caller = callers.resolve(
            webView,
            msg.optString("t"),
            ExtensionCallerRegistry.Kind.CONTENT_SCRIPT,
        ) ?: return
        // Content scripts only run in the top frame of the page they were
        // injected into; a token used anywhere else was stolen.
        if (!isMainFrame || !ExtensionCallerRegistry.isSameOrigin(caller.pageUrl, sourceOrigin)) return
        if (msg.optString("k") == "result") {
            // An executeScript script's result, from that extension's own script.
            val id = msg.optString("id")
            val pending = pendingInjections[id] ?: return
            if (!pending.extensionId.equals(caller.extensionId, ignoreCase = true)) return
            pendingInjections.remove(id)
            // A script that threw (or a promise that rejected) has no result;
            // Chrome logs the error and answers without one, as here.
            pending.result.success(if (msg.has("e")) null else msg.optString("v", "null"))
            return
        }
        if (msg.optString("ns") == ContentScriptBootstrap.MODULE_NAMESPACE) {
            loadContentScriptModule(caller, msg.optString("id"), msg.optString("a", "{}"))
            return
        }
        if (msg.optString("ns") == ContentScriptBootstrap.RESOURCE_NAMESPACE) {
            fetchContentScriptResource(caller, msg.optString("id"), msg.optString("a", "{}"))
            return
        }
        emitExtensionApiCall(
            caller = caller,
            jsRequestId = msg.optString("id"),
            namespace = msg.optString("ns"),
            method = msg.optString("m"),
            argsJson = msg.optString("a", "{}"),
        )
    }

    /**
     * A module a content script imports: read and transformed off the main
     * thread (content.js bundles run to megabytes), then defined in the page
     * for that content script before its load is answered.
     */
    private fun loadContentScriptModule(caller: ExtensionCallerRegistry.Caller, jsRequestId: String, argsJson: String) {
        val url = try {
            JSONObject(argsJson).optString("url")
        } catch (_: Exception) {
            ""
        }
        moduleExecutor.execute {
            val result = ContentScriptModuleLoader.load(caller.token, caller.extensionId, caller.pageUrl, url)
            mainHandler.post {
                if (disposed) return@post
                val error = when (result) {
                    is ContentScriptModuleLoader.Result.Defined -> {
                        webView.evaluateJavascript(result.defineJs, null)
                        null
                    }
                    is ContentScriptModuleLoader.Result.Failed -> result.error
                }
                webView.evaluateJavascript(
                    ContentScriptBootstrap.buildDeliverJs(caller.token, jsRequestId, if (error == null) "null" else null, error),
                    null,
                )
            }
        }
    }

    /**
     * chrome.scripting.executeScript in this page's top frame: answers the
     * JSON of the last script's result (awaited if a promise, in the
     * isolated world), or an error Chrome would give.
     */
    private fun executeExtensionScript(call: MethodCall, result: MethodChannel.Result) {
        val extensionId = call.argument<String>("extensionId") ?: ""
        val files = call.argument<List<Any?>>("files")?.filterIsInstance<String>() ?: emptyList()
        val bridge = pageLifecycleHookProvider() as? ExtensionScriptInjector
        if (bridge == null) {
            result.error("injection", "Extensions are not available.", null)
            return
        }
        injectionSeq += 1
        val resultId = "r$injectionSeq"
        val injection = bridge.buildInjection(
            webView = webView,
            profileId = profileId,
            extensionId = extensionId,
            url = webView.url ?: "",
            files = files,
            funcSource = call.argument<String>("func"),
            argsJson = call.argument<String>("args") ?: "[]",
            world = call.argument<String>("world") ?: "ISOLATED",
            resultId = resultId,
        )
        when (injection) {
            is ExtensionScriptBridge.Injection.Refused -> result.error("injection", injection.error, null)
            is ExtensionScriptBridge.Injection.Ready -> {
                if (injection.isolated) pendingInjections[resultId] = PendingInjection(extensionId, result)
                injection.scripts.forEachIndexed { i, script ->
                    val last = i == injection.scripts.lastIndex
                    webView.evaluateJavascript(script) { value ->
                        if (last && !injection.isolated) result.success(value ?: "null")
                    }
                }
            }
        }
    }

    /** chrome.scripting.insertCSS / removeCSS in this page's top frame. */
    private fun injectExtensionCss(call: MethodCall, result: MethodChannel.Result) {
        val injector = pageLifecycleHookProvider() as? ExtensionScriptInjector
        if (injector == null) {
            result.error("injection", "Extensions are not available.", null)
            return
        }
        val injection = injector.buildCssInjection(
            profileId = profileId,
            extensionId = call.argument<String>("extensionId") ?: "",
            files = call.argument<List<Any?>>("files")?.filterIsInstance<String>() ?: emptyList(),
            css = call.argument<String>("css"),
            origin = call.argument<String>("origin") ?: "AUTHOR",
            remove = call.argument<Boolean>("remove") ?: false,
        )
        when (injection) {
            is ExtensionScriptBridge.Injection.Refused -> result.error("injection", injection.error, null)
            is ExtensionScriptBridge.Injection.Ready -> {
                for (script in injection.scripts) webView.evaluateJavascript(script, null)
                result.success(null)
            }
        }
    }

    /** An extension file a content script fetches, read off the main thread. */
    private fun fetchContentScriptResource(caller: ExtensionCallerRegistry.Caller, jsRequestId: String, argsJson: String) {
        val url = try {
            JSONObject(argsJson).optString("url")
        } catch (_: Exception) {
            ""
        }
        moduleExecutor.execute {
            val resource = ContentScriptModuleLoader.resource(caller.pageUrl, url)
            val resultJson = resource?.let {
                JSONObject()
                    .put("type", it.mimeType)
                    .put("body", android.util.Base64.encodeToString(it.bytes, android.util.Base64.NO_WRAP))
                    .toString()
            }
            mainHandler.post {
                if (disposed) return@post
                webView.evaluateJavascript(
                    ContentScriptBootstrap.buildDeliverJs(caller.token, jsRequestId, resultJson, if (resultJson == null) "Failed to fetch" else null),
                    null,
                )
            }
        }
    }

    /** A file the extension's own page fetches, read off the main thread. */
    private fun fetchExtensionPageResource(caller: ExtensionCallerRegistry.Caller, jsRequestId: String, argsJson: String) {
        val url = try {
            JSONObject(argsJson).optString("url")
        } catch (_: Exception) {
            ""
        }
        ContentScriptModuleLoader.resourceAsync(caller.pageUrl, url) { resource ->
            mainHandler.post {
                if (disposed) return@post
                val result = resource?.let { serializeForJs(it.toAnswer()) } ?: "null"
                val error = if (resource == null) JSONObject.quote("Failed to fetch") else "null"
                if (caller.frameId != 0) {
                    callers.queueFrameReply(webView, caller, frameReplyJson(jsRequestId, result, error))
                    return@post
                }
                webView.evaluateJavascript(
                    "window.__rogueResolveExtensionCall && window.__rogueResolveExtensionCall(" +
                        "${JSONObject.quote(jsRequestId)}, $result, $error);",
                    null,
                )
            }
        }
    }

    private fun emitExtensionApiCall(
        caller: ExtensionCallerRegistry.Caller,
        jsRequestId: String,
        namespace: String,
        method: String,
        argsJson: String,
    ) {
        val requestId = callers.recordCall(webView, caller, jsRequestId)
        eventSink?.success(
            mapOf(
                "type" to "onExtensionApiCall",
                "requestId" to requestId,
                "extensionId" to caller.extensionId,
                "namespace" to namespace,
                "method" to method,
                "argsJson" to argsJson,
                "pageUrl" to caller.pageUrl,
                "frameId" to caller.frameId,
            ),
        )
    }

    /** An answer for a framed extension page's poll ([result], [error]: JS literals). */
    private fun frameReplyJson(jsRequestId: String, result: String, error: String): String =
        "{\"id\":${JSONObject.quote(jsRequestId)},\"result\":$result,\"error\":$error}"

    /** Dart's answer to a call, delivered only to the caller that made it. */
    private fun respondExtensionCall(requestId: String, value: Any?, error: String?) {
        val call = callers.takeCall(webView, requestId) ?: return
        val script = when (call.caller.kind) {
            ExtensionCallerRegistry.Kind.CONTENT_SCRIPT -> ContentScriptBootstrap.buildDeliverJs(
                token = call.caller.token,
                jsRequestId = call.jsRequestId,
                resultJson = if (error == null) serializeForJs(value) else null,
                error = error,
            )
            ExtensionCallerRegistry.Kind.EXTENSION_PAGE -> {
                val resultLiteral = serializeForJs(value)
                val errorLiteral = if (error != null) JSONObject.quote(error) else "null"
                if (call.caller.frameId != 0) {
                    callers.queueFrameReply(
                        webView,
                        call.caller,
                        frameReplyJson(call.jsRequestId, resultLiteral, errorLiteral),
                    )
                    return
                }
                "window.__rogueResolveExtensionCall && window.__rogueResolveExtensionCall(" +
                    "${JSONObject.quote(call.jsRequestId)}, $resultLiteral, $errorLiteral);"
            }
        }
        webView.evaluateJavascript(script, null)
    }

    /**
     * Delivers a runtime message to [extensionId] in this WebView: to its own
     * page if one is showing, else to its content scripts. Never to a page
     * global the web page could define. Answers the JSON of the synchronous
     * response, or null.
     */
    /**
     * A chrome.storage change of [extensionId] in [profile]: to this WebView's
     * page if it is the extension's own, and to the extension's content
     * scripts here. Never to a page global the web page could define.
     */
    private fun deliverStorageChanged(profile: String, extensionId: String, area: String, changesJson: String) {
        if (disposed || profile != profileId) return
        val extId = extensionId.lowercase(java.util.Locale.ROOT)
        val current = try {
            webView.url
        } catch (_: Exception) {
            null
        }
        if (current != null && current.lowercase(java.util.Locale.ROOT).startsWith("chrome-extension://$extId/")) {
            webView.evaluateJavascript(
                "window.__rogueStorageChanged && window.__rogueStorageChanged(" +
                    "${JSONObject.quote(extId)}, ${JSONObject.quote(area)}, $changesJson)",
                null,
            )
            return
        }
        val caller = callers.contentScriptCaller(webView, extId) ?: return
        if (!contentScriptIsolation) return
        webView.evaluateJavascript(ContentScriptBootstrap.buildStorageChangedJs(caller.token, area, changesJson), null)
    }

    private fun dispatchExtensionMessage(extensionId: String, messageJson: String, done: (String?) -> Unit) {
        val extId = extensionId.lowercase(java.util.Locale.ROOT)
        val sender = JSONObject().put("id", extId).toString()
        val current = try {
            webView.url
        } catch (_: Exception) {
            null
        }
        if (current != null && current.lowercase(java.util.Locale.ROOT).startsWith("chrome-extension://$extId/")) {
            val script = "window.__rogueDispatchRuntimeMessage && " +
                "window.__rogueDispatchRuntimeMessage(${JSONObject.quote(extId)}, $messageJson, $sender)"
            webView.evaluateJavascript(script) { raw -> done(raw) }
            return
        }
        val caller = callers.contentScriptCaller(webView, extId)
        if (caller == null || !contentScriptIsolation) {
            done(null)
            return
        }
        webView.evaluateJavascript(ContentScriptBootstrap.buildDispatchJs(caller.token, messageJson, sender)) { raw ->
            // The bootstrap returns the response as a JSON string, which
            // evaluateJavascript quotes once more.
            val inner = try {
                JSONTokener(raw ?: "null").nextValue() as? String
            } catch (_: Exception) {
                null
            }
            done(inner)
        }
    }

    private inner class NativeJsBridge {
        /**
         * An extension page's API call. [token] comes from the page's HTML
         * (see ExtensionAssetServer); the extension and page reported to Dart
         * are the token's, whatever the page claims. Content-script tokens
         * are not accepted here: they belong to the WebMessageListener path,
         * which checks frame and origin.
         */
        @JavascriptInterface
        fun postExtensionCall(
            token: String?,
            requestId: String?,
            namespace: String?,
            method: String?,
            argsJson: String?,
        ) {
            mainHandler.post {
                if (disposed) return@post
                val caller = callers.resolve(
                    webView,
                    token,
                    ExtensionCallerRegistry.Kind.EXTENSION_PAGE,
                ) ?: return@post
                if (namespace == ContentScriptModuleLoader.RESOURCE_NAMESPACE) {
                    fetchExtensionPageResource(caller, requestId ?: "", argsJson ?: "{}")
                    return@post
                }
                if (namespace == ChromeShimSupport.SIZE_NAMESPACE) {
                    // The size the extension page's content wants (a popup's host sizes to it).
                    val size = try { JSONObject(argsJson ?: "{}") } catch (_: Exception) { return@post }
                    emitEvent(
                        mapOf(
                            "type" to "onExtensionPageSize",
                            "width" to size.optDouble("width", 0.0),
                            "height" to size.optDouble("height", 0.0),
                        ),
                    )
                    return@post
                }
                emitExtensionApiCall(
                    caller = caller,
                    jsRequestId = requestId ?: "",
                    namespace = namespace ?: "",
                    method = method ?: "",
                    argsJson = argsJson ?: "{}",
                )
            }
        }

        /**
         * The answers waiting for an extension page in a frame (see
         * ExtensionCallerRegistry.Caller.frameId), as a JSON array. Answered
         * at once, from the registry, on the caller's thread.
         */
        @JavascriptInterface
        fun pollExtensionFrame(token: String?): String = callers.takeFrameReplies(webView, token)

        @JavascriptInterface
        fun notifyMediaState(stateJson: String?) {
            mainHandler.post {
                if (!disposed) {
                    mediaSessionCoordinator.updateFromJs(stateJson)
                }
            }
        }
    }

    companion object {
        private const val MAX_EARLY_EVENTS = 200

        /** Every controller not yet disposed, for broadcasts to all WebViews. */
        private val live = java.util.Collections.newSetFromMap(java.util.WeakHashMap<RogueWebViewController, Boolean>())

        /** See [deliverStorageChanged]; to every live WebView, on the main thread. */
        fun dispatchStorageChanged(profileId: String, extensionId: String, area: String, changesJson: String) {
            Handler(Looper.getMainLooper()).post {
                val targets = synchronized(live) { live.toList() }
                for (c in targets) c.deliverStorageChanged(profileId, extensionId, area, changesJson)
            }
        }

        const val DEFAULT_DESKTOP_USER_AGENT =
            "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 " +
                "(KHTML, like Gecko) Chrome/136.0.0.0 Safari/537.36"

        private const val READ_SELECTION_JS = """
            (function(){
              var el = document.activeElement;
              if (el && (el.tagName === 'INPUT' || el.tagName === 'TEXTAREA') && typeof el.selectionStart === 'number') {
                return (el.value || '').substring(el.selectionStart, el.selectionEnd || el.selectionStart);
              }
              var sel = window.getSelection ? window.getSelection().toString() : '';
              return sel || '';
            })();
        """

        private const val CUT_SELECTION_JS = """
            (function(){
              var el = document.activeElement;
              if (el && (el.tagName === 'INPUT' || el.tagName === 'TEXTAREA') && typeof el.selectionStart === 'number') {
                var start = el.selectionStart;
                var end = el.selectionEnd || start;
                var val = el.value || '';
                var text = val.substring(start, end);
                if (!el.readOnly && !el.disabled && end > start) {
                  el.value = val.slice(0, start) + val.slice(end);
                  el.selectionStart = el.selectionEnd = start;
                  el.dispatchEvent(new Event('input', { bubbles: true }));
                  return JSON.stringify({ text: text, spliced: true });
                }
                return JSON.stringify({ text: text, spliced: false });
              }
              var sel = window.getSelection ? window.getSelection().toString() : '';
              var spliced = false;
              if (sel && document.execCommand) {
                try { spliced = !!document.execCommand('cut'); } catch (e) {}
              }
              return JSON.stringify({ text: sel || '', spliced: spliced });
            })();
        """

        fun decodeEvaluateJsString(raw: String?): String {
            if (raw.isNullOrBlank() || raw == "null") return ""
            return try {
                val parsed = JSONTokener(raw).nextValue()
                if (parsed is String) parsed else raw
            } catch (_: Exception) {
                raw
            }
        }

        fun serializeForJs(value: Any?): String {
            return when (value) {
                null -> "null"
                is String -> JSONObject.quote(value)
                is Boolean, is Number -> value.toString()
                else -> JSONObject.wrap(value)?.toString() ?: "null"
            }
        }
    }
}
