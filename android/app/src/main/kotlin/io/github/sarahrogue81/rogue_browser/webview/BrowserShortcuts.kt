package io.github.sarahrogue81.rogue_browser.webview

import android.view.KeyEvent

/**
 * The browser's keyboard shortcuts while a page has the keyboard, as Chrome
 * runs them. Android sends a focused WebView every key, so Rogue's own
 * shortcuts (Flutter's) never see them. Chrome lets the page have a key
 * first, and runs the browser's shortcut only if the page didn't take it
 * (didn't cancel it), except for a few reserved ones a page can never
 * have: new tab, close tab, reopen a closed tab, new incognito window
 * (accelerator_table.cc's kReservedCommandIds).
 */
internal object BrowserShortcuts {
    /** The browser command [keyCode] with these modifiers runs, or null. */
    fun commandFor(keyCode: Int, ctrl: Boolean, shift: Boolean, alt: Boolean): String? {
        if (ctrl && !alt) {
            return when (keyCode) {
                KeyEvent.KEYCODE_T -> if (shift) "reopenTab" else "newTab"
                KeyEvent.KEYCODE_W -> if (shift) null else "closeTab"
                KeyEvent.KEYCODE_N -> if (shift) "newIncognitoTab" else null
                KeyEvent.KEYCODE_L -> if (shift) null else "focusOmnibox"
                KeyEvent.KEYCODE_F -> if (shift) null else "find"
                KeyEvent.KEYCODE_B -> if (shift) "toggleBookmarksBar" else null
                KeyEvent.KEYCODE_R -> if (shift) "hardReload" else "reload"
                KeyEvent.KEYCODE_F5 -> if (shift) null else "hardReload"
                KeyEvent.KEYCODE_P -> if (shift) null else "print"
                KeyEvent.KEYCODE_S -> if (shift) null else "savePage"
                KeyEvent.KEYCODE_U -> if (shift) null else "viewSource"
                else -> null
            }
        }
        if (!ctrl && alt && shift && keyCode == KeyEvent.KEYCODE_R) return "readingMode"
        if (!ctrl && alt && !shift) {
            when (keyCode) {
                KeyEvent.KEYCODE_DPAD_LEFT -> return "back"
                KeyEvent.KEYCODE_DPAD_RIGHT -> return "forward"
            }
        }
        if (!ctrl && !alt && shift && keyCode == KeyEvent.KEYCODE_F5) return "hardReload"
        if (!ctrl && !alt && !shift) {
            return when (keyCode) {
                KeyEvent.KEYCODE_F5 -> "reload"
                KeyEvent.KEYCODE_F11 -> "toggleFullscreen"
                else -> null
            }
        }
        return null
    }

    /** The browser has these before the page does. */
    fun isReserved(command: String): Boolean = command in RESERVED

    /** The command moves the keyboard to Rogue's own UI. */
    fun movesKeyboard(command: String): Boolean = command == "focusOmnibox" || command == "find" || command == "savePage"

    private val RESERVED = setOf("newTab", "closeTab", "reopenTab", "newIncognitoTab")

    fun commandFor(event: KeyEvent): String? =
        commandFor(event.keyCode, event.isCtrlPressed, event.isShiftPressed, event.isAltPressed)
}
