import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../contracts/app_keys.dart';
import '../../contracts/download_port.dart';
import '../../contracts/models.dart';
import '../../contracts/platform_port.dart';
import '../../contracts/webview_port.dart';
import '../../routing/internal_url_router.dart';
import '../../state/profile_repository.dart';

export 'qr_code_dialog.dart' show showQrCodeModal;

enum _SaveFormat { mht, html }

void _showSnack(BuildContext context, String message) {
  _showSnackWithMessenger(ScaffoldMessenger.maybeOf(context), message);
}

void _showSnackWithMessenger(
  ScaffoldMessengerState? messenger,
  String message,
) {
  if (messenger == null || !messenger.mounted) return;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

String _sanitizeFilename(String title, String url) {
  final parsed = Uri.tryParse(url);
  final rawBase = title.trim().isNotEmpty
      ? title.trim()
      : (parsed?.host.isNotEmpty == true ? parsed!.host : 'page');
  final cleaned = rawBase
      .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]+'), '_')
      .replaceAll(RegExp(r'\s+'), '_')
      .trim();
  if (cleaned.isEmpty) return 'page';
  return cleaned.length > 64 ? cleaned.substring(0, 64) : cleaned;
}

String _suggestLabel(String title, String url) {
  final trimmedTitle = title.trim();
  if (trimmedTitle.isNotEmpty && trimmedTitle != url) {
    return trimmedTitle;
  }
  final parsed = Uri.tryParse(url);
  if (parsed != null && parsed.host.isNotEmpty) {
    return parsed.host;
  }
  return url.trim().isNotEmpty ? url.trim() : 'Rogue App';
}

String _clampShortcutLabel(String label) {
  final trimmed = label.trim();
  if (trimmed.length <= 128) return trimmed;
  return trimmed.substring(0, 128);
}

Uint8List? _decodeFavicon(String? faviconBase64) {
  if (faviconBase64 == null || faviconBase64.trim().isEmpty) return null;
  try {
    final cleaned = faviconBase64.contains(',')
        ? faviconBase64.split(',').last
        : faviconBase64;
    return base64Decode(cleaned.trim());
  } catch (_) {
    return null;
  }
}

Future<void> showSavePageAsDialog({
  required BuildContext context,
  required WebViewControllerPort? controller,
  required DownloadPlatformPort downloadPort,
  required PlatformIntegrationPort platformPort,
  required ProfileRepository profileRepository,
  required String currentUrl,
  required String currentTitle,
}) async {
  if (controller == null ||
      currentUrl.trim().isEmpty ||
      InternalUrlRouter.isInternalUrl(currentUrl)) {
    _showSnack(context, 'This page cannot be saved');
    return;
  }

  final messenger = ScaffoldMessenger.maybeOf(context);
  final format = await showDialog<_SaveFormat>(
    context: context,
    builder: (dialogContext) {
      return AlertDialog(
        scrollable: true,
        title: const Text('Save page as . . .'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            ListTile(
              key: AppKeys.savePageMhtOption,
              leading: const Icon(Icons.description),
              title: const Text('Webpage, Single File (.mht)'),
              subtitle: const Text('MHTML web archive'),
              onTap: () => Navigator.of(dialogContext).pop(_SaveFormat.mht),
            ),
            ListTile(
              key: AppKeys.savePageHtmlOption,
              leading: const Icon(Icons.code),
              title: const Text('Webpage, HTML Only (.html)'),
              subtitle: const Text('HTML source document'),
              onTap: () => Navigator.of(dialogContext).pop(_SaveFormat.html),
            ),
          ],
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Cancel'),
          ),
        ],
      );
    },
  );

  if (format == null) return;

  final profileId = profileRepository.activeProfileId;
  final settings = profileRepository.activeSettings;
  final baseName = _sanitizeFilename(currentTitle, currentUrl);
  final now = DateTime.now().toUtc();
  final downloadId = 'save_${now.microsecondsSinceEpoch}';

  if (format == _SaveFormat.mht) {
    final fileName = '$baseName.mht';
    try {
      String cacheDir;
      try {
        final dirs = await platformPort.getAppDirectories();
        cacheDir = dirs.cacheDir;
      } catch (_) {
        cacheDir = Directory.systemTemp.path;
      }
      final localPath = p.join(cacheDir, fileName);
      final savedLocalPath = await controller.saveWebArchive(localPath);
      if (savedLocalPath == null || savedLocalPath.trim().isEmpty) {
        _showSnackWithMessenger(messenger, 'Failed to save web archive');
        return;
      }

      String? targetFileUri;
      if (settings.askBeforeDownloading) {
        targetFileUri = await downloadPort.pickSaveFileUri(
          suggestedFileName: fileName,
          mimeType: 'multipart/related',
        );
        if (targetFileUri == null) return;
      }

      final safUri = await downloadPort.saveLocalFileToSaf(
        localPath: savedLocalPath,
        fileName: fileName,
        mimeType: 'multipart/related',
        treeUri: settings.downloadTreeUri,
        targetFileUri: targetFileUri,
      );
      if (safUri == null || safUri.trim().isEmpty) {
        _showSnackWithMessenger(messenger, 'Failed to export web archive');
        return;
      }

      await profileRepository.upsertDownload(
        DownloadItem(
          id: downloadId,
          profileId: profileId,
          url: currentUrl,
          fileName: fileName,
          mimeType: 'multipart/related',
          targetUri: safUri,
          status: DownloadStatus.completed,
          startedAt: now,
          completedAt: DateTime.now().toUtc(),
        ),
      );
      if (settings.showDownloadsWhenDone) {
        _showSnackWithMessenger(messenger, 'Saved $fileName');
      }
    } catch (_) {
      _showSnackWithMessenger(messenger, 'Failed to save web archive');
    }
    return;
  }

  // HTML flow
  try {
    final html = await controller.captureHtml();
    if (html == null || html.isEmpty) {
      _showSnackWithMessenger(messenger, 'Failed to capture HTML');
      return;
    }

    final fileName = '$baseName.html';
    final bytes = Uint8List.fromList(utf8.encode(html));
    String? targetFileUri;
    if (settings.askBeforeDownloading) {
      targetFileUri = await downloadPort.pickSaveFileUri(
        suggestedFileName: fileName,
        mimeType: 'text/html',
      );
      if (targetFileUri == null) return;
    }

    final safUri = await downloadPort.saveBytesToSaf(
      bytes: bytes,
      fileName: fileName,
      mimeType: 'text/html',
      treeUri: settings.downloadTreeUri,
      targetFileUri: targetFileUri,
    );
    if (safUri == null || safUri.trim().isEmpty) {
      _showSnackWithMessenger(messenger, 'Failed to export HTML');
      return;
    }

    await profileRepository.upsertDownload(
      DownloadItem(
        id: downloadId,
        profileId: profileId,
        url: currentUrl,
        fileName: fileName,
        mimeType: 'text/html',
        targetUri: safUri,
        bytesReceived: bytes.length,
        totalBytes: bytes.length,
        status: DownloadStatus.completed,
        startedAt: now,
        completedAt: DateTime.now().toUtc(),
      ),
    );
    if (settings.showDownloadsWhenDone) {
      _showSnackWithMessenger(messenger, 'Saved $fileName');
    }
  } catch (_) {
    _showSnackWithMessenger(messenger, 'Failed to export HTML');
  }
}

Future<void> showInstallPageAsAppDialog({
  required BuildContext context,
  required ProfileRepository profileRepository,
  required PlatformIntegrationPort platformPort,
  required String currentUrl,
  required String currentTitle,
  String? faviconUrl,
  String? faviconBase64,
}) async {
  if (currentUrl.trim().isEmpty || InternalUrlRouter.isInternalUrl(currentUrl)) {
    _showSnack(context, 'Cannot install internal page as app');
    return;
  }

  await showDialog<void>(
    context: context,
    builder: (dialogContext) {
      return _InstallAppDialog(
        profileRepository: profileRepository,
        platformPort: platformPort,
        currentUrl: currentUrl,
        currentTitle: currentTitle,
        faviconUrl: faviconUrl,
        faviconBase64: faviconBase64,
        parentContext: context,
      );
    },
  );
}

class _InstallAppDialog extends StatefulWidget {
  const _InstallAppDialog({
    required this.profileRepository,
    required this.platformPort,
    required this.currentUrl,
    required this.currentTitle,
    required this.faviconUrl,
    required this.faviconBase64,
    required this.parentContext,
  });

  final ProfileRepository profileRepository;
  final PlatformIntegrationPort platformPort;
  final String currentUrl;
  final String currentTitle;
  final String? faviconUrl;
  final String? faviconBase64;
  final BuildContext parentContext;

  @override
  State<_InstallAppDialog> createState() => _InstallAppDialogState();
}

class _InstallAppDialogState extends State<_InstallAppDialog> {
  late final TextEditingController _nameController;
  String? _error;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(
      text: _suggestLabel(widget.currentTitle, widget.currentUrl),
    );
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _install() async {
    if (_submitting) return;
    final trimmed = _nameController.text.trim();
    if (trimmed.isEmpty) {
      setState(() => _error = 'Enter an app name');
      return;
    }
    setState(() {
      _error = null;
      _submitting = true;
    });

    final profileId = widget.profileRepository.activeProfileId;
    final app = await widget.profileRepository.installPwaApp(
      name: trimmed,
      startUrl: widget.currentUrl,
      openAsWindow: true,
      profileId: profileId,
      iconUrl: widget.faviconUrl,
      iconBase64: widget.faviconBase64,
    );
    final pinned = await widget.platformPort.pinShortcut(
      id: app.id,
      label: _clampShortcutLabel(app.name),
      url: app.startUrl,
      profileId: profileId,
      openAsWindow: true,
      iconPngBytes: _decodeFavicon(widget.faviconBase64),
    );
    await widget.platformPort.launchPwaWindow(app);
    if (mounted) {
      Navigator.of(context).pop();
    }
    if (!pinned && widget.parentContext.mounted) {
      _showSnack(
        widget.parentContext,
        'App installed; launcher declined pinned shortcut',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      title: const Text('Install page as app . . .'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          TextField(
            controller: _nameController,
            decoration: InputDecoration(
              labelText: 'App name',
              border: const OutlineInputBorder(),
              errorText: _error,
            ),
            onSubmitted: (_) => _install(),
          ),
          const SizedBox(height: 8),
          Text(
            widget.currentUrl,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
      actions: <Widget>[
        TextButton(
          onPressed: _submitting ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _submitting ? null : _install,
          child: const Text('Install'),
        ),
      ],
    );
  }
}

Future<void> showCreateShortcutDialog({
  required BuildContext context,
  required ProfileRepository profileRepository,
  required PlatformIntegrationPort platformPort,
  required String currentUrl,
  required String currentTitle,
  String? faviconUrl,
  String? faviconBase64,
}) async {
  if (currentUrl.trim().isEmpty) {
    _showSnack(context, 'No URL available for shortcut');
    return;
  }

  await showDialog<void>(
    context: context,
    builder: (dialogContext) {
      return _CreateShortcutDialog(
        profileRepository: profileRepository,
        platformPort: platformPort,
        currentUrl: currentUrl,
        currentTitle: currentTitle,
        faviconUrl: faviconUrl,
        faviconBase64: faviconBase64,
        parentContext: context,
      );
    },
  );
}

class _CreateShortcutDialog extends StatefulWidget {
  const _CreateShortcutDialog({
    required this.profileRepository,
    required this.platformPort,
    required this.currentUrl,
    required this.currentTitle,
    required this.faviconUrl,
    required this.faviconBase64,
    required this.parentContext,
  });

  final ProfileRepository profileRepository;
  final PlatformIntegrationPort platformPort;
  final String currentUrl;
  final String currentTitle;
  final String? faviconUrl;
  final String? faviconBase64;
  final BuildContext parentContext;

  @override
  State<_CreateShortcutDialog> createState() => _CreateShortcutDialogState();
}

class _CreateShortcutDialogState extends State<_CreateShortcutDialog> {
  late final TextEditingController _nameController;
  bool _openAsWindow = false;
  String? _nameError;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(
      text: _suggestLabel(widget.currentTitle, widget.currentUrl),
    );
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final trimmed = _nameController.text.trim();
    if (trimmed.isEmpty) {
      setState(() => _nameError = 'Enter a shortcut name');
      return;
    }

    setState(() {
      _nameError = null;
      _submitting = true;
    });

    final profileId = widget.profileRepository.activeProfileId;
    final safeLabel = _clampShortcutLabel(trimmed);
    final iconBytes = _decodeFavicon(widget.faviconBase64);

    final bool pinned;
    if (_openAsWindow) {
      final app = await widget.profileRepository.installPwaApp(
        name: trimmed,
        startUrl: widget.currentUrl,
        openAsWindow: true,
        profileId: profileId,
        iconUrl: widget.faviconUrl,
        iconBase64: widget.faviconBase64,
      );
      pinned = await widget.platformPort.pinShortcut(
        id: app.id,
        label: safeLabel,
        url: widget.currentUrl,
        profileId: profileId,
        openAsWindow: true,
        iconPngBytes: iconBytes,
      );
    } else {
      pinned = await widget.platformPort.pinShortcut(
        id: 'sc_${DateTime.now().microsecondsSinceEpoch}',
        label: safeLabel,
        url: widget.currentUrl,
        profileId: profileId,
        openAsWindow: false,
        iconPngBytes: iconBytes,
      );
    }

    if (mounted) {
      Navigator.of(context).pop();
    }
    if (widget.parentContext.mounted) {
      _showSnack(
        widget.parentContext,
        pinned
            ? 'Shortcut created: $safeLabel'
            : 'Launcher declined pinned shortcut',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: AppKeys.createShortcutDialog,
      scrollable: true,
      title: const Text('Create shortcut . . .'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          TextField(
            key: AppKeys.shortcutNameField,
            controller: _nameController,
            decoration: InputDecoration(
              labelText: 'Shortcut name',
              border: const OutlineInputBorder(),
              errorText: _nameError,
            ),
            onSubmitted: (_) => _submit(),
          ),
          const SizedBox(height: 8),
          CheckboxListTile(
            key: AppKeys.shortcutOpenAsWindowCheckbox,
            value: _openAsWindow,
            onChanged: _submitting
                ? null
                : (value) => setState(() => _openAsWindow = value ?? false),
            title: const Text('Open as window'),
            controlAffinity: ListTileControlAffinity.leading,
            contentPadding: EdgeInsets.zero,
          ),
        ],
      ),
      actions: <Widget>[
        TextButton(
          key: AppKeys.shortcutCancelButton,
          onPressed: _submitting ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: AppKeys.shortcutConfirmButton,
          onPressed: _submitting ? null : _submit,
          child: const Text('Create'),
        ),
      ],
    );
  }
}
