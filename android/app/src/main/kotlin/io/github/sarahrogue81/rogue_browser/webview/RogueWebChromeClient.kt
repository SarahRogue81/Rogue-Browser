package io.github.sarahrogue81.rogue_browser.webview

import android.Manifest
import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.net.Uri
import android.os.Message
import android.util.Base64
import android.view.View
import android.view.ViewGroup
import android.view.WindowInsets
import android.view.WindowInsetsController
import android.webkit.PermissionRequest
import android.webkit.ValueCallback
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.FrameLayout
import io.github.sarahrogue81.rogue_browser.media.MediaSessionCoordinator
import java.io.ByteArrayOutputStream
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicInteger

class RogueWebChromeClient(
    private val activityProvider: () -> Activity?,
    private val mediaSessionCoordinator: MediaSessionCoordinator,
    private val emitEvent: (Map<String, Any?>) -> Unit,
    /** A WebView for window.open to load into, or null to load it here instead. */
    private val createWindow: ((isDialog: Boolean, isUserGesture: Boolean) -> WebView?)? = null,
) : WebChromeClient() {

    private val pendingPermissions = ConcurrentHashMap<Int, PermissionRequest>()
    private var pendingFileChooserCallback: ValueCallback<Array<Uri>>? = null
    private var pendingFileChooserCode: Int = -1

    private var customView: View? = null
    private var customViewCallback: CustomViewCallback? = null
    private var customViewHost: ViewGroup? = null

    override fun onProgressChanged(view: WebView?, newProgress: Int) {
        super.onProgressChanged(view, newProgress)
        emitEvent(
            mapOf(
                "type" to "onProgressChanged",
                "progress" to newProgress.coerceIn(0, 100),
            ),
        )
    }

    override fun onReceivedTitle(view: WebView?, title: String?) {
        super.onReceivedTitle(view, title)
        emitEvent(
            mapOf(
                "type" to "onTitleChanged",
                "title" to (title ?: ""),
            ),
        )
    }

    override fun onReceivedIcon(view: WebView?, icon: Bitmap?) {
        super.onReceivedIcon(view, icon)
        if (icon == null) return
        val base64 = try {
            val out = ByteArrayOutputStream()
            icon.compress(Bitmap.CompressFormat.PNG, 100, out)
            Base64.encodeToString(out.toByteArray(), Base64.NO_WRAP)
        } catch (_: Exception) {
            null
        }
        if (base64 != null) {
            emitEvent(
                mapOf(
                    "type" to "onFaviconChanged",
                    "faviconUrl" to null,
                    "faviconBase64" to base64,
                ),
            )
        }
    }

    override fun onPermissionRequest(request: PermissionRequest?) {
        if (request == null) return
        val resources = request.resources ?: emptyArray()
        val origin = request.origin

        val autoGrantable = mutableListOf<String>()
        val needAndroidPermissions = mutableListOf<String>()
        val webrtcResources = mutableListOf<String>()

        for (res in resources) {
            when (res) {
                PermissionRequest.RESOURCE_PROTECTED_MEDIA_ID -> {
                    if (isOriginEligibleForDrm(origin)) {
                        autoGrantable.add(res)
                    }
                }
                PermissionRequest.RESOURCE_AUDIO_CAPTURE -> {
                    webrtcResources.add(res)
                    needAndroidPermissions.add(Manifest.permission.RECORD_AUDIO)
                }
                PermissionRequest.RESOURCE_VIDEO_CAPTURE -> {
                    webrtcResources.add(res)
                    needAndroidPermissions.add(Manifest.permission.CAMERA)
                }
            }
        }

        if (webrtcResources.isEmpty()) {
            if (autoGrantable.isNotEmpty()) {
                request.grant(autoGrantable.toTypedArray())
            } else {
                request.deny()
            }
            return
        }

        val activity = activityProvider()
        if (activity == null) {
            if (autoGrantable.isNotEmpty()) {
                request.grant(autoGrantable.toTypedArray())
            } else {
                request.deny()
            }
            return
        }

        val missing = needAndroidPermissions.distinct().filter { perm ->
            activity.checkSelfPermission(perm) != PackageManager.PERMISSION_GRANTED
        }

        if (missing.isEmpty()) {
            val granted = (autoGrantable + webrtcResources).toTypedArray()
            request.grant(granted)
        } else {
            val code = nextRequestCode.getAndIncrement()
            pendingPermissions[code] = request
            activity.requestPermissions(missing.toTypedArray(), code)
        }
    }

    fun handleRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ): Boolean {
        val request = pendingPermissions.remove(requestCode) ?: return false
        val activity = activityProvider()
        val resultMap = mutableMapOf<String, Boolean>()
        for (i in permissions.indices) {
            resultMap[permissions[i]] =
                i < grantResults.size && grantResults[i] == PackageManager.PERMISSION_GRANTED
        }

        val grantedResources = mutableListOf<String>()
        for (res in request.resources ?: emptyArray()) {
            when (res) {
                PermissionRequest.RESOURCE_PROTECTED_MEDIA_ID -> {
                    if (isOriginEligibleForDrm(request.origin)) {
                        grantedResources.add(res)
                    }
                }
                PermissionRequest.RESOURCE_AUDIO_CAPTURE -> {
                    val hasPerm = resultMap[Manifest.permission.RECORD_AUDIO]
                        ?: (activity?.checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED)
                    if (hasPerm) grantedResources.add(res)
                }
                PermissionRequest.RESOURCE_VIDEO_CAPTURE -> {
                    val hasPerm = resultMap[Manifest.permission.CAMERA]
                        ?: (activity?.checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED)
                    if (hasPerm) grantedResources.add(res)
                }
            }
        }

        if (grantedResources.isNotEmpty()) {
            request.grant(grantedResources.toTypedArray())
        } else {
            request.deny()
        }
        return true
    }

    override fun onShowCustomView(view: View?, callback: CustomViewCallback?) {
        if (view == null) {
            callback?.onCustomViewHidden()
            return
        }
        if (customView != null) {
            callback?.onCustomViewHidden()
            return
        }

        val activity = activityProvider()
        val decor = activity?.window?.decorView as? ViewGroup
        if (decor == null) {
            callback?.onCustomViewHidden()
            return
        }

        val container = FrameLayout(activity).apply {
            setBackgroundColor(android.graphics.Color.BLACK)
            addView(
                view,
                FrameLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    ViewGroup.LayoutParams.MATCH_PARENT,
                ),
            )
        }

        customView = container
        customViewCallback = callback
        customViewHost = decor

        decor.addView(
            container,
            ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT,
            ),
        )

        activity.window.insetsController?.let { controller ->
            controller.hide(WindowInsets.Type.systemBars())
            controller.systemBarsBehavior =
                WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        }

        mediaSessionCoordinator.setFullscreen(true)
        emitEvent(
            mapOf(
                "type" to "onFullscreenChanged",
                "isFullscreen" to true,
            ),
        )
    }

    override fun onHideCustomView() {
        val current = customView ?: return
        customViewHost?.removeView(current)
        customView = null
        customViewHost = null

        val callback = customViewCallback
        customViewCallback = null
        callback?.onCustomViewHidden()

        activityProvider()?.window?.insetsController?.show(WindowInsets.Type.systemBars())

        mediaSessionCoordinator.setFullscreen(false)
        emitEvent(
            mapOf(
                "type" to "onFullscreenChanged",
                "isFullscreen" to false,
            ),
        )
    }

    override fun onShowFileChooser(
        webView: WebView?,
        filePathCallback: ValueCallback<Array<Uri>>?,
        fileChooserParams: FileChooserParams?,
    ): Boolean {
        val activity = activityProvider()
        if (activity == null || filePathCallback == null || fileChooserParams == null) {
            filePathCallback?.onReceiveValue(null)
            return false
        }

        pendingFileChooserCallback?.onReceiveValue(null)
        pendingFileChooserCallback = filePathCallback
        val code = nextRequestCode.getAndIncrement()
        pendingFileChooserCode = code

        return try {
            val intent = fileChooserParams.createIntent()
            activity.startActivityForResult(intent, code)
            true
        } catch (_: ActivityNotFoundException) {
            pendingFileChooserCallback = null
            pendingFileChooserCode = -1
            filePathCallback.onReceiveValue(null)
            false
        }
    }

    fun handleActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != pendingFileChooserCode || pendingFileChooserCallback == null) {
            return false
        }
        val callback = pendingFileChooserCallback
        pendingFileChooserCallback = null
        pendingFileChooserCode = -1

        val uris: Array<Uri>? = if (resultCode == Activity.RESULT_OK && data != null) {
            val clip = data.clipData
            if (clip != null && clip.itemCount > 0) {
                Array(clip.itemCount) { i -> clip.getItemAt(i).uri }
            } else {
                FileChooserParams.parseResult(resultCode, data)
            }
        } else {
            null
        }
        callback?.onReceiveValue(uris)
        return true
    }

    override fun onCreateWindow(
        view: WebView?,
        isDialog: Boolean,
        isUserGesture: Boolean,
        resultMsg: Message?,
    ): Boolean {
        val hostWebView = view ?: return false
        val transport = resultMsg?.obj as? WebView.WebViewTransport ?: return false

        // A new tab with its own WebView, as Chrome opens a window.
        createWindow?.invoke(isDialog, isUserGesture)?.let { child ->
            transport.webView = child
            resultMsg.sendToTarget()
            return true
        }

        val tempWebView = WebView(hostWebView.context)
        var redirected = false
        tempWebView.webViewClient = object : WebViewClient() {
            private fun routeToHost(targetUrl: String?) {
                if (redirected) return
                redirected = true
                if (!targetUrl.isNullOrBlank()) {
                    hostWebView.loadUrl(targetUrl)
                }
                tempWebView.stopLoading()
                tempWebView.destroy()
            }

            override fun shouldOverrideUrlLoading(
                view: WebView,
                request: WebResourceRequest,
            ): Boolean {
                routeToHost(request.url?.toString())
                return true
            }

            override fun onPageStarted(view: WebView, url: String?, favicon: Bitmap?) {
                routeToHost(url)
            }
        }
        transport.webView = tempWebView
        resultMsg.sendToTarget()
        return true
    }

    /** window.close() in this WebView's page: Dart closes its tab. */
    override fun onCloseWindow(window: WebView?) {
        emitEvent(mapOf("type" to "onCloseWindow"))
    }

    fun dispose() {
        onHideCustomView()
        pendingFileChooserCallback?.onReceiveValue(null)
        pendingFileChooserCallback = null
        pendingFileChooserCode = -1
        for ((_, req) in pendingPermissions) {
            try {
                req.deny()
            } catch (_: Exception) {
            }
        }
        pendingPermissions.clear()
    }

    companion object {
        private val nextRequestCode = AtomicInteger(41000)

        private fun isOriginEligibleForDrm(origin: Uri?): Boolean {
            if (origin == null) return false
            val scheme = origin.scheme?.lowercase()
            val host = origin.host?.lowercase()
            return scheme == "https" ||
                (scheme == "http" && (host == "localhost" || host == "127.0.0.1"))
        }
    }
}
