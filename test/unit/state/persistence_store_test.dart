import 'dart:typed_data';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rogue_browser/src/contracts/platform_port.dart';
import 'package:rogue_browser/src/contracts/models.dart';
import 'package:rogue_browser/src/state/persistence_store.dart';

class _FakePlatformPort implements PlatformIntegrationPort {
  _FakePlatformPort(this.directories);

  final AppDirectories directories;

  @override
  Future<AppDirectories> getAppDirectories() async => directories;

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
    dynamic iconPngBytes,
  }) async => true;

  @override
  Future<void> setFullscreen(bool enabled) async {}

  @override
  Future<bool> shareUrl({required String url, String? title}) async => true;
}

void main() {
  late Directory tempDir;
  late FilePersistenceStore store;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('rogue_persistence_test_');
    store = FilePersistenceStore(tempDir);
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('writeJson and readJson round-trip with defensive copy', () async {
    final payload = <String, dynamic>{
      'name': 'Default',
      'nested': <String, dynamic>{'count': 1},
    };
    await store.writeJson('profiles/default/meta', payload);
    payload['name'] = 'Mutated';
    (payload['nested'] as Map<String, dynamic>)['count'] = 99;

    final readBack = await store.readJson('profiles/default/meta');
    expect(readBack, isNotNull);
    expect(readBack!['name'], 'Default');
    expect((readBack['nested'] as Map)['count'], 1);
  });

  test('missing key returns null and corrupt json returns null', () async {
    expect(await store.readJson('profiles/missing/meta'), isNull);

    final stem = FilePersistenceStore.encodeKeyToStem('profiles/corrupt/meta');
    final corruptFile = File('${tempDir.path}/$stem.json');
    await corruptFile.writeAsString('{not valid json');
    expect(await store.readJson('profiles/corrupt/meta'), isNull);

    await corruptFile.writeAsString('[1, 2, 3]');
    expect(await store.readJson('profiles/corrupt/meta'), isNull);
  });

  test('deleteKey removes entry and is idempotent', () async {
    await store.writeJson('profiles/a/meta', <String, dynamic>{'id': 'a'});
    expect(await store.readJson('profiles/a/meta'), isNotNull);

    await store.deleteKey('profiles/a/meta');
    expect(await store.readJson('profiles/a/meta'), isNull);

    await store.deleteKey('profiles/a/meta');
    expect(await store.readJson('profiles/a/meta'), isNull);
  });

  test('lossless key encoding blocks path traversal and preserves listKeys', () async {
    const traversalKey = '../etc/passwd:secret key';
    await store.writeJson(traversalKey, <String, dynamic>{'safe': true});
    await store.writeJson('profiles/default/meta', <String, dynamic>{'ok': 1});
    await store.writeJson(
      'profiles/default/bookmarks',
      <String, dynamic>{'items': <dynamic>[]},
    );
    await store.writeJson('profiles/work/meta', <String, dynamic>{'ok': 2});

    // Physical file must live strictly inside tempDir with no subdirectories.
    final entities = await tempDir.list().toList();
    expect(entities.every((e) => e is File), isTrue);

    // Temp files should never appear in listKeys.
    await File('${tempDir.path}/stale.tmp.123.1').writeAsString('{}');

    final allKeys = await store.listKeys();
    expect(allKeys, <String>[
      traversalKey,
      'profiles/default/bookmarks',
      'profiles/default/meta',
      'profiles/work/meta',
    ]);

    final defaultKeys = await store.listKeys(prefix: 'profiles/default/');
    expect(defaultKeys, <String>[
      'profiles/default/bookmarks',
      'profiles/default/meta',
    ]);

    final traversalRead = await store.readJson(traversalKey);
    expect(traversalRead, <String, dynamic>{'safe': true});
  });

  test('empty key throws ArgumentError', () {
    expect(
      () => store.writeJson('', <String, dynamic>{}),
      throwsArgumentError,
    );
    expect(() => store.readJson(''), throwsArgumentError);
    expect(() => store.deleteKey(''), throwsArgumentError);
  });

  test('concurrent writes on same key serialize cleanly', () async {
    final futures = <Future<void>>[];
    for (var i = 0; i < 20; i++) {
      futures.add(
        store.writeJson('profiles/default/counter', <String, dynamic>{
          'step': i,
          'blob': List<int>.filled(50, i),
        }),
      );
    }
    await Future.wait(futures);

    final result = await store.readJson('profiles/default/counter');
    expect(result, isNotNull);
    expect(result!['step'], 19);
    expect(jsonEncode(result), isNotEmpty);
  });

  test('AppStoragePaths resolves directory from platformPort or override', () async {
    final fakePlatform = _FakePlatformPort(
      AppDirectories(
        filesDir: tempDir.path,
        cacheDir: '${tempDir.path}/cache',
        extensionsDir: '${tempDir.path}/ext',
      ),
    );

    final resolved = await AppStoragePaths.resolveStateDirectory(
      platformPort: fakePlatform,
    );
    expect(await resolved.exists(), isTrue);
    expect(resolved.path, endsWith('rogue_state'));

    final fromPort = await FilePersistenceStore.fromPlatformPort(fakePlatform);
    await fromPort.writeJson('test/key', <String, dynamic>{'hello': 'world'});
    expect(await fromPort.readJson('test/key'), <String, dynamic>{
      'hello': 'world',
    });

    final overrideDir = Directory('${tempDir.path}/custom_override');
    final resolvedOverride = await AppStoragePaths.resolveStateDirectory(
      overrideDirectory: overrideDir,
    );
    expect(resolvedOverride.path, overrideDir.path);
    expect(await overrideDir.exists(), isTrue);
  });
}
