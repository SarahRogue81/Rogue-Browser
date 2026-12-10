import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../contracts/extension_port.dart';
import '../contracts/models.dart';
import '../contracts/webview_port.dart';

/// Displays an extension's `action.default_popup` inside a Material You dialog.
Future<void> showExtensionPopup({
  required BuildContext context,
  required ExtensionRecord extensionRecord,
  required String profileId,
  required WebViewFactory webViewFactory,
  required ExtensionServicePort extensionService,
  double maxWidth = 380,
  double maxHeight = 480,
}) {
  return showDialog<void>(
    context: context,
    builder: (dialogContext) {
      return Dialog(
        insetPadding: const EdgeInsets.all(12),
        // The popup sizes to its page, which may be narrower than a dialog's
        // usual minimum.
        constraints: const BoxConstraints(),
        clipBehavior: Clip.antiAlias,
        child: ExtensionPopupSheet(
          extensionRecord: extensionRecord,
          profileId: profileId,
          webViewFactory: webViewFactory,
          extensionService: extensionService,
          maxWidth: maxWidth,
          maxHeight: maxHeight,
          onClose: () => Navigator.of(dialogContext).pop(),
        ),
      );
    },
  );
}

/// Responsive toolbar popup sheet rendering an extension's `default_popup`
/// page at `chrome-extension://<id>/<popup>` via [WebViewFactory].
class ExtensionPopupSheet extends StatefulWidget {
  const ExtensionPopupSheet({
    super.key,
    required this.extensionRecord,
    required this.profileId,
    required this.webViewFactory,
    required this.extensionService,
    this.onClose,
    this.maxWidth = 380,
    this.maxHeight = 480,
  });

  final ExtensionRecord extensionRecord;
  final String profileId;
  final WebViewFactory webViewFactory;
  final ExtensionServicePort extensionService;
  final VoidCallback? onClose;
  final double maxWidth;
  final double maxHeight;

  @override
  State<ExtensionPopupSheet> createState() => _ExtensionPopupSheetState();
}

class _ExtensionPopupSheetState extends State<ExtensionPopupSheet> {
  WebViewControllerPort? _controller;
  StreamSubscription<WebViewEvent>? _eventSub;
  bool _isLoading = true;
  String? _popupUrl;

  /// The size the popup page's content wants (CSS px = logical px), once it
  /// has said; Chrome sizes a popup to it, within these bounds.
  Size? _contentSize;

  /// Which load of the popup this is. Android WebView treats a resize of a
  /// loaded page like a rotation and zooms to keep the same content in view,
  /// so the first load (out of sight) only measures the page; the second, in
  /// a new WebView, is laid out at that size from the start. After that only
  /// the height follows the page: a height change doesn't zoom.
  int _generation = 0;

  /// Whether the popup is shown: after it is sized, or if its page doesn't
  /// say a size in time.
  bool _revealed = false;
  Timer? _revealTimer;
  static const Duration revealWithoutSize = Duration(seconds: 2);

  /// The last size the page reported while being measured, and how long it
  /// must stay that size before the popup is loaded at it.
  Size? _measured;
  Timer? _settleTimer;
  static const Duration settleTime = Duration(milliseconds: 300);

  /// Loads at most this many times (a page whose width keeps changing).
  static const int maxGenerations = 3;

  static const double minPopupSize = 25;
  static const double maxPopupWidth = 800;
  static const double maxPopupHeight = 600;

  @override
  void initState() {
    super.initState();
    _resolvePopupUrl();
    _revealTimer = Timer(revealWithoutSize, () {
      if (!mounted || _revealed) return;
      if (_measured != null) {
        _settleTimer?.cancel();
        _loadAtMeasuredSize();
      } else {
        setState(() => _revealed = true);
      }
    });
  }

  @override
  void didUpdateWidget(covariant ExtensionPopupSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.extensionRecord.id != widget.extensionRecord.id ||
        oldWidget.extensionRecord.popupPath != widget.extensionRecord.popupPath) {
      _resolvePopupUrl();
    }
  }

  void _resolvePopupUrl() {
    final path = widget.extensionRecord.popupPath;
    if (path == null || path.trim().isEmpty) {
      _popupUrl = null;
      _isLoading = false;
      return;
    }
    _popupUrl = widget.extensionService.resolveExtensionAssetUrl(
      widget.extensionRecord.id,
      path,
    );
    _isLoading = _popupUrl != null;
  }

  void _onControllerCreated(WebViewControllerPort controller) {
    _eventSub?.cancel();
    final previous = _controller;
    if (previous != null && !identical(previous, controller)) {
      unawaited(previous.dispose());
    }
    _controller = controller;
    _eventSub = controller.events.listen((event) {
      if (!mounted) return;
      switch (event) {
        case PageStartedEvent():
          setState(() => _isLoading = true);
          break;
        case PageFinishedEvent():
          setState(() => _isLoading = false);
          break;
        case ExtensionApiCallEvent():
          unawaited(_handleExtensionApiCall(controller, event));
          break;
        case ExtensionPageSizeEvent(:final width, :final height):
          _onPageSize(Size(width, height));
          break;
        default:
          break;
      }
    });
  }

  void _onPageSize(Size size) {
    if (_generation == 0) {
      // A page reports as it renders: take the size once it has settled.
      _measured = size;
      _settleTimer?.cancel();
      _settleTimer = Timer(settleTime, _loadAtMeasuredSize);
      return;
    }
    final current = _contentSize;
    if (current != null &&
        size.width != current.width &&
        _generation < maxGenerations) {
      // Its width changed after all: load it again at the new width.
      _measured = size;
      _loadAtMeasuredSize();
      return;
    }
    final next = Size(current?.width ?? size.width, size.height);
    if (next != current) setState(() => _contentSize = next);
  }

  /// Loads the popup in a new view at the size its page settled on, and
  /// shows it.
  void _loadAtMeasuredSize() {
    final size = _measured;
    if (!mounted || size == null) return;
    setState(() {
      _contentSize = size;
      _generation += 1;
      _revealed = true;
      _isLoading = true;
    });
  }

  Future<void> _handleExtensionApiCall(
    WebViewControllerPort controller,
    ExtensionApiCallEvent event,
  ) async {
    try {
      final result = await widget.extensionService.handleJsApiCall(
        extensionId: event.extensionId.isEmpty
            ? widget.extensionRecord.id
            : event.extensionId,
        profileId: widget.profileId,
        namespace: event.namespace,
        method: event.method,
        args: event.args,
        // The popup page belongs to this extension, so it may only act as it.
        callerUrl: event.pageUrl ??
            'chrome-extension://${widget.extensionRecord.id}/',
      );
      await controller.respondExtensionMessage(
        event.requestId,
        result: result,
      );
    } catch (e) {
      await controller.respondExtensionMessage(
        event.requestId,
        error: e.toString(),
      );
    }
  }

  void _reload() {
    _controller?.reload();
  }

  void _close() {
    if (widget.onClose != null) {
      widget.onClose!();
    } else if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
  }

  @override
  void dispose() {
    _revealTimer?.cancel();
    _settleTimer?.cancel();
    _eventSub?.cancel();
    _controller?.dispose();
    super.dispose();
  }

  /// The title row and divider above the page, roughly; the page gets the
  /// rest of the screen's height.
  static const double _headerHeight = 49;

  /// The title, reload and close buttons fit from here.
  static const double _minSheetWidth = 160;

  @override
  Widget build(BuildContext context) {
    final screenSize = MediaQuery.sizeOf(context);
    final availableWidth = math.max(0.0, screenSize.width - 24);
    final availableHeight = math.max(0.0, screenSize.height - 48);
    // The page's size once it has reported one (as Chrome: 25 to 800 by
    // 25 to 600), else the default box.
    final content = _contentSize;
    final effectiveWidth = math.min(
      content == null
          ? widget.maxWidth
          // Wide enough for the title row, which Chrome's popups don't have.
          : math.max(
              _minSheetWidth,
              content.width.clamp(minPopupSize, maxPopupWidth),
            ),
      availableWidth,
    );
    // Shrunk below the header if the screen is shorter (Flexible below).
    final contentHeight = content == null
        ? math.max(0.0, widget.maxHeight - _headerHeight)
        : content.height.clamp(minPopupSize, maxPopupHeight);

    final theme = Theme.of(context);
    final popupUrl = _popupUrl;
    final isCompactWidth = availableWidth < 160;
    final isCompactHeight = availableHeight < 80;
    final isCompact = isCompactWidth || isCompactHeight;
    final isVeryNarrow = availableWidth < 90;
    final headerHorizontalPadding =
        isVeryNarrow ? 4.0 : (isCompactWidth ? 6.0 : 10.0);
    final headerVerticalPadding = isCompactHeight ? 2.0 : 6.0;
    final compactButtonSize =
        (availableWidth < 120 || isCompactHeight) ? 24.0 : 28.0;
    final compactIconSize = isVeryNarrow ? 14.0 : 16.0;
    final compactButtonStyle = isCompact
        ? IconButton.styleFrom(
            minimumSize: Size(compactButtonSize, compactButtonSize),
            fixedSize: Size(compactButtonSize, compactButtonSize),
            padding: EdgeInsets.zero,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          )
        : null;
    final compactConstraints = isCompact
        ? BoxConstraints.tightFor(
            width: compactButtonSize,
            height: compactButtonSize,
          )
        : null;

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: effectiveWidth,
        maxHeight: availableHeight,
      ),
      child: SizedBox(
        width: effectiveWidth,
        child: Card(
          margin: EdgeInsets.zero,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: headerHorizontalPadding,
                  vertical: headerVerticalPadding,
                ),
                child: Row(
                  children: [
                    if (!isVeryNarrow) ...[
                      Icon(
                        Icons.extension,
                        size: isCompactWidth ? 16 : 18,
                      ),
                      SizedBox(width: isCompactWidth ? 4 : 8),
                    ],
                    Expanded(
                      child: Text(
                        widget.extensionRecord.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: isCompact
                            ? theme.textTheme.labelMedium
                            : theme.textTheme.titleSmall,
                      ),
                    ),
                    if (popupUrl != null)
                      IconButton(
                        tooltip: 'Reload extension popup',
                        icon: Icon(
                          Icons.refresh,
                          size: isCompact ? compactIconSize : 18,
                        ),
                        visualDensity: VisualDensity.compact,
                        padding: isCompact ? EdgeInsets.zero : null,
                        constraints: compactConstraints,
                        style: compactButtonStyle,
                        onPressed: _reload,
                      ),
                    IconButton(
                      tooltip: 'Close popup',
                      icon: Icon(
                        Icons.close,
                        size: isCompact ? compactIconSize : 18,
                      ),
                      visualDensity: VisualDensity.compact,
                      padding: isCompact ? EdgeInsets.zero : null,
                      constraints: compactConstraints,
                      style: compactButtonStyle,
                      onPressed: _close,
                    ),
                  ],
                ),
              ),
              if (_isLoading)
                const LinearProgressIndicator(minHeight: 2)
              else
                const Divider(height: 1),
              Flexible(
                child: SizedBox(
                  height: contentHeight,
                  child: popupUrl == null
                      ? Center(
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.error_outline,
                                  size: 28,
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  'This extension does not define a popup page.',
                                  textAlign: TextAlign.center,
                                  style: theme.textTheme.bodySmall,
                                ),
                              ],
                            ),
                          ),
                        )
                      : Opacity(
                          opacity: _revealed ? 1 : 0,
                          child: widget.webViewFactory.buildView(
                            key: ValueKey<String>(
                              'ext_popup_${widget.extensionRecord.id}_${popupUrl}_$_generation',
                            ),
                            params: WebViewCreationParams(
                              tabId: 'ext_popup_${widget.extensionRecord.id}',
                              profileId: widget.profileId,
                              initialUrl: popupUrl,
                              isExtensionPopup: true,
                            ),
                            onControllerCreated: _onControllerCreated,
                          ),
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
