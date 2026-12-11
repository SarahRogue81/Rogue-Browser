import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../contracts/app_keys.dart';
import '../../contracts/models.dart';
import '../../extensions/extension_action.dart';
import '../extension_action_icon.dart';
import 'omnibox.dart';
import 'profile_popover.dart';

class BrowserToolbar extends StatelessWidget {
  const BrowserToolbar({
    super.key,
    required this.activeTab,
    required this.siteInfo,
    required this.activeProfile,
    required this.settings,
    required this.isBookmarked,
    required this.omniboxFocusNode,
    required this.pinnedExtensions,
    required this.activeDownloadCount,
    required this.onBack,
    required this.onForward,
    required this.onReloadOrStop,
    required this.onHome,
    required this.onOmniboxSubmitted,
    required this.onToggleBookmark,
    required this.onManageExtensions,
    this.onOpenPageInfoLink,
    required this.onOpenExtensionPopup,
    required this.onOpenExtensionsMenu,
    this.onExtensionContextMenu,
    required this.onOpenDownloadsBubble,
    required this.onOpenProfilePopover,
    required this.buildBrowserMenu,
    this.actionViewFor,
    this.actionChanges,
    this.splitViewButton,
  });

  /// Builds Chrome's split view button, shown after Home while the active
  /// tab is in a split, at the toolbar's button and icon sizes.
  final Widget? Function(double buttonSize, double iconSize)? splitViewButton;

  final BrowserTab activeTab;
  final SiteInfo siteInfo;
  final UserProfile activeProfile;
  final AppSettings settings;
  final bool isBookmarked;
  final FocusNode omniboxFocusNode;
  final List<ExtensionRecord> pinnedExtensions;
  final int activeDownloadCount;
  final VoidCallback onBack;
  final VoidCallback onForward;
  final VoidCallback onReloadOrStop;
  final VoidCallback onHome;
  final ValueChanged<String> onOmniboxSubmitted;
  final VoidCallback onToggleBookmark;
  final VoidCallback onManageExtensions;

  /// Opens a link from the page info bubble (see Omnibox).
  final ValueChanged<String>? onOpenPageInfoLink;
  final ValueChanged<ExtensionRecord> onOpenExtensionPopup;
  final VoidCallback onOpenExtensionsMenu;

  /// Right-click or long-press on a pinned extension's icon, at a global
  /// position.
  final void Function(ExtensionRecord extension, Offset position)?
      onExtensionContextMenu;
  final VoidCallback onOpenDownloadsBubble;
  final VoidCallback onOpenProfilePopover;
  final Widget Function(bool compact) buildBrowserMenu;

  /// What each pinned extension's button shows on the active tab
  /// (`chrome.action`), and what tells it that changed.
  final ExtensionActionView Function(ExtensionRecord extension)? actionViewFor;
  final Listenable? actionChanges;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Material(
      key: AppKeys.browserToolbar,
      color: theme.colorScheme.surface,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final isTwoRow = width < 360;
          final isCompact = width < 520;
          final buttonSize = isTwoRow ? 26.0 : (isCompact ? 28.0 : 34.0);
          final iconSize = isTwoRow ? 17.0 : (isCompact ? 18.0 : 20.0);

          if (isTwoRow) {
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                SizedBox(
                  height: 36,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    child: Row(
                      children: <Widget>[
                        _NavButtons(
                          activeTab: activeTab,
                          buttonSize: buttonSize,
                          iconSize: iconSize,
                          onBack: onBack,
                          onForward: onForward,
                          onReloadOrStop: onReloadOrStop,
                          onHome: onHome,
                          splitViewButton: splitViewButton,
                        ),
                        Expanded(
                          child: pinnedExtensions.isEmpty
                              ? const SizedBox.shrink()
                              : Align(
                                  alignment: Alignment.centerRight,
                                  child: SingleChildScrollView(
                                    scrollDirection: Axis.horizontal,
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: _buildPinnedExtensionButtons(
                                        buttonSize,
                                        iconSize,
                                      ),
                                    ),
                                  ),
                                ),
                        ),
                        _ActionButtons(
                          activeProfile: activeProfile,
                          activeDownloadCount: activeDownloadCount,
                          buttonSize: buttonSize,
                          iconSize: iconSize,
                          onOpenExtensionsMenu: onOpenExtensionsMenu,
                          onOpenDownloadsBubble: onOpenDownloadsBubble,
                          onOpenProfilePopover: onOpenProfilePopover,
                          browserMenu: buildBrowserMenu(true),
                        ),
                      ],
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(6, 0, 6, 4),
                  child: Omnibox(
                    tab: activeTab,
                    siteInfo: siteInfo,
                    searchEngineName: settings.defaultSearchEngineName,
                    isBookmarked: isBookmarked,
                    focusNode: omniboxFocusNode,
                    onSubmitted: onOmniboxSubmitted,
                    onToggleBookmark: onToggleBookmark,
                    onOpenPageInfoLink: onOpenPageInfoLink,
                    compact: true,
                  ),
                ),
                const Divider(height: 1),
              ],
            );
          }

          final maxPinnedWidth = width < 460 ? 36.0 : math.min(140.0, width * 0.2);

          return Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              SizedBox(
                height: isCompact ? 44 : 48,
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: isCompact ? 4 : 6),
                  child: Row(
                    children: <Widget>[
                      _NavButtons(
                        activeTab: activeTab,
                        buttonSize: buttonSize,
                        iconSize: iconSize,
                        onBack: onBack,
                        onForward: onForward,
                        onReloadOrStop: onReloadOrStop,
                        onHome: onHome,
                        splitViewButton: splitViewButton,
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Omnibox(
                          tab: activeTab,
                          siteInfo: siteInfo,
                          searchEngineName: settings.defaultSearchEngineName,
                          isBookmarked: isBookmarked,
                          focusNode: omniboxFocusNode,
                          onSubmitted: onOmniboxSubmitted,
                          onToggleBookmark: onToggleBookmark,
                          onOpenPageInfoLink: onOpenPageInfoLink,
                          compact: isCompact,
                        ),
                      ),
                      const SizedBox(width: 4),
                      if (pinnedExtensions.isNotEmpty)
                        ConstrainedBox(
                          constraints: BoxConstraints(maxWidth: maxPinnedWidth),
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: _buildPinnedExtensionButtons(
                                buttonSize,
                                iconSize,
                              ),
                            ),
                          ),
                        ),
                      _ActionButtons(
                        activeProfile: activeProfile,
                        activeDownloadCount: activeDownloadCount,
                        buttonSize: buttonSize,
                        iconSize: iconSize,
                        onOpenExtensionsMenu: onOpenExtensionsMenu,
                        onOpenDownloadsBubble: onOpenDownloadsBubble,
                        onOpenProfilePopover: onOpenProfilePopover,
                        browserMenu: buildBrowserMenu(isCompact),
                      ),
                    ],
                  ),
                ),
              ),
              const Divider(height: 1),
            ],
          );
        },
      ),
    );
  }

  List<Widget> _buildPinnedExtensionButtons(
    double buttonSize,
    double iconSize,
  ) {
    final style = _compactToolbarIconStyle(buttonSize);
    return pinnedExtensions
        .map(
          (ext) => GestureDetector(
            onSecondaryTapDown: onExtensionContextMenu == null
                ? null
                : (d) => onExtensionContextMenu!(ext, d.globalPosition),
            onLongPressStart: onExtensionContextMenu == null
                ? null
                : (d) => onExtensionContextMenu!(ext, d.globalPosition),
            child: ListenableBuilder(
              listenable: actionChanges ?? const _NoChanges(),
              builder: (context, _) {
                final view = actionViewFor?.call(ext);
                return IconButton(
                  key: AppKeys.pinnedExtensionButton(ext.id),
                  tooltip: view?.title ?? ext.name,
                  icon: ExtensionActionIcon(
                    extension: ext,
                    view: view,
                    size: iconSize - 2,
                  ),
                  style: style,
                  constraints: BoxConstraints.tightFor(
                    width: buttonSize,
                    height: buttonSize,
                  ),
                  // A disabled action does nothing when clicked, as in Chrome.
                  onPressed: view != null && !view.enabled
                      ? () {}
                      : () => onOpenExtensionPopup(ext),
                );
              },
            ),
          ),
        )
        .toList(growable: false);
  }
}

ButtonStyle _compactToolbarIconStyle(double buttonSize) {
  return IconButton.styleFrom(
    minimumSize: Size(buttonSize, buttonSize),
    fixedSize: Size(buttonSize, buttonSize),
    padding: EdgeInsets.zero,
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
  );
}

class _NavButtons extends StatelessWidget {
  const _NavButtons({
    required this.activeTab,
    required this.buttonSize,
    required this.iconSize,
    required this.onBack,
    required this.onForward,
    required this.onReloadOrStop,
    required this.onHome,
    this.splitViewButton,
  });

  final Widget? Function(double buttonSize, double iconSize)? splitViewButton;
  final BrowserTab activeTab;
  final double buttonSize;
  final double iconSize;
  final VoidCallback onBack;
  final VoidCallback onForward;
  final VoidCallback onReloadOrStop;
  final VoidCallback onHome;

  @override
  Widget build(BuildContext context) {
    final style = _compactToolbarIconStyle(buttonSize);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        IconButton(
          key: AppKeys.backButton,
          tooltip: 'Back',
          icon: Icon(Icons.arrow_back, size: iconSize),
          style: style,
          constraints: BoxConstraints.tightFor(
            width: buttonSize,
            height: buttonSize,
          ),
          onPressed: activeTab.canGoBack ? onBack : null,
        ),
        IconButton(
          key: AppKeys.forwardButton,
          tooltip: 'Forward',
          icon: Icon(Icons.arrow_forward, size: iconSize),
          style: style,
          constraints: BoxConstraints.tightFor(
            width: buttonSize,
            height: buttonSize,
          ),
          onPressed: activeTab.canGoForward ? onForward : null,
        ),
        IconButton(
          key: AppKeys.reloadButton,
          tooltip: activeTab.isLoading ? 'Stop loading' : 'Reload',
          icon: Icon(
            activeTab.isLoading ? Icons.close : Icons.refresh,
            size: iconSize,
          ),
          style: style,
          constraints: BoxConstraints.tightFor(
            width: buttonSize,
            height: buttonSize,
          ),
          onPressed: onReloadOrStop,
        ),
        IconButton(
          key: AppKeys.homeButton,
          tooltip: 'Home',
          icon: Icon(Icons.home_outlined, size: iconSize),
          style: style,
          constraints: BoxConstraints.tightFor(
            width: buttonSize,
            height: buttonSize,
          ),
          onPressed: onHome,
        ),
        ?splitViewButton?.call(buttonSize, iconSize),
      ],
    );
  }
}

class _ActionButtons extends StatelessWidget {
  const _ActionButtons({
    required this.activeProfile,
    required this.activeDownloadCount,
    required this.buttonSize,
    required this.iconSize,
    required this.onOpenExtensionsMenu,
    required this.onOpenDownloadsBubble,
    required this.onOpenProfilePopover,
    required this.browserMenu,
  });

  final UserProfile activeProfile;
  final int activeDownloadCount;
  final double buttonSize;
  final double iconSize;
  final VoidCallback onOpenExtensionsMenu;
  final VoidCallback onOpenDownloadsBubble;
  final VoidCallback onOpenProfilePopover;
  final Widget browserMenu;

  @override
  Widget build(BuildContext context) {
    final avatarRadius = math.max(9.0, (buttonSize - 8) / 2);
    final style = _compactToolbarIconStyle(buttonSize);

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        IconButton(
          key: AppKeys.extensionsMenuButton,
          tooltip: 'Extensions',
          icon: Icon(Icons.extension_outlined, size: iconSize),
          style: style,
          constraints: BoxConstraints.tightFor(
            width: buttonSize,
            height: buttonSize,
          ),
          onPressed: onOpenExtensionsMenu,
        ),
        IconButton(
          key: AppKeys.downloadsButton,
          tooltip: 'Downloads',
          icon: Badge(
            isLabelVisible: activeDownloadCount > 0,
            label: Text('$activeDownloadCount'),
            child: Icon(Icons.download_outlined, size: iconSize),
          ),
          style: style,
          constraints: BoxConstraints.tightFor(
            width: buttonSize,
            height: buttonSize,
          ),
          onPressed: onOpenDownloadsBubble,
        ),
        IconButton(
          key: AppKeys.profileAvatarButton,
          tooltip: 'Profile: ${activeProfile.name}',
          style: style,
          constraints: BoxConstraints.tightFor(
            width: buttonSize,
            height: buttonSize,
          ),
          icon: CircleAvatar(
            radius: avatarRadius,
            backgroundColor: Color(activeProfile.avatarColorValue),
            child: Icon(
              profileIconData(activeProfile.avatarIcon),
              size: iconSize - 4,
              color: Colors.white,
            ),
          ),
          onPressed: onOpenProfilePopover,
        ),
        browserMenu,
      ],
    );
  }
}

/// A Listenable that never changes, for a toolbar without action state.
class _NoChanges implements Listenable {
  const _NoChanges();
  @override
  void addListener(VoidCallback listener) {}
  @override
  void removeListener(VoidCallback listener) {}
}
