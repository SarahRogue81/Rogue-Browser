import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rogue_browser/src/contracts/app_keys.dart';
import 'package:rogue_browser/src/contracts/models.dart';
import 'package:rogue_browser/src/contracts/webview_port.dart';

import '../fixtures/e2e/crx3_fixture_builder.dart';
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

String _omniboxText(WidgetTester tester) {
  final editable = tester.widget<EditableText>(
    find.descendant(
      matchRoot: true,
      of: find.byKey(AppKeys.omniboxField),
      matching: find.byType(EditableText),
    ),
  );
  return editable.controller.text;
}

Future<void> _createProfileViaPopover(WidgetTester tester, String name) async {
  await tester.tap(find.byKey(AppKeys.profileAvatarButton));
  await tester.pumpAndSettle();
  expect(find.byKey(AppKeys.profilePopover), findsOneWidget);

  await tester.tap(find.byKey(AppKeys.addProfileButton));
  await tester.pumpAndSettle();

  await tester.enterText(find.byType(TextField).last, name);
  await tester.pumpAndSettle();

  for (final label in const <String>['Create', 'Add', 'Save']) {
    final btn = find.text(label);
    if (btn.evaluate().isNotEmpty) {
      await tester.tap(btn.last);
      await tester.pumpAndSettle();
      break;
    }
  }
}

void _assertNoBlankProfilesInStorage(Map<String, String> rawStorage) {
  void visit(Object? node) {
    if (node is Map) {
      if (node.containsKey('id') &&
          node.containsKey('name') &&
          (node.containsKey('isDefault') ||
              node.containsKey('avatarColorValue'))) {
        final name = node['name'];
        expect(name, isA<String>());
        if (name is String) {
          expect(name.trim(), isNotEmpty);
        }
      }
      for (final value in node.values) {
        visit(value);
      }
    } else if (node is List) {
      for (final item in node) {
        visit(item);
      }
    }
  }

  for (final raw in rawStorage.values) {
    try {
      visit(jsonDecode(raw));
    } catch (_) {
      // Ignore non-JSON values.
    }
  }
}

Future<String> _installCrxViaCws(
  WidgetTester tester,
  E2ETestRig rig,
  String fixtureName,
) async {
  final bytes = rig.loadFixtureBytes(fixtureName);
  final extId = Crx3Inspector.inspect(bytes).extensionId;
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

  final cwsPageUrl = 'https://chromewebstore.google.com/detail/e2e/$extId';
  try {
    await rig.enterOmniboxText(tester, cwsPageUrl);
    final controller = rig.activeWebView!;
    final syncCountBefore = rig.channelMocks.extensionCalls
        .where((c) => c.method == 'syncProfileExtensions')
        .length;

    controller.emitCwsInstallRequested(
      extensionId: extId,
      crxUrl: 'http://127.0.0.1:${server!.port}/$fixtureName',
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
          requestServed.isCompleted &&
          extDir.existsSync() &&
          rig.channelMocks.extensionCalls
                  .where((c) => c.method == 'syncProfileExtensions')
                  .length >
              syncCountBefore,
      description: 'CRX served, unpacked, and synced',
    );
    await tester.pumpAndSettle();
  } finally {
    await tester.runAsync(() => server!.close(force: true));
  }
  return extId;
}

void main() {
  group('A8: Main Browser Chrome, Tab Strip, Toolbar, Omnibox & Responsive Layout (Tier 2)', () {
    testWidgets(
      'T2-A8-01 (F4.1): Closing the sole remaining tab opens a fresh rb://newtab cleanly',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        final initialIds = _discoverTabIds(tester);
        expect(initialIds.length, equals(1));
        final tab1Id = initialIds.single;

        await rig.enterOmniboxText(tester, 'https://sole.example.com');
        await tester.tap(find.byKey(AppKeys.tabCloseButton(tab1Id)));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.byKey(AppKeys.tabItem(tab1Id)), findsNothing);
        final remainingIds = _discoverTabIds(tester);
        expect(remainingIds, isNotEmpty);
        expect(remainingIds, isNot(contains(tab1Id)));
        expect(find.byKey(AppKeys.newTabPage), findsOneWidget);
      },
    );

    testWidgets(
      'T2-A8-02 (F4.4): Extreme boundary viewports render without RenderFlex overflow',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        await rig.runWithOverflowCheck(tester, () async {
          for (final size in ViewportPresets.boundarySizes) {
            await rig.setViewportSize(tester, size);
            expect(find.byKey(AppKeys.browserShell), findsOneWidget);
            expect(find.byKey(AppKeys.browserToolbar), findsOneWidget);
            expect(find.byKey(AppKeys.browserMenuButton), findsOneWidget);
          }
        });
      },
    );

    testWidgets(
      'T2-A8-03 (F4.1, F4.2): Long tab titles and 500-char URLs ellipsize without pushing toolbar actions off-screen',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(
          tester,
          viewportSize: ViewportPresets.compactPhone,
        );

        final longUrl = 'https://example.com/${'seg/' * 120}';
        final longTitle = 'LongTitle ' * 25;

        await rig.runWithOverflowCheck(tester, () async {
          await rig.enterOmniboxText(tester, longUrl);
          rig.activeWebView!.emitPageFinished(longUrl, title: longTitle);
          await tester.pumpAndSettle();
        });

        expect(find.byKey(AppKeys.omniboxField), findsOneWidget);
        expect(find.byKey(AppKeys.profileAvatarButton), findsOneWidget);
        expect(find.byKey(AppKeys.browserMenuButton), findsOneWidget);
        expect(
          tester.getTopRight(find.byKey(AppKeys.browserMenuButton)).dx,
          lessThanOrEqualTo(ViewportPresets.compactPhone.width),
        );
      },
    );

    testWidgets(
      'T2-A8-04 (F4.1): Closing an incognito tab leaves zero history entries and Ctrl+Shift+T does not reopen it',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        await tester.tap(find.byKey(AppKeys.incognitoButton));
        await tester.pumpAndSettle();

        const secretUrl = 'https://incognito-history.example.com/secret';
        await rig.enterOmniboxText(tester, secretUrl);
        rig.activeWebView!.emitPageFinished(
          secretUrl,
          title: 'Incognito Secret',
        );
        await tester.pumpAndSettle();

        await _sendShortcut(tester, LogicalKeyboardKey.keyW, ctrl: true);
        await _sendShortcut(
          tester,
          LogicalKeyboardKey.keyT,
          ctrl: true,
          shift: true,
        );

        expect(
          _omniboxText(tester),
          isNot(contains('incognito-history.example.com')),
        );

        await rig.enterOmniboxText(tester, RbRoutes.history);
        expect(find.byKey(AppKeys.historyPage), findsOneWidget);
        expect(
          find.textContaining('incognito-history.example.com'),
          findsNothing,
        );
        expect(find.textContaining('Incognito Secret'), findsNothing);
      },
    );

    testWidgets(
      'T2-A8-05 (F4.1, F4.4): Opening 25 tabs scrolls or shrinks tab strip cleanly at desktop and splitScreen without overflow',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        await rig.runWithOverflowCheck(tester, () async {
          for (var i = 0; i < 24; i++) {
            await tester.tap(find.byKey(AppKeys.newTabButton));
            await tester.pump();
          }
          await tester.pumpAndSettle();

          expect(find.byKey(AppKeys.tabStrip), findsOneWidget);
          expect(find.byKey(AppKeys.newTabButton), findsOneWidget);

          await rig.setViewportSize(tester, ViewportPresets.splitScreen);
          expect(find.byKey(AppKeys.tabStrip), findsOneWidget);
          expect(find.byKey(AppKeys.newTabButton), findsOneWidget);
        });
      },
    );
  });

  group('A9: 3-Dots Menu, Save & Share Submenu, QR Modal & Keyboard Shortcuts (Tier 2)', () {
    testWidgets(
      'T2-A9-01 (F4.8): Pressing Ctrl+Shift+T with empty closed-tab stack is a safe no-op',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        expect(find.byKey(AppKeys.tabStrip), findsOneWidget);
        expect(find.byKey(AppKeys.browserToolbar), findsOneWidget);
        expect(find.byKey(AppKeys.omniboxField), findsOneWidget);

        final initialIds = _discoverTabIds(tester);
        expect(initialIds, isNotEmpty);
        final initialCreations = rig.webViewFactory.creations.length;

        await _sendShortcut(
          tester,
          LogicalKeyboardKey.keyT,
          ctrl: true,
          shift: true,
        );
        await _sendShortcut(
          tester,
          LogicalKeyboardKey.keyT,
          ctrl: true,
          shift: true,
        );

        expect(tester.takeException(), isNull);
        expect(_discoverTabIds(tester), equals(initialIds));
        expect(rig.webViewFactory.creations.length, equals(initialCreations));
      },
    );

    testWidgets(
      'T2-A9-02 (F4.8): Pressing Ctrl+Shift+T after closing incognito tab never restores incognito tab',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        await rig.enterOmniboxText(tester, 'https://stay.example.com');

        await tester.tap(find.byKey(AppKeys.incognitoButton));
        await tester.pumpAndSettle();
        await rig.enterOmniboxText(tester, 'https://ephemeral.example.com');

        await _sendShortcut(tester, LogicalKeyboardKey.keyW, ctrl: true);
        await _sendShortcut(
          tester,
          LogicalKeyboardKey.keyT,
          ctrl: true,
          shift: true,
        );

        expect(_omniboxText(tester), isNot(contains('ephemeral.example.com')));
        expect(find.textContaining('ephemeral.example.com'), findsNothing);
      },
    );

    testWidgets(
      'T2-A9-03 (F4.5): Create QR Code handles internal rb://newtab and 350+ char query URLs cleanly',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        // 1. Internal rb://newtab
        await tester.tap(find.byKey(AppKeys.browserMenuButton));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(AppKeys.saveAndShareMenuItem));
        await tester.pumpAndSettle();
        final qrItem = find.byKey(AppKeys.createQrCodeMenuItem);
        if (qrItem.evaluate().isNotEmpty) {
          await tester.tap(qrItem, warnIfMissed: false);
          await tester.pumpAndSettle();
          if (find.byKey(AppKeys.qrCodeModal).evaluate().isNotEmpty) {
            await tester.tapAt(const Offset(10, 10));
            await tester.pumpAndSettle();
          }
        }
        expect(tester.takeException(), isNull);

        // 2. Long query URL (>350 chars)
        final longQrUrl = 'https://example.com/qr?payload=${'a' * 320}';
        await rig.enterOmniboxText(tester, longQrUrl);

        await rig.runWithOverflowCheck(tester, () async {
          await tester.tap(find.byKey(AppKeys.browserMenuButton));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(AppKeys.saveAndShareMenuItem));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(AppKeys.createQrCodeMenuItem));
          await tester.pumpAndSettle();

          expect(find.byKey(AppKeys.qrCodeModal), findsOneWidget);
          await tester.tap(find.byKey(AppKeys.qrCodeCopyButton));
          await tester.pumpAndSettle();
        });

        expect(rig.platformPort.clipboardWrites, contains(longQrUrl));
      },
    );

    testWidgets(
      'T2-A9-04 (F4.5): Save and share submenu opens via tap on compactPhone touch viewport with zero overflow',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(
          tester,
          viewportSize: ViewportPresets.compactPhone,
        );

        await rig.enterOmniboxText(tester, 'https://example.com/touch');

        await rig.runWithOverflowCheck(tester, () async {
          await tester.tap(find.byKey(AppKeys.browserMenuButton));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(AppKeys.saveAndShareMenuItem));
          await tester.pumpAndSettle();

          expect(find.byKey(AppKeys.saveAndShareSubmenu), findsOneWidget);
          expect(find.byKey(AppKeys.savePageAsMenuItem), findsOneWidget);
          expect(find.byKey(AppKeys.installPageAsAppMenuItem), findsOneWidget);
          expect(find.byKey(AppKeys.createShortcutMenuItem), findsOneWidget);
          expect(find.byKey(AppKeys.copyLinkMenuItem), findsOneWidget);
          expect(find.byKey(AppKeys.sendToDevicesMenuItem), findsOneWidget);
          expect(find.byKey(AppKeys.createQrCodeMenuItem), findsOneWidget);
        });
      },
    );

    testWidgets(
      'T2-A9-05 (F4.8): Repeated Ctrl+L keeps omnibox focus and Ctrl+W on pinned tab behaves cleanly',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        final tab1Id = _discoverTabIds(tester).first;
        await rig.enterOmniboxText(tester, 'https://pinned.example.com');
        await tester.tap(find.byKey(AppKeys.tabPinButton(tab1Id)));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(AppKeys.newTabButton));
        await tester.pumpAndSettle();
        await rig.enterOmniboxText(tester, 'https://tab2.example.com');

        await _sendShortcut(tester, LogicalKeyboardKey.keyL, ctrl: true);
        final omniboxEditable = find.descendant(
          matchRoot: true,
          of: find.byKey(AppKeys.omniboxField),
          matching: find.byType(EditableText),
        );
        expect(
          tester.widget<EditableText>(omniboxEditable).focusNode.hasFocus,
          isTrue,
        );

        await _sendShortcut(tester, LogicalKeyboardKey.keyL, ctrl: true);
        expect(
          tester.widget<EditableText>(omniboxEditable).focusNode.hasFocus,
          isTrue,
        );
        tester.testTextInput.enterText('https://refocused.example.com');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        expect(
          rig.activeWebView?.loadedUrls.last,
          equals('https://refocused.example.com'),
        );

        await tester.tap(find.byKey(AppKeys.tabItem(tab1Id)));
        await tester.pumpAndSettle();
        await _sendShortcut(tester, LogicalKeyboardKey.keyW, ctrl: true);

        expect(tester.takeException(), isNull);
        expect(_discoverTabIds(tester), isNotEmpty);
      },
    );
  });

  group('A10: Multi-Profile Isolation, Popover, Default Search & Material You Theme (Tier 2)', () {
    testWidgets(
      'T2-A10-01 (F4.6): Creating a profile with blank or duplicate name is validated cleanly',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        // Blank / whitespace profile name must be rejected without creating a profile.
        await _createProfileViaPopover(tester, '   ');
        expect(tester.takeException(), isNull);

        for (var i = 0; i < 3; i++) {
          final cancelBtn = find.text('Cancel');
          if (cancelBtn.evaluate().isEmpty) break;
          await tester.tap(cancelBtn.last);
          await tester.pumpAndSettle();
        }
        if (find.byKey(AppKeys.profilePopover).evaluate().isEmpty) {
          await tester.tap(find.byKey(AppKeys.profileAvatarButton));
          await tester.pumpAndSettle();
        }
        expect(find.byKey(AppKeys.profilePopover), findsOneWidget);

        final blankCheckItems = find.descendant(
          matchRoot: true,
          of: find.byKey(AppKeys.profilePopover),
          matching: find.byWidgetPredicate(
            (w) =>
                w.key is ValueKey<String> &&
                (w.key! as ValueKey<String>).value.startsWith(
                  'rb_profile_switch_',
                ),
          ),
        );
        expect(blankCheckItems.evaluate().length, equals(1));
        final popoverTiles = find.descendant(
          matchRoot: true,
          of: find.byKey(AppKeys.profilePopover),
          matching: find.byType(ListTile),
        );
        for (var i = 0; i < popoverTiles.evaluate().length; i++) {
          final texts = tester.widgetList<Text>(
            find.descendant(
              matchRoot: true,
              of: popoverTiles.at(i),
              matching: find.byType(Text),
            ),
          );
          for (final t in texts) {
            if (t.data != null) {
              expect(t.data!.trim(), isNotEmpty);
            }
          }
        }
        _assertNoBlankProfilesInStorage(rig.persistenceStore.rawStorage);

        // Unmount cleanly before restarting with a fresh Navigator.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        // Valid profile 'Work'
        await _createProfileViaPopover(tester, 'Work');
        expect(find.textContaining('Work'), findsWidgets);

        const workBookmarkUrl = 'https://work-keep.example.com/';
        await rig.enterOmniboxText(tester, workBookmarkUrl);
        rig.activeWebView!.emitPageFinished(
          workBookmarkUrl,
          title: 'Work Keep',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(AppKeys.bookmarkStarButton));
        await tester.pumpAndSettle();

        // Attempt duplicate 'Work' profile name
        await _createProfileViaPopover(tester, 'Work');
        expect(tester.takeException(), isNull);

        for (var i = 0; i < 3; i++) {
          final cancelBtn = find.text('Cancel');
          if (cancelBtn.evaluate().isEmpty) break;
          await tester.tap(cancelBtn.last);
          await tester.pumpAndSettle();
        }
        if (find.byKey(AppKeys.profilePopover).evaluate().isEmpty) {
          await tester.tap(find.byKey(AppKeys.profileAvatarButton));
          await tester.pumpAndSettle();
        }
        expect(find.byKey(AppKeys.profilePopover), findsOneWidget);

        final dupCheckItems = find.descendant(
          matchRoot: true,
          of: find.byKey(AppKeys.profilePopover),
          matching: find.byWidgetPredicate(
            (w) =>
                w.key is ValueKey<String> &&
                (w.key! as ValueKey<String>).value.startsWith(
                  'rb_profile_switch_',
                ),
          ),
        );
        var workProfileCount = 0;
        for (var i = 0; i < dupCheckItems.evaluate().length; i++) {
          if (find
              .descendant(
                of: dupCheckItems.at(i),
                matching: find.textContaining('Work'),
              )
              .evaluate()
              .isNotEmpty) {
            workProfileCount++;
          }
        }
        expect(workProfileCount, equals(1));
        expect(dupCheckItems.evaluate().length, equals(2));

        // Dismiss popover so no ModalBarrier blocks omniboxField.
        if (find.byKey(AppKeys.profilePopover).evaluate().isNotEmpty) {
          await tester.tapAt(const Offset(5, 5));
          await tester.pumpAndSettle();
        }
        if (find.byKey(AppKeys.profilePopover).evaluate().isNotEmpty) {
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
        }

        await rig.enterOmniboxText(tester, RbRoutes.bookmarks);
        expect(find.byKey(AppKeys.bookmarksPage), findsOneWidget);
        expect(find.textContaining('Work Keep'), findsWidgets);
      },
    );

    testWidgets(
      'T2-A10-02 (F4.6): Deleting active profile switches cleanly and deleting last remaining profile is blocked',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        await _createProfileViaPopover(tester, 'TempProfile');
        expect(find.textContaining('TempProfile'), findsWidgets);

        await tester.tap(find.byKey(AppKeys.profileAvatarButton));
        await tester.pumpAndSettle();
        expect(find.byKey(AppKeys.profilePopover), findsOneWidget);

        Finder deleteFinder = find.descendant(
          matchRoot: true,
          of: find.byKey(AppKeys.profilePopover),
          matching: find.byIcon(Icons.delete_outline),
        );
        if (deleteFinder.evaluate().isEmpty) {
          deleteFinder = find.descendant(
            matchRoot: true,
            of: find.byKey(AppKeys.profilePopover),
            matching: find.byIcon(Icons.delete),
          );
        }
        if (deleteFinder.evaluate().isEmpty) {
          deleteFinder = find.descendant(
            matchRoot: true,
            of: find.byKey(AppKeys.profilePopover),
            matching: find.textContaining('Delete'),
          );
        }
        expect(deleteFinder, findsWidgets);
        await tester.tap(deleteFinder.last);
        await tester.pumpAndSettle();

        final confirmDelete = find.text('Delete');
        if (confirmDelete.evaluate().isNotEmpty) {
          await tester.tap(confirmDelete.last);
          await tester.pumpAndSettle();
        }

        expect(tester.takeException(), isNull);
        expect(find.byKey(AppKeys.browserShell), findsOneWidget);

        // Verify only 1 profile remains and cannot be deleted.
        await tester.tap(find.byKey(AppKeys.profileAvatarButton));
        await tester.pumpAndSettle();
        expect(find.textContaining('TempProfile'), findsNothing);

        final remainingDelete = find.descendant(
          matchRoot: true,
          of: find.byKey(AppKeys.profilePopover),
          matching: find.byIcon(Icons.delete_outline),
        );
        if (remainingDelete.evaluate().isNotEmpty) {
          await tester.tap(remainingDelete.first, warnIfMissed: false);
          await tester.pumpAndSettle();
        }
        expect(find.byKey(AppKeys.browserShell), findsOneWidget);
        expect(find.byKey(AppKeys.profileAvatarButton), findsOneWidget);
      },
    );

    testWidgets(
      'T2-A10-03 (F4.6): Extensions and DNR rules from Profile A never sync when Profile B is active',
      (tester) async {
        final rig = await E2ETestRig.create(useFakeExtensionService: false);
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        await _installCrxViaCws(tester, rig, 'valid_dnr_blocker.crx');
        expect(
          jsonEncode(rig.channelMocks.lastSyncedPayloadsByProfile['default']),
          contains('ads.example.com'),
        );

        await _createProfileViaPopover(tester, 'Personal');

        final personalSyncCalls = rig.channelMocks.extensionCalls
            .where((c) => c.method == 'syncProfileExtensions')
            .toList();
        expect(personalSyncCalls, isNotEmpty);
        expect(
          jsonEncode(personalSyncCalls.last.arguments),
          isNot(contains('ads.example.com')),
        );

        // Switch back to Default profile and verify DNR rules re-sync.
        await tester.tap(find.byKey(AppKeys.profileAvatarButton));
        await tester.pumpAndSettle();
        final defaultItem = find.byKey(AppKeys.profileSwitchItem('default'));
        if (defaultItem.evaluate().isNotEmpty) {
          await tester.tap(defaultItem);
        } else {
          await tester.tap(
            find
                .descendant(
                  of: find.byKey(AppKeys.profilePopover),
                  matching: find.textContaining('Default'),
                )
                .first,
          );
        }
        await tester.pumpAndSettle();

        final backSyncCalls = rig.channelMocks.extensionCalls
            .where((c) => c.method == 'syncProfileExtensions')
            .toList();
        expect(
          jsonEncode(backSyncCalls.last.arguments),
          contains('ads.example.com'),
        );
      },
    );

    testWidgets(
      'T2-A10-04 (F4.7): Submitting empty or whitespace text in omnibox does not trigger navigation',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        await rig.enterOmniboxText(tester, 'https://unchanged.example.com');
        final controller = rig.activeWebView!;
        final beforeCount = controller.loadedUrls.length;

        await rig.enterOmniboxText(tester, '');
        expect(controller.loadedUrls.length, equals(beforeCount));

        await rig.enterOmniboxText(tester, '   \t ');
        expect(controller.loadedUrls.length, equals(beforeCount));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'T2-A10-05 (F4.6): Corrupted persisted profile JSON in PersistenceStore recovers cleanly to default profile',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        const seedUrl = 'https://seed.example.com';
        await rig.enterOmniboxText(tester, seedUrl);
        rig.activeWebView!.emitPageFinished(seedUrl, title: 'Seed Site');
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(AppKeys.bookmarkStarButton));
        await tester.pumpAndSettle();

        final keys = rig.persistenceStore.rawStorage.keys.toList();
        expect(keys, isNotEmpty);

        // 1. Invalid JSON syntax (FormatException path)
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        for (final key in keys) {
          rig.persistenceStore.setRawJsonString(key, '{corrupted-json');
        }
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);
        expect(tester.takeException(), isNull);
        expect(find.byKey(AppKeys.browserShell), findsOneWidget);
        expect(find.byKey(AppKeys.profileAvatarButton), findsOneWidget);

        // 2. Wrong-type JSON schema
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        for (final key in keys) {
          rig.persistenceStore.setRawJsonString(
            key,
            '{"profiles": 999, "activeProfileId": 123}',
          );
        }
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);
        expect(tester.takeException(), isNull);
        expect(find.byKey(AppKeys.browserShell), findsOneWidget);
        expect(find.byKey(AppKeys.profileAvatarButton), findsOneWidget);
      },
    );
  });

  group('A11: Standalone PWA Window (RoguePwaApp), PWA Menu & Extensions Button (Tier 2)', () {
    testWidgets(
      'T2-A11-01 (F5.1): Narrow PWA window (320x600 and 400x280) renders title bar and buttons with zero overflow',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpPwaApp(
          tester,
          title: 'Very Long Standalone PWA Window Title',
          viewportSize: ViewportPresets.tinyBoundary,
        );

        await rig.runWithOverflowCheck(tester, () async {
          expect(find.byKey(AppKeys.pwaShell), findsOneWidget);
          expect(find.byKey(AppKeys.pwaTitleBar), findsOneWidget);
          expect(find.byKey(AppKeys.pwaExtensionsButton), findsOneWidget);
          expect(find.byKey(AppKeys.pwaMenuButton), findsOneWidget);

          await rig.setViewportSize(
            tester,
            ViewportPresets.tinyLandscapeBoundary,
          );
          expect(find.byKey(AppKeys.pwaShell), findsOneWidget);
          expect(find.byKey(AppKeys.pwaTitleBar), findsOneWidget);
          expect(find.byKey(AppKeys.pwaExtensionsButton), findsOneWidget);
          expect(find.byKey(AppKeys.pwaMenuButton), findsOneWidget);
        });
      },
    );

    testWidgets(
      'T2-A11-02 (F5.1): PWA Extensions popup with 0 full-access extensions renders empty state while keeping Manage extensions',
      (tester) async {
        final rig = await E2ETestRig.create();
        rig.extensionService!.seedExtensions(<ExtensionRecord>[
          ExtensionRecord(
            id: 'cccccccccccccccccccccccccccccccc',
            name: 'Scoped Only Extension',
            version: '1.0.0',
            installPath: '${rig.directories.extensionsDir}/ccc',
            hostPermissions: const <String>['https://scoped.example.org/*'],
            enabledByProfile: const <String, bool>{'default': true},
            fullAccessByProfile: const <String, bool>{'default': false},
            installedAt: DateTime.now().toUtc(),
          ),
        ]);

        await rig.pumpPwaApp(tester, viewportSize: ViewportPresets.pwaDefault);
        await tester.tap(find.byKey(AppKeys.pwaExtensionsButton));
        await tester.pumpAndSettle();

        expect(find.byKey(AppKeys.pwaExtensionsPopup), findsOneWidget);
        expect(find.textContaining('Scoped Only Extension'), findsNothing);
        expect(find.byKey(AppKeys.pwaManageExtensionsButton), findsOneWidget);
        expect(tester.takeException(), isNull);
        rig.expectNoOverflow(tester);
      },
    );

    testWidgets(
      'T2-A11-03 (F5.1): Selecting PWA Find and Edit -> Find invokes findAllAsync and Cut/Paste invoke execEditCommand',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpPwaApp(tester, viewportSize: ViewportPresets.pwaDefault);

        await tester.tap(find.byKey(AppKeys.pwaMenuButton));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(AppKeys.pwaMenuFindAndEdit));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(AppKeys.pwaMenuFind));
        await tester.pumpAndSettle();

        final findField = find.byKey(AppKeys.findBarField).evaluate().isNotEmpty
            ? find.byKey(AppKeys.findBarField)
            : find.byType(TextField).last;
        await tester.enterText(findField, 'rogue');
        await tester.pumpAndSettle();
        expect(rig.activeWebView!.findQueries, contains('rogue'));

        for (final key in const <Key>[
          AppKeys.pwaMenuCut,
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
          rig.activeWebView!.editCommands,
          containsAllInOrder(const <WebViewEditCommand>[
            WebViewEditCommand.cut,
            WebViewEditCommand.paste,
          ]),
        );
      },
    );

    testWidgets(
      'T2-A11-04 (F5.1): PWA App info displays metadata safely for both HTTPS and HTTP/custom-port URLs',
      (tester) async {
        final rig = await E2ETestRig.create();

        // 1. HTTPS PWA
        await rig.pumpPwaApp(
          tester,
          appId: 'pwa_https',
          initialUrl: 'https://secure.example.com/app',
          title: 'Secure PWA',
          viewportSize: ViewportPresets.pwaDefault,
        );
        await tester.tap(find.byKey(AppKeys.pwaMenuButton));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(AppKeys.pwaMenuAppInfo));
        await tester.pumpAndSettle();

        expect(find.textContaining('secure.example.com'), findsWidgets);
        expect(tester.takeException(), isNull);
        rig.expectNoOverflow(tester);

        // Unmount cleanly so App info dialog ModalBarrier does not persist across Navigator reuse.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();

        // 2. Non-HTTPS custom-port PWA
        await rig.pumpPwaApp(
          tester,
          appId: 'pwa_http',
          initialUrl: 'http://insecure.example.test:8080/dev',
          title: 'Dev HTTP PWA',
          viewportSize: ViewportPresets.pwaDefault,
        );
        await tester.tap(find.byKey(AppKeys.pwaMenuButton));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(AppKeys.pwaMenuAppInfo));
        await tester.pumpAndSettle();

        expect(find.textContaining('insecure.example.test'), findsWidgets);
        expect(tester.takeException(), isNull);
        rig.expectNoOverflow(tester);
      },
    );

    testWidgets(
      'T2-A11-05 (F5.1): Cancelling Uninstall dialog in RoguePwaApp leaves PWA installed in rb://apps',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        const appUrl = 'https://keep-pwa.example.com/app';
        await rig.enterOmniboxText(tester, appUrl);
        rig.activeWebView!.emitPageFinished(appUrl, title: 'Keep PWA');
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
            'keep_pwa_example_com';

        await rig.pumpPwaApp(
          tester,
          appId: appId,
          initialUrl: appUrl,
          title: 'Keep PWA',
          viewportSize: ViewportPresets.pwaDefault,
        );

        await tester.tap(find.byKey(AppKeys.pwaMenuButton));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(AppKeys.pwaMenuUninstall));
        await tester.pumpAndSettle();

        final cancelBtn = find.text('Cancel');
        expect(cancelBtn, findsWidgets);
        await tester.tap(cancelBtn.last);
        await tester.pumpAndSettle();

        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);
        await rig.enterOmniboxText(tester, RbRoutes.apps);
        expect(find.byKey(AppKeys.appsPage), findsOneWidget);
        expect(find.textContaining('Keep PWA'), findsWidgets);
      },
    );
  });

  group('A12: Internal rb:// Pages & chrome:// Redirect (Tier 2)', () {
    testWidgets(
      'T2-A12-01 (F5.3): Unknown rb://does-not-exist route renders clean fallback page without WebView error or crash',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        await rig.enterOmniboxText(tester, 'rb://does-not-exist');

        expect(tester.takeException(), isNull);
        expect(find.byKey(AppKeys.browserShell), findsOneWidget);
        expect(
          rig.activeWebView?.loadedUrls ?? const <String>[],
          isNot(contains('rb://does-not-exist')),
        );
        rig.expectNoOverflow(tester);
      },
    );

    testWidgets(
      'T2-A12-02 (F5.4): Uppercase CHROME://EXTENSIONS/ and bare chrome:// normalize cleanly to rb://',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        await rig.enterOmniboxText(tester, 'CHROME://EXTENSIONS/');
        expect(find.byKey(AppKeys.extensionsPage), findsOneWidget);
        expect(_omniboxText(tester), equals('rb://extensions'));

        await rig.enterOmniboxText(tester, 'chrome://');
        expect(tester.takeException(), isNull);
        expect(find.byKey(AppKeys.browserShell), findsOneWidget);
        expect(_omniboxText(tester), startsWith('rb://'));
        expect(
          rig.activeWebView?.loadedUrls ?? const <String>[],
          isNot(contains('chrome://')),
        );
      },
    );

    testWidgets(
      'T2-A12-03 (F5.2): Bare rb://settings resolves cleanly to default settings section with all sub-page navigation',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        await rig.enterOmniboxText(tester, RbRoutes.settings);
        expect(find.byKey(AppKeys.settingsPage), findsOneWidget);

        await tester.tap(find.byKey(AppKeys.settingsNavAppearance));
        await tester.pumpAndSettle();
        expect(find.byKey(AppKeys.settingsThemeModeSelector), findsOneWidget);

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

        await tester.tap(find.byKey(AppKeys.settingsNavDownloads));
        await tester.pumpAndSettle();
        expect(
          find.byKey(AppKeys.settingsDownloadsLocationText),
          findsOneWidget,
        );
        rig.expectNoOverflow(tester);
      },
    );

    testWidgets(
      'T2-A12-04 (F5.3): Clearing history in rb://history and removing item in rb://downloads update UI and PersistenceStore immediately',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        const siteUrl = 'https://clear-me.example.com';
        await rig.enterOmniboxText(tester, siteUrl);
        rig.activeWebView!.emitPageFinished(
          siteUrl,
          title: 'Clear History Site',
        );
        rig.activeWebView!.emitDownloadRequested(
          url: 'https://downloads.example.org/clear-me.zip',
          suggestedFilename: 'clear-me.zip',
          mimeType: 'application/zip',
          contentLength: 1024,
        );
        await tester.pumpAndSettle();

        final started = rig.downloadPort.startedDownloads.single;
        rig.downloadPort.emitCompleted(
          downloadId: started.downloadId,
          targetUri: 'content://rogue/saf/clear-me.zip',
          fileName: 'clear-me.zip',
          totalBytes: 1024,
        );
        await tester.pumpAndSettle();

        expect(
          rig.persistenceStore.rawStorage.values.join(' '),
          contains('clear-me.example.com'),
        );
        expect(
          rig.persistenceStore.rawStorage.values.join(' '),
          contains('clear-me.zip'),
        );

        // Close the "Show downloads when they're done" bubble, which overlays
        // the top-right of the content area.
        await tester.tap(find.byTooltip('Dismiss'));
        await tester.pumpAndSettle();

        // Clear history
        await rig.enterOmniboxText(tester, RbRoutes.history);
        expect(find.byKey(AppKeys.historyPage), findsOneWidget);
        expect(find.textContaining('clear-me.example.com'), findsWidgets);

        // Exact label: the visited page's title ("Clear History Site") also
        // contains "Clear" and must not be mistaken for the button.
        Finder clearHistoryBtn = find.descendant(
          matchRoot: true,
          of: find.byKey(AppKeys.historyPage),
          matching: find.text('Clear history'),
        );
        if (clearHistoryBtn.evaluate().isEmpty) {
          clearHistoryBtn = find.descendant(
            matchRoot: true,
            of: find.byKey(AppKeys.historyPage),
            matching: find.byIcon(Icons.delete_outline),
          );
        }
        if (clearHistoryBtn.evaluate().isEmpty) {
          clearHistoryBtn = find.descendant(
            matchRoot: true,
            of: find.byKey(AppKeys.historyPage),
            matching: find.byIcon(Icons.delete),
          );
        }
        expect(clearHistoryBtn, findsWidgets);
        await tester.tap(clearHistoryBtn.first);
        await tester.pumpAndSettle();
        for (final label in const <String>['Clear', 'Delete', 'Confirm']) {
          final dlgBtn = find.text(label);
          if (dlgBtn.evaluate().length > 1) {
            await tester.tap(dlgBtn.last);
            await tester.pumpAndSettle();
            break;
          }
        }
        expect(find.textContaining('clear-me.example.com'), findsNothing);
        expect(
          rig.persistenceStore.rawStorage.values.join(' '),
          isNot(contains('clear-me.example.com')),
        );

        // Remove/clear download item
        await rig.enterOmniboxText(tester, RbRoutes.downloads);
        expect(find.byKey(AppKeys.downloadsPage), findsOneWidget);
        expect(find.textContaining('clear-me.zip'), findsWidgets);

        Finder removeDownloadBtn = find.descendant(
          matchRoot: true,
          of: find.byKey(AppKeys.downloadsPage),
          matching: find.byIcon(Icons.delete_outline),
        );
        if (removeDownloadBtn.evaluate().isEmpty) {
          removeDownloadBtn = find.descendant(
            matchRoot: true,
            of: find.byKey(AppKeys.downloadsPage),
            matching: find.byIcon(Icons.delete),
          );
        }
        if (removeDownloadBtn.evaluate().isEmpty) {
          removeDownloadBtn = find.descendant(
            matchRoot: true,
            of: find.byKey(AppKeys.downloadsPage),
            matching: find.textContaining('Remove'),
          );
        }
        if (removeDownloadBtn.evaluate().isEmpty) {
          removeDownloadBtn = find.descendant(
            matchRoot: true,
            of: find.byKey(AppKeys.downloadsPage),
            matching: find.textContaining('Clear'),
          );
        }
        expect(removeDownloadBtn, findsWidgets);
        await tester.tap(removeDownloadBtn.first);
        await tester.pumpAndSettle();
        for (final label in const <String>['Remove', 'Clear', 'Delete']) {
          final dlgBtn = find.text(label);
          if (dlgBtn.evaluate().length > 1) {
            await tester.tap(dlgBtn.last);
            await tester.pumpAndSettle();
            break;
          }
        }
        expect(find.textContaining('clear-me.zip'), findsNothing);
        expect(
          rig.persistenceStore.rawStorage.values.join(' '),
          isNot(contains('clear-me.zip')),
        );
      },
    );

    testWidgets(
      'T2-A12-05 (F5.3): Toggling or uninstalling an extension in rb://extensions updates toolbar pinned buttons immediately',
      (tester) async {
        final rig = await E2ETestRig.create();
        final bytes = rig.loadFixtureBytes('valid_content_popup.crx');
        final extId = Crx3Inspector.inspect(bytes).extensionId;

        await rig.extensionService!.installFromCrxBytes(
          bytes,
          extensionIdHint: extId,
          profileId: 'default',
        );
        await rig.extensionService!.setPinned(
          extensionId: extId,
          profileId: 'default',
          pinned: true,
        );

        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);
        expect(
          find.byKey(AppKeys.pinnedExtensionButton(extId)),
          findsOneWidget,
        );

        await rig.enterOmniboxText(tester, RbRoutes.extensions);
        expect(find.byKey(AppKeys.extensionsPage), findsOneWidget);

        Finder findHeaderEnableSwitch() {
          final extTitle = find.descendant(
            matchRoot: true,
            of: find.byKey(AppKeys.extensionsPage),
            matching: find.textContaining('Rogue E2E Content & Popup'),
          );
          expect(extTitle, findsOneWidget);
          final ancestorRows = find.ancestor(
            of: extTitle.first,
            matching: find.byType(Row),
          );
          for (var i = 0; i < ancestorRows.evaluate().length; i++) {
            final switchesInRow = find.descendant(
              matchRoot: true,
              of: ancestorRows.at(i),
              matching: find.byType(Switch),
            );
            for (var j = 0; j < switchesInRow.evaluate().length; j++) {
              final candidate = switchesInRow.at(j);
              final inSwitchListTile = find
                  .ancestor(
                    of: candidate,
                    matching: find.byType(SwitchListTile),
                  )
                  .evaluate()
                  .isNotEmpty;
              if (!inSwitchListTile) {
                return candidate;
              }
            }
          }
          fail('Could not locate card header enable Switch');
        }

        final enableSwitchOff = findHeaderEnableSwitch();
        expect(tester.widget<Switch>(enableSwitchOff).value, isTrue);

        // Toggle OFF -> pinned toolbar button disappears immediately
        await tester.tap(enableSwitchOff);
        await tester.pumpAndSettle();
        expect(find.byKey(AppKeys.pinnedExtensionButton(extId)), findsNothing);

        // Toggle ON -> pinned toolbar button returns immediately
        final enableSwitchOn = findHeaderEnableSwitch();
        expect(tester.widget<Switch>(enableSwitchOn).value, isFalse);
        await tester.tap(enableSwitchOn);
        await tester.pumpAndSettle();
        expect(
          find.byKey(AppKeys.pinnedExtensionButton(extId)),
          findsOneWidget,
        );

        // Remove -> pinned button and extension card disappear immediately
        final removeBtn = find.descendant(
          matchRoot: true,
          of: find.byKey(AppKeys.extensionsPage),
          matching: find.text('Remove'),
        );
        expect(removeBtn, findsWidgets);
        await tester.tap(removeBtn.first);
        await tester.pumpAndSettle();
        final confirmRemove = find.text('Remove');
        if (confirmRemove.evaluate().isNotEmpty) {
          await tester.tap(confirmRemove.last);
          await tester.pumpAndSettle();
        }

        expect(find.byKey(AppKeys.pinnedExtensionButton(extId)), findsNothing);
        expect(find.textContaining('Rogue E2E Content & Popup'), findsNothing);
      },
    );
  });
}
