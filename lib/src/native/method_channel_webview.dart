import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../contracts/webview_port.dart';

class MethodChannelWebViewController implements WebViewControllerPort {
  MethodChannelWebViewController(
    this.viewId, {
    BinaryMessenger? binaryMessenger,
  })  : _methodChannel = MethodChannel(
          webViewMethodChannelName(viewId),
          const StandardMethodCodec(),
          binaryMessenger,
        ),
        _eventChannel = EventChannel(
          webViewEventChannelName(viewId),
          const StandardMethodCodec(),
          binaryMessenger,
        );

  @override
  final int viewId;

  final MethodChannel _methodChannel;
  final EventChannel _eventChannel;

  StreamController<WebViewEvent>? _eventController;
  StreamSubscription<dynamic>? _eventSubscription;
  bool _disposed = false;

  @override
  Stream<WebViewEvent> get events {
    if (_disposed) {
      return const Stream<WebViewEvent>.empty();
    }
    if (_eventController != null) {
      return _eventController!.stream;
    }

    late final StreamController<WebViewEvent> controller;
    controller = StreamController<WebViewEvent>.broadcast(
      onListen: () {
        if (_disposed || _eventSubscription != null) {
          return;
        }
        _eventSubscription = _eventChannel.receiveBroadcastStream().listen(
          (dynamic raw) {
            if (_disposed || controller.isClosed) return;
            if (raw is Map) {
              try {
                final event = WebViewEvent.fromMap(
                  Map<String, dynamic>.from(raw),
                );
                controller.add(event);
              } catch (error, stackTrace) {
                controller.addError(error, stackTrace);
              }
            }
          },
          onError: (Object error, StackTrace stackTrace) {
            if (!_disposed && !controller.isClosed) {
              controller.addError(error, stackTrace);
            }
          },
        );
      },
      onCancel: () async {
        final sub = _eventSubscription;
        _eventSubscription = null;
        if (sub != null) {
          await sub.cancel();
        }
      },
    );
    _eventController = controller;
    return controller.stream;
  }

  void _ensureNotDisposed() {
    if (_disposed) {
      throw StateError('WebViewControllerPort($viewId) has been disposed');
    }
  }

  @override
  Future<void> loadUrl(String url, {Map<String, String>? headers}) {
    _ensureNotDisposed();
    return _methodChannel.invokeMethod<void>(
      'loadUrl',
      <String, dynamic>{
        'url': url,
        'headers': ?headers,
      },
    );
  }

  @override
  Future<void> reload() {
    _ensureNotDisposed();
    return _methodChannel.invokeMethod<void>('reload');
  }

  @override
  Future<void> focusPage() {
    _ensureNotDisposed();
    return _methodChannel.invokeMethod<void>('focusPage');
  }

  @override
  Future<void> setMutedSites(List<String> sites) {
    return _methodChannel.invokeMethod<void>('setMutedSites', <String, dynamic>{
      'sites': sites,
    });
  }

  @override
  Future<Uint8List?> captureVisibleTab() {
    _ensureNotDisposed();
    return _methodChannel.invokeMethod<Uint8List>('captureVisibleTab');
  }

  @override
  Future<void> reloadBypassingCache() {
    _ensureNotDisposed();
    return _methodChannel.invokeMethod<void>('reloadBypassingCache');
  }

  @override
  Future<void> stopLoading() {
    _ensureNotDisposed();
    return _methodChannel.invokeMethod<void>('stopLoading');
  }

  @override
  Future<void> goBack() {
    _ensureNotDisposed();
    return _methodChannel.invokeMethod<void>('goBack');
  }

  @override
  Future<void> goForward() {
    _ensureNotDisposed();
    return _methodChannel.invokeMethod<void>('goForward');
  }

  @override
  Future<String?> evaluateJavascript(String script) {
    _ensureNotDisposed();
    return _methodChannel.invokeMethod<String>(
      'evaluateJavascript',
      <String, dynamic>{'script': script},
    );
  }

  @override
  Future<void> setUserAgent(String userAgent) {
    _ensureNotDisposed();
    return _methodChannel.invokeMethod<void>(
      'setUserAgent',
      <String, dynamic>{'userAgent': userAgent},
    );
  }

  @override
  Future<void> setProfileContext(String profileId, {bool incognito = false}) {
    _ensureNotDisposed();
    return _methodChannel.invokeMethod<void>(
      'setProfileContext',
      <String, dynamic>{
        'profileId': profileId,
        'incognito': incognito,
      },
    );
  }

  @override
  Future<void> findAllAsync(String query) {
    _ensureNotDisposed();
    return _methodChannel.invokeMethod<void>(
      'findAllAsync',
      <String, dynamic>{'query': query},
    );
  }

  @override
  Future<void> findNext({bool forward = true}) {
    _ensureNotDisposed();
    return _methodChannel.invokeMethod<void>(
      'findNext',
      <String, dynamic>{'forward': forward},
    );
  }

  @override
  Future<void> clearMatches() {
    _ensureNotDisposed();
    return _methodChannel.invokeMethod<void>('clearMatches');
  }

  @override
  Future<void> restorePageMenuSelection() {
    _ensureNotDisposed();
    return _methodChannel.invokeMethod<void>('restorePageMenuSelection');
  }

  @override
  Future<bool> keepSelectionForMenu() async {
    _ensureNotDisposed();
    return await _methodChannel.invokeMethod<bool>('keepSelectionForMenu') ??
        false;
  }

  @override
  Future<void> sendEditKey(PageEditKey key) {
    _ensureNotDisposed();
    return _methodChannel.invokeMethod<void>('sendEditKey', <String, dynamic>{
      'command': key.name,
    });
  }

  @override
  Future<void> printPage({String? jobName}) {
    _ensureNotDisposed();
    return _methodChannel.invokeMethod<void>(
      'printPage',
      jobName != null ? <String, dynamic>{'jobName': jobName} : null,
    );
  }

  @override
  Future<void> execEditCommand(WebViewEditCommand command) {
    _ensureNotDisposed();
    return _methodChannel.invokeMethod<void>(
      'execEditCommand',
      <String, dynamic>{'command': command.name},
    );
  }

  @override
  Future<String?> saveWebArchive(String filePath) {
    _ensureNotDisposed();
    return _methodChannel.invokeMethod<String>(
      'saveWebArchive',
      <String, dynamic>{'filePath': filePath},
    );
  }

  @override
  Future<String?> captureHtml() {
    _ensureNotDisposed();
    return _methodChannel.invokeMethod<String>('captureHtml');
  }

  @override
  Future<bool> enterPip() async {
    _ensureNotDisposed();
    return (await _methodChannel.invokeMethod<bool>('enterPip')) ?? false;
  }

  @override
  Future<void> respondExtensionMessage(
    String requestId, {
    dynamic result,
    String? error,
  }) {
    _ensureNotDisposed();
    return _methodChannel.invokeMethod<void>(
      'respondExtensionMessage',
      <String, dynamic>{
        'requestId': requestId,
        'result': result,
        'error': error,
      },
    );
  }

  @override
  Future<String?> dispatchExtensionMessage(
    String extensionId,
    String messageJson,
  ) {
    _ensureNotDisposed();
    return _methodChannel.invokeMethod<String>(
      'dispatchExtensionMessage',
      <String, dynamic>{
        'extensionId': extensionId,
        'messageJson': messageJson,
      },
    );
  }

  @override
  Future<void> respondHttpAuth(
    String requestId, {
    String? username,
    String? password,
  }) {
    _ensureNotDisposed();
    return _methodChannel.invokeMethod<void>('respondHttpAuth', <String, dynamic>{
      'requestId': requestId,
      'username': username,
      'password': password,
    });
  }

  @override
  Future<String?> executeExtensionScript({
    required String extensionId,
    List<String> files = const <String>[],
    String? func,
    String argsJson = '[]',
    String world = 'ISOLATED',
  }) {
    _ensureNotDisposed();
    return _methodChannel.invokeMethod<String>(
      'executeExtensionScript',
      <String, dynamic>{
        'extensionId': extensionId,
        'files': files,
        'func': func,
        'args': argsJson,
        'world': world,
      },
    );
  }

  @override
  Future<void> injectExtensionCss({
    required String extensionId,
    List<String> files = const <String>[],
    String? css,
    String origin = 'AUTHOR',
    bool remove = false,
  }) {
    _ensureNotDisposed();
    return _methodChannel.invokeMethod<void>(
      'injectExtensionCss',
      <String, dynamic>{
        'extensionId': extensionId,
        'files': files,
        'css': css,
        'origin': origin,
        'remove': remove,
      },
    );
  }

  @override
  Future<void> respondCwsCall(
    String requestId, {
    Object? result,
    String? error,
  }) {
    _ensureNotDisposed();
    return _methodChannel.invokeMethod<void>('respondCwsCall', <String, dynamic>{
      'requestId': requestId,
      'result': result,
      'error': error,
    });
  }

  @override
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;

    final sub = _eventSubscription;
    _eventSubscription = null;
    if (sub != null) {
      await sub.cancel();
    }

    final controller = _eventController;
    _eventController = null;
    if (controller != null && !controller.isClosed) {
      await controller.close();
    }

    try {
      await _methodChannel.invokeMethod<void>('dispose');
    } on MissingPluginException {
      // Expected in unit tests or if PlatformView was already torn down natively.
    }
  }
}

class MethodChannelWebViewFactory implements WebViewFactory {
  const MethodChannelWebViewFactory({
    this.binaryMessenger,
    this.gestureRecognizers,
  });

  final BinaryMessenger? binaryMessenger;
  final Set<Factory<OneSequenceGestureRecognizer>>? gestureRecognizers;

  @override
  Widget buildView({
    Key? key,
    required WebViewCreationParams params,
    required void Function(WebViewControllerPort controller) onControllerCreated,
  }) {
    return _RogueAndroidWebView(
      key: key,
      params: params,
      onControllerCreated: onControllerCreated,
      binaryMessenger: binaryMessenger,
      gestureRecognizers: gestureRecognizers,
    );
  }
}

class _RogueAndroidWebView extends StatelessWidget {
  const _RogueAndroidWebView({
    super.key,
    required this.params,
    required this.onControllerCreated,
    this.binaryMessenger,
    this.gestureRecognizers,
  });

  static final Set<Factory<OneSequenceGestureRecognizer>>
      _defaultGestureRecognizers = <Factory<OneSequenceGestureRecognizer>>{
    Factory<OneSequenceGestureRecognizer>(() => EagerGestureRecognizer()),
  };

  final WebViewCreationParams params;
  final void Function(WebViewControllerPort controller) onControllerCreated;
  final BinaryMessenger? binaryMessenger;
  final Set<Factory<OneSequenceGestureRecognizer>>? gestureRecognizers;

  @override
  Widget build(BuildContext context) {
    final layoutDirection =
        Directionality.maybeOf(context) ?? TextDirection.ltr;

    return PlatformViewLink(
      viewType: kWebViewPlatformViewType,
      surfaceFactory: (BuildContext context, PlatformViewController controller) {
        return AndroidViewSurface(
          controller: controller as AndroidViewController,
          hitTestBehavior: PlatformViewHitTestBehavior.opaque,
          gestureRecognizers: gestureRecognizers ?? _defaultGestureRecognizers,
        );
      },
      onCreatePlatformView: (PlatformViewCreationParams linkParams) {
        return PlatformViewsService.initExpensiveAndroidView(
          id: linkParams.id,
          viewType: kWebViewPlatformViewType,
          layoutDirection: layoutDirection,
          creationParams: params.toCreationParams(),
          creationParamsCodec: const StandardMessageCodec(),
          onFocus: () => linkParams.onFocusChanged(true),
        )
          ..addOnPlatformViewCreatedListener(linkParams.onPlatformViewCreated)
          ..addOnPlatformViewCreatedListener(
            (int id) => onControllerCreated(
              MethodChannelWebViewController(
                id,
                binaryMessenger: binaryMessenger,
              ),
            ),
          )
          ..create();
      },
    );
  }
}
