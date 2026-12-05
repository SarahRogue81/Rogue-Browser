import 'package:material_ui/material_ui.dart';

import '../contracts/app_keys.dart';
import '../contracts/extension_port.dart';
import '../contracts/models.dart';

class ExtensionsPage extends StatelessWidget {
  const ExtensionsPage({
    super.key,
    required this.profileId,
    this.extensionService,
  });

  final String profileId;
  final ExtensionServicePort? extensionService;

  @override
  Widget build(BuildContext context) {
    final service = extensionService;
    return Scaffold(
      key: AppKeys.extensionsPage,
      body: SafeArea(
        child: StreamBuilder<List<ExtensionRecord>>(
          key: ValueKey<ExtensionServicePort?>(service),
          stream: service?.extensionsStream,
          initialData:
              service?.installedExtensions ?? const <ExtensionRecord>[],
          builder: (context, snapshot) {
            final extensions = snapshot.data ?? const <ExtensionRecord>[];
            final theme = Theme.of(context);

            return ListView(
              padding: const EdgeInsets.all(20),
              children: <Widget>[
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    Text('Extensions', style: theme.textTheme.headlineSmall),
                    Text(
                      '${extensions.length} installed',
                      style: theme.textTheme.bodyMedium,
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                if (snapshot.hasError)
                  const Card.outlined(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: Column(
                        children: <Widget>[
                          Icon(Icons.error_outline, size: 40),
                          SizedBox(height: 12),
                          Text(
                            'Unable to load extensions.',
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
                    ),
                  )
                else if (extensions.isEmpty)
                  const Card.outlined(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: Column(
                        children: <Widget>[
                          Icon(Icons.extension, size: 40),
                          SizedBox(height: 12),
                          Text(
                            'No extensions installed. Install from Chrome Web Store.',
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
                    ),
                  )
                else
                  for (final ext in extensions)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: _ExtensionCard(
                        key: ValueKey<String>('${profileId}_${ext.id}'),
                        extension: ext,
                        profileId: profileId,
                        service: service,
                      ),
                    ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _ExtensionCard extends StatefulWidget {
  const _ExtensionCard({
    super.key,
    required this.extension,
    required this.profileId,
    required this.service,
  });

  final ExtensionRecord extension;
  final String profileId;
  final ExtensionServicePort? service;

  @override
  State<_ExtensionCard> createState() => _ExtensionCardState();
}

class _ExtensionCardState extends State<_ExtensionCard> {
  bool _isRemoving = false;

  Future<void> _handleRemove() async {
    final service = widget.service;
    if (service == null || _isRemoving) return;
    setState(() {
      _isRemoving = true;
    });
    try {
      await service.uninstall(widget.extension.id);
    } catch (_) {
      // Ignore uninstall failures cleanly and re-enable Remove if still present.
    } finally {
      if (mounted) {
        setState(() {
          _isRemoving = false;
        });
      }
    }
  }

  Future<void> _runServiceAction(Future<void> Function() action) async {
    try {
      await action();
    } catch (_) {
      // Ignore service action failures cleanly.
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final extension = widget.extension;
    final profileId = widget.profileId;
    final service = widget.service;
    final isEnabled = extension.isEnabledFor(profileId);
    final isPinned = extension.isPinnedFor(profileId);
    final hasFullAccess = extension.hasFullAccessFor(profileId);

    return Card.outlined(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const CircleAvatar(child: Icon(Icons.extension)),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        extension.name,
                        style: theme.textTheme.titleMedium,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        'v${extension.version} • ${extension.id}',
                        style: theme.textTheme.bodySmall,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (extension.description.isNotEmpty) ...<Widget>[
                        const SizedBox(height: 6),
                        Text(
                          extension.description,
                          style: theme.textTheme.bodyMedium,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Switch(
                  value: isEnabled,
                  onChanged: service == null
                      ? null
                      : (value) {
                          _runServiceAction(
                            () => service.setEnabled(
                              extensionId: extension.id,
                              profileId: profileId,
                              enabled: value,
                            ),
                          );
                        },
                ),
              ],
            ),
            if (extension.hostPermissions.isNotEmpty) ...<Widget>[
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: <Widget>[
                  for (final host in extension.hostPermissions)
                    Chip(
                      label: Text(
                        host,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      visualDensity: VisualDensity.compact,
                    ),
                ],
              ),
            ],
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Allow full access on all sites'),
              value: hasFullAccess,
              onChanged: service == null
                  ? null
                  : (value) {
                      _runServiceAction(
                        () => service.setFullAccess(
                          extensionId: extension.id,
                          profileId: profileId,
                          fullAccess: value,
                        ),
                      );
                    },
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                FilterChip(
                  avatar: Icon(
                    isPinned ? Icons.push_pin : Icons.push_pin_outlined,
                    size: 18,
                  ),
                  label: Text(isPinned ? 'Pinned to toolbar' : 'Pin to toolbar'),
                  selected: isPinned,
                  onSelected: service == null
                      ? null
                      : (value) {
                          _runServiceAction(
                            () => service.setPinned(
                              extensionId: extension.id,
                              profileId: profileId,
                              pinned: value,
                            ),
                          );
                        },
                ),
                OutlinedButton.icon(
                  icon: const Icon(Icons.delete_outline, size: 18),
                  label: const Text('Remove'),
                  onPressed:
                      (service == null || _isRemoving) ? null : _handleRemove,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
