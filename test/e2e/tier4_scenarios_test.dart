import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rogue_browser/main.dart';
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

List<String> _discoverTabIds(WidgetTester tester) {
  final tabStrip = find.byKey(AppKeys.tabStrip);
  final widgets = tester.widgetList<Widget>(
    find.descendant(
      matchRoot: true,
      of: tabStrip,
      matching: find.byWidgetPredicate((w) {
        final key = w.key;
        if (key is! ValueKey<String>) return false;
        final val = key.value;
        return val.startsWith('rb_tab_') &&
            !val.startsWith('rb_tab_close_') &&
            !val.startsWith('rb_tab_pin_') &&
            val != 'rb_tab_strip';
      }),
    ),
  );
  return widgets
      .map(
        (w) => (w.key! as ValueKey<String>).value.substring('rb_tab_'.length),
      )
      .toList();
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

String? _sdkDirFromLocalProperties(Directory root) {
  final file = File('${root.path}/android/local.properties');
  if (!file.existsSync()) return null;
  for (final rawLine in file.readAsLinesSync()) {
    final line = rawLine.trim();
    if (line.isEmpty || line.startsWith('#') || line.startsWith('!')) {
      continue;
    }
    const prefix = 'sdk.dir=';
    if (line.startsWith(prefix)) {
      final rawValue = line.substring(prefix.length).trim();
      final unescaped = rawValue.replaceAll(r'\:', ':').replaceAll(r'\\', r'\');
      if (unescaped.isNotEmpty) {
        return unescaped;
      }
    }
  }
  return null;
}

String? _resolveBuildToolPath(String toolName, Directory root) {
  final pathEnv = Platform.environment['PATH'] ?? '';
  for (final dirPath in pathEnv.split(Platform.isWindows ? ';' : ':')) {
    if (dirPath.trim().isEmpty) continue;
    final candidate = File('$dirPath/$toolName');
    if (candidate.existsSync()) {
      return candidate.path;
    }
  }

  final localSdkDir = _sdkDirFromLocalProperties(root);
  final sdkRoots = <String>[
    if ((Platform.environment['ANDROID_HOME'] ?? '').isNotEmpty)
      Platform.environment['ANDROID_HOME']!,
    if ((Platform.environment['ANDROID_SDK_ROOT'] ?? '').isNotEmpty)
      Platform.environment['ANDROID_SDK_ROOT']!,
    if (localSdkDir != null && localSdkDir.isNotEmpty) localSdkDir,
    if ((Platform.environment['HOME'] ?? '').isNotEmpty)
      '${Platform.environment['HOME']}/Android/Sdk',
  ];

  for (final sdkRoot in sdkRoots) {
    final preferred = File('$sdkRoot/build-tools/37.0.0/$toolName');
    if (preferred.existsSync()) {
      return preferred.path;
    }
    final buildToolsDir = Directory('$sdkRoot/build-tools');
    if (!buildToolsDir.existsSync()) continue;
    final versions =
        buildToolsDir
            .listSync()
            .whereType<Directory>()
            .map((d) => d.uri.pathSegments.where((s) => s.isNotEmpty).last)
            .toList()
          ..sort((a, b) => b.compareTo(a));
    for (final version in versions) {
      final candidate = File('$sdkRoot/build-tools/$version/$toolName');
      if (candidate.existsSync()) {
        return candidate.path;
      }
    }
  }
  return null;
}

String _extractActivityBlock(String manifest, String activityName) {
  final pattern = RegExp(
    '<activity\\b[^>]*android:name="${RegExp.escape(activityName)}"[^>]*>[\\s\\S]*?</activity>',
  );
  final match = pattern.firstMatch(manifest);
  expect(
    match,
    isNotNull,
    reason: 'Missing <activity> block for $activityName in AndroidManifest.xml',
  );
  return match!.group(0)!;
}

void _expectActivityWindowAndConfigFlags(
  String activityBlock,
  String activityName,
) {
  expect(
    activityBlock,
    contains('android:resizeableActivity="true"'),
    reason: '$activityName must set android:resizeableActivity="true"',
  );
  expect(
    activityBlock,
    contains('android:supportsPictureInPicture="true"'),
    reason: '$activityName must set android:supportsPictureInPicture="true"',
  );

  final configMatch = RegExp(r'android:configChanges="([^"]*)"')
      .firstMatch(activityBlock);
  expect(
    configMatch,
    isNotNull,
    reason: '$activityName missing android:configChanges attribute',
  );
  final configTokens = configMatch!
      .group(1)!
      .split('|')
      .map((t) => t.trim())
      .where((t) => t.isNotEmpty)
      .toSet();
  for (final flag in const <String>[
    'orientation',
    'keyboardHidden',
    'keyboard',
    'screenSize',
    'smallestScreenSize',
    'locale',
    'layoutDirection',
    'fontScale',
    'screenLayout',
    'density',
    'uiMode',
  ]) {
    expect(
      configTokens,
      contains(flag),
      reason: '$activityName android:configChanges missing token "$flag"',
    );
  }
}

void main() {
  group('Tier 4: Real-World End-to-End Application Scenarios', () {
    testWidgets(
      'T4-01 (First-Run Research & Multi-Page Session | A2, A3, A4, A8, A9, A12): Search, tabs, incognito exclusion, bookmarks, Find-in-Page, .mht/.html save, and rb:// pages',
      (tester) async {
        final rig = await E2ETestRig.create();
        final mhtTempFile = File('${rig.directories.cacheDir}/session_page.mht')
          ..writeAsStringSync(rig.loadFixtureString('sample_page.mht'));
        final htmlFixture = rig.loadFixtureString('sample_page.html');

        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        // 1. Initial rb://newtab
        expect(find.byKey(AppKeys.newTabPage), findsOneWidget);
        expect(find.byKey(AppKeys.newTabSearchField), findsOneWidget);

        // 2. Search via Omnibox (Google Search default)
        await rig.enterOmniboxText(tester, 'dart async');
        final searchUrl = rig.activeWebView?.loadedUrls.last ?? '';
        expect(searchUrl, startsWith('https://www.google.com/search?q='));
        expect(
          searchUrl.contains('dart+async') ||
              searchUrl.contains('dart%20async'),
          isTrue,
        );

        // 3. Open second tab and load sample page
        await tester.tap(find.byKey(AppKeys.newTabButton));
        await tester.pumpAndSettle();
        final tabIdsAfterSecond = _discoverTabIds(tester);
        expect(tabIdsAfterSecond.length, greaterThanOrEqualTo(2));
        final sampleTabId = tabIdsAfterSecond.last;

        const sampleUrl = 'https://sarah-rogue.me/sample';
        await rig.enterOmniboxText(tester, sampleUrl);
        final sampleController = rig.activeWebView;
        expect(sampleController, isNotNull);
        sampleController!.emitPageFinished(
          sampleUrl,
          title: 'Rogue Browser Sample Page',
          canGoBack: true,
        );
        sampleController.onSaveWebArchive = (_) async => mhtTempFile.path;
        sampleController.captureHtmlResponse = htmlFixture;
        await tester.pumpAndSettle();

        // 4. Bookmark and verify Bookmarks bar
        await tester.tap(find.byKey(AppKeys.bookmarkStarButton));
        await tester.pumpAndSettle();
        expect(find.byKey(AppKeys.bookmarksBar), findsOneWidget);
        expect(
          find.descendant(
            matchRoot: true,
            of: find.byKey(AppKeys.bookmarksBar),
            matching: find.textContaining('Rogue Browser Sample Page'),
          ),
          findsOneWidget,
        );

        // 5. Open incognito tab, browse private URL, and close it
        await tester.tap(find.byKey(AppKeys.incognitoButton));
        await tester.pumpAndSettle();
        await rig.enterOmniboxText(tester, 'https://private.sarah-rogue.me');
        rig.activeWebView?.emitPageFinished(
          'https://private.sarah-rogue.me',
          title: 'Private Page',
        );
        await tester.pumpAndSettle();
        await _sendShortcut(tester, LogicalKeyboardKey.keyW, ctrl: true);

        // 6. Switch back to sample tab, Find-in-Page via Ctrl+F
        await tester.tap(find.byKey(AppKeys.tabItem(sampleTabId)));
        await tester.pumpAndSettle();
        await _sendShortcut(tester, LogicalKeyboardKey.keyF, ctrl: true);
        expect(find.byKey(AppKeys.findBar), findsOneWidget);
        await tester.enterText(find.byKey(AppKeys.findBarField), 'rogue');
        await tester.pumpAndSettle();
        expect(sampleController.findQueries, contains('rogue'));

        sampleController.emitFindResult(
          const FindResult(activeMatchOrdinal: 0, numberOfMatches: 5),
        );
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            matchRoot: true,
            of: find.byKey(AppKeys.findBarMatchCount),
            matching: find.textContaining('1/5'),
          ),
          findsOneWidget,
        );
        await tester.tap(find.byKey(AppKeys.findBarCloseButton));
        await tester.pumpAndSettle();

        // 7. Save page as .mht and .html
        await tester.tap(find.byKey(AppKeys.browserMenuButton));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(AppKeys.saveAndShareMenuItem));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(AppKeys.savePageAsMenuItem));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(AppKeys.savePageMhtOption));
        await tester.pumpAndSettle();

        expect(sampleController.savedArchivePaths.length, equals(1));
        expect(rig.downloadPort.savedLocalFiles.length, equals(1));
        expect(
          rig.downloadPort.savedLocalFiles.single.fileName,
          endsWith('.mht'),
        );

        await tester.tap(find.byKey(AppKeys.browserMenuButton));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(AppKeys.saveAndShareMenuItem));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(AppKeys.savePageAsMenuItem));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(AppKeys.savePageHtmlOption));
        await tester.pumpAndSettle();

        expect(sampleController.captureHtmlCount, equals(1));
        expect(rig.downloadPort.savedBytesRecords.length, equals(1));
        expect(
          rig.downloadPort.savedBytesRecords.single.fileName,
          endsWith('.html'),
        );

        // 8. Verify rb://bookmarks, rb://history (incognito absent), rb://downloads
        await rig.enterOmniboxText(tester, RbRoutes.bookmarks);
        expect(find.byKey(AppKeys.bookmarksPage), findsOneWidget);
        expect(find.textContaining('Rogue Browser Sample Page'), findsWidgets);

        await rig.enterOmniboxText(tester, RbRoutes.history);
        expect(find.byKey(AppKeys.historyPage), findsOneWidget);
        expect(find.textContaining('sarah-rogue.me/sample'), findsWidgets);
        expect(find.textContaining('private.sarah-rogue.me'), findsNothing);

        await rig.enterOmniboxText(tester, RbRoutes.downloads);
        expect(find.byKey(AppKeys.downloadsPage), findsOneWidget);
        expect(find.textContaining('.mht'), findsWidgets);
        expect(find.textContaining('.html'), findsWidgets);
      },
    );

    testWidgets(
      'T4-02 (Chrome Web Store Extension Lifecycle | A6, A7, A8, A12): Install DNR & Content extensions, pin popup, inject scripts, sync DNR, disable & uninstall',
      (tester) async {
        final rig = await E2ETestRig.create(useFakeExtensionService: false);
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        final dnrId = await _installCrxViaCws(
          tester,
          rig,
          'valid_dnr_blocker.crx',
        );
        final contentId = await _installCrxViaCws(
          tester,
          rig,
          'valid_content_popup.crx',
        );

        await rig.openExtensionsPage(tester);
        expect(find.byKey(AppKeys.extensionsPage), findsOneWidget);
        expect(find.textContaining('Rogue E2E DNR Blocker'), findsWidgets);
        expect(find.textContaining('Rogue E2E Content & Popup'), findsWidgets);

        final syncedInitial = jsonEncode(
          rig.channelMocks.lastSyncedPayloadsByProfile['default'],
        );
        expect(syncedInitial, contains('ads.sarah-rogue.me'));
        expect(syncedInitial, contains('tracking.example.net'));
        expect(syncedInitial, contains('https://clean.example.org/stub.js'));
        expect(syncedInitial, contains('/blocked.html'));

        // Pin content extension via toolbar Extensions popover and open popup.
        await rig.pinExtensionViaMenu(tester, 'Rogue E2E Content & Popup');

        final pinnedContentBtn = find.byKey(
          AppKeys.pinnedExtensionButton(contentId),
        );
        expect(pinnedContentBtn, findsOneWidget);

        await tester.tap(pinnedContentBtn);
        await tester.pumpAndSettle();
        final expectedPopupUrl = 'chrome-extension://$contentId/popup.html';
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

        // Load matching page and verify content script injection + chrome.* APIs.
        const pageUrl = 'https://www.sarah-rogue.me/page';
        await rig.enterOmniboxText(tester, pageUrl);
        final pageController = rig.activeWebView;
        expect(pageController, isNotNull);
        pageController!.emitPageStarted(pageUrl);
        await tester.pumpAndSettle();
        pageController.emitPageFinished(pageUrl, title: 'Example Target');
        await tester.pumpAndSettle();

        // Injection runs natively from the synced payload (ExtensionScriptBridge);
        // verify the injection plan and the unpacked sources it references.
        final injected = rig.syncedInjectionSource('default', contentId);
        expect(injected, contains('#rogue-e2e-banner'));
        expect(injected, contains('__rogueContentStart'));
        expect(injected, contains('__rogueContentEnd'));
        expect(injected, contains('__rogueContentIdle'));
        expect(
          rig.syncedContentScripts('default', contentId).map((s) => s['runAt']),
          containsAll(<String>[
            'document_start',
            'document_end',
            'document_idle',
          ]),
        );

        pageController.emitExtensionApiCall(
          requestId: 't4_set',
          extensionId: contentId,
          namespace: 'storage',
          method: 'local.set',
          args: const <String, dynamic>{
            'items': <String, dynamic>{'highlightColor': '#1a73e8'},
          },
        );
        pageController.emitExtensionApiCall(
          requestId: 't4_get',
          extensionId: contentId,
          namespace: 'storage',
          method: 'local.get',
          args: const <String, dynamic>{
            'keys': <String>['highlightColor'],
          },
        );
        pageController.emitExtensionApiCall(
          requestId: 't4_manifest',
          extensionId: contentId,
          namespace: 'runtime',
          method: 'getManifest',
        );
        pageController.emitExtensionApiCall(
          requestId: 't4_tabs',
          extensionId: contentId,
          namespace: 'tabs',
          method: 'query',
          args: const <String, dynamic>{'active': true},
          pageUrl: 'chrome-extension://$contentId/popup.html',
        );
        pageController.emitExtensionApiCall(
          requestId: 't4_tabs_from_page',
          extensionId: contentId,
          namespace: 'tabs',
          method: 'query',
          args: const <String, dynamic>{'active': true},
        );
        await tester.pumpAndSettle();

        final byReq = <String, FakeExtensionMessageResponse>{
          for (final r in pageController.extensionResponses) r.requestId: r,
        };
        expect(
          byReq.keys,
          containsAll(<String>['t4_set', 't4_get', 't4_manifest', 't4_tabs']),
        );
        expect(byReq['t4_get']!.error, isNull);
        expect(jsonEncode(byReq['t4_get']!.result), contains('#1a73e8'));
        expect(byReq['t4_manifest']!.error, isNull);
        expect(byReq['t4_tabs']!.error, isNull);
        // Like Chrome, content scripts (web pages) get no chrome.tabs.
        expect(
          byReq['t4_tabs_from_page']!.error,
          contains('not available in content scripts'),
        );

        // Disable DNR blocker and uninstall content popup in rb://extensions.
        await rig.openExtensionsPage(tester);
        expect(find.byKey(AppKeys.extensionsPage), findsOneWidget);

        final dnrCard = find.ancestor(
          of: find.textContaining('Rogue E2E DNR Blocker'),
          matching: find.byType(Card),
        );
        final dnrSwitch = dnrCard.evaluate().isNotEmpty
            ? find.descendant(
                matchRoot: true,
                of: dnrCard.first,
                matching: find.byType(Switch),
              )
            : find.descendant(
                matchRoot: true,
                of: find.byKey(AppKeys.extensionsPage),
                matching: find.byType(Switch),
              );
        expect(dnrSwitch, findsWidgets);
        await tester.tap(dnrSwitch.first);
        await tester.pumpAndSettle();

        final syncedAfterDisable = jsonEncode(
          rig.channelMocks.lastSyncedPayloadsByProfile['default'],
        );
        expect(syncedAfterDisable, isNot(contains('ads.sarah-rogue.me')));

        final contentCard = find.ancestor(
          of: find.textContaining('Rogue E2E Content & Popup'),
          matching: find.byType(Card),
        );
        final removeBtn = contentCard.evaluate().isNotEmpty
            ? find.descendant(
                matchRoot: true,
                of: contentCard.first,
                matching: find.text('Remove'),
              )
            : find.text('Remove');
        expect(removeBtn, findsWidgets);
        await tester.tap(removeBtn.last);
        await tester.pumpAndSettle();

        final confirmRemove = find.text('Remove');
        if (confirmRemove.evaluate().isNotEmpty) {
          await tester.tap(confirmRemove.last);
          await tester.pumpAndSettle();
        }
        // Uninstall deletes the unpacked directory (real disk I/O) first.
        await rig.pumpUntilReal(
          tester,
          () => rig.channelMocks.extensionCalls.any(
            (c) =>
                c.method == 'unregisterExtension' &&
                jsonEncode(c.arguments).contains(contentId),
          ),
          description: 'unregisterExtension for content extension',
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(AppKeys.pinnedExtensionButton(contentId)),
          findsNothing,
        );
        expect(dnrId, isNotEmpty);
      },
    );

    testWidgets(
      'T4-03 (Multi-Profile Work vs. Personal Isolation | A4, A6, A7, A8, A10, A12): Theme, SAF folder, bookmarks, history, downloads, extensions, and restart persistence isolate cleanly',
      (tester) async {
        final rig = await E2ETestRig.create(useFakeExtensionService: false);
        rig.downloadPort.nextTreeSelection = const SafTreeSelection(
          treeUri: 'content://com.android.externalstorage.documents/tree/primary%3ADownloads%2FWorkDocs',
          displayName: 'WorkDocs',
        );

        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        // 1. Create "Work" profile and configure isolated state.
        final workId = await _createProfileViaPopover(tester, 'Work');
        await _switchToProfile(tester, workId);

        await rig.enterOmniboxText(tester, RbRoutes.settingsAppearance);
        await tester.tap(find.text('Dark').last);
        await tester.pumpAndSettle();
        expect(
          tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
          equals(ThemeMode.dark),
        );

        await rig.enterOmniboxText(tester, RbRoutes.settingsDownloads);
        await tester.tap(find.byKey(AppKeys.settingsDownloadsChangeButton));
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            matchRoot: true,
            of: find.byKey(AppKeys.settingsDownloadsLocationText),
            matching: find.textContaining('WorkDocs'),
          ),
          findsOneWidget,
        );

        const workUrl = 'https://work.sarah-rogue.me/portal';
        await rig.enterOmniboxText(tester, workUrl);
        final workController = rig.activeWebView;
        expect(workController, isNotNull);
        workController!.emitPageFinished(workUrl, title: 'Work Portal');
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(AppKeys.bookmarkStarButton));
        await tester.pumpAndSettle();

        workController.emitDownloadRequested(
          url: 'https://work.sarah-rogue.me/work-report.pdf',
          suggestedFilename: 'work-report.pdf',
          mimeType: 'application/pdf',
          contentLength: 1024,
        );
        await tester.pumpAndSettle();
        final started = rig.downloadPort.startedDownloads.single;
        rig.downloadPort.emitCompleted(
          downloadId: started.downloadId,
          targetUri: 'content://rogue/saf/work-report.pdf',
          fileName: 'work-report.pdf',
          totalBytes: 1024,
        );
        await tester.pumpAndSettle();

        await _installCrxViaCws(tester, rig, 'valid_dnr_blocker.crx');
        expect(
          jsonEncode(rig.channelMocks.lastSyncedPayloadsByProfile[workId]),
          contains('ads.sarah-rogue.me'),
        );

        // 2. Create "Personal" profile and verify complete isolation.
        final personalId = await _createProfileViaPopover(tester, 'Personal');
        await _switchToProfile(tester, personalId);

        expect(
          tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
          isNot(equals(ThemeMode.dark)),
        );
        expect(
          find.descendant(
            matchRoot: true,
            of: find.byKey(AppKeys.bookmarksBar),
            matching: find.textContaining('Work Portal'),
          ),
          findsNothing,
        );

        await rig.enterOmniboxText(tester, RbRoutes.settingsDownloads);
        expect(
          find.descendant(
            matchRoot: true,
            of: find.byKey(AppKeys.settingsDownloadsLocationText),
            matching: find.textContaining('WorkDocs'),
          ),
          findsNothing,
        );

        await rig.enterOmniboxText(tester, RbRoutes.history);
        expect(find.textContaining('work.sarah-rogue.me'), findsNothing);

        await rig.enterOmniboxText(tester, RbRoutes.downloads);
        expect(find.textContaining('work-report.pdf'), findsNothing);

        final personalSyncPayload = jsonEncode(
          rig.channelMocks.lastSyncedPayloadsByProfile[personalId] ??
              rig.channelMocks.extensionCalls
                  .where((c) => c.method == 'syncProfileExtensions')
                  .last
                  .arguments,
        );
        expect(personalSyncPayload, isNot(contains('ads.sarah-rogue.me')));

        // 3. Simulate restart using the same PersistenceStore.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        await tester.tap(find.byKey(AppKeys.profileAvatarButton));
        await tester.pumpAndSettle();
        expect(find.byKey(AppKeys.profileSwitchItem(workId)), findsOneWidget);
        expect(
          find.byKey(AppKeys.profileSwitchItem(personalId)),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'T4-04 (Install & Operate Standalone PWA Window | A3, A5, A7, A9, A11, A12): Create PWA shortcut, inspect extensions, run PWA menu actions, and uninstall',
      (tester) async {
        final rig = await E2ETestRig.create(useFakeExtensionService: true);
        final contentBytes = rig.loadFixtureBytes('valid_content_popup.crx');
        final contentId = Crx3Inspector.inspect(contentBytes).extensionId;
        await rig.extensionService!.installFromCrxBytes(
          contentBytes,
          extensionIdHint: contentId,
          profileId: 'default',
        );
        await rig.extensionService!.setFullAccess(
          extensionId: contentId,
          profileId: 'default',
          fullAccess: true,
        );

        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        const pwaUrl = 'https://notes.sarah-rogue.me/app';
        await rig.enterOmniboxText(tester, pwaUrl);
        rig.activeWebView!.emitPageFinished(pwaUrl, title: 'Rogue Notes');
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(AppKeys.browserMenuButton));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(AppKeys.saveAndShareMenuItem));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(AppKeys.createShortcutMenuItem));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(AppKeys.shortcutNameField),
          'Rogue Notes PWA',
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
        expect(rig.platformPort.pinnedShortcuts.single.openAsWindow, isTrue);

        await rig.enterOmniboxText(tester, RbRoutes.apps);
        expect(find.byKey(AppKeys.appsPage), findsOneWidget);
        expect(find.textContaining('Rogue Notes PWA'), findsWidgets);

        final appId =
            rig.platformPort.launchedPwaApps.lastOrNull?.id ??
            rig.platformPort.pinnedShortcuts.single.id;

        // Launch standalone PWA window.
        await rig.pumpPwaApp(
          tester,
          appId: appId,
          initialUrl: pwaUrl,
          title: 'Rogue Notes PWA',
          profileId: 'default',
          viewportSize: ViewportPresets.pwaDefault,
        );

        // Inspect PWA Extensions popup & Manage extensions.
        await tester.tap(find.byKey(AppKeys.pwaExtensionsButton));
        await tester.pumpAndSettle();
        expect(find.byKey(AppKeys.pwaExtensionsPopup), findsOneWidget);
        expect(find.textContaining('Full access'), findsWidgets);
        expect(
          find.textContaining('Rogue E2E Content & Popup'),
          findsOneWidget,
        );
        await tester.tap(find.byKey(AppKeys.pwaManageExtensionsButton));
        await tester.pumpAndSettle();
        expect(
          rig.platformPort.openedInMainBrowserRequests.last.url,
          equals(RbRoutes.extensions),
        );

        // App info
        await tester.tap(find.byKey(AppKeys.pwaMenuButton));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(AppKeys.pwaMenuAppInfo));
        await tester.pumpAndSettle();
        expect(find.textContaining('Rogue Notes PWA'), findsWidgets);
        expect(find.textContaining('notes.sarah-rogue.me'), findsWidgets);
        final dismissBtn = find.text('Close').evaluate().isNotEmpty
            ? find.text('Close').last
            : find.text('OK').last;
        await tester.tap(dismissBtn);
        await tester.pumpAndSettle();

        // Copy URL
        await tester.tap(find.byKey(AppKeys.pwaMenuButton));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(AppKeys.pwaMenuCopyUrl));
        await tester.pumpAndSettle();
        expect(rig.platformPort.clipboardWrites, contains(pwaUrl));

        // Find and Edit (Find, Cut, Copy, Paste)
        final pwaController = rig.activeWebView!;
        await tester.tap(find.byKey(AppKeys.pwaMenuButton));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(AppKeys.pwaMenuFindAndEdit));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(AppKeys.pwaMenuFind));
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(AppKeys.findBarField), 'rogue');
        await tester.pumpAndSettle();
        expect(pwaController.findQueries, contains('rogue'));
        await tester.tap(find.byKey(AppKeys.findBarCloseButton));
        await tester.pumpAndSettle();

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
          pwaController.editCommands,
          equals(const <WebViewEditCommand>[
            WebViewEditCommand.cut,
            WebViewEditCommand.copy,
            WebViewEditCommand.paste,
          ]),
        );

        // Print
        await tester.tap(find.byKey(AppKeys.pwaMenuButton));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(AppKeys.pwaMenuPrint));
        await tester.pumpAndSettle();
        expect(pwaController.printJobs.length, greaterThanOrEqualTo(1));

        // Open in Rogue Browser
        await tester.tap(find.byKey(AppKeys.pwaMenuButton));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(AppKeys.pwaMenuOpenInBrowser));
        await tester.pumpAndSettle();
        expect(
          rig.platformPort.openedInMainBrowserRequests.any(
            (r) => r.url == pwaUrl && r.profileId == 'default',
          ),
          isTrue,
        );

        // Uninstall and verify removal in rb://apps
        await tester.tap(find.byKey(AppKeys.pwaMenuButton));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(AppKeys.pwaMenuUninstall));
        await tester.pumpAndSettle();
        final confirmUninstall = find.text('Uninstall');
        if (confirmUninstall.evaluate().isNotEmpty) {
          await tester.tap(confirmUninstall.last);
          await tester.pumpAndSettle();
        }

        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);
        await rig.enterOmniboxText(tester, RbRoutes.apps);
        expect(find.byKey(AppKeys.appsPage), findsOneWidget);
        expect(find.text('Rogue Notes PWA'), findsNothing);
      },
    );

    testWidgets(
      'T4-05 (Streaming Media, Widevine DRM, WebRTC, Fullscreen & PiP | A2, A8, A9): Desktop UA media playback, fullscreen, PiP, MediaSession, and responsive resize',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        const mediaUrl = 'https://media.sarah-rogue.me/stream';
        await rig.enterOmniboxText(tester, mediaUrl);
        final controller = rig.activeWebView;
        expect(controller, isNotNull);
        expect(
          controller!.creationParams.userAgent,
          equals(kDefaultDesktopUserAgent),
        );
        expect(
          controller.creationParams.userAgent,
          contains('X11; Linux x86_64'),
        );

        final observedStates = <MediaState>[];
        final sub = controller.events.listen((event) {
          if (event is MediaStateChangedEvent) {
            observedStates.add(event.state);
          }
        });
        addTearDown(sub.cancel);

        controller.emitPageFinished(mediaUrl, title: 'Rogue 4K Stream');
        controller.emitMediaStateChanged(
          const MediaState(
            isPlaying: true,
            hasAudio: true,
            hasVideo: true,
            title: 'Rogue 4K Stream',
            artist: 'Rogue Studio',
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(AppKeys.siteInfoButton));
        await tester.pumpAndSettle();
        expect(find.byKey(AppKeys.siteInfoPopover), findsOneWidget);
        expect(find.textContaining('media.sarah-rogue.me'), findsWidgets);
        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();

        // Enter HTML5 video fullscreen.
        controller.emitFullscreenChanged(true);
        await tester.pumpAndSettle();
        expect(find.byKey(AppKeys.tabStrip), findsNothing);
        expect(find.byKey(AppKeys.browserToolbar), findsNothing);
        expect(rig.platformPort.fullscreenHistory, contains(true));

        // Transition to PiP with background audio / MediaSession active.
        final enteredPip = await controller.enterPip();
        expect(enteredPip, isTrue);
        expect(controller.enterPipCount, greaterThanOrEqualTo(1));
        controller.emitMediaStateChanged(
          const MediaState(
            isPlaying: true,
            isInPip: true,
            hasAudio: true,
            hasVideo: true,
            title: 'Rogue 4K Stream',
            artist: 'Rogue Studio',
          ),
        );
        await tester.pumpAndSettle();
        expect(observedStates.last.isInPip, isTrue);
        expect(observedStates.last.isPlaying, isTrue);

        // Exit fullscreen and resize across split-screen, phone, and desktop without overflow.
        controller.emitFullscreenChanged(false);
        await tester.pumpAndSettle();
        expect(find.byKey(AppKeys.tabStrip), findsOneWidget);
        expect(find.byKey(AppKeys.browserToolbar), findsOneWidget);

        await rig.runWithOverflowCheck(tester, () async {
          for (final size in const <Size>[
            ViewportPresets.splitScreen,
            ViewportPresets.compactPhone,
            ViewportPresets.desktop,
          ]) {
            await rig.setViewportSize(tester, size);
            expect(find.byKey(AppKeys.browserShell), findsOneWidget);
            expect(find.byKey(AppKeys.browserToolbar), findsOneWidget);
          }
        });
      },
    );

    test('T4-06 (Release Packaging, Dual Fat APK & CI Integrity Audit | A1): Full static packaging, manifest, Kotlin bridges, CI release workflow, and dual APK verification', () {
      final root = _resolveRepoRoot();
      final verifyApks = Platform.environment['ROGUE_VERIFY_APKS'] == 'true';

      // 1. pubspec.yaml
      final pubspec = File('${root.path}/pubspec.yaml').readAsStringSync();
      expect(pubspec, contains('name: rogue_browser'));
      expect(pubspec, contains('sdk: ^3.14.0'));
      expect(pubspec, contains('material_ui:'));
      expect(pubspec, contains('archive:'));
      expect(pubspec, contains('qr:'));
      expect(pubspec, contains('path:'));
      expect(pubspec, contains('cupertino_icons:'));

      // 2. android/app/build.gradle.kts & android/key.properties
      final gradle = File('${root.path}/android/app/build.gradle.kts')
          .readAsStringSync();
      final keyProps = File('${root.path}/android/key.properties');
      expect(keyProps.existsSync(), isTrue);
      expect(gradle, contains('compileSdk = 37'));
      expect(gradle, contains('minSdk = 37'));
      expect(gradle, contains('targetSdk = 37'));
      expect(gradle, contains('abiFilters += listOf("arm64-v8a", "x86_64")'));
      expect(gradle, contains('rootProject.file("key.properties")'));
      expect(gradle, contains('ROGUE_KEYSTORE_PATH'));
      expect(gradle, contains('ROGUE_STORE_PASSWORD'));
      expect(gradle, contains('ROGUE_KEY_PASSWORD'));
      expect(gradle, contains('ROGUE_KEY_ALIAS'));
      expect(gradle, contains('signingConfigs'));
      expect(gradle, contains('create("release")'));
      expect(
        gradle,
        contains('signingConfig = signingConfigs.getByName("release")'),
      );
      expect(
        gradle,
        contains('applicationId = "io.github.sarahrogue81.rogue_browser"'),
      );
      expect(gradle, contains('applicationIdSuffix = ".debug"'));
      expect(gradle, contains('CopyRogueApkTask'));
      expect(
        gradle,
        contains(r'outputs/flutter-apk/Rogue-Browser-${variant.name}.apk'),
      );

      // 3. strings.xml
      final mainStrings = File(
        '${root.path}/android/app/src/main/res/values/strings.xml',
      ).readAsStringSync();
      final debugStrings = File(
        '${root.path}/android/app/src/debug/res/values/strings.xml',
      ).readAsStringSync();
      expect(
        mainStrings,
        contains('<string name="app_name">Rogue Browser</string>'),
      );
      expect(
        debugStrings,
        contains('<string name="app_name">Rogue Browser (Debug)</string>'),
      );

      // 4. AndroidManifest.xml
      final manifest = File(
        '${root.path}/android/app/src/main/AndroidManifest.xml',
      ).readAsStringSync();
      for (final perm in const <String>[
        'android.permission.INTERNET',
        'android.permission.ACCESS_NETWORK_STATE',
        'android.permission.CAMERA',
        'android.permission.RECORD_AUDIO',
        'android.permission.MODIFY_AUDIO_SETTINGS',
        'android.permission.FOREGROUND_SERVICE',
        'android.permission.FOREGROUND_SERVICE_MEDIA_PLAYBACK',
        'android.permission.POST_NOTIFICATIONS',
      ]) {
        expect(manifest, contains(perm));
      }
      final mainActivityBlock = _extractActivityBlock(
        manifest,
        '.MainActivity',
      );
      _expectActivityWindowAndConfigFlags(mainActivityBlock, '.MainActivity');
      expect(mainActivityBlock, contains('android.intent.action.MAIN'));
      expect(mainActivityBlock, contains('android.intent.category.LAUNCHER'));
      expect(mainActivityBlock, contains('android.intent.action.VIEW'));
      expect(mainActivityBlock, contains('android.intent.category.DEFAULT'));
      expect(mainActivityBlock, contains('android.intent.category.BROWSABLE'));
      expect(mainActivityBlock, contains('android:scheme="http"'));
      expect(mainActivityBlock, contains('android:scheme="https"'));

      final pwaActivityBlock = _extractActivityBlock(manifest, '.PwaActivity');
      _expectActivityWindowAndConfigFlags(pwaActivityBlock, '.PwaActivity');
      expect(
        pwaActivityBlock,
        contains('android:documentLaunchMode="intoExisting"'),
      );
      expect(pwaActivityBlock, contains('android:taskAffinity=""'));

      // 5. .github/workflows/release.yml
      final workflowsDir = Directory('${root.path}/.github/workflows');
      expect(workflowsDir.existsSync(), isTrue);
      final workflowFiles = workflowsDir
          .listSync()
          .whereType<File>()
          .map((f) => f.uri.pathSegments.last)
          .toList();
      expect(workflowFiles, equals(const <String>['release.yml']));
      final releaseYml = File('${workflowsDir.path}/release.yml')
          .readAsStringSync();
      expect(releaseYml, contains("java-version: '21'"));
      expect(releaseYml, contains('platforms;android-37.0'));
      expect(releaseYml, contains('build-tools;37.0.0'));
      expect(releaseYml, contains("flutter-version: '3.50.1'"));
      expect(releaseYml, contains('flutter analyze'));
      expect(releaseYml, contains('flutter test'));
      expect(releaseYml, contains('flutter build apk --release'));
      expect(releaseYml, contains('softprops/action-gh-release'));
      expect(releaseYml, contains('tag_name: latest'));
      expect(
        releaseYml,
        contains('build/app/outputs/flutter-apk/Rogue-Browser-release.apk'),
      );
      expect(releaseYml.contains('.zip'), isFalse);

      // 6. Dart & Kotlin entrypoints
      final mainDart = File('${root.path}/lib/main.dart').readAsStringSync();
      expect(mainDart, contains('class RogueBrowserApp'));
      expect(mainDart, contains('class RoguePwaApp'));
      expect(mainDart, contains("@pragma('vm:entry-point')"));
      expect(mainDart, contains('void pwaMain(List<String> args)'));
      expect(const RogueBrowserApp(), isA<Widget>());
      expect(
        const RoguePwaApp(
          appId: 'audit',
          initialUrl: 'https://sarah-rogue.me',
          title: 'Audit',
          profileId: 'default',
        ),
        isA<Widget>(),
      );

      const kotlinBase =
          'android/app/src/main/kotlin/io/github/sarahrogue81/rogue_browser';
      expect(
        File('${root.path}/$kotlinBase/MainActivity.kt').existsSync(),
        isTrue,
      );
      expect(
        File('${root.path}/$kotlinBase/platform/PlatformBridgeHandler.kt')
            .existsSync(),
        isTrue,
      );

      final pwaActivityKt = File('${root.path}/$kotlinBase/PwaActivity.kt');
      final pluginKt = File('${root.path}/$kotlinBase/RogueBrowserPlugin.kt');
      if (verifyApks || pwaActivityKt.existsSync() || pluginKt.existsSync()) {
        expect(pwaActivityKt.existsSync(), isTrue);
        expect(pluginKt.existsSync(), isTrue);
      }

      // 7. Dual fat APK inspection (when APKs exist or ROGUE_VERIFY_APKS=true)
      final debugApk = File(
        '${root.path}/build/app/outputs/flutter-apk/Rogue-Browser-debug.apk',
      );
      final releaseApk = File(
        '${root.path}/build/app/outputs/flutter-apk/Rogue-Browser-release.apk',
      );
      if (verifyApks || debugApk.existsSync() || releaseApk.existsSync()) {
        expect(debugApk.existsSync(), isTrue);
        expect(releaseApk.existsSync(), isTrue);

        for (final apk in <File>[debugApk, releaseApk]) {
          final archive = ZipDecoder().decodeBytes(apk.readAsBytesSync());
          final entryNames = archive.files.map((f) => f.name).toSet();
          expect(entryNames, contains('AndroidManifest.xml'));
          expect(entryNames, contains('lib/arm64-v8a/libflutter.so'));
          expect(entryNames, contains('lib/x86_64/libflutter.so'));
          expect(
            entryNames.any((n) => n.startsWith('lib/armeabi-v7a/')),
            isFalse,
            reason: 'Unexpected 32-bit armeabi-v7a ABI in ${apk.path}',
          );
          expect(
            entryNames.any((n) => n.startsWith('lib/x86/')),
            isFalse,
            reason: 'Unexpected 32-bit x86 ABI in ${apk.path}',
          );
        }

        final aapt2Path = _resolveBuildToolPath('aapt2', root);
        if (verifyApks || aapt2Path != null) {
          expect(aapt2Path, isNotNull, reason: 'aapt2 not found');
          final debugBadging = Process.runSync(aapt2Path!, <String>[
            'dump',
            'badging',
            debugApk.path,
          ]);
          expect(
            debugBadging.exitCode,
            equals(0),
            reason: '${debugBadging.stdout}\n${debugBadging.stderr}',
          );
          final debugOut = debugBadging.stdout.toString();
          expect(
            debugOut,
            contains("name='io.github.sarahrogue81.rogue_browser.debug'"),
          );
          expect(debugOut, contains("minSdkVersion:'37'"));
          expect(debugOut, contains("targetSdkVersion:'37'"));
          expect(
            debugOut,
            contains("application-label:'Rogue Browser (Debug)'"),
          );

          final releaseBadging = Process.runSync(aapt2Path, <String>[
            'dump',
            'badging',
            releaseApk.path,
          ]);
          expect(
            releaseBadging.exitCode,
            equals(0),
            reason: '${releaseBadging.stdout}\n${releaseBadging.stderr}',
          );
          final releaseOut = releaseBadging.stdout.toString();
          expect(
            releaseOut,
            contains("name='io.github.sarahrogue81.rogue_browser'"),
          );
          expect(releaseOut, contains("minSdkVersion:'37'"));
          expect(releaseOut, contains("targetSdkVersion:'37'"));
          expect(releaseOut, contains("application-label:'Rogue Browser'"));
        }

        final apksignerPath = _resolveBuildToolPath('apksigner', root);
        if (verifyApks || apksignerPath != null) {
          expect(apksignerPath, isNotNull, reason: 'apksigner not found');
          final apksignerResult = Process.runSync(apksignerPath!, <String>[
            'verify',
            '--verbose',
            releaseApk.path,
          ]);
          expect(
            apksignerResult.exitCode,
            equals(0),
            reason: '${apksignerResult.stdout}\n${apksignerResult.stderr}',
          );
        }
      }
    });
  });
}
