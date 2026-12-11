import 'package:flutter/foundation.dart';

import '../contracts/app_keys.dart';
import '../contracts/models.dart';
import '../contracts/webview_port.dart';
import '../routing/internal_url_router.dart';
import '../routing/view_source.dart';

enum OmniboxResolutionType {
  internalUrl,
  webUrl,
  searchQuery,
}

@immutable
class OmniboxResolution {
  const OmniboxResolution({
    required this.type,
    required this.resolvedUrl,
    required this.rawInput,
    this.wasRedirectedFromChrome = false,
  });

  final OmniboxResolutionType type;
  final String resolvedUrl;
  final String rawInput;
  final bool wasRedirectedFromChrome;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is OmniboxResolution &&
        other.type == type &&
        other.resolvedUrl == resolvedUrl &&
        other.rawInput == rawInput &&
        other.wasRedirectedFromChrome == wasRedirectedFromChrome;
  }

  @override
  int get hashCode =>
      Object.hash(type, resolvedUrl, rawInput, wasRedirectedFromChrome);
}

/// Two tabs shown side by side, or one above the other (Chrome's split
/// view). [startId] is the left (or top) view and sits just before [endId]
/// in the tab strip.
class TabSplit {
  TabSplit(this.startId, this.endId);

  String startId;
  String endId;

  /// The share of the content area the start view takes.
  double ratio = 0.5;

  /// One above the other ("Show stacked") rather than side by side.
  bool stacked = false;

  bool contains(String tabId) => tabId == startId || tabId == endId;

  String partnerOf(String tabId) => tabId == startId ? endId : startId;
}

class TabManager extends ChangeNotifier {
  TabManager({
    String initialProfileId = 'default',
    this.autoCreateNewTabOnLastClose = true,
    this.maxClosedTabHistory = 25,
    DateTime Function()? clock,
    this._onPageCommitted,
  }) : _activeProfileId = initialProfileId,
       _clock = clock ?? DateTime.now;

  final bool autoCreateNewTabOnLastClose;
  final int maxClosedTabHistory;
  final DateTime Function() _clock;
  final void Function(BrowserTab tab)? _onPageCommitted;

  String _activeProfileId;
  int _tabCounter = 0;
  final List<TabSplit> _splits = <TabSplit>[];

  final Map<String, List<BrowserTab>> _tabsByProfile =
      <String, List<BrowserTab>>{};
  final Map<String, String?> _activeTabIdByProfile = <String, String?>{};
  final Map<String, List<BrowserTab>> _closedTabsByProfile =
      <String, List<BrowserTab>>{};

  static final RegExp _explicitWebSchemeRegex = RegExp(
    r'^(https?://|about:|file://|content://|data:|javascript:)',
    caseSensitive: false,
  );
  static final RegExp _ipv4HostRegex = RegExp(
    r'^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$',
  );
  static final RegExp _domainLabelRegex = RegExp(
    r'^[a-zA-Z0-9](?:[a-zA-Z0-9-]*[a-zA-Z0-9])?$',
  );
  static final RegExp _tldRegex = RegExp(r'^[a-zA-Z]{2,}$');

  String get activeProfileId => _activeProfileId;

  List<BrowserTab> get activeProfileTabs => tabsFor(_activeProfileId);

  List<BrowserTab> tabsFor(String profileId) {
    return List<BrowserTab>.unmodifiable(
      _tabsByProfile[profileId] ?? const <BrowserTab>[],
    );
  }

  String? get activeTabId => _activeTabIdByProfile[_activeProfileId];

  /// The active tab of [profileId], active profile or not.
  String? activeTabIdFor(String profileId) => _activeTabIdByProfile[profileId];

  BrowserTab? get activeTab {
    final id = activeTabId;
    if (id == null) return null;
    final list = _tabsByProfile[_activeProfileId];
    if (list == null) return null;
    for (final tab in list) {
      if (tab.id == id) return tab;
    }
    return null;
  }

  bool canReopenClosedTab({String? profileId}) {
    final targetId = profileId ?? _activeProfileId;
    final stack = _closedTabsByProfile[targetId];
    return stack != null && stack.isNotEmpty;
  }

  List<BrowserTab> closedTabsFor(String profileId) {
    return List<BrowserTab>.unmodifiable(
      _closedTabsByProfile[profileId] ?? const <BrowserTab>[],
    );
  }

  BrowserTab? tabById(String tabId) {
    for (final list in _tabsByProfile.values) {
      for (final tab in list) {
        if (tab.id == tabId) return tab;
      }
    }
    return null;
  }

  void switchProfile(String profileId, {bool ensureTab = true}) {
    final profileChanged = _activeProfileId != profileId;
    _activeProfileId = profileId;
    final list = _tabsByProfile.putIfAbsent(profileId, () => <BrowserTab>[]);
    if (ensureTab && list.isEmpty) {
      _createTabInternal(profileId: profileId, activate: true);
      notifyListeners();
      return;
    }
    if (list.isNotEmpty && _activeTabIdByProfile[profileId] == null) {
      _activeTabIdByProfile[profileId] = list.first.id;
    }
    if (profileChanged || list.isNotEmpty) {
      notifyListeners();
    }
  }

  void removeProfileTabs(String profileId) {
    for (final tab in _tabsByProfile[profileId] ?? const <BrowserTab>[]) {
      _removeSplitsOf(tab.id);
    }
    _tabsByProfile.remove(profileId);
    _activeTabIdByProfile.remove(profileId);
    _closedTabsByProfile.remove(profileId);
    notifyListeners();
  }

  BrowserTab createTab({
    String? url,
    String? title,
    bool isIncognito = false,
    bool isPinned = false,
    bool activate = true,
    String? profileId,
  }) {
    final targetProfile = profileId ?? _activeProfileId;
    final tab = _createTabInternal(
      profileId: targetProfile,
      url: url,
      title: title,
      isIncognito: isIncognito,
      isPinned: isPinned,
      activate: activate,
    );
    notifyListeners();
    return tab;
  }

  void selectTab(String tabId) {
    final found = _locateTab(tabId);
    if (found == null) return;
    final (profileId, idx, tab) = found;
    _activeTabIdByProfile[profileId] = tab.id;
    _tabsByProfile[profileId]![idx] = tab.copyWith(
      lastAccessedAt: _clock().toUtc(),
    );
    notifyListeners();
  }

  BrowserTab? closeTab(String tabId) {
    final found = _locateTab(tabId);
    if (found == null) return null;
    final (profileId, idx, removed) = found;
    final list = _tabsByProfile[profileId]!;
    list.removeAt(idx);
    _removeSplitsOf(tabId);

    if (!removed.isIncognito) {
      final stack = _closedTabsByProfile.putIfAbsent(
        profileId,
        () => <BrowserTab>[],
      );
      stack.add(
        removed.copyWith(
          isLoading: false,
          progress: 0.0,
          clearWebViewId: true,
        ),
      );
      while (stack.length > maxClosedTabHistory) {
        stack.removeAt(0);
      }
    }

    final currentActiveId = _activeTabIdByProfile[profileId];
    if (currentActiveId == tabId) {
      if (list.isNotEmpty) {
        final nextIdx = idx >= list.length ? list.length - 1 : idx;
        _activeTabIdByProfile[profileId] = list[nextIdx].id;
      } else {
        _activeTabIdByProfile[profileId] = null;
      }
    }

    if (list.isEmpty && autoCreateNewTabOnLastClose) {
      _createTabInternal(profileId: profileId, activate: true);
    }

    notifyListeners();
    return removed;
  }

  BrowserTab? reopenLastClosedTab({String? profileId}) {
    final targetProfile = profileId ?? _activeProfileId;
    final stack = _closedTabsByProfile[targetProfile];
    if (stack == null || stack.isEmpty) {
      return null;
    }
    final restored = stack.removeLast().copyWith(
      isLoading: false,
      progress: 0.0,
      lastAccessedAt: _clock().toUtc(),
      clearWebViewId: true,
    );
    final list = _tabsByProfile.putIfAbsent(
      targetProfile,
      () => <BrowserTab>[],
    );
    _insertRespectingPinPartition(list, restored);
    _activeTabIdByProfile[targetProfile] = restored.id;
    notifyListeners();
    return restored;
  }

  void closeAllIncognitoTabs({String? profileId}) {
    final targetProfile = profileId ?? _activeProfileId;
    final list = _tabsByProfile[targetProfile];
    if (list == null || list.isEmpty) return;

    final hadIncognito = list.any((t) => t.isIncognito);
    if (!hadIncognito) return;

    final activeId = _activeTabIdByProfile[targetProfile];
    for (final tab in list.where((t) => t.isIncognito)) {
      _removeSplitsOf(tab.id);
    }
    list.removeWhere((t) => t.isIncognito);

    final activeStillPresent =
        activeId != null && list.any((t) => t.id == activeId);
    if (!activeStillPresent) {
      _activeTabIdByProfile[targetProfile] =
          list.isNotEmpty ? list.first.id : null;
    }

    if (list.isEmpty && autoCreateNewTabOnLastClose) {
      _createTabInternal(profileId: targetProfile, activate: true);
    }

    notifyListeners();
  }

  void setPinned(String tabId, bool pinned) {
    final found = _locateTab(tabId);
    if (found == null) return;
    final (profileId, idx, tab) = found;
    if (tab.isPinned == pinned) return;

    final list = _tabsByProfile[profileId]!;
    list.removeAt(idx);
    final updated = tab.copyWith(isPinned: pinned);
    _insertRespectingPinPartition(list, updated);
    // A split is pinned or unpinned as one.
    final split = splitFor(tabId);
    if (split != null) {
      final partnerIdx = list.indexWhere((t) => t.id == split.partnerOf(tabId));
      final partner = list.removeAt(partnerIdx);
      _insertRespectingPinPartition(list, partner.copyWith(isPinned: pinned));
      _normalizeSplits(profileId);
    }
    notifyListeners();
  }

  void reorderTab(int oldIndex, int newIndex, {String? profileId}) {
    final targetProfile = profileId ?? _activeProfileId;
    final list = _tabsByProfile[targetProfile];
    if (list == null || list.isEmpty) return;
    if (oldIndex < 0 || oldIndex >= list.length) return;

    final moving = list[oldIndex];
    final pinnedCount = list.where((t) => t.isPinned).length;
    final int minIdx = moving.isPinned ? 0 : pinnedCount;
    final int maxIdx = moving.isPinned ? pinnedCount - 1 : list.length - 1;
    if (minIdx > maxIdx) return;

    var adjustedTarget = newIndex;
    if (adjustedTarget > oldIndex) {
      adjustedTarget -= 1;
    }
    adjustedTarget = adjustedTarget.clamp(minIdx, maxIdx);
    if (adjustedTarget == oldIndex) return;

    list.removeAt(oldIndex);
    list.insert(adjustedTarget, moving);
    // A split moves as one, and no tab lands between its views.
    final split = splitFor(moving.id);
    if (split != null) {
      final partnerIdx = list.indexWhere(
        (t) => t.id == split.partnerOf(moving.id),
      );
      final partner = list.removeAt(partnerIdx);
      final at = list.indexWhere((t) => t.id == moving.id);
      list.insert(moving.id == split.startId ? at + 1 : at, partner);
    }
    // A tab dropped between another split's views ends up after them.
    _normalizeSplits(targetProfile);
    notifyListeners();
  }

  /// The split [tabId] is in, if any.
  TabSplit? splitFor(String tabId) {
    for (final split in _splits) {
      if (split.contains(tabId)) return split;
    }
    return null;
  }

  /// Splits [pivotId] with [otherId], as Chrome's AddToNewSplit does: the
  /// two keep their order in the strip, [otherId] moving next to
  /// [pivotId], and take [pivotId]'s pinned state.
  TabSplit? createSplit(String pivotId, String otherId) {
    if (pivotId == otherId) return null;
    final pivot = _locateTab(pivotId);
    final other = _locateTab(otherId);
    if (pivot == null || other == null || pivot.$1 != other.$1) return null;
    _removeSplitsOf(pivotId);
    _removeSplitsOf(otherId);
    final list = _tabsByProfile[pivot.$1]!;
    final otherFirst = other.$2 < pivot.$2;
    final split = otherFirst
        ? TabSplit(otherId, pivotId)
        : TabSplit(pivotId, otherId);
    _splits.add(split);
    final moving = list.removeAt(list.indexWhere((t) => t.id == otherId));
    final pivotIdx = list.indexWhere((t) => t.id == pivotId);
    list.insert(
      otherFirst ? pivotIdx : pivotIdx + 1,
      moving.copyWith(isPinned: pivot.$3.isPinned),
    );
    _normalizeSplits(pivot.$1);
    notifyListeners();
    return split;
  }

  /// Splits the active tab with a new tab beside it that offers the other
  /// tabs to choose from (Chrome's NewSplitTab), and shows the new tab.
  BrowserTab? splitActiveWithNewTab({String? profileId}) {
    final targetProfile = profileId ?? _activeProfileId;
    final activeId = _activeTabIdByProfile[targetProfile];
    final active = activeId == null ? null : tabById(activeId);
    if (active == null) return null;
    final list = _tabsByProfile[targetProfile]!;
    // Chrome offers the tab chooser only when there are other tabs, and not
    // in incognito; otherwise the new view is a new tab page.
    final url = !active.isIncognito && list.length > 1
        ? RbRoutes.splitViewNewTab
        : RbRoutes.newTab;
    final created = _createTabInternal(
      profileId: targetProfile,
      url: url,
      isIncognito: active.isIncognito,
      isPinned: active.isPinned,
      activate: true,
    );
    list.remove(created);
    list.insert(list.indexWhere((t) => t.id == active.id) + 1, created);
    _removeSplitsOf(active.id);
    _splits.add(TabSplit(active.id, created.id));
    notifyListeners();
    return created;
  }

  /// Puts [chosenId] in [placeholderId]'s place in its split and closes
  /// [placeholderId], as choosing a tab on the split view's new tab page
  /// does.
  void replaceInSplit(String placeholderId, String chosenId) {
    final split = splitFor(placeholderId);
    final placeholder = _locateTab(placeholderId);
    final chosen = _locateTab(chosenId);
    if (split == null ||
        placeholder == null ||
        chosen == null ||
        placeholder.$1 != chosen.$1) {
      return;
    }
    _removeSplitsOf(chosenId);
    final list = _tabsByProfile[placeholder.$1]!;
    final moving = list.removeAt(list.indexWhere((t) => t.id == chosenId));
    list[list.indexWhere((t) => t.id == placeholderId)] = moving.copyWith(
      isPinned: placeholder.$3.isPinned,
    );
    if (split.startId == placeholderId) {
      split.startId = chosenId;
    } else {
      split.endId = chosenId;
    }
    _activeTabIdByProfile[placeholder.$1] = chosenId;
    _normalizeSplits(placeholder.$1);
    notifyListeners();
  }

  /// Ends the split [tabId] is in; both tabs stay open.
  void separateSplit(String tabId) {
    if (_removeSplitsOf(tabId)) notifyListeners();
  }

  /// Swaps the two views of the split [tabId] is in.
  void reverseSplit(String tabId) {
    final split = splitFor(tabId);
    final found = _locateTab(tabId);
    if (split == null || found == null) return;
    final list = _tabsByProfile[found.$1]!;
    final startIdx = list.indexWhere((t) => t.id == split.startId);
    final end = list.removeAt(startIdx + 1);
    list.insert(startIdx, end);
    final oldStart = split.startId;
    split
      ..startId = split.endId
      ..endId = oldStart
      ..ratio = 1 - split.ratio;
    notifyListeners();
  }

  /// Shows the split [tabId] is in stacked or side by side.
  void setSplitStacked(String tabId, bool stacked) {
    final split = splitFor(tabId);
    if (split == null || split.stacked == stacked) return;
    split.stacked = stacked;
    notifyListeners();
  }

  /// Sets the share of the split [tabId] is in that its start view takes.
  void setSplitRatio(String tabId, double ratio) {
    final split = splitFor(tabId);
    if (split == null) return;
    split.ratio = ratio.clamp(0.2, 0.8);
    notifyListeners();
  }

  /// Puts [tabId] in the place of [viewId], one view of the active split,
  /// as Chrome's "Swap with left view" does; [viewId] leaves the split and
  /// takes [tabId]'s place in the strip.
  void swapIntoSplit(String tabId, String viewId) {
    final split = splitFor(viewId);
    final found = _locateTab(tabId);
    final view = _locateTab(viewId);
    if (split == null ||
        found == null ||
        view == null ||
        found.$1 != view.$1 ||
        split.contains(tabId)) {
      return;
    }
    _removeSplitsOf(tabId);
    final list = _tabsByProfile[found.$1]!;
    final tabIdx = list.indexWhere((t) => t.id == tabId);
    final viewIdx = list.indexWhere((t) => t.id == viewId);
    final tab = list[tabIdx];
    final viewTab = list[viewIdx];
    list[viewIdx] = tab.copyWith(isPinned: viewTab.isPinned);
    list[tabIdx] = viewTab.copyWith(isPinned: tab.isPinned);
    if (split.startId == viewId) {
      split.startId = tabId;
    } else {
      split.endId = tabId;
    }
    if (_activeTabIdByProfile[found.$1] == viewId) {
      _activeTabIdByProfile[found.$1] = tabId;
    }
    _normalizeSplits(found.$1);
    notifyListeners();
  }

  bool _removeSplitsOf(String tabId) {
    final before = _splits.length;
    _splits.removeWhere((s) => s.contains(tabId));
    return _splits.length != before;
  }

  /// Keeps each split's views next to each other, start first, sharing a
  /// pinned state; drops a split that lost a view.
  void _normalizeSplits(String profileId) {
    final list = _tabsByProfile[profileId];
    if (list == null) return;
    final ids = list.map((t) => t.id).toSet();
    _splits.removeWhere(
      (s) =>
          (ids.contains(s.startId) && !ids.contains(s.endId)) ||
          (!ids.contains(s.startId) && ids.contains(s.endId)),
    );
    for (final split in _splits) {
      if (!ids.contains(split.startId)) continue;
      final startIdx = list.indexWhere((t) => t.id == split.startId);
      final endIdx = list.indexWhere((t) => t.id == split.endId);
      if (endIdx == startIdx + 1 &&
          list[endIdx].isPinned == list[startIdx].isPinned) {
        continue;
      }
      final end = list.removeAt(endIdx);
      final start = list.indexWhere((t) => t.id == split.startId);
      list.insert(start + 1, end.copyWith(isPinned: list[start].isPinned));
    }
  }

  OmniboxResolution navigateFromOmnibox(
    String tabId,
    String rawInput, {
    String searchEngineUrl = kDefaultSearchEngineUrl,
  }) {
    final resolution = resolveOmniboxInput(
      rawInput,
      searchEngineUrl: searchEngineUrl,
    );
    final found = _locateTab(tabId);
    if (found == null) {
      return resolution;
    }
    final (profileId, idx, current) = found;

    final String nextTitle;
    final bool isLoading;
    final double progress;
    if (resolution.type == OmniboxResolutionType.internalUrl) {
      final match = InternalUrlRouter.parse(resolution.resolvedUrl);
      nextTitle = InternalUrlRouter.titleFor(match);
      isLoading = false;
      progress = 1.0;
    } else {
      nextTitle = resolution.resolvedUrl;
      isLoading = true;
      progress = 0.05;
    }

    _tabsByProfile[profileId]![idx] = current.copyWith(
      url: resolution.resolvedUrl,
      title: nextTitle,
      isLoading: isLoading,
      progress: progress,
      lastAccessedAt: _clock().toUtc(),
    );
    notifyListeners();
    return resolution;
  }

  void attachWebView(String tabId, int webViewId) {
    final found = _locateTab(tabId);
    if (found == null) return;
    final (profileId, idx, current) = found;
    if (current.webViewId == webViewId) return;
    _tabsByProfile[profileId]![idx] = current.copyWith(webViewId: webViewId);
    notifyListeners();
  }

  void handleWebViewEvent(String tabId, WebViewEvent event) {
    final found = _locateTab(tabId);
    if (found == null) return;
    final (profileId, idx, current) = found;
    final list = _tabsByProfile[profileId]!;

    switch (event) {
      case PageContextMenuEvent():
      case BrowserShortcutEvent():
        break;
      case PageStartedEvent():
        final normalizedUrl = InternalUrlRouter.isChromeUrl(event.url)
            ? InternalUrlRouter.redirectChromeToRb(event.url)
            : event.url;
        final isInternal = InternalUrlRouter.isInternalUrl(normalizedUrl);
        list[idx] = current.copyWith(
          url: normalizedUrl,
          title: isInternal
              ? InternalUrlRouter.titleFor(
                  InternalUrlRouter.parse(normalizedUrl),
                )
              : current.title,
          isLoading: !isInternal,
          progress: isInternal ? 1.0 : 0.05,
          lastAccessedAt: _clock().toUtc(),
        );
        notifyListeners();
      case PageFinishedEvent():
        final normalizedUrl = InternalUrlRouter.isChromeUrl(event.url)
            ? InternalUrlRouter.redirectChromeToRb(event.url)
            : event.url;
        final isInternal = InternalUrlRouter.isInternalUrl(normalizedUrl);
        final nextTitle = isInternal
            ? InternalUrlRouter.titleFor(InternalUrlRouter.parse(normalizedUrl))
            : ((event.title != null && event.title!.trim().isNotEmpty)
                  ? event.title!.trim()
                  : (current.title.isNotEmpty
                        ? current.title
                        : normalizedUrl));
        final updated = current.copyWith(
          url: normalizedUrl,
          title: nextTitle,
          isLoading: false,
          progress: 1.0,
          canGoBack: event.canGoBack ?? current.canGoBack,
          canGoForward: event.canGoForward ?? current.canGoForward,
          lastAccessedAt: _clock().toUtc(),
        );
        list[idx] = updated;
        notifyListeners();
        final lowerUrl = normalizedUrl.toLowerCase();
        if (!updated.isIncognito &&
            (lowerUrl.startsWith('http://') ||
                lowerUrl.startsWith('https://'))) {
          _onPageCommitted?.call(updated);
        }
      case ProgressChangedEvent():
        final clampedProgress = (event.progress / 100.0).clamp(0.0, 1.0);
        list[idx] = current.copyWith(
          progress: clampedProgress,
          isLoading: event.progress < 100,
        );
        notifyListeners();
      case TitleChangedEvent():
        final trimmed = event.title.trim();
        if (trimmed.isEmpty || trimmed == current.title) return;
        list[idx] = current.copyWith(title: trimmed);
        notifyListeners();
      case FaviconChangedEvent():
        list[idx] = current.copyWith(
          faviconUrl: event.faviconUrl,
          clearFaviconUrl: event.faviconUrl == null,
          faviconBase64: event.faviconBase64,
          clearFaviconBase64: event.faviconBase64 == null,
        );
        notifyListeners();
      case FindResultEvent():
      case DownloadRequestedEvent():
      case CwsInstallRequestedEvent():
      case CwsApiCallEvent():
      case ExtensionApiCallEvent():
      case FullscreenChangedEvent():
      case MediaStateChangedEvent():
      case CreateWindowEvent():
      case CloseWindowEvent():
      case HttpAuthRequestEvent():
      case ExtensionPageSizeEvent():
      case ExtensionMenuItemClickedEvent():
        break;
    }
  }

  void updateTab(
    String tabId, {
    String? url,
    String? title,
    bool? isLoading,
    double? progress,
    bool? canGoBack,
    bool? canGoForward,
    String? faviconUrl,
    bool clearFaviconUrl = false,
    String? faviconBase64,
    bool clearFaviconBase64 = false,
    int? webViewId,
    bool clearWebViewId = false,
  }) {
    final found = _locateTab(tabId);
    if (found == null) return;
    final (profileId, idx, current) = found;
    _tabsByProfile[profileId]![idx] = current.copyWith(
      url: url,
      title: title,
      isLoading: isLoading,
      progress: progress,
      canGoBack: canGoBack,
      canGoForward: canGoForward,
      faviconUrl: faviconUrl,
      clearFaviconUrl: clearFaviconUrl,
      faviconBase64: faviconBase64,
      clearFaviconBase64: clearFaviconBase64,
      webViewId: webViewId,
      clearWebViewId: clearWebViewId,
    );
    notifyListeners();
  }

  static OmniboxResolution resolveOmniboxInput(
    String rawInput, {
    String searchEngineUrl = kDefaultSearchEngineUrl,
  }) {
    final trimmed = rawInput.trim();
    if (trimmed.isEmpty) {
      return OmniboxResolution(
        type: OmniboxResolutionType.internalUrl,
        resolvedUrl: RbRoutes.newTab,
        rawInput: rawInput,
      );
    }

    if (InternalUrlRouter.isInternalUrl(trimmed)) {
      final redirected = InternalUrlRouter.redirectChromeToRb(trimmed);
      return OmniboxResolution(
        type: OmniboxResolutionType.internalUrl,
        resolvedUrl: redirected,
        rawInput: rawInput,
        wasRedirectedFromChrome: InternalUrlRouter.isChromeUrl(trimmed),
      );
    }

    // view-source: and a web address, typed with or without its scheme, as
    // Chrome takes it.
    if (trimmed.toLowerCase().startsWith(kViewSourcePrefix)) {
      final inner = resolveOmniboxInput(
        trimmed.substring(kViewSourcePrefix.length),
        searchEngineUrl: searchEngineUrl,
      );
      final target = inner.type == OmniboxResolutionType.webUrl
          ? viewSourceTarget(viewSourceUrlFor(inner.resolvedUrl))
          : null;
      if (target != null) {
        return OmniboxResolution(
          type: OmniboxResolutionType.webUrl,
          resolvedUrl: viewSourceUrlFor(target),
          rawInput: rawInput,
        );
      }
    }

    if (_explicitWebSchemeRegex.hasMatch(trimmed)) {
      return OmniboxResolution(
        type: OmniboxResolutionType.webUrl,
        resolvedUrl: trimmed,
        rawInput: rawInput,
      );
    }

    final hasWhitespace = RegExp(r'\s').hasMatch(trimmed);
    if (!hasWhitespace) {
      final hostCheck = _classifyBareAuthority(trimmed);
      if (hostCheck != null) {
        return OmniboxResolution(
          type: OmniboxResolutionType.webUrl,
          resolvedUrl: '$hostCheck://$trimmed',
          rawInput: rawInput,
        );
      }
    }

    final encodedQuery = Uri.encodeQueryComponent(trimmed);
    final resolvedSearch = searchEngineUrl.contains('{query}')
        ? searchEngineUrl.replaceAll('{query}', encodedQuery)
        : '$searchEngineUrl$encodedQuery';
    return OmniboxResolution(
      type: OmniboxResolutionType.searchQuery,
      resolvedUrl: resolvedSearch,
      rawInput: rawInput,
    );
  }

  static SiteInfo buildSiteInfo(
    BrowserTab tab, {
    List<String> activeExtensionIds = const <String>[],
  }) {
    final trimmed = tab.url.trim();
    if (InternalUrlRouter.isInternalUrl(trimmed)) {
      final match = InternalUrlRouter.parse(trimmed);
      final parsed = Uri.tryParse(match.canonicalUrl);
      return SiteInfo(
        url: match.canonicalUrl,
        host: parsed?.host ?? 'rogue',
        isSecure: true,
        isInternal: true,
        securityLabel: 'Rogue Browser page',
        activeExtensionIds: activeExtensionIds,
      );
    }

    final parsed = Uri.tryParse(trimmed);
    final scheme = parsed?.scheme.toLowerCase() ?? '';
    final host = (parsed?.host.isNotEmpty ?? false) ? parsed!.host : trimmed;

    if (scheme == 'https') {
      return SiteInfo(
        url: trimmed,
        host: host,
        isSecure: true,
        isInternal: false,
        securityLabel: 'Connection is secure',
        activeExtensionIds: activeExtensionIds,
      );
    }

    // A local or shared file, as Chrome describes one: a file: URL, or a
    // content: URI another app handed over (Files' "Open with").
    if (scheme == 'file' || scheme == 'content') {
      return SiteInfo(
        url: trimmed,
        host: host,
        isSecure: false,
        isInternal: false,
        isFile: true,
        securityLabel: "You're viewing a local or shared file",
        activeExtensionIds: activeExtensionIds,
      );
    }

    if (scheme == 'about' || scheme == 'data') {
      return SiteInfo(
        url: trimmed,
        host: host,
        isSecure: false,
        isInternal: false,
        securityLabel: 'Local or special page',
        activeExtensionIds: activeExtensionIds,
      );
    }

    return SiteInfo(
      url: trimmed,
      host: host,
      isSecure: false,
      isInternal: false,
      securityLabel: 'Not secure',
      activeExtensionIds: activeExtensionIds,
    );
  }

  BrowserTab _createTabInternal({
    required String profileId,
    String? url,
    String? title,
    bool isIncognito = false,
    bool isPinned = false,
    bool activate = true,
  }) {
    _tabCounter += 1;
    final rawUrl = (url == null || url.trim().isEmpty)
        ? RbRoutes.newTab
        : url.trim();
    final normalizedUrl = InternalUrlRouter.isChromeUrl(rawUrl)
        ? InternalUrlRouter.redirectChromeToRb(rawUrl)
        : rawUrl;

    final String resolvedTitle;
    if (title != null && title.trim().isNotEmpty) {
      resolvedTitle = title.trim();
    } else if (InternalUrlRouter.isInternalUrl(normalizedUrl)) {
      resolvedTitle = InternalUrlRouter.titleFor(
        InternalUrlRouter.parse(normalizedUrl),
      );
    } else if (isIncognito) {
      resolvedTitle = 'New Incognito Tab';
    } else {
      resolvedTitle = normalizedUrl;
    }

    final tab = BrowserTab(
      id: 'tab_${profileId}_$_tabCounter',
      profileId: profileId,
      url: normalizedUrl,
      title: resolvedTitle,
      isIncognito: isIncognito,
      isPinned: isPinned,
      lastAccessedAt: _clock().toUtc(),
    );

    final list = _tabsByProfile.putIfAbsent(profileId, () => <BrowserTab>[]);
    _insertRespectingPinPartition(list, tab);
    if (activate || _activeTabIdByProfile[profileId] == null) {
      _activeTabIdByProfile[profileId] = tab.id;
    }
    return tab;
  }

  void _insertRespectingPinPartition(List<BrowserTab> list, BrowserTab tab) {
    if (tab.isPinned) {
      var insertIdx = 0;
      while (insertIdx < list.length && list[insertIdx].isPinned) {
        insertIdx += 1;
      }
      list.insert(insertIdx, tab);
    } else {
      list.add(tab);
    }
  }

  (String, int, BrowserTab)? _locateTab(String tabId) {
    for (final entry in _tabsByProfile.entries) {
      final idx = entry.value.indexWhere((t) => t.id == tabId);
      if (idx >= 0) {
        return (entry.key, idx, entry.value[idx]);
      }
    }
    return null;
  }

  static String? _classifyBareAuthority(String input) {
    final authorityEnd = input.indexOfAny(<String>['/', '?', '#']);
    final authority =
        authorityEnd >= 0 ? input.substring(0, authorityEnd) : input;
    if (authority.isEmpty || authority.contains('@')) {
      return null;
    }

    if (authority.startsWith('[')) {
      final closeBracket = authority.indexOf(']');
      if (closeBracket <= 1) {
        return null;
      }
      final ipv6Inner = authority.substring(1, closeBracket);
      final remainder = authority.substring(closeBracket + 1);
      if (remainder.isNotEmpty) {
        if (!remainder.startsWith(':')) {
          return null;
        }
        final portStr = remainder.substring(1);
        if (!RegExp(r'^\d{1,5}$').hasMatch(portStr)) {
          return null;
        }
        final port = int.tryParse(portStr);
        if (port == null || port < 1 || port > 65535) {
          return null;
        }
      }
      try {
        Uri.parseIPv6Address(ipv6Inner);
        return 'http';
      } on FormatException {
        return null;
      }
    }

    String host = authority;
    final colonIdx = authority.lastIndexOf(':');
    if (colonIdx >= 0) {
      host = authority.substring(0, colonIdx);
      final portStr = authority.substring(colonIdx + 1);
      if (!RegExp(r'^\d{1,5}$').hasMatch(portStr)) {
        return null;
      }
      final port = int.tryParse(portStr);
      if (port == null || port < 1 || port > 65535) {
        return null;
      }
    }

    if (host.isEmpty) return null;
    if (host.toLowerCase() == 'localhost') {
      return 'http';
    }

    final ipv4Match = _ipv4HostRegex.firstMatch(host);
    if (ipv4Match != null) {
      for (var i = 1; i <= 4; i++) {
        final octet = int.tryParse(ipv4Match.group(i)!);
        if (octet == null || octet < 0 || octet > 255) {
          return null;
        }
      }
      return 'http';
    }

    if (!host.contains('.')) {
      return null;
    }

    final labels = host.split('.');
    if (labels.length < 2) {
      return null;
    }
    for (final label in labels) {
      if (!_domainLabelRegex.hasMatch(label)) {
        return null;
      }
    }
    if (!_tldRegex.hasMatch(labels.last)) {
      return null;
    }

    return 'https';
  }
}

extension on String {
  int indexOfAny(List<String> needles) {
    var best = -1;
    for (final needle in needles) {
      final idx = indexOf(needle);
      if (idx >= 0 && (best < 0 || idx < best)) {
        best = idx;
      }
    }
    return best;
  }
}
