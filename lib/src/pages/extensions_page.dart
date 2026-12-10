import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../contracts/app_keys.dart';
import '../contracts/extension_port.dart';
import '../contracts/models.dart';
import '../extensions/cws_store_api.dart';
import '../extensions/extension_error_log.dart';
import '../extensions/extension_service.dart';
import '../ui/extension_icon.dart';

/// chrome://extensions, laid out as Chromium's: a toolbar (title, search,
/// Developer mode), a sidebar (My extensions, Keyboard shortcuts, the Web
/// Store link) and the extension cards; `?id=<id>` shows an extension's
/// details and `/shortcuts` its keyboard shortcuts.
class ExtensionsPage extends StatefulWidget {
  const ExtensionsPage({
    super.key,
    required this.profileId,
    this.extensionService,
    this.subpath = '',
    this.detailsId,
    this.errorsId,
    this.errorLog,
    this.onNavigate,
    this.onOpenNewTab,
  });

  final String profileId;
  final ExtensionServicePort? extensionService;

  /// "" for the list, "/shortcuts" for keyboard shortcuts.
  final String subpath;

  /// The extension whose details to show (`?id=`).
  final String? detailsId;

  /// The extension whose errors to show (`?errors=`, Developer mode).
  final String? errorsId;

  /// Where the Errors view reads from; the service's own by default.
  final ExtensionErrorLog? errorLog;
  final ValueChanged<String>? onNavigate;
  final ValueChanged<String>? onOpenNewTab;

  /// The Web Store link in the sidebar, as Chromium builds it.
  static String webStoreSidebarUrl([String? languageTag]) {
    final hl =
        languageTag ?? ui.PlatformDispatcher.instance.locale.toLanguageTag();
    return Uri.https(
      'chromewebstore.google.com',
      '/category/extensions',
      <String, String>{'utm_source': 'ext_sidebar', 'hl': hl},
    ).toString();
  }

  @override
  State<ExtensionsPage> createState() => _ExtensionsPageState();
}

/// The blue of a selected sidebar item in Chrome's light and dark themes.
Color _selectedFill(ThemeData theme) => theme.brightness == Brightness.dark
    ? const Color(0xFF004A77)
    : const Color(0xFFD3E3FD);

Color _selectedText(ThemeData theme) => theme.brightness == Brightness.dark
    ? const Color(0xFFC2E7FF)
    : const Color(0xFF041E49);

class _ExtensionsPageState extends State<ExtensionsPage> {
  final TextEditingController _search = TextEditingController();
  String _query = '';

  ExtensionServicePort? get _service => widget.extensionService;
  bool get _devMode => _service?.developerModeFor(widget.profileId) ?? false;
  ExtensionErrorLog? get _errorLog {
    final service = _service;
    return widget.errorLog ??
        (service is ExtensionService ? service.errorLog : null);
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _navigate(String url) => widget.onNavigate?.call(url);
  void _openNewTab(String url) => widget.onOpenNewTab?.call(url);

  @override
  Widget build(BuildContext context) {
    final service = _service;
    return Scaffold(
      key: AppKeys.extensionsPage,
      body: SafeArea(
        child: StreamBuilder<List<ExtensionRecord>>(
          key: ValueKey<ExtensionServicePort?>(service),
          stream: service?.extensionsStream,
          initialData:
              service?.installedExtensions ?? const <ExtensionRecord>[],
          builder: (context, snapshot) {
            final extensions = snapshot.data ?? const <ExtensionRecord>[];
            return LayoutBuilder(
              builder: (context, constraints) {
                final wide = constraints.maxWidth >= 900;
                final body = _body(context, snapshot, extensions);
                return Column(
                  children: <Widget>[
                    _Toolbar(
                      narrow: constraints.maxWidth < 600,
                      showMenu: !wide,
                      search: _search,
                      developerMode: _devMode,
                      onSearch: (q) =>
                          setState(() => _query = q.trim().toLowerCase()),
                      onDeveloperMode: service == null
                          ? null
                          : (v) => unawaited(
                              service.setDeveloperMode(widget.profileId, v),
                            ),
                      onMenu: () => _openSidebarSheet(context),
                    ),
                    if (_devMode)
                      _DeveloperBar(onUpdate: () => _update(context)),
                    const Divider(height: 1),
                    Expanded(
                      child: wide
                          ? Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                SizedBox(
                                  width: 256,
                                  child: _sidebar(context, null),
                                ),
                                Expanded(child: body),
                              ],
                            )
                          : body,
                    ),
                  ],
                );
              },
            );
          },
        ),
      ),
    );
  }

  Future<void> _update(BuildContext context) async {
    final service = _service;
    if (service == null) return;
    try {
      await service.syncNative(widget.profileId);
    } catch (_) {
      // Shown as done anyway: nothing to report beyond the toast.
    }
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(const SnackBar(content: Text('Extensions updated')));
    }
  }

  void _openSidebarSheet(BuildContext context) {
    unawaited(
      showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        builder: (sheetContext) => SafeArea(
          child: _sidebar(sheetContext, () => Navigator.of(sheetContext).pop()),
        ),
      ),
    );
  }

  Widget _sidebar(BuildContext context, VoidCallback? onDone) {
    final theme = Theme.of(context);
    final onShortcuts = widget.subpath == '/shortcuts';
    final onList = !onShortcuts;
    Widget item(String label, IconData icon, bool selected, String route) {
      return Padding(
        padding: const EdgeInsets.only(right: 16, bottom: 4),
        child: Material(
          color: selected ? _selectedFill(theme) : Colors.transparent,
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.horizontal(right: Radius.circular(999)),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () {
              onDone?.call();
              _navigate(route);
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
              child: Row(
                children: <Widget>[
                  Icon(
                    icon,
                    size: 20,
                    color: selected ? _selectedText(theme) : null,
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Text(
                      label,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: selected ? _selectedText(theme) : null,
                        fontWeight: selected ? FontWeight.w600 : null,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return ListView(
      shrinkWrap: onDone != null,
      padding: const EdgeInsets.only(top: 8),
      children: <Widget>[
        item(
          'My extensions',
          Icons.extension_outlined,
          onList,
          RbRoutes.extensions,
        ),
        item(
          'Keyboard shortcuts',
          Icons.keyboard_outlined,
          onShortcuts,
          '${RbRoutes.extensions}/shortcuts',
        ),
        const Divider(indent: 24, endIndent: 16, height: 24),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 4, 16, 16),
          child: Text.rich(
            TextSpan(
              text: 'Discover more extensions and themes on the ',
              children: <InlineSpan>[
                WidgetSpan(
                  alignment: PlaceholderAlignment.baseline,
                  baseline: TextBaseline.alphabetic,
                  child: InkWell(
                    key: const Key('rb_ext_sidebar_webstore'),
                    onTap: () {
                      onDone?.call();
                      _openNewTab(ExtensionsPage.webStoreSidebarUrl());
                    },
                    child: Text(
                      'Chrome Web Store',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.primary,
                        decoration: TextDecoration.underline,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            style: theme.textTheme.bodySmall,
          ),
        ),
      ],
    );
  }

  Widget _body(
    BuildContext context,
    AsyncSnapshot<List<ExtensionRecord>> snapshot,
    List<ExtensionRecord> extensions,
  ) {
    if (snapshot.hasError) {
      return const Center(child: Text('Unable to load extensions.'));
    }
    final errorsId = widget.errorsId;
    final log = _errorLog;
    if (errorsId != null && errorsId.isNotEmpty && log != null) {
      final ext = extensions.where((e) => e.id == errorsId).firstOrNull;
      if (ext != null) {
        return _ErrorsView(
          key: ValueKey<String>('errors_$errorsId'),
          extension: ext,
          log: log,
          onBack: () => _navigate(RbRoutes.extensions),
        );
      }
    }
    final detailsId = widget.detailsId;
    if (detailsId != null && detailsId.isNotEmpty) {
      final ext = extensions.where((e) => e.id == detailsId).firstOrNull;
      if (ext != null) {
        return _DetailsView(
          key: ValueKey<String>('details_$detailsId'),
          extension: ext,
          profileId: widget.profileId,
          service: _service,
          developerMode: _devMode,
          onBack: () => _navigate(RbRoutes.extensions),
          onOpenNewTab: _openNewTab,
        );
      }
    }
    if (widget.subpath == '/shortcuts') {
      return _ShortcutsView(
        extensions: _filtered(extensions),
        service: _service,
      );
    }
    return _listView(context, extensions);
  }

  List<ExtensionRecord> _filtered(List<ExtensionRecord> extensions) {
    if (_query.isEmpty) return extensions;
    return extensions
        .where(
          (e) =>
              e.name.toLowerCase().contains(_query) ||
              e.description.toLowerCase().contains(_query),
        )
        .toList(growable: false);
  }

  Widget _listView(BuildContext context, List<ExtensionRecord> extensions) {
    final theme = Theme.of(context);
    final service = _service;
    final shown = _filtered(extensions);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: Text('All extensions', style: theme.textTheme.titleMedium),
            ),
            Flexible(
              child: Text(
                'Pin new extensions to toolbar',
                textAlign: TextAlign.end,
                style: theme.textTheme.bodyMedium,
              ),
            ),
            Switch(
              key: const Key('rb_ext_pin_new_switch'),
              value: service?.pinNewExtensionsFor(widget.profileId) ?? true,
              onChanged: service == null
                  ? null
                  : (v) => unawaited(
                      service.setPinNewExtensions(widget.profileId, v),
                    ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (extensions.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 48),
            child: Center(
              child: Text.rich(
                TextSpan(
                  text: 'Find extensions and themes in the ',
                  children: <InlineSpan>[
                    WidgetSpan(
                      alignment: PlaceholderAlignment.baseline,
                      baseline: TextBaseline.alphabetic,
                      child: InkWell(
                        onTap: () =>
                            _openNewTab(ExtensionsPage.webStoreSidebarUrl()),
                        child: Text(
                          'Chrome Web Store',
                          style: TextStyle(
                            color: theme.colorScheme.primary,
                            decoration: TextDecoration.underline,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                textAlign: TextAlign.center,
              ),
            ),
          )
        else if (shown.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 48),
            child: Center(child: Text('No search results found')),
          )
        else
          LayoutBuilder(
            builder: (context, constraints) {
              const gap = 12.0;
              final columns = (constraints.maxWidth / 380).floor().clamp(1, 3);
              final width =
                  (constraints.maxWidth - gap * (columns - 1)) / columns;
              return Wrap(
                spacing: gap,
                runSpacing: gap,
                children: <Widget>[
                  for (final ext in shown)
                    SizedBox(
                      width: width,
                      child: _ExtensionCard(
                        key: ValueKey<String>('${widget.profileId}_${ext.id}'),
                        extension: ext,
                        profileId: widget.profileId,
                        service: service,
                        developerMode: _devMode,
                        errorLog: _errorLog,
                        onDetails: () =>
                            _navigate('${RbRoutes.extensions}?id=${ext.id}'),
                        onErrors: () => _navigate(
                          '${RbRoutes.extensions}?errors=${ext.id}',
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
      ],
    );
  }
}

class _Toolbar extends StatelessWidget {
  const _Toolbar({
    required this.narrow,
    required this.showMenu,
    required this.search,
    required this.developerMode,
    required this.onSearch,
    required this.onDeveloperMode,
    required this.onMenu,
  });

  final bool narrow;
  final bool showMenu;
  final TextEditingController search;
  final bool developerMode;
  final ValueChanged<String> onSearch;
  final ValueChanged<bool>? onDeveloperMode;
  final VoidCallback onMenu;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final title = Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        if (showMenu)
          IconButton(
            key: const Key('rb_ext_sidebar_menu'),
            tooltip: 'Main menu',
            icon: const Icon(Icons.menu),
            onPressed: onMenu,
          ),
        Padding(
          padding: EdgeInsets.only(left: showMenu ? 0 : 12, right: 12),
          child: Image.asset(
            'assets/app_icon.png',
            width: 28,
            height: 28,
            errorBuilder: (_, _, _) => const Icon(Icons.public, size: 28),
          ),
        ),
        Flexible(
          child: Text(
            'Extensions',
            style: theme.textTheme.titleLarge,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
    final searchField = ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 560),
      child: SizedBox(
        height: 40,
        child: TextField(
          key: const Key('rb_ext_search'),
          controller: search,
          onChanged: onSearch,
          textAlignVertical: TextAlignVertical.center,
          decoration: InputDecoration(
            hintText: 'Search extensions',
            prefixIcon: const Icon(Icons.search, size: 20),
            filled: true,
            isDense: true,
            contentPadding: EdgeInsets.zero,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(999),
              borderSide: BorderSide.none,
            ),
          ),
        ),
      ),
    );
    final devMode = Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Flexible(
          child: Text(
            'Developer mode',
            style: theme.textTheme.bodyMedium,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        const SizedBox(width: 8),
        Switch(
          key: const Key('rb_ext_developer_mode'),
          value: developerMode,
          onChanged: onDeveloperMode,
        ),
      ],
    );
    if (narrow) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(4, 4, 8, 8),
        child: Column(
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(child: title),
                Flexible(child: devMode),
              ],
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: searchField,
            ),
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Align(alignment: Alignment.centerLeft, child: title),
          ),
          Expanded(flex: 2, child: Center(child: searchField)),
          Expanded(
            child: Align(alignment: Alignment.centerRight, child: devMode),
          ),
        ],
      ),
    );
  }
}

class _DeveloperBar extends StatelessWidget {
  const _DeveloperBar({required this.onUpdate});

  final VoidCallback onUpdate;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Align(
        alignment: Alignment.centerLeft,
        child: OutlinedButton(
          key: const Key('rb_ext_update'),
          onPressed: onUpdate,
          child: const Text('Update'),
        ),
      ),
    );
  }
}

/// Chrome's uninstall confirmation. True if the user chose Remove.
Future<bool> confirmRemoveExtension(
  BuildContext context,
  ExtensionRecord ext,
) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      icon: ExtensionIcon(extension: ext, size: 32),
      title: Text('Remove "${ext.name}"?'),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('rb_ext_remove_confirm'),
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: const Text('Remove'),
        ),
      ],
    ),
  );
  return result ?? false;
}

class _ExtensionCard extends StatefulWidget {
  const _ExtensionCard({
    super.key,
    required this.extension,
    required this.profileId,
    required this.service,
    required this.developerMode,
    required this.onDetails,
    this.errorLog,
    this.onErrors,
  });

  final ExtensionRecord extension;
  final String profileId;
  final ExtensionServicePort? service;
  final bool developerMode;
  final VoidCallback onDetails;
  final ExtensionErrorLog? errorLog;
  final VoidCallback? onErrors;

  @override
  State<_ExtensionCard> createState() => _ExtensionCardState();
}

class _ExtensionCardState extends State<_ExtensionCard> {
  bool _isRemoving = false;

  Future<void> _remove() async {
    final service = widget.service;
    if (service == null || _isRemoving) return;
    setState(() => _isRemoving = true);
    try {
      if (await confirmRemoveExtension(context, widget.extension)) {
        await service.uninstall(widget.extension.id);
      }
    } catch (_) {
      // The card stays if removal failed.
    } finally {
      if (mounted) setState(() => _isRemoving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ext = widget.extension;
    final service = widget.service;
    return Card.outlined(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 8, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                ExtensionIcon(extension: ext, size: 36),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text.rich(
                        TextSpan(
                          text: ext.name,
                          style: theme.textTheme.titleSmall,
                          children: <InlineSpan>[
                            if (widget.developerMode)
                              TextSpan(
                                text: '  ${ext.version}',
                                style: theme.textTheme.bodySmall,
                              ),
                          ],
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (ext.description.isNotEmpty) ...<Widget>[
                        const SizedBox(height: 4),
                        Text(
                          ext.description,
                          style: theme.textTheme.bodySmall,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                      if (widget.developerMode) ...<Widget>[
                        const SizedBox(height: 4),
                        SelectableText(
                          'ID: ${ext.id}',
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: <Widget>[
                Expanded(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: <Widget>[
                      OutlinedButton(
                        key: Key('rb_ext_details_${ext.id}'),
                        onPressed: widget.onDetails,
                        child: const Text('Details'),
                      ),
                      OutlinedButton(
                        key: Key('rb_ext_remove_${ext.id}'),
                        onPressed: (service == null || _isRemoving)
                            ? null
                            : _remove,
                        child: const Text('Remove'),
                      ),
                      // Chrome's Developer-mode "Errors", once there are any.
                      if (widget.developerMode && widget.errorLog != null)
                        ListenableBuilder(
                          listenable: widget.errorLog!,
                          builder: (context, _) =>
                              widget.errorLog!.errorsFor(ext.id).isEmpty
                              ? const SizedBox.shrink()
                              : OutlinedButton(
                                  key: Key('rb_ext_errors_${ext.id}'),
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: theme.colorScheme.error,
                                  ),
                                  onPressed: widget.onErrors,
                                  child: const Text('Errors'),
                                ),
                        ),
                    ],
                  ),
                ),
                Switch(
                  key: Key('rb_ext_enabled_${ext.id}'),
                  value: ext.isEnabledFor(widget.profileId),
                  onChanged: service == null
                      ? null
                      : (v) => unawaited(
                          service
                              .setEnabled(
                                extensionId: ext.id,
                                profileId: widget.profileId,
                                enabled: v,
                              )
                              .catchError((Object _) {}),
                        ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// The extension's manifest as the browser loaded it (localized), or as
/// packaged.
Map<String, dynamic> _manifestOf(
  ExtensionServicePort? service,
  ExtensionRecord ext,
) {
  if (service is ExtensionService) {
    final m = service.manifestFor(ext.id);
    if (m != null) return m.rawJson;
  }
  try {
    final decoded = jsonDecode(
      File('${ext.installPath}/manifest.json').readAsStringSync(),
    );
    if (decoded is Map<String, dynamic>) return decoded;
  } catch (_) {
    // No manifest to read.
  }
  return const <String, dynamic>{};
}

/// Chrome's size format for the details page.
String formatExtensionSize(int bytes) {
  const mb = 1024 * 1024;
  if (bytes < mb) return '< 1 MB';
  return '${(bytes / mb).toStringAsFixed(1)} MB';
}

Future<int> _sizeOnDisk(String path) async {
  var total = 0;
  try {
    await for (final entity in Directory(
      path,
    ).list(recursive: true, followLinks: false)) {
      if (entity is File) total += await entity.length();
    }
  } catch (_) {
    // Partial size is fine.
  }
  return total;
}

class _DetailsView extends StatelessWidget {
  const _DetailsView({
    super.key,
    required this.extension,
    required this.profileId,
    required this.service,
    required this.developerMode,
    required this.onBack,
    required this.onOpenNewTab,
  });

  final ExtensionRecord extension;
  final String profileId;
  final ExtensionServicePort? service;
  final bool developerMode;
  final VoidCallback onBack;
  final ValueChanged<String> onOpenNewTab;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ext = extension;
    final svc = service;
    final manifest = _manifestOf(svc, ext);
    final enabled = ext.isEnabledFor(profileId);
    final options = manifest['options_ui'] is Map
        ? (manifest['options_ui'] as Map)['page']
        : manifest['options_page'];
    final homepage = manifest['homepage_url'];
    final permissions = svc is ExtensionService
        ? svc.effectivePermissionsFor(ext, profileId)
        : ext.permissions;
    final warnings = CwsStoreApi.warningsFor(
      permissions: permissions,
      hostPatterns: const <String>[],
    );

    Widget section(String label, Widget child) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(label, style: theme.textTheme.titleSmall),
          const SizedBox(height: 4),
          DefaultTextStyle.merge(
            style: theme.textTheme.bodyMedium,
            child: child,
          ),
        ],
      ),
    );
    Widget link(String label, String url, Key key) => ListTile(
      key: key,
      title: Text(label),
      trailing: const Icon(Icons.open_in_new, size: 20),
      onTap: () => onOpenNewTab(url),
    );

    return ListView(
      key: const Key('rb_ext_details'),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: <Widget>[
        Row(
          children: <Widget>[
            IconButton(
              key: const Key('rb_ext_details_back'),
              tooltip: 'Back',
              icon: const Icon(Icons.arrow_back),
              onPressed: onBack,
            ),
            const SizedBox(width: 4),
            ExtensionIcon(extension: ext, size: 32),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                ext.name,
                style: theme.textTheme.titleLarge,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            Text(enabled ? 'On' : 'Off'),
            const SizedBox(width: 8),
            Switch(
              key: const Key('rb_ext_details_enabled'),
              value: enabled,
              onChanged: svc == null
                  ? null
                  : (v) => unawaited(
                      svc
                          .setEnabled(
                            extensionId: ext.id,
                            profileId: profileId,
                            enabled: v,
                          )
                          .catchError((Object _) {}),
                    ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Card.outlined(
          margin: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              section(
                'Description',
                Text(ext.description.isEmpty ? '—' : ext.description),
              ),
              const Divider(height: 1),
              section('Version', Text(ext.version)),
              const Divider(height: 1),
              section(
                'Size',
                FutureBuilder<int>(
                  future: _sizeOnDisk(ext.installPath),
                  builder: (context, snap) => Text(
                    snap.hasData ? formatExtensionSize(snap.data!) : '…',
                  ),
                ),
              ),
              if (developerMode) ...<Widget>[
                const Divider(height: 1),
                section('ID', SelectableText(ext.id)),
              ],
              const Divider(height: 1),
              section(
                'Permissions',
                warnings.isEmpty
                    ? const Text(
                        'This extension requires no special permissions',
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          for (final w in warnings)
                            Padding(
                              padding: const EdgeInsets.only(top: 2),
                              child: Text('• $w'),
                            ),
                        ],
                      ),
              ),
              const Divider(height: 1),
              section(
                'Site access',
                _SiteAccessEditor(
                  extension: ext,
                  profileId: profileId,
                  service: svc,
                ),
              ),
              const Divider(height: 1),
              SwitchListTile(
                key: const Key('rb_ext_details_pin'),
                title: const Text('Pin to toolbar'),
                value: ext.isPinnedFor(profileId),
                onChanged: svc == null
                    ? null
                    : (v) => unawaited(
                        svc
                            .setPinned(
                              extensionId: ext.id,
                              profileId: profileId,
                              pinned: v,
                            )
                            .catchError((Object _) {}),
                      ),
              ),
              if (options is String && options.isNotEmpty) ...<Widget>[
                const Divider(height: 1),
                link(
                  'Extension options',
                  svc?.resolveExtensionAssetUrl(ext.id, options) ??
                      'chrome-extension://${ext.id}/$options',
                  const Key('rb_ext_details_options'),
                ),
              ],
              if (homepage is String && homepage.isNotEmpty) ...<Widget>[
                const Divider(height: 1),
                link(
                  'Open extension website',
                  homepage,
                  const Key('rb_ext_details_website'),
                ),
              ],
              const Divider(height: 1),
              link(
                'View in Chrome Web Store',
                'https://chromewebstore.google.com/detail/${ext.id}',
                const Key('rb_ext_details_webstore'),
              ),
              const Divider(height: 1),
              section('Source', const Text('Chrome Web Store')),
              const Divider(height: 1),
              ListTile(
                key: const Key('rb_ext_details_remove'),
                title: const Text('Remove extension'),
                trailing: const Icon(Icons.chevron_right),
                enabled: svc != null,
                onTap: () async {
                  if (svc == null) return;
                  if (!await confirmRemoveExtension(context, ext)) return;
                  try {
                    await svc.uninstall(ext.id);
                  } catch (_) {
                    return;
                  }
                  onBack();
                },
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _SiteAccessEditor extends StatelessWidget {
  const _SiteAccessEditor({
    required this.extension,
    required this.profileId,
    required this.service,
  });

  final ExtensionRecord extension;
  final String profileId;
  final ExtensionServicePort? service;

  static String _label(SiteAccess a) => switch (a) {
    SiteAccess.onClick => 'On click',
    SiteAccess.onSpecificSites => 'On specific sites',
    SiteAccess.onAllSites => 'On all sites',
  };

  Future<void> _set(SiteAccess access, {List<String>? sites}) async {
    try {
      await service?.setSiteAccess(
        extensionId: extension.id,
        profileId: profileId,
        access: access,
        allowedSites: sites,
      );
    } catch (_) {
      // Unchanged on failure.
    }
  }

  /// "https://sarah-rogue.me" or "sarah-rogue.me" → "https://sarah-rogue.me/*".
  static String? patternForSite(String input) {
    var text = input.trim();
    if (text.isEmpty) return null;
    if (!text.contains('://')) text = 'https://$text';
    final uri = Uri.tryParse(text);
    if (uri == null || uri.host.isEmpty) return null;
    if (uri.scheme != 'http' && uri.scheme != 'https' && uri.scheme != '*') {
      return null;
    }
    final port = uri.hasPort ? ':${uri.port}' : '';
    return '${uri.scheme}://${uri.host}$port/*';
  }

  Future<void> _addSite(BuildContext context, List<String> current) async {
    final site = await showDialog<String>(
      context: context,
      builder: (_) => const _AddSiteDialog(),
    );
    final pattern = site == null ? null : patternForSite(site);
    if (pattern == null || current.contains(pattern)) return;
    await _set(
      SiteAccess.onSpecificSites,
      sites: <String>[...current, pattern],
    );
  }

  @override
  Widget build(BuildContext context) {
    final ext = extension;
    if (ext.requestedHostPatterns.isEmpty) {
      return const Text('This extension has no additional site access');
    }
    final access = ext.siteAccessFor(profileId);
    final sites = ext.allowedSitesFor(profileId);
    final options = <SiteAccess>[
      SiteAccess.onClick,
      SiteAccess.onSpecificSites,
      if (ext.requestsAllSites) SiteAccess.onAllSites,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        const Text(
          'Allow this extension to read and change all your data on websites you visit:',
        ),
        const SizedBox(height: 8),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 320),
          child: DropdownButton<SiteAccess>(
            key: const Key('rb_ext_site_access'),
            isExpanded: true,
            value: options.contains(access)
                ? access
                : SiteAccess.onSpecificSites,
            onChanged: service == null
                ? null
                : (a) {
                    if (a == null || a == access) return;
                    // With no sites listed yet, Chrome asks for one first.
                    if (a == SiteAccess.onSpecificSites && sites.isEmpty) {
                      unawaited(_addSite(context, sites));
                    } else {
                      unawaited(_set(a));
                    }
                  },
            items: <DropdownMenuItem<SiteAccess>>[
              for (final o in options)
                DropdownMenuItem<SiteAccess>(
                  value: o,
                  child: Text(_label(o), overflow: TextOverflow.ellipsis),
                ),
            ],
          ),
        ),
        if (access == SiteAccess.onSpecificSites) ...<Widget>[
          const SizedBox(height: 8),
          Text('Allowed sites', style: Theme.of(context).textTheme.labelLarge),
          for (final site in sites)
            Row(
              children: <Widget>[
                Expanded(child: Text(site)),
                IconButton(
                  tooltip: 'Remove',
                  icon: const Icon(Icons.close, size: 18),
                  onPressed: service == null
                      ? null
                      : () => unawaited(
                          _set(
                            SiteAccess.onSpecificSites,
                            sites: sites.where((s) => s != site).toList(),
                          ),
                        ),
                ),
              ],
            ),
          TextButton.icon(
            key: const Key('rb_ext_add_site'),
            icon: const Icon(Icons.add, size: 18),
            label: const Text('Add a new page'),
            onPressed: service == null ? null : () => _addSite(context, sites),
          ),
        ],
      ],
    );
  }
}

/// Chrome's "Add a site" dialog for an extension's allowed sites.
class _AddSiteDialog extends StatefulWidget {
  const _AddSiteDialog();

  @override
  State<_AddSiteDialog> createState() => _AddSiteDialogState();
}

class _AddSiteDialogState extends State<_AddSiteDialog> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Add a site'),
      content: TextField(
        key: const Key('rb_ext_add_site_field'),
        controller: _controller,
        autofocus: true,
        decoration: const InputDecoration(
          labelText: 'Site',
          hintText: 'https://www.sarah-rogue.me',
        ),
        onSubmitted: (v) => Navigator.of(context).pop(v),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('rb_ext_add_site_confirm'),
          onPressed: () => Navigator.of(context).pop(_controller.text),
          child: const Text('Add'),
        ),
      ],
    );
  }
}

class _ShortcutsView extends StatelessWidget {
  const _ShortcutsView({required this.extensions, required this.service});

  final List<ExtensionRecord> extensions;
  final ExtensionServicePort? service;

  static String _shortcutOf(Object? command) {
    if (command is! Map) return 'Not set';
    final key = command['suggested_key'];
    if (key is String) return key;
    if (key is Map) {
      final k = key['linux'] ?? key['default'] ?? key['windows'];
      if (k is String) return k;
    }
    return 'Not set';
  }

  static String _descriptionOf(String name, Object? command) {
    if (name == '_execute_action' || name == '_execute_browser_action') {
      return 'Activate the extension';
    }
    if (command is Map && command['description'] is String) {
      return command['description'] as String;
    }
    return name;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final withCommands = <(ExtensionRecord, Map<String, dynamic>)>[];
    for (final ext in extensions) {
      final commands = _manifestOf(service, ext)['commands'];
      if (commands is Map<String, dynamic> && commands.isNotEmpty) {
        withCommands.add((ext, commands));
      }
    }
    return ListView(
      key: const Key('rb_ext_shortcuts'),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
      children: <Widget>[
        Text('Keyboard shortcuts', style: theme.textTheme.titleMedium),
        const SizedBox(height: 12),
        if (withCommands.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 48),
            child: Center(
              child: Text("Extensions you've installed don't have shortcuts"),
            ),
          )
        else
          for (final (ext, commands) in withCommands)
            Card.outlined(
              margin: const EdgeInsets.only(bottom: 12),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        ExtensionIcon(extension: ext, size: 24),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            ext.name,
                            style: theme.textTheme.titleSmall,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    for (final entry in commands.entries)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Row(
                          children: <Widget>[
                            Expanded(
                              child: Text(
                                _descriptionOf(entry.key, entry.value),
                              ),
                            ),
                            Text(
                              _shortcutOf(entry.value),
                              style: theme.textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
      ],
    );
  }
}

/// Chrome's Errors page for one extension (Developer mode): what its
/// service worker reported, newest first, and "Clear all".
class _ErrorsView extends StatelessWidget {
  const _ErrorsView({
    super.key,
    required this.extension,
    required this.log,
    required this.onBack,
  });

  final ExtensionRecord extension;
  final ExtensionErrorLog log;
  final VoidCallback onBack;

  static String _context(String url) =>
      url.endsWith('/_generated_background_page.html') ? 'service worker' : url;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: log,
      builder: (context, _) {
        final errors = log.errorsFor(extension.id).reversed.toList();
        return ListView(
          key: const Key('rb_ext_errors'),
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: <Widget>[
            Row(
              children: <Widget>[
                IconButton(
                  key: const Key('rb_ext_errors_back'),
                  tooltip: 'Back',
                  icon: const Icon(Icons.arrow_back),
                  onPressed: onBack,
                ),
                const SizedBox(width: 8),
                ExtensionIcon(extension: extension, size: 24),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    extension.name,
                    style: theme.textTheme.titleMedium,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                TextButton(
                  key: const Key('rb_ext_errors_clear'),
                  onPressed: errors.isEmpty
                      ? null
                      : () => log.clear(extension.id),
                  child: const Text('Clear all'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Card.outlined(
              margin: EdgeInsets.zero,
              child: errors.isEmpty
                  ? const Padding(
                      padding: EdgeInsets.all(20),
                      child: Text('No errors'),
                    )
                  : Column(
                      children: <Widget>[
                        for (var i = 0; i < errors.length; i++) ...<Widget>[
                          if (i > 0) const Divider(height: 1),
                          ListTile(
                            leading: Icon(
                              Icons.error_outline,
                              color: theme.colorScheme.error,
                            ),
                            title: SelectableText(errors[i].message),
                            subtitle: SelectableText(
                              'Context: ${_context(errors[i].context)}'
                              '${errors[i].source.isEmpty ? '' : '\n${errors[i].source}:${errors[i].line}'}',
                            ),
                          ),
                        ],
                      ],
                    ),
            ),
          ],
        );
      },
    );
  }
}
