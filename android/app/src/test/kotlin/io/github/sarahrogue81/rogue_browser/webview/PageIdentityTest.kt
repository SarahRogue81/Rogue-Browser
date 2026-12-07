package io.github.sarahrogue81.rogue_browser.webview

import org.graalvm.polyglot.Context
import org.graalvm.polyglot.proxy.ProxyExecutable
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Runs [PageIdentity.JS] in a real JavaScript engine against a minimal page,
 * then looks at the page the way a script testing for an embedded WebView
 * would.
 */
class PageIdentityTest {
    private val desktopUa =
        "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/143.0.0.0 Safari/537.36"
    private val mobileUa =
        "Mozilla/5.0 (Linux; Android 17; Mobile) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/143.0.0.0 Mobile Safari/537.36"

    private var ctx: Context? = null
    private val mediaStates = mutableListOf<JSONObject>()

    private fun page(userAgent: String = desktopUa, protocol: String = "https:"): Context {
        val c = Context.newBuilder("js")
            .option("engine.WarnInterpreterOnly", "false")
            .allowAllAccess(true)
            .build()
        ctx = c
        c.getBindings("js").putMember("hostMedia", ProxyExecutable { args ->
            mediaStates.add(JSONObject(args[0].asString()))
            null
        })
        c.eval(
            "js",
            """
            globalThis.window = globalThis;
            window.top = window;
            window.location = { protocol: '$protocol', hostname: 'accounts.google.com' };
            window.navigator = { userAgent: '$userAgent' };
            window.setTimeout = function (fn) { fn(); return 1; };
            window.clearTimeout = function () {};
            window.performance = {
              timeOrigin: 1765000000000,
              now: function () { return 1234.5; },
              getEntriesByType: function (type) {
                if (type === 'navigation') return [{
                  type: 'navigate', requestStart: 10, responseStart: 50,
                  domContentLoadedEventEnd: 300, loadEventEnd: 400, nextHopProtocol: 'h2'
                }];
                if (type === 'paint') return [{ name: 'first-paint', startTime: 120 }];
                return [];
              }
            };
            var listeners = {};
            window.document = {
              title: 'Song',
              addEventListener: function (t, fn) { listeners[t] = fn; },
              querySelectorAll: function () {
                return [{ tagName: 'VIDEO', paused: false, ended: false, readyState: 4, muted: false, volume: 1 }];
              }
            };
            window.$BRIDGE = { notifyMediaState: function (json) { hostMedia(json); } };
            """.trimIndent(),
        )
        c.eval("js", PageIdentity.JS)
        return c
    }

    private fun Context.str(js: String): String = eval("js", js).asString()
    private fun Context.bool(js: String): Boolean = eval("js", js).asBoolean()

    @After
    fun tearDown() {
        ctx?.close()
    }

    @Test
    fun theAppsBridgeIsNotOnTheWebPage() {
        val c = page()
        assertFalse(c.bool("'$BRIDGE' in window"))
        assertEquals(
            "",
            c.str("Object.getOwnPropertyNames(window).filter(function (k) { return /rogue/i.test(k); }).join()"),
        )
    }

    @Test
    fun windowChromeIsDeclaredAsChromeDeclaresIt() {
        val c = page()
        assertEquals(
            "true,true,false",
            c.str(
                "var d = Object.getOwnPropertyDescriptor(window, 'chrome');" +
                    "[d.writable, d.enumerable, d.configurable].join()",
            ),
        )
        assertEquals(
            "function () { native function GetLoadTimes(); return GetLoadTimes(); }",
            c.str("chrome.loadTimes.toString()"),
        )
        assertEquals(
            "function () { native function GetCSI(); return GetCSI(); }",
            c.str("Function.prototype.toString.call(chrome.csi)"),
        )
        // Same shape as any other non-strict function expression with no name.
        assertEquals(
            c.str("Object.getOwnPropertyNames(function () {}).sort().join()"),
            c.str("Object.getOwnPropertyNames(chrome.loadTimes).sort().join()"),
        )
        assertEquals("", c.str("chrome.loadTimes.name"))
        assertEquals(
            "commitLoadTime,connectionInfo,finishDocumentLoadTime,finishLoadTime,firstPaintAfterLoadTime," +
                "firstPaintTime,navigationType,npnNegotiatedProtocol,requestTime,startLoadTime," +
                "wasAlternateProtocolAvailable,wasFetchedViaSpdy,wasNpnNegotiated",
            c.str("Object.keys(chrome.loadTimes()).sort().join()"),
        )
        assertEquals("h2", c.str("chrome.loadTimes().npnNegotiatedProtocol"))
        assertEquals("Other", c.str("chrome.loadTimes().navigationType"))
        assertEquals("onloadT,pageT,startE,tran", c.str("Object.keys(chrome.csi()).sort().join()"))
    }

    @Test
    fun toStringStillLooksNative() {
        val c = page()
        val ts = "Function.prototype.toString"
        assertEquals("function toString() { [native code] }", c.str("$ts.toString()"))
        assertEquals("function toString() { [native code] }", c.str("$ts.call($ts)"))
        assertEquals("toString", c.str("$ts.name"))
        assertEquals(0, c.eval("js", "$ts.length").asInt())
        assertFalse(c.bool("'prototype' in $ts"))
        assertFalse(c.bool("Object.getOwnPropertyDescriptor(Function.prototype, 'toString').enumerable"))
        // Everything else is unchanged.
        assertEquals("function f(a) { return a; }", c.str("(function f(a) { return a; }).toString()"))
        assertTrue(c.bool("try { $ts.call({}); false } catch (e) { e instanceof TypeError }"))
    }

    @Test
    fun desktopChromeHasChromeAppAndMobileDoesNot() {
        val desktop = page()
        assertTrue(desktop.bool("typeof chrome.app === 'object'"))
        assertFalse(desktop.bool("chrome.app.isInstalled"))
        assertTrue(desktop.bool("chrome.app.getDetails() === null"))
        assertEquals("cannot_run", desktop.str("chrome.app.runningState()"))
        assertEquals("not_installed", desktop.str("chrome.app.InstallState.NOT_INSTALLED"))
        assertEquals("function getDetails() { [native code] }", desktop.str("chrome.app.getDetails.toString()"))
        assertFalse(desktop.bool("'prototype' in chrome.app.getDetails"))
        desktop.close()

        val mobile = page(mobileUa)
        assertTrue(mobile.bool("typeof chrome === 'object' && typeof chrome.loadTimes === 'function'"))
        assertFalse(mobile.bool("'app' in chrome"))
    }

    @Test
    fun mediaStateStillReachesTheApp() {
        val c = page()
        c.eval("js", "listeners.play()")
        assertEquals(1, mediaStates.size)
        assertTrue(mediaStates[0].getBoolean("isPlaying"))
        assertTrue(mediaStates[0].getBoolean("hasVideo"))
        assertEquals("Song", mediaStates[0].getString("title"))
    }

    @Test
    fun extensionPagesAreLeftAlone() {
        val c = page(protocol = "chrome-extension:")
        assertTrue(c.bool("typeof $BRIDGE.notifyMediaState === 'function'"))
        assertFalse(c.bool("'chrome' in window"))
    }

    @Test
    fun anExistingWindowChromeIsKept() {
        val c = Context.newBuilder("js").option("engine.WarnInterpreterOnly", "false").build()
        ctx = c
        c.eval(
            "js",
            "globalThis.window = globalThis; window.top = window;" +
                "window.location = { protocol: 'https:' }; window.chrome = { mine: true };",
        )
        c.eval("js", PageIdentity.JS)
        assertTrue(c.bool("chrome.mine === true && !('loadTimes' in chrome)"))
    }

    private companion object {
        const val BRIDGE = PageIdentity.BRIDGE_NAME
    }
}
