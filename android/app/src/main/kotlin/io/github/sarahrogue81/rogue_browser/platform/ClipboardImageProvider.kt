package io.github.sarahrogue81.rogue_browser.platform

import android.content.ContentProvider
import android.content.ContentValues
import android.content.Context
import android.database.Cursor
import android.database.MatrixCursor
import android.net.Uri
import android.os.ParcelFileDescriptor
import android.provider.OpenableColumns
import java.io.File

/**
 * Serves the pictures Rogue puts on the clipboard (a QR code's Copy, as
 * Chrome's copies the picture). Android's clipboard holds a picture as a
 * content URI, so the app that pastes reads it from here. Only PNG files
 * in the cache's clipboard folder are served, read-only.
 */
class ClipboardImageProvider : ContentProvider() {
    override fun onCreate(): Boolean = true

    private fun fileFor(uri: Uri): File? {
        val ctx = context ?: return null
        val name = uri.lastPathSegment ?: return null
        if (!NAME.matches(name)) return null
        return File(dir(ctx), name).takeIf { it.isFile }
    }

    override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor? {
        if (mode != "r") throw SecurityException("read-only")
        val file = fileFor(uri) ?: return null
        return ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
    }

    override fun getType(uri: Uri): String? = if (fileFor(uri) != null) "image/png" else null

    override fun query(
        uri: Uri,
        projection: Array<out String>?,
        selection: String?,
        selectionArgs: Array<out String>?,
        sortOrder: String?,
    ): Cursor? {
        val file = fileFor(uri) ?: return null
        val cols = projection ?: arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE)
        return MatrixCursor(cols).apply {
            addRow(cols.map { if (it == OpenableColumns.SIZE) file.length() else file.name })
        }
    }

    override fun insert(uri: Uri, values: ContentValues?): Uri? = null
    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?): Int = 0
    override fun update(uri: Uri, values: ContentValues?, selection: String?, selectionArgs: Array<out String>?): Int = 0

    companion object {
        private val NAME = Regex("[A-Za-z0-9_-]{1,64}\\.png")

        fun authority(context: Context) = "${context.packageName}.clipboard"

        fun dir(context: Context) = File(context.cacheDir, "clipboard").apply { mkdirs() }

        /** Puts [png] on the clipboard as a picture named [fileName] (only the last one is kept). */
        fun copy(context: Context, png: ByteArray, fileName: String) {
            val safe = fileName.substringBeforeLast('.').replace(Regex("[^A-Za-z0-9_-]"), "_").take(60).ifEmpty { "image" } + ".png"
            dir(context).listFiles()?.forEach { it.delete() }
            File(dir(context), safe).writeBytes(png)
            val uri = Uri.Builder().scheme("content").authority(authority(context)).appendPath(safe).build()
            val clipboard = context.getSystemService(Context.CLIPBOARD_SERVICE) as android.content.ClipboardManager
            clipboard.setPrimaryClip(android.content.ClipData.newUri(context.contentResolver, safe, uri))
        }
    }
}
