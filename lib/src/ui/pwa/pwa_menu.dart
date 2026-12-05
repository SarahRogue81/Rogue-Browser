import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../contracts/app_keys.dart';
import '../../contracts/models.dart';
import '../../contracts/platform_port.dart';
import '../../contracts/webview_port.dart';
import '../../routing/internal_url_router.dart';
import '../../state/profile_repository.dart';

/// Chromium-style 3-dots menu for standalone PWA windows (`App info`,
/// `Copy URL`, `Open in Rogue Browser`, `Uninstall . . .`, `Print`, and
/// `Find and Edit` submenu with `Find`, `Cut`, `Copy`, `Paste`).
class PwaMenu extends StatefulWidget {
  const PwaMenu({
    super.key,
    required this.app,
    required this.currentUrl,
    required this.profileId,
    this.controller,
    this.platformPort,
    this.profileRepository,
    required this.onOpenFind,
    this.onUninstalled,
  });

  final PwaApp app;
  final String currentUrl;
  final String profileId;
  final WebViewControllerPort? controller;
  final PlatformIntegrationPort? platformPort;
  final ProfileRepository? profileRepository;
  final VoidCallback onOpenFind;
  final VoidCallback? onUninstalled;

  @override
  State<PwaMenu> createState() => _PwaMenuState();
}

class _PwaMenuState extends State<PwaMenu> {
  final MenuController _menuController = MenuController();
  bool _isDialogOpen = false;

  Future<void> _showAppInfoDialog() async {
    if (_isDialogOpen || !mounted) return;
    _isDialogOpen = true;
    try {
      final url = widget.currentUrl.trim().isNotEmpty
          ? widget.currentUrl.trim()
          : widget.app.startUrl;
      final parsed = Uri.tryParse(url);
      final scheme = parsed?.scheme.toLowerCase() ?? '';
      final isInternal =
          InternalUrlRouter.isInternalUrl(url) ||
          scheme == 'about' ||
          scheme == 'data' ||
          parsed == null ||
          parsed.host.isEmpty;
      final isSecure = !isInternal && scheme == 'https';

      final String securityLabel;
      final IconData securityIcon;
      if (isInternal) {
        securityLabel = 'Special or local page';
        securityIcon = Icons.info_outline;
      } else if (isSecure) {
        securityLabel = 'Connection is secure';
        securityIcon = Icons.lock;
      } else {
        securityLabel = 'Connection is not secure';
        securityIcon = Icons.lock_open;
      }

      await showDialog<void>(
        context: context,
        builder: (dialogContext) {
          final theme = Theme.of(dialogContext);
          return AlertDialog(
            scrollable: true,
            insetPadding: const EdgeInsets.all(16),
            title: Text(
              widget.app.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Icon(
                      securityIcon,
                      size: 18,
                      color: isSecure
                          ? theme.colorScheme.primary
                          : theme.colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        securityLabel,
                        style: theme.textTheme.titleSmall,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text('URL', style: theme.textTheme.labelMedium),
                const SizedBox(height: 2),
                Text(url, style: theme.textTheme.bodySmall),
                const SizedBox(height: 10),
                Text('Scope', style: theme.textTheme.labelMedium),
                const SizedBox(height: 2),
                Text(widget.app.scopeUrl, style: theme.textTheme.bodySmall),
                const SizedBox(height: 10),
                Text('Profile', style: theme.textTheme.labelMedium),
                const SizedBox(height: 2),
                Text(widget.profileId, style: theme.textTheme.bodySmall),
              ],
            ),
            actions: <Widget>[
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const Text('Close'),
              ),
            ],
          );
        },
      );
    } finally {
      _isDialogOpen = false;
    }
  }

  Future<void> _copyUrl() async {
    final target = widget.currentUrl.trim().isNotEmpty
        ? widget.currentUrl.trim()
        : widget.app.startUrl;
    if (widget.platformPort != null) {
      await widget.platformPort!.copyToClipboard(target);
    } else {
      await Clipboard.setData(ClipboardData(text: target));
    }
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(const SnackBar(content: Text('URL copied')));
  }

  Future<void> _openInBrowser() async {
    final target = widget.currentUrl.trim().isNotEmpty
        ? widget.currentUrl.trim()
        : widget.app.startUrl;
    await widget.platformPort?.openInMainBrowser(
      url: target,
      profileId: widget.profileId,
    );
  }

  Future<void> _confirmUninstall() async {
    if (_isDialogOpen || !mounted) return;
    _isDialogOpen = true;
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) {
          return AlertDialog(
            scrollable: true,
            insetPadding: const EdgeInsets.all(16),
            title: Text('Uninstall "${widget.app.name}"?'),
            content: const Text(
              'This app and its window shortcut will be removed from this profile.',
            ),
            actions: <Widget>[
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: const Text('Uninstall'),
              ),
            ],
          );
        },
      );

      if (confirmed != true || !mounted) return;

      final repo = widget.profileRepository;
      if (repo != null) {
        final targetProfile = repo.profileById(widget.profileId) != null
            ? widget.profileId
            : repo.activeProfileId;
        await repo.uninstallPwaApp(widget.app.id, profileId: targetProfile);
      }

      if (!mounted) return;
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(SnackBar(content: Text('Uninstalled ${widget.app.name}')));
      widget.onUninstalled?.call();
    } finally {
      _isDialogOpen = false;
    }
  }

  Future<void> _printPage() async {
    final controller = widget.controller;
    if (controller == null ||
        InternalUrlRouter.isInternalUrl(widget.currentUrl)) {
      return;
    }
    try {
      await controller.printPage(jobName: widget.app.name);
    } catch (_) {
      // Gracefully ignore print failures on unsupported or disposed views.
    }
  }

  Future<void> _execEdit(WebViewEditCommand command) async {
    final controller = widget.controller;
    if (controller == null ||
        InternalUrlRouter.isInternalUrl(widget.currentUrl)) {
      return;
    }
    try {
      await controller.execEditCommand(command);
    } catch (_) {
      // Gracefully ignore edit command failures on disposed views.
    }
  }

  @override
  Widget build(BuildContext context) {
    final screenSize = MediaQuery.sizeOf(context);
    final maxWidth = math.min(300.0, math.max(180.0, screenSize.width - 16.0));
    final maxHeight = math.max(160.0, screenSize.height - 64.0);

    return MenuAnchor(
      controller: _menuController,
      useRootOverlay: true,
      style: MenuStyle(
        maximumSize: WidgetStatePropertyAll<Size>(Size(maxWidth, maxHeight)),
      ),
      builder: (context, controller, child) {
        return IconButton(
          key: AppKeys.pwaMenuButton,
          tooltip: 'More options',
          icon: const Icon(Icons.more_vert, size: 20),
          constraints: const BoxConstraints.tightFor(width: 36, height: 36),
          padding: EdgeInsets.zero,
          visualDensity: VisualDensity.compact,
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
        Column(
          key: AppKeys.pwaMenuPopup,
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            MenuItemButton(
              key: AppKeys.pwaMenuAppInfo,
              overflowAxis: Axis.vertical,
              leadingIcon: const Icon(Icons.info_outline, size: 18),
              onPressed: () {
                _menuController.close();
                unawaited(_showAppInfoDialog());
              },
              child: const Text(
                'App info',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            MenuItemButton(
              key: AppKeys.pwaMenuCopyUrl,
              overflowAxis: Axis.vertical,
              leadingIcon: const Icon(Icons.content_copy, size: 18),
              onPressed: () {
                _menuController.close();
                unawaited(_copyUrl());
              },
              child: const Text(
                'Copy URL',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            MenuItemButton(
              key: AppKeys.pwaMenuOpenInBrowser,
              overflowAxis: Axis.vertical,
              leadingIcon: const Icon(Icons.open_in_new, size: 18),
              onPressed: () {
                _menuController.close();
                unawaited(_openInBrowser());
              },
              child: const Text(
                'Open in Rogue Browser',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            MenuItemButton(
              key: AppKeys.pwaMenuUninstall,
              overflowAxis: Axis.vertical,
              leadingIcon: const Icon(Icons.delete_outline, size: 18),
              onPressed: () {
                _menuController.close();
                unawaited(_confirmUninstall());
              },
              child: const Text(
                'Uninstall . . .',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const Divider(height: 1),
            MenuItemButton(
              key: AppKeys.pwaMenuPrint,
              overflowAxis: Axis.vertical,
              leadingIcon: const Icon(Icons.print, size: 18),
              onPressed: () {
                _menuController.close();
                unawaited(_printPage());
              },
              child: const Text(
                'Print',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            SubmenuButton(
              key: AppKeys.pwaMenuFindAndEdit,
              leadingIcon: const Icon(Icons.find_in_page, size: 18),
              hoverOpenDelay: Duration.zero,
              menuChildren: <Widget>[
                Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    MenuItemButton(
                      key: AppKeys.pwaMenuFind,
                      overflowAxis: Axis.vertical,
                      leadingIcon: const Icon(Icons.search, size: 18),
                      onPressed: () {
                        _menuController.close();
                        widget.onOpenFind();
                      },
                      child: const Text(
                        'Find',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const Divider(height: 1),
                    MenuItemButton(
                      key: AppKeys.pwaMenuCut,
                      overflowAxis: Axis.vertical,
                      leadingIcon: const Icon(Icons.content_cut, size: 18),
                      onPressed: () {
                        _menuController.close();
                        unawaited(_execEdit(WebViewEditCommand.cut));
                      },
                      child: const Text(
                        'Cut',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    MenuItemButton(
                      key: AppKeys.pwaMenuCopy,
                      overflowAxis: Axis.vertical,
                      leadingIcon: const Icon(Icons.content_copy, size: 18),
                      onPressed: () {
                        _menuController.close();
                        unawaited(_execEdit(WebViewEditCommand.copy));
                      },
                      child: const Text(
                        'Copy',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    MenuItemButton(
                      key: AppKeys.pwaMenuPaste,
                      overflowAxis: Axis.vertical,
                      leadingIcon: const Icon(Icons.content_paste, size: 18),
                      onPressed: () {
                        _menuController.close();
                        unawaited(_execEdit(WebViewEditCommand.paste));
                      },
                      child: const Text(
                        'Paste',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ],
              child: const Text(
                'Find and Edit',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ],
    );
  }
}
