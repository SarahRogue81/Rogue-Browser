package io.github.sarahrogue81.rogue_browser.extensions

import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.io.File
import java.nio.file.Files

class ExtensionScriptBridgeFilesTest {
    private lateinit var root: File
    private lateinit var install: File

    @Before
    fun setUp() {
        root = Files.createTempDirectory("rogue_ext_test").toFile()
        install = File(root, "extensions/abc").apply { mkdirs() }
        File(install, "content.js").writeText("console.log(1)")
        File(install, "sub").mkdirs()
        File(install, "sub/x.css").writeText("body{}")
        File(root, "secret.txt").writeText("outside")
        // A sibling dir whose name starts with the install dir's name.
        File(root, "extensions/abc-evil").mkdirs()
        File(root, "extensions/abc-evil/x.js").writeText("evil")
    }

    @After
    fun tearDown() {
        root.deleteRecursively()
    }

    private fun resolve(rel: String) =
        ExtensionScriptBridge.resolveInsideInstallDir(install.path, rel)

    @Test
    fun resolvesFilesInsideInstallDir() {
        assertEquals(File(install, "content.js").canonicalFile, resolve("content.js"))
        assertEquals(File(install, "sub/x.css").canonicalFile, resolve("sub/x.css"))
        // Leading slashes and Windows separators are normalized, not rejected.
        assertNotNull(resolve("/content.js"))
        assertNotNull(resolve("sub\\x.css"))
    }

    @Test
    fun rejectsTraversalAndOddPaths() {
        for (rel in listOf(
            "../../secret.txt",
            "sub/../../../secret.txt",
            "..\\..\\secret.txt",
            "../abc-evil/x.js",
            "content.js\u0000.png",
            "",
            "   ",
            "sub", // a directory, not a file
            "missing.js",
        )) {
            assertNull("should reject '$rel'", resolve(rel))
        }
    }

    @Test
    fun rejectsSymlinkEscapingInstallDir() {
        val link = File(install, "link.js").toPath()
        Files.createSymbolicLink(link, File(root, "secret.txt").toPath())
        assertNull(resolve("link.js"))
    }

    @Test
    fun shimEscapesScriptCloseInManifestAndId() {
        val js = ChromeShimSupport.buildContentScriptWrapperJs(
            extensionId = "id</script><script>alert(1)//",
            manifestJson = """{"name":"</script><script>alert(2)</script>"}""",
            scriptBody = "void 0;",
            idleCallback = false,
            factoryOverride = "",
        )
        assertFalse(js.contains("</script"))
        assertTrue(js.contains("<\\/script"))
    }

    @Test
    fun contentScriptWrapperRemovesTabsBeforeScriptRuns() {
        // Like Chrome, content scripts get no chrome.tabs.
        val js = ChromeShimSupport.buildContentScriptWrapperJs(
            extensionId = "abcdefghijklmnopabcdefghijklmnop",
            manifestJson = "{}",
            scriptBody = "USER_SCRIPT_BODY();",
            idleCallback = true,
            factoryOverride = "",
        )
        val deleteAt = js.indexOf("delete chromeApi.tabs;")
        assertTrue(deleteAt >= 0)
        assertTrue(deleteAt < js.indexOf("USER_SCRIPT_BODY();"))
    }

    @Test
    fun serializeForJsQuotesStrings() {
        assertEquals("null", ExtensionScriptBridge.serializeForJs(null))
        assertEquals("\"a\\\"b\"", ExtensionScriptBridge.serializeForJs("a\"b"))
        assertEquals("3", ExtensionScriptBridge.serializeForJs(3))
        assertEquals("true", ExtensionScriptBridge.serializeForJs(true))
    }
}
