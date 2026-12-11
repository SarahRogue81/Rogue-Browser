import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rogue_browser/src/contracts/webview_port.dart';
import 'package:rogue_browser/src/ui/browser/page_context_menu.dart';

class _Recorder implements PageContextMenuActions {
  final List<String> calls = <String>[];

  @override
  void copy(String text) => calls.add('copy:$text');
  @override
  void copyLinkToHighlight(String link) => calls.add('link:$link');
  @override
  void search(String text) => calls.add('search:$text');
  @override
  void print() => calls.add('print');
  @override
  void openReadingMode() => calls.add('reading');
  @override
  void translate(String text) => calls.add('translate:$text');
  @override
  void clickExtensionItem(PageMenuExtensionItem item) =>
      calls.add('ext:${item.extensionId}:${item.itemKey}');
  @override
  void inspect() => calls.add('inspect');
  @override
  void editKey(PageEditKey key) => calls.add('key:${key.name}');
  @override
  void share(String text) => calls.add('share:$text');
  @override
  void back() => calls.add('back');
  @override
  void forward() => calls.add('forward');
  @override
  void reload() => calls.add('reload');
  @override
  void saveAs() => calls.add('saveAs');
  @override
  void cast() => calls.add('cast');
  @override
  void searchTabWithImage() => calls.add('imageSearch');
  @override
  void createQrCode() => calls.add('qr');
  @override
  void translatePage() => calls.add('translatePage');
  @override
  void viewSource() => calls.add('viewSource');
}

PageContextMenuEvent _event({
  bool hasArticle = true,
  bool editable = false,
  String text = 'welcome to my website',
  List<PageMenuExtensionItem> items = const <PageMenuExtensionItem>[],
}) => PageContextMenuEvent(
  x: 10,
  y: 10,
  editable: editable,
  selectionText: text,
  pageUrl: 'https://sarah-rogue.me/',
  hasArticle: hasArticle,
  extensionItems: items,
);

Future<_Recorder> _open(
  WidgetTester tester,
  PageContextMenuEvent event, {
  bool canGoBack = false,
  bool imageSearch = true,
}) async {
  final recorder = _Recorder();
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showPageContextMenu(
              context: context,
              position: const Offset(20, 20),
              event: event,
              searchEngineName: 'Google',
              translateTarget: 'English',
              actions: recorder,
              onClosed: () async => recorder.calls.add('restored'),
              canGoBack: canGoBack,
              imageSearch: imageSearch,
            ),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return recorder;
}

void main() {
  group('elidedSelection', () {
    test('keeps short text, collapsing its whitespace', () {
      expect(
        elidedSelection('  welcome\n to   my website '),
        'welcome to my website',
      );
    });

    test('cuts long text at a word break to 50 characters, as Chrome', () {
      final text = List<String>.filled(20, 'website').join(' ');
      final shown = elidedSelection(text);
      expect(shown.endsWith('…'), isTrue);
      expect(shown.length, lessThanOrEqualTo(kMaxMenuSelectionLength + 1));
      expect(shown.substring(0, shown.length - 1).endsWith('website'), isTrue);
    });
  });

  group('highlightLink', () {
    test('short text is the exact text, with - , & encoded', () {
      expect(
        highlightLink(
          'https://sarah-rogue.me/blog#top',
          'ARM64-ish, fast & small',
        ),
        'https://sarah-rogue.me/blog#:~:text=ARM64%2Dish%2C%20fast%20%26%20small',
      );
    });

    test('long text or text across blocks becomes a range of words', () {
      expect(
        highlightLink(
          'https://sarah-rogue.me/',
          'welcome to my website\nthe digital sandbox where we begin',
        ),
        'https://sarah-rogue.me/#:~:text=welcome%20to%20my,where%20we%20begin',
      );
    });

    test('no link for pages that are not on the web', () {
      expect(highlightLink('data:text/html,hi', 'hi'), isNull);
      expect(highlightLink(null, 'hi'), isNull);
      expect(highlightLink('https://sarah-rogue.me/', '  '), isNull);
    });
  });

  test('searchUrlFor puts the words where the engine wants them', () {
    expect(
      searchUrlFor('https://www.google.com/search?q={query}', ' my website '),
      'https://www.google.com/search?q=my+website',
    );
    expect(
      searchUrlFor('https://duckduckgo.com/?q=', 'a&b'),
      'https://duckduckgo.com/?q=a%26b',
    );
  });

  test('translateUrlFor asks Google Translate for the device language', () {
    final uri = Uri.parse(translateUrlFor('bonjour', 'en'));
    expect(uri.host, 'translate.google.com');
    expect(uri.queryParameters['tl'], 'en');
    expect(uri.queryParameters['sl'], 'auto');
    expect(uri.queryParameters['text'], 'bonjour');
    expect(translateTargetName('en'), 'English');
    expect(translateTargetName('xx'), 'xx');
  });

  test('readingModeDocument shows the article and runs no scripts', () {
    final html = readingModeDocument(
      title: 'A <b> title',
      baseUrl: 'https://sarah-rogue.me/post?a="1"',
      articleHtml: '<article><p>Hello</p></article>',
    );
    expect(html, contains("default-src 'none'"));
    expect(html, isNot(contains('script-src')));
    expect(html, contains('<title>A &lt;b&gt; title</title>'));
    expect(
      html,
      contains('<base href="https://sarah-rogue.me/post?a=&quot;1&quot;">'),
    );
    expect(html, contains('<body><article><p>Hello</p></article></body>'));
  });

  testWidgets('the menu is laid out as Chrome’s and each item does its job', (
    tester,
  ) async {
    final recorder = await _open(
      tester,
      _event(
        items: const <PageMenuExtensionItem>[
          PageMenuExtensionItem(
            extensionId: 'oldceeleldhonbafppcapldpdifcinji',
            itemKey: '1',
            title: 'Check text in Editor',
          ),
        ],
      ),
    );
    final labels = <String>[
      'Copy',
      'Copy link to highlight',
      'Search Google for “welcome to my website”',
      'Print…',
      'Open in reading mode',
      'Translate selection to English',
      'Check text in Editor',
      'Inspect',
    ];
    double lastY = -1;
    for (final label in labels) {
      final y = tester.getTopLeft(find.text(label)).dy;
      expect(y, greaterThan(lastY), reason: label);
      lastY = y;
    }
    expect(find.text('Ctrl+C'), findsOneWidget);
    expect(find.text('Ctrl+P'), findsOneWidget);
    expect(find.text('Alt+Shift+R'), findsOneWidget);
    expect(find.byType(PopupMenuDivider), findsNWidgets(2));

    await tester.tap(find.text('Check text in Editor'));
    await tester.pumpAndSettle();
    expect(recorder.calls, <String>[
      'restored',
      'ext:oldceeleldhonbafppcapldpdifcinji:1',
    ]);
    expect(find.text('Inspect'), findsNothing);

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Copy link to highlight'));
    await tester.pumpAndSettle();
    expect(
      recorder.calls.last,
      'link:https://sarah-rogue.me/#:~:text=welcome%20to%20my%20website',
    );
  });

  testWidgets(
    'no article: reading mode is greyed; no extensions: one divider',
    (tester) async {
      final recorder = await _open(tester, _event(hasArticle: false));
      await tester.tap(find.text('Open in reading mode'));
      await tester.pumpAndSettle();
      expect(recorder.calls, isEmpty);
      // Closed without a choice: the selection still comes back.
      await tester.tapAt(const Offset(5, 590));
      await tester.pumpAndSettle();
      expect(recorder.calls, <String>['restored']);
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.byType(PopupMenuDivider), findsOneWidget);
      await tester.tap(find.text('Search Google for “welcome to my website”'));
      await tester.pumpAndSettle();
      expect(recorder.calls, <String>[
        'restored',
        'restored',
        'search:welcome to my website',
      ]);
    },
  );

  test('the native event carries its items', () {
    final event = WebViewEvent.fromMap(<String, dynamic>{
      'type': 'onPageContextMenu',
      'x': 12,
      'y': 34.5,
      'selectionText': 'hi',
      'pageUrl': 'https://sarah-rogue.me/',
      'hasArticle': true,
      'extensionItems': <Object?>[
        <String, Object?>{
          'extensionId': 'a',
          'itemKey': '2',
          'title': 'Check',
          'enabled': false,
          'iconFile': '',
        },
        'junk',
      ],
    });
    expect(event, isA<PageContextMenuEvent>());
    event as PageContextMenuEvent;
    expect(event.x, 12);
    expect(event.y, 34.5);
    expect(event.hasArticle, isTrue);
    expect(event.extensionItems, hasLength(1));
    expect(event.extensionItems.single.enabled, isFalse);
    expect(event.extensionItems.single.iconFile, isNull);
  });

  testWidgets('in editable text it is Chrome’s editing menu, with Share', (
    tester,
  ) async {
    final recorder = await _open(
      tester,
      _event(
        editable: true,
        text: 'good morning',
        items: const <PageMenuExtensionItem>[
          PageMenuExtensionItem(
            extensionId: 'oldceeleldhonbafppcapldpdifcinji',
            itemKey: '1',
            title: 'Check text in Editor',
          ),
        ],
      ),
    );
    final labels = <String>[
      'Undo',
      'Redo',
      'Cut',
      'Copy',
      'Paste',
      'Paste as plain text',
      'Select all',
      'Search Google for “good morning”',
      'Share…',
      'Check text in Editor',
      'Inspect',
    ];
    double lastY = -1;
    for (final label in labels) {
      final y = tester.getTopLeft(find.text(label)).dy;
      expect(y, greaterThan(lastY), reason: label);
      lastY = y;
    }
    expect(find.text('Print…'), findsNothing);
    expect(find.text('Copy link to highlight'), findsNothing);
    await tester.tap(find.text('Paste as plain text'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Share…'));
    await tester.pumpAndSettle();
    expect(recorder.calls, <String>[
      'restored',
      'key:pastePlain',
      'restored',
      'share:good morning',
    ]);
  });

  testWidgets('in editable text with nothing selected, Cut and Copy are off', (
    tester,
  ) async {
    final recorder = await _open(tester, _event(editable: true, text: ''));
    expect(find.text('Share…'), findsNothing);
    expect(find.textContaining('Search Google'), findsNothing);
    await tester.tap(find.text('Cut'));
    await tester.pumpAndSettle();
    expect(recorder.calls, isEmpty);
    await tester.tap(find.text('Paste'));
    await tester.pumpAndSettle();
    expect(recorder.calls, <String>['restored', 'key:paste']);
  });

  testWidgets('on the page itself it is Chrome’s page menu', (tester) async {
    tester.view.physicalSize = const Size(1000, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final recorder = await _open(
      tester,
      _event(
        text: '',
        items: const <PageMenuExtensionItem>[
          PageMenuExtensionItem(
            extensionId: 'ihcjicgdanjaechkgeegckofjjedodee',
            itemKey: 'ads',
            title: 'Remove ads',
          ),
        ],
      ),
      canGoBack: true,
    );
    final labels = <String>[
      'Back',
      'Forward',
      'Reload',
      'Save as…',
      'Print…',
      'Cast…',
      'Search this tab with image search',
      'Open in reading mode',
      'Create QR code for this page',
      'Translate to English',
      'Remove ads',
      'View page source',
      'Inspect',
    ];
    double lastY = -1;
    for (final label in labels) {
      final y = tester.getTopLeft(find.text(label)).dy;
      expect(y, greaterThan(lastY), reason: label);
      lastY = y;
    }
    for (final shortcut in <String>[
      'Alt+Left arrow',
      'Alt+Right arrow',
      'Ctrl+R',
      'Ctrl+S',
      'Ctrl+P',
      'Alt+Shift+R',
      'Ctrl+U',
    ]) {
      expect(find.text(shortcut), findsOneWidget, reason: shortcut);
    }
    expect(find.byType(PopupMenuDivider), findsNWidgets(5));
    expect(find.text('Copy'), findsNothing);
    expect(find.textContaining('Search Google'), findsNothing);

    // Forward is greyed: there is nowhere to go forward to.
    await tester.tap(find.text('Forward'));
    await tester.pumpAndSettle();
    expect(recorder.calls, isEmpty);
    await tester.tapAt(const Offset(5, 1190));
    await tester.pumpAndSettle();

    final expected = <String, String>{
      'Back': 'back',
      'Reload': 'reload',
      'Save as…': 'saveAs',
      'Print…': 'print',
      'Cast…': 'cast',
      'Search this tab with image search': 'imageSearch',
      'Open in reading mode': 'reading',
      'Create QR code for this page': 'qr',
      'Translate to English': 'translatePage',
      'Remove ads': 'ext:ihcjicgdanjaechkgeegckofjjedodee:ads',
      'View page source': 'viewSource',
    };
    for (final entry in expected.entries) {
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(entry.key));
      await tester.pumpAndSettle();
      expect(recorder.calls.last, entry.value, reason: entry.key);
    }
  });

  testWidgets('without an engine with image search, that item is gone', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await _open(tester, _event(text: ''), imageSearch: false);
    expect(find.text('Search this tab with image search'), findsNothing);
    expect(find.text('Cast…'), findsOneWidget);
  });

  group('page helpers', () {
    test('Translate to … opens Google’s translation of the page', () {
      expect(
        translatePageUrlFor('https://sarah-rogue.me/a?b=1', 'en'),
        'https://translate.google.com/translate?sl=auto&tl=en&u=https%3A%2F%2Fsarah-rogue.me%2Fa%3Fb%3D1',
      );
    });

    test('image search needs Google as the engine', () {
      expect(hasImageSearch('https://www.google.com/search?q={query}'), isTrue);
      expect(hasImageSearch('https://www.google.co.uk/search?q='), isTrue);
      expect(hasImageSearch('https://duckduckgo.com/?q={query}'), isFalse);
      expect(hasImageSearch('https://google.evil.me/?q='), isFalse);
      expect(hasImageSearch('https://google.com.evil.me/?q='), isFalse);
      expect(hasImageSearch('https://www.google.com.au/search?q='), isTrue);
    });

    test('the image search page uploads the picture to Lens', () {
      final html = imageSearchDocument(
        Uint8List.fromList(<int>[1, 2, 3]),
        languageCode: 'en',
      );
      expect(
        html,
        contains('action="https://lens.google.com/v3/upload?hl=en&amp;st='),
      );
      expect(html, contains('name="encoded_image"'));
      expect(html, contains('atob("AQID")'));
      expect(html, contains('f.submit()'));
    });

    test('view source numbers lines and colours the markup', () {
      final html = viewSourceDocument(
        url: 'https://sarah-rogue.me/',
        source:
            '<!DOCTYPE html>\r\n<a href="/x" hidden>Hi & bye</a>\n'
            '<!-- two\nlines --><script>1<2</script>',
      );
      expect(
        html,
        contains('<title>view-source:https://sarah-rogue.me/</title>'),
      );
      expect(html, contains("default-src 'none'"));
      expect(
        html,
        contains(
          '<td class="n">1</td><td class="c"><span class="m">&lt;!DOCTYPE html&gt;</span></td>',
        ),
      );
      expect(
        html,
        contains(
          '<span class="t">&lt;a </span><span class="a">href</span>='
          '<span class="v">"/x"</span><span class="t"> </span>'
          '<span class="a">hidden</span><span class="t">&gt;</span>'
          'Hi &amp; bye<span class="t">&lt;/a&gt;</span>',
        ),
      );
      // A comment over two lines is coloured on both.
      expect(
        html,
        contains(
          '<td class="n">3</td><td class="c"><span class="m">&lt;!-- two</span></td>',
        ),
      );
      expect(
        html,
        contains(
          '<td class="n">4</td><td class="c"><span class="m">lines --&gt;</span>',
        ),
      );
      expect(html, isNot(contains('<script>')));
      expect('<td class="n">'.allMatches(html), hasLength(4));
    });
  });
}
