import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rogue_browser/src/contracts/app_keys.dart';
import 'package:rogue_browser/src/contracts/models.dart';
import 'package:rogue_browser/src/contracts/webview_port.dart';

import 'support/e2e_harness.dart';
import 'support/viewport_presets.dart';

void main() {
  group('A11: Standalone PWA Window (RoguePwaApp), PWA Menu & Extensions Button (Tier 1)', () {
    testWidgets(
      'T1-A11-01 (F5.1): RoguePwaApp renders Chromium-style title bar with title, origin, Extensions, and 3-dots',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpPwaApp(
          tester,
          appId: 'pwa_docs',
          initialUrl: 'https://docs.sarah-rogue.me/home',
          title: 'Docs PWA',
          profileId: 'default',
          viewportSize: ViewportPresets.pwaDefault,
        );

        expect(find.byKey(AppKeys.pwaShell), findsOneWidget);
        expect(find.byKey(AppKeys.pwaTitleBar), findsOneWidget);
        expect(find.text('Docs PWA'), findsWidgets);
        expect(find.textContaining('docs.sarah-rogue.me'), findsWidgets);
        expect(find.byKey(AppKeys.pwaExtensionsButton), findsOneWidget);
        expect(find.byKey(AppKeys.pwaMenuButton), findsOneWidget);
        rig.expectNoOverflow(tester);
      },
    );

    testWidgets(
      'T1-A11-02 (F5.1): PWA Extensions popup lists Full access extensions and Manage extensions button',
      (tester) async {
        final rig = await E2ETestRig.create();
        final now = DateTime.now().toUtc();
        rig.extensionService!.seedExtensions(<ExtensionRecord>[
          ExtensionRecord(
            id: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
            name: 'Full Access Blocker',
            version: '1.0.0',
            installPath: '${rig.directories.extensionsDir}/aaa',
            hostPermissions: const <String>['<all_urls>'],
            enabledByProfile: const <String, bool>{'default': true},
            fullAccessByProfile: const <String, bool>{'default': true},
            installedAt: now,
          ),
          ExtensionRecord(
            id: 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
            name: 'Scoped Helper',
            version: '1.0.0',
            installPath: '${rig.directories.extensionsDir}/bbb',
            hostPermissions: const <String>['https://only-one.example.org/*'],
            enabledByProfile: const <String, bool>{'default': true},
            fullAccessByProfile: const <String, bool>{'default': false},
            installedAt: now,
          ),
        ]);

        await rig.pumpPwaApp(tester, viewportSize: ViewportPresets.pwaDefault);
        await tester.tap(find.byKey(AppKeys.pwaExtensionsButton));
        await tester.pumpAndSettle();

        expect(find.byKey(AppKeys.pwaExtensionsPopup), findsOneWidget);
        expect(find.textContaining('Full access'), findsWidgets);
        expect(find.textContaining('Full Access Blocker'), findsOneWidget);
        expect(find.textContaining('Scoped Helper'), findsNothing);
        expect(find.byKey(AppKeys.pwaManageExtensionsButton), findsOneWidget);
      },
    );

    testWidgets(
      'T1-A11-03 (F5.1): PWA 3-dots menu exposes App info, Copy URL, Open in Rogue Browser, Uninstall, Print, Find and Edit',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpPwaApp(
          tester,
          initialUrl: 'https://app.sarah-rogue.me/board',
          title: 'Board App',
          viewportSize: ViewportPresets.pwaDefault,
        );

        await tester.tap(find.byKey(AppKeys.pwaMenuButton));
        await tester.pumpAndSettle();

        expect(find.byKey(AppKeys.pwaMenuPopup), findsOneWidget);
        expect(find.byKey(AppKeys.pwaMenuAppInfo), findsOneWidget);
        expect(find.byKey(AppKeys.pwaMenuCopyUrl), findsOneWidget);
        expect(find.byKey(AppKeys.pwaMenuOpenInBrowser), findsOneWidget);
        expect(find.byKey(AppKeys.pwaMenuUninstall), findsOneWidget);
        expect(find.byKey(AppKeys.pwaMenuPrint), findsOneWidget);
        expect(find.byKey(AppKeys.pwaMenuFindAndEdit), findsOneWidget);

        await tester.tap(find.byKey(AppKeys.pwaMenuFindAndEdit));
        await tester.pumpAndSettle();

        expect(find.byKey(AppKeys.pwaMenuFind), findsOneWidget);
        expect(find.byKey(AppKeys.pwaMenuCut), findsOneWidget);
        expect(find.byKey(AppKeys.pwaMenuCopy), findsOneWidget);
        expect(find.byKey(AppKeys.pwaMenuPaste), findsOneWidget);

        await tester.tap(find.byKey(AppKeys.pwaMenuCopy));
        await tester.pumpAndSettle();
        expect(
          rig.activeWebView?.editCommands,
          contains(WebViewEditCommand.copy),
        );
      },
    );

    testWidgets(
      'T1-A11-04 (F5.1): Open in Rogue Browser invokes PlatformIntegrationPort.openInMainBrowser',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpPwaApp(
          tester,
          initialUrl: 'https://app.sarah-rogue.me/home',
          profileId: 'work_profile',
          viewportSize: ViewportPresets.pwaDefault,
        );

        await tester.tap(find.byKey(AppKeys.pwaMenuButton));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(AppKeys.pwaMenuOpenInBrowser));
        await tester.pumpAndSettle();

        expect(rig.platformPort.openedInMainBrowserRequests.length, equals(1));
        expect(
          rig.platformPort.openedInMainBrowserRequests.single.url,
          equals('https://app.sarah-rogue.me/home'),
        );
        expect(
          rig.platformPort.openedInMainBrowserRequests.single.profileId,
          equals('work_profile'),
        );
      },
    );

    testWidgets(
      'T1-A11-05 (F5.1): Confirming Uninstall in PWA menu removes app from persisted profile apps',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        const appUrl = 'https://installed.sarah-rogue.me/app';
        await rig.enterOmniboxText(tester, appUrl);
        rig.activeWebView!.emitPageFinished(appUrl, title: 'Installed App');
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(AppKeys.browserMenuButton));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(AppKeys.saveAndShareMenuItem));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(AppKeys.installPageAsAppMenuItem));
        await tester.pumpAndSettle();
        final installBtn = find.text('Install');
        if (installBtn.evaluate().isNotEmpty) {
          await tester.tap(installBtn.last);
          await tester.pumpAndSettle();
        }

        final appId =
            rig.platformPort.launchedPwaApps.lastOrNull?.id ??
            rig.platformPort.pinnedShortcuts.lastOrNull?.id ??
            'installed_sarah_rogue_me';

        await rig.pumpPwaApp(
          tester,
          appId: appId,
          initialUrl: appUrl,
          title: 'Installed App',
          profileId: 'default',
          viewportSize: ViewportPresets.pwaDefault,
        );

        await tester.tap(find.byKey(AppKeys.pwaMenuButton));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(AppKeys.pwaMenuUninstall));
        await tester.pumpAndSettle();

        final confirmUninstall = find.text('Uninstall');
        if (confirmUninstall.evaluate().isNotEmpty) {
          await tester.tap(confirmUninstall.last);
          await tester.pumpAndSettle();
        }

        // Re-open main browser and confirm rb://apps no longer lists Installed App.
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);
        await rig.enterOmniboxText(tester, RbRoutes.apps);
        expect(find.byKey(AppKeys.appsPage), findsOneWidget);
        expect(find.text('Installed App'), findsNothing);
      },
    );
  });

  group('A12: Internal rb:// Pages & chrome:// Redirect (Tier 1)', () {
    testWidgets(
      'T1-A12-01 (F5.3): rb://newtab renders search field and submits Google Search query',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        await rig.enterOmniboxText(tester, RbRoutes.newTab);
        expect(find.byKey(AppKeys.newTabPage), findsOneWidget);
        expect(find.byKey(AppKeys.newTabSearchField), findsOneWidget);

        await tester.tap(find.byKey(AppKeys.newTabSearchField));
        await tester.enterText(
          find.byKey(AppKeys.newTabSearchField),
          'rogue browser',
        );
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();

        expect(
          rig.activeWebView?.loadedUrls.last,
          startsWith('https://www.google.com/search?q='),
        );
      },
    );

    testWidgets(
      'T1-A12-02 (F5.2): rb://settings/downloads displays Location + Change, Ask OFF, and Show downloads ON',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        await rig.enterOmniboxText(tester, RbRoutes.settingsDownloads);
        expect(find.byKey(AppKeys.settingsPage), findsOneWidget);
        expect(
          find.byKey(AppKeys.settingsDownloadsLocationText),
          findsOneWidget,
        );
        expect(
          find.byKey(AppKeys.settingsDownloadsChangeButton),
          findsOneWidget,
        );

        final askSwitch = tester.widget<Switch>(
          switchIn(find.byKey(AppKeys.settingsAskBeforeDownloadingSwitch)),
        );
        final showSwitch = tester.widget<Switch>(
          switchIn(find.byKey(AppKeys.settingsShowDownloadsWhenDoneSwitch)),
        );
        expect(askSwitch.value, isFalse);
        expect(showSwitch.value, isTrue);
      },
    );

    testWidgets(
      'T1-A12-03 (F5.2): rb://settings/appearance, /search, /privacy, and /about sub-pages render and persist updates',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        await rig.enterOmniboxText(tester, RbRoutes.settingsDownloads);
        expect(find.byKey(AppKeys.settingsPage), findsOneWidget);

        await tester.tap(find.byKey(AppKeys.settingsNavAppearance));
        await tester.pumpAndSettle();
        expect(find.byKey(AppKeys.settingsThemeModeSelector), findsOneWidget);
        expect(find.byKey(AppKeys.settingsBookmarksBarSwitch), findsOneWidget);
        expect(find.byKey(AppKeys.settingsDesktopUaSwitch), findsOneWidget);

        // Toggle Bookmarks Bar setting and verify PersistenceStore + UI update.
        final bookmarksSwitchBefore = tester.widget<Switch>(
          switchIn(find.byKey(AppKeys.settingsBookmarksBarSwitch)),
        );
        expect(bookmarksSwitchBefore.value, isTrue);
        await tester.tap(find.byKey(AppKeys.settingsBookmarksBarSwitch));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<Switch>(
                switchIn(find.byKey(AppKeys.settingsBookmarksBarSwitch)),
              )
              .value,
          isFalse,
        );
        expect(
          rig.persistenceStore.rawStorage.values.any(
            (raw) => raw.contains('"showBookmarksBar":false'),
          ),
          isTrue,
        );

        await tester.tap(find.byKey(AppKeys.settingsNavSearch));
        await tester.pumpAndSettle();
        expect(
          find.byKey(AppKeys.settingsSearchEngineSelector),
          findsOneWidget,
        );

        await tester.tap(find.byKey(AppKeys.settingsNavPrivacy));
        await tester.pumpAndSettle();
        expect(find.textContaining('Privacy'), findsWidgets);

        await tester.tap(find.byKey(AppKeys.settingsNavAbout));
        await tester.pumpAndSettle();
        expect(find.textContaining('Rogue Browser'), findsWidgets);

        // Simulate app restart and confirm updated appearance setting persists.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);
        await rig.enterOmniboxText(tester, RbRoutes.settingsAppearance);
        expect(
          tester
              .widget<Switch>(
                switchIn(find.byKey(AppKeys.settingsBookmarksBarSwitch)),
              )
              .value,
          isFalse,
        );
      },
    );

    testWidgets(
      'T1-A12-04 (F5.3): rb://extensions, downloads, history, bookmarks, and apps pages render live profile data',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        const sampleSite = 'https://live-data.sarah-rogue.me/';
        await rig.enterOmniboxText(tester, sampleSite);
        rig.activeWebView!.emitPageFinished(
          sampleSite,
          title: 'Live Data Site',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(AppKeys.bookmarkStarButton));
        await tester.pumpAndSettle();

        await rig.openExtensionsPage(tester);
        expect(find.byKey(AppKeys.extensionsPage), findsOneWidget);

        await rig.enterOmniboxText(tester, RbRoutes.downloads);
        expect(find.byKey(AppKeys.downloadsPage), findsOneWidget);

        await rig.enterOmniboxText(tester, RbRoutes.history);
        expect(find.byKey(AppKeys.historyPage), findsOneWidget);
        expect(find.textContaining('live-data.sarah-rogue.me'), findsWidgets);

        await rig.enterOmniboxText(tester, RbRoutes.bookmarks);
        expect(find.byKey(AppKeys.bookmarksPage), findsOneWidget);
        expect(find.textContaining('Live Data Site'), findsWidgets);

        await rig.enterOmniboxText(tester, RbRoutes.apps);
        expect(find.byKey(AppKeys.appsPage), findsOneWidget);
      },
    );

    testWidgets(
      'T1-A12-05 (F5.4): Navigating to chrome://settings/downloads?source=omnibox redirects to rb:// preserving path and query',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        await rig.enterOmniboxText(
          tester,
          'chrome://settings/downloads?source=omnibox',
        );

        expect(find.byKey(AppKeys.settingsPage), findsOneWidget);
        expect(
          find.byKey(AppKeys.settingsDownloadsLocationText),
          findsOneWidget,
        );
        expect(
          find.textContaining('rb://settings/downloads?source=omnibox'),
          findsWidgets,
        );
      },
    );
  });
}
