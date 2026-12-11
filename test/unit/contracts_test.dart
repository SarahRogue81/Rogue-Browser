import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rogue_browser/src/contracts/app_keys.dart';
import 'package:rogue_browser/src/contracts/download_port.dart';
import 'package:rogue_browser/src/contracts/extension_port.dart';
import 'package:rogue_browser/src/contracts/models.dart';
import 'package:rogue_browser/src/contracts/persistence_port.dart';
import 'package:rogue_browser/src/contracts/platform_port.dart';
import 'package:rogue_browser/src/contracts/webview_port.dart';

void main() {
  group('AppSettings defaults and serialization', () {
    test('defaults match Rogue Browser specification', () {
      const settings = AppSettings();
      expect(settings.askBeforeDownloading, isFalse);
      expect(settings.showDownloadsWhenDone, isTrue);
      expect(settings.desktopUserAgent, isTrue);
      expect(settings.customUserAgent, kDefaultDesktopUserAgent);
      expect(settings.customUserAgent, contains('Chrome/136.0.0.0'));
      expect(settings.defaultSearchEngineUrl, kDefaultSearchEngineUrl);
      expect(settings.defaultSearchEngineName, 'Google');
      expect(settings.themeMode, AppThemeMode.system);
      expect(settings.showBookmarksBar, isTrue);
      expect(settings.downloadTreeUri, isNull);
      expect(settings.downloadDisplayPath, isNull);
    });

    test('toJson/fromJson and copyWith round-trip including clear flags', () {
      const original = AppSettings(
        askBeforeDownloading: true,
        showDownloadsWhenDone: false,
        downloadTreeUri: 'content://tree/1',
        downloadDisplayPath: 'Downloads/Rogue',
        themeMode: AppThemeMode.dark,
        showBookmarksBar: false,
        blockThirdPartyCookies: true,
        doNotTrack: true,
        clearHistoryOnExit: true,
      );

      final roundTripped = AppSettings.fromJson(original.toJson());
      expect(roundTripped, original);
      expect(roundTripped.hashCode, original.hashCode);

      final cleared = original.copyWith(
        clearDownloadTreeUri: true,
        clearDownloadDisplayPath: true,
      );
      expect(cleared.downloadTreeUri, isNull);
      expect(cleared.downloadDisplayPath, isNull);
      expect(cleared.askBeforeDownloading, isTrue);
    });
  });

  group('Domain model serialization and equality', () {
    final now = DateTime.utc(2026, 11, 30, 19, 0, 0);

    test('UserProfile round-trip', () {
      final profile = UserProfile(
        id: 'p1',
        name: 'Work',
        avatarColorValue: 0xFF0F9D58,
        avatarIcon: 'work',
        isDefault: true,
        createdAt: now,
        settings: const AppSettings(themeMode: AppThemeMode.light),
      );
      final decoded = UserProfile.fromJson(profile.toJson());
      expect(decoded, profile);
      expect(decoded.hashCode, profile.hashCode);
      expect(decoded.copyWith(name: 'Personal').name, 'Personal');
    });

    test('BrowserTab round-trip and clear flags', () {
      final tab = BrowserTab(
        id: 't1',
        profileId: 'p1',
        url: 'https://sarah-rogue.me',
        title: 'Example',
        isPinned: true,
        isLoading: true,
        progress: 0.5,
        canGoBack: true,
        faviconUrl: 'https://sarah-rogue.me/favicon.ico',
        lastAccessedAt: now,
        webViewId: 42,
      );
      final decoded = BrowserTab.fromJson(tab.toJson());
      expect(decoded, tab);
      expect(decoded.hashCode, tab.hashCode);

      final cleared = tab.copyWith(
        clearFaviconUrl: true,
        clearWebViewId: true,
        clearLastAccessedAt: true,
      );
      expect(cleared.faviconUrl, isNull);
      expect(cleared.webViewId, isNull);
      expect(cleared.lastAccessedAt, isNull);
    });

    test('BookmarkItem, HistoryEntry, DownloadItem, PwaApp round-trip', () {
      final bookmark = BookmarkItem(
        id: 'b1',
        profileId: 'p1',
        title: 'Docs',
        url: 'https://docs.sarah-rogue.me',
        folderId: 'f1',
        createdAt: now,
      );
      expect(BookmarkItem.fromJson(bookmark.toJson()), bookmark);

      final history = HistoryEntry(
        id: 'h1',
        profileId: 'p1',
        url: 'https://news.sarah-rogue.me',
        title: 'News',
        visitedAt: now,
        visitCount: 3,
      );
      expect(HistoryEntry.fromJson(history.toJson()), history);

      final download = DownloadItem(
        id: 'd1',
        profileId: 'p1',
        url: 'https://sarah-rogue.me/file.pdf',
        fileName: 'file.pdf',
        mimeType: 'application/pdf',
        targetUri: 'content://downloads/file.pdf',
        bytesReceived: 1024,
        totalBytes: 2048,
        status: DownloadStatus.completed,
        startedAt: now,
        completedAt: now,
      );
      expect(DownloadItem.fromJson(download.toJson()), download);

      final pwa = PwaApp(
        id: 'pwa1',
        profileId: 'p1',
        name: 'App',
        startUrl: 'https://app.sarah-rogue.me',
        scopeUrl: 'https://app.sarah-rogue.me/',
        themeColorValue: 0xFF123456,
        installedAt: now,
      );
      expect(PwaApp.fromJson(pwa.toJson()), pwa);
    });

    test('ExtensionRecord helpers and round-trip', () {
      final record = ExtensionRecord(
        id: 'ext1',
        name: 'uBlock Test',
        version: '1.0.0',
        description: 'Test blocker',
        installPath: '/data/ext1',
        popupPath: 'popup.html',
        permissions: const ['storage', 'declarativeNetRequest'],
        hostPermissions: const ['<all_urls>'],
        contentScripts: const [
          ExtensionContentScript(
            matches: ['https://*/*'],
            jsFiles: ['content.js'],
            cssFiles: ['style.css'],
            runAt: 'document_start',
          ),
        ],
        declarativeNetRequestRuleFiles: const ['rules.json'],
        enabledByProfile: const {'p1': true, 'p2': false},
        pinnedByProfile: const {'p1': true},
        fullAccessByProfile: const {'p2': false},
        grantedHostsByProfile: const {
          'p1': ['<all_urls>'],
        },
        installedAt: now,
      );

      final decoded = ExtensionRecord.fromJson(record.toJson());
      expect(decoded, record);
      expect(decoded.hashCode, record.hashCode);

      expect(decoded.isEnabledFor('p1'), isTrue);
      expect(decoded.isEnabledFor('p2'), isFalse);
      // Per-profile isolation: profiles it was never installed in stay off...
      expect(decoded.isEnabledFor('p3'), isFalse);
      // ...while records without per-profile state stay enabled everywhere.
      expect(
        decoded.copyWith(enabledByProfile: const {}).isEnabledFor('p3'),
        isTrue,
      );
      expect(decoded.isPinnedFor('p1'), isTrue);
      expect(decoded.isPinnedFor('p2'), isFalse);
      expect(decoded.hasFullAccessFor('p1'), isTrue);
      expect(decoded.hasFullAccessFor('p2'), isFalse);
    });

    test('FindResult, MediaState, SiteInfo, SafTreeSelection, AppDirectories, InitialLaunchParams', () {
      const findRes = FindResult(activeMatchOrdinal: 2, numberOfMatches: 5);
      expect(FindResult.fromJson(findRes.toJson()), findRes);

      const media = MediaState(
        isPlaying: true,
        hasAudio: true,
        hasVideo: true,
        title: 'Video',
      );
      expect(MediaState.fromJson(media.toJson()), media);

      const site = SiteInfo(
        url: 'https://sarah-rogue.me',
        host: 'sarah-rogue.me',
        isSecure: true,
        securityLabel: 'Connection is secure',
        activeExtensionIds: ['ext1'],
      );
      expect(SiteInfo.fromJson(site.toJson()), site);

      const tree = SafTreeSelection(treeUri: 'content://tree', displayName: 'Downloads');
      expect(SafTreeSelection.fromJson(tree.toJson()), tree);

      const dirs = AppDirectories(
        filesDir: '/files',
        cacheDir: '/cache',
        extensionsDir: '/files/extensions',
      );
      expect(AppDirectories.fromJson(dirs.toJson()), dirs);

      const launch = InitialLaunchParams(
        initialUrl: 'https://app.sarah-rogue.me',
        isPwa: true,
        pwaAppId: 'pwa1',
        pwaTitle: 'App',
        profileId: 'p1',
      );
      expect(InitialLaunchParams.fromJson(launch.toJson()), launch);
    });
  });

  group('WebViewEvent and DownloadPlatformEvent decoding', () {
    test('channel names avoid BinaryMessenger collisions with /events suffix', () {
      expect(webViewMethodChannelName(3), 'rogue_browser/webview/3');
      expect(webViewEventChannelName(3), 'rogue_browser/webview/3/events');
      expect(kDownloadsMethodChannel, 'rogue_browser/downloads');
      expect(kDownloadsEventChannel, 'rogue_browser/downloads/events');
      expect(kPlatformMethodChannel, 'rogue_browser/platform');
      expect(kExtensionsMethodChannel, 'rogue_browser/extensions');
      expect(kWebViewPlatformViewType, 'rogue_browser/webview');
    });

    test('WebViewEvent.fromMap parses all 11 event variants', () {
      expect(
        WebViewEvent.fromMap(const {'type': 'onPageStarted', 'url': 'https://a.com'}),
        isA<PageStartedEvent>().having((e) => e.url, 'url', 'https://a.com'),
      );

      final finished = WebViewEvent.fromMap(const {
        'type': 'onPageFinished',
        'url': 'https://a.com',
        'title': 'Site A',
        'canGoBack': true,
        'canGoForward': false,
      });
      expect(
        finished,
        isA<PageFinishedEvent>()
            .having((e) => e.url, 'url', 'https://a.com')
            .having((e) => e.title, 'title', 'Site A')
            .having((e) => e.canGoBack, 'canGoBack', isTrue)
            .having((e) => e.canGoForward, 'canGoForward', isFalse),
      );

      expect(
        WebViewEvent.fromMap(const {'type': 'onProgressChanged', 'progress': 75}),
        isA<ProgressChangedEvent>().having((e) => e.progress, 'progress', 75),
      );

      expect(
        WebViewEvent.fromMap(const {'type': 'onTitleChanged', 'title': 'Hello'}),
        isA<TitleChangedEvent>().having((e) => e.title, 'title', 'Hello'),
      );

      expect(
        WebViewEvent.fromMap(const {
          'type': 'onFaviconChanged',
          'faviconUrl': 'https://a.com/icon.png',
        }),
        isA<FaviconChangedEvent>()
            .having((e) => e.faviconUrl, 'faviconUrl', 'https://a.com/icon.png'),
      );

      expect(
        WebViewEvent.fromMap(const {
          'type': 'onFindResult',
          'activeMatchOrdinal': 1,
          'numberOfMatches': 4,
          'isDoneCounting': true,
        }),
        isA<FindResultEvent>()
            .having((e) => e.result.numberOfMatches, 'matches', 4),
      );

      expect(
        WebViewEvent.fromMap(const {
          'type': 'onDownloadRequested',
          'url': 'https://a.com/f.zip',
          'suggestedFilename': 'f.zip',
          'contentLength': 500,
        }),
        isA<DownloadRequestedEvent>()
            .having((e) => e.suggestedFilename, 'filename', 'f.zip')
            .having((e) => e.contentLength, 'length', 500),
      );

      expect(
        WebViewEvent.fromMap(const {
          'type': 'onCwsInstallRequested',
          'extensionId': 'cjpalhdlnbpafiamejdnhcphjbkeiagm',
          'crxUrl': 'https://clients2.google.com/service/update2/crx',
        }),
        isA<CwsInstallRequestedEvent>().having(
          (e) => e.extensionId,
          'extensionId',
          'cjpalhdlnbpafiamejdnhcphjbkeiagm',
        ),
      );

      final apiFromMap = WebViewEvent.fromMap(const {
        'type': 'onExtensionApiCall',
        'requestId': 'r1',
        'extensionId': 'ext1',
        'namespace': 'storage',
        'method': 'get',
        'args': {'keys': ['a']},
      });
      expect(
        apiFromMap,
        isA<ExtensionApiCallEvent>()
            .having((e) => e.args['keys'], 'args.keys', ['a']),
      );

      final apiFromJson = WebViewEvent.fromMap({
        'type': 'onExtensionApiCall',
        'requestId': 'r2',
        'extensionId': 'ext1',
        'namespace': 'tabs',
        'method': 'query',
        'argsJson': jsonEncode({'active': true}),
      });
      expect(
        apiFromJson,
        isA<ExtensionApiCallEvent>()
            .having((e) => e.args['active'], 'args.active', isTrue),
      );

      expect(
        WebViewEvent.fromMap(const {
          'type': 'onFullscreenChanged',
          'isFullscreen': true,
        }),
        isA<FullscreenChangedEvent>()
            .having((e) => e.isFullscreen, 'isFullscreen', isTrue),
      );

      expect(
        WebViewEvent.fromMap(const {
          'type': 'onMediaStateChanged',
          'state': {'isPlaying': true, 'hasVideo': true},
        }),
        isA<MediaStateChangedEvent>()
            .having((e) => e.state.isPlaying, 'isPlaying', isTrue)
            .having((e) => e.state.hasVideo, 'hasVideo', isTrue),
      );

      expect(
        () => WebViewEvent.fromMap(const {'type': 'unknown'}),
        throwsArgumentError,
      );
    });

    test('HTTP authentication request event', () {
      expect(
        WebViewEvent.fromMap(const {
          'type': 'onHttpAuthRequest',
          'requestId': 'r1',
          'host': 'sarah-rogue.me',
          'realm': 'Staff',
          'origin': 'http://sarah-rogue.me:8080',
        }),
        isA<HttpAuthRequestEvent>()
            .having((e) => e.requestId, 'requestId', 'r1')
            .having((e) => e.host, 'host', 'sarah-rogue.me')
            .having((e) => e.realm, 'realm', 'Staff')
            .having((e) => e.origin, 'origin', 'http://sarah-rogue.me:8080'),
      );
      expect(
        (WebViewEvent.fromMap(const {
          'type': 'onHttpAuthRequest',
          'requestId': 'r2',
          'host': 'h',
          'realm': '',
        }) as HttpAuthRequestEvent).origin,
        isNull,
      );
    });

    test('window.open and window.close events and creation params', () {
      expect(
        WebViewEvent.fromMap(const {
          'type': 'onCreateWindow',
          'windowId': 7,
          'isDialog': false,
          'isUserGesture': true,
        }),
        isA<CreateWindowEvent>()
            .having((e) => e.windowId, 'windowId', 7)
            .having((e) => e.isDialog, 'isDialog', isFalse)
            .having((e) => e.isUserGesture, 'isUserGesture', isTrue),
      );
      expect(
        WebViewEvent.fromMap(const {'type': 'onCloseWindow'}),
        isA<CloseWindowEvent>(),
      );

      const plain = WebViewCreationParams(tabId: 't', profileId: 'p');
      expect(plain.toCreationParams().containsKey('supportsNewWindows'), isFalse);
      expect(plain.toCreationParams().containsKey('adoptWindowId'), isFalse);
      const adopting = WebViewCreationParams(
        tabId: 't',
        profileId: 'p',
        supportsNewWindows: true,
        adoptWindowId: 7,
      );
      expect(adopting.toCreationParams()['supportsNewWindows'], isTrue);
      expect(adopting.toCreationParams()['adoptWindowId'], 7);
    });

    test('DownloadPlatformEvent.fromMap parses all 3 event variants', () {
      expect(
        DownloadPlatformEvent.fromMap(const {
          'type': 'onProgress',
          'downloadId': 'd1',
          'bytesReceived': 512,
          'totalBytes': 1024,
        }),
        isA<DownloadProgressEvent>()
            .having((e) => e.bytesReceived, 'bytesReceived', 512),
      );

      expect(
        DownloadPlatformEvent.fromMap(const {
          'type': 'onCompleted',
          'downloadId': 'd1',
          'targetUri': 'content://doc/1',
          'fileName': 'a.bin',
          'totalBytes': 1024,
        }),
        isA<DownloadCompletedEvent>()
            .having((e) => e.targetUri, 'targetUri', 'content://doc/1'),
      );

      expect(
        DownloadPlatformEvent.fromMap(const {
          'type': 'onFailed',
          'downloadId': 'd1',
          'errorMessage': 'Network error',
        }),
        isA<DownloadFailedEvent>()
            .having((e) => e.errorMessage, 'errorMessage', 'Network error'),
      );

      expect(
        () => DownloadPlatformEvent.fromMap(const {'type': 'unknown'}),
        throwsArgumentError,
      );
    });
  });

  group('InMemoryPersistenceStore', () {
    test('supports write, read, prefix listing, delete, and defensive copy', () async {
      final store = InMemoryPersistenceStore();
      final payload = <String, dynamic>{
        'nested': <String, dynamic>{'count': 1},
      };
      await store.writeJson('profile_default', payload);
      await store.writeJson('profile_work', {'name': 'Work'});
      await store.writeJson('settings_global', {'v': 1});

      // Mutate original map after write -> must not affect stored state
      (payload['nested'] as Map<String, dynamic>)['count'] = 999;

      final readBack = await store.readJson('profile_default');
      expect(readBack, isNotNull);
      expect((readBack!['nested'] as Map)['count'], 1);

      expect(
        await store.listKeys(prefix: 'profile_'),
        ['profile_default', 'profile_work'],
      );
      expect(
        await store.listKeys(),
        ['profile_default', 'profile_work', 'settings_global'],
      );

      await store.deleteKey('profile_work');
      expect(await store.readJson('profile_work'), isNull);
    });
  });

  group('RbRoutes and AppKeys invariants', () {
    test('RbRoutes use rb:// scheme cleanly', () {
      const routes = [
        RbRoutes.newTab,
        RbRoutes.settings,
        RbRoutes.settingsDownloads,
        RbRoutes.settingsAppearance,
        RbRoutes.settingsSearch,
        RbRoutes.settingsPrivacy,
        RbRoutes.settingsAbout,
        RbRoutes.extensions,
        RbRoutes.downloads,
        RbRoutes.history,
        RbRoutes.bookmarks,
        RbRoutes.apps,
      ];
      expect(routes.toSet().length, routes.length);
      for (final route in routes) {
        expect(route.startsWith('${RbRoutes.scheme}://'), isTrue);
      }
    });

    test('AppKeys static keys are distinct', () {
      final keys = <Key>[
        AppKeys.browserShell,
        AppKeys.pwaShell,
        AppKeys.tabStrip,
        AppKeys.newTabButton,
        AppKeys.tabSearchButton,
        AppKeys.tabSearchPopover,
        AppKeys.browserToolbar,
        AppKeys.backButton,
        AppKeys.forwardButton,
        AppKeys.reloadButton,
        AppKeys.homeButton,
        AppKeys.omniboxField,
        AppKeys.siteInfoButton,
        AppKeys.siteInfoPopover,
        AppKeys.bookmarkStarButton,
        AppKeys.bookmarksBar,
        AppKeys.extensionsMenuButton,
        AppKeys.extensionsMenuPopover,
        AppKeys.downloadsButton,
        AppKeys.downloadsBubble,
        AppKeys.profileAvatarButton,
        AppKeys.profilePopover,
        AppKeys.addProfileButton,
        AppKeys.browserMenuButton,
        AppKeys.browserMenuPopup,
        AppKeys.saveAndShareMenuItem,
        AppKeys.saveAndShareSubmenu,
        AppKeys.qrCodeModal,
        AppKeys.createShortcutDialog,
        AppKeys.findBar,
        AppKeys.findBarField,
        AppKeys.pwaTitleBar,
        AppKeys.pwaExtensionsButton,
        AppKeys.pwaMenuButton,
        AppKeys.newTabPage,
        AppKeys.settingsPage,
        AppKeys.extensionsPage,
        AppKeys.downloadsPage,
        AppKeys.historyPage,
        AppKeys.bookmarksPage,
        AppKeys.appsPage,
      ];
      expect(keys.toSet().length, keys.length);
      expect(AppKeys.tabItem('1'), isNot(AppKeys.tabItem('2')));
    });
  });

  test('ExtensionInstallResult equality works', () {
    const r = ExtensionInstallResult(success: true);
    expect(r, const ExtensionInstallResult(success: true));
    expect(r.hashCode, const ExtensionInstallResult(success: true).hashCode);
  });
}
