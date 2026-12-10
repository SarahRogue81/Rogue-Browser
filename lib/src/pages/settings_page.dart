import 'package:material_ui/material_ui.dart';

import '../contracts/app_keys.dart';
import '../contracts/download_port.dart';
import '../contracts/models.dart';
import '../routing/internal_url_router.dart';
import '../state/profile_repository.dart';
import '../ui/rogue_logo.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({
    super.key,
    required this.settings,
    required this.onUpdateSettings,
    this.initialSection = SettingsSection.downloads,
    this.onSectionChanged,
    this.downloadPort,
    this.onClearHistory,
    this.currentPages,
    this.appVersion = '1.0.0',
  });

  final AppSettings settings;
  final ValueChanged<AppSettings> onUpdateSettings;
  final SettingsSection initialSection;
  final ValueChanged<SettingsSection>? onSectionChanged;
  final DownloadPlatformPort? downloadPort;
  final VoidCallback? onClearHistory;

  /// The pages open in the profile's tabs, for "Use current pages".
  final List<String> Function()? currentPages;
  final String appVersion;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  static const String _invalidCustomSearchUrlMessage =
      'Enter a valid http:// or https:// URL template';

  static final RegExp _unicodeWhitespaceRegex = RegExp(r'\s', unicode: true);
  static final RegExp _invisibleOrControlRegex = RegExp(
    r'[\x00-\x1F\x7F\u0085\u180E\u200B-\u200D\u2060\uFEFF\u00AD]',
  );
  static final RegExp _portDigitsRegex = RegExp(r'^\d{1,5}$');
  static final RegExp _ipv4HostRegex = RegExp(
    r'^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$',
  );
  static final RegExp _dnsLabelRegex = RegExp(
    r'^[a-zA-Z0-9](?:[a-zA-Z0-9-]*[a-zA-Z0-9])?$',
  );
  static final RegExp _tldRegex = RegExp(
    r'^(?:[a-zA-Z]{2,}|xn--[a-zA-Z0-9-]{2,})$',
  );

  late SettingsSection _section;
  late AppSettings _draftSettings;
  late TextEditingController _customSearchController;
  String? _customSearchError;
  bool _isPickingDownloadLocation = false;

  @override
  void initState() {
    super.initState();
    _section = widget.initialSection;
    _draftSettings = widget.settings;
    _customSearchController = TextEditingController(
      text: widget.settings.defaultSearchEngineUrl,
    );
  }

  @override
  void didUpdateWidget(covariant SettingsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialSection != oldWidget.initialSection) {
      _section = widget.initialSection;
    }
    if (widget.settings != oldWidget.settings) {
      final searchUrlChangedExternally =
          widget.settings.defaultSearchEngineUrl !=
              oldWidget.settings.defaultSearchEngineUrl &&
          widget.settings.defaultSearchEngineUrl !=
              _draftSettings.defaultSearchEngineUrl;
      _draftSettings = widget.settings;
      if (searchUrlChangedExternally &&
          _customSearchController.text.trim() !=
              widget.settings.defaultSearchEngineUrl) {
        _customSearchController.text = widget.settings.defaultSearchEngineUrl;
        _customSearchError = null;
      }
    }
  }

  @override
  void dispose() {
    _customSearchController.dispose();
    super.dispose();
  }

  void _updateSettings(AppSettings Function(AppSettings current) transform) {
    final next = transform(_draftSettings);
    setState(() {
      _draftSettings = next;
    });
    widget.onUpdateSettings(next);
  }

  void _selectSection(SettingsSection section) {
    if (_section != section) {
      setState(() {
        _section = section;
      });
    }
    widget.onSectionChanged?.call(section);
  }

  Future<void> _handleChangeDownloadLocation() async {
    final port = widget.downloadPort;
    if (port == null || _isPickingDownloadLocation) return;
    setState(() {
      _isPickingDownloadLocation = true;
    });
    try {
      final selection = await port.pickDownloadTreeUri();
      if (!mounted || selection == null) return;
      _updateSettings(
        (current) => current.copyWith(
          downloadTreeUri: selection.treeUri,
          downloadDisplayPath: selection.displayName,
        ),
      );
    } catch (_) {
      // Ignore native picker failures and restore button state cleanly.
    } finally {
      if (mounted) {
        setState(() {
          _isPickingDownloadLocation = false;
        });
      }
    }
  }

  bool _isValidCustomSearchUrl(String candidate) {
    if (candidate.isEmpty ||
        _unicodeWhitespaceRegex.hasMatch(candidate) ||
        _invisibleOrControlRegex.hasMatch(candidate)) {
      return false;
    }

    final schemeSep = candidate.indexOf('://');
    if (schemeSep <= 0) return false;
    final rawScheme = candidate.substring(0, schemeSep).toLowerCase();
    if (rawScheme != 'http' && rawScheme != 'https') return false;

    final afterScheme = candidate.substring(schemeSep + 3);
    var authorityEnd = afterScheme.length;
    for (final delimiter in const <String>['/', '?', '#']) {
      final idx = afterScheme.indexOf(delimiter);
      if (idx >= 0 && idx < authorityEnd) {
        authorityEnd = idx;
      }
    }
    final authority = afterScheme.substring(0, authorityEnd);
    if (authority.isEmpty) return false;

    final atIdx = authority.lastIndexOf('@');
    final hostPort = atIdx >= 0 ? authority.substring(atIdx + 1) : authority;
    if (hostPort.isEmpty) return false;

    if (hostPort.startsWith('[')) {
      final closeIdx = hostPort.indexOf(']');
      if (closeIdx <= 1) return false;
      final afterBracket = hostPort.substring(closeIdx + 1);
      if (afterBracket.isNotEmpty) {
        if (!afterBracket.startsWith(':')) return false;
        final rawPort = afterBracket.substring(1);
        if (!_isValidPortString(rawPort)) return false;
      }
    } else {
      if (hostPort.contains('[') || hostPort.contains(']')) return false;
      final firstColon = hostPort.indexOf(':');
      if (firstColon >= 0) {
        if (firstColon != hostPort.lastIndexOf(':')) return false;
        final rawHost = hostPort.substring(0, firstColon);
        final rawPort = hostPort.substring(firstColon + 1);
        if (rawHost.isEmpty || !_isValidPortString(rawPort)) return false;
      }
    }

    final uri = Uri.tryParse(candidate);
    if (uri == null) return false;
    final scheme = uri.scheme.toLowerCase();
    if ((scheme != 'http' && scheme != 'https') || uri.host.isEmpty) {
      return false;
    }
    if (uri.hasPort && (uri.port < 1 || uri.port > 65535)) {
      return false;
    }

    final host = uri.host;
    if (host.contains('%')) return false;

    if (host.contains(':')) {
      try {
        Uri.parseIPv6Address(host);
        return true;
      } on FormatException {
        return false;
      }
    }

    if (host.toLowerCase() == 'localhost') {
      return true;
    }

    final ipv4Match = _ipv4HostRegex.firstMatch(host);
    if (ipv4Match != null) {
      for (var i = 1; i <= 4; i++) {
        final octet = int.tryParse(ipv4Match.group(i)!);
        if (octet == null || octet < 0 || octet > 255) {
          return false;
        }
      }
      return true;
    }

    final labels = host.split('.');
    if (labels.length < 2) return false;
    for (final label in labels) {
      if (!_dnsLabelRegex.hasMatch(label)) {
        return false;
      }
    }
    return _tldRegex.hasMatch(labels.last);
  }

  bool _isValidPortString(String rawPort) {
    if (!_portDigitsRegex.hasMatch(rawPort)) return false;
    final port = int.tryParse(rawPort);
    return port != null && port >= 1 && port <= 65535;
  }

  void _applyCustomSearchUrl(String rawValue) {
    final trimmed = rawValue.trim();
    if (!_isValidCustomSearchUrl(trimmed)) {
      setState(() {
        _customSearchError = _invalidCustomSearchUrlMessage;
      });
      return;
    }
    if (_customSearchError != null) {
      setState(() {
        _customSearchError = null;
      });
    }
    _updateSettings(
      (current) => current.copyWith(
        defaultSearchEngineName: 'Custom',
        defaultSearchEngineUrl: trimmed,
      ),
    );
  }

  Key _navKeyFor(SettingsSection section) {
    switch (section) {
      case SettingsSection.downloads:
        return AppKeys.settingsNavDownloads;
      case SettingsSection.appearance:
        return AppKeys.settingsNavAppearance;
      case SettingsSection.search:
        return AppKeys.settingsNavSearch;
      case SettingsSection.startup:
        return AppKeys.settingsNavStartup;
      case SettingsSection.privacy:
        return AppKeys.settingsNavPrivacy;
      case SettingsSection.about:
        return AppKeys.settingsNavAbout;
    }
  }

  IconData _iconFor(SettingsSection section) {
    switch (section) {
      case SettingsSection.downloads:
        return Icons.download;
      case SettingsSection.appearance:
        return Icons.palette;
      case SettingsSection.search:
        return Icons.search;
      case SettingsSection.startup:
        return Icons.power_settings_new;
      case SettingsSection.privacy:
        return Icons.privacy_tip;
      case SettingsSection.about:
        return Icons.info_outline;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: AppKeys.settingsPage,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final isWide = constraints.maxWidth >= 720;
            if (isWide) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  SizedBox(
                    width: 240,
                    child: ListView(
                      padding: const EdgeInsets.symmetric(
                        vertical: 16,
                        horizontal: 8,
                      ),
                      children: <Widget>[
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          child: _buildHeader(context),
                        ),
                        const SizedBox(height: 8),
                        for (final section in SettingsSection.values)
                          ListTile(
                            key: _navKeyFor(section),
                            leading: Icon(_iconFor(section)),
                            title: Text(
                              section.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            selected: _section == section,
                            shape: const RoundedRectangleBorder(
                              borderRadius: BorderRadius.all(
                                Radius.circular(12),
                              ),
                            ),
                            onTap: () => _selectSection(section),
                          ),
                      ],
                    ),
                  ),
                  const VerticalDivider(width: 1),
                  Expanded(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(24),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 720),
                          child: _buildSectionContent(context),
                        ),
                      ),
                    ),
                  ),
                ],
              );
            }

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: _buildHeader(context),
                ),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  child: Row(
                    children: <Widget>[
                      for (final section in SettingsSection.values) ...<Widget>[
                        ChoiceChip(
                          key: _navKeyFor(section),
                          avatar: Icon(_iconFor(section), size: 18),
                          label: Text(section.label),
                          selected: _section == section,
                          onSelected: (_) => _selectSection(section),
                        ),
                        const SizedBox(width: 8),
                      ],
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: _buildSectionContent(context),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildSectionContent(BuildContext context) {
    switch (_section) {
      case SettingsSection.downloads:
        return _buildDownloadsSection(context);
      case SettingsSection.appearance:
        return _buildAppearanceSection(context);
      case SettingsSection.search:
        return _buildSearchSection(context);
      case SettingsSection.startup:
        return _buildStartupSection(context);
      case SettingsSection.privacy:
        return _buildPrivacySection(context);
      case SettingsSection.about:
        return _buildAboutSection(context);
    }
  }

  Widget _buildDownloadsSection(BuildContext context) {
    final theme = Theme.of(context);
    final displayLocation =
        _draftSettings.downloadDisplayPath ??
        _draftSettings.downloadTreeUri ??
        'Default Downloads folder';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text('Downloads', style: theme.textTheme.headlineSmall),
        const SizedBox(height: 16),
        Card.outlined(
          child: Column(
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.all(16),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final locationInfo = Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text('Location', style: theme.textTheme.titleMedium),
                        const SizedBox(height: 4),
                        Text(
                          displayLocation,
                          key: AppKeys.settingsDownloadsLocationText,
                          style: theme.textTheme.bodyMedium,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    );
                    final changeButton = OutlinedButton(
                      key: AppKeys.settingsDownloadsChangeButton,
                      onPressed: _isPickingDownloadLocation
                          ? null
                          : _handleChangeDownloadLocation,
                      child: const Text('Change'),
                    );

                    if (constraints.maxWidth < 240) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              const Icon(Icons.folder_open),
                              const SizedBox(width: 12),
                              Expanded(child: locationInfo),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Align(
                            alignment: Alignment.centerRight,
                            child: changeButton,
                          ),
                        ],
                      );
                    }

                    return Row(
                      children: <Widget>[
                        const Icon(Icons.folder_open),
                        const SizedBox(width: 16),
                        Expanded(child: locationInfo),
                        const SizedBox(width: 12),
                        changeButton,
                      ],
                    );
                  },
                ),
              ),
              const Divider(height: 1),
              SwitchListTile(
                key: AppKeys.settingsAskBeforeDownloadingSwitch,
                title: const Text(
                  'Ask where to save each file before downloading',
                ),
                value: _draftSettings.askBeforeDownloading,
                onChanged: (value) {
                  _updateSettings(
                    (current) => current.copyWith(askBeforeDownloading: value),
                  );
                },
              ),
              const Divider(height: 1),
              SwitchListTile(
                key: AppKeys.settingsShowDownloadsWhenDoneSwitch,
                title: const Text("Show downloads when they're done"),
                value: _draftSettings.showDownloadsWhenDone,
                onChanged: (value) {
                  _updateSettings(
                    (current) =>
                        current.copyWith(showDownloadsWhenDone: value),
                  );
                },
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildAppearanceSection(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text('Appearance', style: theme.textTheme.headlineSmall),
        const SizedBox(height: 16),
        Card.outlined(
          key: AppKeys.settingsThemeModeSelector,
          child: RadioGroup<AppThemeMode>(
            groupValue: _draftSettings.themeMode,
            onChanged: (mode) {
              if (mode != null) {
                _updateSettings(
                  (current) => current.copyWith(themeMode: mode),
                );
              }
            },
            child: const Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Padding(
                  padding: EdgeInsets.fromLTRB(16, 16, 16, 4),
                  child: Text('Theme (Material You)'),
                ),
                RadioListTile<AppThemeMode>(
                  value: AppThemeMode.system,
                  title: Text('System default'),
                  secondary: Icon(Icons.brightness_auto),
                ),
                RadioListTile<AppThemeMode>(
                  value: AppThemeMode.light,
                  title: Text('Light'),
                  secondary: Icon(Icons.light_mode),
                ),
                RadioListTile<AppThemeMode>(
                  value: AppThemeMode.dark,
                  title: Text('Dark'),
                  secondary: Icon(Icons.dark_mode),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card.outlined(
          child: Column(
            children: <Widget>[
              SwitchListTile(
                key: AppKeys.settingsBookmarksBarSwitch,
                title: const Text('Show bookmarks bar'),
                value: _draftSettings.showBookmarksBar,
                onChanged: (value) {
                  _updateSettings(
                    (current) => current.copyWith(showBookmarksBar: value),
                  );
                },
              ),
              const Divider(height: 1),
              SwitchListTile(
                key: AppKeys.settingsDesktopUaSwitch,
                title: const Text('Use Desktop User-Agent by default'),
                subtitle: const Text(
                  'Enables desktop websites and Chrome Web Store',
                ),
                value: _draftSettings.desktopUserAgent,
                onChanged: (value) {
                  _updateSettings(
                    (current) => current.copyWith(desktopUserAgent: value),
                  );
                },
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSearchSection(BuildContext context) {
    final theme = Theme.of(context);
    final isExplicitCustom = _draftSettings.defaultSearchEngineName == 'Custom';
    final matchedEngine = kBuiltInSearchEngines.where(
      (e) => e.urlTemplate == _draftSettings.defaultSearchEngineUrl,
    );
    final currentSelection = isExplicitCustom
        ? 'Custom'
        : (matchedEngine.isNotEmpty ? matchedEngine.first.name : 'Custom');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text('Search engine', style: theme.textTheme.headlineSmall),
        const SizedBox(height: 16),
        Card.outlined(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Text(
                  'Search engine used in the address bar',
                  style: theme.textTheme.titleMedium,
                ),
                const SizedBox(height: 12),
                DropdownButton<String>(
                  key: AppKeys.settingsSearchEngineSelector,
                  isExpanded: true,
                  value: currentSelection,
                  items: <DropdownMenuItem<String>>[
                    for (final engine in kBuiltInSearchEngines)
                      DropdownMenuItem<String>(
                        value: engine.name,
                        child: Text(engine.name),
                      ),
                    const DropdownMenuItem<String>(
                      value: 'Custom',
                      child: Text('Custom'),
                    ),
                  ],
                  onChanged: (selectedName) {
                    if (selectedName == null) return;
                    if (selectedName == 'Custom') {
                      final customUrl = _customSearchController.text.trim();
                      final validCustomUrl = _isValidCustomSearchUrl(customUrl)
                          ? customUrl
                          : _draftSettings.defaultSearchEngineUrl;
                      _updateSettings(
                        (current) => current.copyWith(
                          defaultSearchEngineName: 'Custom',
                          defaultSearchEngineUrl: validCustomUrl,
                        ),
                      );
                      return;
                    }
                    final preset = kBuiltInSearchEngines.firstWhere(
                      (e) => e.name == selectedName,
                    );
                    _customSearchController.text = preset.urlTemplate;
                    if (_customSearchError != null) {
                      setState(() {
                        _customSearchError = null;
                      });
                    }
                    _updateSettings(
                      (current) => current.copyWith(
                        defaultSearchEngineName: preset.name,
                        defaultSearchEngineUrl: preset.urlTemplate,
                      ),
                    );
                  },
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _customSearchController,
                  decoration: InputDecoration(
                    labelText: 'Search URL template (use {query})',
                    border: const OutlineInputBorder(),
                    errorText: _customSearchError,
                  ),
                  onChanged: (value) {
                    final trimmed = value.trim();
                    if (_isValidCustomSearchUrl(trimmed)) {
                      if (_customSearchError != null) {
                        setState(() {
                          _customSearchError = null;
                        });
                      }
                      if (trimmed != _draftSettings.defaultSearchEngineUrl) {
                        _applyCustomSearchUrl(trimmed);
                      }
                    } else {
                      setState(() {
                        _customSearchError = trimmed.isEmpty
                            ? null
                            : _invalidCustomSearchUrlMessage;
                      });
                    }
                  },
                  onSubmitted: _applyCustomSearchUrl,
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerRight,
                  child: OutlinedButton(
                    onPressed: () =>
                        _applyCustomSearchUrl(_customSearchController.text),
                    child: const Text('Apply'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  /// "Settings" with Rogue Browser's icon beside it, as Chrome's has its own.
  Widget _buildHeader(BuildContext context) {
    return Row(
      children: <Widget>[
        const RogueLogo(radius: 16),
        const SizedBox(width: 12),
        Flexible(
          child: Text(
            'Settings',
            style: Theme.of(context).textTheme.titleLarge,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }

  void _setStartupPages(List<String> pages) {
    _updateSettings(
      (current) =>
          current.copyWith(startupPages: List<String>.unmodifiable(pages)),
    );
  }

  /// A typed page as Rogue opens it: a bare host gets https://, as Chrome
  /// fixes up what is typed. Null when it isn't a page.
  static String? _startupPageUrl(String input) {
    final trimmed = input.trim();
    if (trimmed.isEmpty || trimmed.contains(_unicodeWhitespaceRegex)) {
      return null;
    }
    if (InternalUrlRouter.isInternalUrl(trimmed) ||
        InternalUrlRouter.isChromeUrl(trimmed)) {
      return trimmed;
    }
    final withScheme = trimmed.contains('://') ? trimmed : 'https://$trimmed';
    final uri = Uri.tryParse(withScheme);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      return null;
    }
    return uri.path.isEmpty ? uri.replace(path: '/').toString() : '$uri';
  }

  /// Chrome's "Add a new page" and "Edit page" dialog. Returns the page, or
  /// null when cancelled.
  Future<String?> _askStartupPage({String? initial}) {
    return showDialog<String>(
      context: context,
      builder: (context) => _StartupPageDialog(
        title: initial == null ? 'Add a new page' : 'Edit page',
        action: initial == null ? 'Add' : 'Save',
        initial: initial ?? '',
        parse: _startupPageUrl,
      ),
    );
  }

  Future<void> _addStartupPage() async {
    final url = await _askStartupPage();
    if (url == null || !mounted) return;
    _setStartupPages(<String>[..._draftSettings.startupPages, url]);
  }

  Future<void> _editStartupPage(int index) async {
    final pages = _draftSettings.startupPages;
    if (index >= pages.length) return;
    final url = await _askStartupPage(initial: pages[index]);
    if (url == null || !mounted) return;
    final now = _draftSettings.startupPages;
    if (index >= now.length) return;
    _setStartupPages(<String>[...now]..[index] = url);
  }

  Widget _buildStartupSection(BuildContext context) {
    final theme = Theme.of(context);
    final mode = _draftSettings.startupMode;
    final pages = _draftSettings.startupPages;
    final currentPages = widget.currentPages;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text('On startup', style: theme.textTheme.headlineSmall),
        const SizedBox(height: 16),
        Card.outlined(
          key: AppKeys.settingsStartupMode,
          child: RadioGroup<StartupMode>(
            groupValue: mode,
            onChanged: (value) {
              if (value != null) {
                _updateSettings(
                  (current) => current.copyWith(startupMode: value),
                );
              }
            },
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                const RadioListTile<StartupMode>(
                  value: StartupMode.newTabPage,
                  title: Text('Open the new tab page'),
                ),
                const RadioListTile<StartupMode>(
                  value: StartupMode.continueWhereLeftOff,
                  title: Text('Continue where you left off'),
                ),
                const RadioListTile<StartupMode>(
                  value: StartupMode.specificPages,
                  title: Text('Open a specific page or set of pages'),
                ),
                if (mode == StartupMode.specificPages) ...<Widget>[
                  for (var i = 0; i < pages.length; i++)
                    ListTile(
                      contentPadding: const EdgeInsets.only(left: 56, right: 8),
                      leading: const Icon(Icons.public),
                      title: Text(
                        pages[i],
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: PopupMenuButton<String>(
                        tooltip: 'More actions',
                        onSelected: (action) {
                          if (action == 'edit') {
                            _editStartupPage(i);
                          } else {
                            _setStartupPages(
                              <String>[..._draftSettings.startupPages]
                                ..removeAt(i),
                            );
                          }
                        },
                        itemBuilder: (context) =>
                            const <PopupMenuEntry<String>>[
                              PopupMenuItem<String>(
                                value: 'edit',
                                child: Text('Edit'),
                              ),
                              PopupMenuItem<String>(
                                value: 'remove',
                                child: Text('Remove'),
                              ),
                            ],
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(48, 0, 16, 12),
                    child: Wrap(
                      spacing: 8,
                      children: <Widget>[
                        TextButton(
                          key: AppKeys.settingsStartupAddPage,
                          onPressed: _addStartupPage,
                          child: const Text('Add a new page'),
                        ),
                        TextButton(
                          key: AppKeys.settingsStartupUseCurrent,
                          onPressed: currentPages == null
                              ? null
                              : () => _setStartupPages(currentPages()),
                          child: const Text('Use current pages'),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildPrivacySection(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text('Privacy and security', style: theme.textTheme.headlineSmall),
        const SizedBox(height: 16),
        Card.outlined(
          child: Column(
            children: <Widget>[
              SwitchListTile(
                title: const Text('Block third-party cookies'),
                value: _draftSettings.blockThirdPartyCookies,
                onChanged: (value) {
                  _updateSettings(
                    (current) =>
                        current.copyWith(blockThirdPartyCookies: value),
                  );
                },
              ),
              const Divider(height: 1),
              SwitchListTile(
                title: const Text('Send a "Do Not Track" request'),
                value: _draftSettings.doNotTrack,
                onChanged: (value) {
                  _updateSettings(
                    (current) => current.copyWith(doNotTrack: value),
                  );
                },
              ),
              const Divider(height: 1),
              SwitchListTile(
                title: const Text('Clear browsing history on exit'),
                value: _draftSettings.clearHistoryOnExit,
                onChanged: (value) {
                  _updateSettings(
                    (current) => current.copyWith(clearHistoryOnExit: value),
                  );
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            OutlinedButton.icon(
              icon: const Icon(Icons.delete_sweep),
              label: const Text('Clear browsing history'),
              onPressed: widget.onClearHistory,
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildAboutSection(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text('About Rogue Browser', style: theme.textTheme.headlineSmall),
        const SizedBox(height: 16),
        Card.outlined(
          child: Column(
            children: <Widget>[
              ListTile(
                leading: const Icon(Icons.public),
                title: const Text('Rogue Browser'),
                subtitle: Text('Version ${widget.appVersion}'),
              ),
              const Divider(height: 1),
              const ListTile(
                leading: Icon(Icons.security),
                title: Text('Target Platform'),
                subtitle: Text('Android 17 (API 37) • arm64-v8a & x86_64'),
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.desktop_windows),
                title: const Text('Default User-Agent'),
                subtitle: Text(
                  _draftSettings.customUserAgent,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _StartupPageDialog extends StatefulWidget {
  const _StartupPageDialog({
    required this.title,
    required this.action,
    required this.initial,
    required this.parse,
  });

  final String title;
  final String action;
  final String initial;
  final String? Function(String input) parse;

  @override
  State<_StartupPageDialog> createState() => _StartupPageDialogState();
}

class _StartupPageDialogState extends State<_StartupPageDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initial,
  );
  String? _url;

  @override
  void initState() {
    super.initState();
    _url = widget.parse(widget.initial);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final url = _url;
    if (url != null) Navigator.of(context).pop(url);
  }

  @override
  Widget build(BuildContext context) {
    final showError = _controller.text.trim().isNotEmpty && _url == null;
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 400,
        child: TextField(
          controller: _controller,
          autofocus: true,
          keyboardType: TextInputType.url,
          decoration: InputDecoration(
            labelText: 'Site URL',
            errorText: showError ? 'Enter a valid URL' : null,
          ),
          onChanged: (value) => setState(() => _url = widget.parse(value)),
          onSubmitted: (_) => _submit(),
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _url == null ? null : _submit,
          child: Text(widget.action),
        ),
      ],
    );
  }
}
