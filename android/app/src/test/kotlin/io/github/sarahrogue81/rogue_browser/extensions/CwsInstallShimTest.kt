package io.github.sarahrogue81.rogue_browser.extensions

import org.graalvm.polyglot.Context
import org.graalvm.polyglot.proxy.ProxyExecutable
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/**
 * Runs the Chrome Web Store shim in a JavaScript engine and drives it the
 * way the store's own install code does (the calls below are taken from the
 * store's "Add to Chrome" module), with the test playing the app's side of
 * the channel.
 */
class CwsInstallShimTest {
    private val id = "abcdefghijklmnopabcdefghijklmnop"
    private lateinit var ctx: Context

    /** Calls the shim sent to the app. */
    private val posted = mutableListOf<JSONObject>()

    /** What the store's callbacks saw. */
    private val seen = mutableListOf<String>()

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
        b.putMember("see", ProxyExecutable { args ->
            seen.add(args.joinToString(" | ") { if (it.isString) it.asString() else it.toString() })
            null
        })
        eval(
            """
            globalThis.window = globalThis;
            window.${CwsInstallShim.CHANNEL_NAME} = { postMessage: function (m) { hostPost(m); } };
            """,
        )
        eval(CwsInstallShim.buildJs("147.0.7727.55"))
        // The store's helpers, as written in its install module.
        eval(
            """
            var lastErr = function () {
              return window.chrome && (chrome.extension && chrome.extension.lastError && chrome.extension.lastError.message ||
                chrome.runtime && chrome.runtime.lastError && chrome.runtime.lastError.message) || void 0;
            };
            var canInstall = function () {
              return !!(window.chrome && window.chrome.management && window.chrome.webstorePrivate &&
                window.chrome.webstorePrivate.beginInstallWithManifest3);
            };
            """,
        )
    }

    @After
    fun tearDown() {
        ctx.close()
    }

    private fun eval(js: String) = ctx.eval("js", js.trimIndent())

    /** Answers the shim's most recent call as the app would. */
    private fun reply(result: String? = null, error: String? = null) {
        val call = posted.last()
        val msg = JSONObject().put("id", call.getString("id"))
        if (error != null) msg.put("error", error) else msg.put("result", if (result == null) JSONObject.NULL else JSONObject("""{"v":$result}""").get("v"))
        eval("window.${CwsInstallShim.CHANNEL_NAME}.onmessage({ data: ${JSONObject.quote(msg.toString())} });")
    }

    @Test
    fun storeSeesAnInstallCapableChrome() {
        eval("see(String(canInstall()));")
        eval("chrome.webstorePrivate.getFullChromeVersion(function (v) { see(v.version_number); });")
        assertEquals(listOf("true", "147.0.7727.55"), seen)
    }

    @Test
    fun addToChromeFlow() {
        eval(
            """
            chrome.webstorePrivate.beginInstallWithManifest3(
              { id: '$id', manifest: '{"manifest_version":3}', localizedName: 'Helper', esbAllowlist: true },
              function (c) {
                see('begin', c);
                if (c === '' || c === 'success') {
                  chrome.webstorePrivate.completeInstall('$id', function () { see('complete', String(lastErr())); });
                }
              });
            chrome.management.onInstalled.addListener(function (info) { see('installed', info.id); });
            """,
        )
        val begin = posted.single()
        assertEquals("beginInstall", begin.getString("m"))
        assertEquals(id, begin.getJSONObject("a").getString("id"))
        assertEquals("""{"manifest_version":3}""", begin.getJSONObject("a").getString("manifest"))
        assertEquals("Helper", begin.getJSONObject("a").getString("localizedName"))

        reply("\"\"")
        assertEquals("completeInstall", posted.last().getString("m"))
        reply("""{"id":"$id","name":"Helper","enabled":true}""")
        assertEquals(listOf("begin | ", "complete | undefined", "installed | $id"), seen)
    }

    @Test
    fun failuresSurfaceAsLastErrorOnlyDuringTheCallback() {
        eval(
            """
            chrome.webstorePrivate.completeInstall('$id', function () { see('during', String(lastErr())); });
            """,
        )
        reply(error = "Manifest file is invalid")
        eval("see('after', String(lastErr()));")
        assertEquals(listOf("during | Manifest file is invalid", "after | undefined"), seen)
    }

    @Test
    fun statusInstalledListAndRemove() {
        eval("chrome.webstorePrivate.getExtensionStatus('$id', '{}', function (s) { see('status', s); });")
        assertEquals("getExtensionStatus", posted.last().getString("m"))
        reply("\"enabled\"")

        eval("chrome.management.getAll(function (all) { see('all', all.length, all[0].id); });")
        reply("""[{"id":"$id"}]""")

        eval(
            """
            chrome.management.onUninstalled.addListener(function (x) { see('uninstalled', x); });
            chrome.management.uninstall('$id', { showConfirmDialog: true }, function () { see('removed', String(lastErr())); });
            """,
        )
        assertEquals("uninstall", posted.last().getString("m"))
        reply()
        assertEquals(
            listOf("status | enabled", "all | 1 | $id", "removed | undefined", "uninstalled | $id"),
            seen,
        )
    }

    @Test
    fun incognitoAndUnknownReplies() {
        eval("chrome.webstorePrivate.isInIncognitoMode(function (b) { see('incognito', String(b)); });")
        reply("false")
        // A reply for a call that was never made is ignored.
        eval("window.${CwsInstallShim.CHANNEL_NAME}.onmessage({ data: '{\"id\":\"w999\",\"result\":true}' });")
        eval("window.${CwsInstallShim.CHANNEL_NAME}.onmessage({ data: 'not json' });")
        assertEquals(listOf("incognito | false"), seen)
    }

    @Test
    fun doesNothingWithoutTheNativeChannel() {
        val bare = Context.newBuilder("js").option("engine.WarnInterpreterOnly", "false").build()
        bare.use {
            it.eval("js", "globalThis.window = globalThis;")
            it.eval("js", CwsInstallShim.buildJs("1.0"))
            assertTrue(it.eval("js", "typeof window.chrome === 'undefined'").asBoolean())
        }
    }
}
