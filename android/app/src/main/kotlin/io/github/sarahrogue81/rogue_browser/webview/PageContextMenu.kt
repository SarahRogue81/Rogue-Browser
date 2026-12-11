package io.github.sarahrogue81.rogue_browser.webview

import android.view.KeyEvent
import org.json.JSONObject

/**
 * Rogue's own menu for a mouse right-click, as Chrome's: on selected text
 * (Copy, Copy link to highlight, Search, Print, reading mode, Translate),
 * in editable text (Undo, Redo, Cut, Copy, Paste, Paste as plain text,
 * Select all, Search, Share), or on the page itself (Back, Forward,
 * Reload, Save as, Print, Cast, image search, reading mode, QR code,
 * Translate, View page source); then the extensions' items and Inspect.
 * Links, pictures and media, which have menus of their own in Chrome,
 * keep WebView's behaviour for now.
 *
 * WebView shows its own dropdown for such a click, and an app can't add to
 * it or turn it off; it shows only when the page doesn't cancel the
 * `contextmenu` event. So [JS], in each page's top frame, listens after the
 * page's own listeners: when a mouse right-click reaches it uncancelled,
 * it cancels the event (no dropdown) and posts what was clicked on
 * [CHANNEL_NAME]. The page keeps first say: a
 * page that cancels the event shows its own menu, as in Chrome.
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
          var textInputs = /^(text|search|url|tel|email|password|number)$/;
          var editable = 'textarea,[contenteditable]:not([contenteditable="false"])';
          var ownMenus = 'a[href],area[href],img,video,audio,canvas,svg image,picture';
          function fieldOf(el) {
            if (!el) return null;
            if (el.tagName === 'TEXTAREA') return el;
            if (el.tagName === 'INPUT' && textInputs.test(el.type || 'text')) return el;
            return null;
          }
          EventTarget.prototype.addEventListener.call(W, 'contextmenu', function (e) {
            if (e.defaultPrevented || e.pointerType !== 'mouse') return;
            var target = e.target && e.target.nodeType === 1 ? e.target : null;
            var field = fieldOf(target);
            var inEditable = !!field || !!(target && closest.call(target, editable));
            var text = '';
            if (field) {
              try { text = field.value.substring(field.selectionStart, field.selectionEnd); } catch (x) {}
            } else {
              var sel = getSel.call(W);
              if (sel && !sel.isCollapsed) text = selText.call(sel);
            }
            var hasText = !!(text && text.trim());
            if (!inEditable && !hasText && target && closest.call(target, ownMenus)) return;
            e.preventDefault();
            var article = false;
            try { article = !!query.call(document, 'article'); } catch (x) {}
            post.call(channel, stringify({ text: hasText ? text : '', editable: inEditable, article: article }));
          });
        })();
    """.trimIndent()

    /**
     * What a page's request carries: the selection (empty in editable text
     * with nothing selected, and on the page itself), whether the click was
     * in editable text, and whether the page has an `<article>`.
     */
    data class Request(val selectionText: String, val editable: Boolean, val hasArticle: Boolean)

    /** The request a message carries, or null if it isn't one. */
    fun parse(data: String?): Request? = try {
        val o = JSONObject(data ?: "")
        if (!o.has("text")) null else Request(o.optString("text"), o.optBoolean("editable", false), o.optBoolean("article", false))
    } catch (_: Exception) {
        null
    }

    /** The key chord each of the menu's editing items sends, as typing it would. */
    fun editKey(command: String): Pair<Int, Boolean>? = when (command) {
        "undo" -> KeyEvent.KEYCODE_Z to false
        "redo" -> KeyEvent.KEYCODE_Z to true
        "cut" -> KeyEvent.KEYCODE_X to false
        "copy" -> KeyEvent.KEYCODE_C to false
        "paste" -> KeyEvent.KEYCODE_V to false
        "pastePlain" -> KeyEvent.KEYCODE_V to true
        "selectAll" -> KeyEvent.KEYCODE_A to false
        else -> null
    }
}
