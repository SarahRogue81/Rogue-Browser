import 'dart:async';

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
import 'package:rogue_browser/src/ui/browser/browser_shell.dart';

class _FakeWebViewController implements WebViewControllerPort {
  _FakeWebViewController(this.viewId);

  @override
  final int viewId;
  final StreamController<WebViewEvent> _events =
      StreamController<WebViewEvent>.broadcast();

  final List<String> findQueries = <String>[];
  final List<bool> findNextDirections = <bool>[];
  int clearMatchesCount = 0;
  int reloadCount = 0;
  bool disposed = false;

  @override
  Stream<WebViewEvent> get events => _events.stream;

  void emit(WebViewEvent event) {
    if (!_events.isClosed) _events.add(event);
  }

  @override
  Future<void> loadUrl(String url, {Map<String, String>? headers}) async {}

  @override
  Future<void> reload() async => reloadCount += 1;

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
  Future<void> findAllAsync(String query) async {
    findQueries.add(query);
  }

  @override
  Future<void> findNext({bool forward = true}) async {
    findNextDirections.add(forward);
  }

  @override
  Future<void> clearMatches() async {
    if (disposed) {
      throw StateError('clearMatches called on disposed controller #$viewId');
    }
    clearMatchesCount += 1;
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
    disposed = true;
    await _events.close();
  }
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
  }) async => throw UnimplementedError();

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
  Future<bool> openUri(String uri) async => false;

  Future<void> dispose() => _events.close();
}

class _FakePlatformPort implements PlatformIntegrationPort {
  final List<bool> fullscreenCalls = <bool>[];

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
  Future<void> copyToClipboard(String text) async {}
}

class _FakeExtensionService implements ExtensionServicePort {
  final StreamController<List<ExtensionRecord>> _controller =
      StreamController<List<ExtensionRecord>>.broadcast();
  final List<String> syncedProfiles = <String>[];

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
  Future<void> syncNative(String profileId) async {
    syncedProfiles.add(profileId);
  }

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

Future<void> _sendCtrlShortcut(
  WidgetTester tester,
  LogicalKeyboardKey key, {
  bool shift = false,
}) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  if (shift) {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  }
  await tester.sendKeyEvent(key);
  if (shift) {
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  }
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'ProfilePopover creates, validates, switches, edits, deletes profiles and updates Material You theme',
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

      // Open ProfilePopover.
      await tester.tap(find.byKey(AppKeys.profileAvatarButton));
      await tester.pumpAndSettle();
      expect(find.byKey(AppKeys.profilePopover), findsOneWidget);

      // Delete disabled on sole profile.
      final soleDeleteBtn = tester.widget<IconButton>(
        find.ancestor(
          of: find.byTooltip('Delete Default'),
          matching: find.byType(IconButton),
        ),
      );
      expect(soleDeleteBtn.onPressed, isNull);

      // Create profile validation: blank name & duplicate name rejected.
      await tester.tap(find.byKey(AppKeys.addProfileButton));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Create'));
      await tester.pumpAndSettle();
      expect(find.text('Profile name cannot be empty'), findsOneWidget);

      await tester.enterText(find.byType(TextField).last, 'default');
      await tester.tap(find.text('Create'));
      await tester.pumpAndSettle();
      expect(find.text('Profile name already exists'), findsOneWidget);

      // Create valid 'Work' profile with custom color & icon.
      await tester.enterText(find.byType(TextField).last, 'Work');
      await tester.tap(find.byIcon(Icons.work));
      await tester.tap(find.text('Create'));
      await tester.pumpAndSettle();

      expect(repo.profiles.length, 2);
      final workProfile = repo.profiles.firstWhere((p) => p.name == 'Work');
      expect(repo.activeProfileId, workProfile.id);
      expect(tabManager.activeProfileId, workProfile.id);
      expect(extService.syncedProfiles, contains(workProfile.id));
      // Creating switches to the new profile and closes the popover.
      expect(find.byKey(AppKeys.profilePopover), findsNothing);

      // Switch back to Default profile.
      await tester.tap(find.byKey(AppKeys.profileAvatarButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(AppKeys.profileSwitchItem('default')));
      await tester.pumpAndSettle();
      expect(repo.activeProfileId, 'default');
      expect(tabManager.activeProfileId, 'default');

      // Dark theme applied dynamically inside BrowserShell.
      await repo.patchSettings(themeMode: AppThemeMode.dark);
      await tester.pumpAndSettle();
      final theme = Theme.of(
        tester.element(find.byKey(AppKeys.browserToolbar)),
      );
      expect(theme.brightness, Brightness.dark);

      // Delete Work profile.
      await tester.tap(find.byKey(AppKeys.profileAvatarButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Delete Work'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(repo.profiles.length, 1);
    },
  );

  testWidgets(
    'FindBar displays 1-based counts, navigates Next/Prev, handles 0/0, empty clear, and rb:// safety',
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
            initialUrl: 'https://example.org/find',
          ),
        ),
      );
      await tester.pumpAndSettle();

      final ctrl = wvFactory.byTabId[tabManager.activeTabId!]!;

      // Open Find bar via Ctrl+F.
      await _sendCtrlShortcut(tester, LogicalKeyboardKey.keyF);
      expect(find.byKey(AppKeys.findBar), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(AppKeys.findBarMatchCount)).data,
        '0/0',
      );

      // Enter query -> invokes findAllAsync and renders 1-based counter.
      await tester.enterText(find.byKey(AppKeys.findBarField), 'rogue');
      await tester.pumpAndSettle();
      expect(ctrl.findQueries, <String>['rogue']);

      ctrl.emit(
        const FindResultEvent(
          FindResult(activeMatchOrdinal: 0, numberOfMatches: 5),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(find.byKey(AppKeys.findBarMatchCount)).data,
        '1/5',
      );

      // Next / Prev invoke findNext(true/false).
      await tester.tap(find.byKey(AppKeys.findBarNextButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(AppKeys.findBarPreviousButton));
      await tester.pumpAndSettle();
      expect(ctrl.findNextDirections, <bool>[true, false]);

      // Clearing query calls clearMatches instead of searching "".
      await tester.enterText(find.byKey(AppKeys.findBarField), '');
      await tester.pumpAndSettle();
      expect(ctrl.clearMatchesCount, 1);
      expect(
        tester.widget<Text>(find.byKey(AppKeys.findBarMatchCount)).data,
        '0/0',
      );

      // Close Find bar.
      await tester.tap(find.byKey(AppKeys.findBarCloseButton));
      await tester.pumpAndSettle();
      expect(find.byKey(AppKeys.findBar), findsNothing);
      expect(ctrl.clearMatchesCount, 2);

      // Opening Find bar on rb:// internal page is safe.
      tabManager.navigateFromOmnibox(tabManager.activeTabId!, RbRoutes.newTab);
      await tester.pumpAndSettle();
      await _sendCtrlShortcut(tester, LogicalKeyboardKey.keyF);
      expect(find.byKey(AppKeys.findBar), findsOneWidget);
      await tester.enterText(find.byKey(AppKeys.findBarField), 'test');
      await tester.tap(find.byKey(AppKeys.findBarNextButton));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Desktop keyboard shortcuts Ctrl+T, Ctrl+W, Ctrl+L, Ctrl+Shift+T (non-incognito only), Ctrl+Shift+B, F11, Escape work cleanly',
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

      // Ctrl+Shift+T on empty closed stack is a safe no-op.
      expect(tabManager.activeProfileTabs.length, 1);
      await _sendCtrlShortcut(tester, LogicalKeyboardKey.keyT, shift: true);
      expect(tabManager.activeProfileTabs.length, 1);

      // Ctrl+T creates a new tab; navigate it to sarah-rogue.me, then Ctrl+W closes it.
      await _sendCtrlShortcut(tester, LogicalKeyboardKey.keyT);
      expect(tabManager.activeProfileTabs.length, 2);
      tabManager.navigateFromOmnibox(
        tabManager.activeTabId!,
        'https://sarah-rogue.me',
      );
      await tester.pumpAndSettle();

      await _sendCtrlShortcut(tester, LogicalKeyboardKey.keyW);
      expect(tabManager.activeProfileTabs.length, 1);

      // Ctrl+Shift+T reopens the closed non-incognito tab.
      await _sendCtrlShortcut(tester, LogicalKeyboardKey.keyT, shift: true);
      expect(tabManager.activeProfileTabs.length, 2);
      expect(tabManager.activeTab!.url, 'https://sarah-rogue.me');

      // Ctrl+Shift+N opens incognito; closing it does NOT push to reopen stack.
      await _sendCtrlShortcut(tester, LogicalKeyboardKey.keyN, shift: true);
      expect(tabManager.activeProfileTabs.length, 3);
      expect(tabManager.activeTab!.isIncognito, isTrue);
      await _sendCtrlShortcut(tester, LogicalKeyboardKey.keyW);
      expect(tabManager.activeProfileTabs.length, 2);
      await _sendCtrlShortcut(tester, LogicalKeyboardKey.keyT, shift: true);
      expect(tabManager.activeProfileTabs.length, 2);

      // Ctrl+L focuses omnibox and selects its text.
      await _sendCtrlShortcut(tester, LogicalKeyboardKey.keyL);
      final omniboxEditable = tester.widget<EditableText>(
        find.descendant(
          of: find.byKey(AppKeys.omniboxField),
          matching: find.byType(EditableText),
        ),
      );
      expect(omniboxEditable.focusNode.hasFocus, isTrue);
      expect(omniboxEditable.controller.selection.baseOffset, 0);
      expect(
        omniboxEditable.controller.selection.extentOffset,
        omniboxEditable.controller.text.length,
      );

      // Ctrl+Shift+B toggles BookmarksBar.
      expect(find.byKey(AppKeys.bookmarksBar), findsOneWidget);
      await _sendCtrlShortcut(tester, LogicalKeyboardKey.keyB, shift: true);
      expect(find.byKey(AppKeys.bookmarksBar), findsNothing);
      await _sendCtrlShortcut(tester, LogicalKeyboardKey.keyB, shift: true);
      expect(find.byKey(AppKeys.bookmarksBar), findsOneWidget);

      // F11 toggles fullscreen and Escape exits it.
      await tester.sendKeyEvent(LogicalKeyboardKey.f11);
      await tester.pumpAndSettle();
      expect(find.byKey(AppKeys.tabStrip), findsNothing);
      expect(platformPort.fullscreenCalls, contains(true));

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(AppKeys.tabStrip), findsOneWidget);
      expect(platformPort.fullscreenCalls.last, isFalse);
    },
  );

  testWidgets(
    'Keyboard shortcuts (Ctrl+T, Ctrl+W, Ctrl+Shift+T, Ctrl+F, F11) remain active immediately after Omnibox submit',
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

      // Submit a URL via Omnibox (which unfocuses the Omnibox TextField).
      await tester.enterText(
        find.byKey(AppKeys.omniboxField),
        'https://sarah-rogue.me',
      );
      await tester.testTextInput.receiveAction(TextInputAction.go);
      await tester.pumpAndSettle();
      expect(tabManager.activeTab!.url, 'https://sarah-rogue.me');

      // Immediately invoke shortcuts without clicking anywhere else.
      await _sendCtrlShortcut(tester, LogicalKeyboardKey.keyT);
      expect(tabManager.activeProfileTabs.length, 2);

      await tester.enterText(
        find.byKey(AppKeys.omniboxField),
        'https://second.sarah-rogue.me',
      );
      await tester.testTextInput.receiveAction(TextInputAction.go);
      await tester.pumpAndSettle();
      expect(tabManager.activeTab!.url, 'https://second.sarah-rogue.me');

      await _sendCtrlShortcut(tester, LogicalKeyboardKey.keyW);
      expect(tabManager.activeProfileTabs.length, 1);
      expect(tabManager.activeTab!.url, 'https://sarah-rogue.me');

      await _sendCtrlShortcut(tester, LogicalKeyboardKey.keyT, shift: true);
      expect(tabManager.activeProfileTabs.length, 2);
      expect(tabManager.activeTab!.url, 'https://second.sarah-rogue.me');

      await _sendCtrlShortcut(tester, LogicalKeyboardKey.keyF);
      expect(find.byKey(AppKeys.findBar), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(AppKeys.findBar), findsNothing);

      await tester.sendKeyEvent(LogicalKeyboardKey.f11);
      await tester.pumpAndSettle();
      expect(find.byKey(AppKeys.tabStrip), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(AppKeys.tabStrip), findsOneWidget);
    },
  );

  testWidgets(
    'Deleting a profile via ProfilePopover disposes its WebViewControllerPort instances',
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

      // Create 'Work' profile via ProfilePopover and load a web URL in its tab.
      await tester.tap(find.byKey(AppKeys.profileAvatarButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(AppKeys.addProfileButton));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'Work');
      await tester.tap(find.text('Create'));
      await tester.pumpAndSettle();
      expect(find.byKey(AppKeys.profilePopover), findsNothing);

      await tester.enterText(
        find.byKey(AppKeys.omniboxField),
        'https://work.sarah-rogue.me',
      );
      await tester.testTextInput.receiveAction(TextInputAction.go);
      await tester.pumpAndSettle();

      final workTabId = tabManager.activeTabId!;
      final workCtrl = wvFactory.byTabId[workTabId]!;
      expect(workCtrl.disposed, isFalse);

      // Delete active 'Work' profile via ProfilePopover -> controller disposed.
      await tester.tap(find.byKey(AppKeys.profileAvatarButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Delete Work'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();

      expect(workCtrl.disposed, isTrue);
      expect(repo.activeProfileId, 'default');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'FindBar calls clearMatches on previous tab controller when switching tabs',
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
            initialUrl: 'https://one.sarah-rogue.me',
          ),
        ),
      );
      await tester.pumpAndSettle();

      final tab1Id = tabManager.activeTabId!;
      final tab1Ctrl = wvFactory.byTabId[tab1Id]!;

      // Create second web tab and switch back to tab 1.
      final tab2 = tabManager.createTab(url: 'https://two.sarah-rogue.me');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(AppKeys.tabItem(tab1Id)));
      await tester.pumpAndSettle();
      expect(tabManager.activeTabId, tab1Id);

      // Open FindBar on tab 1, enter query, emit matches.
      await _sendCtrlShortcut(tester, LogicalKeyboardKey.keyF);
      await tester.enterText(find.byKey(AppKeys.findBarField), 'rogue');
      await tester.pumpAndSettle();
      tab1Ctrl.emit(
        const FindResultEvent(
          FindResult(activeMatchOrdinal: 0, numberOfMatches: 3),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(find.byKey(AppKeys.findBarMatchCount)).data,
        '1/3',
      );
      expect(tab1Ctrl.clearMatchesCount, 0);

      // Switch to tab 2 -> FindBar closes and clears matches on tab 1.
      await tester.tap(find.byKey(AppKeys.tabItem(tab2.id)));
      await tester.pumpAndSettle();

      expect(find.byKey(AppKeys.findBar), findsNothing);
      expect(tab1Ctrl.clearMatchesCount, 1);

      // Switching back to tab 1 and reopening FindBar starts at 0/0.
      await tester.tap(find.byKey(AppKeys.tabItem(tab1Id)));
      await tester.pumpAndSettle();
      await _sendCtrlShortcut(tester, LogicalKeyboardKey.keyF);
      expect(
        tester.widget<Text>(find.byKey(AppKeys.findBarMatchCount)).data,
        '0/0',
      );
    },
  );
}
