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

  @override
  void initState() {
    super.initState();
    _resolvePopupUrl();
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
        default:
          break;
      }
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
    _eventSub?.cancel();
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final screenSize = MediaQuery.sizeOf(context);
    final availableWidth = math.max(0.0, screenSize.width - 24);
    final availableHeight = math.max(0.0, screenSize.height - 48);
    final effectiveWidth = math.min(widget.maxWidth, availableWidth);
    final effectiveHeight = math.min(widget.maxHeight, availableHeight);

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
        maxHeight: effectiveHeight,
      ),
      child: SizedBox(
        width: effectiveWidth,
        height: effectiveHeight,
        child: Card(
          margin: EdgeInsets.zero,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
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
              Expanded(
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
                    : widget.webViewFactory.buildView(
                        key: ValueKey<String>(
                          'ext_popup_${widget.extensionRecord.id}_$popupUrl',
                        ),
                        params: WebViewCreationParams(
                          tabId: 'ext_popup_${widget.extensionRecord.id}',
                          profileId: widget.profileId,
                          initialUrl: popupUrl,
                        ),
                        onControllerCreated: _onControllerCreated,
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
