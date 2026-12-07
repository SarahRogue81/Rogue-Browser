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
 * What remains: the content script's own code still uses the page's
 * built-ins and DOM, so anything it passes to them (or reads from a data
 * object through a property the page defined on `Object.prototype`) is
 * visible to the page. Scripts that look for the API on `window.chrome` or
 * `globalThis.chrome` instead of the `chrome` variable do not find it.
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
  var channel = W.$CHANNEL_NAME;
  var channelPost = channel ? channel.postMessage : undefined;

  if (apply(hasOwn, W, ['$RUN'])) return;
  var i18nFactory = ${ExtensionI18nSupport.FACTORY_JS};
  var i18nDeps = {
    __proto__: null, hasOwn: hasOwn, keys: keys, create: create, apply: apply,
    StringCtor: StringCtor, isArray: isArray, TypeErrorCtor: TypeErrorCtor
  };
  try { delete W.$CHANNEL_NAME; } catch (e) {}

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
        var p = call('storage', 'set', { __proto__: null, area: areaName, items: payload });
        p = apply(promiseThen, p, [function (res) {
          var ks = keys(payload);
          if (ks.length > 0) {
            var changes = {};
            for (var i = 0; i < ks.length; i++) {
              var change = {};
              put(change, 'newValue', payload[ks[i]]);
              put(changes, ks[i], change);
            }
            onChanged.fire(changes, areaName);
          }
          return res;
        }]);
        return settle(p, callback);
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

  var ports = create(null);

  function runContentScript(token, extId, manifest, i18nData, idle, fn) {
    if (typeof token !== 'string' || typeof fn !== 'function') return;
    var port = ports[token];
    if (port === undefined) {
      port = makePort(token, StringCtor(extId), manifest, i18nData);
      ports[token] = port;
    }
    var api = port.api;
    var invoke = function () {
      try { fn(api); } catch (err) { report(port.extId, err); }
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
})();
""".trimIndent()

    /**
     * The JavaScript that runs one content script file through the bootstrap.
     * [token] must come from [ExtensionCallerRegistry.contentScriptToken].
     */
    fun buildContentScriptJs(
        token: String,
        extensionId: String,
        manifestJson: String,
        scriptBody: String,
        idleCallback: Boolean,
        i18nJson: String? = null,
    ): String {
        val manifestLiteral = manifestJson.trim().ifEmpty { "{}" }
        // The body goes inside a function whose only parameter is chrome; a
        // trailing line comment in the body cannot swallow the closing brace.
        return "$RUN(" +
            JSONObject.quote(token) + ", " +
            JSONObject.quote(extensionId) + ", " +
            manifestLiteral + ", " +
            ExtensionI18nSupport.literal(i18nJson) + ", " +
            idleCallback + ", function (chrome) {\n" +
            scriptBody +
            "\n});"
    }

    /** Native answer to a content script's call, for `evaluateJavascript`. */
    fun buildDeliverJs(token: String, jsRequestId: String, resultJson: String?, error: String?): String =
        "$DELIVER(" +
            JSONObject.quote(token) + ", " +
            JSONObject.quote(jsRequestId) + ", " +
            (resultJson?.let { JSONObject.quote(it) } ?: "null") + ", " +
            (error?.let { JSONObject.quote(it) } ?: "null") + ");"

    /** A runtime message to an extension's content scripts, for `evaluateJavascript`. */
    fun buildDispatchJs(token: String, messageJson: String, senderJson: String): String =
        "$DISPATCH(" +
            JSONObject.quote(token) + ", " +
            JSONObject.quote(messageJson) + ", " +
            JSONObject.quote(senderJson) + ");"
}
