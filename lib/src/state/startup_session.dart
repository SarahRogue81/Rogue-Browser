import 'package:flutter/foundation.dart';

import '../contracts/models.dart';
import '../contracts/persistence_port.dart';
import 'tab_manager.dart';

/// A tab saved for "Continue where you left off".
@immutable
class SavedTab {
  const SavedTab({required this.url, this.title = '', this.isPinned = false});

  final String url;
  final String title;
  final bool isPinned;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'url': url,
    'title': title,
    'pinned': isPinned,
  };

  static SavedTab? fromJson(Object? json) {
    if (json is! Map) return null;
    final url = json['url'];
    if (url is! String || url.trim().isEmpty) return null;
    final title = json['title'];
    return SavedTab(
      url: url,
      title: title is String ? title : '',
      isPinned: json['pinned'] == true,
    );
  }
}

/// A profile's tabs as they were, and which one was active.
@immutable
class SavedSession {
  const SavedSession({required this.tabs, this.activeIndex = 0});

  final List<SavedTab> tabs;
  final int activeIndex;

  /// The profile's tabs, but never incognito ones (Chrome keeps none).
  factory SavedSession.of(List<BrowserTab> tabs, String? activeTabId) {
    final kept = tabs.where((t) => !t.isIncognito).toList();
    final active = kept.indexWhere((t) => t.id == activeTabId);
    return SavedSession(
      tabs: <SavedTab>[
        for (final tab in kept)
          SavedTab(url: tab.url, title: tab.title, isPinned: tab.isPinned),
      ],
      activeIndex: active < 0 ? 0 : active,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'tabs': <Map<String, dynamic>>[for (final tab in tabs) tab.toJson()],
    'active': activeIndex,
  };

  static SavedSession? fromJson(Map<String, dynamic>? json) {
    if (json == null) return null;
    final raw = json['tabs'];
    if (raw is! List) return null;
    final tabs = <SavedTab>[for (final entry in raw) ?SavedTab.fromJson(entry)];
    if (tabs.isEmpty) return null;
    final active = json['active'];
    return SavedSession(
      tabs: tabs,
      activeIndex: active is int && active >= 0 && active < tabs.length
          ? active
          : 0,
    );
  }
}

/// Keeps each profile's tabs for "Continue where you left off".
///
/// Only a profile set to continue keeps them; for any other, what was kept
/// is deleted, so no list of open pages stays behind unasked.
class StartupSessionStore {
  StartupSessionStore(this._store);

  final PersistenceStore _store;
  final Map<String, String> _written = <String, String>{};

  static String keyFor(String profileId) => 'profiles/$profileId/session';

  Future<SavedSession?> load(String profileId) async {
    try {
      return SavedSession.fromJson(await _store.readJson(keyFor(profileId)));
    } catch (_) {
      return null;
    }
  }

  /// Saves [session] for a profile set to continue; otherwise forgets it.
  Future<void> save(
    String profileId,
    AppSettings settings,
    SavedSession session,
  ) async {
    final keep =
        settings.startupMode == StartupMode.continueWhereLeftOff &&
        session.tabs.isNotEmpty;
    final value = keep ? session.toJson() : null;
    final signature = value == null ? '' : value.toString();
    if (_written[profileId] == signature) return;
    _written[profileId] = signature;
    if (value == null) {
      await _store.deleteKey(keyFor(profileId));
    } else {
      await _store.writeJson(keyFor(profileId), value);
    }
  }
}

/// Opens a profile's startup tabs as its "On startup" setting says.
///
/// Returns whether any tab was opened; when none was, the caller opens the
/// new tab page as usual. [hasLaunchUrl] is true when Rogue was started to
/// open a link: as in Chrome, the link then takes the place of the specific
/// pages, while a continued session still comes back beside it.
bool openStartupTabs({
  required TabManager tabManager,
  required String profileId,
  required AppSettings settings,
  SavedSession? session,
  bool hasLaunchUrl = false,
}) {
  switch (settings.startupMode) {
    case StartupMode.newTabPage:
      return false;
    case StartupMode.continueWhereLeftOff:
      if (session == null || session.tabs.isEmpty) return false;
      final opened = <BrowserTab>[
        for (final tab in session.tabs)
          tabManager.createTab(
            url: tab.url,
            title: tab.title,
            isPinned: tab.isPinned,
            activate: false,
            profileId: profileId,
          ),
      ];
      tabManager.selectTab(
        opened[session.activeIndex.clamp(0, opened.length - 1)].id,
      );
      return true;
    case StartupMode.specificPages:
      if (hasLaunchUrl) return false;
      final pages = settings.startupPages
          .map((url) => url.trim())
          .where((url) => url.isNotEmpty)
          .toList();
      for (var i = 0; i < pages.length; i++) {
        tabManager.createTab(
          url: pages[i],
          activate: i == 0,
          profileId: profileId,
        );
      }
      return pages.isNotEmpty;
  }
}
