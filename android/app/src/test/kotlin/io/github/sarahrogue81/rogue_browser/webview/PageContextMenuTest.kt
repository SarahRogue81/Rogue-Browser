package io.github.sarahrogue81.rogue_browser.webview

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
