import 'package:flutter_test/flutter_test.dart';
import 'package:rogue_browser/src/contracts/app_keys.dart';
import 'package:rogue_browser/src/contracts/models.dart';
import 'package:rogue_browser/src/contracts/webview_port.dart';
import 'package:rogue_browser/src/state/tab_manager.dart';

void main() {
  test('create, select, close, and auto-create new tab on last close', () {
    final manager = TabManager();
    final t1 = manager.createTab(url: 'https://sarah-rogue.me');
    final t2 = manager.createTab(url: 'https://dart.dev');

    expect(manager.activeProfileTabs.length, 2);
    expect(manager.activeTabId, t2.id);

    manager.selectTab(t1.id);
    expect(manager.activeTabId, t1.id);

    manager.closeTab(t1.id);
    expect(manager.activeProfileTabs.length, 1);
    expect(manager.activeTabId, t2.id);

    // Closing the final tab automatically creates a fresh rb://newtab.
    manager.closeTab(t2.id);
    expect(manager.activeProfileTabs.length, 1);
    expect(manager.activeTab?.url, RbRoutes.newTab);
  });

  test('pinned tabs stay left and reorderTab is clamped within partition', () {
    final manager = TabManager();
    final u1 = manager.createTab(url: 'https://u1.example');
    final u2 = manager.createTab(url: 'https://u2.example');
    final p1 = manager.createTab(url: 'https://p1.example', isPinned: true);

    expect(manager.activeProfileTabs.map((t) => t.id).toList(), <String>[
      p1.id,
      u1.id,
      u2.id,
    ]);

    manager.setPinned(u2.id, true);
    expect(manager.activeProfileTabs.map((t) => t.id).toList(), <String>[
      p1.id,
      u2.id,
      u1.id,
    ]);

    // Attempt to drag unpinned u1 (index 2) into pinned slot 0 -> clamped to index 2.
    manager.reorderTab(2, 0);
    expect(manager.activeProfileTabs.map((t) => t.id).toList(), <String>[
      p1.id,
      u2.id,
      u1.id,
    ]);

    // Reorder pinned tab p1 (index 0) after u2 (index 2) -> stays in pinned partition.
    manager.reorderTab(0, 2);
    expect(manager.activeProfileTabs.map((t) => t.id).toList(), <String>[
      u2.id,
      p1.id,
      u1.id,
    ]);
  });

  test('closed-tab LIFO stack restores normal tabs and ignores incognito tabs', () {
    final manager = TabManager(autoCreateNewTabOnLastClose: false);
    final normal1 = manager.createTab(url: 'https://one.example');
    final normal2 = manager.createTab(url: 'https://two.example');
    final incog = manager.createTab(
      url: 'https://secret.example',
      isIncognito: true,
    );

    manager.closeTab(incog.id);
    expect(manager.canReopenClosedTab(), isFalse);
    expect(manager.closedTabsFor('default'), isEmpty);

    manager.closeTab(normal1.id);
    manager.closeTab(normal2.id);
    expect(manager.canReopenClosedTab(), isTrue);

    final reopened2 = manager.reopenLastClosedTab();
    expect(reopened2?.url, 'https://two.example');

    final reopened1 = manager.reopenLastClosedTab();
    expect(reopened1?.url, 'https://one.example');
    expect(manager.canReopenClosedTab(), isFalse);

    // closeAllIncognitoTabs closes incognito tabs without pushing to stack.
    manager.createTab(url: 'https://incog2.example', isIncognito: true);
    manager.closeAllIncognitoTabs();
    expect(manager.activeProfileTabs.any((t) => t.isIncognito), isFalse);
    expect(manager.canReopenClosedTab(), isFalse);
  });

  test('profile tab isolation and switchProfile', () {
    final manager = TabManager();
    manager.createTab(url: 'https://default.example');
    manager.switchProfile('work');
    expect(manager.activeProfileId, 'work');
    expect(manager.activeProfileTabs.length, 1);
    expect(manager.activeTab?.url, RbRoutes.newTab);

    manager.createTab(url: 'https://work.example');
    expect(manager.tabsFor('default').length, 1);
    expect(manager.tabsFor('work').length, 2);

    manager.removeProfileTabs('work');
    expect(manager.tabsFor('work'), isEmpty);
  });

  test('handleWebViewEvent normalizes chrome://, updates loading, and gates onPageCommitted', () {
    final committed = <BrowserTab>[];
    final manager = TabManager(onPageCommitted: committed.add);
    final normalTab = manager.createTab(url: RbRoutes.newTab);
    final incogTab = manager.createTab(
      url: RbRoutes.newTab,
      isIncognito: true,
    );

    manager.attachWebView(normalTab.id, 42);
    expect(manager.tabById(normalTab.id)?.webViewId, 42);

    manager.handleWebViewEvent(
      normalTab.id,
      const PageStartedEvent('chrome://settings/downloads'),
    );
    expect(
      manager.tabById(normalTab.id)?.url,
      RbRoutes.settingsDownloads,
    );

    manager.handleWebViewEvent(
      normalTab.id,
      const PageStartedEvent('https://sarah-rogue.me'),
    );
    expect(manager.tabById(normalTab.id)?.isLoading, isTrue);

    manager.handleWebViewEvent(normalTab.id, const ProgressChangedEvent(60));
    expect(manager.tabById(normalTab.id)?.progress, closeTo(0.6, 0.001));

    manager.handleWebViewEvent(
      normalTab.id,
      const PageFinishedEvent(
        'https://sarah-rogue.me',
        title: 'Example Domain',
        canGoBack: true,
        canGoForward: false,
      ),
    );
    final finished = manager.tabById(normalTab.id)!;
    expect(finished.isLoading, isFalse);
    expect(finished.title, 'Example Domain');
    expect(finished.canGoBack, isTrue);
    expect(committed.length, 1);

    // Incognito finished navigation must NOT invoke onPageCommitted.
    manager.handleWebViewEvent(
      incogTab.id,
      const PageFinishedEvent('https://private.example', title: 'Private'),
    );
    expect(committed.length, 1);

    // Uppercase HTTPS:// / HTTP:// schemes still invoke onPageCommitted.
    manager.handleWebViewEvent(
      normalTab.id,
      const PageFinishedEvent('HTTPS://SARAH-ROGUE.ME/', title: 'Upper HTTPS'),
    );
    expect(committed.length, 2);
    expect(committed.last.url, 'HTTPS://SARAH-ROGUE.ME/');

    manager.handleWebViewEvent(
      normalTab.id,
      const PageFinishedEvent('HTTP://EXAMPLE.ORG/page', title: 'Upper HTTP'),
    );
    expect(committed.length, 3);
    expect(committed.last.url, 'HTTP://EXAMPLE.ORG/page');
  });

  test('resolveOmniboxInput handles internal, chrome redirect, web URLs, localhost, IPv4, and search', () {
    expect(
      TabManager.resolveOmniboxInput('   ').resolvedUrl,
      RbRoutes.newTab,
    );

    final chromeRedirect = TabManager.resolveOmniboxInput(
      'chrome://settings/downloads?a=1',
    );
    expect(chromeRedirect.type, OmniboxResolutionType.internalUrl);
    expect(chromeRedirect.wasRedirectedFromChrome, isTrue);
    expect(chromeRedirect.resolvedUrl, 'rb://settings/downloads?a=1');

    expect(
      TabManager.resolveOmniboxInput('https://flutter.dev').resolvedUrl,
      'https://flutter.dev',
    );
    expect(
      TabManager.resolveOmniboxInput('localhost:3000/app').resolvedUrl,
      'http://localhost:3000/app',
    );
    expect(
      TabManager.resolveOmniboxInput('127.0.0.1:8080/test').resolvedUrl,
      'http://127.0.0.1:8080/test',
    );
    expect(
      TabManager.resolveOmniboxInput('sarah-rogue.me/docs').resolvedUrl,
      'https://sarah-rogue.me/docs',
    );

    final search = TabManager.resolveOmniboxInput('flutter webview');
    expect(search.type, OmniboxResolutionType.searchQuery);
    expect(
      search.resolvedUrl,
      'https://www.google.com/search?q=flutter+webview',
    );

    final singleWord = TabManager.resolveOmniboxInput('weather');
    expect(singleWord.type, OmniboxResolutionType.searchQuery);
    expect(singleWord.resolvedUrl, 'https://www.google.com/search?q=weather');
  });

  test('resolveOmniboxInput resolves bare IPv6 literals and rejects malformed brackets', () {
    final loopback = TabManager.resolveOmniboxInput('[::1]');
    expect(loopback.type, OmniboxResolutionType.webUrl);
    expect(loopback.resolvedUrl, 'http://[::1]');

    final loopbackPort = TabManager.resolveOmniboxInput('[::1]:8080');
    expect(loopbackPort.type, OmniboxResolutionType.webUrl);
    expect(loopbackPort.resolvedUrl, 'http://[::1]:8080');

    final v6 = TabManager.resolveOmniboxInput('[2001:db8::1]');
    expect(v6.type, OmniboxResolutionType.webUrl);
    expect(v6.resolvedUrl, 'http://[2001:db8::1]');

    final v6PortPath = TabManager.resolveOmniboxInput('[2001:db8::1]:8443/path');
    expect(v6PortPath.type, OmniboxResolutionType.webUrl);
    expect(v6PortPath.resolvedUrl, 'http://[2001:db8::1]:8443/path');

    for (final invalid in <String>[
      '[not ipv6',
      '[not-ipv6]',
      '[]',
      '[::1',
      '[::1]:',
      '[::1]:99999',
      '[::1]:+80',
      '[::1]extra',
    ]) {
      final res = TabManager.resolveOmniboxInput(invalid);
      expect(
        res.type,
        OmniboxResolutionType.searchQuery,
        reason: 'Expected $invalid to fall back to searchQuery',
      );
    }
  });

  test('buildSiteInfo classifies internal, https, http, and about:blank', () {
    final rbInfo = TabManager.buildSiteInfo(
      const BrowserTab(id: '1', profileId: 'default', url: RbRoutes.settings, title: 'Settings'),
    );
    expect(rbInfo.isInternal, isTrue);
    expect(rbInfo.isSecure, isTrue);

    final httpsInfo = TabManager.buildSiteInfo(
      const BrowserTab(id: '2', profileId: 'default', url: 'https://sarah-rogue.me/a', title: 'Ex'),
    );
    expect(httpsInfo.isInternal, isFalse);
    expect(httpsInfo.isSecure, isTrue);
    expect(httpsInfo.host, 'sarah-rogue.me');

    final httpInfo = TabManager.buildSiteInfo(
      const BrowserTab(id: '3', profileId: 'default', url: 'http://sarah-rogue.me', title: 'Ex'),
    );
    expect(httpInfo.isSecure, isFalse);
    expect(httpInfo.securityLabel, 'Not secure');
    expect(httpInfo.isFile, isFalse);
  });

  test('buildSiteInfo marks local and shared files, as Chrome does', () {
    for (final url in <String>[
      'content://com.android.providers.downloads.documents/document/msf%3A1',
      'file:///sdcard/Download/page.html',
    ]) {
      final info = TabManager.buildSiteInfo(
        BrowserTab(id: '4', profileId: 'default', url: url, title: 'Page'),
      );
      expect(info.isFile, isTrue, reason: url);
      expect(info.isSecure, isFalse, reason: url);
      expect(info.securityLabel, "You're viewing a local or shared file");
    }
    final blank = TabManager.buildSiteInfo(
      const BrowserTab(
        id: '5',
        profileId: 'default',
        url: 'about:blank',
        title: '',
      ),
    );
    expect(blank.isFile, isFalse);
  });

  test('view-source: and a web address opens its source, as in Chrome', () {
    for (final (typed, resolved) in <(String, String)>[
      (
        'view-source:https://sarah-rogue.me/',
        'view-source:https://sarah-rogue.me/',
      ),
      ('view-source:sarah-rogue.me', 'view-source:https://sarah-rogue.me'),
      (
        '  VIEW-SOURCE:https://sarah-rogue.me/a?b=1 ',
        'view-source:https://sarah-rogue.me/a?b=1',
      ),
    ]) {
      final res = TabManager.resolveOmniboxInput(typed);
      expect(res.type, OmniboxResolutionType.webUrl, reason: typed);
      expect(res.resolvedUrl, resolved, reason: typed);
    }
    // Not a web address after it: a search, as Chrome treats it.
    expect(
      TabManager.resolveOmniboxInput('view-source:hello world').type,
      OmniboxResolutionType.searchQuery,
    );
    expect(
      TabManager.resolveOmniboxInput('view-source:rb://newtab').type,
      OmniboxResolutionType.searchQuery,
    );
  });

  test('a content: address, as a file manager hands one over, is a page', () {
    final res = TabManager.resolveOmniboxInput(
      'content://com.android.providers.downloads.documents/document/1',
    );
    expect(res.type, OmniboxResolutionType.webUrl);
    expect(
      res.resolvedUrl,
      'content://com.android.providers.downloads.documents/document/1',
    );
  });

  group('split view', () {
    late TabManager manager;
    late List<String> ids;
    List<String> order() => manager.activeProfileTabs.map((t) => t.id).toList();

    setUp(() {
      manager = TabManager();
      ids = <String>[
        for (final name in <String>['a', 'b', 'c', 'd'])
          manager.createTab(url: 'https://$name.sarah-rogue.me/').id,
      ];
    });

    test('an inactive tab joins the active one, keeping their order', () {
      // [d] is active; [a] is left of it, so [a] becomes the left view.
      final split = manager.createSplit(ids[3], ids[0])!;
      expect(split.startId, ids[0]);
      expect(split.endId, ids[3]);
      expect(order(), <String>[ids[1], ids[2], ids[0], ids[3]]);
      expect(manager.splitFor(ids[0]), same(split));
      expect(manager.splitFor(ids[3]), same(split));
      expect(manager.splitFor(ids[1]), isNull);

      manager.separateSplit(ids[3]);
      expect(manager.splitFor(ids[0]), isNull);
      expect(order(), <String>[ids[1], ids[2], ids[0], ids[3]]);
    });

    test('the active tab splits with a tab chooser beside it', () {
      manager.selectTab(ids[1]);
      final created = manager.splitActiveWithNewTab()!;
      expect(created.url, RbRoutes.splitViewNewTab);
      expect(created.title, 'Choose a tab');
      expect(manager.activeTabId, created.id);
      expect(order(), <String>[ids[0], ids[1], created.id, ids[2], ids[3]]);
      expect(manager.splitFor(ids[1])!.endId, created.id);

      // Choosing [d] puts it in the chooser's place; the chooser closes.
      manager.replaceInSplit(created.id, ids[3]);
      expect(manager.tabById(created.id), isNull);
      expect(order(), <String>[ids[0], ids[1], ids[3], ids[2]]);
      final split = manager.splitFor(ids[1])!;
      expect((split.startId, split.endId), (ids[1], ids[3]));
      expect(manager.activeTabId, ids[3]);
    });

    test('a lone tab, or an incognito one, splits with a new tab page', () {
      final lone = TabManager();
      lone.createTab(url: 'https://a.sarah-rogue.me/');
      expect(lone.splitActiveWithNewTab()!.url, RbRoutes.newTab);

      manager.createTab(url: 'https://e.sarah-rogue.me/', isIncognito: true);
      expect(manager.splitActiveWithNewTab()!.url, RbRoutes.newTab);
    });

    test('reverse, stack and resize', () {
      final split = manager.createSplit(ids[3], ids[2])!;
      manager.setSplitRatio(ids[2], 0.3);
      manager.reverseSplit(ids[2]);
      expect((split.startId, split.endId), (ids[3], ids[2]));
      expect(order().sublist(2), <String>[ids[3], ids[2]]);
      expect(split.ratio, closeTo(0.7, 1e-9));

      manager.setSplitRatio(ids[2], 0.05);
      expect(split.ratio, 0.2);
      manager.setSplitRatio(ids[2], 0.95);
      expect(split.ratio, 0.8);

      manager.setSplitStacked(ids[3], true);
      expect(split.stacked, isTrue);
    });

    test('a tab swaps into a view, taking its place', () {
      final split = manager.createSplit(ids[3], ids[2])!;
      manager.swapIntoSplit(ids[0], ids[3]);
      expect((split.startId, split.endId), (ids[2], ids[0]));
      expect(order(), <String>[ids[3], ids[1], ids[2], ids[0]]);
      // The active view was swapped out: its replacement is active.
      expect(manager.activeTabId, ids[0]);
    });

    test('closing a view ends the split', () {
      manager.createSplit(ids[3], ids[2]);
      manager.closeTab(ids[3]);
      expect(manager.splitFor(ids[2]), isNull);
    });

    test('a split is pinned and moved as one', () {
      manager.createSplit(ids[3], ids[2]);
      manager.setPinned(ids[3], true);
      expect(order().take(2), <String>[ids[2], ids[3]]);
      expect(manager.tabById(ids[2])!.isPinned, isTrue);
      manager.setPinned(ids[2], false);
      expect(manager.tabById(ids[3])!.isPinned, isFalse);
      expect(order(), <String>[ids[0], ids[1], ids[2], ids[3]]);

      // Dragging the start view to the front brings the end view along.
      manager.reorderTab(2, 0);
      expect(order(), <String>[ids[2], ids[3], ids[0], ids[1]]);
    });

    test("a tab dropped between a split's views lands after them", () {
      manager.createSplit(ids[1], ids[2]);
      // Move [d] (index 3) to index 2, between [b] and [c].
      manager.reorderTab(3, 2);
      expect(order(), <String>[ids[0], ids[1], ids[2], ids[3]]);
      manager.reorderTab(0, 2);
      expect(order(), <String>[ids[1], ids[2], ids[0], ids[3]]);
    });
  });
}
