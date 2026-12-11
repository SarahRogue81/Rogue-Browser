import 'dart:async';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rogue_browser/src/contracts/app_keys.dart';
import 'package:rogue_browser/src/contracts/download_port.dart';
import 'package:rogue_browser/src/contracts/extension_port.dart';
import 'package:rogue_browser/src/contracts/models.dart';
import 'package:rogue_browser/src/contracts/persistence_port.dart';
import 'package:rogue_browser/src/contracts/platform_port.dart';
import 'package:rogue_browser/src/contracts/webview_port.dart';
import 'package:rogue_browser/src/state/profile_repository.dart';
import 'package:rogue_browser/src/ui/pwa/pwa_shell.dart';

class _FakeWebViewController implements WebViewControllerPort {
  _FakeWebViewController(this.viewId, this.params);

  @override
  final int viewId;
  final WebViewCreationParams params;

  final StreamController<WebViewEvent> _eventsController =
      StreamController<WebViewEvent>.broadcast();

  final List<String> findQueries = <String>[];
  final List<bool> findNextDirections = <bool>[];
  int clearMatchesCount = 0;
  final List<String?> printJobs = <String?>[];
  final List<WebViewEditCommand> editCommands = <WebViewEditCommand>[];
  final List<String> userAgents = <String>[];
  final List<({String requestId, dynamic result, String? error})>
  extensionResponses =
      <({String requestId, dynamic result, String? error})>[];
  bool disposed = false;
  bool throwOnRespondExtensionMessage = false;

  @override
  Stream<WebViewEvent> get events => _eventsController.stream;

  void emit(WebViewEvent event) {
    if (!_eventsController.isClosed) {
      _eventsController.add(event);
    }
  }

  @override
  Future<void> findAllAsync(String query) async {
    findQueries.add(query);
  }

  @override
  Future<void> findNext({bool forward = true}) async {
    findNextDirections.add(forward);
  }

  @override
  Future<void> clearMatches() async {
    clearMatchesCount++;
  }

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
  Future<void> printPage({String? jobName}) async {
    printJobs.add(jobName);
  }

  @override
  Future<void> execEditCommand(WebViewEditCommand command) async {
    editCommands.add(command);
  }

  @override
  Future<void> setUserAgent(String userAgent) async {
    userAgents.add(userAgent);
  }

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
        'Called respondExtensionMessage on disposed WebViewController #$viewId',
      );
    }
    if (throwOnRespondExtensionMessage) {
      throw StateError('Simulated respondExtensionMessage failure');
    }
    extensionResponses.add((
      requestId: requestId,
      result: result,
      error: error,
    ));
  }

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
  Future<void> setProfileContext(
    String profileId, {
    bool incognito = false,
  }) async {}

  @override
  Future<String?> saveWebArchive(String filePath) async => null;

  @override
  Future<String?> captureHtml() async => null;

  @override
  Future<bool> enterPip() async => false;

  @override
  Future<void> dispose() async {
    disposed = true;
    await _eventsController.close();
  }
}

class _FakeWebViewFactory implements WebViewFactory {
  final List<_FakeWebViewController> createdControllers =
      <_FakeWebViewController>[];
  int _nextId = 1;

  _FakeWebViewController? get latestController =>
      createdControllers.isEmpty ? null : createdControllers.last;

  @override
  Widget buildView({
    Key? key,
    required WebViewCreationParams params,
    required void Function(WebViewControllerPort controller) onControllerCreated,
  }) {
    return _FakeWebViewHost(
      key: key,
      params: params,
      onMount: () {
        final controller = _FakeWebViewController(_nextId++, params);
        createdControllers.add(controller);
        onControllerCreated(controller);
      },
    );
  }
}

class _FakeWebViewHost extends StatefulWidget {
  const _FakeWebViewHost({
    super.key,
    required this.params,
    required this.onMount,
  });

  final WebViewCreationParams params;
  final VoidCallback onMount;

  @override
  State<_FakeWebViewHost> createState() => _FakeWebViewHostState();
}

class _FakeWebViewHostState extends State<_FakeWebViewHost> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        widget.onMount();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox.expand(
      child: Center(child: Text('WebView:${widget.params.initialUrl}')),
    );
  }
}

class _FakePlatformPort implements PlatformIntegrationPort {
  bool throwMissingPluginOnGetAppDirectories = false;
  Future<AppDirectories> Function()? onGetAppDirectories;
  final List<String> copiedTexts = <String>[];
  final List<({String url, String? profileId})> openedInBrowser =
      <({String url, String? profileId})>[];
  final List<bool> fullscreenCalls = <bool>[];

  @override
  Future<AppDirectories> getAppDirectories() async {
    if (onGetAppDirectories != null) {
      return onGetAppDirectories!();
    }
    if (throwMissingPluginOnGetAppDirectories) {
      throw MissingPluginException('getAppDirectories not mocked');
    }
    return const AppDirectories(
      filesDir: '/tmp/rogue_files',
      cacheDir: '/tmp/rogue_cache',
      extensionsDir: '/tmp/rogue_ext',
    );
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

  @override
  Future<bool> openInMainBrowser({
    required String url,
    String? profileId,
  }) async {
    openedInBrowser.add((url: url, profileId: profileId));
    return true;
  }

  @override
  Future<void> setFullscreen(bool enabled) async {
    fullscreenCalls.add(enabled);
  }

  @override
  Future<InitialLaunchParams> getInitialLaunchParams() async =>
      const InitialLaunchParams();

  @override
  Future<bool> launchPwaWindow(PwaApp app) async => true;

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
  Future<bool> shareUrl({required String url, String? title}) async => true;
}

class _FakeDownloadPort implements DownloadPlatformPort {
  final StreamController<DownloadPlatformEvent> _eventsController =
      StreamController<DownloadPlatformEvent>.broadcast();

  String? pickSaveFileResult;
  int pickSaveFileCalls = 0;
  final List<({String downloadId, String fileName, String url})> started =
      <({String downloadId, String fileName, String url})>[];

  @override
  Stream<DownloadPlatformEvent> get events => _eventsController.stream;

  void emit(DownloadPlatformEvent event) {
    if (!_eventsController.isClosed) {
      _eventsController.add(event);
    }
  }

  @override
  Future<SafTreeSelection?> getPersistedTreeUri() async => null;

  @override
  Future<SafTreeSelection?> pickDownloadTreeUri() async => null;

  @override
  Future<String?> pickSaveFileUri({
    required String suggestedFileName,
    required String mimeType,
  }) async {
    pickSaveFileCalls++;
    return pickSaveFileResult;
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
    started.add((downloadId: downloadId, fileName: fileName, url: url));
    return DownloadItem(
      id: downloadId,
      profileId: profileId,
      url: url,
      fileName: fileName,
      mimeType: mimeType,
      targetUri: targetFileUri ?? treeUri ?? 'content://downloads/$fileName',
      status: DownloadStatus.inProgress,
      startedAt: DateTime.now().toUtc(),
    );
  }

  @override
  Future<void> cancelDownload(String downloadId) async {}

  @override
  Future<bool> openUri(String uri) async => true;

  @override
  Future<String?> saveBytesToSaf({
    required Uint8List bytes,
    required String fileName,
    required String mimeType,
    String? treeUri,
    String? targetFileUri,
  }) async => null;

  @override
  Future<String?> saveLocalFileToSaf({
    required String localPath,
    required String fileName,
    required String mimeType,
    String? treeUri,
    String? targetFileUri,
  }) async => null;

  Future<void> dispose() => _eventsController.close();
}

class _FakeExtensionService implements ExtensionServicePort {
  final StreamController<List<ExtensionRecord>> _controller =
      StreamController<List<ExtensionRecord>>.broadcast();
  final List<ExtensionRecord> _records = <ExtensionRecord>[];
  final List<({String extensionId, String? crxUrl, String? profileId})>
  cwsInstalls = <({String extensionId, String? crxUrl, String? profileId})>[];
  final List<({String extensionId, String namespace, String method})> apiCalls =
      <({String extensionId, String namespace, String method})>[];
  final List<String> syncedProfiles = <String>[];
  Future<dynamic> Function({
    required String extensionId,
    required String profileId,
    required String namespace,
    required String method,
    Map<String, dynamic> args,
  })?
  onHandleJsApiCall;

  void setRecords(List<ExtensionRecord> records) {
    _records
      ..clear()
      ..addAll(records);
    if (!_controller.isClosed) {
      _controller.add(List<ExtensionRecord>.unmodifiable(_records));
    }
  }

  @override
  Stream<List<ExtensionRecord>> get extensionsStream => _controller.stream;

  @override
  List<ExtensionRecord> get installedExtensions =>
      List<ExtensionRecord>.unmodifiable(_records);

  @override
  Future<void> initialize() async {}

  @override
  List<ExtensionRecord> getFullAccessExtensions(String profileId) {
    return _records
        .where(
          (e) => e.isEnabledFor(profileId) && e.hasFullAccessFor(profileId),
        )
        .toList(growable: false);
  }

  @override
  List<ExtensionRecord> getActiveExtensions({
    required String profileId,
    String? url,
  }) => getFullAccessExtensions(profileId);

  @override
  List<ExtensionRecord> getPinnedExtensions(String profileId) =>
      _records.where((e) => e.isPinnedFor(profileId)).toList(growable: false);

  @override
  Future<ExtensionInstallResult> installFromCws({
    required String extensionId,
    String? crxUrl,
    String? profileId,
    String? approvedManifestJson,
  }) async {
    cwsInstalls.add((
      extensionId: extensionId,
      crxUrl: crxUrl,
      profileId: profileId,
    ));
    return ExtensionInstallResult(
      success: true,
      extension: ExtensionRecord(
        id: extensionId,
        name: 'Installed CWS Ext',
        version: '1.0.0',
        installPath: '/ext/$extensionId',
        installedAt: DateTime.utc(2026, 1, 1),
      ),
    );
  }

  @override
  Future<ExtensionInstallResult> installFromCrxBytes(
    Uint8List crxBytes, {
    String? extensionIdHint,
    String? profileId,
  }) async => const ExtensionInstallResult(success: false);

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
    apiCalls.add((
      extensionId: extensionId,
      namespace: namespace,
      method: method,
    ));
    if (onHandleJsApiCall != null) {
      return onHandleJsApiCall!(
        extensionId: extensionId,
        profileId: profileId,
        namespace: namespace,
        method: method,
        args: args,
      );
    }
    return <String, dynamic>{'ok': true, 'method': method};
  }

  @override
  String? resolveExtensionAssetUrl(String extensionId, String relativePath) {
    return 'chrome-extension://$extensionId/$relativePath';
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
  Future<void> syncNative(String profileId) async {
    syncedProfiles.add(profileId);
  }

  @override
  Future<void> uninstall(String extensionId) async {}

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

void main() {
  late ProfileRepository repo;
  late _FakeWebViewFactory webViewFactory;
  late _FakePlatformPort platformPort;
  late _FakeDownloadPort downloadPort;
  late _FakeExtensionService extensionService;
  late PwaApp installedApp;

  setUp(() async {
    downloadPort = _FakeDownloadPort();
    repo = ProfileRepository(
      persistenceStore: InMemoryPersistenceStore(),
      downloadPort: downloadPort,
    );
    await repo.initialize();
    installedApp = await repo.installPwaApp(
      name: 'Rogue Docs',
      startUrl: 'https://docs.sarah-rogue.me/app',
      scopeUrl: 'https://docs.sarah-rogue.me/',
      profileId: repo.activeProfileId,
    );
    webViewFactory = _FakeWebViewFactory();
    platformPort = _FakePlatformPort();
    extensionService = _FakeExtensionService();
  });

  tearDown(() async {
    repo.dispose();
    await downloadPort.dispose();
    await extensionService.dispose();
  });

  Future<void> setViewport(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
  }

  Widget buildPwaShell({
    String? appId,
    String? initialUrl,
    String? title,
    String? profileId,
    ProfileRepository? profileRepository,
    PersistenceStore? persistenceStore,
    VoidCallback? onUninstalled,
  }) {
    return MaterialApp(
      home: PwaShell(
        appId: appId ?? installedApp.id,
        initialUrl: initialUrl ?? installedApp.startUrl,
        title: title ?? installedApp.name,
        profileId: profileId ?? repo.activeProfileId,
        profileRepository: profileRepository ?? repo,
        webViewFactory: webViewFactory,
        downloadPort: downloadPort,
        platformPort: platformPort,
        extensionService: extensionService,
        persistenceStore: persistenceStore,
        onUninstalled: onUninstalled,
      ),
    );
  }

  testWidgets('renders PWA title bar, origin, buttons & handles navigation events', (
    tester,
  ) async {
    await setViewport(tester, const Size(1024, 720));
    await tester.pumpWidget(buildPwaShell());
    await tester.pumpAndSettle();

    expect(find.byKey(AppKeys.pwaShell), findsOneWidget);
    expect(find.byKey(AppKeys.pwaTitleBar), findsOneWidget);
    expect(find.byKey(AppKeys.pwaExtensionsButton), findsOneWidget);
    expect(find.byKey(AppKeys.pwaMenuButton), findsOneWidget);
    expect(find.text('Rogue Docs'), findsOneWidget);
    expect(find.text('https://docs.sarah-rogue.me'), findsOneWidget);

    final controller = webViewFactory.latestController!;
    expect(controller.params.isPwa, isTrue);

    controller.emit(const PageStartedEvent('https://sub.sarah-rogue.me:8443/home'));
    await tester.pump();
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsOneWidget);

    controller.emit(const ProgressChangedEvent(60));
    await tester.pump();
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsOneWidget);

    controller.emit(
      const PageFinishedEvent(
        'https://sub.sarah-rogue.me:8443/home',
        title: 'Updated PWA Title',
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.text('Updated PWA Title'), findsOneWidget);
    expect(find.text('https://sub.sarah-rogue.me:8443'), findsOneWidget);

    controller.emit(const TitleChangedEvent('Live Title Change'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Live Title Change'), findsOneWidget);
  });

  testWidgets('zero overflow across 1024x720, 320x600, 400x280, and 280x600', (
    tester,
  ) async {
    final presets = <Size>[
      const Size(1024, 720),
      const Size(320, 600),
      const Size(400, 280),
      const Size(280, 600),
    ];

    for (final size in presets) {
      await setViewport(tester, size);
      await tester.pumpWidget(
        buildPwaShell(
          title:
              'Very Long Standalone Progressive Web App Window Title For Overflow Verification',
          initialUrl:
              'https://very.long.subdomain.sarah-rogue.me:8443/some/deep/path?query=value',
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull, reason: 'Failed at $size');
      expect(find.byKey(AppKeys.pwaTitleBar), findsOneWidget);
      expect(find.byKey(AppKeys.pwaExtensionsButton), findsOneWidget);
      expect(find.byKey(AppKeys.pwaMenuButton), findsOneWidget);
    }
  });

  testWidgets(
    'PwaExtensionsPopup shows full-access extensions, popup sheet, empty state & Manage extensions',
    (tester) async {
      await setViewport(tester, const Size(1024, 720));
      extensionService.setRecords(<ExtensionRecord>[
        ExtensionRecord(
          id: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
          name: 'AdGuard Blocker',
          version: '1.0.0',
          installPath: '/ext/a',
          popupPath: 'popup.html',
          hostPermissions: const <String>['<all_urls>'],
          installedAt: DateTime.utc(2026, 1, 1),
        ),
        ExtensionRecord(
          id: 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
          name: 'Restricted Ext',
          version: '1.0.0',
          installPath: '/ext/b',
          hostPermissions: const <String>['https://only.example.org/*'],
          installedAt: DateTime.utc(2026, 1, 1),
        ),
        ExtensionRecord(
          id: 'cccccccccccccccccccccccccccccccc',
          name: 'Disabled Full Access',
          version: '1.0.0',
          installPath: '/ext/c',
          hostPermissions: const <String>['<all_urls>'],
          enabledByProfile: <String, bool>{repo.activeProfileId: false},
          installedAt: DateTime.utc(2026, 1, 1),
        ),
      ]);

      await tester.pumpWidget(buildPwaShell());
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(AppKeys.pwaExtensionsButton));
      await tester.pumpAndSettle();

      expect(find.byKey(AppKeys.pwaExtensionsPopup), findsOneWidget);
      expect(find.text('Full access'), findsOneWidget);
      expect(find.text('AdGuard Blocker'), findsOneWidget);
      expect(find.text('Restricted Ext'), findsNothing);
      expect(find.text('Disabled Full Access'), findsNothing);
      expect(find.byKey(AppKeys.pwaManageExtensionsButton), findsOneWidget);

      // Tapping full-access extension opens showExtensionPopup dialog.
      await tester.tap(find.text('AdGuard Blocker'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.text(
          'WebView:chrome-extension://aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa/popup.html',
        ),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('Close popup'));
      await tester.pumpAndSettle();

      // Tapping "Manage extensions" calls openInMainBrowser(RbRoutes.extensions).
      await tester.tap(find.byKey(AppKeys.pwaExtensionsButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(AppKeys.pwaManageExtensionsButton));
      await tester.pumpAndSettle();
      expect(platformPort.openedInBrowser, hasLength(1));
      expect(platformPort.openedInBrowser.first.url, RbRoutes.extensions);
      expect(platformPort.openedInBrowser.first.profileId, repo.activeProfileId);

      // Empty state when 0 full-access extensions exist.
      extensionService.setRecords(const <ExtensionRecord>[]);
      await tester.pump();
      await tester.tap(find.byKey(AppKeys.pwaExtensionsButton));
      await tester.pumpAndSettle();
      expect(
        find.text('No extensions have full access to this site.'),
        findsOneWidget,
      );
      expect(find.byKey(AppKeys.pwaManageExtensionsButton), findsOneWidget);
    },
  );

  testWidgets(
    'PwaMenu exposes all items, App info (HTTPS/HTTP), Copy URL, Open in browser, Print',
    (tester) async {
      await setViewport(tester, const Size(1024, 720));
      await tester.pumpWidget(buildPwaShell());
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(AppKeys.pwaMenuButton));
      await tester.pumpAndSettle();

      expect(find.byKey(AppKeys.pwaMenuPopup), findsOneWidget);
      expect(find.byKey(AppKeys.pwaMenuAppInfo), findsOneWidget);
      expect(find.byKey(AppKeys.pwaMenuCopyUrl), findsOneWidget);
      expect(find.byKey(AppKeys.pwaMenuOpenInBrowser), findsOneWidget);
      expect(find.byKey(AppKeys.pwaMenuUninstall), findsOneWidget);
      expect(find.byKey(AppKeys.pwaMenuPrint), findsOneWidget);
      expect(find.byKey(AppKeys.pwaMenuFindAndEdit), findsOneWidget);

      // App info (HTTPS)
      await tester.tap(find.byKey(AppKeys.pwaMenuAppInfo));
      await tester.pumpAndSettle();
      expect(find.text('Connection is secure'), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();

      // Non-HTTPS App info
      webViewFactory.latestController!.emit(
        const PageFinishedEvent('http://insecure.local/test'),
      );
      await tester.pump();
      await tester.tap(find.byKey(AppKeys.pwaMenuButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(AppKeys.pwaMenuAppInfo));
      await tester.pumpAndSettle();
      expect(find.text('Connection is not secure'), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();

      // Copy URL
      await tester.tap(find.byKey(AppKeys.pwaMenuButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(AppKeys.pwaMenuCopyUrl));
      await tester.pumpAndSettle();
      expect(platformPort.copiedTexts, <String>['http://insecure.local/test']);

      // Open in Rogue Browser
      await tester.tap(find.byKey(AppKeys.pwaMenuButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(AppKeys.pwaMenuOpenInBrowser));
      await tester.pumpAndSettle();
      expect(platformPort.openedInBrowser.last.url, 'http://insecure.local/test');

      // Print
      await tester.tap(find.byKey(AppKeys.pwaMenuButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(AppKeys.pwaMenuPrint));
      await tester.pumpAndSettle();
      expect(webViewFactory.latestController!.printJobs, <String?>['Rogue Docs']);
    },
  );

  testWidgets('PwaMenu Uninstall Cancel vs Confirm removes PWA app', (
    tester,
  ) async {
    await setViewport(tester, const Size(1024, 720));
    var uninstalledCallbackCount = 0;

    await tester.pumpWidget(
      buildPwaShell(onUninstalled: () => uninstalledCallbackCount++),
    );
    await tester.pumpAndSettle();

    // Cancel leaves app installed
    await tester.tap(find.byKey(AppKeys.pwaMenuButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(AppKeys.pwaMenuUninstall));
    await tester.pumpAndSettle();
    expect(find.text('Uninstall "Rogue Docs"?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(repo.findPwaAppById(installedApp.id), isNotNull);
    expect(uninstalledCallbackCount, 0);

    // Confirm removes app
    await tester.tap(find.byKey(AppKeys.pwaMenuButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(AppKeys.pwaMenuUninstall));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Uninstall'));
    await tester.pumpAndSettle();
    expect(repo.findPwaAppById(installedApp.id), isNull);
    expect(uninstalledCallbackCount, 1);
  });

  testWidgets(
    'Find and Edit submenu supports tap & hover and drives Cut/Copy/Paste & Find bar',
    (tester) async {
      await setViewport(tester, const Size(1024, 720));
      await tester.pumpWidget(buildPwaShell());
      await tester.pumpAndSettle();

      // Open via hover
      await tester.tap(find.byKey(AppKeys.pwaMenuButton));
      await tester.pumpAndSettle();
      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.addPointer(location: Offset.zero);
      addTearDown(gesture.removePointer);
      await gesture.moveTo(
        tester.getCenter(find.byKey(AppKeys.pwaMenuFindAndEdit)),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(AppKeys.pwaMenuFind), findsOneWidget);
      expect(find.byKey(AppKeys.pwaMenuCut), findsOneWidget);
      expect(find.byKey(AppKeys.pwaMenuCopy), findsOneWidget);
      expect(find.byKey(AppKeys.pwaMenuPaste), findsOneWidget);

      await tester.tap(find.byKey(AppKeys.pwaMenuCut));
      await tester.pumpAndSettle();

      // Open via tap
      await tester.tap(find.byKey(AppKeys.pwaMenuButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(AppKeys.pwaMenuFindAndEdit));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(AppKeys.pwaMenuCopy));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(AppKeys.pwaMenuButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(AppKeys.pwaMenuFindAndEdit));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(AppKeys.pwaMenuPaste));
      await tester.pumpAndSettle();

      final controller = webViewFactory.latestController!;
      expect(controller.editCommands, <WebViewEditCommand>[
        WebViewEditCommand.cut,
        WebViewEditCommand.copy,
        WebViewEditCommand.paste,
      ]);

      // Open Find bar from submenu
      await tester.tap(find.byKey(AppKeys.pwaMenuButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(AppKeys.pwaMenuFindAndEdit));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(AppKeys.pwaMenuFind));
      await tester.pumpAndSettle();

      expect(find.byKey(AppKeys.findBar), findsOneWidget);
      await tester.enterText(find.byKey(AppKeys.findBarField), 'rogue');
      await tester.pump();
      expect(controller.findQueries, <String>['rogue']);

      controller.emit(
        const FindResultEvent(
          FindResult(activeMatchOrdinal: 0, numberOfMatches: 5),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(
        tester.widget<Text>(find.byKey(AppKeys.findBarMatchCount)).data,
        '1/5',
      );

      // Zero matches shows 0/0 safely
      controller.emit(
        const FindResultEvent(
          FindResult(activeMatchOrdinal: 0, numberOfMatches: 0),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(
        tester.widget<Text>(find.byKey(AppKeys.findBarMatchCount)).data,
        '0/0',
      );

      // Restore 5 matches for Next/Previous
      controller.emit(
        const FindResultEvent(
          FindResult(activeMatchOrdinal: 1, numberOfMatches: 5),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(
        tester.widget<Text>(find.byKey(AppKeys.findBarMatchCount)).data,
        '2/5',
      );

      await tester.tap(find.byKey(AppKeys.findBarNextButton));
      await tester.pump();
      await tester.tap(find.byKey(AppKeys.findBarPreviousButton));
      await tester.pump();
      expect(controller.findNextDirections, <bool>[true, false]);

      // Empty query calls clearMatches() and shows 0/0
      await tester.enterText(find.byKey(AppKeys.findBarField), '');
      await tester.pump();
      expect(controller.findQueries, <String>['rogue']);
      expect(controller.clearMatchesCount, 1);
      expect(
        tester.widget<Text>(find.byKey(AppKeys.findBarMatchCount)).data,
        '0/0',
      );

      // Close find bar
      await tester.tap(find.byKey(AppKeys.findBarCloseButton));
      await tester.pumpAndSettle();
      expect(find.byKey(AppKeys.findBar), findsNothing);
      expect(controller.clearMatchesCount, 2);
    },
  );

  testWidgets('Ctrl+F, Escape, and F11 keyboard shortcuts work properly', (
    tester,
  ) async {
    await setViewport(tester, const Size(1024, 720));
    await tester.pumpWidget(buildPwaShell());
    await tester.pumpAndSettle();

    // Ctrl+F opens Find bar
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(find.byKey(AppKeys.findBar), findsOneWidget);

    // Escape closes Find bar
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byKey(AppKeys.findBar), findsNothing);
    expect(webViewFactory.latestController!.clearMatchesCount, 1);

    // F11 enters fullscreen & hides title bar
    await tester.sendKeyEvent(LogicalKeyboardKey.f11);
    await tester.pumpAndSettle();
    expect(find.byKey(AppKeys.pwaTitleBar), findsNothing);
    expect(platformPort.fullscreenCalls.last, isTrue);

    // Escape exits fullscreen & restores title bar
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byKey(AppKeys.pwaTitleBar), findsOneWidget);
    expect(platformPort.fullscreenCalls.last, isFalse);
  });

  testWidgets(
    'falls back to InMemoryPersistenceStore when FilePersistenceStore throws MissingPluginException',
    (tester) async {
      await setViewport(tester, const Size(1024, 720));
      platformPort.throwMissingPluginOnGetAppDirectories = true;

      await tester.pumpWidget(
        MaterialApp(
          home: PwaShell(
            appId: 'fallback_pwa',
            initialUrl: 'https://pwa.sarah-rogue.me',
            title: 'Fallback PWA',
            profileId: 'default',
            webViewFactory: webViewFactory,
            downloadPort: downloadPort,
            platformPort: platformPort,
            extensionService: extensionService,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(AppKeys.pwaShell), findsOneWidget);
      expect(find.byKey(AppKeys.pwaTitleBar), findsOneWidget);
    },
  );

  testWidgets(
    'handles DownloadRequested, CwsInstallRequested, ExtensionApiCall, FullscreenChanged, MediaStateChanged & Theme',
    (tester) async {
      await setViewport(tester, const Size(1024, 720));
      final localDownloadPort = _FakeDownloadPort();
      final localRepo = ProfileRepository(
        persistenceStore: InMemoryPersistenceStore(),
        downloadPort: localDownloadPort,
      );
      await localRepo.initialize();
      final localApp = await localRepo.installPwaApp(
        name: 'Rogue Docs',
        startUrl: 'https://docs.sarah-rogue.me/app',
        scopeUrl: 'https://docs.sarah-rogue.me/',
        profileId: localRepo.activeProfileId,
      );
      addTearDown(() async {
        localRepo.dispose();
        await localDownloadPort.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          home: PwaShell(
            appId: localApp.id,
            initialUrl: localApp.startUrl,
            title: localApp.name,
            profileId: localRepo.activeProfileId,
            profileRepository: localRepo,
            webViewFactory: webViewFactory,
            downloadPort: localDownloadPort,
            platformPort: platformPort,
            extensionService: extensionService,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final controller = webViewFactory.latestController!;

      // Theme dark mode check
      await localRepo.updateSettings(
        localRepo.activeSettings.copyWith(themeMode: AppThemeMode.dark),
      );
      await tester.pumpAndSettle();
      final darkTheme = Theme.of(tester.element(find.byKey(AppKeys.pwaShell)));
      expect(darkTheme.brightness, Brightness.dark);

      // Download with askBeforeDownloading = false & showDownloadsWhenDone = true
      controller.emit(
        const DownloadRequestedEvent(
          url: 'https://docs.sarah-rogue.me/report.pdf',
          suggestedFilename: 'report.pdf',
          mimeType: 'application/pdf',
        ),
      );
      await tester.pumpAndSettle();
      expect(localDownloadPort.started, hasLength(1));
      expect(localRepo.activeDownloads, hasLength(1));
      final dlId = localDownloadPort.started.first.downloadId;
      localDownloadPort.emit(
        DownloadCompletedEvent(
          downloadId: dlId,
          targetUri: 'content://downloads/report.pdf',
          fileName: 'report.pdf',
          totalBytes: 1024,
        ),
      );
      await tester.pumpAndSettle();
      expect(localRepo.activeDownloads.first.status, DownloadStatus.completed);
      expect(find.byType(SnackBar), findsOneWidget);
      expect(find.text('Downloaded report.pdf'), findsOneWidget);

      // Download with showDownloadsWhenDone = false completes silently
      await localRepo.updateSettings(
        localRepo.activeSettings.copyWith(
          askBeforeDownloading: false,
          showDownloadsWhenDone: false,
        ),
      );
      controller.emit(
        const DownloadRequestedEvent(
          url: 'https://docs.sarah-rogue.me/silent.pdf',
          suggestedFilename: 'silent.pdf',
        ),
      );
      await tester.pumpAndSettle();
      final silentId = localDownloadPort.started.last.downloadId;
      localDownloadPort.emit(
        DownloadCompletedEvent(
          downloadId: silentId,
          targetUri: 'content://downloads/silent.pdf',
          fileName: 'silent.pdf',
          totalBytes: 512,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Downloaded silent.pdf'), findsNothing);

      // Download with askBeforeDownloading = true cancelled when pickSaveFileUri returns null
      await localRepo.updateSettings(
        localRepo.activeSettings.copyWith(askBeforeDownloading: true),
      );
      localDownloadPort.pickSaveFileResult = null;
      controller.emit(
        const DownloadRequestedEvent(
          url: 'https://docs.sarah-rogue.me/cancelled.zip',
          suggestedFilename: 'cancelled.zip',
        ),
      );
      await tester.pumpAndSettle();
      expect(localDownloadPort.pickSaveFileCalls, 1);
      expect(localDownloadPort.started, hasLength(2));

      // CWS install on non-CWS origin is rejected
      controller.emit(
        const CwsInstallRequestedEvent(
          extensionId: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
          pageUrl: 'https://evil.sarah-rogue.me/install',
        ),
      );
      await tester.pumpAndSettle();
      expect(extensionService.cwsInstalls, isEmpty);

      // CWS install on valid CWS origin succeeds
      controller.emit(
        const CwsInstallRequestedEvent(
          extensionId: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
          pageUrl: 'https://chromewebstore.google.com/detail/test/aaaa',
        ),
      );
      await tester.pumpAndSettle();
      expect(extensionService.cwsInstalls, hasLength(1));

      // ExtensionApiCallEvent responds via respondExtensionMessage
      controller.emit(
        const ExtensionApiCallEvent(
          requestId: 'req_1',
          extensionId: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
          namespace: 'storage',
          method: 'get',
        ),
      );
      await tester.pumpAndSettle();
      expect(controller.extensionResponses, hasLength(1));
      expect(controller.extensionResponses.first.requestId, 'req_1');
      expect(controller.extensionResponses.first.error, isNull);

      // FullscreenChangedEvent hides & restores title bar
      controller.emit(const FullscreenChangedEvent(true));
      await tester.pumpAndSettle();
      expect(find.byKey(AppKeys.pwaTitleBar), findsNothing);
      controller.emit(const FullscreenChangedEvent(false));
      await tester.pumpAndSettle();
      expect(find.byKey(AppKeys.pwaTitleBar), findsOneWidget);

      // MediaStateChangedEvent handled without error
      controller.emit(
        const MediaStateChangedEvent(
          MediaState(isPlaying: true, hasAudio: true, title: 'Track'),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Bug 2 regression: ExtensionApiCallEvent handles mid-flight disposal and respondExtensionMessage errors without unhandled exceptions',
    (tester) async {
      await setViewport(tester, const Size(1024, 720));

      // Case 1: handleJsApiCall throws after PwaShell & controller are disposed.
      final errorCompleter = Completer<dynamic>();
      extensionService.onHandleJsApiCall =
          ({
            required String extensionId,
            required String profileId,
            required String namespace,
            required String method,
            Map<String, dynamic> args = const <String, dynamic>{},
          }) => errorCompleter.future;

      await tester.pumpWidget(buildPwaShell());
      await tester.pumpAndSettle();
      final controller1 = webViewFactory.latestController!;

      controller1.emit(
        const ExtensionApiCallEvent(
          requestId: 'req_midflight_error',
          extensionId: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
          namespace: 'storage',
          method: 'get',
        ),
      );
      await tester.pump();

      // Unmount PwaShell while handleJsApiCall is still awaiting.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      expect(controller1.disposed, isTrue);

      errorCompleter.completeError(StateError('Simulated mid-flight failure'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(controller1.extensionResponses, isEmpty);

      // Case 2: handleJsApiCall succeeds after PwaShell & controller are disposed.
      final successCompleter = Completer<dynamic>();
      extensionService.onHandleJsApiCall =
          ({
            required String extensionId,
            required String profileId,
            required String namespace,
            required String method,
            Map<String, dynamic> args = const <String, dynamic>{},
          }) => successCompleter.future;

      await tester.pumpWidget(buildPwaShell());
      await tester.pumpAndSettle();
      final controller2 = webViewFactory.latestController!;

      controller2.emit(
        const ExtensionApiCallEvent(
          requestId: 'req_midflight_success',
          extensionId: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
          namespace: 'storage',
          method: 'get',
        ),
      );
      await tester.pump();

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      expect(controller2.disposed, isTrue);

      successCompleter.complete(<String, dynamic>{'ok': true});
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(controller2.extensionResponses, isEmpty);

      // Case 3: respondExtensionMessage itself throws while shell is mounted.
      extensionService.onHandleJsApiCall = null;
      await tester.pumpWidget(buildPwaShell());
      await tester.pumpAndSettle();
      final controller3 = webViewFactory.latestController!;
      controller3.throwOnRespondExtensionMessage = true;

      controller3.emit(
        const ExtensionApiCallEvent(
          requestId: 'req_respond_throws',
          extensionId: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
          namespace: 'storage',
          method: 'get',
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(controller3.extensionResponses, isEmpty);
    },
  );

  testWidgets(
    'Bug 3 regression: PwaShell falls back to kDefaultDesktopUserAgent when desktopUserAgent is true and customUserAgent is empty',
    (tester) async {
      await setViewport(tester, const Size(1024, 720));

      // Initial mount with empty customUserAgent -> kDefaultDesktopUserAgent.
      await repo.updateSettings(
        repo.activeSettings.copyWith(
          desktopUserAgent: true,
          customUserAgent: '',
        ),
      );

      await tester.pumpWidget(buildPwaShell());
      await tester.pumpAndSettle();

      final controller = webViewFactory.latestController!;
      expect(controller.params.userAgent, kDefaultDesktopUserAgent);

      // Whitespace-only customUserAgent also falls back to kDefaultDesktopUserAgent.
      await repo.updateSettings(
        repo.activeSettings.copyWith(
          desktopUserAgent: false,
        ),
      );
      await tester.pumpAndSettle();
      expect(controller.userAgents.last, isNot(kDefaultDesktopUserAgent));
      expect(controller.userAgents.last, isNotEmpty);

      await repo.updateSettings(
        repo.activeSettings.copyWith(
          desktopUserAgent: true,
          customUserAgent: '   ',
        ),
      );
      await tester.pumpAndSettle();
      expect(controller.userAgents.last, kDefaultDesktopUserAgent);

      // Non-empty customUserAgent is trimmed and respected.
      await repo.updateSettings(
        repo.activeSettings.copyWith(
          desktopUserAgent: true,
          customUserAgent: '  CustomPwaAgent/2.0  ',
        ),
      );
      await tester.pumpAndSettle();
      expect(controller.userAgents.last, 'CustomPwaAgent/2.0');
    },
  );

  testWidgets(
    'Bug A regression: PwaExtensionsPopup renders zero overflow with 3 and 10 full-access extensions at 400x280 and 280x600 under 1.0x and 1.4x textScale',
    (tester) async {
      List<ExtensionRecord> makeFullAccessExtensions(int count) {
        return List<ExtensionRecord>.generate(count, (index) {
          final idChar = String.fromCharCode('a'.codeUnitAt(0) + (index % 16));
          return ExtensionRecord(
            id: idChar * 32,
            name: 'Full Access Extension ${index + 1} With Long Label',
            version: '1.0.$index',
            installPath: '/ext/$index',
            popupPath: 'popup.html',
            hostPermissions: const <String>['<all_urls>'],
            installedAt: DateTime.utc(2026, 1, 1),
          );
        });
      }

      // 3 full-access extensions at 400x280, 1.0x textScale.
      await setViewport(tester, const Size(400, 280));
      extensionService.setRecords(makeFullAccessExtensions(3));
      await tester.pumpWidget(buildPwaShell());
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(AppKeys.pwaExtensionsButton));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byKey(AppKeys.pwaExtensionsPopup), findsOneWidget);
      expect(find.byKey(AppKeys.pwaManageExtensionsButton), findsOneWidget);

      // 10 full-access extensions at 400x280, 1.4x textScale.
      tester.platformDispatcher.textScaleFactorTestValue = 1.4;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      extensionService.setRecords(makeFullAccessExtensions(10));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(buildPwaShell());
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(AppKeys.pwaExtensionsButton));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byKey(AppKeys.pwaExtensionsPopup), findsOneWidget);
      expect(find.byKey(AppKeys.pwaManageExtensionsButton), findsOneWidget);

      await tester.ensureVisible(find.byKey(AppKeys.pwaManageExtensionsButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(AppKeys.pwaManageExtensionsButton));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(platformPort.openedInBrowser, hasLength(1));
      expect(platformPort.openedInBrowser.first.url, RbRoutes.extensions);

      // 10 full-access extensions at 280x600, 1.4x textScale.
      await setViewport(tester, const Size(280, 600));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(buildPwaShell());
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(AppKeys.pwaExtensionsButton));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byKey(AppKeys.pwaExtensionsPopup), findsOneWidget);
      expect(find.byKey(AppKeys.pwaManageExtensionsButton), findsOneWidget);
    },
  );

  testWidgets(
    'Bug B regression: PwaShell disposes cleanly with zero LateInitializationError when unmounted while getAppDirectories is pending',
    (tester) async {
      await setViewport(tester, const Size(1024, 720));
      final dirsCompleter = Completer<AppDirectories>();
      platformPort.onGetAppDirectories = () => dirsCompleter.future;

      await tester.pumpWidget(
        MaterialApp(
          home: PwaShell(
            appId: 'early_unmount_pwa',
            initialUrl: 'https://pwa.sarah-rogue.me',
            title: 'Early Unmount PWA',
            profileId: 'default',
            webViewFactory: webViewFactory,
            downloadPort: downloadPort,
            platformPort: platformPort,
          ),
        ),
      );
      await tester.pump();

      // Unmount while _resolvePersistenceStore() / getAppDirectories() is pending.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // Resolving the pending future after unmount also causes zero errors.
      dirsCompleter.complete(
        const AppDirectories(
          filesDir: '/tmp/rogue_files',
          cacheDir: '/tmp/rogue_cache',
          extensionsDir: '/tmp/rogue_ext',
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );
}
