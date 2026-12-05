package io.github.sarahrogue81.rogue_browser.downloads

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.util.Base64
import android.webkit.CookieManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.io.FileInputStream
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.URL
import java.time.Instant
import java.util.concurrent.ConcurrentHashMap

class SafDownloadManager(
    context: Context,
    messenger: BinaryMessenger,
    initialActivity: Activity? = null,
) : MethodChannel.MethodCallHandler,
    EventChannel.StreamHandler,
    PluginRegistry.ActivityResultListener {

    private val appContext = context.applicationContext
    private val prefs = appContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
    private val mainHandler = Handler(Looper.getMainLooper())
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    private val methodChannel = MethodChannel(messenger, METHOD_CHANNEL_NAME)
    private val eventChannel = EventChannel(messenger, EVENT_CHANNEL_NAME)

    @Volatile
    private var activity: Activity? = initialActivity

    @Volatile
    private var eventSink: EventChannel.EventSink? = null

    private var pendingTreePickResult: MethodChannel.Result? = null
    private var pendingCreateFileResult: MethodChannel.Result? = null

    private val activeJobs = ConcurrentHashMap<String, Job>()
    private val cancelledIds = ConcurrentHashMap.newKeySet<String>()

    init {
        methodChannel.setMethodCallHandler(this)
        eventChannel.setStreamHandler(this)
    }

    fun attachActivity(activity: Activity?) {
        this.activity = activity
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "pickDownloadTreeUri" -> handlePickDownloadTreeUri(result)
            "getPersistedTreeUri" -> handleGetPersistedTreeUri(result)
            "pickSaveFileUri" -> handlePickSaveFileUri(call, result)
            "startDownload" -> handleStartDownload(call, result)
            "cancelDownload" -> handleCancelDownload(call, result)
            "saveLocalFileToSaf" -> handleSaveLocalFileToSaf(call, result)
            "saveBytesToSaf" -> handleSaveBytesToSaf(call, result)
            "openUri" -> handleOpenUri(call, result)
            else -> result.notImplemented()
        }
    }

    private fun handlePickDownloadTreeUri(result: MethodChannel.Result) {
        val currentActivity = activity
        if (currentActivity == null) {
            result.error("NO_ACTIVITY", "Cannot open folder picker without an Activity", null)
            return
        }
        pendingTreePickResult?.error("CANCELLED", "Superseded by another folder picker", null)
        pendingTreePickResult = result

        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
            addFlags(
                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                    Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION or
                    Intent.FLAG_GRANT_PREFIX_URI_PERMISSION,
            )
        }
        try {
            currentActivity.startActivityForResult(intent, REQ_PICK_TREE)
        } catch (e: Exception) {
            pendingTreePickResult = null
            result.error("PICKER_FAILED", e.message, null)
        }
    }

    private fun handleGetPersistedTreeUri(result: MethodChannel.Result) {
        val saved = prefs.getString(KEY_TREE_URI, null)
        if (saved.isNullOrBlank()) {
            result.success(null)
            return
        }
        val uri = try {
            Uri.parse(saved)
        } catch (_: Exception) {
            result.success(null)
            return
        }
        val hasPermission = appContext.contentResolver.persistedUriPermissions.any { perm ->
            perm.uri == uri && perm.isWritePermission
        }
        if (!hasPermission) {
            result.success(null)
            return
        }
        result.success(
            mapOf(
                "treeUri" to uri.toString(),
                "displayName" to resolveTreeDisplayName(uri),
            ),
        )
    }

    private fun handlePickSaveFileUri(call: MethodCall, result: MethodChannel.Result) {
        val currentActivity = activity
        if (currentActivity == null) {
            result.error("NO_ACTIVITY", "Cannot open save dialog without an Activity", null)
            return
        }
        val suggestedFileName = call.argument<String>("suggestedFileName") ?: "download"
        val mimeType = call.argument<String>("mimeType")?.takeIf { it.isNotBlank() }
            ?: "application/octet-stream"

        pendingCreateFileResult?.error("CANCELLED", "Superseded by another save dialog", null)
        pendingCreateFileResult = result

        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = mimeType
            putExtra(Intent.EXTRA_TITLE, suggestedFileName)
        }
        try {
            currentActivity.startActivityForResult(intent, REQ_CREATE_FILE)
        } catch (e: Exception) {
            pendingCreateFileResult = null
            result.error("PICKER_FAILED", e.message, null)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        when (requestCode) {
            REQ_PICK_TREE -> {
                val callback = pendingTreePickResult ?: return false
                pendingTreePickResult = null
                if (resultCode != Activity.RESULT_OK || data?.data == null) {
                    callback.success(null)
                    return true
                }
                val treeUri = data.data!!
                val flags = Intent.FLAG_GRANT_READ_URI_PERMISSION or
                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                try {
                    appContext.contentResolver.takePersistableUriPermission(treeUri, flags)
                } catch (_: SecurityException) {
                }
                prefs.edit().putString(KEY_TREE_URI, treeUri.toString()).apply()
                callback.success(
                    mapOf(
                        "treeUri" to treeUri.toString(),
                        "displayName" to resolveTreeDisplayName(treeUri),
                    ),
                )
                return true
            }
            REQ_CREATE_FILE -> {
                val callback = pendingCreateFileResult ?: return false
                pendingCreateFileResult = null
                if (resultCode != Activity.RESULT_OK || data?.data == null) {
                    callback.success(null)
                    return true
                }
                callback.success(data.data!!.toString())
                return true
            }
            else -> return false
        }
    }

    private fun handleStartDownload(call: MethodCall, result: MethodChannel.Result) {
        val downloadId = call.argument<String>("downloadId")
        val profileId = call.argument<String>("profileId") ?: "default"
        val url = call.argument<String>("url")
        val fileName = call.argument<String>("fileName") ?: "download"
        val mimeType = call.argument<String>("mimeType")?.takeIf { it.isNotBlank() }
            ?: "application/octet-stream"
        val treeUri = call.argument<String>("treeUri")
        val targetFileUri = call.argument<String>("targetFileUri")
        val headers = call.argument<Map<String, String>>("headers") ?: emptyMap()

        if (downloadId.isNullOrBlank() || url.isNullOrBlank()) {
            result.error("INVALID_ARGS", "downloadId and url are required", null)
            return
        }

        cancelledIds.remove(downloadId)
        val startedAt = Instant.now().toString()
        val initialItem = mapOf(
            "id" to downloadId,
            "profileId" to profileId,
            "url" to url,
            "fileName" to fileName,
            "mimeType" to mimeType,
            "targetUri" to targetFileUri,
            "bytesReceived" to 0L,
            "totalBytes" to null,
            "status" to "inProgress",
            "errorMessage" to null,
            "startedAt" to startedAt,
            "completedAt" to null,
        )
        result.success(initialItem)

        val job = scope.launch {
            executeDownload(
                downloadId = downloadId,
                url = url,
                fileName = fileName,
                mimeType = mimeType,
                treeUri = treeUri,
                targetFileUri = targetFileUri,
                headers = headers,
            )
        }
        activeJobs[downloadId] = job
        job.invokeOnCompletion {
            activeJobs.remove(downloadId)
        }
    }

    private fun handleCancelDownload(call: MethodCall, result: MethodChannel.Result) {
        val downloadId = call.argument<String>("downloadId")
        if (!downloadId.isNullOrBlank()) {
            cancelledIds.add(downloadId)
            activeJobs[downloadId]?.cancel()
        }
        result.success(null)
    }

    private fun handleSaveLocalFileToSaf(call: MethodCall, result: MethodChannel.Result) {
        val localPath = call.argument<String>("localPath")
        val fileName = call.argument<String>("fileName")
        val mimeType = call.argument<String>("mimeType")?.takeIf { it.isNotBlank() }
            ?: "application/octet-stream"
        val treeUri = call.argument<String>("treeUri")
        val targetFileUri = call.argument<String>("targetFileUri")

        if (localPath.isNullOrBlank() || fileName.isNullOrBlank()) {
            result.error("INVALID_ARGS", "localPath and fileName are required", null)
            return
        }

        scope.launch {
            try {
                val sourceFile = File(localPath)
                if (!sourceFile.exists()) {
                    withContext(Dispatchers.Main) {
                        result.error("FILE_NOT_FOUND", "Source file does not exist: $localPath", null)
                    }
                    return@launch
                }
                val destination = createTargetDocument(
                    fileName = fileName,
                    mimeType = mimeType,
                    treeUriStr = treeUri,
                    targetFileUriStr = targetFileUri,
                )
                try {
                    FileInputStream(sourceFile).use { input ->
                        writeStreamToDestination(input, destination.uri)
                    }
                    finalizeDestination(destination)
                } catch (e: Exception) {
                    cleanupDestination(destination)
                    throw e
                }
                withContext(Dispatchers.Main) {
                    result.success(destination.uri.toString())
                }
            } catch (e: Exception) {
                withContext(Dispatchers.Main) {
                    result.error("SAVE_FAILED", e.message ?: "Failed to save local file", null)
                }
            }
        }
    }

    private fun handleSaveBytesToSaf(call: MethodCall, result: MethodChannel.Result) {
        val bytes = call.argument<ByteArray>("bytes")
        val fileName = call.argument<String>("fileName")
        val mimeType = call.argument<String>("mimeType")?.takeIf { it.isNotBlank() }
            ?: "application/octet-stream"
        val treeUri = call.argument<String>("treeUri")
        val targetFileUri = call.argument<String>("targetFileUri")

        if (bytes == null || fileName.isNullOrBlank()) {
            result.error("INVALID_ARGS", "bytes and fileName are required", null)
            return
        }

        scope.launch {
            try {
                val destination = createTargetDocument(
                    fileName = fileName,
                    mimeType = mimeType,
                    treeUriStr = treeUri,
                    targetFileUriStr = targetFileUri,
                )
                try {
                    appContext.contentResolver.openOutputStream(destination.uri, "wt")?.use { out ->
                        out.write(bytes)
                        out.flush()
                    } ?: error("Unable to open output stream for ${destination.uri}")
                    finalizeDestination(destination)
                } catch (e: Exception) {
                    cleanupDestination(destination)
                    throw e
                }
                withContext(Dispatchers.Main) {
                    result.success(destination.uri.toString())
                }
            } catch (e: Exception) {
                withContext(Dispatchers.Main) {
                    result.error("SAVE_FAILED", e.message ?: "Failed to save bytes", null)
                }
            }
        }
    }

    private fun handleOpenUri(call: MethodCall, result: MethodChannel.Result) {
        val uriString = call.argument<String>("uri")
        if (uriString.isNullOrBlank()) {
            result.success(false)
            return
        }
        val parsed = try {
            Uri.parse(uriString)
        } catch (_: Exception) {
            result.success(false)
            return
        }
        val mime = appContext.contentResolver.getType(parsed) ?: "*/*"
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(parsed, mime)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        val opened = try {
            (activity ?: appContext).startActivity(intent)
            true
        } catch (_: ActivityNotFoundException) {
            false
        } catch (_: Exception) {
            false
        }
        result.success(opened)
    }

    private suspend fun executeDownload(
        downloadId: String,
        url: String,
        fileName: String,
        mimeType: String,
        treeUri: String?,
        targetFileUri: String?,
        headers: Map<String, String>,
    ) {
        var destination: TargetDestination? = null
        var connection: HttpURLConnection? = null
        try {
            currentCoroutineContext().ensureActive()
            if (cancelledIds.contains(downloadId)) {
                throw CancellationException("Download cancelled")
            }
            if (url.startsWith("data:", ignoreCase = true)) {
                val bytes = decodeDataUri(url)
                destination = createTargetDocument(fileName, mimeType, treeUri, targetFileUri)
                appContext.contentResolver.openOutputStream(destination.uri, "wt")?.use { out ->
                    out.write(bytes)
                    out.flush()
                } ?: error("Unable to open output stream")
                finalizeDestination(destination)
                val total = bytes.size.toLong()
                emitEvent(
                    mapOf(
                        "type" to "onProgress",
                        "downloadId" to downloadId,
                        "bytesReceived" to total,
                        "totalBytes" to total,
                    ),
                )
                emitEvent(
                    mapOf(
                        "type" to "onCompleted",
                        "downloadId" to downloadId,
                        "targetUri" to destination.uri.toString(),
                        "fileName" to fileName,
                        "totalBytes" to total,
                    ),
                )
                return
            }

            connection = openConnectionWithRedirects(url, headers)
            val responseCode = connection.responseCode
            if (responseCode !in 200..299) {
                error("HTTP $responseCode ${connection.responseMessage ?: ""}".trim())
            }

            val contentLength = connection.contentLengthLong.let { if (it > 0) it else null }
            destination = createTargetDocument(fileName, mimeType, treeUri, targetFileUri)

            var bytesReceived = 0L
            var lastNotifyTime = 0L
            val buffer = ByteArray(16 * 1024)

            connection.inputStream.use { input ->
                appContext.contentResolver.openOutputStream(destination.uri, "wt")?.use { output ->
                    while (true) {
                        currentCoroutineContext().ensureActive()
                        if (cancelledIds.contains(downloadId)) {
                            throw CancellationException("Download cancelled")
                        }
                        val read = input.read(buffer)
                        if (read == -1) break
                        output.write(buffer, 0, read)
                        bytesReceived += read

                        val now = System.currentTimeMillis()
                        if (now - lastNotifyTime >= 200L) {
                            lastNotifyTime = now
                            emitEvent(
                                mapOf(
                                    "type" to "onProgress",
                                    "downloadId" to downloadId,
                                    "bytesReceived" to bytesReceived,
                                    "totalBytes" to contentLength,
                                ),
                            )
                        }
                    }
                    output.flush()
                } ?: error("Unable to open destination output stream")
            }

            finalizeDestination(destination)
            emitEvent(
                mapOf(
                    "type" to "onProgress",
                    "downloadId" to downloadId,
                    "bytesReceived" to bytesReceived,
                    "totalBytes" to (contentLength ?: bytesReceived),
                ),
            )
            emitEvent(
                mapOf(
                    "type" to "onCompleted",
                    "downloadId" to downloadId,
                    "targetUri" to destination.uri.toString(),
                    "fileName" to fileName,
                    "totalBytes" to (contentLength ?: bytesReceived),
                ),
            )
        } catch (ce: CancellationException) {
            destination?.let { cleanupDestination(it) }
            emitEvent(
                mapOf(
                    "type" to "onFailed",
                    "downloadId" to downloadId,
                    "errorMessage" to "Download cancelled",
                ),
            )
        } catch (e: Exception) {
            destination?.let { cleanupDestination(it) }
            emitEvent(
                mapOf(
                    "type" to "onFailed",
                    "downloadId" to downloadId,
                    "errorMessage" to (e.message ?: "Download failed"),
                ),
            )
        } finally {
            cancelledIds.remove(downloadId)
            connection?.disconnect()
        }
    }

    private fun openConnectionWithRedirects(
        startUrl: String,
        headers: Map<String, String>,
    ): HttpURLConnection {
        var currentUrl = startUrl
        var redirects = 0
        while (true) {
            val conn = (URL(currentUrl).openConnection() as HttpURLConnection).apply {
                instanceFollowRedirects = false
                connectTimeout = 20_000
                readTimeout = 30_000
                requestMethod = "GET"
                val cookies = try {
                    CookieManager.getInstance().getCookie(currentUrl)
                } catch (_: Exception) {
                    null
                }
                if (!cookies.isNullOrBlank()) {
                    setRequestProperty("Cookie", cookies)
                }
                for ((k, v) in headers) {
                    setRequestProperty(k, v)
                }
            }
            val code = conn.responseCode
            if (code in setOf(301, 302, 303, 307, 308)) {
                val location = conn.getHeaderField("Location")
                conn.disconnect()
                if (location.isNullOrBlank() || redirects >= 5) {
                    error("Too many redirects or missing Location header")
                }
                currentUrl = URL(URL(currentUrl), location).toString()
                redirects++
                continue
            }
            return conn
        }
    }

    private fun decodeDataUri(dataUri: String): ByteArray {
        val commaIndex = dataUri.indexOf(',')
        if (commaIndex == -1) error("Malformed data URI")
        val metadata = dataUri.substring(5, commaIndex)
        val payload = dataUri.substring(commaIndex + 1)
        return if (metadata.endsWith(";base64", ignoreCase = true)) {
            Base64.decode(payload, Base64.DEFAULT)
        } else {
            Uri.decode(payload).toByteArray(Charsets.UTF_8)
        }
    }

    private data class TargetDestination(
        val uri: Uri,
        val isMediaStorePending: Boolean,
        val isUserPickedDocument: Boolean,
    )

    private fun createTargetDocument(
        fileName: String,
        mimeType: String,
        treeUriStr: String?,
        targetFileUriStr: String?,
    ): TargetDestination {
        if (!targetFileUriStr.isNullOrBlank()) {
            return TargetDestination(
                uri = Uri.parse(targetFileUriStr),
                isMediaStorePending = false,
                isUserPickedDocument = true,
            )
        }

        val resolvedTree = treeUriStr?.takeIf { it.isNotBlank() }
            ?: prefs.getString(KEY_TREE_URI, null)
        if (!resolvedTree.isNullOrBlank()) {
            val treeUri = Uri.parse(resolvedTree)
            val parentDocUri = DocumentsContract.buildDocumentUriUsingTree(
                treeUri,
                DocumentsContract.getTreeDocumentId(treeUri),
            )
            val created = DocumentsContract.createDocument(
                appContext.contentResolver,
                parentDocUri,
                mimeType,
                fileName,
            )
            if (created != null) {
                return TargetDestination(
                    uri = created,
                    isMediaStorePending = false,
                    isUserPickedDocument = false,
                )
            }
        }

        val values = ContentValues().apply {
            put(MediaStore.Downloads.DISPLAY_NAME, fileName)
            put(MediaStore.Downloads.MIME_TYPE, mimeType)
            put(MediaStore.Downloads.IS_PENDING, 1)
        }
        val mediaUri = appContext.contentResolver.insert(
            MediaStore.Downloads.EXTERNAL_CONTENT_URI,
            values,
        ) ?: error("Failed to create MediaStore download entry")
        return TargetDestination(
            uri = mediaUri,
            isMediaStorePending = true,
            isUserPickedDocument = false,
        )
    }

    private fun finalizeDestination(destination: TargetDestination) {
        if (destination.isMediaStorePending) {
            val values = ContentValues().apply {
                put(MediaStore.Downloads.IS_PENDING, 0)
            }
            appContext.contentResolver.update(destination.uri, values, null, null)
        }
    }

    private fun cleanupDestination(destination: TargetDestination) {
        if (destination.isUserPickedDocument) return
        try {
            if (destination.isMediaStorePending) {
                appContext.contentResolver.delete(destination.uri, null, null)
            } else {
                DocumentsContract.deleteDocument(appContext.contentResolver, destination.uri)
            }
        } catch (_: Exception) {
        }
    }

    private fun writeStreamToDestination(input: InputStream, uri: Uri) {
        appContext.contentResolver.openOutputStream(uri, "wt")?.use { output ->
            val buffer = ByteArray(16 * 1024)
            while (true) {
                val read = input.read(buffer)
                if (read == -1) break
                output.write(buffer, 0, read)
            }
            output.flush()
        } ?: error("Unable to open output stream for $uri")
    }

    private fun resolveTreeDisplayName(treeUri: Uri): String {
        return try {
            val docUri = DocumentsContract.buildDocumentUriUsingTree(
                treeUri,
                DocumentsContract.getTreeDocumentId(treeUri),
            )
            appContext.contentResolver.query(
                docUri,
                arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME),
                null,
                null,
                null,
            )?.use { cursor ->
                if (cursor.moveToFirst()) {
                    cursor.getString(0)?.takeIf { it.isNotBlank() }
                } else {
                    null
                }
            } ?: treeUri.lastPathSegment ?: treeUri.toString()
        } catch (_: Exception) {
            treeUri.lastPathSegment ?: treeUri.toString()
        }
    }

    private fun emitEvent(payload: Map<String, Any?>) {
        mainHandler.post {
            eventSink?.success(payload)
        }
    }

    fun dispose() {
        methodChannel.setMethodCallHandler(null)
        eventChannel.setStreamHandler(null)
        scope.cancel()
        activeJobs.clear()
        pendingTreePickResult = null
        pendingCreateFileResult = null
    }

    companion object {
        const val METHOD_CHANNEL_NAME = "rogue_browser/downloads"
        const val EVENT_CHANNEL_NAME = "rogue_browser/downloads/events"

        private const val PREFS_NAME = "rogue_browser_downloads"
        private const val KEY_TREE_URI = "saf_tree_uri"
        private const val REQ_PICK_TREE = 42001
        private const val REQ_CREATE_FILE = 42002
    }
}
