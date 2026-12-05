import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rogue_browser/src/contracts/app_keys.dart';
import 'package:rogue_browser/src/contracts/download_port.dart';

import '../fixtures/e2e/crx3_fixture_builder.dart';
import 'support/e2e_harness.dart';
import 'support/viewport_presets.dart';

Future<({HttpServer server, Completer<void> requestServed})> _serveCrxBytes(
  WidgetTester tester,
  Uint8List bytes,
) async {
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

Future<String> _installCrxBytesViaCws(
  WidgetTester tester,
  E2ETestRig rig,
  Uint8List crxBytes,
  String fileName,
) async {
  final inspection = Crx3Inspector.inspect(crxBytes);
  final extId = inspection.extensionId;
  final served = await _serveCrxBytes(tester, crxBytes);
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
      crxUrl: 'http://127.0.0.1:${served.server.port}/$fileName',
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

Future<String> _installCrxViaCws(
  WidgetTester tester,
  E2ETestRig rig,
  String fixtureName,
) {
  return _installCrxBytesViaCws(
    tester,
    rig,
    rig.loadFixtureBytes(fixtureName),
    fixtureName,
  );
}

Future<void> _triggerCwsInstallExpectFailure(
  WidgetTester tester,
  E2ETestRig rig, {
  required String fixtureName,
  required String extensionId,
}) async {
  final bytes = rig.loadFixtureBytes(fixtureName);
  final served = await _serveCrxBytes(tester, bytes);
  final cwsPageUrl =
      'https://chromewebstore.google.com/detail/e2e/$extensionId';

  try {
    await rig.enterOmniboxText(tester, cwsPageUrl);
    final controller = rig.activeWebView;
    expect(controller, isNotNull);

    controller!.emitCwsInstallRequested(
      extensionId: extensionId,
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

    await rig.pumpUntilReal(
      tester,
      () => served.requestServed.isCompleted,
      description: 'CRX request served',
    );
    // Give the rejected install a few real/fake turns to (not) write artifacts.
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(
      Directory('${rig.directories.extensionsDir}/$extensionId').existsSync(),
      isFalse,
      reason: '$fixtureName must not leave unpacked directory artifacts',
    );
    expect(
      Directory(rig.directories.extensionsDir).listSync(),
      isEmpty,
      reason:
          '$fixtureName must not leave CRX3-derived ID or partial staging artifacts in extensionsDir',
    );
    expect(
      rig.channelMocks.extensionCalls.where(
        (c) => c.method == 'registerExtensionAssets',
      ),
      isEmpty,
      reason: '$fixtureName must not register extension assets',
    );
  } finally {
    await tester.runAsync(() => served.server.close(force: true));
  }
}

Future<void> _openSaveAndShare(WidgetTester tester) async {
  await tester.tap(find.byKey(AppKeys.browserMenuButton));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(AppKeys.saveAndShareMenuItem));
  await tester.pumpAndSettle();
}

void main() {
  group('A4: SAF Downloads, Ask Before Downloading, Completion & Save Page As (Tier 2)', () {
    testWidgets(
      'T2-A4-01 (F2.10): Cancelling SAF directory picker preserves previous download location',
      (tester) async {
        final rig = await E2ETestRig.create();
        rig.downloadPort.nextTreeSelection = const SafTreeSelection(
          treeUri: 'content://com.android.externalstorage.documents/tree/primary%3ADownloads%2FInitial',
          displayName: 'Initial Folder',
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
            matching: find.textContaining('Initial Folder'),
          ),
          findsOneWidget,
        );

        // User cancels the next SAF folder picker.
        rig.downloadPort.nextTreeSelection = null;
        await tester.tap(find.byKey(AppKeys.settingsDownloadsChangeButton));
        await tester.pumpAndSettle();

        expect(rig.downloadPort.pickDownloadTreeUriCalls, equals(2));
        expect(
          find.descendant(
            matchRoot: true,
            of: find.byKey(AppKeys.settingsDownloadsLocationText),
            matching: find.textContaining('Initial Folder'),
          ),
          findsOneWidget,
        );
        expect(
          rig.persistenceStore.rawStorage.values.join(' '),
          contains('Initial Folder'),
        );
        rig.expectNoOverflow(tester);
      },
    );

    testWidgets(
      'T2-A4-02 (F2.11): With Ask=ON, cancelling ACTION_CREATE_DOCUMENT aborts download and confirming starts with picked URI',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        await rig.enterOmniboxText(tester, RbRoutes.settingsDownloads);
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

        await rig.enterOmniboxText(tester, 'https://example.com/files');
        final controller = rig.activeWebView!;

        // 1. User cancels ACTION_CREATE_DOCUMENT.
        rig.downloadPort.nextSaveFileUri = null;
        controller.emitDownloadRequested(
          url: 'https://example.com/cancel.pdf',
          suggestedFilename: 'cancel.pdf',
          mimeType: 'application/pdf',
          contentLength: 1024,
        );
        await tester.pumpAndSettle();

        expect(rig.downloadPort.pickSaveFileUriCalls, equals(1));
        expect(rig.downloadPort.startedDownloads, isEmpty);

        // 2. User confirms ACTION_CREATE_DOCUMENT with a target URI.
        rig.downloadPort.nextSaveFileUri = 'content://com.android.externalstorage.documents/document/picked.pdf';
        controller.emitDownloadRequested(
          url: 'https://example.com/picked.pdf',
          suggestedFilename: 'picked.pdf',
          mimeType: 'application/pdf',
          contentLength: 2048,
        );
        await tester.pumpAndSettle();

        expect(rig.downloadPort.pickSaveFileUriCalls, equals(2));
        expect(rig.downloadPort.startedDownloads.length, equals(1));
        expect(
          rig.downloadPort.startedDownloads.single.targetFileUri,
          equals(
            'content://com.android.externalstorage.documents/document/picked.pdf',
          ),
        );
      },
    );

    testWidgets(
      'T2-A4-03 (F2.12): Failed download event transitions item to failed state and supports retry/dismiss cleanly',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        await rig.enterOmniboxText(tester, 'https://example.com/files');
        rig.activeWebView!.emitDownloadRequested(
          url: 'https://example.com/broken.zip',
          suggestedFilename: 'broken.zip',
          mimeType: 'application/zip',
          contentLength: 4096,
        );
        await tester.pumpAndSettle();

        final started = rig.downloadPort.startedDownloads.single;
        rig.downloadPort.emitFailed(
          downloadId: started.downloadId,
          errorMessage: 'Network timeout',
        );
        await tester.pumpAndSettle();

        await rig.enterOmniboxText(tester, RbRoutes.downloads);
        expect(find.byKey(AppKeys.downloadsPage), findsOneWidget);
        expect(find.textContaining('broken.zip'), findsWidgets);

        final hasFailedText = find
            .descendant(
              of: find.byKey(AppKeys.downloadsPage),
              matching: find.byWidgetPredicate(
                (w) =>
                    w is Text &&
                    (w.data ?? '').toLowerCase().contains('failed'),
              ),
            )
            .evaluate()
            .isNotEmpty;
        final hasTimeoutText = find
            .descendant(
              of: find.byKey(AppKeys.downloadsPage),
              matching: find.byWidgetPredicate(
                (w) =>
                    w is Text &&
                    (w.data ?? '').toLowerCase().contains('timeout'),
              ),
            )
            .evaluate()
            .isNotEmpty;
        expect(hasFailedText || hasTimeoutText, isTrue);
        expect(
          rig.persistenceStore.rawStorage.values.join(' '),
          contains('failed'),
        );

        // Exercise Retry or Dismiss action if rendered.
        final downloadsBefore = rig.downloadPort.startedDownloads.length;
        Finder retryBtn = find.descendant(
          matchRoot: true,
          of: find.byKey(AppKeys.downloadsPage),
          matching: find.byIcon(Icons.refresh),
        );
        if (retryBtn.evaluate().isEmpty) {
          retryBtn = find.descendant(
            matchRoot: true,
            of: find.byKey(AppKeys.downloadsPage),
            matching: find.textContaining('Retry'),
          );
        }
        if (retryBtn.evaluate().isNotEmpty) {
          await tester.tap(retryBtn.first);
          await tester.pumpAndSettle();
          expect(
            rig.downloadPort.startedDownloads.length,
            greaterThanOrEqualTo(downloadsBefore + 1),
          );
        } else {
          Finder dismissBtn = find.descendant(
            matchRoot: true,
            of: find.byKey(AppKeys.downloadsPage),
            matching: find.byIcon(Icons.delete_outline),
          );
          if (dismissBtn.evaluate().isEmpty) {
            dismissBtn = find.descendant(
              matchRoot: true,
              of: find.byKey(AppKeys.downloadsPage),
              matching: find.byIcon(Icons.delete),
            );
          }
          if (dismissBtn.evaluate().isEmpty) {
            dismissBtn = find.descendant(
              matchRoot: true,
              of: find.byKey(AppKeys.downloadsPage),
              matching: find.textContaining('Remove'),
            );
          }
          if (dismissBtn.evaluate().isNotEmpty) {
            await tester.tap(dismissBtn.first);
            await tester.pumpAndSettle();
            expect(find.textContaining('broken.zip'), findsNothing);
          }
        }
        expect(tester.takeException(), isNull);
        rig.expectNoOverflow(tester);
      },
    );

    testWidgets(
      'T2-A4-04 (F2.12): With Show downloads when done toggled OFF, completion suppresses popup bubble while recording in rb://downloads',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        await rig.enterOmniboxText(tester, RbRoutes.settingsDownloads);
        await tester.tap(
          find.byKey(AppKeys.settingsShowDownloadsWhenDoneSwitch),
        );
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<Switch>(
                switchIn(
                  find.byKey(AppKeys.settingsShowDownloadsWhenDoneSwitch),
                ),
              )
              .value,
          isFalse,
        );

        await rig.enterOmniboxText(tester, 'https://example.com/files');
        rig.activeWebView!.emitDownloadRequested(
          url: 'https://example.com/silent.bin',
          suggestedFilename: 'silent.bin',
          mimeType: 'application/octet-stream',
          contentLength: 512,
        );
        await tester.pumpAndSettle();

        final started = rig.downloadPort.startedDownloads.single;
        rig.downloadPort.emitCompleted(
          downloadId: started.downloadId,
          targetUri: 'content://rogue/saf/silent.bin',
          fileName: 'silent.bin',
          totalBytes: 512,
        );
        await tester.pumpAndSettle();

        expect(find.byKey(AppKeys.downloadsBubble), findsNothing);

        await rig.enterOmniboxText(tester, RbRoutes.downloads);
        expect(find.byKey(AppKeys.downloadsPage), findsOneWidget);
        expect(find.textContaining('silent.bin'), findsWidgets);
      },
    );

    testWidgets(
      'T2-A4-05 (F2.13): saveWebArchive or captureHtml failure handles error cleanly without corrupt SAF write',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        await rig.enterOmniboxText(tester, 'https://example.com/fail-save');
        final controller = rig.activeWebView!;
        controller.onSaveWebArchive = (_) async => null;
        controller.captureHtmlResponse = null;

        await _openSaveAndShare(tester);
        await tester.tap(find.byKey(AppKeys.savePageAsMenuItem));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(AppKeys.savePageMhtOption));
        await tester.pumpAndSettle();

        await _openSaveAndShare(tester);
        await tester.tap(find.byKey(AppKeys.savePageAsMenuItem));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(AppKeys.savePageHtmlOption));
        await tester.pumpAndSettle();

        expect(controller.savedArchivePaths.length, equals(1));
        expect(controller.captureHtmlCount, equals(1));
        expect(rig.downloadPort.savedLocalFiles, isEmpty);
        expect(rig.downloadPort.savedBytesRecords, isEmpty);
        expect(tester.takeException(), isNull);

        await rig.enterOmniboxText(tester, RbRoutes.downloads);
        expect(find.byKey(AppKeys.downloadsPage), findsOneWidget);
        expect(
          rig.persistenceStore.rawStorage.values.join(' '),
          isNot(contains('content://rogue/saf/')),
        );
      },
    );
  });

  group(
    'A5: Native Share / Quick Share & Pin Shortcut / PWA Launcher (Tier 2)',
    () {
      testWidgets(
        'T2-A5-01 (F2.15): Submitting whitespace-only shortcut name never pins a blank shortcut label',
        (tester) async {
          final rig = await E2ETestRig.create();
          await rig.pumpBrowserApp(
            tester,
            viewportSize: ViewportPresets.desktop,
          );

          const appUrl = 'https://example.com/app';
          await rig.enterOmniboxText(tester, appUrl);
          rig.activeWebView!.emitPageFinished(appUrl, title: 'App Title');
          await tester.pumpAndSettle();

          await _openSaveAndShare(tester);
          await tester.tap(find.byKey(AppKeys.createShortcutMenuItem));
          await tester.pumpAndSettle();

          await tester.enterText(find.byKey(AppKeys.shortcutNameField), '   ');
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(AppKeys.shortcutConfirmButton));
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          expect(
            rig.platformPort.pinnedShortcuts.every(
              (s) => s.label.trim().isNotEmpty,
            ),
            isTrue,
          );
        },
      );

      testWidgets(
        'T2-A5-02 (F2.15): Launcher rejecting pinShortcut (returning false) completes gracefully without crash',
        (tester) async {
          final rig = await E2ETestRig.create();
          rig.platformPort.pinShortcutResult = false;
          await rig.pumpBrowserApp(
            tester,
            viewportSize: ViewportPresets.desktop,
          );

          const pwaUrl = 'https://pwa.example.com/reject';
          await rig.enterOmniboxText(tester, pwaUrl);
          rig.activeWebView!.emitPageFinished(pwaUrl, title: 'Reject PWA');
          await tester.pumpAndSettle();

          await _openSaveAndShare(tester);
          await tester.tap(find.byKey(AppKeys.createShortcutMenuItem));
          await tester.pumpAndSettle();

          await tester.enterText(
            find.byKey(AppKeys.shortcutNameField),
            'Reject App',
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
          expect(tester.takeException(), isNull);
          expect(find.byKey(AppKeys.browserShell), findsOneWidget);
          rig.expectNoOverflow(tester);
        },
      );

      testWidgets(
        'T2-A5-03 (F2.14): Sharing on rb://newtab guards or disables Send to your devices cleanly',
        (tester) async {
          final rig = await E2ETestRig.create();
          await rig.pumpBrowserApp(
            tester,
            viewportSize: ViewportPresets.desktop,
          );

          expect(find.byKey(AppKeys.newTabPage), findsOneWidget);
          await _openSaveAndShare(tester);

          final shareItem = find.byKey(AppKeys.sendToDevicesMenuItem);
          if (shareItem.evaluate().isNotEmpty) {
            await tester.tap(shareItem, warnIfMissed: false);
            await tester.pumpAndSettle();
          }

          expect(rig.platformPort.sharedUrls, isEmpty);
          expect(tester.takeException(), isNull);
          rig.expectNoOverflow(tester);
        },
      );

      testWidgets(
        'T2-A5-04 (F2.15): Installing an already-installed PWA origin deduplicates cleanly in rb://apps',
        (tester) async {
          final rig = await E2ETestRig.create();
          await rig.pumpBrowserApp(
            tester,
            viewportSize: ViewportPresets.desktop,
          );

          const pwaUrl = 'https://dup.example.com/app';
          await rig.enterOmniboxText(tester, pwaUrl);
          rig.activeWebView!.emitPageFinished(pwaUrl, title: 'Dup App');
          await tester.pumpAndSettle();

          for (var i = 0; i < 2; i++) {
            await _openSaveAndShare(tester);
            await tester.tap(find.byKey(AppKeys.installPageAsAppMenuItem));
            await tester.pumpAndSettle();
            final confirmBtn = find.text('Install');
            if (confirmBtn.evaluate().isNotEmpty) {
              await tester.tap(confirmBtn.last);
              await tester.pumpAndSettle();
            }
          }

          await rig.enterOmniboxText(tester, RbRoutes.apps);
          expect(find.byKey(AppKeys.appsPage), findsOneWidget);
          expect(
            find
                .descendant(
                  of: find.byKey(AppKeys.appsPage),
                  matching: find.textContaining('Dup App'),
                )
                .evaluate()
                .length,
            equals(1),
          );
        },
      );

      testWidgets(
        'T2-A5-05 (F2.14, F2.15): Very long titles (>256 chars) and complex query/fragment URLs handle Share and Shortcut without overflow',
        (tester) async {
          final rig = await E2ETestRig.create();
          await rig.pumpBrowserApp(
            tester,
            viewportSize: ViewportPresets.desktop,
          );

          final longTitle = 'R' * 300;
          const complexUrl =
              'https://example.com/find?q=rogue%20browser&tab=1#top';
          await rig.enterOmniboxText(tester, complexUrl);
          rig.activeWebView!.emitPageFinished(complexUrl, title: longTitle);
          await tester.pumpAndSettle();

          await rig.runWithOverflowCheck(tester, () async {
            await _openSaveAndShare(tester);
            await tester.tap(find.byKey(AppKeys.sendToDevicesMenuItem));
            await tester.pumpAndSettle();

            await _openSaveAndShare(tester);
            await tester.tap(find.byKey(AppKeys.createShortcutMenuItem));
            await tester.pumpAndSettle();
            await tester.tap(find.byKey(AppKeys.shortcutConfirmButton));
            await tester.pumpAndSettle();
          });

          expect(rig.platformPort.sharedUrls.length, equals(1));
          expect(rig.platformPort.sharedUrls.single.url, equals(complexUrl));
          expect(rig.platformPort.pinnedShortcuts.length, equals(1));
          expect(
            rig.platformPort.pinnedShortcuts.single.url,
            equals(complexUrl),
          );
          expect(
            rig.platformPort.pinnedShortcuts.single.label.trim(),
            isNotEmpty,
          );
        },
      );
    },
  );

  group(
    'A6: CWS Interception, CRX3 Parsing/Unpacking & MV3 Persistence (Tier 2)',
    () {
      testWidgets(
        'T2-A6-01 (F3.2): Rejects invalid_magic.crx (!= "Cr24") without creating extension artifacts',
        (tester) async {
          final rig = await E2ETestRig.create(useFakeExtensionService: false);
          final bytes = rig.loadFixtureBytes('invalid_magic.crx');
          expect(ascii.decode(bytes.sublist(0, 4)), equals('BAD!'));

          await rig.pumpBrowserApp(
            tester,
            viewportSize: ViewportPresets.desktop,
          );

          const extId = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
          await _triggerCwsInstallExpectFailure(
            tester,
            rig,
            fixtureName: 'invalid_magic.crx',
            extensionId: extId,
          );

          expect(
            rig.channelMocks.extensionCalls.where(
              (c) => c.method == 'registerExtensionAssets',
            ),
            isEmpty,
          );
          await rig.enterOmniboxText(tester, RbRoutes.extensions);
          expect(find.byKey(AppKeys.extensionsPage), findsOneWidget);
          expect(find.textContaining(extId), findsNothing);
        },
      );

      testWidgets(
        'T2-A6-02 (F3.2): Rejects crx2_legacy.crx (version == 2) cleanly',
        (tester) async {
          final rig = await E2ETestRig.create(useFakeExtensionService: false);
          final bytes = rig.loadFixtureBytes('crx2_legacy.crx');
          expect(ByteData.sublistView(bytes).getUint32(4, Endian.little), 2);

          await rig.pumpBrowserApp(
            tester,
            viewportSize: ViewportPresets.desktop,
          );

          const extId = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
          await _triggerCwsInstallExpectFailure(
            tester,
            rig,
            fixtureName: 'crx2_legacy.crx',
            extensionId: extId,
          );

          await rig.enterOmniboxText(tester, RbRoutes.extensions);
          expect(find.textContaining(extId), findsNothing);
          expect(find.textContaining('Legacy MV2'), findsNothing);
        },
      );

      testWidgets(
        'T2-A6-03 (F3.2): Rejects truncated_header.crx (headerSize > remainingBytes) without RangeError',
        (tester) async {
          final rig = await E2ETestRig.create(useFakeExtensionService: false);
          final bytes = rig.loadFixtureBytes('truncated_header.crx');
          final declaredHeaderSize = ByteData.sublistView(bytes)
              .getUint32(8, Endian.little);
          expect(12 + declaredHeaderSize, greaterThan(bytes.length));

          await rig.pumpBrowserApp(
            tester,
            viewportSize: ViewportPresets.desktop,
          );

          const extId = 'cccccccccccccccccccccccccccccccc';
          await _triggerCwsInstallExpectFailure(
            tester,
            rig,
            fixtureName: 'truncated_header.crx',
            extensionId: extId,
          );

          await rig.enterOmniboxText(tester, RbRoutes.extensions);
          expect(find.textContaining(extId), findsNothing);
        },
      );

      testWidgets(
        'T2-A6-04 (F3.2, F3.3): Rejects corrupt_zip.crx and missing_manifest.crx without partial directory artifacts',
        (tester) async {
          final rig = await E2ETestRig.create(useFakeExtensionService: false);
          await rig.pumpBrowserApp(
            tester,
            viewportSize: ViewportPresets.desktop,
          );

          const corruptExtId = 'dddddddddddddddddddddddddddddddd';
          await _triggerCwsInstallExpectFailure(
            tester,
            rig,
            fixtureName: 'corrupt_zip.crx',
            extensionId: corruptExtId,
          );

          const missingManifestId = 'eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee';
          await _triggerCwsInstallExpectFailure(
            tester,
            rig,
            fixtureName: 'missing_manifest.crx',
            extensionId: missingManifestId,
          );

          await rig.enterOmniboxText(tester, RbRoutes.extensions);
          expect(find.textContaining(corruptExtId), findsNothing);
          expect(find.textContaining(missingManifestId), findsNothing);
        },
      );

      testWidgets(
        'T2-A6-05 (F3.1, F3.3): Rejects malformed_manifest.crx, mv2_unsupported.crx, and non-CWS origin install requests',
        (tester) async {
          final rig = await E2ETestRig.create(useFakeExtensionService: false);
          await rig.pumpBrowserApp(
            tester,
            viewportSize: ViewportPresets.desktop,
          );

          const malformedId = 'ffffffffffffffffffffffffffffffff';
          await _triggerCwsInstallExpectFailure(
            tester,
            rig,
            fixtureName: 'malformed_manifest.crx',
            extensionId: malformedId,
          );

          const mv2Id = 'gggggggggggggggggggggggggggggggg';
          await _triggerCwsInstallExpectFailure(
            tester,
            rig,
            fixtureName: 'mv2_unsupported.crx',
            extensionId: mv2Id,
          );

          // Non-CWS origin must be rejected before downloading CRX payload.
          final minimalBytes = rig.loadFixtureBytes('valid_minimal.crx');
          final minimalId = Crx3Inspector.inspect(minimalBytes).extensionId;
          final served = await _serveCrxBytes(tester, minimalBytes);
          try {
            const untrustedUrl = 'https://untrusted.example.net/ext';
            await rig.enterOmniboxText(tester, untrustedUrl);
            rig.activeWebView!.emitCwsInstallRequested(
              extensionId: minimalId,
              crxUrl:
                  'http://127.0.0.1:${served.server.port}/valid_minimal.crx',
              pageUrl: untrustedUrl,
            );
            await tester.pumpAndSettle();
            await tester.runAsync(() async {
              await Future<void>.delayed(const Duration(milliseconds: 200));
            });
            await tester.pumpAndSettle();

            expect(served.requestServed.isCompleted, isFalse);
            expect(
              Directory('${rig.directories.extensionsDir}/$minimalId')
                  .existsSync(),
              isFalse,
            );
            expect(
              Directory(rig.directories.extensionsDir).listSync(),
              isEmpty,
            );
            expect(
              rig.channelMocks.extensionCalls.where(
                (c) => c.method == 'registerExtensionAssets',
              ),
              isEmpty,
            );
          } finally {
            await tester.runAsync(() => served.server.close(force: true));
          }

          await rig.enterOmniboxText(tester, RbRoutes.extensions);
          expect(find.textContaining(malformedId), findsNothing);
          expect(find.textContaining('Legacy MV2 Extension'), findsNothing);
          expect(find.textContaining('Rogue Minimal MV3'), findsNothing);
        },
      );
    },
  );

  group('A7: Content Scripts, chrome.* Bridges, Popups, DNR & Per-Profile Perms (Tier 2)', () {
    testWidgets(
      'T2-A7-01 (F3.4): exclude_matches prevents script/CSS injection on admin.example.com while injecting on app.example.com',
      (tester) async {
        final rig = await E2ETestRig.create(useFakeExtensionService: false);
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        final extId = await _installCrxViaCws(
          tester,
          rig,
          'valid_content_popup.crx',
        );

        // Injection (and match/exclude evaluation) runs natively from the
        // synced payload; every content script must carry the admin exclusion
        // so the native bridge skips admin.example.com, while the script
        // matches still cover app.example.com.
        final scripts = rig.syncedContentScripts('default', extId);
        expect(scripts, hasLength(3));
        for (final script in scripts) {
          expect(
            (script['excludeMatches'] as List).cast<String>(),
            contains('https://admin.example.com/*'),
            reason: 'runAt=${script['runAt']} must exclude admin.example.com',
          );
        }
        final allMatches = scripts
            .expand((s) => (s['matches'] as List).cast<String>())
            .toSet();
        expect(allMatches, contains('https://*.example.com/*'));
        final cssScripts = scripts
            .where((s) => (s['cssFiles'] as List).isNotEmpty)
            .toList();
        expect(cssScripts, hasLength(1));
        expect(
          (cssScripts.single['excludeMatches'] as List).cast<String>(),
          contains('https://admin.example.com/*'),
        );
        final source = rig.syncedInjectionSource('default', extId);
        expect(source, contains('#rogue-e2e-banner'));
        expect(source, contains('__rogueContentStart'));
        expect(source, contains('__rogueContentEnd'));
        expect(source, contains('__rogueContentIdle'));

        // Navigation to both hosts still works with the extension installed.
        for (final url in const <String>[
          'https://admin.example.com/panel',
          'https://app.example.com/panel',
        ]) {
          await rig.enterOmniboxText(tester, url);
          final controller = rig.activeWebView!;
          controller.emitPageStarted(url);
          await tester.pumpAndSettle();
          controller.emitPageFinished(url, title: 'Panel');
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }
      },
    );

    testWidgets(
      'T2-A7-02 (F3.4, F3.7, F3.8): Revoking full-access stops broad scripts while enabled, and disabling DNR Blocker removes DNR rules from syncProfileExtensions',
      (tester) async {
        final rig = await E2ETestRig.create(useFakeExtensionService: false);
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        await _installCrxViaCws(tester, rig, 'valid_dnr_blocker.crx');
        final contentId = await _installCrxViaCws(
          tester,
          rig,
          'valid_content_popup.crx',
        );

        // Pre-condition: DNR rules must be synced before any revocation/disablement.
        expect(
          jsonEncode(rig.channelMocks.lastSyncedPayloadsByProfile['default']),
          contains('ads.example.com'),
        );

        await rig.enterOmniboxText(tester, RbRoutes.extensions);
        expect(find.byKey(AppKeys.extensionsPage), findsOneWidget);

        Finder findHeaderEnableSwitch(String extName) {
          final titleFinder = find.descendant(
            matchRoot: true,
            of: find.byKey(AppKeys.extensionsPage),
            matching: find.textContaining(extName),
          );
          expect(titleFinder, findsOneWidget);
          final ancestorRows = find.ancestor(
            of: titleFinder.first,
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
          fail('Could not find header enable Switch for $extName');
        }

        // 1. Revoke Full access ONLY (keeping 'Rogue E2E Content & Popup' enabled).
        final contentTitle = find.descendant(
          matchRoot: true,
          of: find.byKey(AppKeys.extensionsPage),
          matching: find.textContaining('Rogue E2E Content & Popup'),
        );
        expect(contentTitle, findsOneWidget);
        final contentCard = find.ancestor(
          of: contentTitle.first,
          matching: find.byType(Card),
        );
        final fullAccessScope = contentCard.evaluate().isNotEmpty
            ? contentCard.first
            : find.byKey(AppKeys.extensionsPage);

        final fullAccessLabels = find.descendant(
          matchRoot: true,
          of: fullAccessScope,
          matching: find.byWidgetPredicate(
            (w) =>
                w is Text &&
                (w.data ?? '').toLowerCase().contains('full access'),
          ),
        );
        expect(fullAccessLabels, findsWidgets);

        final syncBeforeRevoke = rig.channelMocks.extensionCalls
            .where((c) => c.method == 'syncProfileExtensions')
            .length;

        var revokedCount = 0;
        for (var i = 0; i < fullAccessLabels.evaluate().length; i++) {
          var tileFinder = find.ancestor(
            of: fullAccessLabels.at(i),
            matching: find.byType(SwitchListTile),
          );
          if (tileFinder.evaluate().isEmpty) {
            tileFinder = find.ancestor(
              of: fullAccessLabels.at(i),
              matching: find.byType(ListTile),
            );
          }
          if (tileFinder.evaluate().isEmpty) {
            tileFinder = find.ancestor(
              of: fullAccessLabels.at(i),
              matching: find.byType(Row),
            );
          }
          expect(tileFinder, findsWidgets);
          final faSwitch = find.descendant(
            matchRoot: true,
            of: tileFinder.first,
            matching: find.byType(Switch),
          );
          expect(faSwitch, findsWidgets);
          expect(tester.widget<Switch>(faSwitch.first).value, isTrue);
          await tester.tap(faSwitch.first);
          await tester.pumpAndSettle();
          expect(tester.widget<Switch>(faSwitch.first).value, isFalse);
          revokedCount++;
        }
        expect(revokedCount, greaterThanOrEqualTo(1));

        // Verify 'Rogue E2E Content & Popup' remains enabled after revoking full access.
        expect(
          tester
              .widget<Switch>(
                findHeaderEnableSwitch('Rogue E2E Content & Popup'),
              )
              .value,
          isTrue,
        );

        final syncAfterRevoke = rig.channelMocks.extensionCalls
            .where((c) => c.method == 'syncProfileExtensions')
            .length;
        expect(syncAfterRevoke, greaterThan(syncBeforeRevoke));

        // While still enabled with Full access revoked, broad <all_urls>
        // scripts must NOT inject. Native injection gates on the synced
        // hasFullAccess flag, so the extension must be synced without it.
        final revokedEntry = rig.syncedExtension('default', contentId);
        expect(
          revokedEntry,
          isNotNull,
          reason: 'Enabled extension must remain in the native sync',
        );
        expect(revokedEntry!['hasFullAccess'], isFalse);

        // 2. Navigate back to rb://extensions and disable 'Rogue E2E DNR Blocker'.
        await rig.enterOmniboxText(tester, RbRoutes.extensions);
        expect(find.byKey(AppKeys.extensionsPage), findsOneWidget);

        final syncBeforeDisable = rig.channelMocks.extensionCalls
            .where((c) => c.method == 'syncProfileExtensions')
            .length;

        final dnrEnableSwitch = findHeaderEnableSwitch('Rogue E2E DNR Blocker');
        expect(tester.widget<Switch>(dnrEnableSwitch).value, isTrue);
        await tester.tap(dnrEnableSwitch);
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<Switch>(findHeaderEnableSwitch('Rogue E2E DNR Blocker'))
              .value,
          isFalse,
        );

        final syncAfterDisable = rig.channelMocks.extensionCalls
            .where((c) => c.method == 'syncProfileExtensions')
            .length;
        expect(syncAfterDisable, greaterThan(syncBeforeDisable));

        final latestPayload = jsonEncode(
          rig.channelMocks.lastSyncedPayloadsByProfile['default'],
        );
        expect(latestPayload, isNot(contains('ads.example.com')));
      },
    );

    testWidgets(
      'T2-A7-03 (F3.5): Unknown chrome.* API method and unpermitted chrome.storage call return structured error via respondExtensionMessage',
      (tester) async {
        final rig = await E2ETestRig.create(useFakeExtensionService: false);
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        final dnrExtId = await _installCrxViaCws(
          tester,
          rig,
          'valid_dnr_blocker.crx',
        );
        final contentExtId = await _installCrxViaCws(
          tester,
          rig,
          'valid_content_popup.crx',
        );

        await rig.enterOmniboxText(tester, 'https://example.com/api');
        final controller = rig.activeWebView!;
        controller.emitPageFinished('https://example.com/api', title: 'API');
        await tester.pumpAndSettle();

        controller.emitExtensionApiCall(
          requestId: 'req_bad_ns',
          extensionId: contentExtId,
          namespace: 'bogus',
          method: 'nope',
        );
        await tester.pumpAndSettle();

        // DNR Blocker does not declare "storage" (chrome.storage is
        // undefined for it in Chrome), so the bridge must reject the call.
        controller.emitExtensionApiCall(
          requestId: 'req_no_perm',
          extensionId: dnrExtId,
          namespace: 'storage',
          method: 'local.get',
          args: const <String, dynamic>{
            'keys': <String>['anything'],
          },
        );
        await tester.pumpAndSettle();

        final byReq = <String, dynamic>{
          for (final r in controller.extensionResponses) r.requestId: r,
        };
        expect(byReq.keys, containsAll(<String>['req_bad_ns', 'req_no_perm']));
        expect(byReq['req_bad_ns']!.error, isNotNull);
        expect(byReq['req_bad_ns']!.error, isNotEmpty);
        expect(byReq['req_no_perm']!.error, isNotNull);
        expect(byReq['req_no_perm']!.error, isNotEmpty);
      },
    );

    testWidgets(
      'T2-A7-04 (F3.6): Clicking pinned extension without action.default_popup renders fallback details cleanly',
      (tester) async {
        final rig = await E2ETestRig.create();
        final minimalBytes = rig.loadFixtureBytes('valid_minimal.crx');
        final extId = Crx3Inspector.inspect(minimalBytes).extensionId;

        await rig.extensionService!.installFromCrxBytes(
          minimalBytes,
          extensionIdHint: extId,
          profileId: 'default',
        );
        await rig.extensionService!.setPinned(
          extensionId: extId,
          profileId: 'default',
          pinned: true,
        );

        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        final pinnedBtn = find.byKey(AppKeys.pinnedExtensionButton(extId));
        expect(pinnedBtn, findsOneWidget);
        await tester.tap(pinnedBtn);
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.textContaining('Rogue Minimal MV3'), findsWidgets);
        expect(
          rig.webViewFactory.creations.any(
            (c) => c.params.initialUrl.startsWith('chrome-extension://'),
          ),
          isFalse,
        );
        expect(find.byKey(AppKeys.browserShell), findsOneWidget);
        rig.expectNoOverflow(tester);
      },
    );

    testWidgets(
      'T2-A7-05 (F3.7): Custom DNR ruleset preserves valid hostname-anchored rule and drops malformed rule on sync',
      (tester) async {
        final rig = await E2ETestRig.create(useFakeExtensionService: false);
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        final manifest = const JsonEncoder.withIndent('  ')
            .convert(<String, Object?>{
              'manifest_version': 3,
              'name': 'Custom DNR Boundary Test',
              'version': '1.0.0',
              'permissions': <String>['declarativeNetRequest'],
              'host_permissions': <String>['<all_urls>'],
              'declarative_net_request': <String, Object?>{
                'rule_resources': <Map<String, Object?>>[
                  <String, Object?>{
                    'id': 'ruleset_boundary',
                    'enabled': true,
                    'path': 'rules.json',
                  },
                ],
              },
            });
        final rules = const JsonEncoder.withIndent('  ')
            .convert(<Map<String, Object?>>[
              <String, Object?>{
                'id': 1,
                'priority': 1,
                'action': <String, Object?>{'type': 'block'},
                'condition': <String, Object?>{
                  'urlFilter': '||ads.example.com^',
                  'resourceTypes': <String>['script'],
                },
              },
              <String, Object?>{
                'id': 2,
                'priority': 1,
                'action': <String, Object?>{'type': 'bogus_invalid_action'},
              },
            ]);

        final customCrx = buildCrx3FromEntries(<String, List<int>>{
          'manifest.json': utf8.encode('$manifest\n'),
          'rules.json': utf8.encode('$rules\n'),
        }, keySeed: 'dnr_boundary_t2_a7_05');

        await _installCrxBytesViaCws(
          tester,
          rig,
          customCrx,
          'custom_dnr_boundary.crx',
        );

        final syncCalls = rig.channelMocks.extensionCalls
            .where((c) => c.method == 'syncProfileExtensions')
            .toList();
        expect(syncCalls, isNotEmpty);

        final encoded = jsonEncode(syncCalls.last.arguments);
        expect(encoded, contains('||ads.example.com^'));
        expect(encoded, contains('script'));
        expect(encoded, isNot(contains('bogus_invalid_action')));
      },
    );
  });
}
