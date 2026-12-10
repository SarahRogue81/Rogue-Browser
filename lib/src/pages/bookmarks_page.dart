import 'package:material_ui/material_ui.dart';

import '../contracts/app_keys.dart';
import '../contracts/models.dart';

typedef AddBookmarkCallback = void Function({
  required String title,
  required String url,
  required bool showOnBar,
});

class BookmarksPage extends StatefulWidget {
  const BookmarksPage({
    super.key,
    required this.bookmarks,
    required this.onOpenUrl,
    required this.onAddBookmark,
    required this.onUpdateBookmark,
    required this.onDeleteBookmark,
  });

  final List<BookmarkItem> bookmarks;
  final ValueChanged<String> onOpenUrl;
  final AddBookmarkCallback onAddBookmark;
  final ValueChanged<BookmarkItem> onUpdateBookmark;
  final ValueChanged<String> onDeleteBookmark;

  @override
  State<BookmarksPage> createState() => _BookmarksPageState();
}

class _BookmarksPageState extends State<BookmarksPage> {
  String _query = '';
  bool _isDialogOpen = false;

  Future<void> _showBookmarkDialog({BookmarkItem? existing}) async {
    if (_isDialogOpen) return;
    _isDialogOpen = true;
    try {
      final result = await showDialog<_BookmarkDialogResult>(
        context: context,
        builder: (_) => _BookmarkEditDialog(existing: existing),
      );
      if (!mounted || result == null || result.url.isEmpty) {
        return;
      }

      if (existing == null) {
        widget.onAddBookmark(
          title: result.title.isEmpty ? result.url : result.title,
          url: result.url,
          showOnBar: result.showOnBar,
        );
      } else {
        widget.onUpdateBookmark(
          existing.copyWith(
            title: result.title.isEmpty ? result.url : result.title,
            url: result.url,
            showOnBar: result.showOnBar,
          ),
        );
      }
    } finally {
      _isDialogOpen = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final needle = _query.trim().toLowerCase();
    final filtered = widget.bookmarks
        .where(
          (item) =>
              needle.isEmpty ||
              item.title.toLowerCase().contains(needle) ||
              item.url.toLowerCase().contains(needle),
        )
        .toList(growable: false);

    return Scaffold(
      key: AppKeys.bookmarksPage,
      body: SafeArea(
        child: CustomScrollView(
          slivers: <Widget>[
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Wrap(
                      spacing: 12,
                      runSpacing: 8,
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: <Widget>[
                        Text('Bookmarks', style: theme.textTheme.headlineSmall),
                        FilledButton.icon(
                          icon: const Icon(Icons.add),
                          label: const Text('Add bookmark'),
                          onPressed: () => _showBookmarkDialog(),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      decoration: const InputDecoration(
                        hintText: 'Search bookmarks',
                        prefixIcon: Icon(Icons.search),
                        border: OutlineInputBorder(),
                      ),
                      onChanged: (value) {
                        setState(() {
                          _query = value;
                        });
                      },
                    ),
                  ],
                ),
              ),
            ),
            if (filtered.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                  child: Center(
                    child: Text(
                      widget.bookmarks.isEmpty
                          ? 'No bookmarks yet'
                          : 'No matching bookmarks',
                    ),
                  ),
                ),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                sliver: SliverList.separated(
                  itemCount: filtered.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final bookmark = filtered[index];
                    return ListTile(
                      leading: Icon(
                        bookmark.showOnBar
                            ? Icons.star
                            : Icons.bookmark_border,
                      ),
                      title: Text(
                        bookmark.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        bookmark.url,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      onTap: () => widget.onOpenUrl(bookmark.url),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          IconButton(
                            tooltip: 'Edit bookmark',
                            icon: const Icon(Icons.edit),
                            onPressed: () =>
                                _showBookmarkDialog(existing: bookmark),
                          ),
                          IconButton(
                            tooltip: 'Delete bookmark',
                            icon: const Icon(Icons.delete_outline),
                            onPressed: () =>
                                widget.onDeleteBookmark(bookmark.id),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _BookmarkDialogResult {
  const _BookmarkDialogResult({
    required this.title,
    required this.url,
    required this.showOnBar,
  });

  final String title;
  final String url;
  final bool showOnBar;
}

class _BookmarkEditDialog extends StatefulWidget {
  const _BookmarkEditDialog({this.existing});

  final BookmarkItem? existing;

  @override
  State<_BookmarkEditDialog> createState() => _BookmarkEditDialogState();
}

class _BookmarkEditDialogState extends State<_BookmarkEditDialog> {
  late final TextEditingController _titleController;
  late final TextEditingController _urlController;
  late bool _showOnBar;
  String? _urlError;

  @override
  void initState() {
    super.initState();
    _titleController = TextEditingController(text: widget.existing?.title ?? '');
    _urlController = TextEditingController(text: widget.existing?.url ?? '');
    _showOnBar = widget.existing?.showOnBar ?? true;
  }

  @override
  void dispose() {
    _titleController.dispose();
    _urlController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final screenSize = MediaQuery.sizeOf(context);
    final isCompact = screenSize.height < 300 || screenSize.width < 300;
    return AlertDialog(
      scrollable: true,
      insetPadding: isCompact
          ? const EdgeInsets.symmetric(horizontal: 16, vertical: 8)
          : const EdgeInsets.symmetric(horizontal: 40, vertical: 24),
      title: Text(widget.existing == null ? 'Add bookmark' : 'Edit bookmark'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            TextField(
              controller: _titleController,
              decoration: const InputDecoration(
                labelText: 'Title',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _urlController,
              decoration: InputDecoration(
                labelText: 'URL',
                hintText: 'https://sarah-rogue.me',
                border: const OutlineInputBorder(),
                errorText: _urlError,
              ),
              onChanged: (_) {
                if (_urlError != null) {
                  setState(() {
                    _urlError = null;
                  });
                }
              },
            ),
            const SizedBox(height: 8),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Show on bookmarks bar'),
              value: _showOnBar,
              onChanged: (value) {
                setState(() {
                  _showOnBar = value ?? true;
                });
              },
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () {
            final trimmedUrl = _urlController.text.trim();
            if (trimmedUrl.isEmpty) {
              setState(() {
                _urlError = 'Enter a URL';
              });
              return;
            }
            Navigator.of(context).pop(
              _BookmarkDialogResult(
                title: _titleController.text.trim(),
                url: trimmedUrl,
                showOnBar: _showOnBar,
              ),
            );
          },
          child: const Text('Save'),
        ),
      ],
    );
  }
}
