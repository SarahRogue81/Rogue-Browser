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
