import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rogue_browser/main.dart';
import 'package:rogue_browser/src/contracts/app_keys.dart';
import 'package:rogue_browser/src/contracts/platform_port.dart';

import 'channel_mocks.dart';
import 'fake_ports.dart';
import 'viewport_presets.dart';

/// [HttpOverrides] allowing real OS socket connections to loopback hosts
/// (`127.0.0.1`, `localhost`, `::1`) inside `flutter_test` while delegating all
/// non-loopback requests to [fallback] (e.g. Flutter's `_TestHttpOverrides`).
class LoopbackHttpOverrides extends HttpOverrides {
  LoopbackHttpOverrides({this.fallback});

  final HttpOverrides? fallback;

  static bool isLoopbackHost(String host) {
    final normalized = host.toLowerCase();
    return normalized == '127.0.0.1' ||
        normalized == 'localhost' ||
        normalized == '::1' ||
        normalized == '[::1]';
  }

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final realClient = super.createHttpClient(context);
    final fallbackClient = fallback?.createHttpClient(context);
    if (fallbackClient == null) {
      return realClient;
    }
    return _LoopbackRoutingHttpClient(
      realClient: realClient,
      fallbackClient: fallbackClient,
    );
  }

  @override
  String findProxyFromEnvironment(Uri url, Map<String, String>? environment) {
    if (isLoopbackHost(url.host)) {
      return 'DIRECT';
    }
    return fallback?.findProxyFromEnvironment(url, environment) ??
        super.findProxyFromEnvironment(url, environment);
  }
}

class _LoopbackRoutingHttpClient implements HttpClient {
  _LoopbackRoutingHttpClient({
    required this._realClient,
    required this._fallbackClient,
  });

  final HttpClient _realClient;
  final HttpClient _fallbackClient;

  HttpClient _clientForHost(String host) =>
      LoopbackHttpOverrides.isLoopbackHost(host)
      ? _realClient
      : _fallbackClient;

  @override
  bool get autoUncompress => _realClient.autoUncompress;

  @override
  set autoUncompress(bool value) {
    _realClient.autoUncompress = value;
    _fallbackClient.autoUncompress = value;
  }

  @override
  Duration? get connectionTimeout => _realClient.connectionTimeout;

  @override
  set connectionTimeout(Duration? value) {
    _realClient.connectionTimeout = value;
    _fallbackClient.connectionTimeout = value;
  }

  @override
  Duration get idleTimeout => _realClient.idleTimeout;

  @override
  set idleTimeout(Duration value) {
    _realClient.idleTimeout = value;
    _fallbackClient.idleTimeout = value;
  }

  @override
  int? get maxConnectionsPerHost => _realClient.maxConnectionsPerHost;

  @override
  set maxConnectionsPerHost(int? value) {
    _realClient.maxConnectionsPerHost = value;
    _fallbackClient.maxConnectionsPerHost = value;
  }

  @override
  String? get userAgent => _realClient.userAgent;

  @override
  set userAgent(String? value) {
    _realClient.userAgent = value;
    _fallbackClient.userAgent = value;
  }

  @override
  set authenticate(
    Future<bool> Function(Uri url, String scheme, String? realm)? f,
  ) {
    _realClient.authenticate = f;
    _fallbackClient.authenticate = f;
  }

  @override
  set authenticateProxy(
    Future<bool> Function(String host, int port, String scheme, String? realm)?
    f,
  ) {
    _realClient.authenticateProxy = f;
    _fallbackClient.authenticateProxy = f;
  }

  @override
  set badCertificateCallback(
    bool Function(X509Certificate cert, String host, int port)? callback,
  ) {
    _realClient.badCertificateCallback = callback;
    _fallbackClient.badCertificateCallback = callback;
  }

  @override
  set connectionFactory(
    Future<ConnectionTask<Socket>> Function(
      Uri url,
      String? proxyHost,
      int? proxyPort,
    )?
    f,
  ) {
    _realClient.connectionFactory = f;
    _fallbackClient.connectionFactory = f;
  }

  @override
  set findProxy(String Function(Uri url)? f) {
    _realClient.findProxy = f;
    _fallbackClient.findProxy = f;
  }

  @override
  set keyLog(Function(String line)? callback) {
    _realClient.keyLog = callback;
    _fallbackClient.keyLog = callback;
  }

  @override
  void addCredentials(
    Uri url,
    String realm,
    HttpClientCredentials credentials,
  ) {
    _clientForHost(url.host).addCredentials(url, realm, credentials);
  }

  @override
  void addProxyCredentials(
    String host,
    int port,
    String realm,
    HttpClientCredentials credentials,
  ) {
    _realClient.addProxyCredentials(host, port, realm, credentials);
    _fallbackClient.addProxyCredentials(host, port, realm, credentials);
  }

  @override
  void close({bool force = false}) {
    _realClient.close(force: force);
    _fallbackClient.close(force: force);
  }

  @override
  Future<HttpClientRequest> delete(String host, int port, String path) =>
      _clientForHost(host).delete(host, port, path);

  @override
  Future<HttpClientRequest> deleteUrl(Uri url) =>
      _clientForHost(url.host).deleteUrl(url);

  @override
  Future<HttpClientRequest> get(String host, int port, String path) =>
      _clientForHost(host).get(host, port, path);

  @override
  Future<HttpClientRequest> getUrl(Uri url) =>
      _clientForHost(url.host).getUrl(url);

  @override
  Future<HttpClientRequest> head(String host, int port, String path) =>
      _clientForHost(host).head(host, port, path);

  @override
  Future<HttpClientRequest> headUrl(Uri url) =>
      _clientForHost(url.host).headUrl(url);

  @override
  Future<HttpClientRequest> open(
    String method,
    String host,
    int port,
    String path,
  ) => _clientForHost(host).open(method, host, port, path);

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) =>
      _clientForHost(url.host).openUrl(method, url);

  @override
  Future<HttpClientRequest> patch(String host, int port, String path) =>
      _clientForHost(host).patch(host, port, path);

  @override
  Future<HttpClientRequest> patchUrl(Uri url) =>
      _clientForHost(url.host).patchUrl(url);

  @override
  Future<HttpClientRequest> post(String host, int port, String path) =>
      _clientForHost(host).post(host, port, path);

  @override
  Future<HttpClientRequest> postUrl(Uri url) =>
      _clientForHost(url.host).postUrl(url);

  @override
  Future<HttpClientRequest> put(String host, int port, String path) =>
      _clientForHost(host).put(host, port, path);

  @override
  Future<HttpClientRequest> putUrl(Uri url) =>
      _clientForHost(url.host).putUrl(url);
}

/// Shared opaque-box E2E test rig wiring dual-layer port fakes and channel mocks
/// into [RogueBrowserApp] and [RoguePwaApp].
class E2ETestRig {
  E2ETestRig._({
    required this.tempDir,
    required this.directories,
    required this.persistenceStore,
    required this.webViewFactory,
    required this.downloadPort,
    required this.platformPort,
    required this.extensionService,
    required this.channelMocks,
    required this._installedLoopbackOverrides,
    required this._previousHttpOverrides,
  });

  final Directory tempDir;
  final AppDirectories directories;
  final FakePersistenceStore persistenceStore;
  final FakeWebViewFactory webViewFactory;
  final FakeDownloadPlatformPort downloadPort;
  final FakePlatformIntegrationPort platformPort;
  final FakeExtensionServicePort? extensionService;
  final ChannelMocks channelMocks;
  final bool _installedLoopbackOverrides;
  final HttpOverrides? _previousHttpOverrides;

  bool _disposed = false;

  /// Runs [action] in a zone whose [HttpOverrides] permits real loopback
  /// requests while preserving the current [HttpOverrides] for other hosts.
  static Future<T> runWithLoopbackHttp<T>(Future<T> Function() action) {
    final current = HttpOverrides.current;
    if (current is LoopbackHttpOverrides) {
      return action();
    }
    final overrides = LoopbackHttpOverrides(fallback: current);
    return HttpOverrides.runZoned(
      action,
      createHttpClient: overrides.createHttpClient,
      findProxyFromEnvironment: overrides.findProxyFromEnvironment,
    );
  }

  static Future<E2ETestRig> create({
    bool useFakeExtensionService = true,
    bool installChannelMocks = true,
    bool allowLoopbackHttp = true,
    InitialLaunchParams initialLaunchParams = const InitialLaunchParams(),
    Directory? scratchRoot,
  }) async {
    TestWidgetsFlutterBinding.ensureInitialized();

    var installedLoopbackOverrides = false;
    HttpOverrides? previousHttpOverrides;
    final currentOverrides = HttpOverrides.current;
    if (allowLoopbackHttp && currentOverrides is! LoopbackHttpOverrides) {
      previousHttpOverrides = currentOverrides;
      HttpOverrides.global = LoopbackHttpOverrides(
        fallback: previousHttpOverrides,
      );
      installedLoopbackOverrides = true;
    }

    final baseDir = scratchRoot ?? Directory.systemTemp;
    if (!baseDir.existsSync()) {
      baseDir.createSync(recursive: true);
    }
    final tempDir = baseDir.createTempSync('rogue_browser_e2e_');
    final filesDir = Directory('${tempDir.path}/files')..createSync();
    final cacheDir = Directory('${tempDir.path}/cache')..createSync();
    final extensionsDir = Directory('${tempDir.path}/extensions')..createSync();

    final directories = AppDirectories(
      filesDir: filesDir.path,
      cacheDir: cacheDir.path,
      extensionsDir: extensionsDir.path,
    );

    final persistenceStore = FakePersistenceStore();
    final webViewFactory = FakeWebViewFactory();
    final downloadPort = FakeDownloadPlatformPort();
    final platformPort = FakePlatformIntegrationPort(
      directories: directories,
      initialLaunchParams: initialLaunchParams,
    );
    final extensionService = useFakeExtensionService
        ? FakeExtensionServicePort(extensionsRootPath: extensionsDir.path)
        : null;
    final channelMocks = ChannelMocks(
      directories: directories,
      initialLaunchParams: initialLaunchParams,
    );
    if (installChannelMocks) {
      channelMocks.install();
    }

    final rig = E2ETestRig._(
      tempDir: tempDir,
      directories: directories,
      persistenceStore: persistenceStore,
      webViewFactory: webViewFactory,
      downloadPort: downloadPort,
      platformPort: platformPort,
      extensionService: extensionService,
      channelMocks: channelMocks,
      installedLoopbackOverrides: installedLoopbackOverrides,
      previousHttpOverrides: previousHttpOverrides,
    );

    try {
      addTearDown(rig.dispose);
    } catch (_) {
      // Outside an active test zone; caller manages rig.dispose().
    }

    return rig;
  }

  FakeWebViewController? get activeWebView => webViewFactory.latestController;

  Future<void> pumpBrowserApp(
    WidgetTester tester, {
    Size? viewportSize,
    bool settle = true,
  }) async {
    if (viewportSize != null) {
      await applyViewportSize(tester, viewportSize);
    }
    await tester.pumpWidget(
      RogueBrowserApp(
        webViewFactory: webViewFactory,
        downloadPort: downloadPort,
        platformPort: platformPort,
        extensionService: extensionService,
        persistenceStore: persistenceStore,
      ),
    );
    if (settle) {
      await _pumpUntilShellReady(tester, AppKeys.omniboxField);
      await tester.pumpAndSettle();
    } else {
      await tester.pump();
    }
  }

  /// App startup may perform real async disk I/O (e.g. hydrating installed
  /// extensions), which cannot complete inside `pumpAndSettle` alone.
  Future<void> _pumpUntilShellReady(WidgetTester tester, Key readyKey) async {
    await tester.pump();
    await pumpUntilReal(
      tester,
      () => find.byKey(readyKey).evaluate().isNotEmpty,
      description: 'app shell initialized ($readyKey)',
    );
  }

  Future<void> pumpPwaApp(
    WidgetTester tester, {
    String appId = 'pwa_1',
    String initialUrl = 'https://app.sarah-rogue.me/home',
    String title = 'Example App',
    String profileId = 'default',
    Size? viewportSize = ViewportPresets.pwaDefault,
    bool settle = true,
  }) async {
    if (viewportSize != null) {
      await applyViewportSize(tester, viewportSize);
    }
    await tester.pumpWidget(
      RoguePwaApp(
        appId: appId,
        initialUrl: initialUrl,
        title: title,
        profileId: profileId,
        webViewFactory: webViewFactory,
        downloadPort: downloadPort,
        platformPort: platformPort,
        extensionService: extensionService,
        persistenceStore: persistenceStore,
      ),
    );
    if (settle) {
      await _pumpUntilShellReady(tester, AppKeys.pwaTitleBar);
      await tester.pumpAndSettle();
    } else {
      await tester.pump();
    }
  }

  Future<void> setViewportSize(
    WidgetTester tester,
    Size size, {
    double devicePixelRatio = 1.0,
  }) async {
    await applyViewportSize(tester, size, devicePixelRatio: devicePixelRatio);
    await tester.pumpAndSettle();
  }

  /// The extension entry for [extensionId] in the most recent
  /// `syncProfileExtensions` payload for [profileId], or null if absent.
  ///
  /// Content-script/CSS injection is performed natively (Kotlin
  /// `ExtensionScriptBridge`) from this payload, so on host tests the payload
  /// is the observable injection contract.
  Map<String, dynamic>? syncedExtension(String profileId, String extensionId) {
    final payload = channelMocks.lastSyncedPayloadsByProfile[profileId];
    if (payload is! Map) return null;
    final exts = payload['extensions'];
    if (exts is! List) return null;
    for (final e in exts) {
      if (e is Map && e['id'] == extensionId) {
        return Map<String, dynamic>.from(e);
      }
    }
    return null;
  }

  /// Content scripts synced to native for [extensionId] in [profileId].
  List<Map<String, dynamic>> syncedContentScripts(
    String profileId,
    String extensionId,
  ) {
    final ext = syncedExtension(profileId, extensionId);
    final raw = ext?['contentScripts'];
    if (raw is! List) return const <Map<String, dynamic>>[];
    return raw
        .whereType<Map<Object?, Object?>>()
        .map(Map<String, dynamic>.from)
        .toList(growable: false);
  }

  /// Concatenated on-disk source of every CSS/JS file native would inject
  /// for [extensionId], in synced `runAt` order
  /// (`document_start` → `document_end` → `document_idle`), CSS before JS.
  /// Throws if a referenced file is missing from the unpacked install dir.
  String syncedInjectionSource(String profileId, String extensionId) {
    final ext = syncedExtension(profileId, extensionId);
    if (ext == null) {
      throw StateError('Extension $extensionId not synced for $profileId');
    }
    final installPath = ext['installPath'] as String;
    const order = <String>['document_start', 'document_end', 'document_idle'];
    final scripts = [...syncedContentScripts(profileId, extensionId)]
      ..sort(
        (a, b) => order
            .indexOf(a['runAt'] as String)
            .compareTo(order.indexOf(b['runAt'] as String)),
      );
    final buffer = StringBuffer();
    for (final script in scripts) {
      for (final key in const <String>['cssFiles', 'jsFiles']) {
        for (final rel in (script[key] as List).cast<String>()) {
          buffer.writeln(File('$installPath/$rel').readAsStringSync());
        }
      }
    }
    return buffer.toString();
  }

  /// Opens chrome://extensions with Developer mode on, so cards show each
  /// extension's version and ID (as Chrome does only in Developer mode).
  Future<void> openExtensionsPage(WidgetTester tester) async {
    await enterOmniboxText(tester, RbRoutes.extensions);
    final devMode = find.byKey(const Key('rb_ext_developer_mode'));
    if (devMode.evaluate().isNotEmpty &&
        !tester.widget<Switch>(devMode).value) {
      await tester.tap(devMode);
      await tester.pumpAndSettle();
    }
  }

  /// The enable switch on [extensionId]'s card.
  Finder extensionEnableSwitch(String extensionId) =>
      find.byKey(Key('rb_ext_enabled_$extensionId'));

  /// Sets [extensionId]'s site access on its details page, choosing the
  /// option labelled [label] ("On click", "On specific sites", "On all
  /// sites").
  Future<void> setExtensionSiteAccess(
    WidgetTester tester,
    String extensionId,
    String label,
  ) async {
    await enterOmniboxText(tester, '${RbRoutes.extensions}?id=$extensionId');
    final dropdown = find.byKey(const Key('rb_ext_site_access'));
    expect(dropdown, findsOneWidget);
    await Scrollable.ensureVisible(tester.element(dropdown), alignment: 0.5);
    await tester.pumpAndSettle();
    await tester.tap(dropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text(label).last);
    await tester.pumpAndSettle();
  }

  /// Opens the toolbar Extensions menu, pins [extensionName] via its row's
  /// pin button, then closes the menu (it stays open after pinning, as in
  /// Chrome) so the toolbar is interactable again.
  Future<void> pinExtensionViaMenu(
    WidgetTester tester,
    String extensionName,
  ) async {
    await tester.tap(find.byKey(AppKeys.extensionsMenuButton));
    await tester.pumpAndSettle();
    expect(find.byKey(AppKeys.extensionsMenuPopover), findsOneWidget);
    final row = find
        .ancestor(of: find.text(extensionName), matching: find.byType(ListTile))
        .first;
    // New extensions are pinned by default ("Pin new extensions to
    // toolbar"), in which case there is nothing to do.
    final pin = find.descendant(
      of: row,
      matching: find.byTooltip('Pin to toolbar'),
    );
    if (pin.evaluate().isNotEmpty) {
      await tester.tap(pin);
      await tester.pumpAndSettle();
    }
    await dismissModal(tester);
  }

  /// Dismisses the top-most modal route by tapping its barrier.
  Future<void> dismissModal(WidgetTester tester) async {
    await tester.tapAt(const Offset(2, 2));
    await tester.pumpAndSettle();
  }

  /// Waits until [condition] is true while letting real I/O (e.g. loopback
  /// HTTP started by app code inside the fake-async zone) make progress.
  ///
  /// Real socket callbacks re-enter the zone that started them, so work
  /// begun during `pump` only advances if real event-loop turns
  /// (`runAsync`) are interleaved with fake-zone microtask flushes (`pump`).
  /// Throws a [TimeoutException] if [condition] is not met within [timeout].
  Future<void> pumpUntilReal(
    WidgetTester tester,
    bool Function() condition, {
    Duration timeout = const Duration(seconds: 5),
    Duration step = const Duration(milliseconds: 20),
    String? description,
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (!condition()) {
      if (DateTime.now().isAfter(deadline)) {
        throw TimeoutException(
          'pumpUntilReal: ${description ?? 'condition'} not met',
          timeout,
        );
      }
      await tester.runAsync(() => Future<void>.delayed(step));
      await tester.pump();
    }
  }

  Future<void> enterOmniboxText(
    WidgetTester tester,
    String text, {
    bool submit = true,
  }) async {
    final omnibox = find.byKey(AppKeys.omniboxField);
    expect(omnibox, findsOneWidget);
    await tester.tap(omnibox);
    await tester.pump();
    await tester.enterText(omnibox, text);
    await tester.pump();
    if (submit) {
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
    }
  }

  void expectNoOverflow(WidgetTester tester) {
    final dynamic exception = tester.takeException();
    expect(
      exception,
      isNull,
      reason: 'Unexpected Flutter exception / RenderFlex overflow: $exception',
    );
  }

  Future<void> runWithOverflowCheck(
    WidgetTester tester,
    Future<void> Function() action,
  ) async {
    final recordedErrors = <FlutterErrorDetails>[];
    final previousOnError = FlutterError.onError;
    FlutterError.onError = (details) {
      recordedErrors.add(details);
    };
    try {
      await action();
    } finally {
      FlutterError.onError = previousOnError;
    }

    final overflowErrors = recordedErrors.where(
      (e) => e.exceptionAsString().toLowerCase().contains('overflowed'),
    );
    expect(
      overflowErrors,
      isEmpty,
      reason: overflowErrors.map((e) => e.exceptionAsString()).join('\n'),
    );
    expect(
      recordedErrors,
      isEmpty,
      reason: recordedErrors.map((e) => e.exceptionAsString()).join('\n'),
    );
    expectNoOverflow(tester);
  }

  Directory get repoRoot {
    var dir = Directory.current;
    for (var i = 0; i < 6; i++) {
      if (File('${dir.path}/pubspec.yaml').existsSync()) {
        return dir;
      }
      final parent = dir.parent;
      if (parent.path == dir.path) break;
      dir = parent;
    }
    return Directory.current;
  }

  File fixtureFile(String relativePath) {
    final normalized = relativePath.startsWith('/')
        ? relativePath.substring(1)
        : relativePath;
    return File('${repoRoot.path}/test/fixtures/e2e/$normalized');
  }

  Uint8List loadFixtureBytes(String relativePath) =>
      fixtureFile(relativePath).readAsBytesSync();

  String loadFixtureString(String relativePath) =>
      fixtureFile(relativePath).readAsStringSync();

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    if (_installedLoopbackOverrides) {
      HttpOverrides.global = _previousHttpOverrides;
    }
    channelMocks.uninstall();
    await webViewFactory.disposeAll();
    await downloadPort.dispose();
    await extensionService?.dispose();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  }
}

/// Finds the [Switch] for a keyed setting, whether the key is on the
/// [Switch] itself or on a wrapping row such as [SwitchListTile].
Finder switchIn(Finder keyed) =>
    find.descendant(of: keyed, matching: find.byType(Switch), matchRoot: true);

/// Finds the [Checkbox] for a keyed control, whether the key is on the
/// [Checkbox] itself or on a wrapping row such as [CheckboxListTile].
Finder checkboxIn(Finder keyed) => find.descendant(
  of: keyed,
  matching: find.byType(Checkbox),
  matchRoot: true,
);
