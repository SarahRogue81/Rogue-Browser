package io.github.sarahrogue81.rogue_browser.platform

import android.app.Activity
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.content.pm.ShortcutInfo
import android.content.pm.ShortcutManager
import android.graphics.BitmapFactory
import android.graphics.drawable.Icon
import android.net.Uri
import android.view.WindowInsets
import android.view.WindowInsetsController
import io.github.sarahrogue81.rogue_browser.R
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

class PlatformBridgeHandler(
    context: Context,
    messenger: BinaryMessenger,
    initialActivity: Activity? = null,
) : MethodChannel.MethodCallHandler {

    private val appContext = context.applicationContext
    private val methodChannel = MethodChannel(messenger, CHANNEL_NAME)

    @Volatile
    private var activity: Activity? = initialActivity

    init {
        methodChannel.setMethodCallHandler(this)
    }

    fun attachActivity(activity: Activity?) {
        this.activity = activity
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getAppDirectories" -> handleGetAppDirectories(result)
            "shareUrl" -> handleShareUrl(call, result)
            "pinShortcut" -> handlePinShortcut(call, result)
            "launchPwaWindow" -> handleLaunchPwaWindow(call, result)
            "openInMainBrowser" -> handleOpenInMainBrowser(call, result)
            "getInitialLaunchParams" -> handleGetInitialLaunchParams(result)
            "setFullscreen" -> handleSetFullscreen(call, result)
            "copyToClipboard" -> handleCopyToClipboard(call, result)
            "copyImageToClipboard" -> {
                val png = call.argument<ByteArray>("png")
                if (png == null || png.isEmpty()) {
                    result.success(false)
                } else {
                    ClipboardImageProvider.copy(appContext, png, call.argument<String>("fileName") ?: "image.png")
                    result.success(true)
                }
            }
            "openCastSettings" -> {
                // Chrome's Cast… picks a screen to cast the tab to; on
                // Android the system's Cast screen does that.
                val intent = android.content.Intent(android.provider.Settings.ACTION_CAST_SETTINGS)
                val ctx = activity ?: appContext
                if (activity == null) intent.addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK)
                result.success(
                    try {
                        ctx.startActivity(intent)
                        true
                    } catch (_: Exception) {
                        false
                    },
                )
            }
            else -> result.notImplemented()
        }
    }

    private fun handleGetAppDirectories(result: MethodChannel.Result) {
        val filesDir = appContext.filesDir.absolutePath
        val cacheDir = appContext.cacheDir.absolutePath
        val extensionsDir = File(appContext.filesDir, "extensions").apply { mkdirs() }.absolutePath
        result.success(
            mapOf(
                "filesDir" to filesDir,
                "cacheDir" to cacheDir,
                "extensionsDir" to extensionsDir,
            ),
        )
    }

    private fun handleShareUrl(call: MethodCall, result: MethodChannel.Result) {
        val url = call.argument<String>("url")
        if (url.isNullOrBlank()) {
            result.success(false)
            return
        }
        val title = call.argument<String>("title")
        val sendIntent = Intent(Intent.ACTION_SEND).apply {
            type = "text/plain"
            putExtra(Intent.EXTRA_TEXT, url)
            if (!title.isNullOrBlank()) {
                putExtra(Intent.EXTRA_SUBJECT, title)
            }
        }
        // Shared text (from a page's menu) is not a link.
        val chooserTitle = title ?: if (android.webkit.URLUtil.isNetworkUrl(url)) "Share link" else "Share"
        val chooser = Intent.createChooser(sendIntent, chooserTitle)
        val targetContext = activity ?: appContext
        if (activity == null) {
            chooser.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        val launched = try {
            targetContext.startActivity(chooser)
            true
        } catch (_: Exception) {
            false
        }
        result.success(launched)
    }

    private fun handlePinShortcut(call: MethodCall, result: MethodChannel.Result) {
        val id = call.argument<String>("id")
        val label = call.argument<String>("label")
        val url = call.argument<String>("url")
        val profileId = call.argument<String>("profileId") ?: "default"
        val openAsWindow = call.argument<Boolean>("openAsWindow") ?: false
        val iconPngBytes = call.argument<ByteArray>("iconPngBytes")

        if (id.isNullOrBlank() || label.isNullOrBlank() || url.isNullOrBlank()) {
            result.success(false)
            return
        }

        val shortcutManager = appContext.getSystemService(ShortcutManager::class.java)
        if (shortcutManager == null || !shortcutManager.isRequestPinShortcutSupported) {
            result.success(false)
            return
        }

        val targetIntent = if (openAsWindow) {
            Intent().setClassName(appContext, PWA_ACTIVITY_CLASS).apply {
                action = Intent.ACTION_VIEW
                data = Uri.parse(url)
                addFlags(Intent.FLAG_ACTIVITY_NEW_DOCUMENT or Intent.FLAG_ACTIVITY_MULTIPLE_TASK)
                putExtra(EXTRA_URL, url)
                putExtra(EXTRA_PROFILE_ID, profileId)
                putExtra(EXTRA_IS_PWA, true)
                putExtra(EXTRA_PWA_APP_ID, id)
                putExtra(EXTRA_PWA_TITLE, label)
            }
        } else {
            Intent().setClassName(appContext, MAIN_ACTIVITY_CLASS).apply {
                action = Intent.ACTION_VIEW
                data = Uri.parse(url)
                putExtra(EXTRA_URL, url)
                putExtra(EXTRA_PROFILE_ID, profileId)
            }
        }

        val icon = buildShortcutIcon(iconPngBytes)
        val shortcutInfo = ShortcutInfo.Builder(appContext, id)
            .setShortLabel(label)
            .setLongLabel(label)
            .setIcon(icon)
            .setIntent(targetIntent)
            .build()

        val pinned = try {
            shortcutManager.requestPinShortcut(shortcutInfo, null)
        } catch (_: Exception) {
            false
        }
        result.success(pinned)
    }

    private fun handleLaunchPwaWindow(call: MethodCall, result: MethodChannel.Result) {
        val args = call.arguments as? Map<*, *>
        val startUrl = args?.get("startUrl") as? String
        if (startUrl.isNullOrBlank()) {
            result.success(false)
            return
        }
        val id = args["id"] as? String ?: ""
        val profileId = args["profileId"] as? String ?: "default"
        val name = args["name"] as? String ?: "App"

        val intent = Intent().setClassName(appContext, PWA_ACTIVITY_CLASS).apply {
            action = Intent.ACTION_VIEW
            data = Uri.parse(startUrl)
            addFlags(Intent.FLAG_ACTIVITY_NEW_DOCUMENT or Intent.FLAG_ACTIVITY_MULTIPLE_TASK)
            if (activity == null) {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            putExtra(EXTRA_URL, startUrl)
            putExtra(EXTRA_PROFILE_ID, profileId)
            putExtra(EXTRA_IS_PWA, true)
            putExtra(EXTRA_PWA_APP_ID, id)
            putExtra(EXTRA_PWA_TITLE, name)
        }
        val launched = try {
            (activity ?: appContext).startActivity(intent)
            true
        } catch (_: Exception) {
            false
        }
        result.success(launched)
    }

    private fun handleOpenInMainBrowser(call: MethodCall, result: MethodChannel.Result) {
        val url = call.argument<String>("url")
        if (url.isNullOrBlank()) {
            result.success(false)
            return
        }
        val profileId = call.argument<String>("profileId")

        val intent = Intent().setClassName(appContext, MAIN_ACTIVITY_CLASS).apply {
            action = Intent.ACTION_VIEW
            data = Uri.parse(url)
            addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_NEW_TASK)
            putExtra(EXTRA_URL, url)
            if (!profileId.isNullOrBlank()) {
                putExtra(EXTRA_PROFILE_ID, profileId)
            }
        }
        val launched = try {
            (activity ?: appContext).startActivity(intent)
            true
        } catch (_: Exception) {
            false
        }
        result.success(launched)
    }

    private fun handleGetInitialLaunchParams(result: MethodChannel.Result) {
        val intent = activity?.intent
        val isPwa = intent?.getBooleanExtra(EXTRA_IS_PWA, false) ?: false
        val pwaAppId = intent?.getStringExtra(EXTRA_PWA_APP_ID)
        val pwaTitle = intent?.getStringExtra(EXTRA_PWA_TITLE)
        val profileId = intent?.getStringExtra(EXTRA_PROFILE_ID)
        val extraUrl = intent?.getStringExtra(EXTRA_URL)
        val initialUrl = extraUrl
            ?: if (intent?.action == Intent.ACTION_VIEW) intent.dataString else null

        result.success(
            mapOf(
                "initialUrl" to initialUrl,
                "isPwa" to isPwa,
                "pwaAppId" to pwaAppId,
                "pwaTitle" to pwaTitle,
                "profileId" to profileId,
            ),
        )
    }

    private fun handleSetFullscreen(call: MethodCall, result: MethodChannel.Result) {
        val enabled = call.argument<Boolean>("enabled") ?: false
        val currentActivity = activity
        if (currentActivity != null) {
            currentActivity.runOnUiThread {
                val controller = currentActivity.window?.insetsController
                if (controller != null) {
                    if (enabled) {
                        controller.hide(WindowInsets.Type.systemBars())
                        controller.systemBarsBehavior =
                            WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
                    } else {
                        controller.show(WindowInsets.Type.systemBars())
                    }
                }
            }
        }
        result.success(null)
    }

    private fun handleCopyToClipboard(call: MethodCall, result: MethodChannel.Result) {
        val text = call.argument<String>("text") ?: ""
        val clipboard = appContext.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
        clipboard?.setPrimaryClip(ClipData.newPlainText("Rogue Browser", text))
        result.success(null)
    }

    private fun buildShortcutIcon(iconPngBytes: ByteArray?): Icon {
        if (iconPngBytes != null && iconPngBytes.isNotEmpty()) {
            val bitmap = BitmapFactory.decodeByteArray(iconPngBytes, 0, iconPngBytes.size)
            if (bitmap != null) {
                return Icon.createWithBitmap(bitmap)
            }
        }
        return Icon.createWithResource(appContext, R.mipmap.ic_launcher)
    }

    fun dispose() {
        methodChannel.setMethodCallHandler(null)
    }

    companion object {
        const val CHANNEL_NAME = "rogue_browser/platform"
        const val PWA_ACTIVITY_CLASS = "io.github.sarahrogue81.rogue_browser.PwaActivity"
        const val MAIN_ACTIVITY_CLASS = "io.github.sarahrogue81.rogue_browser.MainActivity"

        const val EXTRA_URL = "rogue_extra_url"
        const val EXTRA_PROFILE_ID = "rogue_extra_profile_id"
        const val EXTRA_IS_PWA = "rogue_extra_is_pwa"
        const val EXTRA_PWA_APP_ID = "rogue_extra_pwa_app_id"
        const val EXTRA_PWA_TITLE = "rogue_extra_pwa_title"
    }
}
