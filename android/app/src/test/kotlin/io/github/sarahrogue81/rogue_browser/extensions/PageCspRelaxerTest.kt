package io.github.sarahrogue81.rogue_browser.extensions

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class PageCspRelaxerTest {
    private val ext = "oldceeleldhonbafppcapldpdifcinji"
    private val src = PageCspRelaxer.SOURCE

    private fun directives(policy: String): Map<String, List<String>> =
        policy.split(';').map { it.trim().split(Regex("\\s+")) }.filter { it[0].isNotEmpty() }
            .associate { it[0] to it.drop(1) }

    @Test
    fun existingFetchDirectivesAdmitTheExtension() {
        // Discord's shape: style-src and font-src without chrome-extension:.
        val csp = "default-src 'self'; script-src 'self' 'unsafe-eval' 'nonce-abc' blob:; " +
            "style-src 'self' 'unsafe-inline' https://cdn.discordapp.com; font-src 'self' https://fonts.gstatic.com; " +
            "img-src 'self' data: blob:; frame-src https://www.youtube.com"
        val d = directives(PageCspRelaxer.relaxHeader(csp, listOf(ext)))
        for (name in listOf("style-src", "font-src", "img-src", "frame-src")) {
            assertTrue("$name: ${d[name]}", src in d[name]!!)
        }
        // Content scripts add extension scripts to the page too.
        assertEquals(listOf("'self'", "'unsafe-eval'", "'nonce-abc'", "blob:", src), d["script-src"])
        assertEquals(listOf("'self'", "'unsafe-eval'", "'nonce-abc'", "blob:", src), d["script-src-elem"])
        assertFalse(src in d["default-src"]!!)
        // Absent directives fall back to default-src: added with its sources.
        assertEquals(listOf("'self'", src), d["media-src"])
        assertEquals(listOf("'self'", src), d["connect-src"])
        // style-src-elem falls back to style-src first.
        assertEquals(listOf("'self'", "'unsafe-inline'", "https://cdn.discordapp.com", src), d["style-src-elem"])
    }

    @Test
    fun noneIsReplacedAndUnrestrictedDirectivesStayUnrestricted() {
        val d = directives(PageCspRelaxer.relaxHeader("font-src 'none'; frame-ancestors 'none'", listOf(ext)))
        assertEquals(listOf(src), d["font-src"])
        assertEquals(listOf("'none'"), d["frame-ancestors"])
        // No default-src: nothing else restricts, so nothing is added.
        assertEquals(setOf("font-src", "frame-ancestors"), d.keys)
        // frame-src falls back to child-src.
        val f = directives(PageCspRelaxer.relaxHeader("child-src https://a.example", listOf(ext)))
        assertEquals(listOf("https://a.example", src), f["frame-src"])
    }

    @Test
    fun severalPoliciesAndExtensionsAndRepeats() {
        val out = PageCspRelaxer.relaxHeader(
            "img-src 'self', img-src https://x.example; img-src 'none'",
            listOf(ext, "ABCDEFGHIJKLMNOPABCDEFGHIJKLMNOP", ext),
        )
        val policies = out.split(',')
        assertEquals(2, policies.size)
        for (p in policies) {
            assertEquals(p, 1, Regex(Regex.escape(src)).findAll(p).count())
        }
        // The repeated img-src (ignored by CSP) is kept as written.
        assertTrue(policies[1].endsWith("img-src 'none'"))
        assertEquals("img-src 'self'", PageCspRelaxer.relaxHeader("img-src 'self'", emptyList()))
        assertTrue(PageCspRelaxer.isEnforcedCspHeader("content-security-policy"))
        assertFalse(PageCspRelaxer.isEnforcedCspHeader("Content-Security-Policy-Report-Only"))
    }
}
