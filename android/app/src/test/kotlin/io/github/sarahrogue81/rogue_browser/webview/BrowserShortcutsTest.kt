package io.github.sarahrogue81.rogue_browser.webview

import android.view.KeyEvent
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class BrowserShortcutsTest {
    private fun ctrl(key: Int, shift: Boolean = false) = BrowserShortcuts.commandFor(key, true, shift, false)

    @Test
    fun `the browser's shortcuts are Chrome's keys`() {
        assertEquals("newTab", ctrl(KeyEvent.KEYCODE_T))
        assertEquals("reopenTab", ctrl(KeyEvent.KEYCODE_T, shift = true))
        assertEquals("closeTab", ctrl(KeyEvent.KEYCODE_W))
        assertEquals("newIncognitoTab", ctrl(KeyEvent.KEYCODE_N, shift = true))
        assertEquals("focusOmnibox", ctrl(KeyEvent.KEYCODE_L))
        assertEquals("find", ctrl(KeyEvent.KEYCODE_F))
        assertEquals("toggleBookmarksBar", ctrl(KeyEvent.KEYCODE_B, shift = true))
        assertEquals("reload", ctrl(KeyEvent.KEYCODE_R))
        assertEquals("print", ctrl(KeyEvent.KEYCODE_P))
        assertEquals("savePage", ctrl(KeyEvent.KEYCODE_S))
        assertEquals("viewSource", ctrl(KeyEvent.KEYCODE_U))
        assertEquals("hardReload", ctrl(KeyEvent.KEYCODE_R, shift = true))
        assertEquals("hardReload", ctrl(KeyEvent.KEYCODE_F5))
        assertEquals("hardReload", BrowserShortcuts.commandFor(KeyEvent.KEYCODE_F5, false, true, false))
        assertEquals("reload", BrowserShortcuts.commandFor(KeyEvent.KEYCODE_F5, false, false, false))
        assertEquals("toggleFullscreen", BrowserShortcuts.commandFor(KeyEvent.KEYCODE_F11, false, false, false))
        assertEquals("readingMode", BrowserShortcuts.commandFor(KeyEvent.KEYCODE_R, false, true, true))
        assertEquals("back", BrowserShortcuts.commandFor(KeyEvent.KEYCODE_DPAD_LEFT, false, false, true))
        assertEquals("forward", BrowserShortcuts.commandFor(KeyEvent.KEYCODE_DPAD_RIGHT, false, false, true))
    }

    @Test
    fun `the page's own keys are left to it`() {
        assertNull(ctrl(KeyEvent.KEYCODE_C))
        assertNull(ctrl(KeyEvent.KEYCODE_V))
        assertNull(ctrl(KeyEvent.KEYCODE_B))
        assertNull(ctrl(KeyEvent.KEYCODE_N))
        assertNull(BrowserShortcuts.commandFor(KeyEvent.KEYCODE_R, false, false, false))
        assertNull(BrowserShortcuts.commandFor(KeyEvent.KEYCODE_T, true, false, true))
        // Alt+Up and Alt+Down are not the browser's (AltArrowKeys keeps them from scrolling).
        assertNull(BrowserShortcuts.commandFor(KeyEvent.KEYCODE_DPAD_UP, false, false, true))
        assertNull(BrowserShortcuts.commandFor(KeyEvent.KEYCODE_DPAD_DOWN, false, false, true))
        // Shift+Alt+Left selects text in some editors; not back.
        assertNull(BrowserShortcuts.commandFor(KeyEvent.KEYCODE_DPAD_LEFT, false, true, true))
    }

    @Test
    fun `only Chrome's reserved shortcuts go before the page`() {
        for (c in listOf("newTab", "closeTab", "reopenTab", "newIncognitoTab")) assertTrue(c, BrowserShortcuts.isReserved(c))
        for (c in listOf("focusOmnibox", "find", "reload", "print", "hardReload", "readingMode", "back", "forward", "toggleFullscreen", "toggleBookmarksBar", "savePage", "viewSource")) {
            assertFalse(c, BrowserShortcuts.isReserved(c))
        }
        assertTrue(BrowserShortcuts.movesKeyboard("focusOmnibox"))
        assertTrue(BrowserShortcuts.movesKeyboard("savePage"))
        assertFalse(BrowserShortcuts.movesKeyboard("reload"))
        assertFalse(BrowserShortcuts.movesKeyboard("viewSource"))
    }
}
