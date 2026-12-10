import 'package:flutter_test/flutter_test.dart';
import 'package:rogue_browser/src/contracts/app_keys.dart';
import 'package:rogue_browser/src/contracts/models.dart';
import 'package:rogue_browser/src/contracts/persistence_port.dart';
import 'package:rogue_browser/src/state/startup_session.dart';
import 'package:rogue_browser/src/state/tab_manager.dart';

void main() {
  const profile = 'p1';

  group('SavedSession', () {
    test('keeps no incognito tab, and the active tab among the rest', () {
      final tabs = TabManager(initialProfileId: profile);
      tabs.createTab(url: 'https://sarah-rogue.me/', profileId: profile);
      tabs.createTab(url: 'https://secret.test/', isIncognito: true);
      final blog = tabs.createTab(
        url: 'https://sarah-rogue.me/blog/',
        isPinned: true,
      );
      tabs.selectTab(blog.id);

      final session = SavedSession.of(
        tabs.tabsFor(profile),
        tabs.activeTabIdFor(profile),
      );

      expect(session.tabs.map((t) => t.url), <String>[
        'https://sarah-rogue.me/blog/',
        'https://sarah-rogue.me/',
      ]);
      expect(session.tabs.first.isPinned, isTrue);
      expect(session.activeIndex, 0);
    });

    test('reads back what it wrote, and nothing from junk', () {
      const session = SavedSession(
        tabs: <SavedTab>[
          SavedTab(url: 'https://sarah-rogue.me/', title: 'welcome'),
          SavedTab(url: RbRoutes.newTab, isPinned: true),
        ],
        activeIndex: 1,
      );
      final back = SavedSession.fromJson(session.toJson())!;
      expect(back.tabs.map((t) => t.url), <String>[
        'https://sarah-rogue.me/',
        RbRoutes.newTab,
      ]);
      expect(back.tabs.last.isPinned, isTrue);
      expect(back.activeIndex, 1);

      expect(SavedSession.fromJson(null), isNull);
      expect(SavedSession.fromJson(<String, dynamic>{'tabs': 'no'}), isNull);
      final fixed = SavedSession.fromJson(<String, dynamic>{
        'tabs': <Object?>[
          7,
          <String, dynamic>{'url': ''},
          <String, dynamic>{'url': 'https://sarah-rogue.me/'},
        ],
        'active': 9,
      })!;
      expect(fixed.tabs.single.url, 'https://sarah-rogue.me/');
      expect(fixed.activeIndex, 0);
    });
  });

  group('StartupSessionStore', () {
    const session = SavedSession(
      tabs: <SavedTab>[SavedTab(url: 'https://sarah-rogue.me/')],
    );

    test('saves only for "Continue where you left off"', () async {
      final store = InMemoryPersistenceStore();
      final sessions = StartupSessionStore(store);

      await sessions.save(profile, const AppSettings(), session);
      expect(await sessions.load(profile), isNull);

      await sessions.save(
        profile,
        const AppSettings(startupMode: StartupMode.continueWhereLeftOff),
        session,
      );
      expect(
        (await sessions.load(profile))!.tabs.single.url,
        'https://sarah-rogue.me/',
      );
    });

    test('forgets the tabs when the setting changes away', () async {
      final store = InMemoryPersistenceStore();
      final sessions = StartupSessionStore(store);
      await sessions.save(
        profile,
        const AppSettings(startupMode: StartupMode.continueWhereLeftOff),
        session,
      );
      await sessions.save(
        profile,
        const AppSettings(startupMode: StartupMode.specificPages),
        session,
      );
      expect(await store.listKeys(prefix: 'profiles/$profile/'), isEmpty);
    });
  });

  group('openStartupTabs', () {
    const session = SavedSession(
      tabs: <SavedTab>[
        SavedTab(url: 'https://sarah-rogue.me/'),
        SavedTab(url: 'https://sarah-rogue.me/blog/', isPinned: true),
      ],
      activeIndex: 1,
    );

    test('opens nothing for the new tab page', () {
      final tabs = TabManager(initialProfileId: profile);
      final opened = openStartupTabs(
        tabManager: tabs,
        profileId: profile,
        settings: const AppSettings(),
        session: session,
      );
      expect(opened, isFalse);
      expect(tabs.tabsFor(profile), isEmpty);
    });

    test('brings the last tabs back for "Continue where you left off"', () {
      final tabs = TabManager(initialProfileId: profile);
      final opened = openStartupTabs(
        tabManager: tabs,
        profileId: profile,
        settings: const AppSettings(
          startupMode: StartupMode.continueWhereLeftOff,
        ),
        session: session,
      );
      expect(opened, isTrue);
      final open = tabs.tabsFor(profile);
      expect(open.map((t) => t.url), <String>[
        'https://sarah-rogue.me/blog/',
        'https://sarah-rogue.me/',
      ]);
      expect(open.first.isPinned, isTrue);
      expect(tabs.activeTabIdFor(profile), open.first.id);
    });

    test('continuing with nothing saved opens nothing', () {
      final tabs = TabManager(initialProfileId: profile);
      expect(
        openStartupTabs(
          tabManager: tabs,
          profileId: profile,
          settings: const AppSettings(
            startupMode: StartupMode.continueWhereLeftOff,
          ),
        ),
        isFalse,
      );
    });

    test('opens the specific pages, the first one active', () {
      final tabs = TabManager(initialProfileId: profile);
      final opened = openStartupTabs(
        tabManager: tabs,
        profileId: profile,
        settings: const AppSettings(
          startupMode: StartupMode.specificPages,
          startupPages: <String>[
            'https://sarah-rogue.me/',
            ' ',
            'https://sarah-rogue.me/about/',
          ],
        ),
      );
      expect(opened, isTrue);
      final open = tabs.tabsFor(profile);
      expect(open.map((t) => t.url), <String>[
        'https://sarah-rogue.me/',
        'https://sarah-rogue.me/about/',
      ]);
      expect(tabs.activeTabIdFor(profile), open.first.id);
    });

    test('a link that started Rogue takes the specific pages\' place', () {
      final tabs = TabManager(initialProfileId: profile);
      expect(
        openStartupTabs(
          tabManager: tabs,
          profileId: profile,
          settings: const AppSettings(
            startupMode: StartupMode.specificPages,
            startupPages: <String>['https://sarah-rogue.me/'],
          ),
          hasLaunchUrl: true,
        ),
        isFalse,
      );
      expect(tabs.tabsFor(profile), isEmpty);
    });
  });

  test('AppSettings keeps the startup choice in its JSON', () {
    const settings = AppSettings(
      startupMode: StartupMode.specificPages,
      startupPages: <String>['https://sarah-rogue.me/'],
    );
    final back = AppSettings.fromJson(settings.toJson());
    expect(back, settings);
    expect(
      AppSettings.fromJson(<String, dynamic>{'startupMode': 'bogus'})
          .startupMode,
      StartupMode.newTabPage,
    );
  });
}
