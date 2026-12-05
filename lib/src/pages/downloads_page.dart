import 'package:material_ui/material_ui.dart';

import '../contracts/app_keys.dart';
import '../contracts/download_port.dart';
import '../contracts/models.dart';

class DownloadsPage extends StatelessWidget {
  const DownloadsPage({
    super.key,
    required this.downloads,
    this.downloadPort,
    this.onCancelDownload,
    this.onRemoveDownload,
    this.onClearCompleted,
  });

  final List<DownloadItem> downloads;
  final DownloadPlatformPort? downloadPort;
  final ValueChanged<String>? onCancelDownload;
  final ValueChanged<String>? onRemoveDownload;
  final VoidCallback? onClearCompleted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final sorted = List<DownloadItem>.from(downloads)
      ..sort((a, b) => b.startedAt.compareTo(a.startedAt));
    final hasClearable = sorted.any(
      (d) =>
          d.status == DownloadStatus.completed ||
          d.status == DownloadStatus.failed ||
          d.status == DownloadStatus.cancelled,
    );

    return Scaffold(
      key: AppKeys.downloadsPage,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: <Widget>[
            Wrap(
              spacing: 12,
              runSpacing: 8,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                Text('Downloads', style: theme.textTheme.headlineSmall),
                OutlinedButton.icon(
                  icon: const Icon(Icons.clear_all),
                  label: const Text('Clear completed'),
                  onPressed: hasClearable ? onClearCompleted : null,
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (sorted.isEmpty)
              const Card.outlined(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Column(
                    children: <Widget>[
                      Icon(Icons.download, size: 40),
                      SizedBox(height: 12),
                      Text('No downloads yet'),
                    ],
                  ),
                ),
              )
            else
              for (final item in sorted)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: _DownloadCard(
                    item: item,
                    downloadPort: downloadPort,
                    onCancelDownload: onCancelDownload,
                    onRemoveDownload: onRemoveDownload,
                  ),
                ),
          ],
        ),
      ),
    );
  }
}

class _DownloadCard extends StatelessWidget {
  const _DownloadCard({
    required this.item,
    required this.downloadPort,
    required this.onCancelDownload,
    required this.onRemoveDownload,
  });

  final DownloadItem item;
  final DownloadPlatformPort? downloadPort;
  final ValueChanged<String>? onCancelDownload;
  final ValueChanged<String>? onRemoveDownload;

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  String _statusLabel() {
    switch (item.status) {
      case DownloadStatus.pending:
        return 'Pending';
      case DownloadStatus.inProgress:
        if (item.totalBytes != null && item.totalBytes! > 0) {
          return '${_formatBytes(item.bytesReceived)} / ${_formatBytes(item.totalBytes!)}';
        }
        return _formatBytes(item.bytesReceived);
      case DownloadStatus.completed:
        return item.totalBytes != null
            ? 'Completed • ${_formatBytes(item.totalBytes!)}'
            : 'Completed';
      case DownloadStatus.failed:
        return item.errorMessage ?? 'Download failed';
      case DownloadStatus.cancelled:
        return 'Cancelled';
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isActive =
        item.status == DownloadStatus.pending ||
        item.status == DownloadStatus.inProgress;
    final progressValue =
        (item.totalBytes != null && item.totalBytes! > 0)
            ? (item.bytesReceived / item.totalBytes!).clamp(0.0, 1.0)
            : null;

    return Card.outlined(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(
                  item.status == DownloadStatus.completed
                      ? Icons.download_done
                      : item.status == DownloadStatus.failed
                          ? Icons.error_outline
                          : Icons.download,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        item.fileName,
                        style: theme.textTheme.titleMedium,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        item.url,
                        style: theme.textTheme.bodySmall,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _statusLabel(),
                        style: theme.textTheme.bodySmall,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (isActive) ...<Widget>[
              const SizedBox(height: 12),
              LinearProgressIndicator(value: progressValue),
            ],
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                if (item.status == DownloadStatus.completed &&
                    item.targetUri != null &&
                    item.targetUri!.isNotEmpty)
                  FilledButton.tonalIcon(
                    icon: const Icon(Icons.open_in_new, size: 18),
                    label: const Text('Open'),
                    onPressed: downloadPort == null
                        ? null
                        : () async {
                            try {
                              await downloadPort!.openUri(item.targetUri!);
                            } catch (_) {
                              // Ignore native open errors cleanly.
                            }
                          },
                  ),
                if (isActive)
                  OutlinedButton.icon(
                    icon: const Icon(Icons.cancel, size: 18),
                    label: const Text('Cancel'),
                    onPressed:
                        (downloadPort == null && onCancelDownload == null)
                            ? null
                            : () async {
                                onCancelDownload?.call(item.id);
                                try {
                                  await downloadPort?.cancelDownload(item.id);
                                } catch (_) {
                                  // Ignore native cancel errors cleanly.
                                }
                              },
                  )
                else
                  OutlinedButton.icon(
                    icon: const Icon(Icons.delete_outline, size: 18),
                    label: const Text('Remove'),
                    onPressed: onRemoveDownload == null
                        ? null
                        : () => onRemoveDownload!(item.id),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
