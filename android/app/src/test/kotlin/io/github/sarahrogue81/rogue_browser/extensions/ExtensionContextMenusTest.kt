package io.github.sarahrogue81.rogue_browser.extensions

import io.github.sarahrogue81.rogue_browser.webview.ExtensionSelectionMenu
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ExtensionContextMenusTest {
    private fun item(
        key: String,
        contexts: List<String> = listOf("page"),
        parentKey: String? = null,
        title: String = key,
        type: String = "normal",
        visible: Boolean = true,
        enabled: Boolean = true,
        patterns: List<String> = emptyList(),
        ext: String = "ext",
    ) = ExtensionContextMenus.Item(ext, key, parentKey, title, type, contexts, enabled, visible, false, patterns)

    private fun keys(items: List<ExtensionContextMenus.Item>, sel: String, editable: Boolean, url: String? = "https://sarah-rogue.me/") =
        ExtensionContextMenus.pick(items, sel, editable, url).map { it.key }

    @Test
    fun contextsMatchAsInChrome() {
        val items = listOf(
            item("page"),
            item("sel", listOf("selection")),
            item("edit", listOf("editable")),
            item("all", listOf("all")),
            item("link", listOf("link")),
        )
        // "page" only when nothing more specific applies.
        assertEquals(listOf("page", "all"), keys(items, "", false))
        assertEquals(listOf("sel", "all"), keys(items, "text", false))
        assertEquals(listOf("edit", "all"), keys(items, "", true))
        assertEquals(listOf("sel", "edit", "all"), keys(items, "text", true))
    }

    @Test
    fun hiddenSeparatorsAndPatterns() {
        val items = listOf(
            item("hidden", listOf("all"), visible = false),
            item("sep", listOf("all"), type = "separator"),
            item("mine", listOf("all"), patterns = listOf("https://sarah-rogue.me/*")),
            item("other", listOf("all"), patterns = listOf("https://other.sarah-rogue.me/*")),
            item("off", listOf("all"), enabled = false),
        )
        assertEquals(listOf("mine", "off"), keys(items, "", false))
        assertFalse(ExtensionContextMenus.pick(items, "", false, "https://sarah-rogue.me/").last().enabled)
        // No page URL: only items without patterns.
        assertEquals(listOf("off"), keys(items, "", false, null))
    }

    @Test
    fun childrenTakeTheirParentsPlace() {
        val items = listOf(
            item("parent", listOf("all")),
            item("a", listOf("selection"), parentKey = "parent"),
            item("b", listOf("page"), parentKey = "parent"),
            item("lonely", listOf("page")),
            // A parent that doesn't match hides its children, as in Chrome.
            item("pageOnly", listOf("page")),
            item("c", listOf("selection"), parentKey = "pageOnly"),
            // Same keys in another extension are other items.
            item("parent", listOf("selection"), ext = "two"),
        )
        assertEquals(listOf("a", "parent"), keys(items, "text", false))
        val shown = ExtensionContextMenus.pick(items, "text", false, "https://sarah-rogue.me/")
        assertEquals("two", shown.last().extensionId)
        // Nothing selected: the page-only parent has no matching child, so it shows itself.
        assertEquals(listOf("b", "lonely", "pageOnly"), keys(items, "", false))
    }

    @Test
    fun titlesTakeTheSelectionAndAreCut() {
        assertEquals("Look up “word”", ExtensionContextMenus.title("Look up “%s”", "word"))
        val long = ExtensionContextMenus.title("Search for %s", "lorem ipsum ".repeat(10))
        assertTrue(long.length <= ExtensionContextMenus.MAX_TITLE_LENGTH)
        assertTrue(long.endsWith("…"))
        assertFalse(long.contains("  "))
    }

    @Test
    fun parsesWhatDartSends() {
        val parsed = ExtensionContextMenus.parse(
            """[{"extensionId":"e","key":"5","parentKey":null,"title":"T","type":"checkbox",
                "contexts":[],"enabled":false,"visible":true,"checked":true,"documentUrlPatterns":["<all_urls>"],
                "iconFile":"/data/ext/icon128.png"}]""",
        ).single()
        assertNull(parsed.parentKey)
        assertEquals(listOf("page"), parsed.contexts)
        assertFalse(parsed.enabled)
        assertTrue(parsed.checked)
        assertEquals(listOf("<all_urls>"), parsed.documentUrlPatterns)
        assertEquals("/data/ext/icon128.png", parsed.iconFile)
        assertEquals("/data/ext/icon128.png", ExtensionContextMenus.pick(listOf(parsed), "", false, "https://sarah-rogue.me/").single().iconFile)
        assertTrue(ExtensionContextMenus.parse("not json").isEmpty())

        ExtensionContextMenus.set("p", """[{"extensionId":"e","key":"k"}]""")
        assertEquals("k", ExtensionContextMenus.itemsFor("p").single().key)
        ExtensionContextMenus.set("p", "[]")
        assertTrue(ExtensionContextMenus.itemsFor("p").isEmpty())
    }

    @Test
    fun readsThePagesAnswer() {
        assertEquals("hi" to true, ExtensionSelectionMenu.parse("\"{\\\"s\\\":\\\"hi\\\",\\\"e\\\":true}\""))
        assertNull(ExtensionSelectionMenu.parse("null"))
    }
}
