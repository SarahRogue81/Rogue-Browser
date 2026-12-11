import 'dart:async';

import 'package:flutter/gestures.dart';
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
import 'package:rogue_browser/src/state/tab_manager.dart';
import 'package:rogue_browser/src/ui/browser/browser_menu.dart';
import 'package:rogue_browser/src/ui/browser/browser_shell.dart';

class _FakeWebViewController implements WebViewControllerPort {
  _FakeWebViewController(this.viewId);

  @override
  final int viewId;
  final StreamController<WebViewEvent> _events =
      StreamController<WebViewEvent>.broadcast();

  String? saveArchiveResult = '/tmp/cache/sample.mht';
  String? captureHtmlResult = '<html><body><h1>Rogue</h1></body></html>';
  Object? saveArchiveError;
  Object? captureHtmlError;
  final List<WebViewEditCommand> editCommands = <WebViewEditCommand>[];
  final List<String?> printJobs = <String?>[];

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
  Future<void> printPage({String? jobName}) async {
    printJobs.add(jobName);
  }

  @override
  Future<void> execEditCommand(WebViewEditCommand command) async {
    editCommands.add(command);
  }

  @override
  Future<String?> saveWebArchive(String filePath) async {
    if (saveArchiveError != null) throw saveArchiveError!;
    return saveArchiveResult;
  }

  @override
  Future<String?> captureHtml() async {
    if (captureHtmlError != null) throw captureHtmlError!;
    return captureHtmlResult;
  }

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
  }) async {}

  @override
  Future<void> dispose() => _events.close();
}

class _FakeWebViewFactory implements WebViewFactory {
  final Map<String, _FakeWebViewController> byTabId =
      <String, _FakeWebViewController>{};
  int _nextId = 1;

  @override
  Widget buildView({
    Key? key,
    required WebViewCreationParams params,
    required void Function(WebViewControllerPort controller) onControllerCreated,
  }) {
    return _MountReporter(
      key: key,
      onMount: () {
        final ctrl = _FakeWebViewController(_nextId++);
        byTabId[params.tabId] = ctrl;
        onControllerCreated(ctrl);
      },
    );
  }
}

class _MountReporter extends StatefulWidget {
  const _MountReporter({super.key, required this.onMount});

  final VoidCallback onMount;

  @override
  State<_MountReporter> createState() => _MountReporterState();
}

class _MountReporterState extends State<_MountReporter> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onMount();
    });
  }

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}

class _FakeDownloadPort implements DownloadPlatformPort {
  final StreamController<DownloadPlatformEvent> _events =
      StreamController<DownloadPlatformEvent>.broadcast();

  final List<({String localPath, String fileName, String mimeType})>
  savedLocalFiles = <({String localPath, String fileName, String mimeType})>[];
  final List<({Uint8List bytes, String fileName, String mimeType})> savedBytes =
      <({Uint8List bytes, String fileName, String mimeType})>[];
  String? nextSaveFileUri = 'content://saf/picked_doc';
  int pickSaveCount = 0;
  Object? saveLocalFileError;
  Object? saveBytesError;

  @override
  Stream<DownloadPlatformEvent> get events => _events.stream;

  @override
  Future<SafTreeSelection?> pickDownloadTreeUri() async => null;

  @override
  Future<SafTreeSelection?> getPersistedTreeUri() async => null;

  @override
  Future<String?> pickSaveFileUri({
    required String suggestedFileName,
    required String mimeType,
  }) async {
    pickSaveCount += 1;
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
    return DownloadItem(
      id: downloadId,
      profileId: profileId,
      url: url,
      fileName: fileName,
      mimeType: mimeType,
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
  }) async {
    if (saveLocalFileError != null) throw saveLocalFileError!;
    savedLocalFiles.add((
      localPath: localPath,
      fileName: fileName,
      mimeType: mimeType,
    ));
    return 'content://saf/$fileName';
  }

  @override
  Future<String?> saveBytesToSaf({
    required Uint8List bytes,
    required String fileName,
    required String mimeType,
    String? treeUri,
    String? targetFileUri,
  }) async {
    if (saveBytesError != null) throw saveBytesError!;
    savedBytes.add((bytes: bytes, fileName: fileName, mimeType: mimeType));
    return 'content://saf/$fileName';
  }

  @override
  Future<bool> openUri(String uri) async => true;

  Future<void> dispose() => _events.close();
}

class _FakePlatformPort implements PlatformIntegrationPort {
  final List<({String url, String? title})> shared =
      <({String url, String? title})>[];
  final List<({String id, String label, String url, bool openAsWindow})>
  pinnedShortcuts =
      <({String id, String label, String url, bool openAsWindow})>[];
  final List<PwaApp> launchedPwas = <PwaApp>[];
  final List<String> copied = <String>[];
  bool pinResult = true;

  @override
  Future<AppDirectories> getAppDirectories() async => const AppDirectories(
    filesDir: '/tmp/files',
    cacheDir: '/tmp/cache',
    extensionsDir: '/tmp/ext',
  );

  @override
  Future<bool> shareUrl({required String url, String? title}) async {
    shared.add((url: url, title: title));
    return true;
  }

  @override
  Future<bool> pinShortcut({
    required String id,
    required String label,
    required String url,
    required String profileId,
    bool openAsWindow = false,
    Uint8List? iconPngBytes,
  }) async {
    pinnedShortcuts.add((
      id: id,
      label: label,
      url: url,
      openAsWindow: openAsWindow,
    ));
    return pinResult;
  }

  @override
  Future<bool> launchPwaWindow(PwaApp app) async {
    launchedPwas.add(app);
    return true;
  }

  @override
  Future<bool> openInMainBrowser({
    required String url,
    String? profileId,
  }) async => true;

  @override
  Future<InitialLaunchParams> getInitialLaunchParams() async =>
      const InitialLaunchParams();

  @override
  Future<void> setFullscreen(bool enabled) async {}

  @override
  Future<bool> copyImageToClipboard(
    Uint8List png, {
    String fileName = 'image.png',
  }) async {
    copiedImages.add(fileName);
    return true;
  }

  final List<String> copiedImages = <String>[];

  @override
  Future<bool> openCastSettings() async => true;

  @override
  Future<void> copyToClipboard(String text) async {
    copied.add(text);
  }
}

class _FakeExtensionService implements ExtensionServicePort {
  final StreamController<List<ExtensionRecord>> _controller =
      StreamController<List<ExtensionRecord>>.broadcast();

  @override
  Stream<List<ExtensionRecord>> get extensionsStream => _controller.stream;

  @override
  List<ExtensionRecord> get installedExtensions => const <ExtensionRecord>[];

  @override
  Future<void> initialize() async {}

  @override
  Future<ExtensionInstallResult> installFromCrxBytes(
    Uint8List crxBytes, {
    String? extensionIdHint,
    String? profileId,
  }) async => const ExtensionInstallResult(success: false);

  @override
  Future<ExtensionInstallResult> installFromCws({
    required String extensionId,
    String? crxUrl,
    String? profileId,
    String? approvedManifestJson,
  }) async => const ExtensionInstallResult(success: false);

  @override
  Future<void> uninstall(String extensionId) async {}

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
  }) => const <ExtensionRecord>[];

  @override
  List<ExtensionRecord> getPinnedExtensions(String profileId) =>
      const <ExtensionRecord>[];

  @override
  List<ExtensionRecord> getFullAccessExtensions(String profileId) =>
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
  }) async => null;

  @override
  Future<void> syncNative(String profileId) async {}

  @override
  String? resolveExtensionAssetUrl(String extensionId, String relativePath) =>
      null;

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

Future<void> _openSaveAndShareViaTap(WidgetTester tester) async {
  await tester.tap(find.byKey(AppKeys.browserMenuButton));
  await tester.pumpAndSettle();
  expect(find.byKey(AppKeys.browserMenuPopup), findsOneWidget);
  await tester.tap(find.byKey(AppKeys.saveAndShareMenuItem));
  await tester.pumpAndSettle();
  expect(find.byKey(AppKeys.saveAndShareSubmenu), findsOneWidget);
}

void main() {
  testWidgets(
    'BrowserMenu exposes all items, opens Save and share via tap and hover, and routes Print/Cut/Copy/Paste',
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
            initialUrl: 'https://example.org/docs',
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open 3-dots menu and verify all required AppKeys exist.
      await tester.tap(find.byKey(AppKeys.browserMenuButton));
      await tester.pumpAndSettle();

      expect(find.byKey(AppKeys.browserMenuPopup), findsOneWidget);
      expect(find.byKey(AppKeys.menuNewTab), findsOneWidget);
      expect(find.byKey(AppKeys.menuNewIncognitoTab), findsOneWidget);
      expect(find.byKey(AppKeys.menuHistory), findsOneWidget);
      expect(find.byKey(AppKeys.menuDownloads), findsOneWidget);
      expect(find.byKey(AppKeys.menuBookmarks), findsOneWidget);
      expect(find.byKey(AppKeys.menuBookmarksBarToggle), findsOneWidget);
      expect(find.byKey(AppKeys.menuExtensions), findsOneWidget);
      expect(find.byKey(AppKeys.saveAndShareMenuItem), findsOneWidget);
      expect(find.byKey(AppKeys.menuFind), findsOneWidget);
      expect(find.byKey(AppKeys.menuPrint), findsOneWidget);
      expect(find.byKey(AppKeys.menuDesktopSiteToggle), findsOneWidget);
      expect(find.byKey(AppKeys.menuCut), findsOneWidget);
      expect(find.byKey(AppKeys.menuCopy), findsOneWidget);
      expect(find.byKey(AppKeys.menuPaste), findsOneWidget);
      expect(find.byKey(AppKeys.menuSettings), findsOneWidget);

      // Hover over Save and share submenu item -> opens submenu.
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(
        tester.getCenter(find.byKey(AppKeys.saveAndShareMenuItem)),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(AppKeys.saveAndShareSubmenu), findsOneWidget);
      expect(find.byKey(AppKeys.savePageAsMenuItem), findsOneWidget);
      expect(find.byKey(AppKeys.installPageAsAppMenuItem), findsOneWidget);
      expect(find.byKey(AppKeys.createShortcutMenuItem), findsOneWidget);
      expect(find.byKey(AppKeys.copyLinkMenuItem), findsOneWidget);
      expect(find.byKey(AppKeys.sendToDevicesMenuItem), findsOneWidget);
      expect(find.byKey(AppKeys.createQrCodeMenuItem), findsOneWidget);

      // Copy link & Send to your devices.
      await tester.tap(find.byKey(AppKeys.copyLinkMenuItem));
      await tester.pumpAndSettle();
      expect(platformPort.copied, contains('https://example.org/docs'));

      await _openSaveAndShareViaTap(tester);
      await tester.tap(find.byKey(AppKeys.sendToDevicesMenuItem));
      await tester.pumpAndSettle();
      expect(platformPort.shared.length, 1);
      expect(platformPort.shared.first.url, 'https://example.org/docs');

      // Print, Cut, Copy, Paste dispatch to controller.
      final ctrl = wvFactory.byTabId[tabManager.activeTabId!]!;
      await tester.tap(find.byKey(AppKeys.browserMenuButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(AppKeys.menuPrint));
      await tester.pumpAndSettle();
      expect(ctrl.printJobs.length, 1);

      await tester.tap(find.byKey(AppKeys.browserMenuButton));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(AppKeys.menuCut));
      await tester.tap(find.byKey(AppKeys.menuCut));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(AppKeys.browserMenuButton));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(AppKeys.menuCopy));
      await tester.tap(find.byKey(AppKeys.menuCopy));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(AppKeys.browserMenuButton));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(AppKeys.menuPaste));
      await tester.tap(find.byKey(AppKeys.menuPaste));
      await tester.pumpAndSettle();

      expect(ctrl.editCommands, <WebViewEditCommand>[
        WebViewEditCommand.cut,
        WebViewEditCommand.copy,
        WebViewEditCommand.paste,
      ]);

      // Send to devices disabled on internal rb:// pages.
      tabManager.navigateFromOmnibox(tabManager.activeTabId!, RbRoutes.newTab);
      await tester.pumpAndSettle();
      await _openSaveAndShareViaTap(tester);
      final shareBtn = tester.widget<MenuItemButton>(
        find.byKey(AppKeys.sendToDevicesMenuItem),
      );
      expect(shareBtn.onPressed, isNull);
    },
  );

  testWidgets(
    'Extensions submenu: Manage extensions opens one tab and reuses it; Visit Chrome Web Store opens a tab',
    (tester) async {
      final store = InMemoryPersistenceStore();
      final dlPort = _FakeDownloadPort();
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
            webViewFactory: _FakeWebViewFactory(),
            downloadPort: dlPort,
            platformPort: _FakePlatformPort(),
            extensionService: extService,
            persistenceStore: store,
            profileRepository: repo,
            tabManager: tabManager,
            initialUrl: 'https://example.org/docs',
          ),
        ),
      );
      await tester.pumpAndSettle();
      final pageTabId = tabManager.activeTabId!;
      List<String> urls() => tabManager
          .tabsFor(repo.activeProfileId)
          .map((t) => t.url)
          .toList();

      Future<void> choose(Key item) async {
        await tester.tap(find.byKey(AppKeys.browserMenuButton));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(AppKeys.menuExtensions));
        await tester.pumpAndSettle();
        expect(find.text('Manage extensions'), findsOneWidget);
        expect(find.text('Visit Chrome Web Store'), findsOneWidget);
        await tester.tap(find.byKey(item));
        await tester.pumpAndSettle();
      }

      await choose(AppKeys.menuManageExtensions);
      expect(urls(), <String>['https://example.org/docs', RbRoutes.extensions]);
      expect(tabManager.activeTab!.url, RbRoutes.extensions);
      // The page tab was not navigated away.
      expect(
        tabManager.tabsFor(repo.activeProfileId).first.id,
        pageTabId,
      );

      tabManager.selectTab(pageTabId);
      await tester.pumpAndSettle();
      await choose(AppKeys.menuManageExtensions);
      expect(urls(), hasLength(2));
      expect(tabManager.activeTab!.url, RbRoutes.extensions);

      await choose(AppKeys.menuVisitWebStore);
      expect(urls(), hasLength(3));
      expect(tabManager.activeTab!.url, BrowserMenu.webStoreUrl);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Save page as supports .mht and .html exports, askBeforeDownloading, and null failure recovery',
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
            initialUrl: 'https://example.org/article',
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. MHT export
      await _openSaveAndShareViaTap(tester);
      await tester.tap(find.byKey(AppKeys.savePageAsMenuItem));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(AppKeys.savePageMhtOption));
      await tester.pumpAndSettle();
      expect(dlPort.savedLocalFiles.length, 1);
      expect(dlPort.savedLocalFiles.first.mimeType, 'multipart/related');
      expect(repo.activeDownloads.length, 1);

      // 2. HTML export with askBeforeDownloading ON
      await repo.patchSettings(askBeforeDownloading: true);
      await _openSaveAndShareViaTap(tester);
      await tester.tap(find.byKey(AppKeys.savePageAsMenuItem));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(AppKeys.savePageHtmlOption));
      await tester.pumpAndSettle();
      expect(dlPort.pickSaveCount, 1);
      expect(dlPort.savedBytes.length, 1);
      expect(dlPort.savedBytes.first.mimeType, 'text/html');
      expect(repo.activeDownloads.length, 2);

      // 3. Failure when saveWebArchive returns null leaves downloads unchanged.
      final ctrl = wvFactory.byTabId[tabManager.activeTabId!]!;
      ctrl.saveArchiveResult = null;
      await _openSaveAndShareViaTap(tester);
      await tester.tap(find.byKey(AppKeys.savePageAsMenuItem));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(AppKeys.savePageMhtOption));
      await tester.pumpAndSettle();
      expect(repo.activeDownloads.length, 2);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Install page as app, Create shortcut (validation + openAsWindow), and Create QR Code modal (copy/download/edge cases)',
    (tester) async {
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(390, 844);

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
            initialUrl: 'https://app.example.org/workspace',
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Create shortcut: blank name blocked, unchecked openAsWindow works, checked registers PWA.
      await _openSaveAndShareViaTap(tester);
      await tester.tap(find.byKey(AppKeys.createShortcutMenuItem));
      await tester.pumpAndSettle();
      expect(find.byKey(AppKeys.createShortcutDialog), findsOneWidget);

      await tester.enterText(find.byKey(AppKeys.shortcutNameField), '   ');
      await tester.tap(find.byKey(AppKeys.shortcutConfirmButton));
      await tester.pumpAndSettle();
      expect(find.text('Enter a shortcut name'), findsOneWidget);
      expect(platformPort.pinnedShortcuts, isEmpty);

      await tester.enterText(find.byKey(AppKeys.shortcutNameField), 'My Docs');
      await tester.tap(find.byKey(AppKeys.shortcutConfirmButton));
      await tester.pumpAndSettle();
      expect(platformPort.pinnedShortcuts.length, 1);
      expect(platformPort.pinnedShortcuts.first.openAsWindow, isFalse);

      // With Open as window checked + pinShortcut returning false gracefully.
      platformPort.pinResult = false;
      await _openSaveAndShareViaTap(tester);
      await tester.tap(find.byKey(AppKeys.createShortcutMenuItem));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(AppKeys.shortcutOpenAsWindowCheckbox));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(AppKeys.shortcutConfirmButton));
      await tester.pumpAndSettle();
      expect(platformPort.pinnedShortcuts.length, 2);
      expect(platformPort.pinnedShortcuts.last.openAsWindow, isTrue);
      expect(repo.activePwaApps.length, 1);
      expect(tester.takeException(), isNull);

      // 2. Install page as app.
      platformPort.pinResult = true;
      await _openSaveAndShareViaTap(tester);
      await tester.tap(find.byKey(AppKeys.installPageAsAppMenuItem));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Install'));
      await tester.pumpAndSettle();
      expect(platformPort.launchedPwas.length, 1);
      expect(repo.activePwaApps.length, 1); // deduplicated by startUrl

      // 3. Create QR Code modal: copy the picture + download PNG (verify PNG
      // signature). The picture is drawn off the test's fake clock.
      await _openSaveAndShareViaTap(tester);
      await tester.tap(find.byKey(AppKeys.createQrCodeMenuItem));
      await tester.pumpAndSettle();
      expect(find.byKey(AppKeys.qrCodeModal), findsOneWidget);

      await tester.tap(find.byKey(AppKeys.qrCodeCopyButton));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      await tester.pumpAndSettle();
      expect(platformPort.copiedImages, <String>['qrcode_app.example.org.png']);
      expect(find.text('Copied'), findsOneWidget);

      await tester.tap(find.byKey(AppKeys.qrCodeDownloadButton));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      await tester.pumpAndSettle();
      expect(dlPort.savedBytes.length, 1);
      final png = dlPort.savedBytes.first.bytes;
      expect(
        png.sublist(0, 8),
        <int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A],
      );
      expect(dlPort.savedBytes.first.fileName, 'qrcode_app.example.org.png');
      expect(
        find.text('Downloaded qrcode_app.example.org.png'),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();

      // 4. Oversized >3.5KB URL in QR Code modal degrades gracefully without crash.
      final oversizedUrl = 'https://example.org/?q=${'a' * 4000}';
      tabManager.navigateFromOmnibox(tabManager.activeTabId!, oversizedUrl);
      await tester.pumpAndSettle();
      await _openSaveAndShareViaTap(tester);
      await tester.tap(find.byKey(AppKeys.createQrCodeMenuItem));
      await tester.pumpAndSettle();
      expect(find.byKey(AppKeys.qrCodeModal), findsOneWidget);
      expect(
        find.textContaining('the text is longer than 2000 characters'),
        findsWidgets,
      );
      final copy = tester.widget<OutlinedButton>(
        find.byKey(AppKeys.qrCodeCopyButton),
      );
      expect(copy.onPressed, isNull);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Save page as catches async exceptions from WebView and SAF calls and displays error SnackBar without crashing',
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
            initialUrl: 'https://example.org/save-error',
          ),
        ),
      );
      await tester.pumpAndSettle();

      final ctrl = wvFactory.byTabId[tabManager.activeTabId!]!;

      // 1. HTML export where saveBytesToSaf throws StateError -> clean error SnackBar.
      dlPort.saveBytesError = StateError('Simulated SAF saveBytes failure');
      await _openSaveAndShareViaTap(tester);
      await tester.tap(find.byKey(AppKeys.savePageAsMenuItem));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(AppKeys.savePageHtmlOption));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Failed to export HTML'), findsOneWidget);
      expect(repo.activeDownloads, isEmpty);

      // 2. MHT export where saveWebArchive throws PlatformException -> clean error SnackBar.
      dlPort.saveBytesError = null;
      ctrl.saveArchiveError = PlatformException(code: 'archive_failed');
      await _openSaveAndShareViaTap(tester);
      await tester.tap(find.byKey(AppKeys.savePageAsMenuItem));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(AppKeys.savePageMhtOption));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Failed to save web archive'), findsOneWidget);
      expect(repo.activeDownloads, isEmpty);

      // 3. MHT export where saveLocalFileToSaf throws StateError -> clean error SnackBar.
      ctrl.saveArchiveError = null;
      dlPort.saveLocalFileError = StateError('Simulated SAF local file failure');
      await _openSaveAndShareViaTap(tester);
      await tester.tap(find.byKey(AppKeys.savePageAsMenuItem));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(AppKeys.savePageMhtOption));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Failed to save web archive'), findsOneWidget);
      expect(repo.activeDownloads, isEmpty);
    },
  );
}
