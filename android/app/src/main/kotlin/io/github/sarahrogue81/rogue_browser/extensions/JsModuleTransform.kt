package io.github.sarahrogue81.rogue_browser.extensions

/**
 * Source rewriting for content scripts and the extension modules they import.
 *
 * Android WebView runs content scripts in the page's world, where a real
 * `import()` would fetch `chrome-extension://` code through the page: under
 * the page's Content Security Policy (which Chrome exempts extension
 * resources from) and into the page's own module map, where the extension's
 * modules would see the page's `chrome` instead of the extension API. So
 * Rogue loads those modules itself: native code reads the file, this class
 * turns it into a plain function, and [ContentScriptBootstrap] links and runs
 * it with the content script's private globals.
 *
 * A small tokenizer (strings, template literals, comments, regular
 * expressions, bracket depth) finds:
 *  - `import(` (dynamic import), rewritten to a call of the private importer;
 *  - `import.meta`, rewritten to the module's own meta object;
 *  - top-level `import` / `export` statements, turned into bindings taken
 *    from the dependencies' namespaces and getters on the module's exports.
 *
 * Limits: imported names are bound when the importing module starts (a
 * value a dependency reassigns later isn't seen, which only matters for
 * `let` exports and cycles); import attributes (`with { type: "json" }`)
 * are refused.
 */
internal object JsModuleTransform {
    /** Names of the hidden parameters the generated code uses. */
    const val IMPORTER = "\$\$rogueImport"
    const val META = "\$\$rogueMeta"
    const val EXPORT = "\$\$rogueExport"
    const val DEPS = "\$\$rogueDeps"
    const val STAR = "\$\$rogueStar"
    private const val DEFAULT_LOCAL = "\$\$rogueDefault"

    class SyntaxError(message: String) : Exception(message)

    /** A module turned into a function body, plus its static dependencies. */
    data class Module(val dependencies: List<String>, val body: String)

    enum class Kind { IDENT, STRING, TEMPLATE, NUMBER, PUNCT, REGEX }

    data class Token(
        val kind: Kind,
        val text: String,
        val start: Int,
        val end: Int,
        /** Bracket depth (`(`, `[`, `{`) before this token. */
        val depth: Int,
        /** A line break comes between the previous token and this one. */
        val newlineBefore: Boolean,
    )

    private val regexAfterKeywords = setOf(
        "return", "typeof", "instanceof", "in", "of", "new", "delete", "void",
        "throw", "case", "do", "else", "yield", "await",
    )

    /** Splits [src] into tokens; comments and whitespace are dropped. */
    fun tokenize(src: String): List<Token> {
        val out = ArrayList<Token>()
        var i = 0
        var depth = 0
        var newline = false
        // For each open template substitution, the depth at which it opened.
        val templateStack = ArrayList<Int>()
        val n = src.length

        fun prevAllowsRegex(): Boolean {
            val p = out.lastOrNull() ?: return true
            return when (p.kind) {
                Kind.IDENT -> p.text in regexAfterKeywords
                Kind.NUMBER, Kind.STRING, Kind.TEMPLATE, Kind.REGEX -> false
                Kind.PUNCT -> p.text != ")" && p.text != "]"
            }
        }

        // Reads a template from [from] (just after ` or }) to its end or to
        // the next "${"; returns the index after it and whether it opened a
        // substitution.
        fun readTemplatePart(from: Int): Pair<Int, Boolean> {
            var j = from
            while (j < n) {
                val c = src[j]
                if (c == '\\') { j += 2; continue }
                if (c == '`') return Pair(j + 1, false)
                if (c == '$' && j + 1 < n && src[j + 1] == '{') return Pair(j + 2, true)
                j++
            }
            throw SyntaxError("Unterminated template literal")
        }

        while (i < n) {
            val c = src[i]
            if (c == '\n' || c == '\r' || c == ' ' || c == ' ') { newline = true; i++; continue }
            if (c == ' ' || c == '\t' || c == '\u000B' || c == '\u000C' || c == ' ' || c == '﻿' ||
                Character.isSpaceChar(c)
            ) { i++; continue }
            if (c == '/' && i + 1 < n && src[i + 1] == '/') {
                while (i < n && src[i] != '\n' && src[i] != '\r') i++
                continue
            }
            if (c == '/' && i + 1 < n && src[i + 1] == '*') {
                val close = src.indexOf("*/", i + 2)
                if (close < 0) throw SyntaxError("Unterminated comment")
                if (src.substring(i, close).any { it == '\n' || it == '\r' }) newline = true
                i = close + 2
                continue
            }
            val start = i
            fun add(kind: Kind, end: Int) {
                out.add(Token(kind, src.substring(start, end), start, end, depth, newline))
                newline = false
                i = end
            }
            when {
                c == '"' || c == '\'' -> {
                    var j = i + 1
                    while (j < n && src[j] != c) {
                        if (src[j] == '\\') j++
                        else if (src[j] == '\n') throw SyntaxError("Unterminated string")
                        j++
                    }
                    if (j >= n) throw SyntaxError("Unterminated string")
                    add(Kind.STRING, j + 1)
                }
                c == '`' -> {
                    val (end, opened) = readTemplatePart(i + 1)
                    add(Kind.TEMPLATE, end)
                    if (opened) { templateStack.add(depth); depth++ }
                }
                c == '}' && templateStack.isNotEmpty() && templateStack.last() == depth - 1 -> {
                    depth--
                    templateStack.removeAt(templateStack.size - 1)
                    val (end, opened) = readTemplatePart(i + 1)
                    add(Kind.TEMPLATE, end)
                    if (opened) { templateStack.add(depth); depth++ }
                }
                c == '/' && prevAllowsRegex() -> {
                    var j = i + 1
                    var inClass = false
                    while (true) {
                        if (j >= n || src[j] == '\n') throw SyntaxError("Unterminated regular expression")
                        val d = src[j]
                        if (d == '\\') { j += 2; continue }
                        if (d == '[') inClass = true
                        else if (d == ']') inClass = false
                        else if (d == '/' && !inClass) break
                        j++
                    }
                    j++
                    while (j < n && isIdentPart(src[j])) j++
                    add(Kind.REGEX, j)
                }
                isIdentStart(c) -> {
                    var j = i
                    while (j < n && (isIdentPart(src[j]) || (src[j] == '\\' && j + 1 < n && src[j + 1] == 'u'))) {
                        j += if (src[j] == '\\') 2 else 1
                    }
                    add(Kind.IDENT, j)
                }
                c.isDigit() || (c == '.' && i + 1 < n && src[i + 1].isDigit()) -> {
                    var j = i + 1
                    while (j < n && (isIdentPart(src[j]) || src[j] == '.' ||
                            ((src[j] == '+' || src[j] == '-') && (src[j - 1] == 'e' || src[j - 1] == 'E') &&
                                !src.startsWith("0x", start, ignoreCase = true)))
                    ) j++
                    add(Kind.NUMBER, j)
                }
                else -> {
                    val p = punctuatorAt(src, i)
                    when (p) {
                        "(", "[", "{" -> { add(Kind.PUNCT, i + 1); depth++ }
                        ")", "]", "}" -> {
                            depth--
                            if (depth < 0) throw SyntaxError("Unbalanced '$p'")
                            add(Kind.PUNCT, i + 1)
                        }
                        else -> add(Kind.PUNCT, i + p.length)
                    }
                }
            }
        }
        if (templateStack.isNotEmpty()) throw SyntaxError("Unterminated template literal")
        return out
    }

    private val punctuators = listOf(
        ">>>=", "...", "===", "!==", "**=", "<<=", ">>=", ">>>", "&&=", "||=", "??=",
        "=>", "==", "!=", "<=", ">=", "&&", "||", "??", "?.", "++", "--", "+=", "-=", "*=",
        "/=", "%=", "&=", "|=", "^=", "<<", ">>", "**",
    )

    private fun punctuatorAt(src: String, i: Int): String {
        for (p in punctuators) {
            if (src.startsWith(p, i)) {
                // "?." followed by a digit is a conditional, not optional chaining.
                if (p == "?." && i + 2 < src.length && src[i + 2].isDigit()) continue
                return p
            }
        }
        return src[i].toString()
    }

    private fun isIdentStart(c: Char) = c == '$' || c == '_' || c == '\\' || Character.isLetter(c) ||
        (c.code > 127 && Character.isUnicodeIdentifierStart(c))

    private fun isIdentPart(c: Char) = c == '$' || c == '_' || Character.isLetterOrDigit(c) ||
        c == '‌' || c == '‍' || (c.code > 127 && Character.isUnicodeIdentifierPart(c))

    private data class Edit(val start: Int, val end: Int, val text: String)

    private fun apply(src: String, edits: List<Edit>): String {
        val sb = StringBuilder(src.length + 256)
        var pos = 0
        for (e in edits.sortedBy { it.start }) {
            sb.append(src, pos, e.start).append(e.text)
            pos = e.end
        }
        return sb.append(src, pos, src.length).toString()
    }

    /** Whether tokens[i] is the keyword `import` used as `import(` or `import.meta`. */
    private fun isMemberName(tokens: List<Token>, i: Int): Boolean {
        val p = tokens.getOrNull(i - 1) ?: return false
        return p.kind == Kind.PUNCT && (p.text == "." || p.text == "?.")
    }

    private fun dynamicImportEdits(tokens: List<Token>, allowMeta: Boolean): List<Edit> {
        val edits = ArrayList<Edit>()
        for (i in tokens.indices) {
            val t = tokens[i]
            if (t.kind != Kind.IDENT || t.text != "import" || isMemberName(tokens, i)) continue
            val next = tokens.getOrNull(i + 1) ?: continue
            if (next.kind == Kind.PUNCT && next.text == "(") {
                edits.add(Edit(t.start, t.end, IMPORTER))
            } else if (next.kind == Kind.PUNCT && next.text == ".") {
                val meta = tokens.getOrNull(i + 2)
                if (meta?.text == "meta") {
                    if (!allowMeta) throw SyntaxError("Cannot use 'import.meta' outside a module")
                    edits.add(Edit(t.start, meta.end, META))
                }
            }
        }
        return edits
    }

    /** A classic content script with its `import(...)` calls sent to the private importer. */
    fun rewriteClassicScript(src: String): String {
        val tokens = tokenize(src)
        val edits = dynamicImportEdits(tokens, allowMeta = false)
        return if (edits.isEmpty()) src else apply(src, edits)
    }

    /** Whether tokens[i] begins a statement at the top level. */
    private fun atStatementStart(tokens: List<Token>, i: Int): Boolean {
        val t = tokens[i]
        if (t.depth != 0) return false
        val p = tokens.getOrNull(i - 1) ?: return true
        return (p.kind == Kind.PUNCT && (p.text == ";" || p.text == "}")) || t.newlineBefore
    }

    private fun unquote(tok: Token): String {
        if (tok.kind != Kind.STRING) throw SyntaxError("Expected a module specifier string")
        val raw = tok.text.substring(1, tok.text.length - 1)
        if (!raw.contains('\\')) return raw
        val sb = StringBuilder()
        var i = 0
        while (i < raw.length) {
            val c = raw[i]
            if (c == '\\' && i + 1 < raw.length) {
                val d = raw[i + 1]
                when (d) {
                    'u' -> {
                        if (i + 2 < raw.length && raw[i + 2] == '{') {
                            val close = raw.indexOf('}', i + 3)
                            sb.appendCodePoint(raw.substring(i + 3, close).toInt(16)); i = close + 1
                        } else {
                            sb.append(raw.substring(i + 2, i + 6).toInt(16).toChar()); i += 6
                        }
                        continue
                    }
                    'x' -> { sb.append(raw.substring(i + 2, i + 4).toInt(16).toChar()); i += 4; continue }
                    'n' -> sb.append('\n')
                    't' -> sb.append('\t')
                    'r' -> sb.append('\r')
                    '0' -> sb.append('\u0000')
                    else -> sb.append(d)
                }
                i += 2
                continue
            }
            sb.append(c)
            i++
        }
        return sb.toString()
    }

    private fun jsString(s: String) = org.json.JSONObject.quote(s)

    /** Turns an ES module's source into a function body; see the class comment. */
    fun transformModule(src: String): Module {
        val tokens = tokenize(src)
        val edits = ArrayList<Edit>(dynamicImportEdits(tokens, allowMeta = true))
        val deps = ArrayList<String>()
        val prologue = StringBuilder()
        val exportGetters = StringBuilder()

        fun depIndex(spec: String): Int {
            val at = deps.indexOf(spec)
            if (at >= 0) return at
            deps.add(spec)
            return deps.size - 1
        }
        fun exportLocal(exported: String, local: String) {
            exportGetters.append("$EXPORT(${jsString(exported)}, function () { return $local; });\n")
        }
        fun tok(i: Int): Token = tokens.getOrNull(i) ?: throw SyntaxError("Unexpected end of module")
        fun expectPunct(i: Int, p: String) {
            if (tok(i).kind != Kind.PUNCT || tok(i).text != p) {
                throw SyntaxError("Expected '$p' but found '${tok(i).text}'")
            }
        }
        // Statement end: an optional ';' after token [last]; returns the end offset.
        fun statementEnd(last: Int): Pair<Int, Int> {
            val next = tokens.getOrNull(last + 1)
            return if (next != null && next.kind == Kind.PUNCT && next.text == ";") {
                Pair(last + 1, next.end)
            } else {
                Pair(last, tokens[last].end)
            }
        }
        fun refuseAttributes(i: Int) {
            val t = tokens.getOrNull(i)
            if (t != null && t.kind == Kind.IDENT && (t.text == "with" || t.text == "assert") &&
                !t.newlineBefore
            ) throw SyntaxError("Import attributes are not supported")
        }
        // A `{ a, b as c, "d" as e }` list from tokens[i] (the '{');
        // returns pairs (imported/local name, alias) and the index of '}'.
        fun namedList(i: Int): Pair<List<Pair<String, String>>, Int> {
            expectPunct(i, "{")
            val out = ArrayList<Pair<String, String>>()
            var j = i + 1
            while (!(tok(j).kind == Kind.PUNCT && tok(j).text == "}")) {
                val nameTok = tok(j)
                val name = if (nameTok.kind == Kind.STRING) unquote(nameTok) else nameTok.text
                var alias = name
                j++
                if (tok(j).kind == Kind.IDENT && tok(j).text == "as") {
                    val a = tok(j + 1)
                    alias = if (a.kind == Kind.STRING) unquote(a) else a.text
                    j += 2
                }
                out.add(Pair(name, alias))
                if (tok(j).kind == Kind.PUNCT && tok(j).text == ",") j++
            }
            return Pair(out, j)
        }
        // Binding names in a declaration from tokens[i] up to the end of the
        // statement; returns the names and the index of the last token.
        fun declarationNames(i: Int): Pair<List<String>, Int> {
            val names = ArrayList<String>()
            var j = i
            val baseDepth = tok(i).depth
            fun skipToCommaOrEnd(): Boolean {
                // Skips an initializer; true if a ',' follows at the base depth.
                while (j < tokens.size) {
                    val t = tokens[j]
                    if (t.depth == baseDepth && t.kind == Kind.PUNCT && t.text == ",") { j++; return true }
                    if (t.depth == baseDepth && t.kind == Kind.PUNCT && t.text == ";") return false
                    if (t.depth == baseDepth && t.newlineBefore && j > i &&
                        t.kind == Kind.IDENT && (t.text == "export" || t.text == "import")
                    ) return false
                    j++
                }
                return false
            }
            fun pattern() {
                val t = tok(j)
                if (t.kind == Kind.IDENT) { names.add(t.text); j++; return }
                if (t.kind == Kind.PUNCT && (t.text == "{" || t.text == "[")) {
                    val isObject = t.text == "{"
                    val close = if (isObject) "}" else "]"
                    val inner = t.depth + 1
                    j++
                    while (!(tok(j).depth == inner - 1 && tok(j).text == close)) {
                        val e = tok(j)
                        if (e.kind == Kind.PUNCT && e.text == ",") { j++; continue }
                        if (e.kind == Kind.PUNCT && e.text == "...") { j++; pattern(); continue }
                        if (isObject) {
                            // key, key: pattern, [computed]: pattern, key = default
                            val keyTok = e
                            if (keyTok.kind == Kind.PUNCT && keyTok.text == "[") {
                                while (!(tok(j).depth == inner && tok(j).text == "]")) j++
                                j++
                            } else {
                                j++
                            }
                            if (tok(j).kind == Kind.PUNCT && tok(j).text == ":") {
                                j++
                                pattern()
                            } else if (keyTok.kind == Kind.IDENT) {
                                names.add(keyTok.text)
                            }
                        } else {
                            pattern()
                        }
                        if (tok(j).kind == Kind.PUNCT && tok(j).text == "=") {
                            j++
                            while (!(tok(j).depth == inner && tok(j).text == ",") &&
                                !(tok(j).depth == inner - 1 && tok(j).text == close)
                            ) j++
                        }
                    }
                    j++
                    return
                }
                throw SyntaxError("Unexpected '${t.text}' in an export declaration")
            }
            while (true) {
                pattern()
                if (!skipToCommaOrEnd()) break
            }
            return Pair(names, (if (j < tokens.size && tokens[j].text == ";") j else j - 1).coerceAtMost(tokens.size - 1))
        }
        // Index of the token closing the body of a function or class
        // declaration that starts at tokens[i].
        fun declarationBodyEnd(i: Int): Int {
            var j = i
            while (!(tok(j).kind == Kind.PUNCT && tok(j).text == "{" && tok(j).depth == 0 &&
                    (tokens[j - 1].text == ")" || tokens[j - 1].kind == Kind.IDENT ||
                        tokens[j - 1].text == "]" || tokens[j - 1].text == "}"))
            ) j++
            // Classes: `class A extends B {`; functions: `function f(...) {`.
            j++
            // A closing bracket carries the depth outside it.
            while (!(tok(j).depth == 0 && tok(j).kind == Kind.PUNCT && tok(j).text == "}")) j++
            return j
        }

        var i = 0
        while (i < tokens.size) {
            val t = tokens[i]
            if (t.kind != Kind.IDENT || !atStatementStart(tokens, i) || isMemberName(tokens, i)) { i++; continue }
            if (t.text == "import") {
                val next = tok(i + 1)
                if (next.kind == Kind.PUNCT && (next.text == "(" || next.text == ".")) { i++; continue }
                var j = i + 1
                val bindings = StringBuilder()
                if (next.kind == Kind.STRING) {
                    // `import "x";`: evaluated for its effects only.
                    depIndex(unquote(next))
                    refuseAttributes(j + 1)
                    val (last, end) = statementEnd(j)
                    edits.add(Edit(t.start, end, ""))
                    i = last + 1
                    continue
                }
                var defaultName: String? = null
                var namespaceName: String? = null
                var named: List<Pair<String, String>> = emptyList()
                if (tok(j).kind == Kind.IDENT && tok(j).text != "from") {
                    defaultName = tok(j).text
                    j++
                    if (tok(j).text == ",") j++
                }
                if (tok(j).kind == Kind.PUNCT && tok(j).text == "*") {
                    if (tok(j + 1).text != "as") throw SyntaxError("Expected 'as' after 'import *'")
                    namespaceName = tok(j + 2).text
                    j += 3
                } else if (tok(j).kind == Kind.PUNCT && tok(j).text == "{") {
                    val (list, close) = namedList(j)
                    named = list
                    j = close + 1
                }
                if (tok(j).text != "from") throw SyntaxError("Expected 'from' in import statement")
                val idx = depIndex(unquote(tok(j + 1)))
                refuseAttributes(j + 2)
                val ns = "$DEPS[$idx]"
                if (defaultName != null) bindings.append("const $defaultName = $ns.default;\n")
                if (namespaceName != null) bindings.append("const $namespaceName = $ns;\n")
                for ((name, alias) in named) bindings.append("const $alias = $ns[${jsString(name)}];\n")
                prologue.append(bindings)
                val (last, end) = statementEnd(j + 1)
                edits.add(Edit(t.start, end, ""))
                i = last + 1
                continue
            }
            if (t.text == "export") {
                val next = tok(i + 1)
                when {
                    next.kind == Kind.PUNCT && next.text == "*" -> {
                        var j = i + 2
                        var alias: String? = null
                        if (tok(j).text == "as") {
                            alias = if (tok(j + 1).kind == Kind.STRING) unquote(tok(j + 1)) else tok(j + 1).text
                            j += 2
                        }
                        if (tok(j).text != "from") throw SyntaxError("Expected 'from' after 'export *'")
                        val idx = depIndex(unquote(tok(j + 1)))
                        refuseAttributes(j + 2)
                        if (alias != null) {
                            exportGetters.append("$EXPORT(${jsString(alias)}, function () { return $DEPS[$idx]; });\n")
                        } else {
                            exportGetters.append("$STAR($idx);\n")
                        }
                        val (last, end) = statementEnd(j + 1)
                        edits.add(Edit(t.start, end, ""))
                        i = last + 1
                    }
                    next.kind == Kind.PUNCT && next.text == "{" -> {
                        val (list, close) = namedList(i + 1)
                        val from = tokens.getOrNull(close + 1)
                        if (from != null && from.kind == Kind.IDENT && from.text == "from") {
                            val idx = depIndex(unquote(tok(close + 2)))
                            refuseAttributes(close + 3)
                            for ((name, alias) in list) {
                                exportGetters.append(
                                    "$EXPORT(${jsString(alias)}, function () { return $DEPS[$idx][${jsString(name)}]; });\n",
                                )
                            }
                            val (last, end) = statementEnd(close + 2)
                            edits.add(Edit(t.start, end, ""))
                            i = last + 1
                        } else {
                            for ((local, alias) in list) exportLocal(alias, local)
                            val (last, end) = statementEnd(close)
                            edits.add(Edit(t.start, end, ""))
                            i = last + 1
                        }
                    }
                    next.kind == Kind.IDENT && next.text == "default" -> {
                        val d = tok(i + 2)
                        val isAsyncFn = d.text == "async" && tokens.getOrNull(i + 3)?.text == "function" &&
                            tokens.getOrNull(i + 3)?.newlineBefore == false
                        val declStart = if (isAsyncFn) i + 3 else i + 2
                        val isDecl = d.kind == Kind.IDENT && (d.text == "function" || d.text == "class" || isAsyncFn)
                        if (isDecl) {
                            var k = declStart + 1
                            if (tok(k).text == "*") k++
                            val nameTok = tok(k)
                            val named = nameTok.kind == Kind.IDENT && nameTok.text != "extends"
                            if (named) {
                                // `export default function f() {}`: a hoisted declaration.
                                edits.add(Edit(t.start, d.start, ""))
                                exportLocal("default", nameTok.text)
                                i = k + 1
                            } else {
                                // Anonymous: name it, keeping it a declaration.
                                val kw = tok(declStart)
                                val insertAt = if (tok(declStart + 1).text == "*") tok(declStart + 1).end else kw.end
                                edits.add(Edit(t.start, d.start, ""))
                                edits.add(Edit(insertAt, insertAt, " $DEFAULT_LOCAL"))
                                exportLocal("default", DEFAULT_LOCAL)
                                i = declarationBodyEnd(declStart) + 1
                            }
                        } else {
                            // `export default <expression>;`
                            edits.add(Edit(t.start, d.start, "const $DEFAULT_LOCAL = "))
                            exportLocal("default", DEFAULT_LOCAL)
                            i += 2
                        }
                    }
                    next.kind == Kind.IDENT && (next.text == "const" || next.text == "let" || next.text == "var") -> {
                        val (names, last) = declarationNames(i + 2)
                        for (name in names) exportLocal(name, name)
                        edits.add(Edit(t.start, next.start, ""))
                        i = last + 1
                    }
                    next.kind == Kind.IDENT && (next.text == "function" || next.text == "class" || next.text == "async") -> {
                        var k = i + 2
                        if (next.text == "async") k++
                        if (tok(k).text == "*") k++
                        val nameTok = tok(k)
                        if (nameTok.kind != Kind.IDENT) throw SyntaxError("Exported declarations need a name")
                        exportLocal(nameTok.text, nameTok.text)
                        edits.add(Edit(t.start, next.start, ""))
                        i = k + 1
                    }
                    else -> throw SyntaxError("Unsupported export statement near '${next.text}'")
                }
                continue
            }
            i++
        }

        val body = StringBuilder()
            .append(prologue)
            .append(exportGetters)
            .append(apply(src, edits))
            .toString()
        return Module(deps, body)
    }
}
