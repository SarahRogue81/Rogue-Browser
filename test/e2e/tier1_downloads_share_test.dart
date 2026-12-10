import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rogue_browser/src/contracts/app_keys.dart';
import 'package:rogue_browser/src/contracts/download_port.dart';
import 'package:rogue_browser/src/contracts/models.dart';

import 'support/e2e_harness.dart';
import 'support/viewport_presets.dart';

void main() {
  group('A4: SAF Downloads, Ask Before Downloading, Completion & Save Page As (Tier 1)', () {
    testWidgets(
      'T1-A4-01 (F2.11, F2.12): Initial download defaults have Ask OFF and Show downloads when done ON',
      (tester) async {
        const defaults = AppSettings();
        expect(defaults.askBeforeDownloading, isFalse);
        expect(defaults.showDownloadsWhenDone, isTrue);

        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        await rig.enterOmniboxText(tester, RbRoutes.settingsDownloads);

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
      'T1-A4-02 (F2.10): Change download location invokes pickDownloadTreeUri and persists SAF directory',
      (tester) async {
        final rig = await E2ETestRig.create();
        rig.downloadPort.nextTreeSelection = const SafTreeSelection(
          treeUri: 'content://com.android.externalstorage.documents/tree/primary%3ADownloads%2FRogue',
          displayName: 'Rogue Downloads',
        );

        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);
        await rig.enterOmniboxText(tester, RbRoutes.settingsDownloads);

        await tester.tap(find.byKey(AppKeys.settingsDownloadsChangeButton));
        await tester.pumpAndSettle();

        expect(rig.downloadPort.pickDownloadTreeUriCalls, equals(1));
        expect(
          find.descendant(
            matchRoot: true,
            of: find.byKey(AppKeys.settingsDownloadsLocationText),
            matching: find.textContaining('Rogue Downloads'),
          ),
          findsOneWidget,
        );
        expect(
          rig.persistenceStore.rawStorage.values.join(' '),
          contains('Rogue Downloads'),
        );
      },
    );

    testWidgets(
      'T1-A4-03 (F2.12): Download request with Ask OFF calls startDownload directly and shows completion when done',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        await rig.enterOmniboxText(tester, 'https://sarah-rogue.me/files');
        final controller = rig.activeWebView;
        expect(controller, isNotNull);

        controller!.emitDownloadRequested(
          url: 'https://sarah-rogue.me/archive.zip',
          suggestedFilename: 'archive.zip',
          mimeType: 'application/zip',
          contentLength: 4096,
        );
        await tester.pumpAndSettle();

        expect(rig.downloadPort.pickSaveFileUriCalls, equals(0));
        expect(rig.downloadPort.startedDownloads.length, equals(1));
        final started = rig.downloadPort.startedDownloads.single;
        expect(started.fileName, equals('archive.zip'));

        rig.downloadPort.emitProgress(
          downloadId: started.downloadId,
          bytesReceived: 2048,
          totalBytes: 4096,
        );
        await tester.pump();

        rig.downloadPort.emitCompleted(
          downloadId: started.downloadId,
          targetUri: 'content://rogue/saf/archive.zip',
          fileName: 'archive.zip',
          totalBytes: 4096,
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(AppKeys.downloadsBubble).evaluate().isNotEmpty ||
              find.textContaining('archive.zip').evaluate().isNotEmpty,
          isTrue,
        );
      },
    );

    testWidgets(
      'T1-A4-04 (F2.13): Save page as Single File (.mht) calls saveWebArchive + saveLocalFileToSaf and logs download',
      (tester) async {
        final rig = await E2ETestRig.create();
        final mhtTempFile = File(
          '${rig.directories.cacheDir}/archived_page.mht',
        )..writeAsStringSync(rig.loadFixtureString('sample_page.mht'));

        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);
        await rig.enterOmniboxText(tester, 'https://sarah-rogue.me/sample.html');
        final controller = rig.activeWebView;
        expect(controller, isNotNull);
        controller!.onSaveWebArchive = (_) async => mhtTempFile.path;

        await tester.tap(find.byKey(AppKeys.browserMenuButton));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(AppKeys.saveAndShareMenuItem));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(AppKeys.savePageAsMenuItem));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(AppKeys.savePageMhtOption));
        await tester.pumpAndSettle();

        expect(controller.savedArchivePaths.length, equals(1));
        expect(rig.downloadPort.savedLocalFiles.length, equals(1));
        expect(
          rig.downloadPort.savedLocalFiles.single.fileName,
          endsWith('.mht'),
        );

        await rig.enterOmniboxText(tester, RbRoutes.downloads);
        expect(find.byKey(AppKeys.downloadsPage), findsOneWidget);
        expect(find.textContaining('.mht'), findsWidgets);
      },
    );

    testWidgets(
      'T1-A4-05 (F2.13): Save page as HTML Only (.html) calls captureHtml + saveBytesToSaf and logs download',
      (tester) async {
        final rig = await E2ETestRig.create();
        final htmlFixture = rig.loadFixtureString('sample_page.html');

        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);
        await rig.enterOmniboxText(tester, 'https://sarah-rogue.me/sample.html');
        final controller = rig.activeWebView;
        expect(controller, isNotNull);
        controller!.captureHtmlResponse = htmlFixture;

        await tester.tap(find.byKey(AppKeys.browserMenuButton));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(AppKeys.saveAndShareMenuItem));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(AppKeys.savePageAsMenuItem));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(AppKeys.savePageHtmlOption));
        await tester.pumpAndSettle();

        expect(controller.captureHtmlCount, equals(1));
        expect(rig.downloadPort.savedBytesRecords.length, equals(1));
        final saved = rig.downloadPort.savedBytesRecords.single;
        expect(saved.fileName, endsWith('.html'));
        expect(utf8.decode(saved.bytes), contains('Rogue Browser Sample Page'));

        await rig.enterOmniboxText(tester, RbRoutes.downloads);
        expect(find.byKey(AppKeys.downloadsPage), findsOneWidget);
        expect(find.textContaining('.html'), findsWidgets);
      },
    );
  });

  group(
    'A5: Native Share / Quick Share & Pin Shortcut / PWA Launcher (Tier 1)',
    () {
      testWidgets(
        'T1-A5-01 (F2.14): Send to your devices invokes PlatformIntegrationPort.shareUrl',
        (tester) async {
          final rig = await E2ETestRig.create();
          await rig.pumpBrowserApp(
            tester,
            viewportSize: ViewportPresets.desktop,
          );

          const articleUrl = 'https://sarah-rogue.me/article';
          await rig.enterOmniboxText(tester, articleUrl);
          rig.activeWebView!.emitPageFinished(
            articleUrl,
            title: 'Great Article',
          );
          await tester.pumpAndSettle();

          await tester.tap(find.byKey(AppKeys.browserMenuButton));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(AppKeys.saveAndShareMenuItem));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(AppKeys.sendToDevicesMenuItem));
          await tester.pumpAndSettle();

          expect(rig.platformPort.sharedUrls.length, equals(1));
          expect(rig.platformPort.sharedUrls.single.url, equals(articleUrl));
          expect(
            rig.platformPort.sharedUrls.single.title,
            equals('Great Article'),
          );
        },
      );

      testWidgets(
        'T1-A5-02 (F2.15): Create shortcut dialog displays prefilled editable name and Open as window checkbox',
        (tester) async {
          final rig = await E2ETestRig.create();
          await rig.pumpBrowserApp(
            tester,
            viewportSize: ViewportPresets.desktop,
          );

          const appUrl = 'https://sarah-rogue.me/app';
          await rig.enterOmniboxText(tester, appUrl);
          rig.activeWebView!.emitPageFinished(appUrl, title: 'Example Web App');
          await tester.pumpAndSettle();

          await tester.tap(find.byKey(AppKeys.browserMenuButton));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(AppKeys.saveAndShareMenuItem));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(AppKeys.createShortcutMenuItem));
          await tester.pumpAndSettle();

          expect(find.byKey(AppKeys.createShortcutDialog), findsOneWidget);
          expect(find.byKey(AppKeys.shortcutNameField), findsOneWidget);
          expect(
            find.byKey(AppKeys.shortcutOpenAsWindowCheckbox),
            findsOneWidget,
          );
          expect(
            find.descendant(
              matchRoot: true,
              of: find.byKey(AppKeys.shortcutNameField),
              matching: find.textContaining('Example Web App'),
            ),
            findsOneWidget,
          );
        },
      );

      testWidgets(
        'T1-A5-03 (F2.15): Confirming Create shortcut with Open as window checked pins PWA shortcut and registers app',
        (tester) async {
          final rig = await E2ETestRig.create();
          await rig.pumpBrowserApp(
            tester,
            viewportSize: ViewportPresets.desktop,
          );

          const appUrl = 'https://pwa.sarah-rogue.me/board';
          await rig.enterOmniboxText(tester, appUrl);
          rig.activeWebView!.emitPageFinished(appUrl, title: 'Board App');
          await tester.pumpAndSettle();

          await tester.tap(find.byKey(AppKeys.browserMenuButton));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(AppKeys.saveAndShareMenuItem));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(AppKeys.createShortcutMenuItem));
          await tester.pumpAndSettle();

          await tester.enterText(
            find.byKey(AppKeys.shortcutNameField),
            'My PWA',
          );
          final checkbox = tester.widget<Checkbox>(
            checkboxIn(find.byKey(AppKeys.shortcutOpenAsWindowCheckbox)),
          );
          if (checkbox.value != true) {
            await tester.tap(find.byKey(AppKeys.shortcutOpenAsWindowCheckbox));
            await tester.pumpAndSettle();
          }
          await tester.tap(find.byKey(AppKeys.shortcutConfirmButton));
          await tester.pumpAndSettle();

          expect(rig.platformPort.pinnedShortcuts.length, equals(1));
          expect(
            rig.platformPort.pinnedShortcuts.single.label,
            equals('My PWA'),
          );
          expect(rig.platformPort.pinnedShortcuts.single.openAsWindow, isTrue);

          await rig.enterOmniboxText(tester, RbRoutes.apps);
          expect(find.byKey(AppKeys.appsPage), findsOneWidget);
          expect(find.textContaining('My PWA'), findsWidgets);
        },
      );

      testWidgets(
        'T1-A5-04 (F2.15): Confirming Create shortcut with Open as window unchecked calls pinShortcut(openAsWindow: false)',
        (tester) async {
          final rig = await E2ETestRig.create();
          await rig.pumpBrowserApp(
            tester,
            viewportSize: ViewportPresets.desktop,
          );

          const linkUrl = 'https://docs.sarah-rogue.me/guide';
          await rig.enterOmniboxText(tester, linkUrl);
          rig.activeWebView!.emitPageFinished(linkUrl, title: 'Docs Guide');
          await tester.pumpAndSettle();

          await tester.tap(find.byKey(AppKeys.browserMenuButton));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(AppKeys.saveAndShareMenuItem));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(AppKeys.createShortcutMenuItem));
          await tester.pumpAndSettle();

          await tester.enterText(
            find.byKey(AppKeys.shortcutNameField),
            'Web Link',
          );
          final checkbox = tester.widget<Checkbox>(
            checkboxIn(find.byKey(AppKeys.shortcutOpenAsWindowCheckbox)),
          );
          if (checkbox.value == true) {
            await tester.tap(find.byKey(AppKeys.shortcutOpenAsWindowCheckbox));
            await tester.pumpAndSettle();
          }
          await tester.tap(find.byKey(AppKeys.shortcutConfirmButton));
          await tester.pumpAndSettle();

          expect(rig.platformPort.pinnedShortcuts.length, equals(1));
          expect(
            rig.platformPort.pinnedShortcuts.single.label,
            equals('Web Link'),
          );
          expect(rig.platformPort.pinnedShortcuts.single.openAsWindow, isFalse);
        },
      );

      testWidgets(
        'T1-A5-05 (F2.15): Install page as app registers PWA in rb://apps and invokes launcher integration',
        (tester) async {
          final rig = await E2ETestRig.create();
          await rig.pumpBrowserApp(
            tester,
            viewportSize: ViewportPresets.desktop,
          );

          const pwaUrl = 'https://app.sarah-rogue.me/workspace';
          await rig.enterOmniboxText(tester, pwaUrl);
          rig.activeWebView!.emitPageFinished(pwaUrl, title: 'Workspace App');
          await tester.pumpAndSettle();

          await tester.tap(find.byKey(AppKeys.browserMenuButton));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(AppKeys.saveAndShareMenuItem));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(AppKeys.installPageAsAppMenuItem));
          await tester.pumpAndSettle();

          final confirmBtn = find.text('Install');
          if (confirmBtn.evaluate().isNotEmpty) {
            await tester.tap(confirmBtn.last);
            await tester.pumpAndSettle();
          }

          expect(
            rig.platformPort.pinnedShortcuts.any((s) => s.openAsWindow) ||
                rig.platformPort.launchedPwaApps.isNotEmpty,
            isTrue,
          );

          await rig.enterOmniboxText(tester, RbRoutes.apps);
          expect(find.byKey(AppKeys.appsPage), findsOneWidget);
          expect(find.textContaining('Workspace App'), findsWidgets);
        },
      );
    },
  );
}
