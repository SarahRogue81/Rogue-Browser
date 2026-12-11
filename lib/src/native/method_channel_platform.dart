import 'package:flutter/services.dart';

import '../contracts/models.dart';
import '../contracts/platform_port.dart';

class MethodChannelPlatformIntegration implements PlatformIntegrationPort {
  MethodChannelPlatformIntegration({
    BinaryMessenger? binaryMessenger,
  }) : _methodChannel = MethodChannel(
          kPlatformMethodChannel,
          const StandardMethodCodec(),
          binaryMessenger,
        );

  final MethodChannel _methodChannel;

  @override
  Future<AppDirectories> getAppDirectories() async {
    final raw = await _methodChannel.invokeMapMethod<Object?, Object?>(
      'getAppDirectories',
    );
    if (raw == null) {
      throw PlatformException(
        code: 'INVALID_RESPONSE',
        message: 'getAppDirectories returned null',
      );
    }
    return AppDirectories.fromJson(Map<String, dynamic>.from(raw));
  }

  @override
  Future<bool> shareUrl({required String url, String? title}) async {
    return (await _methodChannel.invokeMethod<bool>(
          'shareUrl',
          <String, dynamic>{
            'url': url,
            'title': ?title,
          },
        )) ??
        false;
  }

  @override
  Future<bool> pinShortcut({
    required String id,
    required String label,
    required String url,
    required String profileId,
    bool openAsWindow = false,
    Uint8List? iconPngBytes,
  }) async {
    return (await _methodChannel.invokeMethod<bool>(
          'pinShortcut',
          <String, dynamic>{
            'id': id,
            'label': label,
            'url': url,
            'profileId': profileId,
            'openAsWindow': openAsWindow,
            'iconPngBytes': ?iconPngBytes,
          },
        )) ??
        false;
  }

  @override
  Future<bool> launchPwaWindow(PwaApp app) async {
    return (await _methodChannel.invokeMethod<bool>(
          'launchPwaWindow',
          app.toJson(),
        )) ??
        false;
  }

  @override
  Future<bool> openInMainBrowser({
    required String url,
    String? profileId,
  }) async {
    return (await _methodChannel.invokeMethod<bool>(
          'openInMainBrowser',
          <String, dynamic>{
            'url': url,
            'profileId': ?profileId,
          },
        )) ??
        false;
  }

  @override
  Future<InitialLaunchParams> getInitialLaunchParams() async {
    final raw = await _methodChannel.invokeMapMethod<Object?, Object?>(
      'getInitialLaunchParams',
    );
    if (raw == null) {
      return const InitialLaunchParams();
    }
    return InitialLaunchParams.fromJson(Map<String, dynamic>.from(raw));
  }

  @override
  Future<void> setFullscreen(bool enabled) {
    return _methodChannel.invokeMethod<void>(
      'setFullscreen',
      <String, dynamic>{'enabled': enabled},
    );
  }

  @override
  Future<void> copyToClipboard(String text) {
    return Clipboard.setData(ClipboardData(text: text));
  }

  @override
  Future<bool> copyImageToClipboard(
    Uint8List png, {
    String fileName = 'image.png',
  }) async {
    return (await _methodChannel.invokeMethod<bool>(
          'copyImageToClipboard',
          <String, dynamic>{'png': png, 'fileName': fileName},
        )) ??
        false;
  }

  @override
  Future<bool> openCastSettings() async {
    return (await _methodChannel.invokeMethod<bool>('openCastSettings')) ??
        false;
  }
}
