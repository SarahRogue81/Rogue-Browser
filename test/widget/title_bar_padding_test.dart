import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rogue_browser/main.dart';

void main() {
  testWidgets(
    'the top padding Flutter adds for the title bar is dropped, the rest kept',
    (tester) async {
      late EdgeInsets padding;
      late EdgeInsets viewPadding;
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(
            padding: EdgeInsets.fromLTRB(1, 40, 2, 3),
            viewPadding: EdgeInsets.fromLTRB(1, 40, 2, 3),
          ),
          child: Builder(
            builder: (context) => withoutTitleBarPadding(
              context,
              Builder(
                builder: (inner) {
                  padding = MediaQuery.paddingOf(inner);
                  viewPadding = MediaQuery.viewPaddingOf(inner);
                  return const SizedBox.shrink();
                },
              ),
            ),
          ),
        ),
      );
      expect(padding, const EdgeInsets.fromLTRB(1, 0, 2, 3));
      expect(viewPadding, const EdgeInsets.fromLTRB(1, 0, 2, 3));
    },
  );
}
