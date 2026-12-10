import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rogue_browser/src/contracts/download_port.dart';
import 'package:rogue_browser/src/contracts/extension_port.dart';
import 'package:rogue_browser/src/contracts/platform_port.dart';
import 'package:rogue_browser/src/contracts/webview_port.dart';

/// Platform/method/event channel interceptor for opaque-box E2E tests.
class ChannelMocks {
  ChannelMocks({
    required this.directories,
    this.initialLaunchParams = const InitialLaunchParams(),
  });

  final AppDirectories directories;
  final InitialLaunchParams initialLaunchParams;

  final Map<String, List<MethodCall>> recordedCalls =
      <String, List<MethodCall>>{};
  final List<MethodCall> extensionCalls = <MethodCall>[];
  final Map<String, dynamic> lastSyncedPayloadsByProfile = <String, dynamic>{};

  /// DNR rulesets put to native, by key, as their rules.
  final Map<String, List<dynamic>> _dnrRulesets = <String, List<dynamic>>{};

  /// The DNR rules each profile uses, as native last set them.
  final Map<String, List<dynamic>> dnrRulesByProfile =
      <String, List<dynamic>>{};

  /// [profileId]'s DNR rules as JSON, for `contains` checks.
  String syncedDnrJson(String profileId) =>
      jsonEncode(dnrRulesByProfile[profileId] ?? const <dynamic>[]);

  final Set<String> _registeredMethodChannels = <String>{};
  final Set<String> _registeredEventChannels = <String>{};
  final Map<String, MockStreamHandlerEventSink> _activeEventSinks =
      <String, MockStreamHandlerEventSink>{};

  int _nextPlatformViewId = 1;
  bool _installed = false;

  SafTreeSelection? nextTreeSelection = const SafTreeSelection(
    treeUri: 'content://com.android.externalstorage.documents/tree/primary%3ADownload',
    displayName: 'Download',
  );
  SafTreeSelection? persistedTreeSelection;
  String? nextSaveFileUri =
      'content://com.android.externalstorage.documents/document/picked-file';
  bool shareUrlResult = true;
  bool pinShortcutResult = true;
  bool launchPwaWindowResult = true;
  bool openInMainBrowserResult = true;
  bool enterPipResult = true;

  List<MethodCall> callsFor(String channelName) =>
      List<MethodCall>.unmodifiable(
        recordedCalls[channelName] ?? const <MethodCall>[],
      );

  void clearCalls() {
    recordedCalls.clear();
    extensionCalls.clear();
    lastSyncedPayloadsByProfile.clear();
    dnrRulesByProfile.clear();
  }

  void install() {
    if (_installed) return;
    _installed = true;

    _registerMethodChannel(kDownloadsMethodChannel, _handleDownloadsMethodCall);
    _registerEventChannel(kDownloadsEventChannel);

    _registerMethodChannel(kPlatformMethodChannel, _handlePlatformMethodCall);

    _registerMethodChannel(
      kExtensionsMethodChannel,
      _handleExtensionsMethodCall,
    );

    _registerMethodChannel(
      kWebViewPlatformViewType,
      _handleGenericWebViewCreationCall,
    );

    _registerMethodChannel(
      SystemChannels.platform_views.name,
      _handlePlatformViewsCall,
    );

    for (var id = 0; id <= 32; id++) {
      registerWebViewChannels(id);
    }
  }

  void registerWebViewChannels(int viewId) {
    final methodChannel = webViewMethodChannelName(viewId);
    final eventChannel = webViewEventChannelName(viewId);

    if (!_registeredMethodChannels.contains(methodChannel)) {
      _registerMethodChannel(methodChannel, (call) async {
        switch (call.method) {
          case 'enterPip':
            return enterPipResult;
          case 'captureHtml':
            return '<!DOCTYPE html><html><body>Rogue Captured</body></html>';
          case 'saveWebArchive':
            final args = call.arguments;
            if (args is Map) {
              return args['filePath'] as String?;
            }
            return null;
          default:
            return null;
        }
      });
    }

    if (!_registeredEventChannels.contains(eventChannel)) {
      _registerEventChannel(eventChannel);
    }
  }

  void emitDownloadEvent(Map<String, dynamic> eventMap) {
    _activeEventSinks[kDownloadsEventChannel]?.success(eventMap);
  }

  void emitWebViewEvent(int viewId, Map<String, dynamic> eventMap) {
    _activeEventSinks[webViewEventChannelName(viewId)]?.success(eventMap);
  }

  void uninstall() {
    if (!_installed) return;
    _installed = false;

    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final name in _registeredMethodChannels) {
      messenger.setMockMethodCallHandler(MethodChannel(name), null);
    }
    for (final name in _registeredEventChannels) {
      messenger.setMockStreamHandler(EventChannel(name), null);
    }
    _registeredMethodChannels.clear();
    _registeredEventChannels.clear();
    _activeEventSinks.clear();
  }

  void _record(String channel, MethodCall call) {
    recordedCalls.putIfAbsent(channel, () => <MethodCall>[]).add(call);
  }

  void _registerMethodChannel(
    String name,
    Future<dynamic>? Function(MethodCall call) handler,
  ) {
    _registeredMethodChannels.add(name);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(MethodChannel(name), (call) async {
          _record(name, call);
          return handler(call);
        });
  }

  void _registerEventChannel(String name) {
    _registeredEventChannels.add(name);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(
          EventChannel(name),
          MockStreamHandler.inline(
            onListen: (arguments, events) {
              _activeEventSinks[name] = events;
            },
            onCancel: (arguments) {
              _activeEventSinks.remove(name);
            },
          ),
        );
  }

  Future<dynamic> _handleDownloadsMethodCall(MethodCall call) async {
    final args = call.arguments is Map
        ? Map<String, dynamic>.from(call.arguments as Map)
        : const <String, dynamic>{};
    switch (call.method) {
      case 'pickDownloadTreeUri':
        if (nextTreeSelection != null) {
          persistedTreeSelection = nextTreeSelection;
        }
        return nextTreeSelection?.toJson();
      case 'getPersistedTreeUri':
        return persistedTreeSelection?.toJson();
      case 'pickSaveFileUri':
        return nextSaveFileUri;
      case 'startDownload':
        final fileName = args['fileName'] as String? ?? 'download.bin';
        final targetFileUri = args['targetFileUri'] as String?;
        final treeUri = args['treeUri'] as String?;
        return <String, dynamic>{
          'id': args['downloadId'] ?? 'dl_1',
          'profileId': args['profileId'] ?? 'default',
          'url': args['url'] ?? '',
          'fileName': fileName,
          'mimeType': args['mimeType'] ?? 'application/octet-stream',
          'targetUri':
              targetFileUri ??
              (treeUri != null
                  ? '$treeUri/$fileName'
                  : 'content://rogue/saf/$fileName'),
          'bytesReceived': 0,
          'status': 'inProgress',
          'startedAt': DateTime.now().toUtc().toIso8601String(),
        };
      case 'cancelDownload':
        return null;
      case 'saveLocalFileToSaf':
      case 'saveBytesToSaf':
        final fileName = args['fileName'] as String? ?? 'saved.bin';
        final targetFileUri = args['targetFileUri'] as String?;
        final treeUri = args['treeUri'] as String?;
        return targetFileUri ??
            (treeUri != null
                ? '$treeUri/$fileName'
                : 'content://rogue/saf/$fileName');
      case 'openUri':
        return true;
      default:
        return null;
    }
  }

  Future<dynamic> _handlePlatformMethodCall(MethodCall call) async {
    switch (call.method) {
      case 'getAppDirectories':
        return directories.toJson();
      case 'shareUrl':
        return shareUrlResult;
      case 'pinShortcut':
        return pinShortcutResult;
      case 'launchPwaWindow':
        return launchPwaWindowResult;
      case 'openInMainBrowser':
        return openInMainBrowserResult;
      case 'getInitialLaunchParams':
        return initialLaunchParams.toJson();
      case 'setFullscreen':
      case 'copyToClipboard':
        return null;
      default:
        return null;
    }
  }

  Future<dynamic> _handleExtensionsMethodCall(MethodCall call) async {
    extensionCalls.add(call);
    if (call.method == 'syncProfileExtensions' && call.arguments is Map) {
      final map = Map<String, dynamic>.from(call.arguments as Map);
      final profileId = map['profileId']?.toString() ?? 'default';
      lastSyncedPayloadsByProfile[profileId] = map;
    }
    // Native's DNR ruleset cache, as ExtensionBridgeChannel keeps it.
    if (call.method == 'putDnrRulesets' && call.arguments is Map) {
      for (final r in (call.arguments as Map)['rulesets'] as List) {
        _dnrRulesets[(r as Map)['key'] as String] =
            jsonDecode(utf8.decode(r['rulesJson'] as List<int>))
                as List<dynamic>;
      }
    }
    if (call.method == 'setProfileDnrRulesets' && call.arguments is Map) {
      final keys = ((call.arguments as Map)['keys'] as List).cast<String>();
      dnrRulesByProfile['${(call.arguments as Map)['profileId']}'] = <dynamic>[
        for (final k in keys) ...?_dnrRulesets[k],
      ];
      return <String>[
        for (final k in keys)
          if (!_dnrRulesets.containsKey(k)) k,
      ];
    }
    return null;
  }

  Future<dynamic> _handleGenericWebViewCreationCall(MethodCall call) async {
    if (call.method == 'create') {
      final viewId = _nextPlatformViewId++;
      registerWebViewChannels(viewId);
      return viewId;
    }
    return null;
  }

  Future<dynamic> _handlePlatformViewsCall(MethodCall call) async {
    if (call.method == 'create') {
      final args = call.arguments;
      final viewId = (args is Map && args['id'] is int)
          ? args['id'] as int
          : _nextPlatformViewId++;
      registerWebViewChannels(viewId);
      return viewId;
    }
    return null;
  }
}
