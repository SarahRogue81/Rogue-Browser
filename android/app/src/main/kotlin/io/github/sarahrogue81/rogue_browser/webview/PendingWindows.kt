package io.github.sarahrogue81.rogue_browser.webview

import android.os.Handler
import android.os.Looper
import java.util.concurrent.atomic.AtomicInteger

/**
 * Windows opened with window.open, waiting for Dart to open a tab for them
 * (the onCreateWindow event carries the ID; the tab's creation params carry
 * it back as `adoptWindowId`). One not adopted in time is disposed.
 * Main thread only.
 */
internal object PendingWindows {
    private const val ADOPT_TIMEOUT_MS = 30_000L

    private val nextId = AtomicInteger(1)
    private val waiting = HashMap<Int, RogueWebViewController>()
    private val handler = Handler(Looper.getMainLooper())

    fun park(controller: RogueWebViewController): Int {
        val id = nextId.getAndIncrement()
        waiting[id] = controller
        handler.postDelayed({ waiting.remove(id)?.dispose() }, ADOPT_TIMEOUT_MS)
        return id
    }

    fun take(id: Int): RogueWebViewController? = waiting.remove(id)
}
