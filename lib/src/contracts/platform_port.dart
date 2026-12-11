import 'package:flutter/foundation.dart';

import 'models.dart';

const String kPlatformMethodChannel = 'rogue_browser/platform';

@immutable
class AppDirectories {
  const AppDirectories({
    required this.filesDir,
    required this.cacheDir,
    required this.extensionsDir,
  });

  final String filesDir;
  final String cacheDir;
  final String extensionsDir;

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'filesDir': filesDir,
      'cacheDir': cacheDir,
      'extensionsDir': extensionsDir,
    };
  }

  factory AppDirectories.fromJson(Map<String, dynamic> json) {
    return AppDirectories(
      filesDir: json['filesDir'] as String,
      cacheDir: json['cacheDir'] as String,
      extensionsDir: json['extensionsDir'] as String,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is AppDirectories &&
        other.filesDir == filesDir &&
        other.cacheDir == cacheDir &&
        other.extensionsDir == extensionsDir;
  }

  @override
  int get hashCode => Object.hash(filesDir, cacheDir, extensionsDir);
}

@immutable
class InitialLaunchParams {
  const InitialLaunchParams({
    this.initialUrl,
    this.isPwa = false,
    this.pwaAppId,
    this.pwaTitle,
    this.profileId,
  });

  final String? initialUrl;
  final bool isPwa;
  final String? pwaAppId;
  final String? pwaTitle;
  final String? profileId;

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'initialUrl': initialUrl,
      'isPwa': isPwa,
      'pwaAppId': pwaAppId,
      'pwaTitle': pwaTitle,
      'profileId': profileId,
    };
  }

  factory InitialLaunchParams.fromJson(Map<String, dynamic> json) {
    return InitialLaunchParams(
      initialUrl: json['initialUrl'] as String?,
      isPwa: json['isPwa'] as bool? ?? false,
      pwaAppId: json['pwaAppId'] as String?,
      pwaTitle: json['pwaTitle'] as String?,
      profileId: json['profileId'] as String?,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is InitialLaunchParams &&
        other.initialUrl == initialUrl &&
        other.isPwa == isPwa &&
        other.pwaAppId == pwaAppId &&
        other.pwaTitle == pwaTitle &&
        other.profileId == profileId;
  }

  @override
  int get hashCode =>
      Object.hash(initialUrl, isPwa, pwaAppId, pwaTitle, profileId);
}

abstract interface class PlatformIntegrationPort {
  Future<AppDirectories> getAppDirectories();
  Future<bool> shareUrl({required String url, String? title});
  Future<bool> pinShortcut({
    required String id,
    required String label,
    required String url,
    required String profileId,
    bool openAsWindow = false,
    Uint8List? iconPngBytes,
  });
  Future<bool> launchPwaWindow(PwaApp app);
  Future<bool> openInMainBrowser({required String url, String? profileId});
  Future<InitialLaunchParams> getInitialLaunchParams();
  Future<void> setFullscreen(bool enabled);
  Future<void> copyToClipboard(String text);

  /// Puts a PNG picture on the clipboard, as Chrome's QR code Copy does.
  Future<bool> copyImageToClipboard(Uint8List png, {String fileName});

  /// Opens the system's Cast screen (Chrome's Cast…).
  Future<bool> openCastSettings();
}
