package io.github.sarahrogue81.rogue_browser.extensions

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

class ExtensionPatternMatcherTest {
    /** Finds the repo's test/fixtures dir from the Gradle module working dir. */
    private fun fixture(name: String): File {
        var dir: File? = File("").absoluteFile
        while (dir != null) {
            val candidate = File(dir, "test/fixtures/$name")
            if (candidate.isFile) return candidate
            dir = dir.parentFile
        }
        error("test/fixtures/$name not found above ${File("").absolutePath}")
    }

    @Test
    fun matchesSharedParityCases() {
        val cases = JSONObject(fixture("match_pattern_cases.json").readText())
            .getJSONArray("cases")
        assertTrue(cases.length() > 0)
        val failures = mutableListOf<String>()
        for (i in 0 until cases.length()) {
            val c = cases.getJSONObject(i)
            val pattern = c.getString("pattern")
            val url = c.getString("url")
            val expected = c.getBoolean("expected")
            val actual = ExtensionPatternMatcher.matchesPattern(pattern, url)
            if (actual != expected) failures += "$pattern vs $url: expected $expected, got $actual"
        }
        assertTrue(failures.joinToString("\n"), failures.isEmpty())
    }

    @Test
    fun splitUrlKeepsEncodingAndDropsFragment() {
        val parts = ExtensionPatternMatcher.splitUrl("HTTPS://u:p@Sarah-rogue.me:8443/a%2Fb?q=%20#frag")!!
        assertEquals("https", parts.scheme)
        assertEquals("Sarah-rogue.me", parts.host)
        assertEquals("/a%2Fb", parts.path)
        assertEquals("q=%20", parts.query)
        assertEquals(8443, parts.port)
        assertNull(ExtensionPatternMatcher.splitUrl("https://a.com/")!!.port)
        assertEquals(80, ExtensionPatternMatcher.splitUrl("http://[::1]:80/")!!.port)
        assertNull(ExtensionPatternMatcher.splitUrl("http://a.com:99999/"))
    }

    @Test
    fun splitUrlHandlesEdgeShapes() {
        assertEquals("", ExtensionPatternMatcher.splitUrl("https://a.com")!!.path)
        assertEquals("", ExtensionPatternMatcher.splitUrl("https://a.com?x")!!.path)
        assertEquals("x", ExtensionPatternMatcher.splitUrl("https://a.com?x")!!.query)
        assertEquals("[::1]", ExtensionPatternMatcher.splitUrl("http://[::1]:80/")!!.host)
        assertEquals("", ExtensionPatternMatcher.splitUrl("file:///sdcard/x")!!.host)
        assertNull(ExtensionPatternMatcher.splitUrl("javascript:alert(1)")!!.host)
        assertNull(ExtensionPatternMatcher.splitUrl("no scheme"))
        assertNull(ExtensionPatternMatcher.splitUrl(":nothing"))
        assertNull(ExtensionPatternMatcher.splitUrl("http://[::1/unterminated"))
    }

    @Test
    fun backslashCannotSmuggleHostPastUserinfo() {
        // WHATWG/Chromium treat "\" as a path separator, so the host here is
        // evil.test; it must not be read as userinfo for sarah-rogue.me.
        assertFalse(
            ExtensionPatternMatcher.matchesPattern(
                "https://sarah-rogue.me/*",
                "https://evil.test\\@sarah-rogue.me/",
            ),
        )
    }

    @Test
    fun malformedPatternsNeverMatch() {
        val url = "https://sarah-rogue.me/x"
        for (pattern in listOf("", "sarah-rogue.me/*", "https://sarah-rogue.me", "https://sarah-rogue.me:/*", "https://sarah-rogue.me:x/*", "https:///*", "https://[]/*")) {
            assertFalse(pattern, ExtensionPatternMatcher.matchesPattern(pattern, url))
        }
    }
}
