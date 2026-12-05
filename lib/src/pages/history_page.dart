import 'package:material_ui/material_ui.dart';

import '../contracts/app_keys.dart';
import '../contracts/models.dart';

class HistoryPage extends StatefulWidget {
  const HistoryPage({
    super.key,
    required this.entries,
    required this.onOpenUrl,
    required this.onDeleteEntry,
    required this.onClearHistory,
  });

  final List<HistoryEntry> entries;
  final ValueChanged<String> onOpenUrl;
  final ValueChanged<String> onDeleteEntry;
  final VoidCallback onClearHistory;

  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final needle = _query.trim().toLowerCase();
    final filtered = widget.entries
        .where(
          (entry) =>
              needle.isEmpty ||
              entry.title.toLowerCase().contains(needle) ||
              entry.url.toLowerCase().contains(needle),
        )
        .toList(growable: false);

    return Scaffold(
      key: AppKeys.historyPage,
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
                        Text('History', style: theme.textTheme.headlineSmall),
                        OutlinedButton.icon(
                          icon: const Icon(Icons.delete_sweep),
                          label: const Text('Clear history'),
                          onPressed: widget.entries.isEmpty
                              ? null
                              : widget.onClearHistory,
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      decoration: const InputDecoration(
                        hintText: 'Search history',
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
                      widget.entries.isEmpty
                          ? 'No history entries'
                          : 'No matching history entries',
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
                    final entry = filtered[index];
                    return ListTile(
                      leading: const Icon(Icons.history),
                      title: Text(
                        entry.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        '${entry.url} • Visits: ${entry.visitCount}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      onTap: () => widget.onOpenUrl(entry.url),
                      trailing: IconButton(
                        tooltip: 'Delete entry',
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () => widget.onDeleteEntry(entry.id),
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
