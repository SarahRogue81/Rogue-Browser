package io.github.sarahrogue81.rogue_browser.extensions

import org.json.JSONArray
import org.json.JSONObject

/**
 * The chrome.contextMenus items of each profile's enabled extensions, as Dart
 * last sent them ("setContextMenuItems"), for the menu a page shows over
 * selected or editable text (see webview/ExtensionSelectionMenu).
 */
internal object ExtensionContextMenus {
    /** One item; [key] is Dart's key for it, [parentKey] its parent's. */
    data class Item(
        val extensionId: String,
        val key: String,
        val parentKey: String?,
        val title: String,
        val type: String,
        val contexts: List<String>,
        val enabled: Boolean,
        val visible: Boolean,
        val checked: Boolean,
        val documentUrlPatterns: List<String>,
        /** The extension's own icon file, shown by the item as Chrome does. */
        val iconFile: String? = null,
    )

    /** An item to show, its title with the selection put in. */
    data class Shown(
        val extensionId: String,
        val key: String,
        val title: String,
        val enabled: Boolean,
        val checkable: Boolean,
        val checked: Boolean,
        val iconFile: String? = null,
    )

    /** Chrome's limit for an item's title in the menu (ContextMenuMatcher). */
    const val MAX_TITLE_LENGTH = 75

    @Volatile
    private var byProfile: Map<String, List<Item>> = emptyMap()

    fun set(profileId: String, itemsJson: String) {
        val items = parse(itemsJson)
        synchronized(this) {
            byProfile = if (items.isEmpty()) byProfile - profileId else byProfile + (profileId to items)
        }
    }

    fun itemsFor(profileId: String): List<Item> = byProfile[profileId] ?: emptyList()

    fun parse(json: String): List<Item> {
        val arr = try {
            JSONArray(json)
        } catch (_: Exception) {
            return emptyList()
        }
        val out = ArrayList<Item>(arr.length())
        for (i in 0 until arr.length()) {
            val o = arr.optJSONObject(i) ?: continue
            out += Item(
                extensionId = o.optString("extensionId"),
                key = o.optString("key"),
                parentKey = if (o.isNull("parentKey")) null else o.optString("parentKey"),
                title = o.optString("title"),
                type = o.optString("type", "normal"),
                contexts = strings(o, "contexts").ifEmpty { listOf("page") },
                enabled = o.optBoolean("enabled", true),
                visible = o.optBoolean("visible", true),
                checked = o.optBoolean("checked", false),
                documentUrlPatterns = strings(o, "documentUrlPatterns"),
                iconFile = if (o.isNull("iconFile")) null else o.optString("iconFile").ifEmpty { null },
            )
        }
        return out
    }

    private fun strings(o: JSONObject, name: String): List<String> {
        val a = o.optJSONArray(name) ?: return emptyList()
        return (0 until a.length()).mapNotNull { a.optString(it).takeIf { s -> s.isNotEmpty() } }
    }

    /**
     * The items to show for a menu over [selectionText] (empty when nothing
     * is selected), [editable] text, on [pageUrl]: Chrome's matching
     * (ExtensionContextAndPatternMatch). The menu has no submenus, so a
     * parent's matching children are listed in its place.
     */
    fun pick(items: List<Item>, selectionText: String, editable: Boolean, pageUrl: String?): List<Shown> {
        val keys = items.mapTo(HashSet()) { it.extensionId to it.key }
        val children = items.groupBy { item ->
            item.parentKey?.takeIf { (item.extensionId to it) in keys }?.let { item.extensionId to it }
        }
        val out = ArrayList<Shown>()
        fun walk(item: Item) {
            if (!matches(item, selectionText, editable, pageUrl) || item.type == "separator") return
            val kids = children[item.extensionId to item.key].orEmpty()
                .filter { matches(it, selectionText, editable, pageUrl) && it.type != "separator" }
            if (kids.isNotEmpty()) {
                kids.forEach(::walk)
                return
            }
            out += Shown(
                extensionId = item.extensionId,
                key = item.key,
                title = title(item.title, selectionText),
                enabled = item.enabled,
                checkable = item.type == "checkbox" || item.type == "radio",
                checked = item.checked,
                iconFile = item.iconFile,
            )
        }
        children[null].orEmpty().forEach(::walk)
        return out
    }

    private fun matches(item: Item, selectionText: String, editable: Boolean, pageUrl: String?): Boolean {
        if (!item.visible) return false
        val c = item.contexts
        val hasSelection = selectionText.isNotEmpty()
        val context = "all" in c ||
            (hasSelection && "selection" in c) ||
            (editable && "editable" in c) ||
            (!hasSelection && !editable && "page" in c)
        if (!context) return false
        if (item.documentUrlPatterns.isEmpty()) return true
        val url = pageUrl ?: return false
        return item.documentUrlPatterns.any { ExtensionPatternMatcher.matchesPattern(it, url) }
    }

    /** "%s" becomes the selection; too long a title is cut at a word, as Chrome does. */
    fun title(raw: String, selectionText: String): String {
        val t = raw.replace("%s", selectionText)
        if (t.length <= MAX_TITLE_LENGTH) return t
        val cut = t.lastIndexOf(' ', MAX_TITLE_LENGTH - 1).takeIf { it > 0 } ?: (MAX_TITLE_LENGTH - 1)
        return t.substring(0, cut).trimEnd() + "…"
    }
}
