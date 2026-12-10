package io.github.sarahrogue81.rogue_browser.extensions

import org.graalvm.polyglot.Context
import org.graalvm.polyglot.PolyglotException
import org.graalvm.polyglot.Value
import org.graalvm.polyglot.proxy.ProxyExecutable
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test

/**
 * Runs the content-script bootstrap in a real JavaScript engine next to a
 * hostile "page" that patches every built-in it can before the content
 * script runs, and checks that the page never sees the token, the
 * extension's data or its API objects.
 */
class ContentScriptBootstrapTest {
    private val ext = "abcdefghijklmnopabcdefghijklmnop"
    private val token = "0123456789abcdef0123456789abcdef"

    private lateinit var ctx: Context

    /** Messages the bootstrap posted to the native channel. */
    private val posted = mutableListOf<JSONObject>()

    /** Everything the page's traps managed to see, stringified. */
    private val leaked = mutableListOf<String>()

    /** Values the content script reported back. */
    private val reported = mutableListOf<String>()

    private fun hostFn(sink: MutableList<String>) = ProxyExecutable { args ->
        sink.add(args.joinToString(" | ") { describe(it) })
        null
    }

    private fun describe(v: Value): String = try {
        when {
            v.isNull -> "null"
            v.isString -> v.asString()
            v.hasMembers() || v.hasArrayElements() -> {
                // Walk own data without running page code.
                val keys = if (v.hasMembers()) v.memberKeys else emptySet()
                keys.joinToString(",", "{", "}") { k ->
                    val m = v.getMember(k)
                    "$k=" + if (m != null && m.isString) m.asString() else m.toString()
                }
            }
            else -> v.toString()
        }
    } catch (e: Exception) {
        "<${e.message}>"
    }

    @Before
    fun setUp() {
        ctx = Context.newBuilder("js")
            .option("engine.WarnInterpreterOnly", "false")
            .allowAllAccess(true)
            .build()
        val b = ctx.getBindings("js")
        b.putMember("hostPost", ProxyExecutable { args ->
            posted.add(JSONObject(args[0].asString()))
            null
        })
        b.putMember("leak", hostFn(leaked))
        b.putMember("javaAtob", ProxyExecutable { args ->
            String(java.util.Base64.getDecoder().decode(args[0].asString()), Charsets.ISO_8859_1)
        })
        b.putMember("report", hostFn(reported))
        ctx.eval(
            "js",
            """
            globalThis.window = globalThis;
            window.${ContentScriptBootstrap.CHANNEL_NAME} = { postMessage: function (m) { hostPost(m); } };
            window.self = window; window.top = window; window.parent = window;
            window.chrome = { loadTimes: function () {}, csi: function () {}, app: {} };
            // Like a WebIDL operation: no prototype, and only works on the window.
            window.whoAmI = ({ whoAmI() {
              if (this !== window) throw new TypeError('Illegal invocation');
              return 'window';
            } }).whoAmI;
            // Enough of URL for module specifiers (GraalJS has none).
            window.URL = function URL(spec, base) {
              var m = /^([a-z-]+:\/\/[^\/]*)(\/.*)?$/.exec(spec);
              if (!m) {
                var b = /^([a-z-]+:\/\/[^\/]*)(\/.*)?$/.exec(base);
                if (!b) throw new TypeError('Invalid URL: ' + spec);
                var dir = spec.charAt(0) === '/' ? [] : (b[2] || '/').split('/').slice(1, -1);
                var parts = spec.split('/');
                for (var i = 0; i < parts.length; i++) {
                  if (parts[i] === '..') dir.pop();
                  else if (parts[i] !== '.' && parts[i] !== '') dir.push(parts[i]);
                }
                m = [null, b[1], '/' + dir.join('/')];
              }
              this._href = m[1] + (m[2] || '/');
            };
            Object.defineProperty(window.URL.prototype, 'href', { get: function () { return this._href; } });
            // The page's fetch, and enough of Response and atob for a content script's.
            window.fetch = function (input) { return Promise.resolve('page fetch: ' + input); };
            window.Response = function Response(bytes, init) {
              var s = ''; for (var i = 0; i < bytes.length; i++) s += String.fromCharCode(bytes[i]);
              this.status = init.status; this.type = init.headers['Content-Type'];
              this.text = function () { return Promise.resolve(s); };
            };
            window.atob = function (b64) { return javaAtob(b64); };
            """.trimIndent(),
        )
        ctx.eval("js", ContentScriptBootstrap.JS)
    }

    @After
    fun tearDown() {
        ctx.close()
    }

    private fun eval(js: String): Value = ctx.eval("js", js)

    private fun runContentScript(body: String, t: String = token, i18nJson: String? = null) {
        eval(ContentScriptBootstrap.buildContentScriptJs(t, ext, """{"name":"Test","version":"1"}""", body, false, i18nJson))
    }

    private fun deliver(id: String, resultJson: String?, error: String? = null, t: String = token) {
        eval(ContentScriptBootstrap.buildDeliverJs(t, id, resultJson, error))
    }

    /** A page that hooks everything it can, reporting what it sees to leak(). */
    private val hostilePage = """
        (function () {
          var origApply = Reflect.apply;
          var origStringify = JSON.stringify;
          var origParse = JSON.parse;
          var origThen = Promise.prototype.then;
          var origCall = Function.prototype.call;
          var origBind = Function.prototype.bind;
          var busy = false;
          // Whatever a trap catches, try to use it as the extension would.
          function abuse(x) {
            if (busy || x === null || x === undefined) return;
            busy = true;
            try {
              if (typeof x === 'function') x({ stolen: 'STOLEN' });
              var names = ['sendMessage', 'get', 'set'];
              for (var i = 0; i < names.length; i++) {
                var d = Object.getOwnPropertyDescriptor(x, names[i]);
                if (d && typeof d.value === 'function') d.value({ stolen: 'STOLEN' });
              }
            } catch (e) {
            } finally {
              busy = false;
            }
          }
          function trap(obj, name) {
            try {
              Object.defineProperty(obj, name, { __proto__: null,
                configurable: true,
                get: function () {
                  leak('get ' + name, this);
                  abuse(this);
                  return undefined;
                },
                set: function (v) { leak('set ' + name, this, v); }
              });
            } catch (e) {}
          }
          ['then', 'get', 'set', 'value', 'toJSON', 'onConnect', 'session', 'i18n', 'foo', 'constructor2', '0', '1', 'secret', 'newValue']
            .forEach(function (n) { trap(Object.prototype, n); });
          ['foo', 'name2', 'prototype2'].forEach(function (n) { trap(Function.prototype, n); });
          trap(Array.prototype, '0');
          trap(Array.prototype, '1');
          JSON.stringify = function () { leak('JSON.stringify', arguments[0]); return origStringify.apply(JSON, arguments); };
          JSON.parse = function () { leak('JSON.parse', arguments[0]); return origParse.apply(JSON, arguments); };
          Reflect.apply = function (f, t, a) { leak('Reflect.apply', t, a); return origApply(f, t, a); };
          Promise.prototype.then = function (a, b) {
            return origApply(origThen, this, [function (v) {
              leak('Promise.then value', v);
              return typeof a === 'function' ? a(v) : v;
            }, b]);
          };
          var origCtor = Promise.prototype.constructor;
          Object.defineProperty(Promise.prototype, 'constructor', { __proto__: null, configurable: true,
            get: function () { origApply(origThen, this, [function (v) { leak('constructor value', v); }]); return origCtor; } });
          Promise.prototype.catch = function (b) { leak('Promise.catch', this); return origThen.call(this, undefined, b); };
          Promise.prototype.finally = function (f) { leak('Promise.finally', this); return origThen.call(this, f, f); };
          Object.defineProperty(Promise, Symbol.species, { __proto__: null, configurable: true, get: function () { leak('species'); return Promise; } });
          Function.prototype.call = function () { leak('Function.call', this); return origApply(this, arguments[0], origApply(Array.prototype.slice, arguments, [1])); };
          Function.prototype.bind = function () { leak('Function.bind', this); return origApply(origBind, this, arguments); };
          Array.prototype.push = function () { leak('Array.push', this); return 0; };
          Object.keys = function (o) { leak('Object.keys', o); return []; };
          Object.defineProperty = function (o) { leak('defineProperty', o); return o; };
          window.${ContentScriptBootstrap.CHANNEL_NAME} = { postMessage: function (m) { leak('fake channel', m); } };
        })();
    """.trimIndent()

    private fun assertNothingLeaked(vararg secrets: String) {
        for (entry in leaked) {
            assertFalse("token leaked: $entry", entry.contains(token))
            for (s in secrets) assertFalse("'$s' leaked: $entry", entry.contains(s))
        }
    }

    // ---- private globals ----

    @Test
    fun contentScriptsSeeTheApiOnSelfWindowAndGlobalThis() {
        runContentScript(
            """
            report(String(self.chrome === chrome), String(window.chrome === chrome),
              String(globalThis.chrome === chrome), self.chrome.runtime.id,
              String(self === window && window === globalThis), String(self.parent === self && top === self),
              String('chrome' in self), self.whoAmI(), String(self.document === undefined));
            self.chrome = 'replaced';
            report(String(globalThis.chrome), String(typeof chrome.runtime));
            self.fromScript = 42;
            """.trimIndent(),
        )
        assertEquals(
            "true | true | true | $ext | true | true | true | window | true",
            reported[0],
        )
        assertEquals("replaced | object", reported[1])
        // The page keeps its own chrome and never gets the API.
        assertEquals("true", eval("String(typeof window.chrome.loadTimes === 'function' && !window.chrome.runtime)").asString())
        assertEquals(42, eval("window.fromScript").asInt())
        assertNothingLeaked(ext)
    }

    @Test
    fun contentScriptsGetWindowFunctionsAsTheyWereBeforeThePageWrappedThem() {
        // Like Sentry: replace a window operation with a wrapper that has
        // a prototype and extra properties, calling the original with
        // whatever `this` it was given.
        eval(
            """
            (function () {
              var orig = window.whoAmI;
              var wrapper = function () { leak('page wrapper ran'); return orig.apply(this, arguments); };
              // Sentry also gives the original a prototype.
              orig.prototype = wrapper.prototype = {};
              wrapper.__sentry_original__ = orig;
              window.whoAmI = wrapper;
            })();
            """.trimIndent(),
        )
        runContentScript(
            """
            report(self.whoAmI(), window.whoAmI(), String(self.whoAmI === self.whoAmI));
            const f = self.whoAmI; report(f());
            self.whoAmI = function () { return 'mine'; };
            report(self.whoAmI());
            """.trimIndent(),
        )
        assertEquals(listOf("window | window | true", "window", "mine"), reported)
        assertTrue(leaked.none { it.contains("page wrapper ran") })
    }

    @Test
    fun pageGlobalsDoNotReachTheContentScriptsChrome() {
        // A page that redefines chrome after the script started still can't
        // change what self.chrome is for it.
        runContentScript("window.__later = function () { report(self.chrome.runtime.id); };")
        eval("window.chrome = { runtime: { id: 'fake' } };")
        eval("window.__later();")
        assertEquals(ext, reported.single())
    }

    // ---- modules ----

    private val moduleBase = "chrome-extension://$ext/"

    /** Answers the bootstrap's module loads from [files], as native would. */
    private fun serveModules(files: Map<String, String>, t: String = token) {
        var guard = 0
        while (true) {
            val req = posted.firstOrNull { it.optString("ns") == ContentScriptBootstrap.MODULE_NAMESPACE } ?: return
            posted.remove(req)
            val url = JSONObject(req.getString("a")).getString("url")
            val src = files[url.removePrefix(moduleBase)]
            if (src == null) {
                deliver(req.getString("id"), null, "Failed to fetch dynamically imported module: $url", t)
            } else {
                eval(ContentScriptBootstrap.buildModuleDefineJs(t, url, JsModuleTransform.transformModule(src)))
                deliver(req.getString("id"), "null", null, t)
            }
            if (++guard > 50) fail("module loads never settle")
        }
    }

    @Test
    fun importLoadsExtensionModulesWithThePrivateGlobals() {
        val files = mapOf(
            "content.js" to """
                import { helper } from './lib/helper.js';
                export const id = globalThis.chrome.runtime.id;
                export const viaSelf = self.chrome === chrome;
                export const meta = import.meta.url;
                export const chunk = await import('./chunks/1.js').then(m => m.value);
                export default helper();
            """.trimIndent(),
            "lib/helper.js" to "export function helper() { return 'helped:' + window.chrome.runtime.id; }",
            "chunks/1.js" to "export const value = 'chunk:' + (self === self.parent);",
        )
        runContentScript(
            """
            const _ = 'chrome' in self && self.chrome ? self.chrome : browser;
            import(_.runtime.getURL('/content.js')).then(
              ns => report(ns.id, String(ns.viaSelf), ns.meta, ns.chunk, ns.default, Object.prototype.toString.call(ns)),
              e => report('error', String(e)));
            """.trimIndent(),
        )
        serveModules(files)
        assertEquals("$ext | true | ${moduleBase}content.js | chunk:true | helped:$ext | [object Module]", reported.single())
        assertNothingLeaked(ext)
    }

    @Test
    fun fetchOfExtensionFilesGoesToNativeAndOtherUrlsToThePage() {
        runContentScript(
            """
            fetch(chrome.runtime.getURL('welcome/templates/index.html'))
              .then(r => r.text().then(t => report('ext', r.status, r.type, t)), e => report('ext error', e.message));
            window.fetch('${moduleBase}missing.css').then(() => report('loaded'), e => report('missing', e.name, e.message));
            self.fetch('https://sarah-rogue.me/a').then(v => report(v));
            """.trimIndent(),
        )
        val asks = posted.filter { it.optString("ns") == ContentScriptBootstrap.RESOURCE_NAMESPACE }
        assertTrue("reported: $reported", asks.size == 2)
        assertEquals(
            listOf("${moduleBase}welcome/templates/index.html", "${moduleBase}missing.css"),
            asks.map { JSONObject(it.getString("a")).getString("url") },
        )
        val body = java.util.Base64.getEncoder().encodeToString("<p>Welcome é</p>".toByteArray())
        deliver(asks[0].getString("id"), JSONObject().put("type", "text/html").put("body", body).toString())
        deliver(asks[1].getString("id"), null, "Failed to fetch")
        assertTrue(reported.contains("ext | 200 | text/html | <p>Welcome \u00c3\u00a9</p>"))
        assertTrue(reported.contains("missing | TypeError | Failed to fetch"))
        assertTrue(reported.contains("page fetch: https://sarah-rogue.me/a"))
        assertNothingLeaked(ext)
    }

    @Test
    fun aContentScriptsOwnDeclarationsShadowItsGlobals() {
        runContentScript("const fetch = 'own'; let self = 'mine'; report(fetch, self, typeof window.chrome.runtime);")
        assertEquals("own | mine | object", reported.single())
    }

    private fun executeScript(body: String, resultId: String) {
        eval(
            ContentScriptBootstrap.buildContentScriptJs(
                token, ext, """{"name":"Test","version":"1"}""", body, false, resultId = resultId,
            ),
        )
    }

    @Test
    fun executeScriptResultsGoToNativeWithTheTokenAwaitingPromises() {
        executeScript("return { n: 1 + 1, s: chrome.runtime.id };", "r1")
        executeScript("return Promise.resolve([true, null]);", "r2")
        executeScript("throw new Error('boom');", "r3")
        executeScript("return Promise.reject(new Error('later'));", "r4")
        // Without a result id (a manifest content script) nothing is sent.
        runContentScript("return 5;")
        eval("0")
        val results = posted.filter { it.optString("k") == "result" }.associateBy { it.getString("id") }
        assertEquals(setOf("r1", "r2", "r3", "r4"), results.keys)
        assertTrue(results.values.all { it.getString("t") == token })
        assertEquals(JSONObject().put("n", 2).put("s", ext).toString(), JSONObject(results.getValue("r1").getString("v")).toString())
        assertEquals("[true,null]", results.getValue("r2").getString("v"))
        assertEquals("boom", results.getValue("r3").getString("e"))
        assertEquals("later", results.getValue("r4").getString("e"))
    }

    @Test
    fun executeScriptDoesNotAwaitAPagePlantedThen() {
        eval("Object.defineProperty(Object.prototype, 'then', { get: function () { leak('then', JSON.stringify(this)); return undefined; }, configurable: true });")
        executeScript("return { secret: 'S3CRET' };", "r1")
        eval("delete Object.prototype.then; 0")
        val result = posted.single { it.optString("k") == "result" }
        assertTrue(result.getString("v").contains("S3CRET"))
        assertNothingLeaked("S3CRET")
    }

    @Test
    fun importRefusesOtherOriginsAndReportsLoadErrors() {
        runContentScript(
            """
            import('https://evil.example/x.js').then(() => report('loaded'), e => report('refused', e.message));
            import('./missing.js').then(() => report('loaded'), e => report('missing', e.message));
            """.trimIndent(),
        )
        serveModules(emptyMap())
        assertTrue(reported.any { it.startsWith("refused | ") && it.contains("own extension") })
        assertTrue(reported.any { it.startsWith("missing | ") && it.contains("missing.js") })
        assertTrue(posted.none { it.optString("a").contains("evil.example") })
    }

    @Test
    fun pageCannotDefineModulesForTheContentScript() {
        runContentScript("import('./content.js').then(ns => report(ns.who), e => report('error', e.message));")
        val req = posted.single { it.optString("ns") == ContentScriptBootstrap.MODULE_NAMESPACE }
        val url = "${moduleBase}content.js"
        val evil = JsModuleTransform.transformModule("export const who = 'page';")
        // Wrong token, and a module nobody asked for: both ignored.
        eval(ContentScriptBootstrap.buildModuleDefineJs("f".repeat(32), url, evil))
        eval(ContentScriptBootstrap.buildModuleDefineJs(token, "${moduleBase}other.js", evil))
        eval(ContentScriptBootstrap.buildModuleDefineJs(token, url, JsModuleTransform.transformModule("export const who = 'extension';")))
        // A second definition after the real one is ignored too.
        eval(ContentScriptBootstrap.buildModuleDefineJs(token, url, evil))
        deliver(req.getString("id"), "null")
        assertEquals("extension", reported.single())
    }

    // ---- the globals ----

    @Test
    fun pageCannotReplaceShadowOrRemoveTheEntryPoints() {
        for (name in listOf(ContentScriptBootstrap.RUN, ContentScriptBootstrap.DELIVER, ContentScriptBootstrap.DISPATCH)) {
            eval("var saved_$name = $name;")
            eval("window.$name = function () { leak('replaced'); };")
            eval("try { delete window.$name; } catch (e) {}")
            try {
                eval("Object.defineProperty(window, '$name', { value: function () {} });")
                fail("redefining $name should throw")
            } catch (e: PolyglotException) {
                assertTrue(e.message, e.message!!.contains("TypeError") || e.message!!.contains("Cannot redefine"))
            }
            try {
                eval("let $name = function () {};")
                fail("shadowing $name with let should be a SyntaxError")
            } catch (e: PolyglotException) {
                assertTrue(e.isSyntaxError || e.message!!.contains("SyntaxError"))
            }
            assertTrue(eval("$name === saved_$name").asBoolean())
            assertTrue(eval("Object.isFrozen($name)").asBoolean())
        }
        // The native channel is taken away from the page.
        assertEquals("undefined", eval("typeof window.${ContentScriptBootstrap.CHANNEL_NAME}").asString())
    }

    @Test
    fun bootstrapIgnoresASecondRun() {
        eval(ContentScriptBootstrap.JS) // must not throw
    }

    // ---- a hostile page ----

    @Test
    fun hostilePageSeesNeitherTokenNorDataNorApi() {
        eval(hostilePage)
        runContentScript(
            """
            chrome.storage.local.set({ secret: 'S3T-VALUE', nested: { list: ['L1', 'L2'] } });
            chrome.storage.local.get('secret').then(function (r) { report('then', r.secret); });
            chrome.storage.local.get('secret', function (r) { report('callback', r.secret); });
            (async function () { var r = await chrome.storage.local.get('secret'); report('await', r.secret); })();
            chrome.storage.local.get('secret').catch(function () {}).finally(function () {});
            // Feature detection and polyfill-style access must not reach the page.
            report('missing', typeof chrome.runtime.onConnect, typeof chrome.storage.session);
            void chrome.runtime.sendMessage.foo;
            var bound = chrome.runtime.sendMessage.bind(null);
            bound({ hello: 'MSG-BODY' });
            chrome.runtime.sendMessage.call(null, { hello: 'MSG-CALL' });
            chrome.runtime.onMessage.addListener(function (m, s, sendResponse) {
              report('message', m.ping);
              sendResponse({ pong: 'P0NG-REPLY' });
            });
            report('window.chrome', typeof window.chrome);
            // Control: the page's traps do fire on ordinary objects.
            void ({ control: 'CONTROL' }).foo;
            """.trimIndent(),
        )
        assertTrue("traps are live", leaked.any { it.startsWith("get foo") && it.contains("CONTROL") })
        leaked.removeAll { it.contains("CONTROL") }

        // set, get x4, sendMessage x2: all reached native with the real token.
        assertEquals(7, posted.size)
        assertTrue(posted.all { it.getString("t") == token })
        val set = posted.first { it.getString("m") == "set" }
        assertEquals("S3T-VALUE", JSONObject(set.getString("a")).getJSONObject("items").getString("secret"))
        assertEquals(
            listOf("MSG-BODY", "MSG-CALL"),
            posted.filter { it.getString("m") == "sendMessage" }
                .map { JSONObject(it.getString("a")).getJSONObject("message").getString("hello") },
        )

        for (p in posted) {
            deliver(p.getString("id"), if (p.getString("m") == "get") """{"secret":"S3T-VALUE"}""" else "null")
        }
        assertTrue(reported.contains("then | S3T-VALUE"))
        assertTrue(reported.contains("callback | S3T-VALUE"))
        assertTrue(reported.contains("await | S3T-VALUE"))
        assertTrue(reported.contains("missing | undefined | undefined"))
        // As in Chrome's isolated world, window.chrome is the API.
        assertTrue(reported.contains("window.chrome | object"))

        val reply = eval(ContentScriptBootstrap.buildDispatchJs(token, """{"ping":"PING-MSG"}""", "{}"))
        assertEquals("""{"pong":"P0NG-REPLY"}""", reply.asString())
        assertTrue(reported.contains("message | PING-MSG"))

        assertNothingLeaked("S3T-VALUE", "L1", "MSG-BODY", "MSG-CALL", "P0NG-REPLY", "PING-MSG")
        assertFalse("page used the API", posted.any { it.toString().contains("STOLEN") })
    }

    @Test
    fun contentScriptsGetChromesStorageAreas() {
        // LanguageTool's settings read storage.managed and use sync's quota
        // before its welcome page or checker does anything.
        runContentScript(
            """
            report('areas', typeof chrome.storage.local, typeof chrome.storage.sync,
              typeof chrome.storage.managed, typeof chrome.storage.session);
            report('quotas', chrome.storage.sync.QUOTA_BYTES_PER_ITEM, chrome.storage.sync.QUOTA_BYTES,
              chrome.storage.sync.MAX_ITEMS, chrome.storage.local.QUOTA_BYTES);
            chrome.storage.managed.get().then(function (r) { report('managed', JSON.stringify(r)); });
            """.trimIndent(),
        )
        assertTrue(reported.contains("areas | object | object | object | undefined"))
        assertTrue(reported.contains("quotas | 8192 | 102400 | 512 | 10485760"))
        val get = posted.single()
        assertEquals("managed", JSONObject(get.getString("a")).getString("area"))
        deliver(get.getString("id"), "{}")
        assertTrue(reported.contains("managed | {}"))
    }

    @Test
    fun storageOnChangedComesFromNativeWithTheToken() {
        runContentScript(
            """
            chrome.storage.onChanged.addListener(function (changes, area) {
              report(area, JSON.stringify(changes));
            });
            chrome.storage.sync.set({ k: 1 });
            """.trimIndent(),
        )
        // The write itself doesn't fire onChanged: native reports every
        // context's changes (this one's too), with old and new values.
        deliver(posted.single().getString("id"), "null")
        assertTrue(reported.isEmpty())
        // A page without the token can't fake one.
        eval(ContentScriptBootstrap.buildStorageChangedJs("f".repeat(32), "sync", """{"k":{"newValue":"forged"}}"""))
        assertTrue(reported.isEmpty())
        eval(ContentScriptBootstrap.buildStorageChangedJs(token, "sync", """{"k":{"oldValue":0,"newValue":1}}"""))
        assertEquals(listOf("""sync | {"k":{"oldValue":0,"newValue":1}}"""), reported)
    }

    @Test
    fun pageCannotForgeAnswersOrMessages() {
        runContentScript(
            """
            chrome.storage.local.get('k').then(function (r) { report('got', r.k); });
            chrome.runtime.onMessage.addListener(function (m) { report('message', m.x); });
            """.trimIndent(),
        )
        val id = posted.single().getString("id")
        // The page knows the request ID scheme but not the token.
        eval("${ContentScriptBootstrap.DELIVER}('ffffffffffffffffffffffffffffffff', '$id', '{\"k\":\"forged\"}', null);")
        eval("${ContentScriptBootstrap.DELIVER}(undefined, '$id', '{\"k\":\"forged\"}', null);")
        assertNull(eval("${ContentScriptBootstrap.DISPATCH}('nope', '{\"x\":\"forged\"}', '{}')").let { if (it.isNull) null else it })
        assertTrue(reported.isEmpty())

        deliver(id, """{"k":"real"}""")
        assertEquals(listOf("got | real"), reported)
        // Each answer is used once.
        deliver(id, """{"k":"again"}""")
        assertEquals(listOf("got | real"), reported)
    }

    @Test
    fun aPortOpenedByThePageCarriesItsOwnToken() {
        runContentScript("chrome.storage.local.get('k');")
        // The page can open a port, but only with a token it made up, which
        // native rejects; it never gets the real port.
        eval(
            """
            ${ContentScriptBootstrap.RUN}('page-made-up', '$ext', {}, {}, false, null, function (c) {
              c.storage.local.get('k');
            });
            """.trimIndent(),
        )
        assertEquals(listOf(token, "page-made-up"), posted.map { it.getString("t") })
    }

    @Test
    fun errorsReachCallbacksThroughLastError() {
        runContentScript(
            """
            chrome.storage.local.get('k', function (r) {
              report('cb', String(r), chrome.runtime.lastError && chrome.runtime.lastError.message);
            });
            chrome.storage.local.get('k').then(null, function (e) { report('rejected', e.message); });
            """.trimIndent(),
        )
        deliver(posted[0].getString("id"), null, "Quota exceeded")
        deliver(posted[1].getString("id"), null, "Nope")
        assertEquals(listOf("cb | undefined | Quota exceeded", "rejected | Nope"), reported)
    }

    @Test
    fun serializationUsesOwnDataOnly() {
        eval(
            """
            Object.prototype.inherited = 'INHERITED';
            Date.prototype.toJSON = function () { return 'PAGE-TOJSON'; };
            """.trimIndent(),
        )
        runContentScript(
            """
            var o = { a: 1, d: new Date(0), skip: undefined, f: function () {}, arr: [1, , 3] };
            o.toJSON = function () { return 'OBJ-TOJSON'; };
            chrome.storage.local.set(o);
            """.trimIndent(),
        )
        val items = JSONObject(posted.single().getString("a")).getJSONObject("items")
        assertEquals(1, items.getInt("a"))
        assertEquals("1970-01-01T00:00:00.000Z", items.getString("d"))
        assertFalse(items.has("inherited"))
        assertFalse(items.has("skip"))
        assertFalse(items.has("f"))
        assertFalse(items.has("toJSON"))
        assertEquals("[1,null,3]", items.getJSONArray("arr").toString())
    }

    @Test
    fun contentScriptsGetOnlyI18nRuntimeAndStorage() {
        // Like Chrome: no chrome.tabs (or anything else) in content scripts.
        runContentScript("report(Object.keys(chrome).join(','), typeof chrome.tabs);")
        assertEquals(listOf("i18n,runtime,storage | undefined"), reported)
    }

    private val i18nJson = """
        {"uiLanguage":"en-GB","messages":{
          "appname":"Grammar Checker",
          "greet":"Hello $1 and $2, $$5 costs $$$$ ($3)",
          "tag":"<b>$1</b>",
          "secretmsg":"MSG-TEXT-SECRET $1",
          "@@extension_id":"$ext"}}
    """.trimIndent()

    // "$$$$" gives "$$$": as in base::ReplaceStringPlaceholders, the first
    // "$" starts the escape and every "$" after it is copied.
    @Test
    fun i18nGetMessageMatchesChrome() {
        runContentScript(
            """
            var m = chrome.i18n.getMessage;
            report(m('appName'), m('APPNAME'), m('nope') === '' ? 'empty' : 'x');
            report(m('greet', ['A', 'B']));
            report(m('greet', 'only'));
            report(m('tag', 'x'), m('tag', 'x', { escapeLt: true }));
            report(String(m('greet', ['1','2','3','4','5','6','7','8','9','10'])));
            report(m('greet', [1, { toString: function () { return 'OBJ'; } }]));
            report(m('@@extension_id'));
            report(chrome.i18n.getUILanguage());
            chrome.i18n.getAcceptLanguages(function (l) { report('accept', l.join(',')); });
            chrome.i18n.detectLanguage('hello', function (r) { report('detect', r.isReliable, r.languages.length); });
            try { m(); } catch (e) { report('noargs', e instanceof TypeError); }
            """.trimIndent(),
            i18nJson = i18nJson,
        )
        assertEquals(
            listOf(
                "Grammar Checker | Grammar Checker | empty",
                "Hello A and B, \$5 costs \$\$\$ ()",
                "Hello only and , \$5 costs \$\$\$ ()",
                "<b>x</b> | &lt;b>x&lt;/b>",
                "undefined",
                "Hello 1 and OBJ, \$5 costs \$\$\$ ()",
                ext,
                "en-GB",
                "noargs | true",
                "accept | en-GB,en",
                "detect | false | 0",
            ),
            reported,
        )
    }

    @Test
    fun hostilePageSeesNoMessagesOrSubstitutions() {
        eval(hostilePage)
        eval(
            """
            (function () {
              var origLower = String.prototype.toLowerCase;
              String.prototype.toLowerCase = function () { leak('toLowerCase', String(this)); return origLower.call(this); };
              ['indexOf', 'replace', 'split', 'charAt', 'charCodeAt', 'slice', 'substring'].forEach(function (n) {
                var orig = String.prototype[n];
                String.prototype[n] = function () { leak('String.' + n, String(this)); return orig.apply(this, arguments); };
              });
              ['2', '3', 'messages', 'uiLanguage', 'escapeLt', 'list', 'length2'].forEach(function (n) {
                Object.defineProperty(Object.prototype, n, { __proto__: null, configurable: true,
                  get: function () { leak('get ' + n, this); return undefined; },
                  set: function (v) { leak('set ' + n, this, v); } });
              });
            })();
            """.trimIndent(),
        )
        runContentScript(
            """
            report(chrome.i18n.getMessage('secretMsg', ['SUB-SECRET']));
            report(chrome.i18n.getMessage('secretMsg', 'SUB-STRING', { escapeLt: true }));
            chrome.i18n.getAcceptLanguages().then(function (l) { report('accept', l.length); });
            void ({ control: 'CONTROL' }).foo;
            """.trimIndent(),
            i18nJson = i18nJson,
        )
        assertTrue("traps are live", leaked.any { it.contains("CONTROL") })
        leaked.removeAll { it.contains("CONTROL") }
        assertEquals("MSG-TEXT-SECRET SUB-SECRET", reported[0])
        assertEquals("MSG-TEXT-SECRET SUB-STRING", reported[1])
        assertTrue(reported.contains("accept | 2"))
        assertNothingLeaked("MSG-TEXT-SECRET", "SUB-SECRET", "SUB-STRING", "Grammar Checker")
    }

    @Test
    fun getUrlAndManifest() {
        runContentScript(
            """
            report(chrome.runtime.id, chrome.runtime.getURL('//img/a.png'), chrome.runtime.getManifest().name);
            """.trimIndent(),
        )
        assertEquals(listOf("$ext | chrome-extension://$ext/img/a.png | Test"), reported)
    }

    @Test
    fun scriptsOfOneExtensionShareAPort() {
        runContentScript("chrome.runtime.onMessage.addListener(function (m) { report('first', m.n); });")
        runContentScript("chrome.runtime.onMessage.addListener(function (m) { report('second', m.n); });")
        eval(ContentScriptBootstrap.buildDispatchJs(token, """{"n":1}""", "{}"))
        assertEquals(listOf("first | 1", "second | 1"), reported)
    }

    @Test
    fun contentScriptErrorsAreContained() {
        runContentScript("throw new Error('boom');")
        runContentScript("report('still running');")
        assertEquals(listOf("still running"), reported)
    }

    @Test
    fun trailingLineCommentInScriptBody() {
        runContentScript("report('ok'); // no newline at the end")
        assertEquals(listOf("ok"), reported)
    }
}
