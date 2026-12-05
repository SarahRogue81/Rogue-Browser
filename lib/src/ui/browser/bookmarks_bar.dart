import 'package:material_ui/material_ui.dart';

import '../../contracts/app_keys.dart';
import '../../contracts/models.dart';

class BookmarksBar extends StatelessWidget {
  const BookmarksBar({
    super.key,
    required this.bookmarks,
    required this.onOpenBookmark,
    this.onOpenBookmarksManager,
  });

  final List<BookmarkItem> bookmarks;
  final ValueChanged<String> onOpenBookmark;
  final VoidCallback? onOpenBookmarksManager;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Material(
      key: AppKeys.bookmarksBar,
      color: theme.colorScheme.surfaceContainerLow,
      child: SizedBox(
        height: 34,
        child: Row(
          children: <Widget>[
            Expanded(
              child: bookmarks.isEmpty
                  ? SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Icon(
                            Icons.bookmarks_outlined,
                            size: 14,
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            'Bookmarks bar',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                          if (onOpenBookmarksManager != null) ...<Widget>[
                            const SizedBox(width: 8),
                            TextButton(
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                ),
                                minimumSize: const Size(0, 26),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              onPressed: onOpenBookmarksManager,
                              child: const Text(
                                'Manage',
                                style: TextStyle(fontSize: 12),
                              ),
                            ),
                          ],
                        ],
                      ),
                    )
                  : SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          for (final bookmark in bookmarks)
                            Padding(
                              padding: const EdgeInsets.only(right: 4),
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(maxWidth: 160),
                                child: InkWell(
                                  key: AppKeys.bookmarkBarItem(bookmark.id),
                                  borderRadius: BorderRadius.circular(8),
                                  onTap: () => onOpenBookmark(bookmark.url),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 5,
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: <Widget>[
                                        Icon(
                                          Icons.bookmark,
                                          size: 14,
                                          color: theme.colorScheme.primary,
                                        ),
                                        const SizedBox(width: 5),
                                        Flexible(
                                          child: Text(
                                            bookmark.title.trim().isEmpty
                                                ? bookmark.url
                                                : bookmark.title,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: theme.textTheme.labelMedium,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
