import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rogue_browser/src/contracts/app_keys.dart';
import 'package:rogue_browser/src/contracts/models.dart';
import 'package:rogue_browser/src/state/tab_manager.dart';
import 'package:rogue_browser/src/ui/browser/page_info_bubble.dart';

SiteInfo _infoFor(String url) => TabManager.buildSiteInfo(
  BrowserTab(id: 't', profileId: 'default', url: url, title: ''),
);

/// Taps the link [text] inside a Text.rich.
void _tapLink(WidgetTester tester, String text) {
  final rich = tester
      .widgetList<RichText>(find.byType(RichText))
      .firstWhere((w) => w.text.toPlainText().contains(text));
  var tapped = false;
  rich.text.visitChildren((span) {
    if (span is TextSpan && span.text == text) {
      (span.recognizer! as TapGestureRecognizer).onTap!();
      tapped = true;
      return false;
    }
    return true;
  });
  expect(tapped, isTrue, reason: text);
}

void main() {
  late List<String> opened;
  late int closed;

  Future<void> pump(WidgetTester tester, SiteInfo info) async {
    opened = <String>[];
    closed = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: kPageInfoBubbleWidth,
            child: PageInfoBubble(
              info: info,
              onClose: () => closed++,
              onOpenLink: opened.add,
            ),
          ),
        ),
      ),
    );
  }

  test('pages that are not websites get one line, as in Chrome', () {
    expect(
      pageInfoInternalMessage(
        _infoFor('content://com.android.providers.downloads.documents/x'),
      ),
      "You're viewing a local or shared file",
    );
    expect(
      pageInfoInternalMessage(_infoFor('view-source:https://sarah-rogue.me/')),
      "You're viewing the source of a web page",
    );
    expect(
      pageInfoInternalMessage(_infoFor('chrome-extension://abc/popup.html')),
      "You're viewing an extension page",
    );
    expect(
      pageInfoInternalMessage(_infoFor(RbRoutes.settings)),
      "You're viewing a secure Rogue Browser page",
    );
    expect(
      pageInfoInternalMessage(_infoFor('about:blank')),
      "You're viewing a secure Rogue Browser page",
    );
    expect(pageInfoInternalMessage(_infoFor('https://sarah-rogue.me/')), null);
    expect(pageInfoInternalMessage(_infoFor('http://sarah-rogue.me/')), null);
  });

  testWidgets('a file shows only its line and the close button', (
    tester,
  ) async {
    await pump(tester, _infoFor('content://downloads/document/1'));
    expect(find.text("You're viewing a local or shared file"), findsOneWidget);
    expect(find.text('Cookies and site data'), findsNothing);
    await tester.tap(find.byTooltip('Close'));
    expect(closed, 1);
  });

  testWidgets('the one-line bubble is as wide as its line, as in Chrome', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showPageInfoBubble(
                context: context,
                anchor: const Rect.fromLTWH(100, 40, 30, 30),
                info: _infoFor('content://downloads/document/1'),
                onOpenLink: (_) {},
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    const message = "You're viewing a local or shared file";
    final line = tester.getSize(find.text(message));
    final style = Theme.of(tester.element(find.text(message)))
        .textTheme
        .bodyLarge!;
    expect(line.height, lessThan(style.fontSize! * 2));
    expect(tester.getTopLeft(find.byKey(AppKeys.siteInfoPopover)).dx, 100);
  });

  testWidgets('a secure site: host, its three rows, and the Security page', (
    tester,
  ) async {
    await pump(tester, _infoFor('https://sarah-rogue.me/blog/'));
    expect(find.byKey(AppKeys.siteInfoPopover), findsOneWidget);
    expect(find.text('sarah-rogue.me'), findsOneWidget);
    expect(find.text('Connection is secure'), findsOneWidget);
    expect(find.text('Cookies and site data'), findsOneWidget);
    expect(find.text('Site settings'), findsOneWidget);
    expect(find.byIcon(Icons.lock_outline), findsOneWidget);
    expect(find.byIcon(Icons.open_in_new), findsOneWidget);

    await tester.tap(find.text('Connection is secure'));
    await tester.pump();
    expect(find.text('Security'), findsOneWidget);
    expect(find.text('sarah-rogue.me'), findsOneWidget);
    expect(
      find.textContaining('is private when it is sent to this site.'),
      findsOneWidget,
    );
    _tapLink(tester, 'Learn more');
    expect(opened, <String>[kPageInfoHelpCenterUrl]);

    await tester.tap(find.byTooltip('Back'));
    await tester.pump();
    expect(find.text('Site settings'), findsOneWidget);
  });

  testWidgets('Cookies and site data page links to Settings', (tester) async {
    await pump(tester, _infoFor('https://sarah-rogue.me/'));
    await tester.tap(find.text('Cookies and site data'));
    await tester.pump();
    expect(find.text('Cookies and site data'), findsOneWidget);
    expect(
      find.textContaining('To manage cookies for all sites, see'),
      findsOneWidget,
    );
    _tapLink(tester, 'Settings');
    expect(opened, <String>[kPageInfoSettingsRoute]);
  });

  testWidgets('Site settings opens the settings', (tester) async {
    await pump(tester, _infoFor('https://sarah-rogue.me/'));
    await tester.tap(find.text('Site settings'));
    expect(opened, <String>[kPageInfoSettingsRoute]);
  });

  testWidgets('a site that is not secure says so, without a padlock', (
    tester,
  ) async {
    await pump(tester, _infoFor('http://sarah-rogue.me/'));
    expect(find.text('Connection is not secure'), findsOneWidget);
    expect(find.byIcon(Icons.lock_outline), findsNothing);
    await tester.tap(find.text('Connection is not secure'));
    await tester.pump();
    expect(
      find.textContaining('You should not enter any sensitive information'),
      findsOneWidget,
    );
  });
}
