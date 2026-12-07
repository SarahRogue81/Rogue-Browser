package io.github.sarahrogue81.rogue_browser.webview

/**
 * What a web page's own JavaScript sees of the browser, made to match
 * Chrome's. Runs at document start in every frame, before any page script.
 *
 * Android WebView differs from Chrome in ways a page can test for. Google's
 * sign-in does this and refuses embedded browsers ("This browser or app may
 * not be secure"):
 *  - Objects the app adds with `addJavascriptInterface` appear on `window`
 *    of every page and frame. This script takes the app's bridge
 *    ([BRIDGE_NAME]) off `window` and keeps a private reference for the
 *    media-session observer. Extension pages keep it: they talk to the app
 *    through it, as their pages in Chrome do through `chrome.*`.
 *  - Chrome defines `window.chrome` on every page; WebView doesn't. This
 *    script defines it as Chrome does:
 *    - `loadTimes` and `csi` everywhere, as V8-extension functions. Their
 *      source text reads `native function GetLoadTimes(); ...`, and
 *      `chrome` is a non-configurable global, because Chrome declares it
 *      with `var`.
 *    - `chrome.app` too when the user agent is a desktop one, as desktop
 *      Chrome has it.
 *
 * Functions it defines report Chrome's source text from `toString`.
 */
internal object PageIdentity {
    /** The `addJavascriptInterface` name the tab WebView uses. */
    const val BRIDGE_NAME = "__rogueNative"

    /**
     * Native media controls ("play", "pause", "stop") as self-contained
     * page code, so the page carries no control function of ours.
     */
    fun mediaControlJs(action: String): String = """
(function (action) {
  var els = document.querySelectorAll('video, audio');
  for (var i = 0; i < els.length; i++) {
    var el = els[i];
    try {
      if (action === 'play') {
        var p = el.play();
        if (p && p.catch) p.catch(function () {});
      } else if (action === 'pause') {
        el.pause();
      } else if (action === 'stop') {
        el.pause();
        el.currentTime = 0;
      }
    } catch (e) {}
  }
})(${org.json.JSONObject.quote(action)});
""".trimIndent()

    val JS: String = """
(function () {
  // Not strict: Chrome's loadTimes and csi are sloppy functions (with own
  // 'arguments' and 'caller'), and these must be too.
  var W = window;
  if (W.location && W.location.protocol === 'chrome-extension:') return;

  var bridge = W.$BRIDGE_NAME;
  try { delete W.$BRIDGE_NAME; } catch (e) {}

  var O = Object;
  var defineProperty = O.defineProperty;
  var apply = Reflect.apply;
  var FnProto = Function.prototype;
  var nativeToString = FnProto.toString;
  var WM = WeakMap;
  var wmGet = WM.prototype.get;
  var wmSet = WM.prototype.set;
  var wmHas = WM.prototype.has;
  var perf = W.performance;
  var nav = W.navigator;
  var DateNow = Date.now;

  // toString for the functions defined here: Chrome's text for them,
  // the real one for everything else.
  var sources = new WM();
  var patched = {
    toString() {
      if (apply(wmHas, sources, [this])) return apply(wmGet, sources, [this]);
      return apply(nativeToString, this, arguments);
    }
  }.toString;
  apply(wmSet, sources, [patched, 'function toString() { [native code] }']);
  defineProperty(FnProto, 'toString', {
    __proto__: null, value: patched, writable: true, enumerable: false, configurable: true
  });
  function source(fn, text) { apply(wmSet, sources, [fn, text]); return fn; }
  function nativeText(name) { return 'function ' + name + '() { [native code] }'; }

  function navEntry() {
    try {
      var list = perf && perf.getEntriesByType ? perf.getEntriesByType('navigation') : null;
      return list && list.length ? list[0] : null;
    } catch (e) { return null; }
  }
  function origin() {
    return perf && perf.timeOrigin ? perf.timeOrigin : DateNow();
  }
  // Seconds since the epoch at [ms] after the time origin (0 if not yet).
  function at(ms) { return ms > 0 ? (origin() + ms) / 1000 : 0; }
  function firstPaint() {
    try {
      var paints = perf.getEntriesByType('paint');
      for (var i = 0; i < paints.length; i++) {
        if (paints[i].name === 'first-paint') return paints[i].startTime;
      }
    } catch (e) {}
    return 0;
  }
  function navigationType(n) {
    var t = n ? n.type : 'navigate';
    return t === 'reload' ? 'Reload' : t === 'back_forward' ? 'BackForward' : 'Other';
  }

  if (W.chrome === undefined) {
    var chrome = {};
    chrome.loadTimes = function () {
      var n = navEntry();
      var proto = n && n.nextHopProtocol ? n.nextHopProtocol : '';
      var h2 = proto === 'h2' || proto === 'h3';
      return {
        requestTime: at(n ? n.requestStart : 0) || origin() / 1000,
        startLoadTime: origin() / 1000,
        commitLoadTime: at(n ? n.responseStart : 0),
        finishDocumentLoadTime: at(n ? n.domContentLoadedEventEnd : 0),
        finishLoadTime: at(n ? n.loadEventEnd : 0),
        firstPaintTime: at(firstPaint()),
        firstPaintAfterLoadTime: 0,
        navigationType: navigationType(n),
        wasFetchedViaSpdy: h2,
        wasNpnNegotiated: h2,
        npnNegotiatedProtocol: h2 ? proto : 'unknown',
        wasAlternateProtocolAvailable: false,
        connectionInfo: proto || 'http/1.1'
      };
    };
    chrome.csi = function () {
      var n = navEntry();
      return {
        startE: Math.round(origin()),
        onloadT: n && n.loadEventEnd > 0 ? Math.round(origin() + n.domContentLoadedEventEnd) : 0,
        pageT: perf ? perf.now() : 0,
        tran: n && n.type === 'reload' ? 16 : n && n.type === 'back_forward' ? 6 : 15
      };
    };
    source(chrome.loadTimes,
      'function () { native function GetLoadTimes(); return GetLoadTimes(); }');
    source(chrome.csi, 'function () { native function GetCSI(); return GetCSI(); }');

    var ua = nav ? nav.userAgent : '';
    if (ua.indexOf('Android') < 0 && ua.indexOf('Mobile') < 0) {
      var installState = { DISABLED: 'disabled', INSTALLED: 'installed', NOT_INSTALLED: 'not_installed' };
      var runningState = { CANNOT_RUN: 'cannot_run', READY_TO_RUN: 'ready_to_run', RUNNING: 'running' };
      var app = {
        isInstalled: false,
        getDetails() { return null; },
        getIsInstalled() { return false; },
        installState(callback) {
          if (typeof callback === 'function') {
            W.setTimeout(function () { callback('not_installed'); }, 0);
          }
        },
        runningState() { return 'cannot_run'; }
      };
      source(app.getDetails, nativeText('getDetails'));
      source(app.getIsInstalled, nativeText('getIsInstalled'));
      source(app.installState, nativeText('installState'));
      source(app.runningState, nativeText('runningState'));
      app.InstallState = installState;
      app.RunningState = runningState;
      chrome.app = app;
    }
    // `var chrome` in Chrome's V8 extension: writable, enumerable, and
    // not configurable.
    defineProperty(W, 'chrome', {
      __proto__: null, value: chrome, writable: true, enumerable: true, configurable: false
    });
  }

  // The media-session observer (top frame only), through the private bridge.
  if (W.top === W && bridge && typeof bridge.notifyMediaState === 'function') {
    var doc = W.document;
    var timer = null;
    var readState = function () {
      var els = doc.querySelectorAll('video, audio');
      var hasAudio = false, hasVideo = false, isPlaying = false, isMuted = true;
      for (var i = 0; i < els.length; i++) {
        var el = els[i];
        if (el.tagName === 'VIDEO') hasVideo = true;
        hasAudio = true;
        if (!el.paused && !el.ended && el.readyState > 0) isPlaying = true;
        if (!el.muted && el.volume > 0) isMuted = false;
      }
      if (els.length === 0) isMuted = false;
      var md = (nav && nav.mediaSession && nav.mediaSession.metadata) || null;
      return {
        isPlaying: isPlaying,
        isMuted: isMuted,
        hasAudio: hasAudio,
        hasVideo: hasVideo,
        title: (md && md.title) || doc.title || '',
        artist: (md && md.artist) || W.location.hostname || '',
        artworkUrl: (md && md.artwork && md.artwork.length > 0) ? md.artwork[0].src : null
      };
    };
    var notify = function () {
      if (timer) W.clearTimeout(timer);
      timer = W.setTimeout(function () {
        try { bridge.notifyMediaState(JSON.stringify(readState())); } catch (e) {}
      }, 120);
    };
    var events = ['play', 'pause', 'ended', 'volumechange', 'loadedmetadata'];
    for (var j = 0; j < events.length; j++) doc.addEventListener(events[j], notify, true);
  }
})();
""".trimIndent()
}
