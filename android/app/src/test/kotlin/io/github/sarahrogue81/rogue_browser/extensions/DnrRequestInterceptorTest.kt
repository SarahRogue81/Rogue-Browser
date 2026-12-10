package io.github.sarahrogue81.rogue_browser.extensions

import io.github.sarahrogue81.rogue_browser.extensions.DnrRequestInterceptor.Companion.inferResourceType
import io.github.sarahrogue81.rogue_browser.extensions.DnrRequestInterceptor.Companion.initiatorFromHeaders
import io.github.sarahrogue81.rogue_browser.extensions.DnrRequestInterceptor.Companion.redirectTargetKind
import io.github.sarahrogue81.rogue_browser.extensions.DnrRequestInterceptor.RedirectTarget
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.io.File

class DnrRequestInterceptorTest {
    private val ext = "abcdefghijklmnopabcdefghijklmnop"
    private val other = "ponmlkjihgfedcbaponmlkjihgfedcba"
    private val profile = "default"

    private lateinit var dnr: DnrRequestInterceptor

    @Before
    fun setUp() {
        dnr = DnrRequestInterceptor()
    }

    private fun rule(
        id: Int,
        action: String,
        urlFilter: String? = null,
        priority: Int = 1,
        extensionId: String = ext,
        block: (CompiledDnrRule) -> CompiledDnrRule = { it },
    ) = block(CompiledDnrRule(id = id, extensionId = extensionId, priority = priority, actionType = action, urlFilter = urlFilter))

    private fun sync(vararg rules: CompiledDnrRule) = dnr.syncProfileRules(profile, rules.toList())

    private fun eval(
        url: String,
        type: String = "script",
        initiator: String? = null,
        method: String = "GET",
    ) = dnr.evaluate(url = url, method = method, resourceType = type, initiatorUrl = initiator, profileId = profile)

    // ---- urlFilter (shared fixture with the Dart compiler) ----

    private fun fixture(name: String): File {
        var dir: File? = File("").absoluteFile
        while (dir != null) {
            val candidate = File(dir, "test/fixtures/$name")
            if (candidate.isFile) return candidate
            dir = dir.parentFile
        }
        error("test/fixtures/$name not found above ${File("").absolutePath}")
    }

    @Test
    fun urlFilterMatchesSharedFixture() {
        val cases = JSONObject(fixture("dnr_url_filter_cases.json").readText()).getJSONArray("cases")
        var checked = 0
        for (i in 0 until cases.length()) {
            val c = cases.getJSONObject(i)
            val filter = c.getString("filter")
            val r = CompiledDnrRule(
                id = 1,
                extensionId = ext,
                actionType = "block",
                urlFilter = filter,
                isUrlFilterCaseSensitive = c.optBoolean("caseSensitive", false),
            )
            val match = c.getJSONArray("match")
            for (j in 0 until match.length()) {
                assertTrue("'$filter' should match ${match.getString(j)}", r.matchesUrl(match.getString(j)))
                checked++
            }
            val noMatch = c.getJSONArray("noMatch")
            for (j in 0 until noMatch.length()) {
                assertFalse("'$filter' should not match ${noMatch.getString(j)}", r.matchesUrl(noMatch.getString(j)))
                checked++
            }
        }
        assertTrue(checked > 20)
    }

    @Test
    fun invalidRegexNeverMatchesAndDoesNotThrow() {
        sync(rule(1, "block") { it.copy(regexFilter = "(unclosed") })
        assertNull(eval("https://x.test/(unclosed"))
    }

    @Test
    fun ruleWithoutUrlConditionMatchesEverything() {
        sync(rule(1, "block") { it.copy(requestDomains = listOf("x.test")) })
        assertEquals("block", eval("https://x.test/anything")?.actionType)
        assertNull(eval("https://y.test/anything"))
    }

    // ---- priorities and action precedence ----

    @Test
    fun higherPriorityWins() {
        sync(
            rule(1, "block", "||ads.test^", priority = 1),
            rule(2, "allow", "||ads.test^", priority = 2),
        )
        assertEquals("allow", eval("https://ads.test/a.js")?.actionType)

        sync(
            rule(1, "block", "||ads.test^", priority = 3),
            rule(2, "allow", "||ads.test^", priority = 2),
        )
        assertEquals("block", eval("https://ads.test/a.js")?.actionType)
    }

    @Test
    fun samePriorityFollowsChromeActionOrder() {
        // allowAllRequests > allow > block > upgradeScheme > redirect
        val redirect = rule(5, "redirect", "ads.test") { it.copy(redirectUrl = "https://safe.test/") }
        val upgrade = rule(4, "upgradeScheme", "ads.test")
        val block = rule(3, "block", "ads.test")
        val allow = rule(2, "allow", "ads.test")

        sync(redirect, upgrade, block, allow)
        assertEquals("allow", eval("http://ads.test/")?.actionType)
        sync(redirect, upgrade, block)
        assertEquals("block", eval("http://ads.test/")?.actionType)
        sync(redirect, upgrade)
        assertEquals("upgradeScheme", eval("http://ads.test/")?.actionType)
        // upgradeScheme does nothing for https, so the redirect applies.
        assertEquals("redirect", eval("https://ads.test/")?.actionType)
    }

    @Test
    fun lowerIdBreaksTies() {
        sync(
            rule(9, "redirect", "x.test") { it.copy(redirectUrl = "https://nine.test/") },
            rule(3, "redirect", "x.test") { it.copy(redirectUrl = "https://three.test/") },
        )
        assertEquals("https://three.test/", eval("https://x.test/")?.resolvedRedirectUrl)
    }

    // ---- conditions ----

    @Test
    fun resourceTypesAndMethods() {
        sync(
            rule(1, "block", "x.test") {
                it.copy(resourceTypes = listOf("script", "image"), excludedRequestMethods = listOf("post"))
            },
        )
        assertEquals("block", eval("https://x.test/a", type = "script")?.actionType)
        assertEquals("block", eval("https://x.test/a", type = "IMAGE")?.actionType)
        assertNull(eval("https://x.test/a", type = "main_frame"))
        assertNull(eval("https://x.test/a", type = "script", method = "POST"))

        sync(rule(1, "block", "x.test") { it.copy(excludedResourceTypes = listOf("main_frame")) })
        assertNull(eval("https://x.test/", type = "main_frame"))
        assertEquals("block", eval("https://x.test/", type = "sub_frame")?.actionType)

        sync(rule(1, "block", "x.test") { it.copy(requestMethods = listOf("post")) })
        assertNull(eval("https://x.test/"))
        assertEquals("block", eval("https://x.test/", method = "POST")?.actionType)
    }

    @Test
    fun requestDomainsMatchSubdomainsOnly() {
        sync(rule(1, "block") { it.copy(requestDomains = listOf("Sarah-rogue.me"), excludedRequestDomains = listOf("ok.sarah-rogue.me")) })
        assertEquals("block", eval("https://sarah-rogue.me/")?.actionType)
        assertEquals("block", eval("https://a.b.SARAH-ROGUE.me/")?.actionType)
        assertNull(eval("https://evil-sarah-rogue.me/"))
        assertNull(eval("https://sarah-rogue.me.evil.net/"))
        assertNull(eval("https://ok.sarah-rogue.me/"))
        assertNull(eval("https://deeper.ok.sarah-rogue.me/"))
        // Userinfo is not the host.
        assertNull(eval("https://sarah-rogue.me@evil.net/"))
    }

    @Test
    fun initiatorDomains() {
        sync(rule(1, "block", "tracker.test") { it.copy(initiatorDomains = listOf("news.test"), excludedInitiatorDomains = listOf("safe.news.test")) })
        assertEquals("block", eval("https://tracker.test/t", initiator = "https://www.news.test/article")?.actionType)
        assertNull(eval("https://tracker.test/t", initiator = "https://other.test/"))
        // A required initiator domain is never satisfied by a missing initiator.
        assertNull(eval("https://tracker.test/t", initiator = null))
        assertNull(eval("https://tracker.test/t", initiator = "https://safe.news.test/"))
    }

    @Test
    fun domainType() {
        sync(rule(1, "block", "cdn.test") { it.copy(domainType = "thirdParty") })
        assertEquals("block", eval("https://cdn.test/a.js", initiator = "https://site.test/")?.actionType)
        assertNull(eval("https://cdn.test/a.js", initiator = "https://cdn.test/"))
        // Known gap: Chrome compares sites (eTLD+1), so static.cdn.test from
        // www.cdn.test is first party there but third party here.
        assertNull(eval("https://cdn.test/a.js", initiator = null))

        sync(rule(1, "block", "cdn.test") { it.copy(domainType = "firstParty") })
        assertEquals("block", eval("https://cdn.test/a.js", initiator = "https://cdn.test/")?.actionType)
        assertNull(eval("https://cdn.test/a.js", initiator = "https://site.test/"))
    }

    // ---- redirects ----

    @Test
    fun redirectTargets() {
        sync(rule(1, "redirect", "a.test") { it.copy(extensionPath = "/blocked.html") })
        assertEquals("chrome-extension://$ext/blocked.html", eval("https://a.test/")?.resolvedRedirectUrl)

        sync(
            rule(1, "redirect") {
                it.copy(regexFilter = "^https://([a-z]+)\\.test/(.*)$", regexSubstitution = "https://\\1.mirror.test/\\2?\\\\\\9")
            },
        )
        // \1 and \2 are groups, \\ is a backslash, \9 (no such group) is empty.
        assertEquals("https://img.mirror.test/x.png?\\", eval("https://img.test/x.png")?.resolvedRedirectUrl)

        sync(rule(1, "upgradeScheme", "a.test"))
        assertEquals("https://a.test/p?q", eval("http://a.test/p?q")?.resolvedRedirectUrl)
        assertNull(eval("https://a.test/p"))
    }

    @Test
    fun redirectTargetKinds() {
        assertEquals(RedirectTarget.WEB, redirectTargetKind("https://safe.test/", ext))
        assertEquals(RedirectTarget.WEB, redirectTargetKind("http://safe.test/", ext))
        assertEquals(RedirectTarget.OWN_EXTENSION, redirectTargetKind("chrome-extension://$ext/x.html", ext))
        assertEquals(RedirectTarget.OWN_EXTENSION, redirectTargetKind("CHROME-EXTENSION://${ext.uppercase()}/x.html", ext))
        assertEquals(RedirectTarget.OTHER_EXTENSION, redirectTargetKind("chrome-extension://$other/options.html", ext))
        for (bad in listOf(
            "javascript:alert(1)",
            "JavaScript://%0aalert(1)",
            "data:text/html,<script>alert(1)</script>",
            "file:///data/data/io.github.sarahrogue81.rogue_browser/shared_prefs/x.xml",
            "intent://scan/#Intent;scheme=zxing;end",
            "content://settings/system",
            "about:blank",
            "https:///nohost",
            "not a url",
            "",
        )) {
            assertEquals("'$bad' must be rejected", RedirectTarget.REJECTED, redirectTargetKind(bad, ext))
        }
    }

    @Test
    fun regexSubstitutionCannotBeSteeredToJavascriptByThePage() {
        // A rule that unwraps ?u= links. The page controls the URL, so it can
        // make the substitution produce any string; the target must be checked.
        sync(rule(1, "redirect") { it.copy(regexFilter = "^https://r\\.test/\\?u=(.*)$", regexSubstitution = "\\1") })
        val target = eval("https://r.test/?u=javascript:alert(document.cookie)", type = "main_frame")?.resolvedRedirectUrl
        assertEquals("javascript:alert(document.cookie)", target)
        assertEquals(RedirectTarget.REJECTED, redirectTargetKind(target!!, ext))
    }

    // ---- modifyHeaders ----

    @Test
    fun modifyHeadersAboveAllowPriorityOnly() {
        val low = rule(10, "modifyHeaders", "x.test", priority = 1) {
            it.copy(requestHeaders = listOf(DnrHeaderOp("X-Low", "set", "1")))
        }
        val high = rule(11, "modifyHeaders", "x.test", priority = 5) {
            it.copy(responseHeaders = listOf(DnrHeaderOp("X-High", "remove")))
        }
        val allow = rule(1, "allow", "x.test", priority = 3)

        sync(low, high, allow)
        val r = eval("https://x.test/")!!
        assertEquals("allow", r.actionType)
        assertTrue(r.requestHeaders.isEmpty())
        assertEquals(listOf("X-High"), r.responseHeaders.map { it.header })

        sync(low, high)
        val onlyHeaders = eval("https://x.test/")!!
        assertEquals("modifyHeaders", onlyHeaders.actionType)
        assertEquals(listOf("X-Low"), onlyHeaders.requestHeaders.map { it.header })
        assertEquals(listOf("X-High"), onlyHeaders.responseHeaders.map { it.header })
    }

    // ---- rule management ----

    @Test
    fun profilesAreIsolatedAndRulesRemovable() {
        dnr.syncProfileRules("work", listOf(rule(1, "block", "x.test")))
        assertNull(eval("https://x.test/"))
        assertEquals("block", dnr.evaluate(url = "https://x.test/", profileId = "work")?.actionType)

        sync(rule(1, "block", "x.test"), rule(2, "block", "y.test", extensionId = other))
        dnr.removeRulesForExtension(ext.uppercase(), profile)
        assertNull(eval("https://x.test/"))
        assertEquals("block", eval("https://y.test/")?.actionType)
        assertEquals("block", dnr.evaluate(url = "https://x.test/", profileId = "work")?.actionType)

        dnr.removeRulesForExtension(ext)
        assertNull(dnr.evaluate(url = "https://x.test/", profileId = "work"))
        dnr.clear()
        assertNull(eval("https://y.test/"))
    }

    // ---- request inspection ----

    @Test
    fun resourceTypeInference() {
        assertEquals("main_frame", inferResourceType(true, mapOf("Sec-Fetch-Dest" to "image"), "/a.png"))
        assertEquals("sub_frame", inferResourceType(false, mapOf("sec-fetch-dest" to "iframe"), "/"))
        assertEquals("script", inferResourceType(false, mapOf("Sec-Fetch-Dest" to "worker"), "/w"))
        assertEquals("xmlhttprequest", inferResourceType(false, mapOf("Sec-Fetch-Dest" to "empty"), "/a.png"))
        assertEquals("stylesheet", inferResourceType(false, mapOf("accept" to "text/css,*/*;q=0.1"), "/x"))
        assertEquals("image", inferResourceType(false, mapOf("Accept" to "image/avif,image/webp"), "/x"))
        assertEquals("script", inferResourceType(false, emptyMap(), "/lib/APP.MJS"))
        assertEquals("font", inferResourceType(false, null, "/f.woff2"))
        assertEquals("other", inferResourceType(false, null, null))
    }

    @Test
    fun initiatorPrefersOriginThenReferer() {
        assertEquals("https://a.test", initiatorFromHeaders(mapOf("origin" to "https://a.test", "Referer" to "https://b.test/")))
        assertEquals("https://b.test/p", initiatorFromHeaders(mapOf("REFERER" to "https://b.test/p")))
        // Opaque origins (sandboxed frames, data: URLs) send "null".
        assertEquals("https://b.test/p", initiatorFromHeaders(mapOf("Origin" to "null", "Referer" to "https://b.test/p")))
        assertNull(initiatorFromHeaders(mapOf("Origin" to "null")))
        // WebView's origin for its chrome-extension pages names no extension.
        assertNull(initiatorFromHeaders(mapOf("Origin" to "chrome-extension://")))
        assertEquals(
            "chrome-extension://abc/p.html",
            initiatorFromHeaders(mapOf("Origin" to "chrome-extension://", "Referer" to "chrome-extension://abc/p.html")),
        )
        assertNull(initiatorFromHeaders(mapOf("Origin" to "chrome-extension://", "Referer" to "chrome-extension://")))
        assertNull(initiatorFromHeaders(mapOf("Origin" to "  ")))
        assertNull(initiatorFromHeaders(null))
    }

    @Test
    fun extractHost() {
        assertEquals("sarah-rogue.me", dnr.extractHost("HTTPS://User:pw@Sarah-rogue.ME:8443/p?q#f"))
        assertEquals("::1", dnr.extractHost("http://[::1]:8080/"))
        assertEquals("evil.net", dnr.extractHost("https://sarah-rogue.me@evil.net/"))
        assertNull(dnr.extractHost("https://sarah-rogue.me:80x/"))
        assertNull(dnr.extractHost("https:///path"))
        assertNull(dnr.extractHost("sarah-rogue.me/path"))
        assertNull(dnr.extractHost("1http://x/"))
        assertNull(dnr.extractHost("http://[::1/"))
        assertNull(dnr.extractHost(null))
    }

    // ---- rulesets: the index, the cache, and Dart's compact rules ----

    @Test
    fun theIndexFindsWhatAFullScanFinds() {
        val filters = listOf(
            "||ads.sarah-rogue.me^", "||Tracker.Test/pixel", "/banner-ad.", "-ad-manager/", ".com/*=bT1zdXY1",
            "|https://sarah-rogue.me/promo|", "ad", "||x.io^", "*/sponsor*/img", "^adsys^",
        )
        val rules = filters.mapIndexed { i, f -> rule(i + 1, "block", f) }
        dnr.syncProfileRules(profile, rules)
        val urls = listOf(
            "https://ads.sarah-rogue.me/x.js", "https://sarah-rogue.me/", "https://tracker.test/PIXEL?1",
            "https://cdn.test/img/banner-ad.png", "https://site.test/x-ad-manager/a", "https://a.com/q?k=bT1zdXY1",
            "https://sarah-rogue.me/promo", "https://sarah-rogue.me/promo/2", "https://x.io/", "https://y.x.io:8/a",
            "https://cdn.test/sponsor/a/img", "https://a.test/adsys/", "https://a.test/load", "https://nothing.test/",
        )
        for (url in urls) {
            val expected = rules.filter { it.matchesUrl(url) }.minByOrNull { it.id }?.id
            assertEquals(url, expected, eval(url)?.rule?.id)
        }
        // Filters too short to index are still checked.
        assertTrue(DnrRuleset.gramsOf(rule(1, "block", "ad")).isEmpty())
        assertEquals(setOf("ads.s"), DnrRuleset.gramsOf(rule(1, "block", "||ADS.S^")))
    }

    @Test
    fun profilesNameCachedRulesetsAndNewVersionsReplaceOld() {
        val static = DnrRuleset(ext, listOf(rule(1, "block", "||ads.test^")))
        val dynamic = DnrRuleset(ext, listOf(rule(1, "allow", "||ads.test/ok", priority = 2)))
        dnr.putRuleset("$ext|s|ads|1.0@1", static)
        assertEquals(listOf("$ext|d|$profile|n.1"), dnr.setProfileRulesets(profile, listOf("$ext|s|ads|1.0@1", "$ext|d|$profile|n.1")))
        assertEquals("block", eval("https://ads.test/ok")?.actionType)

        dnr.putRuleset("$ext|d|$profile|n.1", dynamic)
        assertTrue(dnr.setProfileRulesets(profile, listOf("$ext|s|ads|1.0@1", "$ext|d|$profile|n.1")).isEmpty())
        // Rules from different rulesets compete by priority.
        assertEquals("allow", eval("https://ads.test/ok")?.actionType)
        assertEquals("block", eval("https://ads.test/no")?.actionType)

        // A new version of a ruleset replaces the old one in the cache.
        dnr.putRuleset("$ext|d|$profile|n.2", DnrRuleset(ext, emptyList()))
        assertEquals(listOf("$ext|d|$profile|n.1"), dnr.setProfileRulesets(profile, listOf("$ext|d|$profile|n.1")))

        dnr.setProfileRulesets(profile, listOf("$ext|s|ads|1.0@1", "$ext|d|$profile|n.2"))
        dnr.removeRulesForExtension(ext)
        assertNull(eval("https://ads.test/no"))
        assertEquals(listOf("$ext|s|ads|1.0@1"), dnr.setProfileRulesets(profile, listOf("$ext|s|ads|1.0@1")))
    }

    @Test
    fun dartsCompactRulesParse() {
        val bridge = ExtensionBridgeChannel(DnrRequestInterceptor(), ExtensionAssetServer(), ExtensionScriptBridge())
        val rules = bridge.parseDnrRulesJson(
            """[{"id":2,"actionType":"block","urlFilter":"||ads.test^","resourceTypes":["script"],"priority":3},
               {"id":3,"actionType":"modifyHeaders","regexFilter":"^https://a\\.test/",
                "requestHeaders":[{"header":"x-a","operation":"remove"}]},
               {"actionType":"block"}]""",
            ext,
        )
        assertEquals(2, rules.size)
        assertEquals(ext, rules[0].extensionId)
        assertEquals(3, rules[0].priority)
        assertEquals(listOf("script"), rules[0].resourceTypes)
        assertTrue(rules[0].matchesUrl("https://cdn.ads.test/x.js"))
        assertEquals(1, rules[1].priority)
        assertEquals(listOf(DnrHeaderOp("x-a", "remove")), rules[1].requestHeaders)
        assertTrue(rules[1].matchesUrl("https://a.test/x"))
        assertTrue(bridge.parseDnrRulesJson("not json", ext).isEmpty())
    }
}
