package io.github.sarahrogue81.rogue_browser

import android.content.Intent
import android.content.res.Configuration
import android.view.MotionEvent
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private val plugin = RogueBrowserPlugin()

    override fun onCreate(savedInstanceState: Bundle?) {
        intent = LaunchIntents.forStartup(intent, savedInstanceState != null, referrer)
        super.onCreate(savedInstanceState)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        flutterEngine.plugins.add(plugin)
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
}
