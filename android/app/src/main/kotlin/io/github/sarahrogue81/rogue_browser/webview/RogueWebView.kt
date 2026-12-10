package io.github.sarahrogue81.rogue_browser.webview

import android.content.Context
import android.graphics.Rect
import android.os.Handler
import android.os.Looper
import android.view.ActionMode
import android.view.InputDevice
import android.view.MotionEvent
import android.view.View
import android.webkit.WebView

/**
 * A tab's WebView: mouse buttons reach the page only where it is on top (see
 * [MouseButtonGate]); its text menu has extensions' items ([selectionMenu]).
 */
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

    /** Adds extensions' items to the menu over selected or editable text, when set. */
    var selectionMenu: ExtensionSelectionMenu? = null

    override fun startActionMode(callback: ActionMode.Callback?, type: Int): ActionMode? {
        val menu = selectionMenu
        return super.startActionMode(if (menu == null || callback == null) callback else menu.wrap(callback), type)
    }

    /** Set while the page lost focus only because the tab was hidden. */
    private var hiddenWithFocus = false
    private var focusChanges = 0

    /**
     * A tab hidden while the page has focus (another tab shown) keeps its
     * selection and gets its focus back when shown, as in Chrome. WebView
     * clears the selection as it loses focus, so the selection is saved
     * before WebView hears of it.
     */
    override fun onFocusChanged(gainFocus: Boolean, direction: Int, previouslyFocusedRect: Rect?) {
        val change = ++focusChanges
        if (!gainFocus && !isShown && isAttachedToWindow) {
            hiddenWithFocus = true
            evaluateJavascript(SelectionSnapshot.save(HIDDEN_TAB_KEY)) {
                if (change == focusChanges) blur(direction, previouslyFocusedRect)
            }
            return
        }
        if (gainFocus) hiddenWithFocus = false
        super.onFocusChanged(gainFocus, direction, previouslyFocusedRect)
    }

    private fun blur(direction: Int, previouslyFocusedRect: Rect?) =
        super.onFocusChanged(false, direction, previouslyFocusedRect)

    override fun onVisibilityChanged(changedView: View, visibility: Int) {
        super.onVisibilityChanged(changedView, visibility)
        if (hiddenWithFocus && isShown) {
            hiddenWithFocus = false
            requestFocus()
            evaluateJavascript(SelectionSnapshot.restore(HIDDEN_TAB_KEY), null)
        }
    }

    override fun dispatchGenericMotionEvent(event: MotionEvent): Boolean =
        mouseGate.onGenericMotion(event) || super.dispatchGenericMotionEvent(event)

    override fun dispatchTouchEvent(event: MotionEvent): Boolean {
        var handled = false
        mouseGate.onTouchFromFlutter(event) { handled = super.dispatchTouchEvent(event) }
        return handled
    }

    private companion object {
        const val HIDDEN_TAB_KEY = "rogue.hiddenTabSelection"
    }
}
