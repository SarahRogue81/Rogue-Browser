package io.github.sarahrogue81.rogue_browser.extensions

import org.json.JSONObject
import java.util.Locale
import java.util.concurrent.ConcurrentHashMap

/**
 * `chrome.i18n` for content scripts and extension pages, and `__MSG_name__`
 * in extension CSS, from the messages Dart resolved (`ExtensionI18n`):
 * `{"uiLanguage": "en-GB", "messages": {"lowercased_name": "text"}}`.
 */
internal object ExtensionI18nSupport {
    /**
     * A JavaScript function expression `(data, deps) -> { getMessage,
     * getUILanguage, acceptLanguages }`. It reads only own properties of
     * [data] and uses only the primordials in deps (hasOwn, keys, create,
     * apply, StringCtor, isArray, TypeErrorCtor), so it is safe to run in a
     * page's JavaScript world: nothing is looked up on a prototype the page
     * could have changed.
     *
     * getMessage follows Chromium (i18n_hooks_delegate.cc): unknown names
     * give "", more than 9 substitutions give undefined, `$1`..`$9` are
     * replaced, `$$` is a literal `$`, and `escapeLt` escapes `<`.
     */
    val FACTORY_JS = """
(function (data, deps) {
  var hasOwn = deps.hasOwn, keys = deps.keys, create = deps.create, apply = deps.apply;
  var StringCtor = deps.StringCtor, isArray = deps.isArray, TypeErrorCtor = deps.TypeErrorCtor;
  var UP = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ', LO = 'abcdefghijklmnopqrstuvwxyz';
  var table = create(null);
  for (var t = 0; t < 26; t++) table[UP[t]] = LO[t];
  function lower(s) {
    var o = '';
    for (var i = 0; i < s.length; i++) { var c = s[i]; var l = table[c]; o += l === undefined ? c : l; }
    return o;
  }
  var own = function (o, k) { return o !== null && typeof o === 'object' && apply(hasOwn, o, [k]); };
  var messages = create(null);
  var src = own(data, 'messages') ? data.messages : null;
  if (src !== null && typeof src === 'object') {
    var ks = keys(src);
    for (var i = 0; i < ks.length; i++) {
      var v = src[ks[i]];
      if (typeof v === 'string') messages[lower(ks[i])] = v;
    }
  }
  var uiLanguage = own(data, 'uiLanguage') && typeof data.uiLanguage === 'string' ? data.uiLanguage : 'en';

  function getMessage(name, substitutions, options) {
    if (arguments.length < 1) throw new TypeErrorCtor('No matching signature.');
    var text = messages[lower(StringCtor(name))];
    if (text === undefined) text = '';
    var subs = create(null);
    var count = 0;
    if (isArray(substitutions)) {
      var n = substitutions.length;
      if (n > 9) return undefined;
      for (var i = 0; i < n; i++) {
        try { subs[count] = StringCtor(substitutions[i]); count += 1; } catch (e) {}
      }
    } else if (typeof substitutions === 'string') {
      subs[0] = substitutions; count = 1;
    }
    if (own(options, 'escapeLt') && options.escapeLt === true) {
      var esc = '';
      for (var j = 0; j < text.length; j++) esc += text[j] === '<' ? '&lt;' : text[j];
      text = esc;
    }
    var out = '';
    for (var k = 0; k < text.length; k++) {
      var c = text[k];
      if (c !== '$') { out += c; continue; }
      if (k + 1 >= text.length) break;
      k += 1;
      if (text[k] === '$') {
        while (k < text.length && text[k] === '$') { out += '$'; k += 1; }
        k -= 1;
        continue;
      }
      var d = -1;
      for (var q = 0; q < 9; q++) if ('123456789'[q] === text[k]) d = q;
      if (d >= 0 && d < count) out += subs[d];
    }
    return out;
  }
  function getUILanguage() { return uiLanguage; }
  // Chrome's accept-languages: the UI language, then its base language.
  function acceptLanguages() {
    var base = '';
    for (var i = 0; i < uiLanguage.length && uiLanguage[i] !== '-'; i++) base += uiLanguage[i];
    var list = create(null);
    list[0] = uiLanguage;
    var n = 1;
    if (base !== uiLanguage && base !== '') { list[1] = base; n = 2; }
    return { __proto__: null, list: list, length: n };
  }
  return { __proto__: null, getMessage: getMessage, getUILanguage: getUILanguage, acceptLanguages: acceptLanguages };
})
""".trimIndent()

    private val parsed = ConcurrentHashMap<String, Map<String, String>>()

    private val validName = Regex("^[A-Za-z0-9_@]+$")

    private fun messagesOf(i18nJson: String?): Map<String, String> {
        if (i18nJson.isNullOrEmpty()) return emptyMap()
        return parsed.getOrPut(i18nJson) {
            try {
                val obj = JSONObject(i18nJson).optJSONObject("messages") ?: return@getOrPut emptyMap()
                val out = HashMap<String, String>()
                for (k in obj.keys()) out[k.lowercase(Locale.ROOT)] = obj.optString(k)
                out
            } catch (_: Exception) {
                emptyMap()
            }
        }
    }

    /**
     * [css] with `__MSG_name__` replaced, as Chrome does for extension CSS.
     * Like Chromium's ReplaceVariables, replacement stops at the first
     * undefined message, leaving the rest as written.
     */
    fun localizeCss(css: String, i18nJson: String?): String {
        if (!css.contains("__MSG_")) return css
        val messages = messagesOf(i18nJson)
        val begin = "__MSG_"
        val end = "__"
        val sb = StringBuilder(css)
        var index = 0
        while (true) {
            index = sb.indexOf(begin, index)
            if (index < 0) break
            index += begin.length
            if (index >= sb.length) break
            val endIndex = sb.indexOf(end, index)
            if (endIndex < 0) break
            val name = sb.substring(index, endIndex)
            if (!validName.matches(name)) continue
            val value = messages[name.lowercase(Locale.ROOT)] ?: break
            sb.replace(index - begin.length, endIndex + end.length, value)
            index += value.length - begin.length
        }
        return sb.toString()
    }

    /** The JSON literal handed to [FACTORY_JS] (`{}` when there is none). */
    fun literal(i18nJson: String?): String {
        val trimmed = i18nJson?.trim().orEmpty()
        if (trimmed.isEmpty()) return "{}"
        return try {
            JSONObject(trimmed).toString().replace("</", "<\\/")
        } catch (_: Exception) {
            "{}"
        }
    }
}
