package io.github.sarahrogue81.rogue_browser.webview

import android.view.MotionEvent

/**
 * Keeps a mouse click on Flutter's UI from also clicking the page beneath.
 *
 * Chromium makes mousedown and mouseup from `ACTION_BUTTON_PRESS` and
 * `ACTION_BUTTON_RELEASE` (EventForwarder.sendNativeMouseEvent), which
 * Android sends as generic motion events straight to the view under the
 * pointer. In hybrid composition that is the WebView even where a Flutter
 * dialog, menu or extension popup is drawn over it: Flutter's wrapper
 * (FlutterMutatorView) takes only touch events. So clicking a popup's close
 * button also clicked the ad under it.
 *
 * The touch stream does go through Flutter, which gives the WebView a
 * pointer's `ACTION_DOWN` only when the WebView is what's under it. So each
 * button press waits for that: let through once Flutter hands the WebView
 * the press's down, dropped (with its release) if it doesn't within
 * [DECIDE_MS]. A release waits for Flutter's up, so it keeps its place
 * after any moves of a drag.
 *
 * Pure logic over events of type [E], for tests: [isMouse] and [action]
 * read an event, [hold] keeps a copy of one the system will recycle,
 * [release] frees a copy, [deliver] sends one on to the WebView, and
 * [schedule] runs a check later on the same thread.
 */
internal class MouseButtonGate<E : Any>(
    private val isMouse: (E) -> Boolean,
    private val action: (E) -> Int,
    private val hold: (E) -> E,
    private val release: (E) -> Unit,
    private val deliver: (E) -> Unit,
    private val schedule: (delayMs: Long, run: () -> Unit) -> Unit,
) {
    private enum class Decision { UNKNOWN, ALLOW, DENY }

    private val held = ArrayDeque<E>()
    private var decision = Decision.DENY

    /** Flutter gave the WebView a down whose press hasn't come yet. */
    private var downBeforePress = false

    /** Flutter gave the WebView the up for the allowed press. */
    private var upSeen = false
    private var pressSerial = 0

    /** A generic motion event the system sends the WebView. False: pass it on as usual. */
    fun onGenericMotion(event: E): Boolean {
        if (!isMouse(event)) return false
        when (action(event)) {
            MotionEvent.ACTION_BUTTON_PRESS -> {
                if (held.isEmpty()) {
                    upSeen = false
                    if (downBeforePress) {
                        downBeforePress = false
                        decision = Decision.ALLOW
                    } else {
                        decision = Decision.UNKNOWN
                        val serial = ++pressSerial
                        schedule(DECIDE_MS) {
                            if (serial == pressSerial && decision == Decision.UNKNOWN) {
                                decision = Decision.DENY
                                drain()
                            }
                        }
                    }
                }
                held.addLast(hold(event))
                drain()
            }
            MotionEvent.ACTION_BUTTON_RELEASE -> {
                held.addLast(hold(event))
                drain()
            }
            else -> return false
        }
        return true
    }

    /** Flutter hands the WebView a touch-stream event; [pass] delivers it. */
    fun onTouchFromFlutter(event: E, pass: () -> Unit) {
        if (!isMouse(event)) {
            pass()
            return
        }
        when (action(event)) {
            MotionEvent.ACTION_DOWN -> {
                pass()
                if (decision == Decision.UNKNOWN && held.isNotEmpty()) {
                    decision = Decision.ALLOW
                    drain()
                } else {
                    downBeforePress = true
                }
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                upSeen = true
                drain()
                pass()
                downBeforePress = false
            }
            else -> pass()
        }
    }

    private fun drain() {
        while (held.isNotEmpty()) {
            val head = held.first()
            when (decision) {
                Decision.UNKNOWN -> return
                Decision.DENY -> {
                    release(held.removeFirst())
                    continue
                }
                Decision.ALLOW -> {
                    if (action(head) == MotionEvent.ACTION_BUTTON_RELEASE && !upSeen) return
                    held.removeFirst()
                    try {
                        deliver(head)
                    } finally {
                        release(head)
                    }
                }
            }
        }
    }

    companion object {
        /** How long a press waits for Flutter's down before it's dropped. */
        const val DECIDE_MS = 500L
    }
}
