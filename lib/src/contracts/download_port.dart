import 'package:flutter/foundation.dart';

import 'models.dart';

const String kDownloadsMethodChannel = 'rogue_browser/downloads';
const String kDownloadsEventChannel = 'rogue_browser/downloads/events';

@immutable
class SafTreeSelection {
  const SafTreeSelection({
    required this.treeUri,
    required this.displayName,
  });

  final String treeUri;
  final String displayName;

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'treeUri': treeUri,
      'displayName': displayName,
    };
  }

  factory SafTreeSelection.fromJson(Map<String, dynamic> json) {
    return SafTreeSelection(
      treeUri: json['treeUri'] as String,
      displayName: json['displayName'] as String? ?? json['treeUri'] as String,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is SafTreeSelection &&
        other.treeUri == treeUri &&
        other.displayName == displayName;
  }

  @override
  int get hashCode => Object.hash(treeUri, displayName);
}

sealed class DownloadPlatformEvent {
  const DownloadPlatformEvent();

  factory DownloadPlatformEvent.fromMap(Map<String, dynamic> map) {
    final type = map['type'] as String?;
    switch (type) {
      case 'onProgress':
        return DownloadProgressEvent(
          downloadId: map['downloadId'] as String? ?? '',
          bytesReceived: (map['bytesReceived'] as num?)?.toInt() ?? 0,
          totalBytes: (map['totalBytes'] as num?)?.toInt(),
        );
      case 'onCompleted':
        return DownloadCompletedEvent(
          downloadId: map['downloadId'] as String? ?? '',
          targetUri: map['targetUri'] as String? ?? '',
          fileName: map['fileName'] as String? ?? '',
          totalBytes: (map['totalBytes'] as num?)?.toInt(),
        );
      case 'onFailed':
        return DownloadFailedEvent(
          downloadId: map['downloadId'] as String? ?? '',
          errorMessage: map['errorMessage'] as String? ?? 'Download failed',
        );
      default:
        throw ArgumentError.value(
          type,
          'type',
          'Unknown DownloadPlatformEvent type',
        );
    }
  }
}

final class DownloadProgressEvent extends DownloadPlatformEvent {
  const DownloadProgressEvent({
    required this.downloadId,
    required this.bytesReceived,
    this.totalBytes,
  });

  final String downloadId;
  final int bytesReceived;
  final int? totalBytes;
}

final class DownloadCompletedEvent extends DownloadPlatformEvent {
  const DownloadCompletedEvent({
    required this.downloadId,
    required this.targetUri,
    required this.fileName,
    this.totalBytes,
  });

  final String downloadId;
  final String targetUri;
  final String fileName;
  final int? totalBytes;
}

final class DownloadFailedEvent extends DownloadPlatformEvent {
  const DownloadFailedEvent({
    required this.downloadId,
    required this.errorMessage,
  });

  final String downloadId;
  final String errorMessage;
}

abstract interface class DownloadPlatformPort {
  Stream<DownloadPlatformEvent> get events;

  Future<SafTreeSelection?> pickDownloadTreeUri();
  Future<SafTreeSelection?> getPersistedTreeUri();
  Future<String?> pickSaveFileUri({
    required String suggestedFileName,
    required String mimeType,
  });
  Future<DownloadItem> startDownload({
    required String downloadId,
    required String profileId,
    required String url,
    required String fileName,
    required String mimeType,
    String? treeUri,
    String? targetFileUri,
    Map<String, String>? headers,
  });
  Future<void> cancelDownload(String downloadId);
  Future<String?> saveLocalFileToSaf({
    required String localPath,
    required String fileName,
    required String mimeType,
    String? treeUri,
    String? targetFileUri,
  });
  Future<String?> saveBytesToSaf({
    required Uint8List bytes,
    required String fileName,
    required String mimeType,
    String? treeUri,
    String? targetFileUri,
  });
  Future<bool> openUri(String uri);
}
