import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rogue_browser/src/ui/browser/tab_strip.dart';
import 'package:rogue_browser/src/contracts/app_keys.dart';
import 'package:rogue_browser/src/contracts/download_port.dart';
import 'package:rogue_browser/src/contracts/extension_port.dart';
import 'package:rogue_browser/src/contracts/models.dart';
import 'package:rogue_browser/src/contracts/persistence_port.dart';
import 'package:rogue_browser/src/contracts/platform_port.dart';
import 'package:rogue_browser/src/contracts/webview_port.dart';
import 'package:rogue_browser/src/state/profile_repository.dart';
import 'package:rogue_browser/src/state/tab_manager.dart';
import 'package:rogue_browser/src/ui/browser/browser_shell.dart';

class _FakeWebViewController implements WebViewControllerPort {
  _FakeWebViewController(this.viewId, this.params);

  @override
  final int viewId;
  final WebViewCreationParams params;

  final StreamController<WebViewEvent> _events =
      StreamController<WebViewEvent>.broadcast();

  final List<String> loadedUrls = <String>[];
  final List<String> setUserAgents = <String>[];
  final List<({String requestId, dynamic result, String? error})>
  extensionResponses =
      <({String requestId, dynamic result, String? error})>[];
  int reloadCount = 0;
  int stopLoadingCount = 0;
  int goBackCount = 0;
  int goForwardCount = 0;
  bool disposed = false;

  @override
  Stream<WebViewEvent> get events => _events.stream;

  void emit(WebViewEvent event) {
    if (!disposed && !_events.isClosed) {
      _events.add(event);
    }
  }

  @override
  Future<void> loadUrl(String url, {Map<String, String>? headers}) async {
    loadedUrls.add(url);
  }

  @override
  Future<void> reload() async => reloadCount += 1;

  @override
  Future<void> stopLoading() async => stopLoadingCount += 1;

  @override
  Future<void> goBack() async => goBackCount += 1;

  @override
  Future<void> goForward() async => goForwardCount += 1;

  @override
  Future<String?> evaluateJavascript(String script) async => null;

  @override
  Future<void> setUserAgent(String userAgent) async {
    setUserAgents.add(userAgent);
  }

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

  final List<List<String>> mutedSitesCalls = <List<String>>[];

  @override
  Future<void> setMutedSites(List<String> sites) async =>
      mutedSitesCalls.add(sites);

  @override
  Future<void> reloadBypassingCache() async {}

  @override
  Future<void> printPage({String? jobName}) async {}

  @override
  Future<void> execEditCommand(WebViewEditCommand command) async {}

  @override
  Future<String?> saveWebArchive(String filePath) async => filePath;

  @override
  Future<String?> captureHtml() async => '<html><body>Test</body></html>';

  @override
  Future<bool> enterPip() async => true;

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
    if (disposed) {
      throw StateError(
        'Called respondExtensionMessage on disposed controller #$viewId',
      );
    }
    extensionResponses.add((
      requestId: requestId,
      result: result,
      error: error,
    ));
  }

  @override
  Future<void> dispose() async {
    disposed = true;
    await _events.close();
  }
}

class _FakeWebViewFactory implements WebViewFactory {
  final List<_FakeWebViewController> createdControllers =
      <_FakeWebViewController>[];
  final Map<String, _FakeWebViewController> byTabId =
      <String, _FakeWebViewController>{};
  int _nextId = 1;

  @override
  Widget buildView({
    Key? key,
    required WebViewCreationParams params,
    required void Function(WebViewControllerPort controller) onControllerCreated,
  }) {
    return _FakeWebViewPlaceholder(
      key: key,
      params: params,
      onMount: () {
        final controller = _FakeWebViewController(_nextId++, params);
        createdControllers.add(controller);
        byTabId[params.tabId] = controller;
        onControllerCreated(controller);
        if (params.tabId.startsWith('ext_popup_')) {
          controller.emit(PageFinishedEvent(params.initialUrl));
        }
      },
    );
  }
}

class _FakeWebViewPlaceholder extends StatefulWidget {
  const _FakeWebViewPlaceholder({
    super.key,
    required this.params,
    required this.onMount,
  });

  final WebViewCreationParams params;
  final VoidCallback onMount;

  @override
  State<_FakeWebViewPlaceholder> createState() =>
      _FakeWebViewPlaceholderState();
}

class _FakeWebViewPlaceholderState extends State<_FakeWebViewPlaceholder> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onMount();
    });
  }

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: const Color(0xFFF5F5F5),
      child: Center(child: Text('WebView: ${widget.params.initialUrl}')),
    );
  }
}

class _FakeDownloadPort implements DownloadPlatformPort {
  final StreamController<DownloadPlatformEvent> _events =
      StreamController<DownloadPlatformEvent>.broadcast();

  String? nextSaveFileUri = 'content://saf/picked/file.bin';
  final List<Map<String, dynamic>> startCalls = <Map<String, dynamic>>[];
  final List<String> openedUris = <String>[];
  int pickSaveFileCount = 0;

  @override
  Stream<DownloadPlatformEvent> get events => _events.stream;

  void emitCompleted(DownloadCompletedEvent event) => _events.add(event);

  @override
  Future<SafTreeSelection?> pickDownloadTreeUri() async =>
      const SafTreeSelection(
        treeUri: 'content://saf/tree/downloads',
        displayName: 'Downloads',
      );

  @override
  Future<SafTreeSelection?> getPersistedTreeUri() async => null;

  @override
  Future<String?> pickSaveFileUri({
    required String suggestedFileName,
    required String mimeType,
  }) async {
    pickSaveFileCount += 1;
    return nextSaveFileUri;
  }

  @override
  Future<DownloadItem> startDownload({
    required String downloadId,
    required String profileId,
    required String url,
    required String fileName,
    required String mimeType,
    String? treeUri,
    String? targetFileUri,
    Map<String, String>? headers,
  }) async {
    startCalls.add(<String, dynamic>{
      'downloadId': downloadId,
      'profileId': profileId,
      'url': url,
      'fileName': fileName,
      'mimeType': mimeType,
      'treeUri': treeUri,
      'targetFileUri': targetFileUri,
    });
    return DownloadItem(
      id: downloadId,
      profileId: profileId,
      url: url,
      fileName: fileName,
      mimeType: mimeType,
      targetUri: targetFileUri ?? treeUri,
      status: DownloadStatus.inProgress,
      startedAt: DateTime.utc(2026, 1, 1),
    );
  }

  @override
  Future<void> cancelDownload(String downloadId) async {}

  @override
  Future<String?> saveLocalFileToSaf({
    required String localPath,
    required String fileName,
    required String mimeType,
    String? treeUri,
    String? targetFileUri,
  }) async => 'content://saf/saved/$fileName';

  @override
  Future<String?> saveBytesToSaf({
    required Uint8List bytes,
    required String fileName,
    required String mimeType,
    String? treeUri,
    String? targetFileUri,
  }) async => 'content://saf/saved/$fileName';

  @override
  Future<bool> openUri(String uri) async {
    openedUris.add(uri);
    return true;
  }

  Future<void> dispose() => _events.close();
}

class _FakePlatformPort implements PlatformIntegrationPort {
  final List<bool> fullscreenCalls = <bool>[];
  final List<String> copiedTexts = <String>[];

  @override
  Future<AppDirectories> getAppDirectories() async => const AppDirectories(
    filesDir: '/tmp/files',
    cacheDir: '/tmp/cache',
    extensionsDir: '/tmp/ext',
  );

  @override
  Future<bool> shareUrl({required String url, String? title}) async => true;

  @override
  Future<bool> pinShortcut({
    required String id,
    required String label,
    required String url,
    required String profileId,
    bool openAsWindow = false,
    Uint8List? iconPngBytes,
  }) async => true;

  @override
  Future<bool> launchPwaWindow(PwaApp app) async => true;

  @override
  Future<bool> openInMainBrowser({
    required String url,
    String? profileId,
  }) async => true;

  @override
  Future<InitialLaunchParams> getInitialLaunchParams() async =>
      const InitialLaunchParams();

  @override
  Future<void> setFullscreen(bool enabled) async {
    fullscreenCalls.add(enabled);
  }

  @override
  Future<bool> copyImageToClipboard(
    Uint8List png, {
    String fileName = 'image.png',
  }) async => true;

  @override
  Future<bool> openCastSettings() async => true;

  @override
  Future<void> copyToClipboard(String text) async {
    copiedTexts.add(text);
  }
}

class _FakeExtensionService implements ExtensionServicePort {
  final StreamController<List<ExtensionRecord>> _controller =
      StreamController<List<ExtensionRecord>>.broadcast();
  final List<ExtensionRecord> _records = <ExtensionRecord>[];
  final List<({String extensionId, String? crxUrl, String? profileId})>
  cwsCalls = <({String extensionId, String? crxUrl, String? profileId})>[];
  final List<String> syncedProfiles = <String>[];
  Completer<dynamic>? pendingJsApiCompleter;
  Completer<void>? pendingInitializeCompleter;
  Completer<void>? pendingSyncNativeCompleter;
  Completer<void>? initializeStartedCompleter;
  Completer<void>? syncNativeStartedCompleter;

  void seed(ExtensionRecord record) {
    _records.add(record);
    _controller.add(List<ExtensionRecord>.unmodifiable(_records));
  }

  @override
  Stream<List<ExtensionRecord>> get extensionsStream => _controller.stream;

  @override
  List<ExtensionRecord> get installedExtensions =>
      List<ExtensionRecord>.unmodifiable(_records);

  @override
  Future<void> initialize() async {
    if (initializeStartedCompleter != null &&
        !initializeStartedCompleter!.isCompleted) {
      initializeStartedCompleter!.complete();
    }
    if (pendingInitializeCompleter != null) {
      return pendingInitializeCompleter!.future;
    }
  }

  @override
  Future<ExtensionInstallResult> installFromCrxBytes(
    Uint8List crxBytes, {
    String? extensionIdHint,
    String? profileId,
  }) async {
    return const ExtensionInstallResult(success: false);
  }

  @override
  Future<ExtensionInstallResult> installFromCws({
    required String extensionId,
    String? crxUrl,
    String? profileId,
    String? approvedManifestJson,
  }) async {
    cwsCalls.add((
      extensionId: extensionId,
      crxUrl: crxUrl,
      profileId: profileId,
    ));
    final rec = ExtensionRecord(
      id: extensionId,
      name: 'Sample CWS Extension',
      version: '1.0.0',
      installPath: '/ext/$extensionId',
      popupPath: 'popup.html',
      installedAt: DateTime.utc(2026, 1, 1),
    );
    seed(rec);
    return ExtensionInstallResult(success: true, extension: rec);
  }

  @override
  Future<void> uninstall(String extensionId) async {
    _records.removeWhere((e) => e.id == extensionId);
    _controller.add(List<ExtensionRecord>.unmodifiable(_records));
  }

  @override
  Future<void> setEnabled({
    required String extensionId,
    required String profileId,
    required bool enabled,
  }) async {}

  @override
  Future<void> setPinned({
    required String extensionId,
    required String profileId,
    required bool pinned,
  }) async {}

  @override
  Future<void> setFullAccess({
    required String extensionId,
    required String profileId,
    required bool fullAccess,
  }) async {}

  @override
  List<ExtensionRecord> getActiveExtensions({
    required String profileId,
    String? url,
  }) => _records.where((e) => e.isEnabledFor(profileId)).toList();

  @override
  List<ExtensionRecord> getPinnedExtensions(String profileId) => _records
      .where((e) => e.isEnabledFor(profileId) && e.isPinnedFor(profileId))
      .toList();

  @override
  List<ExtensionRecord> getFullAccessExtensions(String profileId) => _records
      .where((e) => e.isEnabledFor(profileId) && e.hasFullAccessFor(profileId))
      .toList();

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
    if (pendingJsApiCompleter != null) {
      return pendingJsApiCompleter!.future;
    }
    return <String, dynamic>{'ok': true, 'method': '$namespace.$method'};
  }

  @override
  Future<void> syncNative(String profileId) async {
    syncedProfiles.add(profileId);
    if (syncNativeStartedCompleter != null &&
        !syncNativeStartedCompleter!.isCompleted) {
      syncNativeStartedCompleter!.complete();
    }
    if (pendingSyncNativeCompleter != null) {
      return pendingSyncNativeCompleter!.future;
    }
  }

  @override
  String? resolveExtensionAssetUrl(String extensionId, String relativePath) =>
      'chrome-extension://$extensionId/$relativePath';

  Future<void> dispose() => _controller.close();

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

class _PendingKeyPersistenceStore implements PersistenceStore {
  _PendingKeyPersistenceStore({
    required this.pendingKey,
    required this.pendingCompleter,
    this.keyReadStartedCompleter,
  });

  final InMemoryPersistenceStore _inner = InMemoryPersistenceStore();
  final String pendingKey;
  final Completer<Map<String, dynamic>?> pendingCompleter;
  final Completer<void>? keyReadStartedCompleter;

  @override
  Future<Map<String, dynamic>?> readJson(String key) {
    if (key == pendingKey) {
      if (keyReadStartedCompleter != null &&
          !keyReadStartedCompleter!.isCompleted) {
        keyReadStartedCompleter!.complete();
      }
      return pendingCompleter.future;
    }
    return _inner.readJson(key);
  }

  @override
  Future<void> writeJson(String key, Map<String, dynamic> value) =>
      _inner.writeJson(key, value);

  @override
  Future<void> deleteKey(String key) => _inner.deleteKey(key);

  @override
  Future<List<String>> listKeys({String? prefix}) =>
      _inner.listKeys(prefix: prefix);
}

/// Pins (or unpins) a tab from its right-click menu, as in Chrome.
Future<void> _toggleTabPin(WidgetTester tester, String tabId) async {
  await tester.tap(
    find.byKey(AppKeys.tabItem(tabId)),
    buttons: kSecondaryMouseButton,
    kind: PointerDeviceKind.mouse,
  );
  await tester.pumpAndSettle();
  final item = find.text('Pin').evaluate().isNotEmpty
      ? find.text('Pin')
      : find.text('Unpin');
  await tester.tap(item);
  await tester.pumpAndSettle();
}

/// Right-clicks a tab, opening its menu.
Future<void> _rightClickTab(WidgetTester tester, String tabId) async {
  await tester.tap(
    find.byKey(AppKeys.tabItem(tabId)),
    buttons: kSecondaryMouseButton,
    kind: PointerDeviceKind.mouse,
  );
  await tester.pumpAndSettle();
}

/// The browser shell, wide as a laptop's screen, with fakes for the
/// platform.
Future<
  ({
    TabManager tabManager,
    ProfileRepository repo,
    _FakeWebViewFactory webViews,
  })
>
_pumpShell(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1600, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final store = InMemoryPersistenceStore();
  final dlPort = _FakeDownloadPort();
  final wvFactory = _FakeWebViewFactory();
  final extService = _FakeExtensionService();
  final repo = ProfileRepository(persistenceStore: store, downloadPort: dlPort);
  await repo.initialize();
  final tabManager = TabManager(initialProfileId: repo.activeProfileId);
  addTearDown(repo.dispose);
  addTearDown(tabManager.dispose);
  addTearDown(dlPort.dispose);
  addTearDown(extService.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: BrowserShell(
        webViewFactory: wvFactory,
        downloadPort: dlPort,
        platformPort: _FakePlatformPort(),
        extensionService: extService,
        persistenceStore: store,
        profileRepository: repo,
        tabManager: tabManager,
      ),
    ),
  );
  await tester.pumpAndSettle();
  return (tabManager: tabManager, repo: repo, webViews: wvFactory);
}

void main() {
  testWidgets(
    'BrowserShell falls back to InMemoryPersistenceStore when platform channel is unmocked',
    (tester) async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel(kPlatformMethodChannel),
            (call) async {
              if (call.method == 'getAppDirectories') {
                throw MissingPluginException('not implemented');
              }
              return null;
            },
          );
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              const MethodChannel(kPlatformMethodChannel),
              null,
            );
      });

      final wvFactory = _FakeWebViewFactory();
      final dlPort = _FakeDownloadPort();
      final extService = _FakeExtensionService();
      addTearDown(dlPort.dispose);
      addTearDown(extService.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: BrowserShell(
            webViewFactory: wvFactory,
            downloadPort: dlPort,
            extensionService: extService,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(AppKeys.browserShell), findsOneWidget);
      expect(find.byKey(AppKeys.tabStrip), findsOneWidget);
      expect(find.byKey(AppKeys.browserToolbar), findsOneWidget);
      expect(find.byKey(AppKeys.newTabPage), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a click on the tab strip closes the tab menu and does '
      'nothing else', (tester) async {
    final rig = await _pumpShell(tester);
    final tabManager = rig.tabManager;
    final a = tabManager.activeProfileTabs.single.id;
    final b = tabManager.createTab(url: 'https://b.sarah-rogue.me/').id;
    await tester.pumpAndSettle();

    // On another tab: the click closes the menu without switching tabs.
    await _rightClickTab(tester, b);
    expect(find.byKey(AppKeys.tabContextMenu), findsOneWidget);
    await tester.tap(find.byKey(AppKeys.tabItem(a)));
    await tester.pumpAndSettle();
    expect(find.byKey(AppKeys.tabContextMenu), findsNothing);
    expect(tabManager.activeTabId, b);

    // On the strip's empty part.
    await _rightClickTab(tester, b);
    final strip = tester.getRect(find.byKey(AppKeys.tabStrip));
    await tester.tapAt(Offset(strip.right - 40, strip.center.dy));
    await tester.pumpAndSettle();
    expect(find.byKey(AppKeys.tabContextMenu), findsNothing);
    expect(tabManager.activeProfileTabs, hasLength(2));

    // Esc closes it too, though something else (here the address bar) had
    // the keyboard just before it opened.
    await tester.tap(find.byKey(AppKeys.omniboxField));
    await tester.pumpAndSettle();
    await _rightClickTab(tester, b);
    expect(find.byKey(AppKeys.tabContextMenu), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byKey(AppKeys.tabContextMenu), findsNothing);
  });

  testWidgets("Chrome's tab menu: split view items, Mute site, shortcuts", (
    tester,
  ) async {
    final rig = await _pumpShell(tester);
    final tabManager = rig.tabManager;
    final a = tabManager.activeProfileTabs.single.id;
    tabManager.navigateFromOmnibox(a, 'https://a.sarah-rogue.me/');
    final b = tabManager.createTab(url: 'https://b.sarah-rogue.me/').id;
    await tester.pumpAndSettle();

    // On the active tab: "Add tab to new split view", Chrome's items in
    // Chrome's order, Ctrl+R and Ctrl+W beside Reload and Close.
    await _rightClickTab(tester, b);
    final labels = <String>[
      'New tab to the right',
      'Add tab to new split view',
      'Reload',
      'Duplicate',
      'Pin',
      'Mute site',
      'Close',
      'Close other tabs',
      'Close tabs to the right',
    ];
    final tops = <double>[
      for (final label in labels) tester.getTopLeft(find.text(label)).dy,
    ];
    expect(tops, List<double>.of(tops)..sort());
    expect(find.text('Ctrl+R'), findsOneWidget);
    expect(find.text('Ctrl+W'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    // On an inactive tab: "New split view with current tab".
    await _rightClickTab(tester, a);
    expect(find.text('New split view with current tab'), findsOneWidget);
    expect(find.text('Add tab to new split view'), findsNothing);
    await tester.tap(find.text('New split view with current tab'));
    await tester.pumpAndSettle();
    final split = tabManager.splitFor(b)!;
    expect((split.startId, split.endId), (a, b));
    expect(tabManager.activeTabId, b);

    // A split tab's menu arranges the split.
    await _rightClickTab(tester, a);
    await tester.tap(find.text('Arrange split view'));
    await tester.pumpAndSettle();
    for (final label in <String>[
      'Separate views',
      'Close left view',
      'Close right view',
      'Show stacked',
      'Reverse views',
    ]) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    await tester.tap(find.text('Reverse views'));
    await tester.pumpAndSettle();
    expect((split.startId, split.endId), (b, a));

    // Another tab moves into the split in a view's place.
    final c = tabManager
        .createTab(url: 'https://c.sarah-rogue.me/', activate: false)
        .id;
    await tester.pumpAndSettle();
    await _rightClickTab(tester, c);
    await tester.tap(find.text('Move tab into split view'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Swap with right view'));
    await tester.pumpAndSettle();
    expect((split.startId, split.endId), (b, c));
  });

  testWidgets(
    'Split view: two panes, mini toolbars, the split button and its menu',
    (tester) async {
      final rig = await _pumpShell(tester);
      final tabManager = rig.tabManager;
      final a = tabManager.activeProfileTabs.single.id;
      tabManager.navigateFromOmnibox(a, 'https://a.sarah-rogue.me/');
      final b = tabManager.createTab(url: 'https://www.b.sarah-rogue.me/').id;
      await tester.pumpAndSettle();
      final views = rig.webViews.createdControllers.length;

      expect(find.byKey(AppKeys.splitViewButton), findsNothing);
      tabManager.createSplit(b, a);
      await tester.pumpAndSettle();

      // Both pages show, side by side, neither rebuilt.
      expect(rig.webViews.createdControllers.length, views);
      final left = tester.getRect(find.byKey(AppKeys.splitPane(a)));
      final right = tester.getRect(find.byKey(AppKeys.splitPane(b)));
      expect(left.right, lessThan(right.left));
      expect(left.width, closeTo(right.width, 1));

      // The active pane's mini toolbar has only its close button; the
      // other shows its site.
      expect(
        find.descendant(
          of: find.byKey(AppKeys.splitPaneMiniToolbar(a)),
          matching: find.text('a.sarah-rogue.me'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(AppKeys.splitPaneMiniToolbar(b)),
          matching: find.byType(Text),
        ),
        findsNothing,
      );

      // A press in the inactive pane makes its tab active.
      await tester.tapAt(left.center);
      await tester.pumpAndSettle();
      expect(tabManager.activeTabId, a);

      // Dragging the handle resizes the views.
      await tester.drag(
        find.byKey(AppKeys.splitResizeHandle),
        const Offset(-100, 0),
      );
      await tester.pumpAndSettle();
      expect(tabManager.splitFor(a)!.ratio, lessThan(0.5));

      // The toolbar's split button opens the split view menu.
      await tester.tap(find.byKey(AppKeys.splitViewButton));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Show stacked'));
      await tester.pumpAndSettle();
      final top = tester.getRect(find.byKey(AppKeys.splitPane(a)));
      final bottom = tester.getRect(find.byKey(AppKeys.splitPane(b)));
      expect(top.bottom, lessThan(bottom.top));

      await tester.tap(find.byKey(AppKeys.splitViewButton));
      await tester.pumpAndSettle();
      expect(find.text('Close top view'), findsOneWidget);
      await tester.tap(find.byKey(AppKeys.splitMenuSeparate));
      await tester.pumpAndSettle();
      expect(tabManager.splitFor(a), isNull);
      expect(find.byKey(AppKeys.splitViewButton), findsNothing);
      expect(rig.webViews.createdControllers.length, views);

      // A pane's close button closes its tab.
      tabManager.createSplit(a, b);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(AppKeys.splitPaneClose(b)));
      await tester.pumpAndSettle();
      expect(tabManager.tabById(b), isNull);
      expect(tabManager.splitFor(a), isNull);
    },
  );

  testWidgets('The split view new tab page offers the other tabs', (
    tester,
  ) async {
    final rig = await _pumpShell(tester);
    final tabManager = rig.tabManager;
    final a = tabManager.activeProfileTabs.single.id;
    tabManager.navigateFromOmnibox(a, 'https://a.sarah-rogue.me/');
    final b = tabManager
        .createTab(url: 'https://b.sarah-rogue.me/', title: 'Page B')
        .id;
    tabManager.selectTab(a);
    await tester.pumpAndSettle();

    await _rightClickTab(tester, a);
    await tester.tap(find.text('Add tab to new split view'));
    await tester.pumpAndSettle();
    final chooser = tabManager.activeTab!;
    expect(chooser.url, RbRoutes.splitViewNewTab);
    expect(find.text('Choose a tab'), findsOneWidget);
    expect(find.text('Choose a tab to add to split view'), findsOneWidget);
    // The omnibox is empty, as for a new tab page.
    expect(
      tester
          .widget<EditableText>(
            find.descendant(
              of: find.byKey(AppKeys.omniboxField),
              matching: find.byType(EditableText),
            ),
          )
          .controller
          .text,
      isEmpty,
    );

    await tester.tap(find.byKey(AppKeys.splitViewChoice(b)));
    await tester.pumpAndSettle();
    expect(tabManager.tabById(chooser.id), isNull);
    final split = tabManager.splitFor(a)!;
    expect((split.startId, split.endId), (a, b));
    expect(tabManager.activeTabId, b);
  });

  testWidgets('Mute site mutes the site in every tab, and is saved', (
    tester,
  ) async {
    final rig = await _pumpShell(tester);
    final tabManager = rig.tabManager;
    final a = tabManager.activeProfileTabs.single.id;
    tabManager.navigateFromOmnibox(a, 'https://music.sarah-rogue.me/one');
    final b = tabManager.createTab(url: 'https://music.sarah-rogue.me/two').id;
    await tester.pumpAndSettle();

    await _rightClickTab(tester, a);
    await tester.tap(find.text('Mute site'));
    await tester.pumpAndSettle();
    const origin = 'https://music.sarah-rogue.me';
    expect(rig.repo.activeSettings.mutedSites, <String>[origin]);
    for (final id in <String>[a, b]) {
      expect(rig.webViews.byTabId[id]!.mutedSitesCalls.last, <String>[origin]);
    }
    // A page opened on the site later starts muted.
    final c = tabManager.createTab(url: 'https://music.sarah-rogue.me/');
    await tester.pumpAndSettle();
    expect(rig.webViews.byTabId[c.id]!.params.mutedSites, <String>[origin]);

    await _rightClickTab(tester, b);
    expect(find.text('Unmute site'), findsOneWidget);
    await tester.tap(find.text('Unmute site'));
    await tester.pumpAndSettle();
    expect(rig.repo.activeSettings.mutedSites, isEmpty);
    expect(rig.webViews.byTabId[a]!.mutedSitesCalls.last, isEmpty);

    // An internal page has no site to mute.
    final internal = tabManager.createTab().id;
    await tester.pumpAndSettle();
    await _rightClickTab(tester, internal);
    expect(
      tester.widget<MenuItemButton>(find.byKey(AppKeys.tabMenuMute)).onPressed,
      isNull,
    );
  });

  testWidgets("Incognito's Mute site lasts the session, unsaved", (
    tester,
  ) async {
    final rig = await _pumpShell(tester);
    final tabManager = rig.tabManager;
    final tab = tabManager.createTab(
      url: 'https://quiet.sarah-rogue.me/',
      isIncognito: true,
    );
    await tester.pumpAndSettle();
    await _rightClickTab(tester, tab.id);
    await tester.tap(find.text('Mute site'));
    await tester.pumpAndSettle();
    expect(rig.repo.activeSettings.mutedSites, isEmpty);
    expect(rig.webViews.byTabId[tab.id]!.mutedSitesCalls.last, <String>[
      'https://quiet.sarah-rogue.me',
    ]);
  });

  test('The tab strip is grey, apart from the toolbar and active tab', () {
    for (final brightness in Brightness.values) {
      for (final seed in <Color>[
        const Color(0xFFD93025),
        const Color(0xFF1A73E8),
      ]) {
        final theme = ThemeData(
          colorScheme: ColorScheme.fromSeed(
            seedColor: seed,
            brightness: brightness,
          ),
        );
        final frame = TabStrip.frameColor(theme);
        // Neutral grey: no tint from the profile's colour.
        expect(frame.r, frame.g);
        expect(frame.g, frame.b);
        final contrast =
            (frame.computeLuminance() -
                    theme.colorScheme.surface.computeLuminance())
                .abs();
        expect(contrast, greaterThan(0.015), reason: '$brightness $seed');
      }
    }
  });

  testWidgets(
    "A tab's right-click menu, tab search and middle-click work as in Chrome",
    (tester) async {
      final store = InMemoryPersistenceStore();
      final dlPort = _FakeDownloadPort();
      final platformPort = _FakePlatformPort();
      final wvFactory = _FakeWebViewFactory();
      final extService = _FakeExtensionService();
      final repo = ProfileRepository(
        persistenceStore: store,
        downloadPort: dlPort,
      );
      await repo.initialize();
      final tabManager = TabManager(initialProfileId: repo.activeProfileId);
      addTearDown(repo.dispose);
      addTearDown(tabManager.dispose);
      addTearDown(dlPort.dispose);
      addTearDown(extService.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: BrowserShell(
            webViewFactory: wvFactory,
            downloadPort: dlPort,
            platformPort: platformPort,
            extensionService: extService,
            persistenceStore: store,
            profileRepository: repo,
            tabManager: tabManager,
          ),
        ),
      );
      await tester.pumpAndSettle();

      List<String> urls() =>
          tabManager.activeProfileTabs.map((t) => t.url).toList();
      Future<void> menu(String tabId, String item) async {
        await tester.tap(
          find.byKey(AppKeys.tabItem(tabId)),
          buttons: kSecondaryMouseButton,
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text(item));
        await tester.pumpAndSettle();
      }

      final a = tabManager.activeProfileTabs.single.id;
      tabManager.navigateFromOmnibox(a, 'https://a.sarah-rogue.me/');
      final b = tabManager.createTab(url: 'https://b.sarah-rogue.me/').id;
      await tester.pumpAndSettle();

      // The menu lists Chrome's items in Chrome's order.
      await tester.tap(
        find.byKey(AppKeys.tabItem(a)),
        buttons: kSecondaryMouseButton,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      final labels = <String>[
        'New tab to the right',
        'Reload',
        'Duplicate',
        'Pin',
        'Close',
        'Close other tabs',
        'Close tabs to the right',
      ];
      final tops = <double>[
        for (final label in labels) tester.getTopLeft(find.text(label)).dy,
      ];
      expect(tops, List<double>.of(tops)..sort());
      await tester.tapAt(const Offset(5, 500));
      await tester.pumpAndSettle();

      // Duplicate and New tab to the right open right after the tab.
      await menu(a, 'Duplicate');
      expect(urls(), <String>[
        'https://a.sarah-rogue.me/',
        'https://a.sarah-rogue.me/',
        'https://b.sarah-rogue.me/',
      ]);
      await menu(a, 'New tab to the right');
      expect(urls()[1], RbRoutes.newTab);
      expect(tabManager.activeTab!.url, RbRoutes.newTab);
      expect(urls(), hasLength(4));

      // Close tabs to the right, then Close other tabs, leave pinned tabs.
      await menu(b, 'Pin');
      expect(tabManager.activeProfileTabs.first.id, b);
      await menu(a, 'Close tabs to the right');
      expect(urls(), <String>[
        'https://b.sarah-rogue.me/',
        'https://a.sarah-rogue.me/',
      ]);
      tabManager.createTab(url: 'https://c.sarah-rogue.me/');
      await tester.pumpAndSettle();
      await menu(a, 'Close other tabs');
      expect(urls(), <String>[
        'https://b.sarah-rogue.me/',
        'https://a.sarah-rogue.me/',
      ]);
      expect(tabManager.activeTabId, a);

      // Tab search lists the tabs, filters them and switches to one.
      await tester.tap(find.byKey(AppKeys.tabSearchButton));
      await tester.pumpAndSettle();
      expect(find.byKey(AppKeys.tabSearchPopover), findsOneWidget);
      await tester.enterText(
        find.descendant(
          of: find.byKey(AppKeys.tabSearchPopover),
          matching: find.byType(TextField),
        ),
        'b.sarah',
      );
      await tester.pumpAndSettle();
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.byKey(AppKeys.tabSearchPopover), findsNothing);
      expect(tabManager.activeTabId, b);

      // Middle-click closes a tab.
      await tester.tap(
        find.byKey(AppKeys.tabItem(a)),
        buttons: kMiddleMouseButton,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(urls(), <String>['https://b.sarah-rogue.me/']);
    },
  );

  testWidgets(
    'TabStrip creates, selects, pins, reorders, closes tabs, and auto-creates rb://newtab on sole close',
    (tester) async {
      final store = InMemoryPersistenceStore();
      final dlPort = _FakeDownloadPort();
      final platformPort = _FakePlatformPort();
      final wvFactory = _FakeWebViewFactory();
      final extService = _FakeExtensionService();
      final repo = ProfileRepository(
        persistenceStore: store,
        downloadPort: dlPort,
      );
      await repo.initialize();
      final tabManager = TabManager(initialProfileId: repo.activeProfileId);
      addTearDown(repo.dispose);
      addTearDown(tabManager.dispose);
      addTearDown(dlPort.dispose);
      addTearDown(extService.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: BrowserShell(
            webViewFactory: wvFactory,
            downloadPort: dlPort,
            platformPort: platformPort,
            extensionService: extService,
            persistenceStore: store,
            profileRepository: repo,
            tabManager: tabManager,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tabManager.activeProfileTabs.length, 1);
      final firstId = tabManager.activeProfileTabs.first.id;

      // Create new tab + incognito tab.
      await tester.tap(find.byKey(AppKeys.newTabButton));
      await tester.pumpAndSettle();
      expect(tabManager.activeProfileTabs.length, 2);
      final secondId = tabManager.activeTabId!;

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(tabManager.activeProfileTabs.length, 3);
      final thirdId = tabManager.activeTabId!;
      expect(tabManager.activeTab!.isIncognito, isTrue);

      // Select first tab and pin it.
      await tester.tap(find.byKey(AppKeys.tabItem(firstId)));
      await tester.pumpAndSettle();
      expect(tabManager.activeTabId, firstId);

      await _toggleTabPin(tester, secondId);
      expect(tabManager.tabById(secondId)!.isPinned, isTrue);
      // Pinned tab moves to index 0 before unpinned tabs.
      expect(tabManager.activeProfileTabs.first.id, secondId);

      // Close tabs until sole remaining tab closes -> auto-creates rb://newtab.
      await tester.tap(find.byKey(AppKeys.tabCloseButton(thirdId)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(AppKeys.tabCloseButton(firstId)));
      await tester.pumpAndSettle();
      expect(tabManager.activeProfileTabs.length, 1);

      // A pinned tab shows only its icon, as in Chrome: close it from its
      // right-click menu.
      expect(find.byKey(AppKeys.tabCloseButton(secondId)), findsNothing);
      await tester.tap(
        find.byKey(AppKeys.tabItem(secondId)),
        buttons: kSecondaryMouseButton,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(tabManager.activeProfileTabs.length, 1);
      expect(tabManager.activeTab!.url, RbRoutes.newTab);
    },
  );

  testWidgets(
    'Omnibox resolves URLs, Google Search queries, chrome:// redirects, ignores empty submit, toggles bookmarks & site info',
    (tester) async {
      final store = InMemoryPersistenceStore();
      final dlPort = _FakeDownloadPort();
      final platformPort = _FakePlatformPort();
      final wvFactory = _FakeWebViewFactory();
      final extService = _FakeExtensionService();
      final repo = ProfileRepository(
        persistenceStore: store,
        downloadPort: dlPort,
      );
      await repo.initialize();
      final tabManager = TabManager(initialProfileId: repo.activeProfileId);
      addTearDown(repo.dispose);
      addTearDown(tabManager.dispose);
      addTearDown(dlPort.dispose);
      addTearDown(extService.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: BrowserShell(
            webViewFactory: wvFactory,
            downloadPort: dlPort,
            platformPort: platformPort,
            extensionService: extService,
            persistenceStore: store,
            profileRepository: repo,
            tabManager: tabManager,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Empty submit is a no-op.
      await tester.enterText(find.byKey(AppKeys.omniboxField), '   ');
      await tester.testTextInput.receiveAction(TextInputAction.go);
      await tester.pumpAndSettle();
      expect(tabManager.activeTab!.url, RbRoutes.newTab);

      // Search query -> Google Search.
      await tester.enterText(find.byKey(AppKeys.omniboxField), 'flutter test');
      await tester.testTextInput.receiveAction(TextInputAction.go);
      await tester.pumpAndSettle();
      expect(
        tabManager.activeTab!.url,
        'https://www.google.com/search?q=flutter+test',
      );

      // Explicit URL + bookmark star toggle + BookmarksBar navigation.
      await tester.enterText(
        find.byKey(AppKeys.omniboxField),
        'https://sarah-rogue.me',
      );
      await tester.testTextInput.receiveAction(TextInputAction.go);
      await tester.pumpAndSettle();
      expect(tabManager.activeTab!.url, 'https://sarah-rogue.me');

      final controller = wvFactory.byTabId[tabManager.activeTabId!]!;
      controller.emit(
        const PageFinishedEvent(
          'https://sarah-rogue.me',
          title: 'Example Domain',
          canGoBack: true,
          canGoForward: false,
        ),
      );
      await tester.pumpAndSettle();

      // Site info popover opens cleanly. A secure site's button is Chrome's
      // page info icon (two sliders), not a padlock.
      expect(
        find.descendant(
          of: find.byKey(AppKeys.siteInfoButton),
          matching: find.byIcon(Icons.tune),
        ),
        findsOneWidget,
      );
      await tester.tap(find.byKey(AppKeys.siteInfoButton));
      await tester.pumpAndSettle();
      expect(find.byKey(AppKeys.siteInfoPopover), findsOneWidget);
      expect(find.text('Connection is secure'), findsOneWidget);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();

      // Bookmark star adds bookmark to BookmarksBar.
      await tester.tap(find.byKey(AppKeys.bookmarkStarButton));
      await tester.pumpAndSettle();
      expect(repo.isBookmarked('https://sarah-rogue.me'), isTrue);
      final bm = repo.activeBookmarks.first;
      expect(find.byKey(AppKeys.bookmarkBarItem(bm.id)), findsOneWidget);

      // Back button invokes controller.goBack().
      await tester.tap(find.byKey(AppKeys.backButton));
      await tester.pumpAndSettle();
      expect(controller.goBackCount, 1);

      // chrome:// URL redirects to rb://.
      await tester.enterText(
        find.byKey(AppKeys.omniboxField),
        'chrome://settings/downloads',
      );
      await tester.testTextInput.receiveAction(TextInputAction.go);
      await tester.pumpAndSettle();
      expect(tabManager.activeTab!.url, RbRoutes.settingsDownloads);
      expect(find.byKey(AppKeys.settingsPage), findsOneWidget);
    },
  );

  testWidgets(
    'BrowserShell handles WebView events: downloads, completion bubble, CWS origin guard, extension APIs, and fullscreen',
    (tester) async {
      final store = InMemoryPersistenceStore();
      final dlPort = _FakeDownloadPort();
      final platformPort = _FakePlatformPort();
      final wvFactory = _FakeWebViewFactory();
      final extService = _FakeExtensionService();
      extService.seed(
        ExtensionRecord(
          id: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
          name: 'Pinned Helper',
          version: '1.2.0',
          installPath: '/ext/a',
          popupPath: 'popup.html',
          pinnedByProfile: const <String, bool>{'default': true},
          installedAt: DateTime.utc(2026, 1, 1),
        ),
      );
      final repo = ProfileRepository(
        persistenceStore: store,
        downloadPort: dlPort,
      );
      await repo.initialize();
      final tabManager = TabManager(initialProfileId: repo.activeProfileId);
      addTearDown(repo.dispose);
      addTearDown(tabManager.dispose);
      addTearDown(dlPort.dispose);
      addTearDown(extService.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: BrowserShell(
            webViewFactory: wvFactory,
            downloadPort: dlPort,
            platformPort: platformPort,
            extensionService: extService,
            persistenceStore: store,
            profileRepository: repo,
            tabManager: tabManager,
            initialUrl: 'https://chromewebstore.google.com/detail/test',
          ),
        ),
      );
      await tester.pumpAndSettle();

      final tabId = tabManager.activeTabId!;
      final controller = wvFactory.byTabId[tabId]!;

      // Pinned extension button opens ExtensionPopupSheet.
      expect(
        find.byKey(
          AppKeys.pinnedExtensionButton('aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'),
        ),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(
          AppKeys.pinnedExtensionButton('aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Pinned Helper'), findsOneWidget);
      await tester.tap(find.byTooltip('Close popup'));
      await tester.pumpAndSettle();

      // Extension API call forwards and responds.
      controller.emit(
        const ExtensionApiCallEvent(
          requestId: 'req_1',
          extensionId: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
          namespace: 'storage',
          method: 'get',
          args: <String, dynamic>{'key': 'foo'},
        ),
      );
      await tester.pumpAndSettle();
      expect(controller.extensionResponses.length, 1);
      expect(controller.extensionResponses.first.requestId, 'req_1');
      expect(controller.extensionResponses.first.error, isNull);

      // Untrusted CWS origin is blocked.
      controller.emit(
        const CwsInstallRequestedEvent(
          extensionId: 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
          pageUrl: 'https://evil.sarah-rogue.me/install',
        ),
      );
      await tester.pumpAndSettle();
      expect(extService.cwsCalls, isEmpty);

      // Valid CWS origin installs extension.
      controller.emit(
        const CwsInstallRequestedEvent(
          extensionId: 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
          crxUrl: 'https://clients2.google.com/crx/b.crx',
          pageUrl: 'https://chromewebstore.google.com/detail/b',
        ),
      );
      await tester.pumpAndSettle();
      expect(extService.cwsCalls.length, 1);

      // DownloadRequested with askBeforeDownloading == false starts directly.
      controller.emit(
        const DownloadRequestedEvent(
          url: 'https://sarah-rogue.me/archive.zip',
          suggestedFilename: 'archive.zip',
          mimeType: 'application/zip',
        ),
      );
      await tester.pumpAndSettle();
      expect(dlPort.pickSaveFileCount, 0);
      expect(dlPort.startCalls.length, 1);
      final dlId = dlPort.startCalls.first['downloadId'] as String;

      // Emitting completion surfaces AppKeys.downloadsBubble when showDownloadsWhenDone == true.
      dlPort.emitCompleted(
        DownloadCompletedEvent(
          downloadId: dlId,
          targetUri: 'content://saf/archive.zip',
          fileName: 'archive.zip',
          totalBytes: 1024,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(AppKeys.downloadsBubble), findsOneWidget);

      // Dismiss bubble, turn askBeforeDownloading ON, trigger second download -> pickSaveFileUri called.
      await tester.tap(find.byTooltip('Dismiss'));
      await tester.pumpAndSettle();
      await repo.patchSettings(askBeforeDownloading: true);
      controller.emit(
        const DownloadRequestedEvent(
          url: 'https://sarah-rogue.me/report.pdf',
          suggestedFilename: 'report.pdf',
          mimeType: 'application/pdf',
        ),
      );
      await tester.pumpAndSettle();
      expect(dlPort.pickSaveFileCount, 1);
      expect(dlPort.startCalls.length, 2);

      // Fullscreen hides chrome, tab switch restores it, switching back hides, exiting restores.
      controller.emit(const FullscreenChangedEvent(true));
      await tester.pumpAndSettle();
      expect(find.byKey(AppKeys.tabStrip), findsNothing);
      expect(find.byKey(AppKeys.browserToolbar), findsNothing);

      tabManager.createTab();
      await tester.pumpAndSettle();
      expect(find.byKey(AppKeys.tabStrip), findsOneWidget);
      expect(find.byKey(AppKeys.browserToolbar), findsOneWidget);

      tabManager.selectTab(tabId);
      await tester.pumpAndSettle();
      expect(find.byKey(AppKeys.tabStrip), findsNothing);

      controller.emit(const FullscreenChangedEvent(false));
      await tester.pumpAndSettle();
      expect(find.byKey(AppKeys.tabStrip), findsOneWidget);
      expect(find.byKey(AppKeys.browserToolbar), findsOneWidget);
    },
  );

  testWidgets(
    'BrowserShell renders with zero RenderFlex overflow across all 8 responsive viewport presets with 25 tabs & long titles',
    (tester) async {
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      tester.view.devicePixelRatio = 1.0;

      final store = InMemoryPersistenceStore();
      final dlPort = _FakeDownloadPort();
      final platformPort = _FakePlatformPort();
      final wvFactory = _FakeWebViewFactory();
      final extService = _FakeExtensionService();
      final repo = ProfileRepository(
        persistenceStore: store,
        downloadPort: dlPort,
      );
      await repo.initialize();
      for (var i = 0; i < 15; i++) {
        await repo.addBookmark(
          title: 'Very Long Bookmark Name Number $i For Overflow Testing',
          url: 'https://bookmark$i.sarah-rogue.me/path/to/resource',
        );
      }
      extService.seed(
        ExtensionRecord(
          id: 'cccccccccccccccccccccccccccccccc',
          name: 'Pinned Ext',
          version: '1.0.0',
          installPath: '/ext/c',
          pinnedByProfile: const <String, bool>{'default': true},
          installedAt: DateTime.utc(2026, 1, 1),
        ),
      );
      final tabManager = TabManager(initialProfileId: repo.activeProfileId);
      for (var i = 0; i < 25; i++) {
        tabManager.createTab(
          url:
              'https://very-long-domain-$i.sarah-rogue.me/${'segment/' * 20}page.html',
          title: 'Extremely Long Tab Title Number $i That Must Ellipsize Cleanly',
        );
      }
      addTearDown(repo.dispose);
      addTearDown(tabManager.dispose);
      addTearDown(dlPort.dispose);
      addTearDown(extService.dispose);

      const presets = <Size>[
        Size(1280, 800),
        Size(840, 600),
        Size(540, 800),
        Size(390, 844),
        Size(280, 600),
        Size(320, 600),
        Size(800, 360),
        Size(400, 280),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: BrowserShell(
            webViewFactory: wvFactory,
            downloadPort: dlPort,
            platformPort: platformPort,
            extensionService: extService,
            persistenceStore: store,
            profileRepository: repo,
            tabManager: tabManager,
          ),
        ),
      );
      await tester.pumpAndSettle();

      for (final size in presets) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        expect(
          tester.takeException(),
          isNull,
          reason: 'Unexpected layout/overflow exception at $size',
        );
        expect(find.byKey(AppKeys.tabStrip), findsOneWidget);
        expect(find.byKey(AppKeys.browserToolbar), findsOneWidget);
        expect(find.byKey(AppKeys.omniboxField), findsOneWidget);
        expect(find.byKey(AppKeys.browserMenuButton), findsOneWidget);
      }

      // Check base64 favicon rendering branch cleanly handles invalid base64 without crashing.
      tabManager.handleWebViewEvent(
        tabManager.activeTabId!,
        FaviconChangedEvent(
          faviconBase64: base64Encode(utf8.encode('not_a_valid_png')),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'TabStrip interactive pointer drag reorders tabs cleanly',
    (tester) async {
      final store = InMemoryPersistenceStore();
      final dlPort = _FakeDownloadPort();
      final platformPort = _FakePlatformPort();
      final wvFactory = _FakeWebViewFactory();
      final extService = _FakeExtensionService();
      final repo = ProfileRepository(
        persistenceStore: store,
        downloadPort: dlPort,
      );
      await repo.initialize();
      final tabManager = TabManager(initialProfileId: repo.activeProfileId);
      final tab1 = tabManager.createTab(title: 'First Tab');
      final tab2 = tabManager.createTab(title: 'Second Tab');
      final tab3 = tabManager.createTab(title: 'Third Tab');
      addTearDown(repo.dispose);
      addTearDown(tabManager.dispose);
      addTearDown(dlPort.dispose);
      addTearDown(extService.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: BrowserShell(
            webViewFactory: wvFactory,
            downloadPort: dlPort,
            platformPort: platformPort,
            extensionService: extService,
            persistenceStore: store,
            profileRepository: repo,
            tabManager: tabManager,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        tabManager.activeProfileTabs.map((t) => t.id).toList(),
        <String>[tab1.id, tab2.id, tab3.id],
      );

      final firstTabFinder = find.byKey(AppKeys.tabItem(tab1.id));
      final thirdTabFinder = find.byKey(AppKeys.tabItem(tab3.id));
      final start = tester.getCenter(firstTabFinder);
      final end = tester.getCenter(thirdTabFinder) + const Offset(40, 0);

      await tester.timedDragFrom(
        start,
        end - start,
        const Duration(milliseconds: 350),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(tabManager.activeProfileTabs.first.id, isNot(tab1.id));
      expect(
        tabManager.activeProfileTabs.map((t) => t.id).toSet(),
        <String>{tab1.id, tab2.id, tab3.id},
      );
    },
  );

  testWidgets(
    'BrowserShell guards mid-flight ExtensionApiCallEvent after tab disposal and prevents duplicate downloadsBubble while dialog is open',
    (tester) async {
      final store = InMemoryPersistenceStore();
      final dlPort = _FakeDownloadPort();
      final platformPort = _FakePlatformPort();
      final wvFactory = _FakeWebViewFactory();
      final extService = _FakeExtensionService();
      final repo = ProfileRepository(
        persistenceStore: store,
        downloadPort: dlPort,
      );
      await repo.initialize();
      final tabManager = TabManager(initialProfileId: repo.activeProfileId);
      addTearDown(repo.dispose);
      addTearDown(tabManager.dispose);
      addTearDown(dlPort.dispose);
      addTearDown(extService.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: BrowserShell(
            webViewFactory: wvFactory,
            downloadPort: dlPort,
            platformPort: platformPort,
            extensionService: extService,
            persistenceStore: store,
            profileRepository: repo,
            tabManager: tabManager,
            initialUrl: 'https://example.org/ext',
          ),
        ),
      );
      await tester.pumpAndSettle();

      final tabId = tabManager.activeTabId!;
      final controller = wvFactory.byTabId[tabId]!;

      // 1. Download completed while Recent Downloads dialog is open must not mount a second AppKeys.downloadsBubble.
      await tester.tap(find.byKey(AppKeys.downloadsButton));
      await tester.pumpAndSettle();
      expect(find.byKey(AppKeys.downloadsBubble), findsOneWidget);

      controller.emit(
        const DownloadRequestedEvent(
          url: 'https://sarah-rogue.me/file.zip',
          suggestedFilename: 'file.zip',
          mimeType: 'application/zip',
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      final dlId = dlPort.startCalls.first['downloadId'] as String;
      dlPort.emitCompleted(
        DownloadCompletedEvent(
          downloadId: dlId,
          targetUri: 'content://saf/file.zip',
          fileName: 'file.zip',
          totalBytes: 512,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(AppKeys.downloadsBubble), findsOneWidget);

      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(find.byKey(AppKeys.downloadsBubble), findsNothing);

      // 2. Mid-flight ExtensionApiCallEvent after tab close does not call respondExtensionMessage on disposed controller.
      final apiCompleter = Completer<dynamic>();
      extService.pendingJsApiCompleter = apiCompleter;
      controller.emit(
        const ExtensionApiCallEvent(
          requestId: 'req_midflight',
          extensionId: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
          namespace: 'storage',
          method: 'get',
        ),
      );
      await tester.pump();

      await tester.tap(find.byKey(AppKeys.tabCloseButton(tabId)));
      await tester.pumpAndSettle();
      expect(controller.disposed, isTrue);

      apiCompleter.completeError(StateError('Late async failure'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(controller.extensionResponses, isEmpty);
    },
  );

  testWidgets(
    'Bug C regression: BrowserShell unmounted while injected ExtensionServicePort.initialize() or syncNative() is awaiting disposes once without double-dispose',
    (tester) async {
      // (1) Omitted TabManager & ProfileRepository (owned by BrowserShell) while initialize() is awaiting.
      final store1 = InMemoryPersistenceStore();
      final dlPort1 = _FakeDownloadPort();
      final platformPort1 = _FakePlatformPort();
      final wvFactory1 = _FakeWebViewFactory();
      final extService1 = _FakeExtensionService();
      final initStarted1 = Completer<void>();
      final initCompleter1 = Completer<void>();
      extService1.initializeStartedCompleter = initStarted1;
      extService1.pendingInitializeCompleter = initCompleter1;
      addTearDown(dlPort1.dispose);
      addTearDown(extService1.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: BrowserShell(
            webViewFactory: wvFactory1,
            downloadPort: dlPort1,
            platformPort: platformPort1,
            extensionService: extService1,
            persistenceStore: store1,
          ),
        ),
      );
      await tester.pump();
      await tester.runAsync(() => initStarted1.future);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(tester.takeException(), isNull);

      initCompleter1.complete();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      // Unmounting after initialize() should skip syncNative().
      expect(extService1.syncedProfiles, isEmpty);

      // (2) Injected TabManager & ProfileRepository while initialize() is awaiting must remain alive.
      final store2 = InMemoryPersistenceStore();
      final dlPort2 = _FakeDownloadPort();
      final platformPort2 = _FakePlatformPort();
      final wvFactory2 = _FakeWebViewFactory();
      final extService2 = _FakeExtensionService();
      final initStarted2 = Completer<void>();
      final initCompleter2 = Completer<void>();
      extService2.initializeStartedCompleter = initStarted2;
      extService2.pendingInitializeCompleter = initCompleter2;
      final repo2 = ProfileRepository(
        persistenceStore: store2,
        downloadPort: dlPort2,
      );
      await repo2.initialize();
      final tabManager2 = TabManager(initialProfileId: repo2.activeProfileId);
      addTearDown(repo2.dispose);
      addTearDown(tabManager2.dispose);
      addTearDown(dlPort2.dispose);
      addTearDown(extService2.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: BrowserShell(
            webViewFactory: wvFactory2,
            downloadPort: dlPort2,
            platformPort: platformPort2,
            extensionService: extService2,
            persistenceStore: store2,
            profileRepository: repo2,
            tabManager: tabManager2,
          ),
        ),
      );
      await tester.pump();
      await tester.runAsync(() => initStarted2.future);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(tester.takeException(), isNull);

      initCompleter2.complete();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // Caller-injected TabManager and ProfileRepository remain usable (not disposed).
      tabManager2.createTab(url: 'https://still-alive.example');
      await repo2.patchSettings(showBookmarksBar: true);
      expect(repo2.activeSettings.showBookmarksBar, isTrue);

      // (3) Omitted TabManager & ProfileRepository while syncNative() is awaiting.
      final store3 = InMemoryPersistenceStore();
      final dlPort3 = _FakeDownloadPort();
      final platformPort3 = _FakePlatformPort();
      final wvFactory3 = _FakeWebViewFactory();
      final extService3 = _FakeExtensionService();
      final syncStarted3 = Completer<void>();
      final syncCompleter3 = Completer<void>();
      extService3.syncNativeStartedCompleter = syncStarted3;
      extService3.pendingSyncNativeCompleter = syncCompleter3;
      addTearDown(dlPort3.dispose);
      addTearDown(extService3.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: BrowserShell(
            webViewFactory: wvFactory3,
            downloadPort: dlPort3,
            platformPort: platformPort3,
            extensionService: extService3,
            persistenceStore: store3,
          ),
        ),
      );
      await tester.pump();
      await tester.runAsync(() => syncStarted3.future);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(tester.takeException(), isNull);

      syncCompleter3.complete();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Bug C regression: BrowserShell with owned ExtensionService unmounted while extensions_registry read is awaiting disposes once with omitted and injected TabManager/ProfileRepository',
    (tester) async {
      // (1) Omitted TabManager & ProfileRepository (all owned by BrowserShell).
      final regStarted1 = Completer<void>();
      final regCompleter1 = Completer<Map<String, dynamic>?>();
      final store1 = _PendingKeyPersistenceStore(
        pendingKey: 'extensions_registry',
        pendingCompleter: regCompleter1,
        keyReadStartedCompleter: regStarted1,
      );
      final dlPort1 = _FakeDownloadPort();
      final platformPort1 = _FakePlatformPort();
      final wvFactory1 = _FakeWebViewFactory();
      addTearDown(dlPort1.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: BrowserShell(
            webViewFactory: wvFactory1,
            downloadPort: dlPort1,
            platformPort: platformPort1,
            persistenceStore: store1,
          ),
        ),
      );
      await tester.pump();
      await tester.runAsync(() => regStarted1.future);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(tester.takeException(), isNull);

      regCompleter1.complete(null);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // (2) Injected TabManager & ProfileRepository with owned ExtensionService.
      final regStarted2 = Completer<void>();
      final regCompleter2 = Completer<Map<String, dynamic>?>();
      final store2 = _PendingKeyPersistenceStore(
        pendingKey: 'extensions_registry',
        pendingCompleter: regCompleter2,
        keyReadStartedCompleter: regStarted2,
      );
      final dlPort2 = _FakeDownloadPort();
      final platformPort2 = _FakePlatformPort();
      final wvFactory2 = _FakeWebViewFactory();
      final repo2 = ProfileRepository(
        persistenceStore: store2,
        downloadPort: dlPort2,
      );
      await repo2.initialize();
      final tabManager2 = TabManager(initialProfileId: repo2.activeProfileId);
      addTearDown(repo2.dispose);
      addTearDown(tabManager2.dispose);
      addTearDown(dlPort2.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: BrowserShell(
            webViewFactory: wvFactory2,
            downloadPort: dlPort2,
            platformPort: platformPort2,
            persistenceStore: store2,
            profileRepository: repo2,
            tabManager: tabManager2,
          ),
        ),
      );
      await tester.pump();
      await tester.runAsync(() => regStarted2.future);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(tester.takeException(), isNull);

      regCompleter2.complete(null);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // Caller-injected TabManager and ProfileRepository remain usable (not disposed).
      tabManager2.createTab(url: 'https://still-alive-2.example');
      await repo2.patchSettings(showBookmarksBar: true);
      expect(repo2.activeSettings.showBookmarksBar, isTrue);
    },
  );
}
