package io.github.sarahrogue81.rogue_browser.webview

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class PageSourceTest {
    @Test
    fun `only web pages are fetched`() {
        assertTrue(PageSource.isFetchable("https://sarah-rogue.me/"))
        assertTrue(PageSource.isFetchable("http://sarah-rogue.me/"))
        assertFalse(PageSource.isFetchable("data:text/html,hi"))
        assertFalse(PageSource.isFetchable("file:///sdcard/a.html"))
        assertFalse(PageSource.isFetchable(null))
    }

    @Test
    fun `a view-source address names a web page`() {
        assertTrue(PageSource.isViewSource("view-source:https://sarah-rogue.me/"))
        assertTrue(PageSource.isViewSource("view-source:http://sarah-rogue.me/a"))
        assertFalse(PageSource.isViewSource("view-source:file:///sdcard/a.html"))
        assertFalse(PageSource.isViewSource("https://sarah-rogue.me/"))
        assertFalse(PageSource.isViewSource(null))
    }

    @Test
    fun `the charset comes from the content type`() {
        assertEquals(Charsets.ISO_8859_1, PageSource.charsetOf("text/html; charset=ISO-8859-1"))
        assertEquals(Charsets.UTF_8, PageSource.charsetOf("text/html; charset=\"utf-8\""))
        assertEquals(Charsets.UTF_8, PageSource.charsetOf("text/html"))
        assertEquals(Charsets.UTF_8, PageSource.charsetOf("text/html; charset=nonsense-9"))
        assertEquals(Charsets.UTF_8, PageSource.charsetOf(null))
    }
}
