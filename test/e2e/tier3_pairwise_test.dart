import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rogue_browser/src/contracts/app_keys.dart';
import 'package:rogue_browser/src/contracts/download_port.dart';
import 'package:rogue_browser/src/contracts/models.dart';
import 'package:rogue_browser/src/contracts/webview_port.dart';

import '../fixtures/e2e/crx3_fixture_builder.dart';
import 'support/e2e_harness.dart';
import 'support/fake_ports.dart';
import 'support/viewport_presets.dart';

Future<({HttpServer server, Completer<void> requestServed})> _serveCrxFile(
  WidgetTester tester,
  E2ETestRig rig,
  String fixtureName,
) async {
  final bytes = rig.loadFixtureBytes(fixtureName);
  final requestServed = Completer<void>();
  final server = await tester.runAsync(() async {
    final bound = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    unawaited(
      bound.forEach((request) async {
        request.response.headers.contentType = ContentType(
          'application',
          'x-chrome-extension',
        );
        request.response.add(bytes);
        await request.response.close();
        if (!requestServed.isCompleted) {
          requestServed.complete();
        }
      }),
    );
    return bound;
  });
  expect(server, isNotNull);
  addTearDown(() async {
    await server!.close(force: true);
  });
  return (server: server!, requestServed: requestServed);
}

Future<String> _installCrxViaCws(
  WidgetTester tester,
  E2ETestRig rig,
  String fixtureName,
) async {
  final crxBytes = rig.loadFixtureBytes(fixtureName);
  final extId = Crx3Inspector.inspect(crxBytes).extensionId;
  final served = await _serveCrxFile(tester, rig, fixtureName);
  final cwsPageUrl = 'https://chromewebstore.google.com/detail/e2e/$extId';

  try {
    await rig.enterOmniboxText(tester, cwsPageUrl);
    final controller = rig.activeWebView;
    expect(controller, isNotNull);

    final syncCountBefore = rig.channelMocks.extensionCalls
        .where((c) => c.method == 'syncProfileExtensions')
        .length;

    controller!.emitCwsInstallRequested(
      extensionId: extId,
      crxUrl: 'http://127.0.0.1:${served.server.port}/$fixtureName',
      pageUrl: cwsPageUrl,
    );
    await tester.pumpAndSettle();

    for (final label in const <String>['Install', 'Add extension', 'Add']) {
      final btn = find.text(label);
      if (btn.evaluate().isNotEmpty) {
        await tester.tap(btn.last);
        await tester.pump();
        break;
      }
    }

    final extDir = Directory('${rig.directories.extensionsDir}/$extId');
    await rig.pumpUntilReal(
      tester,
      () =>
          served.requestServed.isCompleted &&
          extDir.existsSync() &&
          rig.channelMocks.extensionCalls
                  .where((c) => c.method == 'syncProfileExtensions')
                  .length >
              syncCountBefore,
      description: 'CRX served, unpacked, and synced',
    );
    await tester.pumpAndSettle();
  } finally {
    await tester.runAsync(() => served.server.close(force: true));
  }
  return extId;
}

Future<void> _sendShortcut(
  WidgetTester tester,
  LogicalKeyboardKey key, {
  bool ctrl = false,
  bool shift = false,
}) async {
  if (ctrl) {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  }
  if (shift) {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  }
  await tester.sendKeyEvent(key);
  if (shift) {
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  }
  if (ctrl) {
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  }
  await tester.pumpAndSettle();
}

List<String> _discoverProfileIds(WidgetTester tester) {
  final popover = find.byKey(AppKeys.profilePopover);
  final widgets = tester.widgetList<Widget>(
    find.descendant(
      matchRoot: true,
      of: popover,
      matching: find.byWidgetPredicate((w) {
        final key = w.key;
        if (key is! ValueKey<String>) return false;
        return key.value.startsWith('rb_profile_switch_');
      }),
    ),
  );
  return widgets
      .map(
        (w) => (w.key! as ValueKey<String>).value.substring(
          'rb_profile_switch_'.length,
        ),
      )
      .toList();
}

Future<String> _createProfileViaPopover(
  WidgetTester tester,
  String profileName,
) async {
  await tester.tap(find.byKey(AppKeys.profileAvatarButton));
  await tester.pumpAndSettle();
  expect(find.byKey(AppKeys.profilePopover), findsOneWidget);

  final beforeIds = _discoverProfileIds(tester).toSet();

  await tester.tap(find.byKey(AppKeys.addProfileButton));
  await tester.pumpAndSettle();

  await tester.enterText(find.byType(TextField).last, profileName);
  await tester.pumpAndSettle();

  var confirmed = false;
  for (final label in const <String>['Create', 'Add', 'Save']) {
    final btn = find.text(label);
    if (btn.evaluate().isNotEmpty) {
      await tester.tap(btn.last);
      await tester.pumpAndSettle();
      confirmed = true;
      break;
    }
  }
  expect(confirmed, isTrue, reason: 'Expected profile creation confirm button');

  if (find.byKey(AppKeys.profilePopover).evaluate().isEmpty) {
    await tester.tap(find.byKey(AppKeys.profileAvatarButton));
    await tester.pumpAndSettle();
  }
  final afterIds = _discoverProfileIds(tester);
  final newId = afterIds.firstWhere(
    (id) => !beforeIds.contains(id),
    orElse: () => afterIds.last,
  );

  // Dismiss popover if still open.
  await tester.tapAt(const Offset(10, 10));
  await tester.pumpAndSettle();
  return newId;
}

Future<void> _switchToProfile(WidgetTester tester, String profileId) async {
  await tester.tap(find.byKey(AppKeys.profileAvatarButton));
  await tester.pumpAndSettle();
  expect(find.byKey(AppKeys.profilePopover), findsOneWidget);
  await tester.tap(find.byKey(AppKeys.profileSwitchItem(profileId)));
  await tester.pumpAndSettle();
}

Directory _resolveRepoRoot() {
  var dir = Directory.current;
  for (var i = 0; i < 6; i++) {
    if (File('${dir.path}/pubspec.yaml').existsSync()) {
      return dir;
    }
    final parent = dir.parent;
    if (parent.path == dir.path) break;
    dir = parent;
  }
  return Directory.current;
}

void main() {
  group('Tier 3: Pairwise Cross-Feature Combinations (A1-A12)', () {
    testWidgets(
      'T3-01 (A6 + A7 + A10 | F3.2, F3.7, F3.8, F4.6): DNR rules sync per profile and isolate across profile switches',
      (tester) async {
        final rig = await E2ETestRig.create(useFakeExtensionService: false);
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        await _installCrxViaCws(tester, rig, 'valid_dnr_blocker.crx');

        final payloadA =
            rig.channelMocks.lastSyncedPayloadsByProfile['default'];
        expect(payloadA, isNotNull);
        final encodedA = rig.channelMocks.syncedDnrJson('default');
        expect(encodedA, contains('ads.sarah-rogue.me'));
        expect(encodedA, contains('tracking.example.net'));
        expect(encodedA, contains('https://clean.example.org/stub.js'));
        expect(encodedA, contains('/blocked.html'));

        final syncBeforeProfileSwitch = rig.channelMocks.extensionCalls
            .where((c) => c.method == 'syncProfileExtensions')
            .length;
        final profileBId = await _createProfileViaPopover(tester, 'Personal');
        expect(profileBId, isNot(equals('default')));

        await _switchToProfile(tester, profileBId);

        final syncCallsAfter = rig.channelMocks.extensionCalls
            .where((c) => c.method == 'syncProfileExtensions')
            .toList();
        expect(syncCallsAfter.length, greaterThan(syncBeforeProfileSwitch));

        final encodedB = rig.channelMocks.syncedDnrJson(profileBId);
        expect(encodedB, isNot(contains('ads.sarah-rogue.me')));
        expect(encodedB, isNot(contains('tracking.example.net')));

        // Switching back to Profile A restores its DNR rules.
        await _switchToProfile(tester, 'default');
        final restoredA = rig.channelMocks.syncedDnrJson('default');
        expect(restoredA, contains('ads.sarah-rogue.me'));
      },
    );

    testWidgets(
      'T3-02 (A6 + A7 + A11 | F3.3, F3.8, F5.1): Full-access extension appears in PWA Extensions popup and Manage opens rb://extensions',
      (tester) async {
        final rig = await E2ETestRig.create(useFakeExtensionService: true);

        final contentBytes = rig.loadFixtureBytes('valid_content_popup.crx');
        final contentId = Crx3Inspector.inspect(contentBytes).extensionId;
        final installFull = await rig.extensionService!.installFromCrxBytes(
          contentBytes,
          extensionIdHint: contentId,
          profileId: 'default',
        );
        expect(installFull.success, isTrue);
        await rig.extensionService!.setFullAccess(
          extensionId: contentId,
          profileId: 'default',
          fullAccess: true,
        );

        final minimalBytes = rig.loadFixtureBytes('valid_minimal.crx');
        final minimalId = Crx3Inspector.inspect(minimalBytes).extensionId;
        final installMinimal = await rig.extensionService!.installFromCrxBytes(
          minimalBytes,
          extensionIdHint: minimalId,
          profileId: 'default',
        );
        expect(installMinimal.success, isTrue);
        await rig.extensionService!.setFullAccess(
          extensionId: minimalId,
          profileId: 'default',
          fullAccess: false,
        );

        await rig.pumpPwaApp(
          tester,
          appId: 'pwa_ext_check',
          initialUrl: 'https://app.sarah-rogue.me/workspace',
          title: 'Workspace App',
          profileId: 'default',
          viewportSize: ViewportPresets.pwaDefault,
        );

        await tester.tap(find.byKey(AppKeys.pwaExtensionsButton));
        await tester.pumpAndSettle();

        expect(find.byKey(AppKeys.pwaExtensionsPopup), findsOneWidget);
        expect(find.textContaining('Full access'), findsWidgets);
        expect(
          find.textContaining('Rogue E2E Content & Popup'),
          findsOneWidget,
        );
        expect(find.textContaining('Rogue Minimal MV3'), findsNothing);
        expect(find.byKey(AppKeys.pwaManageExtensionsButton), findsOneWidget);

        await tester.tap(find.byKey(AppKeys.pwaManageExtensionsButton));
        await tester.pumpAndSettle();

        expect(rig.platformPort.openedInMainBrowserRequests.length, equals(1));
        expect(
          rig.platformPort.openedInMainBrowserRequests.single.url,
          equals(RbRoutes.extensions),
        );
        expect(
          rig.platformPort.openedInMainBrowserRequests.single.profileId,
          equals('default'),
        );
      },
    );

    testWidgets(
      'T3-03 (A8 + A12 + A4 | F4.2, F5.2, F5.4, F2.10, F2.11): chrome://settings/downloads redirects, configures SAF & Ask=ON, and prompts ACTION_CREATE_DOCUMENT',
      (tester) async {
        final rig = await E2ETestRig.create();
        rig.downloadPort.nextTreeSelection = const SafTreeSelection(
          treeUri: 'content://com.android.externalstorage.documents/tree/primary%3ADownloads%2FWork',
          displayName: 'Work Downloads',
        );
        rig.downloadPort.nextSaveFileUri = 'content://com.android.externalstorage.documents/document/work_report.pdf';

        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        await rig.enterOmniboxText(tester, 'chrome://settings/downloads');

        expect(find.byKey(AppKeys.settingsPage), findsOneWidget);
        expect(find.textContaining('rb://settings/downloads'), findsWidgets);
        expect(
          tester
              .widget<Switch>(
                switchIn(
                  find.byKey(AppKeys.settingsAskBeforeDownloadingSwitch),
                ),
              )
              .value,
          isFalse,
        );
        expect(
          tester
              .widget<Switch>(
                switchIn(
                  find.byKey(AppKeys.settingsShowDownloadsWhenDoneSwitch),
                ),
              )
              .value,
          isTrue,
        );

        await tester.tap(find.byKey(AppKeys.settingsDownloadsChangeButton));
        await tester.pumpAndSettle();

        expect(rig.downloadPort.pickDownloadTreeUriCalls, equals(1));
        expect(
          find.descendant(
            matchRoot: true,
            of: find.byKey(AppKeys.settingsDownloadsLocationText),
            matching: find.textContaining('Work Downloads'),
          ),
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(AppKeys.settingsAskBeforeDownloadingSwitch),
        );
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<Switch>(
                switchIn(
                  find.byKey(AppKeys.settingsAskBeforeDownloadingSwitch),
                ),
              )
              .value,
          isTrue,
        );

        await rig.enterOmniboxText(tester, 'https://sarah-rogue.me/report.pdf');
        final controller = rig.activeWebView;
        expect(controller, isNotNull);

        controller!.emitDownloadRequested(
          url: 'https://sarah-rogue.me/report.pdf',
          suggestedFilename: 'report.pdf',
          mimeType: 'application/pdf',
          contentLength: 8192,
        );
        await tester.pumpAndSettle();

        expect(rig.downloadPort.pickSaveFileUriCalls, equals(1));
        expect(rig.downloadPort.startedDownloads.length, equals(1));
        expect(
          rig.downloadPort.startedDownloads.single.targetFileUri,
          equals(rig.downloadPort.nextSaveFileUri),
        );
      },
    );

    testWidgets(
      'T3-04 (A8 + A9 + A4 | F4.5, F2.13, F5.3): Save and share -> Save page as .mht saves via SAF and appears in rb://downloads',
      (tester) async {
        final rig = await E2ETestRig.create();
        final mhtTempFile = File('${rig.directories.cacheDir}/article_pair.mht')
          ..writeAsStringSync(rig.loadFixtureString('sample_page.mht'));

        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        const articleUrl = 'https://sarah-rogue.me/article';
        await rig.enterOmniboxText(tester, articleUrl);
        final controller = rig.activeWebView;
        expect(controller, isNotNull);
        controller!.emitPageFinished(articleUrl, title: 'Rogue Sample');
        controller.onSaveWebArchive = (_) async => mhtTempFile.path;
        await tester.pumpAndSettle();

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

        await tester.tap(find.byKey(AppKeys.browserMenuButton));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(AppKeys.menuDownloads));
        await tester.pumpAndSettle();

        expect(find.byKey(AppKeys.downloadsPage), findsOneWidget);
        expect(find.textContaining('.mht'), findsWidgets);
      },
    );

    testWidgets(
      'T3-05 (A9 + A5 + A11 | F4.5, F2.15, F5.1, F5.3): Create shortcut with Open as window pins shortcut, registers rb://apps, and runs RoguePwaApp',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        const dashboardUrl = 'https://app.sarah-rogue.me/dashboard';
        await rig.enterOmniboxText(tester, dashboardUrl);
        rig.activeWebView!.emitPageFinished(dashboardUrl, title: 'Dashboard');
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(AppKeys.browserMenuButton));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(AppKeys.saveAndShareMenuItem));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(AppKeys.createShortcutMenuItem));
        await tester.pumpAndSettle();

        expect(find.byKey(AppKeys.createShortcutDialog), findsOneWidget);
        expect(
          find.descendant(
            matchRoot: true,
            of: find.byKey(AppKeys.shortcutNameField),
            matching: find.textContaining('Dashboard'),
          ),
          findsOneWidget,
        );

        await tester.enterText(
          find.byKey(AppKeys.shortcutNameField),
          'My Dashboard App',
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
          equals('My Dashboard App'),
        );
        expect(
          rig.platformPort.pinnedShortcuts.single.url,
          equals(dashboardUrl),
        );
        expect(rig.platformPort.pinnedShortcuts.single.openAsWindow, isTrue);

        await rig.enterOmniboxText(tester, RbRoutes.apps);
        expect(find.byKey(AppKeys.appsPage), findsOneWidget);
        expect(find.textContaining('My Dashboard App'), findsWidgets);

        final appId =
            rig.platformPort.launchedPwaApps.lastOrNull?.id ??
            rig.platformPort.pinnedShortcuts.single.id;
        await rig.pumpPwaApp(
          tester,
          appId: appId,
          initialUrl: dashboardUrl,
          title: 'My Dashboard App',
          profileId: 'default',
          viewportSize: ViewportPresets.pwaDefault,
        );

        expect(find.byKey(AppKeys.pwaShell), findsOneWidget);
        expect(find.byKey(AppKeys.pwaTitleBar), findsOneWidget);
        expect(find.text('My Dashboard App'), findsWidgets);
        rig.expectNoOverflow(tester);
      },
    );

    testWidgets(
      'T3-06 (A2 + A8 + A9 | F2.4, F2.5, F4.1, F4.8): HTML5 fullscreen, PiP, F11, and tab switch restore browser chrome cleanly',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        await rig.enterOmniboxText(tester, 'https://video.sarah-rogue.me/watch');
        final firstController = rig.activeWebView;
        expect(firstController, isNotNull);

        expect(find.byKey(AppKeys.tabStrip), findsOneWidget);
        expect(find.byKey(AppKeys.browserToolbar), findsOneWidget);

        firstController!.emitFullscreenChanged(true);
        await tester.pumpAndSettle();
        expect(find.byKey(AppKeys.tabStrip), findsNothing);
        expect(find.byKey(AppKeys.browserToolbar), findsNothing);
        expect(rig.platformPort.fullscreenHistory, contains(true));

        final enteredPip = await firstController.enterPip();
        expect(enteredPip, isTrue);
        expect(firstController.enterPipCount, greaterThanOrEqualTo(1));
        firstController.emitMediaStateChanged(
          const MediaState(
            isPlaying: true,
            isInPip: true,
            hasAudio: true,
            hasVideo: true,
            title: 'Video Stream',
          ),
        );
        await tester.pumpAndSettle();

        await _sendShortcut(tester, LogicalKeyboardKey.keyT, ctrl: true);
        firstController.emitFullscreenChanged(false);
        await tester.pumpAndSettle();

        expect(find.byKey(AppKeys.tabStrip), findsOneWidget);
        expect(find.byKey(AppKeys.browserToolbar), findsOneWidget);

        await _sendShortcut(tester, LogicalKeyboardKey.f11);
        await _sendShortcut(tester, LogicalKeyboardKey.f11);
        expect(rig.platformPort.fullscreenHistory.last, isFalse);
        rig.expectNoOverflow(tester);
      },
    );

    testWidgets(
      'T3-07 (A3 + A11 + A2 | F2.7, F2.8, F2.9, F5.1): RoguePwaApp Find and Edit (Find, Cut, Copy, Paste) and Print drive WebViewControllerPort',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpPwaApp(
          tester,
          appId: 'pwa_docs',
          initialUrl: 'https://app.sarah-rogue.me/doc',
          title: 'Rogue Docs',
          viewportSize: ViewportPresets.pwaDefault,
        );

        final controller = rig.activeWebView;
        expect(controller, isNotNull);

        await tester.tap(find.byKey(AppKeys.pwaMenuButton));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(AppKeys.pwaMenuFindAndEdit));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(AppKeys.pwaMenuFind));
        await tester.pumpAndSettle();

        expect(find.byKey(AppKeys.findBar), findsOneWidget);
        expect(find.byKey(AppKeys.findBarField), findsOneWidget);

        await tester.enterText(find.byKey(AppKeys.findBarField), 'rogue');
        await tester.pumpAndSettle();
        expect(controller!.findQueries, contains('rogue'));

        controller.emitFindResult(
          const FindResult(activeMatchOrdinal: 0, numberOfMatches: 4),
        );
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            matchRoot: true,
            of: find.byKey(AppKeys.findBarMatchCount),
            matching: find.textContaining('1/4'),
          ),
          findsOneWidget,
        );

        await tester.tap(find.byKey(AppKeys.findBarNextButton));
        await tester.pumpAndSettle();
        expect(controller.findNextDirections, contains(true));

        await tester.tap(find.byKey(AppKeys.findBarCloseButton));
        await tester.pumpAndSettle();
        expect(controller.clearMatchesCount, greaterThanOrEqualTo(1));

        for (final key in const <Key>[
          AppKeys.pwaMenuCut,
          AppKeys.pwaMenuCopy,
          AppKeys.pwaMenuPaste,
        ]) {
          await tester.tap(find.byKey(AppKeys.pwaMenuButton));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(AppKeys.pwaMenuFindAndEdit));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(key));
          await tester.pumpAndSettle();
        }
        expect(
          controller.editCommands,
          equals(const <WebViewEditCommand>[
            WebViewEditCommand.cut,
            WebViewEditCommand.copy,
            WebViewEditCommand.paste,
          ]),
        );

        await tester.tap(find.byKey(AppKeys.pwaMenuButton));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(AppKeys.pwaMenuPrint));
        await tester.pumpAndSettle();
        expect(controller.printJobs.length, greaterThanOrEqualTo(1));
      },
    );

    testWidgets(
      'T3-08 (A8 + A9 + A10 | F4.1, F4.3, F4.6, F4.8): Bookmarks bar, incognito exclusion, and Ctrl+Shift+T closed-tab stack are isolated per profile',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        const urlOne = 'https://example.org/one';
        await rig.enterOmniboxText(tester, urlOne);
        rig.activeWebView!.emitPageFinished(urlOne, title: 'Page One');
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(AppKeys.bookmarkStarButton));
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            matchRoot: true,
            of: find.byKey(AppKeys.bookmarksBar),
            matching: find.textContaining('Page One'),
          ),
          findsOneWidget,
        );

        // Toggle Bookmarks bar OFF then ON.
        await tester.tap(find.byKey(AppKeys.browserMenuButton));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(AppKeys.menuBookmarksBarToggle));
        await tester.pumpAndSettle();
        expect(find.byKey(AppKeys.bookmarksBar), findsNothing);

        await tester.tap(find.byKey(AppKeys.browserMenuButton));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(AppKeys.menuBookmarksBarToggle));
        await tester.pumpAndSettle();
        expect(find.byKey(AppKeys.bookmarksBar), findsOneWidget);

        // Open and close a regular tab.
        await _sendShortcut(tester, LogicalKeyboardKey.keyT, ctrl: true);
        await rig.enterOmniboxText(tester, 'https://example.org/two');
        await _sendShortcut(tester, LogicalKeyboardKey.keyW, ctrl: true);

        // Open and close an incognito tab.
        await _sendShortcut(
          tester,
          LogicalKeyboardKey.keyN,
          ctrl: true,
          shift: true,
        );
        await tester.pumpAndSettle();
        await rig.enterOmniboxText(tester, 'https://secret.example.org');
        await _sendShortcut(tester, LogicalKeyboardKey.keyW, ctrl: true);

        // Ctrl+Shift+T must restore regular tab two, never incognito tab.
        await _sendShortcut(
          tester,
          LogicalKeyboardKey.keyT,
          ctrl: true,
          shift: true,
        );
        expect(find.textContaining('example.org/two'), findsWidgets);
        expect(find.textContaining('secret.example.org'), findsNothing);

        // Create and switch to Profile 2.
        final profile2Id = await _createProfileViaPopover(tester, 'Secondary');
        await _switchToProfile(tester, profile2Id);

        expect(
          find.descendant(
            matchRoot: true,
            of: find.byKey(AppKeys.bookmarksBar),
            matching: find.textContaining('Page One'),
          ),
          findsNothing,
        );

        // Ctrl+Shift+T in Profile 2 must not reopen Profile 1's closed tabs.
        await _sendShortcut(
          tester,
          LogicalKeyboardKey.keyT,
          ctrl: true,
          shift: true,
        );
        expect(find.textContaining('example.org/two'), findsNothing);
      },
    );

    testWidgets(
      'T3-09 (A12 + A8 + A10 | F5.2, F4.2, F4.6, F4.7): Appearance theme and search engine in rb://settings isolate per profile',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        await rig.enterOmniboxText(tester, RbRoutes.settingsAppearance);
        expect(find.byKey(AppKeys.settingsThemeModeSelector), findsOneWidget);
        await tester.tap(find.text('Dark').last);
        await tester.pumpAndSettle();

        var app = tester.widget<MaterialApp>(find.byType(MaterialApp));
        expect(app.themeMode, equals(ThemeMode.dark));

        await tester.tap(find.byKey(AppKeys.settingsNavSearch));
        await tester.pumpAndSettle();
        expect(
          find.byKey(AppKeys.settingsSearchEngineSelector),
          findsOneWidget,
        );
        await tester.tap(find.byKey(AppKeys.settingsSearchEngineSelector));
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('DuckDuckGo').last);
        await tester.pumpAndSettle();

        await rig.enterOmniboxText(tester, 'flutter widgets');
        expect(rig.activeWebView?.loadedUrls.last, contains('duckduckgo.com'));

        final profile2Id = await _createProfileViaPopover(tester, 'Clean');
        await _switchToProfile(tester, profile2Id);

        app = tester.widget<MaterialApp>(find.byType(MaterialApp));
        expect(app.themeMode, isNot(equals(ThemeMode.dark)));

        await rig.enterOmniboxText(tester, 'flutter widgets');
        expect(
          rig.activeWebView?.loadedUrls.last,
          startsWith('https://www.google.com/search?q='),
        );
      },
    );

    testWidgets(
      'T3-10 (A6 + A7 + A2 | F3.1, F3.4, F3.5, F3.6, F2.1): CWS install with Desktop UA pins popup, injects content scripts/CSS, and answers chrome.* APIs',
      (tester) async {
        final rig = await E2ETestRig.create(useFakeExtensionService: false);
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        final extId = await _installCrxViaCws(
          tester,
          rig,
          'valid_content_popup.crx',
        );
        expect(
          rig.activeWebView?.creationParams.userAgent,
          equals(kDefaultDesktopUserAgent),
        );

        await rig.pinExtensionViaMenu(tester, 'Rogue E2E Content & Popup');

        final pinnedBtn = find.byKey(AppKeys.pinnedExtensionButton(extId));
        expect(pinnedBtn, findsOneWidget);
        await tester.tap(pinnedBtn);
        await tester.pumpAndSettle();

        final expectedPopupUrl = 'chrome-extension://$extId/popup.html';
        expect(
          rig.webViewFactory.creations.any(
            (c) =>
                c.params.initialUrl == expectedPopupUrl ||
                c.controller.loadedUrls.contains(expectedPopupUrl),
          ),
          isTrue,
        );

        // Close the popup so subsequent page interactions target the tab.
        await tester.tap(find.byTooltip('Close popup'));
        await tester.pumpAndSettle();

        const targetUrl = 'https://sub.sarah-rogue.me/sample';
        await rig.enterOmniboxText(tester, targetUrl);
        final controller = rig.activeWebView;
        expect(controller, isNotNull);
        controller!.emitPageStarted(targetUrl);
        await tester.pumpAndSettle();
        controller.emitPageFinished(targetUrl, title: 'Sample Subdomain');
        await tester.pumpAndSettle();

        // Injection runs natively from the synced payload (ExtensionScriptBridge);
        // verify the injection plan and the unpacked sources it references.
        final combinedScripts = rig.syncedInjectionSource('default', extId);
        expect(combinedScripts, contains('#rogue-e2e-banner'));
        expect(combinedScripts, contains('__rogueContentStart'));
        expect(combinedScripts, contains('__rogueContentEnd'));
        expect(combinedScripts, contains('__rogueContentIdle'));
        expect(
          rig.syncedContentScripts('default', extId).map((s) => s['runAt']),
          containsAll(<String>[
            'document_start',
            'document_end',
            'document_idle',
          ]),
        );

        controller.emitExtensionApiCall(
          requestId: 'req_storage_set',
          extensionId: extId,
          namespace: 'storage',
          method: 'local.set',
          args: const <String, dynamic>{
            'items': <String, dynamic>{'k': 'v'},
          },
        );
        controller.emitExtensionApiCall(
          requestId: 'req_manifest',
          extensionId: extId,
          namespace: 'runtime',
          method: 'getManifest',
        );
        await tester.pumpAndSettle();

        final byReq = <String, FakeExtensionMessageResponse>{
          for (final r in controller.extensionResponses) r.requestId: r,
        };
        expect(
          byReq.keys,
          containsAll(<String>['req_storage_set', 'req_manifest']),
        );
        expect(byReq['req_storage_set']!.error, isNull);
        expect(byReq['req_manifest']!.error, isNull);
        expect(
          jsonEncode(byReq['req_manifest']!.result),
          contains('Rogue E2E Content & Popup'),
        );
      },
    );

    testWidgets(
      'T3-11 (A9 + A5 + A8 | F4.5, F2.14, F4.4): Split-screen Save and share renders QR modal & sends shareUrl without overflow',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(
          tester,
          viewportSize: ViewportPresets.splitScreen,
        );

        const shareUrl = 'https://sarah-rogue.me/share';
        await rig.enterOmniboxText(tester, shareUrl);
        rig.activeWebView!.emitPageFinished(shareUrl, title: 'Share Me');
        await tester.pumpAndSettle();

        await rig.runWithOverflowCheck(tester, () async {
          await tester.tap(find.byKey(AppKeys.browserMenuButton));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(AppKeys.saveAndShareMenuItem));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(AppKeys.createQrCodeMenuItem));
          await tester.pumpAndSettle();

          expect(find.byKey(AppKeys.qrCodeModal), findsOneWidget);
          expect(find.byKey(AppKeys.qrCodeCopyButton), findsOneWidget);
          expect(find.byKey(AppKeys.qrCodeDownloadButton), findsOneWidget);

          await tester.tap(find.byKey(AppKeys.qrCodeCopyButton));
          // The QR picture is drawn off the test's fake clock.
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 300)),
          );
          await tester.pumpAndSettle();
          expect(
            rig.platformPort.imageClipboardWrites,
            contains('qrcode_sarah-rogue.me.png'),
          );

          // Dismiss QR modal via Escape or Close button.
          final closeBtn = find.text('Close');
          if (closeBtn.evaluate().isNotEmpty) {
            await tester.tap(closeBtn.last);
          } else {
            await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          }
          await tester.pumpAndSettle();

          await tester.tap(find.byKey(AppKeys.browserMenuButton));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(AppKeys.saveAndShareMenuItem));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(AppKeys.sendToDevicesMenuItem));
          await tester.pumpAndSettle();

          expect(rig.platformPort.sharedUrls.length, equals(1));
          expect(rig.platformPort.sharedUrls.single.url, equals(shareUrl));
          expect(rig.platformPort.sharedUrls.single.title, equals('Share Me'));
        });
      },
    );

    testWidgets(
      'T3-12 (A1 + A11 + A12 | F1.7, F5.1, F5.3, F6.1): AndroidManifest PwaActivity, PlatformBridgeHandler, rb://apps launch, and Open in Rogue Browser align end-to-end',
      (tester) async {
        final root = _resolveRepoRoot();
        final manifest = File(
          '${root.path}/android/app/src/main/AndroidManifest.xml',
        ).readAsStringSync();
        final pwaActivityBlock = RegExp(
          r'<activity\b[^>]*android:name="\.PwaActivity"[^>]*>[\s\S]*?</activity>',
        ).firstMatch(manifest);
        expect(pwaActivityBlock, isNotNull);
        final blockText = pwaActivityBlock!.group(0)!;
        expect(
          blockText,
          contains('android:documentLaunchMode="intoExisting"'),
        );
        expect(blockText, contains('android:taskAffinity=""'));
        expect(blockText, contains('android:resizeableActivity="true"'));
        expect(blockText, contains('android:supportsPictureInPicture="true"'));

        final mainDart = File('${root.path}/lib/main.dart').readAsStringSync();
        expect(mainDart, contains("@pragma('vm:entry-point')"));
        expect(mainDart, contains('void pwaMain(List<String> args)'));

        final platformHandler = File(
          '${root.path}/android/app/src/main/kotlin/io/github/sarahrogue81/rogue_browser/platform/PlatformBridgeHandler.kt',
        ).readAsStringSync();
        expect(platformHandler, contains('FLAG_ACTIVITY_NEW_DOCUMENT'));
        expect(platformHandler, contains('PwaActivity'));
        expect(platformHandler, contains('MainActivity'));

        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        const pwaUrl = 'https://app.sarah-rogue.me/launch';
        await rig.enterOmniboxText(tester, pwaUrl);
        rig.activeWebView!.emitPageFinished(pwaUrl, title: 'Launch App');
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

        await rig.enterOmniboxText(tester, RbRoutes.apps);
        expect(find.byKey(AppKeys.appsPage), findsOneWidget);
        expect(find.textContaining('Launch App'), findsWidgets);

        final appId =
            rig.platformPort.launchedPwaApps.lastOrNull?.id ??
            rig.platformPort.pinnedShortcuts.lastOrNull?.id ??
            'launch_app';

        await rig.pumpPwaApp(
          tester,
          appId: appId,
          initialUrl: pwaUrl,
          title: 'Launch App',
          profileId: 'default',
          viewportSize: ViewportPresets.pwaDefault,
        );

        await tester.tap(find.byKey(AppKeys.pwaMenuButton));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(AppKeys.pwaMenuOpenInBrowser));
        await tester.pumpAndSettle();

        expect(rig.platformPort.openedInMainBrowserRequests.length, equals(1));
        expect(
          rig.platformPort.openedInMainBrowserRequests.single.url,
          equals(pwaUrl),
        );
        expect(
          rig.platformPort.openedInMainBrowserRequests.single.profileId,
          equals('default'),
        );
      },
    );
  });
}
