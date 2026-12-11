import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../contracts/app_keys.dart';
import '../../contracts/models.dart';

/// What a tab's right-click menu asks for (Chrome's tab context menu).
enum TabMenuAction {
  newTabToRight,
  reload,
  duplicate,
  togglePin,
  close,
  closeOthers,
  closeToRight,
}

/// Chrome's tab strip metrics (TabStyle, desktop): a strip 40 high holds
/// tabs 34 high, at most 240 wide; a pinned tab shows only its icon.
const double kTabStripHeight = 40;
const double kTabHeight = 34;
const double kTabMaxWidth = 240;
const double kTabMinWidth = 72;
const double kPinnedTabWidth = 52;

/// The radius of a tab's top corners and of the curves that join the active
/// tab to the toolbar below it.
const double _corner = 8;

/// Chrome's tab strip: tab search on the left, then the tabs, then the new
/// tab button right after the last tab. The active tab has the toolbar's
/// colour and joins it; thin lines divide the others.
class TabStrip extends StatelessWidget {
  const TabStrip({
    super.key,
    required this.tabs,
    required this.activeTabId,
    required this.onSelectTab,
    required this.onCloseTab,
    required this.onReorderTab,
    required this.onNewTab,
    required this.onTabMenuAction,
  });

  final List<BrowserTab> tabs;
  final String? activeTabId;
  final ValueChanged<String> onSelectTab;
  final ValueChanged<String> onCloseTab;
  final void Function(int oldIndex, int newIndex) onReorderTab;
  final VoidCallback onNewTab;
  final void Function(String tabId, TabMenuAction action) onTabMenuAction;

  /// The strip's colour, behind the inactive tabs: a neutral grey that
  /// stands apart from the toolbar and the active tab, whatever the
  /// profile's theme colour.
  static Color frameColor(ThemeData theme) =>
      theme.brightness == Brightness.dark
      ? const Color(0xFF303030)
      : const Color(0xFFDEDEDE);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final activeIndex = tabs.indexWhere((t) => t.id == activeTabId);

    return Material(
      key: AppKeys.tabStrip,
      color: frameColor(theme),
      child: SizedBox(
        height: kTabStripHeight,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: <Widget>[
            const SizedBox(width: 8),
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: _TabSearchButton(tabs: tabs, onSelectTab: onSelectTab),
            ),
            Flexible(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final widths = _tabWidths(
                    constraints.maxWidth - _newTabButtonRoom,
                  );
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: <Widget>[
                      Flexible(
                        child: ReorderableListView.builder(
                          scrollDirection: Axis.horizontal,
                          shrinkWrap: true,
                          buildDefaultDragHandles: false,
                          // Room for the active tab's curves at either end.
                          padding: const EdgeInsets.symmetric(
                            horizontal: _corner,
                          ),
                          proxyDecorator: (child, _, _) => child,
                          onReorderItem: (oldIndex, newIndex) {
                            final rawNewIndex = newIndex > oldIndex
                                ? newIndex + 1
                                : newIndex;
                            onReorderTab(oldIndex, rawNewIndex);
                          },
                          itemCount: tabs.length,
                          itemBuilder: (context, index) {
                            final tab = tabs[index];
                            return ReorderableDragStartListener(
                              key: AppKeys.tabItem(tab.id),
                              index: index,
                              child: _Tab(
                                tab: tab,
                                width: widths[index],
                                isActive: index == activeIndex,
                                // No line beside the active tab, or after
                                // the last one (the new tab button's line
                                // is there).
                                showSeparator:
                                    index != activeIndex &&
                                    index + 1 != activeIndex &&
                                    index + 1 < tabs.length,
                                onTap: () => onSelectTab(tab.id),
                                onClose: () => onCloseTab(tab.id),
                                onMenu: (position) =>
                                    _showTabMenu(context, position, index),
                              ),
                            );
                          },
                        ),
                      ),
                      _newTabButton(theme),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// The divider and new tab button after the last tab.
  static const double _newTabButtonRoom = 1 + 6 + 28 + 8;

  Widget _newTabButton(ThemeData theme) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4, right: 8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Container(
            width: 1,
            height: 16,
            margin: const EdgeInsets.only(bottom: 6),
            color: theme.colorScheme.outlineVariant,
          ),
          const SizedBox(width: 6),
          IconButton(
            key: AppKeys.newTabButton,
            tooltip: 'New tab',
            icon: const Icon(Icons.add, size: 20),
            style: _compactIconStyle(28),
            constraints: const BoxConstraints.tightFor(width: 28, height: 28),
            onPressed: onNewTab,
          ),
        ],
      ),
    );
  }

  /// Each tab's width: pinned tabs show only their icon; the others share
  /// what is left, as wide as Chrome's tabs at most and narrowing as tabs
  /// are added, until they scroll.
  List<double> _tabWidths(double available) {
    final pinned = tabs.where((t) => t.isPinned).length;
    final normal = tabs.length - pinned;
    final room = available - 2 * _corner - pinned * kPinnedTabWidth;
    final width = normal == 0
        ? kTabMaxWidth
        : (room / normal).clamp(kTabMinWidth, kTabMaxWidth);
    return <double>[
      for (final tab in tabs) tab.isPinned ? kPinnedTabWidth : width,
    ];
  }

  Future<void> _showTabMenu(
    BuildContext context,
    Offset position,
    int index,
  ) async {
    final tab = tabs[index];
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    PopupMenuItem<TabMenuAction> item(TabMenuAction action, String label) =>
        PopupMenuItem<TabMenuAction>(
          value: action,
          height: 36,
          child: Text(label),
        );
    final action = await showMenu<TabMenuAction>(
      context: context,
      position: RelativeRect.fromRect(
        position & const Size(1, 1),
        Offset.zero & overlay.size,
      ),
      items: <PopupMenuEntry<TabMenuAction>>[
        item(TabMenuAction.newTabToRight, 'New tab to the right'),
        const PopupMenuDivider(),
        item(TabMenuAction.reload, 'Reload'),
        item(TabMenuAction.duplicate, 'Duplicate'),
        item(TabMenuAction.togglePin, tab.isPinned ? 'Unpin' : 'Pin'),
        const PopupMenuDivider(),
        item(TabMenuAction.close, 'Close'),
        PopupMenuItem<TabMenuAction>(
          value: TabMenuAction.closeOthers,
          height: 36,
          // As in Chrome, pinned tabs stay open.
          enabled: closesOthers(tabs, tab.id).isNotEmpty,
          child: const Text('Close other tabs'),
        ),
        PopupMenuItem<TabMenuAction>(
          value: TabMenuAction.closeToRight,
          height: 36,
          enabled: closesToRight(tabs, tab.id).isNotEmpty,
          child: const Text('Close tabs to the right'),
        ),
      ],
    );
    if (action != null) onTabMenuAction(tab.id, action);
  }
}

/// The tabs "Close other tabs" closes: all but [tabId], pinned tabs aside
/// (TabStripModel::GetTabsClosedByCommand).
List<String> closesOthers(List<BrowserTab> tabs, String tabId) => <String>[
  for (final t in tabs)
    if (t.id != tabId && !t.isPinned) t.id,
];

/// The tabs "Close tabs to the right" closes: those after [tabId], pinned
/// tabs aside.
List<String> closesToRight(List<BrowserTab> tabs, String tabId) {
  final index = tabs.indexWhere((t) => t.id == tabId);
  return <String>[
    for (final t in tabs.skip(index + 1))
      if (!t.isPinned) t.id,
  ];
}

class _Tab extends StatefulWidget {
  const _Tab({
    required this.tab,
    required this.width,
    required this.isActive,
    required this.showSeparator,
    required this.onTap,
    required this.onClose,
    required this.onMenu,
  });

  final BrowserTab tab;
  final double width;
  final bool isActive;
  final bool showSeparator;
  final VoidCallback onTap;
  final VoidCallback onClose;
  final ValueChanged<Offset> onMenu;

  @override
  State<_Tab> createState() => _TabState();
}

class _TabState extends State<_Tab> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tab = widget.tab;
    final foreground = widget.isActive
        ? theme.colorScheme.onSurface
        : theme.colorScheme.onSurfaceVariant;
    final rawTitle = tab.title.trim();
    final title = rawTitle.isEmpty
        ? (tab.url.trim().isEmpty ? 'New tab' : tab.url)
        : rawTitle;
    final pinnedOnly = tab.isPinned;
    // As in Chrome, a narrow inactive tab drops its close button first.
    final showClose =
        !pinnedOnly && (widget.isActive || widget.width >= kTabMinWidth + 24);

    return Tooltip(
      message: title,
      waitDuration: const Duration(milliseconds: 600),
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: Listener(
          // Middle-click closes a tab, as in Chrome.
          onPointerDown: (event) {
            if (event.buttons == kMiddleMouseButton) widget.onClose();
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            onSecondaryTapUp: (details) =>
                widget.onMenu(details.globalPosition),
            child: CustomPaint(
              painter: _TabPainter(
                active: widget.isActive,
                hovered: _hovered && !widget.isActive,
                activeColor: theme.colorScheme.surface,
                hoverColor: theme.colorScheme.onSurface.withValues(alpha: 0.06),
                separatorColor: widget.showSeparator && !_hovered
                    ? theme.colorScheme.outlineVariant
                    : null,
              ),
              child: SizedBox(
                width: widget.width,
                height: kTabHeight,
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: pinnedOnly ? 0 : 12,
                  ),
                  child: Row(
                    mainAxisAlignment: pinnedOnly
                        ? MainAxisAlignment.center
                        : MainAxisAlignment.start,
                    children: <Widget>[
                      _TabFavicon(tab: tab, color: foreground),
                      if (!pinnedOnly) ...<Widget>[
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            title,
                            maxLines: 1,
                            softWrap: false,
                            overflow: TextOverflow.fade,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: foreground,
                            ),
                          ),
                        ),
                      ],
                      if (showClose)
                        IconButton(
                          key: AppKeys.tabCloseButton(tab.id),
                          tooltip: 'Close tab',
                          icon: Icon(Icons.close, size: 16, color: foreground),
                          style: _compactIconStyle(20),
                          constraints: const BoxConstraints.tightFor(
                            width: 20,
                            height: 20,
                          ),
                          onPressed: widget.onClose,
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Paints a tab as Chrome draws it: the active one in the toolbar's colour
/// with rounded top corners and curves that flow into the toolbar; a hovered
/// one as a rounded highlight; and the line dividing it from the next tab.
class _TabPainter extends CustomPainter {
  const _TabPainter({
    required this.active,
    required this.hovered,
    required this.activeColor,
    required this.hoverColor,
    required this.separatorColor,
  });

  final bool active;
  final bool hovered;
  final Color activeColor;
  final Color hoverColor;
  final Color? separatorColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (active) {
      final w = size.width;
      final h = size.height;
      const r = _corner;
      final path = Path()
        ..moveTo(-r, h)
        ..arcToPoint(
          Offset(0, h - r),
          radius: const Radius.circular(r),
          clockwise: false,
        )
        ..lineTo(0, r)
        ..arcToPoint(const Offset(r, 0), radius: const Radius.circular(r))
        ..lineTo(w - r, 0)
        ..arcToPoint(Offset(w, r), radius: const Radius.circular(r))
        ..lineTo(w, h - r)
        ..arcToPoint(
          Offset(w + r, h),
          radius: const Radius.circular(r),
          clockwise: false,
        )
        ..close();
      canvas.drawPath(path, Paint()..color = activeColor);
      return;
    }
    if (hovered) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(2, 2, size.width - 2, size.height - 4),
          const Radius.circular(_corner),
        ),
        Paint()..color = hoverColor,
      );
    }
    final separator = separatorColor;
    if (separator != null) {
      final top = (size.height - 16) / 2 - 1;
      canvas.drawRect(
        Rect.fromLTWH(size.width - 0.5, top, 1, 16),
        Paint()..color = separator,
      );
    }
  }

  @override
  bool shouldRepaint(_TabPainter old) =>
      old.active != active ||
      old.hovered != hovered ||
      old.activeColor != activeColor ||
      old.hoverColor != hoverColor ||
      old.separatorColor != separatorColor;
}

/// Chrome's tab search button: a list of the open tabs to search and switch
/// to.
class _TabSearchButton extends StatelessWidget {
  const _TabSearchButton({required this.tabs, required this.onSelectTab});

  final List<BrowserTab> tabs;
  final ValueChanged<String> onSelectTab;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return IconButton(
      key: AppKeys.tabSearchButton,
      tooltip: 'Search tabs',
      icon: const Icon(Icons.keyboard_arrow_down, size: 20),
      style: IconButton.styleFrom(
        minimumSize: const Size(28, 28),
        fixedSize: const Size(28, 28),
        padding: EdgeInsets.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        backgroundColor: theme.colorScheme.onSurface.withValues(alpha: 0.1),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      constraints: const BoxConstraints.tightFor(width: 28, height: 28),
      onPressed: () => _open(context),
    );
  }

  void _open(BuildContext context) {
    final box = context.findRenderObject() as RenderBox?;
    final anchor = box == null
        ? Offset.zero
        : box.localToGlobal(Offset(0, box.size.height + 6));
    showDialog<void>(
      context: context,
      barrierColor: Colors.transparent,
      useSafeArea: false,
      builder: (dialogContext) => Stack(
        children: <Widget>[
          Positioned(
            left: anchor.dx,
            top: anchor.dy,
            width: 320,
            child: _TabSearchPopover(
              tabs: tabs,
              onSelectTab: (id) {
                Navigator.of(dialogContext).pop();
                onSelectTab(id);
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _TabSearchPopover extends StatefulWidget {
  const _TabSearchPopover({required this.tabs, required this.onSelectTab});

  final List<BrowserTab> tabs;
  final ValueChanged<String> onSelectTab;

  @override
  State<_TabSearchPopover> createState() => _TabSearchPopoverState();
}

class _TabSearchPopoverState extends State<_TabSearchPopover> {
  String _query = '';

  List<BrowserTab> get _matches {
    final query = _query.trim().toLowerCase();
    if (query.isEmpty) return widget.tabs;
    return widget.tabs
        .where(
          (t) =>
              t.title.toLowerCase().contains(query) ||
              t.url.toLowerCase().contains(query),
        )
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final matches = _matches;
    return Material(
      key: AppKeys.tabSearchPopover,
      color: theme.colorScheme.surfaceContainer,
      elevation: 6,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.all(12),
              child: TextField(
                autofocus: true,
                decoration: const InputDecoration(
                  hintText: 'Search tabs',
                  prefixIcon: Icon(Icons.search, size: 20),
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
                onChanged: (value) => setState(() => _query = value),
                onSubmitted: (_) {
                  if (matches.isNotEmpty) {
                    widget.onSelectTab(matches.first.id);
                  }
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
              child: Text(
                'Open tabs',
                style: theme.textTheme.labelLarge?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.only(bottom: 8),
                children: <Widget>[
                  for (final tab in matches)
                    ListTile(
                      dense: true,
                      leading: _TabFavicon(
                        tab: tab,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                      title: Text(
                        tab.title.trim().isEmpty ? tab.url : tab.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        Uri.tryParse(tab.url)?.host.isNotEmpty == true
                            ? Uri.parse(tab.url).host
                            : tab.url,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      onTap: () => widget.onSelectTab(tab.id),
                    ),
                  if (matches.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        'No tabs found',
                        style: theme.textTheme.bodyMedium,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TabFavicon extends StatelessWidget {
  const _TabFavicon({required this.tab, required this.color});

  final BrowserTab tab;
  final Color color;

  @override
  Widget build(BuildContext context) {
    if (tab.isLoading) {
      return SizedBox(
        width: 16,
        height: 16,
        child: CircularProgressIndicator(
          value: tab.progress > 0 && tab.progress < 1 ? tab.progress : 0.15,
          strokeWidth: 2,
        ),
      );
    }
    if (tab.isIncognito) {
      return Icon(Icons.shield, size: 16, color: color);
    }
    final bytes = _decodeBase64(tab.faviconBase64);
    if (bytes != null) {
      return Image.memory(
        bytes,
        width: 16,
        height: 16,
        fit: BoxFit.contain,
        errorBuilder: (_, _, _) => Icon(Icons.public, size: 16, color: color),
      );
    }
    return Icon(Icons.public, size: 16, color: color);
  }

  static Uint8List? _decodeBase64(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final cleaned = raw.contains(',') ? raw.split(',').last : raw;
      return base64Decode(cleaned.trim());
    } catch (_) {
      return null;
    }
  }
}

ButtonStyle _compactIconStyle(double size) {
  return IconButton.styleFrom(
    minimumSize: Size(size, size),
    fixedSize: Size(size, size),
    padding: EdgeInsets.zero,
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
  );
}
