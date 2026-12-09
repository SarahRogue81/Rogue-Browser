import 'package:flutter_test/flutter_test.dart';

import 'package:rogue_browser/src/extensions/chrome_api_js.dart';

void main() {
  group('ChromeApiJs code generation', () {
    test('buildCwsInterceptorJs intercepts Add to Chrome clicks and extracts 32-char IDs', () {
      final js = ChromeApiJs.buildCwsInterceptorJs();

      expect(js, contains('add to chrome'));
      expect(js, contains('([a-p]{32})'));
      expect(js, contains('clients2.google.com/service/update2/crx'));
      expect(js, isNot(contains('RogueExtensionBridge')));
      expect(js, contains('__rogueNative.requestCwsInstall'));
      expect(js, contains('event.preventDefault()'));
    });
  });
}
