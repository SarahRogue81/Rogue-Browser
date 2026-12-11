package io.github.sarahrogue81.rogue_browser

import android.view.MotionEvent
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class TouchpadPointerTest {
    private val finger = MotionEvent.TOOL_TYPE_FINGER
    private val none = MotionEvent.CLASSIFICATION_NONE

    @Test
    fun `a touchpad's cursor event becomes a mouse event`() {
        assertTrue(TouchpadPointer.isTouchpadCursor(true, 1, finger, none))
    }

    @Test
    fun `touches, mice and touchpad gestures are left alone`() {
        // A finger on the screen.
        assertFalse(TouchpadPointer.isTouchpadCursor(false, 1, finger, none))
        // A mouse.
        assertFalse(TouchpadPointer.isTouchpadCursor(true, 1, MotionEvent.TOOL_TYPE_MOUSE, none))
        // Two-finger scrolling and pinching on the touchpad.
        assertFalse(
            TouchpadPointer.isTouchpadCursor(true, 1, finger, MotionEvent.CLASSIFICATION_TWO_FINGER_SWIPE),
        )
        assertFalse(TouchpadPointer.isTouchpadCursor(true, 2, finger, MotionEvent.CLASSIFICATION_PINCH))
    }
}
