package io.github.sarahrogue81.rogue_browser.extensions

import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Test

class DnrActionCounterTest {
    private val sent = mutableListOf<Map<String, Any?>>()

    @Before
    fun setUp() {
        DnrActionCounter.reset()
        DnrActionCounter.flushNow = true
        DnrActionCounter.sink = { sent.addAll(it) }
    }

    @After
    fun tearDown() {
        DnrActionCounter.sink = null
        DnrActionCounter.flushNow = false
        DnrActionCounter.reset()
    }

    private fun last(extensionId: String, appTabId: String) =
        sent.last { it["extensionId"] == extensionId && it["appTabId"] == appTabId }["count"]

    @Test
    fun countsPerTabAndExtensionAndStartsAgainOnANewPage() {
        DnrActionCounter.record("p1", "tab-a", "mb")
        DnrActionCounter.record("p1", "tab-a", "mb")
        DnrActionCounter.record("p1", "tab-a", "ubol")
        DnrActionCounter.record("p1", "tab-b", "mb")
        assertEquals(2, last("mb", "tab-a"))
        assertEquals(1, last("ubol", "tab-a"))
        assertEquals(1, last("mb", "tab-b"))

        sent.clear()
        DnrActionCounter.onNewPage("p1", "tab-a")
        // Each of the tab's counts goes back to 0; the other tab keeps its own.
        assertEquals(setOf("mb" to 0, "ubol" to 0), sent.map { it["extensionId"] to it["count"] }.toSet())
        assertEquals(1, DnrActionCounter.countFor("p1", "tab-b", "mb"))

        DnrActionCounter.record("p1", "tab-a", "mb")
        assertEquals(1, last("mb", "tab-a"))
    }

    @Test
    fun aNewPageWithNothingCountedSendsNothingAndAClosedTabIsForgotten() {
        DnrActionCounter.onNewPage("p1", "tab-a")
        assertEquals(0, sent.size)
        DnrActionCounter.record("p1", "tab-a", "mb")
        DnrActionCounter.forgetTab("tab-a")
        assertEquals(0, DnrActionCounter.countFor("p1", "tab-a", "mb"))
    }
}
