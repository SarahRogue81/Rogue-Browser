import 'package:material_ui/material_ui.dart';

/// Rogue Browser's icon: a globe in a circle, as on the new tab page, in
/// Settings, and (in fixed colours) as the app's own icon.
class RogueLogo extends StatelessWidget {
  const RogueLogo({super.key, this.radius = 24, this.isIncognito = false});

  final double radius;

  /// Incognito shows a shield instead, in neutral colours.
  final bool isIncognito;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return CircleAvatar(
      radius: radius,
      backgroundColor: isIncognito
          ? scheme.surfaceContainerHighest
          : scheme.primaryContainer,
      child: Icon(
        isIncognito ? Icons.shield : Icons.public,
        size: radius,
        color: isIncognito ? scheme.onSurface : scheme.onPrimaryContainer,
      ),
    );
  }
}
