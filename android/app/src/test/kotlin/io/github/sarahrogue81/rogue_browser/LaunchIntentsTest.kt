package io.github.sarahrogue81.rogue_browser

import android.content.Intent
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class LaunchIntentsTest {
    private val view = Intent.ACTION_VIEW
    private val newTask = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK

    @Test
    fun aLinkFromAnotherAppOpens() {
        assertFalse(LaunchIntents.startsPlain(newTask, view, false, "android-app", "com.discord"))
        assertFalse(LaunchIntents.startsPlain(newTask, view, false, null, null))
    }

    @Test
    fun theDesktopPuttingTheWindowBackIsAPlainLaunch() {
        assertTrue(LaunchIntents.startsPlain(newTask, view, false, "android-app", LaunchIntents.SYSTEM_UI))
    }

    @Test
    fun recentsAndRecreationArePlainLaunches() {
        val fromHistory = newTask or Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY
        assertTrue(LaunchIntents.startsPlain(fromHistory, view, false, "android-app", "com.discord"))
        assertTrue(LaunchIntents.startsPlain(newTask, view, true, null, null))
    }

    @Test
    fun aReferrerThatOnlyLooksLikeSystemUiDoesNotCount() {
        assertFalse(LaunchIntents.startsPlain(newTask, view, false, "https", LaunchIntents.SYSTEM_UI))
        assertFalse(LaunchIntents.startsPlain(newTask, Intent.ACTION_MAIN, false, "android-app", "com.example"))
    }
}
