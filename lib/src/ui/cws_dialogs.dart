import 'package:material_ui/material_ui.dart';

import '../contracts/app_keys.dart';
import '../contracts/models.dart';
import '../extensions/cws_store_api.dart';

/// Chrome's `Add "name"?` prompt for a Chrome Web Store install.
Future<bool> showCwsInstallDialog(
  BuildContext context,
  CwsInstallPrompt prompt,
) async {
  final accepted = await showDialog<bool>(
    context: context,
    builder: (dialogContext) {
      final theme = Theme.of(dialogContext);
      return AlertDialog(
        key: AppKeys.cwsInstallDialog,
        title: Text('Add "${prompt.name}"?'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              if (prompt.warnings.isNotEmpty) ...<Widget>[
                Text('It can:', style: theme.textTheme.bodyMedium),
                const SizedBox(height: 8),
                for (final warning in prompt.warnings)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        const Text('•  '),
                        Expanded(child: Text(warning)),
                      ],
                    ),
                  ),
              ],
            ],
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: AppKeys.cwsInstallConfirm,
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Add extension'),
          ),
        ],
      );
    },
  );
  return accepted ?? false;
}

/// Chrome's `Remove "name"?` prompt, for the store's remove button.
Future<bool> showCwsUninstallDialog(
  BuildContext context,
  ExtensionRecord extension,
) async {
  final accepted = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      key: AppKeys.cwsUninstallDialog,
      title: Text('Remove "${extension.name}"?'),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: AppKeys.cwsUninstallConfirm,
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: const Text('Remove'),
        ),
      ],
    ),
  );
  return accepted ?? false;
}

/// Whether [pageUrl] is the Chrome Web Store (the only page that may call
/// its install APIs; native already limits the shim to that origin).
bool isCwsStoreOrigin(String? pageUrl) {
  final uri = Uri.tryParse(pageUrl ?? '');
  return uri != null &&
      uri.scheme == 'https' &&
      uri.host.toLowerCase() == 'chromewebstore.google.com' &&
      (!uri.hasPort || uri.port == 443);
}
