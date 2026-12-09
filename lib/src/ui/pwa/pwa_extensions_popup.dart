import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../contracts/app_keys.dart';
import '../../contracts/extension_port.dart';
import '../../contracts/models.dart';
import '../../contracts/platform_port.dart';
import '../../contracts/webview_port.dart';
import '../../extensions/extension_popup_sheet.dart';

/// PWA title-bar Extensions button and popup listing "Full access" extensions
/// plus a "Manage extensions" action that opens `rb://extensions` in the main
/// browser window.
class PwaExtensionsPopup extends StatefulWidget {
  const PwaExtensionsPopup({
    super.key,
    required this.profileId,
    this.extensionService,
    this.platformPort,
    this.webViewFactory,
  });

  final String profileId;
  final ExtensionServicePort? extensionService;
  final PlatformIntegrationPort? platformPort;
  final WebViewFactory? webViewFactory;

  @override
  State<PwaExtensionsPopup> createState() => _PwaExtensionsPopupState();
}

class _PwaExtensionsPopupState extends State<PwaExtensionsPopup> {
  final MenuController _menuController = MenuController();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final screenSize = MediaQuery.sizeOf(context);
    final maxWidth = math.max(160.0, screenSize.width - 16.0);
    final maxHeight = math.max(140.0, screenSize.height - 64.0);
    final menuMinWidth = math.min(240.0, maxWidth);
    final menuMaxWidth = math.min(300.0, maxWidth);

    return MenuAnchor(
      controller: _menuController,
      useRootOverlay: true,
      style: MenuStyle(
        maximumSize: WidgetStatePropertyAll<Size>(
          Size(menuMaxWidth, maxHeight),
        ),
      ),
      builder: (context, controller, child) {
        return IconButton(
          key: AppKeys.pwaExtensionsButton,
          tooltip: 'Extensions',
          icon: const Icon(Icons.extension, size: 20),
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
        ConstrainedBox(
          constraints: BoxConstraints(
            minWidth: menuMinWidth,
            maxWidth: menuMaxWidth,
          ),
          child: StreamBuilder<List<ExtensionRecord>>(
            stream: widget.extensionService?.extensionsStream,
            initialData: widget.extensionService?.installedExtensions,
            builder: (streamContext, snapshot) {
              final fullAccess =
                  widget.extensionService?.getFullAccessExtensions(
                    widget.profileId,
                  ) ??
                  const <ExtensionRecord>[];

              return Column(
                key: AppKeys.pwaExtensionsPopup,
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
                    child: Text(
                      'Full access',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  if (fullAccess.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 10,
                      ),
                      child: Text(
                        'No extensions have full access to this site.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    )
                  else
                    for (final ext in fullAccess)
                      MenuItemButton(
                        overflowAxis: Axis.vertical,
                        leadingIcon: const Icon(Icons.extension, size: 18),
                        onPressed: () {
                          _menuController.close();
                          final extService = widget.extensionService;
                          final wvFactory = widget.webViewFactory;
                          if (extService != null &&
                              wvFactory != null &&
                              mounted) {
                            unawaited(
                              showExtensionPopup(
                                context: this.context,
                                extensionRecord: ext,
                                profileId: widget.profileId,
                                webViewFactory: wvFactory,
                                extensionService: extService,
                              ),
                            );
                          }
                        },
                        child: Text(
                          ext.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  const Divider(height: 1),
                  MenuItemButton(
                    key: AppKeys.pwaManageExtensionsButton,
                    overflowAxis: Axis.vertical,
                    leadingIcon: const Icon(
                      Icons.settings_outlined,
                      size: 18,
                    ),
                    onPressed: () async {
                      _menuController.close();
                      await widget.platformPort?.openInMainBrowser(
                        url: RbRoutes.extensions,
                        profileId: widget.profileId,
                      );
                    },
                    child: const Text(
                      'Manage extensions',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}
