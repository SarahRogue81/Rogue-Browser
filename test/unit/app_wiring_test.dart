import 'dart:convert';
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rogue_browser/main.dart';
import 'package:rogue_browser/src/contracts/download_port.dart';
import 'package:rogue_browser/src/contracts/models.dart';
import 'package:rogue_browser/src/contracts/webview_port.dart';
import 'package:rogue_browser/src/state/tab_manager.dart';

class _FakeTabWebViewController implements WebViewControllerPort {
  _FakeTabWebViewController(this.viewId);

  @override
  final int viewId;
  final StreamController<WebViewEvent> _events =
      StreamController<WebViewEvent>.broadcast();

  final List<String> loadedUrls = <String>[];
  final List<String> evaluatedScripts = <String>[];
  String? nextEvalResult;

  @override
  Stream<WebViewEvent> get events => _events.stream;

  @override
  Future<void> loadUrl(String url, {Map<String, String>? headers}) async {
    loadedUrls.add(url);
  }

  @override
  Future<String?> evaluateJavascript(String script) async {
    evaluatedScripts.add(script);
    return nextEvalResult;
  }

  @override
  Future<void> reload() async {}

  @override
  Future<void> stopLoading() async {}

  @override
  Future<void> goBack() async {}

  @override
  Future<void> goForward() async {}

  @override
  Future<void> setUserAgent(String userAgent) async {}

  @override
  Future<void> setProfileContext(
    String profileId, {
    bool incognito = false,
  }) async {}

  @override
  Future<void> findAllAsync(String query) async {}

  @override
  Future<void> findNext({bool forward = true}) async {}

  @override
  Future<void> clearMatches() async {}

  @override
  Future<void> restorePageMenuSelection() async {}

  @override
  Future<bool> keepSelectionForMenu() async => false;

  @override
  Future<void> sendEditKey(PageEditKey key) async {}

  @override
  Future<Uint8List?> captureVisibleTab() async => null;

  @override
  Future<void> focusPage() async {}

  @override
  Future<void> setMutedSites(List<String> sites) async {}

  @override
  Future<void> reloadBypassingCache() async {}

  @override
  Future<void> printPage({String? jobName}) async {}

  @override
  Future<void> execEditCommand(WebViewEditCommand command) async {}

  @override
  Future<String?> saveWebArchive(String filePath) async => null;

  @override
  Future<String?> captureHtml() async => null;

  @override
  Future<bool> enterPip() async => false;

  @override
  Future<String?> dispatchExtensionMessage(
    String extensionId,
    String messageJson,
  ) async {
    evaluatedScripts.add(
      'dispatchExtensionMessage(${jsonEncode(extensionId)}, $messageJson)',
    );
    return nextEvalResult;
  }

  @override
  Future<void> injectExtensionCss({
    required String extensionId,
    List<String> files = const <String>[],
    String? css,
    String origin = 'AUTHOR',
    bool remove = false,
  }) async {}

  @override
  Future<String?> executeExtensionScript({
    required String extensionId,
    List<String> files = const <String>[],
    String? func,
    String argsJson = '[]',
    String world = 'ISOLATED',
  }) async => 'null';

  @override
  Future<void> respondHttpAuth(
    String requestId, {
    String? username,
    String? password,
  }) async {}

  @override
  Future<void> respondCwsCall(
    String requestId, {
    Object? result,
    String? error,
  }) async {}

  @override
  Future<void> respondExtensionMessage(
    String requestId, {
    dynamic result,
    String? error,
  }) async {}

  @override
  Future<void> dispose() async {
    await _events.close();
  }
}

class _ThrowingDownloadPlatformPort implements DownloadPlatformPort {
  final StreamController<DownloadPlatformEvent> _controller =
      StreamController<DownloadPlatformEvent>.broadcast();

  bool throwMissingOnGetPersisted = true;
  bool throwMissingOnDispose = true;

  void emitMissingPluginError() {
    _controller.addError(MissingPluginException('missing downloads channel'));
  }

  void emitEvent(DownloadPlatformEvent event) {
    _controller.add(event);
  }

  @override
  Stream<DownloadPlatformEvent> get events => _controller.stream;

  @override
  Future<SafTreeSelection?> getPersistedTreeUri() async {
    if (throwMissingOnGetPersisted) {
      throw MissingPluginException('missing getPersistedTreeUri');
    }
    return const SafTreeSelection(
      treeUri: 'content://tree/downloads',
      displayName: 'Downloads',
    );
  }

  @override
  Future<SafTreeSelection?> pickDownloadTreeUri() async => null;

  @override
  Future<String?> pickSaveFileUri({
    required String suggestedFileName,
    required String mimeType,
  }) async => null;

  @override
  Future<DownloadItem> startDownload({
    required String downloadId,
    required String profileId,
    required String url,
    required String fileName,
    required String mimeType,
    String? treeUri,
    String? targetFileUri,
    Map<String, String>? headers,
  }) async {
    return DownloadItem(
      id: downloadId,
      profileId: profileId,
      url: url,
      fileName: fileName,
      mimeType: mimeType,
      status: DownloadStatus.pending,
      startedAt: DateTime.now().toUtc(),
    );
  }

  @override
  Future<void> cancelDownload(String downloadId) async {}

  @override
  Future<String?> saveLocalFileToSaf({
    required String localPath,
    required String fileName,
    required String mimeType,
    String? treeUri,
    String? targetFileUri,
  }) async => null;

  @override
  Future<String?> saveBytesToSaf({
    required Uint8List bytes,
    required String fileName,
    required String mimeType,
    String? treeUri,
    String? targetFileUri,
  }) async => null;

  @override
  Future<bool> openUri(String uri) async => true;

  Future<void> dispose() async {
    await _controller.close();
    if (throwMissingOnDispose) {
      throw MissingPluginException('missing dispose');
    }
  }
}

void main() {
  group('TabManagerExtensionDelegate', () {
    late TabManager tabManager;
    late Map<String, _FakeTabWebViewController> controllers;
    late TabManagerExtensionDelegate delegate;

    setUp(() {
      tabManager = TabManager(initialProfileId: 'default');
      controllers = <String, _FakeTabWebViewController>{};
      delegate = TabManagerExtensionDelegate(
        tabManager: tabManager,
        controllerLookup: (tabId) => controllers[tabId],
        searchEngineUrlLookup: () => 'https://www.google.com/search?q={query}',
      );
    });

    tearDown(() async {
      for (final c in controllers.values) {
        await c.dispose();
      }
      tabManager.dispose();
    });

    test(
      'assigns deterministic positive integer IDs and serializes full tab shape',
      () async {
        final t1 = tabManager.createTab(
          url: 'https://sarah-rogue.me',
          title: 'Example',
          profileId: 'default',
        );
        final t2 = tabManager.createTab(
          url: 'https://dart.dev',
          title: 'Dart',
          isPinned: true,
          profileId: 'default',
        );

        final id1First = delegate.idForTab(t1.id);
        final id1Second = delegate.idForTab(t1.id);
        final id2 = delegate.idForTab(t2.id);

        expect(id1First, greaterThanOrEqualTo(1));
        expect(id1Second, equals(id1First));
        expect(id2, greaterThanOrEqualTo(1));
        expect(id2, isNot(equals(id1First)));

        final allTabs = await delegate.queryTabs('default', const {});
        expect(allTabs, hasLength(2));
        expect(allTabs.first['id'], equals(id2));
        expect(allTabs.first['index'], equals(0));
        expect(allTabs.first['pinned'], isTrue);
        expect(allTabs.first['windowId'], equals(1));
        expect(allTabs.first['profileId'], equals('default'));
        expect(allTabs.first['status'], equals('complete'));
      },
    );

    test(
      'queryTabs filters by active, pinned, incognito, status, index, currentWindow, and url match patterns',
      () async {
        final t1 = tabManager.createTab(
          url: 'https://docs.sarah-rogue.me/guide',
          title: 'Docs',
          profileId: 'default',
        );
        final t2 = tabManager.createTab(
          url: 'https://news.ycombinator.com/',
          title: 'HN',
          isPinned: true,
          isIncognito: true,
          profileId: 'default',
        );
        tabManager.selectTab(t1.id);

        final activeOnly = await delegate.queryTabs('default', const {
          'active': true,
          'currentWindow': true,
        });
        expect(activeOnly, hasLength(1));
        expect(activeOnly.single['id'], equals(delegate.idForTab(t1.id)));

        final pinnedIncognito = await delegate.queryTabs('default', const {
          'pinned': true,
          'incognito': true,
        });
        expect(pinnedIncognito, hasLength(1));
        expect(
          pinnedIncognito.single['id'],
          equals(delegate.idForTab(t2.id)),
        );

        final patternMatch = await delegate.queryTabs('default', const {
          'url': 'https://*.sarah-rogue.me/*',
        });
        expect(patternMatch, hasLength(1));
        expect(patternMatch.single['url'], equals('https://docs.sarah-rogue.me/guide'));

        final listPatternMatch = await delegate.queryTabs('default', const {
          'url': <String>['https://invalid.test/*', 'https://news.ycombinator.com/*'],
        });
        expect(listPatternMatch, hasLength(1));
        expect(listPatternMatch.single['title'], equals('HN'));

        final nonCurrentWindow = await delegate.queryTabs('default', const {
          'currentWindow': false,
        });
        expect(nonCurrentWindow, isEmpty);

        // Isolated profile returns no tabs from default.
        expect(await delegate.queryTabs('work', const {}), isEmpty);
      },
    );

    test(
      'createTab normalizes chrome:// URLs and updateTab propagates loadUrl, active, and pinned',
      () async {
        final created = await delegate.createTab('default', const {
          'url': 'chrome://settings/downloads',
          'pinned': false,
          'active': true,
        });
        expect(created['url'], equals('rb://settings/downloads'));

        final tab = tabManager.activeTab!;
        final controller = _FakeTabWebViewController(10);
        controllers[tab.id] = controller;

        final updatedWeb = await delegate.updateTab(
          'default',
          created['id'] as int,
          const {'url': 'https://flutter.dev', 'pinned': true},
        );
        expect(updatedWeb, isNotNull);
        expect(updatedWeb!['url'], equals('https://flutter.dev'));
        expect(updatedWeb['pinned'], isTrue);
        expect(controller.loadedUrls, equals(<String>['https://flutter.dev']));

        // Internal rb:// update updates tab state without invoking loadUrl.
        final updatedInternal = await delegate.updateTab(
          'default',
          null,
          const {'url': 'chrome://extensions'},
        );
        expect(updatedInternal!['url'], equals('rb://extensions'));
        expect(controller.loadedUrls, hasLength(1));

        // Missing or cross-profile tab returns null.
        expect(
          await delegate.updateTab('default', 99999, const {'pinned': true}),
          isNull,
        );
        expect(
          await delegate.updateTab(
            'other_profile',
            created['id'] as int,
            const {'pinned': false},
          ),
          isNull,
        );
      },
    );

    test(
      'getCurrentTab and sendTabMessage dispatch through dispatchExtensionMessage with JSON payloads',
      () async {
        expect(await delegate.getCurrentTab('default'), isNull);

        final created = await delegate.createTab('default', const {
          'url': 'https://sarah-rogue.me',
        });
        final tabIdInt = created['id'] as int;
        final browserTab = tabManager.activeTab!;
        final controller = _FakeTabWebViewController(22)
          ..nextEvalResult = '{"ok":true,"count":2}';
        controllers[browserTab.id] = controller;

        final current = await delegate.getCurrentTab('default');
        expect(current, isNotNull);
        expect(current!['id'], equals(tabIdInt));

        final response = await delegate.sendTabMessage(
          'default',
          tabIdInt,
          const {'greeting': 'hello', 'items': <int>[1, 2]},
          'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
        );
        expect(response, equals(<String, dynamic>{'ok': true, 'count': 2}));
        expect(controller.evaluatedScripts, hasLength(1));
        expect(
          controller.evaluatedScripts.single,
          startsWith('dispatchExtensionMessage('),
        );
        expect(
          controller.evaluatedScripts.single,
          contains('"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"'),
        );
        expect(
          controller.evaluatedScripts.single,
          contains('{"greeting":"hello","items":[1,2]}'),
        );

        // Non-JSON string falls back to raw string; 'null' returns null.
        controller.nextEvalResult = 'plain-ack';
        expect(
          await delegate.sendTabMessage(
            'default',
            tabIdInt,
            'ping',
            'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
          ),
          equals('plain-ack'),
        );

        controller.nextEvalResult = 'null';
        expect(
          await delegate.sendTabMessage(
            'default',
            tabIdInt,
            'ping',
            'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
          ),
          isNull,
        );
      },
    );
  });

  group('ResilientDownloadPlatformPort', () {
    test(
      'absorbs MissingPluginException on getPersistedTreeUri, events, and dispose while forwarding real data',
      () async {
        final inner = _ThrowingDownloadPlatformPort();
        final port = ResilientDownloadPlatformPort(
          inner,
          onDispose: inner.dispose,
        );

        // 1. MissingPluginException on getPersistedTreeUri -> null
        expect(await port.getPersistedTreeUri(), isNull);

        // 2. Real SafTreeSelection passes through when available
        inner.throwMissingOnGetPersisted = false;
        final selection = await port.getPersistedTreeUri();
        expect(selection?.treeUri, equals('content://tree/downloads'));

        // 3. Events stream absorbs MissingPluginException and forwards real events
        final received = <DownloadPlatformEvent>[];
        final errors = <Object>[];
        final sub = port.events.listen(received.add, onError: errors.add);

        inner.emitMissingPluginError();
        inner.emitEvent(
          const DownloadProgressEvent(
            downloadId: 'dl_1',
            bytesReceived: 512,
            totalBytes: 1024,
          ),
        );
        await Future<void>.delayed(Duration.zero);

        expect(errors, isEmpty);
        expect(received, hasLength(1));
        expect(received.single, isA<DownloadProgressEvent>());
        expect((received.single as DownloadProgressEvent).bytesReceived, 512);

        await sub.cancel();

        // 4. dispose swallows MissingPluginException without throwing
        await expectLater(port.dispose(), completes);
      },
    );
  });
}
