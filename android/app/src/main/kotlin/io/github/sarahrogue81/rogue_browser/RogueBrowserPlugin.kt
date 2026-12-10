package io.github.sarahrogue81.rogue_browser

import android.content.Intent
import android.content.pm.ApplicationInfo
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import io.github.sarahrogue81.rogue_browser.contracts.PageLifecycleHook
import io.github.sarahrogue81.rogue_browser.contracts.WebRequestHook
import io.github.sarahrogue81.rogue_browser.downloads.SafDownloadManager
import io.github.sarahrogue81.rogue_browser.extensions.DnrRequestInterceptor
import io.github.sarahrogue81.rogue_browser.extensions.ExtensionAssetServer
import io.github.sarahrogue81.rogue_browser.extensions.ExtensionBackgroundHost
import io.github.sarahrogue81.rogue_browser.extensions.ExtensionBridgeChannel
import io.github.sarahrogue81.rogue_browser.extensions.ExtensionScriptBridge
import io.github.sarahrogue81.rogue_browser.platform.PlatformBridgeHandler
import io.github.sarahrogue81.rogue_browser.webview.RogueWebViewFactory
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry
import io.github.sarahrogue81.rogue_browser.extensions.ExtensionScriptInjector

private object SharedExtensionRuntime {
    val assetServer = ExtensionAssetServer()
    val dnrInterceptor = DnrRequestInterceptor(assetServer = assetServer)
    val scriptBridge = ExtensionScriptBridge()
    val backgroundHost = ExtensionBackgroundHost(assetServer)
    val pageLoader = io.github.sarahrogue81.rogue_browser.extensions.ExtensionPageLoader(scriptBridge)

    init {
        io.github.sarahrogue81.rogue_browser.extensions.ContentScriptModuleLoader.assetServer = assetServer
    }
}

class RogueBrowserPlugin :
    FlutterPlugin,
    ActivityAware,
    PluginRegistry.ActivityResultListener,
    PluginRegistry.RequestPermissionsResultListener,
    PluginRegistry.NewIntentListener,
    PluginRegistry.UserLeaveHintListener {

    private var webViewFactory: RogueWebViewFactory? = null
    private var downloadManager: SafDownloadManager? = null
    private var platformHandler: PlatformBridgeHandler? = null
    private var extensionBridgeChannel: ExtensionBridgeChannel? = null
    private var platformEventSender: MethodChannel? = null
    private var activityBinding: ActivityPluginBinding? = null

    private val compositeWebRequestHook = object : WebRequestHook {
        override fun intercept(
            webView: WebView,
            request: WebResourceRequest,
            profileId: String,
        ): WebResourceResponse? {
            return SharedExtensionRuntime.assetServer.intercept(webView, request, profileId)
                ?: SharedExtensionRuntime.dnrInterceptor.intercept(webView, request, profileId)
                ?: SharedExtensionRuntime.pageLoader.intercept(webView, request, profileId)
        }

        override fun onAppNavigation(webView: WebView, url: String) {
            SharedExtensionRuntime.assetServer.onAppNavigation(webView, url)
        }
    }

    private val deduplicatedPageLifecycleHook = object :
        PageLifecycleHook,
        ExtensionScriptInjector by SharedExtensionRuntime.scriptBridge {
        override fun onPageStarted(
            webView: WebView,
            url: String,
            profileId: String,
        ) {
            SharedExtensionRuntime.scriptBridge.onPageStarted(webView, url, profileId)
        }

        override fun onPageFinished(
            webView: WebView,
            url: String,
            profileId: String,
        ) {
            SharedExtensionRuntime.scriptBridge.onPageFinished(webView, url, profileId)
        }
    }

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        val messenger = binding.binaryMessenger
        val appContext = binding.applicationContext
        io.github.sarahrogue81.rogue_browser.webview.BrowserIdentity.applyToServiceWorkers()
        io.github.sarahrogue81.rogue_browser.extensions.RogueHttp.init(appContext)
        // Debug builds only: lets chrome://inspect (Chrome DevTools over adb)
        // reach every WebView, including extension pages and the hidden
        // background-worker WebViews. Release builds aren't debuggable, so
        // this stays off there. Nothing here is visible to web pages.
        if ((appContext.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0) {
            WebView.setWebContentsDebuggingEnabled(true)
        }

        val factory = RogueWebViewFactory(
            messenger = messenger,
            initialWebRequestHook = compositeWebRequestHook,
            initialPageLifecycleHook = deduplicatedPageLifecycleHook,
        )
        webViewFactory = factory
        binding.platformViewRegistry.registerViewFactory(
            RogueWebViewFactory.VIEW_TYPE,
            factory,
        )

        downloadManager = SafDownloadManager(
            context = appContext,
            messenger = messenger,
        )
        platformHandler = PlatformBridgeHandler(
            context = appContext,
            messenger = messenger,
        )
        platformEventSender = MethodChannel(messenger, PlatformBridgeHandler.CHANNEL_NAME)

        val bridgeChannel = ExtensionBridgeChannel(
            dnrInterceptor = SharedExtensionRuntime.dnrInterceptor,
            assetServer = SharedExtensionRuntime.assetServer,
            scriptBridge = SharedExtensionRuntime.scriptBridge,
            backgroundHost = SharedExtensionRuntime.backgroundHost,
            context = appContext,
        )
        bridgeChannel.attach(messenger)
        extensionBridgeChannel = bridgeChannel
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        detachActivityBinding()
        webViewFactory?.disposeAll()
        webViewFactory = null
        downloadManager?.dispose()
        downloadManager = null
        platformHandler?.dispose()
        platformHandler = null
        platformEventSender = null
        extensionBridgeChannel?.detach()
        extensionBridgeChannel = null
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        attachActivityBinding(binding)
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        attachActivityBinding(binding)
    }

    override fun onDetachedFromActivityForConfigChanges() {
        detachActivityBinding()
    }

    override fun onDetachedFromActivity() {
        detachActivityBinding()
    }

    override fun onActivityResult(
        requestCode: Int,
        resultCode: Int,
        data: Intent?,
    ): Boolean {
        if (downloadManager?.onActivityResult(requestCode, resultCode, data) == true) {
            return true
        }
        if (webViewFactory?.onActivityResult(requestCode, resultCode, data) == true) {
            return true
        }
        return false
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ): Boolean {
        return webViewFactory?.onRequestPermissionsResult(
            requestCode,
            permissions,
            grantResults,
        ) ?: false
    }

    override fun onNewIntent(intent: Intent): Boolean {
        val currentActivity = activityBinding?.activity
        currentActivity?.setIntent(intent)

        val url = intent.getStringExtra(PlatformBridgeHandler.EXTRA_URL)
            ?: if (intent.action == Intent.ACTION_VIEW) intent.dataString else null
        val isPwa = intent.getBooleanExtra(PlatformBridgeHandler.EXTRA_IS_PWA, false)
        val pwaAppId = intent.getStringExtra(PlatformBridgeHandler.EXTRA_PWA_APP_ID)
        val pwaTitle = intent.getStringExtra(PlatformBridgeHandler.EXTRA_PWA_TITLE)
        val profileId = intent.getStringExtra(PlatformBridgeHandler.EXTRA_PROFILE_ID)

        if (!isPwa && (!url.isNullOrBlank() || !profileId.isNullOrBlank())) {
            platformEventSender?.invokeMethod(
                "onNewLaunchParams",
                mapOf(
                    "initialUrl" to url,
                    "isPwa" to false,
                    "pwaAppId" to pwaAppId,
                    "pwaTitle" to pwaTitle,
                    "profileId" to profileId,
                ),
            )
        }
        return false
    }

    override fun onUserLeaveHint() {
        webViewFactory?.onUserLeaveHint()
    }

    fun onPictureInPictureModeChanged(isInPip: Boolean) {
        webViewFactory?.onPictureInPictureModeChanged(isInPip)
    }

    private fun attachActivityBinding(binding: ActivityPluginBinding) {
        detachActivityBinding()
        activityBinding = binding
        val activity = binding.activity
        webViewFactory?.setActivity(activity)
        downloadManager?.attachActivity(activity)
        platformHandler?.attachActivity(activity)

        binding.addActivityResultListener(this)
        binding.addRequestPermissionsResultListener(this)
        binding.addOnNewIntentListener(this)
        binding.addOnUserLeaveHintListener(this)
    }

    private fun detachActivityBinding() {
        val binding = activityBinding
        if (binding != null) {
            binding.removeActivityResultListener(this)
            binding.removeRequestPermissionsResultListener(this)
            binding.removeOnNewIntentListener(this)
            binding.removeOnUserLeaveHintListener(this)
        }
        activityBinding = null
        webViewFactory?.setActivity(null)
        downloadManager?.attachActivity(null)
        platformHandler?.attachActivity(null)
    }
}
