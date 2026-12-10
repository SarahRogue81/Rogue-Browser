package io.github.sarahrogue81.rogue_browser.extensions

import org.json.JSONObject

/**
 * `chrome.scripting.insertCSS` with `origin: "USER"`. Chrome adds such CSS
 * as a user style sheet, which reaches into every shadow tree of the page;
 * a page's own `<style>` never does. uBlock Origin Lite, for one, shows its
 * element picker frame from inside a closed shadow root with user CSS.
 *
 * WebView has no user style sheets, so a document-start script ([JS]) notes
 * each shadow root as it is attached (closed ones included) and gives it
 * the user sheets inserted so far; inserting or removing one changes the
 * document's and every noted root's `adoptedStyleSheets`.
 */
internal object UserStyleSheets {
    /** Run at document start in every frame (WebViewCompat.addDocumentStartJavaScript). */
    const val JS = """
(function () {
  if (window.__rogueUserCss) return;
  var attach = Element.prototype.attachShadow;
  if (typeof attach !== 'function' || typeof CSSStyleSheet !== 'function') return;
  var roots = [];
  var sheets = new Map();
  function adopt(target, sheet) {
    try {
      var list = target.adoptedStyleSheets;
      if (list.indexOf(sheet) === -1) target.adoptedStyleSheets = list.concat([sheet]);
    } catch (e) {}
  }
  function unadopt(target, sheet) {
    try {
      var list = target.adoptedStyleSheets;
      if (list.indexOf(sheet) !== -1) target.adoptedStyleSheets = list.filter(function (s) { return s !== sheet; });
    } catch (e) {}
  }
  function eachRoot(fn) {
    var kept = [];
    for (var i = 0; i < roots.length; i++) {
      var root = roots[i].deref();
      if (root) { kept.push(roots[i]); fn(root); }
    }
    roots = kept;
  }
  var wrapped = function attachShadow(init) {
    var root = attach.apply(this, arguments);
    roots.push(new WeakRef(root));
    sheets.forEach(function (sheet) { adopt(root, sheet); });
    return root;
  };
  try {
    Object.defineProperty(wrapped, 'toString', { value: function () { return attach.toString(); } });
  } catch (e) {}
  Element.prototype.attachShadow = wrapped;
  Object.defineProperty(window, '__rogueUserCss', {
    value: function (key, css, remove) {
      var sheet = sheets.get(key);
      if (remove) {
        if (!sheet) return;
        sheets.delete(key);
        unadopt(document, sheet);
        eachRoot(function (root) { unadopt(root, sheet); });
        return;
      }
      if (sheet) return;
      sheet = new CSSStyleSheet();
      try { sheet.replaceSync(css); } catch (e) { return; }
      sheets.set(key, sheet);
      adopt(document, sheet);
      eachRoot(function (root) { adopt(root, sheet); });
    }
  });
})();
"""

    /**
     * The script that inserts (or, with [remove], removes) the user sheet
     * [key] with [css], where the document-start script ran; otherwise a
     * style element, as for author CSS.
     */
    fun injectionJs(key: String, css: String, remove: Boolean, fallback: String): String {
        val keyLiteral = JSONObject.quote(key)
        val cssLiteral = JSONObject.quote(css)
        return """
(function () {
  if (typeof window.__rogueUserCss === 'function') {
    window.__rogueUserCss($keyLiteral, $cssLiteral, ${if (remove) "true" else "false"});
    return;
  }
  $fallback
})();
"""
    }
}
