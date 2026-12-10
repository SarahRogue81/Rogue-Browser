package io.github.sarahrogue81.rogue_browser.extensions

import io.github.sarahrogue81.rogue_browser.extensions.ExtensionCallerRegistry.Kind
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ExtensionCallerRegistryTest {
    private val ext = "abcdefghijklmnopabcdefghijklmnop"
    private val other = "ponmlkjihgfedcbaponmlkjihgfedcba"
    private val reg = ExtensionCallerRegistry()
    private val tab = Any()
    private val otherTab = Any()

    @Test
    fun tokensAreLongRandomHex() {
        val a = reg.contentScriptToken(tab, ext, "https://a.test/")
        val b = reg.issuePageToken(tab, ext, "chrome-extension://$ext/popup.html")
        assertTrue(a.matches(Regex("[0-9a-f]{32}")))
        assertTrue(b.matches(Regex("[0-9a-f]{32}")))
        assertNotEquals(a, b)
    }

    @Test
    fun aTokenOnlyWorksInItsViewAndForItsKind() {
        val cs = reg.contentScriptToken(tab, ext.uppercase(), "https://a.test/x")
        val caller = reg.resolve(tab, cs, Kind.CONTENT_SCRIPT)!!
        assertEquals(ext, caller.extensionId)
        assertEquals("https://a.test/x", caller.pageUrl)
        assertNull(reg.resolve(otherTab, cs, Kind.CONTENT_SCRIPT))
        assertNull(reg.resolve(tab, cs, Kind.EXTENSION_PAGE))

        val page = reg.issuePageToken(tab, ext, "chrome-extension://$ext/options.html")
        assertEquals(Kind.EXTENSION_PAGE, reg.resolve(tab, page, Kind.EXTENSION_PAGE)!!.kind)
        assertNull(reg.resolve(tab, page, Kind.CONTENT_SCRIPT))

        for (bad in listOf(null, "", "x", cs.uppercase(), cs + "0", cs.dropLast(1))) {
            assertNull("'$bad'", reg.resolve(tab, bad, Kind.CONTENT_SCRIPT))
        }
    }

    @Test
    fun contentScriptTokenIsPerDocumentAndExtension() {
        val first = reg.contentScriptToken(tab, ext, "https://a.test/")
        assertEquals(first, reg.contentScriptToken(tab, ext, "https://a.test/"))
        assertNotEquals(first, reg.contentScriptToken(tab, other, "https://a.test/"))
        assertEquals(first, reg.contentScriptCaller(tab, ext)!!.token)

        val page = reg.issuePageToken(tab, ext, "chrome-extension://$ext/p.html")
        val csCall = reg.recordCall(tab, reg.resolve(tab, first, Kind.CONTENT_SCRIPT)!!, "c1")
        val pageCall = reg.recordCall(tab, reg.resolve(tab, page, Kind.EXTENSION_PAGE)!!, "p1")

        reg.newDocument(tab)
        // The old document's content scripts and their pending calls are gone ...
        assertNull(reg.resolve(tab, first, Kind.CONTENT_SCRIPT))
        assertNull(reg.contentScriptCaller(tab, ext))
        assertNull(reg.takeCall(tab, csCall))
        // ... extension-page tokens are not tied to the web document.
        assertTrue(reg.resolve(tab, page, Kind.EXTENSION_PAGE) != null)
        assertEquals("p1", reg.takeCall(tab, pageCall)!!.jsRequestId)
        assertNotEquals(first, reg.contentScriptToken(tab, ext, "https://b.test/"))
    }

    @Test
    fun callsAreAnsweredOnceAndOnlyInTheirView() {
        val caller = reg.resolve(tab, reg.contentScriptToken(tab, ext, "https://a.test/"), Kind.CONTENT_SCRIPT)!!
        val id = reg.recordCall(tab, caller, "c7")
        assertTrue(id.startsWith("rq_"))
        assertNotEquals(id, reg.recordCall(tab, caller, "c7"))
        assertNull(reg.takeCall(otherTab, id))
        assertEquals("c7", reg.takeCall(tab, id)!!.jsRequestId)
        assertNull(reg.takeCall(tab, id))
    }

    @Test
    fun pageTokensAreCapped() {
        val first = reg.issuePageToken(tab, ext, "chrome-extension://$ext/1.html")
        repeat(40) { reg.issuePageToken(tab, ext, "chrome-extension://$ext/$it.html") }
        assertNull(reg.resolve(tab, first, Kind.EXTENSION_PAGE))
    }

    @Test
    fun isolationIsPerView() {
        assertFalse(reg.isIsolationReady(tab))
        reg.markIsolationReady(tab)
        assertTrue(reg.isIsolationReady(tab))
        assertFalse(reg.isIsolationReady(otherTab))
    }

    @Test
    fun sameOrigin() {
        assertTrue(ExtensionCallerRegistry.isSameOrigin("https://A.test/path?q#f", "https://a.test"))
        assertTrue(ExtensionCallerRegistry.isSameOrigin("https://a.test:443/", "https://a.test"))
        assertTrue(ExtensionCallerRegistry.isSameOrigin("http://a.test:8080/", "http://a.test:8080"))
        assertFalse(ExtensionCallerRegistry.isSameOrigin("https://a.test/", "http://a.test"))
        assertFalse(ExtensionCallerRegistry.isSameOrigin("https://a.test/", "https://evil.a.test"))
        assertFalse(ExtensionCallerRegistry.isSameOrigin("https://a.test/", "https://a.test:8443"))
        assertFalse(ExtensionCallerRegistry.isSameOrigin("https://a.test/", "null"))
        assertFalse(ExtensionCallerRegistry.isSameOrigin("not a url", "https://a.test"))
    }

    @Test
    fun framedPagesGetFrameIdsAndCollectTheirOwnAnswers() {
        val top = reg.issuePageToken(tab, ext, "chrome-extension://$ext/popup.html")
        val f1 = reg.issuePageToken(tab, ext, "chrome-extension://$ext/zapper-ui.html", inFrame = true)
        val f2 = reg.issuePageToken(tab, ext, "chrome-extension://$ext/picker-ui.html", inFrame = true)
        assertEquals(0, reg.resolve(tab, top, Kind.EXTENSION_PAGE)!!.frameId)
        val c1 = reg.resolve(tab, f1, Kind.EXTENSION_PAGE)!!
        assertEquals(1, c1.frameId)
        assertEquals(2, reg.resolve(tab, f2, Kind.EXTENSION_PAGE)!!.frameId)

        reg.queueFrameReply(tab, c1, """{"id":"a","result":1,"error":null}""")
        reg.queueFrameReply(tab, c1, """{"id":"b","result":2,"error":null}""")
        // Only that frame's token, in its own view, gets them, once.
        assertEquals("[]", reg.takeFrameReplies(otherTab, f1))
        assertEquals("[]", reg.takeFrameReplies(tab, f2))
        assertEquals("[]", reg.takeFrameReplies(tab, top))
        assertEquals("[]", reg.takeFrameReplies(tab, null))
        assertEquals(
            """[{"id":"a","result":1,"error":null},{"id":"b","result":2,"error":null}]""",
            reg.takeFrameReplies(tab, f1),
        )
        assertEquals("[]", reg.takeFrameReplies(tab, f1))
    }
}
