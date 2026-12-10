package io.github.sarahrogue81.rogue_browser.webview

import android.content.Context
import android.print.PrintManager
import android.text.TextUtils
import android.webkit.WebView
import android.webkit.WebViewClient
import org.json.JSONArray

/**
 * Prints only the page's selected text: its HTML, copied into a page of its
 * own (no scripts) in a WebView that isn't shown, which Android's printing
 * then prints as it prints a tab.
 */
internal object PrintSelection {
    /** The selection's HTML, or null when nothing (or only space) is selected. */
    const val SELECTION_HTML_JS = """
        (function () {
          var sel = window.getSelection();
          if (!sel || sel.isCollapsed || !sel.toString().trim()) return null;
          var box = document.createElement('div');
          for (var i = 0; i < sel.rangeCount; i++) box.appendChild(sel.getRangeAt(i).cloneContents());
          return box.innerHTML;
        })()
    """

    /** The HTML [SELECTION_HTML_JS] gave, from evaluateJavascript's JSON value. */
    fun decode(value: String?): String? {
        if (value == null || value == "null") return null
        return try {
            JSONArray("[$value]").optString(0).takeIf { it.isNotBlank() }
        } catch (_: Exception) {
            null
        }
    }

    /** A page of [html] alone, titled as the page it came from. */
    fun document(html: String, title: String?): String =
        "<!DOCTYPE html><html><head><meta charset=\"utf-8\">" +
            "<title>${TextUtils.htmlEncode(title ?: "")}</title>" +
            "<style>body{font:16px/1.5 sans-serif;margin:0}img{max-width:100%;height:auto}</style>" +
            "</head><body>$html</body></html>"

    /**
     * Loads [document] in a WebView of its own (links and pictures found
     * from [baseUrl]) and prints it when loaded. The caller keeps the
     * returned WebView until printing is over, and destroys it.
     */
    fun print(
        context: Context,
        printManager: PrintManager,
        jobName: String,
        document: String,
        baseUrl: String?,
    ): WebView {
        val view = WebView(context)
        view.settings.javaScriptEnabled = false
        view.webViewClient = object : WebViewClient() {
            private var printed = false

            override fun onPageFinished(view: WebView, url: String?) {
                if (printed) return
                printed = true
                printManager.print(jobName, view.createPrintDocumentAdapter(jobName), null)
            }
        }
        view.loadDataWithBaseURL(baseUrl, document, "text/html", "utf-8", null)
        return view
    }
}
