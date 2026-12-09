import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../contracts/app_keys.dart';
import '../../contracts/extension_port.dart';
import '../../contracts/models.dart';
import '../../contracts/platform_port.dart';
import '../../contracts/webview_port.dart';
import '../../state/profile_repository.dart';
import 'pwa_extensions_popup.dart';
import 'pwa_menu.dart';

/// Chromium-style title bar for standalone PWA windows (`PwaActivity`).
class PwaTitleBar extends StatelessWidget {
  const PwaTitleBar({
    super.key,
    required this.app,
    required this.currentUrl,
    required this.currentTitle,
    required this.profileId,
    this.faviconBase64,
    this.controller,
    this.webViewFactory,
    this.extensionService,
    this.platformPort,
    this.profileRepository,
    required this.onOpenFind,
    this.onUninstalled,
  });

  final PwaApp app;
  final String currentUrl;
  final String currentTitle;
  final String profileId;
  final String? faviconBase64;
  final WebViewControllerPort? controller;
  final WebViewFactory? webViewFactory;
  final ExtensionServicePort? extensionService;
  final PlatformIntegrationPort? platformPort;
  final ProfileRepository? profileRepository;
  final VoidCallback onOpenFind;
  final VoidCallback? onUninstalled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final displayTitle = currentTitle.trim().isNotEmpty
        ? currentTitle.trim()
        : (app.name.trim().isNotEmpty ? app.name.trim() : currentUrl);
    final originText = _formatOrigin(
      currentUrl.trim().isNotEmpty ? currentUrl.trim() : app.startUrl,
    );

    return Material(
      key: AppKeys.pwaTitleBar,
      color: theme.colorScheme.surfaceContainer,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          SizedBox(
            height: 48,
            child: Row(
              children: <Widget>[
                const SizedBox(width: 10),
                _PwaAppIcon(iconBase64: faviconBase64 ?? app.iconBase64),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        displayTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall,
                      ),
                      if (originText.isNotEmpty)
                        Text(
                          originText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontSize: 11,
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                ),
                PwaExtensionsPopup(
                  profileId: profileId,
                  extensionService: extensionService,
                  platformPort: platformPort,
                  webViewFactory: webViewFactory,
                ),
                PwaMenu(
                  app: app,
                  currentUrl: currentUrl,
                  profileId: profileId,
                  controller: controller,
                  platformPort: platformPort,
                  profileRepository: profileRepository,
                  onOpenFind: onOpenFind,
                  onUninstalled: onUninstalled,
                ),
                const SizedBox(width: 4),
              ],
            ),
          ),
          const Divider(height: 1),
        ],
      ),
    );
  }

  static String _formatOrigin(String rawUrl) {
    final parsed = Uri.tryParse(rawUrl);
    if (parsed != null && parsed.hasScheme && parsed.host.isNotEmpty) {
      return '${parsed.scheme}://${parsed.host}'
          '${parsed.hasPort ? ':${parsed.port}' : ''}';
    }
    return rawUrl;
  }
}

class _PwaAppIcon extends StatelessWidget {
  const _PwaAppIcon({this.iconBase64});

  final String? iconBase64;

  @override
  Widget build(BuildContext context) {
    final bytes = _decodeBase64Icon(iconBase64);
    if (bytes == null) {
      return const Icon(Icons.apps, size: 18);
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: Image.memory(
        bytes,
        width: 18,
        height: 18,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => const Icon(Icons.apps, size: 18),
      ),
    );
  }

  static Uint8List? _decodeBase64Icon(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final clean = raw.contains(',') ? raw.split(',').last : raw;
      final bytes = base64Decode(clean.trim());
      return bytes.isEmpty ? null : bytes;
    } catch (_) {
      return null;
    }
  }
}
