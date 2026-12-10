package io.github.sarahrogue81.rogue_browser.extensions

import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Flutter `MethodChannel` handler for `rogue_browser/extensions` synchronizing
 * Dart-side MV3 extension state (DNR rules, local assets, content scripts, and
 * manifests) into Kotlin runtime hooks.
 */
class ExtensionBridgeChannel internal constructor(
    private val dnrInterceptor: DnrRequestInterceptor,
    private val assetServer: ExtensionAssetServer,
    private val scriptBridge: ExtensionScriptBridge,
    private val backgroundHost: ExtensionBackgroundHost? = null,
    private val context: android.content.Context? = null,
) : MethodChannel.MethodCallHandler {
    private var channel: MethodChannel? = null

    fun attach(messenger: BinaryMessenger) {
        detach()
        channel = MethodChannel(messenger, CHANNEL_NAME).also {
            it.setMethodCallHandler(this)
            WebRequestObserver.sink = { profileId, events ->
                it.invokeMethod("onWebRequestEvents", mapOf("profileId" to profileId, "events" to events))
            }
            DnrActionCounter.sink = { updates ->
                it.invokeMethod("onDnrActionCounts", mapOf("updates" to updates))
            }
            if (context != null) backgroundHost?.attach(context)
        }
    }

    fun detach() {
        channel?.let { backgroundHost?.detach(it) }
        channel?.setMethodCallHandler(null)
        channel = null
        WebRequestObserver.sink = null
        DnrActionCounter.sink = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "syncProfileExtensions" -> {
                handleSyncProfileExtensions(call, result)
            }

            "registerExtensionAssets" -> {
                handleRegisterExtensionAssets(call, result)
            }

            "unregisterExtension" -> {
                handleUnregisterExtension(call, result)
            }

            "putDnrRulesets" -> {
                val list = (call.arguments as? Map<*, *>)?.get("rulesets") as? List<*> ?: emptyList<Any?>()
                // Lists of tens of thousands of rules: parsed off the UI thread.
                dnrParser.execute {
                    for (item in list) {
                        val m = item as? Map<*, *> ?: continue
                        val key = m["key"] as? String ?: continue
                        val extId = m["extensionId"] as? String ?: continue
                        val json = when (val raw = m["rulesJson"]) {
                            is ByteArray -> String(raw, Charsets.UTF_8)
                            is String -> raw
                            else -> "[]"
                        }
                        val rules = parseDnrRulesJson(json, extId)
                        dnrInterceptor.putRuleset(key, DnrRuleset(extId, rules))
                    }
                    mainHandler.post { result.success(null) }
                }
            }

            "setProfileDnrRulesets" -> {
                val a = call.arguments as? Map<*, *>
                val profileId = a?.get("profileId") as? String
                if (profileId == null) {
                    result.error("INVALID_ARGS", "setProfileDnrRulesets requires profileId", null)
                } else {
                    val keys = (a["keys"] as? List<*>)?.filterIsInstance<String>() ?: emptyList()
                    result.success(dnrInterceptor.setProfileRulesets(profileId, keys))
                }
            }

            "setWebRequestObserved" -> {
                val a = call.arguments as? Map<*, *>
                val profileId = a?.get("profileId") as? String
                if (profileId == null) {
                    result.error("INVALID_ARGS", "setWebRequestObserved requires profileId", null)
                } else {
                    WebRequestObserver.setObserved(
                        profileId,
                        (a["events"] as? List<*>)?.filterIsInstance<String>() ?: emptyList(),
                    )
                    result.success(null)
                }
            }

            "setContextMenuItems" -> {
                val a = call.arguments as? Map<*, *>
                val profileId = a?.get("profileId") as? String
                if (profileId == null) {
                    result.error("INVALID_ARGS", "setContextMenuItems requires profileId", null)
                } else {
                    ExtensionContextMenus.set(profileId, (a["itemsJson"] as? String) ?: "[]")
                    result.success(null)
                }
            }

            "fireBackgroundEvent" -> {
                val a = call.arguments as? Map<*, *>
                val profileId = a?.get("profileId") as? String
                val extensionId = a?.get("extensionId") as? String
                val name = a?.get("name") as? String
                if (profileId == null || extensionId == null || name == null) {
                    result.error("INVALID_ARGS", "fireBackgroundEvent requires profileId, extensionId, name", null)
                } else {
                    backgroundHost?.fireEvent(profileId, extensionId, name, (a["argsJson"] as? String) ?: "[]")
                    result.success(backgroundHost != null)
                }
            }

            "dispatchStorageChanged" -> {
                // Every context of the extension: its worker, its pages and
                // its content scripts (see RogueWebViewController).
                val a = call.arguments as? Map<*, *>
                val profileId = a?.get("profileId") as? String
                val extensionId = a?.get("extensionId") as? String
                val area = a?.get("area") as? String
                val changesJson = a?.get("changesJson") as? String
                if (profileId == null || extensionId == null || area == null || changesJson == null) {
                    result.error("INVALID_ARGS", "dispatchStorageChanged requires profileId, extensionId, area, changesJson", null)
                } else {
                    backgroundHost?.storageChanged(profileId, extensionId, area, changesJson)
                    io.github.sarahrogue81.rogue_browser.webview.RogueWebViewController
                        .dispatchStorageChanged(profileId, extensionId, area, changesJson)
                    result.success(null)
                }
            }

            "dispatchBackgroundMessage" -> {
                val a = call.arguments as? Map<*, *>
                val profileId = a?.get("profileId") as? String
                val extensionId = a?.get("extensionId") as? String
                val host = backgroundHost
                if (profileId == null || extensionId == null || host == null) {
                    result.success(mapOf("kind" to "noReceiver"))
                } else {
                    host.dispatchMessage(
                        profileId,
                        extensionId,
                        (a["messageJson"] as? String) ?: "null",
                        (a["senderJson"] as? String) ?: "{}",
                    ) { reply -> result.success(reply) }
                }
            }

            "reloadBackground" -> {
                val a = call.arguments as? Map<*, *>
                val profileId = a?.get("profileId") as? String
                val extensionId = a?.get("extensionId") as? String
                if (profileId != null && extensionId != null) backgroundHost?.reload(profileId, extensionId)
                result.success(null)
            }

            else -> result.notImplemented()
        }
    }

    private fun handleSyncProfileExtensions(call: MethodCall, result: MethodChannel.Result) {
        val args = call.arguments as? Map<*, *>
        val profileId = args?.get("profileId") as? String
        if (profileId.isNullOrEmpty()) {
            result.error("INVALID_ARGS", "syncProfileExtensions requires profileId", null)
            return
        }

        // The chrome API factory is native-only (ChromeShimSupport); Dart no
        // longer supplies one, so the token protocol has a single source.

        val rawExtensions = args["extensions"] as? List<*> ?: emptyList<Any?>()
        val scriptConfigs = mutableListOf<ProfileExtensionConfig>()
        val backgrounds = mutableListOf<BackgroundConfig>()

        for (rawExt in rawExtensions) {
            val extMap = rawExt as? Map<*, *> ?: continue
            val extId = extMap["id"] as? String ?: continue
            val name = extMap["name"] as? String ?: extId
            val version = extMap["version"] as? String ?: "1.0.0"
            val installPath = extMap["installPath"] as? String ?: continue
            val manifestJson = extMap["manifestJson"] as? String ?: "{}"
            val i18nJson = extMap["i18nJson"] as? String

            val webAccessible = parseWebAccessibleRules(extMap["webAccessibleResources"])
            assetServer.registerExtension(
                extensionId = extId,
                installPath = installPath,
                webAccessibleResources = webAccessible,
                manifestJson = manifestJson,
                i18nJson = i18nJson,
            )

            ExtensionBackgroundSupport.workerOf(manifestJson)?.let { (worker, isModule) ->
                val events = (extMap["backgroundEvents"] as? List<*>).orEmpty().mapNotNull { e ->
                    val m = e as? Map<*, *> ?: return@mapNotNull null
                    val name = m["name"] as? String ?: return@mapNotNull null
                    name to ((m["argsJson"] as? String) ?: "[]")
                }
                backgrounds.add(BackgroundConfig(extId, version, installPath, worker, isModule, events))
            }

            val contentScripts = parseContentScripts(extMap["contentScripts"])
            scriptConfigs.add(
                ProfileExtensionConfig(
                    id = extId,
                    name = name,
                    version = version,
                    installPath = installPath,
                    manifestJson = manifestJson,
                    contentScripts = contentScripts,
                    i18nJson = i18nJson,
                ),
            )

        }

        // Only the browser's engine runs workers (an installed web app's
        // engine shares the extensions but not their background).
        val hostChannel = channel
        if (args["hostBackgrounds"] == true && hostChannel != null) {
            backgroundHost?.sync(profileId, backgrounds, hostChannel)
        }
        scriptBridge.replaceProfileExtensions(profileId, scriptConfigs)
        result.success(true)
    }

    private fun handleRegisterExtensionAssets(call: MethodCall, result: MethodChannel.Result) {
        val args = call.arguments as? Map<*, *>
        val extensionId = args?.get("extensionId") as? String
        val installPath = args?.get("installPath") as? String
        if (extensionId.isNullOrEmpty() || installPath.isNullOrEmpty()) {
            result.error(
                "INVALID_ARGS",
                "registerExtensionAssets requires extensionId and installPath",
                null,
            )
            return
        }

        val manifestJson = args["manifestJson"] as? String
        val i18nJson = args["i18nJson"] as? String
        val webAccessible = parseWebAccessibleRules(args["webAccessibleResources"])

        assetServer.registerExtension(
            extensionId = extensionId,
            installPath = installPath,
            webAccessibleResources = webAccessible,
            manifestJson = manifestJson,
            i18nJson = i18nJson,
        )
        if (manifestJson != null) {
            scriptBridge.registerManifest(extensionId, manifestJson)
        }
        result.success(true)
    }

    private fun handleUnregisterExtension(call: MethodCall, result: MethodChannel.Result) {
        val args = call.arguments as? Map<*, *>
        val extensionId = args?.get("extensionId") as? String
        if (extensionId.isNullOrEmpty()) {
            result.error("INVALID_ARGS", "unregisterExtension requires extensionId", null)
            return
        }
        val profileId = args["profileId"] as? String

        if (profileId == null) {
            assetServer.unregisterExtension(extensionId)
        }
        dnrInterceptor.removeRulesForExtension(extensionId, profileId)
        scriptBridge.unregisterExtension(extensionId, profileId)
        if (profileId == null) backgroundHost?.stopExtension(extensionId)
        result.success(true)
    }

    private fun parseWebAccessibleRules(raw: Any?): List<WebAccessibleRule> {
        val list = raw as? List<*> ?: return emptyList()
        return list.mapNotNull { item ->
            val map = item as? Map<*, *> ?: return@mapNotNull null
            WebAccessibleRule(
                resources = stringList(map["resources"]),
                matches = stringList(map["matches"]),
                extensionIds = stringList(map["extensionIds"]),
                useDynamicUrl = map["useDynamicUrl"] as? Boolean ?: false,
            )
        }
    }

    private fun parseContentScripts(raw: Any?): List<ContentScriptConfig> {
        val list = raw as? List<*> ?: return emptyList()
        return list.mapNotNull { item ->
            val map = item as? Map<*, *> ?: return@mapNotNull null
            ContentScriptConfig(
                matches = stringList(map["matches"]),
                excludeMatches = stringList(map["excludeMatches"]),
                jsFiles = stringList(map["jsFiles"]),
                cssFiles = stringList(map["cssFiles"]),
                runAt = map["runAt"] as? String ?: "document_idle",
                allFrames = map["allFrames"] as? Boolean ?: false,
                world = map["world"] as? String ?: "ISOLATED",
            )
        }
    }

    private val dnrParser = java.util.concurrent.Executors.newSingleThreadExecutor()
    private val mainHandler = android.os.Handler(android.os.Looper.getMainLooper())

    /** Rules in Dart's compact JSON (see `compactNativeRule`). */
    internal fun parseDnrRulesJson(json: String, extensionId: String): List<CompiledDnrRule> {
        val array = try { org.json.JSONArray(json) } catch (_: org.json.JSONException) { return emptyList() }
        val rules = ArrayList<CompiledDnrRule>(array.length())
        for (i in 0 until array.length()) {
            val obj = array.optJSONObject(i) ?: continue
            parseDnrRule(jsonToMap(obj), extensionId)?.let { rules.add(it) }
        }
        return rules
    }

    private fun jsonToMap(obj: org.json.JSONObject): Map<String, Any?> {
        val out = HashMap<String, Any?>()
        for (key in obj.keys()) out[key] = jsonValue(obj.opt(key))
        return out
    }

    private fun jsonValue(v: Any?): Any? = when (v) {
        is org.json.JSONObject -> jsonToMap(v)
        is org.json.JSONArray -> List(v.length()) { jsonValue(v.opt(it)) }
        org.json.JSONObject.NULL -> null
        else -> v
    }

    private fun parseDnrRule(map: Map<*, *>, defaultExtensionId: String): CompiledDnrRule? {
        val id = (map["id"] as? Number)?.toInt() ?: return null
        val actionType = map["actionType"] as? String ?: return null
        val extensionId = (map["extensionId"] as? String)?.ifEmpty { defaultExtensionId }
            ?: defaultExtensionId

        return CompiledDnrRule(
            id = id,
            extensionId = extensionId,
            priority = (map["priority"] as? Number)?.toInt() ?: 1,
            actionType = actionType,
            redirectUrl = map["redirectUrl"] as? String,
            extensionPath = map["extensionPath"] as? String,
            regexSubstitution = map["regexSubstitution"] as? String,
            urlFilter = map["urlFilter"] as? String,
            regexFilter = map["regexFilter"] as? String,
            compiledUrlRegex = map["compiledUrlRegex"] as? String,
            isUrlFilterCaseSensitive = map["isUrlFilterCaseSensitive"] as? Boolean ?: false,
            domainType = map["domainType"] as? String,
            initiatorDomains = stringList(map["initiatorDomains"]),
            excludedInitiatorDomains = stringList(map["excludedInitiatorDomains"]),
            requestDomains = stringList(map["requestDomains"]),
            excludedRequestDomains = stringList(map["excludedRequestDomains"]),
            resourceTypes = stringList(map["resourceTypes"]),
            excludedResourceTypes = stringList(map["excludedResourceTypes"]),
            requestMethods = stringList(map["requestMethods"]),
            excludedRequestMethods = stringList(map["excludedRequestMethods"]),
            requestHeaders = parseHeaderOps(map["requestHeaders"]),
            responseHeaders = parseHeaderOps(map["responseHeaders"]),
        )
    }

    private fun parseHeaderOps(raw: Any?): List<DnrHeaderOp> {
        val list = raw as? List<*> ?: return emptyList()
        return list.mapNotNull { item ->
            val map = item as? Map<*, *> ?: return@mapNotNull null
            val header = map["header"] as? String ?: return@mapNotNull null
            val operation = map["operation"] as? String ?: return@mapNotNull null
            DnrHeaderOp(
                header = header,
                operation = operation,
                value = map["value"] as? String,
            )
        }
    }

    private fun stringList(raw: Any?): List<String> {
        val list = raw as? List<*> ?: return emptyList()
        return list.mapNotNull { it?.toString() }
    }

    companion object {
        const val CHANNEL_NAME = "rogue_browser/extensions"
    }
}
