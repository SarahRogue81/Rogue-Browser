import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Deterministic viewport presets for responsive opaque-box E2E tests.
abstract final class ViewportPresets {
  static const Size desktop = Size(1280, 800);
  static const Size tabletLandscape = Size(840, 600);
  static const Size splitScreen = Size(540, 800);
  static const Size compactPhone = Size(390, 844);
  static const Size pwaDefault = Size(1024, 720);
  static const Size ultraNarrow = Size(280, 600);
  static const Size shortLandscape = Size(800, 360);
  static const Size tinyBoundary = Size(320, 600);
  static const Size tinyLandscapeBoundary = Size(400, 280);

  static const List<Size> happyPathSizes = <Size>[
    desktop,
    tabletLandscape,
    splitScreen,
    compactPhone,
  ];

  static const List<Size> boundarySizes = <Size>[
    ultraNarrow,
    shortLandscape,
    tinyBoundary,
    tinyLandscapeBoundary,
  ];
}

/// Applies [size] and [devicePixelRatio] to [tester.view] and schedules
/// tear-down reset after the current test completes.
Future<void> applyViewportSize(
  WidgetTester tester,
  Size size, {
  double devicePixelRatio = 1.0,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = devicePixelRatio;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}
