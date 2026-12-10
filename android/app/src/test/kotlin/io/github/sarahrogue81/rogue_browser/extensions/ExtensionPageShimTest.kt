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

    private fun loadShim(t: String?) {
        ctx.eval("js", ChromeShimSupport.buildExtensionShimJs(ext, """{"name":"X"}""", t))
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
}
