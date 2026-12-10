package io.github.sarahrogue81.rogue_browser.webview

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.view.InputDevice
import android.view.MotionEvent
import android.webkit.WebView

/** A tab's WebView: mouse buttons reach the page only where it is on top (see [MouseButtonGate]). */
internal class RogueWebView(context: Context) : WebView(context) {
    private val handler = Handler(Looper.getMainLooper())
    private val mouseGate = MouseButtonGate<MotionEvent>(
        isMouse = { it.isFromSource(InputDevice.SOURCE_MOUSE) },
        action = { it.actionMasked },
        hold = { MotionEvent.obtain(it) },
        release = { it.recycle() },
        deliver = { super.dispatchGenericMotionEvent(it) },
        schedule = { delay, run -> handler.postDelayed(run, delay) },
    )

    override fun dispatchGenericMotionEvent(event: MotionEvent): Boolean =
        mouseGate.onGenericMotion(event) || super.dispatchGenericMotionEvent(event)

    override fun dispatchTouchEvent(event: MotionEvent): Boolean {
        var handled = false
        mouseGate.onTouchFromFlutter(event) { handled = super.dispatchTouchEvent(event) }
        return handled
    }
}
