package io.github.sarahrogue81.rogue_browser.extensions

import org.graalvm.polyglot.Context
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Test
import java.io.File

/**
 * The module transform: the tokenizer must not be fooled by strings,
 * comments, templates or regular expressions, and transformed modules must
 * behave like the originals when linked (checked by running them in GraalJS
 * with a minimal linker shaped like the bootstrap's).
 */
class JsModuleTransformTest {
    private lateinit var ctx: Context

    @Before
    fun setUp() {
        ctx = Context.newBuilder("js").option("engine.WarnInterpreterOnly", "false").build()
        ctx.eval(
            "js",
            """
            globalThis.__link = function (sources) {
              const cache = Object.create(null);
              async function load(url) {
                if (cache[url]) return cache[url];
                const m = sources[url];
                if (!m) throw new Error('no module ' + url);
                const ns = Object.create(null);
                cache[url] = ns;
                const deps = [];
                for (const d of m.deps) deps.push(await load(d));
                const exp = (name, get) => Object.defineProperty(ns, name, { get, enumerable: true });
                const star = (i) => { for (const k of Object.keys(deps[i])) if (k !== 'default' && !(k in ns)) exp(k, () => deps[i][k]); };
                const f = new Function('${JsModuleTransform.IMPORTER}', '${JsModuleTransform.META}',
                  '${JsModuleTransform.EXPORT}', '${JsModuleTransform.DEPS}', '${JsModuleTransform.STAR}',
                  '"use strict"; return (async function () {\n' + m.body + '\n})();');
                await f(load, { url: url }, exp, deps, star);
                return ns;
              }
              return load;
            };
            """.trimIndent(),
        )
    }

    @After
    fun tearDown() = ctx.close()

    /** Transforms [modules], runs [entry] and returns `JSON.stringify(expr)` over its namespace `ns`. */
    private fun run(modules: Map<String, String>, entry: String, expr: String): String {
        val sources = JSONObject()
        for ((url, src) in modules) {
            val m = JsModuleTransform.transformModule(src)
            sources.put(url, JSONObject().put("deps", m.dependencies).put("body", m.body))
        }
        ctx.eval(
            "js",
            """
            globalThis.__out = undefined; globalThis.__err = undefined;
            __link($sources)(${JSONObject.quote(entry)})
              .then(ns => { globalThis.__out = JSON.stringify($expr); }, e => { globalThis.__err = String(e && e.stack || e); });
            """.trimIndent(),
        )
        val err = ctx.eval("js", "globalThis.__err")
        if (!err.isNull) fail("module threw: ${err.asString()}")
        return ctx.eval("js", "globalThis.__out").asString()
    }

    @Test
    fun tokenizerSkipsStringsCommentsTemplatesAndRegexes() {
        val src = """
            const a = "import('x')"; // import('y')
            /* export const z = 1; import("w") */
            const b = `import(${'$'}{ 1 + "}" }) ${'$'}{ `nested ${'$'}{ "import(" }` }`;
            const c = /import\(["']x/g.test(a) ? 1 / 2 : [/export/];
            if (a) { x = 1 } /export const/.test(b);
        """.trimIndent()
        val tokens = JsModuleTransform.tokenize(src)
        val idents = tokens.filter { it.kind == JsModuleTransform.Kind.IDENT }.map { it.text }
        assertFalse("import" in idents)
        assertFalse("export" in idents)
        assertEquals(3, tokens.count { it.kind == JsModuleTransform.Kind.REGEX })
        assertEquals(0, tokens.last().depth)
    }

    @Test
    fun classicScriptsGetThePrivateImporter() {
        val src = """
            const u = chrome.runtime.getURL("/content.js");
            await import(u); obj.import(1); obj?.import(2);
            const s = "import(nope)"; const t = `${'$'}{ import ("./t.js") }`;
        """.trimIndent()
        val out = JsModuleTransform.rewriteClassicScript(src)
        assertEquals(2, Regex(Regex.escape(JsModuleTransform.IMPORTER)).findAll(out).count())
        assertTrue(out.contains("obj.import(1)") && out.contains("obj?.import(2)"))
        assertTrue(out.contains("\"import(nope)\""))
        try {
            JsModuleTransform.rewriteClassicScript("const m = import.meta.url;")
            fail("import.meta must be refused in a classic script")
        } catch (_: JsModuleTransform.SyntaxError) {
        }
        val unchanged = "var x = 1; // nothing to rewrite"
        assertEquals(unchanged, JsModuleTransform.rewriteClassicScript(unchanged))
    }

    @Test
    fun exportFormsBehaveLikeModules() {
        val lib = """
            export const a = 1, [b, , ...c] = [2, 0, 3, 4], { d, e: f = 5, g: { h } } = { d: 6, g: { h: 7 } };
            export let counter = 0;
            export function inc() { counter += 1; return counter; }
            export class K { static v() { return 'k'; } }
            export async function later() { return 'later'; }
            const hidden = 'h', other = 'o';
            export { hidden as revealed, other };
            export default function () { return 'anon-default'; }
        """.trimIndent()
        val out = run(
            mapOf("lib" to lib),
            "lib",
            "{a: ns.a, b: ns.b, c: ns.c, d: ns.d, f: ns.f, h: ns.h, inc: ns.inc(), counter: ns.counter, " +
                "K: ns.K.v(), revealed: ns.revealed, other: ns.other, def: ns.default(), keys: Object.keys(ns).sort()}",
        )
        val o = JSONObject(out)
        assertEquals(1, o.getInt("a")); assertEquals(2, o.getInt("b"))
        assertEquals("[3,4]", o.getJSONArray("c").toString())
        assertEquals(6, o.getInt("d")); assertEquals(5, o.getInt("f")); assertEquals(7, o.getInt("h"))
        assertEquals(1, o.getInt("inc"))
        // Exports are live: the getter sees the incremented counter.
        assertEquals(1, o.getInt("counter"))
        assertEquals("k", o.getString("K")); assertEquals("h", o.getString("revealed"))
        assertEquals("anon-default", o.getString("def"))
        assertFalse(o.getJSONArray("keys").toString().contains("hidden"))
    }

    @Test
    fun importFormsReExportsAndDynamicImport() {
        val modules = mapOf(
            "a" to "export const x = 'ax'; export const y = 'ay'; export default 'adef';",
            "b" to "export * from 'a'; export * as all from 'a'; export { y as why, default as aDefault } from 'a';",
            "side" to "globalThis.sideRan = (globalThis.sideRan || 0) + 1;",
            "main" to """
                import "side";
                import aDef, { x as ex, "y" as wy } from 'a';
                import * as B from "b";
                export const viaNamed = ex + wy, viaDefault = aDef, viaStar = B.x, viaAll = B.all.y;
                export const viaAlias = B.why + B.aDefault;
                export const meta = import.meta.url;
                export const dyn = await import('a').then(m => m.x);
                export default class { }
            """.trimIndent(),
        )
        val o = JSONObject(
            run(modules, "main", "{named: ns.viaNamed, def: ns.viaDefault, star: ns.viaStar, all: ns.viaAll, " +
                "alias: ns.viaAlias, meta: ns.meta, dyn: ns.dyn, cls: typeof ns.default, side: globalThis.sideRan}"),
        )
        assertEquals("axay", o.getString("named")); assertEquals("adef", o.getString("def"))
        assertEquals("ax", o.getString("star")); assertEquals("ay", o.getString("all"))
        assertEquals("ayadef", o.getString("alias")); assertEquals("main", o.getString("meta"))
        assertEquals("ax", o.getString("dyn")); assertEquals("function", o.getString("cls"))
        assertEquals(1, o.getInt("side"))
    }

    @Test
    fun webpackEsmChunkShape() {
        // The shape of LanguageTool's chunks/*.js and its loader in content.js.
        val chunk = "\"use strict\";export const __webpack_esm_id__=116;export const __webpack_esm_ids__=[116];" +
            "export const __webpack_esm_modules__={116:(A,B,D)=>{B.v=\"data:image/png;base64,AAAA\"}};"
        val entry = "(()=>{var s={};var o=import(\"./\"+\"chunk\").then(t=>{globalThis.chunkIds=t.__webpack_esm_ids__})})();" +
            "export const done = 1;"
        val o = JSONObject(run(mapOf("./chunk" to chunk, "entry" to entry), "entry", "{done: ns.done}"))
        assertEquals(1, o.getInt("done"))
        assertEquals("[116]", ctx.eval("js", "JSON.stringify(globalThis.chunkIds)").asString())
    }

    @Test
    fun importAttributesAndBrokenSourceAreRefused() {
        for (src in listOf(
            "import data from './d.json' with { type: 'json' };",
            "const s = 'unterminated;",
            "export { a as };",
        )) {
            try {
                JsModuleTransform.transformModule(src)
                fail("should refuse: $src")
            } catch (_: JsModuleTransform.SyntaxError) {
            } catch (_: Exception) {
            }
        }
    }

    /**
     * LanguageTool's real files, when ROGUE_LT_PKG names an unpacked copy:
     * every .js file tokenizes with balanced brackets, its loader gets the
     * private importer, and content.js and the chunks transform.
     */
    @Test
    fun languageToolPackageTransforms() {
        val dir = System.getenv("ROGUE_LT_PKG")?.let { File(it) }
        assumeTrue(dir != null && dir.isDirectory)
        val files = dir!!.walkTopDown().filter { it.isFile && it.name.endsWith(".js") }.toList()
        assertTrue(files.size > 5)
        // tokenize() throws on unbalanced brackets or unterminated literals.
        for (f in files) JsModuleTransform.tokenize(f.readText())
        val loader = JsModuleTransform.rewriteClassicScript(File(dir, "extension-loader.js").readText())
        assertTrue(loader.contains("${JsModuleTransform.IMPORTER}("))
        val content = JsModuleTransform.transformModule(File(dir, "content.js").readText())
        assertTrue(content.body.contains("${JsModuleTransform.IMPORTER}(\"./\""))
        for (chunk in File(dir, "chunks").listFiles()!!.filter { it.name.endsWith(".js") }) {
            val m = JsModuleTransform.transformModule(chunk.readText())
            assertTrue(m.body.contains("${JsModuleTransform.EXPORT}(\"__webpack_esm_modules__\""))
        }
    }
}
