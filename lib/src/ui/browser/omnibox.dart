import 'package:material_ui/material_ui.dart';

import '../../contracts/app_keys.dart';
import '../../contracts/models.dart';

class Omnibox extends StatefulWidget {
  const Omnibox({
    super.key,
    required this.tab,
    required this.siteInfo,
    required this.searchEngineName,
    required this.isBookmarked,
    required this.focusNode,
    required this.onSubmitted,
    required this.onToggleBookmark,
    this.onManageExtensions,
    this.compact = false,
  });

  final BrowserTab tab;
  final SiteInfo siteInfo;
  final String searchEngineName;
  final bool isBookmarked;
  final FocusNode focusNode;
  final ValueChanged<String> onSubmitted;
  final VoidCallback onToggleBookmark;
  final VoidCallback? onManageExtensions;
  final bool compact;

  @override
  State<Omnibox> createState() => _OmniboxState();
}

class _OmniboxState extends State<Omnibox> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: _displayUrl(widget.tab.url));
    widget.focusNode.addListener(_onFocusChanged);
  }

  @override
  void didUpdateWidget(covariant Omnibox oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusNode != widget.focusNode) {
      oldWidget.focusNode.removeListener(_onFocusChanged);
      widget.focusNode.addListener(_onFocusChanged);
    }
    final nextText = _displayUrl(widget.tab.url);
    final tabSwitched = oldWidget.tab.id != widget.tab.id;
    final urlChanged = oldWidget.tab.url != widget.tab.url;
    if (tabSwitched || (!widget.focusNode.hasFocus && urlChanged)) {
      _controller.value = TextEditingValue(
        text: nextText,
        selection: TextSelection.collapsed(offset: nextText.length),
      );
    }
  }

  @override
  void dispose() {
    widget.focusNode.removeListener(_onFocusChanged);
    _controller.dispose();
    super.dispose();
  }

  void _onFocusChanged() {
    if (widget.focusNode.hasFocus) {
      final text = _controller.text;
      _controller.selection = TextSelection(
        baseOffset: 0,
        extentOffset: text.length,
      );
    }
  }

  static String _displayUrl(String url) {
    return url == RbRoutes.newTab ? '' : url;
  }

  void _handleSubmit(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return;
    }
    widget.focusNode.unfocus();
    widget.onSubmitted(trimmed);
  }

  Future<void> _showSiteInfoDialog() {
    final info = widget.siteInfo;
    return showDialog<void>(
      context: context,
      builder: (dialogContext) {
        final theme = Theme.of(dialogContext);
        return Dialog(
          key: AppKeys.siteInfoPopover,
          insetPadding: const EdgeInsets.all(16),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Icon(
                        _siteIconData(info),
                        color: info.isFile
                            ? theme.colorScheme.onSurfaceVariant
                            : info.isSecure
                            ? theme.colorScheme.primary
                            : theme.colorScheme.error,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          info.securityLabel,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium,
                        ),
                      ),
                      IconButton(
                        tooltip: 'Close',
                        icon: const Icon(Icons.close, size: 18),
                        onPressed: () => Navigator.of(dialogContext).pop(),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    info.host.isEmpty ? info.url : info.host,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    info.url,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  if (info.certificateSummary != null &&
                      info.certificateSummary!.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 8),
                    Text(
                      info.certificateSummary!,
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                  const Divider(height: 20),
                  Text(
                    'Active extensions (${info.activeExtensionIds.length})',
                    style: theme.textTheme.labelLarge,
                  ),
                  const SizedBox(height: 4),
                  if (info.activeExtensionIds.isEmpty)
                    Text(
                      'No extensions running on this site.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    )
                  else
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: <Widget>[
                        for (final extId in info.activeExtensionIds)
                          Chip(
                            label: Text(
                              extId,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            visualDensity: VisualDensity.compact,
                          ),
                      ],
                    ),
                  if (widget.onManageExtensions != null) ...<Widget>[
                    const SizedBox(height: 12),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(
                        onPressed: () {
                          Navigator.of(dialogContext).pop();
                          widget.onManageExtensions!();
                        },
                        child: const Text('Manage extensions'),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  /// Chrome's "ⓘ File" chip, shown for a local or shared file in place of
  /// the padlock; it opens the site information as the padlock does.
  Widget _fileChip(ThemeData theme, double iconSize) {
    final color = theme.colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.only(left: 3, right: 2),
      child: Tooltip(
        message: 'View site information',
        child: Material(
          color: theme.colorScheme.surfaceContainerLow,
          shape: const StadiumBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: AppKeys.siteInfoButton,
            onTap: _showSiteInfoDialog,
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: 8,
                vertical: widget.compact ? 3 : 4,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(Icons.info_outline, size: iconSize, color: color),
                  const SizedBox(width: 5),
                  Text(
                    'File',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontSize: 13.5,
                      color: color,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  static IconData _siteIconData(SiteInfo info) {
    if (info.isInternal || info.isFile) return Icons.info_outline;
    if (info.isSecure) return Icons.lock;
    return Icons.lock_open;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final info = widget.siteInfo;
    final buttonSize = widget.compact ? 26.0 : 30.0;
    final iconSize = widget.compact ? 16.0 : 18.0;
    final buttonStyle = IconButton.styleFrom(
      minimumSize: Size(buttonSize, buttonSize),
      fixedSize: Size(buttonSize, buttonSize),
      padding: EdgeInsets.zero,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
    final canBookmark =
        widget.tab.url != RbRoutes.newTab && widget.tab.url.trim().isNotEmpty;

    return Container(
      height: widget.compact ? 34 : 36,
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: widget.focusNode.hasFocus
              ? theme.colorScheme.primary
              : theme.colorScheme.outlineVariant,
        ),
      ),
      child: Row(
        children: <Widget>[
          if (info.isFile)
            _fileChip(theme, iconSize)
          else
            IconButton(
              key: AppKeys.siteInfoButton,
              tooltip: 'View site information',
              icon: Icon(
                _siteIconData(info),
                size: iconSize,
                color: info.isInternal || info.isSecure
                    ? theme.colorScheme.onSurfaceVariant
                    : theme.colorScheme.error,
              ),
              style: buttonStyle,
              constraints: BoxConstraints.tightFor(
                width: buttonSize,
                height: buttonSize,
              ),
              onPressed: _showSiteInfoDialog,
            ),
          Expanded(
            child: TextField(
              key: AppKeys.omniboxField,
              controller: _controller,
              focusNode: widget.focusNode,
              maxLines: 1,
              textInputAction: TextInputAction.go,
              keyboardType: TextInputType.url,
              onSubmitted: _handleSubmit,
              style: theme.textTheme.bodyMedium?.copyWith(fontSize: 13.5),
              decoration: InputDecoration(
                isDense: true,
                border: InputBorder.none,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 4,
                  vertical: 8,
                ),
                hintText: 'Search ${widget.searchEngineName} or type URL',
                hintStyle: theme.textTheme.bodyMedium?.copyWith(
                  fontSize: 13,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
          IconButton(
            key: AppKeys.bookmarkStarButton,
            tooltip: widget.isBookmarked
                ? 'Remove bookmark'
                : 'Bookmark this tab',
            icon: Icon(
              widget.isBookmarked ? Icons.star : Icons.star_border,
              size: iconSize,
              color: widget.isBookmarked
                  ? theme.colorScheme.primary
                  : theme.colorScheme.onSurfaceVariant,
            ),
            style: buttonStyle,
            constraints: BoxConstraints.tightFor(
              width: buttonSize,
              height: buttonSize,
            ),
            onPressed: canBookmark ? widget.onToggleBookmark : null,
          ),
        ],
      ),
    );
  }
}
