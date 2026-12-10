import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rogue_browser/src/contracts/download_port.dart';
import 'package:rogue_browser/src/contracts/models.dart';
import 'package:rogue_browser/src/native/method_channel_downloads.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  group('MethodChannelDownloadPlatform', () {
    const methodChannel = MethodChannel(kDownloadsMethodChannel);
    const eventChannel = EventChannel(kDownloadsEventChannel);

    late MethodChannelDownloadPlatform platform;
    late List<MethodCall> recordedCalls;

    setUp(() {
      recordedCalls = <MethodCall>[];
      platform = MethodChannelDownloadPlatform();

      messenger.setMockMethodCallHandler(methodChannel, (call) async {
        recordedCalls.add(call);
        switch (call.method) {
          case 'pickDownloadTreeUri':
            return <Object?, Object?>{
              'treeUri': 'content://com.android.externalstorage/tree/primary%3ADownloads',
              'displayName': 'Downloads',
            };
          case 'getPersistedTreeUri':
            return <Object?, Object?>{
              'treeUri': 'content://com.android.externalstorage/tree/primary%3ADownloads',
              'displayName': 'Downloads',
            };
          case 'pickSaveFileUri':
            return 'content://com.android.externalstorage/document/primary%3Apage.mht';
          case 'startDownload':
            final args = Map<String, dynamic>.from(call.arguments as Map);
            return <Object?, Object?>{
              'id': args['downloadId'],
              'profileId': args['profileId'],
              'url': args['url'],
              'fileName': args['fileName'],
              'mimeType': args['mimeType'],
              'targetUri': args['targetFileUri'],
              'bytesReceived': 0,
              'totalBytes': null,
              'status': 'inProgress',
              'errorMessage': null,
              'startedAt': '2026-11-30T19:00:00Z',
              'completedAt': null,
            };
          case 'saveLocalFileToSaf':
            return 'content://doc/local-saved';
          case 'saveBytesToSaf':
            return 'content://doc/bytes-saved';
          case 'openUri':
            return true;
          default:
            return null;
        }
      });
    });

    tearDown(() async {
      messenger.setMockMethodCallHandler(methodChannel, null);
      messenger.setMockStreamHandler(eventChannel, null);
      await platform.dispose();
    });

    test('handles all 8 SAF and download methods cleanly', () async {
      final picked = await platform.pickDownloadTreeUri();
      expect(
        picked,
        const SafTreeSelection(
          treeUri: 'content://com.android.externalstorage/tree/primary%3ADownloads',
          displayName: 'Downloads',
        ),
      );

      final persisted = await platform.getPersistedTreeUri();
      expect(persisted?.displayName, 'Downloads');

      final saveUri = await platform.pickSaveFileUri(
        suggestedFileName: 'page.mht',
        mimeType: 'multipart/related',
      );
      expect(saveUri, contains('page.mht'));

      final item = await platform.startDownload(
        downloadId: 'dl-1',
        profileId: 'default',
        url: 'https://sarah-rogue.me/archive.zip',
        fileName: 'archive.zip',
        mimeType: 'application/zip',
        treeUri: picked!.treeUri,
        headers: const {'Authorization': 'Bearer tok'},
      );
      expect(item.id, 'dl-1');
      expect(item.status, DownloadStatus.inProgress);
      expect(item.fileName, 'archive.zip');

      await platform.cancelDownload('dl-1');

      final localUri = await platform.saveLocalFileToSaf(
        localPath: '/data/cache/page.mht',
        fileName: 'page.mht',
        mimeType: 'multipart/related',
        targetFileUri: saveUri,
      );
      expect(localUri, 'content://doc/local-saved');

      final bytes = Uint8List.fromList(<int>[1, 2, 3, 4]);
      final bytesUri = await platform.saveBytesToSaf(
        bytes: bytes,
        fileName: 'page.html',
        mimeType: 'text/html',
        treeUri: picked.treeUri,
      );
      expect(bytesUri, 'content://doc/bytes-saved');

      final saveBytesCall =
          recordedCalls.firstWhere((c) => c.method == 'saveBytesToSaf');
      final saveBytesArgs =
          Map<String, dynamic>.from(saveBytesCall.arguments as Map);
      expect(saveBytesArgs['bytes'], bytes);

      final opened = await platform.openUri(bytesUri!);
      expect(opened, isTrue);
    });

    test('handles null picker responses and throws PlatformException on null startDownload',
        () async {
      messenger.setMockMethodCallHandler(methodChannel, (call) async => null);

      expect(await platform.pickDownloadTreeUri(), isNull);
      expect(await platform.getPersistedTreeUri(), isNull);
      expect(
        await platform.pickSaveFileUri(
          suggestedFileName: 'a.txt',
          mimeType: 'text/plain',
        ),
        isNull,
      );
      expect(await platform.openUri('content://doc/1'), isFalse);

      expect(
        () => platform.startDownload(
          downloadId: 'dl-2',
          profileId: 'default',
          url: 'https://sarah-rogue.me/a.bin',
          fileName: 'a.bin',
          mimeType: 'application/octet-stream',
        ),
        throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'INVALID_RESPONSE')),
      );
    });

    test('decodes onProgress, onCompleted, and onFailed events over EventChannel',
        () async {
      MockStreamHandlerEventSink? eventSink;
      messenger.setMockStreamHandler(
        eventChannel,
        MockStreamHandler.inline(
          onListen: (_, events) {
            eventSink = events;
          },
          onCancel: (_) {
            eventSink = null;
          },
        ),
      );

      final events = <DownloadPlatformEvent>[];
      final errors = <Object>[];
      final sub = platform.events.listen(events.add, onError: errors.add);

      const codec = StandardMethodCodec();
      await messenger.handlePlatformMessage(
        eventChannel.name,
        codec.encodeSuccessEnvelope(<Object?, Object?>{
          'type': 'onProgress',
          'downloadId': 'dl-1',
          'bytesReceived': 512,
          'totalBytes': 1024,
        }),
        (_) {},
      );
      await messenger.handlePlatformMessage(
        eventChannel.name,
        codec.encodeSuccessEnvelope(<Object?, Object?>{
          'type': 'onCompleted',
          'downloadId': 'dl-1',
          'targetUri': 'content://doc/dl-1',
          'fileName': 'archive.zip',
          'totalBytes': 1024,
        }),
        (_) {},
      );
      await messenger.handlePlatformMessage(
        eventChannel.name,
        codec.encodeSuccessEnvelope(<Object?, Object?>{
          'type': 'onFailed',
          'downloadId': 'dl-2',
          'errorMessage': 'Timeout',
        }),
        (_) {},
      );

      eventSink!.error(code: 'IO_ERR', message: 'Disk full', details: null);
      await Future<void>.delayed(Duration.zero);

      expect(events, hasLength(3));
      expect(
        events[0],
        isA<DownloadProgressEvent>()
            .having((e) => e.bytesReceived, 'bytesReceived', 512)
            .having((e) => e.totalBytes, 'totalBytes', 1024),
      );
      expect(
        events[1],
        isA<DownloadCompletedEvent>()
            .having((e) => e.targetUri, 'targetUri', 'content://doc/dl-1'),
      );
      expect(
        events[2],
        isA<DownloadFailedEvent>()
            .having((e) => e.errorMessage, 'errorMessage', 'Timeout'),
      );
      expect(errors, hasLength(1));
      expect(errors.first, isA<PlatformException>());

      await sub.cancel();
    });

    test('forwards ArgumentError on unknown event and closes stream on dispose',
        () async {
      MockStreamHandlerEventSink? eventSink;
      messenger.setMockStreamHandler(
        eventChannel,
        MockStreamHandler.inline(
          onListen: (_, events) {
            eventSink = events;
          },
          onCancel: (_) {
            eventSink = null;
          },
        ),
      );

      final errors = <Object>[];
      var done = false;
      final sub = platform.events.listen(
        (_) {},
        onError: errors.add,
        onDone: () => done = true,
      );

      eventSink!.success(<Object?, Object?>{'type': 'unknownEvent'});
      await Future<void>.delayed(Duration.zero);

      expect(errors, hasLength(1));
      expect(errors.single, isA<ArgumentError>());

      await platform.dispose();
      await platform.dispose();
      await Future<void>.delayed(Duration.zero);

      expect(done, isTrue);
      expect(platform.events, emitsDone);
      await sub.cancel();
    });
  });
}
