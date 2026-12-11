package io.github.sarahrogue81.rogue_browser

import android.content.Intent
import android.content.res.Configuration
import android.view.MotionEvent
import io.github.sarahrogue81.rogue_browser.platform.PlatformBridgeHandler
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class PwaActivity : FlutterActivity() {
    private val plugin = RogueBrowserPlugin()
    private var finishingAndRemovingTask = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        flutterEngine.plugins.add(plugin)
    }

    override fun getDartEntrypointFunctionName(): String = "pwaMain"

    override fun getDartEntrypointArgs(): List<String> {
        val currentIntent = intent
        val appId = currentIntent?.getStringExtra(PlatformBridgeHandler.EXTRA_PWA_APP_ID)
            ?.takeIf { it.isNotBlank() }
            ?: "default_pwa"
        val url = currentIntent?.getStringExtra(PlatformBridgeHandler.EXTRA_URL)
            ?.takeIf { it.isNotBlank() }
            ?: currentIntent?.dataString?.takeIf { it.isNotBlank() }
            ?: "about:blank"
        val title = currentIntent?.getStringExtra(PlatformBridgeHandler.EXTRA_PWA_TITLE)
            ?.takeIf { it.isNotBlank() }
            ?: "Rogue App"
        val profileId = currentIntent?.getStringExtra(PlatformBridgeHandler.EXTRA_PROFILE_ID)
            ?.takeIf { it.isNotBlank() }
            ?: "default"
        return listOf(appId, url, title, profileId)
    }

    /** A touchpad's clicks keep their buttons (see [TouchpadPointer]). */
    override fun dispatchTouchEvent(event: MotionEvent): Boolean {
        val mouse = TouchpadPointer.asMouse(event) ?: return super.dispatchTouchEvent(event)
        return try {
            super.dispatchTouchEvent(mouse)
        } finally {
            mouse.recycle()
        }
    }

    override fun onNewIntent(intent: Intent) {
        setIntent(intent)
        super.onNewIntent(intent)
    }

    override fun onPictureInPictureModeChanged(
        isInPictureInPictureMode: Boolean,
        newConfig: Configuration,
    ) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        plugin.onPictureInPictureModeChanged(isInPictureInPictureMode)
    }

    override fun finish() {
        if (finishingAndRemovingTask) {
            super.finish()
            return
        }
        finishingAndRemovingTask = true
        try {
            finishAndRemoveTask()
        } catch (_: Exception) {
            super.finish()
        } finally {
            finishingAndRemovingTask = false
        }
    }
}
