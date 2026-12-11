import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../contracts/app_keys.dart';
import '../../contracts/models.dart';
import '../../state/tab_manager.dart';

/// What Chrome's split view menu (SplitTabMenuModel) asks for.
enum SplitMenuAction { separate, closeStart, closeEnd, toggleStacked, reverse }

/// Chrome's split view icon: a window in two, the [activeEnd] half (or the
/// start half) filled.
class SplitViewIcon extends StatelessWidget {
  const SplitViewIcon({
    super.key,
    this.size = 18,
    this.stacked = false,
    this.activeEnd,
    this.color,
  });

  final double size;
  final bool stacked;

  /// Which half is filled: the end one, the start one, or (null) neither.
  final bool? activeEnd;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final color = this.color ?? IconTheme.of(context).color!;
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(
        painter: _SplitIconPainter(
          color: color,
          fill: Theme.of(context).colorScheme.primary,
          stacked: stacked,
          activeEnd: activeEnd,
        ),
      ),
    );
  }
}

class _SplitIconPainter extends CustomPainter {
  const _SplitIconPainter({
    required this.color,
    required this.fill,
    required this.stacked,
    required this.activeEnd,
  });

  final Color color;
  final Color fill;
  final bool stacked;
  final bool? activeEnd;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width;
    final outer = Rect.fromLTWH(s * 0.12, s * 0.2, s * 0.76, s * 0.6);
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = s / 12;
    final halves = stacked
        ? <Rect>[
            Rect.fromLTRB(outer.left, outer.top, outer.right, outer.center.dy),
            Rect.fromLTRB(
              outer.left,
              outer.center.dy,
              outer.right,
              outer.bottom,
            ),
          ]
        : <Rect>[
            Rect.fromLTRB(outer.left, outer.top, outer.center.dx, outer.bottom),
            Rect.fromLTRB(
              outer.center.dx,
              outer.top,
              outer.right,
              outer.bottom,
            ),
          ];
    final radius = Radius.circular(s / 10);
    final active = activeEnd;
    if (active != null) {
      final half = halves[active ? 1 : 0];
      canvas.drawRRect(
        RRect.fromRectAndRadius(half.deflate(s / 24), radius),
        Paint()..color = fill,
      );
    }
    for (final half in halves) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(half.deflate(s / 24), radius),
        stroke,
      );
    }
  }

  @override
  bool shouldRepaint(_SplitIconPainter old) =>
      old.color != color ||
      old.fill != fill ||
      old.stacked != stacked ||
      old.activeEnd != activeEnd;
}

/// The items of Chrome's split view menu, for the split [split] whose view
/// [tabId] is: Separate views, Close left view, Close right view, Show
/// stacked, Reverse views.
List<Widget> splitMenuItems({
  required TabSplit split,
  required void Function(SplitMenuAction action) onAction,
}) {
  final startSide = split.stacked ? 'top' : 'left';
  final endSide = split.stacked ? 'bottom' : 'right';
  return <Widget>[
    MenuItemButton(
      key: AppKeys.splitMenuSeparate,
      leadingIcon: const Icon(Icons.open_in_full, size: 18),
      onPressed: () => onAction(SplitMenuAction.separate),
      child: const Text('Separate views'),
    ),
    const Divider(height: 9),
    MenuItemButton(
      leadingIcon: const SizedBox(width: 18),
      onPressed: () => onAction(SplitMenuAction.closeStart),
      child: Text('Close $startSide view'),
    ),
    MenuItemButton(
      leadingIcon: const SizedBox(width: 18),
      onPressed: () => onAction(SplitMenuAction.closeEnd),
      child: Text('Close $endSide view'),
    ),
    const Divider(height: 9),
    MenuItemButton(
      leadingIcon: const SizedBox(width: 18),
      onPressed: () => onAction(SplitMenuAction.toggleStacked),
      child: Text(split.stacked ? 'Show side by side' : 'Show stacked'),
    ),
    MenuItemButton(
      leadingIcon: const SizedBox(width: 18),
      onPressed: () => onAction(SplitMenuAction.reverse),
      child: const Text('Reverse views'),
    ),
  ];
}

/// The page a new split view's second view shows (Chrome's split view new
/// tab page): the other tabs, most recently used first, to put in the
/// split; or, with none, a prompt to use the address bar.
class SplitViewNewTabPage extends StatelessWidget {
  const SplitViewNewTabPage({
    super.key,
    required this.tabs,
    required this.onChoose,
    required this.onClose,
  });

  final List<BrowserTab> tabs;
  final ValueChanged<String> onChoose;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ordered = List<BrowserTab>.of(tabs)
      ..sort((a, b) {
        final at = a.lastAccessedAt;
        final bt = b.lastAccessedAt;
        if (at == null || bt == null) return 0;
        return bt.compareTo(at);
      });
    return Material(
      key: AppKeys.splitViewNewTabPage,
      color: theme.colorScheme.surface,
      child: Stack(
        children: <Widget>[
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: ordered.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Text(
                            'Complete your split view',
                            style: theme.textTheme.titleLarge,
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Visit a site or start a search in the address '
                            'bar',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
                    )
                  : ListView(
                      shrinkWrap: true,
                      padding: const EdgeInsets.all(24),
                      children: <Widget>[
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Text(
                            'Choose a tab to add to split view',
                            style: theme.textTheme.titleLarge,
                            textAlign: TextAlign.center,
                          ),
                        ),
                        for (final tab in ordered)
                          Card(
                            margin: const EdgeInsets.symmetric(vertical: 4),
                            color: theme.colorScheme.surfaceContainerHigh,
                            child: ListTile(
                              key: AppKeys.splitViewChoice(tab.id),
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
                                displayHost(tab.url),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              onTap: () => onChoose(tab.id),
                            ),
                          ),
                      ],
                    ),
            ),
          ),
          Positioned(
            top: 8,
            right: 8,
            child: IconButton(
              tooltip: 'Close this view',
              icon: const Icon(Icons.close, size: 20),
              onPressed: onClose,
            ),
          ),
        ],
      ),
    );
  }
}

/// The host a pane's mini toolbar shows, as Chrome's security display
/// formats a URL: the host without "www.", or the URL itself.
String displayHost(String url) {
  final uri = Uri.tryParse(url);
  final host = uri?.host ?? '';
  if (host.isEmpty) return url;
  return host.startsWith('www.') ? host.substring(4) : host;
}

/// The small bar at the bottom corner of a split view's pane (Chrome's
/// MultiContentsViewMiniToolbar): the inactive view shows its icon and
/// site; both show a button that closes the view.
class SplitPaneMiniToolbar extends StatelessWidget {
  const SplitPaneMiniToolbar({
    super.key,
    required this.tab,
    required this.isActive,
    required this.onClose,
  });

  final BrowserTab tab;
  final bool isActive;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      key: AppKeys.splitPaneMiniToolbar(tab.id),
      color: isActive ? theme.colorScheme.surface : TabStripColors.frame(theme),
      borderRadius: const BorderRadius.only(topLeft: Radius.circular(10)),
      child: Padding(
        padding: EdgeInsets.fromLTRB(isActive ? 4 : 10, 4, 4, 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (!isActive) ...<Widget>[
              TabFavicon(tab: tab, color: theme.colorScheme.onSurfaceVariant),
              const SizedBox(width: 8),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 220),
                child: Text(
                  displayHost(tab.url),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium,
                ),
              ),
              const SizedBox(width: 4),
            ],
            IconButton(
              key: AppKeys.splitPaneClose(tab.id),
              tooltip: 'Close this view',
              icon: const Icon(Icons.close, size: 16),
              style: IconButton.styleFrom(
                minimumSize: const Size(24, 24),
                fixedSize: const Size(24, 24),
                padding: EdgeInsets.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: onClose,
            ),
          ],
        ),
      ),
    );
  }
}

/// The tab strip's colours, shared with the split view's panes.
abstract final class TabStripColors {
  /// The strip's colour, behind the inactive tabs: a neutral grey that
  /// stands apart from the toolbar and the active tab, whatever the
  /// profile's theme colour.
  static Color frame(ThemeData theme) => theme.brightness == Brightness.dark
      ? const Color(0xFF303030)
      : const Color(0xFFDEDEDE);
}

/// A tab's icon: its favicon, a spinner while it loads, or a globe.
class TabFavicon extends StatelessWidget {
  const TabFavicon({super.key, required this.tab, required this.color});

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
