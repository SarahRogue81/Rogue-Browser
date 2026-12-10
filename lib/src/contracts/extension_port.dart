import 'package:flutter/foundation.dart';

import 'models.dart';

const String kExtensionsMethodChannel = 'rogue_browser/extensions';

@immutable
class ExtensionInstallResult {
  const ExtensionInstallResult({
    required this.success,
    this.extension,
    this.errorMessage,
  });

  final bool success;
  final ExtensionRecord? extension;
  final String? errorMessage;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ExtensionInstallResult &&
        other.success == success &&
        other.extension == extension &&
        other.errorMessage == errorMessage;
  }

  @override
  int get hashCode => Object.hash(success, extension, errorMessage);
}

abstract interface class ExtensionServicePort {
  Stream<List<ExtensionRecord>> get extensionsStream;
  List<ExtensionRecord> get installedExtensions;

  Future<void> initialize();
  Future<ExtensionInstallResult> installFromCrxBytes(
    Uint8List crxBytes, {
    String? extensionIdHint,
    String? profileId,
  });
  Future<ExtensionInstallResult> installFromCws({
    required String extensionId,
    String? crxUrl,
    String? profileId,
    String? approvedManifestJson,
  });
  Future<void> uninstall(String extensionId);
  Future<void> setEnabled({
    required String extensionId,
    required String profileId,
    required bool enabled,
  });
  Future<void> setPinned({
    required String extensionId,
    required String profileId,
    required bool pinned,
  });
  Future<void> setFullAccess({
    required String extensionId,
    required String profileId,
    required bool fullAccess,
  });
  /// Chrome's site access setting ("On click", "On specific sites" with
  /// [allowedSites], "On all sites").
  Future<void> setSiteAccess({
    required String extensionId,
    required String profileId,
    required SiteAccess access,
    List<String>? allowedSites,
  });

  /// "Pin new extensions to toolbar" on the Extensions page (default on).
  bool pinNewExtensionsFor(String profileId);
  Future<void> setPinNewExtensions(String profileId, bool value);

  /// "Developer mode" on the Extensions page (default off).
  bool developerModeFor(String profileId);
  Future<void> setDeveloperMode(String profileId, bool value);

  List<ExtensionRecord> getActiveExtensions({
    required String profileId,
    String? url,
  });
  List<ExtensionRecord> getPinnedExtensions(String profileId);
  List<ExtensionRecord> getFullAccessExtensions(String profileId);
  Future<dynamic> handleJsApiCall({
    required String extensionId,
    required String profileId,
    required String namespace,
    required String method,
    Map<String, dynamic> args = const <String, dynamic>{},

    /// URL of the calling page. When given, the call is rejected unless that
    /// page may act as [extensionId] (its own extension page, or a web page
    /// its content scripts run on).
    String? callerUrl,

    /// The app's ID of the tab the calling page is in, when it is in one
    /// (it becomes `sender.tab` for runtime messages).
    String? callerTabId,

    /// The calling page's frame in that tab: 0 for the top document, or an
    /// extension page's frame inside it (`sender.frameId`).
    int callerFrameId = 0,
  });
  Future<void> syncNative(String profileId);
  String? resolveExtensionAssetUrl(String extensionId, String relativePath);
}
