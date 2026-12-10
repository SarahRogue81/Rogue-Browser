package io.github.sarahrogue81.rogue_browser.webview

import android.view.MotionEvent
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** Mouse clicks reach the page only where Flutter shows the WebView on top. */
class MouseButtonGateTest {
    private data class Ev(val action: Int, val mouse: Boolean = true, val name: String = "")

    private val delivered = mutableListOf<String>()
    private val timers = mutableListOf<() -> Unit>()
    private val gate = MouseButtonGate<Ev>(
        isMouse = { it.mouse },
        action = { it.action },
        hold = { it },
        release = {},
        deliver = { delivered.add(it.name) },
        schedule = { _, run -> timers.add(run) },
    )

    private val press = Ev(MotionEvent.ACTION_BUTTON_PRESS, name = "press")
    private val releaseEv = Ev(MotionEvent.ACTION_BUTTON_RELEASE, name = "release")
    private val down = Ev(MotionEvent.ACTION_DOWN, name = "down")
    private val move = Ev(MotionEvent.ACTION_MOVE, name = "move")
    private val up = Ev(MotionEvent.ACTION_UP, name = "up")

    private fun fromFlutter(e: Ev) = gate.onTouchFromFlutter(e) { delivered.add(e.name) }

    private fun runTimers() {
        val t = timers.toList()
        timers.clear()
        t.forEach { it() }
    }

    @Test
    fun aClickOnThePageReachesIt() {
        // The system sends the button events at once; Flutter forwards the
        // touch stream a little later, once it knows the WebView is on top.
        assertTrue(gate.onGenericMotion(press))
        assertTrue(gate.onGenericMotion(releaseEv))
        assertEquals(emptyList<String>(), delivered)
        fromFlutter(down)
        fromFlutter(up)
        assertEquals(listOf("down", "press", "release", "up"), delivered)
        runTimers()
        assertEquals(4, delivered.size)
    }

    @Test
    fun aClickOnFlutterUiOverThePageNeverReachesIt() {
        // A popup's close button: Flutter takes the touch stream itself.
        gate.onGenericMotion(press)
        gate.onGenericMotion(releaseEv)
        runTimers()
        assertEquals(emptyList<String>(), delivered)
        // The next click on the page still works.
        gate.onGenericMotion(press)
        fromFlutter(down)
        gate.onGenericMotion(releaseEv)
        fromFlutter(up)
        assertEquals(listOf("down", "press", "release", "up"), delivered)
    }

    @Test
    fun aDragKeepsItsReleaseAfterItsMoves() {
        gate.onGenericMotion(press)
        fromFlutter(down)
        gate.onGenericMotion(releaseEv)
        fromFlutter(move)
        fromFlutter(move)
        fromFlutter(up)
        assertEquals(listOf("down", "press", "move", "move", "release", "up"), delivered)
    }

    @Test
    fun flutterMayForwardTheDownBeforeThePressArrives() {
        fromFlutter(down)
        gate.onGenericMotion(press)
        gate.onGenericMotion(releaseEv)
        fromFlutter(up)
        assertEquals(listOf("down", "press", "release", "up"), delivered)
    }

    @Test
    fun otherEventsPassAsUsual() {
        assertFalse(gate.onGenericMotion(Ev(MotionEvent.ACTION_HOVER_MOVE)))
        assertFalse(gate.onGenericMotion(Ev(MotionEvent.ACTION_SCROLL)))
        assertFalse(gate.onGenericMotion(Ev(MotionEvent.ACTION_BUTTON_PRESS, mouse = false)))
        fromFlutter(Ev(MotionEvent.ACTION_DOWN, mouse = false, name = "finger"))
        assertEquals(listOf("finger"), delivered)
    }
}
