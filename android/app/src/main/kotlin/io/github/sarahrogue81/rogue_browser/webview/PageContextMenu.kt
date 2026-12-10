package io.github.sarahrogue81.rogue_browser.webview

import org.json.JSONObject

/**
 * Rogue's own menu for a mouse right-click on selected text, as Chrome's
 * (Copy, Copy link to highlight, Search, Print, reading mode, Translate,
 * extensions' items, Inspect).
 *
 * WebView shows its own dropdown for such a click, and an app can't add to
 * it or turn it off; it shows only when the page doesn't cancel the
 * `contextmenu` event. So [JS], in each page's top frame, listens after the
 * page's own listeners: when a mouse right-click on text that isn't
 * editable reaches it uncancelled, it cancels the event (no dropdown) and
 * posts the selection on [CHANNEL_NAME]. The page keeps first say: a page
 * that cancels the event shows its own menu, as in Chrome. Editable text
 * still gets WebView's menu (cut, paste and the rest).
 */
internal object PageContextMenu {
    const val CHANNEL_NAME = "__rogueContextMenu"

    /** Runs at document start; keeps what it needs before the page can change it. */
    val JS = """
        (function () {
          var W = window;
          var channel = W.$CHANNEL_NAME;
          try { delete W.$CHANNEL_NAME; } catch (e) {}
          if (!channel || W.top !== W) return;
          var post = channel.postMessage;
          var getSel = W.getSelection;
          var selText = Selection.prototype.toString;
          var closest = Element.prototype.closest;
          var stringify = JSON.stringify;
          var query = Document.prototype.querySelector;
          var editable = 'input,textarea,[contenteditable]:not([contenteditable="false"])';
          EventTarget.prototype.addEventListener.call(W, 'contextmenu', function (e) {
            if (e.defaultPrevented || e.pointerType !== 'mouse') return;
            var sel = getSel.call(W);
            if (!sel || sel.isCollapsed) return;
            var text = selText.call(sel);
            if (!text || !text.trim()) return;
            var node = sel.anchorNode;
            var el = node && (node.nodeType === 1 ? node : node.parentElement);
            if (el && closest.call(el, editable)) return;
            var active = document.activeElement;
            if (active && (active.tagName === 'INPUT' || active.tagName === 'TEXTAREA')) {
              try { if (active.selectionStart !== active.selectionEnd) return; } catch (x) {}
            }
            e.preventDefault();
            var article = false;
            try { article = !!query.call(document, 'article'); } catch (x) {}
            post.call(channel, stringify({ text: text, article: article }));
          });
        })();
    """.trimIndent()

    /** What a page's request carries: the selection, and whether it has an `<article>`. */
    data class Request(val selectionText: String, val hasArticle: Boolean)

    /** The request a message carries, or null if it carries no selection. */
    fun parse(data: String?): Request? = try {
        val o = JSONObject(data ?: "")
        o.optString("text").takeIf { it.isNotBlank() }?.let { Request(it, o.optBoolean("article", false)) }
    } catch (_: Exception) {
        null
    }
}
