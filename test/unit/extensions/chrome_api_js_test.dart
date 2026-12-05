import 'package:flutter_test/flutter_test.dart';

import 'package:rogue_browser/src/extensions/chrome_api_js.dart';

void main() {
  group('ChromeApiJs code generation', () {
    test('buildChromeApiFactoryJs exposes runtime, storage, and tabs with Promise + callback support', () {
      final js = ChromeApiJs.buildChromeApiFactoryJs();

      expect(js, contains('window.__rogueCreateChromeApi'));
      expect(js, contains('window.__rogueResolveExtensionCall'));
      expect(js, contains('window.__rogueDispatchRuntimeMessage'));
      expect(js, contains('RogueExtensionBridge.postApiCall'));
      expect(js, contains('__rogueNative.postExtensionMessage'));

      // Promise + callback wrapper
      expect(js, contains('invokeWithCallbackOrPromise'));
      expect(js, contains('runtimeObj.lastError'));

      // Required APIs
      expect(js, contains('getManifest'));
      expect(js, contains('getURL'));
      expect(js, contains('sendMessage'));
      expect(js, contains('onMessage'));
      expect(js, contains("createStorageArea('local')"));
      expect(js, contains("createStorageArea('sync')"));
      expect(js, contains('onChanged'));
      expect(js, contains('tabsApi'));
      expect(js, contains('getCurrent'));
    });

    test('buildExtensionShimJs embeds extensionId and manifest JSON safely', () {
      final js = ChromeApiJs.buildExtensionShimJs(
        extensionId: 'abcdefghijklmnopabcdefghijklmnop',
        manifest: const <String, dynamic>{
          'manifest_version': 3,
          'name': 'Test Ext',
          'version': '1.0.0',
        },
      );

      expect(js, contains('"abcdefghijklmnopabcdefghijklmnop"'));
      expect(js, contains('"Test Ext"'));
      expect(js, contains('window.chrome = api;'));
      expect(js, contains('window.__rogueChromeShimReady = true;'));

      final xssSafe = ChromeApiJs.buildExtensionShimJs(
        extensionId: 'abcdefghijklmnopabcdefghijklmnop',
        manifest: const <String, dynamic>{
          'manifest_version': 3,
          'name': '</script><script>alert(1)</script>',
          'version': '1.0.0',
        },
      );
      expect(xssSafe, isNot(contains('</script>')));
      expect(xssSafe, contains(r'<\/script>'));
    });

    test('buildContentScriptWrapperJs scopes chrome and supports idleCallback', () {
      final immediate = ChromeApiJs.buildContentScriptWrapperJs(
        extensionId: 'abcdefghijklmnopabcdefghijklmnop',
        manifest: const <String, dynamic>{'manifest_version': 3},
        scriptBody: 'console.log("hi");',
        idleCallback: false,
      );
      expect(immediate, contains('console.log("hi");'));
      expect(immediate, isNot(contains('requestIdleCallback')));
      // Like Chrome, content scripts get no chrome.tabs; removed before the
      // script body runs.
      expect(
        immediate.indexOf('delete chromeApi.tabs;'),
        allOf(isNonNegative, lessThan(immediate.indexOf('console.log("hi");'))),
      );

      final idle = ChromeApiJs.buildContentScriptWrapperJs(
        extensionId: 'abcdefghijklmnopabcdefghijklmnop',
        manifest: const <String, dynamic>{'manifest_version': 3},
        scriptBody: 'console.log("idle");',
        idleCallback: true,
      );
      expect(idle, contains('requestIdleCallback'));
      expect(idle, contains('console.log("idle");'));
    });

    test('buildCwsInterceptorJs intercepts Add to Chrome clicks and extracts 32-char IDs', () {
      final js = ChromeApiJs.buildCwsInterceptorJs();

      expect(js, contains('add to chrome'));
      expect(js, contains('([a-p]{32})'));
      expect(js, contains('clients2.google.com/service/update2/crx'));
      expect(js, contains('RogueExtensionBridge.requestCwsInstall'));
      expect(js, contains('__rogueNative.requestCwsInstall'));
      expect(js, contains('event.preventDefault()'));
    });
  });
}
