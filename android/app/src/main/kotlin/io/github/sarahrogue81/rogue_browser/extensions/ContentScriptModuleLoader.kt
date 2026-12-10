package io.github.sarahrogue81.rogue_browser.extensions

import android.net.Uri
import java.io.File
import java.util.Locale
import java.util.concurrent.ConcurrentHashMap

/**
 * Answers a content script's module loads (the [ContentScriptBootstrap]
 * `__module` namespace): reads the module from the extension, as Chrome
 * allows it, and turns it into the JavaScript that defines it in the page
 * for that content script only.
 */
object ContentScriptModuleLoader {
    /** Set once by the plugin; the files modules are read from. */
    @Volatile
    internal var assetServer: ExtensionAssetServer? = null

    private data class Cached(val path: String, val modified: Long, val length: Long, val module: JsModuleTransform.Module)

    private val cache = ConcurrentHashMap<String, Cached>()

    sealed class Result {
        /** JavaScript defining the module, to evaluate before answering. */
        data class Defined(val defineJs: String) : Result()
        data class Failed(val error: String) : Result()
    }

    /** Loads [url] for the content scripts of [extensionId] on [pageUrl], holding [token]. */
    fun load(token: String, extensionId: String, pageUrl: String, url: String): Result {
        val ext = extensionId.lowercase(Locale.ROOT)
        val uri = try { Uri.parse(url) } catch (_: Exception) { null }
        if (uri == null || uri.scheme != "chrome-extension" || uri.host?.lowercase(Locale.ROOT) != ext) {
            return Result.Failed("Failed to fetch dynamically imported module: $url")
        }
        val rel = (uri.path ?: "").trimStart('/')
        val file = assetServer?.contentScriptModuleFile(ext, rel, pageUrl)
            ?: return Result.Failed("Failed to fetch dynamically imported module: $url")
        val module = try {
            transform(file)
        } catch (e: JsModuleTransform.SyntaxError) {
            return Result.Failed("SyntaxError in $url: ${e.message}")
        } catch (e: Exception) {
            return Result.Failed("Failed to fetch dynamically imported module: $url")
        }
        val canonicalUrl = "chrome-extension://$ext/$rel"
        return Result.Defined(ContentScriptBootstrap.buildModuleDefineJs(token, canonicalUrl, module))
    }

    private fun transform(file: File): JsModuleTransform.Module {
        val key = file.path
        val modified = file.lastModified()
        val length = file.length()
        cache[key]?.let { if (it.modified == modified && it.length == length) return it.module }
        val module = JsModuleTransform.transformModule(file.readText(Charsets.UTF_8))
        cache[key] = Cached(key, modified, length, module)
        return module
    }
}
