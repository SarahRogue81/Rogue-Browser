package io.github.sarahrogue81.rogue_browser.extensions

import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import io.github.sarahrogue81.rogue_browser.contracts.WebRequestHook
import java.io.ByteArrayInputStream
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.util.Locale
import java.util.concurrent.ConcurrentHashMap

data class DnrHeaderOp(
    val header: String,
    val operation: String,
    val value: String? = null,
)

data class CompiledDnrRule(
    val id: Int,
    val extensionId: String,
    val priority: Int = 1,
    val actionType: String,
    val redirectUrl: String? = null,
    val extensionPath: String? = null,
    val regexSubstitution: String? = null,
    val urlFilter: String? = null,
    val regexFilter: String? = null,
    val compiledUrlRegex: String? = null,
    val isUrlFilterCaseSensitive: Boolean = false,
    val domainType: String? = null,
    val initiatorDomains: List<String> = emptyList(),
    val excludedInitiatorDomains: List<String> = emptyList(),
    val requestDomains: List<String> = emptyList(),
    val excludedRequestDomains: List<String> = emptyList(),
    val resourceTypes: List<String> = emptyList(),
    val excludedResourceTypes: List<String> = emptyList(),
    val requestMethods: List<String> = emptyList(),
    val excludedRequestMethods: List<String> = emptyList(),
    val requestHeaders: List<DnrHeaderOp> = emptyList(),
    val responseHeaders: List<DnrHeaderOp> = emptyList(),
) {
    private val effectiveRegex: Regex? by lazy {
        val patternStr = regexFilter
            ?: compiledUrlRegex?.takeIf { it.isNotEmpty() }
            ?: urlFilter?.let { DnrRequestInterceptor.compileUrlFilterToRegex(it) }
            ?: return@lazy null
        try {
            if (isUrlFilterCaseSensitive) {
                Regex(patternStr)
            } else {
                Regex(patternStr, RegexOption.IGNORE_CASE)
            }
        } catch (_: Exception) {
            null
        }
    }

    private val hasUrlPattern: Boolean
        get() = regexFilter != null ||
            !compiledUrlRegex.isNullOrEmpty() ||
            urlFilter != null

    fun matchesUrl(url: String): Boolean {
        if (!hasUrlPattern) return true
        val regex = effectiveRegex ?: return false
        return regex.containsMatchIn(url)
    }

    fun resolveRedirectUrl(requestUrl: String): String? {
        if (actionType == "upgradeScheme") {
            if (requestUrl.startsWith("http://")) {
                return "https://" + requestUrl.removePrefix("http://")
            }
            if (requestUrl.startsWith("ws://")) {
                return "wss://" + requestUrl.removePrefix("ws://")
            }
            return null
        }
        if (actionType != "redirect") return null
        if (!redirectUrl.isNullOrEmpty()) return redirectUrl
        if (!extensionPath.isNullOrEmpty()) {
            val clean = extensionPath.trimStart('/')
            return "chrome-extension://$extensionId/$clean"
        }
        if (!regexSubstitution.isNullOrEmpty()) {
            val regex = effectiveRegex ?: return null
            val match = regex.find(requestUrl) ?: return null
            return applyRegexSubstitution(regexSubstitution, match)
        }
        return null
    }

    private fun applyRegexSubstitution(template: String, match: MatchResult): String {
        val sb = StringBuilder()
        var i = 0
        while (i < template.length) {
            val ch = template[i]
            if (ch == '\\' && i + 1 < template.length) {
                val next = template[i + 1]
                if (next == '\\') {
                    sb.append('\\')
                    i += 2
                    continue
                }
                val idx = next.digitToIntOrNull()
                if (idx != null) {
                    if (idx < match.groupValues.size) {
                        sb.append(match.groupValues[idx])
                    }
                    i += 2
                    continue
                }
            }
            sb.append(ch)
            i += 1
        }
        return sb.toString()
    }
}

data class DnrMatchResult(
    val rule: CompiledDnrRule,
    val actionType: String,
    val resolvedRedirectUrl: String? = null,
    val requestHeaders: List<DnrHeaderOp> = emptyList(),
    val responseHeaders: List<DnrHeaderOp> = emptyList(),
)

/**
 * Thread-safe, synchronous `declarativeNetRequest` hook evaluated on Android WebView
 * background threads during `shouldInterceptRequest`.
 *
 * Note: Android's `WebViewClient.shouldInterceptRequest` does not expose mutable outgoing
 * request headers on pass-through requests without proxying; `modifyHeaders` rules are
 * evaluated and preserved in [evaluate] for callers/inspectors while pass-through requests
 * return `null`.
 */
class DnrRequestInterceptor(
    var assetServer: ExtensionAssetServer? = null,
) : WebRequestHook {
    private val rulesByProfile = ConcurrentHashMap<String, List<CompiledDnrRule>>()

    fun syncProfileRules(profileId: String, rules: List<CompiledDnrRule>) {
        val sorted = rules.sortedWith(
            compareByDescending<CompiledDnrRule> { it.priority }
                .thenByDescending { actionPrecedenceWeight(it.actionType) }
                .thenBy { it.id },
        )
        rulesByProfile[profileId] = sorted
    }

    fun removeRulesForExtension(extensionId: String, profileId: String? = null) {
        val cleanId = extensionId.lowercase(Locale.ROOT)
        if (profileId != null) {
            rulesByProfile.computeIfPresent(profileId) { _, existing ->
                existing.filterNot { it.extensionId.equals(cleanId, ignoreCase = true) }
            }
        } else {
            for (key in rulesByProfile.keys) {
                rulesByProfile.computeIfPresent(key) { _, existing ->
                    existing.filterNot { it.extensionId.equals(cleanId, ignoreCase = true) }
                }
            }
        }
    }

    fun clear() {
        rulesByProfile.clear()
    }

    fun getRulesForProfile(profileId: String): List<CompiledDnrRule> {
        return rulesByProfile[profileId] ?: emptyList()
    }

    override fun intercept(
        webView: WebView,
        request: WebResourceRequest,
        profileId: String,
    ): WebResourceResponse? {
        val uri = request.url ?: return null
        val scheme = uri.scheme?.lowercase(Locale.ROOT) ?: return null
        if (scheme != "http" && scheme != "https") {
            return null
        }

        val url = uri.toString()
        val method = (request.method ?: "GET").uppercase(Locale.ROOT)
        val resourceType = inferResourceType(request)
        val headers = request.requestHeaders
        val initiatorUrl = headers?.get("Origin")
            ?: headers?.get("origin")
            ?: headers?.get("Referer")
            ?: headers?.get("referer")

        val match = evaluate(
            url = url,
            method = method,
            resourceType = resourceType,
            initiatorUrl = initiatorUrl,
            profileId = profileId,
        ) ?: return null

        return when (match.actionType) {
            "block" -> WebResourceResponse(
                "text/plain",
                "utf-8",
                403,
                "Blocked by extension",
                mapOf("X-Rogue-Dnr" to "block"),
                ByteArrayInputStream(ByteArray(0)),
            )

            "redirect", "upgradeScheme" -> {
                val targetUrl = match.resolvedRedirectUrl ?: return null
                if (targetUrl.startsWith("chrome-extension://")) {
                    assetServer?.serveExtensionUrl(
                        url = targetUrl,
                        isInternalRedirect = true,
                        initiatorUrl = initiatorUrl,
                        isMainFrame = request.isForMainFrame,
                    )
                } else if (request.isForMainFrame) {
                    webView.post { webView.loadUrl(targetUrl) }
                    WebResourceResponse(
                        "text/html",
                        "utf-8",
                        200,
                        "OK",
                        mapOf("X-Rogue-Dnr" to match.actionType),
                        ByteArrayInputStream(ByteArray(0)),
                    )
                } else {
                    proxyExternalRedirect(targetUrl)
                }
            }

            else -> null
        }
    }

    /**
     * Pure Kotlin DNR rule evaluation (no Android [WebView] required).
     */
    fun evaluate(
        url: String,
        method: String = "GET",
        resourceType: String = "other",
        initiatorUrl: String? = null,
        profileId: String,
    ): DnrMatchResult? {
        val rules = rulesByProfile[profileId] ?: return null
        if (rules.isEmpty()) return null

        val normalizedType = resourceType.lowercase(Locale.ROOT)
        val normalizedMethod = method.lowercase(Locale.ROOT)
        val requestHost = extractHost(url)
        val initiatorHost = initiatorUrl?.let { extractHost(it) }

        val matching = rules.filter { rule ->
            matchesRule(
                rule = rule,
                url = url,
                requestHost = requestHost,
                initiatorHost = initiatorHost,
                method = normalizedMethod,
                resourceType = normalizedType,
            )
        }
        if (matching.isEmpty()) return null

        var winningRule: CompiledDnrRule? = null
        var winningAction: String? = null
        var winningRedirect: String? = null
        var allowPriorityThreshold: Int? = null

        for (candidate in matching) {
            if (candidate.actionType == "modifyHeaders") continue
            when (candidate.actionType) {
                "allow", "allowAllRequests" -> {
                    winningRule = candidate
                    winningAction = candidate.actionType
                    allowPriorityThreshold = candidate.priority
                    break
                }

                "block" -> {
                    winningRule = candidate
                    winningAction = "block"
                    break
                }

                "upgradeScheme", "redirect" -> {
                    val target = candidate.resolveRedirectUrl(url)
                    if (target != null) {
                        winningRule = candidate
                        winningAction = candidate.actionType
                        winningRedirect = target
                        break
                    }
                }
            }
        }

        val reqHeaders = mutableListOf<DnrHeaderOp>()
        val respHeaders = mutableListOf<DnrHeaderOp>()
        val headerRules = matching
            .filter {
                it.actionType == "modifyHeaders" &&
                    (allowPriorityThreshold == null || it.priority > allowPriorityThreshold)
            }
            .sortedWith(
                compareBy<CompiledDnrRule> { it.priority }
                    .thenByDescending { it.id },
            )
        for (rule in headerRules) {
            reqHeaders.addAll(rule.requestHeaders)
            respHeaders.addAll(rule.responseHeaders)
        }

        if (winningAction == "allow" || winningAction == "allowAllRequests") {
            return DnrMatchResult(
                rule = winningRule!!,
                actionType = winningAction,
                requestHeaders = reqHeaders,
                responseHeaders = respHeaders,
            )
        }

        val finalRule = winningRule ?: return if (reqHeaders.isNotEmpty() || respHeaders.isNotEmpty()) {
            DnrMatchResult(
                rule = matching.first { it.actionType == "modifyHeaders" },
                actionType = "modifyHeaders",
                requestHeaders = reqHeaders,
                responseHeaders = respHeaders,
            )
        } else {
            null
        }

        return DnrMatchResult(
            rule = finalRule,
            actionType = winningAction!!,
            resolvedRedirectUrl = winningRedirect,
            requestHeaders = reqHeaders,
            responseHeaders = respHeaders,
        )
    }

    private fun matchesRule(
        rule: CompiledDnrRule,
        url: String,
        requestHost: String?,
        initiatorHost: String?,
        method: String,
        resourceType: String,
    ): Boolean {
        if (rule.excludedResourceTypes.any { it.equals(resourceType, ignoreCase = true) }) {
            return false
        }
        if (rule.resourceTypes.isNotEmpty() &&
            rule.resourceTypes.none { it.equals(resourceType, ignoreCase = true) }
        ) {
            return false
        }

        if (rule.excludedRequestMethods.any { it.equals(method, ignoreCase = true) }) {
            return false
        }
        if (rule.requestMethods.isNotEmpty() &&
            rule.requestMethods.none { it.equals(method, ignoreCase = true) }
        ) {
            return false
        }

        if (rule.domainType != null) {
            if (requestHost.isNullOrEmpty()) return false
            val isFirstParty = initiatorHost.isNullOrEmpty() ||
                sameSiteOrSubdomain(requestHost, initiatorHost)
            if (rule.domainType == "firstParty" && !isFirstParty) return false
            if (rule.domainType == "thirdParty" && isFirstParty) return false
        }

        if (rule.excludedInitiatorDomains.isNotEmpty() &&
            !initiatorHost.isNullOrEmpty() &&
            matchesAnyDomain(initiatorHost, rule.excludedInitiatorDomains)
        ) {
            return false
        }
        if (rule.initiatorDomains.isNotEmpty()) {
            if (initiatorHost.isNullOrEmpty() ||
                !matchesAnyDomain(initiatorHost, rule.initiatorDomains)
            ) {
                return false
            }
        }

        if (rule.excludedRequestDomains.isNotEmpty() &&
            !requestHost.isNullOrEmpty() &&
            matchesAnyDomain(requestHost, rule.excludedRequestDomains)
        ) {
            return false
        }
        if (rule.requestDomains.isNotEmpty()) {
            if (requestHost.isNullOrEmpty() ||
                !matchesAnyDomain(requestHost, rule.requestDomains)
            ) {
                return false
            }
        }

        return rule.matchesUrl(url)
    }

    private fun proxyExternalRedirect(targetUrl: String): WebResourceResponse {
        var connection: HttpURLConnection? = null
        return try {
            connection = (URL(targetUrl).openConnection() as HttpURLConnection).apply {
                connectTimeout = 5000
                readTimeout = 5000
                requestMethod = "GET"
                instanceFollowRedirects = true
            }
            val code = connection.responseCode
            val contentType = connection.contentType ?: "application/octet-stream"
            val mimeType = contentType.substringBefore(';').trim()
            val charset = contentType.substringAfter("charset=", "")
                .substringBefore(';')
                .trim()
                .ifEmpty { "utf-8" }
            val stream = if (code in 200..399) {
                connection.inputStream
            } else {
                connection.errorStream ?: ByteArrayInputStream(ByteArray(0))
            }
            val bytes = stream.readBytes()
            WebResourceResponse(
                mimeType,
                charset,
                code,
                connection.responseMessage ?: "OK",
                mapOf("Access-Control-Allow-Origin" to "*"),
                ByteArrayInputStream(bytes),
            )
        } catch (_: IOException) {
            WebResourceResponse(
                "text/plain",
                "utf-8",
                502,
                "Bad Gateway",
                emptyMap(),
                ByteArrayInputStream(ByteArray(0)),
            )
        } finally {
            connection?.disconnect()
        }
    }

    private fun inferResourceType(request: WebResourceRequest): String {
        if (request.isForMainFrame) return "main_frame"

        val headers = request.requestHeaders
        val secFetchDest = (headers?.get("Sec-Fetch-Dest") ?: headers?.get("sec-fetch-dest"))
            ?.lowercase(Locale.ROOT)
        when (secFetchDest) {
            "iframe", "frame", "document" -> return "sub_frame"
            "script" -> return "script"
            "style" -> return "stylesheet"
            "image" -> return "image"
            "font" -> return "font"
            "audio", "video" -> return "media"
            "empty" -> return "xmlhttprequest"
        }

        val accept = (headers?.get("Accept") ?: headers?.get("accept"))
            ?.lowercase(Locale.ROOT) ?: ""
        if (accept.contains("text/css")) return "stylesheet"
        if (accept.contains("javascript")) return "script"
        if (accept.contains("image/")) return "image"
        if (accept.contains("font/")) return "font"
        if (accept.contains("video/") || accept.contains("audio/")) return "media"
        if (accept.contains("application/json")) return "xmlhttprequest"

        val path = request.url?.path?.lowercase(Locale.ROOT) ?: ""
        return when {
            path.endsWith(".js") || path.endsWith(".mjs") -> "script"
            path.endsWith(".css") -> "stylesheet"
            path.endsWith(".png") || path.endsWith(".jpg") || path.endsWith(".jpeg") ||
                path.endsWith(".gif") || path.endsWith(".webp") || path.endsWith(".svg") ||
                path.endsWith(".ico") -> "image"
            path.endsWith(".woff") || path.endsWith(".woff2") ||
                path.endsWith(".ttf") || path.endsWith(".otf") -> "font"
            path.endsWith(".mp4") || path.endsWith(".webm") ||
                path.endsWith(".mp3") || path.endsWith(".ogg") -> "media"
            else -> "other"
        }
    }

    internal fun extractHost(url: String?): String? {
        if (url.isNullOrBlank()) return null
        val trimmed = url.trim()
        val schemeSep = trimmed.indexOf("://")
        if (schemeSep <= 0) return null

        val scheme = trimmed.substring(0, schemeSep)
        val firstSchemeChar = scheme[0]
        if (!firstSchemeChar.isLetter()) return null
        for (i in 1 until scheme.length) {
            val ch = scheme[i]
            if (!ch.isLetterOrDigit() && ch != '+' && ch != '-' && ch != '.') {
                return null
            }
        }

        val authStart = schemeSep + 3
        var authEnd = trimmed.length
        for (i in authStart until trimmed.length) {
            val ch = trimmed[i]
            if (ch == '/' || ch == '?' || ch == '#') {
                authEnd = i
                break
            }
        }
        if (authEnd <= authStart) return null

        var authority = trimmed.substring(authStart, authEnd)
        val atIdx = authority.lastIndexOf('@')
        if (atIdx >= 0) {
            authority = authority.substring(atIdx + 1)
        }
        if (authority.isEmpty()) return null

        val host = if (authority.startsWith('[')) {
            val closeBracket = authority.indexOf(']')
            if (closeBracket <= 1) return null
            if (closeBracket + 1 < authority.length) {
                if (authority[closeBracket + 1] != ':') return null
                val portPart = authority.substring(closeBracket + 2)
                if (portPart.isNotEmpty() && !portPart.all { it in '0'..'9' }) {
                    return null
                }
            }
            val inner = authority.substring(1, closeBracket)
            if (inner.contains('[') || inner.any { it.isWhitespace() }) return null
            inner
        } else {
            if (authority.contains('[') || authority.contains(']')) return null
            val colonIdx = authority.indexOf(':')
            if (colonIdx >= 0) {
                val portPart = authority.substring(colonIdx + 1)
                if (portPart.isNotEmpty() && !portPart.all { it in '0'..'9' }) {
                    return null
                }
                authority.substring(0, colonIdx)
            } else {
                authority
            }
        }

        return host.takeIf { it.isNotEmpty() }?.lowercase(Locale.ROOT)
    }

    private fun normalizeDomain(domain: String): String {
        val lower = domain.trim().lowercase(Locale.ROOT)
        return if (lower.startsWith('[') && lower.endsWith(']') && lower.length > 2) {
            lower.substring(1, lower.length - 1)
        } else {
            lower
        }
    }

    private fun matchesAnyDomain(host: String, domains: List<String>): Boolean {
        val normalizedHost = normalizeDomain(host)
        for (domain in domains) {
            val d = normalizeDomain(domain)
            if (d.isEmpty()) continue
            if (normalizedHost == d || normalizedHost.endsWith(".$d")) return true
        }
        return false
    }

    private fun sameSiteOrSubdomain(a: String, b: String): Boolean {
        return a == b || a.endsWith(".$b") || b.endsWith(".$a")
    }

    private fun actionPrecedenceWeight(actionType: String): Int {
        return when (actionType) {
            "allowAllRequests" -> 5
            "allow" -> 4
            "block" -> 3
            "upgradeScheme" -> 2
            "redirect" -> 1
            else -> 0
        }
    }

    companion object {
        fun compileUrlFilterToRegex(urlFilter: String): String {
            if (urlFilter.isEmpty()) return ".*"

            var start = 0
            var end = urlFilter.length
            val out = StringBuilder()

            if (urlFilter.startsWith("||")) {
                out.append("^[a-zA-Z][a-zA-Z0-9+.-]*://(?:[^/?#@]*@)?(?:[^/?#]*\\.)?")
                start = 2
            } else if (urlFilter.startsWith("|")) {
                out.append('^')
                start = 1
            }

            var anchorEnd = false
            if (end > start && urlFilter[end - 1] == '|') {
                anchorEnd = true
                end -= 1
            }

            for (i in start until end) {
                when (val ch = urlFilter[i]) {
                    '*' -> out.append(".*")
                    '^' -> out.append("(?:[^a-zA-Z0-9_.\\-%]|$)")
                    else -> out.append(ExtensionPatternMatcher.escapeRegexChar(ch))
                }
            }

            if (anchorEnd) {
                out.append('$')
            }
            return out.toString()
        }
    }
}
