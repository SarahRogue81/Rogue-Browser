package io.github.sarahrogue81.rogue_browser.webview

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class BrowserIdentityTest {
    private val desktop =
        "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/136.0.0.0 Safari/537.36"
    private val mobile =
        "Mozilla/5.0 (Linux; Android 17; Mobile) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/136.0.0.0 Mobile Safari/537.36"

    @Test
    fun builtInUserAgentsTakeTheWebViewsVersionInReducedForm() {
        assertEquals(
            "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/143.0.0.0 Safari/537.36",
            BrowserIdentity.userAgentFor(desktop, "143.0.7499.40"),
        )
        assertEquals(
            "Mozilla/5.0 (Linux; Android 17; Mobile) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/143.0.0.0 Mobile Safari/537.36",
            BrowserIdentity.userAgentFor(mobile, "143.0.7499.40"),
        )
        val custom = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) Chrome/120.0.0.0 Safari/537.36"
        assertEquals(custom, BrowserIdentity.userAgentFor(custom, "143.0.7499.40"))
    }

    /** What real Chrome sends in Sec-CH-UA, by major version. */
    @Test
    fun brandListMatchesChromium() {
        fun brands(major: Int) =
            BrowserIdentity.brandList(major, "$major.0.1.2").joinToString(", ") { "${it.brand};v=${it.major}" }
        assertEquals("Not_A Brand;v=8, Chromium;v=120, Google Chrome;v=120", brands(120))
        assertEquals("Chromium;v=124, Google Chrome;v=124, Not-A.Brand;v=99", brands(124))
        assertEquals("Google Chrome;v=131, Chromium;v=131, Not_A Brand;v=24", brands(131))
    }

    @Test
    fun hintsAgreeWithTheUserAgent() {
        val ua = BrowserIdentity.userAgentFor(desktop, "143.0.7499.40")
        val h = BrowserIdentity.hintsFor(ua, "143.0.7499.40")!!
        assertEquals("Linux", h.platform)
        assertEquals("", h.platformVersion)
        assertEquals("x86", h.architecture)
        assertEquals(false, h.mobile)
        assertEquals("143.0.7499.40", h.fullVersion)
        assertEquals(setOf("143.0.7499.40", "24.0.0.0"), h.brands.map { it.full }.toSet())

        val m = BrowserIdentity.hintsFor(BrowserIdentity.userAgentFor(mobile, "143.0.7499.40"), "143.0.7499.40")!!
        assertEquals("Android", m.platform)
        assertEquals("17", m.platformVersion)
        assertEquals(true, m.mobile)

        // A custom UA claiming another version reports that version.
        val c = BrowserIdentity.hintsFor("Mozilla/5.0 (Windows NT 10.0) Chrome/120.0.0.0 Safari/537.36", "143.0.7499.40")!!
        assertEquals("120.0.0.0", c.fullVersion)
        assertEquals("Windows", c.platform)
        assertNull(
            BrowserIdentity.hintsFor("Mozilla/5.0 (X11; Linux x86_64; rv:128.0) Gecko/20100101 Firefox/128.0", "143.0.1.2"),
        )
    }
}
