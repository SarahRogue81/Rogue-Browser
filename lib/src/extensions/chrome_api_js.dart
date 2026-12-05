import 'dart:convert';

/// Generates pure-JS shims for MV3 `chrome.*` APIs and Chrome Web Store
/// "Add to Chrome" interception inside Android WebView pages and popups.
class ChromeApiJs {
  ChromeApiJs._();

  /// Idempotent JS factory defining `window.__rogueCreateChromeApi(extId, manifest)`,
  /// `window.__rogueResolveExtensionCall(requestId, result, error)`, and
  /// `window.__rogueDispatchRuntimeMessage(extId, message, sender)`.
  static String buildChromeApiFactoryJs() {
    return r'''
(function () {
  if (window.__rogueChromeFactoryReady && typeof window.__rogueCreateChromeApi === 'function') {
    return;
  }

  var pendingCalls = window.__roguePendingApiCalls || {};
  window.__roguePendingApiCalls = pendingCalls;

  var runtimeListeners = window.__rogueRuntimeListeners || {};
  window.__rogueRuntimeListeners = runtimeListeners;

  var storageChangeListeners = window.__rogueStorageChangeListeners || {};
  window.__rogueStorageChangeListeners = storageChangeListeners;

  var requestSeq = window.__rogueApiSeq || 0;

  function nextRequestId(extId) {
    requestSeq += 1;
    window.__rogueApiSeq = requestSeq;
    return 'rogue_ext_' + extId + '_' + Date.now() + '_' + requestSeq;
  }

  function postToNativeBridge(requestId, extId, namespace, method, argsJson) {
    if (window.RogueExtensionBridge && typeof window.RogueExtensionBridge.postApiCall === 'function') {
      window.RogueExtensionBridge.postApiCall(requestId, extId, namespace, method, argsJson);
      return true;
    }
    if (window.__rogueNative && typeof window.__rogueNative.postExtensionMessage === 'function') {
      window.__rogueNative.postExtensionMessage(requestId, extId, namespace, method, argsJson);
      return true;
    }
    return false;
  }

  window.__rogueCallExtensionApi = function (extId, namespace, method, args) {
    return new Promise(function (resolve, reject) {
      var hasBridge = (window.RogueExtensionBridge && typeof window.RogueExtensionBridge.postApiCall === 'function') ||
        (window.__rogueNative && typeof window.__rogueNative.postExtensionMessage === 'function');
      if (!hasBridge) {
        reject(new Error('RogueExtensionBridge is not available'));
        return;
      }
      var requestId = nextRequestId(extId);
      pendingCalls[requestId] = { resolve: resolve, reject: reject };
      try {
        postToNativeBridge(requestId, String(extId), String(namespace), String(method), JSON.stringify(args || {}));
      } catch (err) {
        delete pendingCalls[requestId];
        reject(err instanceof Error ? err : new Error(String(err)));
      }
    });
  };

  window.__rogueResolveExtensionCall = function (requestId, result, errorMessage) {
    var entry = pendingCalls[requestId];
    if (!entry) {
      return;
    }
    delete pendingCalls[requestId];
    if (errorMessage !== null && errorMessage !== undefined) {
      entry.reject(new Error(String(errorMessage)));
    } else {
      entry.resolve(result);
    }
  };

  window.__rogueDispatchRuntimeMessage = function (extId, message, sender) {
    var set = runtimeListeners[extId];
    if (!set || set.length === 0) {
      return undefined;
    }
    var responseValue;
    var resolved = false;
    var sendResponse = function (val) {
      if (!resolved) {
        resolved = true;
        responseValue = val;
      }
    };
    for (var i = 0; i < set.length; i++) {
      try {
        set[i](message, sender || { id: extId }, sendResponse);
      } catch (e) {
        if (typeof console !== 'undefined' && console.error) {
          console.error('[RogueExt] onMessage listener error:', e);
        }
      }
    }
    return responseValue;
  };

  function emitStorageChanged(extId, areaName, changes) {
    var set = storageChangeListeners[extId];
    if (!set || set.length === 0) {
      return;
    }
    for (var i = 0; i < set.length; i++) {
      try {
        set[i](changes, areaName);
      } catch (e) {
        if (typeof console !== 'undefined' && console.error) {
          console.error('[RogueExt] storage.onChanged listener error:', e);
        }
      }
    }
  }

  function makeEventTarget(bucket, extId) {
    if (!bucket[extId]) {
      bucket[extId] = [];
    }
    return {
      addListener: function (fn) {
        if (typeof fn === 'function' && bucket[extId].indexOf(fn) === -1) {
          bucket[extId].push(fn);
        }
      },
      removeListener: function (fn) {
        var idx = bucket[extId].indexOf(fn);
        if (idx !== -1) {
          bucket[extId].splice(idx, 1);
        }
      },
      hasListener: function (fn) {
        return bucket[extId].indexOf(fn) !== -1;
      }
    };
  }

  function invokeWithCallbackOrPromise(promiseFactory, callback, runtimeObj) {
    var promise = promiseFactory();
    if (typeof callback === 'function') {
      promise.then(
        function (res) {
          runtimeObj.lastError = undefined;
          try {
            callback(res);
          } finally {
            runtimeObj.lastError = undefined;
          }
        },
        function (err) {
          runtimeObj.lastError = { message: err && err.message ? String(err.message) : String(err) };
          try {
            callback(undefined);
          } finally {
            runtimeObj.lastError = undefined;
          }
        }
      );
      return undefined;
    }
    return promise;
  }

  window.__rogueCreateChromeApi = function (extId, manifestObj) {
    var cleanExtId = String(extId);
    var manifestCopy = manifestObj || { manifest_version: 3, name: cleanExtId, version: '1.0.0' };

    var runtimeApi = {
      id: cleanExtId,
      lastError: undefined,
      getManifest: function () {
        return manifestCopy;
      },
      getURL: function (path) {
        var cleanPath = String(path || '').replace(/^\/+/, '');
        return 'chrome-extension://' + cleanExtId + '/' + cleanPath;
      },
      sendMessage: function () {
        var argList = Array.prototype.slice.call(arguments);
        var callback;
        if (argList.length > 0 && typeof argList[argList.length - 1] === 'function') {
          callback = argList.pop();
        }
        var targetExtensionId = cleanExtId;
        var message;
        var options = {};
        if (argList.length >= 2 && typeof argList[0] === 'string') {
          targetExtensionId = argList[0];
          message = argList[1];
          if (argList.length >= 3 && typeof argList[2] === 'object' && argList[2] !== null) {
            options = argList[2];
          }
        } else if (argList.length >= 1) {
          message = argList[0];
          if (argList.length >= 2 && typeof argList[1] === 'object' && argList[1] !== null) {
            options = argList[1];
          }
        }
        return invokeWithCallbackOrPromise(
          function () {
            return window.__rogueCallExtensionApi(cleanExtId, 'runtime', 'sendMessage', {
              targetExtensionId: targetExtensionId,
              message: message === undefined ? null : message,
              options: options
            });
          },
          callback,
          runtimeApi
        );
      },
      onMessage: makeEventTarget(runtimeListeners, cleanExtId)
    };

    function createStorageArea(areaName) {
      return {
        get: function (keys, callback) {
          var actualKeys = keys;
          var cb = callback;
          if (typeof keys === 'function') {
            cb = keys;
            actualKeys = null;
          }
          return invokeWithCallbackOrPromise(
            function () {
              return window.__rogueCallExtensionApi(cleanExtId, 'storage', 'get', {
                area: areaName,
                keys: actualKeys === undefined ? null : actualKeys
              });
            },
            cb,
            runtimeApi
          );
        },
        set: function (items, callback) {
          var payload = items || {};
          return invokeWithCallbackOrPromise(
            function () {
              return window.__rogueCallExtensionApi(cleanExtId, 'storage', 'set', {
                area: areaName,
                items: payload
              }).then(function (res) {
                var changes = {};
                var keys = Object.keys(payload);
                for (var i = 0; i < keys.length; i++) {
                  changes[keys[i]] = { newValue: payload[keys[i]] };
                }
                if (keys.length > 0) {
                  emitStorageChanged(cleanExtId, areaName, changes);
                }
                return res;
              });
            },
            callback,
            runtimeApi
          );
        },
        remove: function (keys, callback) {
          return invokeWithCallbackOrPromise(
            function () {
              return window.__rogueCallExtensionApi(cleanExtId, 'storage', 'remove', {
                area: areaName,
                keys: keys
              });
            },
            callback,
            runtimeApi
          );
        },
        clear: function (callback) {
          return invokeWithCallbackOrPromise(
            function () {
              return window.__rogueCallExtensionApi(cleanExtId, 'storage', 'clear', {
                area: areaName
              });
            },
            callback,
            runtimeApi
          );
        }
      };
    }

    var tabsApi = {
      query: function (queryInfo, callback) {
        var qi = queryInfo;
        var cb = callback;
        if (typeof queryInfo === 'function') {
          cb = queryInfo;
          qi = {};
        }
        return invokeWithCallbackOrPromise(
          function () {
            return window.__rogueCallExtensionApi(cleanExtId, 'tabs', 'query', {
              queryInfo: qi || {}
            });
          },
          cb,
          runtimeApi
        );
      },
      create: function (createProperties, callback) {
        return invokeWithCallbackOrPromise(
          function () {
            return window.__rogueCallExtensionApi(cleanExtId, 'tabs', 'create', {
              createProperties: createProperties || {}
            });
          },
          callback,
          runtimeApi
        );
      },
      update: function () {
        var argList = Array.prototype.slice.call(arguments);
        var cb;
        if (argList.length > 0 && typeof argList[argList.length - 1] === 'function') {
          cb = argList.pop();
        }
        var tabId = null;
        var updateProperties = {};
        if (argList.length >= 2 && typeof argList[0] === 'number') {
          tabId = argList[0];
          updateProperties = argList[1] || {};
        } else if (argList.length >= 1) {
          updateProperties = argList[0] || {};
        }
        return invokeWithCallbackOrPromise(
          function () {
            return window.__rogueCallExtensionApi(cleanExtId, 'tabs', 'update', {
              tabId: tabId,
              updateProperties: updateProperties
            });
          },
          cb,
          runtimeApi
        );
      },
      getCurrent: function (callback) {
        return invokeWithCallbackOrPromise(
          function () {
            return window.__rogueCallExtensionApi(cleanExtId, 'tabs', 'getCurrent', {});
          },
          callback,
          runtimeApi
        );
      },
      sendMessage: function () {
        var argList = Array.prototype.slice.call(arguments);
        var cb;
        if (argList.length > 0 && typeof argList[argList.length - 1] === 'function') {
          cb = argList.pop();
        }
        var tabId = argList.length >= 1 ? argList[0] : null;
        var message = argList.length >= 2 ? argList[1] : null;
        var options = (argList.length >= 3 && typeof argList[2] === 'object' && argList[2] !== null)
          ? argList[2]
          : {};
        return invokeWithCallbackOrPromise(
          function () {
            return window.__rogueCallExtensionApi(cleanExtId, 'tabs', 'sendMessage', {
              tabId: tabId,
              message: message === undefined ? null : message,
              options: options
            });
          },
          cb,
          runtimeApi
        );
      }
    };

    return {
      runtime: runtimeApi,
      storage: {
        local: createStorageArea('local'),
        sync: createStorageArea('sync'),
        onChanged: makeEventTarget(storageChangeListeners, cleanExtId)
      },
      tabs: tabsApi
    };
  };

  window.__rogueChromeFactoryReady = true;
})();
''';
  }

  /// Generates an idempotent shim assigning `window.chrome` for [extensionId]
  /// and [manifest]. Used in `chrome-extension://` popups and fallback hooks.
  static String buildExtensionShimJs({
    required String extensionId,
    required Map<String, dynamic> manifest,
  }) {
    final encodedId = jsonEncode(extensionId).replaceAll('</', r'<\/');
    final encodedManifest = jsonEncode(manifest).replaceAll('</', r'<\/');
    return '''
${buildChromeApiFactoryJs()}
(function () {
  var api = window.__rogueCreateChromeApi($encodedId, $encodedManifest);
  window.chrome = api;
  window.__rogueChromeShimReady = true;
})();
''';
  }

  /// Wraps a content script body so it executes with a scoped `chrome` API
  /// object (and binds `window.chrome` if unset) without crashing host pages.
  static String buildContentScriptWrapperJs({
    required String extensionId,
    required Map<String, dynamic> manifest,
    required String scriptBody,
    bool idleCallback = false,
  }) {
    final encodedId = jsonEncode(extensionId).replaceAll('</', r'<\/');
    final encodedManifest = jsonEncode(manifest).replaceAll('</', r'<\/');
    final runner = '''
(function () {
  var chromeApi = window.__rogueCreateChromeApi($encodedId, $encodedManifest);
  // Like Chrome, content scripts get no chrome.tabs.
  delete chromeApi.tabs;
  if (!window.chrome) {
    window.chrome = chromeApi;
  }
  (function (chrome) {
    try {
$scriptBody
    } catch (err) {
      if (typeof console !== 'undefined' && console.error) {
        console.error('[RogueExt ' + $encodedId + '] content script error:', err);
      }
    }
  })(chromeApi);
})();
''';

    if (!idleCallback) {
      return '''
${buildChromeApiFactoryJs()}
$runner
''';
    }

    return '''
${buildChromeApiFactoryJs()}
(window.requestIdleCallback || function (cb) { setTimeout(cb, 0); })(function () {
$runner
});
''';
  }

  /// Generates the Chrome Web Store "Add to Chrome" DOM & click interceptor.
  static String buildCwsInterceptorJs() {
    return r'''
(function () {
  if (window.__rogueCwsInterceptorInstalled) {
    return;
  }
  window.__rogueCwsInterceptorInstalled = true;

  var EXT_ID_REGEX = /([a-p]{32})/;

  function extractExtensionId(el) {
    var node = el;
    while (node && node !== document) {
      if (node.getAttribute) {
        var attrs = ['data-item-id', 'data-extension-id', 'href'];
        for (var i = 0; i < attrs.length; i++) {
          var val = node.getAttribute(attrs[i]);
          if (val) {
            var m = EXT_ID_REGEX.exec(val);
            if (m) return m[1];
          }
        }
      }
      node = node.parentElement;
    }
    var urlMatch = EXT_ID_REGEX.exec(window.location.href || '');
    return urlMatch ? urlMatch[1] : null;
  }

  function buildCrxDownloadUrl(extId) {
    return 'https://clients2.google.com/service/update2/crx?response=redirect' +
      '&prodversion=136.0.7103.0&acceptformat=crx2,crx3&x=id%3D' +
      encodeURIComponent(extId) + '%26installsource%3Dondemand%26uc';
  }

  function isAddToChromeControl(target) {
    var node = target;
    for (var depth = 0; node && depth < 6; depth++) {
      if (node.tagName === 'BUTTON' || node.getAttribute && node.getAttribute('role') === 'button') {
        var label = ((node.innerText || node.textContent || '') + ' ' + (node.getAttribute('aria-label') || '')).trim().toLowerCase();
        if (label.indexOf('add to chrome') !== -1 || label === 'install' || label.indexOf('add extension') !== -1) {
          return node;
        }
      }
      node = node.parentElement;
    }
    return null;
  }

  function onDocumentClick(event) {
    var btn = isAddToChromeControl(event.target);
    if (!btn) {
      return;
    }
    var extId = extractExtensionId(btn);
    if (!extId) {
      return;
    }
    if (window.RogueExtensionBridge && typeof window.RogueExtensionBridge.requestCwsInstall === 'function') {
      event.preventDefault();
      event.stopPropagation();
      window.RogueExtensionBridge.requestCwsInstall(extId, buildCrxDownloadUrl(extId), window.location.href);
    } else if (window.__rogueNative && typeof window.__rogueNative.requestCwsInstall === 'function') {
      event.preventDefault();
      event.stopPropagation();
      window.__rogueNative.requestCwsInstall(extId, buildCrxDownloadUrl(extId), window.location.href);
    }
  }

  document.addEventListener('click', onDocumentClick, true);
})();
''';
  }
}
