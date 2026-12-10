import 'package:flutter_test/flutter_test.dart';
import 'package:rogue_browser/src/contracts/app_keys.dart';
import 'package:rogue_browser/src/routing/internal_url_router.dart';

void main() {
  test('isChromeUrl, isRbUrl, and isInternalUrl detect schemes case-insensitively', () {
    expect(InternalUrlRouter.isChromeUrl('chrome://settings'), isTrue);
    expect(InternalUrlRouter.isChromeUrl('  CHROME://history'), isTrue);
    expect(InternalUrlRouter.isChromeUrl('rb://settings'), isFalse);

    expect(InternalUrlRouter.isRbUrl('rb://newtab'), isTrue);
    expect(InternalUrlRouter.isRbUrl('RB://Apps'), isTrue);
    expect(InternalUrlRouter.isRbUrl('https://sarah-rogue.me'), isFalse);

    expect(InternalUrlRouter.isInternalUrl('chrome://bookmarks'), isTrue);
    expect(InternalUrlRouter.isInternalUrl('rb://bookmarks'), isTrue);
    expect(InternalUrlRouter.isInternalUrl('https://sarah-rogue.me'), isFalse);
  });

  test('redirectChromeToRb redirects chrome://* preserving subpath, query, and fragment', () {
    expect(
      InternalUrlRouter.redirectChromeToRb('chrome://settings'),
      RbRoutes.settings,
    );
    expect(
      InternalUrlRouter.redirectChromeToRb(
        'CHROME://Settings/downloads?highlight=location#top',
      ),
      'rb://settings/downloads?highlight=location#top',
    );
    expect(
      InternalUrlRouter.redirectChromeToRb('https://sarah-rogue.me'),
      'https://sarah-rogue.me',
    );
  });

  test('parse resolves all RbRoutes and settings sections accurately', () {
    expect(InternalUrlRouter.parse(RbRoutes.newTab).kind, InternalPageKind.newTab);
    expect(
      InternalUrlRouter.parse(RbRoutes.extensions).kind,
      InternalPageKind.extensions,
    );
    expect(
      InternalUrlRouter.parse(RbRoutes.downloads).kind,
      InternalPageKind.downloads,
    );
    expect(
      InternalUrlRouter.parse(RbRoutes.history).kind,
      InternalPageKind.history,
    );
    expect(
      InternalUrlRouter.parse(RbRoutes.bookmarks).kind,
      InternalPageKind.bookmarks,
    );
    expect(InternalUrlRouter.parse(RbRoutes.apps).kind, InternalPageKind.apps);

    final settingsRoot = InternalUrlRouter.parse('rb://settings/');
    expect(settingsRoot.kind, InternalPageKind.settings);
    expect(settingsRoot.settingsSection, SettingsSection.downloads);
    expect(settingsRoot.canonicalUrl, RbRoutes.settings);

    final chromeRoot = InternalUrlRouter.parse('chrome://settings');
    expect(chromeRoot.kind, InternalPageKind.settings);
    expect(chromeRoot.wasRedirectedFromChrome, isTrue);
    expect(chromeRoot.settingsSection, SettingsSection.downloads);
    expect(chromeRoot.canonicalUrl, RbRoutes.settings);

    final sections = <(String, SettingsSection)>[
      (RbRoutes.settingsDownloads, SettingsSection.downloads),
      (RbRoutes.settingsAppearance, SettingsSection.appearance),
      (RbRoutes.settingsSearch, SettingsSection.search),
      (RbRoutes.settingsStartup, SettingsSection.startup),
      (RbRoutes.settingsPrivacy, SettingsSection.privacy),
      (RbRoutes.settingsAbout, SettingsSection.about),
    ];
    for (final (route, expectedSection) in sections) {
      final match = InternalUrlRouter.parse(route);
      expect(match.kind, InternalPageKind.settings);
      expect(match.settingsSection, expectedSection);
      expect(match.canonicalUrl, route);
      expect(InternalUrlRouter.settingsUrlFor(expectedSection), route);
    }
  });

  test("Chrome's chrome://settings/onStartup opens On startup", () {
    final match = InternalUrlRouter.parse('chrome://settings/onStartup');
    expect(match.kind, InternalPageKind.settings);
    expect(match.settingsSection, SettingsSection.startup);
    expect(match.canonicalUrl, RbRoutes.settingsStartup);
  });

  test('parse preserves query/fragment and handles unknown routes', () {
    final chromeHistory = InternalUrlRouter.parse(
      'chrome://history?q=flutter#latest',
    );
    expect(chromeHistory.kind, InternalPageKind.history);
    expect(chromeHistory.wasRedirectedFromChrome, isTrue);
    expect(chromeHistory.canonicalUrl, 'rb://history?q=flutter#latest');
    expect(chromeHistory.queryParameters['q'], 'flutter');
    expect(chromeHistory.fragment, 'latest');

    final unknownRb = InternalUrlRouter.parse('rb://nonexistent/page');
    expect(unknownRb.kind, InternalPageKind.unknown);
    expect(unknownRb.isKnown, isFalse);

    final externalUrl = InternalUrlRouter.parse('https://sarah-rogue.me');
    expect(externalUrl.kind, InternalPageKind.unknown);
    expect(InternalUrlRouter.titleFor(externalUrl), 'Page Not Found');
  });

  test('parse collapses multi-slash root paths while preserving subpaths', () {
    final newTabMulti = InternalUrlRouter.parse('rb://newtab///');
    expect(newTabMulti.kind, InternalPageKind.newTab);
    expect(newTabMulti.canonicalUrl, RbRoutes.newTab);
    expect(newTabMulti.subpath, '');

    final settingsMulti = InternalUrlRouter.parse('rb://settings///');
    expect(settingsMulti.kind, InternalPageKind.settings);
    expect(settingsMulti.settingsSection, SettingsSection.downloads);
    expect(settingsMulti.canonicalUrl, RbRoutes.settings);
    expect(settingsMulti.subpath, '');

    final chromeSettingsMulti = InternalUrlRouter.parse(
      'chrome://settings///?q=1#top',
    );
    expect(chromeSettingsMulti.kind, InternalPageKind.settings);
    expect(chromeSettingsMulti.wasRedirectedFromChrome, isTrue);
    expect(chromeSettingsMulti.canonicalUrl, 'rb://settings?q=1#top');
    expect(chromeSettingsMulti.subpath, '');

    final downloadsMulti = InternalUrlRouter.parse('rb://settings/downloads///');
    expect(downloadsMulti.kind, InternalPageKind.settings);
    expect(downloadsMulti.settingsSection, SettingsSection.downloads);
    expect(downloadsMulti.canonicalUrl, RbRoutes.settingsDownloads);
    expect(downloadsMulti.subpath, '/downloads');
  });

  test('handles empty chrome host, triple slash, unknown subpaths, trailing whitespace, and match equality', () {
    final emptyChrome = InternalUrlRouter.parse('chrome://');
    expect(emptyChrome.kind, InternalPageKind.unknown);
    expect(emptyChrome.isKnown, isFalse);
    expect(emptyChrome.wasRedirectedFromChrome, isTrue);

    final tripleSlashChrome = InternalUrlRouter.parse('chrome:///settings');
    expect(tripleSlashChrome.kind, InternalPageKind.unknown);
    expect(tripleSlashChrome.wasRedirectedFromChrome, isTrue);

    final unknownChromeSub = InternalUrlRouter.parse('chrome://unknown/sub?a=1');
    expect(unknownChromeSub.kind, InternalPageKind.unknown);
    expect(unknownChromeSub.wasRedirectedFromChrome, isTrue);
    expect(unknownChromeSub.canonicalUrl, 'rb://unknown/sub?a=1');
    expect(unknownChromeSub.queryParameters['a'], '1');

    final unknownSettingsSection = InternalUrlRouter.parse(
      '  rb://settings/unknown  ',
    );
    expect(unknownSettingsSection.kind, InternalPageKind.settings);
    expect(unknownSettingsSection.settingsSection, SettingsSection.downloads);
    expect(unknownSettingsSection.subpath, '/unknown');
    expect(unknownSettingsSection.canonicalUrl, 'rb://settings/unknown');

    const matchA = InternalRouteMatch(
      kind: InternalPageKind.history,
      originalUrl: 'rb://history?a=1&b=2',
      canonicalUrl: 'rb://history?a=1&b=2',
      wasRedirectedFromChrome: false,
      queryParameters: <String, String>{'a': '1', 'b': '2'},
    );
    const matchB = InternalRouteMatch(
      kind: InternalPageKind.history,
      originalUrl: 'rb://history?a=1&b=2',
      canonicalUrl: 'rb://history?a=1&b=2',
      wasRedirectedFromChrome: false,
      queryParameters: <String, String>{'b': '2', 'a': '1'},
    );
    const matchC = InternalRouteMatch(
      kind: InternalPageKind.bookmarks,
      originalUrl: 'rb://bookmarks',
      canonicalUrl: 'rb://bookmarks',
      wasRedirectedFromChrome: false,
    );

    expect(matchA, equals(matchB));
    expect(matchA.hashCode, equals(matchB.hashCode));
    expect(matchA, isNot(equals(matchC)));
  });
}
