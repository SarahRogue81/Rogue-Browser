import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../contracts/models.dart';

/// An extension's own icon from its package, or the puzzle piece Chrome
/// shows for one without an icon.
class ExtensionIcon extends StatelessWidget {
  const ExtensionIcon({super.key, required this.extension, this.size = 24});

  final ExtensionRecord extension;
  final double size;

  File? get _file {
    final icon = extension.iconPath;
    if (icon == null || icon.isEmpty || extension.installPath.isEmpty) {
      return null;
    }
    final root = p.normalize(extension.installPath);
    final path = p.normalize(p.join(root, icon));
    if (!p.isWithin(root, path)) return null;
    return File(path);
  }

  @override
  Widget build(BuildContext context) {
    final fallback = Icon(
      Icons.extension,
      size: size,
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    );
    final file = _file;
    if (file == null) return fallback;
    return SizedBox.square(
      dimension: size,
      child: Image.file(
        file,
        width: size,
        height: size,
        fit: BoxFit.contain,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, _, _) => fallback,
      ),
    );
  }
}
