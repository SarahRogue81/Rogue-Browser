package io.github.sarahrogue81.rogue_browser.webview

import android.content.Context
import android.webkit.WebSettings
import androidx.webkit.UserAgentMetadata
import androidx.webkit.WebSettingsCompat
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature

/**
 * How the browser presents itself to sites, kept consistent the way real
 * Chrome is: the user agent, the User-Agent Client Hints (`Sec-CH-UA*`,
 * `navigator.userAgentData`) and the absence of Android WebView's
 * `X-Requested-With: <package>` header.
 *
 * Google's sign-in refuses browsers whose signals contradict each other or
 * mark them as an embedded WebView ("This browser or app may not be
 * secure"). Before this, every request named the app's package in
 * X-Requested-With, client hints said "Android WebView" while the user
 * agent said desktop Chrome, and the version claimed was a fixed, old 136.
 */
object BrowserIdentity {
    /** Reported if the WebView's version is unknown. */
    const val FALLBACK_CHROME_VERSION = "136.0.7103.0"

    private val versionPattern = Regex("""\d+(\.\d+){1,3}""")

    /** The user agents the app ships, whose Chrome version is a placeholder. */
    private val builtInPattern = Regex(
        """^(Mozilla/5\.0 \([^)]*\) AppleWebKit/537\.36 \(KHTML, like Gecko\) Chrome/)136\.0\.0\.0((?: Mobile)? Safari/537\.36)$""",
    )

    @Volatile private var cachedVersion: String? = null

    /** The full version of Chrome this WebView is ("137.0.7151.89"). */
    fun chromeVersion(context: Context): String {
        cachedVersion?.let { return it }
        val version = try {
            WebViewCompat.getCurrentWebViewPackage(context)?.versionName
        } catch (_: Exception) {
            null
        }?.trim()?.takeIf { versionPattern.matches(it) } ?: FALLBACK_CHROME_VERSION
        cachedVersion = version
        return version
    }

    /**
     * [requested] with the app's built-in user agents brought to [fullVersion]
     * in Chrome's reduced form ("Chrome/137.0.0.0"). A custom user agent the
     * user typed is left as it is.
     */
    fun userAgentFor(requested: String, fullVersion: String): String {
        val match = builtInPattern.matchEntire(requested) ?: return requested
        val major = fullVersion.substringBefore('.')
        return match.groupValues[1] + "$major.0.0.0" + match.groupValues[2]
    }

    /** One brand and its version, as in `Sec-CH-UA-Full-Version-List`. */
    data class Brand(val brand: String, val major: String, val full: String)

    /** The client hints that go with [userAgent], or null if it is not Chrome's. */
    data class Hints(
        val brands: List<Brand>,
        val fullVersion: String,
        val platform: String,
        val platformVersion: String,
        val architecture: String,
        val bitness: Int,
        val mobile: Boolean,
        val model: String,
    )

    /**
     * Chromium's brand list (embedder_support::GenerateBrandVersionList):
     * a GREASE brand, "Chromium" and "Google Chrome", in an order and with
     * a GREASE name and version that depend on the major version.
     */
    fun brandList(major: Int, fullVersion: String): List<Brand> {
        val greaseChars = listOf(" ", "(", ":", "-", ".", "/", ")", ";", "=", "?", "_")
        val greaseVersions = listOf("8", "99", "24")
        val greaseName = "Not" + greaseChars[major % greaseChars.size] + "A" +
            greaseChars[(major + 1) % greaseChars.size] + "Brand"
        val greaseVersion = greaseVersions[major % greaseVersions.size]
        val list = listOf(
            Brand(greaseName, greaseVersion, "$greaseVersion.0.0.0"),
            Brand("Chromium", "$major", fullVersion),
            Brand("Google Chrome", "$major", fullVersion),
        )
        val orders = listOf(
            intArrayOf(0, 1, 2), intArrayOf(0, 2, 1), intArrayOf(1, 0, 2),
            intArrayOf(1, 2, 0), intArrayOf(2, 0, 1), intArrayOf(2, 1, 0),
        )
        val order = orders[major % orders.size]
        val out = arrayOfNulls<Brand>(list.size)
        for (i in list.indices) out[order[i]] = list[i]
        return out.map { it!! }
    }

    /** The client hints real Chrome sends alongside [userAgent]. */
    fun hintsFor(userAgent: String, fullVersion: String): Hints? {
        val uaMajor = Regex("""Chrome/(\d+)\.""").find(userAgent)?.groupValues?.get(1)?.toIntOrNull()
            ?: return null
        // A custom user agent with another major version: report that one.
        val full = if (fullVersion.substringBefore('.') == "$uaMajor") fullVersion else "$uaMajor.0.0.0"
        val brands = brandList(uaMajor, full)
        val mobile = userAgent.contains(" Mobile ")
        return when {
            userAgent.contains("Android") -> {
                val androidVersion = Regex("""Android (\d+(?:\.\d+)*)""").find(userAgent)?.groupValues?.get(1) ?: ""
                Hints(brands, full, "Android", androidVersion, "", 64, mobile, "")
            }
            userAgent.contains("Windows NT") ->
                Hints(brands, full, "Windows", "10.0.0", "x86", 64, false, "")
            userAgent.contains("Macintosh") ->
                Hints(brands, full, "macOS", "14.0.0", if (userAgent.contains("Intel")) "x86" else "arm", 64, false, "")
            userAgent.contains("CrOS") ->
                Hints(brands, full, "Chrome OS", "", "x86", 64, false, "")
            else -> // X11; Linux x86_64: Chrome on Linux sends an empty platform version.
                Hints(brands, full, "Linux", "", "x86", 64, false, "")
        }
    }

    /** Service workers' requests carry X-Requested-With too: turn it off there. */
    fun applyToServiceWorkers() {
        try {
            if (WebViewFeature.isFeatureSupported(WebViewFeature.REQUESTED_WITH_HEADER_ALLOW_LIST)) {
                androidx.webkit.ServiceWorkerControllerCompat.getInstance()
                    .serviceWorkerWebSettings
                    .setRequestedWithHeaderOriginAllowList(emptySet())
            }
        } catch (_: Exception) {
        }
    }

    /**
     * Sets [requested] (brought to this WebView's Chrome version) on
     * [settings], with matching client hints and no X-Requested-With.
     * Returns the user agent set.
     */
    fun apply(settings: WebSettings, requested: String, context: Context): String {
        val version = chromeVersion(context)
        val userAgent = userAgentFor(requested, version)
        settings.userAgentString = userAgent
        try {
            if (WebViewFeature.isFeatureSupported(WebViewFeature.REQUESTED_WITH_HEADER_ALLOW_LIST)) {
                WebSettingsCompat.setRequestedWithHeaderOriginAllowList(settings, emptySet())
            }
            val hints = hintsFor(userAgent, version)
            if (hints != null && WebViewFeature.isFeatureSupported(WebViewFeature.USER_AGENT_METADATA)) {
                WebSettingsCompat.setUserAgentMetadata(
                    settings,
                    UserAgentMetadata.Builder()
                        .setBrandVersionList(
                            hints.brands.map {
                                UserAgentMetadata.BrandVersion.Builder()
                                    .setBrand(it.brand)
                                    .setMajorVersion(it.major)
                                    .setFullVersion(it.full)
                                    .build()
                            },
                        )
                        .setFullVersion(hints.fullVersion)
                        .setPlatform(hints.platform)
                        .setPlatformVersion(hints.platformVersion)
                        .setArchitecture(hints.architecture)
                        .setBitness(hints.bitness)
                        .setMobile(hints.mobile)
                        .setModel(hints.model)
                        .setWow64(false)
                        .build(),
                )
            }
        } catch (_: Exception) {
            // An old WebView: the user agent alone is set.
        }
        return userAgent
    }
}
