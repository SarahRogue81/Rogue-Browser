package io.github.sarahrogue81.rogue_browser.extensions

import org.json.JSONObject

/**
 * Keeps content scripts' `chrome` API out of the page's reach.
 *
 * Android WebView has no isolated worlds: content scripts run in the page's
 * own JavaScript world, next to scripts the page controls. Without care the
 * page could take the extension's API (and act as the extension), read what
 * the extension sends and receives, or fake messages to it. This narrows that
 * as far as one shared world allows:
 *
 *  - [JS] is registered as a document-start script, so it runs in every
 *    document before any page script. It takes private copies of the
 *    built-ins it needs (`JSON`, `Reflect.apply`, `Promise`, ...) and of the
 *    native message channel, so later changes by the page do not affect it.
 *  - It defines three non-configurable, read-only globals the page can
 *    neither replace nor shadow (a top-level `let` of the same name is a
 *    SyntaxError): [RUN], [DELIVER] and [DISPATCH]. Their names are
 *    random for each run of the app, so a page can't test for a fixed
 *    name that marks this browser, and they aren't enumerable.
 *  - Each content script is evaluated as
 *    `RUN(token, id, manifest, i18n, idle, function (chrome) {...})`.
 *    The token (see [ExtensionCallerRegistry]) appears only in that source,
 *    which the page cannot read, and every native call must carry it.
 *  - The `chrome` object, its namespaces and functions have no prototype, so
 *    a getter the page plants on `Object.prototype` or `Function.prototype`
 *    never receives them. Their `call`/`apply`/`bind` are private copies.
 *  - Values are serialized without `JSON.stringify` on objects (no `toJSON`,
 *    no inherited properties), and results are parsed with the original
 *    `JSON.parse`.
 *  - Promises returned to the content script carry their own `then`,
 *    `catch`, `finally` and `constructor`, and results carry an own `then`,
 *    so a page-patched `Promise.prototype` or `Object.prototype.then` does
 *    not see results.
 *  - Answers and messages are delivered only through [DELIVER] and
 *    [DISPATCH], which need the token; the page can neither read nor
 *    forge them. The extension API is not put on `window.chrome` (which
 *    is Chrome's page object; see PageIdentity).
 *
 *  - The content script also gets its own `self`, `window`, `globalThis`,
 *    `top`, `parent` and `frames` (and `fetch`, below): one Proxy over the real window whose
 *    `chrome` is the extension API (as in Chrome's isolated world, where
 *    `self.chrome` and `globalThis.chrome` are the API). Everything else
 *    reads and writes through to the window; window methods are bound to
 *    it, so `self.getComputedStyle(el)` works, and the window itself reads
 *    back as the Proxy, so `self === self.parent` holds. The page never
 *    receives the Proxy.
 *  - Its `fetch` serves the extension's `web_accessible_resources` files
 *    for chrome-extension:// URLs (WebView's own rejects the scheme) and
 *    is the page's original `fetch` for everything else.
 *  - `import()` in a content script, and every import in the modules it
 *    loads, goes to a private loader ([MODULE] calls, answered natively by
 *    [ContentScriptModuleLoader]): native code reads the module from the
 *    extension, [JsModuleTransform] turns it into a function, and it is
 *    evaluated through [DEFINE] with the token, then linked here with the
 *    same private globals. Page CSP doesn't apply (Chrome exempts extension
 *    resources) and the page's module map never holds these modules.
 *
 * The bootstrap also reports the top document's POST form submissions
 * (action and entry list, from the browser's `formdata` event) to native,
 * which WebView otherwise never shows a navigation's body; see
 * [FormPostBodies]. Bodies are held in memory only, briefly.
 *
 * What remains: the content script's own code still uses the page's
 * built-ins and DOM, so anything it passes to them (or reads from a data
 * object through a property the page defined on `Object.prototype`) is
 * visible to the page. Values the content script gets from the DOM that
 * are the real window (`event.source`, `document.defaultView`) don't
 * compare equal to its own `window`.
 */
internal object ContentScriptBootstrap {
    /** Name of the WebMessageListener object the bootstrap captures. */
    const val CHANNEL_NAME = "__rogueExtChannel"

    /** A global name nobody can predict, new for each run of the app. */
    private fun randomName(): String {
        val rng = java.security.SecureRandom()
        val letters = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ"
        return "_" + (1..16).map { letters[rng.nextInt(letters.length)] }.joinToString("")
    }

    /** Runs a content script: `RUN(token, id, manifest, i18n, idle, fn)`. */
    val RUN: String = randomName()

    /** Delivers native's answer to a content script's call. */
    val DELIVER: String = randomName()

    /** Dispatches a runtime message to a page's content scripts. */
    val DISPATCH: String = randomName()

    /** Native defines a module a content script asked for: `DEFINE(token, url, deps, factory)`. */
    val DEFINE: String = randomName()

    /** Native reports a storage change: `STORAGE_CHANGED(token, area, changesJson)`. */
    val STORAGE_CHANGED: String = randomName()

    /** The namespace content scripts use for module loads (handled natively). */
    const val MODULE_NAMESPACE = "__module"

    /** The namespace a content script's `fetch` of a chrome-extension:// URL uses (handled natively). */
    const val RESOURCE_NAMESPACE = "__resource"

    val JS: String = """
(function () {
  'use strict';
  var W = window;
  var O = Object;
  var apply = Reflect.apply;
  var defineProperty = O.defineProperty;
  var create = O.create;
  var keys = O.keys;
  var freeze = O.freeze;
  var setPrototypeOf = O.setPrototypeOf;
  var hasOwn = O.prototype.hasOwnProperty;
  var isArray = Array.isArray;
  var jsonStringify = JSON.stringify;
  var jsonParse = JSON.parse;
  var PromiseCtor = Promise;
  var promiseThen = Promise.prototype.then;
  var promiseFinally = Promise.prototype.finally;
  var speciesSymbol = Symbol.species;
  var ErrorCtor = Error;
  var TypeErrorCtor = TypeError;
  var StringCtor = String;
  var fnBind = Function.prototype.bind;
  // chrome.storage quotas (Chrome's values).
  var STORAGE_QUOTAS = {
    __proto__: null,
    local: { QUOTA_BYTES: 10485760 },
    sync: {
      QUOTA_BYTES: 102400, QUOTA_BYTES_PER_ITEM: 8192, MAX_ITEMS: 512,
      MAX_WRITE_OPERATIONS_PER_HOUR: 1800, MAX_WRITE_OPERATIONS_PER_MINUTE: 120,
      MAX_SUSTAINED_WRITE_OPERATIONS_PER_MINUTE: 1000000
    }
  };
  var fnToString = Function.prototype.toString;
  var dateToISOString = Date.prototype.toISOString;
  var consoleObj = W.console;
  var consoleError = consoleObj ? consoleObj.error : undefined;
  var setTimeoutFn = W.setTimeout;
  var requestIdleCallbackFn = W.requestIdleCallback;
  var ProxyCtor = Proxy;
  var reflectGet = Reflect.get;
  var reflectSet = Reflect.set;
  var reflectHas = Reflect.has;
  var reflectDefine = Reflect.defineProperty;
  var reflectDelete = Reflect.deleteProperty;
  var reflectGetDescriptor = Reflect.getOwnPropertyDescriptor;
  var reflectOwnKeys = Reflect.ownKeys;
  var getOwnPropertyNames = O.getOwnPropertyNames;
  var preventExtensions = O.preventExtensions;
  var WeakMapCtor = WeakMap;
  var weakMapGet = WeakMap.prototype.get;
  var weakMapSet = WeakMap.prototype.set;
  var URLCtor = W.URL;
  var urlHref = typeof URLCtor === 'function'
    ? O.getOwnPropertyDescriptor(URLCtor.prototype, 'href').get : undefined;
  var toStringTagSymbol = Symbol.toStringTag;
  var ResponseCtor = W.Response;
  var RequestCtor = W.Request;
  var requestUrl = typeof RequestCtor === 'function'
    ? O.getOwnPropertyDescriptor(RequestCtor.prototype, 'url').get : undefined;
  var atobFn = W.atob;
  var Uint8ArrayCtor = Uint8Array;
  var charCodeAt = String.prototype.charCodeAt;
  var stringSlice = String.prototype.slice;
  var documentObj = W.document;
  var baseURIGetter = typeof W.Node === 'function'
    ? O.getOwnPropertyDescriptor(W.Node.prototype, 'baseURI').get : undefined;
  var channel = W.$CHANNEL_NAME;
  var channelPost = channel ? channel.postMessage : undefined;

  if (apply(hasOwn, W, ['$RUN'])) return;
  var i18nFactory = ${ExtensionI18nSupport.FACTORY_JS};
  var i18nDeps = {
    __proto__: null, hasOwn: hasOwn, keys: keys, create: create, apply: apply,
    StringCtor: StringCtor, isArray: isArray, TypeErrorCtor: TypeErrorCtor
  };
  try { delete W.$CHANNEL_NAME; } catch (e) {}
  watchFormPosts();

  // POST form submissions of the top document, for native (FormPostBodies):
  // WebView never shows the app a navigation's body. The browser fires
  // `formdata` while it submits (after a `submit` that wasn't cancelled, and
  // for form.submit() too); its FormData is complete once the event's
  // listeners have run, so it is read in a task after. Only what Chrome
  // would send is reported; anything this can't reproduce exactly is
  // reported as skipped, and WebView sends that request itself.
  function watchFormPosts() {
    if (typeof channelPost !== 'function' || W.top !== W) return;
    var g;
    try {
      var getter = function (proto, name) {
        var d = O.getOwnPropertyDescriptor(proto, name);
        if (!d || typeof d.get !== 'function') throw new TypeErrorCtor(name);
        return d.get;
      };
      var F = W.HTMLFormElement.prototype;
      var B = W.HTMLButtonElement.prototype;
      var I = W.HTMLInputElement.prototype;
      var FD = W.FormData;
      var entriesFn = FD.prototype.entries;
      g = {
        __proto__: null,
        listen: W.EventTarget.prototype.addEventListener,
        target: getter(W.Event.prototype, 'target'),
        formData: getter(W.FormDataEvent.prototype, 'formData'),
        submitter: getter(W.SubmitEvent.prototype, 'submitter'),
        entries: entriesFn,
        next: O.getPrototypeOf(apply(entriesFn, new FD(), [])).next,
        action: getter(F, 'action'),
        method: getter(F, 'method'),
        enctype: getter(F, 'enctype'),
        formTarget: getter(F, 'target'),
        acceptCharset: getter(F, 'acceptCharset'),
        button: { __proto__: null, formaction: getter(B, 'formAction'), formmethod: getter(B, 'formMethod'),
          formenctype: getter(B, 'formEnctype'), formtarget: getter(B, 'formTarget') },
        input: { __proto__: null, formaction: getter(I, 'formAction'), formmethod: getter(I, 'formMethod'),
          formenctype: getter(I, 'formEnctype'), formtarget: getter(I, 'formTarget') },
        inputType: getter(I, 'type'),
        hasAttribute: W.Element.prototype.hasAttribute,
        getAttribute: W.Element.prototype.getAttribute,
        querySelector: W.Document.prototype.querySelector,
        characterSet: getter(W.Document.prototype, 'characterSet'),
        fileName: getter(W.File.prototype, 'name'),
        blobSize: getter(W.Blob.prototype, 'size'),
        blobType: getter(W.Blob.prototype, 'type'),
        toLower: StringCtor.prototype.toLowerCase,
        trim: StringCtor.prototype.trim,
        split: StringCtor.prototype.split,
        doc: W.document
      };
    } catch (e) {
      return;
    }
    function call(fn, self, args) { return apply(fn, self, args || []); }
    function lower(s) { return call(g.toLower, StringCtor(s)); }
    // A submit button's formaction/formmethod/formenctype/formtarget, if set.
    function override(submitter, attr) {
      if (!submitter || !call(g.hasAttribute, submitter, [attr])) return undefined;
      try { return call(g.button[attr], submitter); } catch (e) {}
      try { return call(g.input[attr], submitter); } catch (e) {}
      return undefined;
    }
    function isImageButton(el) {
      try { return lower(call(g.inputType, el)) === 'image'; } catch (e) { return false; }
    }
    function isUtf8(form) {
      var accept = call(g.trim, StringCtor(call(g.acceptCharset, form)));
      if (accept !== '') {
        // The first charset listed wins, as in Chromium.
        var first = lower(call(g.split, accept, [/[\s,]+/])[0]);
        return first === 'utf-8' || first === 'utf8' || first === 'unicode-1-1-utf-8';
      }
      return call(g.characterSet, g.doc) === 'UTF-8';
    }
    function navigatesThisWindow(form, submitter) {
      var t = override(submitter, 'formtarget');
      if (t === undefined) t = call(g.formTarget, form);
      if (t === '') {
        var base = call(g.querySelector, g.doc, ['base[target]']);
        if (base) t = call(g.getAttribute, base, ['target']) || '';
      }
      t = lower(t);
      return t === '' || t === '_self' || t === '_top' || t === '_parent';
    }
    function report(form, fd, submitter) {
      var method = override(submitter, 'formmethod');
      if (method === undefined) method = call(g.method, form);
      if (lower(method) !== 'post' || !navigatesThisWindow(form, submitter)) return;
      var action = override(submitter, 'formaction');
      if (action === undefined) action = call(g.action, form);
      var enctype = override(submitter, 'formenctype');
      if (enctype === undefined) enctype = call(g.enctype, form);
      var msg = { k: 'form', action: StringCtor(action) };
      var skip = isImageButton(submitter) || !isUtf8(form);
      var list = [];
      if (!skip) {
        try {
          var it = call(g.entries, fd);
          for (;;) {
            var r = call(g.next, it);
            if (r.done) break;
            var name = r.value[0];
            var value = r.value[1];
            if (typeof value === 'string') {
              list[list.length] = [name, value];
            } else {
              var size = call(g.blobSize, value);
              if (size !== 0 && lower(enctype) === 'multipart/form-data') { skip = true; break; }
              list[list.length] = [name, { f: call(g.fileName, value), t: call(g.blobType, value), s: size }];
            }
          }
        } catch (e) {
          skip = true;
        }
      }
      if (skip) {
        msg.skip = true;
      } else {
        msg.enctype = lower(enctype);
        msg.entries = list;
      }
      try { apply(channelPost, channel, [toJson(msg)]); } catch (e) {}
    }
    var lastForm = null;
    var lastSubmitter = null;
    call(g.listen, W, ['submit', function (ev) {
      if (!ev.isTrusted) return;
      lastForm = call(g.target, ev);
      lastSubmitter = call(g.submitter, ev);
      apply(setTimeoutFn, W, [function () { lastForm = null; lastSubmitter = null; }, 0]);
    }, true]);
    call(g.listen, W, ['formdata', function (ev) {
      if (!ev.isTrusted) return;
      var form = call(g.target, ev);
      var fd = call(g.formData, ev);
      var submitter = form === lastForm ? lastSubmitter : null;
      apply(setTimeoutFn, W, [function () { report(form, fd, submitter); }, 0]);
    }, true]);
  }

  function hidden(value) {
    return { __proto__: null, value: value, writable: false, enumerable: false, configurable: false };
  }
  function put(obj, key, value) {
    defineProperty(obj, key, { __proto__: null, value: value, writable: true, enumerable: true, configurable: true });
  }
  function argsFrom(list, start) {
    var out = [];
    for (var i = start; i < list.length; i++) put(out, i - start, list[i]);
    return out;
  }

  // Functions handed to the content script: no prototype, private call/apply/bind.
  function harden(fn) {
    defineProperty(fn, 'call', hidden(function call(thisArg) {
      return apply(fn, thisArg, argsFrom(arguments, 1));
    }));
    defineProperty(fn, 'apply', hidden(function apply_(thisArg, args) {
      return apply(fn, thisArg, args === undefined || args === null ? [] : args);
    }));
    defineProperty(fn, 'bind', hidden(function bind() {
      return harden(apply(fnBind, fn, argsFrom(arguments, 0)));
    }));
    defineProperty(fn, 'toString', hidden(function toString() {
      return apply(fnToString, fn, []);
    }));
    setPrototypeOf(fn, null);
    return fn;
  }

  // Promises whose then/catch/finally/constructor are their own.
  function shieldPromise(p) {
    // then() on a shielded promise already made a SafePromise (species).
    if (apply(hasOwn, p, ['then'])) return p;
    defineProperty(p, 'then', hidden(function then(onFulfilled, onRejected) {
      return apply(promiseThen, this, [onFulfilled, onRejected]);
    }));
    defineProperty(p, 'catch', hidden(function (onRejected) {
      return apply(promiseThen, this, [undefined, onRejected]);
    }));
    defineProperty(p, 'finally', hidden(function (onFinally) {
      return apply(promiseFinally, this, [onFinally]);
    }));
    defineProperty(p, 'constructor', hidden(SafePromise));
    return p;
  }
  function SafePromise(executor) {
    return shieldPromise(new PromiseCtor(executor));
  }
  defineProperty(SafePromise, speciesSymbol, hidden(SafePromise));
  function rejected(err) {
    return new SafePromise(function (resolve, reject) { reject(err); });
  }

  // An own, hidden "then" so resolving with the value never looks it up on
  // Object.prototype, where the page could have put a getter.
  function shieldValue(v) {
    if (v !== null && typeof v === 'object') {
      defineProperty(v, 'then', { __proto__: null, value: undefined, writable: true, enumerable: false, configurable: true });
    }
    return v;
  }

  // JSON without JSON.stringify on objects: no toJSON, own properties only.
  function encode(v, depth) {
    if (depth > 100) throw new TypeErrorCtor('Value is too deeply nested');
    if (v === null) return 'null';
    var t = typeof v;
    if (t === 'string' || t === 'number' || t === 'boolean') return apply(jsonStringify, null, [v]);
    if (t === 'undefined' || t === 'function' || t === 'symbol') return undefined;
    if (t === 'bigint') throw new TypeErrorCtor('BigInt value cannot be serialized');
    var iso;
    try { iso = apply(dateToISOString, v, []); } catch (e) { iso = undefined; }
    if (iso !== undefined) return apply(jsonStringify, null, [iso]);
    var out, i, e;
    if (isArray(v)) {
      out = '[';
      var len = v.length;
      for (i = 0; i < len; i++) {
        e = apply(hasOwn, v, [i]) ? encode(v[i], depth + 1) : undefined;
        out += (i > 0 ? ',' : '') + (e === undefined ? 'null' : e);
      }
      return out + ']';
    }
    var ks = keys(v);
    var first = true;
    out = '{';
    for (i = 0; i < ks.length; i++) {
      e = encode(v[ks[i]], depth + 1);
      if (e === undefined) continue;
      out += (first ? '' : ',') + apply(jsonStringify, null, [ks[i]]) + ':' + e;
      first = false;
    }
    return out + '}';
  }
  function toJson(v) {
    var s = encode(v, 0);
    return s === undefined ? 'null' : s;
  }
  function fromJson(text) {
    return shieldValue(apply(jsonParse, null, [text]));
  }

  function report(extId, err) {
    if (typeof consoleError === 'function') {
      try { apply(consoleError, consoleObj, ['[RogueExt ' + extId + '] error:', err]); } catch (e) {}
    }
  }

  function makeEvent(extId) {
    var listeners = create(null);
    var count = 0;
    function indexOf(fn) {
      for (var k in listeners) if (listeners[k] === fn) return k;
      return undefined;
    }
    var target = create(null);
    put(target, 'addListener', harden(function addListener(fn) {
      if (typeof fn !== 'function' || indexOf(fn) !== undefined) return;
      count += 1;
      listeners['l' + count] = fn;
    }));
    put(target, 'removeListener', harden(function removeListener(fn) {
      var k = indexOf(fn);
      if (k !== undefined) delete listeners[k];
    }));
    put(target, 'hasListener', harden(function hasListener(fn) {
      return indexOf(fn) !== undefined;
    }));
    put(target, 'hasListeners', harden(function hasListeners() {
      for (var k in listeners) return true;
      return false;
    }));
    function fire(a, b, c) {
      for (var k in listeners) {
        var fn = listeners[k];
        try { fn(a, b, c); } catch (err) { report(extId, err); }
      }
    }
    return { __proto__: null, target: target, fire: fire };
  }

  var pending = create(null);
  var seq = 0;

  function makePort(token, extId, manifest, i18nData) {
    var port = create(null);
    port.token = token;
    port.extId = extId;

    function call(ns, method, args) {
      var argsJson;
      try { argsJson = toJson(args); } catch (e) { return rejected(e); }
      if (typeof channelPost !== 'function') {
        return rejected(new ErrorCtor('Extension messaging is not available'));
      }
      seq += 1;
      var id = 'c' + seq;
      var text = apply(jsonStringify, null, [{ __proto__: null, t: token, id: id, ns: ns, m: method, a: argsJson }]);
      return new SafePromise(function (resolve, reject) {
        pending[id] = { __proto__: null, token: token, resolve: resolve, reject: reject };
        try {
          apply(channelPost, channel, [text]);
        } catch (e) {
          delete pending[id];
          reject(e);
        }
      });
    }

    port.call = call;

    var runtime = create(null);
    function lastErrorFrom(err) {
      var o = create(null);
      o.message = err && typeof err.message === 'string' ? err.message : StringCtor(err);
      return o;
    }
    function settle(promise, callback) {
      if (typeof callback !== 'function') return promise;
      apply(promiseThen, promise, [
        function (res) {
          runtime.lastError = undefined;
          try { callback(res); } finally { runtime.lastError = undefined; }
        },
        function (err) {
          runtime.lastError = lastErrorFrom(err);
          try { callback(undefined); } finally { runtime.lastError = undefined; }
        }
      ]);
      return undefined;
    }

    var onMessage = makeEvent(extId);
    var onChanged = makeEvent(extId);
    port.storageChanged = function (areaName, changes) { onChanged.fire(changes, areaName); };
    port.onMessage = onMessage;

    put(runtime, 'id', extId);
    put(runtime, 'lastError', undefined);
    put(runtime, 'getManifest', harden(function getManifest() { return manifest; }));
    put(runtime, 'getURL', harden(function getURL(path) {
      var s = path === undefined || path === null ? '' : StringCtor(path);
      var i = 0;
      while (i < s.length && s[i] === '/') i += 1;
      var rest = '';
      for (var j = i; j < s.length; j++) rest += s[j];
      return 'chrome-extension://' + extId + '/' + rest;
    }));
    put(runtime, 'sendMessage', harden(function sendMessage() {
      var n = arguments.length;
      var callback;
      if (n > 0 && typeof arguments[n - 1] === 'function') { callback = arguments[n - 1]; n -= 1; }
      var target = extId;
      var message;
      var options = null;
      if (n >= 2 && typeof arguments[0] === 'string') {
        target = arguments[0];
        message = arguments[1];
        if (n >= 3 && arguments[2] !== null && typeof arguments[2] === 'object') options = arguments[2];
      } else if (n >= 1) {
        message = arguments[0];
        if (n >= 2 && arguments[1] !== null && typeof arguments[1] === 'object') options = arguments[1];
      }
      var sent = call('runtime', 'sendMessage', {
        __proto__: null,
        targetExtensionId: target,
        message: message === undefined ? null : message,
        options: options === null ? { __proto__: null } : options
      });
      // Chrome: with no answer, a callback sees lastError; a promise
      // resolves to undefined.
      if (typeof callback !== 'function') {
        sent = apply(promiseThen, sent, [undefined, function (e) {
          if (e && e.message === 'The message port closed before a response was received.') return undefined;
          throw e;
        }]);
      }
      return settle(sent, callback);
    }));
    put(runtime, 'onMessage', onMessage.target);

    function storageArea(areaName) {
      var area = create(null);
      put(area, 'get', harden(function get(keysArg, callback) {
        var k = keysArg;
        var cb = callback;
        if (typeof keysArg === 'function') { cb = keysArg; k = null; }
        return settle(call('storage', 'get', { __proto__: null, area: areaName, keys: k === undefined ? null : k }), cb);
      }));
      put(area, 'set', harden(function set(items, callback) {
        var payload = items === undefined || items === null ? { __proto__: null } : items;
        // onChanged comes from native ([STORAGE_CHANGED]), for every context.
        return settle(call('storage', 'set', { __proto__: null, area: areaName, items: payload }), callback);
      }));
      put(area, 'remove', harden(function remove(keysArg, callback) {
        return settle(call('storage', 'remove', { __proto__: null, area: areaName, keys: keysArg }), callback);
      }));
      put(area, 'clear', harden(function clear(callback) {
        return settle(call('storage', 'clear', { __proto__: null, area: areaName }), callback);
      }));
      // Chrome's quotas, as constants on each area.
      var quotas = STORAGE_QUOTAS[areaName];
      if (quotas) {
        var qk = keys(quotas);
        for (var qi = 0; qi < qk.length; qi++) put(area, qk[qi], quotas[qk[qi]]);
      }
      return area;
    }

    // As in Chrome, content scripts get local, sync and managed (the
    // read-only policy area), not session.
    var storage = create(null);
    put(storage, 'local', storageArea('local'));
    put(storage, 'sync', storageArea('sync'));
    put(storage, 'managed', storageArea('managed'));
    put(storage, 'onChanged', onChanged.target);

    // chrome.i18n: messages are resolved natively, so getMessage is synchronous.
    var i18nCore = i18nFactory(i18nData, i18nDeps);
    function resolvedWith(value) {
      return new SafePromise(function (resolve) { resolve(shieldValue(value)); });
    }
    var i18n = create(null);
    put(i18n, 'getMessage', harden(function getMessage() {
      return apply(i18nCore.getMessage, null, argsFrom(arguments, 0));
    }));
    put(i18n, 'getUILanguage', harden(function getUILanguage() {
      return i18nCore.getUILanguage();
    }));
    put(i18n, 'getAcceptLanguages', harden(function getAcceptLanguages(callback) {
      var langs = i18nCore.acceptLanguages();
      var out = [];
      for (var i = 0; i < langs.length; i++) put(out, i, langs.list[i]);
      return settle(resolvedWith(out), callback);
    }));
    // No language detector on Android WebView: Chrome's answer for text it
    // cannot identify.
    put(i18n, 'detectLanguage', harden(function detectLanguage(text, callback) {
      var result = {};
      put(result, 'isReliable', false);
      put(result, 'languages', []);
      return settle(resolvedWith(result), callback);
    }));

    var api = create(null);
    put(api, 'i18n', i18n);
    put(api, 'runtime', runtime);
    put(api, 'storage', storage);
    port.api = api;
    return port;
  }

  // The window's own functions as they were at document start, before any
  // page script could wrap them (Sentry, for one, replaces setTimeout,
  // fetch and addEventListener). A content script sees these, as in
  // Chrome's isolated world, where page changes to globals don't show.
  var pristine = create(null);
  // Whether each was an operation (no prototype) then: a page can add a
  // prototype later (Sentry sets one on every native it wraps).
  var pristineIsOperation = create(null);
  (function () {
    var objectProto = O.prototype;
    for (var o = W; o !== null && o !== objectProto; o = O.getPrototypeOf(o)) {
      var names = getOwnPropertyNames(o);
      for (var i = 0; i < names.length; i++) {
        var name = names[i];
        if (apply(hasOwn, pristine, [name])) continue;
        var d = reflectGetDescriptor(o, name);
        if (d !== undefined && typeof d.value === 'function') {
          pristine[name] = d.value;
          pristineIsOperation[name] = !apply(hasOwn, d.value, ['prototype']);
        }
      }
    }
  })();

  // A content script's fetch. WebView's own rejects the chrome-extension:
  // scheme ("URL scheme is not supported"), while Chrome lets a content
  // script fetch a web_accessible_resources file: native serves those, with
  // the same check as module imports. Every other URL goes to the page's
  // fetch as it was at document start.
  function makeFetch(port) {
    var nativeFetch = pristine.fetch;
    return harden(function fetch(input, init) {
      var raw;
      if (typeof RequestCtor === 'function' && input instanceof RequestCtor) raw = apply(requestUrl, input, []);
      else raw = StringCtor(input);
      var url = '';
      try {
        var base = baseURIGetter && documentObj ? apply(baseURIGetter, documentObj, []) : undefined;
        url = apply(urlHref, new URLCtor(raw, base), []);
      } catch (e) { url = ''; }
      if (apply(stringSlice, url, [0, 19]) !== 'chrome-extension://') {
        return apply(nativeFetch, W, arguments);
      }
      var asked = port.call('$RESOURCE_NAMESPACE', 'get', { __proto__: null, url: url });
      return new PromiseCtor(function (resolve, reject) {
        apply(promiseThen, asked, [function (r) {
          var bin = apply(atobFn, W, [r.body]);
          var bytes = new Uint8ArrayCtor(bin.length);
          for (var i = 0; i < bin.length; i++) bytes[i] = apply(charCodeAt, bin, [i]);
          var headers = create(null);
          headers['Content-Type'] = r.type;
          var opts = create(null);
          opts.status = 200;
          opts.headers = headers;
          resolve(new ResponseCtor(bytes, opts));
        }, function () {
          reject(new TypeErrorCtor('Failed to fetch'));
        }]);
      });
    });
  }

  // The content script's self/window/globalThis: the real window, except
  // that its chrome is the extension API. Window methods are bound to the
  // window (calling them on the Proxy would throw "Illegal invocation"),
  // and the window itself reads back as the Proxy.
  function makeEnv(port) {
    var bound = new WeakMapCtor();
    var own = { __proto__: null, set: false, value: undefined };
    // Pristine names the content script assigned itself: its value wins.
    var assigned = create(null);
    var env;
    var contentFetch = makeFetch(port);
    port.fetch = contentFetch;
    function chromeValue() { return own.set ? own.value : port.api; }
    function bindOperation(v) {
      var b = apply(weakMapGet, bound, [v]);
      if (b === undefined) {
        b = apply(fnBind, v, [W]);
        apply(weakMapSet, bound, [v, b]);
      }
      return b;
    }
    function wrap(v) {
      if (v === W) return env;
      if (typeof v === 'function' && !apply(hasOwn, v, ['prototype'])) {
        var names = getOwnPropertyNames(v);
        for (var i = 0; i < names.length; i++) {
          if (names[i] !== 'length' && names[i] !== 'name') return v;
        }
        return bindOperation(v);
      }
      return v;
    }
    var handler = create(null);
    handler.get = function (t, p) {
      if (p === 'chrome') return chromeValue();
      if (p === 'fetch' && !apply(hasOwn, assigned, [p])) return contentFetch;
      if (typeof p === 'string' && apply(hasOwn, pristine, [p]) && !apply(hasOwn, assigned, [p])) {
        // Operations work on the window; constructors as is.
        return pristineIsOperation[p] ? bindOperation(pristine[p]) : pristine[p];
      }
      return wrap(reflectGet(W, p, W));
    };
    handler.set = function (t, p, v) {
      if (p === 'chrome') { own.set = true; own.value = v; return true; }
      if (typeof p === 'string' && apply(hasOwn, pristine, [p])) assigned[p] = true;
      return reflectSet(W, p, v, W);
    };
    handler.has = function (t, p) { return p === 'chrome' || reflectHas(W, p); };
    handler.getOwnPropertyDescriptor = function (t, p) {
      var d = reflectGetDescriptor(W, p);
      if (p !== 'chrome') return d;
      return {
        __proto__: null, value: chromeValue(), writable: true,
        enumerable: d ? d.enumerable : true, configurable: d ? d.configurable : true
      };
    };
    handler.defineProperty = function (t, p, d) { return reflectDefine(W, p, d); };
    handler.deleteProperty = function (t, p) { return reflectDelete(W, p); };
    handler.ownKeys = function () { return reflectOwnKeys(W); };
    env = new ProxyCtor(W, handler);
    return env;
  }

  // ---- Modules imported by content scripts ----

  function resolveUrl(spec, base) {
    return apply(urlHref, new URLCtor(StringCtor(spec), base), []);
  }
  function all(list) {
    return new SafePromise(function (resolve, reject) {
      var left = list.length;
      if (left === 0) { resolve(undefined); return; }
      for (var i = 0; i < list.length; i++) {
        apply(promiseThen, list[i], [function () { left -= 1; if (left === 0) resolve(undefined); }, reject]);
      }
    });
  }
  function moduleRecord(port, url) {
    var rec = port.modules[url];
    if (rec !== undefined) return rec;
    var ns = create(null);
    defineProperty(ns, toStringTagSymbol, hidden('Module'));
    rec = { __proto__: null, url: url, ns: ns, status: 'fetching', deps: null, factory: null, fetched: null, evaluated: null };
    port.modules[url] = rec;
    return rec;
  }
  // Loads [url] and, transitively, its static dependencies.
  function fetchModule(port, url) {
    var rec = moduleRecord(port, url);
    if (rec.fetched !== null) return rec.fetched;
    rec.fetched = apply(promiseThen, port.call('$MODULE_NAMESPACE', 'load', { __proto__: null, url: url }), [function () {
      if (rec.factory === null) throw new TypeErrorCtor('Failed to fetch dynamically imported module: ' + url);
      rec.status = 'fetched';
      var waits = [];
      for (var i = 0; i < rec.deps.length; i++) put(waits, i, fetchModule(port, rec.deps[i]));
      return all(waits);
    }]);
    return rec.fetched;
  }
  // Runs [rec] after its dependencies. A dependency still evaluating is part
  // of a cycle and is not waited for (its namespace fills in as it runs).
  function evaluateModule(port, rec) {
    if (rec.evaluated !== null) return rec.evaluated;
    rec.status = 'evaluating';
    var i = 0;
    var deps = [];
    for (var k = 0; k < rec.deps.length; k++) put(deps, k, port.modules[rec.deps[k]].ns);
    function next() {
      while (i < rec.deps.length) {
        var dep = port.modules[rec.deps[i]];
        i += 1;
        if (dep.status !== 'evaluating') return apply(promiseThen, evaluateModule(port, dep), [next]);
      }
      var ns = rec.ns;
      var exportFn = harden(function (name, getter) {
        if (apply(hasOwn, ns, [name])) return;
        defineProperty(ns, name, { __proto__: null, get: getter, enumerable: true, configurable: false });
      });
      var starFn = harden(function (index) {
        var from = deps[index];
        var ks = keys(from);
        for (var j = 0; j < ks.length; j++) {
          (function (key) {
            if (key !== 'default' && !apply(hasOwn, ns, [key])) {
              defineProperty(ns, key, { __proto__: null, get: function () { return from[key]; }, enumerable: true, configurable: false });
            }
          })(ks[j]);
        }
      });
      var meta = create(null);
      put(meta, 'url', rec.url);
      put(meta, 'resolve', harden(function resolve(spec) { return resolveUrl(spec, rec.url); }));
      var result = apply(rec.factory, undefined, [
        port.api, port.env, port.env, port.env, port.env, port.env, port.env, port.fetch,
        importerFor(port, rec.url), meta, exportFn, deps, starFn
      ]);
      return apply(promiseThen, result, [function () {
        rec.status = 'evaluated';
        preventExtensions(ns);
        return ns;
      }]);
    }
    rec.evaluated = new SafePromise(function (resolve) { resolve(undefined); });
    rec.evaluated = apply(promiseThen, rec.evaluated, [next]);
    return rec.evaluated;
  }
  // The content script's (or a module's) import(): extension modules only.
  function importerFor(port, base) {
    return harden(function (spec) {
      var url;
      try { url = resolveUrl(spec, base); } catch (e) { return rejected(e); }
      var prefix = 'chrome-extension://' + port.extId + '/';
      if (url.length < prefix.length || url.substring(0, prefix.length) !== prefix) {
        return rejected(new TypeErrorCtor('Content scripts in Rogue Browser can only import modules from their own extension: ' + url));
      }
      var p = apply(promiseThen, fetchModule(port, url), [function () {
        return evaluateModule(port, port.modules[url]);
      }]);
      return shieldPromise(p);
    });
  }
  // Native's definition of a module this port asked for.
  function define(token, url, deps, factory) {
    if (typeof token !== 'string' || typeof url !== 'string' || typeof factory !== 'function') return;
    var port = ports[token];
    if (port === undefined || port.token !== token) return;
    var rec = port.modules[url];
    if (rec === undefined || rec.factory !== null || rec.status !== 'fetching') return;
    var resolved = [];
    for (var i = 0; i < deps.length; i++) put(resolved, i, resolveUrl(deps[i], url));
    rec.deps = resolved;
    rec.factory = factory;
  }

  var ports = create(null);

  // The result of a script chrome.scripting.executeScript ran, to native:
  // awaited if a promise, as Chrome does. Only through the token's channel.
  function postResult(token, resultId, ok, value) {
    if (typeof channelPost !== 'function') return;
    var msg = { __proto__: null, t: token, k: 'result', id: resultId };
    if (ok) {
      try { msg.v = toJson(value); } catch (e) { ok = false; value = e; }
    }
    if (!ok) msg.e = value && typeof value.message === 'string' ? value.message : StringCtor(value);
    try { apply(channelPost, channel, [apply(jsonStringify, null, [msg])]); } catch (e) {}
  }

  function runContentScript(token, extId, manifest, i18nData, idle, scriptUrl, fn, resultId) {
    if (typeof token !== 'string' || typeof fn !== 'function') return;
    var port = ports[token];
    if (port === undefined) {
      port = makePort(token, StringCtor(extId), manifest, i18nData);
      port.modules = create(null);
      port.env = makeEnv(port);
      ports[token] = port;
    }
    var api = port.api;
    var env = port.env;
    var importer = importerFor(port, typeof scriptUrl === 'string' ? scriptUrl : 'chrome-extension://' + port.extId + '/');
    var invoke = function () {
      var value;
      try {
        value = fn(api, env, env, env, env, env, env, port.fetch, importer);
      } catch (err) {
        report(port.extId, err);
        if (typeof resultId === 'string') postResult(token, resultId, false, err);
        return;
      }
      if (typeof resultId !== 'string') return;
      // Only a real promise is awaited: resolving with any other object
      // would look up its "then", which the page could have planted.
      var isPromise = false;
      try { isPromise = value instanceof PromiseCtor; } catch (e) {}
      if (!isPromise) {
        postResult(token, resultId, true, value);
        return;
      }
      try {
        apply(promiseThen, value, [
          function (v) { postResult(token, resultId, true, v); },
          function (err) { postResult(token, resultId, false, err); }
        ]);
      } catch (e) {
        postResult(token, resultId, true, value);
      }
    };
    if (idle && typeof requestIdleCallbackFn === 'function') {
      apply(requestIdleCallbackFn, W, [invoke]);
    } else if (idle && typeof setTimeoutFn === 'function') {
      apply(setTimeoutFn, W, [invoke, 0]);
    } else {
      invoke();
    }
  }

  // Native answers a call: only with the token of the port that made it.
  function deliver(token, id, resultJson, error) {
    if (typeof id !== 'string') return;
    var entry = pending[id];
    if (entry === undefined || entry.token !== token) return;
    delete pending[id];
    if (error !== null && error !== undefined) {
      entry.reject(new ErrorCtor(StringCtor(error)));
      return;
    }
    var value;
    try {
      value = resultJson === null || resultJson === undefined ? undefined : fromJson(resultJson);
    } catch (e) {
      entry.reject(e);
      return;
    }
    entry.resolve(value);
  }

  // Native reports a storage change (any context's) to a port's onChanged.
  function storageChanged(token, areaName, changesJson) {
    if (typeof token !== 'string' || typeof areaName !== 'string' || typeof changesJson !== 'string') return;
    var port = ports[token];
    if (port === undefined || port.token !== token) return;
    var changes;
    try { changes = fromJson(changesJson); } catch (e) { return; }
    port.storageChanged(areaName, changes);
  }

  // Native delivers a message to an extension's content scripts; returns
  // the JSON of a synchronous sendResponse, or null.
  function dispatch(token, messageJson, senderJson) {
    if (typeof token !== 'string') return null;
    var port = ports[token];
    if (port === undefined || port.token !== token) return null;
    var message;
    var sender;
    try {
      message = fromJson(messageJson);
      sender = fromJson(senderJson === undefined || senderJson === null ? '{}' : senderJson);
    } catch (e) {
      return null;
    }
    var responded = false;
    var response;
    var sendResponse = harden(function sendResponse(value) {
      if (!responded) { responded = true; response = value; }
    });
    port.onMessage.fire(message, sender, sendResponse);
    if (!responded || response === undefined) return null;
    try { return toJson(response); } catch (e) { return null; }
  }

  function expose(name, fn) {
    defineProperty(W, name, hidden(freeze(fn)));
  }
  expose('$RUN', runContentScript);
  expose('$DELIVER', deliver);
  expose('$DISPATCH', dispatch);
  expose('$DEFINE', define);
  expose('$STORAGE_CHANGED', storageChanged);
})();
""".trimIndent()

    /** The private globals a content script or one of its modules is run with. */
    private const val GLOBAL_PARAMS = "chrome, self, window, globalThis, top, parent, frames, fetch"

    /**
     * The JavaScript that runs one content script file through the bootstrap.
     * [token] must come from [ExtensionCallerRegistry.contentScriptToken].
     * Its `import()` calls go to the private loader (see [JsModuleTransform]);
     * a script the tokenizer can't read runs unchanged.
     */
    fun buildContentScriptJs(
        token: String,
        extensionId: String,
        manifestJson: String,
        scriptBody: String,
        idleCallback: Boolean,
        i18nJson: String? = null,
        scriptPath: String = "",
        resultId: String? = null,
    ): String {
        val manifestLiteral = manifestJson.trim().ifEmpty { "{}" }
        val body = try {
            JsModuleTransform.rewriteClassicScript(scriptBody)
        } catch (_: JsModuleTransform.SyntaxError) {
            scriptBody
        }
        val scriptUrl = "chrome-extension://$extensionId/" + scriptPath.trimStart('/')
        // The body goes inside a function whose parameters are the private
        // globals, in a function of its own so that its top-level
        // declarations (`const fetch = ...`) shadow them rather than clash;
        // a trailing line comment in the body cannot swallow the closing
        // brace.
        return "$RUN(" +
            JSONObject.quote(token) + ", " +
            JSONObject.quote(extensionId) + ", " +
            manifestLiteral + ", " +
            ExtensionI18nSupport.literal(i18nJson) + ", " +
            idleCallback + ", " +
            JSONObject.quote(scriptUrl) + ", " +
            "function ($GLOBAL_PARAMS, ${JsModuleTransform.IMPORTER}) { return (function () {\n" +
            body +
            "\n}).call(this); }" +
            (resultId?.let { ", " + JSONObject.quote(it) } ?: "") +
            ");"
    }

    /**
     * Defines a module a content script asked for: [module] (from
     * [JsModuleTransform.transformModule]) becomes a strict async function of
     * the private globals, the importer, `import.meta` and the export hooks.
     */
    fun buildModuleDefineJs(token: String, url: String, module: JsModuleTransform.Module): String {
        val deps = org.json.JSONArray(module.dependencies).toString()
        return "$DEFINE(" +
            JSONObject.quote(token) + ", " +
            JSONObject.quote(url) + ", " +
            deps + ", " +
            "function ($GLOBAL_PARAMS, ${JsModuleTransform.IMPORTER}, ${JsModuleTransform.META}, " +
            "${JsModuleTransform.EXPORT}, ${JsModuleTransform.DEPS}, ${JsModuleTransform.STAR}) {\n" +
            "\"use strict\"; return (async function () {\n" +
            module.body +
            "\n})();\n});\n//# sourceURL=" + url
    }

    /** Native answer to a content script's call, for `evaluateJavascript`. */
    fun buildDeliverJs(token: String, jsRequestId: String, resultJson: String?, error: String?): String =
        "$DELIVER(" +
            JSONObject.quote(token) + ", " +
            JSONObject.quote(jsRequestId) + ", " +
            (resultJson?.let { JSONObject.quote(it) } ?: "null") + ", " +
            (error?.let { JSONObject.quote(it) } ?: "null") + ");"

    /** A chrome.storage change for a page's content scripts, for `evaluateJavascript`. */
    fun buildStorageChangedJs(token: String, area: String, changesJson: String): String =
        "$STORAGE_CHANGED(" +
            JSONObject.quote(token) + ", " +
            JSONObject.quote(area) + ", " +
            JSONObject.quote(changesJson) + ");"

    /** A runtime message to an extension's content scripts, for `evaluateJavascript`. */
    fun buildDispatchJs(token: String, messageJson: String, senderJson: String): String =
        "$DISPATCH(" +
            JSONObject.quote(token) + ", " +
            JSONObject.quote(messageJson) + ", " +
            JSONObject.quote(senderJson) + ");"
}
