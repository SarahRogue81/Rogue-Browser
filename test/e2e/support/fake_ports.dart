import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:rogue_browser/src/contracts/download_port.dart';
import 'package:rogue_browser/src/contracts/extension_port.dart';
import 'package:rogue_browser/src/contracts/models.dart';
import 'package:rogue_browser/src/contracts/persistence_port.dart';
import 'package:rogue_browser/src/contracts/platform_port.dart';
import 'package:rogue_browser/src/contracts/webview_port.dart';

import '../../fixtures/e2e/crx3_fixture_builder.dart';

/// Recorded invocation against a fake service port or controller.
class RecordedPortCall {
  const RecordedPortCall(
    this.method, [
    this.arguments = const <String, dynamic>{},
  ]);

  final String method;
  final Map<String, dynamic> arguments;
}

/// In-memory [PersistenceStore] exposing raw string storage for corruption/restart tests.
class FakePersistenceStore implements PersistenceStore {
  final Map<String, String> rawStorage = <String, String>{};
  final List<RecordedPortCall> calls = <RecordedPortCall>[];

  void setRawJsonString(String key, String raw) {
    rawStorage[key] = raw;
  }

  String? getRawJsonString(String key) => rawStorage[key];

  void clear() {
    rawStorage.clear();
  }

  @override
  Future<Map<String, dynamic>?> readJson(String key) async {
    calls.add(RecordedPortCall('readJson', <String, dynamic>{'key': key}));
    final raw = rawStorage[key];
    if (raw == null) return null;
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      return null;
    }
    if (decoded is Map<String, dynamic>) {
      return decoded;
    }
    if (decoded is Map) {
      return Map<String, dynamic>.from(decoded);
    }
    return null;
  }

  @override
  Future<void> writeJson(String key, Map<String, dynamic> value) async {
    calls.add(
      RecordedPortCall('writeJson', <String, dynamic>{
        'key': key,
        'value': value,
      }),
    );
    rawStorage[key] = jsonEncode(value);
  }

  @override
  Future<void> deleteKey(String key) async {
    calls.add(RecordedPortCall('deleteKey', <String, dynamic>{'key': key}));
    rawStorage.remove(key);
  }

  @override
  Future<List<String>> listKeys({String? prefix}) async {
    calls.add(
      RecordedPortCall('listKeys', <String, dynamic>{'prefix': prefix}),
    );
    final keys =
        rawStorage.keys
            .where((k) => prefix == null || k.startsWith(prefix))
            .toList()
          ..sort();
    return keys;
  }
}

/// Metadata for a [FakeWebViewController] created by [FakeWebViewFactory].
class FakeWebViewCreation {
  const FakeWebViewCreation({
    required this.viewId,
    required this.params,
    required this.controller,
  });

  final int viewId;
  final WebViewCreationParams params;
  final FakeWebViewController controller;
}

class FakeProfileContextUpdate {
  const FakeProfileContextUpdate({
    required this.profileId,
    required this.incognito,
  });

  final String profileId;
  final bool incognito;
}

class FakeExtensionMessageResponse {
  const FakeExtensionMessageResponse({
    required this.requestId,
    this.result,
    this.error,
  });

  final String requestId;
  final dynamic result;
  final String? error;
}

/// Fake [WebViewControllerPort] recording all calls and exposing event emitters.
class FakeWebViewController implements WebViewControllerPort {
  FakeWebViewController({required this.viewId, required this.creationParams}) {
    // Mirrors RogueWebViewController.kt, which loads a non-blank initialUrl
    // on creation without an explicit loadUrl call from Dart.
    final initial = creationParams.initialUrl.trim();
    if (initial.isNotEmpty && initial != 'about:blank') {
      loadedUrls.add(initial);
      loadedHeaders.add(null);
    }
  }

  @override
  final int viewId;

  final WebViewCreationParams creationParams;

  final StreamController<WebViewEvent> _eventsController =
      StreamController<WebViewEvent>.broadcast();

  final List<RecordedPortCall> calls = <RecordedPortCall>[];
  final List<String> loadedUrls = <String>[];
  final List<Map<String, String>?> loadedHeaders = <Map<String, String>?>[];
  final List<String> evaluatedScripts = <String>[];
  final List<String> userAgents = <String>[];
  final List<FakeProfileContextUpdate> profileContexts =
      <FakeProfileContextUpdate>[];
  final List<String> findQueries = <String>[];
  final List<bool> findNextDirections = <bool>[];
  final List<String?> printJobs = <String?>[];
  final List<WebViewEditCommand> editCommands = <WebViewEditCommand>[];
  final List<String> savedArchivePaths = <String>[];
  final List<FakeExtensionMessageResponse> extensionResponses =
      <FakeExtensionMessageResponse>[];

  int reloadCount = 0;
  int stopLoadingCount = 0;
  int goBackCount = 0;
  int goForwardCount = 0;
  int clearMatchesCount = 0;
  int captureHtmlCount = 0;
  int enterPipCount = 0;
  bool isDisposed = false;

  /// False once the hosting platform-view widget is unmounted (e.g. a
  /// closed extension popup), mirroring native view teardown.
  bool isMounted = true;

  Future<String?> Function(String script)? onEvaluateJavascript;
  Future<String?> Function(String filePath)? onSaveWebArchive;
  String? captureHtmlResponse =
      '<!DOCTYPE html><html><head><title>Rogue Captured</title></head><body>Rogue Captured</body></html>';
  bool enterPipResponse = true;

  @override
  Stream<WebViewEvent> get events => _eventsController.stream;

  void emitEvent(WebViewEvent event) {
    if (!_eventsController.isClosed) {
      _eventsController.add(event);
    }
  }

  void emitPageStarted(String url) => emitEvent(PageStartedEvent(url));

  void emitPageFinished(
    String url, {
    String? title,
    bool? canGoBack,
    bool? canGoForward,
  }) {
    emitEvent(
      PageFinishedEvent(
        url,
        title: title,
        canGoBack: canGoBack,
        canGoForward: canGoForward,
      ),
    );
  }

  void emitProgressChanged(int progress) =>
      emitEvent(ProgressChangedEvent(progress));

  void emitTitleChanged(String title) => emitEvent(TitleChangedEvent(title));

  void emitFaviconChanged({String? faviconUrl, String? faviconBase64}) {
    emitEvent(
      FaviconChangedEvent(faviconUrl: faviconUrl, faviconBase64: faviconBase64),
    );
  }

  void emitFindResult(FindResult result) => emitEvent(FindResultEvent(result));

  void emitDownloadRequested({
    required String url,
    String? suggestedFilename,
    String? mimeType,
    String? contentDisposition,
    int? contentLength,
    String? userAgent,
  }) {
    emitEvent(
      DownloadRequestedEvent(
        url: url,
        suggestedFilename: suggestedFilename,
        mimeType: mimeType,
        contentDisposition: contentDisposition,
        contentLength: contentLength,
        userAgent: userAgent,
      ),
    );
  }

  void emitCwsInstallRequested({
    required String extensionId,
    String? crxUrl,
    String? pageUrl,
  }) {
    emitEvent(
      CwsInstallRequestedEvent(
        extensionId: extensionId,
        crxUrl: crxUrl,
        pageUrl: pageUrl,
      ),
    );
  }

  void emitExtensionApiCall({
    required String requestId,
    required String extensionId,
    required String namespace,
    required String method,
    Map<String, dynamic> args = const <String, dynamic>{},
    String? pageUrl,
  }) {
    emitEvent(
      ExtensionApiCallEvent(
        requestId: requestId,
        extensionId: extensionId,
        namespace: namespace,
        method: method,
        args: args,
        pageUrl: pageUrl,
      ),
    );
  }

  void emitFullscreenChanged(bool isFullscreen) =>
      emitEvent(FullscreenChangedEvent(isFullscreen));

  void emitMediaStateChanged(MediaState state) =>
      emitEvent(MediaStateChangedEvent(state));

  @override
  Future<void> loadUrl(String url, {Map<String, String>? headers}) async {
    calls.add(
      RecordedPortCall('loadUrl', <String, dynamic>{
        'url': url,
        'headers': headers,
      }),
    );
    loadedUrls.add(url);
    loadedHeaders.add(headers);
  }

  @override
  Future<void> reload() async {
    calls.add(const RecordedPortCall('reload'));
    reloadCount++;
  }

  @override
  Future<void> stopLoading() async {
    calls.add(const RecordedPortCall('stopLoading'));
    stopLoadingCount++;
  }

  @override
  Future<void> goBack() async {
    calls.add(const RecordedPortCall('goBack'));
    goBackCount++;
  }

  @override
  Future<void> goForward() async {
    calls.add(const RecordedPortCall('goForward'));
    goForwardCount++;
  }

  @override
  Future<String?> evaluateJavascript(String script) async {
    calls.add(
      RecordedPortCall('evaluateJavascript', <String, dynamic>{
        'script': script,
      }),
    );
    evaluatedScripts.add(script);
    if (onEvaluateJavascript != null) {
      return onEvaluateJavascript!(script);
    }
    return null;
  }

  @override
  Future<void> setUserAgent(String userAgent) async {
    calls.add(
      RecordedPortCall('setUserAgent', <String, dynamic>{
        'userAgent': userAgent,
      }),
    );
    userAgents.add(userAgent);
  }

  @override
  Future<void> setProfileContext(
    String profileId, {
    bool incognito = false,
  }) async {
    calls.add(
      RecordedPortCall('setProfileContext', <String, dynamic>{
        'profileId': profileId,
        'incognito': incognito,
      }),
    );
    profileContexts.add(
      FakeProfileContextUpdate(profileId: profileId, incognito: incognito),
    );
  }

  @override
  Future<void> findAllAsync(String query) async {
    calls.add(
      RecordedPortCall('findAllAsync', <String, dynamic>{'query': query}),
    );
    findQueries.add(query);
  }

  @override
  Future<void> findNext({bool forward = true}) async {
    calls.add(
      RecordedPortCall('findNext', <String, dynamic>{'forward': forward}),
    );
    findNextDirections.add(forward);
  }

  @override
  Future<void> clearMatches() async {
    calls.add(const RecordedPortCall('clearMatches'));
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

  final List<List<String>> mutedSitesCalls = <List<String>>[];

  @override
  Future<void> setMutedSites(List<String> sites) async =>
      mutedSitesCalls.add(sites);

  @override
  Future<void> reloadBypassingCache() async {}

  @override
  Future<void> printPage({String? jobName}) async {
    calls.add(
      RecordedPortCall('printPage', <String, dynamic>{'jobName': jobName}),
    );
    printJobs.add(jobName);
  }

  @override
  Future<void> execEditCommand(WebViewEditCommand command) async {
    calls.add(
      RecordedPortCall('execEditCommand', <String, dynamic>{
        'command': command.name,
      }),
    );
    editCommands.add(command);
  }

  @override
  Future<String?> saveWebArchive(String filePath) async {
    calls.add(
      RecordedPortCall('saveWebArchive', <String, dynamic>{
        'filePath': filePath,
      }),
    );
    savedArchivePaths.add(filePath);
    if (onSaveWebArchive != null) {
      return onSaveWebArchive!(filePath);
    }
    return filePath;
  }

  @override
  Future<String?> captureHtml() async {
    calls.add(const RecordedPortCall('captureHtml'));
    captureHtmlCount++;
    return captureHtmlResponse;
  }

  @override
  Future<bool> enterPip() async {
    calls.add(const RecordedPortCall('enterPip'));
    enterPipCount++;
    return enterPipResponse;
  }

  /// Answers dispatchExtensionMessage calls; null by default.
  Future<String?> Function(String extensionId, String messageJson)?
      onDispatchExtensionMessage;

  @override
  Future<String?> dispatchExtensionMessage(
    String extensionId,
    String messageJson,
  ) async {
    calls.add(
      RecordedPortCall('dispatchExtensionMessage', <String, dynamic>{
        'extensionId': extensionId,
        'messageJson': messageJson,
      }),
    );
    if (onDispatchExtensionMessage != null) {
      return onDispatchExtensionMessage!(extensionId, messageJson);
    }
    return null;
  }

  /// CWS answers sent back to the page.
  final List<({String requestId, Object? result, String? error})>
      cwsResponses = <({String requestId, Object? result, String? error})>[];

  @override
  Future<void> injectExtensionCss({
    required String extensionId,
    List<String> files = const <String>[],
    String? css,
    String origin = 'AUTHOR',
    bool remove = false,
  }) async {
    calls.add(
      RecordedPortCall('injectExtensionCss', <String, dynamic>{
        'extensionId': extensionId,
        'files': files,
        'css': css,
        'origin': origin,
        'remove': remove,
      }),
    );
  }

  @override
  Future<String?> executeExtensionScript({
    required String extensionId,
    List<String> files = const <String>[],
    String? func,
    String argsJson = '[]',
    String world = 'ISOLATED',
  }) async {
    calls.add(
      RecordedPortCall('executeExtensionScript', <String, dynamic>{
        'extensionId': extensionId,
        'files': files,
        'func': func,
        'args': argsJson,
        'world': world,
      }),
    );
    return 'null';
  }

  @override
  Future<void> respondHttpAuth(
    String requestId, {
    String? username,
    String? password,
  }) async {
    // Never records the password.
    calls.add(
      RecordedPortCall('respondHttpAuth', <String, dynamic>{
        'requestId': requestId,
        'signedIn': username != null && password != null,
      }),
    );
  }

  @override
  Future<void> respondCwsCall(
    String requestId, {
    Object? result,
    String? error,
  }) async {
    calls.add(
      RecordedPortCall('respondCwsCall', <String, dynamic>{
        'requestId': requestId,
        'result': result,
        'error': error,
      }),
    );
    cwsResponses.add((requestId: requestId, result: result, error: error));
  }

  @override
  Future<void> respondExtensionMessage(
    String requestId, {
    dynamic result,
    String? error,
  }) async {
    calls.add(
      RecordedPortCall('respondExtensionMessage', <String, dynamic>{
        'requestId': requestId,
        'result': result,
        'error': error,
      }),
    );
    extensionResponses.add(
      FakeExtensionMessageResponse(
        requestId: requestId,
        result: result,
        error: error,
      ),
    );
  }

  @override
  Future<void> dispose() async {
    calls.add(const RecordedPortCall('dispose'));
    isDisposed = true;
    await _eventsController.close();
  }
}

/// Fake [WebViewFactory] allocating [FakeWebViewController] safely in `initState`.
class FakeWebViewFactory implements WebViewFactory {
  /// URL schemes whose initial load completes immediately after creation
  /// (emitting onPageStarted + onPageFinished), like the native
  /// ExtensionAssetServer serving local `chrome-extension://` files.
  /// Network pages still require tests to emit lifecycle events explicitly.
  final Set<String> autoFinishSchemes = <String>{'chrome-extension'};

  int _nextViewId = 1;
  final List<FakeWebViewCreation> creations = <FakeWebViewCreation>[];
  final Map<int, FakeWebViewController> controllersById =
      <int, FakeWebViewController>{};

  List<FakeWebViewController> get controllers =>
      creations.map((c) => c.controller).toList(growable: false);

  /// Most recently created controller whose view is still mounted.
  FakeWebViewController? get latestController {
    for (final creation in creations.reversed) {
      final c = creation.controller;
      if (c.isMounted && !c.isDisposed) return c;
    }
    return null;
  }

  FakeWebViewController? controllerForTab(String tabId) {
    for (final creation in creations.reversed) {
      if (creation.params.tabId == tabId) {
        return creation.controller;
      }
    }
    return null;
  }

  FakeWebViewController _allocateController(WebViewCreationParams params) {
    final id = _nextViewId++;
    final controller = FakeWebViewController(
      viewId: id,
      creationParams: params,
    );
    creations.add(
      FakeWebViewCreation(viewId: id, params: params, controller: controller),
    );
    controllersById[id] = controller;
    return controller;
  }

  @override
  Widget buildView({
    Key? key,
    required WebViewCreationParams params,
    required void Function(WebViewControllerPort controller)
    onControllerCreated,
  }) {
    return _FakeWebViewSurface(
      key: key,
      factory: this,
      params: params,
      onControllerCreated: onControllerCreated,
    );
  }

  Future<void> disposeAll() async {
    for (final controller in controllersById.values) {
      if (!controller.isDisposed) {
        await controller.dispose();
      }
    }
  }
}

class _FakeWebViewSurface extends StatefulWidget {
  const _FakeWebViewSurface({
    super.key,
    required this.factory,
    required this.params,
    required this.onControllerCreated,
  });

  final FakeWebViewFactory factory;
  final WebViewCreationParams params;
  final void Function(WebViewControllerPort controller) onControllerCreated;

  @override
  State<_FakeWebViewSurface> createState() => _FakeWebViewSurfaceState();
}

class _FakeWebViewSurfaceState extends State<_FakeWebViewSurface> {
  late final FakeWebViewController _controller;

  @override
  void initState() {
    super.initState();
    _controller = widget.factory._allocateController(widget.params);
    scheduleMicrotask(() {
      if (!mounted) return;
      widget.onControllerCreated(_controller);
      final initialUrl = widget.params.initialUrl;
      final scheme = Uri.tryParse(initialUrl)?.scheme.toLowerCase();
      if (scheme != null && widget.factory.autoFinishSchemes.contains(scheme)) {
        _controller.emitPageStarted(initialUrl);
        _controller.emitPageFinished(initialUrl);
      }
    });
  }

  @override
  void dispose() {
    _controller.isMounted = false;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return const SizedBox.expand();
  }
}

class FakeStartDownloadCall {
  const FakeStartDownloadCall({
    required this.downloadId,
    required this.profileId,
    required this.url,
    required this.fileName,
    required this.mimeType,
    this.treeUri,
    this.targetFileUri,
    this.headers,
  });

  final String downloadId;
  final String profileId;
  final String url;
  final String fileName;
  final String mimeType;
  final String? treeUri;
  final String? targetFileUri;
  final Map<String, String>? headers;
}

class FakeSaveLocalFileCall {
  const FakeSaveLocalFileCall({
    required this.localPath,
    required this.fileName,
    required this.mimeType,
    this.treeUri,
    this.targetFileUri,
  });

  final String localPath;
  final String fileName;
  final String mimeType;
  final String? treeUri;
  final String? targetFileUri;
}

class FakeSaveBytesCall {
  const FakeSaveBytesCall({
    required this.bytes,
    required this.fileName,
    required this.mimeType,
    this.treeUri,
    this.targetFileUri,
  });

  final Uint8List bytes;
  final String fileName;
  final String mimeType;
  final String? treeUri;
  final String? targetFileUri;
}

/// Fake [DownloadPlatformPort] with configurable SAF responses & event emitters.
class FakeDownloadPlatformPort implements DownloadPlatformPort {
  final StreamController<DownloadPlatformEvent> _eventsController =
      StreamController<DownloadPlatformEvent>.broadcast();

  final List<RecordedPortCall> calls = <RecordedPortCall>[];
  final List<FakeStartDownloadCall> startedDownloads =
      <FakeStartDownloadCall>[];
  final List<String> cancelledDownloadIds = <String>[];
  final List<FakeSaveLocalFileCall> savedLocalFiles = <FakeSaveLocalFileCall>[];
  final List<FakeSaveBytesCall> savedBytesRecords = <FakeSaveBytesCall>[];
  final List<String> openedUris = <String>[];

  int pickDownloadTreeUriCalls = 0;
  int pickSaveFileUriCalls = 0;

  SafTreeSelection? nextTreeSelection = const SafTreeSelection(
    treeUri: 'content://com.android.externalstorage.documents/tree/primary%3ADownload',
    displayName: 'Download',
  );
  SafTreeSelection? persistedTreeSelection;
  String? nextSaveFileUri =
      'content://com.android.externalstorage.documents/document/picked-file';
  bool openUriResult = true;

  Future<String?> Function({
    required String localPath,
    required String fileName,
    required String mimeType,
    String? treeUri,
    String? targetFileUri,
  })?
  onSaveLocalFileToSaf;

  Future<String?> Function({
    required Uint8List bytes,
    required String fileName,
    required String mimeType,
    String? treeUri,
    String? targetFileUri,
  })?
  onSaveBytesToSaf;

  @override
  Stream<DownloadPlatformEvent> get events => _eventsController.stream;

  void emitEvent(DownloadPlatformEvent event) {
    if (!_eventsController.isClosed) {
      _eventsController.add(event);
    }
  }

  void emitProgress({
    required String downloadId,
    required int bytesReceived,
    int? totalBytes,
  }) {
    emitEvent(
      DownloadProgressEvent(
        downloadId: downloadId,
        bytesReceived: bytesReceived,
        totalBytes: totalBytes,
      ),
    );
  }

  void emitCompleted({
    required String downloadId,
    required String targetUri,
    required String fileName,
    int? totalBytes,
  }) {
    emitEvent(
      DownloadCompletedEvent(
        downloadId: downloadId,
        targetUri: targetUri,
        fileName: fileName,
        totalBytes: totalBytes,
      ),
    );
  }

  void emitFailed({required String downloadId, required String errorMessage}) {
    emitEvent(
      DownloadFailedEvent(downloadId: downloadId, errorMessage: errorMessage),
    );
  }

  @override
  Future<SafTreeSelection?> pickDownloadTreeUri() async {
    pickDownloadTreeUriCalls++;
    calls.add(const RecordedPortCall('pickDownloadTreeUri'));
    if (nextTreeSelection != null) {
      persistedTreeSelection = nextTreeSelection;
    }
    return nextTreeSelection;
  }

  @override
  Future<SafTreeSelection?> getPersistedTreeUri() async {
    calls.add(const RecordedPortCall('getPersistedTreeUri'));
    return persistedTreeSelection;
  }

  @override
  Future<String?> pickSaveFileUri({
    required String suggestedFileName,
    required String mimeType,
  }) async {
    pickSaveFileUriCalls++;
    calls.add(
      RecordedPortCall('pickSaveFileUri', <String, dynamic>{
        'suggestedFileName': suggestedFileName,
        'mimeType': mimeType,
      }),
    );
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
    calls.add(
      RecordedPortCall('startDownload', <String, dynamic>{
        'downloadId': downloadId,
        'profileId': profileId,
        'url': url,
        'fileName': fileName,
        'mimeType': mimeType,
        'treeUri': treeUri,
        'targetFileUri': targetFileUri,
        'headers': headers,
      }),
    );
    startedDownloads.add(
      FakeStartDownloadCall(
        downloadId: downloadId,
        profileId: profileId,
        url: url,
        fileName: fileName,
        mimeType: mimeType,
        treeUri: treeUri,
        targetFileUri: targetFileUri,
        headers: headers,
      ),
    );
    return DownloadItem(
      id: downloadId,
      profileId: profileId,
      url: url,
      fileName: fileName,
      mimeType: mimeType,
      targetUri:
          targetFileUri ??
          (treeUri != null
              ? '$treeUri/$fileName'
              : 'content://rogue/saf/$fileName'),
      status: DownloadStatus.inProgress,
      startedAt: DateTime.now().toUtc(),
    );
  }

  @override
  Future<void> cancelDownload(String downloadId) async {
    calls.add(
      RecordedPortCall('cancelDownload', <String, dynamic>{
        'downloadId': downloadId,
      }),
    );
    cancelledDownloadIds.add(downloadId);
  }

  @override
  Future<String?> saveLocalFileToSaf({
    required String localPath,
    required String fileName,
    required String mimeType,
    String? treeUri,
    String? targetFileUri,
  }) async {
    calls.add(
      RecordedPortCall('saveLocalFileToSaf', <String, dynamic>{
        'localPath': localPath,
        'fileName': fileName,
        'mimeType': mimeType,
        'treeUri': treeUri,
        'targetFileUri': targetFileUri,
      }),
    );
    savedLocalFiles.add(
      FakeSaveLocalFileCall(
        localPath: localPath,
        fileName: fileName,
        mimeType: mimeType,
        treeUri: treeUri,
        targetFileUri: targetFileUri,
      ),
    );
    if (onSaveLocalFileToSaf != null) {
      return onSaveLocalFileToSaf!(
        localPath: localPath,
        fileName: fileName,
        mimeType: mimeType,
        treeUri: treeUri,
        targetFileUri: targetFileUri,
      );
    }
    return targetFileUri ??
        (treeUri != null
            ? '$treeUri/$fileName'
            : 'content://rogue/saf/$fileName');
  }

  @override
  Future<String?> saveBytesToSaf({
    required Uint8List bytes,
    required String fileName,
    required String mimeType,
    String? treeUri,
    String? targetFileUri,
  }) async {
    calls.add(
      RecordedPortCall('saveBytesToSaf', <String, dynamic>{
        'byteLength': bytes.length,
        'fileName': fileName,
        'mimeType': mimeType,
        'treeUri': treeUri,
        'targetFileUri': targetFileUri,
      }),
    );
    savedBytesRecords.add(
      FakeSaveBytesCall(
        bytes: bytes,
        fileName: fileName,
        mimeType: mimeType,
        treeUri: treeUri,
        targetFileUri: targetFileUri,
      ),
    );
    if (onSaveBytesToSaf != null) {
      return onSaveBytesToSaf!(
        bytes: bytes,
        fileName: fileName,
        mimeType: mimeType,
        treeUri: treeUri,
        targetFileUri: targetFileUri,
      );
    }
    return targetFileUri ??
        (treeUri != null
            ? '$treeUri/$fileName'
            : 'content://rogue/saf/$fileName');
  }

  @override
  Future<bool> openUri(String uri) async {
    calls.add(RecordedPortCall('openUri', <String, dynamic>{'uri': uri}));
    openedUris.add(uri);
    return openUriResult;
  }

  Future<void> dispose() async {
    await _eventsController.close();
  }
}

class FakeShareUrlCall {
  const FakeShareUrlCall({required this.url, this.title});

  final String url;
  final String? title;
}

class FakePinShortcutCall {
  const FakePinShortcutCall({
    required this.id,
    required this.label,
    required this.url,
    required this.profileId,
    required this.openAsWindow,
    this.iconPngBytes,
  });

  final String id;
  final String label;
  final String url;
  final String profileId;
  final bool openAsWindow;
  final Uint8List? iconPngBytes;
}

class FakeOpenInMainBrowserCall {
  const FakeOpenInMainBrowserCall({required this.url, this.profileId});

  final String url;
  final String? profileId;
}

/// Fake [PlatformIntegrationPort] providing isolated scratch directories and call logs.
class FakePlatformIntegrationPort implements PlatformIntegrationPort {
  FakePlatformIntegrationPort({
    required this.directories,
    this.initialLaunchParams = const InitialLaunchParams(),
  });

  final AppDirectories directories;
  InitialLaunchParams initialLaunchParams;

  bool shareUrlResult = true;
  bool pinShortcutResult = true;
  bool launchPwaWindowResult = true;
  bool openInMainBrowserResult = true;
  bool isFullscreen = false;
  String? clipboardText;

  final List<RecordedPortCall> calls = <RecordedPortCall>[];
  final List<FakeShareUrlCall> sharedUrls = <FakeShareUrlCall>[];
  final List<FakePinShortcutCall> pinnedShortcuts = <FakePinShortcutCall>[];
  final List<PwaApp> launchedPwaApps = <PwaApp>[];
  final List<FakeOpenInMainBrowserCall> openedInMainBrowserRequests =
      <FakeOpenInMainBrowserCall>[];
  final List<bool> fullscreenHistory = <bool>[];
  final List<String> clipboardWrites = <String>[];

  @override
  Future<AppDirectories> getAppDirectories() async {
    calls.add(const RecordedPortCall('getAppDirectories'));
    return directories;
  }

  @override
  Future<bool> shareUrl({required String url, String? title}) async {
    calls.add(
      RecordedPortCall('shareUrl', <String, dynamic>{
        'url': url,
        'title': title,
      }),
    );
    sharedUrls.add(FakeShareUrlCall(url: url, title: title));
    return shareUrlResult;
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
    calls.add(
      RecordedPortCall('pinShortcut', <String, dynamic>{
        'id': id,
        'label': label,
        'url': url,
        'profileId': profileId,
        'openAsWindow': openAsWindow,
        'iconByteLength': iconPngBytes?.length,
      }),
    );
    pinnedShortcuts.add(
      FakePinShortcutCall(
        id: id,
        label: label,
        url: url,
        profileId: profileId,
        openAsWindow: openAsWindow,
        iconPngBytes: iconPngBytes,
      ),
    );
    return pinShortcutResult;
  }

  @override
  Future<bool> launchPwaWindow(PwaApp app) async {
    calls.add(
      RecordedPortCall('launchPwaWindow', <String, dynamic>{
        'app': app.toJson(),
      }),
    );
    launchedPwaApps.add(app);
    return launchPwaWindowResult;
  }

  @override
  Future<bool> openInMainBrowser({
    required String url,
    String? profileId,
  }) async {
    calls.add(
      RecordedPortCall('openInMainBrowser', <String, dynamic>{
        'url': url,
        'profileId': profileId,
      }),
    );
    openedInMainBrowserRequests.add(
      FakeOpenInMainBrowserCall(url: url, profileId: profileId),
    );
    return openInMainBrowserResult;
  }

  @override
  Future<InitialLaunchParams> getInitialLaunchParams() async {
    calls.add(const RecordedPortCall('getInitialLaunchParams'));
    return initialLaunchParams;
  }

  @override
  Future<void> setFullscreen(bool enabled) async {
    calls.add(
      RecordedPortCall('setFullscreen', <String, dynamic>{'enabled': enabled}),
    );
    isFullscreen = enabled;
    fullscreenHistory.add(enabled);
  }

  /// Pictures put on the clipboard, by file name.
  final List<String> imageClipboardWrites = <String>[];

  @override
  Future<bool> copyImageToClipboard(
    Uint8List png, {
    String fileName = 'image.png',
  }) async {
    if (png.length > 8 && png[1] == 0x50) imageClipboardWrites.add(fileName);
    return true;
  }

  @override
  Future<bool> openCastSettings() async => true;

  @override
  Future<void> copyToClipboard(String text) async {
    calls.add(
      RecordedPortCall('copyToClipboard', <String, dynamic>{'text': text}),
    );
    clipboardText = text;
    clipboardWrites.add(text);
  }
}

/// Fake [ExtensionServicePort] backed by real [Crx3Inspector] CRX3/MV3 parsing.
class FakeExtensionServicePort implements ExtensionServicePort {
  FakeExtensionServicePort({this.extensionsRootPath = 'memory://rogue_ext'});

  final String extensionsRootPath;
  final StreamController<List<ExtensionRecord>> _extensionsController =
      StreamController<List<ExtensionRecord>>.broadcast();
  final List<ExtensionRecord> _extensions = <ExtensionRecord>[];

  final List<RecordedPortCall> calls = <RecordedPortCall>[];
  final List<String> syncedProfileIds = <String>[];
  final Map<String, Uint8List> cwsPackagesById = <String, Uint8List>{};
  final Map<String, Map<String, dynamic>> storageLocal =
      <String, Map<String, dynamic>>{};

  Future<ExtensionInstallResult> Function(
    Uint8List crxBytes, {
    String? extensionIdHint,
    String? profileId,
  })?
  onInstallCrx;

  Future<dynamic> Function({
    required String extensionId,
    required String profileId,
    required String namespace,
    required String method,
    Map<String, dynamic> args,
  })?
  onJsApiCall;

  @override
  Stream<List<ExtensionRecord>> get extensionsStream =>
      _extensionsController.stream;

  @override
  List<ExtensionRecord> get installedExtensions =>
      List<ExtensionRecord>.unmodifiable(_extensions);

  void seedExtensions(List<ExtensionRecord> records) {
    _extensions
      ..clear()
      ..addAll(records);
    _emitExtensions();
  }

  void _emitExtensions() {
    if (!_extensionsController.isClosed) {
      _extensionsController.add(installedExtensions);
    }
  }

  @override
  Future<void> initialize() async {
    calls.add(const RecordedPortCall('initialize'));
  }

  @override
  Future<ExtensionInstallResult> installFromCrxBytes(
    Uint8List crxBytes, {
    String? extensionIdHint,
    String? profileId,
  }) async {
    calls.add(
      RecordedPortCall('installFromCrxBytes', <String, dynamic>{
        'byteLength': crxBytes.length,
        'extensionIdHint': extensionIdHint,
        'profileId': profileId,
      }),
    );
    if (onInstallCrx != null) {
      return onInstallCrx!(
        crxBytes,
        extensionIdHint: extensionIdHint,
        profileId: profileId,
      );
    }

    try {
      final inspection = Crx3Inspector.inspect(crxBytes);
      final manifest = inspection.manifest;
      if (manifest == null) {
        return const ExtensionInstallResult(
          success: false,
          errorMessage: 'Missing manifest.json',
        );
      }
      final mv = manifest['manifest_version'];
      if (mv != 3) {
        return ExtensionInstallResult(
          success: false,
          errorMessage: 'Unsupported manifest_version: $mv',
        );
      }
      final name = manifest['name'] as String?;
      final version = manifest['version'] as String?;
      if (name == null || version == null) {
        return const ExtensionInstallResult(
          success: false,
          errorMessage: 'manifest.json missing name or version',
        );
      }

      final extId = extensionIdHint ?? inspection.extensionId;
      final action = manifest['action'];
      String? popupPath;
      String? iconPath;
      if (action is Map) {
        popupPath = action['default_popup'] as String?;
      }
      final icons = manifest['icons'];
      if (icons is Map && icons.isNotEmpty) {
        iconPath = icons.values.first.toString();
      }

      final contentScripts = <ExtensionContentScript>[];
      final rawScripts = manifest['content_scripts'];
      if (rawScripts is List) {
        for (final item in rawScripts) {
          if (item is Map) {
            contentScripts.add(
              ExtensionContentScript(
                matches: _toStringList(item['matches']),
                excludeMatches: _toStringList(item['exclude_matches']),
                jsFiles: _toStringList(item['js']),
                cssFiles: _toStringList(item['css']),
                runAt: item['run_at'] as String? ?? 'document_idle',
                allFrames: item['all_frames'] as bool? ?? false,
              ),
            );
          }
        }
      }

      final dnrFiles = <String>[];
      final rawDnr = manifest['declarative_net_request'];
      if (rawDnr is Map && rawDnr['rule_resources'] is List) {
        for (final r in rawDnr['rule_resources'] as List) {
          if (r is Map && r['path'] is String) {
            dnrFiles.add(r['path'] as String);
          }
        }
      }

      final activeProfile = profileId ?? 'default';
      final record = ExtensionRecord(
        id: extId,
        name: name,
        version: version,
        description: manifest['description'] as String? ?? '',
        manifestVersion: 3,
        installPath: '$extensionsRootPath/$extId',
        popupPath: popupPath,
        iconPath: iconPath,
        permissions: _toStringList(manifest['permissions']),
        hostPermissions: _toStringList(manifest['host_permissions']),
        contentScripts: contentScripts,
        declarativeNetRequestRuleFiles: dnrFiles,
        enabledByProfile: <String, bool>{activeProfile: true},
        pinnedByProfile: <String, bool>{activeProfile: false},
        installedAt: DateTime.now().toUtc(),
      );

      _extensions.removeWhere((e) => e.id == extId);
      _extensions.add(record);
      _emitExtensions();
      return ExtensionInstallResult(success: true, extension: record);
    } on Object catch (e) {
      return ExtensionInstallResult(success: false, errorMessage: e.toString());
    }
  }

  @override
  Future<ExtensionInstallResult> installFromCws({
    required String extensionId,
    String? crxUrl,
    String? profileId,
    String? approvedManifestJson,
  }) async {
    calls.add(
      RecordedPortCall('installFromCws', <String, dynamic>{
        'extensionId': extensionId,
        'crxUrl': crxUrl,
        'profileId': profileId,
        'approvedManifestJson': approvedManifestJson,
      }),
    );
    final bytes = cwsPackagesById[extensionId];
    if (bytes == null) {
      return ExtensionInstallResult(
        success: false,
        errorMessage: 'No CRX package configured for $extensionId',
      );
    }
    return installFromCrxBytes(
      bytes,
      extensionIdHint: extensionId,
      profileId: profileId,
    );
  }

  @override
  Future<void> uninstall(String extensionId) async {
    calls.add(
      RecordedPortCall('uninstall', <String, dynamic>{
        'extensionId': extensionId,
      }),
    );
    _extensions.removeWhere((e) => e.id == extensionId);
    storageLocal.removeWhere((key, _) => key.endsWith('::$extensionId'));
    _emitExtensions();
  }

  @override
  Future<void> setEnabled({
    required String extensionId,
    required String profileId,
    required bool enabled,
  }) async {
    calls.add(
      RecordedPortCall('setEnabled', <String, dynamic>{
        'extensionId': extensionId,
        'profileId': profileId,
        'enabled': enabled,
      }),
    );
    _updateExtension(extensionId, (ext) {
      final updated = Map<String, bool>.from(ext.enabledByProfile)
        ..[profileId] = enabled;
      return ext.copyWith(enabledByProfile: updated);
    });
  }

  @override
  Future<void> setPinned({
    required String extensionId,
    required String profileId,
    required bool pinned,
  }) async {
    calls.add(
      RecordedPortCall('setPinned', <String, dynamic>{
        'extensionId': extensionId,
        'profileId': profileId,
        'pinned': pinned,
      }),
    );
    _updateExtension(extensionId, (ext) {
      final updated = Map<String, bool>.from(ext.pinnedByProfile)
        ..[profileId] = pinned;
      return ext.copyWith(pinnedByProfile: updated);
    });
  }

  @override
  Future<void> setFullAccess({
    required String extensionId,
    required String profileId,
    required bool fullAccess,
  }) async {
    calls.add(
      RecordedPortCall('setFullAccess', <String, dynamic>{
        'extensionId': extensionId,
        'profileId': profileId,
        'fullAccess': fullAccess,
      }),
    );
    _updateExtension(extensionId, (ext) {
      final updated = Map<String, bool>.from(ext.fullAccessByProfile)
        ..[profileId] = fullAccess;
      return ext.copyWith(fullAccessByProfile: updated);
    });
  }

  @override
  List<ExtensionRecord> getActiveExtensions({
    required String profileId,
    String? url,
  }) {
    return _extensions
        .where(
          (e) =>
              _isEnabledForProfile(e, profileId) &&
              (url == null || _isActiveForUrl(e, profileId, url)),
        )
        .toList(growable: false);
  }

  @override
  List<ExtensionRecord> getPinnedExtensions(String profileId) {
    return _extensions
        .where(
          (e) => _isEnabledForProfile(e, profileId) && e.isPinnedFor(profileId),
        )
        .toList(growable: false);
  }

  @override
  List<ExtensionRecord> getFullAccessExtensions(String profileId) {
    return _extensions
        .where(
          (e) =>
              _isEnabledForProfile(e, profileId) &&
              e.hasFullAccessFor(profileId),
        )
        .toList(growable: false);
  }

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
    calls.add(
      RecordedPortCall('handleJsApiCall', <String, dynamic>{
        'extensionId': extensionId,
        'profileId': profileId,
        'namespace': namespace,
        'method': method,
        'args': args,
        'callerUrl': callerUrl,
      }),
    );
    if (onJsApiCall != null) {
      return onJsApiCall!(
        extensionId: extensionId,
        profileId: profileId,
        namespace: namespace,
        method: method,
        args: args,
      );
    }

    final ext = _extensions.where((e) => e.id == extensionId).firstOrNull;
    if (namespace == 'storage') {
      final storageKey = '$profileId::$extensionId';
      final store = storageLocal.putIfAbsent(
        storageKey,
        () => <String, dynamic>{},
      );
      if (method == 'set' || method == 'local.set') {
        final items = args['items'];
        if (items is Map) {
          for (final entry in items.entries) {
            store[entry.key.toString()] = entry.value;
          }
        } else {
          for (final entry in args.entries) {
            store[entry.key] = entry.value;
          }
        }
        return <String, dynamic>{};
      }
      if (method == 'get' || method == 'local.get') {
        final keys = args['keys'];
        if (keys == null) {
          return Map<String, dynamic>.from(store);
        }
        if (keys is String) {
          return <String, dynamic>{
            if (store.containsKey(keys)) keys: store[keys],
          };
        }
        if (keys is List) {
          final result = <String, dynamic>{};
          for (final k in keys) {
            final key = k.toString();
            if (store.containsKey(key)) {
              result[key] = store[key];
            }
          }
          return result;
        }
        if (keys is Map) {
          final result = <String, dynamic>{};
          for (final entry in keys.entries) {
            final key = entry.key.toString();
            result[key] = store.containsKey(key) ? store[key] : entry.value;
          }
          return result;
        }
      }
    }
    if (namespace == 'runtime') {
      if (method == 'getManifest') {
        return <String, dynamic>{
          'manifest_version': ext?.manifestVersion ?? 3,
          'name': ext?.name ?? '',
          'version': ext?.version ?? '0.0.0',
        };
      }
      if (method == 'sendMessage') {
        return <String, dynamic>{'ok': true, 'echo': args['message']};
      }
    }
    if (namespace == 'tabs') {
      if (method == 'query') {
        return <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 1,
            'active': true,
            'url': 'https://sarah-rogue.me/',
            'title': 'Example',
          },
        ];
      }
      if (method == 'sendMessage') {
        return <String, dynamic>{'received': true};
      }
    }
    throw UnsupportedError('Unsupported chrome.$namespace.$method');
  }

  @override
  Future<void> syncNative(String profileId) async {
    calls.add(
      RecordedPortCall('syncNative', <String, dynamic>{'profileId': profileId}),
    );
    syncedProfileIds.add(profileId);
  }

  @override
  String? resolveExtensionAssetUrl(String extensionId, String relativePath) {
    final normalized = relativePath.startsWith('/')
        ? relativePath.substring(1)
        : relativePath;
    return 'chrome-extension://$extensionId/$normalized';
  }

  static bool _isEnabledForProfile(ExtensionRecord ext, String profileId) {
    if (ext.enabledByProfile.isEmpty) {
      return ext.isEnabledFor(profileId);
    }
    return ext.enabledByProfile[profileId] ?? false;
  }

  static bool _isBroadHostPattern(String pattern) {
    return pattern == '<all_urls>' ||
        pattern == '*://*/*' ||
        pattern == 'http://*/*' ||
        pattern == 'https://*/*';
  }

  static bool _isActiveForUrl(
    ExtensionRecord ext,
    String profileId,
    String url,
  ) {
    for (final cs in ext.contentScripts) {
      final matched = cs.matches.any((p) => _matchesUrlPattern(p, url));
      if (!matched) continue;
      final excluded = cs.excludeMatches.any((p) => _matchesUrlPattern(p, url));
      if (!excluded) {
        return true;
      }
    }

    final explicitGranted =
        ext.grantedHostsByProfile[profileId] ?? const <String>[];
    if (explicitGranted.any((p) => _matchesUrlPattern(p, url))) {
      return true;
    }

    final allowBroadHosts = ext.fullAccessByProfile[profileId] ?? true;
    for (final pattern in ext.hostPermissions) {
      if (!allowBroadHosts && _isBroadHostPattern(pattern)) {
        continue;
      }
      if (_matchesUrlPattern(pattern, url)) {
        return true;
      }
    }

    return false;
  }

  static bool _matchesUrlPattern(String pattern, String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.scheme.isEmpty) return false;
    final urlScheme = uri.scheme.toLowerCase();

    if (pattern == '<all_urls>') {
      return urlScheme == 'http' ||
          urlScheme == 'https' ||
          urlScheme == 'file' ||
          urlScheme == 'ftp';
    }

    final schemeSep = pattern.indexOf('://');
    if (schemeSep <= 0) return false;
    final patScheme = pattern.substring(0, schemeSep).toLowerCase();
    if (patScheme == '*') {
      if (urlScheme != 'http' && urlScheme != 'https') return false;
    } else if (patScheme != urlScheme) {
      return false;
    }

    final rest = pattern.substring(schemeSep + 3);
    final slashIdx = rest.indexOf('/');
    final patHost = (slashIdx < 0 ? rest : rest.substring(0, slashIdx))
        .toLowerCase();
    final patPath = slashIdx < 0 ? '/*' : rest.substring(slashIdx);

    final urlHost = uri.host.toLowerCase();
    if (patHost == '*') {
      if (urlHost.isEmpty && urlScheme != 'file') return false;
    } else if (patHost.startsWith('*.')) {
      final domain = patHost.substring(2);
      if (domain.isEmpty) return false;
      if (urlHost != domain && !urlHost.endsWith('.$domain')) {
        return false;
      }
    } else if (patHost != urlHost) {
      return false;
    }

    final basePath = uri.path.isEmpty ? '/' : uri.path;
    final targetPath = uri.hasQuery ? '$basePath?${uri.query}' : basePath;
    final regexStr = '^${RegExp.escape(patPath).replaceAll(r'\*', '.*')}\$';
    return RegExp(regexStr).hasMatch(targetPath);
  }

  void _updateExtension(
    String extensionId,
    ExtensionRecord Function(ExtensionRecord current) updater,
  ) {
    final index = _extensions.indexWhere((e) => e.id == extensionId);
    if (index < 0) return;
    _extensions[index] = updater(_extensions[index]);
    _emitExtensions();
  }

  static List<String> _toStringList(dynamic raw) {
    if (raw is List) {
      return raw.map((e) => e.toString()).toList(growable: false);
    }
    return const <String>[];
  }

  Future<void> dispose() async {
    await _extensionsController.close();
  }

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
