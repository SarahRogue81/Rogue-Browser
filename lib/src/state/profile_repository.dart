import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../contracts/download_port.dart';
import '../contracts/models.dart';
import '../contracts/persistence_port.dart';

const String kDefaultProfileId = 'default';

const List<int> kProfileAvatarColors = <int>[
  0xFF1A73E8,
  0xFF0F9D58,
  0xFFD93025,
  0xFFF9AB00,
  0xFF9334E6,
  0xFF00897B,
];

const List<String> kProfileAvatarIcons = <String>[
  'person',
  'work',
  'school',
  'star',
  'palette',
  'shield',
];

@immutable
class SearchEngineOption {
  const SearchEngineOption({
    required this.name,
    required this.urlTemplate,
  });

  final String name;
  final String urlTemplate;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is SearchEngineOption &&
        other.name == name &&
        other.urlTemplate == urlTemplate;
  }

  @override
  int get hashCode => Object.hash(name, urlTemplate);
}

const List<SearchEngineOption> kBuiltInSearchEngines = <SearchEngineOption>[
  SearchEngineOption(
    name: 'Google',
    urlTemplate: kDefaultSearchEngineUrl,
  ),
  SearchEngineOption(
    name: 'DuckDuckGo',
    urlTemplate: 'https://duckduckgo.com/?q={query}',
  ),
  SearchEngineOption(
    name: 'Bing',
    urlTemplate: 'https://www.bing.com/search?q={query}',
  ),
  SearchEngineOption(
    name: 'Brave',
    urlTemplate: 'https://search.brave.com/search?q={query}',
  ),
  SearchEngineOption(
    name: 'Startpage',
    urlTemplate: 'https://www.startpage.com/sp/search?query={query}',
  ),
];

class ProfileRepository extends ChangeNotifier {
  ProfileRepository({
    required PersistenceStore persistenceStore,
    this._downloadPort,
    DateTime Function()? clock,
    String Function(String prefix)? idGenerator,
  }) : _store = persistenceStore,
       _clock = clock ?? DateTime.now,
       _idGenerator = idGenerator ?? _defaultIdGenerator;

  static int _idCounter = 0;

  static String _defaultIdGenerator(String prefix) {
    _idCounter += 1;
    return '${prefix}_${DateTime.now().microsecondsSinceEpoch}_$_idCounter';
  }

  final PersistenceStore _store;
  final DownloadPlatformPort? _downloadPort;
  final DateTime Function() _clock;
  final String Function(String prefix) _idGenerator;

  final List<UserProfile> _profiles = <UserProfile>[];
  String _activeProfileId = kDefaultProfileId;
  bool _isInitialized = false;
  bool _disposed = false;

  final Map<String, List<BookmarkItem>> _bookmarksByProfile =
      <String, List<BookmarkItem>>{};
  final Map<String, List<HistoryEntry>> _historyByProfile =
      <String, List<HistoryEntry>>{};
  final Map<String, List<DownloadItem>> _downloadsByProfile =
      <String, List<DownloadItem>>{};
  final Map<String, List<PwaApp>> _pwasByProfile = <String, List<PwaApp>>{};

  final StreamController<DownloadItem> _completedDownloadsController =
      StreamController<DownloadItem>.broadcast();
  StreamSubscription<DownloadPlatformEvent>? _downloadSub;
  final Map<String, Future<void>> _writeQueues = <String, Future<void>>{};

  static const String _indexKey = 'profiles/index';
  static String _metaKey(String profileId) => 'profiles/$profileId/meta';
  static String _bookmarksKey(String profileId) =>
      'profiles/$profileId/bookmarks';
  static String _historyKey(String profileId) => 'profiles/$profileId/history';
  static String _downloadsKey(String profileId) =>
      'profiles/$profileId/downloads';
  static String _pwasKey(String profileId) => 'profiles/$profileId/pwas';

  bool get isInitialized => _isInitialized;

  List<UserProfile> get profiles => List<UserProfile>.unmodifiable(_profiles);

  String get activeProfileId => _activeProfileId;

  UserProfile get activeProfile {
    final found = profileById(_activeProfileId);
    if (found != null) {
      return found;
    }
    if (_profiles.isNotEmpty) {
      return _profiles.first;
    }
    throw StateError('ProfileRepository has not been initialized.');
  }

  AppSettings get activeSettings => activeProfile.settings;

  ThemeMode get themeMode {
    switch (activeSettings.themeMode) {
      case AppThemeMode.system:
        return ThemeMode.system;
      case AppThemeMode.light:
        return ThemeMode.light;
      case AppThemeMode.dark:
        return ThemeMode.dark;
    }
  }

  ThemeData buildThemeData(Brightness brightness, {Color? seedColor}) {
    final color = seedColor ?? Color(activeProfile.avatarColorValue);
    return ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: color,
        brightness: brightness,
      ),
      useMaterial3: true,
      useSystemColors: true,
    );
  }

  Stream<DownloadItem> get completedDownloadNotifications =>
      _completedDownloadsController.stream;

  UserProfile? profileById(String profileId) {
    for (final profile in _profiles) {
      if (profile.id == profileId) {
        return profile;
      }
    }
    return null;
  }

  List<BookmarkItem> bookmarksFor(String profileId) {
    return List<BookmarkItem>.unmodifiable(
      _bookmarksByProfile[profileId] ?? const <BookmarkItem>[],
    );
  }

  List<BookmarkItem> get activeBookmarks => bookmarksFor(_activeProfileId);

  List<BookmarkItem> bookmarksBarFor(String profileId) {
    return List<BookmarkItem>.unmodifiable(
      (_bookmarksByProfile[profileId] ?? const <BookmarkItem>[]).where(
        (b) => b.showOnBar,
      ),
    );
  }

  List<BookmarkItem> get activeBookmarksBar =>
      bookmarksBarFor(_activeProfileId);

  List<HistoryEntry> historyFor(String profileId) {
    return List<HistoryEntry>.unmodifiable(
      _historyByProfile[profileId] ?? const <HistoryEntry>[],
    );
  }

  List<HistoryEntry> get activeHistory => historyFor(_activeProfileId);

  List<DownloadItem> downloadsFor(String profileId) {
    return List<DownloadItem>.unmodifiable(
      _downloadsByProfile[profileId] ?? const <DownloadItem>[],
    );
  }

  List<DownloadItem> get activeDownloads => downloadsFor(_activeProfileId);

  List<PwaApp> pwaAppsFor(String profileId) {
    return List<PwaApp>.unmodifiable(
      _pwasByProfile[profileId] ?? const <PwaApp>[],
    );
  }

  List<PwaApp> get activePwaApps => pwaAppsFor(_activeProfileId);

  Future<void> initialize() async {
    _profiles.clear();
    _bookmarksByProfile.clear();
    _historyByProfile.clear();
    _downloadsByProfile.clear();
    _pwasByProfile.clear();

    final indexJson = await _store.readJson(_indexKey);
    final rawIds = indexJson?['profileIds'];
    final profileIds = <String>[];
    if (rawIds is List) {
      for (final item in rawIds) {
        if (item is String &&
            item.trim().isNotEmpty &&
            !profileIds.contains(item)) {
          profileIds.add(item);
        }
      }
    }

    if (profileIds.isEmpty) {
      final defaultProfile = UserProfile(
        id: kDefaultProfileId,
        name: 'Default',
        avatarColorValue: kProfileAvatarColors.first,
        avatarIcon: kProfileAvatarIcons.first,
        isDefault: true,
        createdAt: _clock().toUtc(),
        settings: const AppSettings(),
      );
      _profiles.add(defaultProfile);
      _activeProfileId = kDefaultProfileId;
      _ensureProfileBuckets(kDefaultProfileId);
      await _persistProfileMeta(defaultProfile.id);
      await _persistIndex();
    } else {
      for (final id in profileIds) {
        final metaJson = await _store.readJson(_metaKey(id));
        if (metaJson == null) continue;
        try {
          final sanitizedMeta = _sanitizeProfileMeta(metaJson, expectedId: id);
          final profile = UserProfile.fromJson(sanitizedMeta);
          if (profileById(profile.id) != null) continue;
          _profiles.add(profile);
          await _loadProfileBuckets(profile.id);
        } catch (_) {
          // Skip malformed profile record rather than crashing startup.
        }
      }

      if (_profiles.isEmpty) {
        final defaultProfile = UserProfile(
          id: kDefaultProfileId,
          name: 'Default',
          avatarColorValue: kProfileAvatarColors.first,
          avatarIcon: kProfileAvatarIcons.first,
          isDefault: true,
          createdAt: _clock().toUtc(),
          settings: const AppSettings(),
        );
        _profiles.add(defaultProfile);
        _ensureProfileBuckets(kDefaultProfileId);
        await _persistProfileMeta(defaultProfile.id);
      }

      final rawActive = indexJson?['activeProfileId'];
      final persistedActive = rawActive is String ? rawActive : null;
      if (persistedActive != null && profileById(persistedActive) != null) {
        _activeProfileId = persistedActive;
      } else {
        _activeProfileId = _profiles.first.id;
      }
      await _persistIndex();
    }

    await _downloadSub?.cancel();
    if (_downloadPort != null) {
      _downloadSub = _downloadPort.events.listen(_handleDownloadEvent);
      if (activeSettings.downloadTreeUri == null) {
        final persistedTree = await _downloadPort.getPersistedTreeUri();
        if (persistedTree != null) {
          final updated = activeSettings.copyWith(
            downloadTreeUri: persistedTree.treeUri,
            downloadDisplayPath: persistedTree.displayName,
          );
          await updateSettings(updated, profileId: _activeProfileId);
        }
      }
    }

    _isInitialized = true;
    _notify();
  }

  @override
  void dispose() {
    _disposed = true;
    _downloadSub?.cancel();
    _completedDownloadsController.close();
    super.dispose();
  }

  Future<UserProfile> createProfile({
    required String name,
    int avatarColorValue = 0xFF1A73E8,
    String avatarIcon = 'person',
    AppSettings settings = const AppSettings(),
    bool switchToProfile = true,
  }) async {
    final trimmedName = name.trim();
    if (trimmedName.isEmpty) {
      throw ArgumentError.value(name, 'name', 'Profile name must not be empty');
    }
    var id = _idGenerator('profile');
    while (profileById(id) != null) {
      id = _idGenerator('profile');
    }

    final profile = UserProfile(
      id: id,
      name: trimmedName,
      avatarColorValue: avatarColorValue,
      avatarIcon: avatarIcon,
      isDefault: _profiles.isEmpty,
      createdAt: _clock().toUtc(),
      settings: settings,
    );
    _profiles.add(profile);
    _ensureProfileBuckets(profile.id);
    if (switchToProfile) {
      _activeProfileId = profile.id;
    }
    _notify();
    await _persistProfileMeta(profile.id);
    await _persistIndex();
    return profile;
  }

  Future<void> switchProfile(String profileId) async {
    if (profileById(profileId) == null) {
      throw ArgumentError.value(
        profileId,
        'profileId',
        'Unknown profile ID',
      );
    }
    if (_activeProfileId == profileId) {
      return;
    }
    _activeProfileId = profileId;
    _notify();
    await _persistIndex();
  }

  Future<UserProfile> updateProfile(
    String profileId, {
    String? name,
    int? avatarColorValue,
    String? avatarIcon,
  }) async {
    final idx = _profiles.indexWhere((p) => p.id == profileId);
    if (idx < 0) {
      throw ArgumentError.value(profileId, 'profileId', 'Unknown profile ID');
    }
    final nextName = name != null ? name.trim() : _profiles[idx].name;
    if (nextName.isEmpty) {
      throw ArgumentError.value(name, 'name', 'Profile name must not be empty');
    }
    final updated = _profiles[idx].copyWith(
      name: nextName,
      avatarColorValue: avatarColorValue,
      avatarIcon: avatarIcon,
    );
    _profiles[idx] = updated;
    _notify();
    await _persistProfileMeta(profileId);
    return updated;
  }

  Future<AppSettings> updateSettings(
    AppSettings settings, {
    String? profileId,
  }) async {
    final targetId = profileId ?? _activeProfileId;
    final idx = _profiles.indexWhere((p) => p.id == targetId);
    if (idx < 0) {
      throw ArgumentError.value(targetId, 'profileId', 'Unknown profile ID');
    }
    final updatedProfile = _profiles[idx].copyWith(settings: settings);
    _profiles[idx] = updatedProfile;
    _notify();
    await _persistProfileMeta(targetId);
    return updatedProfile.settings;
  }

  Future<AppSettings> transformSettings(
    AppSettings Function(AppSettings current) updater, {
    String? profileId,
  }) {
    final targetId = profileId ?? _activeProfileId;
    final existing = profileById(targetId);
    if (existing == null) {
      throw ArgumentError.value(targetId, 'profileId', 'Unknown profile ID');
    }
    return updateSettings(updater(existing.settings), profileId: targetId);
  }

  Future<AppSettings> patchSettings({
    String? profileId,
    AppSettings Function(AppSettings current)? updater,
    bool? askBeforeDownloading,
    bool? showDownloadsWhenDone,
    String? downloadTreeUri,
    bool clearDownloadTreeUri = false,
    String? downloadDisplayPath,
    bool clearDownloadDisplayPath = false,
    String? defaultSearchEngineUrl,
    String? defaultSearchEngineName,
    AppThemeMode? themeMode,
    bool? showBookmarksBar,
    bool? desktopUserAgent,
    String? customUserAgent,
    bool? blockThirdPartyCookies,
    bool? doNotTrack,
    bool? clearHistoryOnExit,
  }) {
    final targetId = profileId ?? _activeProfileId;
    final existing = profileById(targetId);
    if (existing == null) {
      throw ArgumentError.value(targetId, 'profileId', 'Unknown profile ID');
    }
    final baseSettings =
        updater != null ? updater(existing.settings) : existing.settings;
    final patched = baseSettings.copyWith(
      askBeforeDownloading: askBeforeDownloading,
      showDownloadsWhenDone: showDownloadsWhenDone,
      downloadTreeUri: downloadTreeUri,
      clearDownloadTreeUri: clearDownloadTreeUri,
      downloadDisplayPath: downloadDisplayPath,
      clearDownloadDisplayPath: clearDownloadDisplayPath,
      defaultSearchEngineUrl: defaultSearchEngineUrl,
      defaultSearchEngineName: defaultSearchEngineName,
      themeMode: themeMode,
      showBookmarksBar: showBookmarksBar,
      desktopUserAgent: desktopUserAgent,
      customUserAgent: customUserAgent,
      blockThirdPartyCookies: blockThirdPartyCookies,
      doNotTrack: doNotTrack,
      clearHistoryOnExit: clearHistoryOnExit,
    );
    return updateSettings(patched, profileId: targetId);
  }

  Future<SafTreeSelection?> chooseDownloadLocation({String? profileId}) async {
    final port = _downloadPort;
    if (port == null) return null;
    final targetId = _requireProfileId(profileId);
    final selection = await port.pickDownloadTreeUri();
    if (selection == null || profileById(targetId) == null) return null;
    await patchSettings(
      profileId: targetId,
      downloadTreeUri: selection.treeUri,
      downloadDisplayPath: selection.displayName,
    );
    return selection;
  }

  Future<bool> deleteProfile(String profileId) async {
    if (_profiles.length <= 1) {
      return false;
    }
    final idx = _profiles.indexWhere((p) => p.id == profileId);
    if (idx < 0) {
      return false;
    }

    final removed = _profiles.removeAt(idx);
    _bookmarksByProfile.remove(profileId);
    _historyByProfile.remove(profileId);
    _downloadsByProfile.remove(profileId);
    _pwasByProfile.remove(profileId);

    UserProfile? promoted;
    if (removed.isDefault && _profiles.isNotEmpty) {
      promoted = _profiles.first.copyWith(isDefault: true);
      _profiles[0] = promoted;
    }

    if (_activeProfileId == profileId && _profiles.isNotEmpty) {
      _activeProfileId = _profiles.first.id;
    }

    _notify();

    final deleteTasks = <Future<void>>[];
    final knownKeys = <String>{
      _metaKey(profileId),
      _bookmarksKey(profileId),
      _historyKey(profileId),
      _downloadsKey(profileId),
      _pwasKey(profileId),
    };
    for (final key in knownKeys) {
      deleteTasks.add(
        _enqueueKeyTask(key, () async {
          if (profileById(profileId) == null) {
            await _store.deleteKey(key);
          }
        }),
      );
    }

    final listedKeys = await _store.listKeys(prefix: 'profiles/$profileId/');
    for (final key in listedKeys) {
      if (knownKeys.add(key)) {
        deleteTasks.add(
          _enqueueKeyTask(key, () async {
            if (profileById(profileId) == null) {
              await _store.deleteKey(key);
            }
          }),
        );
      }
    }

    await Future.wait(deleteTasks);

    if (promoted != null) {
      await _persistProfileMeta(promoted.id);
    }

    await _persistIndex();
    return true;
  }

  // ---------------------------------------------------------------------------
  // Isolated Bookmarks
  // ---------------------------------------------------------------------------

  bool isBookmarked(String url, {String? profileId}) {
    final targetId = profileId ?? _activeProfileId;
    final normalized = url.trim();
    final list = _bookmarksByProfile[targetId] ?? const <BookmarkItem>[];
    return list.any((b) => b.url == normalized);
  }

  Future<BookmarkItem> addBookmark({
    required String title,
    required String url,
    String? folderId,
    bool showOnBar = true,
    String? faviconUrl,
    String? profileId,
  }) async {
    final targetId = _requireProfileId(profileId);
    final list = _ensureBookmarks(targetId);
    final item = BookmarkItem(
      id: _idGenerator('bm'),
      profileId: targetId,
      title: title.trim().isEmpty ? url.trim() : title.trim(),
      url: url.trim(),
      folderId: folderId,
      showOnBar: showOnBar,
      faviconUrl: faviconUrl,
      createdAt: _clock().toUtc(),
    );
    list.add(item);
    _notify();
    await _persistBookmarks(targetId);
    return item;
  }

  Future<BookmarkItem?> toggleBookmark({
    required String title,
    required String url,
    String? faviconUrl,
    bool showOnBar = true,
    String? profileId,
  }) async {
    final targetId = _requireProfileId(profileId);
    final normalized = url.trim();
    final list = _ensureBookmarks(targetId);
    final existingIdx = list.indexWhere((b) => b.url == normalized);
    if (existingIdx >= 0) {
      list.removeAt(existingIdx);
      _notify();
      await _persistBookmarks(targetId);
      return null;
    }
    return addBookmark(
      title: title,
      url: normalized,
      faviconUrl: faviconUrl,
      showOnBar: showOnBar,
      profileId: targetId,
    );
  }

  Future<void> updateBookmark(BookmarkItem bookmark) async {
    final targetId = _requireProfileId(bookmark.profileId);
    final list = _ensureBookmarks(targetId);
    final idx = list.indexWhere((b) => b.id == bookmark.id);
    if (idx < 0) return;
    list[idx] = bookmark;
    _notify();
    await _persistBookmarks(targetId);
  }

  Future<void> removeBookmark(String bookmarkId, {String? profileId}) async {
    final targetId = _requireProfileId(profileId);
    final list = _ensureBookmarks(targetId);
    final before = list.length;
    list.removeWhere((b) => b.id == bookmarkId);
    if (list.length == before) return;
    _notify();
    await _persistBookmarks(targetId);
  }

  Future<void> removeBookmarkByUrl(String url, {String? profileId}) async {
    final targetId = _requireProfileId(profileId);
    final normalized = url.trim();
    final list = _ensureBookmarks(targetId);
    final before = list.length;
    list.removeWhere((b) => b.url == normalized);
    if (list.length == before) return;
    _notify();
    await _persistBookmarks(targetId);
  }

  // ---------------------------------------------------------------------------
  // Isolated History
  // ---------------------------------------------------------------------------

  Future<HistoryEntry?> recordVisit({
    required String url,
    required String title,
    bool isIncognito = false,
    String? profileId,
  }) async {
    if (isIncognito) return null;
    final trimmedUrl = url.trim();
    if (trimmedUrl.isEmpty || trimmedUrl == 'about:blank') {
      return null;
    }

    final targetId = _requireProfileId(profileId);
    final list = _ensureHistory(targetId);
    final existingIdx = list.indexWhere((h) => h.url == trimmedUrl);
    final now = _clock().toUtc();
    final cleanTitle = title.trim();

    final HistoryEntry entry;
    if (existingIdx >= 0) {
      final previous = list.removeAt(existingIdx);
      entry = previous.copyWith(
        title: cleanTitle.isNotEmpty ? cleanTitle : previous.title,
        visitedAt: now,
        visitCount: previous.visitCount + 1,
      );
    } else {
      entry = HistoryEntry(
        id: _idGenerator('hist'),
        profileId: targetId,
        url: trimmedUrl,
        title: cleanTitle.isNotEmpty ? cleanTitle : trimmedUrl,
        visitedAt: now,
        visitCount: 1,
      );
    }
    list.insert(0, entry);
    _notify();
    await _persistHistory(targetId);
    return entry;
  }

  List<HistoryEntry> searchHistory(String query, {String? profileId}) {
    final targetId = profileId ?? _activeProfileId;
    final entries = _historyByProfile[targetId] ?? const <HistoryEntry>[];
    final needle = query.trim().toLowerCase();
    if (needle.isEmpty) {
      return List<HistoryEntry>.unmodifiable(entries);
    }
    return List<HistoryEntry>.unmodifiable(
      entries.where(
        (entry) =>
            entry.title.toLowerCase().contains(needle) ||
            entry.url.toLowerCase().contains(needle),
      ),
    );
  }

  Future<void> removeHistoryEntry(String entryId, {String? profileId}) async {
    final targetId = _requireProfileId(profileId);
    final list = _ensureHistory(targetId);
    final before = list.length;
    list.removeWhere((h) => h.id == entryId);
    if (list.length == before) return;
    _notify();
    await _persistHistory(targetId);
  }

  Future<void> clearHistory({String? profileId}) async {
    final targetId = _requireProfileId(profileId);
    final list = _ensureHistory(targetId);
    if (list.isEmpty) return;
    list.clear();
    _notify();
    await _persistHistory(targetId);
  }

  Future<void> handleProfileExit({String? profileId}) async {
    final targetId = profileId ?? _activeProfileId;
    final profile = profileById(targetId);
    if (profile == null) return;
    if (profile.settings.clearHistoryOnExit) {
      await clearHistory(profileId: targetId);
    }
  }

  // ---------------------------------------------------------------------------
  // Isolated Downloads
  // ---------------------------------------------------------------------------

  Future<void> upsertDownload(DownloadItem item) async {
    final targetId = _requireProfileId(item.profileId);
    final list = _ensureDownloads(targetId);
    final idx = list.indexWhere((d) => d.id == item.id);
    if (idx >= 0) {
      list[idx] = item;
    } else {
      list.insert(0, item);
    }
    _notify();
    await _persistDownloads(targetId);
  }

  Future<void> updateDownloadProgress(
    String downloadId, {
    required int bytesReceived,
    int? totalBytes,
  }) async {
    final found = _findDownloadLocation(downloadId);
    if (found == null) return;
    final (profileId, idx, current) = found;
    if (current.status == DownloadStatus.completed ||
        current.status == DownloadStatus.cancelled ||
        current.status == DownloadStatus.failed) {
      return;
    }
    final updated = current.copyWith(
      bytesReceived: bytesReceived,
      totalBytes: totalBytes ?? current.totalBytes,
      status: DownloadStatus.inProgress,
    );
    _downloadsByProfile[profileId]![idx] = updated;
    _notify();
    await _persistDownloads(profileId);
  }

  Future<void> markDownloadCompleted(
    String downloadId, {
    required String targetUri,
    String? fileName,
    int? totalBytes,
  }) async {
    final found = _findDownloadLocation(downloadId);
    if (found == null) return;
    final (profileId, idx, current) = found;
    final updated = current.copyWith(
      targetUri: targetUri,
      fileName: (fileName != null && fileName.isNotEmpty) ? fileName : null,
      totalBytes: totalBytes ?? current.totalBytes,
      bytesReceived: totalBytes ?? current.totalBytes ?? current.bytesReceived,
      status: DownloadStatus.completed,
      completedAt: _clock().toUtc(),
      clearErrorMessage: true,
    );
    _downloadsByProfile[profileId]![idx] = updated;
    _notify();

    final owner = profileById(profileId);
    if (!_disposed &&
        owner != null &&
        owner.settings.showDownloadsWhenDone &&
        !_completedDownloadsController.isClosed) {
      _completedDownloadsController.add(updated);
    }

    await _persistDownloads(profileId);
  }

  Future<void> markDownloadFailed(
    String downloadId, {
    required String errorMessage,
  }) async {
    final found = _findDownloadLocation(downloadId);
    if (found == null) return;
    final (profileId, idx, current) = found;
    final updated = current.copyWith(
      status: DownloadStatus.failed,
      errorMessage: errorMessage,
    );
    _downloadsByProfile[profileId]![idx] = updated;
    _notify();
    await _persistDownloads(profileId);
  }

  Future<void> markDownloadCancelled(String downloadId) async {
    final found = _findDownloadLocation(downloadId);
    if (found == null) return;
    final (profileId, idx, current) = found;
    final updated = current.copyWith(
      status: DownloadStatus.cancelled,
    );
    _downloadsByProfile[profileId]![idx] = updated;
    _notify();
    await _persistDownloads(profileId);
  }

  Future<void> removeDownload(String downloadId, {String? profileId}) async {
    final targetId = _requireProfileId(profileId);
    final list = _ensureDownloads(targetId);
    final before = list.length;
    list.removeWhere((d) => d.id == downloadId);
    if (list.length == before) return;
    _notify();
    await _persistDownloads(targetId);
  }

  Future<void> clearCompletedDownloads({String? profileId}) async {
    final targetId = _requireProfileId(profileId);
    final list = _ensureDownloads(targetId);
    final before = list.length;
    list.removeWhere(
      (d) =>
          d.status == DownloadStatus.completed ||
          d.status == DownloadStatus.failed ||
          d.status == DownloadStatus.cancelled,
    );
    if (list.length == before) return;
    _notify();
    await _persistDownloads(targetId);
  }

  // ---------------------------------------------------------------------------
  // Isolated PWAs
  // ---------------------------------------------------------------------------

  Future<PwaApp> installPwaApp({
    required String name,
    required String startUrl,
    String? scopeUrl,
    String? iconBase64,
    String? iconUrl,
    int? themeColorValue,
    bool openAsWindow = true,
    String? profileId,
  }) async {
    final targetId = _requireProfileId(profileId);
    final list = _ensurePwas(targetId);
    final cleanStartUrl = startUrl.trim();
    final existingIdx = list.indexWhere((a) => a.startUrl == cleanStartUrl);
    final resolvedScope = (scopeUrl != null && scopeUrl.trim().isNotEmpty)
        ? scopeUrl.trim()
        : _deriveScope(cleanStartUrl);
    final app = PwaApp(
      id: existingIdx >= 0 ? list[existingIdx].id : _idGenerator('pwa'),
      profileId: targetId,
      name: name.trim().isEmpty ? cleanStartUrl : name.trim(),
      startUrl: cleanStartUrl,
      scopeUrl: resolvedScope,
      iconBase64: iconBase64,
      iconUrl: iconUrl,
      themeColorValue: themeColorValue,
      openAsWindow: openAsWindow,
      installedAt:
          existingIdx >= 0 ? list[existingIdx].installedAt : _clock().toUtc(),
    );
    if (existingIdx >= 0) {
      list[existingIdx] = app;
    } else {
      list.add(app);
    }
    _notify();
    await _persistPwas(targetId);
    return app;
  }

  Future<void> uninstallPwaApp(String appId, {String? profileId}) async {
    final targetId = _requireProfileId(profileId);
    final list = _ensurePwas(targetId);
    final before = list.length;
    list.removeWhere((a) => a.id == appId);
    if (list.length == before) return;
    _notify();
    await _persistPwas(targetId);
  }

  PwaApp? findPwaAppById(String appId, {String? profileId}) {
    if (profileId != null) {
      final list = _pwasByProfile[profileId] ?? const <PwaApp>[];
      for (final app in list) {
        if (app.id == appId) return app;
      }
      return null;
    }
    for (final list in _pwasByProfile.values) {
      for (final app in list) {
        if (app.id == appId) return app;
      }
    }
    return null;
  }

  // ---------------------------------------------------------------------------
  // Internal helpers
  // ---------------------------------------------------------------------------

  void _handleDownloadEvent(DownloadPlatformEvent event) {
    switch (event) {
      case DownloadProgressEvent():
        unawaited(
          updateDownloadProgress(
            event.downloadId,
            bytesReceived: event.bytesReceived,
            totalBytes: event.totalBytes,
          ).catchError((Object _) {}),
        );
      case DownloadCompletedEvent():
        unawaited(
          markDownloadCompleted(
            event.downloadId,
            targetUri: event.targetUri,
            fileName: event.fileName,
            totalBytes: event.totalBytes,
          ).catchError((Object _) {}),
        );
      case DownloadFailedEvent():
        unawaited(
          markDownloadFailed(
            event.downloadId,
            errorMessage: event.errorMessage,
          ).catchError((Object _) {}),
        );
    }
  }

  (String, int, DownloadItem)? _findDownloadLocation(String downloadId) {
    for (final entry in _downloadsByProfile.entries) {
      final idx = entry.value.indexWhere((d) => d.id == downloadId);
      if (idx >= 0) {
        return (entry.key, idx, entry.value[idx]);
      }
    }
    return null;
  }

  String _requireProfileId(String? profileId) {
    final targetId = profileId ?? _activeProfileId;
    if (profileById(targetId) == null) {
      throw ArgumentError.value(targetId, 'profileId', 'Unknown profile ID');
    }
    return targetId;
  }

  void _ensureProfileBuckets(String profileId) {
    _bookmarksByProfile.putIfAbsent(profileId, () => <BookmarkItem>[]);
    _historyByProfile.putIfAbsent(profileId, () => <HistoryEntry>[]);
    _downloadsByProfile.putIfAbsent(profileId, () => <DownloadItem>[]);
    _pwasByProfile.putIfAbsent(profileId, () => <PwaApp>[]);
  }

  List<BookmarkItem> _ensureBookmarks(String profileId) =>
      _bookmarksByProfile.putIfAbsent(profileId, () => <BookmarkItem>[]);

  List<HistoryEntry> _ensureHistory(String profileId) =>
      _historyByProfile.putIfAbsent(profileId, () => <HistoryEntry>[]);

  List<DownloadItem> _ensureDownloads(String profileId) =>
      _downloadsByProfile.putIfAbsent(profileId, () => <DownloadItem>[]);

  List<PwaApp> _ensurePwas(String profileId) =>
      _pwasByProfile.putIfAbsent(profileId, () => <PwaApp>[]);

  Future<void> _loadProfileBuckets(String profileId) async {
    _ensureProfileBuckets(profileId);

    final bmJson = await _store.readJson(_bookmarksKey(profileId));
    if (bmJson != null) {
      _bookmarksByProfile[profileId] = _decodeItems(
        bmJson['items'],
        BookmarkItem.fromJson,
      );
    }

    final histJson = await _store.readJson(_historyKey(profileId));
    if (histJson != null) {
      _historyByProfile[profileId] = _decodeItems(
        histJson['items'],
        HistoryEntry.fromJson,
      );
    }

    final dlJson = await _store.readJson(_downloadsKey(profileId));
    if (dlJson != null) {
      _downloadsByProfile[profileId] = _decodeItems(
        dlJson['items'],
        DownloadItem.fromJson,
      );
    }

    final pwaJson = await _store.readJson(_pwasKey(profileId));
    if (pwaJson != null) {
      _pwasByProfile[profileId] = _decodeItems(
        pwaJson['items'],
        PwaApp.fromJson,
      );
    }
  }

  List<T> _decodeItems<T>(
    dynamic raw,
    T Function(Map<String, dynamic>) fromJson,
  ) {
    if (raw is! List) return <T>[];
    final result = <T>[];
    for (final entry in raw) {
      if (entry is Map) {
        try {
          result.add(fromJson(Map<String, dynamic>.from(entry)));
        } catch (_) {
          // Ignore corrupted item entries individually.
        }
      }
    }
    return result;
  }

  Future<void> _enqueueKeyTask(String key, Future<void> Function() task) {
    final prev = _writeQueues[key] ?? Future<void>.value();
    final next = prev.then((_) => task());
    final tracked = next.then<void>((_) {}, onError: (_) {});
    _writeQueues[key] = tracked;
    tracked.whenComplete(() {
      if (identical(_writeQueues[key], tracked)) {
        _writeQueues.remove(key);
      }
    });
    return next;
  }

  Map<String, dynamic> _sanitizeProfileMeta(
    Map<String, dynamic> raw, {
    required String expectedId,
  }) {
    final rawId = raw['id'];
    if (rawId is! String || rawId.trim().isEmpty || rawId != expectedId) {
      throw const FormatException('Invalid profile id');
    }

    final rawName = raw['name'];
    if (rawName is! String || rawName.trim().isEmpty) {
      throw const FormatException('Invalid profile name');
    }

    final sanitized = <String, dynamic>{
      'id': rawId,
      'name': rawName,
      'createdAt': raw['createdAt'],
    };

    final rawColor = raw['avatarColorValue'];
    if (rawColor is num && rawColor.isFinite) {
      sanitized['avatarColorValue'] = rawColor.toInt();
    }

    final rawIcon = raw['avatarIcon'];
    if (rawIcon is String && rawIcon.isNotEmpty) {
      sanitized['avatarIcon'] = rawIcon;
    }

    final rawDefault = raw['isDefault'];
    if (rawDefault is bool) {
      sanitized['isDefault'] = rawDefault;
    }

    final rawSettings = raw['settings'];
    if (rawSettings is Map) {
      sanitized['settings'] = _sanitizeSettingsMap(rawSettings);
    }

    return sanitized;
  }

  Map<String, dynamic> _sanitizeSettingsMap(Map<dynamic, dynamic> raw) {
    final sanitized = <String, dynamic>{};

    void copyBool(String key) {
      final value = raw[key];
      if (value is bool) {
        sanitized[key] = value;
      }
    }

    void copyString(String key, {bool allowEmpty = false}) {
      final value = raw[key];
      if (value is String && (allowEmpty || value.isNotEmpty)) {
        sanitized[key] = value;
      }
    }

    copyBool('askBeforeDownloading');
    copyBool('showDownloadsWhenDone');
    copyString('downloadTreeUri');
    copyString('downloadDisplayPath');
    copyString('defaultSearchEngineUrl');
    copyString('defaultSearchEngineName');
    copyString('themeMode');
    copyBool('showBookmarksBar');
    copyBool('desktopUserAgent');
    copyString('customUserAgent');
    copyBool('blockThirdPartyCookies');
    copyBool('doNotTrack');
    copyBool('clearHistoryOnExit');
    copyString('startupMode');
    final pages = raw['startupPages'];
    if (pages is List) {
      sanitized['startupPages'] = <String>[
        for (final page in pages)
          if (page is String && page.trim().isNotEmpty) page,
      ];
    }

    return sanitized;
  }

  Future<void> _persistIndex() {
    return _enqueueKeyTask(_indexKey, () async {
      await _store.writeJson(_indexKey, <String, dynamic>{
        'activeProfileId': _activeProfileId,
        'profileIds': _profiles.map((p) => p.id).toList(),
      });
    });
  }

  Future<void> _persistProfileMeta(String profileId) {
    final key = _metaKey(profileId);
    return _enqueueKeyTask(key, () async {
      final current = profileById(profileId);
      if (current == null) return;
      await _store.writeJson(key, current.toJson());
    });
  }

  Future<void> _persistBookmarks(String profileId) {
    final key = _bookmarksKey(profileId);
    return _enqueueKeyTask(key, () async {
      if (profileById(profileId) == null) return;
      final items = _bookmarksByProfile[profileId] ?? const <BookmarkItem>[];
      await _store.writeJson(key, <String, dynamic>{
        'items': items.map((e) => e.toJson()).toList(),
      });
    });
  }

  Future<void> _persistHistory(String profileId) {
    final key = _historyKey(profileId);
    return _enqueueKeyTask(key, () async {
      if (profileById(profileId) == null) return;
      final items = _historyByProfile[profileId] ?? const <HistoryEntry>[];
      await _store.writeJson(key, <String, dynamic>{
        'items': items.map((e) => e.toJson()).toList(),
      });
    });
  }

  Future<void> _persistDownloads(String profileId) {
    final key = _downloadsKey(profileId);
    return _enqueueKeyTask(key, () async {
      if (profileById(profileId) == null) return;
      final items = _downloadsByProfile[profileId] ?? const <DownloadItem>[];
      await _store.writeJson(key, <String, dynamic>{
        'items': items.map((e) => e.toJson()).toList(),
      });
    });
  }

  Future<void> _persistPwas(String profileId) {
    final key = _pwasKey(profileId);
    return _enqueueKeyTask(key, () async {
      if (profileById(profileId) == null) return;
      final items = _pwasByProfile[profileId] ?? const <PwaApp>[];
      await _store.writeJson(key, <String, dynamic>{
        'items': items.map((e) => e.toJson()).toList(),
      });
    });
  }

  String _deriveScope(String startUrl) {
    final parsed = Uri.tryParse(startUrl);
    if (parsed == null || !parsed.hasScheme || parsed.host.isEmpty) {
      return startUrl;
    }
    return '${parsed.scheme}://${parsed.authority}/';
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }
}
