package io.github.sarahrogue81.rogue_browser.webview

/**
 * Alt+Up and Alt+Down do nothing, as in Chrome on a laptop. Blink on
 * Android scrolls by a page for them (KeyboardEventManager maps them to
 * PageUp/PageDown, a Mac behaviour other desktops suppress because Alt keys
 * are system keys there). [JS], in every frame, cancels that default after
 * the page's own listeners have had the key: the page still gets its
 * keydown, and a page that handles the key itself is left alone.
 */
internal object AltArrowKeys {
    val JS = """
        (function () {
          EventTarget.prototype.addEventListener.call(window, 'keydown', function (e) {
            if (e.defaultPrevented || !e.altKey || e.ctrlKey || e.metaKey) return;
            if (e.key === 'ArrowUp' || e.key === 'ArrowDown') e.preventDefault();
          });
        })();
    """.trimIndent()
}
