package io.github.sarahrogue81.rogue_browser.extensions

import org.graalvm.polyglot.Context
import org.graalvm.polyglot.proxy.ProxyExecutable
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/** The chrome shim the asset server puts into extension pages, run in a JS engine. */
class ExtensionPageShimTest {
    private val ext = "abcdefghijklmnopabcdefghijklmnop"
    private val token = "fedcba9876543210fedcba9876543210"
    private lateinit var ctx: Context
    private val calls = mutableListOf<List<String>>()
    private val reported = mutableListOf<String>()

    @Before
    fun setUp() {
        ctx = Context.newBuilder("js").option("engine.WarnInterpreterOnly", "false").allowAllAccess(true).build()
        val b = ctx.getBindings("js")
        b.putMember("nativeCall", ProxyExecutable { args -> calls.add(args.map { it.toString() }); null })
        b.putMember("report", ProxyExecutable { args -> reported.add(args.joinToString(" | ") { it.toString() }); null })
        ctx.eval(
            "js",
            """
            globalThis.window = globalThis;
            window.__rogueNative = {
              postExtensionCall: function (t, id, ns, m, a) { nativeCall(t, id, ns, m, a); }
            };
            """.trimIndent(),
        )
    }

    @After
    fun tearDown() = ctx.close()

    private fun loadShim(t: String?, inFrame: Boolean = false) {
        ctx.eval("js", ChromeShimSupport.buildExtensionShimJs(ext, """{"name":"X"}""", t, inFrame = inFrame))
    }

    @Test
    fun i18nOnExtensionPages() {
        ctx.eval(
            "js",
            ChromeShimSupport.buildExtensionShimJs(
                ext,
                """{"name":"X"}""",
                token,
                i18nJson = """{"uiLanguage":"de-DE","messages":{"title":"Hallo $1","x</script>":"y"}}""",
            ),
        )
        ctx.eval(
            "js",
            """
            report(chrome.i18n.getMessage('Title', 'Welt'), chrome.i18n.getUILanguage());
            chrome.i18n.getAcceptLanguages().then(function (l) { report(l.join(',')); });
            """.trimIndent(),
        )
        assertEquals(listOf("Hallo Welt | de-DE", "de-DE,de"), reported)
        // The data is embedded in HTML: it must not be able to close the script.
        assertFalse(
            ChromeShimSupport.buildExtensionShimJs(ext, "{}", null, """{"messages":{"a":"</script>"}}""")
                .contains("</script>"),
        )
    }

    @Test
    fun fetchOfExtensionFilesGoesToNativeAndOtherUrlsToTheNetwork() {
        ctx.eval(
            "js",
            """
            window.document = { baseURI: 'chrome-extension://$ext/app/popup/index.html' };
            window.URL = function URL(spec, base) {
              this.href = /^[a-z-]+:\/\//.test(spec) ? spec : base.replace(/[^\/]*${'$'}/, '') + spec;
            };
            window.fetch = function (input) { return Promise.resolve('network: ' + input); };
            window.Response = function Response(bytes, init) {
              var s = ''; for (var i = 0; i < bytes.length; i++) s += String.fromCharCode(bytes[i]);
              this.status = init.status; this.type = init.headers['Content-Type'];
              this.text = function () { return Promise.resolve(s); };
            };
            window.atob = function (b64) { return javaAtob(b64); };
            """.trimIndent(),
        )
        ctx.getBindings("js").putMember(
            "javaAtob",
            ProxyExecutable { args -> String(java.util.Base64.getDecoder().decode(args[0].asString()), Charsets.ISO_8859_1) },
        )
        loadShim(token)
        ctx.eval(
            "js",
            """
            fetch('../../_locales/en/messages.json').then(r => r.text().then(t => report(r.status, r.type, t)));
            fetch('chrome-extension://$ext/missing.json').then(() => report('loaded'), e => report(e.name, e.message));
            fetch('https://sarah-rogue.me/x').then(v => report(v));
            """.trimIndent(),
        )
        val asks = calls.filter { it[2] == ContentScriptBootstrap.RESOURCE_NAMESPACE }
        assertEquals(2, asks.size)
        assertTrue(asks.all { it[0] == token && it[3] == "get" })
        assertTrue(asks[1][4].contains("chrome-extension://$ext/missing.json"))
        val body = java.util.Base64.getEncoder().encodeToString("{\"a\":1}".toByteArray())
        ctx.eval("js", "__rogueResolveExtensionCall('${asks[0][1]}', {type: 'application/json', body: '$body'}, null);")
        ctx.eval("js", "__rogueResolveExtensionCall('${asks[1][1]}', null, 'Failed to fetch');")
        assertTrue(reported.toString(), reported.contains("200 | application/json | {\"a\":1}"))
        assertTrue(reported.toString(), reported.contains("TypeError | Failed to fetch"))
        assertTrue(reported.toString(), reported.contains("network: https://sarah-rogue.me/x"))
    }

    @Test
    fun tabsReloadAndGetZoomSettingsGoToNative() {
        loadShim(token)
        ctx.eval("js", "chrome.tabs.reload(); chrome.tabs.reload(3, { bypassCache: true }, function () {}); chrome.tabs.getZoomSettings(3);")
        assertEquals(listOf("reload", "reload", "getZoomSettings"), calls.map { it[3] })
        assertEquals("{\"args\":[]}", calls[0][4])
        assertEquals("{\"args\":[3,{\"bypassCache\":true}]}", calls[1][4])
        assertEquals("{\"args\":[3]}", calls[2][4])
    }

    @Test
    fun actionSetIconSendsImagesAsPngDataUrls() {
        ctx.eval(
            "js",
            """
            globalThis.ImageData = function (data, width, height) { this.data = data; this.width = width; this.height = height; };
            globalThis.document = {
              createElement: function () {
                return {
                  getContext: function () { return { putImageData: function () {}, drawImage: function () {} }; },
                  toDataURL: function () { return 'data:image/png;base64,QQ=='; }
                };
              }
            };
            """.trimIndent(),
        )
        ctx.eval("js", ChromeShimSupport.buildExtensionShimJs(ext, """{"name":"X","action":{}}""", token))
        ctx.eval(
            "js",
            """
            chrome.action.setIcon({ tabId: 3, imageData: { width: 2, height: 1, data: new Uint8ClampedArray(8) } });
            chrome.action.setIcon({ imageData: { width: 2, height: 1, data: new Uint8ClampedArray(3) } })
              .catch(function (e) { report('bad', e.message); });
            chrome.action.setIcon({}).catch(function (e) { report('none', e.message); });
            chrome.action.setIcon({ path: {} }).catch(function (e) { report('empty', e.message); });
            """.trimIndent(),
        )
        assertEquals(listOf("setIcon"), calls.map { it[3] })
        assertEquals("""{"args":[{"tabId":3,"imageData":{"2":"data:image/png;base64,QQ=="}}]}""", calls[0][4])
        assertEquals(
            listOf(
                "bad | Error in invocation of action.setIcon: invalid imageData.",
                "none | Either the path or imageData property must be specified.",
                "empty | The path property must not be empty.",
            ),
            reported,
        )
    }

    @Test
    fun webRequestListenersRegisterTheirFilterAndGetTheirEvents() {
        ctx.eval("js", ChromeShimSupport.buildExtensionShimJs(ext, """{"name":"X"}""", token))
        assertEquals("undefined", ctx.eval("js", "typeof chrome.webRequest").asString())

        ctx.eval(
            "js",
            ChromeShimSupport.buildExtensionShimJs(
                ext,
                """{"name":"X","permissions":["webRequest"],"host_permissions":["<all_urls>"]}""",
                token,
            ),
        )
        ctx.eval(
            "js",
            """
            var seen = function (d) { report('page', d.url, d.tabId); };
            var errors = function (d) { report('error', d.error); };
            chrome.webRequest.onBeforeRequest.addListener(seen, { urls: ['<all_urls>'], types: ['main_frame'], tabId: 3 });
            chrome.webRequest.onBeforeRequest.addListener(seen, { urls: ['<all_urls>'] });
            chrome.webRequest.onErrorOccurred.addListener(errors, { urls: ['https://*/*'] }, ['extraHeaders']);
            chrome.webRequest.onBeforeSendHeaders.addListener(function () {}, { urls: ['<all_urls>'] }, ['blocking']);
            try { chrome.webRequest.onCompleted.addListener(function () {}, {}); } catch (e) { report(e.constructor.name, e.message); }
            report('has', chrome.webRequest.onBeforeRequest.hasListener(seen), chrome.webRequest.onBeforeSendHeaders.hasListeners(),
              chrome.webRequest.ResourceType.MAIN_FRAME, chrome.webRequest.MAX_HANDLER_BEHAVIOR_CHANGED_CALLS_PER_10_MINUTES);
            """.trimIndent(),
        )
        // One registration per listener (the same function twice is one, as in
        // Chrome); a blocking one or one without urls is never registered.
        val adds = calls.filter { it[2] == "webRequest" && it[3] == "addListener" }
        assertTrue(adds.all { it[0] == token })
        assertEquals(2, adds.size)
        val first = org.json.JSONObject(adds[0][4]).getJSONArray("args")
        assertEquals(1, first.getInt(1))
        assertEquals("onBeforeRequest", first.getString(2))
        assertEquals(
            org.json.JSONObject(mapOf("urls" to listOf("<all_urls>"), "types" to listOf("main_frame"), "tabId" to 3)).toString(),
            first.getJSONObject(3).toString(),
        )
        val second = org.json.JSONObject(adds[1][4]).getJSONArray("args")
        assertEquals(first.getString(0), second.getString(0))
        assertEquals("onErrorOccurred", second.getString(2))
        assertEquals("[\"extraHeaders\"]", second.getJSONArray(4).toString())
        assertEquals(
            listOf(
                "TypeError | Error in invocation of webRequest.onCompleted.addListener(function callback, " +
                    "webRequest.RequestFilter filter, optional array extraInfoSpec): " +
                    "Error at parameter 'filter': Missing required property 'urls'.",
                "has | true | true | main_frame | 20",
            ),
            reported,
        )

        reported.clear()
        ctx.eval(
            "js",
            "__rogueFireExtensionEvent('webRequest.__batch', [[[1, { url: 'https://sarah-rogue.me/', tabId: 3 }], " +
                "[2, { error: 'net::ERR_BLOCKED_BY_CLIENT' }], [99, { url: 'nobody' }]]]);",
        )
        assertEquals(listOf("page | https://sarah-rogue.me/ | 3", "error | net::ERR_BLOCKED_BY_CLIENT"), reported)

        ctx.eval("js", "chrome.webRequest.onBeforeRequest.removeListener(seen);")
        val removed = calls.last()
        assertEquals("removeListener", removed[3])
        assertEquals(1, org.json.JSONObject(removed[4]).getJSONArray("args").getInt(1))
        reported.clear()
        ctx.eval("js", "__rogueFireExtensionEvent('webRequest.__batch', [[[1, { url: 'late' }]]]);")
        assertTrue(reported.isEmpty())
    }

    @Test
    fun callsCarryThePageToken() {
        loadShim(token)
        ctx.eval(
            "js",
            """
            chrome.storage.local.get('k').then(function (r) { report('got', r.k); });
            chrome.tabs.query({}, function () {});
            chrome.runtime.sendMessage({ a: 1 });
            """.trimIndent(),
        )
        assertEquals(3, calls.size)
        assertTrue(calls.all { it[0] == token })
        assertEquals(listOf("storage", "tabs", "runtime"), calls.map { it[2] })
        ctx.eval("js", "__rogueResolveExtensionCall(${org.json.JSONObject.quote(calls[0][1])}, {k: 'v'}, null);")
        assertEquals(listOf("got | v"), reported)
    }

    @Test
    fun withoutATokenCallsAreRefusedLocally() {
        loadShim(null)
        ctx.eval("js", "chrome.storage.local.get('k').then(null, function (e) { report(e.message); });")
        assertTrue(calls.isEmpty())
        assertEquals(listOf("This page may not use extension APIs"), reported)
    }

    @Test
    fun theOldUnauthenticatedEntryPointIsGone() {
        loadShim(token)
        assertFalse(ctx.eval("js", "typeof window.__rogueNative.postExtensionMessage === 'function'").asBoolean())
        assertFalse(ChromeShimSupport.buildChromeApiFactoryJs().contains("postExtensionMessage"))
        assertFalse(ChromeShimSupport.buildChromeApiFactoryJs().contains("RogueExtensionBridge"))
    }

    @Test
    fun aFramedPagePollsForItsAnswersWhileCallsWait() {
        val polls = mutableListOf<String>()
        val answers = ArrayDeque<String>()
        ctx.getBindings("js").putMember(
            "nativePoll",
            ProxyExecutable { args -> polls.add(args[0].toString()); answers.removeFirstOrNull() ?: "[]" },
        )
        ctx.eval(
            "js",
            """
            window.__rogueNative.pollExtensionFrame = function (t) { return nativePoll(t); };
            var timers = [];
            window.setTimeout = function (f) { timers.push(f); return timers.length; };
            window.runTimers = function () { var t = timers; timers = []; t.forEach(function (f) { f(); }); return timers.length; };
            """.trimIndent(),
        )
        loadShim(token, inFrame = true)
        ctx.eval("js", "chrome.runtime.sendMessage({ what: 'toolOverlayPairing' }).then(function (r) { report('paired', r.password); });")
        assertEquals(1, calls.size)
        val id = org.json.JSONObject.quote(calls[0][1])
        // Nothing yet: it keeps asking.
        assertEquals(1, ctx.eval("js", "runTimers()").asInt())
        answers.add("[{\"id\":$id,\"result\":{\"password\":\"pw\"},\"error\":null}]")
        // The answer comes: the call resolves and the polling stops.
        assertEquals(0, ctx.eval("js", "runTimers()").asInt())
        assertEquals(listOf("paired | pw"), reported)
        assertTrue(polls.isNotEmpty() && polls.all { it == token })
    }

    @Test
    fun aTopLevelPageDoesNotPoll() {
        ctx.eval("js", "window.__rogueNative.pollExtensionFrame = function () { report('polled'); return '[]'; }; window.setTimeout = function (f) { f(); };")
        loadShim(token)
        ctx.eval("js", "chrome.runtime.sendMessage({})")
        assertTrue(reported.isEmpty())
    }

    @Test
    fun cryptoRandomUuidIsGivenWhenTheInsecureContextLacksIt() {
        ctx.eval(
            "js",
            """
            var n = 0;
            window.crypto = { getRandomValues: function (a) { for (var i = 0; i < a.length; i++) a[i] = (n++ * 37) & 255; return a; } };
            """.trimIndent(),
        )
        loadShim(token)
        val a = ctx.eval("js", "crypto.randomUUID()").asString()
        val b = ctx.eval("js", "crypto.randomUUID()").asString()
        assertTrue(a, a.matches(Regex("[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}")))
        assertTrue(a != b)
    }
}
