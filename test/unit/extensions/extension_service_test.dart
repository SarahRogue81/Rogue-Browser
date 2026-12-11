import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:rogue_browser/src/contracts/extension_port.dart';
import 'package:rogue_browser/src/contracts/models.dart';
import 'package:rogue_browser/src/contracts/persistence_port.dart';
import 'package:rogue_browser/src/contracts/platform_port.dart';
import 'package:rogue_browser/src/contracts/webview_port.dart';
import 'package:rogue_browser/src/extensions/crx3_parser.dart';
import 'package:rogue_browser/src/extensions/extension_action.dart';
import 'package:rogue_browser/src/extensions/extension_error_log.dart';
import 'package:rogue_browser/src/extensions/extension_service.dart';

import '../../fixtures/e2e/crx3_fixture_builder.dart' as fixtures;

class _FakePlatformPort implements PlatformIntegrationPort {
  _FakePlatformPort(this.rootDir);
  final Directory rootDir;

  @override
  Future<AppDirectories> getAppDirectories() async {
    return AppDirectories(
      filesDir: rootDir.path,
      cacheDir: p.join(rootDir.path, 'cache'),
      extensionsDir: p.join(rootDir.path, 'extensions'),
    );
  }

  @override
  Future<bool> copyImageToClipboard(
    Uint8List png, {
    String fileName = 'image.png',
  }) async => true;

  @override
  Future<bool> openCastSettings() async => true;

  @override
  Future<void> copyToClipboard(String text) async {}

  @override
  Future<InitialLaunchParams> getInitialLaunchParams() async =>
      const InitialLaunchParams();

  @override
  Future<bool> launchPwaWindow(PwaApp app) async => true;

  @override
  Future<bool> openInMainBrowser({
    required String url,
    String? profileId,
  }) async => true;

  @override
  Future<bool> pinShortcut({
    required String id,
    required String label,
    required String url,
    required String profileId,
    bool openAsWindow = false,
    Uint8List? iconPngBytes,
  }) async => true;

  @override
  Future<void> setFullscreen(bool enabled) async {}

  @override
  Future<bool> shareUrl({required String url, String? title}) async => true;
}

class _FakeTabDelegate implements ExtensionTabDelegate {
  final List<int> removed = <int>[];

  /// The web view of tab 1, for chrome.scripting.
  WebViewControllerPort? tabController;

  @override
  WebViewControllerPort? controllerForTab(String profileId, int tabId) =>
      tabId == 1 ? tabController : null;

  /// App tab "tab-1" is extension tab 1.
  @override
  int? extensionTabIdFor(String appTabId) => appTabId == 'tab-1' ? 1 : null;

  @override
  Future<Map<String, dynamic>?> describeTab(
    String profileId,
    String appTabId,
  ) async => <String, dynamic>{
    'id': 7,
    'appTabId': appTabId,
    'url': 'https://sarah-rogue.me/',
  };

  @override
  Future<bool> removeTab(String profileId, int tabId) async {
    if (tabId != 1) return false;
    removed.add(tabId);
    return true;
  }

  @override
  Future<Map<String, dynamic>> createTab(
    String profileId,
    Map<String, dynamic> createProperties,
  ) async {
    return <String, dynamic>{
      'id': 99,
      'profileId': profileId,
      'url': createProperties['url'] ?? 'rb://newtab',
    };
  }

  @override
  Future<Map<String, dynamic>?> getCurrentTab(String profileId) async {
    return <String, dynamic>{'id': 1, 'profileId': profileId, 'active': true};
  }

  @override
  Future<List<Map<String, dynamic>>> queryTabs(
    String profileId,
    Map<String, dynamic> queryInfo,
  ) async {
    return <Map<String, dynamic>>[
      <String, dynamic>{
        'id': 1,
        'profileId': profileId,
        'active': true,
        'url': 'https://sarah-rogue.me',
      },
    ];
  }

  @override
  Future<dynamic> sendTabMessage(
    String profileId,
    int tabId,
    dynamic message,
    String extensionId,
  ) async {
    return <String, dynamic>{
      'echo': message,
      'tabId': tabId,
      'extensionId': extensionId,
    };
  }

  @override
  Future<Map<String, dynamic>?> updateTab(
    String profileId,
    int? tabId,
    Map<String, dynamic> updateProperties,
  ) async {
    return <String, dynamic>{'id': tabId ?? 1, ...updateProperties};
  }
}

class _FakeWebViewController implements WebViewControllerPort {
  final StreamController<WebViewEvent> _controller =
      StreamController<WebViewEvent>.broadcast();

  String? lastRequestId;
  dynamic lastResult;
  String? lastError;

  @override
  Stream<WebViewEvent> get events => _controller.stream;

  @override
  int get viewId => 1;

  @override
  Future<String?> dispatchExtensionMessage(
    String extensionId,
    String messageJson,
  ) async => null;

  @override
  Future<void> injectExtensionCss({
    required String extensionId,
    List<String> files = const <String>[],
    String? css,
    String origin = 'AUTHOR',
    bool remove = false,
  }) async {
    injectedCss.add(<String, dynamic>{
      'extensionId': extensionId,
      'files': files,
      'css': css,
      'origin': origin,
      'remove': remove,
    });
  }

  /// What injectExtensionCss was asked to insert or remove.
  final List<Map<String, dynamic>> injectedCss = <Map<String, dynamic>>[];

  @override
  Future<String?> executeExtensionScript({
    required String extensionId,
    List<String> files = const <String>[],
    String? func,
    String argsJson = '[]',
    String world = 'ISOLATED',
  }) async {
    executedScripts.add(<String, dynamic>{
      'extensionId': extensionId,
      'files': files,
      'func': func,
      'args': argsJson,
      'world': world,
    });
    final error = executeError;
    if (error != null) {
      throw PlatformException(code: 'injection', message: error);
    }
    return executeResult;
  }

  /// What executeExtensionScript was asked to run, and what it answers.
  final List<Map<String, dynamic>> executedScripts = <Map<String, dynamic>>[];
  String? executeResult = 'null';
  String? executeError;

  @override
  Future<void> respondHttpAuth(
    String requestId, {
    String? username,
    String? password,
  }) async {}

  @override
  Future<void> respondCwsCall(
    String requestId, {
    Object? result,
    String? error,
  }) async {}

  @override
  Future<void> respondExtensionMessage(
    String requestId, {
    dynamic result,
    String? error,
  }) async {
    lastRequestId = requestId;
    lastResult = result;
    lastError = error;
  }

  @override
  Future<String?> captureHtml() async => null;

  @override
  Future<void> clearMatches() async {}

  @override
  Future<void> dispose() async => _controller.close();

  @override
  Future<bool> enterPip() async => false;

  @override
  Future<String?> evaluateJavascript(String script) async => null;

  @override
  Future<void> execEditCommand(WebViewEditCommand command) async {}

  @override
  Future<void> findAllAsync(String query) async {}

  @override
  Future<void> findNext({bool forward = true}) async {}

  @override
  Future<void> goBack() async {}

  @override
  Future<void> goForward() async {}

  @override
  Future<void> loadUrl(String url, {Map<String, String>? headers}) async {}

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

  @override
  Future<void> setMutedSites(List<String> sites) async {}

  @override
  Future<void> reloadBypassingCache() async => bypassingReloads++;

  int bypassingReloads = 0;

  @override
  Future<void> printPage({String? jobName}) async {}

  @override
  Future<void> reload() async => reloads++;

  /// How many times the page was reloaded.
  int reloads = 0;

  @override
  Future<String?> saveWebArchive(String filePath) async => null;

  @override
  Future<void> setProfileContext(
    String profileId, {
    bool incognito = false,
  }) async {}

  @override
  Future<void> setUserAgent(String userAgent) async {}

  @override
  Future<void> stopLoading() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempRoot;
  late InMemoryPersistenceStore store;
  late _FakePlatformPort platformPort;
  late List<MethodCall> recordedCalls;

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('rogue_ext_svc_');
    store = InMemoryPersistenceStore();
    platformPort = _FakePlatformPort(tempRoot);
    recordedCalls = <MethodCall>[];

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel(kExtensionsMethodChannel),
          (MethodCall call) async {
            recordedCalls.add(call);
            return true;
          },
        );
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel(kExtensionsMethodChannel),
          null,
        );
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  });

  test('storage.onChanged changes: only changed keys, old and new values', () {
    final changes = ExtensionService.storageChangesBetween(
      <String, dynamic>{
        'same': 1,
        'changed': 'a',
        'removed': true,
        'nested': <String, dynamic>{'x': 1},
      },
      <String, dynamic>{
        'same': 1,
        'changed': 'b',
        'added': <int>[1],
        'nested': <String, dynamic>{'x': 1},
      },
    );
    expect(changes, <String, dynamic>{
      'changed': <String, dynamic>{'oldValue': 'a', 'newValue': 'b'},
      'removed': <String, dynamic>{'oldValue': true},
      'added': <String, dynamic>{
        'newValue': <int>[1],
      },
    });
    expect(
      ExtensionService.storageChangesBetween(
        const <String, dynamic>{},
        const <String, dynamic>{},
      ),
      isEmpty,
    );
  });

  group('ExtensionService installation, persistence, and syncNative', () {
    test('installs valid_content_popup.crx and valid_dnr_blocker.crx and syncs native payloads', () async {
      final service = ExtensionService(
        persistenceStore: store,
        platformPort: platformPort,
        tabDelegate: _FakeTabDelegate(),
      );
      await service.initialize();

      final contentBytes = await File(
        'test/fixtures/e2e/valid_content_popup.crx',
      ).readAsBytes();
      final contentRes = await service.installFromCrxBytes(
        contentBytes,
        profileId: 'p1',
      );
      expect(contentRes.success, isTrue);
      expect(contentRes.extension?.name, 'Rogue E2E Content & Popup');
      expect(contentRes.extension?.popupPath, 'popup.html');

      final dnrBytes = await File('test/fixtures/e2e/valid_dnr_blocker.crx')
          .readAsBytes();
      final dnrRes = await service.installFromCrxBytes(
        dnrBytes,
        profileId: 'p1',
      );
      expect(dnrRes.success, isTrue);
      expect(service.compiledDnrRulesFor(dnrRes.extension!.id), hasLength(4));

      // Verify MethodChannel payload alignment
      final syncCall = recordedCalls.lastWhere(
        (c) => c.method == 'syncProfileExtensions',
      );
      final args = Map<String, dynamic>.from(syncCall.arguments as Map);
      expect(args['profileId'], 'p1');
      final syncedExts = args['extensions'] as List;
      expect(syncedExts, hasLength(2));

      final syncedDnrExt = syncedExts
          .map((e) => Map<String, dynamic>.from(e as Map))
          .firstWhere((e) => e['id'] == dnrRes.extension!.id);
      // Its rules reach native as a ruleset, once, that the profile names.
      expect(syncedDnrExt.containsKey('dnrRules'), isFalse);
      final put = recordedCalls
          .where((c) => c.method == 'putDnrRulesets')
          .expand((c) => (c.arguments as Map)['rulesets'] as List)
          .map((r) => Map<String, dynamic>.from(r as Map))
          .where((r) => r['extensionId'] == dnrRes.extension!.id)
          .toList();
      expect(put, hasLength(1));
      final rules =
          jsonDecode(utf8.decode(put.single['rulesJson'] as List<int>))
              as List;
      expect(rules, hasLength(4));
      final firstRule = Map<String, dynamic>.from(rules.first as Map);
      expect(firstRule['actionType'], 'block');
      expect(firstRule.containsKey('extensionId'), isFalse);
      final named = recordedCalls.lastWhere(
        (c) => c.method == 'setProfileDnrRulesets',
      );
      expect((named.arguments as Map)['profileId'], 'p1');
      expect((named.arguments as Map)['keys'], contains(put.single['key']));

      // Verify disk extraction and asset URL resolution
      final assetUrl = service.resolveExtensionAssetUrl(
        contentRes.extension!.id,
        '/popup.html',
      );
      expect(
        assetUrl,
        'chrome-extension://${contentRes.extension!.id}/popup.html',
      );
      expect(
        service.resolveExtensionAssetUrl(
          contentRes.extension!.id,
          '../secret.txt',
        ),
        isNull,
      );

      // Verify reload from PersistenceStore on fresh ExtensionService instance
      final reloaded = ExtensionService(
        persistenceStore: store,
        platformPort: platformPort,
      );
      await reloaded.initialize();
      expect(reloaded.installedExtensions, hasLength(2));
      expect(reloaded.compiledDnrRulesFor(dnrRes.extension!.id), hasLength(4));
      await reloaded.dispose();
      await service.dispose();
    });

    test(
      'installFromCws validates ID and installs downloaded CRX bytes',
      () async {
        final crxBytes = await File('test/fixtures/e2e/valid_minimal.crx')
            .readAsBytes();
        Uri? requestedUri;

        final service = ExtensionService(
          persistenceStore: store,
          platformPort: platformPort,
          crxDownloader: (uri) async {
            requestedUri = uri;
            return crxBytes;
          },
        );

        final badIdRes = await service.installFromCws(
          extensionId: 'invalid_id',
        );
        expect(badIdRes.success, isFalse);

        const cwsId = 'cjpalhdlnbpafiamejdnhcphjbkeiagm';
        final okRes = await service.installFromCws(
          extensionId: cwsId,
          profileId: 'default',
        );
        expect(okRes.success, isTrue);
        expect(requestedUri.toString(), contains('clients2.google.com'));
        expect(requestedUri.toString(), contains(cwsId));
        await service.dispose();
      },
    );

    test('localizes the manifest at install and again at each start', () async {
      Map<String, Object?> msgs(String name, String desc) => <String, Object?>{
        'appName': <String, String>{'message': name},
        'appDesc': <String, String>{'message': desc},
      };
      final crx = fixtures.buildCrx3FromEntries(<String, List<int>>{
        'manifest.json': utf8.encode(
          jsonEncode(<String, Object?>{
            'manifest_version': 3,
            'name': '__MSG_appName__',
            'description': '__MSG_appDesc__',
            'version': '1.0.0',
            'default_locale': 'en',
          }),
        ),
        '_locales/en/messages.json': utf8.encode(
          jsonEncode(msgs('Grammar Checker', 'Checks')),
        ),
        '_locales/de/messages.json': utf8.encode(
          jsonEncode(msgs('Grammatikprüfung', 'Prüft')),
        ),
      }, keySeed: 'i18n_service');

      final service = ExtensionService(
        persistenceStore: store,
        platformPort: platformPort,
        uiLanguage: () => 'en-GB',
      );
      final res = await service.installFromCrxBytes(crx, profileId: 'default');
      expect(res.success, isTrue, reason: res.errorMessage);
      expect(res.extension!.name, 'Grammar Checker');
      expect(res.extension!.description, 'Checks');
      expect(
        service.manifestFor(res.extension!.id)!.rawJson['current_locale'],
        'en_GB',
      );
      await service.dispose();

      final german = ExtensionService(
        persistenceStore: store,
        platformPort: platformPort,
        uiLanguage: () => 'de-DE',
      );
      await german.initialize();
      expect(german.installedExtensions.single.name, 'Grammatikprüfung');
      expect(german.installedExtensions.single.description, 'Prüft');
      await german.dispose();
    });

    test('refuses a package whose localization Chrome would refuse', () async {
      final crx = fixtures.buildCrx3FromEntries(<String, List<int>>{
        'manifest.json': utf8.encode(
          jsonEncode(<String, Object?>{
            'manifest_version': 3,
            'name': '__MSG_appName__',
            'version': '1.0.0',
            'default_locale': 'en',
          }),
        ),
      }, keySeed: 'i18n_refused');
      final service = ExtensionService(
        persistenceStore: store,
        platformPort: platformPort,
        uiLanguage: () => 'en',
      );
      final res = await service.installFromCrxBytes(crx);
      expect(res.success, isFalse);
      expect(res.errorMessage, contains('_locales'));
      expect(service.installedExtensions, isEmpty);
      await service.dispose();
    });

    group('an approved Chrome Web Store install', () {
      String manifest({List<String> hosts = const <String>[]}) =>
          jsonEncode(<String, Object?>{
            'manifest_version': 3,
            'name': 'Approved',
            'version': '1.0.0',
            'permissions': <String>['storage'],
            'host_permissions': hosts,
          });
      Uint8List crx(String manifestJson, String seed) =>
          fixtures.buildCrx3FromEntries(<String, List<int>>{
            'manifest.json': utf8.encode(manifestJson),
          }, keySeed: seed);

      Future<(ExtensionService, ExtensionInstallResult)> install(
        Uint8List package,
        String id,
        String approved,
      ) async {
        final service = ExtensionService(
          persistenceStore: store,
          platformPort: platformPort,
          crxDownloader: (uri) async => package,
        );
        final result = await service.installFromCws(
          extensionId: id,
          profileId: 'default',
          approvedManifestJson: approved,
        );
        return (service, result);
      }

      test('installs a package that matches what was approved', () async {
        final approved = manifest(hosts: <String>['https://a.example/*']);
        final package = crx(approved, 'approved_ok');
        final id = Crx3Parser.parseBytes(package).extensionId;
        final (service, result) = await install(package, id, approved);
        expect(result.success, isTrue, reason: result.errorMessage);
        expect(service.installedExtensions.single.id, id);
        await service.dispose();
      });

      test('refuses a package asking for more than was approved', () async {
        final package = crx(
          manifest(hosts: <String>['<all_urls>']),
          'approved_more',
        );
        final id = Crx3Parser.parseBytes(package).extensionId;
        final (service, result) = await install(
          package,
          id,
          manifest(hosts: <String>['https://a.example/*']),
        );
        expect(result.success, isFalse);
        expect(result.errorMessage, contains('<all_urls>'));
        expect(service.installedExtensions, isEmpty);
        expect(
          Directory(p.join(tempRoot.path, 'extensions', id)).existsSync(),
          isFalse,
        );
        await service.dispose();
      });

      test('refuses a package that is a different extension', () async {
        final approved = manifest();
        final package = crx(approved, 'approved_other');
        final otherId = Crx3Parser.parseBytes(
          crx(approved, 'approved_requested'),
        ).extensionId;
        final (service, result) = await install(package, otherId, approved);
        expect(result.success, isFalse);
        expect(result.errorMessage, contains('not $otherId'));
        expect(service.installedExtensions, isEmpty);
        await service.dispose();
      });

      test('refuses a page-supplied download URL', () async {
        final service = ExtensionService(
          persistenceStore: store,
          platformPort: platformPort,
          crxDownloader: (uri) async => fail('must not download'),
        );
        final result = await service.installFromCws(
          extensionId: 'cjpalhdlnbpafiamejdnhcphjbkeiagm',
          crxUrl: 'https://evil.example/x.crx',
          approvedManifestJson: manifest(),
        );
        expect(result.success, isFalse);
        await service.dispose();
      });
    });

    test(
      'rejects negative CRX3 fixtures without crashing or persisting',
      () async {
        final service = ExtensionService(
          persistenceStore: store,
          platformPort: platformPort,
        );
        await service.initialize();

        for (final name in <String>[
          'invalid_magic.crx',
          'crx2_legacy.crx',
          'truncated_header.crx',
          'corrupt_zip.crx',
          'missing_manifest.crx',
          'malformed_manifest.crx',
          'mv2_unsupported.crx',
        ]) {
          final bytes = await File('test/fixtures/e2e/$name').readAsBytes();
          final res = await service.installFromCrxBytes(bytes);
          expect(res.success, isFalse, reason: name);
          expect(res.errorMessage, isNotEmpty, reason: name);
        }
        expect(service.installedExtensions, isEmpty);
        await service.dispose();
      },
    );

    test(
      'initialize skips persisted entry if disk manifest fails hydration',
      () async {
        final corruptDir = Directory(
          p.join(
            tempRoot.path,
            'extensions',
            'abcdefghijklmnopabcdefghijklmnop',
          ),
        );
        await corruptDir.create(recursive: true);
        await File(p.join(corruptDir.path, 'manifest.json'))
            .writeAsString('{corrupt json');

        await store.writeJson(
          ExtensionService.registryStorageKey,
          <String, dynamic>{
            'extensions': <Map<String, dynamic>>[
              ExtensionRecord(
                id: 'abcdefghijklmnopabcdefghijklmnop',
                name: 'Broken Ext',
                version: '1.0.0',
                installPath: corruptDir.path,
                installedAt: DateTime.utc(2026, 11, 30),
              ).toJson(),
            ],
          },
        );

        final service = ExtensionService(
          persistenceStore: store,
          platformPort: platformPort,
        );
        await service.initialize();
        expect(service.installedExtensions, isEmpty);
        await service.dispose();
      },
    );
  });

  group('ExtensionService per-profile controls, JS APIs, and uninstall', () {
    test('isolates enabled, pinned, fullAccess, and storage per profile', () async {
      final service = ExtensionService(
        persistenceStore: store,
        platformPort: platformPort,
        tabDelegate: _FakeTabDelegate(),
      );
      final crxBytes = await File('test/fixtures/e2e/valid_content_popup.crx')
          .readAsBytes();
      final res = await service.installFromCrxBytes(crxBytes, profileId: 'p1');
      final extId = res.extension!.id;

      // Pin on p1 only, disable on p2, revoke fullAccess on p2
      await service.setPinned(
        extensionId: extId,
        profileId: 'p1',
        pinned: true,
      );
      await service.setEnabled(
        extensionId: extId,
        profileId: 'p2',
        enabled: false,
      );
      await service.setFullAccess(
        extensionId: extId,
        profileId: 'p2',
        fullAccess: false,
      );

      expect(service.getPinnedExtensions('p1').map((e) => e.id), [extId]);
      expect(service.getPinnedExtensions('p2'), isEmpty);
      expect(service.getFullAccessExtensions('p1').map((e) => e.id), [extId]);
      expect(service.getFullAccessExtensions('p2'), isEmpty);
      expect(
        service.getActiveExtensions(
          profileId: 'p1',
          url: 'https://sarah-rogue.me',
        ),
        hasLength(1),
      );
      expect(
        service.getActiveExtensions(profileId: 'p1', url: 'rb://settings'),
        isEmpty,
      );
      expect(
        service.getActiveExtensions(
          profileId: 'p2',
          url: 'https://sarah-rogue.me',
        ),
        isEmpty,
      );

      // chrome.storage isolation between p1 (local vs sync) and disabled p2
      await service.handleJsApiCall(
        extensionId: extId,
        profileId: 'p1',
        namespace: 'storage',
        method: 'set',
        args: const <String, dynamic>{
          'area': 'local',
          'items': <String, dynamic>{'color': '#1a73e8', 'count': 1},
        },
      );
      await service.handleJsApiCall(
        extensionId: extId,
        profileId: 'p1',
        namespace: 'storage',
        method: 'set',
        args: const <String, dynamic>{
          'area': 'sync',
          'items': <String, dynamic>{'color': '#0f9d58'},
        },
      );

      final localGet = await service.handleJsApiCall(
        extensionId: extId,
        profileId: 'p1',
        namespace: 'storage',
        method: 'get',
        args: const <String, dynamic>{
          'area': 'local',
          'keys': <String>['color', 'count'],
        },
      ) as Map<String, dynamic>;
      expect(localGet, <String, dynamic>{'color': '#1a73e8', 'count': 1});

      final syncGet = await service.handleJsApiCall(
        extensionId: extId,
        profileId: 'p1',
        namespace: 'storage',
        method: 'get',
        args: const <String, dynamic>{'area': 'sync', 'keys': 'color'},
      ) as Map<String, dynamic>;
      expect(syncGet, <String, dynamic>{'color': '#0f9d58'});

      await service.handleJsApiCall(
        extensionId: extId,
        profileId: 'p1',
        namespace: 'storage',
        method: 'remove',
        args: const <String, dynamic>{'area': 'local', 'keys': 'count'},
      );
      final afterRemove = await service.handleJsApiCall(
        extensionId: extId,
        profileId: 'p1',
        namespace: 'storage',
        method: 'get',
        args: const <String, dynamic>{
          'area': 'local',
          'keys': <String, dynamic>{'color': 'red', 'count': 42},
        },
      ) as Map<String, dynamic>;
      expect(afterRemove, <String, dynamic>{'color': '#1a73e8', 'count': 42});

      // Writes at the same moment all land (LanguageTool's Pro flag was lost
      // to a concurrent set).
      await Future.wait(<Future<dynamic>>[
        for (var i = 0; i < 5; i++)
          service.handleJsApiCall(
            extensionId: extId,
            profileId: 'p1',
            namespace: 'storage',
            method: 'set',
            args: <String, dynamic>{
              'area': 'sync',
              'items': <String, dynamic>{'k$i': i},
            },
          ),
      ]);
      final concurrent = await service.handleJsApiCall(
        extensionId: extId,
        profileId: 'p1',
        namespace: 'storage',
        method: 'get',
        args: const <String, dynamic>{
          'area': 'sync',
          'keys': <String>['k0', 'k1', 'k2', 'k3', 'k4'],
        },
      ) as Map<String, dynamic>;
      expect(concurrent, <String, dynamic>{
        'k0': 0,
        'k1': 1,
        'k2': 2,
        'k3': 3,
        'k4': 4,
      });

      await service.handleJsApiCall(
        extensionId: extId,
        profileId: 'p1',
        namespace: 'storage',
        method: 'clear',
        args: const <String, dynamic>{'area': 'local'},
      );
      final afterClear = await service.handleJsApiCall(
        extensionId: extId,
        profileId: 'p1',
        namespace: 'storage',
        method: 'get',
        args: const <String, dynamic>{'area': 'local'},
      ) as Map<String, dynamic>;
      expect(afterClear, isEmpty);

      // Disabled profile p2 cannot invoke JS APIs
      await expectLater(
        service.handleJsApiCall(
          extensionId: extId,
          profileId: 'p2',
          namespace: 'storage',
          method: 'get',
        ),
        throwsStateError,
      );

      // runtime.getManifest & tabs.query / tabs.sendMessage via handleWebViewApiCall
      final fakeController = _FakeWebViewController();
      await service.handleWebViewApiCall(
        fakeController,
        ExtensionApiCallEvent(
          requestId: 'req_1',
          extensionId: extId,
          namespace: 'runtime',
          method: 'getManifest',
        ),
        profileId: 'p1',
      );
      expect(fakeController.lastRequestId, 'req_1');
      expect(
        (fakeController.lastResult as Map)['name'],
        'Rogue E2E Content & Popup',
      );

      final tabsQuery = await service.handleJsApiCall(
        extensionId: extId,
        profileId: 'p1',
        namespace: 'tabs',
        method: 'query',
        args: const <String, dynamic>{
          'queryInfo': <String, dynamic>{'active': true},
        },
      ) as List;
      expect(tabsQuery, hasLength(1));

      // Dotted storage methods (used by E2E & WebView callers) + flat tabs args
      await service.handleJsApiCall(
        extensionId: extId,
        profileId: 'p1',
        namespace: 'storage',
        method: 'local.set',
        args: const <String, dynamic>{
          'items': <String, dynamic>{'theme': 'cobalt'},
        },
      );
      final dottedGet = await service.handleJsApiCall(
        extensionId: extId,
        profileId: 'p1',
        namespace: 'storage',
        method: 'local.get',
        args: const <String, dynamic>{
          'keys': <String>['theme'],
        },
      ) as Map<String, dynamic>;
      expect(dottedGet, <String, dynamic>{'theme': 'cobalt'});

      final flatTabsQuery = await service.handleJsApiCall(
        extensionId: extId,
        profileId: 'p1',
        namespace: 'tabs',
        method: 'query',
        args: const <String, dynamic>{'active': true},
      ) as List;
      expect(flatTabsQuery, hasLength(1));

      final createdTab = await service.handleJsApiCall(
        extensionId: extId,
        profileId: 'p1',
        namespace: 'tabs',
        method: 'create',
        args: const <String, dynamic>{'url': 'https://example.org'},
      ) as Map<String, dynamic>;
      expect(createdTab['url'], 'https://example.org');

      final tabMsgResp = await service.handleJsApiCall(
        extensionId: extId,
        profileId: 'p1',
        namespace: 'tabs',
        method: 'sendMessage',
        args: const <String, dynamic>{'tabId': 1, 'message': 'PING'},
      ) as Map<String, dynamic>;
      expect(tabMsgResp['echo'], 'PING');

      final assetUrlResp = await service.handleJsApiCall(
        extensionId: extId,
        profileId: 'p1',
        namespace: 'runtime',
        method: 'getURL',
        args: const <String, dynamic>{'path': '/popup.html'},
      ) as String;
      expect(assetUrlResp, 'chrome-extension://$extId/popup.html');

      // Uninstall removes files from disk, storage keys, and invokes unregisterExtension
      final installPath = res.extension!.installPath;
      expect(await Directory(installPath).exists(), isTrue);
      await service.uninstall(extId);
      expect(service.installedExtensions, isEmpty);
      expect(await Directory(installPath).exists(), isFalse);
      expect(
        recordedCalls.any(
          (c) =>
              c.method == 'unregisterExtension' &&
              (c.arguments as Map)['extensionId'] == extId,
        ),
        isTrue,
      );

      await fakeController.dispose();
      await service.dispose();
    });

    test(
      'enforces Chrome permission semantics for chrome.storage and chrome.tabs',
      () async {
        final service = ExtensionService(
          persistenceStore: store,
          platformPort: platformPort,
          tabDelegate: _FakeTabDelegate(),
        );
        // DNR Blocker: no "tabs"/"storage" permission, host_permissions <all_urls>.
        final dnr = await service.installFromCrxBytes(
          await File('test/fixtures/e2e/valid_dnr_blocker.crx').readAsBytes(),
          profileId: 'p1',
        );
        // Content & Popup: declares "tabs" and "storage".
        final content = await service.installFromCrxBytes(
          await File('test/fixtures/e2e/valid_content_popup.crx').readAsBytes(),
          profileId: 'p1',
        );
        final dnrId = dnr.extension!.id;
        final contentId = content.extension!.id;

        Future<List<dynamic>> query(String extId) async =>
            await service.handleJsApiCall(
              extensionId: extId,
              profileId: 'p1',
              namespace: 'tabs',
              method: 'query',
              args: const <String, dynamic>{'active': true},
            ) as List<dynamic>;

        // chrome.storage is unavailable without the "storage" permission.
        await expectLater(
          service.handleJsApiCall(
            extensionId: dnrId,
            profileId: 'p1',
            namespace: 'storage',
            method: 'local.get',
            args: const <String, dynamic>{
              'keys': <String>['k'],
            },
          ),
          throwsA(isA<StateError>()),
        );

        // Host access to the tab URL exposes url without "tabs".
        expect((await query(dnrId)).single['url'], 'https://sarah-rogue.me');

        // Revoking host access redacts sensitive fields but keeps the tab.
        await service.setFullAccess(
          extensionId: dnrId,
          profileId: 'p1',
          fullAccess: false,
        );
        final redacted = (await query(dnrId)).single as Map;
        expect(redacted['id'], 1);
        expect(redacted['active'], isTrue);
        expect(redacted.containsKey('url'), isFalse);
        expect(redacted.containsKey('title'), isFalse);

        final created = await service.handleJsApiCall(
          extensionId: dnrId,
          profileId: 'p1',
          namespace: 'tabs',
          method: 'create',
          args: const <String, dynamic>{'url': 'https://example.org'},
        ) as Map;
        expect(created['id'], 99);
        expect(created.containsKey('url'), isFalse);

        // The "tabs" permission exposes url even without host access.
        await service.setFullAccess(
          extensionId: contentId,
          profileId: 'p1',
          fullAccess: false,
        );
        expect((await query(contentId)).single['url'], 'https://sarah-rogue.me');

        await service.dispose();
      },
    );

    test('binds bridge calls to the page that made them', () async {
      final service = ExtensionService(
        persistenceStore: store,
        platformPort: platformPort,
        tabDelegate: _FakeTabDelegate(),
      );
      // No content scripts at all.
      final dnrId = (await service.installFromCrxBytes(
        await File('test/fixtures/e2e/valid_dnr_blocker.crx').readAsBytes(),
        profileId: 'p1',
      )).extension!.id;
      // Content scripts on *.sarah-rogue.me (start/end) and <all_urls> (idle),
      // all excluding admin.sarah-rogue.me.
      final contentId = (await service.installFromCrxBytes(
        await File('test/fixtures/e2e/valid_content_popup.crx').readAsBytes(),
        profileId: 'p1',
      )).extension!.id;

      Future<dynamic> manifestFrom(String extId, String callerUrl) =>
          service.handleJsApiCall(
            extensionId: extId,
            profileId: 'p1',
            namespace: 'runtime',
            method: 'getManifest',
            callerUrl: callerUrl,
          );
      final notActive = throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          contains('not active on this page'),
        ),
      );

      // A page its content scripts run on, and its own extension pages.
      await manifestFrom(contentId, 'https://www.sarah-rogue.me/a');
      await manifestFrom(contentId, 'https://unrelated.test/'); // <all_urls>
      await manifestFrom(contentId, 'chrome-extension://$contentId/popup.html');

      // exclude_matches covers every script on admin.sarah-rogue.me.
      await expectLater(
        manifestFrom(contentId, 'https://admin.sarah-rogue.me/'),
        notActive,
      );
      // Another extension's page cannot act as this one.
      await expectLater(
        manifestFrom(contentId, 'chrome-extension://$dnrId/popup.html'),
        notActive,
      );
      // Internal pages and garbage never run content scripts.
      await expectLater(manifestFrom(contentId, 'rb://newtab'), notActive);
      await expectLater(manifestFrom(contentId, ''), notActive);
      // A web page cannot borrow an extension that injects nothing into it.
      await expectLater(
        manifestFrom(dnrId, 'https://www.sarah-rogue.me/a'),
        notActive,
      );
      await manifestFrom(dnrId, 'chrome-extension://$dnrId/popup.html');

      // Turning off full access withholds the <all_urls> script, so the
      // unrelated site loses access while *.sarah-rogue.me keeps it.
      await service.setFullAccess(
        extensionId: contentId,
        profileId: 'p1',
        fullAccess: false,
      );
      await expectLater(
        manifestFrom(contentId, 'https://unrelated.test/'),
        notActive,
      );
      await manifestFrom(contentId, 'https://www.sarah-rogue.me/a');

      await service.dispose();
    });

    test('narrows host-wide content scripts to the allowed sites', () async {
      final service = ExtensionService(
        persistenceStore: store,
        platformPort: platformPort,
        tabDelegate: _FakeTabDelegate(),
      );
      final contentId = (await service.installFromCrxBytes(
        await File('test/fixtures/e2e/valid_content_popup.crx').readAsBytes(),
        profileId: 'p1',
      )).extension!.id;

      List<Map<String, dynamic>> syncedScripts() {
        final call = recordedCalls.lastWhere(
          (c) => c.method == 'syncProfileExtensions',
        );
        final ext = ((call.arguments as Map)['extensions'] as List)
            .map((e) => Map<String, dynamic>.from(e as Map))
            .singleWhere((e) => e['id'] == contentId);
        return (ext['contentScripts'] as List)
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
      }

      expect(syncedScripts(), hasLength(3));
      expect(
        syncedScripts().map((s) => s['matches']),
        contains(equals(<String>['<all_urls>'])),
      );

      await service.setFullAccess(
        extensionId: contentId,
        profileId: 'p1',
        fullAccess: false,
      );
      // As in Chrome with "On specific sites": the <all_urls> script runs
      // only on the allowed sites (here the ones the extension named).
      final restricted = syncedScripts();
      expect(restricted, hasLength(3));
      for (final script in restricted) {
        expect(script['matches'], isNot(contains('<all_urls>')));
        expect(script['matches'], contains('https://*.sarah-rogue.me/*'));
        expect(script['excludeMatches'], ['https://admin.sarah-rogue.me/*']);
      }

      await service.setFullAccess(
        extensionId: contentId,
        profileId: 'p1',
        fullAccess: true,
      );
      expect(syncedScripts(), hasLength(3));

      await service.dispose();
    });
  });

  group('site access, pinning new extensions, optional permissions', () {
    Uint8List crx({
      String name = 'Sites',
      List<String> hosts = const <String>['https://*.sarah-rogue.me/*'],
      List<String> optional = const <String>[],
      List<String> optionalHosts = const <String>[],
      String seed = 'site_access',
    }) => fixtures.buildCrx3FromEntries(<String, List<int>>{
      'manifest.json': utf8.encode(
        jsonEncode(<String, Object?>{
          'manifest_version': 3,
          'name': name,
          'version': '1.0.0',
          'background': <String, Object?>{'service_worker': 'bg.js'},
          'permissions': <String>['storage'],
          'host_permissions': hosts,
          'optional_permissions': optional,
          'optional_host_permissions': optionalHosts,
        }),
      ),
      'bg.js': utf8.encode('// worker'),
    }, keySeed: seed);

    ExtensionService newService() => ExtensionService(
      persistenceStore: store,
      platformPort: platformPort,
      tabDelegate: _FakeTabDelegate(),
    );

    Future<String> install(ExtensionService service, Uint8List bytes) async =>
        (await service.installFromCrxBytes(
          bytes,
          profileId: 'p1',
        )).extension!.id;

    bool runsOn(ExtensionService service, String id, String url) => service
        .getActiveExtensions(profileId: 'p1', url: url)
        .any((e) => e.id == id);

    test(
      'defaults to what the extension asked for; on click grants per site',
      () async {
        final service = newService();
        await service.initialize();
        final id = await install(service, crx());
        final ext = service.installedExtensions.single;
        expect(ext.siteAccessFor('p1'), SiteAccess.onSpecificSites);
        expect(runsOn(service, id, 'https://a.sarah-rogue.me/x'), isTrue);

        await service.setSiteAccess(
          extensionId: id,
          profileId: 'p1',
          access: SiteAccess.onClick,
        );
        expect(
          service.installedExtensions.single.siteAccessFor('p1'),
          SiteAccess.onClick,
        );
        expect(runsOn(service, id, 'https://a.sarah-rogue.me/x'), isFalse);

        // A click lets it run on that site (origin) only, once.
        expect(
          await service.grantOnClick(
            extensionId: id,
            profileId: 'p1',
            url: 'https://a.sarah-rogue.me/page',
          ),
          isTrue,
        );
        expect(
          await service.grantOnClick(
            extensionId: id,
            profileId: 'p1',
            url: 'https://a.sarah-rogue.me/other',
          ),
          isFalse,
        );
        expect(runsOn(service, id, 'https://a.sarah-rogue.me/y'), isTrue);
        expect(runsOn(service, id, 'https://b.sarah-rogue.me/y'), isFalse);
        // Never beyond what it asked for.
        expect(
          await service.grantOnClick(
            extensionId: id,
            profileId: 'p1',
            url: 'https://elsewhere.org/',
          ),
          isFalse,
        );

        await service.setSiteAccess(
          extensionId: id,
          profileId: 'p1',
          access: SiteAccess.onSpecificSites,
          allowedSites: const <String>['https://b.sarah-rogue.me/*'],
        );
        expect(runsOn(service, id, 'https://b.sarah-rogue.me/y'), isTrue);
        expect(runsOn(service, id, 'https://c.sarah-rogue.me/y'), isFalse);
        await service.dispose();

        // Persisted.
        final restarted = newService();
        await restarted.initialize();
        expect(
          restarted.installedExtensions.single.allowedSitesFor('p1'),
          <String>['https://b.sarah-rogue.me/*'],
        );
        await restarted.dispose();
      },
    );

    test(
      'pins new extensions unless turned off, and announces installs',
      () async {
        final service = newService();
        await service.initialize();
        expect(service.pinNewExtensionsFor('p1'), isTrue);
        final announced = <String>[];
        final sub = service.newInstalls.listen((e) => announced.add(e.name));

        final first = await install(service, crx(name: 'First', seed: 'one'));
        expect(
          service.installedExtensions
              .singleWhere((e) => e.id == first)
              .isPinnedFor('p1'),
          isTrue,
        );

        await service.setPinNewExtensions('p1', false);
        final second = await install(service, crx(name: 'Second', seed: 'two'));
        expect(
          service.installedExtensions
              .singleWhere((e) => e.id == second)
              .isPinnedFor('p1'),
          isFalse,
        );
        // Reinstalling is not a new install.
        await install(service, crx(name: 'Second', seed: 'two'));
        await Future<void>.delayed(Duration.zero);
        expect(announced, <String>['First', 'Second']);

        await service.setDeveloperMode('p1', true);
        await sub.cancel();
        await service.dispose();

        final restarted = newService();
        await restarted.initialize();
        expect(restarted.pinNewExtensionsFor('p1'), isFalse);
        expect(restarted.developerModeFor('p1'), isTrue);
        expect(restarted.pinNewExtensionsFor('p2'), isTrue);
        await restarted.dispose();
      },
    );

    test(
      'permissions.request follows Chrome: declared, prompted, persisted',
      () async {
        final service = newService();
        await service.initialize();
        final id = await install(
          service,
          crx(
            optional: const <String>['tabs'],
            optionalHosts: const <String>['https://*.example.org/*'],
          ),
        );
        Future<dynamic> call(
          String method,
          Map<String, dynamic> perms, {
          ExtensionService? on,
        }) => (on ?? service).handleJsApiCall(
          extensionId: id,
          profileId: 'p1',
          namespace: 'permissions',
          method: method,
          args: <String, dynamic>{
            'args': <Object?>[perms],
          },
          callerUrl: 'chrome-extension://$id/popup.html',
        );
        const wanted = <String, dynamic>{
          'permissions': <String>['tabs'],
          'origins': <String>['https://*.example.org/*'],
        };

        expect(await call('contains', wanted), isFalse);
        // Not from the worker: Chrome needs a user gesture.
        await expectLater(
          service.handleBackgroundApiCall(
            extensionId: id,
            profileId: 'p1',
            namespace: 'permissions',
            method: 'request',
            args: <String, dynamic>{
              'args': <Object?>[wanted],
            },
          ),
          throwsA(
            isA<ExtensionApiException>().having(
              (e) => e.message,
              'message',
              contains('user gesture'),
            ),
          ),
        );
        // Only what the manifest declared.
        await expectLater(
          call('request', <String, dynamic>{
            'permissions': <String>['bookmarks'],
          }),
          throwsA(
            isA<ExtensionApiException>().having(
              (e) => e.message,
              'message',
              'Only permissions specified in the manifest may be requested.',
            ),
          ),
        );

        // No prompt available, then denied.
        expect(await call('request', wanted), isFalse);
        List<String>? shown;
        service.permissionPrompt = (ext, warnings) async {
          shown = warnings;
          return false;
        };
        expect(await call('request', wanted), isFalse);
        expect(shown, isNotEmpty);
        expect(await call('contains', wanted), isFalse);

        service.permissionPrompt = (_, _) async => true;
        recordedCalls.clear();
        expect(await call('request', wanted), isTrue);
        expect(await call('contains', wanted), isTrue);
        final added = recordedCalls.singleWhere(
          (c) =>
              c.method == 'fireBackgroundEvent' &&
              (c.arguments as Map)['name'] == 'permissions.onAdded',
        );
        expect(jsonDecode((added.arguments as Map)['argsJson'] as String), [
          <String, Object?>{
            'permissions': <String>['tabs'],
            'origins': <String>['https://*.example.org/*'],
          },
        ]);
        // Granted already: no second prompt.
        service.permissionPrompt = (_, _) async => fail('prompted again');
        expect(await call('request', wanted), isTrue);
        await service.dispose();

        final restarted = newService();
        await restarted.initialize();
        expect(await call('contains', wanted, on: restarted), isTrue);
        await expectLater(
          call('remove', <String, dynamic>{
            'permissions': <String>['storage'],
          }, on: restarted),
          throwsA(isA<ExtensionApiException>()),
        );
        expect(await call('remove', wanted, on: restarted), isTrue);
        expect(await call('contains', wanted, on: restarted), isFalse);
        await restarted.dispose();
      },
    );
  });

  group('background service workers', () {
    const channel = MethodChannel(kExtensionsMethodChannel);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    Uint8List workerCrx({
      String version = '1.0.0',
      List<String> permissions = const <String>['storage', 'alarms'],
      List<String> hosts = const <String>['https://*.sarah-rogue.me/*'],
      String seed = 'bg_worker',
    }) => fixtures.buildCrx3FromEntries(<String, List<int>>{
      'manifest.json': utf8.encode(
        jsonEncode(<String, Object?>{
          'manifest_version': 3,
          'name': 'Worker',
          'version': version,
          'background': <String, Object?>{
            'service_worker': 'bg.js',
            'type': 'module',
          },
          'options_page': 'options.html',
          'icons': <String, String>{'128': 'i128.png', '16': 'i16.png'},
          'permissions': permissions,
          'host_permissions': hosts,
        }),
      ),
      'bg.js': utf8.encode('// worker'),
    }, keySeed: seed);

    Map<String, Object?> lastSyncedExtension(String profileId) {
      final call = recordedCalls.lastWhere(
        (c) =>
            c.method == 'syncProfileExtensions' &&
            (c.arguments as Map)['profileId'] == profileId,
      );
      final args = call.arguments as Map;
      expect(args['hostBackgrounds'], isTrue);
      return Map<String, Object?>.from(
        (args['extensions'] as List).single as Map,
      );
    }

    List<Object?> eventsIn(Map<String, Object?> ext) =>
        (ext['backgroundEvents'] as List? ?? const <Object?>[])
            .map(
              (e) => <Object?>[
                (e as Map)['name'],
                jsonDecode(e['argsJson'] as String),
              ],
            )
            .toList();

    test(
      'runtime.onInstalled once per profile, then onStartup on restart',
      () async {
        final service = ExtensionService(
          persistenceStore: store,
          platformPort: platformPort,
        );
        await service.initialize();
        final res = await service.installFromCrxBytes(
          workerCrx(),
          profileId: 'default',
        );
        expect(res.success, isTrue, reason: res.errorMessage);
        expect(eventsIn(lastSyncedExtension('default')), <Object?>[
          <Object?>[
            'runtime.onInstalled',
            <Object?>[
              <String, Object?>{'reason': 'install'},
            ],
          ],
        ]);
        await service.syncNative('default');
        expect(eventsIn(lastSyncedExtension('default')), isEmpty);

        final update = await service.installFromCrxBytes(
          workerCrx(version: '1.1.0'),
          profileId: 'default',
        );
        expect(update.success, isTrue, reason: update.errorMessage);
        expect(eventsIn(lastSyncedExtension('default')), <Object?>[
          <Object?>[
            'runtime.onInstalled',
            <Object?>[
              <String, Object?>{'reason': 'update', 'previousVersion': '1.0.0'},
            ],
          ],
        ]);
        await service.dispose();

        final restarted = ExtensionService(
          persistenceStore: store,
          platformPort: platformPort,
        );
        await restarted.initialize();
        await restarted.syncNative('default');
        expect(eventsIn(lastSyncedExtension('default')), <Object?>[
          <Object?>['runtime.onStartup', <Object?>[]],
        ]);
        await restarted.syncNative('default');
        expect(eventsIn(lastSyncedExtension('default')), isEmpty);
        await restarted.dispose();
      },
    );

    test(
      'a web app engine neither runs workers nor takes their events',
      () async {
        final service = ExtensionService(
          persistenceStore: store,
          platformPort: platformPort,
          hostBackgrounds: false,
        );
        await service.initialize();
        await service.installFromCrxBytes(workerCrx(), profileId: 'default');
        final call = recordedCalls.lastWhere(
          (c) => c.method == 'syncProfileExtensions',
        );
        final args = call.arguments as Map;
        expect(args['hostBackgrounds'], isFalse);
        expect(
          ((args['extensions'] as List).single as Map).containsKey(
            'backgroundEvents',
          ),
          isFalse,
        );
        await service.dispose();
      },
    );

    group('runtime.sendMessage to the worker', () {
      late ExtensionService service;
      late String extId;
      Map<String, Object?>? nativeReply;
      MethodCall? dispatched;

      setUp(() async {
        nativeReply = null;
        dispatched = null;
        messenger.setMockMethodCallHandler(channel, (call) async {
          recordedCalls.add(call);
          if (call.method == 'dispatchBackgroundMessage') {
            dispatched = call;
            return nativeReply;
          }
          return true;
        });
        service = ExtensionService(
          persistenceStore: store,
          platformPort: platformPort,
          tabDelegate: _FakeTabDelegate(),
        );
        await service.initialize();
        extId = (await service.installFromCrxBytes(
          workerCrx(),
          profileId: 'p1',
        )).extension!.id;
      });

      tearDown(() => service.dispose());

      Future<Object?> send({String? tabId, String? url, int frameId = 0}) =>
          service.handleJsApiCall(
            extensionId: extId,
            profileId: 'p1',
            namespace: 'runtime',
            method: 'sendMessage',
            args: <String, dynamic>{
              'targetExtensionId': extId,
              'message': <String, Object?>{'type': 'check', 'n': 1},
            },
            callerUrl: url ?? 'chrome-extension://$extId/popup.html',
            callerTabId: tabId,
            callerFrameId: frameId,
          );

      test('an extension page in a frame of a tab names its frame', () async {
        nativeReply = <String, Object?>{'kind': 'response', 'valueJson': '1'};
        await send(
          tabId: 'tab-a',
          url: 'chrome-extension://$extId/zapper-ui.html',
          frameId: 3,
        );
        final sender = jsonDecode(
          (dispatched!.arguments as Map)['senderJson'] as String,
        ) as Map;
        expect(sender['frameId'], 3);
        expect((sender['tab'] as Map)['appTabId'], 'tab-a');
      });

      test(
        'delivers the message with Chrome\'s sender and returns the answer',
        () async {
          nativeReply = <String, Object?>{
            'kind': 'response',
            'valueJson': '{"ok":true}',
          };
          expect(await send(tabId: 'tab-a'), <String, Object?>{'ok': true});
          final args = dispatched!.arguments as Map;
          expect(args['profileId'], 'p1');
          expect(args['extensionId'], extId);
          expect(jsonDecode(args['messageJson'] as String), <String, Object?>{
            'type': 'check',
            'n': 1,
          });
          expect(jsonDecode(args['senderJson'] as String), <String, Object?>{
            'id': extId,
            'url': 'chrome-extension://$extId/popup.html',
            'origin': 'chrome-extension://$extId',
            'tab': <String, Object?>{
              'id': 7,
              'appTabId': 'tab-a',
              'url': 'https://sarah-rogue.me/',
            },
            'frameId': 0,
            'documentLifecycle': 'active',
          });
        },
      );

      test('reports Chrome\'s errors when nobody answers or listens', () async {
        nativeReply = <String, Object?>{'kind': 'noResponse'};
        await expectLater(
          send(),
          throwsA(
            isA<ExtensionApiException>().having(
              (e) => e.message,
              'message',
              'The message port closed before a response was received.',
            ),
          ),
        );
        nativeReply = <String, Object?>{'kind': 'noReceiver'};
        await expectLater(
          send(),
          throwsA(
            isA<ExtensionApiException>().having(
              (e) => e.message,
              'message',
              'Could not establish connection. Receiving end does not exist.',
            ),
          ),
        );
        nativeReply = <String, Object?>{'kind': 'error', 'message': 'boom'};
        await expectLater(
          send(),
          throwsA(
            isA<ExtensionApiException>().having(
              (e) => e.message,
              'message',
              'boom',
            ),
          ),
        );
      });

      test(
        'a worker does not receive its own messages, nor another\'s',
        () async {
          await expectLater(
            service.handleBackgroundApiCall(
              extensionId: extId,
              profileId: 'p1',
              namespace: 'runtime',
              method: 'sendMessage',
              args: <String, dynamic>{'message': 1},
            ),
            throwsA(isA<ExtensionApiException>()),
          );
          await expectLater(
            service.handleJsApiCall(
              extensionId: extId,
              profileId: 'p1',
              namespace: 'runtime',
              method: 'sendMessage',
              args: <String, dynamic>{
                'targetExtensionId': 'a' * 32,
                'message': 1,
              },
            ),
            throwsA(isA<ExtensionApiException>()),
          );
          expect(dispatched, isNull);
        },
      );
    });

    group('APIs a worker calls', () {
      late ExtensionService service;
      late _FakeTabDelegate tabs;
      late String extId;

      setUp(() async {
        tabs = _FakeTabDelegate();
        service = ExtensionService(
          persistenceStore: store,
          platformPort: platformPort,
          tabDelegate: tabs,
        );
        await service.initialize();
        extId = (await service.installFromCrxBytes(
          workerCrx(),
          profileId: 'p1',
        )).extension!.id;
      });

      tearDown(() => service.dispose());

      Future<Object?> call(String ns, String method, [List<Object?>? args]) =>
          service.handleBackgroundApiCall(
            extensionId: extId,
            profileId: 'p1',
            namespace: ns,
            method: method,
            args: <String, dynamic>{'args': args ?? <Object?>[]},
          );

      test(
        'tabs.reload and tabs.getZoomSettings, for a tab or the active one',
        () async {
          final page = _FakeWebViewController();
          tabs.tabController = page;
          await call('tabs', 'reload');
          await call('tabs', 'reload', <Object?>[
            1,
            <String, Object?>{'bypassCache': false},
          ]);
          expect(page.reloads, 2);
          // bypassCache skips the cache, as Ctrl+Shift+R; the properties
          // may come without a tab ID, as Chrome allows.
          await call('tabs', 'reload', <Object?>[
            1,
            <String, Object?>{'bypassCache': true},
          ]);
          await call('tabs', 'reload', <Object?>[
            <String, Object?>{'bypassCache': true},
          ]);
          expect(page.bypassingReloads, 2);
          expect(page.reloads, 2);
          const defaults = <String, Object?>{
            'mode': 'automatic',
            'scope': 'per-origin',
            'defaultZoomFactor': 1,
          };
          expect(await call('tabs', 'getZoomSettings'), defaults);
          expect(await call('tabs', 'getZoomSettings', <Object?>[1]), defaults);
          for (final method in <String>['reload', 'getZoomSettings']) {
            await expectLater(
              call('tabs', method, <Object?>[5]),
              throwsA(
                isA<ExtensionApiException>().having(
                  (e) => e.message,
                  'message',
                  'No tab with id: 5.',
                ),
              ),
            );
          }
          expect(page.reloads, 2);
        },
      );

      test('come through the native channel, errors and all', () async {
        Future<Object?> viaChannel(String method, String argsJson) async {
          final completer = Completer<ByteData?>();
          await messenger.handlePlatformMessage(
            kExtensionsMethodChannel,
            const StandardMethodCodec().encodeMethodCall(
              MethodCall('onBackgroundApiCall', <String, Object?>{
                'profileId': 'p1',
                'extensionId': extId,
                'pageUrl':
                    'chrome-extension://$extId/_generated_background_page.html',
                'namespace': 'runtime',
                'method': method,
                'argsJson': argsJson,
              }),
            ),
            completer.complete,
          );
          return const StandardMethodCodec().decodeEnvelope(
            (await completer.future)!,
          );
        }

        expect(
          await viaChannel('getPlatformInfo', '{"args":[]}'),
          <String, Object?>{
            'os': 'linux',
            'arch': 'x86-64',
            'nacl_arch': 'x86-64',
          },
        );
        await expectLater(
          viaChannel('setUninstallURL', '{"args":["ftp://x.test/"]}'),
          throwsA(
            isA<PlatformException>().having(
              (e) => e.message,
              'message',
              'Invalid URL: "ftp://x.test/".',
            ),
          ),
        );
      });

      test('errors a worker reports are kept for its Errors view', () async {
        Future<void> report(String id, String message) async {
          final completer = Completer<ByteData?>();
          await messenger.handlePlatformMessage(
            kExtensionsMethodChannel,
            const StandardMethodCodec().encodeMethodCall(
              MethodCall('onExtensionError', <String, Object?>{
                'profileId': 'p1',
                'extensionId': id,
                'message': message,
                'source': 'chrome-extension://$id/bg.js',
                'line': 7,
                'context':
                    'chrome-extension://$id/_generated_background_page.html',
              }),
            ),
            completer.complete,
          );
          await completer.future;
        }

        await report(extId, 'Uncaught TypeError: x is not a function');
        // Nothing is kept for an extension that isn't installed.
        await report('abcdefghijklmnopabcdefghijklmnop', 'stray');
        final errors = service.errorLog.errorsFor(extId);
        expect(errors.single.message, 'Uncaught TypeError: x is not a function');
        expect(errors.single.source, 'chrome-extension://$extId/bg.js');
        expect(errors.single.line, 7);
        expect(
          service.errorLog.errorsFor('abcdefghijklmnopabcdefghijklmnop'),
          isEmpty,
        );

        for (var i = 0; i < ExtensionErrorLog.maxPerExtension + 5; i++) {
          await report(extId, 'e$i');
        }
        final kept = service.errorLog.errorsFor(extId);
        expect(kept.length, ExtensionErrorLog.maxPerExtension);
        expect(kept.last.message, 'e${ExtensionErrorLog.maxPerExtension + 4}');

        await service.uninstall(extId);
        expect(service.errorLog.errorsFor(extId), isEmpty);
      });

      test('exist only with the permission Chrome requires', () async {
        await expectLater(
          call('contextMenus', 'removeAll'),
          throwsA(isA<ExtensionApiException>()),
        );
        await expectLater(
          call('cookies', 'getAll', <Object?>[<String, Object?>{}]),
          throwsA(isA<ExtensionApiException>()),
        );
        expect(await call('alarms', 'getAll'), isEmpty);
      });

      test('alarms follow Chrome\'s rules', () async {
        await expectLater(
          call('alarms', 'create', <Object?>[
            'x',
            <String, Object?>{'when': 1, 'delayInMinutes': 1},
          ]),
          throwsA(
            isA<ExtensionApiException>().having(
              (e) => e.message,
              'message',
              'Cannot set both when and delayInMinutes.',
            ),
          ),
        );
        await expectLater(
          call('alarms', 'create', <Object?>[<String, Object?>{}]),
          throwsA(isA<ExtensionApiException>()),
        );
        final before = DateTime.now().millisecondsSinceEpoch;
        await call('alarms', 'create', <Object?>[
          <String, Object?>{'periodInMinutes': 0.1},
        ]);
        final alarm = await call('alarms', 'get') as Map;
        expect(alarm['name'], '');
        expect(alarm['periodInMinutes'], 0.5);
        expect(
          alarm['scheduledTime'] as num,
          greaterThanOrEqualTo(before + 30000),
        );
        expect(await call('alarms', 'clear', <Object?>['']), isTrue);
        expect(await call('alarms', 'clear', <Object?>['']), isFalse);
        expect(await call('alarms', 'get', <Object?>['']), isNull);
      });

      test('management, permissions, storage areas and tabs', () async {
        final self = await call('management', 'getSelf') as Map;
        expect(self['id'], extId);
        expect(self['installType'], 'normal');
        expect(self['optionsUrl'], 'chrome-extension://$extId/options.html');
        expect((self['icons'] as List).map((i) => (i as Map)['size']), <int>[
          16,
          128,
        ]);

        expect(
          await call('permissions', 'contains', <Object?>[
            <String, Object?>{
              'permissions': <String>['storage'],
              'origins': <String>['https://docs.sarah-rogue.me/*'],
            },
          ]),
          isTrue,
        );
        expect(
          await call('permissions', 'contains', <Object?>[
            <String, Object?>{
              'origins': <String>['https://example.org/*'],
            },
          ]),
          isFalse,
        );
        await expectLater(
          call('permissions', 'remove', <Object?>[
            <String, Object?>{
              'permissions': <String>['storage'],
            },
          ]),
          throwsA(
            isA<ExtensionApiException>().having(
              (e) => e.message,
              'message',
              'You cannot remove required permissions.',
            ),
          ),
        );

        Future<Object?> storage(String method, Map<String, Object?> args) =>
            service.handleBackgroundApiCall(
              extensionId: extId,
              profileId: 'p1',
              namespace: 'storage',
              method: method,
              args: args,
            );
        await storage('set', <String, Object?>{
          'area': 'session',
          'items': <String, Object?>{'k': 1},
        });
        expect(
          await storage('get', <String, Object?>{'area': 'session'}),
          <String, Object?>{'k': 1},
        );
        expect(
          await storage('get', <String, Object?>{'area': 'local'}),
          isEmpty,
        );
        expect(
          await storage('get', <String, Object?>{'area': 'managed'}),
          isEmpty,
        );
        await expectLater(
          storage('set', <String, Object?>{
            'area': 'managed',
            'items': <String, Object?>{'k': 1},
          }),
          throwsA(isA<ExtensionApiException>()),
        );

        expect(await call('tabs', 'remove', <Object?>[1]), isNull);
        expect(tabs.removed, <int>[1]);
        await expectLater(
          call('tabs', 'remove', <Object?>[42]),
          throwsA(
            isA<ExtensionApiException>().having(
              (e) => e.message,
              'message',
              'No tab with id: 42.',
            ),
          ),
        );
        expect((await call('tabs', 'get', <Object?>[1]) as Map)['id'], 1);

        await expectLater(
          call('tabs', 'captureVisibleTab'),
          throwsA(
            isA<ExtensionApiException>().having(
              (e) => e.message,
              'message',
              'chrome.tabs.captureVisibleTab is not supported yet in Rogue '
                  'Browser.',
            ),
          ),
        );
      });

      test('the uninstall URL opens once the extension is gone', () async {
        await call('runtime', 'setUninstallURL', <Object?>[
          'https://sarah-rogue.me/bye',
        ]);
        final opened = <Map<String, dynamic>>[];
        final service2 = ExtensionService(
          persistenceStore: store,
          platformPort: platformPort,
          tabDelegate: _RecordingTabDelegate(opened),
        );
        await service2.initialize();
        await service2.uninstall(extId);
        expect(opened.single['url'], 'https://sarah-rogue.me/bye');
        expect(
          await store.listKeys(prefix: 'ext_uninstall_url_$extId'),
          isEmpty,
        );
        await service2.dispose();
      });
    });
  });

  group('chrome.declarativeNetRequest', () {
    Map<String, Object?> block(int id, String filter) => <String, Object?>{
      'id': id,
      'action': <String, Object?>{'type': 'block'},
      'condition': <String, Object?>{'urlFilter': filter},
    };

    Uint8List crx() => fixtures.buildCrx3FromEntries(<String, List<int>>{
      'manifest.json': utf8.encode(
        jsonEncode(<String, Object?>{
          'manifest_version': 3,
          'name': 'Blocker',
          'version': '1.0.0',
          'background': <String, Object?>{'service_worker': 'bg.js'},
          'permissions': <String>['declarativeNetRequest'],
          'declarative_net_request': <String, Object?>{
            'rule_resources': <Object?>[
              <String, Object?>{'id': 'on', 'enabled': true, 'path': 'on.json'},
              <String, Object?>{
                'id': 'ads',
                'enabled': false,
                'path': 'ads.json',
              },
            ],
          },
        }),
      ),
      'bg.js': utf8.encode('// worker'),
      'on.json': utf8.encode(jsonEncode(<Object?>[block(1, '||on.test^')])),
      'ads.json': utf8.encode(
        jsonEncode(<Object?>[
          block(1, '||ads.sarah-rogue.me^'),
          block(2, '/banner-ad.'),
          block(3, '||tracker.test^'),
        ]),
      ),
    }, keySeed: 'dnr_runtime');

    late ExtensionService service;
    late String id;

    Future<void> start() async {
      service = ExtensionService(
        persistenceStore: store,
        platformPort: platformPort,
        tabDelegate: _FakeTabDelegate(),
      );
      await service.initialize();
    }

    setUp(() async {
      await start();
      id = (await service.installFromCrxBytes(
        crx(),
        profileId: 'p1',
      )).extension!.id;
    });

    tearDown(() => service.dispose());

    Future<Object?> dnr(String method, [Object? options]) =>
        service.handleBackgroundApiCall(
          extensionId: id,
          profileId: 'p1',
          namespace: 'declarativeNetRequest',
          method: method,
          args: <String, dynamic>{
            'args': <Object?>[?options],
          },
        );

    Matcher chromeError(String message) => throwsA(
      isA<ExtensionApiException>().having((e) => e.message, 'message', message),
    );

    /// The rules native has for p1, by ruleset kind, as their ids.
    Map<String, List<int>> nativeRules() {
      final sets = <String, String>{};
      for (final c in recordedCalls.where(
        (c) => c.method == 'putDnrRulesets',
      )) {
        for (final r in (c.arguments as Map)['rulesets'] as List) {
          sets[(r as Map)['key'] as String] = utf8.decode(
            r['rulesJson'] as List<int>,
          );
        }
      }
      final keys =
          (recordedCalls
                      .lastWhere((c) => c.method == 'setProfileDnrRulesets')
                      .arguments
                  as Map)['keys']
              as List;
      return <String, List<int>>{
        for (final k in keys.cast<String>())
          k.split('|').sublist(1, 3).join(':'): <int>[
            for (final r in jsonDecode(sets[k]!) as List)
              (r as Map)['id'] as int,
          ],
      };
    }

    test('static rulesets: enabled, disabled, counted and kept', () async {
      expect(await dnr('getEnabledRulesets'), <String>['on']);
      expect(await dnr('getAvailableStaticRuleCount'), 330000 - 1);
      expect(nativeRules(), <String, List<int>>{
        's:on': <int>[1],
      });

      await expectLater(
        dnr('updateEnabledRulesets', <String, Object?>{
          'enableRulesetIds': <String>['nope'],
        }),
        chromeError('Invalid ruleset id: nope.'),
      );
      // Enabling wins over disabling the same ruleset.
      await dnr('updateEnabledRulesets', <String, Object?>{
        'enableRulesetIds': <String>['ads'],
        'disableRulesetIds': <String>['on', 'ads'],
      });
      expect(await dnr('getEnabledRulesets'), <String>['ads']);
      expect(await dnr('getAvailableStaticRuleCount'), 330000 - 3);
      expect(nativeRules(), <String, List<int>>{
        's:ads': <int>[1, 2, 3],
      });

      // Disabling wins over enabling the same rule.
      await dnr('updateStaticRules', <String, Object?>{
        'rulesetId': 'ads',
        'disableRuleIds': <int>[2, 3],
        'enableRuleIds': <int>[3],
      });
      expect(
        await dnr('getDisabledRuleIds', <String, Object?>{'rulesetId': 'ads'}),
        <int>[2, 3],
      );
      expect(nativeRules(), <String, List<int>>{
        's:ads': <int>[1],
      });
      await dnr('updateStaticRules', <String, Object?>{
        'rulesetId': 'ads',
        'enableRuleIds': <int>[2],
      });
      expect(nativeRules(), <String, List<int>>{
        's:ads': <int>[1, 2],
      });
      await expectLater(
        dnr('updateStaticRules', <String, Object?>{'rulesetId': 'x'}),
        chromeError('Invalid ruleset id: x.'),
      );

      // All of it survives a restart.
      await service.dispose();
      await start();
      await service.syncNative('p1');
      expect(await dnr('getEnabledRulesets'), <String>['ads']);
      expect(
        await dnr('getDisabledRuleIds', <String, Object?>{'rulesetId': 'ads'}),
        <int>[3],
      );
      expect(nativeRules(), <String, List<int>>{
        's:ads': <int>[1, 2],
      });
    });

    test('calls changing the same rules wait for each other', () async {
      // Malwarebytes turns its protections off and on together: each call
      // must see what the one before it left.
      await Future.wait(<Future<Object?>>[
        dnr('updateEnabledRulesets', <String, Object?>{
          'disableRulesetIds': <String>['on'],
        }),
        dnr('updateEnabledRulesets', <String, Object?>{
          'enableRulesetIds': <String>['ads'],
        }),
      ]);
      expect(await dnr('getEnabledRulesets'), <String>['ads']);
      await Future.wait(<Future<Object?>>[
        dnr('updateEnabledRulesets', <String, Object?>{
          'enableRulesetIds': <String>['on'],
        }),
        dnr('updateEnabledRulesets', <String, Object?>{
          'disableRulesetIds': <String>['ads'],
        }),
      ]);
      expect(await dnr('getEnabledRulesets'), <String>['on']);

      await Future.wait(<Future<Object?>>[
        dnr('updateDynamicRules', <String, Object?>{
          'addRules': <Object?>[block(20, '||a.test^')],
        }),
        dnr('updateDynamicRules', <String, Object?>{
          'addRules': <Object?>[block(21, '||b.test^')],
        }),
        dnr('updateSessionRules', <String, Object?>{
          'addRules': <Object?>[block(22, '||c.test^')],
        }),
      ]);
      expect(nativeRules(), <String, List<int>>{
        's:on': <int>[1],
        'd:p1': <int>[20, 21],
        'x:p1': <int>[22],
      });
      // One failing call doesn't stop the next.
      final failed = dnr('updateEnabledRulesets', <String, Object?>{
        'enableRulesetIds': <String>['nope'],
      });
      final next = dnr('updateEnabledRulesets', <String, Object?>{
        'enableRulesetIds': <String>['ads'],
      });
      await expectLater(failed, chromeError('Invalid ruleset id: nope.'));
      await next;
      expect(await dnr('getEnabledRulesets'), <String>['on', 'ads']);
    });

    test('dynamic rules are kept; session rules are not', () async {
      await dnr('updateDynamicRules', <String, Object?>{
        'addRules': <Object?>[block(10, '||a.test^'), block(11, '||b.test^')],
      });
      await dnr('updateSessionRules', <String, Object?>{
        'addRules': <Object?>[block(10, '||c.test^')],
      });
      expect(nativeRules(), <String, List<int>>{
        's:on': <int>[1],
        'd:p1': <int>[10, 11],
        'x:p1': <int>[10],
      });
      expect(
        await dnr('getDynamicRules', <String, Object?>{
          'ruleIds': <int>[11],
        }),
        <Object?>[block(11, '||b.test^')],
      );

      await expectLater(
        dnr('updateDynamicRules', <String, Object?>{
          'addRules': <Object?>[block(11, '||d.test^')],
        }),
        chromeError('Rule with id 11 does not have a unique ID.'),
      );
      await expectLater(
        dnr('updateDynamicRules', <String, Object?>{
          'addRules': <Object?>[block(0, '||d.test^')],
        }),
        chromeError(
          'Rule with id 0 has an invalid value for id key. This should be '
          'greater than or equal to 1.',
        ),
      );
      await expectLater(
        dnr('updateDynamicRules', <String, Object?>{
          'addRules': <Object?>[
            <String, Object?>{
              ...block(12, '||d.test^'),
              'condition': <String, Object?>{
                'urlFilter': '||d.test^',
                'tabIds': <int>[1],
              },
            },
          ],
        }),
        chromeError(
          'Rule with id 12 specifies a value for "tabIds" or "excludedTabIds" '
          'key. These are only supported for session-scoped rules.',
        ),
      );
      // A failed call changes nothing; removing and adding happen together.
      await dnr('updateDynamicRules', <String, Object?>{
        'removeRuleIds': <int>[10, 99],
        'addRules': <Object?>[block(10, '||e.test^')],
      });
      expect(await dnr('getDynamicRules'), <Object?>[
        block(11, '||b.test^'),
        block(10, '||e.test^'),
      ]);

      await service.dispose();
      await start();
      expect(await dnr('getDynamicRules'), hasLength(2));
      expect(await dnr('getSessionRules'), isEmpty);

      await service.uninstall(id);
      await start();
      id = (await service.installFromCrxBytes(
        crx(),
        profileId: 'p1',
      )).extension!.id;
      expect(await dnr('getDynamicRules'), isEmpty);
    });

    test('isRegexSupported and setExtensionActionOptions', () async {
      expect(
        await dnr('isRegexSupported', <String, Object?>{
          'regex': r'^https?://a\.test/',
        }),
        <String, Object?>{'isSupported': true},
      );
      expect(
        await dnr('isRegexSupported', <String, Object?>{'regex': '(unclosed'}),
        <String, Object?>{'isSupported': false, 'reason': 'syntaxError'},
      );
      await expectLater(
        dnr('setExtensionActionOptions', <String, Object?>{
          'tabUpdate': <String, Object?>{'tabId': 1, 'increment': 1},
        }),
        chromeError(
          'Cannot increment action count unless displaying action count as '
          'badge text.',
        ),
      );
      await dnr('setExtensionActionOptions', <String, Object?>{
        'displayActionCountAsBadgeText': true,
      });
    });
  });

  group('chrome.webRequest', () {
    Uint8List crx({
      List<String> hosts = const <String>['https://sarah-rogue.me/*'],
      String seed = 'web_request',
    }) => fixtures.buildCrx3FromEntries(<String, List<int>>{
      'manifest.json': utf8.encode(
        jsonEncode(<String, Object?>{
          'manifest_version': 3,
          'name': 'Watcher',
          'version': '1.0.0',
          'background': <String, Object?>{'service_worker': 'bg.js'},
          'permissions': <String>['webRequest'],
          'host_permissions': hosts,
        }),
      ),
      'bg.js': utf8.encode('// worker'),
    }, keySeed: seed);

    late ExtensionService service;
    late String id;

    Future<void> setUpService({
      List<String> hosts = const <String>['https://sarah-rogue.me/*'],
    }) async {
      service = ExtensionService(
        persistenceStore: store,
        platformPort: platformPort,
        tabDelegate: _FakeTabDelegate(),
      );
      await service.initialize();
      id = (await service.installFromCrxBytes(
        crx(hosts: hosts),
        profileId: 'p1',
      )).extension!.id;
    }

    Future<Object?> listen(String method, List<Object?> args) =>
        service.handleBackgroundApiCall(
          extensionId: id,
          profileId: 'p1',
          namespace: 'webRequest',
          method: method,
          args: <String, dynamic>{'args': args},
        );

    Future<void> nativeSends(List<Map<String, Object?>> events) async {
      final completer = Completer<ByteData?>();
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            kExtensionsMethodChannel,
            const StandardMethodCodec().encodeMethodCall(
              MethodCall('onWebRequestEvents', <String, Object?>{
                'profileId': 'p1',
                'events': events,
              }),
            ),
            completer.complete,
          );
      await completer.future;
    }

    List<Object?> observed() =>
        (recordedCalls
                    .lastWhere((c) => c.method == 'setWebRequestObserved')
                    .arguments
                as Map)['events']
            as List<Object?>;

    List<Object?> delivered() {
      final call = recordedCalls.lastWhere(
        (c) => c.method == 'fireBackgroundEvent',
      );
      final a = call.arguments as Map;
      expect(a['name'], 'webRequest.__batch');
      expect(a['extensionId'], id);
      return (jsonDecode(a['argsJson'] as String) as List).single as List;
    }

    Map<String, Object?> event(
      String name,
      String url, {
      String type = 'main_frame',
      Map<String, Object?> extra = const <String, Object?>{},
    }) => <String, Object?>{
      'name': name,
      'appTabId': 'app-tab',
      'details': <String, Object?>{
        'requestId': '1',
        'url': url,
        'type': type,
        ...extra,
      },
    };

    test(
      'delivers what matches each listener, where it has host access',
      () async {
        await setUpService();
        await listen('addListener', <Object?>[
          'doc1',
          1,
          'onBeforeRequest',
          <String, Object?>{
            'urls': <String>['<all_urls>'],
            'types': <String>['main_frame'],
          },
          <String>['requestHeaders'],
        ]);
        await listen('addListener', <Object?>[
          'doc1',
          2,
          'onErrorOccurred',
          <String, Object?>{
            'urls': <String>['https://*/*'],
            'tabId': 7,
          },
        ]);
        await listen('addListener', <Object?>[
          'doc1',
          3,
          'onCompleted',
          <String, Object?>{
            'urls': <String>['https://*/*'],
            'tabId': 8,
          },
        ]);
        expect(observed(), <String>[
          'onBeforeRequest',
          'onCompleted',
          'onErrorOccurred',
        ]);

        recordedCalls.clear();
        final headers = <Map<String, String>>[
          <String, String>{'name': 'Accept', 'value': 'text/html'},
        ];
        await nativeSends(<Map<String, Object?>>[
          event(
            'onBeforeRequest',
            'https://sarah-rogue.me/',
            extra: <String, Object?>{
              'requestHeaders': headers,
              'responseHeaders': headers,
            },
          ),
          event(
            'onBeforeRequest',
            'https://sarah-rogue.me/i.png',
            type: 'image',
          ),
          event('onErrorOccurred', 'https://other.test/x', type: 'script'),
          event(
            'onErrorOccurred',
            'https://sarah-rogue.me/ad.js',
            type: 'script',
            extra: <String, Object?>{'error': 'net::ERR_BLOCKED_BY_CLIENT'},
          ),
          event('onCompleted', 'https://sarah-rogue.me/'),
        ]);
        expect(delivered(), <Object?>[
          <Object?>[
            1,
            <String, Object?>{
              'requestId': '1',
              'url': 'https://sarah-rogue.me/',
              'type': 'main_frame',
              'requestHeaders': headers,
              'tabId': 7,
            },
          ],
          <Object?>[
            2,
            <String, Object?>{
              'requestId': '1',
              'url': 'https://sarah-rogue.me/ad.js',
              'type': 'script',
              'error': 'net::ERR_BLOCKED_BY_CLIENT',
              'tabId': 7,
            },
          ],
        ]);
        expect(
          recordedCalls.where((c) => c.method == 'fireBackgroundEvent'),
          hasLength(1),
        );
        await service.dispose();
      },
    );

    test('a new background page replaces the old one\'s listeners', () async {
      await setUpService();
      await listen('addListener', <Object?>[
        'doc1',
        1,
        'onBeforeRequest',
        <String, Object?>{
          'urls': <String>['<all_urls>'],
        },
      ]);
      await listen('addListener', <Object?>[
        'doc2',
        1,
        'onCompleted',
        <String, Object?>{
          'urls': <String>['<all_urls>'],
        },
      ]);
      expect(observed(), <String>['onCompleted']);
      await listen('removeListener', <Object?>['doc2', 1]);
      expect(observed(), isEmpty);

      await listen('addListener', <Object?>[
        'doc2',
        2,
        'onCompleted',
        <String, Object?>{
          'urls': <String>['<all_urls>'],
        },
      ]);
      await service.uninstall(id);
      expect(observed(), isEmpty);
      await service.dispose();
    });

    test("refuses what Chrome refuses, with Chrome's errors", () async {
      await setUpService();
      await expectLater(
        listen('addListener', <Object?>[
          'doc1',
          1,
          'onCompleted',
          <String, Object?>{
            'urls': <String>['not a pattern'],
          },
        ]),
        throwsA(
          isA<ExtensionApiException>().having(
            (e) => e.message,
            'message',
            "'not a pattern' is not a valid URL pattern.",
          ),
        ),
      );
      await service.dispose();

      await setUpService(hosts: const <String>[]);
      await expectLater(
        listen('addListener', <Object?>[
          'doc1',
          1,
          'onCompleted',
          <String, Object?>{
            'urls': <String>['<all_urls>'],
          },
        ]),
        throwsA(
          isA<ExtensionApiException>().having(
            (e) => e.message,
            'message',
            'You need to request host permissions in the manifest file in '
                'order to be notified about requests from the webRequest API.',
          ),
        ),
      );
      expect(
        recordedCalls.where((c) => c.method == 'setWebRequestObserved'),
        isEmpty,
      );
      await service.dispose();
    });
  });

  group('chrome.scripting', () {
    Uint8List crx({
      List<String> permissions = const <String>['scripting'],
      List<String> hosts = const <String>['https://sarah-rogue.me/*'],
    }) => fixtures.buildCrx3FromEntries(<String, List<int>>{
      'manifest.json': utf8.encode(
        jsonEncode(<String, Object?>{
          'manifest_version': 3,
          'name': 'Scripter',
          'version': '1.0.0',
          'background': <String, Object?>{'service_worker': 'bg.js'},
          'permissions': permissions,
          'host_permissions': hosts,
        }),
      ),
      'bg.js': utf8.encode('// worker'),
      'main.js': utf8.encode('window.mainRan = true;'),
      'iso.js': utf8.encode('chrome.runtime.id;'),
      'look.css': utf8.encode('body { color: red; }'),
    }, keySeed: 'scripting');

    late _FakeWebViewController tab;

    Future<(ExtensionService, String)> setUpService({
      List<String> permissions = const <String>['scripting'],
      List<String> hosts = const <String>['https://sarah-rogue.me/*'],
    }) async {
      tab = _FakeWebViewController();
      final service = ExtensionService(
        persistenceStore: store,
        platformPort: platformPort,
        tabDelegate: _FakeTabDelegate()..tabController = tab,
      );
      await service.initialize();
      final id = (await service.installFromCrxBytes(
        crx(permissions: permissions, hosts: hosts),
        profileId: 'p1',
      )).extension!.id;
      return (service, id);
    }

    Future<dynamic> execute(
      ExtensionService service,
      String id,
      Map<String, dynamic> injection,
    ) => service.handleJsApiCall(
      extensionId: id,
      profileId: 'p1',
      namespace: 'scripting',
      method: 'executeScript',
      args: <String, dynamic>{
        'args': <dynamic>[injection],
      },
    );

    Matcher apiError(String message) => throwsA(
      isA<ExtensionApiException>().having((e) => e.message, 'message', message),
    );

    test(
      'runs files or a function in the tab and answers its result',
      () async {
        final (service, id) = await setUpService();

        tab.executeResult = '{"ok":true}';
        final fromFiles = await execute(service, id, <String, dynamic>{
          'target': <String, dynamic>{
            'tabId': 1,
            'frameIds': <int>[0],
          },
          'files': <String>['inject.js'],
          'world': 'ISOLATED',
        }) as List;
        expect(tab.executedScripts.single, <String, dynamic>{
          'extensionId': id,
          'files': <String>['inject.js'],
          'func': null,
          'args': '[]',
          'world': 'ISOLATED',
        });
        final frame = fromFiles.single as Map<String, dynamic>;
        expect(frame['frameId'], 0);
        expect(frame['result'], <String, dynamic>{'ok': true});
        expect(frame['documentId'], matches(RegExp(r'^[0-9A-F]{32}$')));

        tab.executeResult = '3';
        final fromFunc = await execute(service, id, <String, dynamic>{
          'target': <String, dynamic>{'tabId': 1},
          'func': '(a, b) => a + b',
          'args': <int>[1, 2],
          'world': 'MAIN',
        }) as List;
        expect(tab.executedScripts.last['func'], '(a, b) => a + b');
        expect(tab.executedScripts.last['args'], '[1,2]');
        expect(tab.executedScripts.last['world'], 'MAIN');
        // The same page keeps its document id.
        expect((fromFunc.single as Map)['documentId'], frame['documentId']);
        expect((fromFunc.single as Map)['result'], 3);

        // A script that threw: Chrome answers without a result.
        tab.executeResult = null;
        final threw = await execute(service, id, <String, dynamic>{
          'target': <String, dynamic>{'tabId': 1},
          'files': <String>['inject.js'],
        }) as List;
        expect((threw.single as Map).containsKey('result'), isFalse);

        tab.executeError = "Could not load file: 'missing.js'.";
        await expectLater(
          execute(service, id, <String, dynamic>{
            'target': <String, dynamic>{'tabId': 1},
            'files': <String>['missing.js'],
          }),
          apiError("Could not load file: 'missing.js'."),
        );
        await service.dispose();
      },
    );

    test("refuses what Chrome refuses, with Chrome's errors", () async {
      final (service, id) = await setUpService();
      Future<dynamic> run(Map<String, dynamic> injection) =>
          execute(service, id, injection);
      const target = <String, dynamic>{'tabId': 1};

      await expectLater(
        run(<String, dynamic>{'target': target}),
        apiError("Exactly one of 'func' and 'files' must be specified"),
      );
      await expectLater(
        run(<String, dynamic>{
          'target': target,
          'files': <String>['a.js'],
          'func': '() => 1',
        }),
        apiError("Exactly one of 'func' and 'files' must be specified"),
      );
      await expectLater(
        run(<String, dynamic>{
          'target': target,
          'files': <String>['a.js'],
          'args': <int>[1],
        }),
        apiError("'args' may not be used with file injections."),
      );
      await expectLater(
        run(<String, dynamic>{
          'target': target,
          'func': '() => 1',
          'function': '() => 2',
        }),
        apiError(
          "Both 'func' and 'function' were specified. "
          "Only 'func' should be used.",
        ),
      );
      await expectLater(
        run(<String, dynamic>{
          'target': <String, dynamic>{
            'tabId': 1,
            'allFrames': true,
            'frameIds': <int>[0],
          },
          'func': '() => 1',
        }),
        apiError(
          "Cannot specify 'allFrames' if either 'frameIds' or 'documentIds' "
          'is specified.',
        ),
      );
      await expectLater(
        run(<String, dynamic>{
          'target': <String, dynamic>{
            'tabId': 1,
            'frameIds': <int>[4],
          },
          'func': '() => 1',
        }),
        apiError('No frame with id 4 in tab with id 1'),
      );
      await expectLater(
        run(<String, dynamic>{
          'target': <String, dynamic>{'tabId': 9},
          'func': '() => 1',
        }),
        apiError('No tab with id: 9'),
      );
      expect(tab.executedScripts, isEmpty);
      await service.dispose();
    });

    test('insertCSS and removeCSS reach the tab', () async {
      final (service, id) = await setUpService();
      Future<dynamic> css(String method, Map<String, dynamic> injection) =>
          service.handleJsApiCall(
            extensionId: id,
            profileId: 'p1',
            namespace: 'scripting',
            method: method,
            args: <String, dynamic>{
              'args': <dynamic>[injection],
            },
          );
      const target = <String, dynamic>{'tabId': 1};

      await css('insertCSS', <String, dynamic>{
        'target': target,
        'css': 'p { margin: 0 }',
        'origin': 'USER',
      });
      await css('removeCSS', <String, dynamic>{
        'target': target,
        'files': <String>['look.css'],
      });
      expect(tab.injectedCss, <Map<String, dynamic>>[
        <String, dynamic>{
          'extensionId': id,
          'files': <String>[],
          'css': 'p { margin: 0 }',
          'origin': 'USER',
          'remove': false,
        },
        <String, dynamic>{
          'extensionId': id,
          'files': <String>['look.css'],
          'css': null,
          'origin': 'AUTHOR',
          'remove': true,
        },
      ]);
      await expectLater(
        css('insertCSS', <String, dynamic>{'target': target}),
        apiError("Exactly one of 'css' and 'files' must be specified."),
      );
      await expectLater(
        css('insertCSS', <String, dynamic>{
          'target': <String, dynamic>{'tabId': 9},
          'css': 'p {}',
        }),
        apiError('No tab with id: 9'),
      );
      expect(tab.injectedCss, hasLength(2));
      await service.dispose();
    });

    group('dynamic content scripts', () {
      Future<dynamic> call(
        ExtensionService service,
        String id,
        String method, [
        Object? arg,
      ]) => service.handleJsApiCall(
        extensionId: id,
        profileId: 'p1',
        namespace: 'scripting',
        method: method,
        args: <String, dynamic>{
          'args': <dynamic>[?arg],
        },
      );

      List<Map<String, dynamic>> synced(String id) {
        final sync = recordedCalls.lastWhere(
          (c) => c.method == 'syncProfileExtensions',
        );
        final ext = ((sync.arguments as Map)['extensions'] as List)
            .map((e) => Map<String, dynamic>.from(e as Map))
            .singleWhere((e) => e['id'] == id);
        return (ext['contentScripts'] as List)
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
      }

      test('register, get, update and unregister, as Chrome', () async {
        final (service, id) = await setUpService(
          hosts: const <String>['https://sarah-rogue.me/*'],
        );
        await call(service, id, 'registerContentScripts', <dynamic>[
          <String, dynamic>{
            'id': 'main',
            'js': <String>['main.js'],
            'matches': <String>['https://*/*'],
            'world': 'MAIN',
            'runAt': 'document_start',
            'allFrames': true,
          },
          <String, dynamic>{
            'id': 'iso',
            'js': <String>['iso.js'],
            'css': <String>['look.css'],
            'matches': <String>['https://sarah-rogue.me/*'],
            'persistAcrossSessions': false,
          },
        ]);

        final registered =
            await call(service, id, 'getRegisteredContentScripts') as List;
        expect(registered, <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 'main',
            'matches': <String>['https://*/*'],
            'js': <String>['main.js'],
            'allFrames': true,
            'matchOriginAsFallback': false,
            'runAt': 'document_start',
            'world': 'MAIN',
            'persistAcrossSessions': true,
          },
          <String, dynamic>{
            'id': 'iso',
            'matches': <String>['https://sarah-rogue.me/*'],
            'js': <String>['iso.js'],
            'css': <String>['look.css'],
            'allFrames': false,
            'matchOriginAsFallback': false,
            'runAt': 'document_idle',
            'world': 'ISOLATED',
            'persistAcrossSessions': false,
          },
        ]);
        expect(
          await call(
            service,
            id,
            'getRegisteredContentScripts',
            <String, dynamic>{
              'ids': <String>['iso', 'nope'],
            },
          ),
          hasLength(1),
        );

        // Native gets them, limited to where the extension has host access.
        expect(synced(id), <Map<String, dynamic>>[
          <String, dynamic>{
            'matches': <String>['https://sarah-rogue.me/*'],
            'excludeMatches': <String>[],
            'jsFiles': <String>['main.js'],
            'cssFiles': <String>[],
            'runAt': 'document_start',
            'allFrames': true,
            'world': 'MAIN',
          },
          <String, dynamic>{
            'matches': <String>['https://sarah-rogue.me/*'],
            'excludeMatches': <String>[],
            'jsFiles': <String>['iso.js'],
            'cssFiles': <String>['look.css'],
            'runAt': 'document_idle',
            'allFrames': false,
            'world': 'ISOLATED',
          },
        ]);

        await call(service, id, 'updateContentScripts', <dynamic>[
          <String, dynamic>{'id': 'main', 'runAt': 'document_end'},
        ]);
        final updated =
            await call(service, id, 'getRegisteredContentScripts') as List;
        expect((updated.first as Map)['runAt'], 'document_end');
        expect((updated.first as Map)['world'], 'MAIN');

        // Only the ones that persist across sessions are kept.
        final restarted = ExtensionService(
          persistenceStore: store,
          platformPort: platformPort,
          tabDelegate: _FakeTabDelegate(),
        );
        await restarted.initialize();
        expect(
          (await call(restarted, id, 'getRegisteredContentScripts') as List)
              .map((s) => (s as Map)['id']),
          <String>['main'],
        );
        await restarted.dispose();

        await call(service, id, 'unregisterContentScripts', <String, dynamic>{
          'ids': <String>['main'],
        });
        expect(
          (await call(service, id, 'getRegisteredContentScripts') as List).map(
            (s) => (s as Map)['id'],
          ),
          <String>['iso'],
        );
        await call(service, id, 'unregisterContentScripts');
        expect(await call(service, id, 'getRegisteredContentScripts'), isEmpty);
        expect(synced(id), isEmpty);
        await service.dispose();
      });

      test("refuses what Chrome refuses, with Chrome's errors", () async {
        final (service, id) = await setUpService();
        Future<dynamic> register(Map<String, dynamic> script) =>
            call(service, id, 'registerContentScripts', <dynamic>[script]);

        await register(<String, dynamic>{
          'id': 'a',
          'js': <String>['iso.js'],
          'matches': <String>['https://*/*'],
        });
        await expectLater(
          register(<String, dynamic>{
            'id': 'a',
            'js': <String>['iso.js'],
            'matches': <String>['https://*/*'],
          }),
          apiError("Duplicate script ID 'a'"),
        );
        await expectLater(
          register(<String, dynamic>{
            'id': '_x',
            'js': <String>['iso.js'],
            'matches': <String>['https://*/*'],
          }),
          apiError("Script's ID '_x' must not start with '_'"),
        );
        await expectLater(
          register(<String, dynamic>{
            'id': 'b',
            'js': <String>['iso.js'],
          }),
          apiError("Script with ID 'b' must specify 'matches'."),
        );
        await expectLater(
          register(<String, dynamic>{
            'id': 'b',
            'matches': <String>['https://*/*'],
          }),
          apiError(
            "Script with ID 'b' must specify at least one js or css file.",
          ),
        );
        await expectLater(
          register(<String, dynamic>{
            'id': 'b',
            'js': <String>['missing.js'],
            'matches': <String>['https://*/*'],
          }),
          apiError("Could not load file: 'missing.js'."),
        );
        await expectLater(
          register(<String, dynamic>{
            'id': 'b',
            'js': <String>['../escape.js'],
            'matches': <String>['https://*/*'],
          }),
          apiError("Could not load file: '../escape.js'."),
        );
        await expectLater(
          call(service, id, 'updateContentScripts', <dynamic>[
            <String, dynamic>{'id': 'zzz', 'runAt': 'document_end'},
          ]),
          apiError("Nonexistent script ID 'zzz'"),
        );
        await expectLater(
          call(service, id, 'unregisterContentScripts', <String, dynamic>{
            'ids': <String>['zzz'],
          }),
          apiError("Nonexistent script ID 'zzz'"),
        );
        // Nothing half-registered.
        expect(
          (await call(service, id, 'getRegisteredContentScripts') as List).map(
            (s) => (s as Map)['id'],
          ),
          <String>['a'],
        );
        await service.dispose();
      });

      test('go away with the extension', () async {
        final (service, id) = await setUpService();
        await call(service, id, 'registerContentScripts', <dynamic>[
          <String, dynamic>{
            'id': 'a',
            'js': <String>['iso.js'],
            'matches': <String>['https://*/*'],
          },
        ]);
        await service.uninstall(id);
        final saved = await store.readJson(
          ExtensionService.dynamicScriptsStorageKey,
        );
        expect(saved, isEmpty);
        await service.dispose();
      });
    });

    test('needs host access to the page', () async {
      final (service, id) = await setUpService(
        hosts: const <String>['https://other.example/*'],
      );
      await expectLater(
        execute(service, id, <String, dynamic>{
          'target': <String, dynamic>{'tabId': 1},
          'func': '() => 1',
        }),
        apiError(
          'Cannot access contents of the page. Extension manifest must '
          'request permission to access the respective host.',
        ),
      );
      await service.dispose();

      // With "tabs", Chrome names the page.
      final (withTabs, id2) = await setUpService(
        permissions: const <String>['scripting', 'tabs'],
        hosts: const <String>['https://other.example/*'],
      );
      await expectLater(
        execute(withTabs, id2, <String, dynamic>{
          'target': <String, dynamic>{'tabId': 1},
          'func': '() => 1',
        }),
        apiError(
          'Cannot access contents of url "https://sarah-rogue.me". Extension '
          'manifest must request permission to access this host.',
        ),
      );
      expect(tab.executedScripts, isEmpty);
      await withTabs.dispose();
    });
  });

  group('chrome.contextMenus in the page menu', () {
    late ExtensionService service;
    late String id;

    setUp(() async {
      service = ExtensionService(
        persistenceStore: store,
        platformPort: platformPort,
        tabDelegate: _FakeTabDelegate(),
      );
      await service.initialize();
      id = (await service.installFromCrxBytes(
        fixtures.buildCrx3FromEntries(<String, List<int>>{
          'manifest.json': utf8.encode(
            jsonEncode(<String, Object?>{
              'manifest_version': 3,
              'name': 'Menus',
              'version': '1.0.0',
              'icons': <String, String>{'16': 'icon.png'},
              'background': <String, Object?>{'service_worker': 'bg.js'},
              'permissions': <String>['contextMenus'],
            }),
          ),
          'bg.js': utf8.encode('// worker'),
          'icon.png': <int>[0x89, 0x50, 0x4e, 0x47],
        }, keySeed: 'context_menus'),
        profileId: 'p1',
      )).extension!.id;
    });

    Future<Object?> menus(String method, [List<Object?> args = const []]) =>
        service.handleBackgroundApiCall(
          extensionId: id,
          profileId: 'p1',
          namespace: 'contextMenus',
          method: method,
          args: <String, dynamic>{'args': args},
        );

    List<Map<String, Object?>> nativeItems() {
      final a =
          recordedCalls
                  .lastWhere((c) => c.method == 'setContextMenuItems')
                  .arguments
              as Map;
      expect(a['profileId'], 'p1');
      return (jsonDecode(a['itemsJson'] as String) as List)
          .cast<Map<String, Object?>>();
    }

    Map<String, Object?> clicked() {
      final a =
          recordedCalls
                  .lastWhere((c) => c.method == 'fireBackgroundEvent')
                  .arguments
              as Map;
      expect(a['name'], 'contextMenus.onClicked');
      final args = jsonDecode(a['argsJson'] as String) as List;
      expect((args[1] as Map)['id'], 7);
      return (args[0] as Map).cast<String, Object?>();
    }

    test('native gets the items as they change', () async {
      await menus('create', <Object?>[
        <String, Object?>{'id': 'top', 'title': 'Top'},
      ]);
      await menus('create', <Object?>[
        <String, Object?>{
          'id': 5,
          'parentId': 'top',
          'title': 'Look up "%s"',
          'contexts': <String>['selection'],
          'documentUrlPatterns': <String>['https://sarah-rogue.me/*'],
        },
      ]);
      final icon = nativeItems().first['iconFile']! as String;
      expect(p.basename(icon), 'icon.png');
      expect(File(icon).existsSync(), isTrue);
      expect(
        nativeItems().map(
          (i) => Map<String, Object?>.of(i)..remove('iconFile'),
        ),
        <Map<String, Object?>>[
          <String, Object?>{
            'extensionId': id,
            'key': 'top',
            'parentKey': null,
            'title': 'Top',
            'type': 'normal',
            'contexts': <String>['page'],
            'enabled': true,
            'visible': true,
            'checked': false,
            'documentUrlPatterns': <String>[],
          },
          <String, Object?>{
            'extensionId': id,
            'key': '5',
            'parentKey': 'top',
            'title': 'Look up "%s"',
            'type': 'normal',
            'contexts': <String>['selection'],
            'enabled': true,
            'visible': true,
            'checked': false,
            'documentUrlPatterns': <String>['https://sarah-rogue.me/*'],
          },
        ],
      );

      await menus('update', <Object?>[
        'top',
        <String, Object?>{'visible': false},
      ]);
      expect(nativeItems().first['visible'], isFalse);
      await menus('remove', <Object?>[5]);
      expect(nativeItems().map((i) => i['key']), <String>['top']);

      await service.uninstall(id);
      expect(nativeItems(), isEmpty);
    });

    test('a click fires onClicked as Chrome does', () async {
      await menus('create', <Object?>[
        <String, Object?>{
          'id': 9,
          'title': 'Check',
          'contexts': <String>['selection'],
        },
      ]);
      await service.clickPageMenuItem(
        extensionId: id,
        profileId: 'p1',
        itemKey: '9',
        appTabId: 'app-tab',
        pageUrl: 'https://sarah-rogue.me/',
        selectionText: 'welcome',
      );
      expect(clicked(), <String, Object?>{
        'menuItemId': 9,
        'pageUrl': 'https://sarah-rogue.me/',
        'selectionText': 'welcome',
        'editable': false,
        'frameId': 0,
      });

      // A disabled item does nothing.
      recordedCalls.clear();
      await menus('update', <Object?>[
        9,
        <String, Object?>{'enabled': false},
      ]);
      await service.clickPageMenuItem(
        extensionId: id,
        profileId: 'p1',
        itemKey: '9',
        appTabId: 'app-tab',
      );
      expect(
        recordedCalls.where((c) => c.method == 'fireBackgroundEvent'),
        isEmpty,
      );
    });

    test('checkbox and radio items change state as in Chrome', () async {
      await menus('create', <Object?>[
        <String, Object?>{'id': 'box', 'type': 'checkbox', 'title': 'Box'},
      ]);
      for (final r in <String>['r1', 'r2', 'r3']) {
        await menus('create', <Object?>[
          <String, Object?>{
            'id': r,
            'type': 'radio',
            'title': r,
            'checked': r == 'r1',
          },
        ]);
      }
      Future<void> click(String key) => service.clickPageMenuItem(
        extensionId: id,
        profileId: 'p1',
        itemKey: key,
        appTabId: 'app-tab',
        editable: true,
      );

      await click('box');
      expect(clicked(), containsPair('wasChecked', false));
      expect(clicked(), containsPair('checked', true));
      expect(clicked(), containsPair('editable', true));
      await click('box');
      expect(clicked(), containsPair('checked', false));

      await click('r3');
      expect(clicked(), containsPair('wasChecked', false));
      expect(clicked(), containsPair('checked', true));
      expect(
        <String, Object?>{
          for (final i in nativeItems()) '${i['key']}': i['checked'],
        },
        <String, Object?>{'box': false, 'r1': false, 'r2': false, 'r3': true},
      );
    });
  });

  group('chrome.action', () {
    Uint8List crx({List<String> permissions = const <String>[]}) =>
        fixtures.buildCrx3FromEntries(<String, List<int>>{
          'manifest.json': utf8.encode(
            jsonEncode(<String, Object?>{
              'manifest_version': 3,
              'name': 'Badger',
              'version': '1.0.0',
              'background': <String, Object?>{'service_worker': 'bg.js'},
              'action': <String, Object?>{'default_popup': 'popup.html'},
              'permissions': <String>['declarativeNetRequest', ...permissions],
            }),
          ),
          'bg.js': utf8.encode('// worker'),
          'popup.html': utf8.encode('<p>popup</p>'),
          'other.html': utf8.encode('<p>other</p>'),
        }, keySeed: 'action_api');

    late ExtensionService service;
    late ExtensionRecord ext;

    Future<void> install({List<String> permissions = const <String>[]}) async {
      service = ExtensionService(
        persistenceStore: store,
        platformPort: platformPort,
        tabDelegate: _FakeTabDelegate()
          ..tabController = _FakeWebViewController(),
      );
      await service.initialize();
      ext = (await service.installFromCrxBytes(
        crx(permissions: permissions),
        profileId: 'p1',
      )).extension!;
    }

    tearDown(() => service.dispose());

    Future<Object?> call(String namespace, String method, [Object? arg]) =>
        service.handleBackgroundApiCall(
          extensionId: ext.id,
          profileId: 'p1',
          namespace: namespace,
          method: method,
          args: <String, dynamic>{
            'args': <Object?>[?arg],
          },
        );
    Future<Object?> action(String method, [Object? arg]) =>
        call('action', method, arg);

    Matcher chromeError(String message) => throwsA(
      isA<ExtensionApiException>().having((e) => e.message, 'message', message),
    );

    ExtensionActionView onTab1() => service.actionView(ext, 'p1', 'tab-1');
    ExtensionActionView onOtherTab() => service.actionView(ext, 'p1', 'tab-2');

    Future<void> nativeCounts(int count) async {
      final completer = Completer<ByteData?>();
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            kExtensionsMethodChannel,
            const StandardMethodCodec().encodeMethodCall(
              MethodCall('onDnrActionCounts', <String, Object?>{
                'updates': <Object?>[
                  <String, Object?>{
                    'profileId': 'p1',
                    'appTabId': 'tab-1',
                    'extensionId': ext.id,
                    'count': count,
                  },
                ],
              }),
            ),
            completer.complete,
          );
      await completer.future;
    }

    test('badge text, colors and title: a tab\'s own value wins and goes '
        'with a new page, with Chrome\'s errors', () async {
      await install();
      expect(await action('getTitle'), 'Badger');
      expect(await action('getBadgeText'), '');
      expect(await action('getBadgeBackgroundColor'), <int>[0, 0, 0, 0]);

      await action('setBadgeText', <String, Object?>{'text': 'ALL'});
      await action('setBadgeText', <String, Object?>{'text': '7', 'tabId': 1});
      await action('setBadgeBackgroundColor', <String, Object?>{
        'color': '#f00',
      });
      await action('setBadgeTextColor', <String, Object?>{
        'color': <int>[0, 0, 255, 255],
        'tabId': 1,
      });
      await action('setTitle', <String, Object?>{
        'title': 'Tab one',
        'tabId': 1,
      });

      expect(await action('getBadgeText', <String, Object?>{'tabId': 1}), '7');
      expect(await action('getBadgeText'), 'ALL');
      expect(
        await action('getBadgeBackgroundColor', <String, Object?>{'tabId': 1}),
        <int>[255, 0, 0, 255],
      );
      expect(onTab1().badgeText, '7');
      expect(onTab1().badgeTextColor, 0xFF0000FF);
      expect(onTab1().title, 'Tab one');
      expect(onOtherTab().badgeText, 'ALL');
      expect(onOtherTab().title, 'Badger');

      // Chrome's GetValue: a null text clears the tab's own value.
      await action('setBadgeText', <String, Object?>{'tabId': 1});
      expect(onTab1().badgeText, 'ALL');
      await action('setBadgeText', <String, Object?>{'text': '9', 'tabId': 1});

      service.onTabNewPage('tab-1');
      expect(onTab1().badgeText, 'ALL');
      expect(onTab1().title, 'Badger');
      expect(onTab1().badgeBackground, 0xFFFF0000);

      await expectLater(
        action('setBadgeText', <String, Object?>{'text': 'x', 'tabId': 5}),
        chromeError('No tab with id: 5.'),
      );
      await expectLater(
        action('setBadgeText', <String, Object?>{'text': 'x' * 101}),
        chromeError(
          'Badge text size is 101 bytes which exceeds the limit of 100 bytes.',
        ),
      );
      await expectLater(
        action('setBadgeBackgroundColor', <String, Object?>{'color': 'nope'}),
        chromeError('The color specification could not be parsed.'),
      );
      await expectLater(
        action('setBadgeTextColor', <String, Object?>{
          'color': <int>[1, 2, 3, 0],
        }),
        chromeError('The color specification could not be parsed.'),
      );
    });

    test('popup, enable and icon', () async {
      await install();
      expect(
        await action('getPopup'),
        'chrome-extension://${ext.id}/popup.html',
      );
      await action('setPopup', <String, Object?>{'popup': '', 'tabId': 1});
      expect(await action('getPopup', <String, Object?>{'tabId': 1}), '');
      expect(onTab1().popupPath, isNull);
      expect(onOtherTab().popupPath, 'popup.html');
      await action('setPopup', <String, Object?>{'popup': '/other.html'});
      expect(onOtherTab().popupPath, 'other.html');
      await expectLater(
        action('setPopup', <String, Object?>{
          'popup': 'https://sarah-rogue.me/',
        }),
        chromeError(
          'The specified popup path is invalid. Ensure it is a path to a '
          'file in this extension.',
        ),
      );

      await action('disable', 1);
      expect(await action('isEnabled', 1), isFalse);
      expect(await action('isEnabled'), isTrue);
      expect(onTab1().enabled, isFalse);

      final png = base64Encode(<int>[0x89, 0x50, 0x4E, 0x47, 1, 2, 3]);
      await action('setIcon', <String, Object?>{
        'imageData': <String, Object?>{
          '16': 'data:image/png;base64,AAAA',
          '32': 'data:image/png;base64,$png',
        },
      });
      expect(onOtherTab().icon, base64Decode(png));
      await expectLater(
        action('setIcon', <String, Object?>{
          'imageData': <String, Object?>{'16': 'not an image'},
        }),
        chromeError('Icon invalid.'),
      );

      // openPopup: there is no popup on a tab where the action is disabled.
      var opened = 0;
      service.actionPopupOpener = (_, _) async {
        opened++;
        return true;
      };
      await action('enable', 1);
      await action('setPopup', <String, Object?>{
        'popup': 'popup.html',
        'tabId': 1,
      });
      await action('openPopup');
      expect(opened, 1);
      await action('setPopup', <String, Object?>{'popup': '', 'tabId': 1});
      await expectLater(
        action('openPopup'),
        chromeError('Extension does not have a popup on the active tab.'),
      );
    });

    test('DNR action count as the badge, as Chrome shows it', () async {
      await install();
      await nativeCounts(3);
      // Counted, but not shown until the extension asks.
      expect(onTab1().badgeText, '');

      await action('setBadgeText', <String, Object?>{
        'text': 'mine',
        'tabId': 1,
      });
      await call(
        'declarativeNetRequest',
        'setExtensionActionOptions',
        <String, Object?>{'displayActionCountAsBadgeText': true},
      );
      // Turning it on replaces tabs' own text with their counts.
      expect(onTab1().badgeText, '3');
      expect(onOtherTab().badgeText, '');
      // Without declarativeNetRequestFeedback, the count is hidden.
      expect(
        await action('getBadgeText', <String, Object?>{'tabId': 1}),
        '<<declarativeNetRequestActionCount>>',
      );

      await nativeCounts(5);
      expect(onTab1().badgeText, '5');
      await call(
        'declarativeNetRequest',
        'setExtensionActionOptions',
        <String, Object?>{
          'tabUpdate': <String, Object?>{'tabId': 1, 'increment': -2},
        },
      );
      expect(onTab1().badgeText, '3');
      await expectLater(
        call(
          'declarativeNetRequest',
          'setExtensionActionOptions',
          <String, Object?>{
            'tabUpdate': <String, Object?>{'tabId': 4, 'increment': 1},
          },
        ),
        chromeError('No tab with id: 4.'),
      );

      // A tab's own text wins again once set.
      await action('setBadgeText', <String, Object?>{'text': 'x', 'tabId': 1});
      expect(onTab1().badgeText, 'x');

      await call(
        'declarativeNetRequest',
        'setExtensionActionOptions',
        <String, Object?>{'displayActionCountAsBadgeText': false},
      );
      await expectLater(
        call(
          'declarativeNetRequest',
          'setExtensionActionOptions',
          <String, Object?>{
            'tabUpdate': <String, Object?>{'tabId': 1, 'increment': 1},
          },
        ),
        chromeError(
          'Cannot increment action count unless displaying action count as '
          'badge text.',
        ),
      );
      service.onTabNewPage('tab-1', closed: true);
      expect(service.actions.dnrCount('p1', ext.id, 1), 0);
    });

    test(
      'with declarativeNetRequestFeedback, getBadgeText reads the count',
      () async {
        await install(permissions: <String>['declarativeNetRequestFeedback']);
        await call(
          'declarativeNetRequest',
          'setExtensionActionOptions',
          <String, Object?>{'displayActionCountAsBadgeText': true},
        );
        await nativeCounts(2);
        expect(
          await action('getBadgeText', <String, Object?>{'tabId': 1}),
          '2',
        );
      },
    );
  });
}

class _RecordingTabDelegate extends _FakeTabDelegate {
  _RecordingTabDelegate(this.opened);

  final List<Map<String, dynamic>> opened;

  @override
  Future<Map<String, dynamic>> createTab(
    String profileId,
    Map<String, dynamic> createProperties,
  ) async {
    opened.add(createProperties);
    return super.createTab(profileId, createProperties);
  }
}
