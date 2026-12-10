package io.github.sarahrogue81.rogue_browser.extensions

import java.util.Locale

/**
 * Lets a page's Content Security Policy admit the extensions whose content
 * scripts run on it.
 *
 * Chrome exempts extension resources from page CSP: a content script can put
 * `<link href="chrome-extension://…/style.css">`, extension fonts, images or
 * an extension page in a frame into any page. Android WebView has no such
 * exemption, so Rogue adds `chrome-extension:` to the directives that
 * govern those loads (see [ExtensionPageLoader], which serves the page).
 *
 * A scheme source, not `chrome-extension://<id>`: chrome-extension isn't a
 * standard scheme in WebView, so its URLs have no host for a host source to
 * match. Which files a page may load stays decided per extension by
 * [ExtensionAssetServer] (`web_accessible_resources`).
 *
 * Only fetch directives are touched; a directive that is absent falls back
 * as CSP does (`style-src-elem` → `style-src` → `default-src`, …), so when
 * the fallback restricts loads, the directive is added with the fallback's
 * sources plus the extension. Scripts are included because content scripts
 * add extension scripts to the page (LanguageTool's executor.js); under
 * `'strict-dynamic'` CSP ignores scheme sources, so there it stays blocked.
 */
internal object PageCspRelaxer {
    const val SOURCE = "chrome-extension:"

    /** Directive → the directives it falls back to, nearest first. */
    private val targets: Map<String, List<String>> = linkedMapOf(
        "script-src" to listOf("default-src"),
        "script-src-elem" to listOf("script-src", "default-src"),
        "style-src" to listOf("default-src"),
        "style-src-elem" to listOf("style-src", "default-src"),
        "font-src" to listOf("default-src"),
        "img-src" to listOf("default-src"),
        "media-src" to listOf("default-src"),
        "connect-src" to listOf("default-src"),
        "frame-src" to listOf("child-src", "default-src"),
    )

    /** The header names whose policies are enforced (report-only ones aren't). */
    fun isEnforcedCspHeader(name: String): Boolean =
        name.equals("Content-Security-Policy", ignoreCase = true)

    /**
     * [header] (one Content-Security-Policy header, possibly holding several
     * comma-separated policies) with [extensionIds] admitted.
     */
    fun relaxHeader(header: String, extensionIds: Collection<String>): String {
        if (extensionIds.isEmpty()) return header
        val sources = listOf(SOURCE)
        return header.split(',').joinToString(",") { relaxPolicy(it, sources) }
    }

    /**
     * [head] (the start of an HTML document, as Latin-1 so every byte maps
     * to one char) with the policy of each `<meta http-equiv=
     * "Content-Security-Policy">` relaxed like a header's. A meta policy is
     * one policy: its commas don't separate policies. Only ASCII-compatible
     * encodings can be handled this way; the caller checks.
     */
    fun relaxMetaTags(head: String, extensionIds: Collection<String>): String {
        if (extensionIds.isEmpty() || !head.contains("http-equiv", ignoreCase = true)) return head
        val sources = listOf(SOURCE)
        return META_TAG.replace(head) { m ->
            val tag = m.value
            val attrs = ATTRIBUTE.findAll(tag).toList()
            val equiv = attrs.firstOrNull { it.groupValues[1].equals("http-equiv", ignoreCase = true) }
            val content = attrs.firstOrNull { it.groupValues[1].equals("content", ignoreCase = true) }
            if (equiv == null || content == null ||
                !attrValue(equiv).trim().equals("Content-Security-Policy", ignoreCase = true)
            ) {
                return@replace tag
            }
            val relaxed = relaxPolicy(decodeEntities(attrValue(content)), sources)
            val escaped = relaxed.replace("&", "&amp;").replace("\"", "&quot;")
            val r = content.range
            tag.substring(0, r.first) + "content=\"" + escaped + "\"" + tag.substring(r.last + 1)
        }
    }

    private val META_TAG = Regex("<meta\\b(?:[^>\"']|\"[^\"]*\"|'[^']*')*>", RegexOption.IGNORE_CASE)
    private val ATTRIBUTE = Regex("([^\\s=/>\"']+)\\s*=\\s*(\"[^\"]*\"|'[^']*'|[^\\s>\"']+)")

    private fun attrValue(m: MatchResult): String {
        val v = m.groupValues[2]
        return if (v.length >= 2 && (v[0] == '"' || v[0] == '\'')) v.substring(1, v.length - 1) else v
    }

    /** The character references a CSP is likely to hold; others stay as written. */
    private fun decodeEntities(s: String): String {
        if (!s.contains('&')) return s
        return Regex("&(#[xX][0-9a-fA-F]+|#[0-9]+|amp|quot|apos|lt|gt);").replace(s) { m ->
            val e = m.groupValues[1]
            when {
                e == "amp" -> "&"
                e == "quot" -> "\""
                e == "apos" -> "'"
                e == "lt" -> "<"
                e == "gt" -> ">"
                // Only ASCII: the text is bytes as Latin-1, so anything else
                // would be written back as the wrong bytes.
                e.startsWith("#x") || e.startsWith("#X") ->
                    e.substring(2).toIntOrNull(16)?.takeIf { it in 1..0x7F }?.toChar()?.toString() ?: m.value
                else -> e.substring(1).toIntOrNull()?.takeIf { it in 1..0x7F }?.toChar()?.toString() ?: m.value
            }
        }
    }

    private data class Directive(val name: String, val values: MutableList<String>)

    private fun relaxPolicy(policy: String, sources: List<String>): String {
        val directives = ArrayList<Directive>()
        val seen = HashSet<String>()
        for (raw in policy.split(';')) {
            val parts = raw.trim().split(Regex("[ \t\n\r\u000C]+")).filter { it.isNotEmpty() }
            if (parts.isEmpty()) continue
            val name = parts[0].lowercase(Locale.ROOT)
            // As in CSP, a repeated directive is ignored; keep it as written.
            if (!seen.add(name)) {
                directives.add(Directive("\u0000" + raw.trim(), mutableListOf()))
                continue
            }
            directives.add(Directive(name, parts.drop(1).toMutableList()))
        }
        val byName = directives.associateBy { it.name }
        val added = ArrayList<Directive>()
        for ((name, fallbacks) in targets) {
            val existing = byName[name]
            if (existing != null) {
                admit(existing.values, sources)
                continue
            }
            val fallback = fallbacks.firstNotNullOfOrNull { byName[it] } ?: continue
            val values = fallback.values.toMutableList()
            admit(values, sources)
            added.add(Directive(name, values))
        }
        val leadingSpace = policy.takeWhile { it == ' ' || it == '\t' }
        return leadingSpace + (directives + added).joinToString("; ") { d ->
            if (d.name.startsWith("\u0000")) d.name.substring(1)
            else (listOf(d.name) + d.values).joinToString(" ")
        }
    }

    private fun admit(values: MutableList<String>, sources: List<String>) {
        values.removeAll { it.equals("'none'", ignoreCase = true) }
        // Host sources are ignored next to 'strict-dynamic' for scripts only;
        // these directives don't use it, so a plain source is enough.
        for (s in sources) if (values.none { it.equals(s, ignoreCase = true) }) values.add(s)
    }
}
