package io.github.sarahrogue81.rogue_browser.webview

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class SelectionSnapshotTest {
    @Test
    fun saveAndRestoreUseTheSameKey() {
        assertTrue(SelectionSnapshot.save("rogue.a").contains("Symbol.for('rogue.a')"))
        assertTrue(SelectionSnapshot.restore("rogue.a").contains("Symbol.for('rogue.a')"))
        assertFalse(SelectionSnapshot.restore("rogue.a").contains("rogue.b"))
    }

    @Test
    fun aKeyCannotBreakOutOfItsString() {
        val js = SelectionSnapshot.save("it's\\")
        assertTrue(js.contains("Symbol.for('it\\'s\\\\')"))
    }

    @Test
    fun restoreRunsOnceAndSkipsADetachedField() {
        val js = SelectionSnapshot.restore("rogue.a")
        assertTrue(js.contains("delete window[key]"))
        assertTrue(js.contains("isConnected"))
    }
}
