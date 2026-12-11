import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:rogue_browser/src/contracts/extension_port.dart';
import 'package:rogue_browser/src/contracts/models.dart';
import 'package:rogue_browser/src/contracts/webview_port.dart';
import 'package:rogue_browser/src/extensions/extension_popup_sheet.dart';

class _FakeWebViewController implements WebViewControllerPort {
  final StreamController<WebViewEvent> controller =
      StreamController<WebViewEvent>.broadcast();

  final List<String> respondedIds = <String>[];
  final Map<String, dynamic> respondedResults = <String, dynamic>{};
  final Map<String, String?> respondedErrors = <String, String?>{};
  bool reloaded = false;
  bool disposed = false;

  void emit(WebViewEvent event) => controller.add(event);

  @override
  Stream<WebViewEvent> get events => controller.stream;

  @override
  int get viewId => 7;

  @override
  Future<String?> dispatchExtensionMessage(
    String extensionId,
    String messageJson,
  ) async =>
      null;

  @override
  Future<void> injectExtensionCss({
    required String extensionId,
    List<String> files = const <String>[],
    String? css,
    String origin = 'AUTHOR',
    bool remove = false,
  }) async {}

  @override
  Future<String?> executeExtensionScript({
    required String extensionId,
    List<String> files = const <String>[],
    String? func,
    String argsJson = '[]',
    String world = 'ISOLATED',
  }) async => 'null';

  @override
  Future<void> respondHttpAuth(
    String requestId, {
    String? username,
    String? password,
  }) async {}

  @override
  Future<void> respondCwsCall(
    String requestId, {
    Object? result,
    String? error,
  }) async {}

  @override
  Future<void> respondExtensionMessage(
    String requestId, {
    dynamic result,
    String? error,
  }) async {
    respondedIds.add(requestId);
    respondedResults[requestId] = result;
    respondedErrors[requestId] = error;
  }

  @override
  Future<void> reload() async {
    reloaded = true;
  }

  @override
  Future<String?> saveWebArchive(String filePath) async => null;

  @override
  Future<void> dispose() async {
    disposed = true;
    await controller.close();
  }

  @override
  Future<String?> captureHtml() async => null;

  @override
  Future<void> clearMatches() async {}

  @override
  Future<bool> enterPip() async => false;

  @override
  Future<String?> evaluateJavascript(String script) async => null;

  @override
  Future<void> execEditCommand(WebViewEditCommand command) async {}

  @override
  Future<void> findAllAsync(String query) async {}

  @override
  Future<void> findNext({bool forward = true}) async {}

  @override
  Future<void> goBack() async {}

  @override
  Future<void> goForward() async {}

  @override
  Future<void> loadUrl(String url, {Map<String, String>? headers}) async {}

  @override
  Future<void> restorePageMenuSelection() async {}

  @override
  Future<bool> keepSelectionForMenu() async => false;

  @override
  Future<void> sendEditKey(PageEditKey key) async {}

  @override
  Future<Uint8List?> captureVisibleTab() async => null;

  @override
  Future<void> focusPage() async {}

  @override
  Future<void> setMutedSites(List<String> sites) async {}

  @override
  Future<void> reloadBypassingCache() async {}

  @override
  Future<void> printPage({String? jobName}) async {}

  @override
  Future<void> setProfileContext(
    String profileId, {
    bool incognito = false,
  }) async {}

  @override
  Future<void> setUserAgent(String userAgent) async {}

  @override
  Future<void> stopLoading() async {}
}

class _FakeWebViewFactory implements WebViewFactory {
  WebViewCreationParams? lastParams;
  _FakeWebViewController? lastController;
  Key? lastKey;

  @override
  Widget buildView({
    Key? key,
    required WebViewCreationParams params,
    required void Function(WebViewControllerPort controller) onControllerCreated,
  }) {
    lastParams = params;
    lastKey = key;
    final ctrl = _FakeWebViewController();
    lastController = ctrl;
    onControllerCreated(ctrl);
    return Container(
      key: const Key('fake_popup_webview'),
      color: const Color(0xFFFFFFFF),
    );
  }
}

class _FakeExtensionService implements ExtensionServicePort {
  String? lastNamespace;
  String? lastMethod;

  @override
  Stream<List<ExtensionRecord>> get extensionsStream =>
      const Stream<List<ExtensionRecord>>.empty();

  @override
  List<ExtensionRecord> get installedExtensions => const <ExtensionRecord>[];

  @override
  List<ExtensionRecord> getActiveExtensions({
    required String profileId,
    String? url,
  }) =>
      const <ExtensionRecord>[];

  @override
  List<ExtensionRecord> getFullAccessExtensions(String profileId) =>
      const <ExtensionRecord>[];

  @override
  List<ExtensionRecord> getPinnedExtensions(String profileId) =>
      const <ExtensionRecord>[];

  @override
  Future<dynamic> handleJsApiCall({
    required String extensionId,
    required String profileId,
    required String namespace,
    required String method,
    Map<String, dynamic> args = const <String, dynamic>{},
    String? callerUrl,
    String? callerTabId,
    int callerFrameId = 0,
  }) async {
    lastNamespace = namespace;
    lastMethod = method;
    if (method == 'fail') {
      throw StateError('Simulated error');
    }
    return <String, dynamic>{'highlightColor': '#1a73e8'};
  }

  @override
  Future<void> initialize() async {}

  @override
  Future<ExtensionInstallResult> installFromCrxBytes(
    Uint8List crxBytes, {
    String? extensionIdHint,
    String? profileId,
  }) async =>
      const ExtensionInstallResult(success: false);

  @override
  Future<ExtensionInstallResult> installFromCws({
    required String extensionId,
    String? crxUrl,
    String? profileId,
    String? approvedManifestJson,
  }) async =>
      const ExtensionInstallResult(success: false);

  @override
  String? resolveExtensionAssetUrl(String extensionId, String relativePath) {
    return 'chrome-extension://$extensionId/${relativePath.replaceFirst(RegExp(r'^/+'), '')}';
  }

  @override
  Future<void> setEnabled({
    required String extensionId,
    required String profileId,
    required bool enabled,
  }) async {}

  @override
  Future<void> setFullAccess({
    required String extensionId,
    required String profileId,
    required bool fullAccess,
  }) async {}

  @override
  Future<void> setPinned({
    required String extensionId,
    required String profileId,
    required bool pinned,
  }) async {}

  @override
  Future<void> syncNative(String profileId) async {}

  @override
  Future<void> uninstall(String extensionId) async {}

  @override
  Future<void> setSiteAccess({
    required String extensionId,
    required String profileId,
    required SiteAccess access,
    List<String>? allowedSites,
  }) async {}

  @override
  bool pinNewExtensionsFor(String profileId) => true;

  @override
  Future<void> setPinNewExtensions(String profileId, bool value) async {}

  @override
  bool developerModeFor(String profileId) => false;

  @override
  Future<void> setDeveloperMode(String profileId, bool value) async {}
}

void main() {
  final sampleExt = ExtensionRecord(
    id: 'abcdefghijklmnopabcdefghijklmnop',
    name: 'Rogue Content & Popup',
    version: '1.2.0',
    installPath: '/data/ext/abc',
    popupPath: 'popup.html',
    installedAt: DateTime.utc(2026, 11, 30),
  );

  testWidgets('ExtensionPopupSheet loads chrome-extension:// popup and bridges JS API calls', (tester) async {
    final factory = _FakeWebViewFactory();
    final service = _FakeExtensionService();
    var closed = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: ExtensionPopupSheet(
              extensionRecord: sampleExt,
              profileId: 'p1',
              webViewFactory: factory,
              extensionService: service,
              onClose: () => closed = true,
            ),
          ),
        ),
      ),
    );

    expect(find.text('Rogue Content & Popup'), findsOneWidget);
    expect(find.byKey(const Key('fake_popup_webview')), findsOneWidget);
    expect(
      factory.lastParams?.initialUrl,
      'chrome-extension://${sampleExt.id}/popup.html',
    );
    expect(find.byType(LinearProgressIndicator), findsOneWidget);

    // Simulate page finished -> progress indicator hides
    factory.lastController!.emit(
      PageFinishedEvent('chrome-extension://${sampleExt.id}/popup.html'),
    );
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsNothing);

    // Simulate ExtensionApiCallEvent success & error
    factory.lastController!.emit(
      ExtensionApiCallEvent(
        requestId: 'call_1',
        extensionId: sampleExt.id,
        namespace: 'storage',
        method: 'get',
        args: const <String, dynamic>{'keys': <String>['highlightColor']},
      ),
    );
    await tester.pump();
    expect(service.lastNamespace, 'storage');
    expect(service.lastMethod, 'get');
    expect(factory.lastController!.respondedIds, contains('call_1'));
    expect(
      factory.lastController!.respondedResults['call_1'],
      <String, dynamic>{'highlightColor': '#1a73e8'},
    );

    factory.lastController!.emit(
      ExtensionApiCallEvent(
        requestId: 'call_err',
        extensionId: sampleExt.id,
        namespace: 'storage',
        method: 'fail',
      ),
    );
    await tester.pump();
    expect(factory.lastController!.respondedErrors['call_err'], contains('Simulated error'));

    // Reload & Close buttons
    await tester.tap(find.byIcon(Icons.refresh));
    expect(factory.lastController!.reloaded, isTrue);

    await tester.tap(find.byIcon(Icons.close));
    expect(closed, isTrue);
  });

  testWidgets('ExtensionPopupSheet renders cleanly without overflow at narrow 280x600, short 400x280, and ultra-small 180x180 viewports', (tester) async {
    for (final size in const <Size>[Size(280, 600), Size(400, 280), Size(180, 180)]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final factory = _FakeWebViewFactory();
      final service = _FakeExtensionService();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: ExtensionPopupSheet(
                extensionRecord: sampleExt,
                profileId: 'default',
                webViewFactory: factory,
                extensionService: service,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull, reason: 'No overflow at $size');
    }
  });

  testWidgets('ExtensionPopupSheet and showExtensionPopup render without overflow at 120x120 and 100x100 viewports', (tester) async {
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    for (final size in const <Size>[Size(120, 120), Size(100, 100)]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;

      final factory = _FakeWebViewFactory();
      final service = _FakeExtensionService();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) {
                return ElevatedButton(
                  onPressed: () {
                    unawaited(
                      showExtensionPopup(
                        context: context,
                        extensionRecord: sampleExt,
                        profileId: 'default',
                        webViewFactory: factory,
                        extensionService: service,
                      ),
                    );
                  },
                  child: const Text('Open Tiny'),
                );
              },
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Tiny'));
      // Bounded pumps: LinearProgressIndicator animates continuously while loading.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        tester.takeException(),
        isNull,
        reason: 'No dialog overflow at $size while loading',
      );
      expect(find.byType(ExtensionPopupSheet), findsOneWidget);

      factory.lastController!.emit(
        PageFinishedEvent('chrome-extension://${sampleExt.id}/popup.html'),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(
        tester.takeException(),
        isNull,
        reason: 'No dialog overflow at $size after load',
      );

      await tester.tap(find.byIcon(Icons.close));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(ExtensionPopupSheet), findsNothing);

      // Also verify fallback view (no popupPath) at tiny viewports.
      final noPopupExt = sampleExt.copyWith(clearPopupPath: true);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: ExtensionPopupSheet(
                extensionRecord: noPopupExt,
                profileId: 'default',
                webViewFactory: _FakeWebViewFactory(),
                extensionService: _FakeExtensionService(),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(
        tester.takeException(),
        isNull,
        reason: 'No fallback sheet overflow at $size',
      );
    }
  });

  testWidgets('showExtensionPopup renders cleanly without overflow at ultra-small 180x180 viewport', (tester) async {
    tester.view.physicalSize = const Size(180, 180);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final factory = _FakeWebViewFactory();
    final service = _FakeExtensionService();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              return ElevatedButton(
                onPressed: () {
                  unawaited(
                    showExtensionPopup(
                      context: context,
                      extensionRecord: sampleExt,
                      profileId: 'default',
                      webViewFactory: factory,
                      extensionService: service,
                    ),
                  );
                },
                child: const Text('Open'),
              );
            },
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(tester.takeException(), isNull, reason: 'No dialog overflow at 180x180');
    expect(find.byType(ExtensionPopupSheet), findsOneWidget);

    factory.lastController!.emit(
      PageFinishedEvent('chrome-extension://${sampleExt.id}/popup.html'),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: 'No dialog overflow after load at 180x180');

    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();
  });

  testWidgets('showExtensionPopup without popupPath renders cleanly at 180x180 viewport', (tester) async {
    tester.view.physicalSize = const Size(180, 180);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final noPopupExt = sampleExt.copyWith(clearPopupPath: true);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              return ElevatedButton(
                onPressed: () {
                  unawaited(
                    showExtensionPopup(
                      context: context,
                      extensionRecord: noPopupExt,
                      profileId: 'default',
                      webViewFactory: _FakeWebViewFactory(),
                      extensionService: _FakeExtensionService(),
                    ),
                  );
                },
                child: const Text('Open NoPopup'),
              );
            },
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open NoPopup'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: 'No fallback overflow at 180x180');
    expect(find.byType(ExtensionPopupSheet), findsOneWidget);

    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();
  });

  testWidgets('ExtensionPopupSheet sizes to its page, as Chrome: 25 to 800 by 25 to 600', (tester) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final page = find.byKey(const Key('fake_popup_webview'));

    Future<_FakeWebViewFactory> open(String key) async {
      final factory = _FakeWebViewFactory();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: ExtensionPopupSheet(
                key: Key(key),
                extensionRecord: sampleExt,
                profileId: 'p1',
                webViewFactory: factory,
                extensionService: _FakeExtensionService(),
              ),
            ),
          ),
        ),
      );
      return factory;
    }

    Future<Size> report(_FakeWebViewFactory factory, double width, double height) async {
      factory.lastController!.emit(ExtensionPageSizeEvent(width: width, height: height));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      return tester.getSize(page);
    }

    var factory = await open('a');
    // Until the page says, the default box, out of sight.
    expect(tester.getSize(page).width, 380);
    expect(tester.widget<Opacity>(find.ancestor(of: page, matching: find.byType(Opacity))).opacity, 0);
    final first = factory.lastKey;
    // Sizes reported while the page renders are passed over until they settle.
    factory.lastController!.emit(const ExtensionPageSizeEvent(width: 10, height: 10));
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.getSize(page).width, 380);
    expect(await report(factory, 452, 531), const Size(452, 531));
    // Loaded again in a new view at that size, and shown.
    expect(factory.lastKey, isNot(first));
    expect(factory.lastParams?.isExtensionPopup, isTrue);
    expect(tester.widget<Opacity>(find.ancestor(of: page, matching: find.byType(Opacity))).opacity, 1);
    // Afterwards the height follows in place; a new width loads it again
    // (resizing a loaded page's width would zoom it).
    final second = factory.lastKey;
    expect(await report(factory, 452, 300), const Size(452, 300));
    expect(factory.lastKey, second);
    expect(await report(factory, 700, 300), const Size(700, 300));
    expect(factory.lastKey, isNot(second));

    factory = await open('b');
    expect(await report(factory, 1200, 900), const Size(800, 600));
    factory = await open('c');
    // Never narrower than the title row needs.
    expect(await report(factory, 3, 4), const Size(160, 25));
    expect(tester.takeException(), isNull);
  });

  testWidgets('ExtensionPopupSheet shows a page that never says its size', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: ExtensionPopupSheet(
              extensionRecord: sampleExt,
              profileId: 'p1',
              webViewFactory: _FakeWebViewFactory(),
              extensionService: _FakeExtensionService(),
            ),
          ),
        ),
      ),
    );
    final opacity = find.ancestor(of: find.byKey(const Key('fake_popup_webview')), matching: find.byType(Opacity));
    expect(tester.widget<Opacity>(opacity).opacity, 0);
    await tester.pump(const Duration(seconds: 2));
    expect(tester.widget<Opacity>(opacity).opacity, 1);
  });

  testWidgets('ExtensionPopupSheet shows fallback when popupPath is absent', (tester) async {
    final noPopupExt = sampleExt.copyWith(clearPopupPath: true);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ExtensionPopupSheet(
            extensionRecord: noPopupExt,
            profileId: 'default',
            webViewFactory: _FakeWebViewFactory(),
            extensionService: _FakeExtensionService(),
          ),
        ),
      ),
    );
    expect(
      find.text('This extension does not define a popup page.'),
      findsOneWidget,
    );
  });

  testWidgets('showExtensionPopup opens Material Dialog and closes cleanly', (tester) async {
    final factory = _FakeWebViewFactory();
    final service = _FakeExtensionService();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              return ElevatedButton(
                onPressed: () {
                  unawaited(
                    showExtensionPopup(
                      context: context,
                      extensionRecord: sampleExt,
                      profileId: 'default',
                      webViewFactory: factory,
                      extensionService: service,
                    ),
                  );
                },
                child: const Text('Open Popup'),
              );
            },
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Popup'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    expect(find.byType(ExtensionPopupSheet), findsOneWidget);
    expect(find.byKey(const Key('fake_popup_webview')), findsOneWidget);

    factory.lastController!.emit(
      PageFinishedEvent('chrome-extension://${sampleExt.id}/popup.html'),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();

    expect(find.byType(ExtensionPopupSheet), findsNothing);
  });
}
