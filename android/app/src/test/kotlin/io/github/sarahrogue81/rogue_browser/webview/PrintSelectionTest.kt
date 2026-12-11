package io.github.sarahrogue81.rogue_browser.webview

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class PrintSelectionTest {
    @Test
    fun `the selection's HTML comes from evaluateJavascript's JSON`() {
        assertEquals("<h1>welcome to my website</h1>", PrintSelection.decode("\"<h1>welcome to my website<\\/h1>\""))
    }

    @Test
    fun `no selection prints the page`() {
        assertNull(PrintSelection.decode(null))
        assertNull(PrintSelection.decode("null"))
        assertNull(PrintSelection.decode("\"  \""))
    }
}
