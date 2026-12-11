package io.github.sarahrogue81.rogue_browser.webview

import org.json.JSONArray

/**
 * Chrome's "Mute site": a site's sound is blocked in every tab whose page
 * is from that site, frames from other sites included (the SOUND content
 * setting, keyed by the top frame's origin). WebView has no way to mute a
 * view, so [buildJs], run at document start in every frame, mutes the
 * frame's audio and video elements and suspends its Web Audio while the
 * top frame's origin is in the muted list. A frame finds that origin in
 * `location.ancestorOrigins`.
 *
 * [updateJs], run in the top frame when the list changes, applies the new
 * list there and passes it down to every child frame by `postMessage`.
 * Only media the script muted is unmuted again. Media the script has seen
 * (played, or in the document) follows a change even when it is not in the
 * document, as `new Audio()` is not.
 */
internal object SiteMute {
    fun buildJs(sites: List<String>): String = JS.replace("%SITES%", JSONArray(sites).toString())

    fun updateJs(sites: List<String>): String =
        "window.__rogueMute && window.__rogueMute.update(${JSONArray(sites)});"

    private val JS = """
        (function () {
          if (window.__rogueMute) return;
          var muted = false;
          var forced = new WeakSet();
          // Every media element seen, in the document or not (new Audio()),
          // held weakly, so a change reaches them all.
          var seen = new Set();
          var seenRefs = new WeakMap();
          var suspended = new Set();
          var contexts = [];
          function topOrigin() {
            try {
              var a = location.ancestorOrigins;
              if (a && a.length) return a[a.length - 1];
            } catch (e) {}
            return location.origin;
          }
          function applyTo(el) {
            if (!seenRefs.has(el)) {
              var ref = new WeakRef(el);
              seenRefs.set(el, ref);
              seen.add(ref);
            }
            if (muted) {
              if (!el.muted) { forced.add(el); el.muted = true; }
            } else if (forced.has(el)) {
              forced.delete(el);
              el.muted = false;
            }
          }
          function applyAll() {
            try { document.querySelectorAll('audio,video').forEach(applyTo); } catch (e) {}
            seen.forEach(function (ref) {
              var el = ref.deref();
              if (el) applyTo(el); else seen.delete(ref);
            });
            contexts.forEach(function (c) {
              try {
                if (muted && c.state === 'running') { suspended.add(c); suspendCtx.call(c); }
                else if (!muted && suspended.has(c)) { suspended.delete(c); resumeCtx.call(c); }
              } catch (e) {}
            });
          }
          function update(sites) {
            muted = Array.isArray(sites) && sites.indexOf(topOrigin()) >= 0;
            applyAll();
            for (var i = 0; i < window.frames.length; i++) {
              try { window.frames[i].postMessage({ __rogueMuteSites: sites }, '*'); } catch (e) {}
            }
          }
          var play = HTMLMediaElement.prototype.play;
          HTMLMediaElement.prototype.play = function () {
            applyTo(this);
            return play.apply(this, arguments);
          };
          var listen = EventTarget.prototype.addEventListener;
          listen.call(document, 'play', function (e) {
            if (e.target instanceof HTMLMediaElement) applyTo(e.target);
          }, true);
          listen.call(document, 'volumechange', function (e) {
            var t = e.target;
            if (muted && t instanceof HTMLMediaElement && !t.muted) { forced.add(t); t.muted = true; }
          }, true);
          listen.call(window, 'message', function (e) {
            var d = e.data;
            if (e.source === window.parent && d && Array.isArray(d.__rogueMuteSites)) update(d.__rogueMuteSites);
          });
          var AudioCtx = window.AudioContext;
          var suspendCtx = AudioCtx && AudioCtx.prototype.suspend;
          var resumeCtx = AudioCtx && AudioCtx.prototype.resume;
          ['AudioContext', 'webkitAudioContext'].forEach(function (name) {
            var Ctx = window[name];
            if (!Ctx || !resumeCtx) return;
            var Wrapped = function () {
              var ctx = Reflect.construct(Ctx, arguments, new.target || Wrapped);
              contexts.push(ctx);
              if (muted) { suspended.add(ctx); try { suspendCtx.call(ctx); } catch (e) {} }
              return ctx;
            };
            Wrapped.prototype = Ctx.prototype;
            Object.setPrototypeOf(Wrapped, Ctx);
            window[name] = Wrapped;
          });
          if (AudioCtx && resumeCtx) {
            AudioCtx.prototype.resume = function () {
              if (muted) { suspended.add(this); return Promise.resolve(); }
              return resumeCtx.apply(this, arguments);
            };
          }
          Object.defineProperty(window, '__rogueMute', { value: { update: update } });
          update(%SITES%);
        })();
    """.trimIndent()
}
