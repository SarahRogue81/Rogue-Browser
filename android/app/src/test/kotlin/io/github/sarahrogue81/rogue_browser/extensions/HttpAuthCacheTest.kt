package io.github.sarahrogue81.rogue_browser.extensions

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class HttpAuthCacheTest {
    private fun creds(user: String = "ana", pass: String = "pw") = HttpAuthCache.Credentials(user, pass)

    @Test
    fun basicIsUtf8Base64OfUserColonPassword() {
        assertEquals("Basic YW5hOnB3", creds().basic)
        // As Chromium's HttpAuthHandlerBasic: UTF-8, not Latin-1.
        assertEquals("Basic w6k6w7w=", HttpAuthCache.Credentials("é", "ü").basic)
    }

    @Test
    fun realmsOfBasicChallengesOnly() {
        assertEquals(listOf("Staff"), HttpAuthCache.basicRealms(listOf("Basic realm=\"Staff\"")))
        assertEquals(
            listOf("a b", "x"),
            HttpAuthCache.basicRealms(listOf("Digest realm=\"d\", nonce=\"n\"", "Basic realm=\"a b\", charset=\"UTF-8\"", "basic realm=x")),
        )
        assertEquals(listOf(""), HttpAuthCache.basicRealms(listOf("Basic")))
        assertEquals(emptyList<String>(), HttpAuthCache.basicRealms(listOf("Bearer", "Negotiate")))
    }

    @Test
    fun sentUnaskedUnderTheDirectoryWhereTheyWorked() {
        val p = "profile-sent"
        HttpAuthCache.remember(p, "Sarah-rogue.me", "Staff", creds())
        assertEquals("ana", HttpAuthCache.lookup(p, "sarah-rogue.me", "Staff")?.username)
        assertNull(HttpAuthCache.preemptive(p, "https://sarah-rogue.me/a/b/page.html"))
        HttpAuthCache.worked(p, "https://sarah-rogue.me/a/b/page.html?q=1", "Staff")
        assertEquals("Staff", HttpAuthCache.preemptive(p, "https://sarah-rogue.me/a/b/other")?.first)
        assertEquals("Staff", HttpAuthCache.preemptive(p, "https://sarah-rogue.me/a/b/c/deeper")?.first)
        assertNull(HttpAuthCache.preemptive(p, "https://sarah-rogue.me/a/elsewhere"))
        // Another scheme is another origin; another profile another cache.
        assertNull(HttpAuthCache.preemptive(p, "http://sarah-rogue.me/a/b/other"))
        assertNull(HttpAuthCache.preemptive("profile-other", "https://sarah-rogue.me/a/b/other"))
    }

    @Test
    fun directories() {
        assertEquals("https://e.com/a/", HttpAuthCache.directoryOf("https://e.com/a/b?x=/y"))
        assertEquals("https://e.com/", HttpAuthCache.directoryOf("https://e.com"))
        assertEquals("https://e.com/a/b/", HttpAuthCache.directoryOf("https://e.com/a/b/#f"))
    }

    @Test
    fun incognitoIsForgottenWithItsLastTab() {
        val normal = HttpAuthCache.partition("p-inc", incognito = false)
        val private = HttpAuthCache.partition("p-inc", incognito = true)
        HttpAuthCache.remember(normal, "e.com", "r", creds("n"))
        HttpAuthCache.remember(private, "e.com", "r", creds("i"))
        assertEquals("i", HttpAuthCache.lookup(private, "e.com", "r")?.username)
        HttpAuthCache.clearIncognito()
        assertNull(HttpAuthCache.lookup(private, "e.com", "r"))
        assertEquals("n", HttpAuthCache.lookup(normal, "e.com", "r")?.username)
    }
}
