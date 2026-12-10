import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../contracts/app_keys.dart';
import '../../contracts/extension_port.dart';
import '../../contracts/models.dart';
import '../../extensions/extension_service.dart';
import '../../extensions/mv3_manifest.dart';
import '../../pages/extensions_page.dart' show confirmRemoveExtension;
import '../extension_icon.dart';

/// The product name in Chrome's extension strings ("… added to Chromium").
const String kBrowserProductName = 'Rogue Browser';

/// Where the toolbar menu's "Learn more about site access" goes.
const String kSiteAccessHelpUrl =
    'https://support.google.com/chrome_webstore/answer/2664769'
    '?p=enable_extensions&rd=1#extensionpermissions';

/// Chrome's extension-installed bubble, under the toolbar: "NAME has been
/// added to Rogue Browser". As tall as its text, with its right edge at
/// [anchorX] (global), the centre of the extension's toolbar icon, or at
/// the top right without one.
Future<void> showExtensionInstalledBubble(
  BuildContext context,
  ExtensionRecord ext, {
  required bool pinned,
  double? top,
  double? anchorX,
}) {
  // Not modal, as in Chrome: a tap elsewhere closes it and still lands.
  final overlay = Overlay.of(context, rootOverlay: true);
  final done = Completer<void>();
  late final OverlayEntry entry;
  void close() {
    if (done.isCompleted) return;
    entry.remove();
    done.complete();
  }

  entry = OverlayEntry(
    builder: (overlayContext) {
      final theme = Theme.of(overlayContext);
      final media = MediaQuery.of(overlayContext);
      final screenWidth = media.size.width;
      const margin = 8.0;
      final bubble = TapRegion(
        onTapOutside: (_) => close(),
        child: Material(
          key: AppKeys.extensionInstalledBubble,
          elevation: 6,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          clipBehavior: Clip.antiAlias,
          color: theme.colorScheme.surfaceContainerHigh,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 4, 16),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: ExtensionIcon(extension: ext, size: 32),
                ),
                const SizedBox(width: 12),
                Flexible(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          '${ext.name} has been added to $kBrowserProductName',
                          style: theme.textTheme.titleSmall,
                        ),
                        const SizedBox(height: 8),
                        if (pinned && ext.popupPath != null) ...<Widget>[
                          const Text(
                            'Use this extension by clicking on this icon.',
                          ),
                          const SizedBox(height: 4),
                        ],
                        const Text(
                          'Manage your extensions by clicking Extensions in the Tools menu.',
                        ),
                      ],
                    ),
                  ),
                ),
                IconButton(
                  key: const Key('rb_ext_installed_bubble_close'),
                  tooltip: 'Close',
                  icon: const Icon(Icons.close, size: 18),
                  onPressed: close,
                ),
              ],
            ),
          ),
        ),
      );
      return CustomSingleChildLayout(
        delegate: _BubbleLayout(
          // Under the toolbar, where Chrome anchors it.
          top: top ?? media.padding.top + 52,
          anchorX: anchorX ?? screenWidth - margin,
          margin: margin,
        ),
        child: bubble,
      );
    },
  );
  overlay.insert(entry);
  return done.future;
}

/// Puts the installed bubble [top] down with its right edge at [anchorX],
/// kept [margin] inside the screen.
class _BubbleLayout extends SingleChildLayoutDelegate {
  _BubbleLayout({
    required this.top,
    required this.anchorX,
    required this.margin,
  });

  final double top;
  final double anchorX;
  final double margin;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints(
        maxWidth: math.max(0, math.min(360, constraints.maxWidth - 2 * margin)),
        maxHeight: math.max(0, constraints.maxHeight - top - margin),
      );

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final maxLeft = math.max(margin, size.width - margin - childSize.width);
    final left = (anchorX - childSize.width).clamp(margin, maxLeft);
    return Offset(left.toDouble(), top);
  }

  @override
  bool shouldRelayout(_BubbleLayout old) =>
      old.top != top || old.anchorX != anchorX || old.margin != margin;
}

/// Chrome's prompt for chrome.permissions.request. True if allowed.
Future<bool> showExtensionPermissionsPrompt(
  BuildContext context,
  ExtensionRecord ext,
  List<String> warnings,
) async {
  final allowed = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) => AlertDialog(
      key: const Key('rb_ext_permissions_prompt'),
      icon: ExtensionIcon(extension: ext, size: 32),
      title: Text('"${ext.name}" has requested additional permissions.'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if (warnings.isNotEmpty) ...<Widget>[
            const Text('It could:'),
            const SizedBox(height: 8),
            for (final w in warnings)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text('• $w'),
              ),
          ],
        ],
      ),
      actions: <Widget>[
        TextButton(
          key: const Key('rb_ext_permissions_deny'),
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('Deny'),
        ),
        FilledButton(
          key: const Key('rb_ext_permissions_allow'),
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: const Text('Allow'),
        ),
      ],
    ),
  );
  return allowed ?? false;
}

/// "www.sarah-rogue.me" → "sarah-rogue.me", as Chrome names a site in menus.
String siteLabel(Uri uri) =>
    uri.host.startsWith('www.') ? uri.host.substring(4) : uri.host;

/// The pattern that "On SITE" grants.
String sitePattern(Uri uri) =>
    '${uri.scheme}://${uri.host}${uri.hasPort ? ':${uri.port}' : ''}/*';

enum _MenuAction {
  header,
  actionItem,
  siteAccess,
  options,
  pin,
  remove,
  manage,
}

/// The menu for an extension's toolbar icon (right-click or long-press), as
/// Chrome builds it (ExtensionContextMenuModel).
Future<void> showExtensionToolbarMenu({
  required BuildContext context,
  required Offset position,
  required ExtensionRecord ext,
  required ExtensionServicePort service,
  required String profileId,
  required String pageUrl,
  String? appTabId,
  required ValueChanged<String> onOpenNewTab,
  required ValueChanged<String> onOpenSingleton,
  required VoidCallback onReloadPage,
}) async {
  final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
  final rect = RelativeRect.fromRect(
    position & const Size(1, 1),
    Offset.zero & overlay.size,
  );
  final svc = service is ExtensionService ? service : null;
  final actionItems =
      svc?.actionMenuItemsFor(ext.id, profileId) ??
      const <Map<String, dynamic>>[];
  final uri = Uri.tryParse(pageUrl);
  final webPage =
      uri != null &&
      (uri.scheme == 'http' || uri.scheme == 'https') &&
      uri.host.isNotEmpty;
  final wantsSite =
      webPage &&
      ext.requestedHostPatterns.any((p) {
        try {
          return MatchPattern.parse(p).matchesUri(uri);
        } on Object {
          return false;
        }
      });
  final manifestOptions = svc?.manifestFor(ext.id)?.rawJson;
  final options = manifestOptions == null
      ? null
      : (manifestOptions['options_ui'] is Map
            ? (manifestOptions['options_ui'] as Map)['page']
            : manifestOptions['options_page']);
  final pinned = ext.isPinnedFor(profileId);

  final chosen = await showMenu<(_MenuAction, Object?)>(
    context: context,
    position: rect,
    items: <PopupMenuEntry<(_MenuAction, Object?)>>[
      PopupMenuItem<(_MenuAction, Object?)>(
        value: (_MenuAction.header, null),
        child: Row(
          children: <Widget>[
            ExtensionIcon(extension: ext, size: 18),
            const SizedBox(width: 10),
            Flexible(
              child: Text(
                ext.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
      if (actionItems.isNotEmpty) ...<PopupMenuEntry<(_MenuAction, Object?)>>[
        const PopupMenuDivider(),
        for (final item in actionItems)
          PopupMenuItem<(_MenuAction, Object?)>(
            value: (_MenuAction.actionItem, item),
            enabled: item['enabled'] != false,
            child: Text('${item['title'] ?? ''}'),
          ),
      ],
      const PopupMenuDivider(),
      PopupMenuItem<(_MenuAction, Object?)>(
        key: const Key('rb_ext_menu_site_access'),
        value: (_MenuAction.siteAccess, null),
        enabled: wantsSite,
        child: Row(
          children: <Widget>[
            Expanded(
              child: Text(
                wantsSite
                    ? 'This can read and change site data'
                    : "Can't read or change site's data",
              ),
            ),
            if (wantsSite) const Icon(Icons.chevron_right, size: 18),
          ],
        ),
      ),
      const PopupMenuDivider(),
      if (options is String && options.isNotEmpty)
        PopupMenuItem<(_MenuAction, Object?)>(
          value: (_MenuAction.options, options),
          child: const Text('Options'),
        ),
      PopupMenuItem<(_MenuAction, Object?)>(
        value: (_MenuAction.pin, null),
        child: Text(pinned ? 'Unpin' : 'Pin'),
      ),
      PopupMenuItem<(_MenuAction, Object?)>(
        value: (_MenuAction.remove, null),
        child: const Text('Remove from $kBrowserProductName'),
      ),
      PopupMenuItem<(_MenuAction, Object?)>(
        key: const Key('rb_ext_menu_manage'),
        value: (_MenuAction.manage, null),
        child: const Text('Manage extension'),
      ),
    ],
  );
  if (chosen == null || !context.mounted) return;

  switch (chosen.$1) {
    case _MenuAction.header:
      onOpenNewTab('https://chromewebstore.google.com/detail/${ext.id}');
    case _MenuAction.actionItem:
      await svc?.clickActionMenuItem(
        extensionId: ext.id,
        profileId: profileId,
        item: chosen.$2! as Map<String, dynamic>,
        appTabId: appTabId,
      );
    case _MenuAction.siteAccess:
      await _showSiteAccessMenu(
        context: context,
        rect: rect,
        ext: ext,
        service: service,
        profileId: profileId,
        uri: uri!,
        onOpenNewTab: onOpenNewTab,
        onReloadPage: onReloadPage,
      );
    case _MenuAction.options:
      final url = service.resolveExtensionAssetUrl(
        ext.id,
        chosen.$2! as String,
      );
      if (url != null) onOpenNewTab(url);
    case _MenuAction.pin:
      await service.setPinned(
        extensionId: ext.id,
        profileId: profileId,
        pinned: !pinned,
      );
    case _MenuAction.remove:
      if (await confirmRemoveExtension(context, ext)) {
        await service.uninstall(ext.id);
      }
    case _MenuAction.manage:
      onOpenSingleton('${RbRoutes.extensions}?id=${ext.id}');
  }
}

Future<void> _showSiteAccessMenu({
  required BuildContext context,
  required RelativeRect rect,
  required ExtensionRecord ext,
  required ExtensionServicePort service,
  required String profileId,
  required Uri uri,
  required ValueChanged<String> onOpenNewTab,
  required VoidCallback onReloadPage,
}) async {
  final access = ext.siteAccessFor(profileId);
  final pattern = sitePattern(uri);
  final allowed = ext.allowedSitesFor(profileId);
  final onThisSite =
      access == SiteAccess.onSpecificSites &&
      allowed.any((p) {
        try {
          return MatchPattern.parse(p).matchesUri(uri);
        } on Object {
          return false;
        }
      });
  final current = access == SiteAccess.onAllSites
      ? SiteAccess.onAllSites
      : onThisSite
      ? SiteAccess.onSpecificSites
      : SiteAccess.onClick;

  PopupMenuItem<Object> option(
    SiteAccess value,
    String label, {
    bool enabled = true,
  }) => CheckedPopupMenuItem<Object>(
    value: value,
    checked: current == value,
    enabled: enabled,
    child: Text(label),
  );

  final chosen = await showMenu<Object>(
    context: context,
    position: rect,
    items: <PopupMenuEntry<Object>>[
      option(SiteAccess.onClick, 'When you click the extension'),
      option(SiteAccess.onSpecificSites, 'On ${siteLabel(uri)}'),
      option(
        SiteAccess.onAllSites,
        'On all sites',
        enabled: ext.requestsAllSites,
      ),
      const PopupMenuDivider(),
      const PopupMenuItem<Object>(
        key: Key('rb_ext_menu_learn_more'),
        value: kSiteAccessHelpUrl,
        child: Text('Learn more about site access'),
      ),
    ],
  );
  if (chosen == null) return;
  if (chosen == kSiteAccessHelpUrl) {
    onOpenNewTab(kSiteAccessHelpUrl);
    return;
  }
  if (chosen is! SiteAccess || chosen == current) return;
  switch (chosen) {
    case SiteAccess.onClick:
      // This site no longer; others in the list stay allowed.
      final rest = access == SiteAccess.onSpecificSites
          ? allowed.where((p) => p != pattern).toList()
          : const <String>[];
      await service.setSiteAccess(
        extensionId: ext.id,
        profileId: profileId,
        access: rest.isEmpty ? SiteAccess.onClick : SiteAccess.onSpecificSites,
        allowedSites: rest,
      );
    case SiteAccess.onSpecificSites:
      await service.setSiteAccess(
        extensionId: ext.id,
        profileId: profileId,
        access: SiteAccess.onSpecificSites,
        allowedSites: <String>[
          if (access == SiteAccess.onSpecificSites) ...allowed,
          pattern,
        ],
      );
    case SiteAccess.onAllSites:
      await service.setSiteAccess(
        extensionId: ext.id,
        profileId: profileId,
        access: SiteAccess.onAllSites,
      );
  }
  if (context.mounted) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(
          'Reload this page to apply ${ext.name}\'s updated settings to this site',
        ),
        action: SnackBarAction(label: 'Reload', onPressed: onReloadPage),
      ),
    );
  }
}
