import 'package:material_ui/material_ui.dart';

import '../../contracts/app_keys.dart';
import '../../contracts/models.dart';
import 'page_info_bubble.dart';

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
    this.onOpenPageInfoLink,
    this.compact = false,
  });

  final BrowserTab tab;
  final SiteInfo siteInfo;
  final String searchEngineName;
  final bool isBookmarked;
  final FocusNode focusNode;
  final ValueChanged<String> onSubmitted;
  final VoidCallback onToggleBookmark;

  /// Opens a link from the page info bubble (Learn more, Site settings).
  final ValueChanged<String>? onOpenPageInfoLink;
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
    return url == RbRoutes.newTab || url == RbRoutes.splitViewNewTab ? '' : url;
  }

  void _handleSubmit(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return;
    }
    widget.focusNode.unfocus();
    widget.onSubmitted(trimmed);
  }

  /// The site information button (padlock or File chip), which the page
  /// info bubble opens under.
  final GlobalKey _siteInfoAnchorKey = GlobalKey();

  Future<void> _showSiteInfoDialog() {
    final box =
        _siteInfoAnchorKey.currentContext?.findRenderObject() as RenderBox?;
    final anchor = box != null && box.hasSize
        ? box.localToGlobal(Offset.zero) & box.size
        : Rect.zero;
    return showPageInfoBubble(
      context: context,
      anchor: anchor,
      info: widget.siteInfo,
      onOpenLink: widget.onOpenPageInfoLink ?? (_) {},
    );
  }

  /// A chip Chrome shows in place of the padlock: "ⓘ File" for a local or
  /// shared file, "Not secure" for a site on plain http. It opens the site
  /// information as the padlock does.
  Widget _chip(
    ThemeData theme,
    double iconSize, {
    required IconData icon,
    required String label,
  }) {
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
                  Icon(icon, size: iconSize, color: color),
                  const SizedBox(width: 5),
                  Text(
                    label,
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

  /// A site on plain http: Chrome's "Not secure" chip takes the padlock's
  /// place.
  static bool _isPlainHttp(SiteInfo info) =>
      !info.isSecure &&
      !info.isInternal &&
      info.url.trim().toLowerCase().startsWith('http:');

  static IconData _siteIconData(SiteInfo info) {
    if (info.isInternal || info.isFile) return Icons.info_outline;
    // Chrome's page info icon for a secure site (two sliders).
    if (info.isSecure) return Icons.tune;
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
        widget.tab.url != RbRoutes.newTab &&
        widget.tab.url != RbRoutes.splitViewNewTab &&
        widget.tab.url.trim().isNotEmpty;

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
          KeyedSubtree(
            key: _siteInfoAnchorKey,
            child: info.isFile
                ? _chip(
                    theme,
                    iconSize,
                    icon: Icons.info_outline,
                    label: 'File',
                  )
                : _isPlainHttp(info)
                ? _chip(
                    theme,
                    iconSize,
                    icon: Icons.warning_amber_rounded,
                    label: 'Not secure',
                  )
                : IconButton(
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
