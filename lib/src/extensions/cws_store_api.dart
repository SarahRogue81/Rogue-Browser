import 'dart:convert';

import '../contracts/extension_port.dart';
import '../contracts/models.dart';
import 'crx3_parser.dart';
import 'mv3_manifest.dart';

/// What the user is asked before a Chrome Web Store install.
class CwsInstallPrompt {
  const CwsInstallPrompt({
    required this.extensionId,
    required this.name,
    required this.warnings,
  });

  final String extensionId;
  final String name;

  /// What the extension will be able to do, in Chrome's wording.
  final List<String> warnings;
}

/// A failed call, reported to the store as `chrome.runtime.lastError`.
class CwsApiError implements Exception {
  const CwsApiError(this.message);
  final String message;

  @override
  String toString() => message;
}

/// The app's side of the Chrome Web Store's `chrome.webstorePrivate` and
/// `chrome.management` APIs (the page side is the native `CwsInstallShim`).
///
/// As in Chrome, an install has two steps:
///  1. `beginInstall`: the store passes the extension's manifest; the user is
///     shown what it can do and accepts or cancels. Nothing is downloaded.
///  2. `completeInstall`: the package is downloaded by ID and installed only
///     if it is that extension and asks for nothing beyond what the user
///     accepted.
class CwsStoreApi {
  CwsStoreApi({
    required this.extensions,
    required this.confirmInstall,
    required this.confirmUninstall,
  });

  final ExtensionServicePort extensions;

  /// Asks the user to accept an install.
  final Future<bool> Function(CwsInstallPrompt prompt) confirmInstall;

  /// Asks the user to confirm a removal requested by the store.
  final Future<bool> Function(ExtensionRecord extension) confirmUninstall;

  /// Accepted installs waiting for `completeInstall`, by profile and ID.
  final Map<String, String> _approved = <String, String>{};
  final Set<String> _inProgress = <String>{};

  static String _key(String profileId, String id) => '$profileId/$id';

  /// Handles one call. Throws [CwsApiError] for errors the store should see.
  Future<Object?> handle(
    String method,
    Map<String, dynamic> args, {
    required String profileId,
    required bool incognito,
  }) async {
    switch (method) {
      case 'isInIncognitoMode':
        return incognito;
      case 'getExtensionStatus':
        return _status(_id(args), args['manifest'], profileId);
      case 'getAll':
        return <Map<String, Object?>>[
          for (final ext in extensions.installedExtensions)
            extensionInfo(ext, profileId),
        ];
      case 'beginInstall':
        if (incognito) return 'user_cancelled';
        return _beginInstall(args, profileId);
      case 'completeInstall':
        return _completeInstall(_id(args), profileId);
      case 'uninstall':
        await _uninstall(_id(args));
        return null;
      default:
        throw CwsApiError('Unsupported call: $method');
    }
  }

  String _id(Map<String, dynamic> args) {
    final id = (args['id'] as String? ?? '').trim();
    if (!Crx3Parser.isValidExtensionId(id)) {
      throw CwsApiError('Invalid extension id: "$id"');
    }
    return id;
  }

  ExtensionRecord? _installed(String id) {
    for (final ext in extensions.installedExtensions) {
      if (ext.id == id) return ext;
    }
    return null;
  }

  String _status(String id, Object? manifest, String profileId) {
    final ext = _installed(id);
    if (ext != null) {
      return ext.isEnabledFor(profileId) ? 'enabled' : 'disabled';
    }
    if (manifest is String && manifest.isNotEmpty) {
      try {
        final decoded = jsonDecode(manifest);
        final mv = decoded is Map ? decoded['manifest_version'] : null;
        if (mv is num && mv < 3) return 'deprecated_manifest_version';
      } catch (_) {
        // Judged when the user tries to install.
      }
    }
    return 'installable';
  }

  /// Returns "" when the user accepts, else one of Chrome's result codes.
  Future<String> _beginInstall(
    Map<String, dynamic> args,
    String profileId,
  ) async {
    final id = _id(args);
    final key = _key(profileId, id);
    if (_installed(id)?.isEnabledFor(profileId) == true) {
      return 'already_installed';
    }
    if (_inProgress.contains(key)) return 'install_in_progress';

    final manifestJson = args['manifest'] as String? ?? '';
    final Mv3Manifest manifest;
    try {
      manifest = Mv3Manifest.parseJsonString(manifestJson);
    } on FormatException catch (e) {
      throw CwsApiError('Manifest file is invalid: ${e.message}');
    }

    final localized = (args['localizedName'] as String? ?? '').trim();
    final prompt = CwsInstallPrompt(
      extensionId: id,
      name: localized.isNotEmpty
          ? localized
          : (manifest.name.startsWith('__MSG_') ? id : manifest.name),
      warnings: permissionWarnings(manifest),
    );

    _inProgress.add(key);
    final bool accepted;
    try {
      accepted = await confirmInstall(prompt);
    } catch (_) {
      _inProgress.remove(key);
      rethrow;
    }
    if (!accepted) {
      _inProgress.remove(key);
      return 'user_cancelled';
    }
    _approved[key] = manifestJson;
    return '';
  }

  Future<Map<String, Object?>> _completeInstall(
    String id,
    String profileId,
  ) async {
    final key = _key(profileId, id);
    final approved = _approved.remove(key);
    if (approved == null) {
      throw const CwsApiError(
        'This extension has not been approved for installation.',
      );
    }
    try {
      final result = await extensions.installFromCws(
        extensionId: id,
        profileId: profileId,
        approvedManifestJson: approved,
      );
      final ext = result.extension;
      if (!result.success || ext == null) {
        throw CwsApiError(result.errorMessage ?? 'Installation failed');
      }
      return extensionInfo(ext, profileId);
    } finally {
      _inProgress.remove(key);
    }
  }

  Future<void> _uninstall(String id) async {
    final ext = _installed(id);
    if (ext == null) {
      throw CwsApiError('Failed to find extension with id $id.');
    }
    if (!await confirmUninstall(ext)) {
      throw const CwsApiError('User cancelled uninstall request.');
    }
    await extensions.uninstall(id);
  }

  /// `chrome.management.ExtensionInfo` for [ext].
  static Map<String, Object?> extensionInfo(
    ExtensionRecord ext,
    String profileId,
  ) => <String, Object?>{
    'id': ext.id,
    'name': ext.name,
    'shortName': ext.name,
    'description': ext.description,
    'version': ext.version,
    'enabled': ext.isEnabledFor(profileId),
    'mayDisable': true,
    'installType': 'normal',
    'type': 'extension',
    'isApp': false,
    'offlineEnabled': false,
    'optionsUrl': '',
    'homepageUrl': '',
    'permissions': ext.permissions,
    'hostPermissions': ext.hostPermissions,
  };

  /// Why [package] asks for more than the user approved in [approved], or
  /// null if it does not. Chrome refuses such a package; so does the app.
  static String? manifestExcess(Mv3Manifest package, Mv3Manifest approved) {
    Set<String> hosts(Mv3Manifest m) => <String>{
      ...m.hostPermissions,
      for (final cs in m.contentScripts) ...cs.matches,
    };
    final extraPermissions = package.permissions
        .where((p) => !approved.permissions.contains(p))
        .toList();
    if (extraPermissions.isNotEmpty) {
      return 'permissions ${extraPermissions.join(', ')}';
    }
    final approvedAny = <String>{
      ...approved.permissions,
      ...approved.optionalPermissions,
    };
    final extraOptional = package.optionalPermissions
        .where((p) => !approvedAny.contains(p))
        .toList();
    if (extraOptional.isNotEmpty) {
      return 'optional permissions ${extraOptional.join(', ')}';
    }
    final approvedHosts = hosts(approved);
    final extraHosts = hosts(package)
        .where((h) => !approvedHosts.contains(h))
        .toList();
    if (extraHosts.isNotEmpty) {
      return 'site access ${extraHosts.join(', ')}';
    }
    return null;
  }

  static const Map<String, String> _permissionMessages = <String, String>{
    'bookmarks': 'Read and change your bookmarks',
    'clipboardRead': 'Read data you copy and paste',
    'clipboardWrite': 'Modify data you copy and paste',
    'contentSettings':
        'Change your settings that control websites\' access to features '
        'such as cookies, JavaScript, plugins, geolocation, microphone, '
        'camera etc.',
    'debugger': 'Access the page debugger backend',
    'declarativeNetRequest': 'Block content on any page',
    'desktopCapture': 'Capture content of your screen',
    'downloads': 'Manage your downloads',
    'geolocation': 'Detect your physical location',
    'history':
        'Read and change your browsing history on all your signed-in '
        'devices',
    'identity.email': 'Know your email address',
    'management': 'Manage your apps, extensions, and themes',
    'nativeMessaging': 'Communicate with cooperating native applications',
    'notifications': 'Display notifications',
    'pageCapture': 'Read and change all your data on all websites',
    'privacy': 'Change your privacy-related settings',
    'proxy': 'Read and change all your data on all websites',
    'readingList': 'Read and change entries in the reading list',
    'tabCapture': 'Capture content of your screen',
    'tabs': 'Read your browsing history',
    'topSites': 'Read a list of your most frequently visited websites',
    'tts': 'Read all text spoken using synthesized speech',
    'webNavigation': 'Read your browsing history',
  };

  static bool _isAllSites(String pattern) =>
      pattern == '<all_urls>' ||
      RegExp(r'^(\*|https?):\/\/\*\/').hasMatch(pattern);

  /// Chrome's install-prompt warnings for [manifest], most significant first.
  static List<String> permissionWarnings(Mv3Manifest manifest) =>
      warningsFor(
        permissions: manifest.permissions,
        hostPatterns: <String>[
          ...manifest.hostPermissions,
          for (final cs in manifest.contentScripts) ...cs.matches,
        ],
      );

  /// Chrome's warnings for these API permissions and host patterns.
  static List<String> warningsFor({
    required Iterable<String> permissions,
    required Iterable<String> hostPatterns,
  }) {
    final warnings = <String>[];
    if (hostPatterns.isEmpty) {
      // No site access.
    } else if (hostPatterns.any(_isAllSites)) {
      warnings.add('Read and change all your data on all websites');
    } else {
      final hosts = <String>{};
      for (final pattern in hostPatterns) {
        final m = RegExp(r'^[^:]+:\/\/([^/]+)').firstMatch(pattern);
        if (m == null) continue;
        // Chrome names the host only, not the port.
        final host = m.group(1)!.replaceFirst(RegExp(r':(\d+|\*)$'), '');
        hosts.add(
          host.startsWith('*.') ? 'all ${host.substring(2)} sites' : host,
        );
      }
      final sorted = hosts.toList()..sort();
      if (sorted.length == 1) {
        warnings.add('Read and change your data on ${sorted.single}');
      } else if (sorted.length == 2) {
        warnings.add(
          'Read and change your data on ${sorted[0]} and ${sorted[1]}',
        );
      } else if (sorted.length > 2) {
        warnings.add(
          'Read and change your data on a number of websites: '
          '${sorted.join(', ')}',
        );
      }
    }
    for (final permission in permissions) {
      final message = _permissionMessages[permission];
      if (message != null && !warnings.contains(message)) {
        warnings.add(message);
      }
    }
    return warnings;
  }
}
