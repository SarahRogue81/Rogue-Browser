import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart' show getCrc32;
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:qr/qr.dart';

import '../../contracts/app_keys.dart';
import '../../contracts/download_port.dart';
import '../../contracts/models.dart';
import '../../contracts/platform_port.dart';
import '../../contracts/webview_port.dart';
import '../../routing/internal_url_router.dart';
import '../../state/profile_repository.dart';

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
          mimeType: 'message/rfc822',
        );
        if (targetFileUri == null) return;
      }

      final safUri = await downloadPort.saveLocalFileToSaf(
        localPath: savedLocalPath,
        fileName: fileName,
        mimeType: 'message/rfc822',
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
          mimeType: 'message/rfc822',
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

Future<void> showQrCodeModal({
  required BuildContext context,
  required DownloadPlatformPort downloadPort,
  required PlatformIntegrationPort platformPort,
  required ProfileRepository profileRepository,
  required String currentUrl,
}) {
  return showDialog<void>(
    context: context,
    builder: (dialogContext) {
      return _QrCodeDialog(
        downloadPort: downloadPort,
        platformPort: platformPort,
        profileRepository: profileRepository,
        currentUrl: currentUrl,
      );
    },
  );
}

class _QrCodeDialog extends StatefulWidget {
  const _QrCodeDialog({
    required this.downloadPort,
    required this.platformPort,
    required this.profileRepository,
    required this.currentUrl,
  });

  final DownloadPlatformPort downloadPort;
  final PlatformIntegrationPort platformPort;
  final ProfileRepository profileRepository;
  final String currentUrl;

  @override
  State<_QrCodeDialog> createState() => _QrCodeDialogState();
}

class _QrCodeDialogState extends State<_QrCodeDialog> {
  QrImage? _qrImage;
  String? _qrError;
  String? _statusMessage;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _buildQr();
  }

  void _buildQr() {
    final url = widget.currentUrl.trim();
    if (url.isEmpty) {
      _qrImage = null;
      _qrError = 'No URL to encode';
      return;
    }

    try {
      final payload = QrPayload.fromString(url);
      try {
        final code = QrCode(
          payload: payload,
          errorCorrectLevel: QrErrorCorrectLevel.medium,
        );
        _qrImage = QrImage(code);
        _qrError = null;
      } on InputTooLongException {
        final code = QrCode(
          payload: payload,
          errorCorrectLevel: QrErrorCorrectLevel.low,
        );
        _qrImage = QrImage(code);
        _qrError = null;
      }
    } on InputTooLongException {
      _qrImage = null;
      _qrError = 'URL is too long to encode as a QR code';
    } catch (_) {
      _qrImage = null;
      _qrError = 'Unable to generate QR code for this URL';
    }
  }

  Future<void> _copyLink() async {
    final url = widget.currentUrl.trim();
    if (url.isEmpty) return;
    await widget.platformPort.copyToClipboard(url);
    if (!mounted) return;
    setState(() => _statusMessage = 'Link copied');
  }

  Future<void> _downloadQrPng() async {
    final image = _qrImage;
    if (image == null || _saving) return;
    setState(() {
      _saving = true;
      _statusMessage = null;
    });

    try {
      final pngBytes = _encodeQrToPng(image);
      final settings = widget.profileRepository.activeSettings;
      const fileName = 'qr_code.png';
      String? targetFileUri;
      if (settings.askBeforeDownloading) {
        targetFileUri = await widget.downloadPort.pickSaveFileUri(
          suggestedFileName: fileName,
          mimeType: 'image/png',
        );
        if (targetFileUri == null) {
          if (mounted) setState(() => _saving = false);
          return;
        }
      }

      final savedUri = await widget.downloadPort.saveBytesToSaf(
        bytes: pngBytes,
        fileName: fileName,
        mimeType: 'image/png',
        treeUri: settings.downloadTreeUri,
        targetFileUri: targetFileUri,
      );

      if (savedUri == null || savedUri.trim().isEmpty) {
        if (mounted) {
          setState(() {
            _saving = false;
            _statusMessage = 'Failed to save QR code';
          });
        }
        return;
      }

      final now = DateTime.now().toUtc();
      await widget.profileRepository.upsertDownload(
        DownloadItem(
          id: 'qr_${now.microsecondsSinceEpoch}',
          profileId: widget.profileRepository.activeProfileId,
          url: widget.currentUrl,
          fileName: fileName,
          mimeType: 'image/png',
          targetUri: savedUri,
          bytesReceived: pngBytes.length,
          totalBytes: pngBytes.length,
          status: DownloadStatus.completed,
          startedAt: now,
          completedAt: DateTime.now().toUtc(),
        ),
      );
      if (mounted) {
        setState(() {
          _saving = false;
          _statusMessage = 'Saved $fileName';
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _statusMessage = 'Failed to save QR code';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final screen = MediaQuery.sizeOf(context);
    final qrSide = math.max(96.0, math.min(200.0, screen.shortestSide - 140));

    return AlertDialog(
      key: AppKeys.qrCodeModal,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      scrollable: true,
      title: const Text('Create QR Code'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (_qrImage != null)
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: theme.colorScheme.outlineVariant),
              ),
              child: SizedBox.square(
                dimension: qrSide,
                child: CustomPaint(painter: _QrPainter(_qrImage!)),
              ),
            )
          else
            Container(
              width: qrSide,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                _qrError ?? 'Unavailable',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall,
              ),
            ),
          const SizedBox(height: 12),
          Text(
            widget.currentUrl,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          if (_statusMessage != null) ...<Widget>[
            const SizedBox(height: 8),
            Text(
              _statusMessage!,
              textAlign: TextAlign.center,
              style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.primary,
              ),
            ),
          ],
        ],
      ),
      actions: <Widget>[
        OutlinedButton.icon(
          key: AppKeys.qrCodeCopyButton,
          icon: const Icon(Icons.content_copy, size: 16),
          label: const Text('Copy'),
          onPressed: widget.currentUrl.trim().isEmpty ? null : _copyLink,
        ),
        FilledButton.icon(
          key: AppKeys.qrCodeDownloadButton,
          icon: const Icon(Icons.download, size: 16),
          label: const Text('Download'),
          onPressed: (_qrImage == null || _saving) ? null : _downloadQrPng,
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

class _QrPainter extends CustomPainter {
  const _QrPainter(this.qrImage);

  final QrImage qrImage;

  @override
  void paint(Canvas canvas, Size size) {
    final count = qrImage.moduleCount;
    if (count <= 0) return;

    final whitePaint = Paint()..color = Colors.white;
    canvas.drawRect(Offset.zero & size, whitePaint);

    final cellSize = size.width / count;
    final darkPaint = Paint()..color = Colors.black;
    for (var row = 0; row < count; row++) {
      for (var col = 0; col < count; col++) {
        if (qrImage.isDark(row, col)) {
          canvas.drawRect(
            Rect.fromLTWH(
              col * cellSize,
              row * cellSize,
              cellSize + 0.25,
              cellSize + 0.25,
            ),
            darkPaint,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _QrPainter oldDelegate) {
    return oldDelegate.qrImage != qrImage;
  }
}

Uint8List _encodeQrToPng(
  QrImage image, {
  int scale = 8,
  int quietZone = 4,
}) {
  final count = image.moduleCount;
  final totalModules = count + quietZone * 2;
  final dim = totalModules * scale;

  final stride = 1 + dim;
  final raw = Uint8List(stride * dim);
  for (var y = 0; y < dim; y++) {
    final rowOffset = y * stride;
    raw[rowOffset] = 0; // filter type 0 (None)
    final modY = (y ~/ scale) - quietZone;
    final inRow = modY >= 0 && modY < count;
    for (var x = 0; x < dim; x++) {
      final modX = (x ~/ scale) - quietZone;
      final isDark = inRow && modX >= 0 && modX < count && image.isDark(modY, modX);
      raw[rowOffset + 1 + x] = isDark ? 0x00 : 0xFF;
    }
  }

  final compressed = Uint8List.fromList(zlib.encode(raw));
  final builder = BytesBuilder(copy: false)
    ..add(const <int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);

  final ihdr = ByteData(13)
    ..setUint32(0, dim, Endian.big)
    ..setUint32(4, dim, Endian.big)
    ..setUint8(8, 8) // bit depth
    ..setUint8(9, 0) // grayscale
    ..setUint8(10, 0) // compression
    ..setUint8(11, 0) // filter
    ..setUint8(12, 0); // interlace

  _writePngChunk(builder, 'IHDR', ihdr.buffer.asUint8List());
  _writePngChunk(builder, 'IDAT', compressed);
  _writePngChunk(builder, 'IEND', Uint8List(0));
  return builder.toBytes();
}

void _writePngChunk(BytesBuilder builder, String type, Uint8List data) {
  final lengthData = ByteData(4)..setUint32(0, data.length, Endian.big);
  final typeBytes = ascii.encode(type);
  final crcInput = Uint8List(typeBytes.length + data.length)
    ..setRange(0, typeBytes.length, typeBytes)
    ..setRange(typeBytes.length, typeBytes.length + data.length, data);
  final crc = getCrc32(crcInput);
  final crcData = ByteData(4)..setUint32(0, crc, Endian.big);

  builder
    ..add(lengthData.buffer.asUint8List())
    ..add(typeBytes)
    ..add(data)
    ..add(crcData.buffer.asUint8List());
}
