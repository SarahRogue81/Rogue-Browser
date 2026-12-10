import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rogue_browser/src/contracts/download_port.dart';
import 'package:rogue_browser/src/contracts/models.dart';
import 'package:rogue_browser/src/contracts/persistence_port.dart';
import 'package:rogue_browser/src/state/profile_repository.dart';

class _FakeDownloadPort implements DownloadPlatformPort {
  final StreamController<DownloadPlatformEvent> controller =
      StreamController<DownloadPlatformEvent>.broadcast();

  SafTreeSelection? persistedTree;
  SafTreeSelection? nextPickedTree;
  int pickTreeCalls = 0;

  @override
  Stream<DownloadPlatformEvent> get events => controller.stream;

  @override
  Future<SafTreeSelection?> getPersistedTreeUri() async => persistedTree;

  @override
  Future<SafTreeSelection?> pickDownloadTreeUri() async {
    pickTreeCalls += 1;
    return nextPickedTree;
  }

  @override
  Future<void> cancelDownload(String downloadId) async {}

  @override
  Future<bool> openUri(String uri) async => true;

  @override
  Future<String?> pickSaveFileUri({
    required String suggestedFileName,
    required String mimeType,
  }) async => null;

  @override
  Future<String?> saveBytesToSaf({
    required Uint8List bytes,
    required String fileName,
    required String mimeType,
    String? treeUri,
    String? targetFileUri,
  }) async => null;

  @override
  Future<String?> saveLocalFileToSaf({
    required String localPath,
    required String fileName,
    required String mimeType,
    String? treeUri,
    String? targetFileUri,
  }) async => null;

  @override
  Future<DownloadItem> startDownload({
    required String downloadId,
    required String profileId,
    required String url,
    required String fileName,
    required String mimeType,
    String? treeUri,
    String? targetFileUri,
    Map<String, String>? headers,
  }) async {
    return DownloadItem(
      id: downloadId,
      profileId: profileId,
      url: url,
      fileName: fileName,
      mimeType: mimeType,
      startedAt: DateTime.utc(2026, 1, 1),
    );
  }

  Future<void> dispose() => controller.close();
}

class _GatedPersistenceStore implements PersistenceStore {
  final InMemoryPersistenceStore inner = InMemoryPersistenceStore();
  final List<({String key, Map<String, dynamic> value, Completer<void> completer})>
      pendingWrites =
      <({String key, Map<String, dynamic> value, Completer<void> completer})>[];
  bool gateWrites = false;
  bool throwOnWrite = false;

  @override
  Future<void> deleteKey(String key) => inner.deleteKey(key);

  @override
  Future<List<String>> listKeys({String? prefix}) =>
      inner.listKeys(prefix: prefix);

  @override
  Future<Map<String, dynamic>?> readJson(String key) => inner.readJson(key);

  @override
  Future<void> writeJson(String key, Map<String, dynamic> value) async {
    if (throwOnWrite) {
      throw StateError('Simulated write failure for $key');
    }
    if (!gateWrites) {
      await inner.writeJson(key, value);
      return;
    }
    final completer = Completer<void>();
    pendingWrites.add((key: key, value: value, completer: completer));
    await completer.future;
    await inner.writeJson(key, value);
  }

  void completeAllPending() {
    while (pendingWrites.isNotEmpty) {
      final entry = pendingWrites.removeAt(0);
      if (!entry.completer.isCompleted) {
        entry.completer.complete();
      }
    }
  }
}

void main() {
  late InMemoryPersistenceStore store;
  late _FakeDownloadPort downloadPort;
  late ProfileRepository repo;
  late DateTime fakeNow;

  setUp(() async {
    store = InMemoryPersistenceStore();
    downloadPort = _FakeDownloadPort();
    fakeNow = DateTime.utc(2026, 5, 1, 12);
    repo = ProfileRepository(
      persistenceStore: store,
      downloadPort: downloadPort,
      clock: () {
        fakeNow = fakeNow.add(const Duration(seconds: 1));
        return fakeNow;
      },
    );
    await repo.initialize();
  });

  tearDown(() async {
    repo.dispose();
    await downloadPort.dispose();
  });

  test('initialize seeds default profile with required AppSettings defaults', () {
    expect(repo.isInitialized, isTrue);
    expect(repo.profiles.length, 1);
    expect(repo.activeProfileId, kDefaultProfileId);
    expect(repo.activeProfile.isDefault, isTrue);

    final settings = repo.activeSettings;
    expect(settings.askBeforeDownloading, isFalse);
    expect(settings.showDownloadsWhenDone, isTrue);
    expect(settings.defaultSearchEngineUrl, kDefaultSearchEngineUrl);
    expect(settings.defaultSearchEngineName, 'Google');
    expect(settings.themeMode, AppThemeMode.system);
    expect(settings.desktopUserAgent, isTrue);
    expect(settings.showBookmarksBar, isTrue);
    expect(repo.themeMode, ThemeMode.system);

    final lightTheme = repo.buildThemeData(Brightness.light);
    final darkTheme = repo.buildThemeData(Brightness.dark);
    expect(lightTheme.useMaterial3, isTrue);
    expect(lightTheme.colorScheme.brightness, Brightness.light);
    expect(darkTheme.colorScheme.brightness, Brightness.dark);
  });

  test('multi-profile CRUD, switching, and strict per-profile isolation', () async {
    final work = await repo.createProfile(
      name: 'Work',
      avatarColorValue: kProfileAvatarColors[1],
      avatarIcon: 'work',
      settings: const AppSettings(
        askBeforeDownloading: true,
        themeMode: AppThemeMode.dark,
      ),
    );
    expect(repo.activeProfileId, work.id);
    expect(repo.themeMode, ThemeMode.dark);
    expect(repo.activeSettings.askBeforeDownloading, isTrue);

    // Add isolated data to Work profile.
    await repo.addBookmark(title: 'Work Docs', url: 'https://docs.work.example');
    await repo.recordVisit(
      url: 'https://jira.work.example',
      title: 'Work Jira',
    );
    await repo.upsertDownload(
      DownloadItem(
        id: 'dl_work',
        profileId: work.id,
        url: 'https://work.example/report.pdf',
        fileName: 'report.pdf',
        mimeType: 'application/pdf',
        startedAt: DateTime.utc(2026, 5, 1),
      ),
    );
    await repo.installPwaApp(
      name: 'Work Mail',
      startUrl: 'https://mail.work.example/',
    );

    // Switch back to Default profile and verify zero leakage.
    await repo.switchProfile(kDefaultProfileId);
    expect(repo.activeProfileId, kDefaultProfileId);
    expect(repo.activeSettings.askBeforeDownloading, isFalse);
    expect(repo.activeSettings.themeMode, AppThemeMode.system);
    expect(repo.activeBookmarks, isEmpty);
    expect(repo.activeHistory, isEmpty);
    expect(repo.activeDownloads, isEmpty);
    expect(repo.activePwaApps, isEmpty);

    // Add distinct data to Default profile.
    await repo.addBookmark(title: 'Personal', url: 'https://personal.example');
    expect(repo.bookmarksFor(kDefaultProfileId).length, 1);
    expect(repo.bookmarksFor(work.id).length, 1);
    expect(repo.bookmarksFor(work.id).first.title, 'Work Docs');

    // Update profile metadata.
    final updatedWork = await repo.updateProfile(
      work.id,
      name: 'Work Updated',
      avatarIcon: 'shield',
    );
    expect(updatedWork.name, 'Work Updated');
    expect(updatedWork.avatarIcon, 'shield');
  });

  test('cannot delete last profile and deleting active profile cleans storage', () async {
    expect(await repo.deleteProfile(kDefaultProfileId), isFalse);

    final second = await repo.createProfile(name: 'Second');
    await repo.addBookmark(
      title: 'Temp',
      url: 'https://temp.example',
      profileId: second.id,
    );
    expect(
      await store.listKeys(prefix: 'profiles/${second.id}/'),
      isNotEmpty,
    );

    expect(await repo.deleteProfile(second.id), isTrue);
    expect(repo.activeProfileId, kDefaultProfileId);
    expect(
      await store.listKeys(prefix: 'profiles/${second.id}/'),
      isEmpty,
    );
  });

  test('incognito visits are never recorded and history upserts & searches', () async {
    final incognitoResult = await repo.recordVisit(
      url: 'https://secret.example',
      title: 'Secret',
      isIncognito: true,
    );
    expect(incognitoResult, isNull);
    expect(repo.activeHistory, isEmpty);

    expect(
      await repo.recordVisit(url: 'about:blank', title: 'Blank'),
      isNull,
    );

    final first = await repo.recordVisit(
      url: 'https://flutter.dev',
      title: 'Flutter',
    );
    expect(first?.visitCount, 1);

    await repo.recordVisit(url: 'https://dart.dev', title: 'Dart');
    final secondVisit = await repo.recordVisit(
      url: 'https://flutter.dev',
      title: 'Flutter Dev',
    );
    expect(secondVisit?.visitCount, 2);
    expect(repo.activeHistory.first.url, 'https://flutter.dev');
    expect(repo.searchHistory('dart').length, 1);

    await repo.patchSettings(clearHistoryOnExit: true);
    await repo.handleProfileExit();
    expect(repo.activeHistory, isEmpty);
  });

  test('download events update items and gate completion notifications', () async {
    final notifications = <DownloadItem>[];
    final sub = repo.completedDownloadNotifications.listen(notifications.add);
    addTearDown(sub.cancel);

    await repo.upsertDownload(
      DownloadItem(
        id: 'dl_1',
        profileId: kDefaultProfileId,
        url: 'https://sarah-rogue.me/a.zip',
        fileName: 'a.zip',
        mimeType: 'application/zip',
        startedAt: DateTime.utc(2026, 5, 1),
      ),
    );

    downloadPort.controller.add(
      const DownloadProgressEvent(
        downloadId: 'dl_1',
        bytesReceived: 512,
        totalBytes: 1024,
      ),
    );
    await pumpEventQueue();
    expect(repo.activeDownloads.first.status, DownloadStatus.inProgress);
    expect(repo.activeDownloads.first.bytesReceived, 512);

    downloadPort.controller.add(
      const DownloadCompletedEvent(
        downloadId: 'dl_1',
        targetUri: 'content://downloads/a.zip',
        fileName: 'a.zip',
        totalBytes: 1024,
      ),
    );
    await pumpEventQueue();
    expect(repo.activeDownloads.first.status, DownloadStatus.completed);
    expect(notifications.length, 1);

    // Disable showDownloadsWhenDone and verify second completion does not notify.
    await repo.patchSettings(showDownloadsWhenDone: false);
    await repo.upsertDownload(
      DownloadItem(
        id: 'dl_2',
        profileId: kDefaultProfileId,
        url: 'https://sarah-rogue.me/b.zip',
        fileName: 'b.zip',
        mimeType: 'application/zip',
        startedAt: DateTime.utc(2026, 5, 1),
      ),
    );
    downloadPort.controller.add(
      const DownloadCompletedEvent(
        downloadId: 'dl_2',
        targetUri: 'content://downloads/b.zip',
        fileName: 'b.zip',
        totalBytes: 2048,
      ),
    );
    await pumpEventQueue();
    expect(notifications.length, 1);
  });

  test('chooseDownloadLocation updates SAF tree URI and display path and persists across restart', () async {
    downloadPort.nextPickedTree = const SafTreeSelection(
      treeUri: 'content://com.android.externalstorage/tree/primary%3ARogueDL',
      displayName: 'Internal storage/RogueDL',
    );
    final selected = await repo.chooseDownloadLocation();
    expect(selected, isNotNull);
    expect(
      repo.activeSettings.downloadTreeUri,
      'content://com.android.externalstorage/tree/primary%3ARogueDL',
    );
    expect(
      repo.activeSettings.downloadDisplayPath,
      'Internal storage/RogueDL',
    );

    await repo.addBookmark(title: 'Saved', url: 'https://saved.example');

    // Simulate full app restart with same PersistenceStore.
    final restartedRepo = ProfileRepository(persistenceStore: store);
    addTearDown(restartedRepo.dispose);
    await restartedRepo.initialize();

    expect(
      restartedRepo.activeSettings.downloadDisplayPath,
      'Internal storage/RogueDL',
    );
    expect(restartedRepo.activeBookmarks.length, 1);
    expect(restartedRepo.activeBookmarks.first.title, 'Saved');
  });

  test('On startup settings survive a restart', () async {
    await repo.updateSettings(
      repo.activeSettings.copyWith(
        startupMode: StartupMode.specificPages,
        startupPages: <String>['https://sarah-rogue.me/'],
      ),
    );

    final restartedRepo = ProfileRepository(persistenceStore: store);
    addTearDown(restartedRepo.dispose);
    await restartedRepo.initialize();

    expect(restartedRepo.activeSettings.startupMode, StartupMode.specificPages);
    expect(restartedRepo.activeSettings.startupPages, <String>[
      'https://sarah-rogue.me/',
    ]);
  });

  test('initialize recovers from type-corrupted activeProfileId and non-string profileIds', () async {
    final corruptValues = <Object?>[123, true, <dynamic>[], <String, dynamic>{}];
    for (final badActive in corruptValues) {
      final testStore = InMemoryPersistenceStore();
      await testStore.writeJson('profiles/index', <String, dynamic>{
        'activeProfileId': badActive,
        'profileIds': <dynamic>[123, null, '', <String, dynamic>{}, 'default', 'default'],
      });
      await testStore.writeJson('profiles/default/meta', <String, dynamic>{
        'id': 'default',
        'name': 'Default',
        'isDefault': true,
        'createdAt': '2026-05-01T00:00:00.000Z',
        'settings': const AppSettings().toJson(),
      });

      final testRepo = ProfileRepository(persistenceStore: testStore);
      addTearDown(testRepo.dispose);
      await testRepo.initialize();

      expect(testRepo.isInitialized, isTrue);
      expect(testRepo.profiles.map((p) => p.id), <String>['default']);
      expect(testRepo.activeProfileId, 'default');
    }
  });

  test('initialize preserves profile and buckets when meta has wrong-typed optional/settings fields while skipping corrupt identity', () async {
    final testStore = InMemoryPersistenceStore();
    await testStore.writeJson('profiles/index', <String, dynamic>{
      'activeProfileId': 'p_valid',
      'profileIds': <dynamic>['p_valid', 'p_corrupt'],
    });
    await testStore.writeJson('profiles/p_valid/meta', <String, dynamic>{
      'id': 'p_valid',
      'name': 'Recovered',
      'avatarColorValue': 'not-an-int',
      'avatarIcon': 999,
      'isDefault': 'yes',
      'createdAt': '2026-05-01T00:00:00.000Z',
      'settings': <String, dynamic>{
        'askBeforeDownloading': 'yes',
        'showDownloadsWhenDone': 0,
        'themeMode': 42,
        'defaultSearchEngineUrl': 123,
        'desktopUserAgent': false,
      },
    });
    await testStore.writeJson('profiles/p_valid/bookmarks', <String, dynamic>{
      'items': <Map<String, dynamic>>[
        BookmarkItem(
          id: 'bm_keep',
          profileId: 'p_valid',
          title: 'Kept Bookmark',
          url: 'https://kept.example',
          createdAt: DateTime.utc(2026, 5, 1),
        ).toJson(),
      ],
    });
    // Missing required createdAt -> genuinely corrupt record must be skipped.
    await testStore.writeJson('profiles/p_corrupt/meta', <String, dynamic>{
      'id': 'p_corrupt',
      'name': 123,
    });

    final testRepo = ProfileRepository(persistenceStore: testStore);
    addTearDown(testRepo.dispose);
    await testRepo.initialize();

    expect(testRepo.profiles.length, 1);
    expect(testRepo.activeProfile.id, 'p_valid');
    expect(testRepo.activeProfile.name, 'Recovered');
    expect(testRepo.activeProfile.avatarColorValue, 0xFF1A73E8);
    expect(testRepo.activeProfile.avatarIcon, 'person');
    expect(testRepo.activeProfile.isDefault, isFalse);
    expect(testRepo.activeSettings.askBeforeDownloading, isFalse);
    expect(testRepo.activeSettings.showDownloadsWhenDone, isTrue);
    expect(testRepo.activeSettings.themeMode, AppThemeMode.system);
    expect(testRepo.activeSettings.defaultSearchEngineUrl, kDefaultSearchEngineUrl);
    // Valid boolean field inside settings is preserved.
    expect(testRepo.activeSettings.desktopUserAgent, isFalse);
    expect(testRepo.activeBookmarks.map((b) => b.title), <String>['Kept Bookmark']);
  });

  test('concurrent updateSettings and patchSettings notify immediately and serialize latest state on disk', () async {
    final gatedStore = _GatedPersistenceStore();
    final gatedRepo = ProfileRepository(persistenceStore: gatedStore);
    addTearDown(gatedRepo.dispose);
    await gatedRepo.initialize();

    var notifyCount = 0;
    gatedRepo.addListener(() {
      notifyCount += 1;
    });

    gatedStore.gateWrites = true;

    final f1 = gatedRepo.patchSettings(askBeforeDownloading: true);
    // Immediate synchronous notification and in-memory update before write completes.
    expect(notifyCount, 1);
    expect(gatedRepo.activeSettings.askBeforeDownloading, isTrue);
    await pumpEventQueue();
    expect(gatedStore.pendingWrites.length, 1);

    final f2 = gatedRepo.patchSettings(showDownloadsWhenDone: false);
    final f3 = gatedRepo.transformSettings(
      (s) => s.copyWith(themeMode: AppThemeMode.dark),
    );
    expect(notifyCount, 3);
    expect(gatedRepo.activeSettings.askBeforeDownloading, isTrue);
    expect(gatedRepo.activeSettings.showDownloadsWhenDone, isFalse);
    expect(gatedRepo.activeSettings.themeMode, AppThemeMode.dark);
    await pumpEventQueue();
    // Queued per-key: only first write has started against the store.
    expect(gatedStore.pendingWrites.length, 1);

    // Complete writes sequentially as they enter the store.
    while (gatedStore.pendingWrites.isNotEmpty) {
      gatedStore.completeAllPending();
      await pumpEventQueue();
    }
    await Future.wait(<Future<void>>[f1, f2, f3]);

    final persistedMeta = await gatedStore.readJson('profiles/default/meta');
    final persistedSettings = AppSettings.fromJson(
      Map<String, dynamic>.from(persistedMeta!['settings'] as Map),
    );
    expect(persistedSettings.askBeforeDownloading, isTrue);
    expect(persistedSettings.showDownloadsWhenDone, isFalse);
    expect(persistedSettings.themeMode, AppThemeMode.dark);
  });

  test('chooseDownloadLocation preserves target profile across switchProfile while picker is pending', () async {
    final pickerCompleter = Completer<SafTreeSelection?>();
    final gatedPort = _FakeDownloadPort();
    addTearDown(gatedPort.dispose);

    final work = await repo.createProfile(name: 'Work');
    await repo.switchProfile(kDefaultProfileId);

    final customRepo = ProfileRepository(
      persistenceStore: store,
      downloadPort: _CompleterDownloadPort(pickerCompleter),
    );
    addTearDown(customRepo.dispose);
    await customRepo.initialize();
    expect(customRepo.activeProfileId, kDefaultProfileId);

    final chooseFuture = customRepo.chooseDownloadLocation();
    // Switch active profile while SAF picker is open.
    await customRepo.switchProfile(work.id);
    expect(customRepo.activeProfileId, work.id);

    pickerCompleter.complete(
      const SafTreeSelection(
        treeUri: 'content://tree/default-only',
        displayName: 'DefaultOnly',
      ),
    );
    final selection = await chooseFuture;
    expect(selection?.displayName, 'DefaultOnly');
    expect(
      customRepo.profileById(kDefaultProfileId)?.settings.downloadDisplayPath,
      'DefaultOnly',
    );
    expect(
      customRepo.profileById(work.id)?.settings.downloadDisplayPath,
      isNull,
    );
  });

  test('deleteProfile notifies immediately and prevents in-flight writes from resurrecting deleted keys', () async {
    final gatedStore = _GatedPersistenceStore();
    final gatedRepo = ProfileRepository(persistenceStore: gatedStore);
    addTearDown(gatedRepo.dispose);
    await gatedRepo.initialize();

    final temp = await gatedRepo.createProfile(name: 'Temp');
    gatedStore.gateWrites = true;

    final writeFuture = gatedRepo.addBookmark(
      title: 'InFlight',
      url: 'https://inflight.example',
      profileId: temp.id,
    );
    await pumpEventQueue();
    expect(gatedStore.pendingWrites.length, 1);

    final deleteFuture = gatedRepo.deleteProfile(temp.id);
    // In-memory deletion and active profile fallback happen immediately.
    expect(gatedRepo.profileById(temp.id), isNull);
    expect(gatedRepo.activeProfileId, kDefaultProfileId);

    while (gatedStore.pendingWrites.isNotEmpty) {
      gatedStore.completeAllPending();
      await pumpEventQueue();
    }
    await writeFuture;
    expect(await deleteFuture, isTrue);

    expect(await gatedStore.listKeys(prefix: 'profiles/${temp.id}/'), isEmpty);
  });

  test('initialize skips corrupt meta with empty id, whitespace name, or id mismatch without stranding or duplicating profiles', () async {
    final testStore = InMemoryPersistenceStore();
    await testStore.writeJson('profiles/index', <String, dynamic>{
      'activeProfileId': 'p_empty_id',
      'profileIds': <dynamic>[
        'p_empty_id',
        'p_blank_name',
        'p_mismatch',
        'p_valid',
        '   ',
      ],
    });
    await testStore.writeJson('profiles/p_empty_id/meta', <String, dynamic>{
      'id': '',
      'name': 'Empty Id',
      'createdAt': '2026-05-01T00:00:00.000Z',
    });
    await testStore.writeJson('profiles/p_blank_name/meta', <String, dynamic>{
      'id': 'p_blank_name',
      'name': '   ',
      'createdAt': '2026-05-01T00:00:00.000Z',
    });
    await testStore.writeJson('profiles/p_mismatch/meta', <String, dynamic>{
      'id': 'p_valid',
      'name': 'Mismatched Claiming Valid Id',
      'createdAt': '2026-05-01T00:00:00.000Z',
    });
    await testStore.writeJson('profiles/p_valid/meta', <String, dynamic>{
      'id': 'p_valid',
      'name': 'Valid Profile',
      'createdAt': '2026-05-01T00:00:00.000Z',
    });

    final testRepo = ProfileRepository(persistenceStore: testStore);
    addTearDown(testRepo.dispose);
    await testRepo.initialize();

    expect(testRepo.profiles.map((p) => p.id), <String>['p_valid']);
    expect(testRepo.profiles.single.name, 'Valid Profile');
    expect(testRepo.activeProfileId, 'p_valid');

    final indexAfter = await testStore.readJson('profiles/index');
    expect(indexAfter?['activeProfileId'], 'p_valid');
    expect(indexAfter?['profileIds'], <String>['p_valid']);
  });

  test('initialize falls back to default profile when all indexed profiles fail identity validation', () async {
    final testStore = InMemoryPersistenceStore();
    await testStore.writeJson('profiles/index', <String, dynamic>{
      'activeProfileId': 'p1',
      'profileIds': <dynamic>['p1', 'p2'],
    });
    await testStore.writeJson('profiles/p1/meta', <String, dynamic>{
      'id': '   ',
      'name': 'Blank Id',
      'createdAt': '2026-05-01T00:00:00.000Z',
    });
    await testStore.writeJson('profiles/p2/meta', <String, dynamic>{
      'id': 'other',
      'name': '   ',
      'createdAt': '2026-05-01T00:00:00.000Z',
    });

    final testRepo = ProfileRepository(persistenceStore: testStore);
    addTearDown(testRepo.dispose);
    await testRepo.initialize();

    expect(testRepo.profiles.map((p) => p.id), <String>[kDefaultProfileId]);
    expect(testRepo.activeProfileId, kDefaultProfileId);
    expect(testRepo.activeProfile.name, 'Default');
  });

  test('download platform events guard persistence write failures without unhandled async errors', () async {
    final failingStore = _GatedPersistenceStore();
    final port = _FakeDownloadPort();
    final testRepo = ProfileRepository(
      persistenceStore: failingStore,
      downloadPort: port,
    );
    addTearDown(() async {
      testRepo.dispose();
      await port.dispose();
    });
    await testRepo.initialize();

    await testRepo.upsertDownload(
      DownloadItem(
        id: 'dl_err',
        profileId: kDefaultProfileId,
        url: 'https://sarah-rogue.me/file.zip',
        fileName: 'file.zip',
        mimeType: 'application/zip',
        startedAt: DateTime.utc(2026, 5, 1),
      ),
    );

    failingStore.throwOnWrite = true;
    port.controller.add(
      const DownloadProgressEvent(
        downloadId: 'dl_err',
        bytesReceived: 128,
        totalBytes: 256,
      ),
    );
    port.controller.add(
      const DownloadCompletedEvent(
        downloadId: 'dl_err',
        targetUri: 'content://downloads/file.zip',
        fileName: 'file.zip',
        totalBytes: 256,
      ),
    );
    await pumpEventQueue();

    expect(testRepo.activeDownloads.single.status, DownloadStatus.completed);
  });
}

class _CompleterDownloadPort extends _FakeDownloadPort {
  _CompleterDownloadPort(this._completer);

  final Completer<SafTreeSelection?> _completer;

  @override
  Future<SafTreeSelection?> pickDownloadTreeUri() {
    pickTreeCalls += 1;
    return _completer.future;
  }
}
