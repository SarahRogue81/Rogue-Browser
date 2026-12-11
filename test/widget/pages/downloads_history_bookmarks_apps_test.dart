import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rogue_browser/src/contracts/app_keys.dart';
import 'package:rogue_browser/src/contracts/download_port.dart';
import 'package:rogue_browser/src/contracts/models.dart';
import 'package:rogue_browser/src/contracts/platform_port.dart';
import 'package:rogue_browser/src/pages/apps_page.dart';
import 'package:rogue_browser/src/pages/bookmarks_page.dart';
import 'package:rogue_browser/src/pages/downloads_page.dart';
import 'package:rogue_browser/src/pages/history_page.dart';

class _FakeDownloadPort implements DownloadPlatformPort {
  final List<String> cancelledIds = <String>[];
  final List<String> openedUris = <String>[];

  @override
  Stream<DownloadPlatformEvent> get events => const Stream.empty();

  @override
  Future<void> cancelDownload(String downloadId) async {
    cancelledIds.add(downloadId);
  }

  @override
  Future<bool> openUri(String uri) async {
    openedUris.add(uri);
    return true;
  }

  @override
  Future<SafTreeSelection?> getPersistedTreeUri() async => null;

  @override
  Future<SafTreeSelection?> pickDownloadTreeUri() async => null;

  @override
  Future<String?> pickSaveFileUri({
    required String suggestedFileName,
    required String mimeType,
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
  Future<String?> saveLocalFileToSaf({
    required String localPath,
    required String fileName,
    required String mimeType,
    String? treeUri,
    String? targetFileUri,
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
  }) {
    throw UnimplementedError();
  }
}

class _FakePlatformPort implements PlatformIntegrationPort {
  final List<PwaApp> launchedApps = <PwaApp>[];

  @override
  Future<bool> launchPwaWindow(PwaApp app) async {
    launchedApps.add(app);
    return true;
  }

  @override
  Future<bool> copyImageToClipboard(
    Uint8List png, {
    String fileName = 'image.png',
  }) async => true;

  @override
  Future<bool> openCastSettings() async => true;

  @override
  Future<void> copyToClipboard(String text) async {}

  @override
  Future<AppDirectories> getAppDirectories() async => const AppDirectories(
    filesDir: '/files',
    cacheDir: '/cache',
    extensionsDir: '/ext',
  );

  @override
  Future<InitialLaunchParams> getInitialLaunchParams() async =>
      const InitialLaunchParams();

  @override
  Future<bool> openInMainBrowser({
    required String url,
    String? profileId,
  }) async => true;

  @override
  Future<bool> pinShortcut({
    required String id,
    required String label,
    required String url,
    required String profileId,
    bool openAsWindow = false,
    Uint8List? iconPngBytes,
  }) async => true;

  @override
  Future<void> setFullscreen(bool enabled) async {}

  @override
  Future<bool> shareUrl({required String url, String? title}) async => true;
}

void main() {
  testWidgets('DownloadsPage handles progress, cancel, open, remove, and clear completed', (
    tester,
  ) async {
    final port = _FakeDownloadPort();
    String? cancelledId;
    String? removedId;
    var cleared = false;

    await tester.pumpWidget(
      MaterialApp(
        home: DownloadsPage(
          downloadPort: port,
          downloads: <DownloadItem>[
            DownloadItem(
              id: 'dl_active',
              profileId: 'default',
              url: 'https://sarah-rogue.me/file.bin',
              fileName: 'file.bin',
              mimeType: 'application/octet-stream',
              bytesReceived: 256,
              totalBytes: 1024,
              status: DownloadStatus.inProgress,
              startedAt: DateTime.utc(2026, 5, 1, 10),
            ),
            DownloadItem(
              id: 'dl_done',
              profileId: 'default',
              url: 'https://sarah-rogue.me/doc.pdf',
              fileName: 'doc.pdf',
              mimeType: 'application/pdf',
              targetUri: 'content://downloads/doc.pdf',
              bytesReceived: 2048,
              totalBytes: 2048,
              status: DownloadStatus.completed,
              startedAt: DateTime.utc(2026, 5, 1, 9),
            ),
          ],
          onCancelDownload: (id) => cancelledId = id,
          onRemoveDownload: (id) => removedId = id,
          onClearCompleted: () => cleared = true,
        ),
      ),
    );

    expect(find.byKey(AppKeys.downloadsPage), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pump();
    expect(port.cancelledIds, <String>['dl_active']);
    expect(cancelledId, 'dl_active');

    await tester.tap(find.text('Open'));
    await tester.pump();
    expect(port.openedUris, <String>['content://downloads/doc.pdf']);

    await tester.tap(find.text('Remove'));
    await tester.pump();
    expect(removedId, 'dl_done');

    await tester.tap(find.text('Clear completed'));
    await tester.pump();
    expect(cleared, isTrue);
  });

  testWidgets('HistoryPage filters, opens, deletes, and clears history', (
    tester,
  ) async {
    String? openedUrl;
    String? deletedId;
    var cleared = false;

    await tester.pumpWidget(
      MaterialApp(
        home: HistoryPage(
          entries: <HistoryEntry>[
            HistoryEntry(
              id: 'h1',
              profileId: 'default',
              url: 'https://flutter.dev',
              title: 'Flutter Dev',
              visitedAt: DateTime.utc(2026, 5, 1),
            ),
            HistoryEntry(
              id: 'h2',
              profileId: 'default',
              url: 'https://dart.dev',
              title: 'Dart Lang',
              visitedAt: DateTime.utc(2026, 5, 1),
            ),
          ],
          onOpenUrl: (u) => openedUrl = u,
          onDeleteEntry: (id) => deletedId = id,
          onClearHistory: () => cleared = true,
        ),
      ),
    );

    expect(find.byKey(AppKeys.historyPage), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'dart');
    await tester.pump();
    expect(find.text('Dart Lang'), findsOneWidget);
    expect(find.text('Flutter Dev'), findsNothing);

    await tester.tap(find.text('Dart Lang'));
    await tester.pump();
    expect(openedUrl, 'https://dart.dev');

    await tester.tap(find.byIcon(Icons.delete_outline));
    await tester.pump();
    expect(deletedId, 'h2');

    await tester.tap(find.text('Clear history'));
    await tester.pump();
    expect(cleared, isTrue);
  });

  testWidgets('BookmarksPage adds, edits, opens, and deletes bookmarks', (
    tester,
  ) async {
    String? openedUrl;
    BookmarkItem? updatedItem;
    String? deletedId;
    String? addedTitle;
    String? addedUrl;
    bool? addedShowOnBar;

    await tester.pumpWidget(
      MaterialApp(
        home: BookmarksPage(
          bookmarks: <BookmarkItem>[
            BookmarkItem(
              id: 'bm1',
              profileId: 'default',
              title: 'Example',
              url: 'https://sarah-rogue.me',
              createdAt: DateTime.utc(2026, 5, 1),
            ),
          ],
          onOpenUrl: (u) => openedUrl = u,
          onAddBookmark: ({
            required String title,
            required String url,
            required bool showOnBar,
          }) {
            addedTitle = title;
            addedUrl = url;
            addedShowOnBar = showOnBar;
          },
          onUpdateBookmark: (b) => updatedItem = b,
          onDeleteBookmark: (id) => deletedId = id,
        ),
      ),
    );

    expect(find.byKey(AppKeys.bookmarksPage), findsOneWidget);
    await tester.tap(find.text('Example'));
    await tester.pump();
    expect(openedUrl, 'https://sarah-rogue.me');

    // Add bookmark via dialog
    await tester.tap(find.text('Add bookmark'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(1), 'Dart');
    await tester.enterText(find.byType(TextField).at(2), 'https://dart.dev');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(addedTitle, 'Dart');
    expect(addedUrl, 'https://dart.dev');
    expect(addedShowOnBar, isTrue);

    // Edit existing bookmark
    await tester.tap(find.byIcon(Icons.edit));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(1), 'Example Edited');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(updatedItem?.title, 'Example Edited');

    // Delete bookmark
    await tester.tap(find.byIcon(Icons.delete_outline));
    await tester.pump();
    expect(deletedId, 'bm1');
  });

  testWidgets('AppsPage launches via PlatformIntegrationPort and uninstalls app', (
    tester,
  ) async {
    final platform = _FakePlatformPort();
    String? uninstalledId;
    final app = PwaApp(
      id: 'pwa1',
      profileId: 'default',
      name: 'Rogue Docs',
      startUrl: 'https://docs.rogue.example/',
      scopeUrl: 'https://docs.rogue.example/',
      themeColorValue: 0xFF1A73E8,
      installedAt: DateTime.utc(2026, 5, 1),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: AppsPage(
          apps: <PwaApp>[app],
          platformPort: platform,
          onUninstallApp: (id) => uninstalledId = id,
        ),
      ),
    );

    expect(find.byKey(AppKeys.appsPage), findsOneWidget);
    await tester.tap(find.text('Launch'));
    await tester.pump();
    expect(platform.launchedApps, <PwaApp>[app]);

    await tester.tap(find.text('Uninstall'));
    await tester.pump();
    expect(uninstalledId, 'pwa1');
  });

  testWidgets('empty states render cleanly for Downloads, History, Bookmarks, and Apps', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: DownloadsPage(downloads: <DownloadItem>[])));
    expect(find.text('No downloads yet'), findsOneWidget);

    await tester.pumpWidget(
      MaterialApp(
        home: HistoryPage(
          entries: const <HistoryEntry>[],
          onOpenUrl: (_) {},
          onDeleteEntry: (_) {},
          onClearHistory: () {},
        ),
      ),
    );
    expect(find.text('No history entries'), findsOneWidget);

    await tester.pumpWidget(
      MaterialApp(
        home: BookmarksPage(
          bookmarks: const <BookmarkItem>[],
          onOpenUrl: (_) {},
          onAddBookmark: ({required title, required url, required showOnBar}) {},
          onUpdateBookmark: (_) {},
          onDeleteBookmark: (_) {},
        ),
      ),
    );
    expect(find.text('No bookmarks yet'), findsOneWidget);

    await tester.pumpWidget(
      MaterialApp(
        home: AppsPage(
          apps: const <PwaApp>[],
          onUninstallApp: (_) {},
        ),
      ),
    );
    expect(
      find.text('No apps installed. Use "Install page as app" from the browser menu.'),
      findsOneWidget,
    );
  });

  testWidgets('BookmarksPage dialog validates empty URL inline without closing', (
    tester,
  ) async {
    var addCalls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: BookmarksPage(
          bookmarks: const <BookmarkItem>[],
          onOpenUrl: (_) {},
          onAddBookmark: ({required title, required url, required showOnBar}) {
            addCalls += 1;
          },
          onUpdateBookmark: (_) {},
          onDeleteBookmark: (_) {},
        ),
      ),
    );

    await tester.tap(find.text('Add bookmark'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).at(1), 'Missing URL');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(addCalls, 0);
    expect(find.text('Enter a URL'), findsOneWidget);
    expect(find.byType(AlertDialog), findsOneWidget);

    await tester.enterText(find.byType(TextField).at(2), 'https://valid.example');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(addCalls, 1);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('HistoryPage shows no-match message, DownloadsPage guards Cancel/Open, and AppsPage handles onLaunchApp & contrast', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: HistoryPage(
          entries: <HistoryEntry>[
            HistoryEntry(
              id: 'h1',
              profileId: 'default',
              url: 'https://flutter.dev',
              title: 'Flutter',
              visitedAt: DateTime.utc(2026, 5, 1),
            ),
          ],
          onOpenUrl: (_) {},
          onDeleteEntry: (_) {},
          onClearHistory: () {},
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), 'nonexistent-query');
    await tester.pump();
    expect(find.text('No matching history entries'), findsOneWidget);

    // DownloadsPage: Cancel disabled when both port and callback are null; Open hidden on empty targetUri.
    await tester.pumpWidget(
      MaterialApp(
        home: DownloadsPage(
          downloads: <DownloadItem>[
            DownloadItem(
              id: 'dl_1',
              profileId: 'default',
              url: 'https://sarah-rogue.me/a.bin',
              fileName: 'a.bin',
              mimeType: 'application/octet-stream',
              status: DownloadStatus.inProgress,
              startedAt: DateTime.utc(2026, 5, 1),
            ),
            DownloadItem(
              id: 'dl_2',
              profileId: 'default',
              url: 'https://sarah-rogue.me/b.bin',
              fileName: 'b.bin',
              mimeType: 'application/octet-stream',
              targetUri: '',
              status: DownloadStatus.completed,
              startedAt: DateTime.utc(2026, 5, 1),
            ),
          ],
        ),
      ),
    );
    expect(find.text('Open'), findsNothing);
    final cancelBtn = tester.widget<OutlinedButton>(
      find.widgetWithText(OutlinedButton, 'Cancel'),
    );
    expect(cancelBtn.onPressed, isNull);

    // AppsPage: disabled Launch when null, onLaunchApp override, and white foreground on dark themeColorValue.
    final darkApp = PwaApp(
      id: 'pwa_dark',
      profileId: 'default',
      name: 'Dark App',
      startUrl: 'https://dark.example/',
      scopeUrl: 'https://dark.example/',
      themeColorValue: 0xFF000000,
      installedAt: DateTime.utc(2026, 5, 1),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: AppsPage(
          apps: <PwaApp>[darkApp],
          onUninstallApp: (_) {},
        ),
      ),
    );
    final disabledLaunch = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Launch'),
    );
    expect(disabledLaunch.onPressed, isNull);
    final avatar = tester.widget<CircleAvatar>(find.byType(CircleAvatar));
    expect(avatar.foregroundColor, Colors.white);

    PwaApp? launchedViaCallback;
    await tester.pumpWidget(
      MaterialApp(
        home: AppsPage(
          apps: <PwaApp>[darkApp],
          onLaunchApp: (app) => launchedViaCallback = app,
          onUninstallApp: (_) {},
        ),
      ),
    );
    await tester.tap(find.text('Launch'));
    await tester.pump();
    expect(launchedViaCallback, darkApp);
  });

  testWidgets('Downloads, History, Bookmarks, and Apps render long titles/URLs at 320x480 without overflow', (
    tester,
  ) async {
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(320, 480);

    const longUrl =
        'https://very.long.subdomain.sarah-rogue.me/path/with/many/segments/and/query?param=extremelylongvalue1234567890';
    const longTitle =
        'Extremely Long Page Or App Title That Must Ellipsize Without Triggering RenderFlex Overflow';

    final widgets = <Widget>[
      DownloadsPage(
        downloads: <DownloadItem>[
          DownloadItem(
            id: 'dl_long',
            profileId: 'default',
            url: longUrl,
            fileName: '${longTitle}_archive.tar.gz',
            mimeType: 'application/gzip',
            targetUri: 'content://downloads/long',
            status: DownloadStatus.completed,
            startedAt: DateTime.utc(2026, 5, 1),
          ),
        ],
      ),
      HistoryPage(
        entries: <HistoryEntry>[
          HistoryEntry(
            id: 'h_long',
            profileId: 'default',
            url: longUrl,
            title: longTitle,
            visitedAt: DateTime.utc(2026, 5, 1),
          ),
        ],
        onOpenUrl: (_) {},
        onDeleteEntry: (_) {},
        onClearHistory: () {},
      ),
      BookmarksPage(
        bookmarks: <BookmarkItem>[
          BookmarkItem(
            id: 'bm_long',
            profileId: 'default',
            title: longTitle,
            url: longUrl,
            createdAt: DateTime.utc(2026, 5, 1),
          ),
        ],
        onOpenUrl: (_) {},
        onAddBookmark: ({required title, required url, required showOnBar}) {},
        onUpdateBookmark: (_) {},
        onDeleteBookmark: (_) {},
      ),
      AppsPage(
        apps: <PwaApp>[
          PwaApp(
            id: 'pwa_long',
            profileId: 'default',
            name: longTitle,
            startUrl: longUrl,
            scopeUrl: 'https://very.long.subdomain.sarah-rogue.me/',
            installedAt: DateTime.utc(2026, 5, 1),
          ),
        ],
        onLaunchApp: (_) {},
        onUninstallApp: (_) {},
      ),
    ];

    for (final widget in widgets) {
      await tester.pumpWidget(MaterialApp(home: widget));
      await tester.pumpAndSettle();
      expect(
        tester.takeException(),
        isNull,
        reason: 'Overflow in ${widget.runtimeType} at 320x480',
      );
    }
  });

  testWidgets('BookmarksPage Add and Edit dialogs scroll cleanly at 240x150 without overflow', (
    tester,
  ) async {
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(240, 150);

    await tester.pumpWidget(
      MaterialApp(
        home: BookmarksPage(
          bookmarks: <BookmarkItem>[
            BookmarkItem(
              id: 'bm1',
              profileId: 'default',
              title: 'Example',
              url: 'https://sarah-rogue.me',
              createdAt: DateTime.utc(2026, 5, 1),
            ),
          ],
          onOpenUrl: (_) {},
          onAddBookmark: ({required title, required url, required showOnBar}) {},
          onUpdateBookmark: (_) {},
          onDeleteBookmark: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    // Open Add bookmark dialog at 240x150.
    await tester.tap(find.text('Add bookmark'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);

    // Open Edit bookmark dialog at 240x150.
    await tester.scrollUntilVisible(
      find.byIcon(Icons.edit),
      100,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.byIcon(Icons.edit));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.edit));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
