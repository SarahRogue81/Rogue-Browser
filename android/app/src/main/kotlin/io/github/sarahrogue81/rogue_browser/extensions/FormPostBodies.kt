package io.github.sarahrogue81.rogue_browser.extensions

import org.json.JSONArray
import org.json.JSONObject
import java.util.WeakHashMap

/**
 * Bodies of POST navigations, which WebView never shows the app
 * (WebResourceRequest has no body). The top document's bootstrap (see
 * [ContentScriptBootstrap]) reports each POST form submission: its action
 * URL and entry list, from the `formdata` event the browser fires while
 * submitting. The navigation request for that URL then takes the encoded
 * body here, so Rogue can send the POST itself ([ExtensionPageLoader]) or
 * keep it across a redirect ([DnrRequestInterceptor]).
 *
 * The report and the request travel separately, so [take] waits briefly for
 * a report that hasn't arrived. A submission the bootstrap can't reproduce
 * exactly (a file to upload, a charset other than UTF-8, an image button)
 * is reported as skipped, and the request is left to WebView without
 * waiting. Bodies stay in memory only, keyed per WebView, and are dropped
 * once taken or after [TTL_MS].
 */
internal object FormPostBodies {
    class Body(
        val contentType: String,
        val bytes: ByteArray,
        /** The submitting document's origin, for the Origin header. */
        val origin: String,
        /** Re-sent by Rogue after a redirect: load it even without content scripts. */
        val forced: Boolean = false,
        val redirects: Int = 0,
        /** The first request's Referer, kept across Rogue's resubmissions. */
        val referer: String? = null,
    )

    private class Entry(val body: Body?, val at: Long)

    private val lock = Object()
    private val byView = WeakHashMap<Any, HashMap<String, Entry>>()

    const val TTL_MS = 10_000L
    const val WAIT_MS = 1_500L
    const val MAX_REDIRECTS = 20

    /** [body] null: the submission to [url] is left to WebView. */
    fun record(view: Any, url: String, body: Body?) {
        synchronized(lock) {
            val map = byView.getOrPut(view) { HashMap() }
            val now = System.currentTimeMillis()
            map.values.removeAll { now - it.at > TTL_MS }
            // Rogue's own resubmission is sent through a form in its hop
            // page (see ExtensionPageLoader.repost); that form's report
            // mustn't replace the body it stands for.
            if (body?.forced != true && map[key(url)]?.body?.forced == true) return
            map[key(url)] = Entry(body, now)
            lock.notifyAll()
        }
    }

    /**
     * The body reported for a POST navigation to [url], removed; waits up to
     * [waitMs] for the report. Null if it was skipped, or none came.
     */
    fun take(view: Any, url: String, waitMs: Long): Body? {
        val k = key(url)
        val deadline = System.currentTimeMillis() + waitMs
        synchronized(lock) {
            while (true) {
                val map = byView[view]
                val entry = map?.remove(k)
                val now = System.currentTimeMillis()
                if (entry != null && now - entry.at <= TTL_MS) return entry.body
                val left = deadline - now
                if (left <= 0) return null
                lock.wait(left)
            }
        }
    }

    /**
     * A report from the bootstrap: `{k: 'form', action, skip}` or
     * `{k: 'form', action, enctype, entries: [[name, value | {f, t, s}]]}`.
     * Records it for [view]; false if it isn't one.
     */
    fun recordReport(view: Any, msg: JSONObject, origin: String): Boolean {
        val action = msg.optString("action")
        if (!action.startsWith("http://") && !action.startsWith("https://")) return false
        if (msg.optBoolean("skip")) {
            record(view, action, null)
            return true
        }
        val entries = parseEntries(msg.optJSONArray("entries")) ?: run {
            record(view, action, null)
            return true
        }
        val encoded = FormPostEncoder.encode(msg.optString("enctype"), entries)
        record(view, action, encoded?.let { Body(it.contentType, it.body, origin) })
        return true
    }

    private fun parseEntries(list: JSONArray?): List<Pair<String, FormPostEncoder.Value>>? {
        if (list == null) return null
        val out = ArrayList<Pair<String, FormPostEncoder.Value>>(list.length())
        for (i in 0 until list.length()) {
            val pair = list.optJSONArray(i) ?: return null
            val name = pair.opt(0) as? String ?: return null
            val value = when (val v = pair.opt(1)) {
                is String -> FormPostEncoder.Value.Text(v)
                is JSONObject -> FormPostEncoder.Value.File(
                    v.optString("f"),
                    v.optString("t"),
                    v.optLong("s", -1),
                )
                else -> return null
            }
            out.add(name to value)
        }
        return out
    }

    /** A navigation's URL never carries its fragment. */
    private fun key(url: String): String = url.substringBefore('#')
}
