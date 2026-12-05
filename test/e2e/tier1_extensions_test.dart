import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rogue_browser/src/contracts/app_keys.dart';

import '../fixtures/e2e/crx3_fixture_builder.dart';
import 'support/e2e_harness.dart';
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
  final inspection = Crx3Inspector.inspect(crxBytes);
  final extId = inspection.extensionId;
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

void main() {
  group(
    'A6: CWS Interception, CRX3 Parsing/Unpacking & MV3 Persistence (Tier 1)',
    () {
      testWidgets(
        'T1-A6-01 (F3.1): CWS install request on chromewebstore.google.com triggers CRX3 install flow',
        (tester) async {
          final rig = await E2ETestRig.create(useFakeExtensionService: false);
          await rig.pumpBrowserApp(
            tester,
            viewportSize: ViewportPresets.desktop,
          );

          final extId = await _installCrxViaCws(
            tester,
            rig,
            'valid_minimal.crx',
          );

          await rig.enterOmniboxText(tester, RbRoutes.extensions);
          expect(find.byKey(AppKeys.extensionsPage), findsOneWidget);
          expect(find.textContaining('Rogue Minimal MV3'), findsWidgets);
          expect(find.textContaining(extId), findsWidgets);
        },
      );

      testWidgets(
        'T1-A6-02 (F3.2): valid_dnr_blocker.crx unpacks Cr24 v3 archive matching unpacked_dnr_blocker/',
        (tester) async {
          final rig = await E2ETestRig.create(useFakeExtensionService: false);
          await rig.pumpBrowserApp(
            tester,
            viewportSize: ViewportPresets.desktop,
          );

          final crxBytes = rig.loadFixtureBytes('valid_dnr_blocker.crx');
          final inspected = Crx3Inspector.inspect(crxBytes);
          expect(inspected.magic, equals('Cr24'));
          expect(inspected.version, equals(3));

          final extId = await _installCrxViaCws(
            tester,
            rig,
            'valid_dnr_blocker.crx',
          );
          expect(extId, equals(inspected.extensionId));

          final extDir = Directory('${rig.directories.extensionsDir}/$extId');
          expect(extDir.existsSync(), isTrue);
          for (final fileName in const <String>[
            'manifest.json',
            'rules.json',
            'blocked.html',
            'popup.html',
            'popup.js',
            'icon48.png',
          ]) {
            final unpackedFile = File('${extDir.path}/$fileName');
            expect(
              unpackedFile.existsSync(),
              isTrue,
              reason: 'Missing unpacked file $fileName',
            );
            final expectedBytes = rig.loadFixtureBytes(
              'unpacked_dnr_blocker/$fileName',
            );
            expect(unpackedFile.readAsBytesSync(), equals(expectedBytes));
          }
        },
      );

      testWidgets(
        'T1-A6-03 (F3.2, F3.3): valid_content_popup.crx unpacks and persists metadata across app restart',
        (tester) async {
          final rig = await E2ETestRig.create(useFakeExtensionService: false);
          await rig.pumpBrowserApp(
            tester,
            viewportSize: ViewportPresets.desktop,
          );

          final extId = await _installCrxViaCws(
            tester,
            rig,
            'valid_content_popup.crx',
          );

          await rig.enterOmniboxText(tester, RbRoutes.extensions);
          expect(
            find.textContaining('Rogue E2E Content & Popup'),
            findsWidgets,
          );
          expect(find.textContaining('1.2.0'), findsWidgets);

          // Simulate full widget tree restart using the same PersistenceStore & disk dir.
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();

          await rig.pumpBrowserApp(
            tester,
            viewportSize: ViewportPresets.desktop,
          );
          await rig.enterOmniboxText(tester, RbRoutes.extensions);

          expect(find.byKey(AppKeys.extensionsPage), findsOneWidget);
          expect(
            find.textContaining('Rogue E2E Content & Popup'),
            findsWidgets,
          );
          expect(find.textContaining(extId), findsWidgets);
        },
      );

      testWidgets(
        'T1-A6-04 (F3.3): valid_minimal.crx installs cleanly with minimal MV3 manifest fields',
        (tester) async {
          final rig = await E2ETestRig.create(useFakeExtensionService: false);
          await rig.pumpBrowserApp(
            tester,
            viewportSize: ViewportPresets.desktop,
          );

          await _installCrxViaCws(tester, rig, 'valid_minimal.crx');
          await rig.enterOmniboxText(tester, RbRoutes.extensions);

          expect(find.byKey(AppKeys.extensionsPage), findsOneWidget);
          expect(find.textContaining('Rogue Minimal MV3'), findsWidgets);
          expect(find.textContaining('0.1.0'), findsWidgets);
        },
      );

      testWidgets(
        'T1-A6-05 (F3.2, F3.3): Installed extension ID conforms to 32-char a-p Chromium ID format',
        (tester) async {
          final rig = await E2ETestRig.create(useFakeExtensionService: false);
          await rig.pumpBrowserApp(
            tester,
            viewportSize: ViewportPresets.desktop,
          );

          final extId = await _installCrxViaCws(
            tester,
            rig,
            'valid_content_popup.crx',
          );

          expect(extId, matches(RegExp(r'^[a-p]{32}$')));
          await rig.enterOmniboxText(tester, RbRoutes.extensions);
          expect(find.textContaining(extId), findsWidgets);
        },
      );
    },
  );

  group('A7: Content Scripts, chrome.* Bridges, Popups, DNR & Per-Profile Perms (Tier 1)', () {
    testWidgets(
      'T1-A7-01 (F3.4): valid_content_popup.crx injects CSS and start/end/idle scripts in phase order',
      (tester) async {
        final rig = await E2ETestRig.create(useFakeExtensionService: false);
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        final extId = await _installCrxViaCws(
          tester,
          rig,
          'valid_content_popup.crx',
        );

        const pageUrl = 'https://sub.example.com/article';
        await rig.enterOmniboxText(tester, pageUrl);
        final controller = rig.activeWebView;
        expect(controller, isNotNull);

        controller!.emitPageStarted(pageUrl);
        await tester.pumpAndSettle();
        controller.emitPageFinished(pageUrl, title: 'Subdomain Article');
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

        final startIdx = combinedScripts.indexOf('__rogueContentStart');
        final endIdx = combinedScripts.indexOf('__rogueContentEnd');
        final idleIdx = combinedScripts.indexOf('__rogueContentIdle');
        expect(startIdx, lessThan(endIdx));
        expect(endIdx, lessThan(idleIdx));
      },
    );

    testWidgets(
      'T1-A7-02 (F3.5): chrome.storage, chrome.runtime, and chrome.tabs API calls respond via respondExtensionMessage',
      (tester) async {
        final rig = await E2ETestRig.create(useFakeExtensionService: false);
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        final extId = await _installCrxViaCws(
          tester,
          rig,
          'valid_content_popup.crx',
        );

        await rig.enterOmniboxText(tester, 'https://example.com/app');
        final controller = rig.activeWebView;
        expect(controller, isNotNull);
        controller!.emitPageFinished('https://example.com/app', title: 'App');
        await tester.pumpAndSettle();

        controller.emitExtensionApiCall(
          requestId: 'req_set',
          extensionId: extId,
          namespace: 'storage',
          method: 'local.set',
          args: const <String, dynamic>{
            'items': <String, dynamic>{'theme': 'cobalt'},
          },
        );
        await tester.pumpAndSettle();

        controller.emitExtensionApiCall(
          requestId: 'req_get',
          extensionId: extId,
          namespace: 'storage',
          method: 'local.get',
          args: const <String, dynamic>{
            'keys': <String>['theme'],
          },
        );
        await tester.pumpAndSettle();

        controller.emitExtensionApiCall(
          requestId: 'req_manifest',
          extensionId: extId,
          namespace: 'runtime',
          method: 'getManifest',
        );
        await tester.pumpAndSettle();

        controller.emitExtensionApiCall(
          requestId: 'req_tabs',
          extensionId: extId,
          namespace: 'tabs',
          method: 'query',
          args: const <String, dynamic>{'active': true},
        );
        await tester.pumpAndSettle();

        // chrome.tabs works from the extension's own pages only.
        controller.emitExtensionApiCall(
          requestId: 'req_tabs_ext_page',
          extensionId: extId,
          namespace: 'tabs',
          method: 'query',
          args: const <String, dynamic>{'active': true},
          pageUrl: 'chrome-extension://$extId/popup.html',
        );
        await tester.pumpAndSettle();

        final byReq = <String, dynamic>{
          for (final r in controller.extensionResponses) r.requestId: r,
        };
        expect(
          byReq.keys,
          containsAll(<String>[
            'req_set',
            'req_get',
            'req_manifest',
            'req_tabs',
          ]),
        );
        expect(byReq['req_set']!.error, isNull);
        expect(byReq['req_get']!.error, isNull);
        expect(jsonEncode(byReq['req_get']!.result), contains('cobalt'));
        expect(byReq['req_manifest']!.error, isNull);
        expect(
          jsonEncode(byReq['req_manifest']!.result),
          contains('Rogue E2E Content & Popup'),
        );
        // Like Chrome, content scripts (web pages) get no chrome.tabs.
        expect(
          byReq['req_tabs']!.error,
          contains('not available in content scripts'),
        );
        expect(byReq['req_tabs_ext_page']!.error, isNull);
      },
    );

    testWidgets(
      'T1-A7-03 (F3.6): Pinned extension icon opens popup sheet loading chrome-extension://<id>/popup.html',
      (tester) async {
        final rig = await E2ETestRig.create();
        final extId = Crx3Inspector.inspect(
          rig.loadFixtureBytes('valid_content_popup.crx'),
        ).extensionId;

        await rig.extensionService!.installFromCrxBytes(
          rig.loadFixtureBytes('valid_content_popup.crx'),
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

        final expectedPopupUrl = 'chrome-extension://$extId/popup.html';
        final loadedPopup = rig.webViewFactory.creations.any(
          (c) =>
              c.params.initialUrl == expectedPopupUrl ||
              c.controller.loadedUrls.contains(expectedPopupUrl),
        );
        expect(
          loadedPopup,
          isTrue,
          reason: 'Expected popup WebView to load $expectedPopupUrl',
        );
      },
    );

    testWidgets(
      'T1-A7-04 (F3.7): Installing valid_dnr_blocker.crx compiles rules.json and syncs via syncProfileExtensions',
      (tester) async {
        final rig = await E2ETestRig.create(useFakeExtensionService: false);
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        await _installCrxViaCws(tester, rig, 'valid_dnr_blocker.crx');

        final syncCalls = rig.channelMocks.extensionCalls
            .where((c) => c.method == 'syncProfileExtensions')
            .toList();
        expect(syncCalls, isNotEmpty);

        final encodedPayload = jsonEncode(syncCalls.last.arguments);
        expect(encodedPayload, contains('ads.example.com'));
        expect(encodedPayload, contains('tracking.example.net'));
        expect(encodedPayload, contains('https://clean.example.org/stub.js'));
        expect(encodedPayload, contains('/blocked.html'));
      },
    );

    testWidgets(
      'T1-A7-05 (F3.8): Per-profile pin, full-access, enable/disable, and uninstall update toolbar and native sync',
      (tester) async {
        final rig = await E2ETestRig.create(useFakeExtensionService: false);
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        final extId = await _installCrxViaCws(
          tester,
          rig,
          'valid_content_popup.crx',
        );

        await rig.pinExtensionViaMenu(tester, 'Rogue E2E Content & Popup');
        expect(
          find.byKey(AppKeys.pinnedExtensionButton(extId)),
          findsOneWidget,
        );

        await rig.enterOmniboxText(tester, RbRoutes.extensions);
        expect(find.byKey(AppKeys.extensionsPage), findsOneWidget);

        // Toggle full-access host permission (F3.8) and verify native sync.
        final fullAccessLabel = find.descendant(
          matchRoot: true,
          of: find.byKey(AppKeys.extensionsPage),
          matching: find.textContaining('full access'),
        );
        expect(fullAccessLabel, findsWidgets);
        final syncCountBeforeFullAccess = rig.channelMocks.extensionCalls
            .where((c) => c.method == 'syncProfileExtensions')
            .length;
        final fullAccessSwitch = find.descendant(
          matchRoot: true,
          of: find.ancestor(
            of: fullAccessLabel.first,
            matching: find.byType(Row),
          ),
          matching: find.byType(Switch),
        );
        if (fullAccessSwitch.evaluate().isNotEmpty) {
          final beforeFullAccess = tester
              .widget<Switch>(fullAccessSwitch.first)
              .value;
          await tester.tap(fullAccessSwitch.first);
          await tester.pumpAndSettle();
          expect(
            tester.widget<Switch>(fullAccessSwitch.first).value,
            equals(!beforeFullAccess),
          );
        } else {
          await tester.tap(fullAccessLabel.first);
          await tester.pumpAndSettle();
        }
        final syncCallsAfterFullAccess = rig.channelMocks.extensionCalls
            .where((c) => c.method == 'syncProfileExtensions')
            .toList();
        expect(
          syncCallsAfterFullAccess.length,
          greaterThan(syncCountBeforeFullAccess),
        );

        // Toggle enable/disable (F3.8) and verify toolbar + syncProfileExtensions.
        final switches = find.descendant(
          matchRoot: true,
          of: find.byKey(AppKeys.extensionsPage),
          matching: find.byType(Switch),
        );
        expect(switches, findsWidgets);
        final activeSwitchIndex = tester
            .widgetList<Switch>(switches)
            .toList()
            .indexWhere((s) => s.value);
        expect(activeSwitchIndex, greaterThanOrEqualTo(0));
        final enableSwitch = switches.at(activeSwitchIndex);
        final syncCountBeforeDisable = rig.channelMocks.extensionCalls
            .where((c) => c.method == 'syncProfileExtensions')
            .length;
        await tester.tap(enableSwitch);
        await tester.pumpAndSettle();

        expect(tester.widget<Switch>(enableSwitch).value, isFalse);
        final syncCallsAfterDisable = rig.channelMocks.extensionCalls
            .where((c) => c.method == 'syncProfileExtensions')
            .toList();
        expect(
          syncCallsAfterDisable.length,
          greaterThan(syncCountBeforeDisable),
        );
        expect(find.byKey(AppKeys.pinnedExtensionButton(extId)), findsNothing);

        final removeBtn = find.text('Remove');
        expect(removeBtn, findsWidgets);
        await tester.tap(removeBtn.first);
        await tester.pumpAndSettle();

        final confirmRemove = find.text('Remove');
        if (confirmRemove.evaluate().isNotEmpty) {
          await tester.tap(confirmRemove.last);
          await tester.pumpAndSettle();
        }
        // Uninstall deletes the unpacked directory (real disk I/O) first.
        await rig.pumpUntilReal(
          tester,
          () => rig.channelMocks.extensionCalls
              .any((c) => c.method == 'unregisterExtension'),
          description: 'unregisterExtension after uninstall',
        );
        await tester.pumpAndSettle();

        final unregisterCalls = rig.channelMocks.extensionCalls
            .where((c) => c.method == 'unregisterExtension')
            .toList();
        expect(unregisterCalls, isNotEmpty);
        expect(find.byKey(AppKeys.pinnedExtensionButton(extId)), findsNothing);
      },
    );
  });
}
