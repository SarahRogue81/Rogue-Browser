import 'dart:typed_data';
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:rogue_browser/main.dart';
import 'package:rogue_browser/src/contracts/app_keys.dart';
import 'package:rogue_browser/src/contracts/persistence_port.dart';
import 'package:rogue_browser/src/contracts/webview_port.dart';

class _StubWebViewController implements WebViewControllerPort {
  _StubWebViewController(this.viewId);

  @override
  final int viewId;
  final StreamController<WebViewEvent> _events =
      StreamController<WebViewEvent>.broadcast();

  @override
  Stream<WebViewEvent> get events => _events.stream;

  @override
  Future<void> loadUrl(String url, {Map<String, String>? headers}) async {}

  @override
  Future<void> reload() async {}

  @override
  Future<void> stopLoading() async {}

  @override
  Future<void> goBack() async {}

  @override
  Future<void> goForward() async {}

  @override
  Future<String?> evaluateJavascript(String script) async => null;

  @override
  Future<void> setUserAgent(String userAgent) async {}

  @override
  Future<void> setProfileContext(
    String profileId, {
    bool incognito = false,
  }) async {}

  @override
  Future<void> findAllAsync(String query) async {}

  @override
  Future<void> findNext({bool forward = true}) async {}

  @override
  Future<void> clearMatches() async {}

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
  Future<void> execEditCommand(WebViewEditCommand command) async {}

  @override
  Future<String?> saveWebArchive(String filePath) async => null;

  @override
  Future<String?> captureHtml() async => null;

  @override
  Future<bool> enterPip() async => false;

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
  }) async {}

  @override
  Future<void> dispose() async {
    await _events.close();
  }
}

class _StubWebViewFactory implements WebViewFactory {
  int _nextId = 1;

  @override
  Widget buildView({
    Key? key,
    required WebViewCreationParams params,
    required void Function(WebViewControllerPort controller) onControllerCreated,
  }) {
    return _StubWebViewPlaceholder(
      key: key,
      onMount: () => onControllerCreated(_StubWebViewController(_nextId++)),
    );
  }
}

class _StubWebViewPlaceholder extends StatefulWidget {
  const _StubWebViewPlaceholder({super.key, required this.onMount});

  final VoidCallback onMount;

  @override
  State<_StubWebViewPlaceholder> createState() =>
      _StubWebViewPlaceholderState();
}

class _StubWebViewPlaceholderState extends State<_StubWebViewPlaceholder> {
  @override
  void initState() {
    super.initState();
    scheduleMicrotask(widget.onMount);
  }

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}

Future<void> _settleWithPlatformChannels(
  WidgetTester tester,
  Finder readyFinder,
) async {
  for (var i = 0; i < 20; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
    if (readyFinder.evaluate().isNotEmpty) {
      break;
    }
  }
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('RogueBrowserApp renders wired BrowserShell', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      RogueBrowserApp(persistenceStore: InMemoryPersistenceStore()),
    );
    await _settleWithPlatformChannels(
      tester,
      find.byKey(AppKeys.browserToolbar),
    );

    expect(find.byKey(AppKeys.browserShell), findsOneWidget);
    expect(find.byKey(AppKeys.tabStrip), findsOneWidget);
    expect(find.byKey(AppKeys.browserToolbar), findsOneWidget);
    expect(find.byKey(AppKeys.newTabPage), findsOneWidget);
    expect(find.text('Rogue Browser'), findsOneWidget);
  });

  testWidgets('RoguePwaApp renders wired PwaShell and title', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      RoguePwaApp(
        appId: 'pwa_1',
        initialUrl: 'https://sarah-rogue.me',
        title: 'Example App',
        profileId: 'default',
        persistenceStore: InMemoryPersistenceStore(),
        webViewFactory: _StubWebViewFactory(),
      ),
    );
    await _settleWithPlatformChannels(
      tester,
      find.byKey(AppKeys.pwaExtensionsButton),
    );

    expect(find.byKey(AppKeys.pwaShell), findsOneWidget);
    expect(find.byKey(AppKeys.pwaTitleBar), findsOneWidget);
    expect(find.byKey(AppKeys.pwaExtensionsButton), findsOneWidget);
    expect(find.byKey(AppKeys.pwaMenuButton), findsOneWidget);
    expect(find.text('Example App'), findsOneWidget);
    expect(find.text('https://sarah-rogue.me'), findsOneWidget);
  });
}
