import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

class BrowserKeyboardShortcuts extends StatelessWidget {
  const BrowserKeyboardShortcuts({
    super.key,
    required this.focusNode,
    required this.onNewTab,
    required this.onCloseTab,
    required this.onFocusOmnibox,
    required this.onOpenFind,
    required this.onReopenClosedTab,
    required this.onNewIncognitoTab,
    required this.onToggleBookmarksBar,
    required this.onReload,
    required this.onToggleFullscreen,
    required this.onEscape,
    this.onPrint,
    this.onSavePage,
    this.onViewSource,
    this.onReadingMode,
    this.onHardReload,
    this.onBack,
    this.onForward,
    required this.child,
  });

  final FocusNode focusNode;
  final VoidCallback onNewTab;
  final VoidCallback onCloseTab;
  final VoidCallback onFocusOmnibox;
  final VoidCallback onOpenFind;
  final VoidCallback onReopenClosedTab;
  final VoidCallback onNewIncognitoTab;
  final VoidCallback onToggleBookmarksBar;
  final VoidCallback onReload;
  final VoidCallback onToggleFullscreen;
  final VoidCallback onEscape;
  final VoidCallback? onPrint;
  final VoidCallback? onSavePage;
  final VoidCallback? onViewSource;
  final VoidCallback? onReadingMode;
  final VoidCallback? onHardReload;
  final VoidCallback? onBack;
  final VoidCallback? onForward;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.keyT, control: true): onNewTab,
        const SingleActivator(LogicalKeyboardKey.keyW, control: true):
            onCloseTab,
        const SingleActivator(LogicalKeyboardKey.keyL, control: true):
            onFocusOmnibox,
        const SingleActivator(LogicalKeyboardKey.keyF, control: true):
            onOpenFind,
        const SingleActivator(
          LogicalKeyboardKey.keyT,
          control: true,
          shift: true,
        ): onReopenClosedTab,
        const SingleActivator(
          LogicalKeyboardKey.keyN,
          control: true,
          shift: true,
        ): onNewIncognitoTab,
        const SingleActivator(
          LogicalKeyboardKey.keyB,
          control: true,
          shift: true,
        ): onToggleBookmarksBar,
        const SingleActivator(LogicalKeyboardKey.keyR, control: true): onReload,
        const SingleActivator(LogicalKeyboardKey.f5): onReload,
        // Chrome's reload that skips the cache.
        const SingleActivator(
          LogicalKeyboardKey.keyR,
          control: true,
          shift: true,
        ): ?onHardReload,
        const SingleActivator(LogicalKeyboardKey.f5, shift: true):
            ?onHardReload,
        const SingleActivator(LogicalKeyboardKey.f5, control: true):
            ?onHardReload,
        const SingleActivator(LogicalKeyboardKey.arrowLeft, alt: true):
            ?onBack,
        const SingleActivator(LogicalKeyboardKey.arrowRight, alt: true):
            ?onForward,
        const SingleActivator(LogicalKeyboardKey.f11): onToggleFullscreen,
        const SingleActivator(LogicalKeyboardKey.escape): onEscape,
        const SingleActivator(LogicalKeyboardKey.keyP, control: true): ?onPrint,
        const SingleActivator(LogicalKeyboardKey.keyS, control: true):
            ?onSavePage,
        const SingleActivator(LogicalKeyboardKey.keyU, control: true):
            ?onViewSource,
        const SingleActivator(LogicalKeyboardKey.keyR, alt: true, shift: true):
            ?onReadingMode,
      },
      child: Focus(
        autofocus: true,
        focusNode: focusNode,
        child: child,
      ),
    );
  }
}
