package io.github.sarahrogue81.rogue_browser.extensions

import org.graalvm.polyglot.Context
import org.graalvm.polyglot.proxy.ProxyExecutable
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/** A background worker's `chrome` API and its page, run in a JS engine. */
class ExtensionBackgroundTest {
    private val ext = "abcdefghijklmnopabcdefghijklmnop"
    private val token = "fedcba9876543210fedcba9876543210"
    private lateinit var ctx: Context
    private val calls = mutableListOf<List<String>>()
    private val replies = mutableListOf<String>()
    private val reported = mutableListOf<String>()

    @Before
    fun setUp() {
        ctx = Context.newBuilder("js").option("engine.WarnInterpreterOnly", "false").allowAllAccess(true).build()
        val b = ctx.getBindings("js")
        b.putMember("nativeCall", ProxyExecutable { args -> calls.add(args.map { it.toString() }); null })
        b.putMember("nativeReply", ProxyExecutable { args -> replies.add(args.joinToString(" | ") { it.toString() }); null })
        b.putMember("report", ProxyExecutable { args -> reported.add(args.joinToString(" | ") { it.toString() }); null })
        ctx.eval(
            "js",
            """
            globalThis.window = globalThis;
            window.__rogueNative = {
              postExtensionCall: function (t, id, ns, m, a) { nativeCall(t, id, ns, m, a); },
              postRuntimeReply: function (id, kind, payload) { nativeReply(id, kind, String(payload)); }
            };
            """.trimIndent(),
        )
    }

    @After
    fun tearDown() = ctx.close()

    private fun load(manifest: String = """{"name":"X","permissions":["alarms","storage"],"background":{"service_worker":"bg.js"}}""") {
        ctx.eval("js", ChromeShimSupport.buildExtensionShimJs(ext, manifest, token))
    }

    private fun deliver(id: String, message: String = "{\"q\":1}") {
        ctx.eval("js", "window.__rogueDeliverRuntimeMessage('$id', $message, {id:'$ext'});")
    }

    @Test
    fun runtimeMessagesAreAnsweredAsInChrome() {
        load()
        deliver("none")
        assertEquals("none | noReceiver | null", replies.removeAt(0))

        ctx.eval("js", "chrome.runtime.onMessage.addListener(function (m, s, r) { r({echo: m.q, from: s.id}); });")
        deliver("sync")
        assertEquals("sync | response | {\"echo\":1,\"from\":\"$ext\"}", replies.removeAt(0))
        ctx.eval("js", "chrome.runtime.onMessage.removeListener(chrome.runtime.onMessage.hasListener && null);")

        ctx.eval(
            "js",
            """
            var later = null;
            window.__rogueRuntimeListeners['$ext'].length = 0;
            chrome.runtime.onMessage.addListener(function (m, s, r) { later = r; return true; });
            """.trimIndent(),
        )
        deliver("async")
        assertTrue("nothing yet: the listener promised to answer", replies.isEmpty())
        ctx.eval("js", "later('done'); later('twice');")
        assertEquals(listOf("async | response | \"done\""), replies)
        replies.clear()

        ctx.eval(
            "js",
            """
            window.__rogueRuntimeListeners['$ext'].length = 0;
            chrome.runtime.onMessage.addListener(function (m) {
              return m.q === 1 ? Promise.resolve({p: true}) : Promise.reject(new Error('nope'));
            });
            """.trimIndent(),
        )
        deliver("promise")
        deliver("rejected", "{\"q\":2}")
        assertEquals(listOf("promise | response | {\"p\":true}", "rejected | error | nope"), replies)
        replies.clear()

        ctx.eval(
            "js",
            """
            window.__rogueRuntimeListeners['$ext'].length = 0;
            chrome.runtime.onMessage.addListener(function () { /* no answer */ });
            """.trimIndent(),
        )
        deliver("silent")
        assertEquals(listOf("silent | noResponse | null"), replies)
    }

    @Test
    fun eventsFromNativeReachListeners() {
        load()
        ctx.eval(
            "js",
            """
            chrome.runtime.onInstalled.addListener(function (d) { report('installed', d.reason); });
            chrome.alarms.onAlarm.addListener(function (a) { report('alarm', a.name); });
            report(chrome.runtime.onStartup.hasListeners());
            window.__rogueFireExtensionEvent('runtime.onInstalled', [{reason: 'install'}]);
            window.__rogueFireExtensionEvent('alarms.onAlarm', [{name: 'tick', scheduledTime: 1}]);
            window.__rogueFireExtensionEvent('runtime.onStartup', []);
            """.trimIndent(),
        )
        assertEquals(listOf("false", "installed | install", "alarm | tick"), reported)
    }

    @Test
    fun namespacesFollowPermissionsAndManifestKeys() {
        load("""{"name":"X","permissions":["alarms","contextMenus"]}""")
        ctx.eval(
            "js",
            """
            report(typeof chrome.alarms.create, typeof chrome.contextMenus.create, typeof chrome.cookies,
              typeof chrome.action, typeof chrome.permissions.contains, typeof chrome.management.getSelf,
              typeof chrome.windows.getAll, typeof chrome.storage.session.get, typeof chrome.tabs.onUpdated.addListener);
            report(chrome.contextMenus.create({id: 'm', title: 'T'}), chrome.contextMenus.create({title: 'U'}));
            """.trimIndent(),
        )
        assertEquals(
            listOf(
                "function | function | undefined | undefined | function | function | function | function | function",
                "m | 1",
            ),
            reported,
        )
        // Positional arguments pass through for Dart to read.
        val create = calls.first { it[3] == "create" }
        assertEquals("contextMenus", create[2])
        assertEquals("""{"args":[{"id":"m","title":"T"}]}""", create[4])
    }

    @Test
    fun sendMessageWithoutAnAnswer() {
        load()
        ctx.eval(
            "js",
            """
            chrome.runtime.sendMessage({a: 1}).then(function (v) { report('promise', String(v)); });
            chrome.runtime.sendMessage({a: 2}, function (v) {
              report('callback', String(v), chrome.runtime.lastError && chrome.runtime.lastError.message);
            });
            """.trimIndent(),
        )
        val ids = calls.filter { it[3] == "sendMessage" }.map { it[1] }
        assertEquals(2, ids.size)
        val closed = "'The message port closed before a response was received.'"
        ctx.eval("js", ids.joinToString("") { "window.__rogueResolveExtensionCall('$it', null, $closed);" })
        assertEquals(
            setOf(
                "promise | undefined",
                "callback | undefined | The message port closed before a response was received.",
            ),
            reported.toSet(),
        )
    }

    @Test
    fun storageAreasCarryChromesQuotas() {
        load()
        assertEquals(
            "8192 102400 512 120 10485760 10485760 undefined",
            ctx.eval(
                "js",
                "var s = chrome.storage; [s.sync.QUOTA_BYTES_PER_ITEM, s.sync.QUOTA_BYTES, s.sync.MAX_ITEMS," +
                    " s.sync.MAX_WRITE_OPERATIONS_PER_MINUTE, s.local.QUOTA_BYTES, s.session.QUOTA_BYTES," +
                    " s.managed.QUOTA_BYTES].map(String).join(' ')",
            ).asString(),
        )
    }

    @Test
    fun theGeneratedPageRunsTheDeclaredWorker() {
        val html = ExtensionBackgroundSupport.pageHtml(
            """{"background":{"service_worker":"js/bg worker.js","type":"module"}}""",
        )!!
        assertTrue(html.contains("""<script src="/js/bg%20worker.js" type="module"></script>"""))
        assertTrue(html.indexOf("__rogueBackgroundLoaded();") > html.indexOf("bg%20worker.js"))
        assertNull(ExtensionBackgroundSupport.pageHtml("""{"background":{"service_worker":"../x.js"}}"""))
        assertNull(ExtensionBackgroundSupport.pageHtml("""{"background":{"service_worker":"https://evil.test/x.js"}}"""))
        assertNull(ExtensionBackgroundSupport.pageHtml("""{"background":{"page":"bg.html"}}"""))
        assertNull(ExtensionBackgroundSupport.pageHtml("""{"name":"no background"}"""))
        assertEquals("bg.js" to false, ExtensionBackgroundSupport.workerOf("""{"background":{"service_worker":"/bg.js"}}"""))
    }

    @Test
    fun workerGlobalsAndStartup() {
        ctx.eval("js", "var location = { href: 'chrome-extension://$ext/x', origin: 'chrome-extension://$ext' };")
        ctx.eval(
            "js",
            """
            var listeners = {};
            window.addEventListener = function (t, f) { (listeners[t] = listeners[t] || []).push(f); };
            window.dispatchEvent = function (e) { (listeners[e.type] || []).forEach(function (f) { f(e); }); };
            window.Event = function (t) { this.type = t; };
            window.__rogueNative.backgroundReady = function () { report('ready'); };
            """.trimIndent(),
        )
        ctx.eval("js", ExtensionBackgroundSupport.preludeJs(isModule = true))
        ctx.eval(
            "js",
            """
            self = window;
            self.addEventListener('install', function (e) { e.waitUntil(Promise.resolve()); report('install'); });
            self.addEventListener('activate', function () { report('activate'); });
            try { importScripts('a.js'); } catch (e) { report(e.name); }
            report(registration.scope, typeof clients.matchAll, typeof skipWaiting);
            window.__rogueBackgroundLoaded();
            """.trimIndent(),
        )
        assertEquals(
            listOf("TypeError", "chrome-extension://$ext/ | function | function", "install", "activate", "ready"),
            reported,
        )
        assertFalse(reported.contains("error"))
    }

    @Test
    fun aWorkerThatCannotStartSaysWhyInTheConsole() {
        ctx.eval("js", "var location = { href: 'chrome-extension://$ext/x', origin: 'chrome-extension://$ext' };")
        ctx.eval(
            "js",
            """
            var listeners = {};
            window.addEventListener = function (t, f) { (listeners[t] = listeners[t] || []).push(f); };
            window.dispatchEvent = function (e) { (listeners[e.type] || []).forEach(function (f) { f(e); }); };
            window.Event = function (t) { this.type = t; };
            window.console = { error: function (m) { report('console.error', m); } };
            delete window.__rogueNative;
            """.trimIndent(),
        )
        ctx.eval("js", ExtensionBackgroundSupport.preludeJs(isModule = true))
        // The worker script fails to load; then the page finishes.
        ctx.eval(
            "js",
            """
            listeners.error.forEach(function (f) {
              f({ target: { tagName: 'SCRIPT', src: 'chrome-extension://$ext/bg.js' } });
              f({ target: window });
            });
            window.__rogueBackgroundLoaded();
            """.trimIndent(),
        )
        assertEquals(
            listOf(
                "console.error | Service worker registration failed: the script at " +
                    "'chrome-extension://$ext/bg.js' failed to load.",
                "console.error | Service worker registration failed: the browser bridge is missing.",
            ),
            reported,
        )
    }
}
