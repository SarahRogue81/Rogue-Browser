import 'package:material_ui/material_ui.dart';

import '../contracts/models.dart';
import '../extensions/extension_action.dart';
import 'extension_icon.dart';

/// An extension's toolbar icon as its `chrome.action` state has it: the
/// icon it set (or its own), greyed when disabled, with its badge drawn
/// over the bottom right as Chrome draws it.
class ExtensionActionIcon extends StatelessWidget {
  const ExtensionActionIcon({
    super.key,
    required this.extension,
    required this.view,
    this.size = 24,
  });

  final ExtensionRecord extension;
  final ExtensionActionView? view;
  final double size;

  @override
  Widget build(BuildContext context) {
    final view = this.view;
    final iconBytes = view?.icon;
    Widget icon = iconBytes == null
        ? ExtensionIcon(extension: extension, size: size)
        : SizedBox.square(
            dimension: size,
            child: Image.memory(
              iconBytes,
              width: size,
              height: size,
              fit: BoxFit.contain,
              filterQuality: FilterQuality.medium,
              gaplessPlayback: true,
              errorBuilder: (_, _, _) =>
                  ExtensionIcon(extension: extension, size: size),
            ),
          );
    if (view != null && !view.enabled) {
      icon = Opacity(opacity: 0.38, child: icon);
    }
    final text = view?.badgeText ?? '';
    if (text.isEmpty) return icon;
    return Stack(
      clipBehavior: Clip.none,
      children: <Widget>[
        icon,
        Positioned(
          right: -5,
          bottom: -4,
          child: _ActionBadge(
            text: text,
            background: view!.badgeBackground,
            textColor: view.badgeTextColor,
          ),
        ),
      ],
    );
  }
}

class _ActionBadge extends StatelessWidget {
  const _ActionBadge({
    required this.text,
    required this.background,
    required this.textColor,
  });

  final String text;
  final int? background;
  final int? textColor;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // As Chrome: an unset (transparent) background is the theme's, any
    // other is drawn opaque; an unset text color contrasts most with it.
    final bg = background == null || (background! >> 24) == 0
        ? scheme.surfaceContainerHighest
        : Color(background!).withAlpha(0xFF);
    final fg = textColor == null || (textColor! >> 24) == 0
        ? (ThemeData.estimateBrightnessForColor(bg) == Brightness.dark
              ? Colors.white
              : Colors.black)
        : Color(textColor!);
    return Container(
      key: const Key('rb_action_badge'),
      height: 14,
      constraints: const BoxConstraints(minWidth: 14, maxWidth: 27),
      padding: const EdgeInsets.symmetric(horizontal: 2),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: scheme.surface, width: 1),
      ),
      child: Text(
        text,
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.clip,
        style: TextStyle(
          color: fg,
          fontSize: 9,
          height: 1,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }
}
