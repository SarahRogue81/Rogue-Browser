import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rogue_browser/src/contracts/app_keys.dart';
import 'package:rogue_browser/src/contracts/models.dart';
import 'package:rogue_browser/src/pages/newtab_page.dart';

void main() {
  testWidgets('submitting search uses Google Search default and redirects chrome://', (
    tester,
  ) async {
    final navigated = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: NewTabPage(
          profileName: 'Default',
          settings: const AppSettings(),
          shortcuts: <BookmarkItem>[
            BookmarkItem(
              id: 'b1',
              profileId: 'default',
              title: 'Flutter',
              url: 'https://flutter.dev',
              createdAt: DateTime.utc(2026, 1, 1),
            ),
          ],
          onNavigate: navigated.add,
        ),
      ),
    );

    expect(find.byKey(AppKeys.newTabPage), findsOneWidget);
    expect(find.byKey(AppKeys.newTabSearchField), findsOneWidget);

    await tester.enterText(
      find.byKey(AppKeys.newTabSearchField),
      'flutter webview',
    );
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    expect(
      navigated.last,
      'https://www.google.com/search?q=flutter+webview',
    );

    await tester.enterText(
      find.byKey(AppKeys.newTabSearchField),
      'chrome://settings/downloads',
    );
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    expect(navigated.last, RbRoutes.settingsDownloads);

    await tester.tap(find.text('Flutter'));
    await tester.pump();
    expect(navigated.last, 'https://flutter.dev');

    await tester.tap(find.text('Settings'));
    await tester.pump();
    expect(navigated.last, RbRoutes.settings);
  });

  testWidgets('NewTabPage supports incognito UI, ignores empty submit, caps shortcuts at 8, and avoids 320x480 overflow', (
    tester,
  ) async {
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(320, 480);

    final navigated = <String>[];
    final shortcuts = List<BookmarkItem>.generate(
      10,
      (i) => BookmarkItem(
        id: 'bm_$i',
        profileId: 'default',
        title: i == 0
            ? 'Extremely Long Bookmark Shortcut Title That Should Truncate Cleanly'
            : 'Site $i',
        url: 'https://site$i.example',
        createdAt: DateTime.utc(2026, 1, 1),
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: NewTabPage(
          profileName: 'Work',
          isIncognito: true,
          settings: const AppSettings(),
          shortcuts: shortcuts,
          onNavigate: navigated.add,
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Rogue Browser Incognito'), findsOneWidget);
    expect(find.text('Browsing history is not saved'), findsOneWidget);
    expect(find.text('Site 7'), findsOneWidget);
    expect(find.text('Site 8'), findsNothing);
    expect(find.text('Site 9'), findsNothing);

    // Empty / whitespace search submit is a no-op.
    await tester.enterText(find.byKey(AppKeys.newTabSearchField), '   ');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    expect(navigated, isEmpty);
    expect(tester.takeException(), isNull);
  });
}
