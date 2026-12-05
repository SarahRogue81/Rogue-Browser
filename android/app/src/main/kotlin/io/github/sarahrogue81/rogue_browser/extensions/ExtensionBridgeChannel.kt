package io.github.sarahrogue81.rogue_browser.extensions

import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Flutter `MethodChannel` handler for `rogue_browser/extensions` synchronizing
 * Dart-side MV3 extension state (DNR rules, local assets, content scripts, and
 * manifests) into Kotlin runtime hooks.
 */
class ExtensionBridgeChannel(
    private val dnrInterceptor: DnrRequestInterceptor,
    private val assetServer: ExtensionAssetServer,
    private val scriptBridge: ExtensionScriptBridge,
) : MethodChannel.MethodCallHandler {
    private var channel: MethodChannel? = null

    fun attach(messenger: BinaryMessenger) {
        detach()
        channel = MethodChannel(messenger, CHANNEL_NAME).also {
            it.setMethodCallHandler(this)
        }
    }

    fun detach() {
        channel?.setMethodCallHandler(null)
        channel = null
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

        val chromeFactoryJs = args["chromeApiFactoryJs"] as? String
        if (!chromeFactoryJs.isNullOrEmpty()) {
            assetServer.customChromeApiFactoryJs = chromeFactoryJs
            scriptBridge.customChromeApiFactoryJs = chromeFactoryJs
        }
        val cwsJs = args["cwsInterceptorJs"] as? String
        if (!cwsJs.isNullOrEmpty()) {
            scriptBridge.customCwsInterceptorJs = cwsJs
        }

        val rawExtensions = args["extensions"] as? List<*> ?: emptyList<Any?>()
        val allDnrRules = mutableListOf<CompiledDnrRule>()
        val scriptConfigs = mutableListOf<ProfileExtensionConfig>()

        for (rawExt in rawExtensions) {
            val extMap = rawExt as? Map<*, *> ?: continue
            val extId = extMap["id"] as? String ?: continue
            val name = extMap["name"] as? String ?: extId
            val version = extMap["version"] as? String ?: "1.0.0"
            val installPath = extMap["installPath"] as? String ?: continue
            val manifestJson = extMap["manifestJson"] as? String ?: "{}"

            val webAccessible = parseWebAccessibleRules(extMap["webAccessibleResources"])
            assetServer.registerExtension(
                extensionId = extId,
                installPath = installPath,
                webAccessibleResources = webAccessible,
                manifestJson = manifestJson,
            )

            val contentScripts = parseContentScripts(extMap["contentScripts"])
            scriptConfigs.add(
                ProfileExtensionConfig(
                    id = extId,
                    name = name,
                    version = version,
                    installPath = installPath,
                    manifestJson = manifestJson,
                    contentScripts = contentScripts,
                ),
            )

            val rawDnrRules = extMap["dnrRules"] as? List<*> ?: emptyList<Any?>()
            for (rawRule in rawDnrRules) {
                val ruleMap = rawRule as? Map<*, *> ?: continue
                parseDnrRule(ruleMap, defaultExtensionId = extId)?.let { allDnrRules.add(it) }
            }
        }

        dnrInterceptor.syncProfileRules(profileId, allDnrRules)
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
        val webAccessible = parseWebAccessibleRules(args["webAccessibleResources"])

        assetServer.registerExtension(
            extensionId = extensionId,
            installPath = installPath,
            webAccessibleResources = webAccessible,
            manifestJson = manifestJson,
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
            )
        }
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
