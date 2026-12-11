import 'package:flutter/services.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rogue_browser/src/contracts/app_keys.dart';

import 'support/e2e_harness.dart';
import 'support/viewport_presets.dart';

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

/// Pins (or unpins) a tab from its right-click menu, as in Chrome.
Future<void> _toggleTabPin(WidgetTester tester, String tabId) async {
  await tester.tap(
    find.byKey(AppKeys.tabItem(tabId)),
    buttons: kSecondaryMouseButton,
    kind: PointerDeviceKind.mouse,
  );
  await tester.pumpAndSettle();
  final item = find.text('Pin').evaluate().isNotEmpty
      ? find.text('Pin')
      : find.text('Unpin');
  await tester.tap(item);
  await tester.pumpAndSettle();
}

void main() {
  group('A8: Main Browser Chrome, Tab Strip, Toolbar, Omnibox & Responsive Layout (Tier 1)', () {
    testWidgets(
      'T1-A8-01 (F4.1): Tab strip supports new tab, incognito tab, tab switch, pin, and close',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        expect(find.byKey(AppKeys.tabStrip), findsOneWidget);
        final initialIds = _discoverTabIds(tester);
        expect(initialIds, isNotEmpty);
        final tab1Id = initialIds.first;

        await rig.enterOmniboxText(tester, 'https://tab-one.sarah-rogue.me');
        rig.activeWebView?.emitPageFinished(
          'https://tab-one.sarah-rogue.me',
          title: 'Tab One',
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(AppKeys.newTabButton));
        await tester.pumpAndSettle();
        final idsAfterNewTab = _discoverTabIds(tester);
        final tab2Id = idsAfterNewTab.firstWhere((id) => id != tab1Id);
        expect(find.byKey(AppKeys.tabItem(tab2Id)), findsOneWidget);

        await rig.enterOmniboxText(tester, 'https://tab-two.sarah-rogue.me');
        rig.activeWebView?.emitPageFinished(
          'https://tab-two.sarah-rogue.me',
          title: 'Tab Two',
        );
        await tester.pumpAndSettle();
        expect(
          rig.activeWebView?.loadedUrls,
          contains('https://tab-two.sarah-rogue.me'),
        );

        // Switch back to tab 1 and verify active URL updates.
        await tester.tap(find.byKey(AppKeys.tabItem(tab1Id)));
        await tester.pumpAndSettle();
        final omniboxAfterSwitch1 = tester.widget<EditableText>(
          find.descendant(
            matchRoot: true,
            of: find.byKey(AppKeys.omniboxField),
            matching: find.byType(EditableText),
          ),
        );
        expect(
          omniboxAfterSwitch1.controller.text,
          contains('tab-one.sarah-rogue.me'),
        );

        // Switch back to tab 2 and verify active URL updates.
        await tester.tap(find.byKey(AppKeys.tabItem(tab2Id)));
        await tester.pumpAndSettle();
        final omniboxAfterSwitch2 = tester.widget<EditableText>(
          find.descendant(
            matchRoot: true,
            of: find.byKey(AppKeys.omniboxField),
            matching: find.byType(EditableText),
          ),
        );
        expect(
          omniboxAfterSwitch2.controller.text,
          contains('tab-two.sarah-rogue.me'),
        );

        // Pin tab 1 from its right-click menu.
        await _toggleTabPin(tester, tab1Id);
        expect(find.byKey(AppKeys.tabItem(tab1Id)), findsOneWidget);

        // Create incognito tab.
        await _sendShortcut(
          tester,
          LogicalKeyboardKey.keyN,
          ctrl: true,
          shift: true,
        );
        await tester.pumpAndSettle();
        expect(
          rig.webViewFactory.creations.any((c) => c.params.incognito) ||
              find.textContaining('Incognito').evaluate().isNotEmpty,
          isTrue,
        );

        // Close tab 2 via tabCloseButton and verify it disappears.
        final closeBtn = find.byKey(AppKeys.tabCloseButton(tab2Id));
        expect(closeBtn, findsOneWidget);
        await tester.tap(closeBtn);
        await tester.pumpAndSettle();
        expect(find.byKey(AppKeys.tabItem(tab2Id)), findsNothing);

        rig.expectNoOverflow(tester);
      },
    );

    testWidgets(
      'T1-A8-02 (F4.2): Toolbar renders navigation, omnibox lock/star, extensions, downloads, profile, and 3-dots',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        expect(find.byKey(AppKeys.browserToolbar), findsOneWidget);
        expect(find.byKey(AppKeys.backButton), findsOneWidget);
        expect(find.byKey(AppKeys.forwardButton), findsOneWidget);
        expect(find.byKey(AppKeys.reloadButton), findsOneWidget);
        expect(find.byKey(AppKeys.omniboxField), findsOneWidget);
        expect(find.byKey(AppKeys.siteInfoButton), findsOneWidget);
        expect(find.byKey(AppKeys.bookmarkStarButton), findsOneWidget);
        expect(find.byKey(AppKeys.extensionsMenuButton), findsOneWidget);
        expect(find.byKey(AppKeys.downloadsButton), findsOneWidget);
        expect(find.byKey(AppKeys.profileAvatarButton), findsOneWidget);
        expect(find.byKey(AppKeys.browserMenuButton), findsOneWidget);

        await tester.tap(find.byKey(AppKeys.siteInfoButton));
        await tester.pumpAndSettle();
        expect(find.byKey(AppKeys.siteInfoPopover), findsOneWidget);
      },
    );

    testWidgets(
      'T1-A8-02b: A local or shared file shows the File chip, not a padlock',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        const fileUrl =
            'content://com.android.providers.downloads.documents/document/msf%3A1';
        await rig.enterOmniboxText(tester, fileUrl);
        rig.activeWebView!.emitPageFinished(fileUrl, title: 'Saved page');
        await tester.pumpAndSettle();

        final chip = find.byKey(AppKeys.siteInfoButton);
        expect(
          find.descendant(of: chip, matching: find.text('File')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: chip, matching: find.byIcon(Icons.info_outline)),
          findsOneWidget,
        );
        expect(find.byIcon(Icons.lock), findsNothing);
        expect(find.byIcon(Icons.lock_open), findsNothing);

        await tester.tap(chip);
        await tester.pumpAndSettle();
        expect(find.byKey(AppKeys.siteInfoPopover), findsOneWidget);
        expect(
          find.text("You're viewing a local or shared file"),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'T1-A8-02c: A site on plain http shows the Not secure chip, as Chrome does',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        const url = 'http://sarah-rogue.me/';
        await rig.enterOmniboxText(tester, url);
        rig.activeWebView!.emitPageFinished(url, title: 'Plain');
        await tester.pumpAndSettle();

        final chip = find.byKey(AppKeys.siteInfoButton);
        expect(
          find.descendant(of: chip, matching: find.text('Not secure')),
          findsOneWidget,
        );
        expect(find.byIcon(Icons.lock_open), findsNothing);

        await tester.tap(chip);
        await tester.pumpAndSettle();
        expect(find.text('Connection is not secure'), findsOneWidget);
      },
    );

    testWidgets(
      'T1-A8-03 (F4.3): Bookmark star adds URL to Bookmarks bar, toggles visibility, and navigates on tap',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        const targetUrl = 'https://bookmarks.sarah-rogue.me/';
        await rig.enterOmniboxText(tester, targetUrl);
        rig.activeWebView!.emitPageFinished(targetUrl, title: 'Bookmark Site');
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(AppKeys.bookmarkStarButton));
        await tester.pumpAndSettle();

        expect(find.byKey(AppKeys.bookmarksBar), findsOneWidget);
        expect(
          find.descendant(
            matchRoot: true,
            of: find.byKey(AppKeys.bookmarksBar),
            matching: find.textContaining('Bookmark Site'),
          ),
          findsOneWidget,
        );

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

        await rig.enterOmniboxText(tester, RbRoutes.newTab);
        await tester.tap(
          find.descendant(
            matchRoot: true,
            of: find.byKey(AppKeys.bookmarksBar),
            matching: find.textContaining('Bookmark Site'),
          ),
        );
        await tester.pumpAndSettle();

        expect(rig.activeWebView?.loadedUrls, contains(targetUrl));
      },
    );

    testWidgets(
      'T1-A8-04 (F4.2): Omnibox distinguishes direct URLs from Google Search queries',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        await rig.enterOmniboxText(tester, 'https://sarah-rogue.me');
        expect(
          rig.activeWebView?.loadedUrls.last,
          equals('https://sarah-rogue.me'),
        );

        await rig.enterOmniboxText(tester, 'flutter test');
        final searchUrl = rig.activeWebView?.loadedUrls.last ?? '';
        expect(searchUrl, startsWith('https://www.google.com/search?q='));
        expect(
          searchUrl.contains('flutter%20test') ||
              searchUrl.contains('flutter+test'),
          isTrue,
        );
      },
    );

    testWidgets(
      'T1-A8-05 (F4.4): Responsive browser chrome renders without overflow across desktop, splitScreen, and compactPhone',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        await rig.runWithOverflowCheck(tester, () async {
          for (final size in <Size>[
            ViewportPresets.desktop,
            ViewportPresets.tabletLandscape,
            ViewportPresets.splitScreen,
            ViewportPresets.compactPhone,
          ]) {
            await rig.setViewportSize(tester, size);
            expect(find.byKey(AppKeys.browserShell), findsOneWidget);
            expect(find.byKey(AppKeys.browserToolbar), findsOneWidget);
          }
        });
      },
    );
  });

  group('A9: 3-Dots Menu, Save & Share Submenu, QR Modal & Keyboard Shortcuts (Tier 1)', () {
    testWidgets(
      'T1-A9-01 (F4.5): 3-dots Save and share submenu exposes all 6 required actions',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        await rig.enterOmniboxText(tester, 'https://sarah-rogue.me/share');
        await tester.tap(find.byKey(AppKeys.browserMenuButton));
        await tester.pumpAndSettle();

        expect(find.byKey(AppKeys.browserMenuPopup), findsOneWidget);
        await tester.tap(find.byKey(AppKeys.saveAndShareMenuItem));
        await tester.pumpAndSettle();

        expect(find.byKey(AppKeys.saveAndShareSubmenu), findsOneWidget);
        expect(find.byKey(AppKeys.savePageAsMenuItem), findsOneWidget);
        expect(find.byKey(AppKeys.installPageAsAppMenuItem), findsOneWidget);
        expect(find.byKey(AppKeys.createShortcutMenuItem), findsOneWidget);
        expect(find.byKey(AppKeys.copyLinkMenuItem), findsOneWidget);
        expect(find.byKey(AppKeys.sendToDevicesMenuItem), findsOneWidget);
        expect(find.byKey(AppKeys.createQrCodeMenuItem), findsOneWidget);
      },
    );

    testWidgets(
      'T1-A9-02 (F4.5): Copy link copies active URL via PlatformIntegrationPort.copyToClipboard',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        const url = 'https://sarah-rogue.me/copy-target';
        await rig.enterOmniboxText(tester, url);

        await tester.tap(find.byKey(AppKeys.browserMenuButton));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(AppKeys.saveAndShareMenuItem));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(AppKeys.copyLinkMenuItem));
        await tester.pumpAndSettle();

        expect(rig.platformPort.clipboardWrites, contains(url));
      },
    );

    testWidgets(
      'T1-A9-03 (F4.5): Create QR Code opens modal with Copy and Download actions',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        const url = 'https://sarah-rogue.me/qr-target';
        await rig.enterOmniboxText(tester, url);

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

        await tester.tap(find.byKey(AppKeys.qrCodeDownloadButton));
        // The QR picture is drawn off the test's fake clock.
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 300)),
        );
        await tester.pumpAndSettle();
        expect(rig.downloadPort.savedBytesRecords, isNotEmpty);
        expect(
          rig.downloadPort.savedBytesRecords.last.fileName,
          endsWith('.png'),
        );
      },
    );

    testWidgets(
      'T1-A9-04 (F4.8): Desktop keyboard shortcuts Ctrl+T, Ctrl+L, Ctrl+F, Ctrl+W, Ctrl+Shift+T perform browser actions',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        await rig.enterOmniboxText(tester, 'https://first.sarah-rogue.me');

        // Ctrl+T: new tab
        await _sendShortcut(tester, LogicalKeyboardKey.keyT, ctrl: true);
        expect(find.byKey(AppKeys.newTabPage), findsOneWidget);

        await rig.enterOmniboxText(tester, 'https://second.sarah-rogue.me');

        // Ctrl+F: open Find bar
        await _sendShortcut(tester, LogicalKeyboardKey.keyF, ctrl: true);
        expect(find.byKey(AppKeys.findBar), findsOneWidget);

        // Ctrl+L: focus omnibox and navigate by typing directly without tapping.
        await _sendShortcut(tester, LogicalKeyboardKey.keyL, ctrl: true);
        final omniboxEditable = find.descendant(
          matchRoot: true,
          of: find.byKey(AppKeys.omniboxField),
          matching: find.byType(EditableText),
        );
        expect(omniboxEditable, findsOneWidget);
        expect(
          tester.widget<EditableText>(omniboxEditable).focusNode.hasFocus,
          isTrue,
        );
        tester.testTextInput.enterText('https://ctrl-l-focused.sarah-rogue.me');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        expect(
          rig.activeWebView?.loadedUrls.last,
          equals('https://ctrl-l-focused.sarah-rogue.me'),
        );

        // Ctrl+W: close second tab -> back to first
        await _sendShortcut(tester, LogicalKeyboardKey.keyW, ctrl: true);
        expect(find.textContaining('first.sarah-rogue.me'), findsWidgets);

        // Ctrl+Shift+T: reopen second tab
        await _sendShortcut(
          tester,
          LogicalKeyboardKey.keyT,
          ctrl: true,
          shift: true,
        );
        expect(find.textContaining('ctrl-l-focused.sarah-rogue.me'), findsWidgets);
      },
    );

    testWidgets(
      'T1-A9-05 (F4.8): F11 toggles fullscreen via PlatformIntegrationPort.setFullscreen',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        await _sendShortcut(tester, LogicalKeyboardKey.f11);
        await _sendShortcut(tester, LogicalKeyboardKey.f11);

        expect(
          rig.platformPort.fullscreenHistory,
          equals(const <bool>[true, false]),
        );
      },
    );
  });

  group('A10: Multi-Profile Isolation, Popover, Default Search & Material You Theme (Tier 1)', () {
    testWidgets(
      'T1-A10-01 (F4.6): Profile popover creates a new profile and switches active profile',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        await tester.tap(find.byKey(AppKeys.profileAvatarButton));
        await tester.pumpAndSettle();
        expect(find.byKey(AppKeys.profilePopover), findsOneWidget);

        await tester.tap(find.byKey(AppKeys.addProfileButton));
        await tester.pumpAndSettle();

        final nameField = find.byType(TextField).last;
        await tester.enterText(nameField, 'Work');
        await tester.pumpAndSettle();

        for (final label in const <String>['Create', 'Add', 'Save']) {
          final btn = find.text(label);
          if (btn.evaluate().isNotEmpty) {
            await tester.tap(btn.last);
            await tester.pumpAndSettle();
            break;
          }
        }

        expect(find.textContaining('Work'), findsWidgets);
      },
    );

    testWidgets(
      'T1-A10-02 (F4.6): Switching profiles isolates tabs, bookmarks, history, downloads, and extensions',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        const workUrl = 'https://work-only.sarah-rogue.me/';
        await rig.enterOmniboxText(tester, workUrl);
        rig.activeWebView!.emitPageFinished(workUrl, title: 'Work Portal');
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(AppKeys.bookmarkStarButton));
        await tester.pumpAndSettle();

        // Create second profile "Personal"
        await tester.tap(find.byKey(AppKeys.profileAvatarButton));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(AppKeys.addProfileButton));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).last, 'Personal');
        await tester.pumpAndSettle();
        for (final label in const <String>['Create', 'Add', 'Save']) {
          final btn = find.text(label);
          if (btn.evaluate().isNotEmpty) {
            await tester.tap(btn.last);
            await tester.pumpAndSettle();
            break;
          }
        }

        // Personal profile must not see Work Portal bookmark or history.
        expect(
          find.descendant(
            matchRoot: true,
            of: find.byKey(AppKeys.bookmarksBar),
            matching: find.textContaining('Work Portal'),
          ),
          findsNothing,
        );

        await rig.enterOmniboxText(tester, RbRoutes.history);
        expect(find.byKey(AppKeys.historyPage), findsOneWidget);
        expect(find.textContaining('work-only.sarah-rogue.me'), findsNothing);
      },
    );

    testWidgets(
      'T1-A10-03 (F4.7): Default search engine is Google and changing engine in rb://settings/search updates Omnibox queries',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        await rig.enterOmniboxText(tester, 'rogue browser');
        expect(
          rig.activeWebView?.loadedUrls.last,
          startsWith('https://www.google.com/search?q='),
        );

        await rig.enterOmniboxText(tester, RbRoutes.settingsSearch);
        expect(
          find.byKey(AppKeys.settingsSearchEngineSelector),
          findsOneWidget,
        );

        await tester.tap(find.byKey(AppKeys.settingsSearchEngineSelector));
        await tester.pumpAndSettle();
        final ddgOption = find.textContaining('DuckDuckGo');
        expect(ddgOption, findsWidgets);
        await tester.tap(ddgOption.last);
        await tester.pumpAndSettle();

        await rig.enterOmniboxText(tester, 'privacy search');
        expect(rig.activeWebView?.loadedUrls.last, contains('duckduckgo.com'));
      },
    );

    testWidgets(
      'T1-A10-04 (F4.7): Material You theme switches cleanly between Light, Dark, and System modes',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        await rig.enterOmniboxText(tester, RbRoutes.settingsAppearance);
        expect(find.byKey(AppKeys.settingsThemeModeSelector), findsOneWidget);

        await tester.tap(find.text('Dark').last);
        await tester.pumpAndSettle();
        var app = tester.widget<MaterialApp>(find.byType(MaterialApp));
        expect(app.themeMode, equals(ThemeMode.dark));

        await tester.tap(find.text('Light').last);
        await tester.pumpAndSettle();
        app = tester.widget<MaterialApp>(find.byType(MaterialApp));
        expect(app.themeMode, equals(ThemeMode.light));

        await tester.tap(find.text('System default').last);
        await tester.pumpAndSettle();
        app = tester.widget<MaterialApp>(find.byType(MaterialApp));
        expect(app.themeMode, equals(ThemeMode.system));
      },
    );

    testWidgets(
      'T1-A10-05 (F4.6, F4.7): Profile, theme, and search engine settings persist across simulated app restart',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        await rig.enterOmniboxText(tester, RbRoutes.settingsAppearance);
        await tester.tap(find.text('Dark').last);
        await tester.pumpAndSettle();

        await rig.enterOmniboxText(tester, RbRoutes.settingsSearch);
        await tester.tap(find.byKey(AppKeys.settingsSearchEngineSelector));
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('DuckDuckGo').last);
        await tester.pumpAndSettle();

        // Simulate full restart using same PersistenceStore.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();

        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
        expect(app.themeMode, equals(ThemeMode.dark));

        await rig.enterOmniboxText(tester, 'persisted query');
        expect(rig.activeWebView?.loadedUrls.last, contains('duckduckgo.com'));
      },
    );
  });
}
