import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' show Random;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart'
    show FlutterError, listEquals, visibleForTesting;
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
import 'dnr_runtime.dart';
import 'extension_action.dart';
import 'extension_alarms.dart';
import 'extension_error_log.dart';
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

  /// The tab with the app's tab ID [appTabId] as a `tabs.Tab`, or null.
  Future<Map<String, dynamic>?> describeTab(String profileId, String appTabId);

  /// Closes the tab with extension tab ID [tabId]; false if there is none.
  Future<bool> removeTab(String profileId, int tabId);

  /// The web view showing the tab with extension tab ID [tabId] in
  /// [profileId], for `chrome.scripting`; null if there is none.
  WebViewControllerPort? controllerForTab(String profileId, int tabId);

  /// The extension tab ID of the app's tab [appTabId], or null.
  int? extensionTabIdFor(String appTabId);
}

/// An error a `chrome.*` call reports to the extension; [message] is what
/// it sees as `chrome.runtime.lastError.message` (or the rejection).
class ExtensionApiException implements Exception {
  const ExtensionApiException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Chrome's errors for a runtime message nobody received or answered.
const String kNoReceiverError =
    'Could not establish connection. Receiving end does not exist.';
const String kPortClosedError =
    'The message port closed before a response was received.';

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
    this._hostBackgrounds = true,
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

  /// Whether this engine runs extensions' background service workers (the
  /// browser does; an installed web app's engine does not).
  final bool _hostBackgrounds;

  /// Errors the extensions' service workers reported (the Errors view in
  /// Developer mode).
  final ExtensionErrorLog errorLog = ExtensionErrorLog();

  /// runtime.onInstalled to deliver to each profile's worker: extension ID
  /// to the event's arguments and the profiles that already got it.
  final Map<String, ({String argsJson, Set<String> delivered})>
      _installEvents = <String, ({String argsJson, Set<String> delivered})>{};

  /// Profiles whose workers have had runtime.onStartup.
  final Set<String> _startedProfiles = <String>{};

  /// chrome.storage.session: in memory, "ext/profile" → items.
  final Map<String, Map<String, dynamic>> _sessionStorage =
      <String, Map<String, dynamic>>{};

  /// chrome.contextMenus items, "ext/profile" → id → properties. Kept for
  /// the menu UI; not shown yet.
  final Map<String, Map<String, Map<String, dynamic>>> _contextMenus =
      <String, Map<String, Map<String, dynamic>>>{};

  late final ExtensionAlarms _alarms = ExtensionAlarms(
    store: _persistenceStore,
    onAlarm: (profileId, extensionId, alarm) => unawaited(
      _invokeChannel('fireBackgroundEvent', <String, dynamic>{
        'profileId': profileId,
        'extensionId': extensionId,
        'name': 'alarms.onAlarm',
        'argsJson': jsonEncode(<Object?>[alarm]),
      }),
    ),
  );

  bool _initialized = false;

  /// `chrome.declarativeNetRequest`'s runtime state, and what native has.
  late final DnrRuntime _dnr = DnrRuntime(
    store: _persistenceStore,
    invoke: _invokeChannelForResult,
  );

  /// Every extension's toolbar button (`chrome.action`), as it should show.
  final ExtensionActionStore actions = ExtensionActionStore();

  /// Opens an extension's popup on the active tab, for `action.openPopup`;
  /// set by the browser window. False if it couldn't (one is already open).
  Future<bool> Function(String extensionId, String profileId)?
  actionPopupOpener;

  /// What [ext]'s toolbar button shows on the app's tab [appTabId].
  ExtensionActionView actionView(
    ExtensionRecord ext,
    String profileId,
    String? appTabId,
  ) => actions.view(
    profileId: profileId,
    extensionId: ext.id,
    title: _actionTitle(ext),
    popupPath: ext.popupPath,
    tabId: appTabId == null ? null : _tabDelegate?.extensionTabIdFor(appTabId),
    showDnrCount: _dnr.displaysActionCount(ext, profileId),
  );

  /// The app's tab [appTabId] started a new page ([closed]: it closed):
  /// what extensions set for that tab goes, as in Chrome.
  void onTabNewPage(String appTabId, {bool closed = false}) {
    final tabId = _tabDelegate?.extensionTabIdFor(appTabId);
    if (tabId != null) actions.clearTab(tabId, closed: closed);
  }

  /// The manifest's `default_title`, or the extension's name.
  String _actionTitle(ExtensionRecord ext) {
    final title = _manifestsByExt[ext.id]?.action?.defaultTitle;
    return title != null && title.isNotEmpty ? title : ext.name;
  }

  static const String uiPrefsStorageKey = 'extensions_ui_prefs';
  static const String runtimeGrantsStorageKey = 'extensions_runtime_grants';
  static const String dynamicScriptsStorageKey =
      'extensions_dynamic_content_scripts';

  /// Per profile: "Pin new extensions to toolbar" (default on) and
  /// "Developer mode" (default off), from the Extensions page.
  final Map<String, bool> _pinNew = <String, bool>{};
  final Map<String, bool> _developerMode = <String, bool>{};

  /// Optional permissions the user granted through permissions.request:
  /// "ext/profile" → {permissions, origins}.
  final Map<String, ({List<String> permissions, List<String> origins})>
      _runtimeGrants =
      <String, ({List<String> permissions, List<String> origins})>{};

  /// Asks the user to grant [warnings] to [extension] (Chrome's
  /// permissions.request prompt); set by the browser UI. Without it,
  /// requests for new permissions are refused.
  Future<bool> Function(ExtensionRecord extension, List<String> warnings)?
      permissionPrompt;

  final StreamController<ExtensionRecord> _newInstalls =
      StreamController<ExtensionRecord>.broadcast();

  /// Extensions just installed (not updated), for the "added" bubble.
  Stream<ExtensionRecord> get newInstalls => _newInstalls.stream;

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

    final prefs = await _persistenceStore.readJson(uiPrefsStorageKey);
    void loadBools(Object? raw, Map<String, bool> into) {
      into.clear();
      if (raw is Map) {
        raw.forEach((k, v) {
          if (v is bool) into['$k'] = v;
        });
      }
    }

    loadBools(prefs?['pinNew'], _pinNew);
    loadBools(prefs?['developerMode'], _developerMode);
    _runtimeGrants.clear();
    final grants = await _persistenceStore.readJson(runtimeGrantsStorageKey);
    grants?.forEach((key, value) {
      if (value is Map) {
        _runtimeGrants[key] = (
          permissions: <String>[
            for (final p in value['permissions'] as List? ?? const <Object?>[])
              '$p',
          ],
          origins: <String>[
            for (final o in value['origins'] as List? ?? const <Object?>[]) '$o',
          ],
        );
      }
    });

    _dynamicScripts.clear();
    await _dnr.load();
    final dynamicScripts = await _persistenceStore.readJson(
      dynamicScriptsStorageKey,
    );
    dynamicScripts?.forEach((key, value) {
      if (value is List) {
        _dynamicScripts[key] = <Map<String, dynamic>>[
          for (final script in value)
            if (script is Map) Map<String, dynamic>.from(script),
        ];
      }
    });

    _initialized = true;
    _emitExtensions();

    if (_hostBackgrounds) {
      try {
        _extensionsChannel.setMethodCallHandler(_onNativeCall);
      } catch (_) {
        // No Flutter binding (host unit tests).
      }
    }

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

      final pinnedByProfile = Map<String, bool>.from(
        existing?.pinnedByProfile ?? const <String, bool>{},
      );
      if (existing == null) {
        final pinProfile =
            (profileId == null || profileId.isEmpty) ? 'default' : profileId;
        if (pinNewExtensionsFor(pinProfile)) pinnedByProfile[pinProfile] = true;
      }

      final record = manifest.toExtensionRecord(
        id: pkg.extensionId,
        installPath: unpacked.installPath,
        installedAt: DateTime.now().toUtc(),
        enabledByProfile: enabledByProfile,
        pinnedByProfile: pinnedByProfile,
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
      _installEvents[record.id] = (
        argsJson: jsonEncode(<Object?>[
          if (existing == null)
            <String, dynamic>{'reason': 'install'}
          else
            <String, dynamic>{
              'reason': 'update',
              'previousVersion': existing.version,
            },
        ]),
        delivered: <String>{},
      );

      await _persistRegistry();
      _emitExtensions();

      await _registerExtensionAssetsNative(record);
      await syncNative(profileId ?? 'default');

      if (existing == null && !_newInstalls.isClosed) _newInstalls.add(record);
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
    await _dnr.removeExtension(extensionId);
    actions.removeExtension(extensionId);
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
    await _alarms.removeExtension(extensionId);
    _installEvents.remove(extensionId);
    errorLog.clear(extensionId);
    _sessionStorage.removeWhere((k, _) => k.startsWith('$extensionId/'));
    final menuProfiles = <String>{
      for (final k in _contextMenus.keys)
        if (k.startsWith('$extensionId/')) k.substring(extensionId.length + 1),
    };
    _contextMenus.removeWhere((k, _) => k.startsWith('$extensionId/'));
    for (final profileId in menuProfiles) {
      await _syncContextMenus(profileId);
    }
    _clickGrants.removeWhere((k, _) => k.startsWith('$extensionId/'));
    if (_runtimeGrants.keys.any((k) => k.startsWith('$extensionId/'))) {
      _runtimeGrants.removeWhere((k, _) => k.startsWith('$extensionId/'));
      await _saveRuntimeGrants();
    }
    final webRequestProfiles = <String>{
      for (final k in _webRequestListeners.keys)
        if (k.startsWith('$extensionId/'))
          k.substring(extensionId.length + 1),
    };
    _webRequestListeners.removeWhere((k, _) => k.startsWith('$extensionId/'));
    for (final profileId in webRequestProfiles) {
      await _syncWebRequestObserved(profileId);
    }
    if (_dynamicScripts.keys.any((k) => k.startsWith('$extensionId/'))) {
      _dynamicScripts.removeWhere((k, _) => k.startsWith('$extensionId/'));
      await _saveDynamicScripts();
    }

    // runtime.setUninstallURL: Chrome opens it once the extension is gone.
    final uninstallUrlKey = _uninstallUrlKey(extensionId);
    final uninstallUrl =
        (await _persistenceStore.readJson(uninstallUrlKey))?['url'];
    await _persistenceStore.deleteKey(uninstallUrlKey);

    await _persistRegistry();
    _emitExtensions();

    await _invokeChannel('unregisterExtension', <String, dynamic>{
      'extensionId': extensionId,
    });

    if (uninstallUrl is String && uninstallUrl.isNotEmpty) {
      final profileId = removed.enabledByProfile.entries
              .where((e) => e.value)
              .map((e) => e.key)
              .firstOrNull ??
          'default';
      try {
        await _tabDelegate?.createTab(
          profileId,
          <String, dynamic>{'url': uninstallUrl, 'active': true},
        );
      } catch (_) {
        // The browser UI may be gone.
      }
    }
  }

  static String _uninstallUrlKey(String extensionId) =>
      'ext_uninstall_url_$extensionId';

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
    if (!enabled) actions.removeExtension(extensionId);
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
    final record = _findRecord(extensionId);
    if (record == null) {
      throw StateError('Extension "$extensionId" is not installed');
    }
    // Off: the specific sites it asked for, as Chrome's "On specific sites".
    await setSiteAccess(
      extensionId: extensionId,
      profileId: profileId,
      access: fullAccess ? SiteAccess.onAllSites : SiteAccess.onSpecificSites,
      allowedSites: fullAccess
          ? null
          : (ExtensionRecord.withoutAllSites(record.requestedHostPatterns)),
    );
  }

  @override
  Future<void> setSiteAccess({
    required String extensionId,
    required String profileId,
    required SiteAccess access,
    List<String>? allowedSites,
  }) async {
    await _updateRecord(extensionId, (record) {
      final full = Map<String, bool>.from(record.fullAccessByProfile);
      final granted =
          Map<String, List<String>>.from(record.grantedHostsByProfile);
      switch (access) {
        case SiteAccess.onAllSites:
          full[profileId] = true;
          granted.remove(profileId);
        case SiteAccess.onSpecificSites:
          final sites = allowedSites ?? record.allowedSitesFor(profileId);
          full[profileId] = false;
          granted[profileId] = <String>[
            for (final site in sites)
              if (MatchPattern.isValid(site)) site,
          ];
        case SiteAccess.onClick:
          full[profileId] = false;
          granted.remove(profileId);
      }
      return record.copyWith(
        fullAccessByProfile: full,
        grantedHostsByProfile: granted,
      );
    });
    await syncNative(profileId);
  }

  @override
  bool pinNewExtensionsFor(String profileId) => _pinNew[profileId] ?? true;

  @override
  bool developerModeFor(String profileId) =>
      _developerMode[profileId] ?? false;

  @override
  Future<void> setPinNewExtensions(String profileId, bool value) async {
    _pinNew[profileId] = value;
    await _saveUiPrefs();
  }

  @override
  Future<void> setDeveloperMode(String profileId, bool value) async {
    _developerMode[profileId] = value;
    await _saveUiPrefs();
  }

  Future<void> _saveUiPrefs() async {
    await _persistenceStore.writeJson(uiPrefsStorageKey, <String, dynamic>{
      'pinNew': _pinNew,
      'developerMode': _developerMode,
    });
    _emitExtensions();
  }

  Future<void> _saveRuntimeGrants() =>
      _persistenceStore.writeJson(runtimeGrantsStorageKey, <String, dynamic>{
        for (final e in _runtimeGrants.entries)
          e.key: <String, dynamic>{
            'permissions': e.value.permissions,
            'origins': e.value.origins,
          },
      });

  List<String> _optionalPermissionsFor(String extensionId, String profileId) =>
      _runtimeGrants['$extensionId/$profileId']?.permissions ??
      const <String>[];

  List<String> _optionalOriginsFor(String extensionId, String profileId) =>
      _runtimeGrants['$extensionId/$profileId']?.origins ?? const <String>[];

  /// The API permissions [record] has in [profileId]: required, plus
  /// optional ones granted at runtime.
  List<String> effectivePermissionsFor(ExtensionRecord record, String profileId) =>
      <String>{
        ...record.permissions,
        ..._optionalPermissionsFor(record.id, profileId),
      }.toList(growable: false);

  /// The extension's own context-menu items for its toolbar icon (contexts
  /// "action" or "all"), as Chrome adds them to the icon's menu.
  List<Map<String, dynamic>> actionMenuItemsFor(
    String extensionId,
    String profileId,
  ) =>
      contextMenuItemsFor(extensionId, profileId).where((item) {
        final contexts = item['contexts'];
        final list = contexts is List
            ? contexts.map((c) => '$c').toList()
            : contexts is String
                ? <String>[contexts]
                : const <String>['page'];
        return (list.contains('action') || list.contains('all')) &&
            item['visible'] != false &&
            item['type'] != 'separator';
      }).toList(growable: false);

  /// The user clicked the toolbar icon of an extension without a popup:
  /// Chrome fires action.onClicked with the tab.
  Future<void> clickAction({
    required String extensionId,
    required String profileId,
    String? appTabId,
  }) async {
    final ext = _findRecord(extensionId);
    if (ext == null) return;
    var tab = appTabId == null
        ? null
        : await _tabDelegate?.describeTab(profileId, appTabId);
    if (tab != null) {
      tab = Map<String, dynamic>.from(
        _redactTabsResult(ext, profileId, tab) as Map,
      );
    }
    await _invokeChannel('fireBackgroundEvent', <String, dynamic>{
      'profileId': profileId,
      'extensionId': extensionId,
      'name': 'action.onClicked',
      'argsJson': jsonEncode(<Object?>[tab ?? <String, dynamic>{}]),
    });
  }

  /// The user chose [item] in the toolbar icon's menu, on the tab with the
  /// app's ID [appTabId].
  Future<void> clickActionMenuItem({
    required String extensionId,
    required String profileId,
    required Map<String, dynamic> item,
    String? appTabId,
  }) async {
    final ext = _findRecord(extensionId);
    var tab = appTabId == null
        ? null
        : await _tabDelegate?.describeTab(profileId, appTabId);
    if (tab != null && ext != null) {
      tab = Map<String, dynamic>.from(
        _redactTabsResult(ext, profileId, tab) as Map,
      );
    }
    await _invokeChannel('fireBackgroundEvent', <String, dynamic>{
        'profileId': profileId,
        'extensionId': extensionId,
        'name': 'contextMenus.onClicked',
        'argsJson': jsonEncode(<Object?>[
          <String, dynamic>{
            'menuItemId': item['id'],
            if (item['parentId'] != null) 'parentMenuItemId': item['parentId'],
            'editable': false,
            if (tab?['url'] != null) 'pageUrl': tab!['url'],
          },
          ?tab,
        ]),
      });
  }

  /// The user chose [itemKey], one of [extensionId]'s context-menu items,
  /// in the menu over a page's text on the tab with the app's ID
  /// [appTabId]: Chrome's contextMenus.onClicked (MenuManager::ExecuteCommand).
  Future<void> clickPageMenuItem({
    required String extensionId,
    required String profileId,
    required String itemKey,
    String? appTabId,
    String? pageUrl,
    String selectionText = '',
    bool editable = false,
  }) async {
    final ext = _findRecord(extensionId);
    final items = _contextMenus['$extensionId/$profileId'];
    final item = items?[itemKey];
    if (ext == null || !ext.isEnabledFor(profileId) || item == null) return;
    if (item['enabled'] == false) return;

    final type = item['type'];
    final wasChecked = item['checked'] == true;
    if (type == 'checkbox') {
      item['checked'] = !wasChecked;
    } else if (type == 'radio') {
      // A radio item's group: the radio items next to it with its parent.
      final siblings = items!.values
          .where((i) => '${i['parentId']}' == '${item['parentId']}')
          .toList();
      final at = siblings.indexOf(item);
      for (var i = at - 1; i >= 0 && siblings[i]['type'] == 'radio'; i--) {
        siblings[i]['checked'] = false;
      }
      for (
        var i = at + 1;
        i < siblings.length && siblings[i]['type'] == 'radio';
        i++
      ) {
        siblings[i]['checked'] = false;
      }
      item['checked'] = true;
    }
    if (type == 'checkbox' || type == 'radio') {
      await _syncContextMenus(profileId);
    }

    var tab = appTabId == null
        ? null
        : await _tabDelegate?.describeTab(profileId, appTabId);
    if (tab != null) {
      tab = Map<String, dynamic>.from(
        _redactTabsResult(ext, profileId, tab) as Map,
      );
    }
    await _invokeChannel('fireBackgroundEvent', <String, dynamic>{
      'profileId': profileId,
      'extensionId': extensionId,
      'name': 'contextMenus.onClicked',
      'argsJson': jsonEncode(<Object?>[
        <String, dynamic>{
          'menuItemId': item['id'],
          if (item['parentId'] != null) 'parentMenuItemId': item['parentId'],
          if (pageUrl != null && pageUrl.isNotEmpty) 'pageUrl': pageUrl,
          if (selectionText.isNotEmpty) 'selectionText': selectionText,
          'editable': editable,
          if (tab != null) 'frameId': 0,
          if (type == 'checkbox' || type == 'radio') ...<String, dynamic>{
            'wasChecked': wasChecked,
            'checked': item['checked'],
          },
        },
        ?tab,
      ]),
    });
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
    String? callerTabId,
    int callerFrameId = 0,
  }) =>
      _dispatchApiCall(
        extensionId: extensionId,
        profileId: profileId,
        namespace: namespace,
        method: method,
        args: args,
        callerUrl: callerUrl,
        callerTabId: callerTabId,
        callerFrameId: callerFrameId,
        fromBackground: false,
      );

  /// A call from an extension's background worker (ExtensionBackgroundHost).
  Future<dynamic> _onNativeCall(MethodCall call) async {
    if (call.method == 'onExtensionError') {
      final a = Map<String, dynamic>.from(call.arguments as Map);
      final id = a['extensionId'] as String? ?? '';
      if (_findRecord(id) == null) return null;
      errorLog.add(
        id,
        ExtensionError(
          message: a['message'] as String? ?? '',
          context: a['context'] as String? ?? '',
          source: a['source'] as String? ?? '',
          line: (a['line'] as num?)?.toInt() ?? 0,
          time: DateTime.now(),
        ),
      );
      return null;
    }
    if (call.method == 'onDnrActionCounts') {
      final a = Map<String, dynamic>.from(call.arguments as Map);
      _deliverDnrActionCounts(a['updates'] as List? ?? const <dynamic>[]);
      return null;
    }
    if (call.method == 'onWebRequestEvents') {
      final a = Map<String, dynamic>.from(call.arguments as Map);
      await _deliverWebRequestEvents(
        a['profileId'] as String? ?? 'default',
        a['events'] as List? ?? const <dynamic>[],
      );
      return null;
    }
    if (call.method != 'onBackgroundApiCall') {
      throw MissingPluginException();
    }
    final a = Map<String, dynamic>.from(call.arguments as Map);
    var args = <String, dynamic>{};
    try {
      final decoded = jsonDecode(a['argsJson'] as String? ?? '{}');
      if (decoded is Map) args = Map<String, dynamic>.from(decoded);
    } on FormatException {
      // Keep the empty arguments.
    }
    try {
      return await _dispatchApiCall(
        extensionId: a['extensionId'] as String? ?? '',
        profileId: a['profileId'] as String? ?? 'default',
        namespace: a['namespace'] as String? ?? '',
        method: a['method'] as String? ?? '',
        args: args,
        callerUrl: a['pageUrl'] as String?,
        callerTabId: null,
        fromBackground: true,
      );
    } catch (e) {
      throw PlatformException(code: 'extension_api', message: e.toString());
    }
  }

  /// Calls from a background worker, for tests.
  @visibleForTesting
  Future<dynamic> handleBackgroundApiCall({
    required String extensionId,
    required String profileId,
    required String namespace,
    required String method,
    Map<String, dynamic> args = const <String, dynamic>{},
  }) =>
      _dispatchApiCall(
        extensionId: extensionId,
        profileId: profileId,
        namespace: namespace,
        method: method,
        args: args,
        callerUrl: 'chrome-extension://$extensionId/'
            '_generated_background_page.html',
        callerTabId: null,
        fromBackground: true,
      );

  Future<dynamic> _dispatchApiCall({
    required String extensionId,
    required String profileId,
    required String namespace,
    required String method,
    required Map<String, dynamic> args,
    required String? callerUrl,
    required String? callerTabId,
    int callerFrameId = 0,
    required bool fromBackground,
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

    if (!_namespaceAvailable(record, profileId, namespace)) {
      throw ExtensionApiException(
        'chrome.$namespace is not available: check the extension\'s '
        'permissions',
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
        return _handleRuntimeCall(
          record,
          profileId,
          method,
          args,
          callerUrl: callerUrl,
          callerTabId: callerTabId,
          callerFrameId: callerFrameId,
          fromBackground: fromBackground,
        );
      case 'tabs':
        final result = await _handleTabsCall(record, profileId, method, args);
        if (method == 'sendMessage') return result;
        return _redactTabsResult(record, profileId, result);
      case 'alarms':
        return _handleAlarmsCall(record, profileId, method, _positional(args));
      case 'management':
        return _handleManagementCall(record, method, _positional(args));
      case 'permissions':
        return _handlePermissionsCall(
          record,
          profileId,
          method,
          _positional(args),
          fromBackground: fromBackground,
        );
      case 'action':
        return _handleActionCall(record, profileId, method, _positional(args));
      case 'windows':
        return _handleWindowsCall(record, profileId, method, _positional(args));
      case 'extension':
        if (method == 'isAllowedIncognitoAccess' ||
            method == 'isAllowedFileSchemeAccess') {
          return false;
        }
        throw _notSupportedYet(namespace, method);
      case 'scripting':
        return _handleScriptingCall(
          record,
          profileId,
          method,
          _positional(args),
        );
      case 'declarativeNetRequest':
        final manifest = _manifestsByExt[record.id];
        if (manifest == null) throw _notSupportedYet(namespace, method);
        try {
          final outcome = await _dnr.handle(
            record: record,
            manifest: manifest,
            profileId: profileId,
            method: method,
            args: _positional(args),
            enabledExtensions: _dnrExtensions(profileId),
          );
          if (outcome.changed) {
            await _dnr.syncProfile(profileId, _dnrExtensions(profileId));
          }
          if (method == 'setExtensionActionOptions') {
            _applyActionCountOptions(record, profileId, _positional(args));
          }
          return outcome.result;
        } on DnrApiException catch (e) {
          throw ExtensionApiException(e.message);
        }
      case 'webRequest':
        return _handleWebRequestCall(
          record,
          profileId,
          method,
          _positional(args),
          fromBackground: fromBackground,
        );
      case 'contextMenus':
        return _handleContextMenusCall(
          record,
          profileId,
          method,
          _positional(args),
        );
      default:
        if (_namespacePermissions.containsKey(namespace) ||
            _namespaceManifestKeys.containsKey(namespace)) {
          throw _notSupportedYet(namespace, method);
        }
        throw UnsupportedError('Unsupported chrome.$namespace API namespace');
    }
  }

  /// `chrome.scripting.executeScript`, as Chrome: in the tab's top frame
  /// only (WebView can't run script in a subframe), as the extension's
  /// content script (`ISOLATED`) or in the page's own world (`MAIN`).
  Future<List<Map<String, dynamic>>> _executeScript(
    ExtensionRecord record,
    String profileId,
    List<dynamic> positional,
  ) async {
    final injection = _scriptingInjection(positional, 'executeScript');
    var func = injection['func'];
    if (injection['function'] != null) {
      if (func != null) {
        throw const ExtensionApiException(
          "Both 'func' and 'function' were specified. "
          "Only 'func' should be used.",
        );
      }
      func = injection['function'];
    }
    final files = injection['files'];
    if ((files == null) == (func == null)) {
      throw const ExtensionApiException(
        "Exactly one of 'func' and 'files' must be specified",
      );
    }
    if (files != null && injection['args'] != null) {
      throw const ExtensionApiException(
        "'args' may not be used with file injections.",
      );
    }
    final world = injection['world'] as String? ?? 'ISOLATED';
    if (world != 'ISOLATED' && world != 'MAIN') {
      throw ArgumentError('Unknown execution world: $world');
    }
    final (controller, documentId) = await _scriptingTarget(
      record,
      profileId,
      injection['target'] as Map<String, dynamic>,
    );

    final String? resultJson;
    try {
      resultJson = await controller.executeExtensionScript(
        extensionId: record.id,
        files: _fileList(files),
        func: func?.toString(),
        argsJson: jsonEncode(injection['args'] ?? const <dynamic>[]),
        world: world,
      );
    } on PlatformException catch (e) {
      throw ExtensionApiException(e.message ?? 'Script injection failed.');
    }
    final frame = <String, dynamic>{'documentId': documentId, 'frameId': 0};
    if (resultJson != null) {
      // A script that threw has no result; one whose value is undefined, null.
      frame['result'] = jsonDecode(resultJson);
    }
    return <Map<String, dynamic>>[frame];
  }

  /// `chrome.scripting.insertCSS` and `removeCSS` ([remove]), as Chrome:
  /// `css` or the extension's `files`, in the tab's top frame.
  Future<void> _insertCss(
    ExtensionRecord record,
    String profileId,
    List<dynamic> positional, {
    required bool remove,
  }) async {
    final injection = _scriptingInjection(
      positional,
      remove ? 'removeCSS' : 'insertCSS',
    );
    final files = injection['files'];
    final css = injection['css'];
    if ((files == null) == (css == null)) {
      throw const ExtensionApiException(
        "Exactly one of 'css' and 'files' must be specified.",
      );
    }
    final origin = injection['origin'] as String? ?? 'AUTHOR';
    if (origin != 'AUTHOR' && origin != 'USER') {
      throw ArgumentError('Unknown style origin: $origin');
    }
    final (controller, _) = await _scriptingTarget(
      record,
      profileId,
      injection['target'] as Map<String, dynamic>,
    );
    try {
      await controller.injectExtensionCss(
        extensionId: record.id,
        files: _fileList(files),
        css: css?.toString(),
        origin: origin,
        remove: remove,
      );
    } on PlatformException catch (e) {
      throw ExtensionApiException(e.message ?? 'CSS injection failed.');
    }
  }

  Future<dynamic> _handleScriptingCall(
    ExtensionRecord record,
    String profileId,
    String method,
    List<dynamic> positional,
  ) async {
    switch (method) {
      case 'executeScript':
        return _executeScript(record, profileId, positional);
      case 'insertCSS':
        return _insertCss(record, profileId, positional, remove: false);
      case 'removeCSS':
        return _insertCss(record, profileId, positional, remove: true);
      case 'registerContentScripts':
      case 'updateContentScripts':
        await _registerContentScripts(
          record,
          profileId,
          positional.isNotEmpty && positional[0] is List
              ? positional[0] as List
              : const <dynamic>[],
          update: method == 'updateContentScripts',
        );
        return null;
      case 'getRegisteredContentScripts':
        final ids = _scriptIdFilter(positional);
        return <Map<String, dynamic>>[
          for (final script
              in _dynamicScripts['${record.id}/$profileId'] ??
                  const <Map<String, dynamic>>[])
            if (ids == null || ids.contains(script['id']))
              Map<String, dynamic>.from(script),
        ];
      case 'unregisterContentScripts':
        final ids = _scriptIdFilter(positional);
        final key = '${record.id}/$profileId';
        final scripts = _dynamicScripts[key] ?? <Map<String, dynamic>>[];
        if (ids != null) {
          for (final id in ids) {
            if (!scripts.any((s) => s['id'] == id)) {
              throw ExtensionApiException("Nonexistent script ID '$id'");
            }
          }
        }
        scripts.removeWhere((s) => ids == null || ids.contains(s['id']));
        if (scripts.isEmpty) {
          _dynamicScripts.remove(key);
        } else {
          _dynamicScripts[key] = scripts;
        }
        await _saveDynamicScripts();
        await syncNative(profileId);
        return null;
      default:
        throw _notSupportedYet('scripting', method);
    }
  }

  /// The `ids` of a ContentScriptFilter, or null for every script.
  static List<String>? _scriptIdFilter(List<dynamic> positional) {
    final filter = positional.isNotEmpty && positional[0] is Map
        ? positional[0] as Map
        : null;
    final ids = filter?['ids'];
    return ids is List ? ids.map((e) => '$e').toList() : null;
  }

  /// `chrome.scripting.registerContentScripts` (or, with [update],
  /// `updateContentScripts`), with Chrome's checks: all or nothing.
  Future<void> _registerContentScripts(
    ExtensionRecord record,
    String profileId,
    List<dynamic> scripts, {
    required bool update,
  }) async {
    final key = '${record.id}/$profileId';
    final existing = <Map<String, dynamic>>[
      ...?_dynamicScripts[key],
    ];
    final seen = <String>{};
    final changed = <Map<String, dynamic>>[];
    for (final raw in scripts) {
      if (raw is! Map) {
        throw ArgumentError('A RegisteredContentScript must be an object');
      }
      final given = Map<String, dynamic>.from(raw);
      final id = given['id'] is String ? given['id'] as String : '';
      if (id.isEmpty) {
        throw const ExtensionApiException("Script's ID must not be empty");
      }
      if (id.startsWith('_')) {
        throw ExtensionApiException("Script's ID '$id' must not start with '_'");
      }
      final previous = existing.where((s) => s['id'] == id).firstOrNull;
      if (update ? previous == null : previous != null || seen.contains(id)) {
        throw ExtensionApiException(
          update ? "Nonexistent script ID '$id'" : "Duplicate script ID '$id'",
        );
      }
      if (!update && given['matches'] == null) {
        throw ExtensionApiException(
          "Script with ID '$id' must specify 'matches'.",
        );
      }
      seen.add(id);
      final merged = <String, dynamic>{...?previous};
      given.forEach((k, v) {
        if (v != null) merged[k] = v;
      });
      changed.add(await _normalizedDynamicScript(record, merged));
    }

    for (final script in changed) {
      final i = existing.indexWhere((s) => s['id'] == script['id']);
      if (i >= 0) {
        existing[i] = script;
      } else {
        existing.add(script);
      }
    }
    _dynamicScripts[key] = existing;
    await _saveDynamicScripts();
    await syncNative(profileId);
  }

  /// A RegisteredContentScript as Chrome reports it back, after checking
  /// its match patterns and that its files exist.
  Future<Map<String, dynamic>> _normalizedDynamicScript(
    ExtensionRecord record,
    Map<String, dynamic> script,
  ) async {
    final id = script['id'] as String;
    List<String> strings(Object? v) =>
        v is List ? v.map((e) => '$e').toList() : <String>[];
    final matches = strings(script['matches']);
    final excludeMatches = strings(script['excludeMatches']);
    if (matches.isEmpty) {
      throw ExtensionApiException(
        "Script with ID '$id' must specify at least one match.",
      );
    }
    void checkPatterns(List<String> patterns, String field) {
      for (var i = 0; i < patterns.length; i++) {
        try {
          MatchPattern.parse(patterns[i]);
        } on Mv3ManifestException catch (e) {
          throw ExtensionApiException(
            "Script with ID '$id' has invalid value for $field[$i]: "
            '${e.message}',
          );
        }
      }
    }

    checkPatterns(matches, 'matches');
    checkPatterns(excludeMatches, 'exclude_matches');
    final js = strings(script['js']);
    final css = strings(script['css']);
    if (js.isEmpty && css.isEmpty) {
      throw ExtensionApiException(
        "Script with ID '$id' must specify at least one js or css file.",
      );
    }
    for (final file in <String>[...js, ...css]) {
      final rel = file.replaceAll('\\', '/').replaceFirst(RegExp('^/+'), '');
      final path = p.normalize(p.join(record.installPath, rel));
      if (rel.isEmpty ||
          !p.isWithin(record.installPath, path) ||
          !await File(path).exists()) {
        throw ExtensionApiException("Could not load file: '$file'.");
      }
    }
    final runAt = script['runAt'] as String? ?? 'document_idle';
    if (runAt != 'document_start' &&
        runAt != 'document_end' &&
        runAt != 'document_idle') {
      throw ArgumentError('Unknown runAt: $runAt');
    }
    final world = script['world'] as String? ?? 'ISOLATED';
    if (world != 'ISOLATED' && world != 'MAIN') {
      throw ArgumentError('Unknown execution world: $world');
    }
    return <String, dynamic>{
      'id': id,
      'matches': matches,
      if (excludeMatches.isNotEmpty) 'excludeMatches': excludeMatches,
      if (js.isNotEmpty) 'js': js,
      if (css.isNotEmpty) 'css': css,
      'allFrames': script['allFrames'] == true,
      'matchOriginAsFallback': script['matchOriginAsFallback'] == true,
      'runAt': runAt,
      'world': world,
      'persistAcrossSessions': script['persistAcrossSessions'] != false,
    };
  }

  /// Saves the dynamic content scripts that persist across sessions.
  Future<void> _saveDynamicScripts() =>
      _persistenceStore.writeJson(dynamicScriptsStorageKey, <String, dynamic>{
        for (final e in _dynamicScripts.entries)
          if (e.value.any((s) => s['persistAcrossSessions'] != false))
            e.key: <Map<String, dynamic>>[
              for (final s in e.value)
                if (s['persistAcrossSessions'] != false) s,
            ],
      });

  /// Dynamic content scripts (`chrome.scripting.registerContentScripts`)
  /// by `extensionId/profileId`, in registration order.
  final Map<String, List<Map<String, dynamic>>> _dynamicScripts =
      <String, List<Map<String, dynamic>>>{};

  /// Whether [record] may read and change [uri] now: a host permission or
  /// runtime grant (or activeTab's) that covers it, on a site it's allowed.
  bool _hasHostPermission(ExtensionRecord record, String profileId, Uri uri) =>
      _siteAllowed(record, profileId, uri) &&
      (_matchesAny(record.hostPermissions, uri) ||
          _matchesAny(_optionalOriginsFor(record.id, profileId), uri) ||
          _tabGrantAllows(record.id, profileId, uri));

  /// `chrome.webRequest`: its listeners, kept with their filters; only the
  /// background page's (it alone gets the events).
  Future<dynamic> _handleWebRequestCall(
    ExtensionRecord record,
    String profileId,
    String method,
    List<dynamic> positional, {
    required bool fromBackground,
  }) async {
    switch (method) {
      case 'handlerBehaviorChanged':
        return null;
      case 'addListener':
      case 'removeListener':
        break;
      default:
        throw _notSupportedYet('webRequest', method);
    }
    if (!fromBackground || positional.length < 2) return null;
    final doc = '${positional[0]}';
    final id = (positional[1] as num?)?.toInt();
    if (id == null) return null;
    final key = '${record.id}/$profileId';
    var listeners = _webRequestListeners[key];
    if (listeners == null || listeners.doc != doc) {
      // A new background page: its predecessor's listeners are gone.
      listeners = (doc: doc, byId: <int, _WebRequestListener>{});
      _webRequestListeners[key] = listeners;
    }
    if (method == 'removeListener') {
      listeners.byId.remove(id);
    } else {
      final event = positional.length > 2 ? '${positional[2]}' : '';
      final filter = positional.length > 3 && positional[3] is Map
          ? Map<String, dynamic>.from(positional[3] as Map)
          : const <String, dynamic>{};
      if (record.hostPermissions.isEmpty &&
          _optionalOriginsFor(record.id, profileId).isEmpty) {
        throw const ExtensionApiException(
          'You need to request host permissions in the manifest file in '
          'order to be notified about requests from the webRequest API.',
        );
      }
      final urls = <MatchPattern>[];
      for (final raw in filter['urls'] as List? ?? const <dynamic>[]) {
        try {
          urls.add(MatchPattern.parse('$raw'));
        } on Mv3ManifestException {
          throw ExtensionApiException("'$raw' is not a valid URL pattern.");
        }
      }
      final types = filter['types'];
      listeners.byId[id] = _WebRequestListener(
        event: event,
        urls: urls,
        types: types is List ? types.map((t) => '$t').toSet() : null,
        tabId: (filter['tabId'] as num?)?.toInt(),
        windowId: (filter['windowId'] as num?)?.toInt(),
        extraInfoSpec: <String>{
          for (final s in positional.length > 4 && positional[4] is List
              ? positional[4] as List
              : const <dynamic>[])
            '$s',
        },
      );
    }
    await _syncWebRequestObserved(profileId);
    return null;
  }

  /// Tells native which webRequest events anything in [profileId] listens
  /// to, so it records only those.
  Future<void> _syncWebRequestObserved(String profileId) async {
    final events = <String>{
      for (final e in _webRequestListeners.entries)
        if (e.key.endsWith('/$profileId') &&
            (_findRecord(e.key.substring(0, e.key.length - profileId.length - 1))
                    ?.isEnabledFor(profileId) ??
                false))
          for (final l in e.value.byId.values) l.event,
    }.toList()
      ..sort();
    final previous = _webRequestObserved[profileId] ?? const <String>[];
    if (listEquals(previous, events)) return;
    _webRequestObserved[profileId] = events;
    await _invokeChannel('setWebRequestObserved', <String, dynamic>{
      'profileId': profileId,
      'events': events,
    });
  }

  /// Native's batch of webRequest [events] in [profileId], to each enabled
  /// extension's background as the `[listenerId, details]` pairs of its
  /// listeners that match: their filter, and its host access to the URL.
  Future<void> _deliverWebRequestEvents(
    String profileId,
    List<dynamic> events,
  ) async {
    final tabs = <String, Map<String, dynamic>?>{};
    final batches = <String, List<List<Object?>>>{};
    for (final raw in events) {
      if (raw is! Map) continue;
      final name = '${raw['name']}';
      final appTabId = '${raw['appTabId']}';
      final details = Map<String, dynamic>.from(raw['details'] as Map? ?? {});
      final uri = Uri.tryParse('${details['url']}');
      if (uri == null) continue;
      if (!tabs.containsKey(appTabId)) {
        tabs[appTabId] = await _tabDelegate?.describeTab(profileId, appTabId);
      }
      final tab = tabs[appTabId];
      final tabId = (tab?['id'] as num?)?.toInt() ?? -1;
      final windowId = (tab?['windowId'] as num?)?.toInt() ?? -1;
      details['tabId'] = tabId;
      for (final entry in _webRequestListeners.entries) {
        if (!entry.key.endsWith('/$profileId')) continue;
        final extId = entry.key.substring(
          0,
          entry.key.length - profileId.length - 1,
        );
        final record = _findRecord(extId);
        if (record == null ||
            !record.isEnabledFor(profileId) ||
            !_hasHostPermission(record, profileId, uri)) {
          continue;
        }
        for (final l in entry.value.byId.entries) {
          final listener = l.value;
          if (listener.event != name ||
              !listener.urls.any((p) => p.matchesUri(uri)) ||
              (listener.types != null &&
                  !listener.types!.contains(details['type'])) ||
              (listener.tabId != null && listener.tabId != tabId) ||
              (listener.windowId != null && listener.windowId != windowId)) {
            continue;
          }
          final copy = Map<String, dynamic>.from(details);
          if (!listener.extraInfoSpec.contains('requestHeaders')) {
            copy.remove('requestHeaders');
          }
          if (!listener.extraInfoSpec.contains('responseHeaders')) {
            copy.remove('responseHeaders');
          }
          (batches[extId] ??= <List<Object?>>[]).add(<Object?>[l.key, copy]);
        }
      }
    }
    for (final batch in batches.entries) {
      await _invokeChannel('fireBackgroundEvent', <String, dynamic>{
        'profileId': profileId,
        'extensionId': batch.key,
        'name': 'webRequest.__batch',
        'argsJson': jsonEncode(<Object?>[batch.value]),
      });
    }
  }

  /// webRequest listeners by `extensionId/profileId`: the background page
  /// that registered them ([doc]) and each listener by its id there.
  final Map<String, ({String doc, Map<int, _WebRequestListener> byId})>
  _webRequestListeners =
      <String, ({String doc, Map<int, _WebRequestListener> byId})>{};

  /// The webRequest events native was last told to record, by profile.
  final Map<String, List<String>> _webRequestObserved =
      <String, List<String>>{};

  /// The injection argument of a `chrome.scripting` call to [api], with
  /// its target as a map.
  static Map<String, dynamic> _scriptingInjection(
    List<dynamic> positional,
    String api,
  ) {
    final injection = positional.isNotEmpty && positional[0] is Map
        ? Map<String, dynamic>.from(positional[0] as Map)
        : null;
    final target = injection?['target'];
    if (injection == null || target is! Map || target['tabId'] is! num) {
      throw ArgumentError('chrome.scripting.$api requires a target');
    }
    injection['target'] = Map<String, dynamic>.from(target);
    return injection;
  }

  static List<String> _fileList(Object? files) => files is List
      ? files.map((f) => f.toString()).toList(growable: false)
      : const <String>[];

  /// The tab a `chrome.scripting` call targets, checked as Chrome does: its
  /// top frame only (WebView can't reach subframes), which [record] needs
  /// host access to. Answers the tab's web view and its page's documentId.
  Future<(WebViewControllerPort, String)> _scriptingTarget(
    ExtensionRecord record,
    String profileId,
    Map<String, dynamic> target,
  ) async {
    final tabId = (target['tabId'] as num).toInt();
    final frameIds = target['frameIds'];
    final documentIds = target['documentIds'];
    if (target['allFrames'] == true &&
        (frameIds != null || documentIds != null)) {
      throw const ExtensionApiException(
        "Cannot specify 'allFrames' if either 'frameIds' or 'documentIds' is "
        'specified.',
      );
    }
    if (frameIds != null && documentIds != null) {
      throw const ExtensionApiException(
        "Cannot specify both 'frameIds' and 'documentIds'.",
      );
    }
    final tabs =
        await _tabDelegate?.queryTabs(profileId, const <String, dynamic>{}) ??
        const <Map<String, dynamic>>[];
    final tab = tabs.where((t) => t['id'] == tabId).firstOrNull;
    final controller = _tabDelegate?.controllerForTab(profileId, tabId);
    if (tab == null || controller == null) {
      throw ExtensionApiException('No tab with id: $tabId');
    }
    final url = tab['url'] as String? ?? '';
    final documentId = _documentIdFor(profileId, tabId, url);
    if (frameIds is List) {
      for (final id in frameIds) {
        if (id != 0) {
          throw ExtensionApiException(
            'No frame with id $id in tab with id $tabId',
          );
        }
      }
    }
    if (documentIds is List) {
      for (final id in documentIds) {
        if (id != documentId) {
          throw ExtensionApiException(
            'No document with id $id in tab with id $tabId',
          );
        }
      }
    }
    final uri = Uri.tryParse(url);
    final accessible =
        uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        _hasHostPermission(record, profileId, uri);
    if (!accessible) {
      // Chrome names the page only to an extension that may see tab URLs.
      throw ExtensionApiException(
        record.permissions.contains('tabs')
            ? 'Cannot access contents of url "$url". '
                  'Extension manifest must request permission to access this '
                  'host.'
            : 'Cannot access contents of the page. '
                  'Extension manifest must request permission to access the '
                  'respective host.',
      );
    }
    return (controller, documentId);
  }

  /// A `documentId` for a tab's page, kept while it shows the same URL.
  String _documentIdFor(String profileId, int tabId, String url) {
    final key = '$profileId\u0000$tabId\u0000$url';
    if (_documentIds.length > 512) _documentIds.clear();
    return _documentIds.putIfAbsent(key, () {
      final random = Random.secure();
      return List<String>.generate(
        16,
        (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
      ).join().toUpperCase();
    });
  }

  final Map<String, String> _documentIds = <String, String>{};

  static ExtensionApiException _notSupportedYet(String ns, String method) =>
      ExtensionApiException(
        'chrome.$ns.$method is not supported yet in Rogue Browser.',
      );

  /// Arguments of the calls the extension-page shim passes through as-is.
  static List<dynamic> _positional(Map<String, dynamic> args) {
    final list = args['args'];
    return list is List ? list : const <dynamic>[];
  }

  /// Namespaces Chrome exposes only with one of these permissions.
  static const Map<String, List<String>> _namespacePermissions =
      <String, List<String>>{
    'alarms': <String>['alarms'],
    'contextMenus': <String>['contextMenus'],
    'cookies': <String>['cookies'],
    'declarativeNetRequest': <String>[
      'declarativeNetRequest',
      'declarativeNetRequestWithHostAccess',
    ],
    'identity': <String>['identity'],
    'idle': <String>['idle'],
    'notifications': <String>['notifications'],
    'offscreen': <String>['offscreen'],
    'scripting': <String>['scripting'],
    'sidePanel': <String>['sidePanel'],
    'webNavigation': <String>['webNavigation'],
    'webRequest': <String>['webRequest'],
  };

  /// Namespaces Chrome exposes only with this manifest key.
  static const Map<String, String> _namespaceManifestKeys = <String, String>{
    'action': 'action',
    'commands': 'commands',
  };

  bool _namespaceAvailable(
    ExtensionRecord record,
    String profileId,
    String namespace,
  ) {
    final perms = _namespacePermissions[namespace];
    final have = effectivePermissionsFor(record, profileId);
    if (perms != null && !perms.any(have.contains)) {
      return false;
    }
    final key = _namespaceManifestKeys[namespace];
    if (key != null) {
      final raw = _manifestJsonOf(record);
      if (raw[key] == null) return false;
    }
    return true;
  }

  Map<String, dynamic> _manifestJsonOf(ExtensionRecord record) {
    final manifest = _manifestsByExt[record.id];
    if (manifest != null) return manifest.rawJson;
    final rawText = _rawManifestJsonByExt[record.id];
    if (rawText != null) {
      try {
        final decoded = jsonDecode(rawText);
        if (decoded is Map) return Map<String, dynamic>.from(decoded);
      } on FormatException {
        // Fall through.
      }
    }
    return const <String, dynamic>{};
  }

  Future<dynamic> _handleAlarmsCall(
    ExtensionRecord record,
    String profileId,
    String method,
    List<dynamic> args,
  ) async {
    final name = args.isNotEmpty && args[0] is String ? args[0] as String : '';
    switch (method) {
      case 'create':
        await _alarms.create(profileId, record.id, args);
        return null;
      case 'get':
        return _alarms.get(profileId, record.id, name);
      case 'getAll':
        return _alarms.getAll(profileId, record.id);
      case 'clear':
        return _alarms.clear(profileId, record.id, name);
      case 'clearAll':
        return _alarms.clearAll(profileId, record.id);
      default:
        throw _notSupportedYet('alarms', method);
    }
  }

  Future<dynamic> _handleManagementCall(
    ExtensionRecord record,
    String method,
    List<dynamic> args,
  ) async {
    switch (method) {
      case 'getSelf':
        return _extensionInfo(record);
      case 'uninstallSelf':
        // Without a confirmation UI, as Chrome does when
        // showConfirmDialog is false.
        unawaited(Future<void>(() => uninstall(record.id)));
        return null;
      default:
        throw _notSupportedYet('management', method);
    }
  }

  /// `management.ExtensionInfo` for [record].
  Map<String, dynamic> _extensionInfo(ExtensionRecord record) {
    final raw = _manifestJsonOf(record);
    final options = raw['options_ui'] is Map
        ? (raw['options_ui'] as Map)['page']
        : raw['options_page'];
    final icons = <Map<String, dynamic>>[];
    final rawIcons = raw['icons'];
    if (rawIcons is Map) {
      for (final e in rawIcons.entries) {
        final size = int.tryParse('${e.key}');
        final url = e.value is String
            ? resolveExtensionAssetUrl(record.id, e.value as String)
            : null;
        if (size != null && url != null) {
          icons.add(<String, dynamic>{'size': size, 'url': url});
        }
      }
      icons.sort((a, b) => (a['size'] as int).compareTo(b['size'] as int));
    }
    return <String, dynamic>{
      'id': record.id,
      'name': record.name,
      'shortName': raw['short_name'] is String ? raw['short_name'] : record.name,
      'description': record.description,
      'version': record.version,
      if (raw['version_name'] is String) 'versionName': raw['version_name'],
      'mayDisable': true,
      'enabled': true,
      'isApp': false,
      'type': 'extension',
      'offlineEnabled': raw['offline_enabled'] == true,
      'optionsUrl': options is String
          ? (resolveExtensionAssetUrl(record.id, options) ?? '')
          : '',
      if (raw['homepage_url'] is String) 'homepageUrl': raw['homepage_url'],
      'hostPermissions': record.hostPermissions,
      'permissions': record.permissions,
      'installType': 'normal',
      'icons': icons,
    };
  }

  Future<dynamic> _handlePermissionsCall(
    ExtensionRecord record,
    String profileId,
    String method,
    List<dynamic> args, {
    required bool fromBackground,
  }) async {
    final query = args.isNotEmpty && args[0] is Map
        ? Map<String, dynamic>.from(args[0] as Map)
        : const <String, dynamic>{};
    final perms = <String>[
      for (final p in query['permissions'] as List? ?? const <Object?>[]) '$p',
    ];
    final origins = <String>[
      for (final o in query['origins'] as List? ?? const <Object?>[]) '$o',
    ];
    final wanted = <MatchPattern>[];
    for (final origin in origins) {
      try {
        wanted.add(MatchPattern.parse(origin));
      } on Mv3ManifestException {
        throw ExtensionApiException('Invalid value for origin pattern $origin');
      }
    }
    final grantedPerms = _optionalPermissionsFor(record.id, profileId);
    final grantedOrigins = _optionalOriginsFor(record.id, profileId);
    bool coveredBy(Iterable<String> patterns, MatchPattern p) => patterns.any(
          (g) => MatchPattern.isValid(g) && MatchPattern.parse(g).contains(p),
        );
    bool hasOrigin(MatchPattern p) =>
        coveredBy(record.hostPermissions, p) || coveredBy(grantedOrigins, p);
    bool hasPermission(String p) =>
        record.permissions.contains(p) || grantedPerms.contains(p);
    bool containsAll() => perms.every(hasPermission) && wanted.every(hasOrigin);

    final raw = _manifestJsonOf(record);
    final optionalPerms = <String>[
      for (final p in raw['optional_permissions'] as List? ?? const <Object?>[])
        '$p',
    ];
    final optionalHosts = <String>[
      for (final p
          in raw['optional_host_permissions'] as List? ?? const <Object?>[])
        '$p',
    ];

    switch (method) {
      case 'getAll':
        return <String, dynamic>{
          'permissions': <String>{...record.permissions, ...grantedPerms}
              .toList(),
          'origins': <String>{...record.hostPermissions, ...grantedOrigins}
              .toList(),
        };
      case 'contains':
        return containsAll();
      case 'request':
        if (containsAll()) return true;
        if (fromBackground) {
          throw const ExtensionApiException(
            'This function must be called during a user gesture',
          );
        }
        final newPerms = perms.where((p) => !hasPermission(p)).toList();
        final newOrigins = <String>[
          for (var i = 0; i < origins.length; i++)
            if (!hasOrigin(wanted[i])) origins[i],
        ];
        final allDeclared = newPerms.every(optionalPerms.contains) &&
            newOrigins.every(
              (o) => coveredBy(optionalHosts, MatchPattern.parse(o)),
            );
        if (!allDeclared) {
          throw const ExtensionApiException(
            'Only permissions specified in the manifest may be requested.',
          );
        }
        final prompt = permissionPrompt;
        if (prompt == null) return false;
        final warnings = CwsStoreApi.warningsFor(
          permissions: newPerms,
          hostPatterns: newOrigins,
        );
        if (!await prompt(record, warnings)) return false;
        _runtimeGrants['${record.id}/$profileId'] = (
          permissions: <String>{...grantedPerms, ...newPerms}.toList(),
          origins: <String>{...grantedOrigins, ...newOrigins}.toList(),
        );
        await _saveRuntimeGrants();
        await _firePermissionsEvent(
          record.id,
          profileId,
          'permissions.onAdded',
          newPerms,
          newOrigins,
        );
        await syncNative(profileId);
        return true;
      case 'remove':
        if (perms.any(record.permissions.contains) ||
            origins.any(record.hostPermissions.contains)) {
          throw const ExtensionApiException(
            'You cannot remove required permissions.',
          );
        }
        final removedPerms = perms.where(grantedPerms.contains).toList();
        final removedOrigins = origins.where(grantedOrigins.contains).toList();
        if (removedPerms.isNotEmpty || removedOrigins.isNotEmpty) {
          _runtimeGrants['${record.id}/$profileId'] = (
            permissions:
                grantedPerms.where((p) => !removedPerms.contains(p)).toList(),
            origins:
                grantedOrigins.where((o) => !removedOrigins.contains(o)).toList(),
          );
          await _saveRuntimeGrants();
          await _firePermissionsEvent(
            record.id,
            profileId,
            'permissions.onRemoved',
            removedPerms,
            removedOrigins,
          );
          await syncNative(profileId);
        }
        return true;
      default:
        throw _notSupportedYet('permissions', method);
    }
  }

  Future<void> _firePermissionsEvent(
    String extensionId,
    String profileId,
    String name,
    List<String> permissions,
    List<String> origins,
  ) =>
      _invokeChannel('fireBackgroundEvent', <String, dynamic>{
        'profileId': profileId,
        'extensionId': extensionId,
        'name': name,
        'argsJson': jsonEncode(<Object?>[
          <String, dynamic>{'permissions': permissions, 'origins': origins},
        ]),
      });

  /// The one window the app has, as a `windows.Window`.
  Future<Map<String, dynamic>> _windowObject(
    ExtensionRecord record,
    String profileId, {
    bool populate = false,
  }) async {
    final window = <String, dynamic>{
      'id': 1,
      'focused': true,
      'top': 0,
      'left': 0,
      'width': 1280,
      'height': 800,
      'incognito': false,
      'type': 'normal',
      'state': 'maximized',
      'alwaysOnTop': false,
    };
    if (populate && _tabDelegate != null) {
      window['tabs'] = _redactTabsResult(
        record,
        profileId,
        await _tabDelegate.queryTabs(profileId, const <String, dynamic>{}),
      );
    }
    return window;
  }

  Future<dynamic> _handleWindowsCall(
    ExtensionRecord record,
    String profileId,
    String method,
    List<dynamic> args,
  ) async {
    bool populate(Object? info) => info is Map && info['populate'] == true;
    switch (method) {
      case 'getAll':
        return <Object?>[
          await _windowObject(
            record,
            profileId,
            populate: populate(args.isNotEmpty ? args[0] : null),
          ),
        ];
      case 'getCurrent':
      case 'getLastFocused':
        return _windowObject(
          record,
          profileId,
          populate: populate(args.isNotEmpty ? args[0] : null),
        );
      case 'get':
        final id = args.isNotEmpty ? args[0] : null;
        if (id != 1 && id != -2) {
          throw ExtensionApiException('No window with id: $id.');
        }
        return _windowObject(
          record,
          profileId,
          populate: populate(args.length > 1 ? args[1] : null),
        );
      case 'update':
        return _windowObject(record, profileId);
      case 'create':
        // There is one window: its URLs open as tabs in it.
        final data = args.isNotEmpty && args[0] is Map
            ? args[0] as Map
            : const <String, dynamic>{};
        final rawUrl = data['url'];
        final urls = rawUrl is List
            ? rawUrl.map((u) => '$u').toList()
            : rawUrl is String
                ? <String>[rawUrl]
                : <String>[];
        final tabs = <Map<String, dynamic>>[];
        for (final url in urls) {
          final target = Uri.tryParse(url)?.hasScheme == true
              ? url
              : (resolveExtensionAssetUrl(record.id, url) ?? url);
          final tab = await _tabDelegate?.createTab(
            profileId,
            <String, dynamic>{'url': target, 'active': data['focused'] != false},
          );
          if (tab != null) tabs.add(tab);
        }
        return <String, dynamic>{
          ...await _windowObject(record, profileId),
          'tabs': _redactTabsResult(record, profileId, tabs),
        };
      default:
        throw _notSupportedYet('windows', method);
    }
  }

  Future<dynamic> _handleContextMenusCall(
    ExtensionRecord record,
    String profileId,
    String method,
    List<dynamic> args,
  ) async {
    final items = _contextMenus.putIfAbsent(
      '${record.id}/$profileId',
      () => <String, Map<String, dynamic>>{},
    );
    final id = args.isNotEmpty ? args[0] : null;
    switch (method) {
      case 'create':
        final props = id is Map
            ? Map<String, dynamic>.from(id)
            : <String, dynamic>{};
        final key = '${props['id']}';
        if (items.containsKey(key)) {
          throw ExtensionApiException(
            'Cannot create item with duplicate id $key',
          );
        }
        items[key] = props;
        await _syncContextMenus(profileId);
        return null;
      case 'update':
        final item = items['$id'];
        if (item == null) {
          throw ExtensionApiException('Cannot find menu item with id $id');
        }
        if (args.length > 1 && args[1] is Map) {
          item.addAll(Map<String, dynamic>.from(args[1] as Map));
        }
        await _syncContextMenus(profileId);
        return null;
      case 'remove':
        if (items.remove('$id') == null) {
          throw ExtensionApiException('Cannot find menu item with id $id');
        }
        await _syncContextMenus(profileId);
        return null;
      case 'removeAll':
        items.clear();
        await _syncContextMenus(profileId);
        return null;
      default:
        throw _notSupportedYet('contextMenus', method);
    }
  }

  /// The context-menu items [extensionId] created in [profileId].
  List<Map<String, dynamic>> contextMenuItemsFor(
    String extensionId,
    String profileId,
  ) =>
      List<Map<String, dynamic>>.unmodifiable(
        _contextMenus['$extensionId/$profileId']?.values ??
            const <Map<String, dynamic>>[],
      );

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
    final profileStarting =
        _hostBackgrounds && _startedProfiles.add(profileId);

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
        if (_hostBackgrounds)
          'backgroundEvents': _backgroundEventsFor(
            ext.id,
            profileId,
            profileStarting: profileStarting,
          ),
      });
    }

    if (_hostBackgrounds) {
      await _alarms.syncActive(
        profileId,
        activeForProfile
            .where((e) => e.backgroundServiceWorker != null)
            .map((e) => e.id),
      );
    }

    await _invokeChannel('syncProfileExtensions', <String, dynamic>{
      'profileId': profileId,
      'hostBackgrounds': _hostBackgrounds,
      'extensions': serializedExtensions,
      'cwsInterceptorJs': ChromeApiJs.buildCwsInterceptorJs(),
    });
    await _dnr.syncProfile(profileId, _dnrExtensions(profileId));
    await _syncContextMenus(profileId);
  }

  /// The file of [ext]'s own icon (its manifest's largest), which Chrome
  /// shows by its context-menu items; null if it has none in its package.
  String? _menuIconFile(ExtensionRecord ext) {
    final icon = ext.iconPath;
    if (icon == null || icon.isEmpty || ext.installPath.isEmpty) return null;
    final root = p.normalize(ext.installPath);
    final path = p.normalize(p.join(root, icon));
    return p.isWithin(root, path) ? path : null;
  }

  /// What native last got for each profile's context-menu items.
  final Map<String, String> _contextMenusSynced = <String, String>{};

  /// [profileId]'s enabled extensions' context-menu items, in the order
  /// they were made, for the menu native shows over a page's text.
  Future<void> _syncContextMenus(String profileId) async {
    final items = <Map<String, dynamic>>[
      for (final ext in _installed)
        if (ext.isEnabledFor(profileId))
          for (final e
              in (_contextMenus['${ext.id}/$profileId'] ??
                      const <String, Map<String, dynamic>>{})
                  .entries)
            <String, dynamic>{
              'extensionId': ext.id,
              'iconFile': ?_menuIconFile(ext),
              'key': e.key,
              'parentKey': e.value['parentId'] == null
                  ? null
                  : '${e.value['parentId']}',
              'title': '${e.value['title'] ?? ''}',
              'type': '${e.value['type'] ?? 'normal'}',
              'contexts': switch (e.value['contexts']) {
                final List<dynamic> list => list.map((c) => '$c').toList(),
                final String one => <String>[one],
                _ => const <String>['page'],
              },
              'enabled': e.value['enabled'] != false,
              'visible': e.value['visible'] != false,
              'checked': e.value['checked'] == true,
              'documentUrlPatterns': switch (e.value['documentUrlPatterns']) {
                final List<dynamic> list => list.map((p) => '$p').toList(),
                _ => const <String>[],
              },
            },
    ];
    final encoded = jsonEncode(items);
    if (_contextMenusSynced[profileId] == encoded) return;
    _contextMenusSynced[profileId] = encoded;
    await _invokeChannel('setContextMenuItems', <String, dynamic>{
      'profileId': profileId,
      'itemsJson': encoded,
    });
  }

  /// [profileId]'s enabled extensions with their manifests, for DNR.
  List<(ExtensionRecord, Mv3Manifest)> _dnrExtensions(String profileId) =>
      <(ExtensionRecord, Mv3Manifest)>[
        for (final ext in _installed)
          if (ext.isEnabledFor(profileId) && _manifestsByExt[ext.id] != null)
            (ext, _manifestsByExt[ext.id]!),
      ];

  /// The lifecycle events [extensionId]'s worker in [profileId] is due:
  /// runtime.onInstalled once after an install or update, otherwise
  /// runtime.onStartup when the profile starts.
  List<Map<String, String>> _backgroundEventsFor(
    String extensionId,
    String profileId, {
    required bool profileStarting,
  }) {
    final install = _installEvents[extensionId];
    if (install != null && install.delivered.add(profileId)) {
      return <Map<String, String>>[
        <String, String>{
          'name': 'runtime.onInstalled',
          'argsJson': install.argsJson,
        },
      ];
    }
    if (profileStarting) {
      return <Map<String, String>>[
        <String, String>{'name': 'runtime.onStartup', 'argsJson': '[]'},
      ];
    }
    return const <Map<String, String>>[];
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
    _alarms.dispose();
    actions.dispose();
    errorLog.dispose();
    await _newInstalls.close();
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
    if (!_siteAllowed(ext, profileId, uri)) return false;
    // Asked for by a host permission, a runtime grant, or a content script
    // that is not excluded here.
    if (_matchesAny(ext.hostPermissions, uri) ||
        _matchesAny(_optionalOriginsFor(ext.id, profileId), uri) ||
        _tabGrantAllows(ext.id, profileId, uri)) {
      return true;
    }
    for (final script in ext.contentScripts) {
      if (!_matchesAny(script.matches, uri)) continue;
      if (!_matchesAny(script.excludeMatches, uri)) return true;
    }
    return false;
  }

  static bool _matchesAny(Iterable<String> patterns, Uri uri) => patterns.any(
        (p) => MatchPattern.isValid(p) && MatchPattern.parse(p).matchesUri(uri),
      );

  /// Whether [ext] may read and change [uri] in [profileId], as Chrome's
  /// runtime host permissions decide: the extension must have asked for the
  /// site (or been granted it at runtime), and the user's site access
  /// setting must allow it there.
  bool _siteAllowed(ExtensionRecord ext, String profileId, Uri uri) {
    if (_matchesAny(_optionalOriginsFor(ext.id, profileId), uri)) return true;
    if (_tabGrantAllows(ext.id, profileId, uri)) return true;
    if (!_matchesAny(ext.requestedHostPatterns, uri)) return false;
    switch (ext.siteAccessFor(profileId)) {
      case SiteAccess.onAllSites:
        return true;
      case SiteAccess.onSpecificSites:
        return _matchesAny(ext.allowedSitesFor(profileId), uri);
      case SiteAccess.onClick:
        return false;
    }
  }

  /// "When you click the extension": a click grants the site it was
  /// clicked on until the browser restarts. "ext/profile" → origins.
  final Map<String, Set<String>> _clickGrants = <String, Set<String>>{};

  bool _tabGrantAllows(String extensionId, String profileId, Uri uri) {
    final origins = _clickGrants['$extensionId/$profileId'];
    return origins != null && origins.contains(_originOf(uri.toString()));
  }

  /// The user clicked [extensionId]'s toolbar icon on [url]: as in Chrome,
  /// with site access "on click" that lets it run there.
  /// Returns whether this granted something new (the page needs a reload).
  Future<bool> grantOnClick({
    required String extensionId,
    required String profileId,
    required String url,
  }) async {
    final ext = _findRecord(extensionId);
    final uri = Uri.tryParse(url);
    final origin = _originOf(url);
    if (ext == null || uri == null || origin == null) return false;
    if (_siteAllowed(ext, profileId, uri)) return false;
    if (!_matchesAny(ext.requestedHostPatterns, uri)) return false;
    final added = _clickGrants
        .putIfAbsent('$extensionId/$profileId', () => <String>{})
        .add(origin);
    if (added) await syncNative(profileId);
    return added;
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

  dynamic _handleSessionStorage(
    String extensionId,
    String profileId,
    String op,
    Map<String, dynamic> args,
  ) {
    final data = _sessionStorage.putIfAbsent(
      '$extensionId/$profileId',
      () => <String, dynamic>{},
    );
    switch (op) {
      case 'get':
        final keys = args['keys'];
        if (keys == null) return Map<String, dynamic>.from(data);
        if (keys is String) {
          return <String, dynamic>{if (data.containsKey(keys)) keys: data[keys]};
        }
        if (keys is List) {
          return <String, dynamic>{
            for (final k in keys)
              if (data.containsKey('$k')) '$k': data['$k'],
          };
        }
        if (keys is Map) {
          return <String, dynamic>{
            for (final e in keys.entries)
              '${e.key}': data.containsKey('${e.key}')
                  ? data['${e.key}']
                  : e.value,
          };
        }
        throw ArgumentError.value(keys, 'keys', 'Unsupported storage.get keys');
      case 'set':
        final items = args['items'];
        if (items is Map) {
          items.forEach((k, v) => data['$k'] = v);
        }
        return null;
      case 'remove':
        final keys = args['keys'];
        if (keys is String) data.remove(keys);
        if (keys is List) {
          for (final k in keys) {
            data.remove('$k');
          }
        }
        return null;
      case 'clear':
        data.clear();
        return null;
      default:
        throw UnsupportedError('Unsupported chrome.storage.session.$op');
    }
  }

  /// A chrome.storage call; a write is reported to every context of the
  /// extension as storage.onChanged (see [storageChangesBetween]).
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
    // One call at a time per area, as in Chrome: each write reads the area
    // and stores it whole, so two at once would lose one's keys.
    final queueKey = '$extensionId/$profileId/$area';
    final previous = _storageQueues[queueKey] ?? Future<void>.value();
    final done = Completer<void>();
    _storageQueues[queueKey] = done.future;
    try {
      await previous;
      return await _storageCallInOrder(
        extensionId,
        profileId,
        area,
        op,
        method,
        args,
      );
    } finally {
      done.complete();
      if (identical(_storageQueues[queueKey], done.future)) {
        _storageQueues.remove(queueKey);
      }
    }
  }

  /// The tail of each storage area's queue (see [_handleStorageCall]).
  final Map<String, Future<void>> _storageQueues = <String, Future<void>>{};

  Future<dynamic> _storageCallInOrder(
    String extensionId,
    String profileId,
    String area,
    String op,
    String method,
    Map<String, dynamic> args,
  ) async {
    final isWrite = op == 'set' || op == 'remove' || op == 'clear';
    if (!isWrite || (area != 'local' && area != 'sync' && area != 'session')) {
      return _applyStorageCall(extensionId, profileId, method, args);
    }
    Future<Map<String, dynamic>> snapshot() async => Map<String, dynamic>.from(
      await _applyStorageCall(extensionId, profileId, '$area.get', const {
        'keys': null,
      }) as Map,
    );
    final before = await snapshot();
    final result = await _applyStorageCall(
      extensionId,
      profileId,
      method,
      args,
    );
    final changes = storageChangesBetween(before, await snapshot());
    if (changes.isNotEmpty) {
      unawaited(
        _invokeChannel('dispatchStorageChanged', <String, dynamic>{
          'profileId': profileId,
          'extensionId': extensionId,
          'area': area,
          'changesJson': jsonEncode(changes),
        }),
      );
    }
    return result;
  }

  /// chrome.storage.onChanged's `changes` from [before] to [after]: each key
  /// whose value changed, with `oldValue` and/or `newValue` (Chrome leaves
  /// out keys a write didn't change).
  @visibleForTesting
  static Map<String, dynamic> storageChangesBetween(
    Map<String, dynamic> before,
    Map<String, dynamic> after,
  ) {
    final changes = <String, dynamic>{};
    for (final key in <String>{...before.keys, ...after.keys}) {
      final had = before.containsKey(key);
      final has = after.containsKey(key);
      if (had && has && jsonEncode(before[key]) == jsonEncode(after[key])) {
        continue;
      }
      changes[key] = <String, dynamic>{
        if (had) 'oldValue': before[key],
        if (has) 'newValue': after[key],
      };
    }
    return changes;
  }

  Future<dynamic> _applyStorageCall(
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
    if (area == 'managed') {
      // No enterprise policy: an empty, read-only area.
      if (op == 'get') return <String, dynamic>{};
      if (op == 'getBytesInUse') return 0;
      throw const ExtensionApiException('This is a read-only store.');
    }
    if (area == 'session') {
      return _handleSessionStorage(extensionId, profileId, op, args);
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
    Map<String, dynamic> args, {
    String? callerUrl,
    String? callerTabId,
    int callerFrameId = 0,
    bool fromBackground = false,
  }) async {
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
        return _sendRuntimeMessage(
          record,
          profileId,
          args,
          callerUrl: callerUrl,
          callerTabId: callerTabId,
          callerFrameId: callerFrameId,
          fromBackground: fromBackground,
        );

      case 'setUninstallURL':
        final positional = _positional(args);
        final url = positional.isNotEmpty ? '${positional[0] ?? ''}' : '';
        if (url.length > 1023) {
          throw const ExtensionApiException(
            'URL length must not exceed 1023 characters.',
          );
        }
        final uri = Uri.tryParse(url);
        if (url.isNotEmpty &&
            (uri == null ||
                !(uri.isScheme('http') || uri.isScheme('https')) ||
                uri.host.isEmpty)) {
          throw ExtensionApiException('Invalid URL: "$url".');
        }
        await _persistenceStore.writeJson(
          _uninstallUrlKey(record.id),
          <String, dynamic>{'url': url},
        );
        return null;

      case 'reload':
        await _invokeChannel('reloadBackground', <String, dynamic>{
          'profileId': profileId,
          'extensionId': record.id,
        });
        return null;

      case 'getPlatformInfo':
        // As the user agent reports (desktop Linux).
        return <String, dynamic>{
          'os': 'linux',
          'arch': 'x86-64',
          'nacl_arch': 'x86-64',
        };

      case 'openOptionsPage':
        final optionsUrl = _extensionInfo(record)['optionsUrl'] as String;
        if (optionsUrl.isEmpty) {
          throw const ExtensionApiException('Could not create an options page.');
        }
        await _tabDelegate?.createTab(
          profileId,
          <String, dynamic>{'url': optionsUrl, 'active': true},
        );
        return null;

      case 'requestUpdateCheck':
        return <String, dynamic>{'status': 'no_update'};

      case 'getContexts':
        return const <dynamic>[];

      case 'sendNativeMessage':
        throw const ExtensionApiException(
          'Specified native messaging host not found.',
        );

      default:
        throw UnsupportedError('Unsupported chrome.runtime.$method');
    }
  }

  /// `runtime.sendMessage`: to the extension's background worker, answered
  /// with Chrome's one-time message rules.
  Future<dynamic> _sendRuntimeMessage(
    ExtensionRecord record,
    String profileId,
    Map<String, dynamic> args, {
    required String? callerUrl,
    required String? callerTabId,
    int callerFrameId = 0,
    required bool fromBackground,
  }) async {
    final message = args['message'];
    final target = args['targetExtensionId'];
    if (target is String && target.isNotEmpty && target != record.id) {
      // Other extensions only through externally_connectable, which no
      // extension here declares for another yet.
      throw const ExtensionApiException(kNoReceiverError);
    }
    if (fromBackground) {
      // A worker does not receive its own messages; other extension pages
      // (popups) would.
      if (_onRuntimeMessage != null) {
        return _onRuntimeMessage(record.id, profileId, message);
      }
      throw const ExtensionApiException(kNoReceiverError);
    }

    final sender = <String, dynamic>{'id': record.id};
    if (callerUrl != null) {
      sender['url'] = callerUrl;
      final origin = _originOf(callerUrl);
      if (origin != null) sender['origin'] = origin;
    }
    if (callerTabId != null && _tabDelegate != null) {
      final tab = await _tabDelegate.describeTab(profileId, callerTabId);
      if (tab != null) {
        sender['tab'] = tab;
        // An extension page in a frame has its own frame ID, as in Chrome.
        sender['frameId'] = callerFrameId;
      }
    }
    sender['documentLifecycle'] = 'active';

    final String messageJson;
    try {
      messageJson = jsonEncode(message);
    } on JsonUnsupportedObjectError {
      throw const ExtensionApiException('Could not serialize message.');
    }
    final reply = await _invokeChannelForResult(
      'dispatchBackgroundMessage',
      <String, dynamic>{
        'profileId': profileId,
        'extensionId': record.id,
        'messageJson': messageJson,
        'senderJson': jsonEncode(sender),
      },
    );
    final kind = reply is Map ? reply['kind'] : null;
    switch (kind) {
      case 'response':
        return jsonDecode((reply as Map)['valueJson'] as String? ?? 'null');
      case 'noResponse':
        throw const ExtensionApiException(kPortClosedError);
      case 'error':
        throw ExtensionApiException('${(reply as Map)['message']}');
      default:
        if (_onRuntimeMessage != null) {
          return _onRuntimeMessage(record.id, profileId, message);
        }
        throw const ExtensionApiException(kNoReceiverError);
    }
  }

  /// "scheme://host[:port]" of [url], as Chrome reports a sender's origin.
  static String? _originOf(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) return null;
    return '${uri.scheme}://${uri.host}${uri.hasPort ? ':${uri.port}' : ''}';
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

      case 'get':
        final positional = _positional(args);
        final id = positional.isNotEmpty ? positional[0] : args['tabId'];
        final tabs = await _tabDelegate?.queryTabs(
              profileId,
              const <String, dynamic>{},
            ) ??
            const <Map<String, dynamic>>[];
        for (final tab in tabs) {
          if (tab['id'] == id) return tab;
        }
        throw ExtensionApiException('No tab with id: $id.');

      case 'remove':
        final positional = _positional(args);
        final raw = positional.isNotEmpty ? positional[0] : args['tabIds'];
        final ids = raw is List ? raw : <dynamic>[raw];
        for (final id in ids) {
          final ok = id is num &&
              _tabDelegate != null &&
              await _tabDelegate.removeTab(profileId, id.toInt());
          if (!ok) throw ExtensionApiException('No tab with id: $id.');
        }
        return null;

      case 'detectLanguage':
        return 'und';

      case 'reload':
        // reload(tabId?, reloadProperties?), either one optional, as in
        // Chrome: `bypassCache: true` reloads skipping the cache, as
        // Ctrl+Shift+R does.
        final positional = _positional(args);
        final id = positional.isNotEmpty && positional[0] is num
            ? (positional[0] as num).toInt()
            : null;
        final properties = positional.firstWhere(
          (a) => a is Map,
          orElse: () => null,
        );
        final bypassCache =
            properties is Map && properties['bypassCache'] == true;
        final controller = _tabController(
          profileId,
          await _tabIdOrActive(profileId, id),
        );
        await (bypassCache
            ? controller.reloadBypassingCache()
            : controller.reload());
        return null;

      case 'getZoomSettings':
        // Rogue doesn't zoom pages: every tab has Chrome's defaults.
        final positional = _positional(args);
        final id = positional.isNotEmpty && positional[0] is num
            ? (positional[0] as num).toInt()
            : null;
        _tabController(profileId, await _tabIdOrActive(profileId, id));
        return <String, dynamic>{
          'mode': 'automatic',
          'scope': 'per-origin',
          'defaultZoomFactor': 1,
        };

      case 'duplicate':
      case 'highlight':
      case 'move':
      case 'discard':
      case 'goBack':
      case 'goForward':
      case 'captureVisibleTab':
      case 'getZoom':
      case 'setZoom':
      case 'group':
      case 'ungroup':
      case 'connect':
        throw _notSupportedYet('tabs', method);

      default:
        throw UnsupportedError('Unsupported chrome.tabs.$method');
    }
  }

  /// [tabId], or with none the current window's active tab, as Chrome
  /// defaults it.
  /// `chrome.action`, as Chrome's ExtensionActionFunction: a first
  /// argument that is a tab ID or details with an optional `tabId`; a tab
  /// ID other than -1 must name a tab.
  Future<Object?> _handleActionCall(
    ExtensionRecord record,
    String profileId,
    String method,
    List<dynamic> args,
  ) async {
    if (_manifestsByExt[record.id]?.action == null) {
      throw const ExtensionApiException(
        'This extension has no action specified.',
      );
    }
    switch (method) {
      case 'getUserSettings':
        return <String, dynamic>{'isOnToolbar': record.isPinnedFor(profileId)};
      case 'openPopup':
        return _openActionPopup(record, profileId, args);
    }
    int? tabId;
    var details = <String, dynamic>{};
    final first = args.isEmpty ? null : args.first;
    if (first is int) {
      tabId = first;
    } else if (first is Map) {
      details = Map<String, dynamic>.from(first);
      final value = details['tabId'];
      if (value is int) {
        tabId = value;
      } else if (value != null) {
        throw ExtensionApiException('Error in invocation of action.$method.');
      }
    } else if (first != null) {
      throw ExtensionApiException('Error in invocation of action.$method.');
    }
    if (tabId == -1) tabId = null;
    if (tabId != null) _tabController(profileId, tabId);
    try {
      return actions.handle(
        profileId: profileId,
        extensionId: record.id,
        title: _actionTitle(record),
        popupPath: record.popupPath,
        method: method,
        details: details,
        tabId: tabId,
        showDnrCount: _dnr.displaysActionCount(record, profileId),
        canReadDnrCount:
            _manifestsByExt[record.id]?.permissions.contains(
              'declarativeNetRequestFeedback',
            ) ??
            false,
        popupUrl: (path) => 'chrome-extension://${record.id}/$path',
        resolvePopup: (popup) => _extensionPagePath(record.id, popup),
      );
    } on ExtensionActionException catch (e) {
      throw ExtensionApiException(e.message);
    }
  }

  /// [url], a path in the extension or one of its own URLs, as a path
  /// (with any query); null if it isn't one of [extensionId]'s pages.
  static String? _extensionPagePath(String extensionId, String url) {
    final base = Uri.parse('chrome-extension://$extensionId/');
    final Uri resolved;
    try {
      resolved = base.resolve(url);
    } on FormatException {
      return null;
    }
    if (resolved.scheme != 'chrome-extension' || resolved.host != extensionId) {
      return null;
    }
    final path = resolved.path.replaceFirst(RegExp(r'^/+'), '');
    if (path.isEmpty) return null;
    return resolved.hasQuery ? '$path?${resolved.query}' : path;
  }

  /// `action.openPopup`: the popup of the active tab, in the browser
  /// window, with Chrome's errors.
  Future<Object?> _openActionPopup(
    ExtensionRecord record,
    String profileId,
    List<dynamic> args,
  ) async {
    final options = args.isEmpty ? null : args.first;
    if (options != null && options is! Map) {
      throw const ExtensionApiException(
        'Error in invocation of action.openPopup.',
      );
    }
    final opener = actionPopupOpener;
    final int activeTab;
    try {
      activeTab = await _tabIdOrActive(profileId, null);
    } on ExtensionApiException {
      throw const ExtensionApiException(
        'Could not find an active browser window.',
      );
    }
    if (opener == null) {
      throw const ExtensionApiException(
        'Could not find an active browser window.',
      );
    }
    final view = actions.view(
      profileId: profileId,
      extensionId: record.id,
      title: _actionTitle(record),
      popupPath: record.popupPath,
      tabId: activeTab,
      showDnrCount: false,
    );
    if (view.popupPath == null || !view.enabled) {
      throw const ExtensionApiException(
        'Extension does not have a popup on the active tab.',
      );
    }
    if (!await opener(record.id, profileId)) {
      throw const ExtensionApiException(
        'Failed to show popup either because there is an existing popup or '
        'another error occurred.',
      );
    }
    return null;
  }

  /// Native's latest counts of requests each extension's DNR rules acted
  /// on, per tab.
  void _deliverDnrActionCounts(List<dynamic> updates) {
    for (final raw in updates) {
      if (raw is! Map) continue;
      final ext = _findRecord('${raw['extensionId']}');
      final appTabId = raw['appTabId'];
      final count = raw['count'];
      if (ext == null || appTabId is! String || count is! int) continue;
      final tabId = _tabDelegate?.extensionTabIdFor(appTabId);
      if (tabId == null) continue;
      actions.setDnrCount(
        profileId: '${raw['profileId'] ?? 'default'}',
        extensionId: ext.id,
        title: _actionTitle(ext),
        popupPath: ext.popupPath,
        tabId: tabId,
        count: count,
      );
    }
  }

  /// After `setExtensionActionOptions`: turning the count on shows the
  /// counts so far in place of tabs' own badge text, and `tabUpdate`
  /// changes a tab's count, as in Chrome.
  void _applyActionCountOptions(
    ExtensionRecord record,
    String profileId,
    List<dynamic> args,
  ) {
    final options = args.isNotEmpty && args.first is Map
        ? Map<String, dynamic>.from(args.first as Map)
        : const <String, dynamic>{};
    final showing = _dnr.displaysActionCount(record, profileId);
    if (options['displayActionCountAsBadgeText'] == true && showing) {
      for (final tab in actions.dnrCountedTabs(profileId, record.id)) {
        actions.setDnrCount(
          profileId: profileId,
          extensionId: record.id,
          title: _actionTitle(record),
          popupPath: record.popupPath,
          tabId: tab,
          count: actions.dnrCount(profileId, record.id, tab),
          clearBadgeText: true,
        );
      }
    }
    final update = options['tabUpdate'];
    if (update is Map && showing) {
      final tabId = update['tabId'];
      final increment = update['increment'];
      if (tabId is! int || increment is! int) {
        throw const ExtensionApiException(
          'Error in invocation of declarativeNetRequest.'
          'setExtensionActionOptions.',
        );
      }
      _tabController(profileId, tabId);
      final before = actions.dnrCount(profileId, record.id, tabId);
      final after = before + increment < 0 ? 0 : before + increment;
      if (after != before) {
        actions.setDnrCount(
          profileId: profileId,
          extensionId: record.id,
          title: _actionTitle(record),
          popupPath: record.popupPath,
          tabId: tabId,
          count: after,
        );
      }
    }
  }

  Future<int> _tabIdOrActive(String profileId, int? tabId) async {
    if (tabId != null) return tabId;
    final active = await _tabDelegate?.queryTabs(profileId, <String, dynamic>{
      'active': true,
      'currentWindow': true,
    });
    final id = active == null || active.isEmpty ? null : active.first['id'];
    if (id is! num) throw const ExtensionApiException('No active tab.');
    return id.toInt();
  }

  /// The web view of tab [tabId], or Chrome's error when there's none.
  WebViewControllerPort _tabController(String profileId, int tabId) =>
      _tabDelegate?.controllerForTab(profileId, tabId) ??
      (throw ExtensionApiException('No tab with id: $tabId.'));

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
  /// As with Chrome's withheld host permissions, a script runs only where
  /// site access allows: everywhere it matches with "on all sites"; with
  /// "on specific sites" (or "on click"), its match patterns are narrowed
  /// to the allowed sites (and sites granted by a click or at runtime) they
  /// cover. Scripts left with no match patterns are dropped.
  List<ExtensionContentScript> _effectiveContentScripts(
    ExtensionRecord ext,
    String profileId,
  ) {
    List<MatchPattern> parsed(Iterable<String> patterns) => <MatchPattern>[
      for (final g in patterns)
        if (MatchPattern.isValid(g)) MatchPattern.parse(g),
    ];
    final clickGrants = <String>[
      for (final origin
          in _clickGrants['${ext.id}/$profileId'] ?? const <String>{})
        '$origin/*',
    ];

    // Its dynamic scripts (chrome.scripting.registerContentScripts) run
    // after the manifest's, and only where it has host access.
    final hostAccess = parsed(<String>[
      ...ext.hostPermissions,
      ..._optionalOriginsFor(ext.id, profileId),
      ...clickGrants,
    ]);
    final scripts = <ExtensionContentScript>[
      ...ext.contentScripts,
      for (final d
          in _dynamicScripts['${ext.id}/$profileId'] ??
              const <Map<String, dynamic>>[])
        ?_narrowContentScript(
          ExtensionContentScript(
            matches: List<String>.from(d['matches'] as List? ?? const []),
            excludeMatches: List<String>.from(
              d['excludeMatches'] as List? ?? const [],
            ),
            jsFiles: List<String>.from(d['js'] as List? ?? const []),
            cssFiles: List<String>.from(d['css'] as List? ?? const []),
            runAt: d['runAt'] as String? ?? 'document_idle',
            allFrames: d['allFrames'] == true,
            world: d['world'] as String? ?? 'ISOLATED',
          ),
          hostAccess,
        ),
    ];

    final access = ext.siteAccessFor(profileId);
    if (access == SiteAccess.onAllSites) return scripts;
    final allowed = parsed(<String>[
      if (access == SiteAccess.onSpecificSites)
        ...ext.allowedSitesFor(profileId),
      ..._optionalOriginsFor(ext.id, profileId),
      ...clickGrants,
    ]);
    return <ExtensionContentScript>[
      for (final script in scripts) ?_narrowContentScript(script, allowed),
    ];
  }

  /// [script] limited to the sites [allowed] covers: its patterns inside
  /// one of them, and those of them inside its patterns. Null if none.
  static ExtensionContentScript? _narrowContentScript(
    ExtensionContentScript script,
    List<MatchPattern> allowed,
  ) {
    final matches = <String>[];
    for (final pattern in script.matches) {
      if (!MatchPattern.isValid(pattern)) continue;
      final parsed = MatchPattern.parse(pattern);
      if (allowed.any((g) => g.contains(parsed))) {
        if (!matches.contains(pattern)) matches.add(pattern);
        continue;
      }
      for (final g in allowed) {
        if (parsed.contains(g) && !matches.contains(g.raw)) matches.add(g.raw);
      }
    }
    return matches.isEmpty ? null : script.copyWith(matches: matches);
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
    // Only a script in the extension's own world has its chrome: one in the
    // page's world (MAIN) gives the page nothing to act with.
    return _effectiveContentScripts(ext, profileId).any(
      (script) =>
          script.world == 'ISOLATED' &&
          matchesAny(script.matches) &&
          !matchesAny(script.excludeMatches),
    );
  }

  bool _hasHostAccess(ExtensionRecord ext, String profileId, Uri uri) =>
      _siteAllowed(ext, profileId, uri);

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

  /// Like [_invokeChannel], returning native's answer (null without one).
  Future<dynamic> _invokeChannelForResult(
    String method,
    Map<String, dynamic> arguments,
  ) async {
    try {
      return await _extensionsChannel.invokeMethod<dynamic>(method, arguments);
    } on MissingPluginException {
      return null;
    } on FlutterError catch (e) {
      if (!e.message.contains('Binding has not yet been initialized')) {
        rethrow;
      }
      return null;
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

/// A `chrome.webRequest` listener's event and filter.
class _WebRequestListener {
  const _WebRequestListener({
    required this.event,
    required this.urls,
    required this.types,
    required this.tabId,
    required this.windowId,
    required this.extraInfoSpec,
  });

  final String event;
  final List<MatchPattern> urls;
  final Set<String>? types;
  final int? tabId;
  final int? windowId;
  final Set<String> extraInfoSpec;
}
