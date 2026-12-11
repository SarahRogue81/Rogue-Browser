import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:qr/qr.dart';

import '../../contracts/app_keys.dart';
import '../../contracts/download_port.dart';
import '../../contracts/models.dart';
import '../../contracts/platform_port.dart';
import '../../state/profile_repository.dart';

/// Chrome's limit for a QR code's text (QRCodeGeneratorBubble's
/// kMaxURLLength).
const int kMaxQrTextLength = 2000;

/// The QR code for [text], or null if it can't be made (empty, too long).
/// High error correction leaves room for the picture in the middle; very
/// long text falls back to medium, as the picture is then smaller.
QrImage? qrImageFor(String text) {
  final value = text.trim();
  if (value.isEmpty || value.length > kMaxQrTextLength) return null;
  final payload = QrPayload.fromString(value);
  for (final level in <QrErrorCorrectLevel>[
    QrErrorCorrectLevel.high,
    QrErrorCorrectLevel.medium,
  ]) {
    try {
      return QrImage(QrCode(payload: payload, errorCorrectLevel: level));
    } on InputTooLongException {
      continue;
    } catch (_) {
      return null;
    }
  }
  return null;
}

/// The file Chrome names a downloaded QR code: `qrcode_<host>.png`.
String qrFileName(String text) {
  final host = Uri.tryParse(text.trim())?.host ?? '';
  final safe = host.replaceAll(RegExp(r'[^A-Za-z0-9.-]'), '_');
  return safe.isEmpty ? 'qrcode.png' : 'qrcode_$safe.png';
}

/// Chrome's "Scan QR Code" dialog: the code (round dots, rounded corner
/// markers, Rogue's globe in the middle where Chrome has its dinosaur), the
/// text it holds, which can be edited, and Copy (the picture) and Download.
Future<void> showQrCodeModal({
  required BuildContext context,
  required DownloadPlatformPort downloadPort,
  required PlatformIntegrationPort platformPort,
  required ProfileRepository profileRepository,
  required String currentUrl,
}) {
  return showDialog<void>(
    context: context,
    builder: (_) => _QrCodeDialog(
      downloadPort: downloadPort,
      platformPort: platformPort,
      profileRepository: profileRepository,
      currentUrl: currentUrl,
    ),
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
  late final TextEditingController _text =
      TextEditingController(text: widget.currentUrl)
        ..selection = TextSelection(
          baseOffset: 0,
          extentOffset: widget.currentUrl.length,
        );
  late QrImage? _qr = qrImageFor(widget.currentUrl);
  String? _status;
  bool _busy = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    setState(() {
      _qr = qrImageFor(value);
      _status = null;
    });
  }

  String? get _error {
    final value = _text.text.trim();
    if (value.isEmpty) return null;
    if (value.length > kMaxQrTextLength) {
      return 'Can’t create a QR code: the text is longer than '
          '$kMaxQrTextLength characters';
    }
    return _qr == null ? 'Can’t create a QR code for this text' : null;
  }

  Future<Uint8List?> _png() async {
    final qr = _qr;
    if (qr == null) return null;
    final logo = await _globeLogo();
    return qrPng(qr, logo: logo);
  }

  Future<void> _copy() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final png = await _png();
      final ok =
          png != null &&
          await widget.platformPort.copyImageToClipboard(
            png,
            fileName: qrFileName(_text.text),
          );
      if (mounted) setState(() => _status = ok ? 'Copied' : 'Can’t copy');
    } catch (_) {
      if (mounted) setState(() => _status = 'Can’t copy');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _download() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final png = await _png();
      if (png == null) return;
      final fileName = qrFileName(_text.text);
      final settings = widget.profileRepository.activeSettings;
      String? target;
      if (settings.askBeforeDownloading) {
        target = await widget.downloadPort.pickSaveFileUri(
          suggestedFileName: fileName,
          mimeType: 'image/png',
        );
        if (target == null) return;
      }
      final saved = await widget.downloadPort.saveBytesToSaf(
        bytes: png,
        fileName: fileName,
        mimeType: 'image/png',
        treeUri: settings.downloadTreeUri,
        targetFileUri: target,
      );
      if (saved == null || saved.trim().isEmpty) {
        if (mounted) setState(() => _status = 'Can’t download');
        return;
      }
      final now = DateTime.now().toUtc();
      await widget.profileRepository.upsertDownload(
        DownloadItem(
          id: 'qr_${now.microsecondsSinceEpoch}',
          profileId: widget.profileRepository.activeProfileId,
          url: _text.text.trim(),
          fileName: fileName,
          mimeType: 'image/png',
          targetUri: saved,
          bytesReceived: png.length,
          totalBytes: png.length,
          status: DownloadStatus.completed,
          startedAt: now,
          completedAt: now,
        ),
      );
      if (mounted) setState(() => _status = 'Downloaded $fileName');
    } catch (_) {
      if (mounted) setState(() => _status = 'Can’t download');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final qr = _qr;
    final error = _error;
    return Dialog(
      key: AppKeys.qrCodeModal,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 340),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 12, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      'Scan QR Code',
                      style: theme.textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: AspectRatio(
                  aspectRatio: 1,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: theme.colorScheme.outlineVariant,
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: qr == null
                          ? Center(
                              child: Text(
                                error ?? '',
                                textAlign: TextAlign.center,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: Colors.black54,
                                ),
                              ),
                            )
                          : CustomPaint(
                              painter: QrPainter(qr, logo: Icons.public),
                            ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: TextField(
                  controller: _text,
                  autofocus: true,
                  onChanged: _onChanged,
                  decoration: InputDecoration(
                    border: const OutlineInputBorder(),
                    isDense: true,
                    errorText: error,
                    errorMaxLines: 2,
                  ),
                ),
              ),
              if (_status != null) ...<Widget>[
                const SizedBox(height: 8),
                Text(
                  _status!,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: theme.colorScheme.primary,
                  ),
                ),
              ],
              const SizedBox(height: 16),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: <Widget>[
                  Tooltip(
                    message: 'Scan this with a phone’s camera to open it there',
                    child: Icon(
                      Icons.info_outline,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Wrap(
                      alignment: WrapAlignment.end,
                      spacing: 8,
                      runSpacing: 8,
                      children: <Widget>[
                        OutlinedButton(
                          key: AppKeys.qrCodeCopyButton,
                          onPressed: qr == null || _busy ? null : _copy,
                          child: const Text('Copy'),
                        ),
                        OutlinedButton(
                          key: AppKeys.qrCodeDownloadButton,
                          onPressed: qr == null || _busy ? null : _download,
                          child: const Text('Download'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Rogue's globe, drawn once for QR pictures.
Future<ui.Image> _globeLogo() async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  _paintIcon(canvas, Icons.public, const Offset(0, 0), 96, Colors.black);
  return recorder.endRecording().toImage(96, 96);
}

void _paintIcon(
  Canvas canvas,
  IconData icon,
  Offset at,
  double size,
  Color color,
) {
  final painter = TextPainter(
    textDirection: TextDirection.ltr,
    text: TextSpan(
      text: String.fromCharCode(icon.codePoint),
      style: TextStyle(
        inherit: false,
        fontSize: size,
        height: 1,
        fontFamily: icon.fontFamily,
        package: icon.fontPackage,
        color: color,
      ),
    ),
  )..layout();
  painter.paint(canvas, at);
}

/// The size of the picture in the middle, in modules: about a fifth of the
/// code, leaving every error-correction level room to read it.
int _logoModules(int count) {
  final n = (count * 0.2).round();
  return n.isOdd == count.isOdd ? n : n + 1;
}

bool _inFinder(int row, int col, int count) =>
    (row < 7 && col < 7) ||
    (row < 7 && col >= count - 7) ||
    (row >= count - 7 && col < 7);

/// Draws a QR code as Chrome does: round dots, rounded corner markers, and
/// a picture in the middle on a clear patch.
void paintQr(
  Canvas canvas,
  Size size,
  QrImage qr, {
  void Function(Canvas canvas, Rect box)? paintLogo,
}) {
  final count = qr.moduleCount;
  final cell = size.width / count;
  final dark = Paint()..color = Colors.black;
  final light = Paint()..color = Colors.white;
  final logoN = _logoModules(count);
  final logoStart = (count - logoN) ~/ 2;
  bool inLogo(int r, int c) =>
      paintLogo != null &&
      r >= logoStart &&
      r < logoStart + logoN &&
      c >= logoStart &&
      c < logoStart + logoN;
  for (var r = 0; r < count; r++) {
    for (var c = 0; c < count; c++) {
      if (_inFinder(r, c, count) || inLogo(r, c) || !qr.isDark(r, c)) continue;
      canvas.drawCircle(
        Offset((c + 0.5) * cell, (r + 0.5) * cell),
        cell * 0.42,
        dark,
      );
    }
  }
  for (final corner in <Offset>[
    Offset.zero,
    Offset((count - 7) * cell, 0),
    Offset(0, (count - 7) * cell),
  ]) {
    final outer = corner & Size.square(7 * cell);
    canvas.drawRRect(
      RRect.fromRectAndRadius(outer, Radius.circular(cell * 2)),
      dark,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(outer.deflate(cell), Radius.circular(cell * 1.4)),
      light,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(outer.deflate(cell * 2), Radius.circular(cell)),
      dark,
    );
  }
  if (paintLogo != null) {
    final box = Rect.fromLTWH(
      logoStart * cell,
      logoStart * cell,
      logoN * cell,
      logoN * cell,
    );
    paintLogo(canvas, box.deflate(cell * 0.3));
  }
}

/// The QR code on screen.
class QrPainter extends CustomPainter {
  const QrPainter(this.qr, {this.logo});

  final QrImage qr;
  final IconData? logo;

  @override
  void paint(Canvas canvas, Size size) {
    final logo = this.logo;
    paintQr(
      canvas,
      size,
      qr,
      paintLogo: logo == null
          ? null
          : (canvas, box) =>
                _paintIcon(canvas, logo, box.topLeft, box.width, Colors.black),
    );
  }

  @override
  bool shouldRepaint(QrPainter old) => old.qr != qr || old.logo != logo;
}

/// The QR code as a PNG, with a white margin (Chrome's download is the same
/// picture as the dialog shows).
Future<Uint8List?> qrPng(QrImage qr, {ui.Image? logo, int cellPx = 10}) async {
  final count = qr.moduleCount;
  final margin = 4 * cellPx;
  final side = count * cellPx + 2 * margin;
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(
    Rect.fromLTWH(0, 0, side.toDouble(), side.toDouble()),
    Paint()..color = Colors.white,
  );
  canvas.translate(margin.toDouble(), margin.toDouble());
  paintQr(
    canvas,
    Size.square((count * cellPx).toDouble()),
    qr,
    paintLogo: logo == null
        ? null
        : (canvas, box) => canvas.drawImageRect(
            logo,
            Rect.fromLTWH(0, 0, logo.width.toDouble(), logo.height.toDouble()),
            box,
            Paint()..filterQuality = FilterQuality.high,
          ),
  );
  final image = await recorder.endRecording().toImage(side, side);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return data?.buffer.asUint8List();
}
