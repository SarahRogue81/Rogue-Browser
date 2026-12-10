package io.github.sarahrogue81.rogue_browser.webview

import android.graphics.BitmapFactory
import android.graphics.Rect
import android.graphics.drawable.BitmapDrawable
import android.graphics.drawable.Drawable
import android.view.ActionMode
import android.view.Menu
import android.view.MenuItem
import android.view.View
import android.webkit.WebView
import io.github.sarahrogue81.rogue_browser.extensions.ExtensionContextMenus
import org.json.JSONArray
import org.json.JSONObject

/**
 * Adds extensions' chrome.contextMenus items to the menu WebView shows over
 * selected or editable text, as Chrome adds them to its context menu.
 *
 * The menu opens before the page can say what is selected, so the items
 * come in once it has: [wrap] asks the page, then refreshes the menu.
 */
internal class ExtensionSelectionMenu(
    private val webView: WebView,
    private val items: () -> List<ExtensionContextMenus.Item>,
    private val onClick: (item: ExtensionContextMenus.Shown, selectionText: String, editable: Boolean) -> Unit,
) {
    fun wrap(callback: ActionMode.Callback): ActionMode.Callback = object : ActionMode.Callback2() {
        private var active = false
        private var selectionText = ""
        private var editable = false
        private var shown: List<ExtensionContextMenus.Shown> = emptyList()

        override fun onCreateActionMode(mode: ActionMode, menu: Menu): Boolean {
            val created = callback.onCreateActionMode(mode, menu)
            active = created
            if (created && items().isNotEmpty()) {
                webView.evaluateJavascript(CONTEXT_JS) { raw ->
                    if (!active) return@evaluateJavascript
                    val ctx = parse(raw) ?: return@evaluateJavascript
                    selectionText = ctx.first
                    editable = ctx.second
                    shown = ExtensionContextMenus.pick(items(), selectionText, editable, webView.url)
                    if (shown.isNotEmpty()) mode.invalidate()
                }
            }
            return created
        }

        override fun onPrepareActionMode(mode: ActionMode, menu: Menu): Boolean {
            val changed = callback.onPrepareActionMode(mode, menu)
            removeOurs(menu)
            shown.take(ID_LIMIT).forEachIndexed { i, s ->
                menu.add(GROUP, ID_BASE + i, Menu.CATEGORY_SECONDARY + i, s.title).apply {
                    isEnabled = s.enabled
                    s.iconFile?.let(::icon)?.let { setIcon(it) }
                    if (s.checkable) {
                        isCheckable = true
                        isChecked = s.checked
                    }
                }
            }
            return changed || shown.isNotEmpty()
        }

        override fun onActionItemClicked(mode: ActionMode, item: MenuItem): Boolean {
            if (!isOurs(item.itemId)) return callback.onActionItemClicked(mode, item)
            val chosen = shown.getOrNull(item.itemId - ID_BASE)
            val text = selectionText
            val inEditable = editable
            // Closing WebView's menu clears the selection, which Chrome's
            // menu keeps (an extension often asks its content script for
            // it): save it, close the menu, put it back, then tell Dart.
            webView.evaluateJavascript(SAVE_SELECTION_JS) {
                mode.finish()
                webView.evaluateJavascript(RESTORE_SELECTION_JS) {
                    chosen?.let { onClick(it, text, inEditable) }
                }
            }
            return true
        }

        override fun onDestroyActionMode(mode: ActionMode) {
            active = false
            callback.onDestroyActionMode(mode)
        }

        override fun onGetContentRect(mode: ActionMode, view: View, outRect: Rect) {
            if (callback is ActionMode.Callback2) {
                callback.onGetContentRect(mode, view, outRect)
            } else {
                super.onGetContentRect(mode, view, outRect)
            }
        }
    }

    /** Extension icons by file, decoded once and sized for a menu (Chrome's are 16 dp). */
    private val icons = HashMap<String, Drawable?>()

    private fun icon(file: String): Drawable? = icons.getOrPut(file) {
        val bitmap = try {
            BitmapFactory.decodeFile(file)
        } catch (_: Exception) {
            null
        } ?: return@getOrPut null
        val px = (ICON_DP * webView.resources.displayMetrics.density).toInt().coerceAtLeast(1)
        BitmapDrawable(webView.resources, android.graphics.Bitmap.createScaledBitmap(bitmap, px, px, true))
    }

    companion object {
        private const val ICON_DP = 16f

        /**
         * The extensions' items go in the text-assist group: the floating
         * toolbar draws an item's icon only there, and Chrome shows the
         * extension's icon by its items. They are told apart by their IDs.
         */
        private const val GROUP = android.R.id.textAssist
        private const val ID_BASE = 0x52420000
        private const val ID_LIMIT = 0x1000

        private fun isOurs(id: Int) = id >= ID_BASE && id < ID_BASE + ID_LIMIT

        private fun removeOurs(menu: Menu) {
            for (i in menu.size() - 1 downTo 0) {
                val id = menu.getItem(i).itemId
                if (isOurs(id)) menu.removeItem(id)
            }
        }

        /** The selection and whether it's in editable text, as Chrome's menu params have them. */
        private const val CONTEXT_JS = """
            (function(){
              var el = document.activeElement, text = '', editable = false;
              if (el && (el.tagName === 'TEXTAREA' || el.tagName === 'INPUT')) {
                editable = !el.readOnly && !el.disabled;
                if (el.type !== 'password' && typeof el.selectionStart === 'number') {
                  text = (el.value || '').substring(el.selectionStart, el.selectionEnd || el.selectionStart);
                }
              } else {
                editable = !!(el && el.isContentEditable);
                text = window.getSelection ? String(window.getSelection()) : '';
              }
              return JSON.stringify({ s: text, e: editable });
            })();
        """

        private const val SAVE_SELECTION_JS = """
            (function(){
              var el = document.activeElement, sel = window.getSelection(), ranges = [];
              for (var i = 0; sel && i < sel.rangeCount; i++) ranges.push(sel.getRangeAt(i).cloneRange());
              var field = el && (el.tagName === 'TEXTAREA' || el.tagName === 'INPUT') && typeof el.selectionStart === 'number';
              window[Symbol.for('rogue.menuSelection')] = {
                el: field ? el : null,
                start: field ? el.selectionStart : 0,
                end: field ? el.selectionEnd : 0,
                ranges: ranges
              };
            })();
        """

        private const val RESTORE_SELECTION_JS = """
            (function(){
              var key = Symbol.for('rogue.menuSelection'), saved = window[key];
              delete window[key];
              if (!saved) return;
              if (saved.el) {
                try { saved.el.setSelectionRange(saved.start, saved.end); } catch (e) {}
                return;
              }
              var sel = window.getSelection();
              if (!sel) return;
              sel.removeAllRanges();
              saved.ranges.forEach(function (r) { sel.addRange(r); });
            })();
        """

        /** evaluateJavascript's answer: a JSON string holding CONTEXT_JS's JSON. */
        fun parse(raw: String?): Pair<String, Boolean>? = try {
            val o = JSONObject(JSONArray("[$raw]").getString(0))
            o.optString("s") to o.optBoolean("e")
        } catch (_: Exception) {
            null
        }
    }
}
