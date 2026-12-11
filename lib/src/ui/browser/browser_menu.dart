import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../contracts/app_keys.dart';

class BrowserMenu extends StatefulWidget {
  const BrowserMenu({
    super.key,
    required this.canPrint,
    required this.canShareOrSave,
    required this.showBookmarksBar,
    required this.desktopUserAgent,
    required this.onNewTab,
    required this.onNewIncognitoTab,
    required this.onOpenInternalRoute,
    required this.onToggleBookmarksBar,
    required this.onToggleDesktopSite,
    required this.onSavePageAs,
    required this.onInstallPageAsApp,
    required this.onCreateShortcut,
    required this.onCopyLink,
    required this.onSendToDevices,
    required this.onCreateQrCode,
    required this.onFind,
    required this.onPrint,
    required this.onCut,
    required this.onCopy,
    required this.onPaste,
    this.onManageExtensions,
    this.onVisitWebStore,
    this.compact = false,
  });

  final bool canPrint;
  final bool canShareOrSave;
  final bool showBookmarksBar;
  final bool desktopUserAgent;
  final VoidCallback onNewTab;
  final VoidCallback onNewIncognitoTab;
  final ValueChanged<String> onOpenInternalRoute;
  final VoidCallback onToggleBookmarksBar;
  final VoidCallback onToggleDesktopSite;
  final VoidCallback onSavePageAs;
  final VoidCallback onInstallPageAsApp;
  final VoidCallback onCreateShortcut;
  final VoidCallback onCopyLink;
  final VoidCallback onSendToDevices;
  final VoidCallback onCreateQrCode;
  final VoidCallback onFind;
  final VoidCallback onPrint;
  final VoidCallback onCut;
  final VoidCallback onCopy;

  /// Extensions > Manage extensions (chrome://extensions in a tab of its
  /// own, as Chrome opens it). Defaults to opening the route here.
  final VoidCallback? onManageExtensions;

  /// Extensions > Visit Chrome Web Store, in a new tab.
  final VoidCallback? onVisitWebStore;

  /// Where Chrome's app menu sends "Visit Chrome Web Store".
  static const String webStoreUrl =
      'https://chromewebstore.google.com/category/extensions?utm_source=ext_app_menu';
  final VoidCallback onPaste;
  final bool compact;

  @override
  State<BrowserMenu> createState() => _BrowserMenuState();
}

class _BrowserMenuState extends State<BrowserMenu> {
  final MenuController _menuController = MenuController();

  void _closeAndRun(VoidCallback action) {
    _menuController.close();
    action();
  }

  @override
  Widget build(BuildContext context) {
    final screenSize = MediaQuery.sizeOf(context);
    final maxMenuWidth = math.min(
      310.0,
      math.max(200.0, screenSize.width - 16),
    );
    final maxMenuHeight = math.max(180.0, screenSize.height - 48);
    final buttonSize = widget.compact ? 26.0 : 34.0;
    final iconSize = widget.compact ? 17.0 : 20.0;
    const itemStyle = ButtonStyle(
      minimumSize: WidgetStatePropertyAll<Size>(Size(0, 34)),
      padding: WidgetStatePropertyAll<EdgeInsetsGeometry>(
        EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      ),
    );

    return MenuAnchor(
      controller: _menuController,
      useRootOverlay: true,
      style: MenuStyle(
        maximumSize: WidgetStatePropertyAll<Size>(
          Size(maxMenuWidth, maxMenuHeight),
        ),
      ),
      builder: (context, controller, child) {
        return IconButton(
          key: AppKeys.browserMenuButton,
          tooltip: 'Customise and control Rogue Browser',
          icon: Icon(Icons.more_vert, size: iconSize),
          style: IconButton.styleFrom(
            minimumSize: Size(buttonSize, buttonSize),
            fixedSize: Size(buttonSize, buttonSize),
            padding: EdgeInsets.zero,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          constraints: BoxConstraints.tightFor(
            width: buttonSize,
            height: buttonSize,
          ),
          onPressed: () {
            if (controller.isOpen) {
              controller.close();
            } else {
              controller.open();
            }
          },
        );
      },
      menuChildren: <Widget>[
        MenuTheme(
          data: MenuThemeData(
            style: MenuStyle(
              padding: const WidgetStatePropertyAll<EdgeInsetsGeometry>(
                EdgeInsets.symmetric(vertical: 4),
              ),
            ),
          ),
          child: MenuButtonTheme(
            data: const MenuButtonThemeData(style: itemStyle),
            child: Column(
          key: AppKeys.browserMenuPopup,
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            MenuItemButton(
              key: AppKeys.menuNewTab,
              overflowAxis: Axis.vertical,
              leadingIcon: const Icon(Icons.add, size: 18),
              shortcut: const SingleActivator(
                LogicalKeyboardKey.keyT,
                control: true,
              ),
              onPressed: () => _closeAndRun(widget.onNewTab),
              child: const Text(
                'New tab',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            MenuItemButton(
              key: AppKeys.menuNewIncognitoTab,
              overflowAxis: Axis.vertical,
              leadingIcon: const Icon(Icons.shield, size: 18),
              onPressed: () => _closeAndRun(widget.onNewIncognitoTab),
              child: const Text(
                'New Incognito tab',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const Divider(height: 1),
            MenuItemButton(
              key: AppKeys.menuHistory,
              overflowAxis: Axis.vertical,
              leadingIcon: const Icon(Icons.history, size: 18),
              onPressed: () =>
                  _closeAndRun(() => widget.onOpenInternalRoute(RbRoutes.history)),
              child: const Text(
                'History',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            MenuItemButton(
              key: AppKeys.menuDownloads,
              overflowAxis: Axis.vertical,
              leadingIcon: const Icon(Icons.download, size: 18),
              onPressed: () => _closeAndRun(
                () => widget.onOpenInternalRoute(RbRoutes.downloads),
              ),
              child: const Text(
                'Downloads',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            MenuItemButton(
              key: AppKeys.menuBookmarks,
              overflowAxis: Axis.vertical,
              leadingIcon: const Icon(Icons.bookmarks, size: 18),
              onPressed: () => _closeAndRun(
                () => widget.onOpenInternalRoute(RbRoutes.bookmarks),
              ),
              child: const Text(
                'Bookmarks',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            MenuItemButton(
              key: AppKeys.menuBookmarksBarToggle,
              overflowAxis: Axis.vertical,
              leadingIcon: Icon(
                widget.showBookmarksBar ? Icons.check : Icons.bookmark_border,
                size: 18,
              ),
              onPressed: () => _closeAndRun(widget.onToggleBookmarksBar),
              child: const Text(
                'Show bookmarks bar',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            SubmenuButton(
              key: AppKeys.menuExtensions,
              leadingIcon: const Icon(Icons.extension, size: 18),
              hoverOpenDelay: Duration.zero,
              menuChildren: <Widget>[
                MenuItemButton(
                  key: AppKeys.menuManageExtensions,
                  overflowAxis: Axis.vertical,
                  leadingIcon: const Icon(Icons.extension_outlined, size: 18),
                  onPressed: () => _closeAndRun(
                    widget.onManageExtensions ??
                        () => widget.onOpenInternalRoute(RbRoutes.extensions),
                  ),
                  child: const Text(
                    'Manage extensions',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                MenuItemButton(
                  key: AppKeys.menuVisitWebStore,
                  overflowAxis: Axis.vertical,
                  leadingIcon: const Icon(Icons.storefront_outlined, size: 18),
                  onPressed: () => _closeAndRun(
                    widget.onVisitWebStore ??
                        () => widget.onOpenInternalRoute(BrowserMenu.webStoreUrl),
                  ),
                  child: const Text(
                    'Visit Chrome Web Store',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
              child: const Text(
                'Extensions',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            MenuItemButton(
              key: const Key('rb_menu_apps'),
              overflowAxis: Axis.vertical,
              leadingIcon: const Icon(Icons.apps, size: 18),
              onPressed: () =>
                  _closeAndRun(() => widget.onOpenInternalRoute(RbRoutes.apps)),
              child: const Text(
                'Apps',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const Divider(height: 1),
            SubmenuButton(
              key: AppKeys.saveAndShareMenuItem,
              leadingIcon: const Icon(Icons.save, size: 18),
              hoverOpenDelay: Duration.zero,
              menuChildren: <Widget>[
                Column(
                  key: AppKeys.saveAndShareSubmenu,
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    MenuItemButton(
                      key: AppKeys.savePageAsMenuItem,
                      overflowAxis: Axis.vertical,
                      leadingIcon: const Icon(Icons.save, size: 18),
                      onPressed: () => _closeAndRun(widget.onSavePageAs),
                      child: const Text(
                        'Save page as . . .',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    MenuItemButton(
                      key: AppKeys.installPageAsAppMenuItem,
                      overflowAxis: Axis.vertical,
                      leadingIcon: const Icon(Icons.install_desktop, size: 18),
                      onPressed: () => _closeAndRun(widget.onInstallPageAsApp),
                      child: const Text(
                        'Install page as app . . .',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    MenuItemButton(
                      key: AppKeys.createShortcutMenuItem,
                      overflowAxis: Axis.vertical,
                      leadingIcon: const Icon(
                        Icons.add_to_home_screen,
                        size: 18,
                      ),
                      onPressed: () => _closeAndRun(widget.onCreateShortcut),
                      child: const Text(
                        'Create shortcut . . .',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    MenuItemButton(
                      key: AppKeys.copyLinkMenuItem,
                      overflowAxis: Axis.vertical,
                      leadingIcon: const Icon(Icons.link, size: 18),
                      onPressed: () => _closeAndRun(widget.onCopyLink),
                      child: const Text(
                        'Copy link',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    MenuItemButton(
                      key: AppKeys.sendToDevicesMenuItem,
                      overflowAxis: Axis.vertical,
                      leadingIcon: const Icon(Icons.devices, size: 18),
                      onPressed: widget.canShareOrSave
                          ? () => _closeAndRun(widget.onSendToDevices)
                          : null,
                      child: const Text(
                        'Send to your devices',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    MenuItemButton(
                      key: AppKeys.createQrCodeMenuItem,
                      overflowAxis: Axis.vertical,
                      leadingIcon: const Icon(Icons.qr_code, size: 18),
                      onPressed: () => _closeAndRun(widget.onCreateQrCode),
                      child: const Text(
                        'Create QR Code',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ],
              child: const Text(
                'Save and share',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const Divider(height: 1),
            MenuItemButton(
              key: AppKeys.menuFind,
              overflowAxis: Axis.vertical,
              leadingIcon: const Icon(Icons.search, size: 18),
              shortcut: const SingleActivator(
                LogicalKeyboardKey.keyF,
                control: true,
              ),
              onPressed: () => _closeAndRun(widget.onFind),
              child: const Text(
                'Find',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            MenuItemButton(
              key: AppKeys.menuPrint,
              overflowAxis: Axis.vertical,
              leadingIcon: const Icon(Icons.print, size: 18),
              onPressed: () => _closeAndRun(widget.onPrint),
              child: const Text(
                'Print',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            MenuItemButton(
              key: AppKeys.menuDesktopSiteToggle,
              overflowAxis: Axis.vertical,
              leadingIcon: Icon(
                widget.desktopUserAgent ? Icons.check : Icons.desktop_windows,
                size: 18,
              ),
              onPressed: () => _closeAndRun(widget.onToggleDesktopSite),
              child: const Text(
                'Desktop site',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const Divider(height: 1),
            MenuItemButton(
              key: AppKeys.menuCut,
              overflowAxis: Axis.vertical,
              leadingIcon: const Icon(Icons.content_cut, size: 18),
              onPressed: () => _closeAndRun(widget.onCut),
              child: const Text(
                'Cut',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            MenuItemButton(
              key: AppKeys.menuCopy,
              overflowAxis: Axis.vertical,
              leadingIcon: const Icon(Icons.content_copy, size: 18),
              onPressed: () => _closeAndRun(widget.onCopy),
              child: const Text(
                'Copy',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            MenuItemButton(
              key: AppKeys.menuPaste,
              overflowAxis: Axis.vertical,
              leadingIcon: const Icon(Icons.content_paste, size: 18),
              onPressed: () => _closeAndRun(widget.onPaste),
              child: const Text(
                'Paste',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const Divider(height: 1),
            MenuItemButton(
              key: AppKeys.menuSettings,
              overflowAxis: Axis.vertical,
              leadingIcon: const Icon(Icons.settings, size: 18),
              onPressed: () => _closeAndRun(
                () => widget.onOpenInternalRoute(RbRoutes.settings),
              ),
              child: const Text(
                'Settings',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
            ),
          ),
        ),
      ],
    );
  }
}
