package io.github.sarahrogue81.rogue_browser.webview

/**
 * Scripts that save a page's selection and put it back. WebView clears the
 * selection whenever it loses focus, where Chrome keeps it, so Rogue saves it
 * first. Each user has its own [key], so one can't take the other's.
 */
internal object SelectionSnapshot {
    /** Saves the selection (an input's or textarea's own, or the page's ranges). */
    fun save(key: String): String = """
        (function(){
          var el = document.activeElement, sel = window.getSelection(), ranges = [];
          for (var i = 0; sel && i < sel.rangeCount; i++) ranges.push(sel.getRangeAt(i).cloneRange());
          var field = el && (el.tagName === 'TEXTAREA' || el.tagName === 'INPUT') && typeof el.selectionStart === 'number';
          window[Symbol.for(${quote(key)})] = {
            el: field ? el : null,
            start: field ? el.selectionStart : 0,
            end: field ? el.selectionEnd : 0,
            ranges: ranges
          };
        })();
    """

    /**
     * Puts back what [save] saved under [key], once. A field gets its focus
     * back too; ranges in editable text focus it themselves.
     */
    fun restore(key: String): String = """
        (function(){
          var key = Symbol.for(${quote(key)}), saved = window[key];
          delete window[key];
          if (!saved) return;
          if (saved.el) {
            if (!saved.el.isConnected) return;
            if (document.activeElement !== saved.el) saved.el.focus({preventScroll: true});
            try { saved.el.setSelectionRange(saved.start, saved.end); } catch (e) {}
            return;
          }
          var sel = window.getSelection();
          if (!sel) return;
          sel.removeAllRanges();
          saved.ranges.forEach(function (r) { sel.addRange(r); });
        })();
    """

    private fun quote(key: String) = "'" + key.replace("\\", "\\\\").replace("'", "\\'") + "'"
}
