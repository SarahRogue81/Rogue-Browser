import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show FlutterError;
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../contracts/extension_port.dart';
import '../contracts/models.dart';
import '../contracts/persistence_port.dart';
import '../contracts/platform_port.dart';
import '../contracts/webview_port.dart';
import 'chrome_api_js.dart';
import 'crx3_parser.dart';
import 'cws_store_api.dart';
import 'dnr_compiler.dart';
import 'extension_i18n.dart';
import 'mv3_manifest.dart';

/// Optional delegate invoked by [ExtensionService] for `chrome.tabs.*` calls.
///
/// M6 wires this to M4's `TabManager`; pure-Dart unit tests can omit it or pass
/// a fake implementation without depending on `lib/src/state/`.
abstract interface class ExtensionTabDelegate {
  Future<List<Map<String, dynamic>>> queryTabs(
    String profileId,
    Map<String, dynamic> queryInfo,
  );

  Future<Map<String, dynamic>> createTab(
    String profileId,
    Map<String, dynamic> createProperties,
  );

  Future<Map<String, dynamic>?> updateTab(
    String profileId,
    int? tabId,
    Map<String, dynamic> updateProperties,
  );

  Future<Map<String, dynamic>?> getCurrentTab(String profileId);

  Future<dynamic> sendTabMessage(
    String profileId,
    int tabId,
    dynamic message,
    String extensionId,
  );
}

typedef CrxBytesDownloader = Future<Uint8List> Function(Uri uri);
typedef RuntimeMessageHandler = Future<dynamic> Function(
  String extensionId,
  String profileId,
  dynamic message,
);

/// Pure-Dart implementation of [ExtensionServicePort] managing CRX3 unpacking,
/// MV3 manifest validation, DNR rule compilation, per-profile extension state,
/// `chrome.*` API dispatch, and native channel synchronization.
class ExtensionService implements ExtensionServicePort {
  ExtensionService({
    required this._persistenceStore,
    required this._platformPort,
    MethodChannel? extensionsChannel,
    CrxBytesDownloader? crxDownloader,
    this._tabDelegate,
    this._onRuntimeMessage,
    String Function()? uiLanguage,
  })  : _uiLanguage = uiLanguage ?? _deviceUiLanguage,
        _extensionsChannel =
            extensionsChannel ?? const MethodChannel(kExtensionsMethodChannel),
        _crxDownloader = crxDownloader ?? _defaultHttpDownload;

  static const String registryStorageKey = 'extensions_registry';
  static const String defaultCwsProdVersion = '136.0.7103.0';

  final PersistenceStore _persistenceStore;
  final PlatformIntegrationPort _platformPort;
  final MethodChannel _extensionsChannel;
  final CrxBytesDownloader _crxDownloader;
  final ExtensionTabDelegate? _tabDelegate;
  final RuntimeMessageHandler? _onRuntimeMessage;

  /// The browser's UI language ("en-GB"), which extensions are localized to.
  final String Function() _uiLanguage;

  static String _deviceUiLanguage() =>
      ui.PlatformDispatcher.instance.locale.toLanguageTag();

  final StreamController<List<ExtensionRecord>> _extensionsController =
      StreamController<List<ExtensionRecord>>.broadcast();

  final List<ExtensionRecord> _installed = <ExtensionRecord>[];
  final Map<String, List<CompiledDnrRule>> _compiledDnrByExt =
      <String, List<CompiledDnrRule>>{};
  final Map<String, Mv3Manifest> _manifestsByExt = <String, Mv3Manifest>{};
  final Map<String, String> _rawManifestJsonByExt = <String, String>{};
  final Map<String, ExtensionI18n> _i18nByExt = <String, ExtensionI18n>{};

  bool _initialized = false;

  @override
  Stream<List<ExtensionRecord>> get extensionsStream =>
      _extensionsController.stream;

  @override
  List<ExtensionRecord> get installedExtensions =>
      List<ExtensionRecord>.unmodifiable(_installed);

  /// Compiled DNR rules currently loaded for [extensionId].
  List<CompiledDnrRule> compiledDnrRulesFor(String extensionId) =>
      List<CompiledDnrRule>.unmodifiable(
        _compiledDnrByExt[extensionId] ?? const <CompiledDnrRule>[],
      );

  /// Parsed MV3 manifest for [extensionId], if loaded.
  Mv3Manifest? manifestFor(String extensionId) => _manifestsByExt[extensionId];

  /// Builds the official Chrome Web Store CRX3 download URI for [extensionId].
  static Uri buildCwsDownloadUri(
    String extensionId, {
    String prodVersion = defaultCwsProdVersion,
  }) {
    if (!Crx3Parser.isValidExtensionId(extensionId)) {
      throw ArgumentError.value(
        extensionId,
        'extensionId',
        'Must be a 32-character lowercase [a-p] extension ID',
      );
    }
    return Uri.https(
      'clients2.google.com',
      '/service/update2/crx',
      <String, String>{
        'response': 'redirect',
        'prodversion': prodVersion,
        'acceptformat': 'crx2,crx3',
        'x': 'id=$extensionId&installsource=ondemand&uc',
      },
    );
  }

  @override
  Future<void> initialize() async {
    if (_initialized) {
      return;
    }
    _installed.clear();
    _compiledDnrByExt.clear();
    _manifestsByExt.clear();
    _rawManifestJsonByExt.clear();
    _i18nByExt.clear();

    final saved = await _persistenceStore.readJson(registryStorageKey);
    final rawList = saved?['extensions'];
    if (rawList is List) {
      for (final item in rawList) {
        if (item is! Map) continue;
        try {
          final record = ExtensionRecord.fromJson(
            Map<String, dynamic>.from(item),
          );
          _installed.add(await _hydrateExtensionMetadataFromDisk(record));
        } catch (_) {
          // Skip corrupt persisted entry without failing startup.
        }
      }
    }

    _initialized = true;
    _emitExtensions();

    for (final record in _installed) {
      await _registerExtensionAssetsNative(record);
    }
  }

  @override
  Future<ExtensionInstallResult> installFromCrxBytes(
    Uint8List crxBytes, {
    String? extensionIdHint,
    String? profileId,
  }) => _installCrx(
    crxBytes,
    extensionIdHint: extensionIdHint,
    profileId: profileId,
  );

  /// With [approvedManifestJson] (a Chrome Web Store install the user has
  /// accepted), the package must be [extensionIdHint] and ask for nothing
  /// beyond that manifest, as in Chrome.
  Future<ExtensionInstallResult> _installCrx(
    Uint8List crxBytes, {
    String? extensionIdHint,
    String? profileId,
    String? approvedManifestJson,
  }) async {
    if (!_initialized) {
      await initialize();
    }

    try {
      final dirs = await _platformPort.getAppDirectories();
      final extensionsRoot = Directory(dirs.extensionsDir);
      if (!await extensionsRoot.exists()) {
        await extensionsRoot.create(recursive: true);
      }

      final pkg = Crx3Parser.parseBytes(
        crxBytes,
        extensionIdHint: extensionIdHint,
      );

      final manifestBytes = pkg.entries['manifest.json'];
      if (manifestBytes == null) {
        return const ExtensionInstallResult(
          success: false,
          errorMessage: 'CRX3 archive is missing manifest.json',
        );
      }

      final packageManifestText = utf8.decode(manifestBytes);
      final packageManifest = Mv3Manifest.parseJsonString(packageManifestText);
      final i18n = ExtensionI18n.load(
        manifest: packageManifest.rawJson,
        extensionId: pkg.extensionId,
        uiLanguage: _uiLanguage(),
        readFile: (path) {
          final bytes = pkg.entries[path];
          return bytes == null ? null : utf8.decode(bytes);
        },
        hasLocalesDir: pkg.entries.keys.any((k) => k.startsWith('_locales/')),
      );
      final rawManifestText = jsonEncode(
        i18n.localizeManifest(packageManifest.rawJson),
      );
      final manifest = Mv3Manifest.parseJsonString(rawManifestText);

      if (approvedManifestJson != null) {
        if (pkg.extensionId != extensionIdHint) {
          return ExtensionInstallResult(
            success: false,
            errorMessage:
                'The downloaded package is ${pkg.extensionId}, not '
                '$extensionIdHint',
          );
        }
        final excess = CwsStoreApi.manifestExcess(
          packageManifest,
          Mv3Manifest.parseJsonString(approvedManifestJson),
        );
        if (excess != null) {
          return ExtensionInstallResult(
            success: false,
            errorMessage:
                'Manifest file is invalid: the package asks for $excess, '
                'which was not approved',
          );
        }
      }

      // Compile DNR rulesets before committing to registry so invalid rules fail cleanly.
      final compiledRules = <CompiledDnrRule>[];
      for (final ruleFile in manifest.enabledDnrRuleFiles) {
        final ruleBytes = pkg.entries[ruleFile];
        if (ruleBytes == null) {
          return ExtensionInstallResult(
            success: false,
            errorMessage: 'Missing DNR ruleset file "$ruleFile"',
          );
        }
        compiledRules.addAll(
          DnrCompiler.compileJsonStringLenient(
            utf8.decode(ruleBytes),
            extensionId: pkg.extensionId,
          ).rules,
        );
      }

      final targetDir = Directory(p.join(extensionsRoot.path, pkg.extensionId));
      if (await targetDir.exists()) {
        await targetDir.delete(recursive: true);
      }
      final unpacked = await Crx3Parser.unpackToDirectory(
        crxBytes,
        targetDir,
        extensionIdHint: pkg.extensionId,
      );

      final existingIdx = _installed.indexWhere((e) => e.id == pkg.extensionId);
      final existing = existingIdx >= 0 ? _installed[existingIdx] : null;

      final enabledByProfile = Map<String, bool>.from(
        existing?.enabledByProfile ?? const <String, bool>{},
      );
      if (profileId != null && profileId.isNotEmpty) {
        enabledByProfile[profileId] = true;
      }

      final record = manifest.toExtensionRecord(
        id: pkg.extensionId,
        installPath: unpacked.installPath,
        installedAt: DateTime.now().toUtc(),
        enabledByProfile: enabledByProfile,
        pinnedByProfile: existing?.pinnedByProfile ?? const <String, bool>{},
        fullAccessByProfile:
            existing?.fullAccessByProfile ?? const <String, bool>{},
        grantedHostsByProfile:
            existing?.grantedHostsByProfile ?? const <String, List<String>>{},
      );

      if (existingIdx >= 0) {
        _installed[existingIdx] = record;
      } else {
        _installed.add(record);
      }

      _compiledDnrByExt[record.id] =
          List<CompiledDnrRule>.unmodifiable(compiledRules);
      _manifestsByExt[record.id] = manifest;
      _rawManifestJsonByExt[record.id] = rawManifestText;
      _i18nByExt[record.id] = i18n;

      await _persistRegistry();
      _emitExtensions();

      await _registerExtensionAssetsNative(record);
      await syncNative(profileId ?? 'default');

      return ExtensionInstallResult(success: true, extension: record);
    } on FormatException catch (e) {
      return ExtensionInstallResult(
        success: false,
        errorMessage: e.message,
      );
    } on FileSystemException catch (e) {
      return ExtensionInstallResult(
        success: false,
        errorMessage: e.message,
      );
    } catch (e) {
      return ExtensionInstallResult(
        success: false,
        errorMessage: e.toString(),
      );
    }
  }

  @override
  Future<ExtensionInstallResult> installFromCws({
    required String extensionId,
    String? crxUrl,
    String? profileId,
    String? approvedManifestJson,
  }) async {
    final trimmedUrl = crxUrl?.trim() ?? '';
    if (extensionId.isNotEmpty && !Crx3Parser.isValidExtensionId(extensionId)) {
      return ExtensionInstallResult(
        success: false,
        errorMessage:
            'Invalid Chrome Web Store extension ID "$extensionId" (expected 32 chars [a-p])',
      );
    }
    if (approvedManifestJson != null &&
        (extensionId.isEmpty || trimmedUrl.isNotEmpty)) {
      return const ExtensionInstallResult(
        success: false,
        errorMessage: 'An approved install is downloaded by extension ID',
      );
    }
    if (extensionId.isEmpty && trimmedUrl.isEmpty) {
      return const ExtensionInstallResult(
        success: false,
        errorMessage: 'Chrome Web Store install requires extensionId or crxUrl',
      );
    }

    try {
      final uri = trimmedUrl.isNotEmpty
          ? Uri.parse(trimmedUrl)
          : buildCwsDownloadUri(extensionId);
      final crxBytes = await _crxDownloader(uri);
      if (crxBytes.isEmpty) {
        return const ExtensionInstallResult(
          success: false,
          errorMessage: 'Downloaded CRX3 payload is empty',
        );
      }
      return await _installCrx(
        crxBytes,
        extensionIdHint: extensionId.isEmpty ? null : extensionId,
        profileId: profileId,
        approvedManifestJson: approvedManifestJson,
      );
    } catch (e) {
      return ExtensionInstallResult(
        success: false,
        errorMessage: 'Failed to download extension "$extensionId": $e',
      );
    }
  }

  @override
  Future<void> uninstall(String extensionId) async {
    if (!_initialized) {
      await initialize();
    }

    final idx = _installed.indexWhere((e) => e.id == extensionId);
    if (idx < 0) {
      return;
    }

    final removed = _installed.removeAt(idx);
    _compiledDnrByExt.remove(extensionId);
    _manifestsByExt.remove(extensionId);
    _rawManifestJsonByExt.remove(extensionId);
    _i18nByExt.remove(extensionId);

    final dir = Directory(removed.installPath);
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }

    final storageKeys = await _persistenceStore.listKeys(
      prefix: 'ext_storage_${extensionId}_',
    );
    for (final key in storageKeys) {
      await _persistenceStore.deleteKey(key);
    }

    await _persistRegistry();
    _emitExtensions();

    await _invokeChannel('unregisterExtension', <String, dynamic>{
      'extensionId': extensionId,
    });
  }

  @override
  Future<void> setEnabled({
    required String extensionId,
    required String profileId,
    required bool enabled,
  }) async {
    await _updateRecord(extensionId, (record) {
      final updated = Map<String, bool>.from(record.enabledByProfile);
      updated[profileId] = enabled;
      return record.copyWith(enabledByProfile: updated);
    });
    await syncNative(profileId);
  }

  @override
  Future<void> setPinned({
    required String extensionId,
    required String profileId,
    required bool pinned,
  }) async {
    await _updateRecord(extensionId, (record) {
      final updated = Map<String, bool>.from(record.pinnedByProfile);
      updated[profileId] = pinned;
      return record.copyWith(pinnedByProfile: updated);
    });
  }

  @override
  Future<void> setFullAccess({
    required String extensionId,
    required String profileId,
    required bool fullAccess,
  }) async {
    await _updateRecord(extensionId, (record) {
      final updated = Map<String, bool>.from(record.fullAccessByProfile);
      updated[profileId] = fullAccess;
      return record.copyWith(fullAccessByProfile: updated);
    });
    await syncNative(profileId);
  }

  @override
  List<ExtensionRecord> getActiveExtensions({
    required String profileId,
    String? url,
  }) {
    final enabled = _installed
        .where((ext) => ext.isEnabledFor(profileId))
        .toList(growable: false);
    if (url == null || url.isEmpty) {
      return enabled;
    }

    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme) {
      return const <ExtensionRecord>[];
    }

    final scheme = uri.scheme.toLowerCase();
    if (scheme == 'rb' ||
        scheme == 'chrome' ||
        scheme == 'about' ||
        scheme == 'data' ||
        scheme == 'javascript') {
      return const <ExtensionRecord>[];
    }

    return enabled
        .where((ext) => _extensionMatchesUrl(ext, profileId, uri))
        .toList(growable: false);
  }

  @override
  List<ExtensionRecord> getPinnedExtensions(String profileId) {
    return _installed
        .where(
          (ext) => ext.isEnabledFor(profileId) && ext.isPinnedFor(profileId),
        )
        .toList(growable: false);
  }

  @override
  List<ExtensionRecord> getFullAccessExtensions(String profileId) {
    return _installed
        .where(
          (ext) =>
              ext.isEnabledFor(profileId) && ext.hasFullAccessFor(profileId),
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
  }) async {
    final record = _findRecord(extensionId);
    if (record == null) {
      throw StateError('Extension "$extensionId" is not installed');
    }
    if (!record.isEnabledFor(profileId)) {
      throw StateError(
        'Extension "$extensionId" is disabled for profile "$profileId"',
      );
    }
    if (callerUrl != null && !_callerMayActAs(record, profileId, callerUrl)) {
      throw StateError(
        'Extension "$extensionId" is not active on this page',
      );
    }
    // Matches Chrome: a call from a web page comes from a content script,
    // and content scripts only get chrome.storage and chrome.runtime.
    if (callerUrl != null &&
        !_isExtensionPageUrl(callerUrl) &&
        !_contentScriptNamespaces.contains(namespace)) {
      throw StateError(
        'chrome.$namespace is not available in content scripts',
      );
    }

    switch (namespace) {
      case 'storage':
        // Matches Chrome: chrome.storage is undefined without "storage".
        if (!record.permissions.contains('storage')) {
          throw StateError(
            'chrome.storage requires the "storage" permission in manifest.json',
          );
        }
        return _handleStorageCall(extensionId, profileId, method, args);
      case 'runtime':
        return _handleRuntimeCall(record, profileId, method, args);
      case 'tabs':
        final result = await _handleTabsCall(record, profileId, method, args);
        if (method == 'sendMessage') return result;
        return _redactTabsResult(record, profileId, result);
      default:
        throw UnsupportedError('Unsupported chrome.$namespace API namespace');
    }
  }

  /// Convenience helper connecting a [WebViewControllerPort]'s
  /// [ExtensionApiCallEvent] back to [respondExtensionMessage].
  Future<void> handleWebViewApiCall(
    WebViewControllerPort controller,
    ExtensionApiCallEvent event, {
    required String profileId,
  }) async {
    try {
      final result = await handleJsApiCall(
        extensionId: event.extensionId,
        profileId: profileId,
        namespace: event.namespace,
        method: event.method,
        args: event.args,
        callerUrl: event.pageUrl,
      );
      await controller.respondExtensionMessage(
        event.requestId,
        result: result,
      );
    } catch (e) {
      await controller.respondExtensionMessage(
        event.requestId,
        error: e.toString(),
      );
    }
  }

  @override
  Future<void> syncNative(String profileId) async {
    final activeForProfile = _installed
        .where((ext) => ext.isEnabledFor(profileId))
        .toList(growable: false);

    final serializedExtensions = <Map<String, dynamic>>[];
    for (final ext in activeForProfile) {
      final manifest = _manifestsByExt[ext.id];
      final manifestJson = _rawManifestJsonByExt[ext.id] ??
          jsonEncode(<String, dynamic>{
            'manifest_version': ext.manifestVersion,
            'name': ext.name,
            'version': ext.version,
            'description': ext.description,
            'permissions': ext.permissions,
            'host_permissions': ext.hostPermissions,
          });
      final rules = _compiledDnrByExt[ext.id] ?? const <CompiledDnrRule>[];

      serializedExtensions.add(<String, dynamic>{
        'id': ext.id,
        'name': ext.name,
        'version': ext.version,
        'installPath': ext.installPath,
        'hasFullAccess': ext.hasFullAccessFor(profileId),
        'manifestJson': manifestJson,
        'i18nJson': _i18nByExt[ext.id]?.toNativeJson(),
        'webAccessibleResources': (manifest?.webAccessibleResources ??
                const <Mv3WebAccessibleResource>[])
            .map((w) => w.toJson())
            .toList(growable: false),
        'contentScripts': _effectiveContentScripts(ext, profileId)
            .map((cs) => cs.toJson())
            .toList(growable: false),
        'dnrRules': DnrCompiler.toNativeRulesPayload(rules),
      });
    }

    await _invokeChannel('syncProfileExtensions', <String, dynamic>{
      'profileId': profileId,
      'extensions': serializedExtensions,
      'cwsInterceptorJs': ChromeApiJs.buildCwsInterceptorJs(),
    });
  }

  @override
  String? resolveExtensionAssetUrl(String extensionId, String relativePath) {
    final record = _findRecord(extensionId);
    if (record == null) {
      return null;
    }
    var trimmed = relativePath.trim();
    while (trimmed.startsWith('/')) {
      trimmed = trimmed.substring(1);
    }
    try {
      final clean = Crx3Parser.sanitizeArchiveEntryPath(trimmed);
      return 'chrome-extension://$extensionId/$clean';
    } on Crx3ParseException {
      return null;
    }
  }

  /// Releases internal stream resources when the service is torn down.
  Future<void> dispose() async {
    await _extensionsController.close();
  }

  ExtensionRecord? _findRecord(String extensionId) {
    for (final ext in _installed) {
      if (ext.id == extensionId) return ext;
    }
    return null;
  }

  bool _extensionMatchesUrl(
    ExtensionRecord ext,
    String profileId,
    Uri uri,
  ) {
    final explicitFullAccess = ext.fullAccessByProfile[profileId];
    if (ext.hasFullAccessFor(profileId)) {
      return MatchPattern.parse('<all_urls>').matchesUri(uri);
    }

    final granted = ext.grantedHostsByProfile[profileId] ?? const <String>[];
    for (final patternStr in granted) {
      if (MatchPattern.isValid(patternStr) &&
          MatchPattern.parse(patternStr).matchesUri(uri)) {
        return true;
      }
    }

    const broadAllUrlPatterns = <String>{
      '<all_urls>',
      '*://*/*',
      'http://*/*',
      'https://*/*',
    };

    for (final patternStr in ext.hostPermissions) {
      if (explicitFullAccess == false &&
          broadAllUrlPatterns.contains(patternStr)) {
        continue;
      }
      if (MatchPattern.isValid(patternStr) &&
          MatchPattern.parse(patternStr).matchesUri(uri)) {
        return true;
      }
    }

    for (final script in ext.contentScripts) {
      var matched = false;
      for (final patternStr in script.matches) {
        if (MatchPattern.isValid(patternStr) &&
            MatchPattern.parse(patternStr).matchesUri(uri)) {
          matched = true;
          break;
        }
      }
      if (!matched) continue;

      var excluded = false;
      for (final excludeStr in script.excludeMatches) {
        if (MatchPattern.isValid(excludeStr) &&
            MatchPattern.parse(excludeStr).matchesUri(uri)) {
          excluded = true;
          break;
        }
      }
      if (!excluded) return true;
    }

    return false;
  }

  Future<void> _updateRecord(
    String extensionId,
    ExtensionRecord Function(ExtensionRecord current) updater,
  ) async {
    if (!_initialized) {
      await initialize();
    }
    final idx = _installed.indexWhere((e) => e.id == extensionId);
    if (idx < 0) {
      throw StateError('Extension "$extensionId" is not installed');
    }
    _installed[idx] = updater(_installed[idx]);
    await _persistRegistry();
    _emitExtensions();
  }

  /// Loads [record]'s manifest from disk, localized to the current UI
  /// language (as Chrome does at each start), and returns the record with
  /// its localized name and description.
  Future<ExtensionRecord> _hydrateExtensionMetadataFromDisk(
    ExtensionRecord record,
  ) async {
    final manifestFile = File(p.join(record.installPath, 'manifest.json'));
    if (!await manifestFile.exists()) {
      return record;
    }
    final packageText = await manifestFile.readAsString();
    var rawText = packageText;
    final packageJson = Mv3Manifest.parseJsonString(packageText).rawJson;
    try {
      final i18n = ExtensionI18n.load(
        manifest: packageJson,
        extensionId: record.id,
        uiLanguage: _uiLanguage(),
        readFile: (path) {
          final f = File(p.joinAll(<String>[record.installPath, ...path.split('/')]));
          return f.existsSync() ? f.readAsStringSync() : null;
        },
        hasLocalesDir: Directory(p.join(record.installPath, '_locales')).existsSync(),
      );
      _i18nByExt[record.id] = i18n;
      rawText = jsonEncode(i18n.localizeManifest(packageJson));
    } on FormatException {
      // Installed before localization was checked: keep it, unlocalized.
    }
    final manifest = Mv3Manifest.parseJsonString(rawText);

    final compiledRules = <CompiledDnrRule>[];
    for (final ruleFile in manifest.enabledDnrRuleFiles) {
      final clean = Crx3Parser.sanitizeArchiveEntryPath(ruleFile);
      final file = File(p.joinAll(<String>[record.installPath, ...clean.split('/')]));
      if (await file.exists()) {
        compiledRules.addAll(
          DnrCompiler.compileJsonStringLenient(
            await file.readAsString(),
            extensionId: record.id,
          ).rules,
        );
      }
    }
    _rawManifestJsonByExt[record.id] = rawText;
    _manifestsByExt[record.id] = manifest;
    _compiledDnrByExt[record.id] =
        List<CompiledDnrRule>.unmodifiable(compiledRules);
    return record.copyWith(
      name: manifest.name,
      description: manifest.description,
    );
  }

  Future<void> _registerExtensionAssetsNative(ExtensionRecord record) async {
    final manifest = _manifestsByExt[record.id];
    await _invokeChannel('registerExtensionAssets', <String, dynamic>{
      'extensionId': record.id,
      'installPath': record.installPath,
      'manifestJson': _rawManifestJsonByExt[record.id],
      'i18nJson': _i18nByExt[record.id]?.toNativeJson(),
      'webAccessibleResources': (manifest?.webAccessibleResources ??
              const <Mv3WebAccessibleResource>[])
          .map((w) => w.toJson())
          .toList(growable: false),
    });
  }

  Future<dynamic> _handleStorageCall(
    String extensionId,
    String profileId,
    String method,
    Map<String, dynamic> args,
  ) async {
    var area = args['area'] as String? ?? 'local';
    var op = method;
    final dotIndex = method.indexOf('.');
    if (dotIndex > 0) {
      area = method.substring(0, dotIndex);
      op = method.substring(dotIndex + 1);
    }
    if (area != 'local' && area != 'sync') {
      throw ArgumentError.value(area, 'area', 'Unsupported chrome.storage area');
    }
    final storageKey = 'ext_storage_${extensionId}_${profileId}_$area';
    final stored = await _persistenceStore.readJson(storageKey);
    final rawData = stored?['data'];
    final data = rawData is Map
        ? Map<String, dynamic>.from(rawData)
        : <String, dynamic>{};

    switch (op) {
      case 'get':
        final keys = args['keys'];
        if (keys == null) {
          return Map<String, dynamic>.from(data);
        }
        if (keys is String) {
          return <String, dynamic>{
            if (data.containsKey(keys)) keys: data[keys],
          };
        }
        if (keys is List) {
          final out = <String, dynamic>{};
          for (final k in keys) {
            final keyStr = k.toString();
            if (data.containsKey(keyStr)) {
              out[keyStr] = data[keyStr];
            }
          }
          return out;
        }
        if (keys is Map) {
          final out = <String, dynamic>{};
          for (final entry in keys.entries) {
            final keyStr = entry.key.toString();
            out[keyStr] = data.containsKey(keyStr) ? data[keyStr] : entry.value;
          }
          return out;
        }
        throw ArgumentError.value(keys, 'keys', 'Unsupported storage.get keys');

      case 'set':
        final rawItems = args['items'];
        final Map<String, dynamic> items;
        if (rawItems is Map) {
          items = Map<String, dynamic>.from(rawItems);
        } else if (rawItems == null) {
          items = Map<String, dynamic>.from(args)..remove('area');
        } else {
          throw ArgumentError.value(
            rawItems,
            'items',
            'storage.set requires a map',
          );
        }
        for (final entry in items.entries) {
          data[entry.key] = entry.value;
        }
        await _persistenceStore.writeJson(
          storageKey,
          <String, dynamic>{'data': data},
        );
        return null;

      case 'remove':
        final keys = args['keys'];
        if (keys is String) {
          data.remove(keys);
        } else if (keys is List) {
          for (final k in keys) {
            data.remove(k.toString());
          }
        } else if (keys != null) {
          throw ArgumentError.value(
            keys,
            'keys',
            'storage.remove requires string or list of strings',
          );
        }
        await _persistenceStore.writeJson(
          storageKey,
          <String, dynamic>{'data': data},
        );
        return null;

      case 'clear':
        await _persistenceStore.writeJson(
          storageKey,
          <String, dynamic>{'data': <String, dynamic>{}},
        );
        return null;

      default:
        throw UnsupportedError('Unsupported chrome.storage.$method');
    }
  }

  Future<dynamic> _handleRuntimeCall(
    ExtensionRecord record,
    String profileId,
    String method,
    Map<String, dynamic> args,
  ) async {
    switch (method) {
      case 'getManifest':
        final manifest = _manifestsByExt[record.id];
        if (manifest != null) {
          return Map<String, dynamic>.from(manifest.rawJson);
        }
        final rawText = _rawManifestJsonByExt[record.id];
        if (rawText != null) {
          final decoded = jsonDecode(rawText);
          if (decoded is Map) {
            return Map<String, dynamic>.from(decoded);
          }
        }
        return <String, dynamic>{
          'manifest_version': record.manifestVersion,
          'name': record.name,
          'version': record.version,
          'description': record.description,
          'permissions': record.permissions,
          'host_permissions': record.hostPermissions,
        };

      case 'getURL':
        final path = args['path'] as String? ?? '';
        return resolveExtensionAssetUrl(record.id, path);

      case 'sendMessage':
        final message = args['message'];
        if (_onRuntimeMessage != null) {
          return _onRuntimeMessage(record.id, profileId, message);
        }
        return null;

      default:
        throw UnsupportedError('Unsupported chrome.runtime.$method');
    }
  }

  Future<dynamic> _handleTabsCall(
    ExtensionRecord record,
    String profileId,
    String method,
    Map<String, dynamic> args,
  ) async {
    switch (method) {
      case 'query':
        final queryInfoRaw = args['queryInfo'];
        final queryInfo = queryInfoRaw is Map
            ? Map<String, dynamic>.from(queryInfoRaw)
            : Map<String, dynamic>.from(args);
        if (_tabDelegate != null) {
          return _tabDelegate.queryTabs(profileId, queryInfo);
        }
        return const <Map<String, dynamic>>[];

      case 'create':
        final createRaw = args['createProperties'];
        final createProps = createRaw is Map
            ? Map<String, dynamic>.from(createRaw)
            : Map<String, dynamic>.from(args);
        if (_tabDelegate != null) {
          return _tabDelegate.createTab(profileId, createProps);
        }
        return <String, dynamic>{
          'id': 1,
          'url': createProps['url'] ?? 'about:blank',
          'active': createProps['active'] ?? true,
        };

      case 'update':
        final tabId = (args['tabId'] as num?)?.toInt();
        final updateRaw = args['updateProperties'];
        final updateProps = updateRaw is Map
            ? Map<String, dynamic>.from(updateRaw)
            : (Map<String, dynamic>.from(args)..remove('tabId'));
        if (_tabDelegate != null) {
          return _tabDelegate.updateTab(profileId, tabId, updateProps);
        }
        return null;

      case 'getCurrent':
        if (_tabDelegate != null) {
          return _tabDelegate.getCurrentTab(profileId);
        }
        return null;

      case 'sendMessage':
        final tabId = (args['tabId'] as num?)?.toInt();
        if (tabId == null) {
          throw ArgumentError('chrome.tabs.sendMessage requires a numeric tabId');
        }
        if (_tabDelegate != null) {
          return _tabDelegate.sendTabMessage(
            profileId,
            tabId,
            args['message'],
            record.id,
          );
        }
        return null;

      default:
        throw UnsupportedError('Unsupported chrome.tabs.$method');
    }
  }

  /// Tab fields Chrome only exposes with the "tabs" permission or host
  /// access to the tab's URL.
  static const List<String> _sensitiveTabFields = <String>[
    'url',
    'pendingUrl',
    'title',
    'favIconUrl',
  ];

  /// Strips [_sensitiveTabFields] from tab objects in [result] unless
  /// [record] may see them, mirroring Chrome's chrome.tabs behaviour.
  dynamic _redactTabsResult(
    ExtensionRecord record,
    String profileId,
    dynamic result,
  ) {
    if (record.permissions.contains('tabs')) return result;
    Map<String, dynamic> redact(Map<Object?, Object?> tab) {
      final copy = Map<String, dynamic>.from(tab);
      final url = copy['url'] ?? copy['pendingUrl'];
      final uri = url is String ? Uri.tryParse(url) : null;
      if (uri != null && _hasHostAccess(record, profileId, uri)) return copy;
      _sensitiveTabFields.forEach(copy.remove);
      return copy;
    }

    if (result is Map) return redact(result);
    if (result is List) {
      return result
          .map((t) => t is Map ? redact(t) : t)
          .toList(growable: false);
    }
    return result;
  }

  /// The content scripts that may actually run for [profileId].
  ///
  /// Without "full access on all sites", host-wide match patterns
  /// (`<all_urls>`, `*://*/*`, `https://*/*`, ...) are withheld, like Chrome's
  /// withheld host permissions. A withheld pattern covering every path is
  /// replaced by the hosts the user granted explicitly; scripts left with no
  /// match patterns are dropped. Site-specific patterns are kept.
  List<ExtensionContentScript> _effectiveContentScripts(
    ExtensionRecord ext,
    String profileId,
  ) {
    if (ext.hasFullAccessFor(profileId)) return ext.contentScripts;
    final granted = (ext.grantedHostsByProfile[profileId] ?? const <String>[])
        .where(MatchPattern.isValid)
        .toList(growable: false);
    final effective = <ExtensionContentScript>[];
    for (final script in ext.contentScripts) {
      final matches = <String>[];
      var substituteGranted = false;
      for (final pattern in script.matches) {
        final parsed =
            MatchPattern.isValid(pattern) ? MatchPattern.parse(pattern) : null;
        final hostWide = parsed != null && (parsed.isAllUrls || parsed.host == '*');
        if (!hostWide) {
          matches.add(pattern);
        } else if (parsed.isAllUrls || parsed.pathPattern == '/*') {
          substituteGranted = true;
        }
      }
      if (substituteGranted) {
        for (final g in granted) {
          if (!matches.contains(g)) matches.add(g);
        }
      }
      if (matches.isEmpty) continue;
      effective.add(script.copyWith(matches: matches));
    }
    return effective;
  }

  static const Set<String> _contentScriptNamespaces = <String>{
    'storage',
    'runtime',
  };

  static bool _isExtensionPageUrl(String url) =>
      Uri.tryParse(url.trim())?.scheme.toLowerCase() == 'chrome-extension';

  /// Whether a bridge call made from the page at [callerUrl] may act as [ext].
  ///
  /// The native bridge is visible to every page and the caller names the
  /// extension itself, so without this check any website could use an
  /// installed extension's storage or tabs access. An extension page may only
  /// act as its own extension; a web page only as an extension whose content
  /// scripts run on it.
  bool _callerMayActAs(ExtensionRecord ext, String profileId, String callerUrl) {
    final uri = Uri.tryParse(callerUrl.trim());
    if (uri == null || uri.scheme.isEmpty) return false;
    if (uri.scheme.toLowerCase() == 'chrome-extension') {
      return uri.host.toLowerCase() == ext.id.toLowerCase();
    }
    bool matchesAny(List<String> patterns) => patterns.any(
          (pattern) =>
              MatchPattern.isValid(pattern) &&
              MatchPattern.parse(pattern).matchesUri(uri),
        );
    return _effectiveContentScripts(ext, profileId).any(
      (script) =>
          matchesAny(script.matches) && !matchesAny(script.excludeMatches),
    );
  }

  bool _hasHostAccess(ExtensionRecord ext, String profileId, Uri uri) {
    if (ext.hasFullAccessFor(profileId)) {
      return MatchPattern.parse('<all_urls>').matchesUri(uri);
    }
    final granted = ext.grantedHostsByProfile[profileId] ?? const <String>[];
    return granted.any(
      (pattern) =>
          MatchPattern.isValid(pattern) &&
          MatchPattern.parse(pattern).matchesUri(uri),
    );
  }

  Future<void> _persistRegistry() async {
    await _persistenceStore.writeJson(
      registryStorageKey,
      <String, dynamic>{
        'extensions': _installed.map((e) => e.toJson()).toList(growable: false),
      },
    );
  }

  void _emitExtensions() {
    if (!_extensionsController.isClosed) {
      _extensionsController.add(installedExtensions);
    }
  }

  Future<void> _invokeChannel(
    String method,
    Map<String, dynamic> arguments,
  ) async {
    try {
      await _extensionsChannel.invokeMethod<dynamic>(method, arguments);
    } on MissingPluginException {
      // Host unit tests or environments without an Android MethodChannel handler.
    } on FlutterError catch (e) {
      if (!e.message.contains('Binding has not yet been initialized')) {
        rethrow;
      }
    }
  }

  static Future<Uint8List> _defaultHttpDownload(Uri uri) async {
    final client = HttpClient();
    try {
      final request = await client.getUrl(uri);
      request.followRedirects = true;
      request.maxRedirects = 8;
      final response = await request.close();
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException(
          'HTTP ${response.statusCode} downloading CRX3 package',
          uri: uri,
        );
      }
      final builder = BytesBuilder(copy: false);
      await for (final chunk in response) {
        builder.add(chunk);
      }
      return builder.takeBytes();
    } finally {
      client.close(force: true);
    }
  }
}
