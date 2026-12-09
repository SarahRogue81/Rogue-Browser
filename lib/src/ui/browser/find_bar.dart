import 'package:material_ui/material_ui.dart';

import '../../contracts/app_keys.dart';
import '../../contracts/models.dart';

class FindBar extends StatefulWidget {
  const FindBar({
    super.key,
    required this.focusNode,
    required this.findResult,
    required this.canSearch,
    required this.onQueryChanged,
    required this.onClearMatches,
    required this.onPrevious,
    required this.onNext,
    required this.onClose,
  });

  final FocusNode focusNode;
  final FindResult? findResult;
  final bool canSearch;
  final ValueChanged<String> onQueryChanged;
  final VoidCallback onClearMatches;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final VoidCallback onClose;

  @override
  State<FindBar> createState() => _FindBarState();
}

class _FindBarState extends State<FindBar> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String _formatMatchCount() {
    final result = widget.findResult;
    if (result == null || result.numberOfMatches <= 0) {
      return '0/0';
    }
    final active = (result.activeMatchOrdinal + 1).clamp(
      1,
      result.numberOfMatches,
    );
    return '$active/${result.numberOfMatches}';
  }

  void _handleChanged(String value) {
    if (value.isEmpty) {
      widget.onClearMatches();
    } else {
      widget.onQueryChanged(value);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final matchText = _formatMatchCount();

    return Material(
      key: AppKeys.findBar,
      color: theme.colorScheme.surfaceContainerHigh,
      elevation: 1,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isNarrow = constraints.maxWidth < 360;
          final buttonSize = isNarrow ? 26.0 : 32.0;
          final iconSize = isNarrow ? 16.0 : 18.0;
          final btnStyle = IconButton.styleFrom(
            minimumSize: Size(buttonSize, buttonSize),
            fixedSize: Size(buttonSize, buttonSize),
            padding: EdgeInsets.zero,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          );

          return Padding(
            padding: EdgeInsets.symmetric(
              horizontal: isNarrow ? 6 : 12,
              vertical: 4,
            ),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: TextField(
                    key: AppKeys.findBarField,
                    controller: _controller,
                    focusNode: widget.focusNode,
                    maxLines: 1,
                    textInputAction: TextInputAction.search,
                    onChanged: _handleChanged,
                    onSubmitted: (_) {
                      if (_controller.text.isNotEmpty) {
                        widget.onNext();
                      }
                    },
                    style: theme.textTheme.bodyMedium?.copyWith(fontSize: 13.5),
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: widget.canSearch
                          ? 'Find in page'
                          : 'Find unavailable on internal page',
                      border: const OutlineInputBorder(
                        borderRadius: BorderRadius.all(Radius.circular(18)),
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 7,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  matchText,
                  key: AppKeys.findBarMatchCount,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: 2),
                IconButton(
                  key: AppKeys.findBarPreviousButton,
                  tooltip: 'Previous match',
                  icon: Icon(Icons.keyboard_arrow_up, size: iconSize),
                  style: btnStyle,
                  constraints: BoxConstraints.tightFor(
                    width: buttonSize,
                    height: buttonSize,
                  ),
                  onPressed: widget.onPrevious,
                ),
                IconButton(
                  key: AppKeys.findBarNextButton,
                  tooltip: 'Next match',
                  icon: Icon(Icons.keyboard_arrow_down, size: iconSize),
                  style: btnStyle,
                  constraints: BoxConstraints.tightFor(
                    width: buttonSize,
                    height: buttonSize,
                  ),
                  onPressed: widget.onNext,
                ),
                IconButton(
                  key: AppKeys.findBarCloseButton,
                  tooltip: 'Close find bar',
                  icon: Icon(Icons.close, size: iconSize),
                  style: btnStyle,
                  constraints: BoxConstraints.tightFor(
                    width: buttonSize,
                    height: buttonSize,
                  ),
                  onPressed: widget.onClose,
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
