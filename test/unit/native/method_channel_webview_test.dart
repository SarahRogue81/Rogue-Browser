import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rogue_browser/src/contracts/models.dart';
import 'package:rogue_browser/src/contracts/webview_port.dart';
import 'package:rogue_browser/src/native/method_channel_webview.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  group('MethodChannelWebViewController', () {
    const viewId = 7;
    late MethodChannel methodChannel;
    late EventChannel eventChannel;
    late MethodChannelWebViewController controller;
    late List<MethodCall> recordedCalls;

    setUp(() {
      recordedCalls = <MethodCall>[];
      methodChannel = MethodChannel(webViewMethodChannelName(viewId));
      eventChannel = EventChannel(webViewEventChannelName(viewId));
      controller = MethodChannelWebViewController(viewId);

      messenger.setMockMethodCallHandler(methodChannel, (call) async {
        recordedCalls.add(call);
        switch (call.method) {
          case 'evaluateJavascript':
            return '"42"';
          case 'saveWebArchive':
            return '/tmp/page.mht';
          case 'captureHtml':
            return '<html><body>Hello</body></html>';
          case 'enterPip':
            return true;
          default:
            return null;
        }
      });
    });

    tearDown(() async {
      messenger.setMockMethodCallHandler(methodChannel, null);
      messenger.setMockStreamHandler(eventChannel, null);
      await controller.dispose();
    });

    test('invokes all 17 operational methods with exact channel and arguments',
        () async {
      await controller.loadUrl(
        'https://sarah-rogue.me',
        headers: const {'X-Test': '1'},
      );
      await controller.loadUrl('https://example.org');
      await controller.reload();
      await controller.stopLoading();
      await controller.goBack();
      await controller.goForward();
      final jsResult = await controller.evaluateJavascript('1 + 1');
      await controller.setUserAgent('CustomUA/1.0');
      await controller.setProfileContext('work', incognito: true);
      await controller.findAllAsync('rogue');
      await controller.findNext(forward: false);
      await controller.clearMatches();
      await controller.printPage(jobName: 'My Job');
      await controller.printPage();
      for (final cmd in WebViewEditCommand.values) {
        await controller.execEditCommand(cmd);
      }
      final archivePath = await controller.saveWebArchive('/data/page.mht');
      final html = await controller.captureHtml();
      final pipEntered = await controller.enterPip();
      await controller.respondExtensionMessage(
        'req-1',
        result: const {'ok': true},
        error: null,
      );

      expect(jsResult, '"42"');
      expect(archivePath, '/tmp/page.mht');
      expect(html, '<html><body>Hello</body></html>');
      expect(pipEntered, isTrue);

      expect(recordedCalls.map((c) => c.method).toList(), <String>[
        'loadUrl',
        'loadUrl',
        'reload',
        'stopLoading',
        'goBack',
        'goForward',
        'evaluateJavascript',
        'setUserAgent',
        'setProfileContext',
        'findAllAsync',
        'findNext',
        'clearMatches',
        'printPage',
        'printPage',
        'execEditCommand',
        'execEditCommand',
        'execEditCommand',
        'execEditCommand',
        'saveWebArchive',
        'captureHtml',
        'enterPip',
        'respondExtensionMessage',
      ]);

      expect(recordedCalls[0].arguments, <String, dynamic>{
        'url': 'https://sarah-rogue.me',
        'headers': <String, String>{'X-Test': '1'},
      });
      expect(recordedCalls[1].arguments, <String, dynamic>{
        'url': 'https://example.org',
      });
      expect(recordedCalls[6].arguments, <String, dynamic>{'script': '1 + 1'});
      expect(recordedCalls[7].arguments, <String, dynamic>{
        'userAgent': 'CustomUA/1.0',
      });
      expect(recordedCalls[8].arguments, <String, dynamic>{
        'profileId': 'work',
        'incognito': true,
      });
      expect(recordedCalls[9].arguments, <String, dynamic>{'query': 'rogue'});
      expect(recordedCalls[10].arguments, <String, dynamic>{'forward': false});
      expect(recordedCalls[12].arguments, <String, dynamic>{
        'jobName': 'My Job',
      });
      expect(recordedCalls[13].arguments, isNull);
      expect(recordedCalls[14].arguments, <String, dynamic>{'command': 'cut'});
      expect(recordedCalls[15].arguments, <String, dynamic>{'command': 'copy'});
      expect(recordedCalls[16].arguments, <String, dynamic>{'command': 'paste'});
      expect(recordedCalls[17].arguments, <String, dynamic>{
        'command': 'selectAll',
      });
      expect(recordedCalls[18].arguments, <String, dynamic>{
        'filePath': '/data/page.mht',
      });
      expect(recordedCalls[21].arguments, <String, dynamic>{
        'requestId': 'req-1',
        'result': const <String, dynamic>{'ok': true},
        'error': null,
      });
    });

    test('enterPip defaults to false when native returns null and propagates PlatformException',
        () async {
      messenger.setMockMethodCallHandler(methodChannel, (call) async {
        if (call.method == 'enterPip') return null;
        if (call.method == 'evaluateJavascript') return null;
        if (call.method == 'saveWebArchive') return null;
        if (call.method == 'captureHtml') return null;
        if (call.method == 'printPage') {
          throw PlatformException(code: 'NO_ACTIVITY', message: 'No activity');
        }
        return null;
      });

      expect(await controller.enterPip(), isFalse);
      expect(await controller.evaluateJavascript('1'), isNull);
      expect(await controller.saveWebArchive('/tmp/missing.mht'), isNull);
      expect(await controller.captureHtml(), isNull);
      expect(
        () => controller.printPage(),
        throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'NO_ACTIVITY')),
      );
    });

    test('forwards respondExtensionMessage error and decodes argsJson string events',
        () async {
      messenger.setMockStreamHandler(
        eventChannel,
        MockStreamHandler.inline(onListen: (_, _) {}),
      );

      await controller.respondExtensionMessage(
        'req-err',
        result: null,
        error: 'Permission denied',
      );
      expect(recordedCalls.last.method, 'respondExtensionMessage');
      expect(recordedCalls.last.arguments, <String, dynamic>{
        'requestId': 'req-err',
        'result': null,
        'error': 'Permission denied',
      });

      final events = <WebViewEvent>[];
      final sub = controller.events.listen(events.add);
      const codec = StandardMethodCodec();
      await messenger.handlePlatformMessage(
        eventChannel.name,
        codec.encodeSuccessEnvelope(<Object?, Object?>{
          'type': 'onExtensionApiCall',
          'requestId': 'r2',
          'extensionId': 'ext2',
          'namespace': 'tabs',
          'method': 'query',
          'argsJson': '{"active":true}',
        }),
        (_) {},
      );
      await Future<void>.delayed(Duration.zero);

      expect(events, hasLength(1));
      expect(
        events.single,
        isA<ExtensionApiCallEvent>()
            .having((e) => e.args['active'], 'args.active', true),
      );
      await sub.cancel();
    });

    test('decodes all 11 WebViewEvent variants over broadcast EventChannel including nested Object maps',
        () async {
      MockStreamHandlerEventSink? eventSink;
      var cancelCount = 0;
      messenger.setMockStreamHandler(
        eventChannel,
        MockStreamHandler.inline(
          onListen: (arguments, events) {
            eventSink = events;
          },
          onCancel: (arguments) {
            cancelCount++;
            eventSink = null;
          },
        ),
      );

      final receivedA = <WebViewEvent>[];
      final receivedB = <WebViewEvent>[];
      final errors = <Object>[];
      final errorsB = <Object>[];

      final subA = controller.events.listen(
        receivedA.add,
        onError: errors.add,
      );
      final subB = controller.events.listen(
        receivedB.add,
        onError: errorsB.add,
      );

      // Pump raw StandardMethodCodec envelopes simulating Android Map<Object?, Object?>
      final rawPayloads = <Map<Object?, Object?>>[
        <Object?, Object?>{'type': 'onPageStarted', 'url': 'https://a.com'},
        <Object?, Object?>{
          'type': 'onPageFinished',
          'url': 'https://a.com',
          'title': 'Site A',
          'canGoBack': true,
          'canGoForward': false,
        },
        <Object?, Object?>{'type': 'onProgressChanged', 'progress': 80},
        <Object?, Object?>{'type': 'onTitleChanged', 'title': 'Updated'},
        <Object?, Object?>{
          'type': 'onFaviconChanged',
          'faviconUrl': 'https://a.com/favicon.ico',
          'faviconBase64': 'AAAA',
        },
        <Object?, Object?>{
          'type': 'onFindResult',
          'result': <Object?, Object?>{
            'activeMatchOrdinal': 1,
            'numberOfMatches': 3,
            'isDoneCounting': true,
          },
        },
        <Object?, Object?>{
          'type': 'onDownloadRequested',
          'url': 'https://a.com/app.apk',
          'suggestedFilename': 'app.apk',
          'mimeType': 'application/vnd.android.package-archive',
          'contentLength': 2048,
        },
        <Object?, Object?>{
          'type': 'onCwsInstallRequested',
          'extensionId': 'cjpalhdlnbpafiamejdnhcphjbkeiagm',
          'crxUrl': 'https://clients2.google.com/service/update2/crx',
          'pageUrl': 'https://chromewebstore.google.com/detail/test/cjpalhdlnbpafiamejdnhcphjbkeiagm',
        },
        <Object?, Object?>{
          'type': 'onExtensionApiCall',
          'requestId': 'r1',
          'extensionId': 'ext1',
          'namespace': 'storage',
          'method': 'get',
          'args': <Object?, Object?>{'key': 'k'},
        },
        <Object?, Object?>{'type': 'onFullscreenChanged', 'isFullscreen': true},
        <Object?, Object?>{
          'type': 'onMediaStateChanged',
          'state': <Object?, Object?>{
            'isPlaying': true,
            'hasAudio': true,
            'hasVideo': true,
            'title': 'Movie',
          },
        },
      ];

      const codec = StandardMethodCodec();
      for (final payload in rawPayloads) {
        await messenger.handlePlatformMessage(
          eventChannel.name,
          codec.encodeSuccessEnvelope(payload),
          (_) {},
        );
      }

      // Unknown event triggers ArgumentError forwarded to stream error handler
      eventSink!.success(<Object?, Object?>{'type': 'bogus'});
      eventSink!.error(code: 'NATIVE_ERR', message: 'boom', details: null);

      await Future<void>.delayed(Duration.zero);

      expect(receivedA, hasLength(11));
      expect(receivedB, hasLength(11));
      expect(receivedA[0], isA<PageStartedEvent>());
      expect(receivedA[1], isA<PageFinishedEvent>());
      expect(receivedA[2], isA<ProgressChangedEvent>());
      expect(receivedA[3], isA<TitleChangedEvent>());
      expect(receivedA[4], isA<FaviconChangedEvent>());
      expect(
        receivedA[5],
        isA<FindResultEvent>().having((e) => e.result.numberOfMatches, 'matches', 3),
      );
      expect(receivedA[6], isA<DownloadRequestedEvent>());
      expect(receivedA[7], isA<CwsInstallRequestedEvent>());
      expect(
        receivedA[8],
        isA<ExtensionApiCallEvent>().having((e) => e.args['key'], 'args.key', 'k'),
      );
      expect(receivedA[9], isA<FullscreenChangedEvent>());
      expect(
        receivedA[10],
        isA<MediaStateChangedEvent>().having((e) => e.state.title, 'title', 'Movie'),
      );

      expect(errors, hasLength(2));
      expect(errors[0], isA<ArgumentError>());
      expect(errors[1], isA<PlatformException>());
      expect(errorsB, hasLength(2));

      await subA.cancel();
      await subB.cancel();
      await Future<void>.delayed(Duration.zero);
      expect(cancelCount, 1);
    });

    test('dispose is idempotent, closes events stream, tolerates MissingPluginException, and blocks later calls',
        () async {
      messenger.setMockStreamHandler(
        eventChannel,
        MockStreamHandler.inline(onListen: (_, _) {}),
      );

      var doneCalled = false;
      final sub = controller.events.listen(
        (_) {},
        onDone: () {
          doneCalled = true;
        },
      );

      // Remove method channel handler to simulate MissingPluginException during dispose
      messenger.setMockMethodCallHandler(methodChannel, null);

      await controller.dispose();
      await controller.dispose();
      await Future<void>.delayed(Duration.zero);

      expect(doneCalled, isTrue);
      expect(() => controller.reload(), throwsStateError);
      expect(() => controller.loadUrl('https://a.com'), throwsStateError);
      expect(() => controller.enterPip(), throwsStateError);
      expect(controller.events, emitsDone);

      await sub.cancel();
    });
  });

  group('MethodChannelWebViewFactory', () {
    late List<MethodCall> platformViewCalls;

    setUp(() {
      platformViewCalls = <MethodCall>[];
      messenger.setMockMethodCallHandler(
        SystemChannels.platform_views,
        (call) async {
          platformViewCalls.add(call);
          return null;
        },
      );
    });

    tearDown(() {
      messenger.setMockMethodCallHandler(SystemChannels.platform_views, null);
    });

    testWidgets(
        'uses Hybrid Composition PlatformViewLink + AndroidViewSurface and forwards creation params',
        (tester) async {
      const factory = MethodChannelWebViewFactory();
      WebViewControllerPort? createdController;

      const params = WebViewCreationParams(
        tabId: 'tab-1',
        profileId: 'default',
        incognito: true,
        initialUrl: 'https://sarah-rogue.me',
        userAgent: kDefaultDesktopUserAgent,
        isPwa: true,
      );

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: factory.buildView(
            key: const ValueKey<String>('wv-1'),
            params: params,
            onControllerCreated: (c) {
              createdController = c;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(PlatformViewLink), findsOneWidget);
      expect(find.byType(AndroidViewSurface), findsOneWidget);
      expect(createdController, isA<MethodChannelWebViewController>());

      final createCall =
          platformViewCalls.firstWhere((c) => c.method == 'create');
      final createArgs = Map<String, dynamic>.from(createCall.arguments as Map);
      expect(createArgs['viewType'], kWebViewPlatformViewType);
      expect(createArgs['hybrid'], isTrue);
      expect(createArgs['id'], createdController!.viewId);

      final decodedParams = const StandardMessageCodec().decodeMessage(
        ByteData.sublistView(createArgs['params'] as Uint8List),
      ) as Map<Object?, Object?>;
      expect(
        Map<String, dynamic>.from(decodedParams),
        params.toCreationParams(),
      );

      // Dispose widget tree -> triggers platform_views dispose
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();

      final disposeCall =
          platformViewCalls.firstWhere((c) => c.method == 'dispose');
      final disposeArgs =
          Map<String, dynamic>.from(disposeCall.arguments as Map);
      expect(disposeArgs['id'], createdController!.viewId);
      expect(disposeArgs['hybrid'], isTrue);

      final viewChannel =
          MethodChannel(webViewMethodChannelName(createdController!.viewId));
      final viewCalls = <MethodCall>[];
      messenger.setMockMethodCallHandler(viewChannel, (call) async {
        viewCalls.add(call);
        return null;
      });
      await createdController!.dispose();
      messenger.setMockMethodCallHandler(viewChannel, null);
      expect(viewCalls.map((c) => c.method), contains('dispose'));
    });

    testWidgets('defaults to TextDirection.ltr when no Directionality ancestor exists',
        (tester) async {
      const factory = MethodChannelWebViewFactory();
      WebViewControllerPort? createdController;

      await tester.pumpWidget(
        factory.buildView(
          params: const WebViewCreationParams(
            tabId: 'tab-2',
            profileId: 'p1',
          ),
          onControllerCreated: (c) => createdController = c,
        ),
      );
      await tester.pumpAndSettle();

      final createCall =
          platformViewCalls.firstWhere((c) => c.method == 'create');
      final createArgs = Map<String, dynamic>.from(createCall.arguments as Map);
      expect(
        createArgs['direction'],
        AndroidViewController.kAndroidLayoutDirectionLtr,
      );

      await tester.runAsync(() async {
        await createdController?.dispose();
      });
    });
  });
}
