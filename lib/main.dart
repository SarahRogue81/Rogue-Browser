import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'src/contracts/app_keys.dart';
import 'src/contracts/download_port.dart';
import 'src/contracts/extension_port.dart';
import 'src/contracts/models.dart';
import 'src/contracts/platform_port.dart';
import 'src/contracts/webview_port.dart';
import 'src/extensions/extension_service.dart';
import 'src/extensions/mv3_manifest.dart';
import 'src/native/method_channel_downloads.dart';
import 'src/native/method_channel_platform.dart';
import 'src/native/method_channel_webview.dart';
import 'src/routing/internal_url_router.dart';
import 'src/state/persistence_store.dart';
import 'src/state/profile_repository.dart';
import 'src/state/tab_manager.dart';
import 'src/ui/browser/browser_shell.dart';
import 'src/ui/pwa/pwa_shell.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const RogueBrowserApp());
}

@pragma('vm:entry-point')
void pwaMain(List<String> args) {
  WidgetsFlutterBinding.ensureInitialized();
  final appId = args.isNotEmpty && args[0].trim().isNotEmpty
      ? args[0].trim()
      : 'default_pwa';
  final initialUrl = args.length > 1 && args[1].trim().isNotEmpty
      ? args[1].trim()
      : 'about:blank';
  final title = args.length > 2 && args[2].trim().isNotEmpty
      ? args[2].trim()
      : 'Rogue App';
  final profileId = args.length > 3 && args[3].trim().isNotEmpty
      ? args[3].trim()
      : 'default';
  runApp(
    RoguePwaApp(
      appId: appId,
      initialUrl: initialUrl,
      title: title,
      profileId: profileId,
    ),
  );
}

class RogueBrowserApp extends StatefulWidget {
  const RogueBrowserApp({
    super.key,
    this.webViewFactory,
    this.downloadPort,
    this.platformPort,
    this.extensionService,
    this.persistenceStore,
  });

  final WebViewFactory? webViewFactory;
  final DownloadPlatformPort? downloadPort;
  final PlatformIntegrationPort? platformPort;
  final ExtensionServicePort? extensionService;
  final PersistenceStore? persistenceStore;

  @override
  State<RogueBrowserApp> createState() => _RogueBrowserAppState();
}

class _RogueBrowserAppState extends State<RogueBrowserApp> {
  static const MethodChannel _platformChannel =
      MethodChannel(kPlatformMethodChannel);

  late final PlatformIntegrationPort _platformPort;
  late final DownloadPlatformPort _downloadPort;
  bool _ownsDownloadPort = false;
  late final WebViewFactory _rawWebViewFactory;
  late final WebViewFactory _trackingWebViewFactory;

  final Map<String, WebViewControllerPort> _trackedControllersByTabId =
      <String, WebViewControllerPort>{};

  PersistenceStore? _persistenceStore;
  ProfileRepository? _profileRepo;
  TabManager? _tabManager;
  ExtensionServicePort? _extensionService;
  bool _ownsExtensionService = false;
  String? _initialUrl;

  bool _initialized = false;
  bool _disposed = false;
  bool _registeredPlatformCallHandler = false;

  /// Links handed to Rogue while it was still starting (see
  /// [_applyWarmLaunchParams]); they open once it has.
  final List<InitialLaunchParams> _pendingWarmLaunches =
      <InitialLaunchParams>[];

  @override
  void initState() {
    super.initState();
    _platformPort = widget.platformPort ?? MethodChannelPlatformIntegration();
    _ownsDownloadPort = widget.downloadPort == null;
    _downloadPort = widget.downloadPort ??
        ResilientDownloadPlatformPort(MethodChannelDownloadPlatform());
    _rawWebViewFactory =
        widget.webViewFactory ?? const MethodChannelWebViewFactory();
    _trackingWebViewFactory = _TrackingWebViewFactory(
      _rawWebViewFactory,
      onCreated: (tabId, controller) {
        if (!_disposed) {
          _trackedControllersByTabId[tabId] = controller;
        }
      },
    );
    if (widget.platformPort == null) {
      _platformChannel.setMethodCallHandler(_handleIncomingPlatformCall);
      _registeredPlatformCallHandler = true;
    }
    unawaited(_initialize());
  }

  /// Completes once [profileId] has tabs: those the browser opens on
  /// startup.
  static Future<void> _startupTabsOpened(
    TabManager tabManager,
    String profileId,
  ) {
    if (tabManager.tabsFor(profileId).isNotEmpty) return Future<void>.value();
    final opened = Completer<void>();
    void check() {
      if (tabManager.tabsFor(profileId).isEmpty) return;
      tabManager.removeListener(check);
      opened.complete();
    }

    tabManager.addListener(check);
    return opened.future;
  }

  Future<dynamic> _handleIncomingPlatformCall(MethodCall call) async {
    if (_disposed || !mounted) return null;
    if (call.method == 'onNewLaunchParams' && call.arguments is Map) {
      final params = InitialLaunchParams.fromJson(
        Map<String, dynamic>.from(call.arguments as Map),
      );
      await _applyWarmLaunchParams(params);
    }
    return null;
  }

  Future<void> _applyWarmLaunchParams(InitialLaunchParams params) async {
    final repo = _profileRepo;
    final tabManager = _tabManager;
    if (_disposed) return;
    // A window Android brings back with its saved state starts Rogue again
    // and then hands it the link (a file from Files' "Open with", say)
    // before Rogue has loaded: keep it until Rogue has.
    if (!_initialized || repo == null || tabManager == null) {
      _pendingWarmLaunches.add(params);
      return;
    }
    final requestedProfileId = params.profileId?.trim();
    if (requestedProfileId != null &&
        requestedProfileId.isNotEmpty &&
        repo.profileById(requestedProfileId) != null &&
        repo.activeProfileId != requestedProfileId) {
      await repo.switchProfile(requestedProfileId);
      if (_disposed || !mounted) return;
    }

    final rawUrl = params.initialUrl?.trim();
    if (rawUrl != null && rawUrl.isNotEmpty) {
      final resolvedUrl = _normalizeInitialUrl(rawUrl);
      final targetProfileId = repo.activeProfileId;
      // The browser opens its startup tabs (a restored session) as it
      // starts; the link opens after them, as the tab shown.
      await _startupTabsOpened(tabManager, targetProfileId);
      if (_disposed || !mounted) return;
      tabManager.createTab(
        url: resolvedUrl,
        activate: true,
        profileId: targetProfileId,
      );
    }
  }

  Future<void> _initialize() async {
    final launchParams = await _safeGetInitialLaunchParams(_platformPort);
    if (!mounted || _disposed) {
      _cleanupOwnedResources();
      return;
    }

    final store = await _resolvePersistenceStore(
      widget.persistenceStore,
      _platformPort,
    );
    if (!mounted || _disposed) {
      _cleanupOwnedResources();
      return;
    }

    final repo = ProfileRepository(
      persistenceStore: store,
      downloadPort: _downloadPort,
    );
    await repo.initialize();
    if (!mounted || _disposed) {
      repo.dispose();
      _cleanupOwnedResources();
      return;
    }

    final requestedProfileId = launchParams.profileId?.trim();
    if (requestedProfileId != null &&
        requestedProfileId.isNotEmpty &&
        repo.profileById(requestedProfileId) != null &&
        repo.activeProfileId != requestedProfileId) {
      await repo.switchProfile(requestedProfileId);
      if (!mounted || _disposed) {
        repo.dispose();
        _cleanupOwnedResources();
        return;
      }
    }

    final tabManager = TabManager(
      initialProfileId: repo.activeProfileId,
      onPageCommitted: (tab) {
        if (_disposed) return;
        unawaited(
          repo
              .recordVisit(
                url: tab.url,
                title: tab.title,
                isIncognito: tab.isIncognito,
                profileId: tab.profileId,
              )
              .catchError((Object _) => null),
        );
      },
    );
    tabManager.addListener(_pruneClosedTrackedControllers);

    final ownsExt = widget.extensionService == null;
    final extService = widget.extensionService ??
        ExtensionService(
          persistenceStore: store,
          platformPort: _platformPort,
          tabDelegate: TabManagerExtensionDelegate(
            tabManager: tabManager,
            controllerLookup: (tabId) => _trackedControllersByTabId[tabId],
            searchEngineUrlLookup: () =>
                repo.activeSettings.defaultSearchEngineUrl,
          ),
        );

    try {
      await extService.initialize();
      if (!mounted || _disposed) {
        if (ownsExt && extService is ExtensionService) {
          unawaited(extService.dispose().catchError((Object _) {}));
        }
        tabManager.removeListener(_pruneClosedTrackedControllers);
        tabManager.dispose();
        repo.dispose();
        _cleanupOwnedResources();
        return;
      }
      await extService.syncNative(repo.activeProfileId);
    } catch (_) {
      // Host tests without extension method channel mocks continue safely.
    }

    if (!mounted || _disposed) {
      if (ownsExt && extService is ExtensionService) {
        unawaited(extService.dispose().catchError((Object _) {}));
      }
      tabManager.removeListener(_pruneClosedTrackedControllers);
      tabManager.dispose();
      repo.dispose();
      _cleanupOwnedResources();
      return;
    }

    repo.addListener(_onProfileRepoChanged);

    final normalizedInitialUrl = launchParams.initialUrl?.trim();
    setState(() {
      _persistenceStore = store;
      _profileRepo = repo;
      _tabManager = tabManager;
      _extensionService = extService;
      _ownsExtensionService = ownsExt;
      _initialUrl = (normalizedInitialUrl != null &&
              normalizedInitialUrl.isNotEmpty)
          ? _normalizeInitialUrl(normalizedInitialUrl)
          : null;
      _initialized = true;
    });
    final pending = List<InitialLaunchParams>.of(_pendingWarmLaunches);
    _pendingWarmLaunches.clear();
    // Android hands the link over and also makes it the intent Rogue
    // starts with, so the start may already have opened it: once is enough.
    final startedWith = launchParams.initialUrl?.trim();
    final again = pending.indexWhere(
      (params) =>
          startedWith != null &&
          startedWith.isNotEmpty &&
          params.initialUrl?.trim() == startedWith,
    );
    if (again >= 0) pending.removeAt(again);
    for (final params in pending) {
      await _applyWarmLaunchParams(params);
    }
  }

  void _pruneClosedTrackedControllers() {
    final tabManager = _tabManager;
    if (tabManager == null || _disposed) return;
    _trackedControllersByTabId.removeWhere(
      (tabId, _) => tabManager.tabById(tabId) == null,
    );
  }

  void _onProfileRepoChanged() {
    if (mounted && !_disposed) {
      setState(() {});
    }
  }

  void _cleanupOwnedResources() {
    final tabManager = _tabManager;
    _tabManager = null;
    if (tabManager != null) {
      tabManager.removeListener(_pruneClosedTrackedControllers);
      tabManager.dispose();
    }

    final repo = _profileRepo;
    _profileRepo = null;
    if (repo != null) {
      repo.removeListener(_onProfileRepoChanged);
      repo.dispose();
    }

    final extService = _extensionService;
    final ownsExt = _ownsExtensionService;
    _extensionService = null;
    _ownsExtensionService = false;
    if (ownsExt && extService is ExtensionService) {
      unawaited(extService.dispose().catchError((Object _) {}));
    }

    final ownsDownload = _ownsDownloadPort;
    _ownsDownloadPort = false;
    if (ownsDownload) {
      final dl = _downloadPort;
      if (dl is ResilientDownloadPlatformPort) {
        unawaited(dl.dispose().catchError((Object _) {}));
      } else if (dl is MethodChannelDownloadPlatform) {
        unawaited(dl.dispose().catchError((Object _) {}));
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    if (_registeredPlatformCallHandler) {
      _platformChannel.setMethodCallHandler(null);
      _registeredPlatformCallHandler = false;
    }
    _trackedControllersByTabId.clear();
    _cleanupOwnedResources();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final repo = _profileRepo;
    final tabManager = _tabManager;
    final extService = _extensionService;

    if (!_initialized ||
        repo == null ||
        tabManager == null ||
        extService == null) {
      return MaterialApp(
        builder: withoutTitleBarPadding,
        title: 'Rogue Browser',
        debugShowCheckedModeBanner: false,
        theme: _defaultMaterialYouTheme(Brightness.light),
        darkTheme: _defaultMaterialYouTheme(Brightness.dark),
        themeMode: ThemeMode.system,
        home: const Scaffold(
          key: AppKeys.browserShell,
          body: Center(child: CircularProgressIndicator()),
        ),
      );
    }

    return MaterialApp(
      builder: withoutTitleBarPadding,
      title: 'Rogue Browser',
      debugShowCheckedModeBanner: false,
      theme: repo.buildThemeData(Brightness.light),
      darkTheme: repo.buildThemeData(Brightness.dark),
      themeMode: repo.themeMode,
      home: BrowserShell(
        webViewFactory: _trackingWebViewFactory,
        downloadPort: _downloadPort,
        platformPort: _platformPort,
        extensionService: extService,
        persistenceStore: _persistenceStore,
        profileRepository: repo,
        tabManager: tabManager,
        initialUrl: _initialUrl,
      ),
    );
  }
}

class RoguePwaApp extends StatefulWidget {
  const RoguePwaApp({
    super.key,
    required this.appId,
    required this.initialUrl,
    required this.title,
    required this.profileId,
    this.webViewFactory,
    this.downloadPort,
    this.platformPort,
    this.extensionService,
    this.persistenceStore,
  });

  final String appId;
  final String initialUrl;
  final String title;
  final String profileId;
  final WebViewFactory? webViewFactory;
  final DownloadPlatformPort? downloadPort;
  final PlatformIntegrationPort? platformPort;
  final ExtensionServicePort? extensionService;
  final PersistenceStore? persistenceStore;

  @override
  State<RoguePwaApp> createState() => _RoguePwaAppState();
}

class _RoguePwaAppState extends State<RoguePwaApp> {
  late final PlatformIntegrationPort _platformPort;
  late final DownloadPlatformPort _downloadPort;
  bool _ownsDownloadPort = false;
  late final WebViewFactory _rawWebViewFactory;
  late final WebViewFactory _trackingWebViewFactory;

  WebViewControllerPort? _pwaController;
  StreamSubscription<WebViewEvent>? _pwaEventSub;

  PersistenceStore? _persistenceStore;
  ProfileRepository? _profileRepo;
  ExtensionServicePort? _extensionService;
  bool _ownsExtensionService = false;

  late String _effectiveAppId;
  late String _effectiveInitialUrl;
  late String _effectiveTitle;
  late String _effectiveProfileId;
  late String _currentUrl;
  late String _currentTitle;

  bool _initialized = false;
  bool _disposed = false;

  @override
  void initState() {
    super.initState();
    _effectiveAppId = widget.appId;
    _effectiveInitialUrl = widget.initialUrl;
    _effectiveTitle = widget.title;
    _effectiveProfileId = widget.profileId;
    _currentUrl = widget.initialUrl;
    _currentTitle = widget.title;

    _platformPort = widget.platformPort ?? MethodChannelPlatformIntegration();
    _ownsDownloadPort = widget.downloadPort == null;
    _downloadPort = widget.downloadPort ??
        ResilientDownloadPlatformPort(MethodChannelDownloadPlatform());
    _rawWebViewFactory =
        widget.webViewFactory ?? const MethodChannelWebViewFactory();
    _trackingWebViewFactory = _TrackingWebViewFactory(
      _rawWebViewFactory,
      onCreated: (_, controller) => _attachPwaController(controller),
    );
    unawaited(_initialize());
  }

  void _attachPwaController(WebViewControllerPort controller) {
    if (_disposed) return;
    if (identical(_pwaController, controller)) return;
    unawaited(_pwaEventSub?.cancel().catchError((Object _) {}));
    _pwaController = controller;
    _pwaEventSub = controller.events.listen(
      (event) {
        if (_disposed) return;
        switch (event) {
          case PageStartedEvent():
            _currentUrl = event.url;
          case PageFinishedEvent():
            _currentUrl = event.url;
            if (event.title != null && event.title!.trim().isNotEmpty) {
              _currentTitle = event.title!.trim();
            }
          case TitleChangedEvent():
            if (event.title.trim().isNotEmpty) {
              _currentTitle = event.title.trim();
            }
          default:
            break;
        }
      },
      onError: (Object _) {},
    );
  }

  Future<void> _initialize() async {
    final launchParams = await _safeGetInitialLaunchParams(_platformPort);
    if (!mounted || _disposed) {
      _cleanupOwnedResources();
      return;
    }

    var effectiveAppId = widget.appId;
    var effectiveInitialUrl = widget.initialUrl;
    var effectiveTitle = widget.title;
    var effectiveProfileId = widget.profileId;

    if (launchParams.isPwa) {
      if (effectiveAppId == 'default_pwa' &&
          launchParams.pwaAppId != null &&
          launchParams.pwaAppId!.trim().isNotEmpty) {
        effectiveAppId = launchParams.pwaAppId!.trim();
      }
      if (effectiveInitialUrl == 'about:blank' &&
          launchParams.initialUrl != null &&
          launchParams.initialUrl!.trim().isNotEmpty) {
        effectiveInitialUrl = launchParams.initialUrl!.trim();
      }
      if (effectiveTitle == 'Rogue App' &&
          launchParams.pwaTitle != null &&
          launchParams.pwaTitle!.trim().isNotEmpty) {
        effectiveTitle = launchParams.pwaTitle!.trim();
      }
      if (effectiveProfileId == 'default' &&
          launchParams.profileId != null &&
          launchParams.profileId!.trim().isNotEmpty) {
        effectiveProfileId = launchParams.profileId!.trim();
      }
    }

    final store = await _resolvePersistenceStore(
      widget.persistenceStore,
      _platformPort,
    );
    if (!mounted || _disposed) {
      _cleanupOwnedResources();
      return;
    }

    final repo = ProfileRepository(
      persistenceStore: store,
      downloadPort: _downloadPort,
    );
    await repo.initialize();
    if (!mounted || _disposed) {
      repo.dispose();
      _cleanupOwnedResources();
      return;
    }

    final ownsExt = widget.extensionService == null;
    final extService = widget.extensionService ??
        ExtensionService(
          persistenceStore: store,
          platformPort: _platformPort,
          tabDelegate: _PwaExtensionTabDelegate(
            profileId: effectiveProfileId,
            platformPort: _platformPort,
            controllerLookup: () => _pwaController,
            currentUrlLookup: () => _currentUrl,
            currentTitleLookup: () => _currentTitle,
          ),
          // Workers run in the browser's engine only.
          hostBackgrounds: false,
        );

    try {
      await extService.initialize();
      if (!mounted || _disposed) {
        if (ownsExt && extService is ExtensionService) {
          unawaited(extService.dispose().catchError((Object _) {}));
        }
        repo.dispose();
        _cleanupOwnedResources();
        return;
      }
      await extService.syncNative(effectiveProfileId);
    } catch (_) {
      // Host tests without extension method channel mocks continue safely.
    }

    if (!mounted || _disposed) {
      if (ownsExt && extService is ExtensionService) {
        unawaited(extService.dispose().catchError((Object _) {}));
      }
      repo.dispose();
      _cleanupOwnedResources();
      return;
    }

    repo.addListener(_onProfileRepoChanged);

    setState(() {
      _effectiveAppId = effectiveAppId;
      _effectiveInitialUrl = effectiveInitialUrl;
      _effectiveTitle = effectiveTitle;
      _effectiveProfileId = effectiveProfileId;
      _currentUrl = effectiveInitialUrl;
      _currentTitle = effectiveTitle;
      _persistenceStore = store;
      _profileRepo = repo;
      _extensionService = extService;
      _ownsExtensionService = ownsExt;
      _initialized = true;
    });
  }

  void _onProfileRepoChanged() {
    if (mounted && !_disposed) {
      setState(() {});
    }
  }

  void _cleanupOwnedResources() {
    unawaited(_pwaEventSub?.cancel().catchError((Object _) {}));
    _pwaEventSub = null;
    _pwaController = null;

    final repo = _profileRepo;
    _profileRepo = null;
    if (repo != null) {
      repo.removeListener(_onProfileRepoChanged);
      repo.dispose();
    }

    final extService = _extensionService;
    final ownsExt = _ownsExtensionService;
    _extensionService = null;
    _ownsExtensionService = false;
    if (ownsExt && extService is ExtensionService) {
      unawaited(extService.dispose().catchError((Object _) {}));
    }

    final ownsDownload = _ownsDownloadPort;
    _ownsDownloadPort = false;
    if (ownsDownload) {
      final dl = _downloadPort;
      if (dl is ResilientDownloadPlatformPort) {
        unawaited(dl.dispose().catchError((Object _) {}));
      } else if (dl is MethodChannelDownloadPlatform) {
        unawaited(dl.dispose().catchError((Object _) {}));
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _cleanupOwnedResources();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final repo = _profileRepo;
    final extService = _extensionService;

    if (!_initialized || repo == null || extService == null) {
      return MaterialApp(
        builder: withoutTitleBarPadding,
        title: _effectiveTitle,
        debugShowCheckedModeBanner: false,
        theme: _defaultMaterialYouTheme(Brightness.light),
        darkTheme: _defaultMaterialYouTheme(Brightness.dark),
        themeMode: ThemeMode.system,
        home: Scaffold(
          key: AppKeys.pwaShell,
          appBar: AppBar(
            key: AppKeys.pwaTitleBar,
            title: Text(_effectiveTitle),
          ),
          body: const Center(child: CircularProgressIndicator()),
        ),
      );
    }

    final app = repo.findPwaAppById(
      _effectiveAppId,
      profileId: _effectiveProfileId,
    );
    final profile =
        repo.profileById(_effectiveProfileId) ?? repo.activeProfile;
    final seedColor = app?.themeColorValue != null
        ? Color(app!.themeColorValue!)
        : Color(profile.avatarColorValue);
    final themeMode = switch (profile.settings.themeMode) {
      AppThemeMode.system => ThemeMode.system,
      AppThemeMode.light => ThemeMode.light,
      AppThemeMode.dark => ThemeMode.dark,
    };

    return MaterialApp(
      builder: withoutTitleBarPadding,
      title: _effectiveTitle,
      debugShowCheckedModeBanner: false,
      theme: repo.buildThemeData(Brightness.light, seedColor: seedColor),
      darkTheme: repo.buildThemeData(Brightness.dark, seedColor: seedColor),
      themeMode: themeMode,
      home: PwaShell(
        appId: _effectiveAppId,
        initialUrl: _effectiveInitialUrl,
        title: _effectiveTitle,
        profileId: _effectiveProfileId,
        profileRepository: repo,
        webViewFactory: _trackingWebViewFactory,
        downloadPort: _downloadPort,
        platformPort: _platformPort,
        extensionService: extService,
        persistenceStore: _persistenceStore,
        onUninstalled: () {
          unawaited(SystemNavigator.pop().catchError((Object _) {}));
        },
      ),
    );
  }
}

/// [ExtensionTabDelegate] backed by [TabManager] and live [WebViewControllerPort]s.
class TabManagerExtensionDelegate implements ExtensionTabDelegate {
  TabManagerExtensionDelegate({
    required this.tabManager,
    required this.controllerLookup,
    this.searchEngineUrlLookup,
  });

  final TabManager tabManager;
  final WebViewControllerPort? Function(String tabId) controllerLookup;
  final String Function()? searchEngineUrlLookup;

  final Map<String, int> _tabIdToInt = <String, int>{};
  final Map<int, String> _intToTabId = <int, String>{};
  int _nextId = 1;

  int idForTab(String tabId) {
    final existing = _tabIdToInt[tabId];
    if (existing != null) {
      return existing;
    }
    final assigned = _nextId++;
    _tabIdToInt[tabId] = assigned;
    _intToTabId[assigned] = tabId;
    return assigned;
  }

  Map<String, dynamic> _serializeTab(
    BrowserTab tab,
    String? activeTabId,
    int index,
  ) {
    return <String, dynamic>{
      'id': idForTab(tab.id),
      'index': index,
      'windowId': 1,
      'profileId': tab.profileId,
      'url': tab.url,
      'title': tab.title,
      'active': tab.id == activeTabId,
      'pinned': tab.isPinned,
      'incognito': tab.isIncognito,
      'status': tab.isLoading ? 'loading' : 'complete',
    };
  }

  String? _activeTabIdFor(String profileId) {
    if (tabManager.activeProfileId == profileId) {
      return tabManager.activeTabId;
    }
    final tabs = tabManager.tabsFor(profileId);
    return tabs.isNotEmpty ? tabs.first.id : null;
  }

  @override
  Future<List<Map<String, dynamic>>> queryTabs(
    String profileId,
    Map<String, dynamic> queryInfo,
  ) async {
    final wantCurrentWindow = queryInfo['currentWindow'] as bool?;
    if (wantCurrentWindow == false) {
      return const <Map<String, dynamic>>[];
    }

    final tabs = tabManager.tabsFor(profileId);
    final activeId = _activeTabIdFor(profileId);
    final wantActive = queryInfo['active'] as bool?;
    final wantPinned = queryInfo['pinned'] as bool?;
    final wantIncognito = queryInfo['incognito'] as bool?;
    final wantStatus = queryInfo['status'] as String?;
    final wantIndex = (queryInfo['index'] as num?)?.toInt();
    final urlFilter = queryInfo['url'];

    final results = <Map<String, dynamic>>[];
    for (var i = 0; i < tabs.length; i++) {
      final tab = tabs[i];
      if (wantActive != null && (tab.id == activeId) != wantActive) {
        continue;
      }
      if (wantPinned != null && tab.isPinned != wantPinned) {
        continue;
      }
      if (wantIncognito != null && tab.isIncognito != wantIncognito) {
        continue;
      }
      final status = tab.isLoading ? 'loading' : 'complete';
      if (wantStatus != null && status != wantStatus) {
        continue;
      }
      if (wantIndex != null && i != wantIndex) {
        continue;
      }
      if (!_matchesUrlFilter(tab.url, urlFilter)) {
        continue;
      }
      results.add(_serializeTab(tab, activeId, i));
    }
    return results;
  }

  @override
  Future<Map<String, dynamic>> createTab(
    String profileId,
    Map<String, dynamic> createProperties,
  ) async {
    final rawUrl = (createProperties['url'] as String?)?.trim();
    final normalizedUrl = (rawUrl != null && rawUrl.isNotEmpty)
        ? _normalizeInitialUrl(rawUrl)
        : null;
    final tab = tabManager.createTab(
      url: normalizedUrl,
      isPinned: createProperties['pinned'] as bool? ?? false,
      activate: createProperties['active'] as bool? ?? true,
      profileId: profileId,
    );
    final tabs = tabManager.tabsFor(profileId);
    final index = tabs.indexWhere((t) => t.id == tab.id);
    return _serializeTab(
      tab,
      _activeTabIdFor(profileId),
      index < 0 ? 0 : index,
    );
  }

  @override
  Future<Map<String, dynamic>?> updateTab(
    String profileId,
    int? tabId,
    Map<String, dynamic> updateProperties,
  ) async {
    final tabs = tabManager.tabsFor(profileId);
    BrowserTab? target;
    if (tabId == null) {
      final activeId = _activeTabIdFor(profileId);
      if (activeId != null) {
        for (final t in tabs) {
          if (t.id == activeId) {
            target = t;
            break;
          }
        }
      }
    } else {
      final mappedId = _intToTabId[tabId];
      if (mappedId != null) {
        for (final t in tabs) {
          if (t.id == mappedId) {
            target = t;
            break;
          }
        }
      }
    }
    if (target == null) {
      return null;
    }

    final nextUrl = updateProperties['url'] as String?;
    if (nextUrl != null && nextUrl.trim().isNotEmpty) {
      final res = tabManager.navigateFromOmnibox(
        target.id,
        nextUrl,
        searchEngineUrl:
            searchEngineUrlLookup?.call() ?? kDefaultSearchEngineUrl,
      );
      if (res.type != OmniboxResolutionType.internalUrl) {
        await controllerLookup(target.id)?.loadUrl(res.resolvedUrl);
      }
    }
    if (updateProperties['active'] == true) {
      tabManager.selectTab(target.id);
    }
    if (updateProperties['pinned'] is bool) {
      tabManager.setPinned(target.id, updateProperties['pinned'] as bool);
    }

    final refreshedTabs = tabManager.tabsFor(profileId);
    final refreshedIndex = refreshedTabs.indexWhere((t) => t.id == target!.id);
    final refreshed = refreshedIndex >= 0
        ? refreshedTabs[refreshedIndex]
        : (tabManager.tabById(target.id) ?? target);
    return _serializeTab(
      refreshed,
      _activeTabIdFor(profileId),
      refreshedIndex < 0 ? 0 : refreshedIndex,
    );
  }

  @override
  Future<Map<String, dynamic>?> getCurrentTab(String profileId) async {
    final tabs = tabManager.tabsFor(profileId);
    if (tabs.isEmpty) return null;
    final activeId = _activeTabIdFor(profileId);
    final index = activeId == null
        ? 0
        : tabs.indexWhere((t) => t.id == activeId);
    final safeIndex = index < 0 ? 0 : index;
    return _serializeTab(tabs[safeIndex], activeId, safeIndex);
  }

  @override
  Future<dynamic> sendTabMessage(
    String profileId,
    int tabId,
    dynamic message,
    String extensionId,
  ) async {
    final mappedId = _intToTabId[tabId];
    if (mappedId == null) return null;

    var belongsToProfile = false;
    for (final t in tabManager.tabsFor(profileId)) {
      if (t.id == mappedId) {
        belongsToProfile = true;
        break;
      }
    }
    if (!belongsToProfile) return null;

    final controller = controllerLookup(mappedId);
    if (controller == null) return null;

    return _dispatchRuntimeMessage(controller, extensionId, message);
  }

  @override
  Future<Map<String, dynamic>?> describeTab(
    String profileId,
    String appTabId,
  ) async {
    final tabs = tabManager.tabsFor(profileId);
    final index = tabs.indexWhere((t) => t.id == appTabId);
    if (index < 0) return null;
    return _serializeTab(tabs[index], _activeTabIdFor(profileId), index);
  }

  @override
  WebViewControllerPort? controllerForTab(String profileId, int tabId) {
    final mappedId = _intToTabId[tabId];
    if (mappedId == null ||
        !tabManager.tabsFor(profileId).any((t) => t.id == mappedId)) {
      return null;
    }
    return controllerLookup(mappedId);
  }

  @override
  Future<bool> removeTab(String profileId, int tabId) async {
    final mappedId = _intToTabId[tabId];
    if (mappedId == null ||
        !tabManager.tabsFor(profileId).any((t) => t.id == mappedId)) {
      return false;
    }
    return tabManager.closeTab(mappedId) != null;
  }

  @override
  int? extensionTabIdFor(String appTabId) =>
      _tabIdToInt[appTabId] ??
      (tabManager.tabById(appTabId) == null ? null : idForTab(appTabId));
}

class _PwaExtensionTabDelegate implements ExtensionTabDelegate {
  _PwaExtensionTabDelegate({
    required this.profileId,
    required this.platformPort,
    required this.controllerLookup,
    required this.currentUrlLookup,
    required this.currentTitleLookup,
  });

  final String profileId;
  final PlatformIntegrationPort platformPort;
  final WebViewControllerPort? Function() controllerLookup;
  final String Function() currentUrlLookup;
  final String Function() currentTitleLookup;

  Map<String, dynamic> _serializePwaTab() {
    return <String, dynamic>{
      'id': 1,
      'index': 0,
      'windowId': 1,
      'profileId': profileId,
      'url': currentUrlLookup(),
      'title': currentTitleLookup(),
      'active': true,
      'pinned': false,
      'incognito': false,
      'status': 'complete',
    };
  }

  @override
  Future<List<Map<String, dynamic>>> queryTabs(
    String profileId,
    Map<String, dynamic> queryInfo,
  ) async {
    if (profileId != this.profileId) {
      return const <Map<String, dynamic>>[];
    }
    if (queryInfo['currentWindow'] == false ||
        queryInfo['active'] == false ||
        queryInfo['pinned'] == true ||
        queryInfo['incognito'] == true) {
      return const <Map<String, dynamic>>[];
    }
    final wantStatus = queryInfo['status'] as String?;
    if (wantStatus != null && wantStatus != 'complete') {
      return const <Map<String, dynamic>>[];
    }
    final wantIndex = (queryInfo['index'] as num?)?.toInt();
    if (wantIndex != null && wantIndex != 0) {
      return const <Map<String, dynamic>>[];
    }
    final url = currentUrlLookup();
    if (!_matchesUrlFilter(url, queryInfo['url'])) {
      return const <Map<String, dynamic>>[];
    }
    return <Map<String, dynamic>>[_serializePwaTab()];
  }

  @override
  Future<Map<String, dynamic>> createTab(
    String profileId,
    Map<String, dynamic> createProperties,
  ) async {
    final targetUrl = (createProperties['url'] as String?)?.trim();
    final url = (targetUrl != null && targetUrl.isNotEmpty)
        ? targetUrl
        : RbRoutes.newTab;
    await platformPort.openInMainBrowser(url: url, profileId: profileId);
    return <String, dynamic>{
      'id': 2,
      'index': 0,
      'windowId': 2,
      'profileId': profileId,
      'url': url,
      'title': url,
      'active': false,
      'pinned': false,
      'incognito': false,
      'status': 'loading',
    };
  }

  @override
  Future<Map<String, dynamic>?> updateTab(
    String profileId,
    int? tabId,
    Map<String, dynamic> updateProperties,
  ) async {
    if (profileId != this.profileId) return null;
    if (tabId != null && tabId != 1) return null;
    final nextUrl = updateProperties['url'] as String?;
    if (nextUrl != null && nextUrl.trim().isNotEmpty) {
      await controllerLookup()?.loadUrl(nextUrl.trim());
    }
    return _serializePwaTab();
  }

  @override
  Future<Map<String, dynamic>?> getCurrentTab(String profileId) async {
    if (profileId != this.profileId) return null;
    return _serializePwaTab();
  }

  @override
  Future<dynamic> sendTabMessage(
    String profileId,
    int tabId,
    dynamic message,
    String extensionId,
  ) async {
    if (profileId != this.profileId || tabId != 1) return null;
    final controller = controllerLookup();
    if (controller == null) return null;
    return _dispatchRuntimeMessage(controller, extensionId, message);
  }

  @override
  Future<Map<String, dynamic>?> describeTab(
    String profileId,
    String appTabId,
  ) async =>
      profileId == this.profileId ? _serializePwaTab() : null;

  /// A web app's one tab is the app itself; extensions cannot close it.
  @override
  Future<bool> removeTab(String profileId, int tabId) async => false;

  @override
  WebViewControllerPort? controllerForTab(String profileId, int tabId) =>
      profileId == this.profileId && tabId == 1 ? controllerLookup() : null;

  /// The app window's only tab.
  @override
  int? extensionTabIdFor(String appTabId) => 1;
}

/// Resilient wrapper around [DownloadPlatformPort] so host-Linux widget tests
/// without native channel mocks do not fail with unhandled [MissingPluginException]s.
@visibleForTesting
class ResilientDownloadPlatformPort implements DownloadPlatformPort {
  ResilientDownloadPlatformPort(
    this._inner, {
    this.onDispose,
  });

  final DownloadPlatformPort _inner;
  final Future<void> Function()? onDispose;

  StreamController<DownloadPlatformEvent>? _eventsController;
  StreamSubscription<DownloadPlatformEvent>? _innerEventsSub;
  bool _eventsChannelMissing = false;

  @override
  Stream<DownloadPlatformEvent> get events {
    if (_inner is! MethodChannelDownloadPlatform) {
      return _inner.events.handleError(
        (Object _, StackTrace _) {},
        test: (dynamic error) => error is MissingPluginException,
      );
    }
    if (_eventsController != null) {
      return _eventsController!.stream;
    }
    late final StreamController<DownloadPlatformEvent> controller;
    controller = StreamController<DownloadPlatformEvent>.broadcast(
      onListen: () async {
        if (_eventsChannelMissing || _innerEventsSub != null) {
          return;
        }
        try {
          await _inner.getPersistedTreeUri();
        } on MissingPluginException {
          _eventsChannelMissing = true;
          return;
        } on PlatformException {
          // Plugin is present; continue subscribing to stream.
        }
        if (controller.isClosed) return;
        _innerEventsSub = _inner.events.listen(
          (event) {
            if (!controller.isClosed) {
              controller.add(event);
            }
          },
          onError: (Object error, StackTrace stackTrace) {
            if (error is MissingPluginException) {
              _eventsChannelMissing = true;
              return;
            }
            if (!controller.isClosed) {
              controller.addError(error, stackTrace);
            }
          },
        );
      },
      onCancel: () async {
        final sub = _innerEventsSub;
        _innerEventsSub = null;
        if (sub != null) {
          await sub.cancel();
        }
      },
    );
    _eventsController = controller;
    return controller.stream;
  }

  @override
  Future<SafTreeSelection?> pickDownloadTreeUri() =>
      _inner.pickDownloadTreeUri();

  @override
  Future<SafTreeSelection?> getPersistedTreeUri() async {
    try {
      return await _inner.getPersistedTreeUri();
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  @override
  Future<String?> pickSaveFileUri({
    required String suggestedFileName,
    required String mimeType,
  }) =>
      _inner.pickSaveFileUri(
        suggestedFileName: suggestedFileName,
        mimeType: mimeType,
      );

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
  }) =>
      _inner.startDownload(
        downloadId: downloadId,
        profileId: profileId,
        url: url,
        fileName: fileName,
        mimeType: mimeType,
        treeUri: treeUri,
        targetFileUri: targetFileUri,
        headers: headers,
      );

  @override
  Future<void> cancelDownload(String downloadId) =>
      _inner.cancelDownload(downloadId);

  @override
  Future<String?> saveLocalFileToSaf({
    required String localPath,
    required String fileName,
    required String mimeType,
    String? treeUri,
    String? targetFileUri,
  }) =>
      _inner.saveLocalFileToSaf(
        localPath: localPath,
        fileName: fileName,
        mimeType: mimeType,
        treeUri: treeUri,
        targetFileUri: targetFileUri,
      );

  @override
  Future<String?> saveBytesToSaf({
    required Uint8List bytes,
    required String fileName,
    required String mimeType,
    String? treeUri,
    String? targetFileUri,
  }) =>
      _inner.saveBytesToSaf(
        bytes: bytes,
        fileName: fileName,
        mimeType: mimeType,
        treeUri: treeUri,
        targetFileUri: targetFileUri,
      );

  @override
  Future<bool> openUri(String uri) => _inner.openUri(uri);

  Future<void> dispose() async {
    try {
      final sub = _innerEventsSub;
      _innerEventsSub = null;
      if (sub != null) {
        await sub.cancel();
      }
      final controller = _eventsController;
      _eventsController = null;
      if (controller != null && !controller.isClosed) {
        await controller.close();
      }
      if (onDispose != null) {
        await onDispose!();
      } else {
        final inner = _inner;
        if (inner is MethodChannelDownloadPlatform) {
          await inner.dispose();
        }
      }
    } on MissingPluginException {
      // Host tests without native channel mocks can ignore dispose errors.
    } on PlatformException {
      // Ignore platform errors during shutdown.
    }
  }
}

class _TrackingWebViewFactory implements WebViewFactory {
  _TrackingWebViewFactory(this._inner, {required this.onCreated});

  final WebViewFactory _inner;
  final void Function(String tabId, WebViewControllerPort controller) onCreated;

  @override
  Widget buildView({
    Key? key,
    required WebViewCreationParams params,
    required void Function(WebViewControllerPort controller) onControllerCreated,
  }) {
    return _inner.buildView(
      key: key,
      params: params,
      onControllerCreated: (controller) {
        onCreated(params.tabId, controller);
        onControllerCreated(controller);
      },
    );
  }
}

ThemeData _defaultMaterialYouTheme(Brightness brightness) {
  return ThemeData(
    colorScheme: ColorScheme.fromSeed(
      seedColor: const Color(0xFF1A73E8),
      brightness: brightness,
    ),
    useMaterial3: true,
    useSystemColors: true,
  );
}

Future<InitialLaunchParams> _safeGetInitialLaunchParams(
  PlatformIntegrationPort platformPort,
) async {
  try {
    return await platformPort.getInitialLaunchParams();
  } on MissingPluginException {
    return const InitialLaunchParams();
  } on PlatformException {
    return const InitialLaunchParams();
  }
}

Future<PersistenceStore> _resolvePersistenceStore(
  PersistenceStore? injected,
  PlatformIntegrationPort platformPort,
) async {
  if (injected != null) {
    return injected;
  }
  try {
    return await FilePersistenceStore.fromPlatformPort(platformPort);
  } on MissingPluginException {
    return InMemoryPersistenceStore();
  } on PlatformException {
    return InMemoryPersistenceStore();
  } on StateError {
    return InMemoryPersistenceStore();
  }
}

String _normalizeInitialUrl(String rawUrl) {
  final trimmed = rawUrl.trim();
  if (InternalUrlRouter.isChromeUrl(trimmed)) {
    return InternalUrlRouter.redirectChromeToRb(trimmed);
  }
  return trimmed;
}

bool _matchesUrlFilter(String tabUrl, dynamic urlFilter) {
  if (urlFilter == null) return true;
  if (urlFilter is String) {
    return _matchesSinglePattern(tabUrl, urlFilter);
  }
  if (urlFilter is List) {
    final patterns = urlFilter.whereType<String>().toList(growable: false);
    if (patterns.isEmpty) return true;
    return patterns.any((pattern) => _matchesSinglePattern(tabUrl, pattern));
  }
  return true;
}

bool _matchesSinglePattern(String tabUrl, String pattern) {
  try {
    return MatchPattern.parse(pattern).matches(tabUrl);
  } on Mv3ManifestException {
    return tabUrl == pattern;
  }
}

Future<dynamic> _dispatchRuntimeMessage(
  WebViewControllerPort controller,
  String extensionId,
  dynamic message,
) async {
  final raw = await controller.dispatchExtensionMessage(
    extensionId,
    jsonEncode(message),
  );
  if (raw == null || raw.isEmpty || raw == 'null' || raw == 'undefined') {
    return null;
  }
  try {
    return jsonDecode(raw);
  } on FormatException {
    return raw;
  }
}

/// Googlebook OS lays a window's content out below its title bar, which it
/// draws solid, yet Flutter still widens the top padding to the title bar
/// (FlutterViewDelegate.growViewportMetricsToCaptionBar), which left an empty
/// band above the tab strip. Nothing covers the top of Rogue's window (the
/// status bar is outside it), so the top padding is dropped for the whole app.
@visibleForTesting
Widget withoutTitleBarPadding(BuildContext context, Widget? child) {
  return MediaQuery.removePadding(
    context: context,
    removeTop: true,
    child: child ?? const SizedBox.shrink(),
  );
}
