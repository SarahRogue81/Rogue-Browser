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
/**
 * A set of DNR rules (a static ruleset, or an extension's dynamic or session
 * rules), indexed like Chromium's URL pattern index: each rule with a
 * `urlFilter` sits under one 5-character piece of its literal text, so a
 * request only checks the rules whose piece is in its URL (and the few with
 * no such piece).
 */
class DnrRuleset(val extensionId: String?, val rules: List<CompiledDnrRule>) {
    private val byGram = HashMap<String, MutableList<CompiledDnrRule>>()
    private val unindexed = ArrayList<CompiledDnrRule>()

    init {
        for (rule in rules) {
            val grams = gramsOf(rule)
            if (grams.isEmpty()) {
                unindexed.add(rule)
                continue
            }
            // The piece shared by the fewest rules so far.
            val best = grams.minBy { byGram[it]?.size ?: 0 }
            byGram.getOrPut(best) { ArrayList(2) }.add(rule)
        }
    }

    /** Adds every rule of this set that might match [lowerUrl] to [out]. */
    fun candidates(lowerUrl: String, out: MutableList<CompiledDnrRule>) {
        out.addAll(unindexed)
        if (byGram.isEmpty() || lowerUrl.length < GRAM) return
        val seen = HashSet<String>()
        for (i in 0..lowerUrl.length - GRAM) {
            val gram = lowerUrl.substring(i, i + GRAM)
            if (seen.add(gram)) byGram[gram]?.let { out.addAll(it) }
        }
    }

    companion object {
        const val GRAM = 5

        /** The 5-character pieces of [rule]'s literal URL text (any case). */
        internal fun gramsOf(rule: CompiledDnrRule): Set<String> {
            if (rule.regexFilter != null) return emptySet()
            var filter = rule.urlFilter ?: return emptySet()
            filter = filter.removePrefix("||").removePrefix("|").removeSuffix("|")
            val grams = HashSet<String>()
            for (segment in filter.lowercase(Locale.ROOT).split('*', '^')) {
                for (i in 0..segment.length - GRAM) grams.add(segment.substring(i, i + GRAM))
            }
            return grams
        }
    }
}

class DnrRequestInterceptor(
    var assetServer: ExtensionAssetServer? = null,
) : WebRequestHook {
    private val rulesetsByProfile = ConcurrentHashMap<String, List<DnrRuleset>>()

    /** Rulesets Dart sent, by key, for profiles to use. */
    private val rulesetCache = ConcurrentHashMap<String, DnrRuleset>()

    /** Replaces [profileId]'s rules with [rules] (any extensions'). */
    fun syncProfileRules(profileId: String, rules: List<CompiledDnrRule>) {
        rulesetsByProfile[profileId] = listOf(DnrRuleset(null, rules))
    }

    /**
     * Keeps [ruleset] as [key]. A key's text up to its last `|` names the
     * ruleset and the rest its version: an older version is dropped.
     */
    fun putRuleset(key: String, ruleset: DnrRuleset) {
        val name = key.substringBeforeLast('|')
        rulesetCache.keys.removeIf { it != key && it.substringBeforeLast('|') == name }
        rulesetCache[key] = ruleset
    }

    /** Sets [profileId]'s rules to the rulesets [keys] name; returns those it lacks. */
    fun setProfileRulesets(profileId: String, keys: List<String>): List<String> {
        val missing = keys.filter { !rulesetCache.containsKey(it) }
        rulesetsByProfile[profileId] = keys.mapNotNull { rulesetCache[it] }
        return missing
    }

    fun removeRulesForExtension(extensionId: String, profileId: String? = null) {
        val cleanId = extensionId.lowercase(Locale.ROOT)
        val keys = if (profileId != null) listOf(profileId) else rulesetsByProfile.keys.toList()
        for (key in keys) {
            rulesetsByProfile.computeIfPresent(key) { _, existing ->
                existing.mapNotNull { set ->
                    when {
                        set.extensionId == null -> DnrRuleset(
                            null,
                            set.rules.filterNot { it.extensionId.equals(cleanId, ignoreCase = true) },
                        )
                        set.extensionId.equals(cleanId, ignoreCase = true) -> null
                        else -> set
                    }
                }
            }
        }
        if (profileId == null) {
            rulesetCache.keys.removeIf { it.startsWith("$cleanId|", ignoreCase = true) }
        }
    }

    fun clear() {
        rulesetsByProfile.clear()
        rulesetCache.clear()
    }

    fun getRulesForProfile(profileId: String): List<CompiledDnrRule> =
        rulesetsByProfile[profileId].orEmpty().flatMap { it.rules }.sortedWith(ruleOrder)

    private val ruleOrder = compareByDescending<CompiledDnrRule> { it.priority }
        .thenByDescending { actionPrecedenceWeight(it.actionType) }
        .thenBy { it.id }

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
        val headers = request.requestHeaders
        val resourceType = inferResourceType(request.isForMainFrame, headers, uri.path)
        val initiatorUrl = initiatorFromHeaders(headers)
        val appTabId = WebRequestObserver.appTabIdOf(webView)
        if (request.isForMainFrame && appTabId != null) {
            DnrActionCounter.onNewPage(profileId, appTabId)
        }

        val match = evaluate(
            url = url,
            method = method,
            resourceType = resourceType,
            initiatorUrl = initiatorUrl,
            profileId = profileId,
        ) ?: return null

        val response = respond(webView, request, match, initiatorUrl)
        // Counted as Chrome counts: an action taken, in a tab.
        val extensionId = match.rule.extensionId
        if (response != null && appTabId != null && extensionId.isNotEmpty()) {
            DnrActionCounter.record(profileId, appTabId, extensionId)
        }
        return response
    }

    private fun respond(
        webView: WebView,
        request: WebResourceRequest,
        match: DnrMatchResult,
        initiatorUrl: String?,
    ): WebResourceResponse? {
        val headers = request.requestHeaders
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
                when (redirectTargetKind(targetUrl, match.rule.extensionId)) {
                    RedirectTarget.OWN_EXTENSION -> assetServer?.serveExtensionUrl(
                        url = targetUrl,
                        isInternalRedirect = true,
                        initiatorUrl = initiatorUrl,
                        isMainFrame = request.isForMainFrame,
                        viewKey = webView,
                        fetchDest = fetchDestFromHeaders(headers),
                    )
                    // Another extension's files: only what it makes web accessible.
                    RedirectTarget.OTHER_EXTENSION -> assetServer?.serveExtensionUrl(
                        url = targetUrl,
                        isInternalRedirect = false,
                        initiatorUrl = initiatorUrl,
                        isMainFrame = request.isForMainFrame,
                        viewKey = webView,
                        fetchDest = fetchDestFromHeaders(headers),
                    )
                    RedirectTarget.WEB -> redirectToWeb(webView, request, targetUrl, match.actionType)
                    // javascript:, data:, file:, intent: ... must never be loaded.
                    RedirectTarget.REJECTED -> null
                }
            }

            else -> null
        }
    }

    private fun redirectToWeb(
        webView: WebView,
        request: WebResourceRequest,
        targetUrl: String,
        actionType: String,
    ): WebResourceResponse {
        if (request.isForMainFrame && request.method.equals("POST", ignoreCase = true)) {
            // Chrome redirects with a 307: the method and body stay. WebView
            // doesn't show the body; the form's report has it, if it came.
            val url = request.url.toString()
            val post = FormPostBodies.take(webView, url, FormPostBodies.WAIT_MS)
            if (post != null) {
                if (post.redirects >= FormPostBodies.MAX_REDIRECTS) {
                    return WebResourceResponse(
                        "text/plain",
                        "utf-8",
                        508,
                        "Too many redirects",
                        mapOf("X-Rogue-Dnr" to actionType),
                        ByteArrayInputStream(ByteArray(0)),
                    )
                }
                val referer = request.requestHeaders.entries
                    .firstOrNull { it.key.equals("Referer", ignoreCase = true) }?.value
                return ExtensionPageLoader.repost(webView, url, targetUrl, post, post.referer ?: referer)
                    .also { it.responseHeaders = it.responseHeaders + ("X-Rogue-Dnr" to actionType) }
            }
        }
        // Without its body a POST can only go on as a GET.
        return if (request.isForMainFrame) {
            ExtensionPageLoader.redirectPage(webView, request.url.toString(), targetUrl)
                .also { it.responseHeaders = it.responseHeaders + ("X-Rogue-Dnr" to actionType) }
        } else {
            proxyExternalRedirect(targetUrl)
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
        val rulesets = rulesetsByProfile[profileId] ?: return null
        if (rulesets.isEmpty()) return null
        val lowerUrl = url.lowercase(Locale.ROOT)
        val rules = ArrayList<CompiledDnrRule>()
        for (set in rulesets) set.candidates(lowerUrl, rules)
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
        val ordered = matching.sortedWith(ruleOrder)

        var winningRule: CompiledDnrRule? = null
        var winningAction: String? = null
        var winningRedirect: String? = null
        var allowPriorityThreshold: Int? = null

        for (candidate in ordered) {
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
        val headerRules = ordered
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
                rule = ordered.first { it.actionType == "modifyHeaders" },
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
            connection = RogueHttp.open(URL(targetUrl)).apply {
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

    internal enum class RedirectTarget { OWN_EXTENSION, OTHER_EXTENSION, WEB, REJECTED }

    companion object {
        /**
         * Where a redirect may go. Like Chrome, only http(s)/ws(s) and
         * extension URLs are valid targets; a `regexSubstitution` built from
         * the request URL must not turn into `javascript:` or `file:`.
         */
        internal fun redirectTargetKind(targetUrl: String, ruleExtensionId: String): RedirectTarget {
            val parts = ExtensionPatternMatcher.splitUrl(targetUrl.trim())
                ?: return RedirectTarget.REJECTED
            val host = parts.host?.lowercase(Locale.ROOT)
            if (host.isNullOrEmpty()) return RedirectTarget.REJECTED
            return when (parts.scheme) {
                "chrome-extension" ->
                    if (host == ruleExtensionId.lowercase(Locale.ROOT)) {
                        RedirectTarget.OWN_EXTENSION
                    } else {
                        RedirectTarget.OTHER_EXTENSION
                    }
                "http", "https", "ws", "wss" -> RedirectTarget.WEB
                else -> RedirectTarget.REJECTED
            }
        }

        /** The request's initiator: its Origin, else its Referer. */
        internal fun initiatorFromHeaders(headers: Map<String, String>?): String? {
            if (headers == null) return null
            return headerValue(headers, "Origin")?.takeIf { !isUnnamedOrigin(it) }
                ?: headerValue(headers, "Referer")?.takeIf { !isUnnamedOrigin(it) }
        }

        /**
         * An origin that names no site: "null", or the bare scheme WebView
         * sends for its chrome-extension pages ("chrome-extension://"),
         * whose origins are opaque to it.
         */
        private fun isUnnamedOrigin(value: String): Boolean {
            val v = value.trim()
            if (v == "null") return true
            val sep = v.indexOf("://")
            return sep > 0 && v.substring(sep + 3).trimEnd('/').isEmpty()
        }

        private fun headerValue(headers: Map<String, String>, name: String): String? =
            headers.entries.firstOrNull { it.key.equals(name, ignoreCase = true) }
                ?.value?.takeIf { it.isNotBlank() }

        /** The request's `Sec-Fetch-Dest`, set by the browser and not forgeable by pages. */
        internal fun fetchDestFromHeaders(headers: Map<String, String>?): String? =
            headers?.let { headerValue(it, "Sec-Fetch-Dest") }

        /** Chrome's DNR resource type, guessed from what WebView exposes. */
        internal fun inferResourceType(
            isForMainFrame: Boolean,
            headers: Map<String, String>?,
            path: String?,
        ): String {
            if (isForMainFrame) return "main_frame"

            val secFetchDest = headers?.let { headerValue(it, "Sec-Fetch-Dest") }
                ?.lowercase(Locale.ROOT)
            when (secFetchDest) {
                "iframe", "frame", "document" -> return "sub_frame"
                "script", "worker", "sharedworker", "serviceworker" -> return "script"
                "style" -> return "stylesheet"
                "image" -> return "image"
                "font" -> return "font"
                "audio", "video", "track" -> return "media"
                "object", "embed" -> return "object"
                "empty" -> return "xmlhttprequest"
            }

            val accept = headers?.let { headerValue(it, "Accept") }
                ?.lowercase(Locale.ROOT) ?: ""
            if (accept.contains("text/css")) return "stylesheet"
            if (accept.contains("javascript")) return "script"
            if (accept.contains("image/")) return "image"
            if (accept.contains("font/")) return "font"
            if (accept.contains("video/") || accept.contains("audio/")) return "media"
            if (accept.contains("application/json")) return "xmlhttprequest"

            val p = path?.lowercase(Locale.ROOT) ?: ""
            return when {
                p.endsWith(".js") || p.endsWith(".mjs") -> "script"
                p.endsWith(".css") -> "stylesheet"
                p.endsWith(".png") || p.endsWith(".jpg") || p.endsWith(".jpeg") ||
                    p.endsWith(".gif") || p.endsWith(".webp") || p.endsWith(".svg") ||
                    p.endsWith(".ico") -> "image"
                p.endsWith(".woff") || p.endsWith(".woff2") ||
                    p.endsWith(".ttf") || p.endsWith(".otf") -> "font"
                p.endsWith(".mp4") || p.endsWith(".webm") ||
                    p.endsWith(".mp3") || p.endsWith(".ogg") -> "media"
                else -> "other"
            }
        }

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
