import 'package:material_ui/material_ui.dart';

import '../contracts/app_keys.dart';
import '../contracts/models.dart';
import '../state/tab_manager.dart';

class NewTabPage extends StatefulWidget {
  const NewTabPage({
    super.key,
    required this.profileName,
    this.isIncognito = false,
    required this.settings,
    this.shortcuts = const <BookmarkItem>[],
    required this.onNavigate,
  });

  final String profileName;
  final bool isIncognito;
  final AppSettings settings;
  final List<BookmarkItem> shortcuts;
  final ValueChanged<String> onNavigate;

  @override
  State<NewTabPage> createState() => _NewTabPageState();
}

class _NewTabPageState extends State<NewTabPage> {
  final TextEditingController _searchController = TextEditingController();

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _submitSearch() {
    final query = _searchController.text.trim();
    if (query.isEmpty) return;
    final resolution = TabManager.resolveOmniboxInput(
      query,
      searchEngineUrl: widget.settings.defaultSearchEngineUrl,
    );
    widget.onNavigate(resolution.resolvedUrl);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final visibleShortcuts = widget.shortcuts.take(8).toList(growable: false);

    return Scaffold(
      key: AppKeys.newTabPage,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: <Widget>[
                      CircleAvatar(
                        radius: 24,
                        backgroundColor: widget.isIncognito
                            ? theme.colorScheme.surfaceContainerHighest
                            : theme.colorScheme.primaryContainer,
                        child: Icon(
                          widget.isIncognito ? Icons.shield : Icons.public,
                          color: widget.isIncognito
                              ? theme.colorScheme.onSurface
                              : theme.colorScheme.onPrimaryContainer,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Flexible(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              widget.isIncognito
                                  ? 'Rogue Browser Incognito'
                                  : 'Rogue Browser',
                              style: theme.textTheme.headlineSmall,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            Text(
                              widget.isIncognito
                                  ? 'Browsing history is not saved'
                                  : 'Profile: ${widget.profileName} • ${widget.settings.defaultSearchEngineName}',
                              style: theme.textTheme.bodySmall,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 24),
                  TextField(
                    key: AppKeys.newTabSearchField,
                    controller: _searchController,
                    textInputAction: TextInputAction.search,
                    onSubmitted: (_) => _submitSearch(),
                    decoration: InputDecoration(
                      hintText:
                          'Search ${widget.settings.defaultSearchEngineName} or type a URL',
                      prefixIcon: const Icon(Icons.search),
                      suffixIcon: IconButton(
                        tooltip: 'Go',
                        icon: const Icon(Icons.arrow_forward),
                        onPressed: _submitSearch,
                      ),
                      border: const OutlineInputBorder(
                        borderRadius: BorderRadius.all(Radius.circular(28)),
                      ),
                    ),
                  ),
                  if (visibleShortcuts.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 24),
                    Text(
                      'Bookmarks',
                      style: theme.textTheme.titleSmall,
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: <Widget>[
                        for (final item in visibleShortcuts)
                          ActionChip(
                            avatar: const Icon(Icons.bookmark, size: 18),
                            label: Text(
                              item.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            onPressed: () => widget.onNavigate(item.url),
                          ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 24),
                  Text(
                    'Quick navigation',
                    style: theme.textTheme.titleSmall,
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: <Widget>[
                      ActionChip(
                        avatar: const Icon(Icons.bookmarks, size: 18),
                        label: const Text('Bookmarks'),
                        onPressed: () => widget.onNavigate(RbRoutes.bookmarks),
                      ),
                      ActionChip(
                        avatar: const Icon(Icons.history, size: 18),
                        label: const Text('History'),
                        onPressed: () => widget.onNavigate(RbRoutes.history),
                      ),
                      ActionChip(
                        avatar: const Icon(Icons.download, size: 18),
                        label: const Text('Downloads'),
                        onPressed: () => widget.onNavigate(RbRoutes.downloads),
                      ),
                      ActionChip(
                        avatar: const Icon(Icons.extension, size: 18),
                        label: const Text('Extensions'),
                        onPressed: () => widget.onNavigate(RbRoutes.extensions),
                      ),
                      ActionChip(
                        avatar: const Icon(Icons.apps, size: 18),
                        label: const Text('Apps'),
                        onPressed: () => widget.onNavigate(RbRoutes.apps),
                      ),
                      ActionChip(
                        avatar: const Icon(Icons.settings, size: 18),
                        label: const Text('Settings'),
                        onPressed: () => widget.onNavigate(RbRoutes.settings),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
