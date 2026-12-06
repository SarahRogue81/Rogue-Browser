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
  }) async =>
      true;

  @override
  Future<bool> pinShortcut({
    required String id,
    required String label,
    required String url,
    required String profileId,
    bool openAsWindow = false,
    Uint8List? iconPngBytes,
  }) async =>
      true;

  @override
  Future<void> setFullscreen(bool enabled) async {}

  @override
  Future<bool> shareUrl({required String url, String? title}) async => true;
}

class _FakeTabDelegate implements ExtensionTabDelegate {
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
        'url': 'https://example.com',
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
    return <String, dynamic>{
      'id': tabId ?? 1,
      ...updateProperties,
    };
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
  ) async =>
      null;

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
  Future<void> printPage({String? jobName}) async {}

  @override
  Future<void> reload() async {}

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

      final dnrBytes = await File(
        'test/fixtures/e2e/valid_dnr_blocker.crx',
      ).readAsBytes();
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
      expect(syncedDnrExt['dnrRules'], hasLength(4));
      final firstRule =
          Map<String, dynamic>.from((syncedDnrExt['dnrRules'] as List).first as Map);
      expect(firstRule['compiledUrlRegex'], isNotNull);
      expect(firstRule['actionType'], 'block');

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

    test('installFromCws validates ID and installs downloaded CRX bytes', () async {
      final crxBytes = await File(
        'test/fixtures/e2e/valid_minimal.crx',
      ).readAsBytes();
      Uri? requestedUri;

      final service = ExtensionService(
        persistenceStore: store,
        platformPort: platformPort,
        crxDownloader: (uri) async {
          requestedUri = uri;
          return crxBytes;
        },
      );

      final badIdRes = await service.installFromCws(extensionId: 'invalid_id');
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
    });

    test('localizes the manifest at install and again at each start',
        () async {
      Map<String, Object?> msgs(String name, String desc) => <String, Object?>{
        'appName': <String, String>{'message': name},
        'appDesc': <String, String>{'message': desc},
      };
      final crx = fixtures.buildCrx3FromEntries(<String, List<int>>{
        'manifest.json': utf8.encode(jsonEncode(<String, Object?>{
          'manifest_version': 3,
          'name': '__MSG_appName__',
          'description': '__MSG_appDesc__',
          'version': '1.0.0',
          'default_locale': 'en',
        })),
        '_locales/en/messages.json':
            utf8.encode(jsonEncode(msgs('Grammar Checker', 'Checks'))),
        '_locales/de/messages.json':
            utf8.encode(jsonEncode(msgs('Grammatikprüfung', 'Prüft'))),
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
      expect(service.manifestFor(res.extension!.id)!.rawJson['current_locale'],
          'en_GB');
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

    test('refuses a package whose localization Chrome would refuse',
        () async {
      final crx = fixtures.buildCrx3FromEntries(<String, List<int>>{
        'manifest.json': utf8.encode(jsonEncode(<String, Object?>{
          'manifest_version': 3,
          'name': '__MSG_appName__',
          'version': '1.0.0',
          'default_locale': 'en',
        })),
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

    test('rejects negative CRX3 fixtures without crashing or persisting', () async {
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
    });

    test('initialize skips persisted entry if disk manifest fails hydration', () async {
      final corruptDir = Directory(p.join(tempRoot.path, 'extensions', 'abcdefghijklmnopabcdefghijklmnop'));
      await corruptDir.create(recursive: true);
      await File(p.join(corruptDir.path, 'manifest.json')).writeAsString('{corrupt json');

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
    });
  });

  group('ExtensionService per-profile controls, JS APIs, and uninstall', () {
    test('isolates enabled, pinned, fullAccess, and storage per profile', () async {
      final service = ExtensionService(
        persistenceStore: store,
        platformPort: platformPort,
        tabDelegate: _FakeTabDelegate(),
      );
      final crxBytes = await File(
        'test/fixtures/e2e/valid_content_popup.crx',
      ).readAsBytes();
      final res = await service.installFromCrxBytes(crxBytes, profileId: 'p1');
      final extId = res.extension!.id;

      // Pin on p1 only, disable on p2, revoke fullAccess on p2
      await service.setPinned(extensionId: extId, profileId: 'p1', pinned: true);
      await service.setEnabled(extensionId: extId, profileId: 'p2', enabled: false);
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
        service.getActiveExtensions(profileId: 'p1', url: 'https://example.com'),
        hasLength(1),
      );
      expect(
        service.getActiveExtensions(profileId: 'p1', url: 'rb://settings'),
        isEmpty,
      );
      expect(
        service.getActiveExtensions(profileId: 'p2', url: 'https://example.com'),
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
        args: const <String, dynamic>{
          'area': 'sync',
          'keys': 'color',
        },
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
      expect((fakeController.lastResult as Map)['name'], 'Rogue E2E Content & Popup');

      final tabsQuery = await service.handleJsApiCall(
        extensionId: extId,
        profileId: 'p1',
        namespace: 'tabs',
        method: 'query',
        args: const <String, dynamic>{'queryInfo': <String, dynamic>{'active': true}},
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

    test('enforces Chrome permission semantics for chrome.storage and chrome.tabs', () async {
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
          args: const <String, dynamic>{'keys': <String>['k']},
        ),
        throwsA(isA<StateError>()),
      );

      // Host access to the tab URL exposes url without "tabs".
      expect((await query(dnrId)).single['url'], 'https://example.com');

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
      expect((await query(contentId)).single['url'], 'https://example.com');

      await service.dispose();
    });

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
      ))
          .extension!
          .id;
      // Content scripts on *.example.com (start/end) and <all_urls> (idle),
      // all excluding admin.example.com.
      final contentId = (await service.installFromCrxBytes(
        await File('test/fixtures/e2e/valid_content_popup.crx').readAsBytes(),
        profileId: 'p1',
      ))
          .extension!
          .id;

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
      await manifestFrom(contentId, 'https://www.example.com/a');
      await manifestFrom(contentId, 'https://unrelated.test/'); // <all_urls>
      await manifestFrom(contentId, 'chrome-extension://$contentId/popup.html');

      // exclude_matches covers every script on admin.example.com.
      await expectLater(
        manifestFrom(contentId, 'https://admin.example.com/'),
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
        manifestFrom(dnrId, 'https://www.example.com/a'),
        notActive,
      );
      await manifestFrom(dnrId, 'chrome-extension://$dnrId/popup.html');

      // Turning off full access withholds the <all_urls> script, so the
      // unrelated site loses access while *.example.com keeps it.
      await service.setFullAccess(
        extensionId: contentId,
        profileId: 'p1',
        fullAccess: false,
      );
      await expectLater(
        manifestFrom(contentId, 'https://unrelated.test/'),
        notActive,
      );
      await manifestFrom(contentId, 'https://www.example.com/a');

      await service.dispose();
    });

    test('withholds host-wide content scripts without full access', () async {
      final service = ExtensionService(
        persistenceStore: store,
        platformPort: platformPort,
        tabDelegate: _FakeTabDelegate(),
      );
      final contentId = (await service.installFromCrxBytes(
        await File('test/fixtures/e2e/valid_content_popup.crx').readAsBytes(),
        profileId: 'p1',
      ))
          .extension!
          .id;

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
      final restricted = syncedScripts();
      expect(restricted, hasLength(2), reason: '<all_urls> script dropped');
      for (final script in restricted) {
        expect(script['matches'], isNot(contains('<all_urls>')));
        expect(script['matches'], contains('https://*.example.com/*'));
        expect(script['excludeMatches'], ['https://admin.example.com/*']);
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
}
