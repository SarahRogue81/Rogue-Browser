import 'dart:async';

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
import '../../extensions/extension_service.dart';
import '../../native/method_channel_downloads.dart';
import '../../native/method_channel_platform.dart';
import '../../native/method_channel_webview.dart';
import '../../routing/internal_url_router.dart';
import '../../state/persistence_store.dart';
import '../../state/profile_repository.dart';
import '../cws_dialogs.dart';
import 'pwa_title_bar.dart';

const String _kMobileUserAgent =
    'Mozilla/5.0 (Linux; Android 17; Pixel) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/136.0.0.0 Mobile Safari/537.36';

/// Standalone PWA window shell compatible with `RoguePwaApp` in `lib/main.dart`.
class PwaShell extends StatefulWidget {
  const PwaShell({
    super.key,
    required this.appId,
    required this.initialUrl,
    required this.title,
    required this.profileId,
    this.profileRepository,
    this.webViewFactory,
    this.downloadPort,
    this.platformPort,
    this.extensionService,
    this.persistenceStore,
    this.onUninstalled,
  });

  final String appId;
  final String initialUrl;
  final String title;
  final String profileId;
  final ProfileRepository? profileRepository;
  final WebViewFactory? webViewFactory;
  final DownloadPlatformPort? downloadPort;
  final PlatformIntegrationPort? platformPort;
  final ExtensionServicePort? extensionService;
  final PersistenceStore? persistenceStore;
  final VoidCallback? onUninstalled;

  @override
  State<PwaShell> createState() => _PwaShellState();
}

class _PwaShellState extends State<PwaShell> {
  late final WebViewFactory _webViewFactory;
  late final PlatformIntegrationPort _platformPort;
  late final DownloadPlatformPort _downloadPort;
  late final bool _ownsDownloadPort;

  ProfileRepository? _profileRepo;
  bool _ownsProfileRepo = false;
  ExtensionServicePort? _extensionService;
  bool _ownsExtensionService = false;

  bool _initialized = false;
  bool _disposed = false;
  WebViewControllerPort? _controller;
  StreamSubscription<WebViewEvent>? _controllerEventSub;
  StreamSubscription<DownloadItem>? _completedDownloadSub;
  StreamSubscription<List<ExtensionRecord>>? _extensionsSub;

  late String _currentUrl;
  late String _currentTitle;
  String? _faviconBase64;
  bool _isLoading = false;
  double _progress = 0.0;
  bool _isWindowFullscreen = false;
  bool _isHtmlFullscreen = false;
  // ignore: unused_field
  MediaState _mediaState = const MediaState();

  bool _isFindVisible = false;
  String _findQuery = '';
  FindResult _findResult = const FindResult(
    activeMatchOrdinal: 0,
    numberOfMatches: 0,
  );

  final TextEditingController _findController = TextEditingController();
  final FocusNode _findFocusNode = FocusNode();
  final FocusNode _shellFocusNode = FocusNode();
  final GlobalKey<ScaffoldMessengerState> _scaffoldMessengerKey =
      GlobalKey<ScaffoldMessengerState>();

  String? _lastUserAgent;
  int _downloadCounter = 0;

  @override
  void initState() {
    super.initState();
    _currentUrl = widget.initialUrl;
    _currentTitle = widget.title;

    _webViewFactory =
        widget.webViewFactory ?? const MethodChannelWebViewFactory();
    _platformPort = widget.platformPort ?? MethodChannelPlatformIntegration();
    _ownsDownloadPort = widget.downloadPort == null;
    _downloadPort = widget.downloadPort ?? MethodChannelDownloadPlatform();

    final injectedRepo = widget.profileRepository;
    final injectedExt = widget.extensionService;
    if (injectedRepo != null &&
        injectedRepo.isInitialized &&
        injectedExt != null) {
      _profileRepo = injectedRepo;
      _ownsProfileRepo = false;
      _extensionService = injectedExt;
      _ownsExtensionService = false;
      _attachServiceListeners();
      _initialized = true;
      unawaited(injectedExt.initialize().catchError((_) {}));
      unawaited(injectedExt.syncNative(widget.profileId).catchError((_) {}));
    } else {
      unawaited(_initialize());
    }
  }

  Future<void> _initialize() async {
    final store = await _resolvePersistenceStore();
    if (!mounted || _disposed) return;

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
      return;
    }
    _profileRepo = repo;
    _ownsProfileRepo = ownsRepo;

    final extService =
        widget.extensionService ??
        ExtensionService(
          persistenceStore: store,
          platformPort: _platformPort,
          // Workers run in the browser's engine only.
          hostBackgrounds: false,
        );
    final ownsExt = widget.extensionService == null;
    try {
      await extService.initialize();
      await extService.syncNative(widget.profileId);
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

    _attachServiceListeners();
    if (mounted) {
      setState(() {
        _initialized = true;
      });
    }
  }

  void _attachServiceListeners() {
    final repo = _profileRepo!;
    final extService = _extensionService!;
    _lastUserAgent = _effectiveUserAgent(_activeSettings());
    repo.addListener(_onProfileRepoChanged);
    _completedDownloadSub?.cancel();
    _completedDownloadSub = repo.completedDownloadNotifications.listen(
      _onDownloadCompletedNotification,
    );
    _extensionsSub?.cancel();
    _extensionsSub = extService.extensionsStream.listen((_) {
      if (mounted && !_disposed) {
        setState(() {});
      }
    });
  }

  Future<PersistenceStore> _resolvePersistenceStore() async {
    if (widget.persistenceStore != null) {
      return widget.persistenceStore!;
    }
    try {
      return await FilePersistenceStore.fromPlatformPort(_platformPort);
    } on MissingPluginException {
      return InMemoryPersistenceStore();
    } on PlatformException {
      return InMemoryPersistenceStore();
    } on StateError {
      return InMemoryPersistenceStore();
    }
  }

  UserProfile _effectiveProfile() {
    final repo = _profileRepo!;
    return repo.profileById(widget.profileId) ?? repo.activeProfile;
  }

  AppSettings _activeSettings() => _effectiveProfile().settings;

  String _effectiveUserAgent(AppSettings settings) {
    if (!settings.desktopUserAgent) {
      return _kMobileUserAgent;
    }
    final custom = settings.customUserAgent.trim();
    return custom.isEmpty ? kDefaultDesktopUserAgent : custom;
  }

  PwaApp _resolvePwaApp() {
    final existing = _profileRepo!.findPwaAppById(
      widget.appId,
      profileId: widget.profileId,
    );
    if (existing != null) {
      return existing;
    }
    final parsed = Uri.tryParse(widget.initialUrl);
    final scopeUrl = (parsed != null && parsed.hasScheme && parsed.host.isNotEmpty)
        ? '${parsed.scheme}://${parsed.host}/'
        : widget.initialUrl;
    return PwaApp(
      id: widget.appId,
      profileId: widget.profileId,
      name: widget.title,
      startUrl: widget.initialUrl,
      scopeUrl: scopeUrl,
      installedAt: DateTime.now().toUtc(),
    );
  }

  bool get _effectiveFullscreen => _isWindowFullscreen || _isHtmlFullscreen;

  void _onProfileRepoChanged() {
    if (!mounted || _disposed || !_initialized) return;
    final ua = _effectiveUserAgent(_activeSettings());
    if (_lastUserAgent != ua) {
      _lastUserAgent = ua;
      final controller = _controller;
      if (controller != null) {
        unawaited(controller.setUserAgent(ua).catchError((_) {}));
      }
    }
    setState(() {});
  }

  void _showSnackBar(String message) {
    final messenger =
        _scaffoldMessengerKey.currentState ?? ScaffoldMessenger.maybeOf(context);
    messenger?.showSnackBar(SnackBar(content: Text(message)));
  }

  void _onDownloadCompletedNotification(DownloadItem item) {
    if (!mounted || _disposed || !_initialized) return;
    final ownerId = _effectiveProfile().id;
    if (item.profileId != widget.profileId && item.profileId != ownerId) {
      return;
    }
    _showSnackBar('Downloaded ${item.fileName}');
  }

  void _onWebViewControllerCreated(WebViewControllerPort controller) {
    if (!mounted || _disposed) {
      unawaited(controller.dispose().catchError((_) {}));
      return;
    }
    _controllerEventSub?.cancel();
    final previous = _controller;
    if (previous != null && !identical(previous, controller)) {
      unawaited(previous.dispose().catchError((_) {}));
    }
    _controller = controller;
    _controllerEventSub = controller.events.listen(
      (event) {
        if (!mounted || _disposed) return;
        _handleWebViewEvent(controller, event);
      },
      onError: (Object _) {},
    );
    setState(() {});
  }

  void _handleWebViewEvent(
    WebViewControllerPort controller,
    WebViewEvent event,
  ) {
    switch (event) {
      // An installed app's window keeps WebView's own menu.
      case PageContextMenuEvent():
      case BrowserShortcutEvent():
        break;
      case PageStartedEvent():
        setState(() {
          _currentUrl = event.url;
          _isLoading = true;
          _progress = 0.1;
        });
      case PageFinishedEvent():
        setState(() {
          _currentUrl = event.url;
          _isLoading = false;
          _progress = 1.0;
          if (event.title != null && event.title!.trim().isNotEmpty) {
            _currentTitle = event.title!.trim();
          }
        });
      case ProgressChangedEvent():
        setState(() {
          _progress = (event.progress / 100.0).clamp(0.0, 1.0);
          _isLoading = event.progress < 100;
        });
      case TitleChangedEvent():
        if (event.title.trim().isNotEmpty) {
          setState(() {
            _currentTitle = event.title.trim();
          });
        }
      case FaviconChangedEvent():
        if (event.faviconBase64 != null) {
          setState(() {
            _faviconBase64 = event.faviconBase64;
          });
        }
      case FindResultEvent():
        setState(() {
          _findResult = event.result;
        });
      case DownloadRequestedEvent():
        unawaited(_handleDownloadRequested(event));
      case CwsInstallRequestedEvent():
        unawaited(_handleCwsInstallRequested(event));
      case CwsApiCallEvent():
        unawaited(_handleCwsApiCall(controller, event));
      case ExtensionApiCallEvent():
        unawaited(_handleExtensionApiCall(controller, event));
      case FullscreenChangedEvent():
        setState(() {
          _isHtmlFullscreen = event.isFullscreen;
        });
        unawaited(
          _platformPort.setFullscreen(_effectiveFullscreen).catchError((_) {}),
        );
      case MediaStateChangedEvent():
        setState(() {
          _mediaState = event.state;
        });
      // A PWA's view doesn't open new windows (see supportsNewWindows).
      case CreateWindowEvent():
      case CloseWindowEvent():
      case ExtensionPageSizeEvent():
        break;
      case ExtensionMenuItemClickedEvent():
        final extService = _extensionService;
        if (extService is ExtensionService) {
          unawaited(
            extService
                .clickPageMenuItem(
                  extensionId: event.extensionId,
                  profileId: widget.profileId,
                  itemKey: event.itemKey,
                  pageUrl: event.pageUrl,
                  selectionText: event.selectionText,
                  editable: event.editable,
                )
                .catchError((Object _) {}),
          );
        }
      case HttpAuthRequestEvent():
        unawaited(answerHttpAuth(context, controller, event));
    }
  }

  Future<void> _handleDownloadRequested(DownloadRequestedEvent event) async {
    final repo = _profileRepo;
    if (repo == null || !mounted || _disposed) return;

    final fileName = _resolveDownloadFilename(event);
    final mimeType =
        (event.mimeType != null && event.mimeType!.trim().isNotEmpty)
        ? event.mimeType!.trim()
        : 'application/octet-stream';
    final settings = _activeSettings();

    String? targetFileUri;
    String? treeUri;
    if (settings.askBeforeDownloading) {
      targetFileUri = await _downloadPort.pickSaveFileUri(
        suggestedFileName: fileName,
        mimeType: mimeType,
      );
      if (targetFileUri == null || !mounted || _disposed) {
        return;
      }
    } else {
      treeUri = settings.downloadTreeUri;
    }

    final targetProfileId = repo.profileById(widget.profileId) != null
        ? widget.profileId
        : repo.activeProfileId;
    final downloadId =
        'pwa_dl_${DateTime.now().microsecondsSinceEpoch}_${++_downloadCounter}';
    final item = await _downloadPort.startDownload(
      downloadId: downloadId,
      profileId: targetProfileId,
      url: event.url,
      fileName: fileName,
      mimeType: mimeType,
      treeUri: treeUri,
      targetFileUri: targetFileUri,
      headers: event.userAgent != null
          ? <String, String>{'User-Agent': event.userAgent!}
          : null,
    );
    if (!mounted || _disposed) return;
    await repo.upsertDownload(item);
  }

  Future<void> _handleCwsInstallRequested(
    CwsInstallRequestedEvent event,
  ) async {
    final extService = _extensionService;
    if (extService == null || !mounted || _disposed) return;

    final originUrl = (event.pageUrl != null && event.pageUrl!.trim().isNotEmpty)
        ? event.pageUrl!.trim()
        : _currentUrl;
    final parsed = Uri.tryParse(originUrl);
    final host = parsed?.host.toLowerCase() ?? '';
    final isCwsOrigin =
        parsed != null &&
        parsed.scheme.toLowerCase() == 'https' &&
        (host == 'chromewebstore.google.com' || host == 'chrome.google.com');
    if (!isCwsOrigin) {
      if (!mounted || _disposed) return;
      _showSnackBar(
        'Extension installs are only allowed from the Chrome Web Store.',
      );
      return;
    }

    final result = await extService.installFromCws(
      extensionId: event.extensionId,
      crxUrl: event.crxUrl,
      profileId: widget.profileId,
    );
    if (!mounted || _disposed) return;
    final message = result.success
        ? 'Installed ${result.extension?.name ?? event.extensionId}'
        : (result.errorMessage ?? 'Failed to install extension');
    _showSnackBar(message);
  }

  CwsStoreApi? _cwsStoreApi;

  /// The Chrome Web Store's install / remove buttons (see [CwsStoreApi]).
  Future<void> _handleCwsApiCall(
    WebViewControllerPort controller,
    CwsApiCallEvent event,
  ) async {
    final extService = _extensionService;
    if (extService == null || !mounted || _disposed) return;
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
          profileId: widget.profileId,
          incognito: false,
        );
      } on CwsApiError catch (e) {
        error = e.message;
      } catch (e) {
        error = e.toString();
      }
      if (mounted && !_disposed && event.method == 'completeInstall') {
        _showSnackBar(
          error ?? '${(result as Map?)?['name'] ?? 'Extension'} has been added',
        );
      }
    }
    if (!mounted || _disposed) return;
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
    WebViewControllerPort controller,
    ExtensionApiCallEvent event,
  ) async {
    final extService = _extensionService;
    if (extService == null || !mounted || _disposed) return;

    dynamic result;
    Object? apiError;
    var succeeded = false;
    try {
      result = await extService.handleJsApiCall(
        extensionId: event.extensionId,
        profileId: widget.profileId,
        namespace: event.namespace,
        method: event.method,
        args: event.args,
        callerUrl: event.pageUrl ?? _currentUrl,
      );
      succeeded = true;
    } catch (e) {
      apiError = e;
    }
    if (!mounted || _disposed || !identical(_controller, controller)) {
      return;
    }
    try {
      if (succeeded) {
        await controller.respondExtensionMessage(
          event.requestId,
          result: result,
        );
      } else {
        await controller.respondExtensionMessage(
          event.requestId,
          error: apiError.toString(),
        );
      }
    } catch (_) {
      // Controller may already be disposed.
    }
  }

  void _openFindBar() {
    setState(() {
      _isFindVisible = true;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _findFocusNode.requestFocus();
      }
    });
  }

  void _closeFindBar() {
    setState(() {
      _isFindVisible = false;
      _findQuery = '';
      _findResult = const FindResult(activeMatchOrdinal: 0, numberOfMatches: 0);
    });
    _findController.clear();
    final controller = _controller;
    if (controller != null && !InternalUrlRouter.isInternalUrl(_currentUrl)) {
      unawaited(controller.clearMatches().catchError((_) {}));
    }
    _shellFocusNode.requestFocus();
  }

  void _onFindQueryChanged(String query) {
    setState(() {
      _findQuery = query;
      if (query.isEmpty) {
        _findResult = const FindResult(
          activeMatchOrdinal: 0,
          numberOfMatches: 0,
        );
      }
    });
    final controller = _controller;
    if (controller == null || InternalUrlRouter.isInternalUrl(_currentUrl)) {
      return;
    }
    if (query.isEmpty) {
      unawaited(controller.clearMatches().catchError((_) {}));
    } else {
      unawaited(controller.findAllAsync(query).catchError((_) {}));
    }
  }

  void _onFindNext(bool forward) {
    final controller = _controller;
    if (controller == null || InternalUrlRouter.isInternalUrl(_currentUrl)) {
      return;
    }
    if (_findQuery.isEmpty && _findResult.numberOfMatches <= 0) {
      return;
    }
    unawaited(controller.findNext(forward: forward).catchError((_) {}));
  }

  void _handleEscapeKey() {
    if (_isFindVisible) {
      _closeFindBar();
      return;
    }
    if (_isWindowFullscreen || _isHtmlFullscreen) {
      setState(() {
        _isWindowFullscreen = false;
        _isHtmlFullscreen = false;
      });
      unawaited(_platformPort.setFullscreen(false).catchError((_) {}));
    }
  }

  void _toggleFullscreenShortcut() {
    setState(() {
      _isWindowFullscreen = !_isWindowFullscreen;
    });
    unawaited(
      _platformPort.setFullscreen(_effectiveFullscreen).catchError((_) {}),
    );
  }

  void _cleanupOwnedResources() {
    if (_ownsProfileRepo) {
      _profileRepo?.dispose();
      _ownsProfileRepo = false;
    }
    _profileRepo = null;
    final extService = _extensionService;
    if (_ownsExtensionService && extService is ExtensionService) {
      unawaited(extService.dispose().catchError((Object _) {}));
      _ownsExtensionService = false;
    }
    _extensionService = null;
    final dlPort = _downloadPort;
    if (_ownsDownloadPort && dlPort is MethodChannelDownloadPlatform) {
      unawaited(dlPort.dispose().catchError((Object _) {}));
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _profileRepo?.removeListener(_onProfileRepoChanged);
    unawaited(_completedDownloadSub?.cancel().catchError((Object _) {}));
    unawaited(_extensionsSub?.cancel().catchError((Object _) {}));
    unawaited(_controllerEventSub?.cancel().catchError((Object _) {}));
    final controller = _controller;
    _controller = null;
    if (controller != null) {
      unawaited(controller.dispose().catchError((_) {}));
    }

    _findController.dispose();
    _findFocusNode.dispose();
    _shellFocusNode.dispose();

    _cleanupOwnedResources();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final repo = _profileRepo;
    final extService = _extensionService;
    if (!_initialized || repo == null || extService == null) {
      return const Scaffold(
        key: AppKeys.pwaShell,
        body: Center(child: CircularProgressIndicator()),
      );
    }

    final app = _resolvePwaApp();
    final profile = _effectiveProfile();
    final settings = profile.settings;
    final platformBrightness = MediaQuery.platformBrightnessOf(context);
    final brightness = switch (settings.themeMode) {
      AppThemeMode.light => Brightness.light,
      AppThemeMode.dark => Brightness.dark,
      AppThemeMode.system => platformBrightness,
    };
    final themeData = repo.buildThemeData(
      brightness,
      seedColor: app.themeColorValue != null
          ? Color(app.themeColorValue!)
          : Color(profile.avatarColorValue),
    );

    return Theme(
      data: themeData,
      child: ScaffoldMessenger(
        key: _scaffoldMessengerKey,
        child: CallbackShortcuts(
          bindings: <ShortcutActivator, VoidCallback>{
            const SingleActivator(LogicalKeyboardKey.keyF, control: true):
                _openFindBar,
            const SingleActivator(LogicalKeyboardKey.escape): _handleEscapeKey,
            const SingleActivator(LogicalKeyboardKey.f11):
                _toggleFullscreenShortcut,
          },
          child: Focus(
            focusNode: _shellFocusNode,
            autofocus: true,
            child: Scaffold(
              key: AppKeys.pwaShell,
              body: SafeArea(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    if (!_effectiveFullscreen)
                      PwaTitleBar(
                        app: app,
                        currentUrl: _currentUrl,
                        currentTitle: _currentTitle,
                        profileId: widget.profileId,
                        faviconBase64: _faviconBase64,
                        controller: _controller,
                        webViewFactory: _webViewFactory,
                        extensionService: extService,
                        platformPort: _platformPort,
                        profileRepository: repo,
                        onOpenFind: _openFindBar,
                        onUninstalled: widget.onUninstalled,
                      ),
                    if (_isLoading)
                      LinearProgressIndicator(
                        value: _progress > 0 && _progress < 1
                            ? _progress
                            : null,
                        minHeight: 2,
                      ),
                    if (_isFindVisible)
                      _PwaFindBar(
                        controller: _findController,
                        focusNode: _findFocusNode,
                        result: _findResult,
                        onChanged: _onFindQueryChanged,
                        onPrevious: () => _onFindNext(false),
                        onNext: () => _onFindNext(true),
                        onClose: _closeFindBar,
                      ),
                    Expanded(
                      child: _webViewFactory.buildView(
                        key: ValueKey<String>('pwa_webview_${widget.appId}'),
                        params: WebViewCreationParams(
                          tabId: 'pwa_${widget.appId}',
                          profileId: widget.profileId,
                          incognito: false,
                          initialUrl: widget.initialUrl,
                          userAgent: _effectiveUserAgent(settings),
                          isPwa: true,
                        ),
                        onControllerCreated: _onWebViewControllerCreated,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  static String _resolveDownloadFilename(DownloadRequestedEvent event) {
    final suggested = event.suggestedFilename?.trim();
    if (suggested != null && suggested.isNotEmpty) {
      return suggested;
    }
    final disposition = event.contentDisposition;
    if (disposition != null && disposition.isNotEmpty) {
      final match = RegExp(
        r'''filename\*?=(?:UTF-8'')?"?([^";\r\n]+)"?''',
        caseSensitive: false,
      ).firstMatch(disposition);
      final parsedName = match?.group(1)?.trim();
      if (parsedName != null && parsedName.isNotEmpty) {
        return parsedName;
      }
    }
    final uri = Uri.tryParse(event.url);
    if (uri != null && uri.pathSegments.isNotEmpty) {
      final last = uri.pathSegments.last.trim();
      if (last.isNotEmpty) {
        return last;
      }
    }
    return 'download';
  }
}

class _PwaFindBar extends StatelessWidget {
  const _PwaFindBar({
    required this.controller,
    required this.focusNode,
    required this.result,
    required this.onChanged,
    required this.onPrevious,
    required this.onNext,
    required this.onClose,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final FindResult result;
  final ValueChanged<String> onChanged;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final matchCountText = result.numberOfMatches <= 0
        ? '0/0'
        : '${(result.activeMatchOrdinal + 1).clamp(1, result.numberOfMatches)}/${result.numberOfMatches}';

    return Material(
      key: AppKeys.findBar,
      color: theme.colorScheme.surfaceContainerHigh,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: TextField(
                    key: AppKeys.findBarField,
                    controller: controller,
                    focusNode: focusNode,
                    maxLines: 1,
                    textInputAction: TextInputAction.search,
                    decoration: const InputDecoration(
                      hintText: 'Find in page',
                      isDense: true,
                      border: OutlineInputBorder(),
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                    ),
                    onChanged: onChanged,
                    onSubmitted: (_) => onNext(),
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  matchCountText,
                  key: AppKeys.findBarMatchCount,
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(width: 2),
                IconButton(
                  key: AppKeys.findBarPreviousButton,
                  tooltip: 'Previous match',
                  icon: const Icon(Icons.keyboard_arrow_up, size: 18),
                  constraints: const BoxConstraints.tightFor(
                    width: 28,
                    height: 28,
                  ),
                  padding: EdgeInsets.zero,
                  visualDensity: VisualDensity.compact,
                  onPressed: onPrevious,
                ),
                IconButton(
                  key: AppKeys.findBarNextButton,
                  tooltip: 'Next match',
                  icon: const Icon(Icons.keyboard_arrow_down, size: 18),
                  constraints: const BoxConstraints.tightFor(
                    width: 28,
                    height: 28,
                  ),
                  padding: EdgeInsets.zero,
                  visualDensity: VisualDensity.compact,
                  onPressed: onNext,
                ),
                IconButton(
                  key: AppKeys.findBarCloseButton,
                  tooltip: 'Close find bar',
                  icon: const Icon(Icons.close, size: 18),
                  constraints: const BoxConstraints.tightFor(
                    width: 28,
                    height: 28,
                  ),
                  padding: EdgeInsets.zero,
                  visualDensity: VisualDensity.compact,
                  onPressed: onClose,
                ),
              ],
            ),
          ),
          const Divider(height: 1),
        ],
      ),
    );
  }
}
