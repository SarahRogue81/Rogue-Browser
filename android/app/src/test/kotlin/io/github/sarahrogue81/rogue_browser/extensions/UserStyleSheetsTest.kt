package io.github.sarahrogue81.rogue_browser.extensions

import org.graalvm.polyglot.Context
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Test

/** USER-origin CSS reaching shadow trees, run against a stand-in DOM. */
class UserStyleSheetsTest {
    private lateinit var ctx: Context

    @Before
    fun setUp() {
        ctx = Context.newBuilder("js").option("engine.WarnInterpreterOnly", "false").allowAllAccess(true).build()
        ctx.eval(
            "js",
            """
            globalThis.window = globalThis;
            function CSSStyleSheet() { this.text = ''; }
            CSSStyleSheet.prototype.replaceSync = function (t) { this.text = t; };
            function Element() {}
            Element.prototype.attachShadow = function () { return { adoptedStyleSheets: [] }; };
            globalThis.document = { adoptedStyleSheets: [] };
            globalThis.texts = function (target) { return target.adoptedStyleSheets.map(function (s) { return s.text; }).join(','); };
            """.trimIndent(),
        )
        ctx.eval("js", UserStyleSheets.JS)
    }

    @After
    fun tearDown() = ctx.close()

    private fun js(code: String) = ctx.eval("js", code)

    @Test
    fun userSheetsReachShadowRootsBeforeAndAfterTheyAreAttached() {
        js("var early = new Element().attachShadow({ mode: 'closed' });")
        js(UserStyleSheets.injectionJs("ext:1", "iframe{display:block}", remove = false, fallback = "report()"))
        js("var late = new Element().attachShadow({ mode: 'open' });")
        assertEquals("iframe{display:block}", js("texts(document)").asString())
        assertEquals("iframe{display:block}", js("texts(early)").asString())
        assertEquals("iframe{display:block}", js("texts(late)").asString())
        // Inserting it again adds nothing; removing takes it from all.
        js(UserStyleSheets.injectionJs("ext:1", "iframe{display:block}", remove = false, fallback = ""))
        assertEquals("iframe{display:block}", js("texts(early)").asString())
        js(UserStyleSheets.injectionJs("ext:1", "", remove = true, fallback = ""))
        assertEquals("", js("texts(document)").asString())
        assertEquals("", js("texts(early)").asString())
        assertEquals("", js("texts(late)").asString())
    }

    @Test
    fun withoutTheTrackerTheStyleElementFallbackRuns() {
        // A page where the document-start script didn't run.
        val fresh = Context.newBuilder("js").option("engine.WarnInterpreterOnly", "false").build()
        fresh.use {
            it.eval("js", "globalThis.window = globalThis; window.fellBack = false;")
            it.eval("js", UserStyleSheets.injectionJs("k", "a{}", remove = false, fallback = "window.fellBack = true;"))
            assertEquals(true, it.eval("js", "window.fellBack").asBoolean())
        }
    }
}
