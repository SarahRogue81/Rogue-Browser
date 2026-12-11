import 'package:flutter/foundation.dart';

const String kDefaultDesktopUserAgent =
    'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/136.0.0.0 Safari/537.36';

const String kDefaultSearchEngineUrl = 'https://www.google.com/search?q={query}';

enum AppThemeMode {
  system,
  light,
  dark;

  static AppThemeMode fromName(String? value) {
    return AppThemeMode.values.firstWhere(
      (e) => e.name == value,
      orElse: () => AppThemeMode.system,
    );
  }
}

/// What a profile opens when Rogue starts, as Chrome's "On startup".
enum StartupMode {
  /// Open the new tab page.
  newTabPage,

  /// Continue where you left off: the profile's tabs from last time.
  continueWhereLeftOff,

  /// Open a specific page or set of pages ([AppSettings.startupPages]).
  specificPages;

  static StartupMode fromName(String? value) {
    return StartupMode.values.firstWhere(
      (e) => e.name == value,
      orElse: () => StartupMode.newTabPage,
    );
  }
}

@immutable
class AppSettings {
  const AppSettings({
    this.askBeforeDownloading = false,
    this.showDownloadsWhenDone = true,
    this.downloadTreeUri,
    this.downloadDisplayPath,
    this.defaultSearchEngineUrl = kDefaultSearchEngineUrl,
    this.defaultSearchEngineName = 'Google',
    this.themeMode = AppThemeMode.system,
    this.showBookmarksBar = true,
    this.desktopUserAgent = true,
    this.customUserAgent = kDefaultDesktopUserAgent,
    this.blockThirdPartyCookies = false,
    this.doNotTrack = false,
    this.clearHistoryOnExit = false,
    this.startupMode = StartupMode.newTabPage,
    this.startupPages = const <String>[],
    this.mutedSites = const <String>[],
  });

  final bool askBeforeDownloading;
  final bool showDownloadsWhenDone;
  final String? downloadTreeUri;
  final String? downloadDisplayPath;
  final String defaultSearchEngineUrl;
  final String defaultSearchEngineName;
  final AppThemeMode themeMode;
  final bool showBookmarksBar;
  final bool desktopUserAgent;
  final String customUserAgent;
  final bool blockThirdPartyCookies;
  final bool doNotTrack;
  final bool clearHistoryOnExit;
  final StartupMode startupMode;

  /// The pages [StartupMode.specificPages] opens, in order.
  final List<String> startupPages;

  /// The origins whose sound is muted ("Mute site"; Chrome's SOUND content
  /// setting, kept per top-frame origin).
  final List<String> mutedSites;

  AppSettings copyWith({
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
    StartupMode? startupMode,
    List<String>? startupPages,
    List<String>? mutedSites,
  }) {
    return AppSettings(
      askBeforeDownloading: askBeforeDownloading ?? this.askBeforeDownloading,
      showDownloadsWhenDone:
          showDownloadsWhenDone ?? this.showDownloadsWhenDone,
      downloadTreeUri: clearDownloadTreeUri
          ? null
          : (downloadTreeUri ?? this.downloadTreeUri),
      downloadDisplayPath: clearDownloadDisplayPath
          ? null
          : (downloadDisplayPath ?? this.downloadDisplayPath),
      defaultSearchEngineUrl:
          defaultSearchEngineUrl ?? this.defaultSearchEngineUrl,
      defaultSearchEngineName:
          defaultSearchEngineName ?? this.defaultSearchEngineName,
      themeMode: themeMode ?? this.themeMode,
      showBookmarksBar: showBookmarksBar ?? this.showBookmarksBar,
      desktopUserAgent: desktopUserAgent ?? this.desktopUserAgent,
      customUserAgent: customUserAgent ?? this.customUserAgent,
      blockThirdPartyCookies:
          blockThirdPartyCookies ?? this.blockThirdPartyCookies,
      doNotTrack: doNotTrack ?? this.doNotTrack,
      clearHistoryOnExit: clearHistoryOnExit ?? this.clearHistoryOnExit,
      startupMode: startupMode ?? this.startupMode,
      startupPages: startupPages ?? this.startupPages,
      mutedSites: mutedSites ?? this.mutedSites,
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'askBeforeDownloading': askBeforeDownloading,
      'showDownloadsWhenDone': showDownloadsWhenDone,
      'downloadTreeUri': downloadTreeUri,
      'downloadDisplayPath': downloadDisplayPath,
      'defaultSearchEngineUrl': defaultSearchEngineUrl,
      'defaultSearchEngineName': defaultSearchEngineName,
      'themeMode': themeMode.name,
      'showBookmarksBar': showBookmarksBar,
      'desktopUserAgent': desktopUserAgent,
      'customUserAgent': customUserAgent,
      'blockThirdPartyCookies': blockThirdPartyCookies,
      'doNotTrack': doNotTrack,
      'clearHistoryOnExit': clearHistoryOnExit,
      'startupMode': startupMode.name,
      'startupPages': startupPages,
      'mutedSites': mutedSites,
    };
  }

  factory AppSettings.fromJson(Map<String, dynamic> json) {
    return AppSettings(
      askBeforeDownloading: json['askBeforeDownloading'] as bool? ?? false,
      showDownloadsWhenDone: json['showDownloadsWhenDone'] as bool? ?? true,
      downloadTreeUri: json['downloadTreeUri'] as String?,
      downloadDisplayPath: json['downloadDisplayPath'] as String?,
      defaultSearchEngineUrl:
          json['defaultSearchEngineUrl'] as String? ?? kDefaultSearchEngineUrl,
      defaultSearchEngineName:
          json['defaultSearchEngineName'] as String? ?? 'Google',
      themeMode: AppThemeMode.fromName(json['themeMode'] as String?),
      showBookmarksBar: json['showBookmarksBar'] as bool? ?? true,
      desktopUserAgent: json['desktopUserAgent'] as bool? ?? true,
      customUserAgent:
          json['customUserAgent'] as String? ?? kDefaultDesktopUserAgent,
      blockThirdPartyCookies: json['blockThirdPartyCookies'] as bool? ?? false,
      doNotTrack: json['doNotTrack'] as bool? ?? false,
      clearHistoryOnExit: json['clearHistoryOnExit'] as bool? ?? false,
      startupMode: StartupMode.fromName(json['startupMode'] as String?),
      startupPages: List<String>.unmodifiable(
        (json['startupPages'] as List?)?.whereType<String>() ??
            const <String>[],
      ),
      mutedSites: List<String>.unmodifiable(
        (json['mutedSites'] as List?)?.whereType<String>() ?? const <String>[],
      ),
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is AppSettings &&
        other.askBeforeDownloading == askBeforeDownloading &&
        other.showDownloadsWhenDone == showDownloadsWhenDone &&
        other.downloadTreeUri == downloadTreeUri &&
        other.downloadDisplayPath == downloadDisplayPath &&
        other.defaultSearchEngineUrl == defaultSearchEngineUrl &&
        other.defaultSearchEngineName == defaultSearchEngineName &&
        other.themeMode == themeMode &&
        other.showBookmarksBar == showBookmarksBar &&
        other.desktopUserAgent == desktopUserAgent &&
        other.customUserAgent == customUserAgent &&
        other.blockThirdPartyCookies == blockThirdPartyCookies &&
        other.doNotTrack == doNotTrack &&
        other.clearHistoryOnExit == clearHistoryOnExit &&
        other.startupMode == startupMode &&
        listEquals(other.startupPages, startupPages) &&
        listEquals(other.mutedSites, mutedSites);
  }

  @override
  int get hashCode => Object.hash(
        askBeforeDownloading,
        showDownloadsWhenDone,
        downloadTreeUri,
        downloadDisplayPath,
        defaultSearchEngineUrl,
        defaultSearchEngineName,
        themeMode,
        showBookmarksBar,
        desktopUserAgent,
        customUserAgent,
        blockThirdPartyCookies,
        doNotTrack,
        clearHistoryOnExit,
        startupMode,
        Object.hashAll(startupPages),
        Object.hashAll(mutedSites),
      );
}

@immutable
class UserProfile {
  const UserProfile({
    required this.id,
    required this.name,
    this.avatarColorValue = 0xFF1A73E8,
    this.avatarIcon = 'person',
    this.isDefault = false,
    required this.createdAt,
    this.settings = const AppSettings(),
  });

  final String id;
  final String name;
  final int avatarColorValue;
  final String avatarIcon;
  final bool isDefault;
  final DateTime createdAt;
  final AppSettings settings;

  UserProfile copyWith({
    String? id,
    String? name,
    int? avatarColorValue,
    String? avatarIcon,
    bool? isDefault,
    DateTime? createdAt,
    AppSettings? settings,
  }) {
    return UserProfile(
      id: id ?? this.id,
      name: name ?? this.name,
      avatarColorValue: avatarColorValue ?? this.avatarColorValue,
      avatarIcon: avatarIcon ?? this.avatarIcon,
      isDefault: isDefault ?? this.isDefault,
      createdAt: createdAt ?? this.createdAt,
      settings: settings ?? this.settings,
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'id': id,
      'name': name,
      'avatarColorValue': avatarColorValue,
      'avatarIcon': avatarIcon,
      'isDefault': isDefault,
      'createdAt': createdAt.toUtc().toIso8601String(),
      'settings': settings.toJson(),
    };
  }

  factory UserProfile.fromJson(Map<String, dynamic> json) {
    final settingsRaw = json['settings'];
    return UserProfile(
      id: json['id'] as String,
      name: json['name'] as String,
      avatarColorValue: (json['avatarColorValue'] as num?)?.toInt() ?? 0xFF1A73E8,
      avatarIcon: json['avatarIcon'] as String? ?? 'person',
      isDefault: json['isDefault'] as bool? ?? false,
      createdAt: DateTime.parse(json['createdAt'] as String),
      settings: settingsRaw is Map
          ? AppSettings.fromJson(Map<String, dynamic>.from(settingsRaw))
          : const AppSettings(),
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is UserProfile &&
        other.id == id &&
        other.name == name &&
        other.avatarColorValue == avatarColorValue &&
        other.avatarIcon == avatarIcon &&
        other.isDefault == isDefault &&
        other.createdAt.toUtc() == createdAt.toUtc() &&
        other.settings == settings;
  }

  @override
  int get hashCode => Object.hash(
        id,
        name,
        avatarColorValue,
        avatarIcon,
        isDefault,
        createdAt.toUtc(),
        settings,
      );
}

@immutable
class BrowserTab {
  const BrowserTab({
    required this.id,
    required this.profileId,
    required this.url,
    required this.title,
    this.isIncognito = false,
    this.isPinned = false,
    this.isLoading = false,
    this.progress = 0.0,
    this.canGoBack = false,
    this.canGoForward = false,
    this.faviconUrl,
    this.faviconBase64,
    this.lastAccessedAt,
    this.webViewId,
  });

  final String id;
  final String profileId;
  final String url;
  final String title;
  final bool isIncognito;
  final bool isPinned;
  final bool isLoading;
  final double progress;
  final bool canGoBack;
  final bool canGoForward;
  final String? faviconUrl;
  final String? faviconBase64;
  final DateTime? lastAccessedAt;
  final int? webViewId;

  BrowserTab copyWith({
    String? id,
    String? profileId,
    String? url,
    String? title,
    bool? isIncognito,
    bool? isPinned,
    bool? isLoading,
    double? progress,
    bool? canGoBack,
    bool? canGoForward,
    String? faviconUrl,
    bool clearFaviconUrl = false,
    String? faviconBase64,
    bool clearFaviconBase64 = false,
    DateTime? lastAccessedAt,
    bool clearLastAccessedAt = false,
    int? webViewId,
    bool clearWebViewId = false,
  }) {
    return BrowserTab(
      id: id ?? this.id,
      profileId: profileId ?? this.profileId,
      url: url ?? this.url,
      title: title ?? this.title,
      isIncognito: isIncognito ?? this.isIncognito,
      isPinned: isPinned ?? this.isPinned,
      isLoading: isLoading ?? this.isLoading,
      progress: progress ?? this.progress,
      canGoBack: canGoBack ?? this.canGoBack,
      canGoForward: canGoForward ?? this.canGoForward,
      faviconUrl: clearFaviconUrl ? null : (faviconUrl ?? this.faviconUrl),
      faviconBase64:
          clearFaviconBase64 ? null : (faviconBase64 ?? this.faviconBase64),
      lastAccessedAt:
          clearLastAccessedAt ? null : (lastAccessedAt ?? this.lastAccessedAt),
      webViewId: clearWebViewId ? null : (webViewId ?? this.webViewId),
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'id': id,
      'profileId': profileId,
      'url': url,
      'title': title,
      'isIncognito': isIncognito,
      'isPinned': isPinned,
      'isLoading': isLoading,
      'progress': progress,
      'canGoBack': canGoBack,
      'canGoForward': canGoForward,
      'faviconUrl': faviconUrl,
      'faviconBase64': faviconBase64,
      'lastAccessedAt': lastAccessedAt?.toUtc().toIso8601String(),
      'webViewId': webViewId,
    };
  }

  factory BrowserTab.fromJson(Map<String, dynamic> json) {
    final lastAccessedRaw = json['lastAccessedAt'] as String?;
    return BrowserTab(
      id: json['id'] as String,
      profileId: json['profileId'] as String,
      url: json['url'] as String,
      title: json['title'] as String? ?? '',
      isIncognito: json['isIncognito'] as bool? ?? false,
      isPinned: json['isPinned'] as bool? ?? false,
      isLoading: json['isLoading'] as bool? ?? false,
      progress: (json['progress'] as num?)?.toDouble() ?? 0.0,
      canGoBack: json['canGoBack'] as bool? ?? false,
      canGoForward: json['canGoForward'] as bool? ?? false,
      faviconUrl: json['faviconUrl'] as String?,
      faviconBase64: json['faviconBase64'] as String?,
      lastAccessedAt:
          lastAccessedRaw != null ? DateTime.parse(lastAccessedRaw) : null,
      webViewId: (json['webViewId'] as num?)?.toInt(),
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is BrowserTab &&
        other.id == id &&
        other.profileId == profileId &&
        other.url == url &&
        other.title == title &&
        other.isIncognito == isIncognito &&
        other.isPinned == isPinned &&
        other.isLoading == isLoading &&
        other.progress == progress &&
        other.canGoBack == canGoBack &&
        other.canGoForward == canGoForward &&
        other.faviconUrl == faviconUrl &&
        other.faviconBase64 == faviconBase64 &&
        other.lastAccessedAt?.toUtc() == lastAccessedAt?.toUtc() &&
        other.webViewId == webViewId;
  }

  @override
  int get hashCode => Object.hash(
        id,
        profileId,
        url,
        title,
        isIncognito,
        isPinned,
        isLoading,
        progress,
        canGoBack,
        canGoForward,
        faviconUrl,
        faviconBase64,
        lastAccessedAt?.toUtc(),
        webViewId,
      );
}

@immutable
class BookmarkItem {
  const BookmarkItem({
    required this.id,
    required this.profileId,
    required this.title,
    required this.url,
    this.folderId,
    this.showOnBar = true,
    this.faviconUrl,
    required this.createdAt,
  });

  final String id;
  final String profileId;
  final String title;
  final String url;
  final String? folderId;
  final bool showOnBar;
  final String? faviconUrl;
  final DateTime createdAt;

  BookmarkItem copyWith({
    String? id,
    String? profileId,
    String? title,
    String? url,
    String? folderId,
    bool clearFolderId = false,
    bool? showOnBar,
    String? faviconUrl,
    bool clearFaviconUrl = false,
    DateTime? createdAt,
  }) {
    return BookmarkItem(
      id: id ?? this.id,
      profileId: profileId ?? this.profileId,
      title: title ?? this.title,
      url: url ?? this.url,
      folderId: clearFolderId ? null : (folderId ?? this.folderId),
      showOnBar: showOnBar ?? this.showOnBar,
      faviconUrl: clearFaviconUrl ? null : (faviconUrl ?? this.faviconUrl),
      createdAt: createdAt ?? this.createdAt,
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'id': id,
      'profileId': profileId,
      'title': title,
      'url': url,
      'folderId': folderId,
      'showOnBar': showOnBar,
      'faviconUrl': faviconUrl,
      'createdAt': createdAt.toUtc().toIso8601String(),
    };
  }

  factory BookmarkItem.fromJson(Map<String, dynamic> json) {
    return BookmarkItem(
      id: json['id'] as String,
      profileId: json['profileId'] as String,
      title: json['title'] as String,
      url: json['url'] as String,
      folderId: json['folderId'] as String?,
      showOnBar: json['showOnBar'] as bool? ?? true,
      faviconUrl: json['faviconUrl'] as String?,
      createdAt: DateTime.parse(json['createdAt'] as String),
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is BookmarkItem &&
        other.id == id &&
        other.profileId == profileId &&
        other.title == title &&
        other.url == url &&
        other.folderId == folderId &&
        other.showOnBar == showOnBar &&
        other.faviconUrl == faviconUrl &&
        other.createdAt.toUtc() == createdAt.toUtc();
  }

  @override
  int get hashCode => Object.hash(
        id,
        profileId,
        title,
        url,
        folderId,
        showOnBar,
        faviconUrl,
        createdAt.toUtc(),
      );
}

@immutable
class HistoryEntry {
  const HistoryEntry({
    required this.id,
    required this.profileId,
    required this.url,
    required this.title,
    required this.visitedAt,
    this.visitCount = 1,
  });

  final String id;
  final String profileId;
  final String url;
  final String title;
  final DateTime visitedAt;
  final int visitCount;

  HistoryEntry copyWith({
    String? id,
    String? profileId,
    String? url,
    String? title,
    DateTime? visitedAt,
    int? visitCount,
  }) {
    return HistoryEntry(
      id: id ?? this.id,
      profileId: profileId ?? this.profileId,
      url: url ?? this.url,
      title: title ?? this.title,
      visitedAt: visitedAt ?? this.visitedAt,
      visitCount: visitCount ?? this.visitCount,
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'id': id,
      'profileId': profileId,
      'url': url,
      'title': title,
      'visitedAt': visitedAt.toUtc().toIso8601String(),
      'visitCount': visitCount,
    };
  }

  factory HistoryEntry.fromJson(Map<String, dynamic> json) {
    return HistoryEntry(
      id: json['id'] as String,
      profileId: json['profileId'] as String,
      url: json['url'] as String,
      title: json['title'] as String? ?? '',
      visitedAt: DateTime.parse(json['visitedAt'] as String),
      visitCount: (json['visitCount'] as num?)?.toInt() ?? 1,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is HistoryEntry &&
        other.id == id &&
        other.profileId == profileId &&
        other.url == url &&
        other.title == title &&
        other.visitedAt.toUtc() == visitedAt.toUtc() &&
        other.visitCount == visitCount;
  }

  @override
  int get hashCode => Object.hash(
        id,
        profileId,
        url,
        title,
        visitedAt.toUtc(),
        visitCount,
      );
}

enum DownloadStatus {
  pending,
  inProgress,
  completed,
  failed,
  cancelled;

  static DownloadStatus fromName(String? value) {
    return DownloadStatus.values.firstWhere(
      (e) => e.name == value,
      orElse: () => DownloadStatus.pending,
    );
  }
}

@immutable
class DownloadItem {
  const DownloadItem({
    required this.id,
    required this.profileId,
    required this.url,
    required this.fileName,
    required this.mimeType,
    this.targetUri,
    this.bytesReceived = 0,
    this.totalBytes,
    this.status = DownloadStatus.pending,
    this.errorMessage,
    required this.startedAt,
    this.completedAt,
  });

  final String id;
  final String profileId;
  final String url;
  final String fileName;
  final String mimeType;
  final String? targetUri;
  final int bytesReceived;
  final int? totalBytes;
  final DownloadStatus status;
  final String? errorMessage;
  final DateTime startedAt;
  final DateTime? completedAt;

  DownloadItem copyWith({
    String? id,
    String? profileId,
    String? url,
    String? fileName,
    String? mimeType,
    String? targetUri,
    bool clearTargetUri = false,
    int? bytesReceived,
    int? totalBytes,
    bool clearTotalBytes = false,
    DownloadStatus? status,
    String? errorMessage,
    bool clearErrorMessage = false,
    DateTime? startedAt,
    DateTime? completedAt,
    bool clearCompletedAt = false,
  }) {
    return DownloadItem(
      id: id ?? this.id,
      profileId: profileId ?? this.profileId,
      url: url ?? this.url,
      fileName: fileName ?? this.fileName,
      mimeType: mimeType ?? this.mimeType,
      targetUri: clearTargetUri ? null : (targetUri ?? this.targetUri),
      bytesReceived: bytesReceived ?? this.bytesReceived,
      totalBytes: clearTotalBytes ? null : (totalBytes ?? this.totalBytes),
      status: status ?? this.status,
      errorMessage:
          clearErrorMessage ? null : (errorMessage ?? this.errorMessage),
      startedAt: startedAt ?? this.startedAt,
      completedAt: clearCompletedAt ? null : (completedAt ?? this.completedAt),
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'id': id,
      'profileId': profileId,
      'url': url,
      'fileName': fileName,
      'mimeType': mimeType,
      'targetUri': targetUri,
      'bytesReceived': bytesReceived,
      'totalBytes': totalBytes,
      'status': status.name,
      'errorMessage': errorMessage,
      'startedAt': startedAt.toUtc().toIso8601String(),
      'completedAt': completedAt?.toUtc().toIso8601String(),
    };
  }

  factory DownloadItem.fromJson(Map<String, dynamic> json) {
    final completedRaw = json['completedAt'] as String?;
    return DownloadItem(
      id: json['id'] as String,
      profileId: json['profileId'] as String,
      url: json['url'] as String,
      fileName: json['fileName'] as String,
      mimeType: json['mimeType'] as String? ?? 'application/octet-stream',
      targetUri: json['targetUri'] as String?,
      bytesReceived: (json['bytesReceived'] as num?)?.toInt() ?? 0,
      totalBytes: (json['totalBytes'] as num?)?.toInt(),
      status: DownloadStatus.fromName(json['status'] as String?),
      errorMessage: json['errorMessage'] as String?,
      startedAt: DateTime.parse(json['startedAt'] as String),
      completedAt: completedRaw != null ? DateTime.parse(completedRaw) : null,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is DownloadItem &&
        other.id == id &&
        other.profileId == profileId &&
        other.url == url &&
        other.fileName == fileName &&
        other.mimeType == mimeType &&
        other.targetUri == targetUri &&
        other.bytesReceived == bytesReceived &&
        other.totalBytes == totalBytes &&
        other.status == status &&
        other.errorMessage == errorMessage &&
        other.startedAt.toUtc() == startedAt.toUtc() &&
        other.completedAt?.toUtc() == completedAt?.toUtc();
  }

  @override
  int get hashCode => Object.hash(
        id,
        profileId,
        url,
        fileName,
        mimeType,
        targetUri,
        bytesReceived,
        totalBytes,
        status,
        errorMessage,
        startedAt.toUtc(),
        completedAt?.toUtc(),
      );
}

@immutable
class PwaApp {
  const PwaApp({
    required this.id,
    required this.profileId,
    required this.name,
    required this.startUrl,
    required this.scopeUrl,
    this.iconBase64,
    this.iconUrl,
    this.themeColorValue,
    this.openAsWindow = true,
    required this.installedAt,
  });

  final String id;
  final String profileId;
  final String name;
  final String startUrl;
  final String scopeUrl;
  final String? iconBase64;
  final String? iconUrl;
  final int? themeColorValue;
  final bool openAsWindow;
  final DateTime installedAt;

  PwaApp copyWith({
    String? id,
    String? profileId,
    String? name,
    String? startUrl,
    String? scopeUrl,
    String? iconBase64,
    bool clearIconBase64 = false,
    String? iconUrl,
    bool clearIconUrl = false,
    int? themeColorValue,
    bool clearThemeColorValue = false,
    bool? openAsWindow,
    DateTime? installedAt,
  }) {
    return PwaApp(
      id: id ?? this.id,
      profileId: profileId ?? this.profileId,
      name: name ?? this.name,
      startUrl: startUrl ?? this.startUrl,
      scopeUrl: scopeUrl ?? this.scopeUrl,
      iconBase64: clearIconBase64 ? null : (iconBase64 ?? this.iconBase64),
      iconUrl: clearIconUrl ? null : (iconUrl ?? this.iconUrl),
      themeColorValue: clearThemeColorValue
          ? null
          : (themeColorValue ?? this.themeColorValue),
      openAsWindow: openAsWindow ?? this.openAsWindow,
      installedAt: installedAt ?? this.installedAt,
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'id': id,
      'profileId': profileId,
      'name': name,
      'startUrl': startUrl,
      'scopeUrl': scopeUrl,
      'iconBase64': iconBase64,
      'iconUrl': iconUrl,
      'themeColorValue': themeColorValue,
      'openAsWindow': openAsWindow,
      'installedAt': installedAt.toUtc().toIso8601String(),
    };
  }

  factory PwaApp.fromJson(Map<String, dynamic> json) {
    return PwaApp(
      id: json['id'] as String,
      profileId: json['profileId'] as String,
      name: json['name'] as String,
      startUrl: json['startUrl'] as String,
      scopeUrl: json['scopeUrl'] as String,
      iconBase64: json['iconBase64'] as String?,
      iconUrl: json['iconUrl'] as String?,
      themeColorValue: (json['themeColorValue'] as num?)?.toInt(),
      openAsWindow: json['openAsWindow'] as bool? ?? true,
      installedAt: DateTime.parse(json['installedAt'] as String),
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is PwaApp &&
        other.id == id &&
        other.profileId == profileId &&
        other.name == name &&
        other.startUrl == startUrl &&
        other.scopeUrl == scopeUrl &&
        other.iconBase64 == iconBase64 &&
        other.iconUrl == iconUrl &&
        other.themeColorValue == themeColorValue &&
        other.openAsWindow == openAsWindow &&
        other.installedAt.toUtc() == installedAt.toUtc();
  }

  @override
  int get hashCode => Object.hash(
        id,
        profileId,
        name,
        startUrl,
        scopeUrl,
        iconBase64,
        iconUrl,
        themeColorValue,
        openAsWindow,
        installedAt.toUtc(),
      );
}

@immutable
class ExtensionContentScript {
  const ExtensionContentScript({
    required this.matches,
    this.excludeMatches = const <String>[],
    this.jsFiles = const <String>[],
    this.cssFiles = const <String>[],
    this.runAt = 'document_idle',
    this.allFrames = false,
    this.world = 'ISOLATED',
  });

  final List<String> matches;
  final List<String> excludeMatches;
  final List<String> jsFiles;
  final List<String> cssFiles;
  final String runAt;
  final bool allFrames;

  /// `ISOLATED` (the extension's own world, with its `chrome`) or `MAIN`
  /// (the page's world, as a script of the page).
  final String world;

  ExtensionContentScript copyWith({
    List<String>? matches,
    List<String>? excludeMatches,
    List<String>? jsFiles,
    List<String>? cssFiles,
    String? runAt,
    bool? allFrames,
    String? world,
  }) {
    return ExtensionContentScript(
      matches: matches ?? this.matches,
      excludeMatches: excludeMatches ?? this.excludeMatches,
      jsFiles: jsFiles ?? this.jsFiles,
      cssFiles: cssFiles ?? this.cssFiles,
      runAt: runAt ?? this.runAt,
      allFrames: allFrames ?? this.allFrames,
      world: world ?? this.world,
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'matches': matches,
      'excludeMatches': excludeMatches,
      'jsFiles': jsFiles,
      'cssFiles': cssFiles,
      'runAt': runAt,
      'allFrames': allFrames,
      'world': world,
    };
  }

  factory ExtensionContentScript.fromJson(Map<String, dynamic> json) {
    return ExtensionContentScript(
      matches: _stringList(json['matches']),
      excludeMatches: _stringList(json['excludeMatches']),
      jsFiles: _stringList(json['jsFiles']),
      cssFiles: _stringList(json['cssFiles']),
      runAt: json['runAt'] as String? ?? 'document_idle',
      allFrames: json['allFrames'] as bool? ?? false,
      world: json['world'] as String? ?? 'ISOLATED',
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ExtensionContentScript &&
        listEquals(other.matches, matches) &&
        listEquals(other.excludeMatches, excludeMatches) &&
        listEquals(other.jsFiles, jsFiles) &&
        listEquals(other.cssFiles, cssFiles) &&
        other.runAt == runAt &&
        other.allFrames == allFrames &&
        other.world == world;
  }

  @override
  int get hashCode => Object.hash(
        Object.hashAll(matches),
        Object.hashAll(excludeMatches),
        Object.hashAll(jsFiles),
        Object.hashAll(cssFiles),
        runAt,
        allFrames,
        world,
      );
}

/// Chrome's per-extension site access: when it may read and change sites
/// it asked for.
enum SiteAccess {
  /// Only on a site after the user clicks the extension there.
  onClick,

  /// On the sites in the allowed list.
  onSpecificSites,

  /// On every site it asked for.
  onAllSites,
}

@immutable
class ExtensionRecord {
  const ExtensionRecord({
    required this.id,
    required this.name,
    required this.version,
    this.description = '',
    this.manifestVersion = 3,
    required this.installPath,
    this.popupPath,
    this.iconPath,
    this.backgroundServiceWorker,
    this.permissions = const <String>[],
    this.hostPermissions = const <String>[],
    this.contentScripts = const <ExtensionContentScript>[],
    this.declarativeNetRequestRuleFiles = const <String>[],
    this.enabledByProfile = const <String, bool>{},
    this.pinnedByProfile = const <String, bool>{},
    this.fullAccessByProfile = const <String, bool>{},
    this.grantedHostsByProfile = const <String, List<String>>{},
    required this.installedAt,
  });

  final String id;
  final String name;
  final String version;
  final String description;
  final int manifestVersion;
  final String installPath;
  final String? popupPath;
  final String? iconPath;
  final String? backgroundServiceWorker;
  final List<String> permissions;
  final List<String> hostPermissions;
  final List<ExtensionContentScript> contentScripts;
  final List<String> declarativeNetRequestRuleFiles;
  final Map<String, bool> enabledByProfile;
  final Map<String, bool> pinnedByProfile;
  final Map<String, bool> fullAccessByProfile;
  final Map<String, List<String>> grantedHostsByProfile;
  final DateTime installedAt;

  /// Extensions are isolated per profile: enabled only where installed or
  /// explicitly enabled. Records with no per-profile state (installed without
  /// a profile) remain enabled everywhere for backward compatibility.
  bool isEnabledFor(String profileId) =>
      enabledByProfile[profileId] ?? enabledByProfile.isEmpty;

  bool isPinnedFor(String profileId) => pinnedByProfile[profileId] ?? false;

  static const Set<String> _allSitesPatterns = <String>{
    '<all_urls>',
    '*://*/*',
    'http://*/*',
    'https://*/*',
  };

  /// The sites the extension asks for: host permissions and the pages its
  /// content scripts match, as Chrome counts them.
  List<String> get requestedHostPatterns {
    final out = <String>[];
    for (final p in <String>[
      ...hostPermissions,
      for (final cs in contentScripts) ...cs.matches,
    ]) {
      if (!out.contains(p)) out.add(p);
    }
    return out;
  }

  /// Whether it asks for every site (so "On all sites" is offered).
  bool get requestsAllSites =>
      requestedHostPatterns.any(_allSitesPatterns.contains);

  /// Chrome's site access setting for [profileId]. Unless the user changed
  /// it, it is what the extension asked for: all sites, or the specific
  /// sites it named.
  SiteAccess siteAccessFor(String profileId) {
    final full = fullAccessByProfile[profileId];
    if (full == true) return SiteAccess.onAllSites;
    if (full == null) {
      if (requestsAllSites) return SiteAccess.onAllSites;
      return requestedHostPatterns.isEmpty
          ? SiteAccess.onClick
          : SiteAccess.onSpecificSites;
    }
    final granted = grantedHostsByProfile[profileId];
    return granted != null && granted.isNotEmpty
        ? SiteAccess.onSpecificSites
        : SiteAccess.onClick;
  }

  /// [patterns] without the ones that mean every site.
  static List<String> withoutAllSites(Iterable<String> patterns) => patterns
      .where((p) => !_allSitesPatterns.contains(p))
      .toList(growable: false);

  /// The sites allowed when [siteAccessFor] is "on specific sites".
  List<String> allowedSitesFor(String profileId) {
    if (fullAccessByProfile[profileId] == null) {
      return withoutAllSites(requestedHostPatterns);
    }
    return grantedHostsByProfile[profileId] ?? const <String>[];
  }

  bool hasFullAccessFor(String profileId) {
    final explicit = fullAccessByProfile[profileId];
    if (explicit != null) {
      return explicit;
    }
    return hostPermissions.any(
      (p) =>
          p == '<all_urls>' ||
          p == '*://*/*' ||
          p == 'http://*/*' ||
          p == 'https://*/*',
    );
  }

  ExtensionRecord copyWith({
    String? id,
    String? name,
    String? version,
    String? description,
    int? manifestVersion,
    String? installPath,
    String? popupPath,
    bool clearPopupPath = false,
    String? iconPath,
    bool clearIconPath = false,
    String? backgroundServiceWorker,
    bool clearBackgroundServiceWorker = false,
    List<String>? permissions,
    List<String>? hostPermissions,
    List<ExtensionContentScript>? contentScripts,
    List<String>? declarativeNetRequestRuleFiles,
    Map<String, bool>? enabledByProfile,
    Map<String, bool>? pinnedByProfile,
    Map<String, bool>? fullAccessByProfile,
    Map<String, List<String>>? grantedHostsByProfile,
    DateTime? installedAt,
  }) {
    return ExtensionRecord(
      id: id ?? this.id,
      name: name ?? this.name,
      version: version ?? this.version,
      description: description ?? this.description,
      manifestVersion: manifestVersion ?? this.manifestVersion,
      installPath: installPath ?? this.installPath,
      popupPath: clearPopupPath ? null : (popupPath ?? this.popupPath),
      iconPath: clearIconPath ? null : (iconPath ?? this.iconPath),
      backgroundServiceWorker: clearBackgroundServiceWorker
          ? null
          : (backgroundServiceWorker ?? this.backgroundServiceWorker),
      permissions: permissions ?? this.permissions,
      hostPermissions: hostPermissions ?? this.hostPermissions,
      contentScripts: contentScripts ?? this.contentScripts,
      declarativeNetRequestRuleFiles: declarativeNetRequestRuleFiles ??
          this.declarativeNetRequestRuleFiles,
      enabledByProfile: enabledByProfile ?? this.enabledByProfile,
      pinnedByProfile: pinnedByProfile ?? this.pinnedByProfile,
      fullAccessByProfile: fullAccessByProfile ?? this.fullAccessByProfile,
      grantedHostsByProfile:
          grantedHostsByProfile ?? this.grantedHostsByProfile,
      installedAt: installedAt ?? this.installedAt,
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'id': id,
      'name': name,
      'version': version,
      'description': description,
      'manifestVersion': manifestVersion,
      'installPath': installPath,
      'popupPath': popupPath,
      'iconPath': iconPath,
      'backgroundServiceWorker': backgroundServiceWorker,
      'permissions': permissions,
      'hostPermissions': hostPermissions,
      'contentScripts': contentScripts.map((e) => e.toJson()).toList(),
      'declarativeNetRequestRuleFiles': declarativeNetRequestRuleFiles,
      'enabledByProfile': enabledByProfile,
      'pinnedByProfile': pinnedByProfile,
      'fullAccessByProfile': fullAccessByProfile,
      'grantedHostsByProfile': grantedHostsByProfile,
      'installedAt': installedAt.toUtc().toIso8601String(),
    };
  }

  factory ExtensionRecord.fromJson(Map<String, dynamic> json) {
    final csRaw = json['contentScripts'] as List<dynamic>? ?? const <dynamic>[];
    final grantedRaw = json['grantedHostsByProfile'];
    final grantedMap = <String, List<String>>{};
    if (grantedRaw is Map) {
      for (final entry in grantedRaw.entries) {
        grantedMap[entry.key.toString()] = _stringList(entry.value);
      }
    }
    return ExtensionRecord(
      id: json['id'] as String,
      name: json['name'] as String,
      version: json['version'] as String,
      description: json['description'] as String? ?? '',
      manifestVersion: (json['manifestVersion'] as num?)?.toInt() ?? 3,
      installPath: json['installPath'] as String,
      popupPath: json['popupPath'] as String?,
      iconPath: json['iconPath'] as String?,
      backgroundServiceWorker: json['backgroundServiceWorker'] as String?,
      permissions: _stringList(json['permissions']),
      hostPermissions: _stringList(json['hostPermissions']),
      contentScripts: csRaw
          .whereType<Map>()
          .map(
            (m) => ExtensionContentScript.fromJson(
              Map<String, dynamic>.from(m),
            ),
          )
          .toList(),
      declarativeNetRequestRuleFiles:
          _stringList(json['declarativeNetRequestRuleFiles']),
      enabledByProfile: _boolMap(json['enabledByProfile']),
      pinnedByProfile: _boolMap(json['pinnedByProfile']),
      fullAccessByProfile: _boolMap(json['fullAccessByProfile']),
      grantedHostsByProfile: grantedMap,
      installedAt: DateTime.parse(json['installedAt'] as String),
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ExtensionRecord &&
        other.id == id &&
        other.name == name &&
        other.version == version &&
        other.description == description &&
        other.manifestVersion == manifestVersion &&
        other.installPath == installPath &&
        other.popupPath == popupPath &&
        other.iconPath == iconPath &&
        other.backgroundServiceWorker == backgroundServiceWorker &&
        listEquals(other.permissions, permissions) &&
        listEquals(other.hostPermissions, hostPermissions) &&
        listEquals(other.contentScripts, contentScripts) &&
        listEquals(
          other.declarativeNetRequestRuleFiles,
          declarativeNetRequestRuleFiles,
        ) &&
        mapEquals(other.enabledByProfile, enabledByProfile) &&
        mapEquals(other.pinnedByProfile, pinnedByProfile) &&
        mapEquals(other.fullAccessByProfile, fullAccessByProfile) &&
        _nestedListMapEquals(other.grantedHostsByProfile, grantedHostsByProfile) &&
        other.installedAt.toUtc() == installedAt.toUtc();
  }

  @override
  int get hashCode => Object.hash(
        id,
        name,
        version,
        description,
        manifestVersion,
        installPath,
        popupPath,
        iconPath,
        backgroundServiceWorker,
        Object.hashAll(permissions),
        Object.hashAll(hostPermissions),
        Object.hashAll(contentScripts),
        Object.hashAll(declarativeNetRequestRuleFiles),
        _mapHash(enabledByProfile),
        _mapHash(pinnedByProfile),
        _mapHash(fullAccessByProfile),
        _nestedListMapHash(grantedHostsByProfile),
        installedAt.toUtc(),
      );
}

@immutable
class FindResult {
  const FindResult({
    required this.activeMatchOrdinal,
    required this.numberOfMatches,
    this.isDoneCounting = true,
  });

  final int activeMatchOrdinal;
  final int numberOfMatches;
  final bool isDoneCounting;

  FindResult copyWith({
    int? activeMatchOrdinal,
    int? numberOfMatches,
    bool? isDoneCounting,
  }) {
    return FindResult(
      activeMatchOrdinal: activeMatchOrdinal ?? this.activeMatchOrdinal,
      numberOfMatches: numberOfMatches ?? this.numberOfMatches,
      isDoneCounting: isDoneCounting ?? this.isDoneCounting,
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'activeMatchOrdinal': activeMatchOrdinal,
      'numberOfMatches': numberOfMatches,
      'isDoneCounting': isDoneCounting,
    };
  }

  factory FindResult.fromJson(Map<String, dynamic> json) {
    return FindResult(
      activeMatchOrdinal: (json['activeMatchOrdinal'] as num?)?.toInt() ?? 0,
      numberOfMatches: (json['numberOfMatches'] as num?)?.toInt() ?? 0,
      isDoneCounting: json['isDoneCounting'] as bool? ?? true,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is FindResult &&
        other.activeMatchOrdinal == activeMatchOrdinal &&
        other.numberOfMatches == numberOfMatches &&
        other.isDoneCounting == isDoneCounting;
  }

  @override
  int get hashCode => Object.hash(
        activeMatchOrdinal,
        numberOfMatches,
        isDoneCounting,
      );
}

@immutable
class MediaState {
  const MediaState({
    this.isPlaying = false,
    this.isMuted = false,
    this.isFullscreen = false,
    this.isInPip = false,
    this.hasAudio = false,
    this.hasVideo = false,
    this.title,
    this.artist,
    this.artworkUrl,
  });

  final bool isPlaying;
  final bool isMuted;
  final bool isFullscreen;
  final bool isInPip;
  final bool hasAudio;
  final bool hasVideo;
  final String? title;
  final String? artist;
  final String? artworkUrl;

  MediaState copyWith({
    bool? isPlaying,
    bool? isMuted,
    bool? isFullscreen,
    bool? isInPip,
    bool? hasAudio,
    bool? hasVideo,
    String? title,
    bool clearTitle = false,
    String? artist,
    bool clearArtist = false,
    String? artworkUrl,
    bool clearArtworkUrl = false,
  }) {
    return MediaState(
      isPlaying: isPlaying ?? this.isPlaying,
      isMuted: isMuted ?? this.isMuted,
      isFullscreen: isFullscreen ?? this.isFullscreen,
      isInPip: isInPip ?? this.isInPip,
      hasAudio: hasAudio ?? this.hasAudio,
      hasVideo: hasVideo ?? this.hasVideo,
      title: clearTitle ? null : (title ?? this.title),
      artist: clearArtist ? null : (artist ?? this.artist),
      artworkUrl: clearArtworkUrl ? null : (artworkUrl ?? this.artworkUrl),
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'isPlaying': isPlaying,
      'isMuted': isMuted,
      'isFullscreen': isFullscreen,
      'isInPip': isInPip,
      'hasAudio': hasAudio,
      'hasVideo': hasVideo,
      'title': title,
      'artist': artist,
      'artworkUrl': artworkUrl,
    };
  }

  factory MediaState.fromJson(Map<String, dynamic> json) {
    return MediaState(
      isPlaying: json['isPlaying'] as bool? ?? false,
      isMuted: json['isMuted'] as bool? ?? false,
      isFullscreen: json['isFullscreen'] as bool? ?? false,
      isInPip: json['isInPip'] as bool? ?? false,
      hasAudio: json['hasAudio'] as bool? ?? false,
      hasVideo: json['hasVideo'] as bool? ?? false,
      title: json['title'] as String?,
      artist: json['artist'] as String?,
      artworkUrl: json['artworkUrl'] as String?,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is MediaState &&
        other.isPlaying == isPlaying &&
        other.isMuted == isMuted &&
        other.isFullscreen == isFullscreen &&
        other.isInPip == isInPip &&
        other.hasAudio == hasAudio &&
        other.hasVideo == hasVideo &&
        other.title == title &&
        other.artist == artist &&
        other.artworkUrl == artworkUrl;
  }

  @override
  int get hashCode => Object.hash(
        isPlaying,
        isMuted,
        isFullscreen,
        isInPip,
        hasAudio,
        hasVideo,
        title,
        artist,
        artworkUrl,
      );
}

@immutable
class SiteInfo {
  const SiteInfo({
    required this.url,
    required this.host,
    required this.isSecure,
    this.isInternal = false,
    this.isFile = false,
    required this.securityLabel,
    this.certificateSummary,
    this.activeExtensionIds = const <String>[],
  });

  final String url;
  final String host;
  final bool isSecure;
  final bool isInternal;

  /// A local or shared file (`file:` or `content:`): the address bar shows
  /// Chrome's "File" chip in place of the padlock.
  final bool isFile;
  final String securityLabel;
  final String? certificateSummary;
  final List<String> activeExtensionIds;

  SiteInfo copyWith({
    String? url,
    String? host,
    bool? isSecure,
    bool? isInternal,
    bool? isFile,
    String? securityLabel,
    String? certificateSummary,
    bool clearCertificateSummary = false,
    List<String>? activeExtensionIds,
  }) {
    return SiteInfo(
      url: url ?? this.url,
      host: host ?? this.host,
      isSecure: isSecure ?? this.isSecure,
      isInternal: isInternal ?? this.isInternal,
      isFile: isFile ?? this.isFile,
      securityLabel: securityLabel ?? this.securityLabel,
      certificateSummary: clearCertificateSummary
          ? null
          : (certificateSummary ?? this.certificateSummary),
      activeExtensionIds: activeExtensionIds ?? this.activeExtensionIds,
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'url': url,
      'host': host,
      'isSecure': isSecure,
      'isInternal': isInternal,
      'isFile': isFile,
      'securityLabel': securityLabel,
      'certificateSummary': certificateSummary,
      'activeExtensionIds': activeExtensionIds,
    };
  }

  factory SiteInfo.fromJson(Map<String, dynamic> json) {
    return SiteInfo(
      url: json['url'] as String,
      host: json['host'] as String,
      isSecure: json['isSecure'] as bool? ?? false,
      isInternal: json['isInternal'] as bool? ?? false,
      isFile: json['isFile'] as bool? ?? false,
      securityLabel: json['securityLabel'] as String? ?? '',
      certificateSummary: json['certificateSummary'] as String?,
      activeExtensionIds: _stringList(json['activeExtensionIds']),
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is SiteInfo &&
        other.url == url &&
        other.host == host &&
        other.isSecure == isSecure &&
        other.isInternal == isInternal &&
        other.isFile == isFile &&
        other.securityLabel == securityLabel &&
        other.certificateSummary == certificateSummary &&
        listEquals(other.activeExtensionIds, activeExtensionIds);
  }

  @override
  int get hashCode => Object.hash(
        url,
        host,
        isSecure,
        isInternal,
        isFile,
        securityLabel,
        certificateSummary,
        Object.hashAll(activeExtensionIds),
      );
}

List<String> _stringList(dynamic raw) {
  if (raw is List) {
    return raw.map((e) => e.toString()).toList();
  }
  return const <String>[];
}

Map<String, bool> _boolMap(dynamic raw) {
  if (raw is Map) {
    return raw.map((k, v) => MapEntry(k.toString(), v == true));
  }
  return const <String, bool>{};
}

bool _nestedListMapEquals(
  Map<String, List<String>> a,
  Map<String, List<String>> b,
) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (final entry in a.entries) {
    final other = b[entry.key];
    if (other == null || !listEquals(entry.value, other)) {
      return false;
    }
  }
  return true;
}

int _mapHash(Map<String, bool> map) {
  final keys = map.keys.toList()..sort();
  return Object.hashAll(keys.map((k) => Object.hash(k, map[k])));
}

int _nestedListMapHash(Map<String, List<String>> map) {
  final keys = map.keys.toList()..sort();
  return Object.hashAll(
    keys.map((k) => Object.hash(k, Object.hashAll(map[k]!))),
  );
}
