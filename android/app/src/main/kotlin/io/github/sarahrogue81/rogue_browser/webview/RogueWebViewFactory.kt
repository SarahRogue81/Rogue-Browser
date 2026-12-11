package io.github.sarahrogue81.rogue_browser.webview

import android.app.Activity
import android.app.PictureInPictureParams
import android.content.Context
import android.content.Intent
import android.util.Rational
import io.github.sarahrogue81.rogue_browser.contracts.PageLifecycleHook
import io.github.sarahrogue81.rogue_browser.contracts.WebRequestHook
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import java.util.concurrent.ConcurrentHashMap

class RogueWebViewFactory(
    private val messenger: BinaryMessenger,
    initialActivity: Activity? = null,
    initialWebRequestHook: WebRequestHook? = null,
    initialPageLifecycleHook: PageLifecycleHook? = null,
) : PlatformViewFactory(StandardMessageCodec.INSTANCE) {

    private val controllers = ConcurrentHashMap<Int, RogueWebViewController>()

    @Volatile
    private var activity: Activity? = initialActivity

    @Volatile
    private var webRequestHook: WebRequestHook? = initialWebRequestHook

    @Volatile
    private var pageLifecycleHook: PageLifecycleHook? = initialPageLifecycleHook

    override fun create(context: Context, viewId: Int, args: Any?): PlatformView {
        val params = args as? Map<*, *>
        val tabId = params?.get("tabId") as? String ?: ""
        val profileId = params?.get("profileId") as? String ?: "default"
        val incognito = params?.get("incognito") as? Boolean ?: false
        val initialUrl = params?.get("initialUrl") as? String ?: "about:blank"
        val userAgent = (params?.get("userAgent") as? String)
            ?.takeIf { it.isNotBlank() }
            ?: RogueWebViewController.DEFAULT_DESKTOP_USER_AGENT
        val isPwa = params?.get("isPwa") as? Boolean ?: false
        val supportsNewWindows = params?.get("supportsNewWindows") as? Boolean ?: false
        val isExtensionPopup = params?.get("isExtensionPopup") as? Boolean ?: false
        val mutedSites = (params?.get("mutedSites") as? List<*>)?.filterIsInstance<String>() ?: emptyList()

        // A window the page opened with window.open: its WebView already exists.
        (params?.get("adoptWindowId") as? Number)?.toInt()?.let { PendingWindows.take(it) }?.let { adopted ->
            adopted.bind(viewId)
            (params["tabId"] as? String)?.takeIf { it.isNotEmpty() }?.let {
                io.github.sarahrogue81.rogue_browser.extensions.WebRequestObserver.registerTab(adopted.webView, it)
            }
            adopted.onDisposed = { controllers.remove(viewId) }
            controllers[viewId] = adopted
            return adopted
        }

        val controller = RogueWebViewController(
            context = activity ?: context,
            messenger = messenger,
            viewId = viewId,
            tabId = tabId,
            initialProfileId = profileId,
            initialIncognito = incognito,
            initialUrl = initialUrl,
            initialUserAgent = userAgent,
            isPwa = isPwa,
            activityProvider = { activity },
            webRequestHookProvider = { webRequestHook },
            pageLifecycleHookProvider = { pageLifecycleHook },
            onDisposed = { controllers.remove(viewId) },
            supportsNewWindows = supportsNewWindows,
            isExtensionPopup = isExtensionPopup,
            initialMutedSites = mutedSites,
        )
        controllers[viewId] = controller
        return controller
    }

    fun setActivity(activity: Activity?) {
        this.activity = activity
    }

    fun setWebRequestHook(hook: WebRequestHook?) {
        this.webRequestHook = hook
    }

    fun setPageLifecycleHook(hook: PageLifecycleHook?) {
        this.pageLifecycleHook = hook
    }

    fun getController(viewId: Int): RogueWebViewController? = controllers[viewId]

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        for (controller in controllers.values) {
            if (controller.onActivityResult(requestCode, resultCode, data)) {
                return true
            }
        }
        return false
    }

    fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ): Boolean {
        for (controller in controllers.values) {
            if (controller.onRequestPermissionsResult(requestCode, permissions, grantResults)) {
                return true
            }
        }
        return false
    }

    fun onPictureInPictureModeChanged(isInPip: Boolean) {
        for (controller in controllers.values) {
            controller.onPictureInPictureModeChanged(isInPip)
        }
    }

    fun onUserLeaveHint() {
        val currentActivity = activity ?: return
        val hasVideoPlaying = controllers.values.any { it.hasActiveVideo() }
        if (hasVideoPlaying) {
            try {
                val params = PictureInPictureParams.Builder()
                    .setAspectRatio(Rational(16, 9))
                    .build()
                currentActivity.enterPictureInPictureMode(params)
            } catch (_: Exception) {
            }
        }
    }

    fun disposeAll() {
        val snapshot = controllers.values.toList()
        controllers.clear()
        for (controller in snapshot) {
            controller.dispose()
        }
    }

    companion object {
        const val VIEW_TYPE = "rogue_browser/webview"
    }
}
