package io.github.sarahrogue81.rogue_browser.extensions

import java.io.ByteArrayOutputStream
import java.security.SecureRandom

/**
 * Encodes a form's entry list into a POST body exactly as Chromium does for
 * a form submission, from the entries the page's `formdata` event carried
 * (see [FormPostBodies]). Only UTF-8 is produced.
 *
 * Line breaks in names and string values become CRLF; in
 * multipart/form-data, `"`, CR and LF in names and file names become %22,
 * %0D and %0A. File contents are never available here: a multipart body with
 * a non-empty file can't be built, and [encode] answers null for it.
 */
internal object FormPostEncoder {
    sealed class Value {
        data class Text(val value: String) : Value()

        data class File(val name: String, val type: String, val size: Long) : Value()
    }

    class Encoded(val contentType: String, val body: ByteArray)

    const val URLENCODED = "application/x-www-form-urlencoded"
    const val MULTIPART = "multipart/form-data"
    const val TEXT_PLAIN = "text/plain"

    fun encode(
        enctype: String,
        entries: List<Pair<String, Value>>,
        boundary: String = newBoundary(),
    ): Encoded? = when (enctype) {
        MULTIPART -> multipart(entries, boundary)
        TEXT_PLAIN -> Encoded(TEXT_PLAIN, textPlain(entries))
        else -> Encoded(URLENCODED, urlencoded(entries))
    }

    private fun stringOf(value: Value): String = when (value) {
        is Value.Text -> normalizeLineBreaks(value.value)
        // Outside multipart a file is sent as its name.
        is Value.File -> value.name
    }

    private fun urlencoded(entries: List<Pair<String, Value>>): ByteArray {
        val out = StringBuilder()
        for ((name, value) in entries) {
            if (out.isNotEmpty()) out.append('&')
            percentEncode(normalizeLineBreaks(name), out)
            out.append('=')
            percentEncode(stringOf(value), out)
        }
        return out.toString().toByteArray(Charsets.US_ASCII)
    }

    private fun textPlain(entries: List<Pair<String, Value>>): ByteArray {
        val out = StringBuilder()
        for ((name, value) in entries) {
            out.append(normalizeLineBreaks(name)).append('=').append(stringOf(value)).append("\r\n")
        }
        return utf8(out.toString())
    }

    private fun multipart(entries: List<Pair<String, Value>>, boundary: String): Encoded? {
        val out = ByteArrayOutputStream()
        fun write(text: String) = out.write(utf8(text))
        for ((name, value) in entries) {
            write("--$boundary\r\n")
            write("Content-Disposition: form-data; name=\"${escapeQuoted(normalizeLineBreaks(name))}\"")
            when (value) {
                is Value.Text -> {
                    write("\r\n\r\n")
                    write(normalizeLineBreaks(value.value))
                }
                is Value.File -> {
                    if (value.size != 0L) return null
                    write("; filename=\"${escapeQuoted(value.name)}\"\r\n")
                    write("Content-Type: ${value.type.ifEmpty { "application/octet-stream" }}\r\n\r\n")
                }
            }
            write("\r\n")
        }
        write("--$boundary--\r\n")
        return Encoded("$MULTIPART; boundary=$boundary", out.toByteArray())
    }

    /** CR LF, a lone CR and a lone LF all become CR LF. */
    fun normalizeLineBreaks(s: String): String {
        if (s.indexOf('\r') < 0 && s.indexOf('\n') < 0) return s
        val out = StringBuilder(s.length + 8)
        var i = 0
        while (i < s.length) {
            val c = s[i]
            if (c == '\r') {
                out.append("\r\n")
                if (i + 1 < s.length && s[i + 1] == '\n') i++
            } else if (c == '\n') {
                out.append("\r\n")
            } else {
                out.append(c)
            }
            i++
        }
        return out.toString()
    }

    private fun escapeQuoted(s: String): String =
        s.replace("\n", "%0A").replace("\r", "%0D").replace("\"", "%22")

    /** The application/x-www-form-urlencoded byte serializer, over UTF-8. */
    private fun percentEncode(s: String, out: StringBuilder) {
        for (b in utf8(s)) {
            val c = b.toInt() and 0xFF
            when {
                c == 0x20 -> out.append('+')
                c == 0x2A || c == 0x2D || c == 0x2E || c == 0x5F ||
                    c in 0x30..0x39 || c in 0x41..0x5A || c in 0x61..0x7A -> out.append(c.toChar())
                else -> out.append('%').append(HEX[c shr 4]).append(HEX[c and 0xF])
            }
        }
    }

    /** UTF-8, with a lone surrogate as U+FFFD (as a browser's encoder does). */
    fun utf8(s: String): ByteArray {
        var clean: StringBuilder? = null
        var i = 0
        while (i < s.length) {
            val c = s[i]
            val pairStart = Character.isHighSurrogate(c) && i + 1 < s.length && Character.isLowSurrogate(s[i + 1])
            if (pairStart) {
                clean?.append(c)?.append(s[i + 1])
                i += 2
                continue
            }
            if (Character.isSurrogate(c)) {
                if (clean == null) clean = StringBuilder(s.substring(0, i))
                clean.append('�')
            } else {
                clean?.append(c)
            }
            i++
        }
        return (clean?.toString() ?: s).toByteArray(Charsets.UTF_8)
    }

    /** Chromium's: "----WebKitFormBoundary" and 16 random letters or digits. */
    fun newBoundary(): String {
        val rng = SecureRandom()
        val chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789AB"
        return "----WebKitFormBoundary" + (1..16).map { chars[rng.nextInt(chars.length)] }.joinToString("")
    }

    private const val HEX = "0123456789ABCDEF"
}
