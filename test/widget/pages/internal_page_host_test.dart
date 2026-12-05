import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rogue_browser/src/contracts/app_keys.dart';
import 'package:rogue_browser/src/contracts/models.dart';
import 'package:rogue_browser/src/contracts/persistence_port.dart';
import 'package:rogue_browser/src/pages/internal_page_host.dart';
import 'package:rogue_browser/src/state/profile_repository.dart';

class _CompleterPersistenceStore implements PersistenceStore {
  final InMemoryPersistenceStore inner = InMemoryPersistenceStore();
  final List<Completer<void>> pendingWriteCompleters = <Completer<void>>[];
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
    pendingWriteCompleters.add(completer);
    await completer.future;
    await inner.writeJson(key, value);
  }

  void completeOne() {
    if (pendingWriteCompleters.isNotEmpty) {
      final completer = pendingWriteCompleters.removeAt(0);
      if (!completer.isCompleted) completer.complete();
    }
  }
}

void main() {
  late ProfileRepository repo;

  setUp(() async {
    repo = ProfileRepository(persistenceStore: InMemoryPersistenceStore());
    await repo.initialize();
  });

  tearDown(() {
    repo.dispose();
  });

  Widget wrapHost(String url, {required ValueChanged<String> onNavigate}) {
    return MaterialApp(
      home: InternalPageHost(
        url: url,
        profileRepository: repo,
        onNavigate: onNavigate,
      ),
    );
  }

  testWidgets('routes all RbRoutes and chrome:// redirects to expected pages', (
    tester,
  ) async {
    final cases = <(String, Key)>[
      (RbRoutes.newTab, AppKeys.newTabPage),
      ('chrome://newtab', AppKeys.newTabPage),
      (RbRoutes.settings, AppKeys.settingsPage),
      (RbRoutes.settingsDownloads, AppKeys.settingsPage),
      ('chrome://settings/downloads', AppKeys.settingsPage),
      (RbRoutes.settingsAppearance, AppKeys.settingsPage),
      (RbRoutes.settingsSearch, AppKeys.settingsPage),
      (RbRoutes.settingsPrivacy, AppKeys.settingsPage),
      (RbRoutes.settingsAbout, AppKeys.settingsPage),
      (RbRoutes.extensions, AppKeys.extensionsPage),
      ('chrome://extensions', AppKeys.extensionsPage),
      (RbRoutes.downloads, AppKeys.downloadsPage),
      ('chrome://downloads', AppKeys.downloadsPage),
      (RbRoutes.history, AppKeys.historyPage),
      ('chrome://history?q=flutter', AppKeys.historyPage),
      (RbRoutes.bookmarks, AppKeys.bookmarksPage),
      ('chrome://bookmarks', AppKeys.bookmarksPage),
      (RbRoutes.apps, AppKeys.appsPage),
      ('chrome://apps', AppKeys.appsPage),
    ];

    for (final (url, expectedKey) in cases) {
      await tester.pumpWidget(wrapHost(url, onNavigate: (_) {}));
      await tester.pump();
      expect(
        find.byKey(expectedKey),
        findsOneWidget,
        reason: 'Failed to route $url to $expectedKey',
      );
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('unknown rb:// route shows fallback and opens new tab', (
    tester,
  ) async {
    String? navigated;
    await tester.pumpWidget(
      wrapHost('rb://unknown/path', onNavigate: (u) => navigated = u),
    );
    await tester.pump();

    expect(find.textContaining('Page not found: rb://unknown/path'), findsOneWidget);
    await tester.tap(find.text('Open New Tab'));
    await tester.pump();
    expect(navigated, RbRoutes.newTab);
  });

  testWidgets('rebuilds reactively when ProfileRepository switches profile', (
    tester,
  ) async {
    await repo.addBookmark(title: 'DefaultBM', url: 'https://default.example');
    final work = await repo.createProfile(name: 'Work');
    await repo.addBookmark(
      title: 'WorkBM',
      url: 'https://work.example',
      profileId: work.id,
    );

    await tester.pumpWidget(wrapHost(RbRoutes.bookmarks, onNavigate: (_) {}));
    await tester.pump();
    expect(find.text('WorkBM'), findsOneWidget);
    expect(find.text('DefaultBM'), findsNothing);

    await repo.switchProfile(kDefaultProfileId);
    await tester.pump();
    expect(find.text('DefaultBM'), findsOneWidget);
    expect(find.text('WorkBM'), findsNothing);
  });

  testWidgets('renders cleanly at 320x480 and 1280x800 without overflow', (
    tester,
  ) async {
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.view.devicePixelRatio = 1.0;

    for (final size in <Size>[const Size(320, 480), const Size(1280, 800)]) {
      tester.view.physicalSize = size;
      for (final route in <String>[
        RbRoutes.newTab,
        RbRoutes.settingsDownloads,
        RbRoutes.extensions,
        RbRoutes.downloads,
        RbRoutes.history,
        RbRoutes.bookmarks,
        RbRoutes.apps,
      ]) {
        await tester.pumpWidget(wrapHost(route, onNavigate: (_) {}));
        await tester.pumpAndSettle();
        expect(
          tester.takeException(),
          isNull,
          reason: 'Overflow or exception on $route at $size',
        );
      }
    }
  });

  testWidgets('switching profiles resets unsaved search draft even when profiles share defaultSearchEngineUrl', (
    tester,
  ) async {
    final profileB = await repo.createProfile(
      name: 'Profile B',
      switchToProfile: false,
    );
    expect(repo.activeProfile.settings.defaultSearchEngineUrl, kDefaultSearchEngineUrl);
    expect(profileB.settings.defaultSearchEngineUrl, kDefaultSearchEngineUrl);

    await tester.pumpWidget(wrapHost(RbRoutes.settingsSearch, onNavigate: (_) {}));
    await tester.pumpAndSettle();

    expect(find.byKey(AppKeys.settingsPage), findsOneWidget);

    await tester.tap(find.byKey(AppKeys.settingsSearchEngineSelector));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Custom').last);
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'unsaved-draft-profile-a');
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller?.text,
      'unsaved-draft-profile-a',
    );

    await repo.switchProfile(profileB.id);
    await tester.pumpAndSettle();

    expect(find.byKey(AppKeys.settingsPage), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller?.text,
      kDefaultSearchEngineUrl,
    );
    expect(
      find.text('Enter a valid http:// or https:// URL template'),
      findsNothing,
    );
  });

  testWidgets('InternalPageHost rb://settings and rb://settings/downloads render cleanly at 240x320', (
    tester,
  ) async {
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(240, 320);

    for (final route in <String>[
      RbRoutes.settings,
      RbRoutes.settingsDownloads,
    ]) {
      await tester.pumpWidget(wrapHost(route, onNavigate: (_) {}));
      await tester.pumpAndSettle();
      expect(
        tester.takeException(),
        isNull,
        reason: 'Overflow or exception on $route at 240x320',
      );
      expect(find.byKey(AppKeys.settingsPage), findsOneWidget);
      expect(find.byKey(AppKeys.settingsDownloadsChangeButton), findsOneWidget);
    }
  });

  testWidgets('rapid consecutive settings toggles and fast custom search typing survive Completer-gated PersistenceStore', (
    tester,
  ) async {
    final gatedStore = _CompleterPersistenceStore();
    final gatedRepo = ProfileRepository(persistenceStore: gatedStore);
    addTearDown(gatedRepo.dispose);
    await gatedRepo.initialize();

    gatedStore.gateWrites = true;

    await tester.pumpWidget(
      MaterialApp(
        home: InternalPageHost(
          url: RbRoutes.settingsDownloads,
          profileRepository: gatedRepo,
          onNavigate: (_) {},
        ),
      ),
    );
    await tester.pump();

    // Tap askBeforeDownloading, then immediately tap showDownloadsWhenDone before write completes.
    await tester.tap(find.byKey(AppKeys.settingsAskBeforeDownloadingSwitch));
    await tester.pump();
    await tester.tap(find.byKey(AppKeys.settingsShowDownloadsWhenDoneSwitch));
    await tester.pump();

    expect(gatedRepo.activeSettings.askBeforeDownloading, isTrue);
    expect(gatedRepo.activeSettings.showDownloadsWhenDone, isFalse);

    // Switch to Search section and rapidly type two valid URLs before disk writes complete.
    await tester.tap(find.byKey(AppKeys.settingsNavSearch));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(AppKeys.settingsSearchEngineSelector));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Custom').last);
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextField),
      'https://kagi.com/search?q=a',
    );
    await tester.pump();
    await tester.enterText(
      find.byType(TextField),
      'https://kagi.com/search?q=ab',
    );
    await tester.pump();

    // Drain all pending disk write Completers and ensure no earlier input overwrites newer state.
    while (gatedStore.pendingWriteCompleters.isNotEmpty) {
      gatedStore.completeOne();
      await tester.pump();
    }

    expect(gatedRepo.activeSettings.askBeforeDownloading, isTrue);
    expect(gatedRepo.activeSettings.showDownloadsWhenDone, isFalse);
    expect(
      gatedRepo.activeSettings.defaultSearchEngineUrl,
      'https://kagi.com/search?q=ab',
    );
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller?.text,
      'https://kagi.com/search?q=ab',
    );

    final meta = await gatedStore.readJson('profiles/default/meta');
    final persisted = AppSettings.fromJson(
      Map<String, dynamic>.from(meta!['settings'] as Map),
    );
    expect(persisted.askBeforeDownloading, isTrue);
    expect(persisted.showDownloadsWhenDone, isFalse);
    expect(persisted.defaultSearchEngineUrl, 'https://kagi.com/search?q=ab');
  });

  testWidgets('switching profiles resets local search/filter state on newtab, history, and bookmarks', (
    tester,
  ) async {
    final profileB = await repo.createProfile(
      name: 'Profile B',
      switchToProfile: false,
    );
    await repo.recordVisit(url: 'https://a.example', title: 'Alpha Page');
    await repo.recordVisit(
      url: 'https://b.example',
      title: 'Beta Page',
      profileId: profileB.id,
    );
    await repo.addBookmark(title: 'Alpha BM', url: 'https://bm-a.example');
    await repo.addBookmark(
      title: 'Beta BM',
      url: 'https://bm-b.example',
      profileId: profileB.id,
    );

    // 1. rb://newtab
    await tester.pumpWidget(wrapHost(RbRoutes.newTab, onNavigate: (_) {}));
    await tester.pump();
    await tester.enterText(find.byKey(AppKeys.newTabSearchField), 'alpha query');
    await tester.pump();
    expect(
      tester.widget<TextField>(find.byKey(AppKeys.newTabSearchField)).controller?.text,
      'alpha query',
    );

    await repo.switchProfile(profileB.id);
    await tester.pump();
    expect(
      tester.widget<TextField>(find.byKey(AppKeys.newTabSearchField)).controller?.text,
      isEmpty,
    );

    // 2. rb://history
    await repo.switchProfile(kDefaultProfileId);
    await tester.pumpWidget(wrapHost(RbRoutes.history, onNavigate: (_) {}));
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'does-not-match-beta');
    await tester.pump();
    expect(find.text('Alpha Page'), findsNothing);

    await repo.switchProfile(profileB.id);
    await tester.pump();
    expect(find.text('Beta Page'), findsOneWidget);

    // 3. rb://bookmarks
    await repo.switchProfile(kDefaultProfileId);
    await tester.pumpWidget(wrapHost(RbRoutes.bookmarks, onNavigate: (_) {}));
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'does-not-match-beta');
    await tester.pump();
    expect(find.text('Alpha BM'), findsNothing);

    await repo.switchProfile(profileB.id);
    await tester.pump();
    expect(find.text('Beta BM'), findsOneWidget);
  });

  testWidgets('responsive matrix sweep across 320x480, 360x640, 480x800, 1024x768, 1280x800 and 240x150 split-screen', (
    tester,
  ) async {
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.view.devicePixelRatio = 1.0;

    await repo.recordVisit(url: 'https://flutter.dev', title: 'Flutter');
    await repo.addBookmark(title: 'Dart', url: 'https://dart.dev');

    const matrixSizes = <Size>[
      Size(320, 480),
      Size(360, 640),
      Size(480, 800),
      Size(1024, 768),
      Size(1280, 800),
    ];

    for (final size in matrixSizes) {
      tester.view.physicalSize = size;
      for (final route in <String>[
        RbRoutes.newTab,
        RbRoutes.settingsDownloads,
        RbRoutes.extensions,
        RbRoutes.downloads,
        RbRoutes.history,
        RbRoutes.bookmarks,
        RbRoutes.apps,
      ]) {
        await tester.pumpWidget(wrapHost(route, onNavigate: (_) {}));
        await tester.pumpAndSettle();
        expect(
          tester.takeException(),
          isNull,
          reason: 'Overflow or exception on $route at $size',
        );
      }
    }

    // Short split-screen + soft keyboard height on history and bookmarks.
    tester.view.physicalSize = const Size(240, 150);
    for (final route in <String>[RbRoutes.history, RbRoutes.bookmarks]) {
      await tester.pumpWidget(wrapHost(route, onNavigate: (_) {}));
      await tester.pumpAndSettle();
      expect(
        tester.takeException(),
        isNull,
        reason: 'Vertical overflow on $route at 240x150',
      );
    }
  });

  testWidgets('rapid IME valid-to-invalid custom search typing preserves user input and external updates still sync', (
    tester,
  ) async {
    await tester.pumpWidget(wrapHost(RbRoutes.settingsSearch, onNavigate: (_) {}));
    await tester.pumpAndSettle();

    final fieldFinder = find.byType(TextField);
    await tester.tap(fieldFinder);
    await tester.pump();

    // Simulate two IME edits in the same frame: valid URL then mid-typing invalid ':'.
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'http://localhost',
        selection: TextSelection.collapsed(offset: 16),
      ),
    );
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'http://localhost:',
        selection: TextSelection.collapsed(offset: 17),
      ),
    );
    await tester.pump();

    expect(
      tester.widget<TextField>(fieldFinder).controller?.text,
      'http://localhost:',
    );
    expect(repo.activeSettings.defaultSearchEngineUrl, 'http://localhost');
    expect(
      find.text('Enter a valid http:// or https:// URL template'),
      findsOneWidget,
    );

    // Genuine external update still synchronizes the controller and clears error.
    await repo.patchSettings(
      defaultSearchEngineName: 'DuckDuckGo',
      defaultSearchEngineUrl: 'https://duckduckgo.com/?q={query}',
    );
    await tester.pump();

    expect(
      tester.widget<TextField>(fieldFinder).controller?.text,
      'https://duckduckgo.com/?q={query}',
    );
    expect(
      find.text('Enter a valid http:// or https:// URL template'),
      findsNothing,
    );
  });

  testWidgets('InternalPageHost guards unawaited persistence failures without leaking unhandled async exceptions', (
    tester,
  ) async {
    final failingStore = _CompleterPersistenceStore();
    final failingRepo = ProfileRepository(persistenceStore: failingStore);
    addTearDown(failingRepo.dispose);
    await failingRepo.initialize();

    await tester.pumpWidget(
      MaterialApp(
        home: InternalPageHost(
          url: RbRoutes.settingsDownloads,
          profileRepository: failingRepo,
          onNavigate: (_) {},
        ),
      ),
    );
    await tester.pump();

    failingStore.throwOnWrite = true;
    await tester.tap(find.byKey(AppKeys.settingsAskBeforeDownloadingSwitch));
    await tester.pump();
    await tester.runAsync(() => pumpEventQueue());

    expect(failingRepo.activeSettings.askBeforeDownloading, isTrue);
    expect(tester.takeException(), isNull);
  });
}
