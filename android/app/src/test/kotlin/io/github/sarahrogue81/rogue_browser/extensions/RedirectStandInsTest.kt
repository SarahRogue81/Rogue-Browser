package io.github.sarahrogue81.rogue_browser.extensions

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class RedirectStandInsTest {
    private val login = "https://languagetool.org/webextension/login?temp_text_id=1"
    private val editor = "https://languagetool.org/editor/new?temp_text_id=1"

    @Test
    fun onlyTheStandInIsSkipped() {
        val view = Any()
        RedirectStandIns.answered(view, login)
        assertTrue(RedirectStandIns.started(view, login))
        assertTrue(RedirectStandIns.isShowing(view, login))
        // The page it moves to is a real one.
        assertFalse(RedirectStandIns.started(view, editor))
        assertFalse(RedirectStandIns.isShowing(view, editor))
        assertFalse(RedirectStandIns.isShowing(view, login))
        // Loading the same URL again, really this time.
        assertFalse(RedirectStandIns.started(view, login))
    }

    @Test
    fun eachWebViewAndUrlIsItsOwn() {
        val a = Any()
        val b = Any()
        RedirectStandIns.answered(a, login)
        assertFalse(RedirectStandIns.started(b, login))
        // Another page started first: the record is dropped.
        assertFalse(RedirectStandIns.started(a, editor))
        assertFalse(RedirectStandIns.started(a, login))
    }

    @Test
    fun aFragmentDoesNotMatter() {
        val view = Any()
        RedirectStandIns.answered(view, login)
        assertTrue(RedirectStandIns.started(view, "$login#top"))
        assertTrue(RedirectStandIns.isShowing(view, "$login#top"))
    }
}
