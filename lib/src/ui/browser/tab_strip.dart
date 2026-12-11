import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../contracts/app_keys.dart';
import '../../contracts/models.dart';
import '../../state/tab_manager.dart';
import 'split_view.dart';

/// What a tab's right-click menu asks for (Chrome's tab context menu).
enum TabMenuAction {
  newTabToRight,
  addToNewSplit,
  reload,
  duplicate,
  togglePin,
  toggleMuteSite,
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
/// tab button right after the last tab. The active tab (or split) has the
/// toolbar's colour and joins it; thin lines divide the others. A split's
/// two tabs sit together in one shape.
class TabStrip extends StatefulWidget {
  const TabStrip({
    super.key,
    required this.tabs,
    required this.activeTabId,
    required this.onSelectTab,
    required this.onCloseTab,
    this.onMenuOpened,
    this.onMenuClosed,
    required this.onReorderTab,
    required this.onNewTab,
    required this.onTabMenuAction,
    this.splitFor,
    this.siteMuted,
    this.onSplitMenuAction,
    this.onSwapIntoSplit,
  });

  final List<BrowserTab> tabs;
  final String? activeTabId;
  final ValueChanged<String> onSelectTab;
  final ValueChanged<String> onCloseTab;

  /// Called as the tab menu opens and closes: the page loses the keyboard
  /// to the menu, and gets it back.
  final VoidCallback? onMenuOpened;
  final VoidCallback? onMenuClosed;
  final void Function(int oldIndex, int newIndex) onReorderTab;
  final VoidCallback onNewTab;
  final void Function(String tabId, TabMenuAction action) onTabMenuAction;

  /// The split a tab is in, if any.
  final TabSplit? Function(String tabId)? splitFor;

  /// Whether a tab's site is muted, or null when it can't be (an internal
  /// page).
  final bool? Function(BrowserTab tab)? siteMuted;

  /// A split view menu item chosen from the "Arrange split view" submenu.
  final void Function(String tabId, SplitMenuAction action)? onSplitMenuAction;

  /// "Move tab into split view": [tabId] takes [viewId]'s place.
  final void Function(String tabId, String viewId)? onSwapIntoSplit;

  /// The strip's colour, behind the inactive tabs.
  static Color frameColor(ThemeData theme) => TabStripColors.frame(theme);

  @override
  State<TabStrip> createState() => _TabStripState();
}

class _TabStripState extends State<TabStrip> {
  final MenuController _menu = MenuController();

  /// The open menu's hold on the keyboard, so Esc reaches it, and what had
  /// the keyboard before, which gets it back when the menu closes.
  final FocusNode _menuFocus = FocusNode(debugLabel: 'Tab menu');
  FocusNode? _focusBeforeMenu;

  @override
  void dispose() {
    _menuFocus.dispose();
    super.dispose();
  }

  final GlobalKey _anchorKey = GlobalKey();
  String? _menuTabId;

  TabSplit? _splitOf(String tabId) => widget.splitFor?.call(tabId);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tabs = widget.tabs;
    final activeIndex = tabs.indexWhere((t) => t.id == widget.activeTabId);
    final activeSplit = widget.activeTabId == null
        ? null
        : _splitOf(widget.activeTabId!);
    // Tabs drawn in the toolbar's colour: the active one and its split.
    bool lit(int i) =>
        i == activeIndex || (activeSplit?.contains(tabs[i].id) ?? false);

    // The menu hangs from a point at the strip's corner rather than
    // wrapping it, so a click on the strip is outside the menu and closes
    // it. As in Chrome on Linux and ChromeOS, that click does nothing else.
    final menuAnchor = Positioned(
      left: 0,
      top: 0,
      child: MenuAnchor(
        controller: _menu,
        useRootOverlay: true,
        consumeOutsideTap: true,
        onClose: _onMenuClosed,
        menuChildren: _menuChildren(),
        child: const SizedBox.shrink(),
      ),
    );
    return Material(
      key: AppKeys.tabStrip,
      color: TabStripColors.frame(theme),
      child: Stack(
        children: <Widget>[
          SizedBox(
            key: _anchorKey,
            height: kTabStripHeight,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: <Widget>[
                const SizedBox(width: 8),
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: _TabSearchButton(
                    tabs: tabs,
                    onSelectTab: widget.onSelectTab,
                  ),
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
                                widget.onReorderTab(oldIndex, rawNewIndex);
                              },
                              itemCount: tabs.length,
                              itemBuilder: (context, index) {
                                final tab = tabs[index];
                                final split = _splitOf(tab.id);
                                final part = split == null
                                    ? _SplitPart.none
                                    : (split.startId == tab.id
                                          ? _SplitPart.start
                                          : _SplitPart.end);
                                return ReorderableDragStartListener(
                                  key: AppKeys.tabItem(tab.id),
                                  index: index,
                                  child: _Tab(
                                    tab: tab,
                                    width: widths[index],
                                    isActive: index == activeIndex,
                                    isLit: lit(index),
                                    splitPart: part,
                                    // No line beside a lit tab, between a
                                    // split's tabs, or after the last tab
                                    // (the new tab button's line is there).
                                    showSeparator:
                                        index + 1 < tabs.length &&
                                        !lit(index) &&
                                        !lit(index + 1) &&
                                        part != _SplitPart.start,
                                    onTap: () => widget.onSelectTab(tab.id),
                                    onClose: () => widget.onCloseTab(tab.id),
                                    onMenu: (position) =>
                                        _openMenu(tab.id, position),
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
          menuAnchor,
        ],
      ),
    );
  }

  void _openMenu(String tabId, Offset globalPosition) {
    final box = _anchorKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return;
    setState(() => _menuTabId = tabId);
    _focusBeforeMenu = FocusManager.instance.primaryFocus;
    widget.onMenuOpened?.call();
    _menu.open(position: box.globalToLocal(globalPosition));
    // The menu hangs from an empty point that never has the keyboard, so it
    // takes the keyboard itself, for Esc to close it.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _menu.isOpen) _menuFocus.requestFocus();
    });
  }

  void _onMenuClosed() {
    widget.onMenuClosed?.call();
    final before = _focusBeforeMenu;
    _focusBeforeMenu = null;
    if (!_menuFocus.hasFocus) return;
    if (before != null && before.context?.mounted == true) {
      before.requestFocus();
    } else {
      _menuFocus.unfocus();
    }
  }

  void _run(VoidCallback action) {
    _menu.close();
    action();
  }

  /// Chrome's tab context menu (TabMenuModel) for the tab right-clicked.
  List<Widget> _menuChildren() {
    final tabs = widget.tabs;
    final index = tabs.indexWhere((t) => t.id == _menuTabId);
    if (index < 0) return const <Widget>[];
    final tab = tabs[index];
    final isActive = tab.id == widget.activeTabId;
    final split = _splitOf(tab.id);
    final activeSplit = widget.activeTabId == null
        ? null
        : _splitOf(widget.activeTabId!);
    final muted = widget.siteMuted?.call(tab);
    const indent = SizedBox(width: 18);

    MenuItemButton item(
      TabMenuAction action,
      String label, {
      Key? key,
      Widget leading = indent,
      MenuSerializableShortcut? shortcut,
      bool enabled = true,
    }) {
      return MenuItemButton(
        key: key,
        leadingIcon: leading,
        shortcut: shortcut,
        onPressed: enabled
            ? () => _run(() => widget.onTabMenuAction(tab.id, action))
            : null,
        child: Text(label),
      );
    }

    final Widget splitItem;
    if (split != null) {
      splitItem = SubmenuButton(
        key: AppKeys.tabMenuSplit,
        leadingIcon: SplitViewIcon(stacked: split.stacked),
        menuChildren: splitMenuItems(
          split: split,
          onAction: (action) =>
              _run(() => widget.onSplitMenuAction?.call(tab.id, action)),
        ),
        child: const Text('Arrange split view'),
      );
    } else if (activeSplit != null) {
      final startSide = activeSplit.stacked ? 'top' : 'left';
      final endSide = activeSplit.stacked ? 'bottom' : 'right';
      splitItem = SubmenuButton(
        key: AppKeys.tabMenuSplit,
        leadingIcon: SplitViewIcon(stacked: activeSplit.stacked),
        menuChildren: <Widget>[
          MenuItemButton(
            onPressed: () => _run(
              () => widget.onSwapIntoSplit?.call(tab.id, activeSplit.startId),
            ),
            child: Text('Swap with $startSide view'),
          ),
          MenuItemButton(
            onPressed: () => _run(
              () => widget.onSwapIntoSplit?.call(tab.id, activeSplit.endId),
            ),
            child: Text('Swap with $endSide view'),
          ),
        ],
        child: const Text('Move tab into split view'),
      );
    } else {
      splitItem = item(
        TabMenuAction.addToNewSplit,
        isActive
            ? 'Add tab to new split view'
            : 'New split view with current tab',
        key: AppKeys.tabMenuSplit,
        leading: const SplitViewIcon(),
      );
    }

    return <Widget>[
      Focus(
        focusNode: _menuFocus,
        child: ConstrainedBox(
          key: AppKeys.tabContextMenu,
          constraints: const BoxConstraints(minWidth: 280),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              item(TabMenuAction.newTabToRight, 'New tab to the right'),
              splitItem,
              const Divider(height: 9),
              item(
                TabMenuAction.reload,
                'Reload',
                shortcut: const SingleActivator(
                  LogicalKeyboardKey.keyR,
                  control: true,
                ),
              ),
              item(TabMenuAction.duplicate, 'Duplicate'),
              item(TabMenuAction.togglePin, tab.isPinned ? 'Unpin' : 'Pin'),
              item(
                TabMenuAction.toggleMuteSite,
                muted == true ? 'Unmute site' : 'Mute site',
                key: AppKeys.tabMenuMute,
                enabled: muted != null,
              ),
              const Divider(height: 9),
              item(
                TabMenuAction.close,
                'Close',
                shortcut: const SingleActivator(
                  LogicalKeyboardKey.keyW,
                  control: true,
                ),
              ),
              item(
                TabMenuAction.closeOthers,
                'Close other tabs',
                // As in Chrome, pinned tabs and the tab's split stay open.
                enabled: closesOthers(
                  tabs,
                  tab.id,
                  keep: split?.partnerOf(tab.id),
                ).isNotEmpty,
              ),
              item(
                TabMenuAction.closeToRight,
                'Close tabs to the right',
                enabled: closesToRight(
                  tabs,
                  tab.id,
                  keep: split?.partnerOf(tab.id),
                ).isNotEmpty,
              ),
            ],
          ),
        ),
      ),
    ];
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
            onPressed: widget.onNewTab,
          ),
        ],
      ),
    );
  }

  /// Each tab's width: pinned tabs show only their icon; the others share
  /// what is left, as wide as Chrome's tabs at most and narrowing as tabs
  /// are added, until they scroll.
  List<double> _tabWidths(double available) {
    final tabs = widget.tabs;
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
}

/// The tabs "Close other tabs" closes: all but [tabId] and [keep] (its
/// split), pinned tabs aside (TabStripModel::GetTabsClosedByCommand).
List<String> closesOthers(
  List<BrowserTab> tabs,
  String tabId, {
  String? keep,
}) => <String>[
  for (final t in tabs)
    if (t.id != tabId && t.id != keep && !t.isPinned) t.id,
];

/// The tabs "Close tabs to the right" closes: those after [tabId], but for
/// [keep] (its split) and pinned tabs.
List<String> closesToRight(
  List<BrowserTab> tabs,
  String tabId, {
  String? keep,
}) {
  final index = tabs.indexWhere((t) => t.id == tabId);
  return <String>[
    for (final t in tabs.skip(index + 1))
      if (t.id != keep && !t.isPinned) t.id,
  ];
}

/// Where a tab sits in a split: not in one, its start view or its end view.
enum _SplitPart { none, start, end }

class _Tab extends StatefulWidget {
  const _Tab({
    required this.tab,
    required this.width,
    required this.isActive,
    required this.isLit,
    required this.splitPart,
    required this.showSeparator,
    required this.onTap,
    required this.onClose,
    required this.onMenu,
  });

  final BrowserTab tab;
  final double width;
  final bool isActive;

  /// Drawn in the toolbar's colour: the active tab, or a tab of its split.
  final bool isLit;
  final _SplitPart splitPart;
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
                lit: widget.isLit,
                splitPart: widget.splitPart,
                hovered: _hovered && !widget.isLit,
                activeColor: theme.colorScheme.surface,
                hoverColor: theme.colorScheme.onSurface.withValues(alpha: 0.06),
                splitColor: theme.colorScheme.onSurface.withValues(alpha: 0.1),
                separatorColor: theme.colorScheme.outlineVariant,
                showSeparator: widget.showSeparator && !_hovered,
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
                      TabFavicon(tab: tab, color: foreground),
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

/// Paints a tab as Chrome draws it: a lit one (the active tab, or a tab of
/// its split) in the toolbar's colour with rounded top corners and curves
/// that flow into the toolbar, a split's two tabs joined in one shape; an
/// unlit split as a rounded highlight round both tabs; a hovered tab as a
/// rounded highlight; and the line dividing a tab from the next.
class _TabPainter extends CustomPainter {
  const _TabPainter({
    required this.lit,
    required this.splitPart,
    required this.hovered,
    required this.activeColor,
    required this.hoverColor,
    required this.splitColor,
    required this.separatorColor,
    required this.showSeparator,
  });

  final bool lit;
  final _SplitPart splitPart;
  final bool hovered;
  final Color activeColor;
  final Color hoverColor;
  final Color splitColor;
  final Color separatorColor;
  final bool showSeparator;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    const r = _corner;
    const radius = Radius.circular(r);
    // The shape's ends: rounded where the tab (or split) ends, flat where a
    // split's two tabs meet.
    final roundStart = splitPart != _SplitPart.end;
    final roundEnd = splitPart != _SplitPart.start;
    if (lit) {
      final path = Path();
      if (roundStart) {
        path
          ..moveTo(-r, h)
          ..arcToPoint(Offset(0, h - r), radius: radius, clockwise: false)
          ..lineTo(0, r)
          ..arcToPoint(const Offset(r, 0), radius: radius);
      } else {
        path
          ..moveTo(0, h)
          ..lineTo(0, 0);
      }
      if (roundEnd) {
        path
          ..lineTo(w - r, 0)
          ..arcToPoint(Offset(w, r), radius: radius)
          ..lineTo(w, h - r)
          ..arcToPoint(Offset(w + r, h), radius: radius, clockwise: false);
      } else {
        path
          ..lineTo(w, 0)
          ..lineTo(w, h);
      }
      path.close();
      canvas.drawPath(path, Paint()..color = activeColor);
      if (splitPart == _SplitPart.start) {
        _drawSeparator(canvas, size);
      }
      return;
    }
    if (splitPart != _SplitPart.none || hovered) {
      final rect = Rect.fromLTRB(
        roundStart ? 2 : 0,
        2,
        roundEnd ? w - 2 : w,
        h - 4,
      );
      canvas.drawRRect(
        RRect.fromRectAndCorners(
          rect,
          topLeft: roundStart ? radius : Radius.zero,
          bottomLeft: roundStart ? radius : Radius.zero,
          topRight: roundEnd ? radius : Radius.zero,
          bottomRight: roundEnd ? radius : Radius.zero,
        ),
        Paint()..color = splitPart != _SplitPart.none ? splitColor : hoverColor,
      );
    }
    if (showSeparator) _drawSeparator(canvas, size);
  }

  void _drawSeparator(Canvas canvas, Size size) {
    final top = (size.height - 16) / 2 - 1;
    canvas.drawRect(
      Rect.fromLTWH(size.width - 0.5, top, 1, 16),
      Paint()..color = separatorColor,
    );
  }

  @override
  bool shouldRepaint(_TabPainter old) =>
      old.lit != lit ||
      old.splitPart != splitPart ||
      old.hovered != hovered ||
      old.activeColor != activeColor ||
      old.hoverColor != hoverColor ||
      old.splitColor != splitColor ||
      old.separatorColor != separatorColor ||
      old.showSeparator != showSeparator;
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
                      leading: TabFavicon(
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

ButtonStyle _compactIconStyle(double size) {
  return IconButton.styleFrom(
    minimumSize: Size(size, size),
    fixedSize: Size(size, size),
    padding: EdgeInsets.zero,
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
  );
}
