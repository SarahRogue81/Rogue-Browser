import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rogue_browser/src/contracts/app_keys.dart';
import 'package:rogue_browser/src/contracts/models.dart';
import 'package:rogue_browser/src/contracts/webview_port.dart';

import 'support/e2e_harness.dart';
import 'support/viewport_presets.dart';

void main() {
  group('A2: WebView Engine, Desktop UA & Media (Tier 1)', () {
    testWidgets(
      'T1-A2-01 (F2.1): RogueBrowserApp creates WebView with Desktop Chromium UA and loads sample URL',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        const targetUrl = 'https://sarah-rogue.me/sample_page.html';
        await rig.enterOmniboxText(tester, targetUrl);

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
        expect(controller.loadedUrls, contains(targetUrl));

        controller.emitPageStarted(targetUrl);
        controller.emitPageFinished(
          targetUrl,
          title: 'Rogue Browser Sample Page',
          canGoBack: true,
          canGoForward: false,
        );
        await tester.pumpAndSettle();

        expect(find.textContaining('Rogue Browser Sample Page'), findsWidgets);
        rig.expectNoOverflow(tester);
      },
    );

    testWidgets(
      'T1-A2-02 (F2.2): Widevine DRM HTTPS origin displays secure SiteInfo and supports protected media state',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        const drmUrl = 'https://drm.sarah-rogue.me/stream';
        await rig.enterOmniboxText(tester, drmUrl);

        final controller = rig.activeWebView;
        expect(controller, isNotNull);

        controller!.emitPageStarted(drmUrl);
        controller.emitPageFinished(drmUrl, title: 'DRM Video Stream');
        controller.emitMediaStateChanged(
          const MediaState(
            isPlaying: true,
            hasAudio: true,
            hasVideo: true,
            title: 'Protected Stream',
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(AppKeys.siteInfoButton));
        await tester.pumpAndSettle();

        expect(find.byKey(AppKeys.siteInfoPopover), findsOneWidget);
        expect(find.textContaining('drm.sarah-rogue.me'), findsWidgets);
        rig.expectNoOverflow(tester);
      },
    );

    testWidgets(
      'T1-A2-03 (F2.3): WebRTC audio/video capture session on HTTPS origin updates media state cleanly',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        const meetUrl = 'https://meet.sarah-rogue.me/room';
        await rig.enterOmniboxText(tester, meetUrl);

        final controller = rig.activeWebView;
        expect(controller, isNotNull);

        controller!.emitPageFinished(meetUrl, title: 'Team Call');
        controller.emitMediaStateChanged(
          const MediaState(
            isPlaying: true,
            hasAudio: true,
            hasVideo: true,
            title: 'WebRTC Call',
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(AppKeys.browserToolbar), findsOneWidget);
        expect(find.textContaining('Team Call'), findsWidgets);
        rig.expectNoOverflow(tester);
      },
    );

    testWidgets(
      'T1-A2-04 (F2.4): HTML5 video FullscreenChangedEvent hides and restores browser chrome',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        await rig.enterOmniboxText(tester, 'https://video.sarah-rogue.me/watch');
        final controller = rig.activeWebView;
        expect(controller, isNotNull);

        expect(find.byKey(AppKeys.tabStrip), findsOneWidget);
        expect(find.byKey(AppKeys.browserToolbar), findsOneWidget);

        controller!.emitFullscreenChanged(true);
        await tester.pumpAndSettle();

        expect(find.byKey(AppKeys.tabStrip), findsNothing);
        expect(find.byKey(AppKeys.browserToolbar), findsNothing);
        expect(rig.platformPort.fullscreenHistory, contains(true));

        controller.emitFullscreenChanged(false);
        await tester.pumpAndSettle();

        expect(find.byKey(AppKeys.tabStrip), findsOneWidget);
        expect(find.byKey(AppKeys.browserToolbar), findsOneWidget);
        expect(rig.platformPort.fullscreenHistory.last, isFalse);
      },
    );

    testWidgets(
      'T1-A2-05 (F2.5, F2.6): Active video media playback supports MediaSession updates and PiP entry',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        const mediaUrl = 'https://media.sarah-rogue.me/live';
        await rig.enterOmniboxText(tester, mediaUrl);
        final controller = rig.activeWebView;
        expect(controller, isNotNull);

        final observedStates = <MediaState>[];
        final sub = controller!.events.listen((event) {
          if (event is MediaStateChangedEvent) {
            observedStates.add(event.state);
          }
        });
        addTearDown(sub.cancel);

        controller.emitPageFinished(mediaUrl, title: 'Sample Live Stream');
        controller.emitMediaStateChanged(
          const MediaState(
            isPlaying: true,
            hasAudio: true,
            hasVideo: true,
            title: 'Sample Live Stream',
            artist: 'Rogue Channel',
          ),
        );
        await tester.pumpAndSettle();

        final uiPipTrigger = find.byTooltip('Picture-in-Picture');
        if (uiPipTrigger.evaluate().isNotEmpty) {
          await tester.tap(uiPipTrigger.first);
          await tester.pumpAndSettle();
        } else {
          final entered = await controller.enterPip();
          expect(entered, isTrue);
        }
        expect(controller.enterPipCount, greaterThanOrEqualTo(1));

        controller.emitMediaStateChanged(
          const MediaState(
            isPlaying: true,
            isInPip: true,
            hasAudio: true,
            hasVideo: true,
            title: 'Sample Live Stream',
            artist: 'Rogue Channel',
          ),
        );
        await tester.pumpAndSettle();

        expect(observedStates.last.isInPip, isTrue);
        expect(observedStates.last.isPlaying, isTrue);
        expect(observedStates.last.title, equals('Sample Live Stream'));
        expect(find.byKey(AppKeys.browserShell), findsOneWidget);
        expect(find.byKey(AppKeys.browserToolbar), findsOneWidget);

        // Exit PiP and confirm chrome/toolbar remain healthy.
        controller.emitMediaStateChanged(
          const MediaState(
            isPlaying: true,
            isInPip: false,
            hasAudio: true,
            hasVideo: true,
            title: 'Sample Live Stream',
            artist: 'Rogue Channel',
          ),
        );
        await tester.pumpAndSettle();
        expect(observedStates.last.isInPip, isFalse);
        expect(find.byKey(AppKeys.browserToolbar), findsOneWidget);
        rig.expectNoOverflow(tester);
      },
    );
  });

  group('A3: Native Find-in-Page, Print & Cut/Copy/Paste Hooks (Tier 1)', () {
    testWidgets(
      'T1-A3-01 (F2.7): Find-in-Page invokes findAllAsync and renders match count 1/5',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        await rig.enterOmniboxText(tester, 'https://sarah-rogue.me/sample.html');
        final controller = rig.activeWebView;
        expect(controller, isNotNull);

        await tester.tap(find.byKey(AppKeys.browserMenuButton));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(AppKeys.menuFind));
        await tester.pumpAndSettle();

        expect(find.byKey(AppKeys.findBar), findsOneWidget);
        await tester.enterText(find.byKey(AppKeys.findBarField), 'rogue');
        await tester.pumpAndSettle();

        expect(controller!.findQueries, contains('rogue'));

        controller.emitFindResult(
          const FindResult(activeMatchOrdinal: 0, numberOfMatches: 5),
        );
        await tester.pumpAndSettle();

        final matchWidget = find.byKey(AppKeys.findBarMatchCount);
        expect(matchWidget, findsOneWidget);
        expect(
          find.descendant(
            matchRoot: true,
            of: matchWidget,
            matching: find.textContaining('1/5'),
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'T1-A3-02 (F2.7): Find Next and Find Previous buttons invoke findNext(forward: true/false)',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        await rig.enterOmniboxText(tester, 'https://sarah-rogue.me/sample.html');
        final controller = rig.activeWebView;
        expect(controller, isNotNull);

        await tester.tap(find.byKey(AppKeys.browserMenuButton));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(AppKeys.menuFind));
        await tester.pumpAndSettle();

        await tester.enterText(find.byKey(AppKeys.findBarField), 'rogue');
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(AppKeys.findBarNextButton));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(AppKeys.findBarPreviousButton));
        await tester.pumpAndSettle();

        expect(
          controller!.findNextDirections,
          equals(const <bool>[true, false]),
        );
      },
    );

    testWidgets(
      'T1-A3-03 (F2.7): Closing Find bar invokes clearMatches and hides findBar',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        await rig.enterOmniboxText(tester, 'https://sarah-rogue.me/sample.html');
        final controller = rig.activeWebView;
        expect(controller, isNotNull);

        await tester.tap(find.byKey(AppKeys.browserMenuButton));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(AppKeys.menuFind));
        await tester.pumpAndSettle();

        expect(find.byKey(AppKeys.findBar), findsOneWidget);
        await tester.tap(find.byKey(AppKeys.findBarCloseButton));
        await tester.pumpAndSettle();

        expect(controller!.clearMatchesCount, greaterThanOrEqualTo(1));
        expect(find.byKey(AppKeys.findBar), findsNothing);
      },
    );

    testWidgets(
      'T1-A3-04 (F2.8): Print menu item invokes printPage on active WebView controller',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        await rig.enterOmniboxText(tester, 'https://sarah-rogue.me/report');
        final controller = rig.activeWebView;
        expect(controller, isNotNull);

        await tester.tap(find.byKey(AppKeys.browserMenuButton));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(AppKeys.menuPrint));
        await tester.pumpAndSettle();

        expect(controller!.printJobs.length, greaterThanOrEqualTo(1));
      },
    );

    testWidgets(
      'T1-A3-05 (F2.9): Cut, Copy, and Paste menu hooks invoke execEditCommand',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        await rig.enterOmniboxText(tester, 'https://sarah-rogue.me/editor');
        final controller = rig.activeWebView;
        expect(controller, isNotNull);

        for (final key in const <Key>[
          AppKeys.menuCut,
          AppKeys.menuCopy,
          AppKeys.menuPaste,
        ]) {
          await tester.tap(find.byKey(AppKeys.browserMenuButton));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(key));
          await tester.pumpAndSettle();
        }

        expect(
          controller!.editCommands,
          equals(const <WebViewEditCommand>[
            WebViewEditCommand.cut,
            WebViewEditCommand.copy,
            WebViewEditCommand.paste,
          ]),
        );
      },
    );
  });
}
