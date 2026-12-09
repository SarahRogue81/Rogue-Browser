import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../contracts/app_keys.dart';
import '../../contracts/models.dart';

class TabStrip extends StatelessWidget {
  const TabStrip({
    super.key,
    required this.tabs,
    required this.activeTabId,
    required this.onSelectTab,
    required this.onCloseTab,
    required this.onTogglePin,
    required this.onReorderTab,
    required this.onNewTab,
    required this.onNewIncognitoTab,
  });

  final List<BrowserTab> tabs;
  final String? activeTabId;
  final ValueChanged<String> onSelectTab;
  final ValueChanged<String> onCloseTab;
  final void Function(String tabId, bool pinned) onTogglePin;
  final void Function(int oldIndex, int newIndex) onReorderTab;
  final VoidCallback onNewTab;
  final VoidCallback onNewIncognitoTab;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hasIncognito = tabs.any((t) => t.isIncognito);
    final activeIsIncognito = tabs.any(
      (t) => t.id == activeTabId && t.isIncognito,
    );

    return Material(
      key: AppKeys.tabStrip,
      color: theme.colorScheme.surfaceContainerHighest,
      child: SizedBox(
        height: 40,
        child: Row(
          children: <Widget>[
            Expanded(
              child: ReorderableListView.builder(
                scrollDirection: Axis.horizontal,
                buildDefaultDragHandles: false,
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                onReorderItem: (oldIndex, newIndex) {
                  final rawNewIndex = newIndex > oldIndex
                      ? newIndex + 1
                      : newIndex;
                  onReorderTab(oldIndex, rawNewIndex);
                },
                itemCount: tabs.length,
                itemBuilder: (context, index) {
                  final tab = tabs[index];
                  final isActive = tab.id == activeTabId;
                  return ReorderableDragStartListener(
                    key: AppKeys.tabItem(tab.id),
                    index: index,
                    child: _TabChip(
                      tab: tab,
                      isActive: isActive,
                      onTap: () => onSelectTab(tab.id),
                      onClose: () => onCloseTab(tab.id),
                      onTogglePin: () => onTogglePin(tab.id, !tab.isPinned),
                    ),
                  );
                },
              ),
            ),
            IconButton(
              key: AppKeys.newTabButton,
              tooltip: 'New tab',
              icon: const Icon(Icons.add, size: 18),
              style: _compactIconStyle(32),
              constraints: const BoxConstraints.tightFor(width: 32, height: 32),
              onPressed: onNewTab,
            ),
            IconButton(
              key: AppKeys.incognitoButton,
              tooltip: 'New Incognito tab',
              icon: Icon(
                Icons.shield,
                size: 18,
                color: activeIsIncognito
                    ? theme.colorScheme.primary
                    : (hasIncognito
                          ? theme.colorScheme.secondary
                          : theme.colorScheme.onSurfaceVariant),
              ),
              style: _compactIconStyle(32),
              constraints: const BoxConstraints.tightFor(width: 32, height: 32),
              onPressed: onNewIncognitoTab,
            ),
            const SizedBox(width: 4),
          ],
        ),
      ),
    );
  }
}

class _TabChip extends StatelessWidget {
  const _TabChip({
    required this.tab,
    required this.isActive,
    required this.onTap,
    required this.onClose,
    required this.onTogglePin,
  });

  final BrowserTab tab;
  final bool isActive;
  final VoidCallback onTap;
  final VoidCallback onClose;
  final VoidCallback onTogglePin;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final backgroundColor = isActive
        ? (tab.isIncognito
              ? theme.colorScheme.secondaryContainer
              : theme.colorScheme.surface)
        : (tab.isIncognito
              ? theme.colorScheme.surfaceContainerHigh
              : theme.colorScheme.surfaceContainer);
    final foregroundColor = isActive
        ? (tab.isIncognito
              ? theme.colorScheme.onSecondaryContainer
              : theme.colorScheme.onSurface)
        : theme.colorScheme.onSurfaceVariant;

    final rawTitle = tab.title.trim();
    final displayTitle = rawTitle.isEmpty
        ? (tab.url.trim().isEmpty ? 'New Tab' : tab.url)
        : rawTitle;

    return Padding(
      padding: const EdgeInsets.only(right: 4),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minWidth: tab.isPinned ? 88 : 120,
          maxWidth: tab.isPinned ? 120 : 200,
        ),
        child: Material(
          color: backgroundColor,
          borderRadius: BorderRadius.circular(10),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Row(
                children: <Widget>[
                  _TabFavicon(tab: tab, color: foregroundColor),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      displayTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: foregroundColor,
                        fontWeight: isActive
                            ? FontWeight.w600
                            : FontWeight.normal,
                      ),
                    ),
                  ),
                  const SizedBox(width: 2),
                  IconButton(
                    key: AppKeys.tabPinButton(tab.id),
                    tooltip: tab.isPinned ? 'Unpin tab' : 'Pin tab',
                    icon: Icon(
                      tab.isPinned ? Icons.push_pin : Icons.push_pin_outlined,
                      size: 13,
                      color: tab.isPinned
                          ? theme.colorScheme.primary
                          : foregroundColor,
                    ),
                    style: _compactIconStyle(20),
                    constraints: const BoxConstraints.tightFor(
                      width: 20,
                      height: 20,
                    ),
                    onPressed: onTogglePin,
                  ),
                  IconButton(
                    key: AppKeys.tabCloseButton(tab.id),
                    tooltip: 'Close tab',
                    icon: Icon(Icons.close, size: 13, color: foregroundColor),
                    style: _compactIconStyle(20),
                    constraints: const BoxConstraints.tightFor(
                      width: 20,
                      height: 20,
                    ),
                    onPressed: onClose,
                  ),
                ],
              ),
            ),
          ),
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
        width: 14,
        height: 14,
        child: CircularProgressIndicator(
          value: tab.progress > 0 && tab.progress < 1 ? tab.progress : 0.15,
          strokeWidth: 2,
        ),
      );
    }
    if (tab.isIncognito) {
      return Icon(Icons.shield, size: 15, color: color);
    }
    final bytes = _decodeBase64(tab.faviconBase64);
    if (bytes != null) {
      return Image.memory(
        bytes,
        width: 15,
        height: 15,
        fit: BoxFit.contain,
        errorBuilder: (_, _, _) => Icon(Icons.public, size: 15, color: color),
      );
    }
    return Icon(Icons.public, size: 15, color: color);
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
