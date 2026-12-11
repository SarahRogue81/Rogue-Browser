package io.github.sarahrogue81.rogue_browser.webview

import org.graalvm.polyglot.Context
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Runs the "Mute site" script in a JavaScript engine against a small
 * stand-in for a frame's DOM: media elements, Web Audio, the frame's
 * origin and its ancestors' origins, and its child frames.
 */
class SiteMuteTest {
    private var ctx: Context? = null

    @After
    fun tearDown() {
        ctx?.close()
    }

    /** A frame from [origin], inside frames from [ancestors] (top last). */
    private fun frame(
        sites: List<String>,
        origin: String = "https://muted.sarah-rogue.me",
        ancestors: List<String> = emptyList(),
    ): Context {
        val c = Context.newBuilder("js")
            .option("engine.WarnInterpreterOnly", "false")
            .allowAllAccess(true)
            .build()
        ctx = c
        val ancestorList = ancestors.joinToString(",") { "'$it'" }
        c.eval(
            "js",
            """
            globalThis.window = globalThis;
            class EventTarget {
              addEventListener(type, fn) {
                this._l = this._l || {};
                (this._l[type] = this._l[type] || []).push(fn);
              }
            }
            function fire(target, type, event) {
              ((target._l || {})[type] || []).forEach(function (fn) { fn(event); });
            }
            window.EventTarget = EventTarget;
            class HTMLMediaElement extends EventTarget {
              constructor(muted) { super(); this.muted = !!muted; this.plays = 0; }
              play() { this.plays++; return 'playing'; }
            }
            window.HTMLMediaElement = HTMLMediaElement;
            var elements = [];
            window.document = new EventTarget();
            document.querySelectorAll = function () { return elements; };
            window.location = { origin: '$origin', ancestorOrigins: [$ancestorList] };
            var sent = [];
            window.frames = [{ postMessage: function (m, o) { sent.push(JSON.stringify(m)); } }];
            window.parent = window;
            class AudioContext {
              constructor() { this.state = 'running'; }
              suspend() { this.state = 'suspended'; return Promise.resolve(); }
              resume() { this.state = 'running'; return Promise.resolve(); }
            }
            window.AudioContext = AudioContext;
            """.trimIndent(),
        )
        c.eval("js", SiteMute.buildJs(sites))
        return c
    }

    private fun Context.bool(js: String) = eval("js", js).asBoolean()

    @Test
    fun `media plays muted on a muted site and unmuted elsewhere`() {
        val c = frame(listOf("https://muted.sarah-rogue.me"))
        assertTrue(c.bool("var a = new HTMLMediaElement(); a.play() === 'playing' && a.muted && a.plays === 1"))
        ctx!!.close()
        val d = frame(listOf("https://other.sarah-rogue.me"))
        assertFalse(d.bool("var b = new HTMLMediaElement(); b.play(); b.muted"))
    }

    @Test
    fun `a frame follows its top frame's site, not its own`() {
        val c = frame(
            listOf("https://muted.sarah-rogue.me"),
            origin = "https://video.sarah-rogue.me",
            ancestors = listOf("https://muted.sarah-rogue.me"),
        )
        assertTrue(c.bool("var a = new HTMLMediaElement(); a.play(); a.muted"))
    }

    @Test
    fun `unmuting restores only what the script muted`() {
        val c = frame(listOf("https://muted.sarah-rogue.me"))
        c.eval(
            "js",
            """
            var ours = new HTMLMediaElement(false);
            var pages = new HTMLMediaElement(true);
            elements.push(ours, pages);
            ours.play();
            pages.play();
            window.__rogueMute.update([]);
            """.trimIndent(),
        )
        assertFalse(c.bool("ours.muted"))
        assertTrue(c.bool("pages.muted"))
    }

    @Test
    fun `media outside the document follows a change too`() {
        val c = frame(emptyList())
        c.eval(
            "js",
            """
            var audio = new HTMLMediaElement();
            audio.play();
            window.__rogueMute.update(['https://muted.sarah-rogue.me']);
            """.trimIndent(),
        )
        assertTrue(c.bool("audio.muted"))
        c.eval("js", "window.__rogueMute.update([]);")
        assertFalse(c.bool("audio.muted"))
    }

    @Test
    fun `the page can't unmute a muted site's media`() {
        val c = frame(listOf("https://muted.sarah-rogue.me"))
        c.eval(
            "js",
            """
            var a = new HTMLMediaElement();
            a.play();
            a.muted = false;
            fire(document, 'volumechange', { target: a });
            """.trimIndent(),
        )
        assertTrue(c.bool("a.muted"))
    }

    @Test
    fun `Web Audio is suspended while muted and resumes after`() {
        val c = frame(listOf("https://muted.sarah-rogue.me"))
        c.eval("js", "var ctx = new window.AudioContext(); ctx.resume();")
        assertEquals("suspended", c.eval("js", "ctx.state").asString())
        assertTrue(c.bool("ctx instanceof AudioContext"))
        c.eval("js", "window.__rogueMute.update([]);")
        assertEquals("running", c.eval("js", "ctx.state").asString())
    }

    @Test
    fun `an update reaches child frames, and only a parent's message counts`() {
        val c = frame(emptyList())
        c.eval("js", "window.__rogueMute.update(['https://muted.sarah-rogue.me']);")
        assertEquals(
            """{"__rogueMuteSites":["https://muted.sarah-rogue.me"]}""",
            c.eval("js", "sent[sent.length - 1]").asString(),
        )
        c.eval(
            "js",
            """
            window.__rogueMute.update([]);
            fire(window, 'message', { source: {}, data: { __rogueMuteSites: ['https://muted.sarah-rogue.me'] } });
            var a = new HTMLMediaElement();
            a.play();
            """.trimIndent(),
        )
        assertFalse(c.bool("a.muted"))
        c.eval(
            "js",
            """
            fire(window, 'message', { source: window.parent, data: { __rogueMuteSites: ['https://muted.sarah-rogue.me'] } });
            var b = new HTMLMediaElement();
            b.play();
            """.trimIndent(),
        )
        assertTrue(c.bool("b.muted"))
    }

    @Test
    fun `the update script applies a new list in the page`() {
        assertEquals(
            """window.__rogueMute && window.__rogueMute.update(["https://a.sarah-rogue.me"]);""",
            SiteMute.updateJs(listOf("https://a.sarah-rogue.me")),
        )
    }
}
