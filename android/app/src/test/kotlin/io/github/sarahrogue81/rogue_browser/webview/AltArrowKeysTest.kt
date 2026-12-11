package io.github.sarahrogue81.rogue_browser.webview

import org.junit.Assert.assertTrue
import org.junit.Test

class AltArrowKeysTest {
    @Test
    fun `only Alt+Up and Alt+Down lose their default, and only if the page left it`() {
        val js = AltArrowKeys.JS
        assertTrue(js.contains("e.defaultPrevented"))
        assertTrue(js.contains("!e.altKey || e.ctrlKey || e.metaKey"))
        assertTrue(js.contains("'ArrowUp'") && js.contains("'ArrowDown'"))
        assertTrue(!js.contains("ArrowLeft") && !js.contains("ArrowRight"))
    }
}
