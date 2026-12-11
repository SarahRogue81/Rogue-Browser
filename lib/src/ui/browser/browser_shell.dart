import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../contracts/app_keys.dart';
import '../../contracts/download_port.dart';
import '../../contracts/extension_port.dart';
import '../../contracts/models.dart';
import '../../contracts/platform_port.dart';
import '../../contracts/webview_port.dart';
import '../http_auth_dialog.dart';
import '../../extensions/cws_store_api.dart';
import '../../extensions/extension_popup_sheet.dart';
import '../../extensions/extension_service.dart';
import '../../native/method_channel_downloads.dart';
import '../../native/method_channel_platform.dart';
import '../../native/method_channel_webview.dart';
import '../../pages/internal_page_host.dart';
import '../../routing/internal_url_router.dart';
import '../../routing/view_source.dart';
import '../../state/persistence_store.dart';
import '../../state/profile_repository.dart';
import '../../state/startup_session.dart';
import '../../state/tab_manager.dart';
import '../cws_dialogs.dart';
import 'bookmarks_bar.dart';
import 'browser_menu.dart';
import 'browser_toolbar.dart';
import 'extension_ui.dart';
import 'find_bar.dart';
import 'keyboard_shortcuts.dart';
import 'page_context_menu.dart';
import 'profile_popover.dart';
import 'save_share_dialogs.dart';
import 'split_view.dart';
import 'tab_strip.dart';

const String kDefaultMobileUserAgent =
    'Mozilla/5.0 (Linux; Android 17; Mobile) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/136.0.0.0 Mobile Safari/537.36';

class BrowserShell extends StatefulWidget {
  const BrowserShell({
    super.key,
    this.webViewFactory,
    this.downloadPort,
    this.platformPort,
    this.extensionService,
    this.persistenceStore,
    this.profileRepository,
    this.tabManager,
    this.initialUrl,
  });

  final WebViewFactory? webViewFactory;
  final DownloadPlatformPort? downloadPort;
  final PlatformIntegrationPort? platformPort;
  final ExtensionServicePort? extensionService;
  final PersistenceStore? persistenceStore;
  final ProfileRepository? profileRepository;
  final TabManager? tabManager;
  final String? initialUrl;

  @override
  State<BrowserShell> createState() => _BrowserShellState();
}

class _BrowserShellState extends State<BrowserShell> {
  late final WebViewFactory _webViewFactory;
  late final PlatformIntegrationPort _platformPort;
  late final DownloadPlatformPort _downloadPort;
  bool _ownsDownloadPort = false;

  ProfileRepository? _profileRepo;
  bool _ownsProfileRepo = false;
  TabManager? _tabManager;
  bool _ownsTabManager = false;
  ExtensionServicePort? _extensionService;
  bool _ownsExtensionService = false;

  bool _initialized = false;
  bool _disposed = false;

  StartupSessionStore? _sessionStore;

  /// Each profile's tabs from last time, until the profile first opens.
  final Map<String, SavedSession?> _savedSessions = <String, SavedSession?>{};

  /// Profiles opened in this run; only their tabs are saved, so a profile not
  /// opened yet keeps what it had.
  final Set<String> _startedProfiles = <String>{};
  Timer? _sessionSaveTimer;

  String? _lastProfileId;
  bool? _lastDesktopUa;
  String? _lastCustomUa;

  StreamSubscription<DownloadItem>? _completedDownloadSub;
  StreamSubscription<List<ExtensionRecord>>? _extensionsSub;
  StreamSubscription<ExtensionRecord>? _newInstallsSub;
  final GlobalKey _toolbarAnchorKey = GlobalKey();

  final Map<String, WebViewControllerPort> _controllersByTabId =
      <String, WebViewControllerPort>{};
  final Map<String, StreamSubscription<WebViewEvent>> _eventSubsByTabId =
      <String, StreamSubscription<WebViewEvent>>{};
  final Map<String, String> _controllerInitialUrlByTabId = <String, String>{};

  /// Each tab's WebView, to place Rogue's page menu over it.
  final Map<String, GlobalKey> _webViewBoxKeys = <String, GlobalKey>{};

  /// Tabs opened by window.open, until their view adopts the opened window.
  final Map<String, int> _adoptWindowIdByTabId = <String, int>{};
  final Map<String, FindResult> _findResultsByTabId = <String, FindResult>{};
  final Set<String> _fullscreenTabIds = <String>{};
  final Map<String, MediaState> _mediaStateByTabId = <String, MediaState>{};

  final FocusNode _shellFocusNode = FocusNode(debugLabel: 'browser_shell');
  final FocusNode _omniboxFocusNode = FocusNode(debugLabel: 'omnibox');
  final FocusNode _findFocusNode = FocusNode(debugLabel: 'find_bar');

  bool _isWindowFullscreen = false;
  bool _isFindBarVisible = false;
  String _findQuery = '';
  String? _lastActiveTabId;
  bool _lastEffectiveFullscreen = false;
  bool _isDownloadsDialogOpen = false;
  DownloadItem? _completedDownloadToast;

  @override
  void initState() {
    super.initState();
    _webViewFactory =
        widget.webViewFactory ?? const MethodChannelWebViewFactory();
    _platformPort = widget.platformPort ?? MethodChannelPlatformIntegration();
    _ownsDownloadPort = widget.downloadPort == null;
    _downloadPort = widget.downloadPort ?? MethodChannelDownloadPlatform();
    unawaited(_initialize());
  }

  Future<void> _initialize() async {
    PersistenceStore store;
    if (widget.persistenceStore != null) {
      store = widget.persistenceStore!;
    } else {
      try {
        store = await FilePersistenceStore.fromPlatformPort(_platformPort);
      } on MissingPluginException {
        store = InMemoryPersistenceStore();
      } on PlatformException {
        store = InMemoryPersistenceStore();
      } on StateError {
        store = InMemoryPersistenceStore();
      }
    }
    if (!mounted || _disposed) {
      _cleanupOwnedResources();
      return;
    }

    final repo =
        widget.profileRepository ??
        ProfileRepository(persistenceStore: store, downloadPort: _downloadPort);
    final ownsRepo = widget.profileRepository == null;
    if (!repo.isInitialized) {
      await repo.initialize();
    }
    if (!mounted || _disposed) {
      if (ownsRepo) {
        repo.dispose();
      }
      _cleanupOwnedResources();
      return;
    }
    _profileRepo = repo;
    _ownsProfileRepo = ownsRepo;
    _lastProfileId = repo.activeProfileId;
    _lastDesktopUa = repo.activeSettings.desktopUserAgent;
    _lastCustomUa = repo.activeSettings.customUserAgent;

    final tabManager =
        widget.tabManager ??
        TabManager(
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
    _ownsTabManager = widget.tabManager == null;
    _tabManager = tabManager;

    final sessionStore = StartupSessionStore(store);
    _sessionStore = sessionStore;
    for (final profile in repo.profiles) {
      if (profile.settings.startupMode == StartupMode.continueWhereLeftOff) {
        _savedSessions[profile.id] = await sessionStore.load(profile.id);
      }
    }
    if (!mounted || _disposed) {
      _cleanupOwnedResources();
      return;
    }

    final initialUrl = widget.initialUrl?.trim();
    final hasLaunchUrl = initialUrl != null && initialUrl.isNotEmpty;
    final hadTabs = tabManager.tabsFor(repo.activeProfileId).isNotEmpty;
    _openStartupTabs(repo.activeProfileId, hasLaunchUrl: hasLaunchUrl);
    if (hasLaunchUrl) {
      if (!hadTabs) {
        tabManager.switchProfile(repo.activeProfileId, ensureTab: false);
        tabManager.createTab(url: initialUrl, profileId: repo.activeProfileId);
      } else {
        tabManager.switchProfile(repo.activeProfileId, ensureTab: true);
        final active = tabManager.activeTab;
        if (active != null && active.url == RbRoutes.newTab) {
          tabManager.navigateFromOmnibox(
            active.id,
            initialUrl,
            searchEngineUrl: repo.activeSettings.defaultSearchEngineUrl,
          );
        }
      }
    } else {
      tabManager.switchProfile(repo.activeProfileId, ensureTab: true);
    }
    _lastActiveTabId = tabManager.activeTabId;

    final extService =
        widget.extensionService ??
        ExtensionService(
          persistenceStore: store,
          platformPort: _platformPort,
          tabDelegate: _BrowserExtensionTabDelegate(
            tabManager: tabManager,
            controllerLookup: (tabId) => _controllersByTabId[tabId],
          ),
        );
    final ownsExt = widget.extensionService == null;
    try {
      await extService.initialize();
      if (!mounted || _disposed) {
        if (ownsExt && extService is ExtensionService) {
          unawaited(extService.dispose().catchError((Object _) {}));
        }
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
      _cleanupOwnedResources();
      return;
    }
    _extensionService = extService;
    _ownsExtensionService = ownsExt;

    repo.addListener(_onProfileRepoChanged);
    tabManager.addListener(_onTabManagerChanged);
    _completedDownloadSub = repo.completedDownloadNotifications.listen(
      _onDownloadCompletedNotification,
    );
    _extensionsSub = extService.extensionsStream.listen((_) {
      if (mounted && !_disposed) setState(() {});
    });
    if (extService is ExtensionService) {
      _newInstallsSub = extService.newInstalls.listen(_onExtensionInstalled);
      extService.permissionPrompt = (ext, warnings) async {
        if (!mounted || _disposed) return false;
        return showExtensionPermissionsPrompt(context, ext, warnings);
      };
      extService.actionPopupOpener = (extensionId, profileId) async {
        if (!mounted || _disposed || _actionPopupOpen) return false;
        final ext = extService.installedExtensions.where(
          (e) => e.id == extensionId,
        );
        if (ext.isEmpty) return false;
        _showActionPopup(ext.first, profileId);
        return true;
      };
    }

    if (mounted) {
      setState(() => _initialized = true);
    }
  }

  void _cleanupOwnedResources() {
    final tabManager = _tabManager;
    final ownsTabManager = _ownsTabManager;
    _tabManager = null;
    _ownsTabManager = false;
    if (ownsTabManager) {
      tabManager?.dispose();
    }

    final profileRepo = _profileRepo;
    final ownsProfileRepo = _ownsProfileRepo;
    _profileRepo = null;
    _ownsProfileRepo = false;
    if (ownsProfileRepo) {
      profileRepo?.dispose();
    }

    final extService = _extensionService;
    final ownsExt = _ownsExtensionService;
    _extensionService = null;
    _ownsExtensionService = false;
    if (ownsExt && extService is ExtensionService) {
      unawaited(extService.dispose().catchError((Object _) {}));
    }

    final ownsDownloadPort = _ownsDownloadPort;
    _ownsDownloadPort = false;
    final dlPort = _downloadPort;
    if (ownsDownloadPort && dlPort is MethodChannelDownloadPlatform) {
      unawaited(dlPort.dispose().catchError((Object _) {}));
    }
  }

  @override
  void dispose() {
    _sessionSaveTimer?.cancel();
    _saveSessions();
    _disposed = true;
    _profileRepo?.removeListener(_onProfileRepoChanged);
    _tabManager?.removeListener(_onTabManagerChanged);
    unawaited(_completedDownloadSub?.cancel().catchError((Object _) {}));
    unawaited(_extensionsSub?.cancel().catchError((Object _) {}));
    unawaited(_newInstallsSub?.cancel().catchError((Object _) {}));
    final ext = _extensionService;
    if (ext is ExtensionService) ext.permissionPrompt = null;

    for (final sub in _eventSubsByTabId.values) {
      unawaited(sub.cancel().catchError((Object _) {}));
    }
    _eventSubsByTabId.clear();

    for (final controller in _controllersByTabId.values) {
      unawaited(controller.dispose().catchError((Object _) {}));
    }
    _controllersByTabId.clear();
    _controllerInitialUrlByTabId.clear();
    _adoptWindowIdByTabId.clear();

    _omniboxFocusNode.dispose();
    _findFocusNode.dispose();
    _shellFocusNode.dispose();

    _cleanupOwnedResources();
    super.dispose();
  }

  /// The first time a profile opens in a run, opens what its "On startup"
  /// setting asks for.
  void _openStartupTabs(String profileId, {bool hasLaunchUrl = false}) {
    final repo = _profileRepo;
    final tabManager = _tabManager;
    if (repo == null || tabManager == null) return;
    if (!_startedProfiles.add(profileId)) return;
    final session = _savedSessions.remove(profileId);
    final profile = repo.profileById(profileId);
    if (profile == null || tabManager.tabsFor(profileId).isNotEmpty) return;
    openStartupTabs(
      tabManager: tabManager,
      profileId: profileId,
      settings: profile.settings,
      session: session,
      hasLaunchUrl: hasLaunchUrl,
    );
  }

  void _scheduleSessionSave() {
    _sessionSaveTimer?.cancel();
    _sessionSaveTimer = Timer(const Duration(milliseconds: 300), _saveSessions);
  }

  void _saveSessions() {
    final repo = _profileRepo;
    final tabManager = _tabManager;
    final store = _sessionStore;
    if (_disposed || repo == null || tabManager == null || store == null) {
      return;
    }
    for (final profileId in _startedProfiles) {
      final profile = repo.profileById(profileId);
      if (profile == null) continue;
      unawaited(
        store
            .save(
              profileId,
              profile.settings,
              SavedSession.of(
                tabManager.tabsFor(profileId),
                tabManager.activeTabIdFor(profileId),
              ),
            )
            .catchError((Object _) {}),
      );
    }
  }

  void _onProfileRepoChanged() {
    final repo = _profileRepo;
    final tabManager = _tabManager;
    if (!mounted ||
        _disposed ||
        !_initialized ||
        repo == null ||
        tabManager == null) {
      return;
    }
    _scheduleSessionSave();

    if (_lastProfileId != repo.activeProfileId) {
      _lastProfileId = repo.activeProfileId;
      _openStartupTabs(_lastProfileId!);
      tabManager.switchProfile(_lastProfileId!, ensureTab: true);
      if (_isFindBarVisible) {
        _closeFindBar();
      }
      // Don't carry the previous profile's download bubble across profiles.
      if (_completedDownloadToast != null) {
        setState(() => _completedDownloadToast = null);
      }
      final extService = _extensionService;
      if (extService != null) {
        unawaited(
          extService.syncNative(_lastProfileId!).catchError((Object _) {}),
        );
      }
    }

    final settings = repo.activeSettings;
    if (_lastDesktopUa != settings.desktopUserAgent ||
        _lastCustomUa != settings.customUserAgent) {
      _lastDesktopUa = settings.desktopUserAgent;
      _lastCustomUa = settings.customUserAgent;
      final ua = _effectiveUserAgent();
      for (final tab in tabManager.activeProfileTabs) {
        final controller = _controllersByTabId[tab.id];
        if (controller != null) {
          unawaited(controller.setUserAgent(ua).catchError((Object _) {}));
        }
      }
    }

    setState(() {});
  }

  void _onTabManagerChanged() {
    final tabManager = _tabManager;
    if (!mounted || _disposed || !_initialized || tabManager == null) return;
    _scheduleSessionSave();

    // Reconcile controllers and per-tab state when tabs are removed directly
    // via TabManager (e.g. profile deletion in ProfilePopover).
    for (final tabId in _controllersByTabId.keys.toList()) {
      if (tabManager.tabById(tabId) == null) {
        _disposeTabController(tabId);
        final service = _extensionService;
        if (service is ExtensionService) {
          service.onTabNewPage(tabId, closed: true);
        }
      }
    }
    _controllerInitialUrlByTabId.removeWhere(
      (id, _) => tabManager.tabById(id) == null,
    );
    _webViewBoxKeys.removeWhere((id, _) => tabManager.tabById(id) == null);
    // A window.open tab closed before its view was built: native disposes
    // the parked WebView itself (PendingWindows' timeout).
    _adoptWindowIdByTabId.removeWhere(
      (id, _) => tabManager.tabById(id) == null,
    );
    _findResultsByTabId.removeWhere((id, _) => tabManager.tabById(id) == null);
    _fullscreenTabIds.removeWhere((id) => tabManager.tabById(id) == null);
    _mediaStateByTabId.removeWhere((id, _) => tabManager.tabById(id) == null);

    final currentActiveId = tabManager.activeTabId;
    if (currentActiveId != _lastActiveTabId) {
      final previousTabId = _lastActiveTabId;
      _lastActiveTabId = currentActiveId;
      if (_isFindBarVisible) {
        if (previousTabId != null) {
          final previousTab = tabManager.tabById(previousTabId);
          if (previousTab != null &&
              !InternalUrlRouter.isInternalUrl(previousTab.url)) {
            final previousController = _controllersByTabId[previousTabId];
            if (previousController != null) {
              try {
                unawaited(
                  previousController.clearMatches().catchError((Object _) {}),
                );
              } catch (_) {
                // Controller may already be disposed.
              }
            }
          }
          _findResultsByTabId.remove(previousTabId);
        }
        _isFindBarVisible = false;
        _findQuery = '';
      }
      _syncWindowFullscreenPlatform();
      if (currentActiveId != null) _focusPageOf(currentActiveId);
    }
    setState(() {});
  }

  /// The page that had the keyboard when the tab menu opened, which gets it
  /// back, with its selection, when the menu closes.
  WebViewControllerPort? _pageBeforeTabMenu;

  /// Rogue's menus are Flutter's, but Android sends keys to the view with
  /// the focus, so a page with the keyboard would keep Esc from the tab menu.
  void _pageKeyboardToMenu(String tabId) {
    final controller = _controllersByTabId[tabId];
    _pageBeforeTabMenu = null;
    if (controller == null) return;
    unawaited(
      controller
          .keepSelectionForMenu()
          .then((had) {
            if (had && mounted && !_disposed) _pageBeforeTabMenu = controller;
          })
          .catchError((Object _) {}),
    );
  }

  void _pageKeyboardFromMenu() {
    final controller = _pageBeforeTabMenu;
    _pageBeforeTabMenu = null;
    if (controller == null || _disposed) return;
    unawaited(controller.restorePageMenuSelection().catchError((Object _) {}));
  }

  /// Gives a web page's tab the keyboard once it is the one shown, as Chrome
  /// does for a tab opened from a link or switched to (the new tab page keeps
  /// the address bar's). Without it, browser shortcuts did nothing until the
  /// page was clicked.
  void _focusPageOf(String tabId) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final tab = _tabManager?.tabById(tabId);
      final controller = _controllersByTabId[tabId];
      if (_disposed ||
          !mounted ||
          tab == null ||
          controller == null ||
          _tabManager?.activeTabId != tabId ||
          InternalUrlRouter.isInternalUrl(tab.url) ||
          _omniboxFocusNode.hasFocus ||
          _isFindBarVisible) {
        return;
      }
      unawaited(controller.focusPage().catchError((Object _) {}));
    });
  }

  void _onDownloadCompletedNotification(DownloadItem item) {
    if (!mounted || _disposed || !_initialized || _isDownloadsDialogOpen) {
      return;
    }
    setState(() {
      _completedDownloadToast = item;
    });
  }

  String _effectiveUserAgent() {
    final settings = _profileRepo!.activeSettings;
    if (!settings.desktopUserAgent) {
      return kDefaultMobileUserAgent;
    }
    final custom = settings.customUserAgent.trim();
    return custom.isEmpty ? kDefaultDesktopUserAgent : custom;
  }

  bool _effectiveFullscreen() {
    if (_isWindowFullscreen) return true;
    final active = _tabManager?.activeTab;
    return active != null && _fullscreenTabIds.contains(active.id);
  }

  void _syncWindowFullscreenPlatform() {
    final next = _effectiveFullscreen();
    if (next == _lastEffectiveFullscreen) return;
    _lastEffectiveFullscreen = next;
    unawaited(_platformPort.setFullscreen(next).catchError((Object _) {}));
  }

  void _onWebViewControllerCreated(
    String tabId,
    WebViewControllerPort controller,
  ) {
    final tabManager = _tabManager;
    if (!mounted || _disposed || tabManager == null) {
      unawaited(controller.dispose().catchError((Object _) {}));
      return;
    }
    final tab = tabManager.tabById(tabId);
    if (tab == null || InternalUrlRouter.isInternalUrl(tab.url)) {
      unawaited(controller.dispose().catchError((Object _) {}));
      return;
    }

    final previousController = _controllersByTabId[tabId];
    if (previousController != null &&
        !identical(previousController, controller)) {
      unawaited(
        _eventSubsByTabId.remove(tabId)?.cancel().catchError((Object _) {}),
      );
      unawaited(previousController.dispose().catchError((Object _) {}));
    }

    _controllersByTabId[tabId] = controller;
    tabManager.attachWebView(tabId, controller.viewId);

    _eventSubsByTabId[tabId]?.cancel();
    _eventSubsByTabId[tabId] = controller.events.listen(
      (event) => _handleWebViewEvent(tabId, controller, event),
      onError: (Object _) {},
    );

    final createdUrl = _controllerInitialUrlByTabId[tabId];
    if (createdUrl != null && createdUrl != tab.url) {
      unawaited(controller.loadUrl(tab.url).catchError((Object _) {}));
    }
    _focusPageOf(tabId);
  }

  void _disposeTabController(String tabId) {
    final sub = _eventSubsByTabId.remove(tabId);
    if (sub != null) {
      unawaited(sub.cancel().catchError((Object _) {}));
    }
    final controller = _controllersByTabId.remove(tabId);
    if (controller != null) {
      unawaited(controller.dispose().catchError((Object _) {}));
    }
    _controllerInitialUrlByTabId.remove(tabId);
    _adoptWindowIdByTabId.remove(tabId);
    _findResultsByTabId.remove(tabId);
    _fullscreenTabIds.remove(tabId);
    _mediaStateByTabId.remove(tabId);
    _syncWindowFullscreenPlatform();
  }

  void _handleWebViewEvent(
    String tabId,
    WebViewControllerPort controller,
    WebViewEvent event,
  ) {
    if (!mounted || _disposed) return;
    final tabManager = _tabManager!;
    final extService = _extensionService!;
    final tab = tabManager.tabById(tabId);
    if (tab == null) return;

    switch (event) {
      case PageStartedEvent():
        if (extService is ExtensionService) extService.onTabNewPage(tabId);
        tabManager.handleWebViewEvent(tabId, event);
      case PageFinishedEvent():
      case ProgressChangedEvent():
      case TitleChangedEvent():
      case FaviconChangedEvent():
        tabManager.handleWebViewEvent(tabId, event);
      case FindResultEvent():
        setState(() {
          _findResultsByTabId[tabId] = event.result;
        });
      case DownloadRequestedEvent():
        unawaited(_handleDownloadRequested(tab, event));
      case CwsInstallRequestedEvent():
        unawaited(_handleCwsInstallRequested(tab, event));
      case CwsApiCallEvent():
        unawaited(_handleCwsApiCall(tab, controller, extService, event));
      case ExtensionApiCallEvent():
        unawaited(_handleExtensionApiCall(tab, controller, extService, event));
      case FullscreenChangedEvent():
        setState(() {
          if (event.isFullscreen) {
            _fullscreenTabIds.add(tabId);
          } else {
            _fullscreenTabIds.remove(tabId);
          }
        });
        _syncWindowFullscreenPlatform();
      case MediaStateChangedEvent():
        setState(() {
          _mediaStateByTabId[tabId] = event.state;
        });
      case CreateWindowEvent():
        // As Chrome opens a window: a new tab, in the opener's profile,
        // showing the WebView the page already loads into.
        final opened = tabManager.createTab(
          url: 'about:blank',
          profileId: tab.profileId,
          isIncognito: tab.isIncognito,
        );
        _adoptWindowIdByTabId[opened.id] = event.windowId;
      case CloseWindowEvent():
        _closeTab(tabId);
      case ExtensionPageSizeEvent():
        break;
      case ExtensionMenuItemClickedEvent():
        if (extService is ExtensionService) {
          unawaited(
            extService
                .clickPageMenuItem(
                  extensionId: event.extensionId,
                  profileId: tab.profileId,
                  itemKey: event.itemKey,
                  appTabId: tabId,
                  pageUrl: event.pageUrl,
                  selectionText: event.selectionText,
                  editable: event.editable,
                )
                .catchError((Object _) {}),
          );
        }
      case HttpAuthRequestEvent():
        unawaited(answerHttpAuth(context, controller, event));
      case PageContextMenuEvent():
        _showPageMenu(tab, controller, event);
      case BrowserShortcutEvent():
        if (_tabManager?.activeTab?.id == tabId) {
          _runShortcut(event.command);
        }
    }
  }

  /// Runs a browser shortcut typed in the page, as the same keys do in
  /// Rogue's own UI ([BrowserKeyboardShortcuts]).
  void _runShortcut(String command) {
    final tabManager = _tabManager;
    final repo = _profileRepo;
    final active = tabManager?.activeTab;
    if (tabManager == null || repo == null || active == null || _disposed) {
      return;
    }
    final isInternal = InternalUrlRouter.isInternalUrl(active.url);
    final controller = _controllersByTabId[active.id];
    switch (command) {
      case 'newTab':
        tabManager.createTab();
      case 'closeTab':
        _closeTab(active.id);
      case 'reopenTab':
        tabManager.reopenLastClosedTab();
      case 'newIncognitoTab':
        tabManager.createTab(isIncognito: true);
      case 'focusOmnibox':
        _omniboxFocusNode.requestFocus();
      case 'find':
        _openFindBar();
      case 'toggleBookmarksBar':
        unawaited(
          repo.patchSettings(
            showBookmarksBar: !repo.activeSettings.showBookmarksBar,
          ),
        );
      case 'reload':
        if (!isInternal) controller?.reload();
      case 'back':
        if (active.canGoBack) controller?.goBack();
      case 'forward':
        if (active.canGoForward) controller?.goForward();
      case 'hardReload':
        if (!isInternal) unawaited(controller?.reloadBypassingCache());
      case 'print':
        _printActiveTab(active);
      case 'savePage':
        _saveTabAs(active);
      case 'viewSource':
        _viewSource(active);
      case 'readingMode':
        if (controller != null && !isInternal) {
          unawaited(_openReadingMode(active, controller));
        }
      case 'toggleFullscreen':
        _toggleWindowFullscreen();
    }
  }

  /// Rogue's menu for a right-click on a page's selected text, as Chrome's.
  void _showPageMenu(
    BrowserTab tab,
    WebViewControllerPort controller,
    PageContextMenuEvent event,
  ) {
    final repo = _profileRepo;
    final box =
        _webViewBoxKeys[tab.id]?.currentContext?.findRenderObject()
            as RenderBox?;
    if (repo == null || box == null || !box.attached || _disposed) return;
    if (_tabManager?.activeTab?.id != tab.id) return;
    final settings = repo.activeSettings;
    final language = View.of(context).platformDispatcher.locale.languageCode;
    unawaited(
      showPageContextMenu(
        context: context,
        position: box.localToGlobal(Offset(event.x, event.y)),
        event: event,
        searchEngineName: settings.defaultSearchEngineName,
        translateTarget: translateTargetName(language),
        onClosed: controller.restorePageMenuSelection,
        canGoBack: tab.canGoBack,
        canGoForward: tab.canGoForward,
        imageSearch: hasImageSearch(settings.defaultSearchEngineUrl),
        actions: _PageMenuActions(
          this,
          tab,
          controller,
          language,
          event.selectionText,
          event.editable,
        ),
      ),
    );
  }

  /// Opens [url] in a new foreground tab after [tab], as Chrome's menu does.
  void _openFromPageMenu(BrowserTab tab, String url) {
    _tabManager?.createTab(
      url: url,
      profileId: tab.profileId,
      isIncognito: tab.isIncognito,
    );
  }

  /// The device's language, for translating.
  String get _language =>
      View.of(context).platformDispatcher.locale.languageCode;

  /// Save as… (Ctrl+S): the page as a web archive or HTML.
  void _saveTabAs(BrowserTab tab) {
    final repo = _profileRepo;
    if (repo == null) return;
    unawaited(
      showSavePageAsDialog(
        context: context,
        controller: _controllersByTabId[tab.id],
        downloadPort: _downloadPort,
        platformPort: _platformPort,
        profileRepository: repo,
        currentUrl: tab.url,
        currentTitle: tab.title,
      ),
    );
  }

  /// Create QR code for this page.
  void _showQrCodeFor(BrowserTab tab) {
    final repo = _profileRepo;
    if (repo == null) return;
    unawaited(
      showQrCodeModal(
        context: context,
        downloadPort: _downloadPort,
        platformPort: _platformPort,
        profileRepository: repo,
        currentUrl: tab.url,
      ),
    );
  }

  /// View page source (Ctrl+U): a new tab after the page, at its
  /// `view-source:` address, as Chrome opens it (native code fetches the
  /// page and has Blink show its source).
  void _viewSource(BrowserTab tab) {
    final target = viewSourceTarget(viewSourceUrlFor(tab.url));
    if (target == null) return;
    _openFromPageMenu(tab, viewSourceUrlFor(target));
  }

  /// Search this tab with image search: a picture of what the tab shows,
  /// sent to Google Lens in a new tab.
  Future<void> _searchTabWithImage(
    BrowserTab tab,
    WebViewControllerPort controller,
  ) async {
    final jpeg = await controller.captureVisibleTab().catchError(
      (Object _) => null,
    );
    if (_disposed || !mounted) return;
    if (jpeg == null || jpeg.isEmpty) {
      _showSnack('Can’t take a picture of this tab');
      return;
    }
    final html = imageSearchDocument(jpeg, languageCode: _language);
    _openFromPageMenu(
      tab,
      'data:text/html;charset=utf-8;base64,${base64Encode(utf8.encode(html))}',
    );
  }

  /// Reading mode: the page's `<article>` alone, in a new tab, with no
  /// scripts.
  Future<void> _openReadingMode(
    BrowserTab tab,
    WebViewControllerPort controller,
  ) async {
    final raw = await controller
        .evaluateJavascript(_readingModeScript)
        .catchError((Object _) => null);
    if (_disposed || !mounted) return;
    Object? decoded;
    try {
      decoded = raw == null ? null : jsonDecode(raw);
    } on FormatException {
      decoded = null;
    }
    if (decoded is! Map || decoded['html'] is! String) {
      _showSnack('This page has no article to read');
      return;
    }
    final html = readingModeDocument(
      title: '${decoded['title'] ?? ''}',
      baseUrl: '${decoded['base'] ?? ''}',
      articleHtml: decoded['html'] as String,
    );
    _openFromPageMenu(
      tab,
      'data:text/html;charset=utf-8;base64,${base64Encode(utf8.encode(html))}',
    );
  }

  static const String _readingModeScript = '''
(function () {
  var a = document.querySelector('article');
  if (!a) return null;
  return { title: document.title, base: location.href, html: a.outerHTML };
})()''';

  Future<void> _handleDownloadRequested(
    BrowserTab tab,
    DownloadRequestedEvent event,
  ) async {
    final repo = _profileRepo;
    if (repo == null || _disposed) return;

    final fileName = _resolveDownloadFileName(event);
    final mimeType =
        (event.mimeType != null && event.mimeType!.trim().isNotEmpty)
        ? event.mimeType!.trim()
        : 'application/octet-stream';
    final settings = repo.activeSettings;

    String? targetFileUri;
    String? treeUri;
    if (settings.askBeforeDownloading) {
      targetFileUri = await _downloadPort.pickSaveFileUri(
        suggestedFileName: fileName,
        mimeType: mimeType,
      );
      if (targetFileUri == null || !mounted || _disposed) return;
    } else {
      treeUri = settings.downloadTreeUri;
    }

    final downloadId = 'dl_${DateTime.now().microsecondsSinceEpoch}';
    final item = await _downloadPort.startDownload(
      downloadId: downloadId,
      profileId: tab.profileId,
      url: event.url,
      fileName: fileName,
      mimeType: mimeType,
      treeUri: treeUri,
      targetFileUri: targetFileUri,
      headers: event.userAgent != null
          ? <String, String>{'User-Agent': event.userAgent!}
          : null,
    );
    if (_disposed) return;
    await repo.upsertDownload(item);
  }

  static String _resolveDownloadFileName(DownloadRequestedEvent event) {
    final suggested = event.suggestedFilename?.trim();
    if (suggested != null && suggested.isNotEmpty) {
      return suggested;
    }
    final disp = event.contentDisposition;
    if (disp != null && disp.isNotEmpty) {
      final match = RegExp(
        r'''filename\*?=(?:UTF-8'')?"?([^";]+)"?''',
        caseSensitive: false,
      ).firstMatch(disp);
      final captured = match?.group(1)?.trim();
      if (captured != null && captured.isNotEmpty) {
        return captured;
      }
    }
    final parsed = Uri.tryParse(event.url);
    if (parsed != null && parsed.pathSegments.isNotEmpty) {
      final last = parsed.pathSegments.last.trim();
      if (last.isNotEmpty) return last;
    }
    return 'download';
  }

  Future<void> _handleCwsInstallRequested(
    BrowserTab tab,
    CwsInstallRequestedEvent event,
  ) async {
    final extService = _extensionService;
    if (extService == null || _disposed) return;

    final originRaw =
        (event.pageUrl != null && event.pageUrl!.trim().isNotEmpty)
        ? event.pageUrl!.trim()
        : tab.url;
    final originUri = Uri.tryParse(originRaw);
    final host = originUri?.host.toLowerCase() ?? '';
    final isValidCwsOrigin =
        originUri != null &&
        originUri.scheme.toLowerCase() == 'https' &&
        (host == 'chromewebstore.google.com' || host == 'chrome.google.com');

    if (!isValidCwsOrigin) {
      if (mounted) {
        _showSnack('Extension install blocked: untrusted origin');
      }
      return;
    }

    final result = await extService.installFromCws(
      extensionId: event.extensionId,
      crxUrl: event.crxUrl,
      profileId: tab.profileId,
    );
    if (!mounted) return;
    if (result.success) {
      _showSnack(
        'Installed extension: ${result.extension?.name ?? event.extensionId}',
      );
    } else {
      _showSnack(result.errorMessage ?? 'Failed to install extension');
    }
  }

  CwsStoreApi? _cwsStoreApi;

  /// The Chrome Web Store's install / remove buttons (see [CwsStoreApi]).
  Future<void> _handleCwsApiCall(
    BrowserTab tab,
    WebViewControllerPort controller,
    ExtensionServicePort extService,
    CwsApiCallEvent event,
  ) async {
    Object? result;
    String? error;
    if (!isCwsStoreOrigin(event.pageUrl)) {
      error = 'Only the Chrome Web Store may use this API';
    } else {
      final api = _cwsStoreApi ??= CwsStoreApi(
        extensions: extService,
        confirmInstall: (prompt) async =>
            mounted &&
            !_disposed &&
            await showCwsInstallDialog(context, prompt),
        confirmUninstall: (ext) async =>
            mounted && !_disposed && await showCwsUninstallDialog(context, ext),
      );
      try {
        result = await api.handle(
          event.method,
          event.args,
          profileId: tab.profileId,
          incognito: tab.isIncognito,
        );
      } on CwsApiError catch (e) {
        error = e.message;
      } catch (e) {
        error = e.toString();
      }
      if (mounted && !_disposed && event.method == 'completeInstall') {
        _showSnack(
          error ?? '${(result as Map?)?['name'] ?? 'Extension'} has been added',
        );
      }
    }
    if (!mounted ||
        _disposed ||
        !identical(_controllersByTabId[tab.id], controller)) {
      return;
    }
    try {
      await controller.respondCwsCall(
        event.requestId,
        result: result,
        error: error,
      );
    } catch (_) {
      // Controller may already be disposed.
    }
  }

  Future<void> _handleExtensionApiCall(
    BrowserTab tab,
    WebViewControllerPort controller,
    ExtensionServicePort extService,
    ExtensionApiCallEvent event,
  ) async {
    dynamic result;
    Object? apiError;
    try {
      result = await extService.handleJsApiCall(
        extensionId: event.extensionId,
        profileId: tab.profileId,
        namespace: event.namespace,
        method: event.method,
        args: event.args,
        callerUrl: event.pageUrl ?? tab.url,
        callerTabId: tab.id,
        callerFrameId: event.frameId,
      );
    } catch (e) {
      apiError = e;
    }

    if (!mounted ||
        _disposed ||
        !identical(_controllersByTabId[tab.id], controller)) {
      return;
    }

    try {
      if (apiError != null) {
        await controller.respondExtensionMessage(
          event.requestId,
          error: apiError.toString(),
        );
      } else {
        await controller.respondExtensionMessage(
          event.requestId,
          result: result,
        );
      }
    } catch (_) {
      // Controller may already be disposed.
    }
  }

  void _showSnack(String message) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  void _navigateTab(String tabId, String rawInput) {
    final tabManager = _tabManager!;
    final repo = _profileRepo!;
    final res = tabManager.navigateFromOmnibox(
      tabId,
      rawInput,
      searchEngineUrl: repo.activeSettings.defaultSearchEngineUrl,
    );
    if (res.type != OmniboxResolutionType.internalUrl) {
      _controllersByTabId[tabId]?.loadUrl(res.resolvedUrl);
    }
    if (mounted && !_disposed) {
      _shellFocusNode.requestFocus();
    }
  }

  void _closeTab(String tabId) {
    _disposeTabController(tabId);
    final service = _extensionService;
    if (service is ExtensionService) service.onTabNewPage(tabId, closed: true);
    _tabManager!.closeTab(tabId);
  }

  /// A tab's right-click menu (Chrome's tab context menu).
  void _onTabMenuAction(String tabId, TabMenuAction action) {
    final tabManager = _tabManager;
    final tab = tabManager?.tabById(tabId);
    if (tabManager == null || tab == null) return;
    final tabs = tabManager.tabsFor(tab.profileId);
    final index = tabs.indexWhere((t) => t.id == tabId);
    // A new tab goes right after [tab], as Chrome places it.
    void placeAfter(BrowserTab created) {
      final from = tabManager
          .tabsFor(tab.profileId)
          .indexWhere((t) => t.id == created.id);
      if (from > index + 1) {
        tabManager.reorderTab(from, index + 1, profileId: tab.profileId);
      }
    }

    switch (action) {
      case TabMenuAction.newTabToRight:
        placeAfter(
          tabManager.createTab(
            isIncognito: tab.isIncognito,
            profileId: tab.profileId,
          ),
        );
      case TabMenuAction.reload:
        if (!InternalUrlRouter.isInternalUrl(tab.url)) {
          _controllersByTabId[tabId]?.reload();
        }
      case TabMenuAction.duplicate:
        placeAfter(
          tabManager.createTab(
            url: tab.url,
            title: tab.title,
            isIncognito: tab.isIncognito,
            profileId: tab.profileId,
          ),
        );
      case TabMenuAction.addToNewSplit:
        // The active tab splits with a new view; another tab splits with
        // the active one (TabStripModel::ExecuteAddToNewSplitCommand).
        if (tabId == tabManager.activeTabIdFor(tab.profileId)) {
          tabManager.splitActiveWithNewTab(profileId: tab.profileId);
        } else {
          final activeId = tabManager.activeTabIdFor(tab.profileId);
          if (activeId != null) tabManager.createSplit(activeId, tabId);
        }
      case TabMenuAction.togglePin:
        tabManager.setPinned(tabId, !tab.isPinned);
      case TabMenuAction.toggleMuteSite:
        unawaited(_toggleMuteSite(tab));
      case TabMenuAction.close:
        _closeTab(tabId);
      case TabMenuAction.closeOthers:
        final keep = tabManager.splitFor(tabId)?.partnerOf(tabId);
        tabManager.selectTab(tabId);
        closesOthers(tabs, tabId, keep: keep).forEach(_closeTab);
      case TabMenuAction.closeToRight:
        final keep = tabManager.splitFor(tabId)?.partnerOf(tabId);
        closesToRight(tabs, tabId, keep: keep).forEach(_closeTab);
    }
  }

  /// Chrome's split view menu, for the split [tabId] is in.
  void _onSplitMenuAction(String tabId, SplitMenuAction action) {
    final tabManager = _tabManager;
    final split = tabManager?.splitFor(tabId);
    if (tabManager == null || split == null) return;
    switch (action) {
      case SplitMenuAction.separate:
        tabManager.separateSplit(tabId);
      case SplitMenuAction.closeStart:
        _closeTab(split.startId);
      case SplitMenuAction.closeEnd:
        _closeTab(split.endId);
      case SplitMenuAction.toggleStacked:
        tabManager.setSplitStacked(tabId, !split.stacked);
      case SplitMenuAction.reverse:
        tabManager.reverseSplit(tabId);
    }
  }

  /// The origin "Mute site" keys on: a web page's, or null for a page with
  /// no site to mute (an internal page, a file).
  static String? siteOriginOf(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return null;
    }
    if (uri.host.isEmpty) return null;
    return uri.origin;
  }

  /// Incognito changes to "Mute site", per profile and origin: kept for the
  /// session only, over the profile's saved list, as Chrome's incognito
  /// content settings inherit the regular ones without writing to them.
  final Map<String, Map<String, bool>> _incognitoMuteOverrides =
      <String, Map<String, bool>>{};

  /// The muted origins [tab] sees.
  List<String> _mutedSitesFor(BrowserTab tab) {
    final saved =
        _profileRepo?.profileById(tab.profileId)?.settings.mutedSites ??
        const <String>[];
    if (!tab.isIncognito) return saved;
    final overrides =
        _incognitoMuteOverrides[tab.profileId] ?? const <String, bool>{};
    return <String>{
      ...saved.where((o) => overrides[o] != false),
      ...overrides.entries.where((e) => e.value).map((e) => e.key),
    }.toList();
  }

  /// Whether [tab]'s site is muted, or null when it has no site to mute.
  bool? _siteMuted(BrowserTab tab) {
    final origin = siteOriginOf(tab.url);
    if (origin == null) return null;
    return _mutedSitesFor(tab).contains(origin);
  }

  /// "Mute site" / "Unmute site": every tab of the profile showing the site
  /// follows.
  Future<void> _toggleMuteSite(BrowserTab tab) async {
    final origin = siteOriginOf(tab.url);
    final repo = _profileRepo;
    if (origin == null || repo == null) return;
    final mute = !(_siteMuted(tab) ?? false);
    if (tab.isIncognito) {
      _incognitoMuteOverrides.putIfAbsent(
        tab.profileId,
        () => <String, bool>{},
      )[origin] = mute;
    } else {
      await repo.transformSettings(
        (current) => current.copyWith(
          mutedSites: mute
              ? <String>{...current.mutedSites, origin}.toList()
              : current.mutedSites.where((o) => o != origin).toList(),
        ),
        profileId: tab.profileId,
      );
    }
    if (!mounted || _disposed) return;
    for (final open in _tabManager?.tabsFor(tab.profileId) ?? <BrowserTab>[]) {
      final controller = _controllersByTabId[open.id];
      if (controller == null) continue;
      unawaited(
        controller
            .setMutedSites(_mutedSitesFor(open))
            .catchError((Object _) {}),
      );
    }
    setState(() {});
  }

  /// Chrome's split view toolbar button, while [activeTab] is in a split:
  /// its icon shows which view is active; it opens the split view menu.
  Widget? _splitViewButton(
    BrowserTab activeTab,
    double buttonSize,
    double iconSize,
  ) {
    final split = _tabManager?.splitFor(activeTab.id);
    if (split == null) return null;
    return MenuAnchor(
      useRootOverlay: true,
      menuChildren: splitMenuItems(
        split: split,
        onAction: (action) => _onSplitMenuAction(activeTab.id, action),
      ),
      builder: (context, controller, _) => IconButton(
        key: AppKeys.splitViewButton,
        tooltip: 'Split view',
        icon: SplitViewIcon(
          size: iconSize,
          stacked: split.stacked,
          activeEnd: activeTab.id == split.endId,
        ),
        style: IconButton.styleFrom(
          minimumSize: Size(buttonSize, buttonSize),
          fixedSize: Size(buttonSize, buttonSize),
          padding: EdgeInsets.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        constraints: BoxConstraints.tightFor(
          width: buttonSize,
          height: buttonSize,
        ),
        onPressed: () =>
            controller.isOpen ? controller.close() : controller.open(),
      ),
    );
  }

  /// The page content: the active tab's, or both views of its split, each
  /// in a rounded pane with a mini toolbar, a handle between them that
  /// resizes them. Every tab's content stays built, hidden when not shown,
  /// so a page keeps its state.
  Widget _buildContentArea(
    TabManager tabManager,
    List<BrowserTab> tabs,
    BrowserTab activeTab,
  ) {
    final split = tabManager.splitFor(activeTab.id);
    final theme = Theme.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        const pad = 6.0;
        const gap = 8.0;
        Rect? startRect;
        Rect? endRect;
        Rect? handleRect;
        if (split != null) {
          final inner = Rect.fromLTWH(
            pad,
            pad,
            (size.width - 2 * pad).clamp(0, double.infinity),
            (size.height - 2 * pad).clamp(0, double.infinity),
          );
          if (split.stacked) {
            final startH = ((inner.height - gap) * split.ratio).clamp(
              0.0,
              double.infinity,
            );
            startRect = Rect.fromLTWH(
              inner.left,
              inner.top,
              inner.width,
              startH,
            );
            handleRect = Rect.fromLTWH(
              inner.left,
              startRect.bottom,
              inner.width,
              gap,
            );
            endRect = Rect.fromLTRB(
              inner.left,
              handleRect.bottom,
              inner.right,
              inner.bottom,
            );
          } else {
            final startW = ((inner.width - gap) * split.ratio).clamp(
              0.0,
              double.infinity,
            );
            startRect = Rect.fromLTWH(
              inner.left,
              inner.top,
              startW,
              inner.height,
            );
            handleRect = Rect.fromLTWH(
              startRect.right,
              inner.top,
              gap,
              inner.height,
            );
            endRect = Rect.fromLTRB(
              handleRect.right,
              inner.top,
              inner.right,
              inner.bottom,
            );
          }
        }
        final full = Offset.zero & size;
        return ColoredBox(
          color: split == null ? Colors.transparent : theme.colorScheme.surface,
          child: Stack(
            children: <Widget>[
              for (final tab in tabs)
                () {
                  final inSplit = split?.contains(tab.id) ?? false;
                  final rect = !inSplit
                      ? full
                      : (tab.id == split!.startId ? startRect! : endRect!);
                  return Positioned.fromRect(
                    key: ValueKey<String>('content_${tab.id}'),
                    rect: rect,
                    child: Visibility(
                      visible: tab.id == activeTab.id || inSplit,
                      maintainState: true,
                      child: _SplitPane(
                        key: AppKeys.splitPane(tab.id),
                        inSplit: inSplit,
                        isActive: tab.id == activeTab.id,
                        tab: tab,
                        onActivate: () => tabManager.selectTab(tab.id),
                        onClose: () => _closeTab(tab.id),
                        child: _buildTabContent(tab),
                      ),
                    ),
                  );
                }(),
              if (split != null && handleRect != null)
                Positioned.fromRect(
                  rect: handleRect,
                  child: _SplitResizeHandle(
                    stacked: split.stacked,
                    onDrag: (delta) {
                      final extent = split.stacked
                          ? size.height - 2 * pad - gap
                          : size.width - 2 * pad - gap;
                      if (extent <= 0) return;
                      tabManager.setSplitRatio(
                        activeTab.id,
                        split.ratio + delta / extent,
                      );
                    },
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  void _openFindBar() {
    setState(() => _isFindBarVisible = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _isFindBarVisible) {
        _findFocusNode.requestFocus();
      }
    });
  }

  void _closeFindBar() {
    final active = _tabManager?.activeTab;
    if (active != null && !InternalUrlRouter.isInternalUrl(active.url)) {
      final controller = _controllersByTabId[active.id];
      if (controller != null) {
        try {
          unawaited(controller.clearMatches().catchError((Object _) {}));
        } catch (_) {
          // Controller may already be disposed.
        }
      }
    }
    setState(() {
      _isFindBarVisible = false;
      _findQuery = '';
      if (active != null) {
        _findResultsByTabId.remove(active.id);
      }
    });
    if (mounted && !_disposed) {
      _shellFocusNode.requestFocus();
    }
  }

  void _toggleWindowFullscreen() {
    setState(() {
      _isWindowFullscreen = !_isWindowFullscreen;
      if (!_isWindowFullscreen) {
        final active = _tabManager?.activeTab;
        if (active != null) {
          _fullscreenTabIds.remove(active.id);
        }
      }
    });
    _syncWindowFullscreenPlatform();
  }

  void _handleEscape() {
    if (_isFindBarVisible) {
      _closeFindBar();
      return;
    }
    if (_effectiveFullscreen()) {
      setState(() {
        _isWindowFullscreen = false;
        final active = _tabManager?.activeTab;
        if (active != null) {
          _fullscreenTabIds.remove(active.id);
        }
      });
      _syncWindowFullscreenPlatform();
      return;
    }
    if (_omniboxFocusNode.hasFocus) {
      _shellFocusNode.requestFocus();
    }
  }

  Future<void> _openExtensionsPopover() async {
    final repo = _profileRepo!;
    final extService = _extensionService!;
    final profileId = repo.activeProfileId;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return Dialog(
          key: AppKeys.extensionsMenuPopover,
          insetPadding: const EdgeInsets.all(16),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: StreamBuilder<List<ExtensionRecord>>(
              stream: extService.extensionsStream,
              initialData: extService.installedExtensions,
              builder: (context, snapshot) {
                final extensions = snapshot.data ?? const <ExtensionRecord>[];
                final theme = Theme.of(context);
                return SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: Row(
                          children: <Widget>[
                            const Icon(Icons.extension, size: 20),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Extensions',
                                style: theme.textTheme.titleMedium,
                              ),
                            ),
                            IconButton(
                              tooltip: 'Close',
                              icon: const Icon(Icons.close, size: 18),
                              onPressed: () =>
                                  Navigator.of(dialogContext).pop(),
                            ),
                          ],
                        ),
                      ),
                      const Divider(height: 16),
                      if (extensions.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 12,
                          ),
                          child: Text(
                            'No extensions installed.',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        )
                      else
                        for (final ext in extensions)
                          ListTile(
                            leading: const Icon(Icons.extension, size: 20),
                            title: Text(
                              ext.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(
                              'v${ext.version}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            onTap: () {
                              Navigator.of(dialogContext).pop();
                              _openExtensionPopup(ext);
                            },
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                IconButton(
                                  tooltip: ext.isPinnedFor(profileId)
                                      ? 'Unpin from toolbar'
                                      : 'Pin to toolbar',
                                  icon: Icon(
                                    ext.isPinnedFor(profileId)
                                        ? Icons.push_pin
                                        : Icons.push_pin_outlined,
                                    size: 18,
                                  ),
                                  onPressed: () {
                                    unawaited(
                                      extService.setPinned(
                                        extensionId: ext.id,
                                        profileId: profileId,
                                        pinned: !ext.isPinnedFor(profileId),
                                      ),
                                    );
                                  },
                                ),
                                Switch(
                                  value: ext.isEnabledFor(profileId),
                                  onChanged: (val) {
                                    unawaited(
                                      extService.setEnabled(
                                        extensionId: ext.id,
                                        profileId: profileId,
                                        enabled: val,
                                      ),
                                    );
                                  },
                                ),
                              ],
                            ),
                          ),
                      const Divider(height: 16),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: FilledButton.tonalIcon(
                          icon: const Icon(Icons.settings_outlined),
                          label: const Text('Manage extensions'),
                          onPressed: () {
                            Navigator.of(dialogContext).pop();
                            _openSingletonTab(RbRoutes.extensions);
                          },
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        );
      },
    );
  }

  void _openExtensionPopup(ExtensionRecord ext) {
    final service = _extensionService;
    final active = _tabManager?.activeTab;
    if (service is ExtensionService && active != null) {
      // "When you click the extension": the click lets it run here.
      unawaited(
        service
            .grantOnClick(
              extensionId: ext.id,
              profileId: _profileRepo!.activeProfileId,
              url: active.url,
            )
            .then((granted) {
              if (!granted || !mounted || _disposed) return;
              ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                SnackBar(
                  content: Text('Reload this page to use ${ext.name} on it'),
                  action: SnackBarAction(
                    label: 'Reload',
                    onPressed: () =>
                        unawaited(_controllersByTabId[active.id]?.reload()),
                  ),
                ),
              );
            })
            .catchError((Object _) {}),
      );
    }
    final view = service is ExtensionService
        ? service.actionView(ext, _profileRepo!.activeProfileId, active?.id)
        : null;
    // A disabled action does nothing, as in Chrome.
    if (view != null && !view.enabled) return;
    final popupPath = view == null ? ext.popupPath : view.popupPath;
    if (popupPath == null && service is ExtensionService) {
      unawaited(
        service
            .clickAction(
              extensionId: ext.id,
              profileId: _profileRepo!.activeProfileId,
              appTabId: active?.id,
            )
            .catchError((Object _) {}),
      );
      return;
    }
    _showActionPopup(
      popupPath == ext.popupPath ? ext : ext.copyWith(popupPath: popupPath),
      _profileRepo!.activeProfileId,
    );
  }

  /// Whether an extension's toolbar popup is showing (only one at a time).
  bool _actionPopupOpen = false;

  void _showActionPopup(ExtensionRecord ext, String profileId) {
    if (_actionPopupOpen) return;
    final service = _extensionService;
    if (service is ExtensionService) {
      final view = service.actionView(
        ext,
        profileId,
        _tabManager?.activeTab?.id,
      );
      if (view.popupPath != null && view.popupPath != ext.popupPath) {
        ext = ext.copyWith(popupPath: view.popupPath);
      }
    }
    _actionPopupOpen = true;
    unawaited(
      showExtensionPopup(
        context: context,
        extensionRecord: ext,
        profileId: profileId,
        webViewFactory: _webViewFactory,
        extensionService: _extensionService!,
      ).whenComplete(() => _actionPopupOpen = false),
    );
  }

  Future<void> _openDownloadsBubble() async {
    _isDownloadsDialogOpen = true;
    if (_completedDownloadToast != null) {
      setState(() => _completedDownloadToast = null);
    }
    final repo = _profileRepo!;
    try {
      await showDialog<void>(
        context: context,
        builder: (dialogContext) {
          return Dialog(
            key: AppKeys.downloadsBubble,
            insetPadding: const EdgeInsets.all(16),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: ListenableBuilder(
                listenable: repo,
                builder: (context, _) {
                  final downloads = repo.activeDownloads.take(6).toList();
                  final theme = Theme.of(context);
                  return SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: Row(
                            children: <Widget>[
                              const Icon(Icons.download, size: 20),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'Recent downloads',
                                  style: theme.textTheme.titleMedium,
                                ),
                              ),
                              IconButton(
                                tooltip: 'Close',
                                icon: const Icon(Icons.close, size: 18),
                                onPressed: () =>
                                    Navigator.of(dialogContext).pop(),
                              ),
                            ],
                          ),
                        ),
                        const Divider(height: 16),
                        if (downloads.isEmpty)
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 12,
                            ),
                            child: Text(
                              'No recent downloads.',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          )
                        else
                          for (final dl in downloads)
                            ListTile(
                              leading: Icon(
                                dl.status == DownloadStatus.completed
                                    ? Icons.check_circle_outline
                                    : (dl.status == DownloadStatus.failed
                                          ? Icons.error_outline
                                          : Icons.downloading),
                                size: 20,
                              ),
                              title: Text(
                                dl.fileName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Text(
                                    dl.status == DownloadStatus.failed
                                        ? (dl.errorMessage ?? 'Failed')
                                        : dl.status.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  if (dl.status == DownloadStatus.inProgress ||
                                      dl.status == DownloadStatus.pending)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 4),
                                      child: LinearProgressIndicator(
                                        value:
                                            (dl.totalBytes != null &&
                                                dl.totalBytes! > 0)
                                            ? (dl.bytesReceived /
                                                      dl.totalBytes!)
                                                  .clamp(0.0, 1.0)
                                            : null,
                                      ),
                                    ),
                                ],
                              ),
                              trailing: dl.status == DownloadStatus.inProgress
                                  ? IconButton(
                                      tooltip: 'Cancel download',
                                      icon: const Icon(Icons.close, size: 18),
                                      onPressed: () {
                                        unawaited(
                                          _downloadPort
                                              .cancelDownload(dl.id)
                                              .catchError((Object _) {}),
                                        );
                                        unawaited(
                                          repo.markDownloadCancelled(dl.id),
                                        );
                                      },
                                    )
                                  : (dl.status == DownloadStatus.completed &&
                                            dl.targetUri != null
                                        ? IconButton(
                                            tooltip: 'Open',
                                            icon: const Icon(
                                              Icons.open_in_new,
                                              size: 18,
                                            ),
                                            onPressed: () {
                                              unawaited(
                                                _downloadPort
                                                    .openUri(dl.targetUri!)
                                                    .catchError(
                                                      (Object _) => false,
                                                    ),
                                              );
                                            },
                                          )
                                        : null),
                            ),
                        const Divider(height: 16),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: FilledButton.tonalIcon(
                            icon: const Icon(Icons.folder_open),
                            label: const Text('Show all downloads'),
                            onPressed: () {
                              Navigator.of(dialogContext).pop();
                              _openInternalRoute(RbRoutes.downloads);
                            },
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          );
        },
      );
    } finally {
      _isDownloadsDialogOpen = false;
    }
  }

  /// Chrome's ShowSingletonTab: switch to a tab already showing the
  /// Extensions page (and point it at [url]), or open one.
  void _openSingletonTab(String url) {
    final tabManager = _tabManager;
    if (tabManager == null) return;
    final profileId = _profileRepo!.activeProfileId;
    final kind = InternalUrlRouter.parse(url).kind;
    for (final tab in tabManager.tabsFor(profileId)) {
      if (InternalUrlRouter.isInternalUrl(tab.url) &&
          InternalUrlRouter.parse(tab.url).kind == kind) {
        tabManager.selectTab(tab.id);
        if (InternalUrlRouter.parse(tab.url).canonicalUrl !=
            InternalUrlRouter.parse(url).canonicalUrl) {
          _navigateTab(tab.id, url);
        }
        return;
      }
    }
    tabManager.createTab(url: url, profileId: profileId);
  }

  void _openInNewTab(String url) {
    _tabManager?.createTab(url: url, profileId: _profileRepo!.activeProfileId);
  }

  void _onExtensionInstalled(ExtensionRecord ext) {
    if (!mounted || _disposed) return;
    // After the next frame, so a newly pinned icon is on the toolbar.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _disposed) return;
      final profileId = _profileRepo!.activeProfileId;
      final toolbar = _toolbarAnchorKey.currentContext;
      final box = toolbar?.findRenderObject();
      final top = box is RenderBox && box.hasSize
          ? box.localToGlobal(Offset(0, box.size.height)).dy + 4
          : null;
      // Chrome points the bubble at the extension's icon, or at the
      // Extensions button when it isn't pinned.
      final anchor =
          _centerOfKeyed(toolbar, AppKeys.pinnedExtensionButton(ext.id)) ??
          _centerOfKeyed(toolbar, AppKeys.extensionsMenuButton);
      unawaited(
        showExtensionInstalledBubble(
          context,
          ext,
          pinned: ext.isPinnedFor(profileId),
          top: top,
          anchorX: anchor?.dx,
        ),
      );
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  /// The global centre of the widget keyed [key] under [root], if laid out.
  static Offset? _centerOfKeyed(BuildContext? root, Key key) {
    if (root == null) return null;
    Offset? found;
    void visit(Element e) {
      if (found != null) return;
      if (e.widget.key == key) {
        final box = e.findRenderObject();
        if (box is RenderBox && box.hasSize && box.attached) {
          found = box.localToGlobal(box.size.center(Offset.zero));
          return;
        }
      }
      e.visitChildElements(visit);
    }

    (root as Element).visitChildElements(visit);
    return found;
  }

  void _openExtensionToolbarMenu(ExtensionRecord ext, Offset position) {
    final service = _extensionService;
    final active = _tabManager?.activeTab;
    if (service == null) return;
    unawaited(
      showExtensionToolbarMenu(
        context: context,
        position: position,
        ext: ext,
        service: service,
        profileId: _profileRepo!.activeProfileId,
        pageUrl: active?.url ?? '',
        appTabId: active?.id,
        onOpenNewTab: _openInNewTab,
        onOpenSingleton: _openSingletonTab,
        onReloadPage: () {
          final id = _tabManager?.activeTab?.id;
          if (id != null) unawaited(_controllersByTabId[id]?.reload());
        },
      ),
    );
  }

  void _openInternalRoute(String route) {
    final tabManager = _tabManager!;
    final active = tabManager.activeTab;
    if (active == null) {
      tabManager.createTab(url: route);
      return;
    }
    tabManager.navigateFromOmnibox(
      active.id,
      route,
      searchEngineUrl: _profileRepo!.activeSettings.defaultSearchEngineUrl,
    );
  }

  Future<void> _copyCurrentLink(BrowserTab activeTab) async {
    if (activeTab.url.trim().isEmpty) return;
    await _platformPort.copyToClipboard(activeTab.url);
    if (mounted) {
      _showSnack('Link copied');
    }
  }

  Future<void> _sendToDevices(BrowserTab activeTab) async {
    if (activeTab.url.trim().isEmpty ||
        InternalUrlRouter.isInternalUrl(activeTab.url)) {
      _showSnack('This page cannot be shared');
      return;
    }
    await _platformPort.shareUrl(url: activeTab.url, title: activeTab.title);
  }

  void _execEditCommand(BrowserTab activeTab, WebViewEditCommand command) {
    if (InternalUrlRouter.isInternalUrl(activeTab.url)) return;
    final controller = _controllersByTabId[activeTab.id];
    if (controller == null) return;
    unawaited(controller.execEditCommand(command).catchError((Object _) {}));
  }

  void _printActiveTab(BrowserTab activeTab) {
    if (InternalUrlRouter.isInternalUrl(activeTab.url)) {
      _showSnack('Print is only available for web pages');
      return;
    }
    final controller = _controllersByTabId[activeTab.id];
    if (controller == null) return;
    unawaited(
      controller.printPage(jobName: activeTab.title).catchError((Object _) {}),
    );
  }

  Widget _buildTabContent(BrowserTab tab) {
    if (InternalUrlRouter.isInternalUrl(tab.url)) {
      if (_controllersByTabId.containsKey(tab.id)) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted &&
              !_disposed &&
              _tabManager?.tabById(tab.id) != null &&
              InternalUrlRouter.isInternalUrl(
                _tabManager!.tabById(tab.id)!.url,
              )) {
            _disposeTabController(tab.id);
          }
        });
      }
      return InternalPageHost(
        key: ValueKey<String>('internal_${tab.id}_${tab.profileId}'),
        url: tab.url,
        profileRepository: _profileRepo!,
        isIncognito: tab.isIncognito,
        extensionService: _extensionService,
        downloadPort: _downloadPort,
        platformPort: _platformPort,
        onNavigate: (url) => _navigateTab(tab.id, url),
        onOpenNewTab: (url) =>
            _tabManager!.createTab(url: url, profileId: tab.profileId),
        currentPages: () => <String>[
          for (final open in _tabManager!.tabsFor(tab.profileId))
            if (!open.isIncognito && !InternalUrlRouter.isInternalUrl(open.url))
              open.url,
        ],
        splitViewNewTab: (_) => SplitViewNewTabPage(
          tabs: <BrowserTab>[
            for (final open in _tabManager!.tabsFor(tab.profileId))
              if (open.id != tab.id &&
                  open.isIncognito == tab.isIncognito &&
                  open.url != RbRoutes.splitViewNewTab &&
                  _tabManager!.splitFor(open.id) == null)
                open,
          ],
          onChoose: (chosenId) {
            final service = _extensionService;
            if (service is ExtensionService) {
              service.onTabNewPage(tab.id, closed: true);
            }
            _tabManager!.replaceInSplit(tab.id, chosenId);
          },
          onClose: () => _closeTab(tab.id),
        ),
      );
    }

    _controllerInitialUrlByTabId.putIfAbsent(tab.id, () => tab.url);
    final view = _webViewFactory.buildView(
      key: ValueKey<String>('webview_${tab.id}'),
      params: WebViewCreationParams(
        tabId: tab.id,
        profileId: tab.profileId,
        incognito: tab.isIncognito,
        initialUrl: tab.url,
        userAgent: _effectiveUserAgent(),
        supportsNewWindows: true,
        adoptWindowId: _adoptWindowIdByTabId[tab.id],
        mutedSites: _mutedSitesFor(tab),
      ),
      onControllerCreated: (controller) {
        _adoptWindowIdByTabId.remove(tab.id);
        _onWebViewControllerCreated(tab.id, controller);
      },
    );
    return KeyedSubtree(
      key: _webViewBoxKeys.putIfAbsent(tab.id, GlobalKey.new),
      child: view,
    );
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
      return const Scaffold(
        key: AppKeys.browserShell,
        body: Center(child: CircularProgressIndicator()),
      );
    }
    final activeProfile = repo.activeProfile;
    final settings = repo.activeSettings;
    final tabs = tabManager.activeProfileTabs;
    final activeTab =
        tabManager.activeTab ??
        (tabs.isNotEmpty
            ? tabs.first
            : BrowserTab(
                id: 'fallback',
                profileId: activeProfile.id,
                url: RbRoutes.newTab,
                title: 'New Tab',
              ));

    final platformBrightness = MediaQuery.platformBrightnessOf(context);
    final effectiveBrightness = switch (repo.themeMode) {
      ThemeMode.dark => Brightness.dark,
      ThemeMode.light => Brightness.light,
      ThemeMode.system => platformBrightness,
    };
    final themeData = repo.buildThemeData(effectiveBrightness);

    final activeExtensions = extService.getActiveExtensions(
      profileId: activeTab.profileId,
      url: activeTab.url,
    );
    final siteInfo = TabManager.buildSiteInfo(
      activeTab,
      activeExtensionIds: activeExtensions
          .map((e) => e.id)
          .toList(growable: false),
    );
    final pinnedExtensions = extService.getPinnedExtensions(activeProfile.id);
    final isInternal = InternalUrlRouter.isInternalUrl(activeTab.url);
    final activeController = _controllersByTabId[activeTab.id];
    final activeDownloadCount = repo.activeDownloads
        .where(
          (d) =>
              d.status == DownloadStatus.inProgress ||
              d.status == DownloadStatus.pending,
        )
        .length;
    final isEffectiveFullscreen = _effectiveFullscreen();
    return Theme(
      data: themeData,
      child: BrowserKeyboardShortcuts(
        focusNode: _shellFocusNode,
        onNewTab: () => tabManager.createTab(),
        onCloseTab: () => _closeTab(activeTab.id),
        onFocusOmnibox: () => _omniboxFocusNode.requestFocus(),
        onOpenFind: _openFindBar,
        onReopenClosedTab: () => tabManager.reopenLastClosedTab(),
        onNewIncognitoTab: () => tabManager.createTab(isIncognito: true),
        onToggleBookmarksBar: () {
          unawaited(
            repo.patchSettings(showBookmarksBar: !settings.showBookmarksBar),
          );
        },
        onReload: () {
          if (!isInternal) {
            activeController?.reload();
          }
        },
        onBack: () {
          if (activeTab.canGoBack) activeController?.goBack();
        },
        onForward: () {
          if (activeTab.canGoForward) activeController?.goForward();
        },
        onHardReload: () {
          if (!isInternal) {
            unawaited(activeController?.reloadBypassingCache());
          }
        },
        onToggleFullscreen: _toggleWindowFullscreen,
        onEscape: _handleEscape,
        onPrint: () => _printActiveTab(activeTab),
        onSavePage: () => _saveTabAs(activeTab),
        onViewSource: () => _viewSource(activeTab),
        onReadingMode: () {
          if (activeController != null && !isInternal) {
            unawaited(_openReadingMode(activeTab, activeController));
          }
        },
        child: Scaffold(
          key: AppKeys.browserShell,
          body: SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                if (!isEffectiveFullscreen) ...<Widget>[
                  TabStrip(
                    tabs: tabs,
                    activeTabId: activeTab.id,
                    onSelectTab: tabManager.selectTab,
                    onCloseTab: _closeTab,
                    onMenuOpened: () => _pageKeyboardToMenu(activeTab.id),
                    onMenuClosed: _pageKeyboardFromMenu,
                    onReorderTab: tabManager.reorderTab,
                    onNewTab: () => tabManager.createTab(),
                    onTabMenuAction: _onTabMenuAction,
                    splitFor: tabManager.splitFor,
                    siteMuted: _siteMuted,
                    onSplitMenuAction: _onSplitMenuAction,
                    onSwapIntoSplit: tabManager.swapIntoSplit,
                  ),
                  KeyedSubtree(
                    key: _toolbarAnchorKey,
                    child: BrowserToolbar(
                      activeTab: activeTab,
                      siteInfo: siteInfo,
                      activeProfile: activeProfile,
                      settings: settings,
                      isBookmarked: repo.isBookmarked(activeTab.url),
                      omniboxFocusNode: _omniboxFocusNode,
                      pinnedExtensions: pinnedExtensions,
                      activeDownloadCount: activeDownloadCount,
                      onBack: () {
                        if (activeTab.canGoBack) {
                          activeController?.goBack();
                        }
                      },
                      onForward: () {
                        if (activeTab.canGoForward) {
                          activeController?.goForward();
                        }
                      },
                      onReloadOrStop: () {
                        if (isInternal) return;
                        if (activeTab.isLoading) {
                          activeController?.stopLoading();
                          tabManager.updateTab(activeTab.id, isLoading: false);
                        } else {
                          activeController?.reload();
                        }
                      },
                      onHome: () => _navigateTab(activeTab.id, RbRoutes.newTab),
                      splitViewButton: (buttonSize, iconSize) =>
                          _splitViewButton(activeTab, buttonSize, iconSize),
                      onOmniboxSubmitted: (input) =>
                          _navigateTab(activeTab.id, input),
                      onToggleBookmark: () {
                        unawaited(
                          repo.toggleBookmark(
                            title: activeTab.title,
                            url: activeTab.url,
                            faviconUrl: activeTab.faviconUrl,
                          ),
                        );
                      },
                      onManageExtensions: () =>
                          _openSingletonTab(RbRoutes.extensions),
                      onOpenPageInfoLink: (url) =>
                          InternalUrlRouter.isInternalUrl(url)
                          ? _openSingletonTab(url)
                          : tabManager.createTab(url: url),
                      onOpenExtensionPopup: _openExtensionPopup,
                      onOpenExtensionsMenu: _openExtensionsPopover,
                      onExtensionContextMenu: _openExtensionToolbarMenu,
                      actionViewFor: extService is ExtensionService
                          ? (ext) => extService.actionView(
                              ext,
                              activeProfile.id,
                              activeTab.id,
                            )
                          : null,
                      actionChanges: extService is ExtensionService
                          ? extService.actions
                          : null,
                      onOpenDownloadsBubble: _openDownloadsBubble,
                      onOpenProfilePopover: () {
                        unawaited(
                          showProfilePopover(
                            context: context,
                            profileRepository: repo,
                            tabManager: tabManager,
                            extensionService: extService,
                          ),
                        );
                      },
                      buildBrowserMenu: (compact) => BrowserMenu(
                        compact: compact,
                        canPrint: !isInternal && activeController != null,
                        canShareOrSave:
                            !isInternal && activeTab.url.trim().isNotEmpty,
                        showBookmarksBar: settings.showBookmarksBar,
                        desktopUserAgent: settings.desktopUserAgent,
                        onNewTab: () => tabManager.createTab(),
                        onNewIncognitoTab: () =>
                            tabManager.createTab(isIncognito: true),
                        onOpenInternalRoute: _openInternalRoute,
                        onManageExtensions: () =>
                            _openSingletonTab(RbRoutes.extensions),
                        onVisitWebStore: () =>
                            _openInNewTab(BrowserMenu.webStoreUrl),
                        onToggleBookmarksBar: () {
                          unawaited(
                            repo.patchSettings(
                              showBookmarksBar: !settings.showBookmarksBar,
                            ),
                          );
                        },
                        onToggleDesktopSite: () {
                          unawaited(
                            repo.patchSettings(
                              desktopUserAgent: !settings.desktopUserAgent,
                            ),
                          );
                        },
                        onSavePageAs: () => _saveTabAs(activeTab),
                        onInstallPageAsApp: () {
                          unawaited(
                            showInstallPageAsAppDialog(
                              context: context,
                              profileRepository: repo,
                              platformPort: _platformPort,
                              currentUrl: activeTab.url,
                              currentTitle: activeTab.title,
                              faviconUrl: activeTab.faviconUrl,
                              faviconBase64: activeTab.faviconBase64,
                            ),
                          );
                        },
                        onCreateShortcut: () {
                          unawaited(
                            showCreateShortcutDialog(
                              context: context,
                              profileRepository: repo,
                              platformPort: _platformPort,
                              currentUrl: activeTab.url,
                              currentTitle: activeTab.title,
                              faviconUrl: activeTab.faviconUrl,
                              faviconBase64: activeTab.faviconBase64,
                            ),
                          );
                        },
                        onCopyLink: () =>
                            unawaited(_copyCurrentLink(activeTab)),
                        onSendToDevices: () =>
                            unawaited(_sendToDevices(activeTab)),
                        onCreateQrCode: () => _showQrCodeFor(activeTab),
                        onFind: _openFindBar,
                        onPrint: () => _printActiveTab(activeTab),
                        onCut: () =>
                            _execEditCommand(activeTab, WebViewEditCommand.cut),
                        onCopy: () => _execEditCommand(
                          activeTab,
                          WebViewEditCommand.copy,
                        ),
                        onPaste: () => _execEditCommand(
                          activeTab,
                          WebViewEditCommand.paste,
                        ),
                      ),
                    ),
                  ),
                  if (settings.showBookmarksBar)
                    BookmarksBar(
                      bookmarks: repo.activeBookmarksBar,
                      onOpenBookmark: (url) => _navigateTab(activeTab.id, url),
                      onOpenBookmarksManager: () =>
                          _openInternalRoute(RbRoutes.bookmarks),
                    ),
                ],
                if (activeTab.isLoading)
                  LinearProgressIndicator(
                    minHeight: 2,
                    value: activeTab.progress > 0 && activeTab.progress < 1
                        ? activeTab.progress
                        : null,
                  ),
                if (_isFindBarVisible)
                  FindBar(
                    focusNode: _findFocusNode,
                    findResult: _findResultsByTabId[activeTab.id],
                    canSearch: !isInternal && activeController != null,
                    onQueryChanged: (query) {
                      _findQuery = query;
                      if (!isInternal && activeController != null) {
                        unawaited(
                          activeController
                              .findAllAsync(query)
                              .catchError((Object _) {}),
                        );
                      }
                    },
                    onClearMatches: () {
                      _findQuery = '';
                      if (!isInternal && activeController != null) {
                        unawaited(
                          activeController.clearMatches().catchError(
                            (Object _) {},
                          ),
                        );
                      }
                      setState(() {
                        _findResultsByTabId.remove(activeTab.id);
                      });
                    },
                    onPrevious: () {
                      if (!isInternal &&
                          activeController != null &&
                          _findQuery.isNotEmpty) {
                        unawaited(
                          activeController
                              .findNext(forward: false)
                              .catchError((Object _) {}),
                        );
                      }
                    },
                    onNext: () {
                      if (!isInternal &&
                          activeController != null &&
                          _findQuery.isNotEmpty) {
                        unawaited(
                          activeController
                              .findNext(forward: true)
                              .catchError((Object _) {}),
                        );
                      }
                    },
                    onClose: _closeFindBar,
                  ),
                Expanded(
                  child: Stack(
                    children: <Widget>[
                      if (tabs.isNotEmpty)
                        Positioned.fill(
                          child: _buildContentArea(tabManager, tabs, activeTab),
                        ),
                      if (_completedDownloadToast != null &&
                          !_isDownloadsDialogOpen)
                        Positioned(
                          right: 12,
                          top: 8,
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth: (MediaQuery.sizeOf(context).width - 24)
                                  .clamp(180.0, 340.0),
                            ),
                            child: Card(
                              key: AppKeys.downloadsBubble,
                              elevation: 4,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 8,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: <Widget>[
                                    const Icon(Icons.download_done, size: 20),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: <Widget>[
                                          const Text(
                                            'Download complete',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontWeight: FontWeight.w600,
                                              fontSize: 12,
                                            ),
                                          ),
                                          Text(
                                            _completedDownloadToast!.fileName,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 12,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    if (_completedDownloadToast!.targetUri !=
                                        null)
                                      TextButton(
                                        onPressed: () {
                                          final uri = _completedDownloadToast!
                                              .targetUri!;
                                          unawaited(
                                            _downloadPort
                                                .openUri(uri)
                                                .catchError(
                                                  (Object _) => false,
                                                ),
                                          );
                                        },
                                        child: const Text('Open'),
                                      ),
                                    IconButton(
                                      tooltip: 'Dismiss',
                                      icon: const Icon(Icons.close, size: 16),
                                      constraints:
                                          const BoxConstraints.tightFor(
                                            width: 28,
                                            height: 28,
                                          ),
                                      padding: EdgeInsets.zero,
                                      onPressed: () {
                                        setState(
                                          () => _completedDownloadToast = null,
                                        );
                                      },
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _BrowserExtensionTabDelegate implements ExtensionTabDelegate {
  _BrowserExtensionTabDelegate({
    required this.tabManager,
    required this.controllerLookup,
  });

  final TabManager tabManager;
  final WebViewControllerPort? Function(String tabId) controllerLookup;

  int _numericId(String tabId) => tabId.hashCode & 0x7FFFFFFF;

  Map<String, dynamic> _serializeTab(BrowserTab tab, String? activeTabId) {
    return <String, dynamic>{
      'id': _numericId(tab.id),
      'url': tab.url,
      'title': tab.title,
      'active': tab.id == activeTabId,
      'pinned': tab.isPinned,
      'incognito': tab.isIncognito,
    };
  }

  @override
  Future<List<Map<String, dynamic>>> queryTabs(
    String profileId,
    Map<String, dynamic> queryInfo,
  ) async {
    final tabs = tabManager.tabsFor(profileId);
    final activeId = tabManager.activeProfileId == profileId
        ? tabManager.activeTabId
        : null;
    final wantActive = queryInfo['active'] as bool?;
    final wantPinned = queryInfo['pinned'] as bool?;
    final wantIncognito = queryInfo['incognito'] as bool?;

    return tabs
        .where((t) {
          if (wantActive != null && (t.id == activeId) != wantActive) {
            return false;
          }
          if (wantPinned != null && t.isPinned != wantPinned) return false;
          if (wantIncognito != null && t.isIncognito != wantIncognito) {
            return false;
          }
          return true;
        })
        .map((t) => _serializeTab(t, activeId))
        .toList(growable: false);
  }

  @override
  Future<Map<String, dynamic>> createTab(
    String profileId,
    Map<String, dynamic> createProperties,
  ) async {
    final tab = tabManager.createTab(
      url: createProperties['url'] as String?,
      isPinned: createProperties['pinned'] as bool? ?? false,
      activate: createProperties['active'] as bool? ?? true,
      profileId: profileId,
    );
    return _serializeTab(tab, tabManager.activeTabId);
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
      target = tabManager.activeTab;
    } else {
      for (final t in tabs) {
        if (_numericId(t.id) == tabId) {
          target = t;
          break;
        }
      }
    }
    if (target == null) return null;
    final nextUrl = updateProperties['url'] as String?;
    if (nextUrl != null && nextUrl.trim().isNotEmpty) {
      final res = tabManager.navigateFromOmnibox(target.id, nextUrl);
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
    final refreshed = tabManager.tabById(target.id) ?? target;
    return _serializeTab(refreshed, tabManager.activeTabId);
  }

  @override
  Future<Map<String, dynamic>?> getCurrentTab(String profileId) async {
    final active = tabManager.activeProfileId == profileId
        ? tabManager.activeTab
        : tabManager.tabsFor(profileId).firstOrNull;
    if (active == null) return null;
    return _serializeTab(active, tabManager.activeTabId);
  }

  @override
  Future<dynamic> sendTabMessage(
    String profileId,
    int tabId,
    dynamic message,
    String extensionId,
  ) async {
    for (final t in tabManager.tabsFor(profileId)) {
      if (_numericId(t.id) == tabId) {
        final controller = controllerLookup(t.id);
        if (controller != null) {
          return controller.evaluateJavascript(
            'window.__rogueOnMessage && window.__rogueOnMessage(${message.toString()})',
          );
        }
      }
    }
    return null;
  }

  @override
  Future<Map<String, dynamic>?> describeTab(
    String profileId,
    String appTabId,
  ) async {
    final tab = tabManager.tabById(appTabId);
    if (tab == null || tab.profileId != profileId) return null;
    return _serializeTab(tab, tabManager.activeTabId);
  }

  @override
  Future<bool> removeTab(String profileId, int tabId) async {
    for (final t in tabManager.tabsFor(profileId)) {
      if (_numericId(t.id) == tabId) return tabManager.closeTab(t.id) != null;
    }
    return false;
  }

  @override
  WebViewControllerPort? controllerForTab(String profileId, int tabId) {
    for (final t in tabManager.tabsFor(profileId)) {
      if (_numericId(t.id) == tabId) return controllerLookup(t.id);
    }
    return null;
  }

  @override
  int? extensionTabIdFor(String appTabId) =>
      tabManager.tabById(appTabId) == null ? null : _numericId(appTabId);
}

/// What Rogue's page menu does, for one tab.
class _PageMenuActions implements PageContextMenuActions {
  _PageMenuActions(
    this._shell,
    this._tab,
    this._controller,
    this._language,
    this._selection,
    this._editable,
  );

  final _BrowserShellState _shell;
  final BrowserTab _tab;
  final WebViewControllerPort _controller;
  final String _language;
  final String _selection;
  final bool _editable;

  @override
  void copy(String text) {
    unawaited(Clipboard.setData(ClipboardData(text: text)));
  }

  @override
  void copyLinkToHighlight(String link) {
    unawaited(Clipboard.setData(ClipboardData(text: link)));
    _shell._showSnack('Link copied');
  }

  @override
  void search(String text) {
    final engine =
        _shell._profileRepo?.activeSettings.defaultSearchEngineUrl ??
        kDefaultSearchEngineUrl;
    _shell._openFromPageMenu(_tab, searchUrlFor(engine, text));
  }

  @override
  void print() => _shell._printActiveTab(_tab);

  @override
  void openReadingMode() {
    unawaited(_shell._openReadingMode(_tab, _controller));
  }

  @override
  void translate(String text) {
    _shell._openFromPageMenu(_tab, translateUrlFor(text, _language));
  }

  @override
  void clickExtensionItem(PageMenuExtensionItem item) {
    final service = _shell._extensionService;
    if (service is! ExtensionService) return;
    unawaited(
      service
          .clickPageMenuItem(
            extensionId: item.extensionId,
            profileId: _tab.profileId,
            itemKey: item.itemKey,
            appTabId: _tab.id,
            pageUrl: _tab.url,
            selectionText: _selection,
            editable: _editable,
          )
          .catchError((Object _) {}),
    );
  }

  @override
  void editKey(PageEditKey key) {
    unawaited(_controller.sendEditKey(key).catchError((Object _) {}));
  }

  @override
  void share(String text) {
    unawaited(
      _shell._platformPort.shareUrl(url: text.trim()).then(
        (_) {},
        onError: (Object _) {},
      ),
    );
  }

  @override
  void back() {
    if (_tab.canGoBack) unawaited(_controller.goBack());
  }

  @override
  void forward() {
    if (_tab.canGoForward) unawaited(_controller.goForward());
  }

  @override
  void reload() => unawaited(_controller.reload());

  @override
  void saveAs() => _shell._saveTabAs(_tab);

  @override
  void cast() {
    unawaited(
      _shell._platformPort.openCastSettings().then((opened) {
        if (!opened) _shell._showSnack('Casting isn’t available');
      }, onError: (Object _) {}),
    );
  }

  @override
  void searchTabWithImage() {
    unawaited(_shell._searchTabWithImage(_tab, _controller));
  }

  @override
  void createQrCode() => _shell._showQrCodeFor(_tab);

  @override
  void translatePage() {
    unawaited(
      _controller
          .loadUrl(translatePageUrlFor(_tab.url, _language))
          .catchError((Object _) {}),
    );
  }

  @override
  void viewSource() => _shell._viewSource(_tab);

  @override
  void inspect() {
    _shell._showSnack('Developer tools aren’t in Rogue Browser yet');
  }
}

/// A tab's content. In a split it sits in a rounded pane, outlined (more
/// strongly when active), with Chrome's mini toolbar at its bottom corner;
/// a press in an inactive pane makes its tab active. The widget tree is the
/// same in and out of a split, so the page is never rebuilt.
class _SplitPane extends StatelessWidget {
  const _SplitPane({
    super.key,
    required this.inSplit,
    required this.isActive,
    required this.tab,
    required this.onActivate,
    required this.onClose,
    required this.child,
  });

  final bool inSplit;
  final bool isActive;
  final BrowserTab tab;
  final VoidCallback onActivate;
  final VoidCallback onClose;
  final Widget child;

  static const double _radius = 8;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) {
        if (inSplit && !isActive) onActivate();
      },
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          ClipRRect(
            borderRadius: BorderRadius.circular(inSplit ? _radius : 0),
            clipBehavior: inSplit ? Clip.antiAlias : Clip.none,
            child: child,
          ),
          IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(_radius),
                border: inSplit
                    ? Border.all(
                        color: isActive
                            ? theme.colorScheme.primary
                            : theme.colorScheme.outlineVariant,
                        width: isActive ? 2 : 1,
                      )
                    : null,
              ),
            ),
          ),
          if (inSplit)
            Positioned(
              right: 0,
              bottom: 0,
              child: ClipRRect(
                borderRadius: const BorderRadius.only(
                  bottomRight: Radius.circular(_radius),
                ),
                child: SplitPaneMiniToolbar(
                  tab: tab,
                  isActive: isActive,
                  onClose: onClose,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// The gap between a split's views: dragging it resizes them.
class _SplitResizeHandle extends StatelessWidget {
  const _SplitResizeHandle({required this.stacked, required this.onDrag});

  final bool stacked;
  final ValueChanged<double> onDrag;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return MouseRegion(
      cursor: stacked
          ? SystemMouseCursors.resizeRow
          : SystemMouseCursors.resizeColumn,
      child: GestureDetector(
        key: AppKeys.splitResizeHandle,
        behavior: HitTestBehavior.opaque,
        onHorizontalDragUpdate: stacked
            ? null
            : (details) => onDrag(details.delta.dx),
        onVerticalDragUpdate: stacked
            ? (details) => onDrag(details.delta.dy)
            : null,
        child: Center(
          child: Container(
            width: stacked ? 32 : 4,
            height: stacked ? 4 : 32,
            decoration: BoxDecoration(
              color: theme.colorScheme.outline,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ),
      ),
    );
  }
}
