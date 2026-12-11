import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../contracts/webview_port.dart';

/// What Rogue's page menu ([showPageContextMenu]) can do. The shell does
/// each one.
abstract interface class PageContextMenuActions {
  void copy(String text);
  void copyLinkToHighlight(String link);
  void search(String text);
  void print();
  void openReadingMode();
  void translate(String text);
  void clickExtensionItem(PageMenuExtensionItem item);
  void inspect();
  void editKey(PageEditKey key);
  void share(String text);
  void back();
  void forward();
  void reload();
  void saveAs();
  void cast();
  void searchTabWithImage();
  void createQrCode();
  void translatePage();
  void viewSource();
}

/// Chrome's limit for the selection in "Search … for “…”"
/// (RenderViewContextMenu's kMaxSelectionTextLength).
const int kMaxMenuSelectionLength = 50;

/// The selection as Chrome shows it in a menu item: whitespace collapsed,
/// cut at a word break to [kMaxMenuSelectionLength] characters, with an
/// ellipsis when cut.
String elidedSelection(String text) {
  final collapsed = text.trim().replaceAll(RegExp(r'\s+'), ' ');
  if (collapsed.length <= kMaxMenuSelectionLength) return collapsed;
  final cut = collapsed.substring(0, kMaxMenuSelectionLength);
  final space = cut.lastIndexOf(' ');
  final head = space > 0 ? cut.substring(0, space) : cut;
  return '$head…';
}

/// Blink's limit for a highlight link's exact text
/// (TextFragmentSelectorGenerator's kExactTextMaxChars).
const int kExactTextMaxChars = 300;

/// Words kept at each end of a long highlight (Blink's kMinWordCount).
const int kHighlightRangeWords = 3;

/// The page's link with a text fragment for [text], as Chrome's "Copy link
/// to highlight" makes: the text itself when short and in one block,
/// otherwise its first and last words as a range. Null when [pageUrl] isn't
/// a web page or there is no text.
String? highlightLink(String? pageUrl, String text) {
  final uri = pageUrl == null ? null : Uri.tryParse(pageUrl);
  if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
    return null;
  }
  final collapsed = text.trim().replaceAll(RegExp(r'\s+'), ' ');
  if (collapsed.isEmpty) return null;
  final oneBlock = !text.trim().contains('\n');
  final String directive;
  if (oneBlock && collapsed.length <= kExactTextMaxChars) {
    directive = _encodeFragmentText(collapsed);
  } else {
    final words = collapsed.split(' ');
    if (words.length <= kHighlightRangeWords * 2) {
      directive = _encodeFragmentText(collapsed);
    } else {
      final start = words.take(kHighlightRangeWords).join(' ');
      final end = words.skip(words.length - kHighlightRangeWords).join(' ');
      directive = '${_encodeFragmentText(start)},${_encodeFragmentText(end)}';
    }
  }
  final base = pageUrl!.split('#').first;
  return '$base#:~:text=$directive';
}

/// Percent-encodes text for a text directive; `-`, `,` and `&` have
/// meanings there, so they are encoded too.
String _encodeFragmentText(String text) =>
    Uri.encodeComponent(text).replaceAll('-', '%2D');

/// The search engine's results page for [text] ([engineUrl] has `{query}`
/// where the words go, or takes them at its end).
String searchUrlFor(String engineUrl, String text) {
  final query = Uri.encodeQueryComponent(text.trim());
  return engineUrl.contains('{query}')
      ? engineUrl.replaceAll('{query}', query)
      : '$engineUrl$query';
}

/// Google Translate with [text], from whatever language it is into
/// [languageCode].
String translateUrlFor(String text, String languageCode) =>
    Uri.https('translate.google.com', '/', <String, String>{
      'sl': 'auto',
      'tl': languageCode,
      'text': text.trim(),
      'op': 'translate',
    }).toString();

/// Reading mode's page: the page's `<article>` alone, readable, with links
/// and pictures still found from [baseUrl], and no scripts (its CSP lets
/// none run).
String readingModeDocument({
  required String title,
  required String baseUrl,
  required String articleHtml,
}) {
  final escapedTitle = const HtmlEscape().convert(title);
  final escapedBase = const HtmlEscape(HtmlEscapeMode.attribute)
      .convert(baseUrl);
  return '<!DOCTYPE html>\n'
      '<html><head><meta charset="utf-8">'
      '<meta http-equiv="Content-Security-Policy" content="default-src \'none\'; '
      'img-src * data:; media-src *; style-src \'unsafe-inline\'">'
      '<meta name="viewport" content="width=device-width, initial-scale=1">'
      '<base href="$escapedBase">'
      '<title>$escapedTitle</title>'
      '<style>'
      ':root{color-scheme:light dark}'
      'body{margin:0;padding:48px 24px;font:20px/1.6 system-ui,sans-serif}'
      'article{max-width:42em;margin:0 auto}'
      'img,video,figure{max-width:100%;height:auto}'
      'pre{overflow:auto}'
      '</style></head><body>$articleHtml</body></html>';
}

/// Google's page translation for [pageUrl] into [languageCode], as
/// Chrome's "Translate to …" shows the page translated.
String translatePageUrlFor(String pageUrl, String languageCode) => Uri.https(
  'translate.google.com',
  '/translate',
  <String, String>{'sl': 'auto', 'tl': languageCode, 'u': pageUrl},
).toString();

/// Whether "Search this tab with image search" can go to [engineUrl]: Chrome
/// shows it only for an engine with image search, which here is Google's
/// (Google Lens).
bool hasImageSearch(String engineUrl) {
  final host = Uri.tryParse(engineUrl.replaceAll('{query}', ''))?.host ?? '';
  // google.com, google.<country>, google.co.<country>, google.com.<country>.
  return RegExp(r'^(www\.)?google\.(com|[a-z]{2}|co\.[a-z]{2}|com\.[a-z]{2})$')
      .hasMatch(host);
}

/// A page that sends [jpeg] (a picture of the tab) to Google Lens, as
/// Chrome's "Search this tab with image search" uploads it. Lens takes the
/// picture as a form upload, so the page builds the form and sends it.
String imageSearchDocument(Uint8List jpeg, {required String languageCode}) {
  final action = Uri.https('lens.google.com', '/v3/upload', <String, String>{
    'hl': languageCode,
    'st': '${DateTime.now().millisecondsSinceEpoch}',
  }).toString();
  final escapedAction = const HtmlEscape(HtmlEscapeMode.attribute)
      .convert(action);
  return '<!DOCTYPE html>\n'
      '<html><head><meta charset="utf-8"><title>Image search</title>'
      '<meta name="viewport" content="width=device-width, initial-scale=1">'
      '<style>:root{color-scheme:light dark}'
      'body{font:16px system-ui,sans-serif;display:grid;place-items:center;'
      'height:100vh;margin:0}</style></head><body>'
      '<p>Searching with Google Lens…</p>'
      '<form id="f" method="post" enctype="multipart/form-data" '
      'action="$escapedAction">'
      '<input type="file" name="encoded_image" hidden></form>'
      '<script>(function(){'
      'var b=atob("${base64Encode(jpeg)}"),a=new Uint8Array(b.length);'
      'for(var i=0;i<b.length;i++)a[i]=b.charCodeAt(i);'
      'var t=new DataTransfer();'
      't.items.add(new File([a],"tab.jpg",{type:"image/jpeg"}));'
      'var f=document.getElementById("f");f.encoded_image.files=t.files;'
      'f.submit();})();</script></body></html>';
}

/// "View page source": [source] as Chrome's view-source page shows it, with
/// line numbers and HTML's tags, attributes and comments coloured. It runs
/// no scripts.
String viewSourceDocument({required String url, required String source}) {
  const escape = HtmlEscape(HtmlEscapeMode.element);
  // Comments and tags can span lines, so the colouring is done on the whole
  // source, then cut into lines, each line closing its open spans and the
  // next reopening them.
  final marked = _highlightHtml(source.replaceAll('\r\n', '\n'), escape);
  final body = StringBuffer();
  final open = <String>[];
  final span = RegExp(r'<span class="(\w)">|</span>');
  var number = 0;
  for (final line in marked.split('\n')) {
    number++;
    final reopened = open.map((c) => '<span class="$c">').join();
    for (final m in span.allMatches(line)) {
      if (m.group(1) != null) {
        open.add(m.group(1)!);
      } else if (open.isNotEmpty) {
        open.removeLast();
      }
    }
    body.write(
      '<tr><td class="n">$number</td>'
      '<td class="c">$reopened$line${'</span>' * open.length}</td></tr>',
    );
  }
  final title = escape.convert('view-source:$url');
  return '<!DOCTYPE html>\n'
      '<html><head><meta charset="utf-8">'
      '<meta http-equiv="Content-Security-Policy" content="default-src \'none\'; '
      'style-src \'unsafe-inline\'">'
      '<meta name="viewport" content="width=device-width, initial-scale=1">'
      '<title>$title</title><style>'
      ':root{color-scheme:light dark}'
      'body{margin:0;font:13px/1.5 ui-monospace,monospace}'
      'table{border-collapse:collapse}'
      'td.n{color:GrayText;text-align:right;padding:0 12px 0 8px;'
      'user-select:none;vertical-align:top}'
      'td.c{white-space:pre-wrap;word-break:break-all}'
      '.t{color:#881280}.a{color:#994500}.v{color:#1a1aa6}.m{color:#236e25}'
      '@media (prefers-color-scheme:dark){.t{color:#5db0d7}.a{color:#9bbbdc}'
      '.v{color:#f29766}.m{color:#898989}}'
      '</style></head><body><table>$body</table></body></html>';
}

/// HTML with its markup wrapped in spans: `t` tags, `a` attribute names,
/// `v` attribute values, `m` comments and doctypes.
String _highlightHtml(String source, HtmlEscape escape) {
  final out = StringBuffer();
  final token = RegExp(r'<!--[\s\S]*?(?:-->|$)|<![^>]*>?|</?[A-Za-z][^>]*>?');
  var at = 0;
  for (final m in token.allMatches(source)) {
    out.write(escape.convert(source.substring(at, m.start)));
    final text = m.group(0)!;
    out.write(
      text.startsWith('<!')
          ? '<span class="m">${escape.convert(text)}</span>'
          : _highlightTag(text, escape),
    );
    at = m.end;
  }
  out.write(escape.convert(source.substring(at)));
  return out.toString();
}

String _highlightTag(String tag, HtmlEscape escape) {
  final name = RegExp(r'^</?[A-Za-z][^\s/>]*').firstMatch(tag)!;
  final out = StringBuffer('<span class="t">${escape.convert(name[0]!)}');
  final part = RegExp(
    r'([^\s=/>]+)(\s*=\s*)("[^"]*"?|'
    "'[^']*'?"
    r'|[^\s>]*)|([^\s=/>]+)|(\s+|/|>|=)',
  );
  for (final m in part.allMatches(tag, name.end)) {
    final attribute = m[1] ?? m[4];
    if (attribute == null) {
      out.write(escape.convert(m[0]!));
      continue;
    }
    out.write('</span><span class="a">${escape.convert(attribute)}</span>');
    if (m[1] != null) {
      out.write(
        '${escape.convert(m[2]!)}<span class="v">${escape.convert(m[3]!)}</span>',
      );
    }
    out.write('<span class="t">');
  }
  out.write('</span>');
  return out.toString();
}

/// "Translate selection to …": the device's language, by its own name for
/// the common ones, as Chrome names the target language.
String translateTargetName(String languageCode) =>
    _languageNames[languageCode] ?? languageCode;

const Map<String, String> _languageNames = <String, String>{
  'en': 'English',
  'es': 'Spanish',
  'fr': 'French',
  'de': 'German',
  'it': 'Italian',
  'pt': 'Portuguese',
  'nl': 'Dutch',
  'sv': 'Swedish',
  'da': 'Danish',
  'nb': 'Norwegian',
  'fi': 'Finnish',
  'pl': 'Polish',
  'cs': 'Czech',
  'ru': 'Russian',
  'uk': 'Ukrainian',
  'tr': 'Turkish',
  'el': 'Greek',
  'he': 'Hebrew',
  'ar': 'Arabic',
  'hi': 'Hindi',
  'ja': 'Japanese',
  'ko': 'Korean',
  'zh': 'Chinese',
};

/// Shows Rogue's menu for a right-click at [position] (global), laid out as
/// Chrome's. On selected text: Copy, Copy link to highlight, Search, Print,
/// Open in reading mode, Translate. In editable text: Undo, Redo, Cut,
/// Copy, Paste, Paste as plain text, Select all, then Search and Share when
/// text is selected. On the page itself: Back, Forward, Reload, Save as,
/// Print, Cast, image search, reading mode, Create QR code, Translate. Then
/// the extensions' items, View page source on the page itself, and Inspect.
Future<void> showPageContextMenu({
  required BuildContext context,
  required Offset position,
  required PageContextMenuEvent event,
  required String searchEngineName,
  required String translateTarget,
  required PageContextMenuActions actions,
  Future<void> Function()? onClosed,
  bool canGoBack = false,
  bool canGoForward = false,
  bool imageSearch = true,
}) async {
  final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
  final link = highlightLink(event.pageUrl, event.selectionText);
  final shown = elidedSelection(event.selectionText);
  final hasText = event.selectionText.trim().isNotEmpty;
  final onPage = !hasText && !event.editable;
  final readingMode = _item(
    key: const ValueKey<String>('pageMenuReadingMode'),
    label: 'Open in reading mode',
    shortcut: 'Alt+Shift+R',
    enabled: event.hasArticle,
    run: actions.openReadingMode,
  );
  final print = _item(
    key: const ValueKey<String>('pageMenuPrint'),
    label: 'Print…',
    shortcut: 'Ctrl+P',
    run: actions.print,
  );
  PopupMenuItem<VoidCallback> editItem(
    String name,
    String label,
    String shortcut,
    PageEditKey key, {
    bool enabled = true,
  }) => _item(
    key: ValueKey<String>('pageMenu_$name'),
    label: label,
    shortcut: shortcut,
    enabled: enabled,
    run: () => actions.editKey(key),
  );
  final search = _item(
    key: const ValueKey<String>('pageMenuSearch'),
    label: 'Search $searchEngineName for “$shown”',
    run: () => actions.search(event.selectionText),
  );
  final entries = <PopupMenuEntry<VoidCallback>>[
    if (event.editable) ...<PopupMenuEntry<VoidCallback>>[
      // Chrome's menu in editable text, with Share as Android has it.
      editItem('undo', 'Undo', 'Ctrl+Z', PageEditKey.undo),
      editItem('redo', 'Redo', 'Ctrl+Shift+Z', PageEditKey.redo),
      const PopupMenuDivider(),
      editItem('cut', 'Cut', 'Ctrl+X', PageEditKey.cut, enabled: hasText),
      editItem('copy', 'Copy', 'Ctrl+C', PageEditKey.copy, enabled: hasText),
      editItem('paste', 'Paste', 'Ctrl+V', PageEditKey.paste),
      editItem(
        'pastePlain',
        'Paste as plain text',
        'Ctrl+Shift+V',
        PageEditKey.pastePlain,
      ),
      editItem('selectAll', 'Select all', 'Ctrl+A', PageEditKey.selectAll),
      if (hasText) ...<PopupMenuEntry<VoidCallback>>[
        const PopupMenuDivider(),
        search,
        _item(
          key: const ValueKey<String>('pageMenuShare'),
          label: 'Share…',
          run: () => actions.share(event.selectionText),
        ),
      ],
    ] else if (onPage) ...<PopupMenuEntry<VoidCallback>>[
      _item(
        key: const ValueKey<String>('pageMenuBack'),
        label: 'Back',
        shortcut: 'Alt+Left arrow',
        enabled: canGoBack,
        run: actions.back,
      ),
      _item(
        key: const ValueKey<String>('pageMenuForward'),
        label: 'Forward',
        shortcut: 'Alt+Right arrow',
        enabled: canGoForward,
        run: actions.forward,
      ),
      _item(
        key: const ValueKey<String>('pageMenuReload'),
        label: 'Reload',
        shortcut: 'Ctrl+R',
        run: actions.reload,
      ),
      const PopupMenuDivider(),
      _item(
        key: const ValueKey<String>('pageMenuSaveAs'),
        label: 'Save as…',
        shortcut: 'Ctrl+S',
        run: actions.saveAs,
      ),
      print,
      _item(
        key: const ValueKey<String>('pageMenuCast'),
        label: 'Cast…',
        run: actions.cast,
      ),
      if (imageSearch)
        _item(
          key: const ValueKey<String>('pageMenuImageSearch'),
          label: 'Search this tab with image search',
          leading: const Icon(Icons.search, size: 18),
          run: actions.searchTabWithImage,
        ),
      readingMode,
      const PopupMenuDivider(),
      _item(
        key: const ValueKey<String>('pageMenuQrCode'),
        label: 'Create QR code for this page',
        leading: const Icon(Icons.qr_code_2, size: 18),
        run: actions.createQrCode,
      ),
      const PopupMenuDivider(),
      _item(
        key: const ValueKey<String>('pageMenuTranslatePage'),
        label: 'Translate to $translateTarget',
        leading: const Icon(Icons.translate, size: 18),
        run: actions.translatePage,
      ),
    ] else ...<PopupMenuEntry<VoidCallback>>[
      _item(
        key: const ValueKey<String>('pageMenuCopy'),
        label: 'Copy',
        shortcut: 'Ctrl+C',
        run: () => actions.copy(event.selectionText),
      ),
      _item(
        key: const ValueKey<String>('pageMenuCopyLink'),
        label: 'Copy link to highlight',
        enabled: link != null,
        run: () => actions.copyLinkToHighlight(link!),
      ),
      search,
      print,
      readingMode,
      _item(
        key: const ValueKey<String>('pageMenuTranslate'),
        label: 'Translate selection to $translateTarget',
        run: () => actions.translate(event.selectionText),
      ),
    ],
    if (event.extensionItems.isNotEmpty) ...<PopupMenuEntry<VoidCallback>>[
      const PopupMenuDivider(),
      for (final item in event.extensionItems)
        _item(
          key: ValueKey<String>(
            'pageMenuExtension_${item.extensionId}_${item.itemKey}',
          ),
          label: item.title,
          enabled: item.enabled,
          leading: item.checkable
              ? Icon(item.checked ? Icons.check : null, size: 18)
              : _ExtensionItemIcon(path: item.iconFile),
          run: () => actions.clickExtensionItem(item),
        ),
    ],
    const PopupMenuDivider(),
    if (onPage)
      _item(
        key: const ValueKey<String>('pageMenuViewSource'),
        label: 'View page source',
        shortcut: 'Ctrl+U',
        run: actions.viewSource,
      ),
    _item(
      key: const ValueKey<String>('pageMenuInspect'),
      label: 'Inspect',
      run: actions.inspect,
    ),
  ];
  final chosen = await showMenu<VoidCallback>(
    context: context,
    position: RelativeRect.fromRect(
      Rect.fromLTWH(position.dx, position.dy, 0, 0),
      Offset.zero & overlay.size,
    ),
    constraints: const BoxConstraints(minWidth: 320, maxWidth: 560),
    popUpAnimationStyle: AnimationStyle.noAnimation,
    items: entries,
  );
  // The page gets its selection back before the item runs, so an item that
  // reads it (Print, an extension's) finds it, as in Chrome.
  await onClosed?.call().catchError((Object _) {});
  chosen?.call();
}

PopupMenuItem<VoidCallback> _item({
  required Key key,
  required String label,
  required VoidCallback run,
  String? shortcut,
  bool enabled = true,
  Widget? leading,
}) {
  return PopupMenuItem<VoidCallback>(
    key: key,
    value: run,
    enabled: enabled,
    height: 40,
    child: Builder(
      builder: (context) {
        final theme = Theme.of(context);
        return Row(
          children: <Widget>[
            SizedBox(width: 28, child: leading),
            Expanded(
              child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
            if (shortcut != null) ...<Widget>[
              const SizedBox(width: 32),
              Text(
                shortcut,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ],
        );
      },
    ),
  );
}

/// An extension's icon by its item, as Chrome shows it.
class _ExtensionItemIcon extends StatelessWidget {
  const _ExtensionItemIcon({this.path});

  final String? path;

  @override
  Widget build(BuildContext context) {
    final path = this.path;
    final fallback = Icon(
      Icons.extension,
      size: 18,
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    );
    if (path == null) {
      return Align(alignment: Alignment.centerLeft, child: fallback);
    }
    return Align(
      alignment: Alignment.centerLeft,
      child: Image.file(
        File(path),
        width: 18,
        height: 18,
        fit: BoxFit.contain,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, _, _) => fallback,
      ),
    );
  }
}
