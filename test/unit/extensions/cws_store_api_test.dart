import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:rogue_browser/src/contracts/models.dart';
import 'package:rogue_browser/src/extensions/crx3_parser.dart';
import 'package:rogue_browser/src/extensions/cws_store_api.dart';
import 'package:rogue_browser/src/extensions/mv3_manifest.dart';

import '../../e2e/support/fake_ports.dart';
import '../../fixtures/e2e/crx3_fixture_builder.dart' as fixtures;

String _manifest({
  int mv = 3,
  List<String> permissions = const <String>[],
  List<String> hosts = const <String>[],
  List<String> matches = const <String>[],
}) => jsonEncode(<String, Object?>{
  'manifest_version': mv,
  'name': 'Grammar Helper',
  'version': '1.0.0',
  'permissions': permissions,
  'host_permissions': hosts,
  if (matches.isNotEmpty)
    'content_scripts': <Object?>[
      <String, Object?>{
        'matches': matches,
        'js': <String>['cs.js'],
      },
    ],
});

void main() {
  late FakeExtensionServicePort extensions;
  late List<CwsInstallPrompt> prompts;
  late List<ExtensionRecord> uninstallPrompts;
  late bool acceptInstall;
  late bool acceptUninstall;
  late CwsStoreApi api;
  late String id;
  late String manifestJson;

  setUp(() {
    extensions = FakeExtensionServicePort();
    prompts = <CwsInstallPrompt>[];
    uninstallPrompts = <ExtensionRecord>[];
    acceptInstall = true;
    acceptUninstall = true;
    api = CwsStoreApi(
      extensions: extensions,
      confirmInstall: (prompt) async {
        prompts.add(prompt);
        return acceptInstall;
      },
      confirmUninstall: (ext) async {
        uninstallPrompts.add(ext);
        return acceptUninstall;
      },
    );
    manifestJson = _manifest(
      permissions: <String>['storage', 'clipboardWrite'],
      matches: <String>['<all_urls>'],
    );
    final crx = fixtures.buildCrx3FromEntries(<String, List<int>>{
      'manifest.json': utf8.encode(manifestJson),
      'cs.js': utf8.encode('void 0;'),
    }, keySeed: 'cws_store_api');
    id = Crx3Parser.parseBytes(crx).extensionId;
    extensions.cwsPackagesById[id] = crx;
  });

  Future<Object?> call(
    String method, [
    Map<String, dynamic> args = const <String, dynamic>{},
    bool incognito = false,
  ]) => api.handle(method, args, profileId: 'default', incognito: incognito);

  Map<String, dynamic> begin() => <String, dynamic>{
    'id': id,
    'manifest': manifestJson,
    'localizedName': 'Grammar Helper (store name)',
  };

  List<RecordedPortCall> installs() =>
      extensions.calls.where((c) => c.method == 'installFromCws').toList();

  test('Add, then complete: installs the approved manifest by ID', () async {
    expect(
      await call('getExtensionStatus', <String, dynamic>{'id': id}),
      'installable',
    );
    expect(await call('beginInstall', begin()), '');
    expect(prompts.single.name, 'Grammar Helper (store name)');
    expect(prompts.single.warnings, <String>[
      'Read and change all your data on all websites',
      'Modify data you copy and paste',
    ]);
    expect(
      installs(),
      isEmpty,
      reason: 'nothing downloads before completeInstall',
    );

    final info = await call('completeInstall', <String, dynamic>{'id': id});
    expect((info! as Map)['id'], id);
    expect((info as Map)['enabled'], isTrue);
    final install = installs().single.arguments;
    expect(install['extensionId'], id);
    expect(install['crxUrl'], isNull);
    expect(install['approvedManifestJson'], manifestJson);

    expect(
      await call('getExtensionStatus', <String, dynamic>{'id': id}),
      'enabled',
    );
    final all = await call('getAll') as List;
    expect(all.map((e) => (e as Map)['id']), <String>[id]);
    expect(await call('beginInstall', begin()), 'already_installed');
  });

  test('cancelling the prompt installs nothing', () async {
    acceptInstall = false;
    expect(await call('beginInstall', begin()), 'user_cancelled');
    await expectLater(
      call('completeInstall', <String, dynamic>{'id': id}),
      throwsA(isA<CwsApiError>()),
    );
    expect(installs(), isEmpty);
  });

  test('completeInstall without an accepted prompt is refused', () async {
    await expectLater(
      call('completeInstall', <String, dynamic>{'id': id}),
      throwsA(isA<CwsApiError>()),
    );
    expect(installs(), isEmpty);
  });

  test('an approval is used once', () async {
    expect(await call('beginInstall', begin()), '');
    await call('completeInstall', <String, dynamic>{'id': id});
    await expectLater(
      call('completeInstall', <String, dynamic>{'id': id}),
      throwsA(isA<CwsApiError>()),
    );
    expect(installs(), hasLength(1));
  });

  test('approvals are per profile', () async {
    expect(await call('beginInstall', begin()), '');
    await expectLater(
      api.handle(
        'completeInstall',
        <String, dynamic>{'id': id},
        profileId: 'work',
        incognito: false,
      ),
      throwsA(isA<CwsApiError>()),
    );
  });

  test(
    'incognito: reported, and installs are declined without a prompt',
    () async {
      expect(
        await call('isInIncognitoMode', const <String, dynamic>{}, true),
        isTrue,
      );
      expect(await call('beginInstall', begin(), true), 'user_cancelled');
      expect(prompts, isEmpty);
    },
  );

  test('Manifest V2 items are reported as deprecated', () async {
    expect(
      await call('getExtensionStatus', <String, dynamic>{
        'id': id,
        'manifest': _manifest(mv: 2),
      }),
      'deprecated_manifest_version',
    );
  });

  test('an unparseable manifest is an error, with no prompt', () async {
    await expectLater(
      call('beginInstall', <String, dynamic>{'id': id, 'manifest': '{'}),
      throwsA(isA<CwsApiError>()),
    );
    expect(prompts, isEmpty);
  });

  test('invalid IDs are refused', () async {
    for (final method in <String>[
      'getExtensionStatus',
      'beginInstall',
      'completeInstall',
      'uninstall',
    ]) {
      await expectLater(
        call(method, <String, dynamic>{'id': '../etc'}),
        throwsA(isA<CwsApiError>()),
        reason: method,
      );
    }
  });

  test('Remove asks first', () async {
    await call('beginInstall', begin());
    await call('completeInstall', <String, dynamic>{'id': id});

    acceptUninstall = false;
    await expectLater(
      call('uninstall', <String, dynamic>{'id': id}),
      throwsA(isA<CwsApiError>()),
    );
    expect(extensions.installedExtensions, hasLength(1));

    acceptUninstall = true;
    await call('uninstall', <String, dynamic>{'id': id});
    expect(uninstallPrompts, hasLength(2));
    expect(extensions.installedExtensions, isEmpty);
  });

  group('permissionWarnings', () {
    List<String> warn(String json) =>
        CwsStoreApi.permissionWarnings(Mv3Manifest.parseJsonString(json));

    test('all sites, via host permissions or content scripts', () {
      for (final pattern in <String>['<all_urls>', '*://*/*', 'https://*/*']) {
        expect(warn(_manifest(hosts: <String>[pattern])), <String>[
          'Read and change all your data on all websites',
        ]);
        expect(warn(_manifest(matches: <String>[pattern])), <String>[
          'Read and change all your data on all websites',
        ]);
      }
    });

    test('named sites', () {
      expect(warn(_manifest(hosts: <String>['https://a.example/*'])), <String>[
        'Read and change your data on a.example',
      ]);
      expect(
        warn(
          _manifest(
            hosts: <String>['https://*.b.example/*'],
            matches: <String>['https://a.example/x/*'],
          ),
        ),
        <String>[
          'Read and change your data on a.example and all b.example sites',
        ],
      );
    });

    test('ports are not shown', () {
      expect(
        warn(_manifest(matches: <String>['http://localhost:8000/*'])),
        <String>['Read and change your data on localhost'],
      );
    });

    test('API permissions; silent ones say nothing', () {
      expect(
        warn(
          _manifest(
            permissions: <String>[
              'storage',
              'tabs',
              'webNavigation',
              'downloads',
            ],
          ),
        ),
        <String>['Read your browsing history', 'Manage your downloads'],
      );
    });
  });

  group('manifestExcess', () {
    Mv3Manifest m(String json) => Mv3Manifest.parseJsonString(json);

    test('the same or less is fine', () {
      final approved = m(
        _manifest(
          permissions: <String>['storage', 'tabs'],
          hosts: <String>['https://a.example/*'],
          matches: <String>['https://b.example/*'],
        ),
      );
      expect(CwsStoreApi.manifestExcess(approved, approved), isNull);
      expect(
        CwsStoreApi.manifestExcess(
          m(_manifest(permissions: <String>['storage'])),
          approved,
        ),
        isNull,
      );
    });

    test('more permissions or sites is not', () {
      final approved = m(
        _manifest(
          permissions: <String>['storage'],
          hosts: <String>['https://a.example/*'],
        ),
      );
      expect(
        CwsStoreApi.manifestExcess(
          m(_manifest(permissions: <String>['storage', 'history'])),
          approved,
        ),
        contains('history'),
      );
      expect(
        CwsStoreApi.manifestExcess(
          m(_manifest(hosts: <String>['<all_urls>'])),
          approved,
        ),
        contains('<all_urls>'),
      );
      expect(
        CwsStoreApi.manifestExcess(
          m(_manifest(matches: <String>['https://c.example/*'])),
          approved,
        ),
        contains('c.example'),
      );
    });
  });
}
