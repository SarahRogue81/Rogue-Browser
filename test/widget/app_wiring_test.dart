import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rogue_browser/main.dart';
import 'package:rogue_browser/src/contracts/app_keys.dart';
import 'package:rogue_browser/src/contracts/download_port.dart';
import 'package:rogue_browser/src/contracts/extension_port.dart';
import 'package:rogue_browser/src/contracts/models.dart';
import 'package:rogue_browser/src/contracts/persistence_port.dart';
import 'package:rogue_browser/src/contracts/platform_port.dart';
import 'package:rogue_browser/src/contracts/webview_port.dart';
import 'package:rogue_browser/src/extensions/extension_service.dart';

class _TestWebViewController implements WebViewControllerPort {
  _TestWebViewController(this.viewId, this.params);

  @override
  final int viewId;
  final WebViewCreationParams params;

  final StreamController<WebViewEvent> _events =
      StreamController<WebViewEvent>.broadcast();

  final List<String> loadedUrls = <String>[];
  final List<String> evaluatedScripts = <String>[];
  final List<({String requestId, dynamic result, String? error})>
      extensionResponses =
      <({String requestId, dynamic result, String? error})>[];
  String? nextEvalResult;

  void emit(WebViewEvent event) {
    if (!_events.isClosed) {
      _events.add(event);
    }
  }

  @override
  Stream<WebViewEvent> get events => _events.stream;

  @override
  Future<void> loadUrl(String url, {Map<String, String>? headers}) async {
    loadedUrls.add(url);
  }

  @override
  Future<String?> evaluateJavascript(String script) async {
    evaluatedScripts.add(script);
    return nextEvalResult;
  }

  @override
  Future<String?> dispatchExtensionMessage(
    String extensionId,
    String messageJson,
  ) async {
    evaluatedScripts.add(
      'dispatchExtensionMessage(${jsonEncode(extensionId)}, $messageJson)',
    );
    return nextEvalResult;
  }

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
    extensionResponses.add((
      requestId: requestId,
      result: result,
      error: error,
    ));
  }

  @override
  Future<void> reload() async {}

  @override
  Future<void> stopLoading() async {}

  @override
  Future<void> goBack() async {}

  @override
  Future<void> goForward() async {}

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
  Future<void> dispose() async {
    await _events.close();
  }
}

class _TestWebViewFactory implements WebViewFactory {
  int _nextId = 1;
  final List<_TestWebViewController> createdControllers =
      <_TestWebViewController>[];

  _TestWebViewController? get latestController =>
      createdControllers.isEmpty ? null : createdControllers.last;

  @override
  Widget buildView({
    Key? key,
    required WebViewCreationParams params,
    required void Function(WebViewControllerPort controller) onControllerCreated,
  }) {
    return _TestWebViewHost(
      key: key,
      params: params,
      onCreate: () {
        final controller = _TestWebViewController(_nextId++, params);
        createdControllers.add(controller);
        onControllerCreated(controller);
      },
    );
  }
}

class _TestWebViewHost extends StatefulWidget {
  const _TestWebViewHost({
    super.key,
    required this.params,
    required this.onCreate,
  });

  final WebViewCreationParams params;
  final VoidCallback onCreate;

  @override
  State<_TestWebViewHost> createState() => _TestWebViewHostState();
}

class _TestWebViewHostState extends State<_TestWebViewHost> {
  @override
  void initState() {
    super.initState();
    scheduleMicrotask(widget.onCreate);
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox.expand(
      child: Center(child: Text('WebView:${widget.params.initialUrl}')),
    );
  }
}

class _TestDownloadPlatformPort implements DownloadPlatformPort {
  final StreamController<DownloadPlatformEvent> _events =
      StreamController<DownloadPlatformEvent>.broadcast();

  @override
  Stream<DownloadPlatformEvent> get events => _events.stream;

  @override
  Future<SafTreeSelection?> getPersistedTreeUri() async => null;

  @override
  Future<SafTreeSelection?> pickDownloadTreeUri() async => null;

  @override
  Future<String?> pickSaveFileUri({
    required String suggestedFileName,
    required String mimeType,
  }) async => null;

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
    return DownloadItem(
      id: downloadId,
      profileId: profileId,
      url: url,
      fileName: fileName,
      mimeType: mimeType,
      status: DownloadStatus.pending,
      startedAt: DateTime.now().toUtc(),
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
  }) async => null;

  @override
  Future<String?> saveBytesToSaf({
    required Uint8List bytes,
    required String fileName,
    required String mimeType,
    String? treeUri,
    String? targetFileUri,
  }) async => null;

  @override
  Future<bool> openUri(String uri) async => true;
}

class _TestPlatformIntegrationPort implements PlatformIntegrationPort {
  _TestPlatformIntegrationPort({
    this.launchParams = const InitialLaunchParams(),
    this.directories,
  });

  final InitialLaunchParams launchParams;
  final AppDirectories? directories;
  final List<String> openedInMainBrowser = <String>[];

  @override
  Future<AppDirectories> getAppDirectories() async =>
      directories ??
      const AppDirectories(
        filesDir: '/tmp/rogue_files',
        cacheDir: '/tmp/rogue_cache',
        extensionsDir: '/tmp/rogue_ext',
      );

  @override
  Future<InitialLaunchParams> getInitialLaunchParams() async => launchParams;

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
  }) async {
    openedInMainBrowser.add(url);
    return true;
  }

  @override
  Future<void> setFullscreen(bool enabled) async {}

  @override
  Future<bool> copyImageToClipboard(
    Uint8List png, {
    String fileName = 'image.png',
  }) async => true;

  @override
  Future<bool> openCastSettings() async => true;

  @override
  Future<void> copyToClipboard(String text) async {}
}

void _installExtensionsChannelMock() {
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(
    const MethodChannel(kExtensionsMethodChannel),
    (call) async => true,
  );
  addTearDown(() {
    messenger.setMockMethodCallHandler(
      const MethodChannel(kExtensionsMethodChannel),
      null,
    );
  });
}

Future<void> _pumpUntilInitialized(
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
  testWidgets(
    'const RogueBrowserApp with zero injected ports settles cleanly on host Linux',
    (WidgetTester tester) async {
      await tester.pumpWidget(const RogueBrowserApp());
      await _pumpUntilInitialized(tester, find.byKey(AppKeys.browserToolbar));

      expect(find.byKey(AppKeys.browserShell), findsOneWidget);
      expect(find.byKey(AppKeys.tabStrip), findsOneWidget);
      expect(find.byKey(AppKeys.browserToolbar), findsOneWidget);
      expect(find.byKey(AppKeys.newTabPage), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'A link handed to Rogue while it is starting opens once it has, as the tab shown',
    (WidgetTester tester) async {
      await tester.pumpWidget(const RogueBrowserApp());
      // Android brings a window back with its saved state and then hands it
      // the link, before Rogue has loaded.
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        kPlatformMethodChannel,
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('onNewLaunchParams', <String, dynamic>{
            'initialUrl': 'chrome://settings/downloads',
            'isPwa': false,
          }),
        ),
        (_) {},
      );
      await _pumpUntilInitialized(
        tester,
        find.byKey(AppKeys.settingsDownloadsLocationText),
      );

      expect(find.byKey(AppKeys.settingsPage), findsOneWidget);
      expect(find.byKey(AppKeys.settingsDownloadsLocationText), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'A link Rogue started with and is also handed during startup opens once',
    (WidgetTester tester) async {
      const link = 'chrome://settings/downloads';
      const channel = MethodChannel(kPlatformMethodChannel);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        (call) async => call.method == 'getInitialLaunchParams'
            ? <String, dynamic>{'initialUrl': link, 'isPwa': false}
            : null,
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      await tester.pumpWidget(const RogueBrowserApp());
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        kPlatformMethodChannel,
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('onNewLaunchParams', <String, dynamic>{
            'initialUrl': link,
            'isPwa': false,
          }),
        ),
        (_) {},
      );
      await _pumpUntilInitialized(
        tester,
        find.byKey(AppKeys.settingsDownloadsLocationText),
      );

      final tabs = find.byWidgetPredicate((widget) {
        final key = widget.key;
        return key is ValueKey<String> &&
            RegExp(r'^rb_tab_tab_').hasMatch(key.value);
      });
      expect(tabs, findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'RogueBrowserApp applies InitialLaunchParams for external URL and chrome:// redirect',
    (WidgetTester tester) async {
      _installExtensionsChannelMock();
      final webViewFactory = _TestWebViewFactory();
      await tester.pumpWidget(
        RogueBrowserApp(
          webViewFactory: webViewFactory,
          downloadPort: _TestDownloadPlatformPort(),
          platformPort: _TestPlatformIntegrationPort(
            launchParams: const InitialLaunchParams(
              initialUrl: 'https://intent.example.org/path',
              profileId: 'default',
            ),
          ),
          persistenceStore: InMemoryPersistenceStore(),
        ),
      );
      await tester.pumpAndSettle();

      expect(webViewFactory.createdControllers, hasLength(1));
      expect(
        webViewFactory.createdControllers.single.params.initialUrl,
        equals('https://intent.example.org/path'),
      );
      expect(
        find.text('WebView:https://intent.example.org/path'),
        findsOneWidget,
      );

      // chrome:// launch intent redirects automatically to rb://
      await tester.pumpWidget(
        RogueBrowserApp(
          key: UniqueKey(),
          webViewFactory: _TestWebViewFactory(),
          downloadPort: _TestDownloadPlatformPort(),
          platformPort: _TestPlatformIntegrationPort(
            launchParams: const InitialLaunchParams(
              initialUrl: 'chrome://settings/downloads',
              profileId: 'missing_profile',
            ),
          ),
          persistenceStore: InMemoryPersistenceStore(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(AppKeys.settingsPage), findsOneWidget);
      expect(
        find.byKey(AppKeys.settingsDownloadsLocationText),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'RogueBrowserApp MaterialApp themeMode reacts to rb://settings/appearance and persists across restart',
    (WidgetTester tester) async {
      _installExtensionsChannelMock();
      final store = InMemoryPersistenceStore();
      await tester.pumpWidget(
        RogueBrowserApp(
          webViewFactory: _TestWebViewFactory(),
          downloadPort: _TestDownloadPlatformPort(),
          platformPort: _TestPlatformIntegrationPort(),
          persistenceStore: store,
        ),
      );
      await tester.pumpAndSettle();

      expect(
        tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
        equals(ThemeMode.system),
      );

      // Navigate to rb://settings/appearance via Omnibox.
      final omnibox = find.byKey(AppKeys.omniboxField);
      await tester.tap(omnibox);
      await tester.enterText(omnibox, 'rb://settings/appearance');
      await tester.testTextInput.receiveAction(TextInputAction.go);
      await tester.pumpAndSettle();

      expect(find.byKey(AppKeys.settingsThemeModeSelector), findsOneWidget);

      await tester.tap(find.text('Dark'));
      await tester.pumpAndSettle();

      expect(
        tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
        equals(ThemeMode.dark),
      );

      // Recreate app with the same PersistenceStore and verify persisted themeMode.
      await tester.pumpWidget(
        RogueBrowserApp(
          key: UniqueKey(),
          webViewFactory: _TestWebViewFactory(),
          downloadPort: _TestDownloadPlatformPort(),
          platformPort: _TestPlatformIntegrationPort(),
          persistenceStore: store,
        ),
      );
      await tester.pumpAndSettle();

      expect(
        tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
        equals(ThemeMode.dark),
      );
    },
  );

  testWidgets(
    'RogueBrowserApp wires real ExtensionService with TabManagerExtensionDelegate for chrome.tabs.*',
    (WidgetTester tester) async {
      _installExtensionsChannelMock();
      final tmpBase = Directory('${Directory.current.path}/.dart_tool/m6_tmp');
      tmpBase.createSync(recursive: true);
      final tmpDir = tmpBase.createTempSync('ext_');
      addTearDown(() {
        if (tmpDir.existsSync()) {
          tmpDir.deleteSync(recursive: true);
        }
      });

      final store = InMemoryPersistenceStore();
      final platformPort = _TestPlatformIntegrationPort(
        directories: AppDirectories(
          filesDir: tmpDir.path,
          cacheDir: '${tmpDir.path}/cache',
          extensionsDir: '${tmpDir.path}/extensions',
        ),
      );
      final crxBytes = File(
        'test/fixtures/e2e/valid_content_popup.crx',
      ).readAsBytesSync();
      late String extId;
      await tester.runAsync(() async {
        final seedSvc = ExtensionService(
          persistenceStore: store,
          platformPort: platformPort,
        );
        await seedSvc.initialize();
        final installRes = await seedSvc.installFromCrxBytes(
          crxBytes,
          profileId: 'default',
        );
        expect(installRes.success, isTrue, reason: installRes.errorMessage);
        extId = installRes.extension!.id;
        await seedSvc.dispose();
      });

      final webViewFactory = _TestWebViewFactory();
      await tester.pumpWidget(
        RogueBrowserApp(
          webViewFactory: webViewFactory,
          downloadPort: _TestDownloadPlatformPort(),
          platformPort: platformPort,
          persistenceStore: store,
        ),
      );
      await _pumpUntilInitialized(tester, find.byKey(AppKeys.browserToolbar));

      // Navigate to a web page so a WebViewController is created.
      final omnibox = find.byKey(AppKeys.omniboxField);
      await tester.tap(omnibox);
      await tester.enterText(omnibox, 'https://sarah-rogue.me');
      await tester.testTextInput.receiveAction(TextInputAction.go);
      await tester.pumpAndSettle();

      final controller = webViewFactory.latestController!;
      controller.nextEvalResult = jsonEncode(const <String, dynamic>{
        'reply': 'ok',
      });

      // 1. chrome.tabs.query
      controller.emit(
        ExtensionApiCallEvent(
          requestId: 'req_query',
          extensionId: extId,
          // chrome.tabs is only for extension pages, not content scripts.
          pageUrl: 'chrome-extension://$extId/popup.html',
          namespace: 'tabs',
          method: 'query',
          args: const <String, dynamic>{
            'queryInfo': <String, dynamic>{'active': true},
          },
        ),
      );
      await tester.pumpAndSettle();

      expect(controller.extensionResponses, hasLength(1));
      expect(controller.extensionResponses.first.error, isNull);
      final queryRes = controller.extensionResponses.first.result as List<dynamic>;
      expect(queryRes, hasLength(1));
      final activeTabMap = Map<String, dynamic>.from(queryRes.first as Map);
      expect(activeTabMap['url'], equals('https://sarah-rogue.me'));
      final tabId = activeTabMap['id'] as int;

      // The same call from the web page (a content script) is refused.
      controller.emit(
        ExtensionApiCallEvent(
          requestId: 'req_query_from_page',
          extensionId: extId,
          pageUrl: 'https://sarah-rogue.me',
          namespace: 'tabs',
          method: 'query',
        ),
      );
      await tester.pumpAndSettle();
      expect(
        controller.extensionResponses.removeLast().error,
        contains('not available in content scripts'),
      );

      // 2. chrome.tabs.sendMessage -> controller.dispatchExtensionMessage
      controller.emit(
        ExtensionApiCallEvent(
          requestId: 'req_send',
          extensionId: extId,
          // chrome.tabs is only for extension pages, not content scripts.
          pageUrl: 'chrome-extension://$extId/popup.html',
          namespace: 'tabs',
          method: 'sendMessage',
          args: <String, dynamic>{
            'tabId': tabId,
            'message': const <String, dynamic>{'cmd': 'highlight'},
          },
        ),
      );
      await tester.pumpAndSettle();

      expect(controller.evaluatedScripts, hasLength(1));
      expect(
        controller.evaluatedScripts.single,
        startsWith('dispatchExtensionMessage('),
      );
      expect(
        controller.extensionResponses.last.result,
        equals(<String, dynamic>{'reply': 'ok'}),
      );

      // 3. chrome.tabs.update -> invokes loadUrl on tracked controller
      controller.emit(
        ExtensionApiCallEvent(
          requestId: 'req_update',
          extensionId: extId,
          // chrome.tabs is only for extension pages, not content scripts.
          pageUrl: 'chrome-extension://$extId/popup.html',
          namespace: 'tabs',
          method: 'update',
          args: <String, dynamic>{
            'tabId': tabId,
            'updateProperties': const <String, dynamic>{
              'url': 'https://updated.sarah-rogue.me',
            },
          },
        ),
      );
      await tester.pumpAndSettle();

      expect(
        controller.loadedUrls,
        contains('https://updated.sarah-rogue.me'),
      );
    },
  );

  testWidgets(
    'RoguePwaApp InitialLaunchParams override and PwaShell uninstall SystemNavigator.pop work cleanly',
    (WidgetTester tester) async {
      _installExtensionsChannelMock();
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final platformCalls = <MethodCall>[];
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        platformCalls.add(call);
        return null;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(SystemChannels.platform, null);
      });

      final store = InMemoryPersistenceStore();
      await tester.pumpWidget(
        RoguePwaApp(
          key: UniqueKey(),
          appId: 'default_pwa',
          initialUrl: 'about:blank',
          title: 'Rogue App',
          profileId: 'default',
          webViewFactory: _TestWebViewFactory(),
          downloadPort: _TestDownloadPlatformPort(),
          platformPort: _TestPlatformIntegrationPort(
            launchParams: const InitialLaunchParams(
              isPwa: true,
              pwaAppId: 'pwa_intent',
              initialUrl: 'https://launch.sarah-rogue.me/app',
              pwaTitle: 'Launched App',
              profileId: 'default',
            ),
          ),
          persistenceStore: store,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Launched App'), findsOneWidget);
      expect(find.textContaining('launch.sarah-rogue.me'), findsWidgets);
      expect(
        find.text('WebView:https://launch.sarah-rogue.me/app'),
        findsOneWidget,
      );

      await tester.tap(find.byKey(AppKeys.pwaMenuButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(AppKeys.pwaMenuUninstall));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Uninstall'));
      await tester.pumpAndSettle();

      expect(
        platformCalls.any((call) => call.method == 'SystemNavigator.pop'),
        isTrue,
      );
    },
  );

  testWidgets(
    'pwaMain entrypoint mounts RoguePwaApp with explicit args and fallback defaults',
    (WidgetTester tester) async {
      _installExtensionsChannelMock();
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        SystemChannels.platform_views,
        (call) async => null,
      );
      messenger.setMockMethodCallHandler(
        const MethodChannel(kPlatformMethodChannel),
        (call) async => throw MissingPluginException('unmocked'),
      );
      messenger.setMockMethodCallHandler(
        const MethodChannel(kDownloadsMethodChannel),
        (call) async => throw MissingPluginException('unmocked'),
      );
      addTearDown(() {
        messenger.setMockMethodCallHandler(SystemChannels.platform_views, null);
        messenger.setMockMethodCallHandler(
          const MethodChannel(kPlatformMethodChannel),
          null,
        );
        messenger.setMockMethodCallHandler(
          const MethodChannel(kDownloadsMethodChannel),
          null,
        );
      });

      pwaMain(const <String>[
        'app_42',
        'https://pwa.sarah-rogue.me/start',
        'My PWA',
        'work',
      ]);
      final explicitApp = tester.widget<RoguePwaApp>(find.byType(RoguePwaApp));
      expect(explicitApp.appId, equals('app_42'));
      expect(explicitApp.initialUrl, equals('https://pwa.sarah-rogue.me/start'));
      expect(explicitApp.title, equals('My PWA'));
      expect(explicitApp.profileId, equals('work'));

      pwaMain(const <String>[' ', '', '  ']);
      final fallbackApp = tester.widget<RoguePwaApp>(find.byType(RoguePwaApp));
      expect(fallbackApp.appId, equals('default_pwa'));
      expect(fallbackApp.initialUrl, equals('about:blank'));
      expect(fallbackApp.title, equals('Rogue App'));
      expect(fallbackApp.profileId, equals('default'));
    },
  );
}
