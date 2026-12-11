import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';

import 'models.dart';

const String kWebViewPlatformViewType = 'rogue_browser/webview';

String webViewMethodChannelName(int viewId) => 'rogue_browser/webview/$viewId';

String webViewEventChannelName(int viewId) =>
    'rogue_browser/webview/$viewId/events';

/// The editing items of Rogue's page menu, each sent as its key chord.
enum PageEditKey { undo, redo, cut, copy, paste, pastePlain, selectAll }

enum WebViewEditCommand {
  cut,
  copy,
  paste,
  selectAll,
}

@immutable
class WebViewCreationParams {
  const WebViewCreationParams({
    required this.tabId,
    required this.profileId,
    this.incognito = false,
    this.initialUrl = 'about:blank',
    this.userAgent = kDefaultDesktopUserAgent,
    this.isPwa = false,
    this.supportsNewWindows = false,
    this.adoptWindowId,
    this.isExtensionPopup = false,
    this.mutedSites = const <String>[],
  });

  final String tabId;
  final String profileId;
  final bool incognito;
  final String initialUrl;
  final String userAgent;
  final bool isPwa;

  /// Whether `window.open` in this view opens a new tab (a
  /// [CreateWindowEvent]) instead of loading the page in this view.
  final bool supportsNewWindows;

  /// The window a page opened with `window.open` that this view shows (from
  /// [CreateWindowEvent.windowId]); its page is already loading.
  final int? adoptWindowId;

  /// An extension's toolbar popup: shown at 100%, never zoomed, its layout
  /// as wide as the view (as Chrome's popups), however the view is resized.
  final bool isExtensionPopup;

  /// The origins whose sound is muted ("Mute site"): a page from one, and
  /// its frames, start muted.
  final List<String> mutedSites;

  Map<String, dynamic> toCreationParams() {
    return <String, dynamic>{
      'tabId': tabId,
      'profileId': profileId,
      'incognito': incognito,
      'initialUrl': initialUrl,
      'userAgent': userAgent,
      'isPwa': isPwa,
      if (supportsNewWindows) 'supportsNewWindows': true,
      if (adoptWindowId != null) 'adoptWindowId': adoptWindowId,
      if (isExtensionPopup) 'isExtensionPopup': true,
      if (mutedSites.isNotEmpty) 'mutedSites': mutedSites,
    };
  }
}

sealed class WebViewEvent {
  const WebViewEvent();

  factory WebViewEvent.fromMap(Map<String, dynamic> map) {
    final type = map['type'] as String?;
    switch (type) {
      case 'onPageStarted':
        return PageStartedEvent(map['url'] as String? ?? '');
      case 'onPageFinished':
        return PageFinishedEvent(
          map['url'] as String? ?? '',
          title: map['title'] as String?,
          canGoBack: map['canGoBack'] as bool?,
          canGoForward: map['canGoForward'] as bool?,
        );
      case 'onProgressChanged':
        return ProgressChangedEvent(
          (map['progress'] as num?)?.toInt() ?? 0,
        );
      case 'onTitleChanged':
        return TitleChangedEvent(map['title'] as String? ?? '');
      case 'onFaviconChanged':
        return FaviconChangedEvent(
          faviconUrl: map['faviconUrl'] as String?,
          faviconBase64: map['faviconBase64'] as String?,
        );
      case 'onFindResult':
        final rawResult = map['result'];
        final resultMap = rawResult is Map
            ? Map<String, dynamic>.from(rawResult)
            : map;
        return FindResultEvent(FindResult.fromJson(resultMap));
      case 'onDownloadRequested':
        return DownloadRequestedEvent(
          url: map['url'] as String? ?? '',
          suggestedFilename: map['suggestedFilename'] as String?,
          mimeType: map['mimeType'] as String?,
          contentDisposition: map['contentDisposition'] as String?,
          contentLength: (map['contentLength'] as num?)?.toInt(),
          userAgent: map['userAgent'] as String?,
        );
      case 'onCwsInstallRequested':
        return CwsInstallRequestedEvent(
          extensionId: map['extensionId'] as String? ?? '',
          crxUrl: map['crxUrl'] as String?,
          pageUrl: map['pageUrl'] as String?,
        );
      case 'onCwsApiCall':
        return CwsApiCallEvent(
          requestId: map['requestId'] as String? ?? '',
          method: map['method'] as String? ?? '',
          args: _parseArgs(map['args'], map['argsJson']),
          pageUrl: map['pageUrl'] as String?,
        );
      case 'onExtensionApiCall':
        return ExtensionApiCallEvent(
          requestId: map['requestId'] as String? ?? '',
          extensionId: map['extensionId'] as String? ?? '',
          namespace: map['namespace'] as String? ?? '',
          method: map['method'] as String? ?? '',
          args: _parseArgs(map['args'], map['argsJson']),
          pageUrl: map['pageUrl'] as String?,
          frameId: (map['frameId'] as num?)?.toInt() ?? 0,
        );
      case 'onFullscreenChanged':
        return FullscreenChangedEvent(map['isFullscreen'] as bool? ?? false);
      case 'onCreateWindow':
        return CreateWindowEvent(
          windowId: (map['windowId'] as num?)?.toInt() ?? 0,
          isDialog: map['isDialog'] as bool? ?? false,
          isUserGesture: map['isUserGesture'] as bool? ?? false,
        );
      case 'onCloseWindow':
        return const CloseWindowEvent();
      case 'onExtensionPageSize':
        return ExtensionPageSizeEvent(
          width: (map['width'] as num?)?.toDouble() ?? 0,
          height: (map['height'] as num?)?.toDouble() ?? 0,
        );
      case 'onHttpAuthRequest':
        return HttpAuthRequestEvent(
          requestId: map['requestId'] as String? ?? '',
          host: map['host'] as String? ?? '',
          realm: map['realm'] as String? ?? '',
          origin: map['origin'] as String?,
        );
      case 'onExtensionMenuItemClicked':
        return ExtensionMenuItemClickedEvent(
          extensionId: map['extensionId'] as String? ?? '',
          itemKey: map['itemKey'] as String? ?? '',
          pageUrl: map['pageUrl'] as String?,
          selectionText: map['selectionText'] as String? ?? '',
          editable: map['editable'] as bool? ?? false,
        );
      case 'onBrowserShortcut':
        return BrowserShortcutEvent(map['command'] as String? ?? '');
      case 'onPageContextMenu':
        final rawItems = map['extensionItems'];
        return PageContextMenuEvent(
          x: (map['x'] as num?)?.toDouble() ?? 0,
          y: (map['y'] as num?)?.toDouble() ?? 0,
          selectionText: map['selectionText'] as String? ?? '',
          pageUrl: map['pageUrl'] as String?,
          pageTitle: map['pageTitle'] as String?,
          hasArticle: map['hasArticle'] as bool? ?? false,
          editable: map['editable'] as bool? ?? false,
          extensionItems: <PageMenuExtensionItem>[
            if (rawItems is List)
              for (final item in rawItems)
                if (item is Map)
                  PageMenuExtensionItem.fromMap(
                    Map<String, dynamic>.from(item),
                  ),
          ],
        );
      case 'onMediaStateChanged':
        final rawState = map['state'];
        final stateMap = rawState is Map
            ? Map<String, dynamic>.from(rawState)
            : map;
        return MediaStateChangedEvent(MediaState.fromJson(stateMap));
      default:
        throw ArgumentError.value(type, 'type', 'Unknown WebViewEvent type');
    }
  }

  static Map<String, dynamic> _parseArgs(dynamic args, dynamic argsJson) {
    if (args is Map) {
      return Map<String, dynamic>.from(args);
    }
    if (argsJson is String && argsJson.isNotEmpty) {
      final decoded = jsonDecode(argsJson);
      if (decoded is Map) {
        return Map<String, dynamic>.from(decoded);
      }
    }
    return const <String, dynamic>{};
  }
}

final class PageStartedEvent extends WebViewEvent {
  const PageStartedEvent(this.url);

  final String url;
}

final class PageFinishedEvent extends WebViewEvent {
  const PageFinishedEvent(
    this.url, {
    this.title,
    this.canGoBack,
    this.canGoForward,
  });

  final String url;
  final String? title;
  final bool? canGoBack;
  final bool? canGoForward;
}

final class ProgressChangedEvent extends WebViewEvent {
  const ProgressChangedEvent(this.progress);

  final int progress;
}

final class TitleChangedEvent extends WebViewEvent {
  const TitleChangedEvent(this.title);

  final String title;
}

final class FaviconChangedEvent extends WebViewEvent {
  const FaviconChangedEvent({
    this.faviconUrl,
    this.faviconBase64,
  });

  final String? faviconUrl;
  final String? faviconBase64;
}

final class FindResultEvent extends WebViewEvent {
  const FindResultEvent(this.result);

  final FindResult result;
}

final class DownloadRequestedEvent extends WebViewEvent {
  const DownloadRequestedEvent({
    required this.url,
    this.suggestedFilename,
    this.mimeType,
    this.contentDisposition,
    this.contentLength,
    this.userAgent,
  });

  final String url;
  final String? suggestedFilename;
  final String? mimeType;
  final String? contentDisposition;
  final int? contentLength;
  final String? userAgent;
}

final class CwsInstallRequestedEvent extends WebViewEvent {
  const CwsInstallRequestedEvent({
    required this.extensionId,
    this.crxUrl,
    this.pageUrl,
  });

  final String extensionId;
  final String? crxUrl;
  final String? pageUrl;
}

/// The Chrome Web Store page called `chrome.webstorePrivate` or
/// `chrome.management` (provided by the native store shim). Answer with
/// [WebViewControllerPort.respondCwsCall].
final class CwsApiCallEvent extends WebViewEvent {
  const CwsApiCallEvent({
    required this.requestId,
    required this.method,
    this.args = const <String, dynamic>{},
    this.pageUrl,
  });

  final String requestId;
  final String method;
  final Map<String, dynamic> args;

  /// The origin of the calling page, as WebView reports it.
  final String? pageUrl;
}

final class ExtensionApiCallEvent extends WebViewEvent {
  const ExtensionApiCallEvent({
    required this.requestId,
    required this.extensionId,
    required this.namespace,
    required this.method,
    this.args = const <String, dynamic>{},
    this.pageUrl,
    this.frameId = 0,
  });

  final String requestId;
  final String extensionId;
  final String namespace;
  final String method;
  final Map<String, dynamic> args;

  /// URL of the page that made the call, as reported by the native WebView.
  final String? pageUrl;

  /// 0: the tab's top document; otherwise the frame of an extension page
  /// shown inside it.
  final int frameId;
}

final class FullscreenChangedEvent extends WebViewEvent {
  const FullscreenChangedEvent(this.isFullscreen);

  final bool isFullscreen;
}

final class MediaStateChangedEvent extends WebViewEvent {
  const MediaStateChangedEvent(this.state);

  final MediaState state;
}

/// The page called `window.open`: open a tab showing window [windowId]
/// (pass it as [WebViewCreationParams.adoptWindowId]).
final class CreateWindowEvent extends WebViewEvent {
  const CreateWindowEvent({
    required this.windowId,
    this.isDialog = false,
    this.isUserGesture = false,
  });

  final int windowId;
  final bool isDialog;
  final bool isUserGesture;
}

/// The page called `window.close()`.
final class CloseWindowEvent extends WebViewEvent {
  const CloseWindowEvent();
}

/// A server asked for HTTP authentication: show Chrome's "Sign in" dialog,
/// then answer with [WebViewControllerPort.respondHttpAuth].
final class HttpAuthRequestEvent extends WebViewEvent {
  const HttpAuthRequestEvent({
    required this.requestId,
    required this.host,
    required this.realm,
    this.origin,
  });

  final String requestId;
  final String host;
  final String realm;

  /// "scheme://host[:port]" of the request, when known; else only [host] is.
  final String? origin;
}

/// The user chose an extension's item in the menu over the page's text:
/// [ExtensionService.clickPageMenuItem] fires its contextMenus.onClicked.
final class ExtensionMenuItemClickedEvent extends WebViewEvent {
  const ExtensionMenuItemClickedEvent({
    required this.extensionId,
    required this.itemKey,
    this.pageUrl,
    this.selectionText = '',
    this.editable = false,
  });

  final String extensionId;

  /// The item's key in the extension's items (its ID as a string).
  final String itemKey;
  final String? pageUrl;
  final String selectionText;
  final bool editable;
}

/// A browser shortcut typed while the page had the keyboard: Chrome's
/// reserved ones (new tab, close tab, reopen a closed tab, new incognito)
/// always, the rest when the page didn't take the key. [command] is one of
/// newTab, closeTab, reopenTab, newIncognitoTab, focusOmnibox, find,
/// toggleBookmarksBar, reload, hardReload, print, readingMode,
/// toggleFullscreen, back, forward.
final class BrowserShortcutEvent extends WebViewEvent {
  const BrowserShortcutEvent(this.command);

  final String command;
}

/// A mouse right-click on selected or editable text, for Rogue's own menu (WebView's
/// was kept from showing). [x] and [y] are where, in logical pixels from
/// the WebView's top left.
final class PageContextMenuEvent extends WebViewEvent {
  const PageContextMenuEvent({
    required this.x,
    required this.y,
    required this.selectionText,
    this.pageUrl,
    this.pageTitle,
    this.hasArticle = false,
    this.editable = false,
    this.extensionItems = const <PageMenuExtensionItem>[],
  });

  final double x;
  final double y;
  final String selectionText;
  final String? pageUrl;
  final String? pageTitle;

  /// The page has an `<article>`, which reading mode shows.
  final bool hasArticle;

  /// The click was in text the user can edit ([selectionText] may be
  /// empty then).
  final bool editable;

  /// The extensions' items that match, in order.
  final List<PageMenuExtensionItem> extensionItems;
}

/// An extension's item in Rogue's page menu.
@immutable
class PageMenuExtensionItem {
  const PageMenuExtensionItem({
    required this.extensionId,
    required this.itemKey,
    required this.title,
    this.enabled = true,
    this.checkable = false,
    this.checked = false,
    this.iconFile,
  });

  factory PageMenuExtensionItem.fromMap(Map<String, dynamic> map) {
    final icon = map['iconFile'];
    return PageMenuExtensionItem(
      extensionId: map['extensionId'] as String? ?? '',
      itemKey: map['itemKey'] as String? ?? '',
      title: map['title'] as String? ?? '',
      enabled: map['enabled'] as bool? ?? true,
      checkable: map['checkable'] as bool? ?? false,
      checked: map['checked'] as bool? ?? false,
      iconFile: icon is String && icon.isNotEmpty ? icon : null,
    );
  }

  final String extensionId;
  final String itemKey;
  final String title;
  final bool enabled;
  final bool checkable;
  final bool checked;

  /// The extension's icon file, shown by the item as in Chrome.
  final String? iconFile;
}

/// The size an extension page's content wants, in CSS pixels: its
/// max-content width (at most 800) and its height at that width. A popup's
/// host sizes to it, as Chrome sizes extension popups.
final class ExtensionPageSizeEvent extends WebViewEvent {
  const ExtensionPageSizeEvent({required this.width, required this.height});

  final double width;
  final double height;
}

abstract interface class WebViewControllerPort {
  int get viewId;
  Stream<WebViewEvent> get events;

  Future<void> loadUrl(String url, {Map<String, String>? headers});
  Future<void> reload();

  /// Reloads the page and everything in it from the network, skipping the
  /// cache for this load (Chrome's Ctrl+Shift+R).
  Future<void> reloadBypassingCache();

  /// What the tab shows, as a JPEG (null if it can't be drawn).
  Future<Uint8List?> captureVisibleTab();

  /// Gives the page the keyboard, as Chrome does for a tab opened from a
  /// link or switched to.
  Future<void> focusPage();

  /// Sets the origins whose sound is muted ("Mute site"), for the page
  /// shown and those loaded later.
  Future<void> setMutedSites(List<String> sites);
  Future<void> stopLoading();
  Future<void> goBack();
  Future<void> goForward();
  Future<String?> evaluateJavascript(String script);
  Future<void> setUserAgent(String userAgent);
  Future<void> setProfileContext(String profileId, {bool incognito = false});
  Future<void> findAllAsync(String query);
  Future<void> findNext({bool forward = true});
  Future<void> clearMatches();
  /// Prints the selected text when there is some, otherwise the page.
  Future<void> printPage({String? jobName});

  /// Gives the page back its focus and the selection it had when Rogue's
  /// page menu opened (WebView clears it as the menu takes focus).
  Future<void> restorePageMenuSelection();

  /// For a menu of Rogue's own (the tab menu) opening while this page has
  /// the keyboard: saves the page's selection, as the page menu does, and
  /// hands the keyboard to Rogue's UI so the menu gets Esc and arrow keys.
  /// True if the page had the keyboard; then [restorePageMenuSelection]
  /// gives it back when the menu closes.
  Future<bool> keepSelectionForMenu();

  /// Sends the page the key chord for one of the page menu's editing items
  /// ([PageEditKey]), as typing it would.
  Future<void> sendEditKey(PageEditKey key);
  Future<void> execEditCommand(WebViewEditCommand command);
  Future<String?> saveWebArchive(String filePath);
  Future<String?> captureHtml();
  Future<bool> enterPip();
  Future<void> respondExtensionMessage(
    String requestId, {
    dynamic result,
    String? error,
  });

  /// Delivers a runtime message to [extensionId]'s receivers in this WebView:
  /// its own page if one is showing, else its content scripts (through the
  /// native bootstrap, never through a global the web page could define).
  /// [messageJson] is the JSON-encoded message. Returns the JSON of the
  /// synchronous response, or null.
  Future<String?> dispatchExtensionMessage(
    String extensionId,
    String messageJson,
  );

  /// Answers an [HttpAuthRequestEvent]: signs in with [username] and
  /// [password], or cancels when either is null.
  Future<void> respondHttpAuth(
    String requestId, {
    String? username,
    String? password,
  });

  /// Runs `chrome.scripting.executeScript` for [extensionId] in this page's
  /// top frame: its [files], or the function source [func] applied to
  /// [argsJson], in [world] (`ISOLATED` or `MAIN`). Completes with the JSON
  /// of the last script's result, or null when the script threw; fails with
  /// a `PlatformException` whose message is Chrome's error.
  Future<String?> executeExtensionScript({
    required String extensionId,
    List<String> files = const <String>[],
    String? func,
    String argsJson = '[]',
    String world = 'ISOLATED',
  });

  /// Runs `chrome.scripting.insertCSS` (or `removeCSS` when [remove]) for
  /// [extensionId] in this page's top frame: [css], or the extension's
  /// [files]. Fails with a `PlatformException` whose message is Chrome's
  /// error.
  Future<void> injectExtensionCss({
    required String extensionId,
    List<String> files = const <String>[],
    String? css,
    String origin = 'AUTHOR',
    bool remove = false,
  });

  /// Answers a [CwsApiCallEvent]: [result] must be JSON-compatible.
  Future<void> respondCwsCall(
    String requestId, {
    Object? result,
    String? error,
  });
  Future<void> dispose();
}

abstract interface class WebViewFactory {
  Widget buildView({
    Key? key,
    required WebViewCreationParams params,
    required void Function(WebViewControllerPort controller) onControllerCreated,
  });
}
