package io.github.sarahrogue81.rogue_browser.extensions

import java.security.SecureRandom
import java.util.Locale
import java.util.WeakHashMap

/**
 * Who may call extension APIs, decided by unguessable tokens rather than by
 * what the calling JavaScript claims.
 *
 * The native bridges are reachable from every frame of every page, so an
 * extension ID or page URL sent from JavaScript proves nothing. Instead the
 * app hands out a token when it puts extension code into a page:
 *
 *  - [Kind.EXTENSION_PAGE]: embedded in an extension page's HTML when the
 *    asset server serves it as a document. Other origins cannot read it.
 *  - [Kind.CONTENT_SCRIPT]: embedded in the content-script wrapper that is
 *    evaluated in the page. The page never sees the wrapper's source, and the
 *    document-start bootstrap (see [ContentScriptBootstrap]) keeps it out of
 *    reach of page scripts. Valid only for the current document.
 *
 * A call is honoured only with a token issued for the same WebView, and the
 * extension ID and page URL reported to Dart come from the token.
 *
 * Views are keys of type Any (WebViews, held weakly) so this runs in JVM
 * unit tests. Used from the UI thread and WebView's request thread, so all
 * access is synchronized.
 */
internal class ExtensionCallerRegistry(
    private val random: SecureRandom = SecureRandom(),
) {
    enum class Kind { CONTENT_SCRIPT, EXTENSION_PAGE }

    data class Caller(
        val token: String,
        val extensionId: String,
        val pageUrl: String,
        val kind: Kind,
        /**
         * 0: the top document. Otherwise an extension page in a frame (of a
         * web page or another page): WebView can't run script in a frame,
         * so its answers wait in [ViewState.frameReplies] until it asks.
         */
        val frameId: Int = 0,
    )

    /** A call waiting for Dart's answer, routed back to the caller that made it. */
    data class PendingCall(
        val caller: Caller,
        val jsRequestId: String,
    )

    private class ViewState {
        var isolationReady = false

        /** Content-script tokens of the current document, by extension ID. */
        val contentScripts = HashMap<String, Caller>()
        val byToken = HashMap<String, Caller>()

        /** Extension-page tokens, oldest first. */
        val pageTokens = LinkedHashMap<String, Caller>()
        val pending = LinkedHashMap<String, PendingCall>()

        /** Answers for extension pages in frames, by token, as JSON objects. */
        val frameReplies = HashMap<String, MutableList<String>>()
        var nextFrameId = 1
    }

    private val states = WeakHashMap<Any, ViewState>()

    private fun state(view: Any): ViewState = states.getOrPut(view) { ViewState() }

    private fun newToken(): String {
        val bytes = ByteArray(TOKEN_BYTES)
        random.nextBytes(bytes)
        val sb = StringBuilder(TOKEN_BYTES * 2)
        for (b in bytes) {
            val v = b.toInt() and 0xff
            sb.append(HEX[v ushr 4]).append(HEX[v and 0x0f])
        }
        return sb.toString()
    }

    /** The WebView runs the document-start bootstrap, so content scripts can be isolated. */
    fun markIsolationReady(view: Any) {
        synchronized(states) { state(view).isolationReady = true }
    }

    fun isIsolationReady(view: Any): Boolean =
        synchronized(states) { states[view]?.isolationReady == true }

    /**
     * A new top-level document is loading in [view]: the previous document's
     * content scripts, and their unanswered calls, are gone.
     */
    fun newDocument(view: Any) {
        synchronized(states) {
            val s = states[view] ?: return
            for (caller in s.contentScripts.values) s.byToken.remove(caller.token)
            s.contentScripts.clear()
            s.pending.values.removeAll { it.caller.kind == Kind.CONTENT_SCRIPT }
        }
    }

    /** The token for [extensionId]'s content scripts in the current document of [view]. */
    fun contentScriptToken(view: Any, extensionId: String, pageUrl: String): String {
        val extId = extensionId.lowercase(Locale.ROOT)
        synchronized(states) {
            val s = state(view)
            s.contentScripts[extId]?.let { return it.token }
            val caller = Caller(newToken(), extId, pageUrl, Kind.CONTENT_SCRIPT)
            s.contentScripts[extId] = caller
            s.byToken[caller.token] = caller
            return caller.token
        }
    }

    fun contentScriptCaller(view: Any, extensionId: String): Caller? =
        synchronized(states) { states[view]?.contentScripts?.get(extensionId.lowercase(Locale.ROOT)) }

    /**
     * A token for an extension page about to be served as a document in
     * [view]; [inFrame]: as a frame's document, which gets a frame ID.
     */
    fun issuePageToken(view: Any, extensionId: String, pageUrl: String, inFrame: Boolean = false): String {
        synchronized(states) {
            val s = state(view)
            val frameId = if (inFrame) s.nextFrameId++ else 0
            val caller = Caller(newToken(), extensionId.lowercase(Locale.ROOT), pageUrl, Kind.EXTENSION_PAGE, frameId)
            s.pageTokens[caller.token] = caller
            s.byToken[caller.token] = caller
            while (s.pageTokens.size > MAX_PAGE_TOKENS_PER_VIEW) {
                val oldest = s.pageTokens.keys.first()
                s.pageTokens.remove(oldest)
                s.byToken.remove(oldest)
                s.frameReplies.remove(oldest)
            }
            return caller.token
        }
    }

    /** Keeps [replyJson] for the framed page [caller] until it polls. */
    fun queueFrameReply(view: Any, caller: Caller, replyJson: String) {
        synchronized(states) {
            val s = states[view] ?: return
            if (s.byToken[caller.token] == null) return
            val list = s.frameReplies.getOrPut(caller.token) { mutableListOf() }
            list.add(replyJson)
            while (list.size > MAX_PENDING_PER_VIEW) list.removeAt(0)
        }
    }

    /**
     * The answers waiting for the framed page with [token], as a JSON array
     * (empty if the token isn't a framed page's of [view]).
     */
    fun takeFrameReplies(view: Any, token: String?): String {
        val caller = resolve(view, token, Kind.EXTENSION_PAGE) ?: return "[]"
        if (caller.frameId == 0) return "[]"
        val list = synchronized(states) { states[view]?.frameReplies?.remove(caller.token) } ?: return "[]"
        return list.joinToString(",", "[", "]")
    }

    /** The caller [token] stands for, if it was issued for [view] as [kind]. */
    fun resolve(view: Any, token: String?, kind: Kind): Caller? {
        if (token.isNullOrEmpty() || token.length != TOKEN_BYTES * 2) return null
        return synchronized(states) { states[view]?.byToken?.get(token) }?.takeIf { it.kind == kind }
    }

    /**
     * Remembers a call from [caller] and returns the request ID to give Dart.
     * The ID is generated here, so JavaScript cannot pick one that collides
     * with another caller's call.
     */
    fun recordCall(view: Any, caller: Caller, jsRequestId: String): String {
        val id = "rq_" + newToken()
        synchronized(states) {
            val s = state(view)
            s.pending[id] = PendingCall(caller, jsRequestId)
            while (s.pending.size > MAX_PENDING_PER_VIEW) {
                s.pending.remove(s.pending.keys.first())
            }
        }
        return id
    }

    /** The call Dart is answering, if it is still wanted. Each call is answered once. */
    fun takeCall(view: Any, requestId: String): PendingCall? =
        synchronized(states) { states[view]?.pending?.remove(requestId) }

    companion object {
        private const val TOKEN_BYTES = 16
        private const val MAX_PAGE_TOKENS_PER_VIEW = 32
        private const val MAX_PENDING_PER_VIEW = 512
        private val HEX = "0123456789abcdef".toCharArray()

        /**
         * Whether [origin] (as WebView reports a message's source, e.g.
         * "https://a.test") is the origin of [pageUrl]. Default ports count
         * as absent.
         */
        fun isSameOrigin(pageUrl: String, origin: String): Boolean {
            fun parts(u: String): Triple<String, String, Int>? = try {
                val uri = java.net.URI(u.trim())
                val scheme = uri.scheme?.lowercase(Locale.ROOT) ?: return null
                val host = uri.host?.lowercase(Locale.ROOT)?.ifEmpty { null } ?: return null
                val port = when {
                    uri.port != -1 -> uri.port
                    scheme == "https" -> 443
                    scheme == "http" -> 80
                    else -> -1
                }
                Triple(scheme, host, port)
            } catch (_: Exception) {
                null
            }
            val a = parts(pageUrl) ?: return false
            val b = parts(origin) ?: return false
            return a == b
        }

        /** Shared by the asset server, script bridge and WebView controllers. */
        val shared = ExtensionCallerRegistry()
    }
}
