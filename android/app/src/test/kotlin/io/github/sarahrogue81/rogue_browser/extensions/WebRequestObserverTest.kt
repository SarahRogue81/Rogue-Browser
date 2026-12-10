package io.github.sarahrogue81.rogue_browser.extensions

import android.webkit.WebViewClient
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

class WebRequestObserverTest {
    private val tab = Any()
    private val sent = mutableListOf<Pair<String, Map<String, Any?>>>()
    private val all = listOf(
        "onBeforeRequest", "onBeforeSendHeaders", "onSendHeaders", "onHeadersReceived", "onAuthRequired",
        "onResponseStarted", "onBeforeRedirect", "onCompleted", "onErrorOccurred",
    )

    @Before
    fun setUp() {
        WebRequestObserver.reset()
        WebRequestObserver.flushNow = true
        WebRequestObserver.sink = { profileId, events ->
            assertEquals("p1", profileId)
            for (e in events) {
                assertEquals("app-tab-1", e["appTabId"])
                @Suppress("UNCHECKED_CAST")
                sent.add(e["name"] as String to (e["details"] as Map<String, Any?>))
            }
        }
        WebRequestObserver.registerTab(tab, "app-tab-1")
    }

    @After
    fun tearDown() {
        WebRequestObserver.reset()
        WebRequestObserver.flushNow = false
        WebRequestObserver.sink = null
    }

    private fun names() = sent.map { it.first }
    private fun details(name: String) = sent.single { it.first == name }.second

    @Test
    fun nothingIsRecordedUntilSomethingListens() {
        WebRequestObserver.onRequest(tab, "p1", "https://sarah-rogue.me/", true, "GET", emptyMap(), null)
        WebRequestObserver.onPageFinished(tab, "p1", "https://sarah-rogue.me/")
        assertTrue(sent.isEmpty())

        WebRequestObserver.setObserved("p1", listOf("onCompleted"))
        WebRequestObserver.onRequest(tab, "p1", "https://sarah-rogue.me/", true, "GET", emptyMap(), null)
        WebRequestObserver.onPageFinished(tab, "p1", "https://sarah-rogue.me/")
        assertEquals(listOf("onCompleted"), names())

        // A WebView that is no tab (a popup, a background page) is never watched.
        sent.clear()
        WebRequestObserver.onRequest(Any(), "p1", "https://sarah-rogue.me/", true, "GET", emptyMap(), null)
        assertTrue(sent.isEmpty())
    }

    @Test
    fun aPageLoadIsChromesSequenceUnderOneRequestId() {
        WebRequestObserver.setObserved("p1", all)
        val headers = mapOf("Accept" to "text/html", "Sec-Purpose" to "prefetch")
        WebRequestObserver.onRequest(tab, "p1", "https://sarah-rogue.me/a#top", true, "get", headers, null)
        WebRequestObserver.onPageStarted(tab, "p1", "https://sarah-rogue.me/a")
        WebRequestObserver.onPageFinished(tab, "p1", "https://sarah-rogue.me/a")
        WebRequestObserver.onPageFinished(tab, "p1", "https://sarah-rogue.me/a")
        assertEquals(
            listOf("onBeforeRequest", "onBeforeSendHeaders", "onSendHeaders", "onHeadersReceived", "onResponseStarted", "onCompleted"),
            names(),
        )
        assertEquals(1, sent.map { it.second["requestId"] }.toSet().size)
        val before = details("onBeforeRequest")
        assertEquals("main_frame", before["type"])
        assertEquals("GET", before["method"])
        assertEquals(0, before["frameId"])
        assertEquals(-1, before["parentFrameId"])
        assertEquals("active", before["documentLifecycle"])
        assertFalse(before.containsKey("requestHeaders"))
        assertEquals(
            listOf(mapOf("name" to "Accept", "value" to "text/html"), mapOf("name" to "Sec-Purpose", "value" to "prefetch")),
            details("onBeforeSendHeaders")["requestHeaders"],
        )
        val done = details("onCompleted")
        assertEquals(200, done["statusCode"])
        assertEquals("HTTP/1.1 200 OK", done["statusLine"])
        assertEquals(false, done["fromCache"])
    }

    @Test
    fun aPageRogueLoadedItselfOrAnHttpErrorGivesTheRealStatus() {
        WebRequestObserver.setObserved("p1", listOf("onCompleted"))
        WebRequestObserver.onRequest(
            tab, "p1", "https://sarah-rogue.me/", true, "GET", emptyMap(),
            WebRequestObserver.Reply(203, "Non-Authoritative", mapOf("X-Test" to "1")),
        )
        WebRequestObserver.onPageFinished(tab, "p1", "https://sarah-rogue.me/")
        assertEquals(203, details("onCompleted")["statusCode"])
        assertEquals("HTTP/1.1 203 Non-Authoritative", details("onCompleted")["statusLine"])
        assertEquals(listOf(mapOf("name" to "X-Test", "value" to "1")), details("onCompleted")["responseHeaders"])

        sent.clear()
        WebRequestObserver.onRequest(tab, "p1", "https://sarah-rogue.me/missing", true, "GET", emptyMap(), null)
        WebRequestObserver.onHttpError(
            tab, "p1", "https://sarah-rogue.me/missing", true, "GET", WebRequestObserver.Reply(404, "", emptyMap()),
        )
        WebRequestObserver.onPageFinished(tab, "p1", "https://sarah-rogue.me/missing")
        assertEquals(404, details("onCompleted")["statusCode"])
        assertEquals("HTTP/1.1 404 Not Found", details("onCompleted")["statusLine"])
    }

    @Test
    fun aDnrBlockIsAnErrorAndNeverSendsHeaders() {
        WebRequestObserver.setObserved("p1", all)
        WebRequestObserver.onRequest(
            tab, "p1", "https://ads.sarah-rogue.me/ad.js", false, "GET", mapOf("Sec-Fetch-Dest" to "script"),
            WebRequestObserver.Reply(403, "Blocked by extension", mapOf("X-Rogue-Dnr" to "block")),
        )
        // WebView then reports the 403 it was given: not the page's.
        WebRequestObserver.onHttpError(
            tab, "p1", "https://ads.sarah-rogue.me/ad.js", false, "GET",
            WebRequestObserver.Reply(403, "Blocked by extension", mapOf("X-Rogue-Dnr" to "block")),
        )
        assertEquals(listOf("onBeforeRequest", "onErrorOccurred"), names())
        assertEquals("script", details("onBeforeRequest")["type"])
        assertEquals("net::ERR_BLOCKED_BY_CLIENT", details("onErrorOccurred")["error"])
        assertEquals(details("onBeforeRequest")["requestId"], details("onErrorOccurred")["requestId"])
    }

    @Test
    fun subresourceErrorsAndHttpErrorsEndTheirRequests() {
        WebRequestObserver.setObserved("p1", all)
        WebRequestObserver.onRequest(
            tab, "p1", "https://sarah-rogue.me/img.png", false, "GET", mapOf("Referer" to "https://sarah-rogue.me:8443/page"), null,
        )
        WebRequestObserver.onHttpError(
            tab, "p1", "https://sarah-rogue.me/img.png", false, "GET", WebRequestObserver.Reply(500, null, emptyMap()),
        )
        WebRequestObserver.onRequest(tab, "p1", "https://gone.sarah-rogue.me/x.css", false, "GET", emptyMap(), null)
        WebRequestObserver.onError(tab, "p1", "https://gone.sarah-rogue.me/x.css", false, "GET", "net::ERR_NAME_NOT_RESOLVED")
        // A second report for the same request is not a second event.
        WebRequestObserver.onError(tab, "p1", "https://gone.sarah-rogue.me/x.css", false, "GET", "net::ERR_NAME_NOT_RESOLVED")

        val img = sent.filter { it.second["url"] == "https://sarah-rogue.me/img.png" }
        assertEquals(
            listOf("onBeforeRequest", "onBeforeSendHeaders", "onSendHeaders", "onHeadersReceived", "onResponseStarted", "onCompleted"),
            img.map { it.first },
        )
        assertEquals("https://sarah-rogue.me:8443", img.first().second["initiator"])
        assertEquals("image", img.first().second["type"])
        assertEquals(500, img.last().second["statusCode"])
        val css = sent.filter { it.second["url"] == "https://gone.sarah-rogue.me/x.css" }
        assertEquals("onErrorOccurred", css.last().first)
        assertEquals(1, css.count { it.first == "onErrorOccurred" })
        assertEquals("net::ERR_NAME_NOT_RESOLVED", css.last().second["error"])
        assertEquals("stylesheet", css.last().second["type"])
    }

    @Test
    fun aFailedPageIsAnErrorNotACompletion() {
        WebRequestObserver.setObserved("p1", all)
        WebRequestObserver.onRequest(tab, "p1", "https://down.sarah-rogue.me/", true, "GET", emptyMap(), null)
        WebRequestObserver.onError(tab, "p1", "https://down.sarah-rogue.me/", true, "GET", "net::ERR_CONNECTION_REFUSED")
        WebRequestObserver.onPageStarted(tab, "p1", "https://down.sarah-rogue.me/")
        WebRequestObserver.onPageFinished(tab, "p1", "https://down.sarah-rogue.me/")
        assertEquals(listOf("onBeforeRequest", "onBeforeSendHeaders", "onSendHeaders", "onErrorOccurred"), names())
    }

    @Test
    fun aRedirectKeepsTheRequestId() {
        WebRequestObserver.setObserved("p1", all)
        WebRequestObserver.onRequest(tab, "p1", "http://sarah-rogue.me/", true, "GET", emptyMap(), null)
        WebRequestObserver.onMainFrameRedirect(tab, "p1", "https://sarah-rogue.me/")
        WebRequestObserver.onRequest(tab, "p1", "https://sarah-rogue.me/", true, "GET", emptyMap(), null)
        WebRequestObserver.onPageFinished(tab, "p1", "https://sarah-rogue.me/")
        val redirect = details("onBeforeRedirect")
        assertEquals("http://sarah-rogue.me/", redirect["url"])
        assertEquals("https://sarah-rogue.me/", redirect["redirectUrl"])
        assertNull(redirect["statusCode"])
        assertEquals(1, sent.map { it.second["requestId"] }.toSet().size)

        // The next page is a new request.
        val first = sent.first().second["requestId"]
        sent.clear()
        WebRequestObserver.onRequest(tab, "p1", "https://sarah-rogue.me/next", true, "GET", emptyMap(), null)
        assertNotEquals(first, sent.first().second["requestId"])
    }

    @Test
    fun onlyWebRequestsAreReported() {
        WebRequestObserver.setObserved("p1", all)
        WebRequestObserver.onRequest(tab, "p1", "chrome-extension://abc/page.html", false, "GET", emptyMap(), null)
        WebRequestObserver.onRequest(tab, "p1", "data:text/plain,hi", false, "GET", emptyMap(), null)
        assertTrue(sent.isEmpty())
    }

    @Test
    fun authRequiredNamesTheChallenger() {
        WebRequestObserver.setObserved("p1", listOf("onAuthRequired"))
        WebRequestObserver.onRequest(tab, "p1", "http://sarah-rogue.me:8080/private", true, "GET", emptyMap(), null)
        WebRequestObserver.onAuthRequired(tab, "p1", "sarah-rogue.me", "Staff")
        val auth = details("onAuthRequired")
        assertEquals(mapOf("host" to "sarah-rogue.me", "port" to 8080), auth["challenger"])
        assertEquals("Staff", auth["realm"])
        assertEquals(false, auth["isProxy"])
        assertEquals(401, auth["statusCode"])
    }

    @Test
    fun webViewErrorsBecomeChromesNetErrorNames() {
        assertEquals("net::ERR_CONNECTION_RESET", WebRequestObserver.netError(WebViewClient.ERROR_IO, "net::ERR_CONNECTION_RESET"))
        assertEquals("net::ERR_NAME_NOT_RESOLVED", WebRequestObserver.netError(WebViewClient.ERROR_HOST_LOOKUP, "Host not found"))
        assertEquals("net::ERR_TIMED_OUT", WebRequestObserver.netError(WebViewClient.ERROR_TIMEOUT, null))
        assertEquals("net::ERR_FAILED", WebRequestObserver.netError(WebViewClient.ERROR_UNKNOWN, null))
    }
}
