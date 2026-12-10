package io.github.sarahrogue81.rogue_browser.extensions

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.io.File

class ExtensionAssetAuthorizationTest {
    private val ext = "abcdefghijklmnopabcdefghijklmnop"
    private val other = "ponmlkjihgfedcbaponmlkjihgfedcba"
    private val base = "chrome-extension://$ext"

    private lateinit var server: ExtensionAssetServer
    private lateinit var entry: ExtensionAssetEntry
    private val tab = Any() // stands in for a WebView
    private val otherTab = Any()

    @Before
    fun setUp() {
        server = ExtensionAssetServer()
        entry = ExtensionAssetEntry(
            extensionId = ext,
            canonicalRoot = File("/nonexistent"),
            webAccessibleRules = listOf(
                WebAccessibleRule(resources = listOf("public/*"), matches = listOf("<all_urls>")),
                WebAccessibleRule(resources = listOf("partner.html"), matches = listOf("https://partner.test/*")),
                WebAccessibleRule(resources = listOf("shared.js"), extensionIds = listOf(other)),
            ),
        )
    }

    private fun allowed(
        path: String,
        initiator: String? = null,
        mainFrame: Boolean = true,
        view: Any? = tab,
        internalRedirect: Boolean = false,
    ) = server.isAuthorized(entry, path, "$base/$path", internalRedirect, initiator, mainFrame, view)

    @Test
    fun webPageCannotOpenPrivatePagesEvenWithReferrerStripped() {
        // The old rule let any top-level navigation without a Referer through.
        assertFalse(allowed("options.html", initiator = null))
        assertFalse(allowed("options.html", initiator = "https://evil.test/"))
        assertFalse(allowed("options.html", initiator = "https://evil.test/", mainFrame = false))
        assertFalse(allowed("options.html", initiator = null, mainFrame = false))
    }

    @Test
    fun appOpenedPagesAreAllowedAndStayAllowedForReloadAndHistory() {
        server.navigationGuard.allowAppNavigation(tab, "$base/options.html#section")
        assertTrue(allowed("options.html"))
        // Still allowed later (reload, back/forward) ...
        assertTrue(allowed("options.html"))
        // ... but only that URL, only in that WebView.
        assertFalse(allowed("popup.html"))
        assertFalse(allowed("options.html", view = otherTab))
        assertFalse(
            server.isAuthorized(entry, "options.html", "$base/options.html?evil=1", false, null, true, tab),
        )
    }

    @Test
    fun extensionPageMayLoadAndNavigateWithinItself() {
        server.navigationGuard.allowAppNavigation(tab, "$base/popup.html")
        assertTrue(allowed("popup.html"))
        server.navigationGuard.recordMainFrame(tab, "$base/popup.html", ext)
        // Subresources and further navigation, even without a Referer.
        assertTrue(allowed("popup.js", mainFrame = false))
        assertTrue(allowed("options.html"))
        // With a Referer from its own origin, from any WebView.
        assertTrue(allowed("secret.json", initiator = "$base/popup.html", mainFrame = false, view = null))

        // Once the tab moves to a web page, that context is gone.
        server.navigationGuard.noteWebMainFrame(tab)
        assertFalse(allowed("secret.json", mainFrame = false))
        assertTrue(allowed("popup.html")) // history entry still fine
    }

    @Test
    fun anExtensionPagesCorsRequestsWorkThoughItsOriginIsOpaque() {
        // WebView gives chrome-extension pages an opaque origin: a module
        // script, import() or fetch() says "Origin: null" (dropped) and a
        // Referer that isn't a web or extension URL, or none.
        server.navigationGuard.recordMainFrame(tab, "$base/popup.html", ext)
        assertTrue(allowed("chunks/a.js", initiator = "about:client", mainFrame = false))
        assertTrue(allowed("chunks/a.js", initiator = "null", mainFrame = false))
        // A web page or another extension's page framed in it still can't.
        assertFalse(allowed("chunks/a.js", initiator = "https://evil.test/", mainFrame = false))
        assertFalse(allowed("chunks/a.js", initiator = "chrome-extension://$other/x.html", mainFrame = false))
        // Nor a tab that has moved on to the web.
        server.navigationGuard.noteWebMainFrame(tab)
        assertFalse(allowed("chunks/a.js", initiator = "about:client", mainFrame = false))
    }

    @Test
    fun theHeadersWebViewSendsForAWorkersModuleScriptAreAllowed() {
        // Seen on a device: LanguageTool's module worker was refused.
        val host = Any()
        ExtensionBackgroundSupport.registerHostView(host, ext)
        server.navigationGuard.recordMainFrame(host, "$base/_generated_background_page.html", ext)
        val from = DnrRequestInterceptor.initiatorFromHeaders(mapOf("Origin" to "chrome-extension://"))
        assertTrue(allowed("background.js", initiator = from, mainFrame = false, view = host))
        // The same from a tab showing the extension's popup.
        server.navigationGuard.recordMainFrame(tab, "$base/popup.html", ext)
        assertTrue(allowed("chunks/a.js", initiator = from, mainFrame = false))
        // A frame of another extension that names itself is still refused.
        val framed = DnrRequestInterceptor.initiatorFromHeaders(
            mapOf("Origin" to "chrome-extension://", "Referer" to "chrome-extension://$other/frame.html"),
        )
        assertFalse(allowed("chunks/a.js", initiator = framed, mainFrame = false))
    }

    @Test
    fun aBackgroundHostLoadsItsOwnWorkerScripts() {
        val host = Any()
        ExtensionBackgroundSupport.registerHostView(host, ext.uppercase())
        // Even before (or without) its page being recorded.
        assertTrue(allowed("background.js", initiator = "about:client", mainFrame = false, view = host))
        assertTrue(allowed("background.js", initiator = null, mainFrame = false, view = host))
        assertFalse(allowed("background.js", initiator = "https://evil.test/", mainFrame = false, view = host))
        // Another extension's host gets nothing private.
        val otherHost = Any()
        ExtensionBackgroundSupport.registerHostView(otherHost, other)
        assertFalse(allowed("background.js", initiator = null, mainFrame = false, view = otherHost))
    }

    @Test
    fun anotherExtensionsPageGetsNoAccess() {
        server.navigationGuard.recordMainFrame(tab, "chrome-extension://$other/page.html", other)
        assertFalse(allowed("options.html", mainFrame = false))
        assertFalse(allowed("options.html", initiator = "chrome-extension://$other/page.html"))
        // ... except resources shared with it by extension ID.
        assertTrue(allowed("shared.js", initiator = "chrome-extension://$other/page.html", mainFrame = false))
    }

    @Test
    fun webAccessibleResourcesFollowTheirMatches() {
        assertTrue(allowed("public/logo.png", initiator = "https://any.test/", mainFrame = false))
        // Accessible to every site, so a missing initiator is fine.
        assertTrue(allowed("public/logo.png", initiator = null, mainFrame = false))
        assertTrue(allowed("partner.html", initiator = "https://partner.test/x"))
        assertFalse(allowed("partner.html", initiator = "https://evil.test/"))
        // A stripped Referer must not unlock site-restricted resources.
        assertFalse(allowed("partner.html", initiator = null))
    }

    @Test
    fun declaredDnrRedirectsAreAllowed() {
        assertTrue(allowed("options.html", internalRedirect = true, view = null))
    }

    @Test
    fun onlyDocumentLoadsGetAnApiToken() {
        // Top-level pages and frames, which other origins cannot read.
        assertTrue(ExtensionAssetServer.isDocumentLoad(true, null, "https://evil.test/", ext))
        assertTrue(ExtensionAssetServer.isDocumentLoad(false, "iframe", "https://site.test/", ext))
        assertTrue(ExtensionAssetServer.isDocumentLoad(false, "Document", null, ext))
        // fetch()/XHR of a web-accessible HTML file: the page would read the token.
        assertFalse(ExtensionAssetServer.isDocumentLoad(false, "empty", "https://evil.test/", ext))
        assertFalse(ExtensionAssetServer.isDocumentLoad(false, "script", "$base/popup.html", ext))
        // No Sec-Fetch-Dest: only the extension's own pages.
        assertFalse(ExtensionAssetServer.isDocumentLoad(false, null, "https://evil.test/", ext))
        assertFalse(ExtensionAssetServer.isDocumentLoad(false, null, null, ext))
        assertFalse(ExtensionAssetServer.isDocumentLoad(false, null, "chrome-extension://$other/x.html", ext))
        assertTrue(ExtensionAssetServer.isDocumentLoad(false, null, "CHROME-EXTENSION://${ext.uppercase()}/popup.html", ext))
    }

    @Test
    fun navigationKeyNormalizes() {
        assertEquals("$base/", ExtensionNavigationGuard.navigationKey("CHROME-EXTENSION://${ext.uppercase()}"))
        assertEquals("$base/a?b=1", ExtensionNavigationGuard.navigationKey("$base/a?b=1#frag"))
        assertNull(ExtensionNavigationGuard.navigationKey("https://sarah-rogue.me/"))
        assertNull(ExtensionNavigationGuard.navigationKey("chrome-extension:///x"))
    }

    @Test
    fun anExtensionPageInAWebPagesFrameLoadsItsOwnFiles() {
        // uBlock Origin Lite's element picker: a web-accessible page in a
        // frame of a web page, whose scripts WebView requests naming no one.
        server.navigationGuard.noteWebMainFrame(tab)
        assertFalse(allowed("js/zapper-ui.js", mainFrame = false))
        server.navigationGuard.noteExtensionFrame(tab, ext.uppercase())
        assertTrue(allowed("js/zapper-ui.js", mainFrame = false))
        // A web page naming itself still gets only what it may.
        assertFalse(allowed("js/zapper-ui.js", initiator = "https://sarah-rogue.me/", mainFrame = false))
        assertFalse(allowed("js/zapper-ui.js", mainFrame = false, view = otherTab))
        // The next page of the tab starts without the frame.
        server.navigationGuard.noteWebMainFrame(tab)
        assertFalse(allowed("js/zapper-ui.js", mainFrame = false))
    }

    @Test
    fun aFramesDocumentLoadIsToldFromAFetch() {
        assertTrue(ExtensionAssetServer.isFrameLoad(false, "iframe", null))
        assertTrue(ExtensionAssetServer.isFrameLoad(false, null, "text/html,application/xhtml+xml"))
        assertFalse(ExtensionAssetServer.isFrameLoad(true, "iframe", "text/html"))
        assertFalse(ExtensionAssetServer.isFrameLoad(false, "script", "text/html"))
        assertFalse(ExtensionAssetServer.isFrameLoad(false, null, "*/*"))
        assertFalse(ExtensionAssetServer.isFrameLoad(false, null, null))
    }
}
