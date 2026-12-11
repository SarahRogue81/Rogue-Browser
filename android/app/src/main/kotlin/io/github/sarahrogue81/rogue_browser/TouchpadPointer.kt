package io.github.sarahrogue81.rogue_browser

import android.view.InputDevice
import android.view.MotionEvent

/**
 * Lets Flutter see a touchpad's buttons.
 *
 * Android sends a touchpad's pointer events (moving the cursor, clicking,
 * click-dragging) from the mouse source, but with a finger tool type. Flutter
 * (AndroidTouchProcessor) takes the tool type to mean a touch and drops the
 * button state, so a two-finger click, the touchpad's right-click, reached
 * Rogue's UI as a plain tap: a tab was selected instead of opening its menu.
 * A mouse's events carry the mouse tool type and kept their buttons.
 *
 * [asMouse] gives such an event the mouse tool type, which is what it is:
 * a cursor event. Swipes with two or more fingers (scrolling, pinching) are
 * classified as gestures and left alone, as are real touches.
 */
internal object TouchpadPointer {
    /** Whether an event with these properties is a touchpad's cursor event. */
    fun isTouchpadCursor(
        fromMouseSource: Boolean,
        pointerCount: Int,
        toolType: Int,
        classification: Int,
    ): Boolean =
        fromMouseSource &&
            pointerCount == 1 &&
            toolType == MotionEvent.TOOL_TYPE_FINGER &&
            classification == MotionEvent.CLASSIFICATION_NONE

    /** A copy of [event] as a mouse event, or null to use [event] as it is. */
    fun asMouse(event: MotionEvent): MotionEvent? {
        if (!isTouchpadCursor(
                event.isFromSource(InputDevice.SOURCE_MOUSE),
                event.pointerCount,
                event.getToolType(0),
                event.classification,
            )
        ) {
            return null
        }
        val properties = MotionEvent.PointerProperties().also {
            event.getPointerProperties(0, it)
            it.toolType = MotionEvent.TOOL_TYPE_MOUSE
        }
        val coords = MotionEvent.PointerCoords().also { event.getPointerCoords(0, it) }
        return MotionEvent.obtain(
            event.downTime,
            event.eventTime,
            event.action,
            1,
            arrayOf(properties),
            arrayOf(coords),
            event.metaState,
            event.buttonState,
            event.xPrecision,
            event.yPrecision,
            event.deviceId,
            event.edgeFlags,
            event.source,
            event.flags,
        )
    }
}
