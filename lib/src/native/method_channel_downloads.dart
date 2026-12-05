import 'dart:async';

import 'package:flutter/services.dart';

import '../contracts/download_port.dart';
import '../contracts/models.dart';

class MethodChannelDownloadPlatform implements DownloadPlatformPort {
  MethodChannelDownloadPlatform({
    BinaryMessenger? binaryMessenger,
  })  : _methodChannel = MethodChannel(
          kDownloadsMethodChannel,
          const StandardMethodCodec(),
          binaryMessenger,
        ),
        _eventChannel = EventChannel(
          kDownloadsEventChannel,
          const StandardMethodCodec(),
          binaryMessenger,
        );

  final MethodChannel _methodChannel;
  final EventChannel _eventChannel;

  StreamController<DownloadPlatformEvent>? _eventController;
  StreamSubscription<dynamic>? _eventSubscription;
  bool _disposed = false;

  @override
  Stream<DownloadPlatformEvent> get events {
    if (_disposed) {
      return const Stream<DownloadPlatformEvent>.empty();
    }
    if (_eventController != null) {
      return _eventController!.stream;
    }

    late final StreamController<DownloadPlatformEvent> controller;
    controller = StreamController<DownloadPlatformEvent>.broadcast(
      onListen: () {
        if (_disposed || _eventSubscription != null) {
          return;
        }
        _eventSubscription = _eventChannel.receiveBroadcastStream().listen(
          (dynamic raw) {
            if (_disposed || controller.isClosed) return;
            if (raw is Map) {
              try {
                final event = DownloadPlatformEvent.fromMap(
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

  @override
  Future<SafTreeSelection?> pickDownloadTreeUri() async {
    final raw = await _methodChannel.invokeMapMethod<Object?, Object?>(
      'pickDownloadTreeUri',
    );
    if (raw == null) {
      return null;
    }
    return SafTreeSelection.fromJson(Map<String, dynamic>.from(raw));
  }

  @override
  Future<SafTreeSelection?> getPersistedTreeUri() async {
    final raw = await _methodChannel.invokeMapMethod<Object?, Object?>(
      'getPersistedTreeUri',
    );
    if (raw == null) {
      return null;
    }
    return SafTreeSelection.fromJson(Map<String, dynamic>.from(raw));
  }

  @override
  Future<String?> pickSaveFileUri({
    required String suggestedFileName,
    required String mimeType,
  }) {
    return _methodChannel.invokeMethod<String>(
      'pickSaveFileUri',
      <String, dynamic>{
        'suggestedFileName': suggestedFileName,
        'mimeType': mimeType,
      },
    );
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
    final raw = await _methodChannel.invokeMapMethod<Object?, Object?>(
      'startDownload',
      <String, dynamic>{
        'downloadId': downloadId,
        'profileId': profileId,
        'url': url,
        'fileName': fileName,
        'mimeType': mimeType,
        'treeUri': ?treeUri,
        'targetFileUri': ?targetFileUri,
        'headers': ?headers,
      },
    );
    if (raw == null) {
      throw PlatformException(
        code: 'INVALID_RESPONSE',
        message: 'startDownload returned null',
      );
    }
    return DownloadItem.fromJson(Map<String, dynamic>.from(raw));
  }

  @override
  Future<void> cancelDownload(String downloadId) {
    return _methodChannel.invokeMethod<void>(
      'cancelDownload',
      <String, dynamic>{'downloadId': downloadId},
    );
  }

  @override
  Future<String?> saveLocalFileToSaf({
    required String localPath,
    required String fileName,
    required String mimeType,
    String? treeUri,
    String? targetFileUri,
  }) {
    return _methodChannel.invokeMethod<String>(
      'saveLocalFileToSaf',
      <String, dynamic>{
        'localPath': localPath,
        'fileName': fileName,
        'mimeType': mimeType,
        'treeUri': ?treeUri,
        'targetFileUri': ?targetFileUri,
      },
    );
  }

  @override
  Future<String?> saveBytesToSaf({
    required Uint8List bytes,
    required String fileName,
    required String mimeType,
    String? treeUri,
    String? targetFileUri,
  }) {
    return _methodChannel.invokeMethod<String>(
      'saveBytesToSaf',
      <String, dynamic>{
        'bytes': bytes,
        'fileName': fileName,
        'mimeType': mimeType,
        'treeUri': ?treeUri,
        'targetFileUri': ?targetFileUri,
      },
    );
  }

  @override
  Future<bool> openUri(String uri) async {
    return (await _methodChannel.invokeMethod<bool>(
          'openUri',
          <String, dynamic>{'uri': uri},
        )) ??
        false;
  }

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
  }
}
