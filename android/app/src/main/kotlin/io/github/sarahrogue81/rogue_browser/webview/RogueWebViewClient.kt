package io.github.sarahrogue81.rogue_browser.webview

import android.content.Intent
import android.graphics.Bitmap
import android.net.Uri
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import io.github.sarahrogue81.rogue_browser.contracts.PageLifecycleHook
import io.github.sarahrogue81.rogue_browser.contracts.WebRequestHook
import java.util.regex.Pattern

class RogueWebViewClient(
    private val profileIdProvider: () -> String,
    private val webRequestHookProvider: () -> WebRequestHook?,
    private val pageLifecycleHookProvider: () -> PageLifecycleHook?,
    private val emitEvent: (Map<String, Any?>) -> Unit,
) : WebViewClient() {

    override fun shouldInterceptRequest(
        view: WebView,
        request: WebResourceRequest,
    ): WebResourceResponse? {
        return webRequestHookProvider()?.intercept(view, request, profileIdProvider())
    }

    override fun shouldOverrideUrlLoading(
        view: WebView,
        request: WebResourceRequest,
    ): Boolean {
        val uri = request.url ?: return false
        val url = uri.toString()

        if (isCwsCrxUrl(url)) {
            val extId = extractExtensionId(url) ?: ""
            emitEvent(
                mapOf(
                    "type" to "onCwsInstallRequested",
                    "extensionId" to extId,
                    "crxUrl" to url,
                    "pageUrl" to view.url,
                ),
            )
            return true
        }

        val scheme = uri.scheme?.lowercase() ?: return false
        if (scheme in ALLOWED_INTERNAL_SCHEMES) {
            return false
        }

        return try {
            val intent = if (scheme == "intent") {
                Intent.parseUri(url, Intent.URI_INTENT_SCHEME).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
            } else {
                Intent(Intent.ACTION_VIEW, uri).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
            }
            view.context.startActivity(intent)
            true
        } catch (_: Exception) {
            true
        }
    }

    override fun onPageStarted(view: WebView, url: String?, favicon: Bitmap?) {
        super.onPageStarted(view, url, favicon)
        val resolvedUrl = url ?: ""
        pageLifecycleHookProvider()?.onPageStarted(view, resolvedUrl, profileIdProvider())
        emitEvent(
            mapOf(
                "type" to "onPageStarted",
                "url" to resolvedUrl,
            ),
        )
    }

    override fun onPageFinished(view: WebView, url: String?) {
        super.onPageFinished(view, url)
        val resolvedUrl = url ?: ""
        pageLifecycleHookProvider()?.onPageFinished(view, resolvedUrl, profileIdProvider())

        view.evaluateJavascript(MEDIA_OBSERVER_JS, null)
        if (isCwsWebPage(resolvedUrl)) {
            view.evaluateJavascript(CWS_HOOK_JS, null)
        }

        emitEvent(
            mapOf(
                "type" to "onPageFinished",
                "url" to resolvedUrl,
                "title" to view.title,
                "canGoBack" to view.canGoBack(),
                "canGoForward" to view.canGoForward(),
            ),
        )
    }

    companion object {
        private val ALLOWED_INTERNAL_SCHEMES = setOf(
            "http",
            "https",
            "about",
            "data",
            "blob",
            "javascript",
            "chrome-extension",
        )

        private val CWS_ID_QUERY_PATTERN = Pattern.compile("(?:id%3D|id=)([a-p]{32})")
        private val CWS_ID_GENERIC_PATTERN = Pattern.compile("([a-p]{32})")

        fun isCwsCrxUrl(url: String): Boolean {
            val lower = url.lowercase()
            if (lower.contains("clients2.google.com/service/update2/crx")) {
                return true
            }
            val uri = try {
                Uri.parse(url)
            } catch (_: Exception) {
                return false
            }
            val host = uri.host?.lowercase() ?: ""
            val path = uri.path?.lowercase() ?: ""
            return (host.contains("chromewebstore.google.com") || host.contains("chrome.google.com")) &&
                path.endsWith(".crx")
        }

        fun extractExtensionId(url: String): String? {
            val queryMatcher = CWS_ID_QUERY_PATTERN.matcher(url)
            if (queryMatcher.find()) {
                return queryMatcher.group(1)
            }
            val genericMatcher = CWS_ID_GENERIC_PATTERN.matcher(url)
            if (genericMatcher.find()) {
                return genericMatcher.group(1)
            }
            return null
        }

        internal fun isCwsWebPage(url: String): Boolean {
            val uri = try {
                Uri.parse(url)
            } catch (_: Exception) {
                return false
            }
            val host = uri.host?.lowercase() ?: return false
            return host == "chromewebstore.google.com" ||
                (host == "chrome.google.com" && (uri.path?.startsWith("/webstore") == true))
        }

        private const val MEDIA_OBSERVER_JS = """
            (function() {
              if (window.__rogueMediaObserverInstalled) return;
              window.__rogueMediaObserverInstalled = true;

              function readMediaState() {
                var els = Array.prototype.slice.call(document.querySelectorAll('video, audio'));
                var hasAudio = false;
                var hasVideo = false;
                var isPlaying = false;
                var isMuted = true;
                els.forEach(function(el) {
                  if (el.tagName === 'VIDEO') hasVideo = true;
                  if (el.tagName === 'AUDIO' || el.tagName === 'VIDEO') hasAudio = true;
                  if (!el.paused && !el.ended && el.readyState > 0) {
                    isPlaying = true;
                  }
                  if (!el.muted && el.volume > 0) {
                    isMuted = false;
                  }
                });
                if (els.length === 0) isMuted = false;
                var md = (navigator.mediaSession && navigator.mediaSession.metadata) || null;
                var title = (md && md.title) || document.title || '';
                var artist = (md && md.artist) || location.hostname || '';
                var artworkUrl = (md && md.artwork && md.artwork.length > 0) ? md.artwork[0].src : null;
                return {
                  isPlaying: isPlaying,
                  isMuted: isMuted,
                  hasAudio: hasAudio,
                  hasVideo: hasVideo,
                  title: title,
                  artist: artist,
                  artworkUrl: artworkUrl
                };
              }

              var notifyTimer = null;
              function scheduleNotify() {
                if (notifyTimer) clearTimeout(notifyTimer);
                notifyTimer = setTimeout(function() {
                  try {
                    if (window.__rogueNative && window.__rogueNative.notifyMediaState) {
                      window.__rogueNative.notifyMediaState(JSON.stringify(readMediaState()));
                    }
                  } catch (e) {}
                }, 120);
              }

              window.__rogueMediaControl = function(action) {
                var els = Array.prototype.slice.call(document.querySelectorAll('video, audio'));
                els.forEach(function(el) {
                  try {
                    if (action === 'play') {
                      var p = el.play();
                      if (p && p.catch) p.catch(function(){});
                    } else if (action === 'pause') {
                      el.pause();
                    } else if (action === 'stop') {
                      el.pause();
                      el.currentTime = 0;
                    }
                  } catch (e) {}
                });
                scheduleNotify();
              };

              ['play', 'pause', 'ended', 'volumechange', 'loadedmetadata'].forEach(function(evt) {
                document.addEventListener(evt, scheduleNotify, true);
              });
            })();
        """

        private const val CWS_HOOK_JS = """
            (function() {
              if (window.__rogueCwsHookInstalled) return;
              window.__rogueCwsHookInstalled = true;
              document.addEventListener('click', function(ev) {
                var target = ev.target;
                while (target && target !== document.body) {
                  var tag = (target.tagName || '').toUpperCase();
                  if (tag === 'BUTTON' || target.getAttribute('role') === 'button') {
                    var txt = (target.innerText || target.getAttribute('aria-label') || '').trim().toLowerCase();
                    if (txt.indexOf('add to chrome') !== -1 || txt.indexOf('install') !== -1) {
                      var match = location.pathname.match(/[a-p]{32}/);
                      if (match && window.__rogueNative && window.__rogueNative.requestCwsInstall) {
                        ev.preventDefault();
                        ev.stopPropagation();
                        var extId = match[0];
                        var crxUrl = 'https://clients2.google.com/service/update2/crx?response=redirect&prodversion=136.0.0.0&acceptformat=crx3&x=id%3D' + extId + '%26installsource%3Dondemand%26uc';
                        window.__rogueNative.requestCwsInstall(extId, crxUrl, location.href);
                        return;
                      }
                    }
                  }
                  target = target.parentElement;
                }
              }, true);
            })();
        """
    }
}
