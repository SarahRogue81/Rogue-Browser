package io.github.sarahrogue81.rogue_browser.webview

import android.content.Context
import android.graphics.PointF
import android.graphics.Rect
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.ActionMode
import android.view.InputDevice
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import io.flutter.embedding.android.FlutterView
import android.webkit.WebSettings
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

    /**
     * Rogue's page menu ([PageContextMenu]) takes focus from the page, and
     * WebView clears the selection then; Chrome's menu leaves it. So it is
     * saved as the menu opens and put back, with the page's focus, as the
     * menu closes (before the chosen item runs).
     */
    fun savePageMenuSelection() = evaluateJavascript(SelectionSnapshot.save(PAGE_MENU_KEY)) {
        // The menu is Flutter's, but keys go to the focused Android view:
        // Flutter's gets them while the menu is open (Esc, arrow keys).
        if (isAttachedToWindow) flutterView()?.requestFocus()
    }

    private fun flutterView(): View? {
        var p = parent
        while (p != null) {
            if (p is FlutterView) return p
            p = p.parent
        }
        return null
    }

    fun restorePageMenuSelection(done: () -> Unit) {
        requestFocus()
        evaluateJavascript(SelectionSnapshot.restore(PAGE_MENU_KEY)) { done() }
    }

    /** Set while a reload skips the cache, until that load finishes. */
    private var bypassingCache = false

    /**
     * Reloads the page and everything in it from the network, as Chrome's
     * Ctrl+Shift+R (IDC_RELOAD_BYPASSING_CACHE). The disk cache is kept, just
     * not used for this load (LOAD_NO_CACHE). Blink also keeps files in
     * memory, which no cache mode reaches and which a reload would still
     * use (the page's pictures, for one), so that is emptied: clearCache(false)
     * empties only memory, so other tabs at most read a file from disk again.
     */
    fun reloadBypassingCache() {
        settings.cacheMode = WebSettings.LOAD_NO_CACHE
        bypassingCache = true
        clearCache(false)
        reload()
    }

    /** The main frame finished loading: later loads use the cache again. */
    fun onLoadFinished() {
        if (!bypassingCache) return
        bypassingCache = false
        settings.cacheMode = WebSettings.LOAD_DEFAULT
    }

    /** Runs a browser shortcut ([BrowserShortcuts]) typed while the page has the keyboard; null: none. */
    var onBrowserShortcut: ((String) -> Unit)? = null

    /** The up of a reserved shortcut whose down the browser took. */
    private var reservedKeyDown = -1

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        val run = onBrowserShortcut
        if (run != null) {
            if (event.action == KeyEvent.ACTION_UP && event.keyCode == reservedKeyDown) {
                reservedKeyDown = -1
                return true
            }
            if (event.action == KeyEvent.ACTION_DOWN) {
                val command = BrowserShortcuts.commandFor(event)
                if (command != null && BrowserShortcuts.isReserved(command)) {
                    reservedKeyDown = event.keyCode
                    runShortcut(run, command)
                    return true
                }
            }
        }
        return super.dispatchKeyEvent(event)
    }

    /** A key the page didn't take (WebViewClient.onUnhandledKeyEvent). */
    fun onUnhandledKey(event: KeyEvent) {
        val run = onBrowserShortcut ?: return
        if (event.action != KeyEvent.ACTION_DOWN) return
        val command = BrowserShortcuts.commandFor(event) ?: return
        if (!BrowserShortcuts.isReserved(command)) runShortcut(run, command)
    }

    private fun runShortcut(run: (String) -> Unit, command: String) {
        // Typing goes where the shortcut puts it (the address bar, the find
        // bar), which is Flutter's, so Flutter's view takes the keyboard.
        if (BrowserShortcuts.movesKeyboard(command)) flutterView()?.requestFocus()
        run(command)
    }

    /** Where (view pixels) and when the mouse's right button last went down. */
    private var secondaryPress: Triple<Float, Float, Long>? = null

    /**
     * The point of a right-click made just now, once: a page's request for
     * Rogue's menu ([PageContextMenu]) counts only after a real one.
     */
    fun takeSecondaryPress(): PointF? {
        val press = secondaryPress ?: return null
        secondaryPress = null
        if (SystemClock.uptimeMillis() - press.third > PRESS_FRESH_MS) return null
        return PointF(press.first, press.second)
    }

    override fun dispatchGenericMotionEvent(event: MotionEvent): Boolean {
        if (event.actionMasked == MotionEvent.ACTION_BUTTON_PRESS &&
            event.actionButton == MotionEvent.BUTTON_SECONDARY &&
            event.isFromSource(InputDevice.SOURCE_MOUSE)
        ) {
            secondaryPress = Triple(event.x, event.y, SystemClock.uptimeMillis())
        }
        return mouseGate.onGenericMotion(event) || super.dispatchGenericMotionEvent(event)
    }

    override fun dispatchTouchEvent(event: MotionEvent): Boolean {
        var handled = false
        mouseGate.onTouchFromFlutter(event) { handled = super.dispatchTouchEvent(event) }
        return handled
    }

    private companion object {
        const val HIDDEN_TAB_KEY = "rogue.hiddenTabSelection"
        const val PAGE_MENU_KEY = "rogue.pageMenuSelection"
        const val PRESS_FRESH_MS = 2000L
    }
}
