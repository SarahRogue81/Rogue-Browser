package io.github.sarahrogue81.rogue_browser.extensions

import org.junit.Assert.assertEquals
import org.junit.Test

class ExtensionI18nSupportTest {
    private val ext = "abcdefghijklmnopabcdefghijklmnop"
    private val i18n = """{"uiLanguage":"en-GB","messages":{"@@extension_id":"$ext","colour":"red"}}"""

    @Test
    fun cssMessagesAreReplacedCaseInsensitively() {
        assertEquals(
            "a { background: url(chrome-extension://$ext/i.png); color: red; }",
            ExtensionI18nSupport.localizeCss(
                "a { background: url(chrome-extension://__MSG_@@extension_id__/i.png); color: __MSG_COLOUR__; }",
                i18n,
            ),
        )
    }

    @Test
    fun replacementStopsAtAnUnknownMessageLikeChromium() {
        assertEquals(
            "red __MSG_nope__ __MSG_colour__",
            ExtensionI18nSupport.localizeCss("__MSG_colour__ __MSG_nope__ __MSG_colour__", i18n),
        )
    }

    @Test
    fun invalidNamesAreSkippedAndMissingDataIsHarmless() {
        assertEquals("__MSG_ x__ red", ExtensionI18nSupport.localizeCss("__MSG_ x__ __MSG_colour__", i18n))
        assertEquals("__MSG_colour__", ExtensionI18nSupport.localizeCss("__MSG_colour__", null))
        assertEquals("__MSG_colour__", ExtensionI18nSupport.localizeCss("__MSG_colour__", "not json"))
        assertEquals("plain", ExtensionI18nSupport.localizeCss("plain", i18n))
    }

    @Test
    fun literalIsSafeToEmbed() {
        assertEquals("{}", ExtensionI18nSupport.literal(null))
        assertEquals("{}", ExtensionI18nSupport.literal("nonsense"))
        assertEquals(false, ExtensionI18nSupport.literal("""{"a":"</script>"}""").contains("</"))
    }
}
