package io.github.sarahrogue81.rogue_browser.webview

import android.view.KeyEvent
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class PageContextMenuTest {
    @Test
    fun `a page's request carries its selection and whether it has an article`() {
        val request = PageContextMenu.parse("""{"text":"welcome to my website","article":true}""")!!
        assertEquals("welcome to my website", request.selectionText)
        assertTrue(request.hasArticle)
        assertEquals(false, PageContextMenu.parse("""{"text":"hi"}""")!!.hasArticle)
    }

    @Test
    fun `editable text asks for the menu even with nothing selected`() {
        val request = PageContextMenu.parse("""{"text":"","editable":true}""")!!
        assertEquals("", request.selectionText)
        assertTrue(request.editable)
    }

    @Test
    fun `each editing item is its key chord`() {
        assertEquals(KeyEvent.KEYCODE_V to true, PageContextMenu.editKey("pastePlain"))
        assertEquals(KeyEvent.KEYCODE_Z to true, PageContextMenu.editKey("redo"))
        assertEquals(KeyEvent.KEYCODE_X to false, PageContextMenu.editKey("cut"))
        assertNull(PageContextMenu.editKey("format"))
    }

    @Test
    fun `a request without a selection asks for nothing`() {
        assertNull(PageContextMenu.parse("""{"text":"   "}"""))
        assertNull(PageContextMenu.parse("""{}"""))
        assertNull(PageContextMenu.parse("not json"))
        assertNull(PageContextMenu.parse(null))
    }

    @Test
    fun `the script takes its channel off the page before the page runs`() {
        val js = PageContextMenu.JS
        assertTrue(js.contains("delete W.${PageContextMenu.CHANNEL_NAME}"))
        assertTrue(js.indexOf("delete W.") < js.indexOf("addEventListener"))
        assertTrue(js.contains("e.defaultPrevented"))
    }
}
