import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rogue_browser/src/contracts/models.dart';
import 'package:rogue_browser/src/contracts/platform_port.dart';
import 'package:rogue_browser/src/native/method_channel_platform.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  group('MethodChannelPlatformIntegration', () {
    const channel = MethodChannel(kPlatformMethodChannel);
    late MethodChannelPlatformIntegration platform;
    late List<MethodCall> platformCalls;
    late List<MethodCall> systemCalls;

    setUp(() {
      platformCalls = <MethodCall>[];
      systemCalls = <MethodCall>[];
      platform = MethodChannelPlatformIntegration();

      messenger.setMockMethodCallHandler(channel, (call) async {
        platformCalls.add(call);
        switch (call.method) {
          case 'getAppDirectories':
            return <Object?, Object?>{
              'filesDir': '/data/user/0/io.github.sarahrogue81.rogue_browser/files',
              'cacheDir': '/data/user/0/io.github.sarahrogue81.rogue_browser/cache',
              'extensionsDir': '/data/user/0/io.github.sarahrogue81.rogue_browser/files/extensions',
            };
          case 'shareUrl':
          case 'pinShortcut':
          case 'launchPwaWindow':
          case 'openInMainBrowser':
            return true;
          case 'getInitialLaunchParams':
            return <Object?, Object?>{
              'initialUrl': 'https://app.sarah-rogue.me',
              'isPwa': true,
              'pwaAppId': 'pwa-1',
              'pwaTitle': 'Example App',
              'profileId': 'default',
            };
          default:
            return null;
        }
      });

      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        systemCalls.add(call);
        return null;
      });
    });

    tearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    });

    test('invokes all 8 platform integration methods with expected arguments',
        () async {
      final dirs = await platform.getAppDirectories();
      expect(dirs.filesDir, endsWith('/files'));
      expect(dirs.cacheDir, endsWith('/cache'));
      expect(dirs.extensionsDir, endsWith('/files/extensions'));

      final shared = await platform.shareUrl(
        url: 'https://sarah-rogue.me',
        title: 'Example',
      );
      expect(shared, isTrue);

      final iconBytes = Uint8List.fromList(<int>[137, 80, 78, 71]);
      final pinned = await platform.pinShortcut(
        id: 'sc-1',
        label: 'Example App',
        url: 'https://app.sarah-rogue.me',
        profileId: 'p1',
        openAsWindow: true,
        iconPngBytes: iconBytes,
      );
      expect(pinned, isTrue);

      final pwa = PwaApp(
        id: 'pwa-1',
        profileId: 'default',
        name: 'Example App',
        startUrl: 'https://app.sarah-rogue.me',
        scopeUrl: 'https://app.sarah-rogue.me/',
        installedAt: DateTime.utc(2026, 11, 30, 19, 0, 0),
      );
      expect(await platform.launchPwaWindow(pwa), isTrue);

      expect(
        await platform.openInMainBrowser(
          url: 'https://sarah-rogue.me',
          profileId: 'p1',
        ),
        isTrue,
      );

      final launchParams = await platform.getInitialLaunchParams();
      expect(launchParams.isPwa, isTrue);
      expect(launchParams.pwaAppId, 'pwa-1');
      expect(launchParams.pwaTitle, 'Example App');
      expect(launchParams.initialUrl, 'https://app.sarah-rogue.me');
      expect(launchParams.profileId, 'default');

      await platform.setFullscreen(true);
      await platform.copyToClipboard('https://copied.sarah-rogue.me');

      expect(platformCalls.map((c) => c.method).toList(), <String>[
        'getAppDirectories',
        'shareUrl',
        'pinShortcut',
        'launchPwaWindow',
        'openInMainBrowser',
        'getInitialLaunchParams',
        'setFullscreen',
      ]);

      expect(platformCalls[2].arguments, <String, dynamic>{
        'id': 'sc-1',
        'label': 'Example App',
        'url': 'https://app.sarah-rogue.me',
        'profileId': 'p1',
        'openAsWindow': true,
        'iconPngBytes': iconBytes,
      });
      expect(platformCalls[3].arguments, pwa.toJson());
      expect(platformCalls[6].arguments, <String, dynamic>{'enabled': true});

      expect(systemCalls, hasLength(1));
      expect(systemCalls.first.method, 'Clipboard.setData');
      expect(systemCalls.first.arguments, <String, dynamic>{
        'text': 'https://copied.sarah-rogue.me',
      });
    });

    test('handles null responses safely and throws on null getAppDirectories',
        () async {
      platformCalls.clear();
      messenger.setMockMethodCallHandler(channel, (call) async {
        platformCalls.add(call);
        return null;
      });

      expect(
        () => platform.getAppDirectories(),
        throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'INVALID_RESPONSE')),
      );
      expect(await platform.shareUrl(url: 'https://a.com'), isFalse);
      expect(
        await platform.pinShortcut(
          id: 'id',
          label: 'lbl',
          url: 'https://a.com',
          profileId: 'default',
        ),
        isFalse,
      );
      expect(await platform.openInMainBrowser(url: 'https://a.com'), isFalse);
      expect(await platform.getInitialLaunchParams(), const InitialLaunchParams());

      // Verify optional arguments are omitted when null/default
      expect(platformCalls[1].arguments, <String, dynamic>{
        'url': 'https://a.com',
      });
      expect(platformCalls[2].arguments, <String, dynamic>{
        'id': 'id',
        'label': 'lbl',
        'url': 'https://a.com',
        'profileId': 'default',
        'openAsWindow': false,
      });
      expect(platformCalls[3].arguments, <String, dynamic>{
        'url': 'https://a.com',
      });

      await platform.setFullscreen(false);
      expect(platformCalls.last.arguments, <String, dynamic>{'enabled': false});
    });

    test('propagates PlatformException from native platform channel', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        throw PlatformException(code: 'NATIVE_FAIL', message: 'Failed');
      });

      expect(
        () => platform.getAppDirectories(),
        throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'NATIVE_FAIL')),
      );
    });
  });
}
