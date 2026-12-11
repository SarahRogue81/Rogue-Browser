import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../contracts/app_keys.dart';
import '../contracts/download_port.dart';
import '../contracts/extension_port.dart';
import '../contracts/platform_port.dart';
import '../routing/internal_url_router.dart';
import '../state/profile_repository.dart';
import 'apps_page.dart';
import 'bookmarks_page.dart';
import 'downloads_page.dart';
import 'extensions_page.dart';
import 'history_page.dart';
import 'newtab_page.dart';
import 'settings_page.dart';

class InternalPageHost extends StatelessWidget {
  const InternalPageHost({
    super.key,
    required this.url,
    required this.profileRepository,
    required this.onNavigate,
    this.onOpenNewTab,
    this.extensionService,
    this.downloadPort,
    this.platformPort,
    this.isIncognito = false,
    this.currentPages,
    this.splitViewNewTab,
    this.appVersion = '1.0.0',
  });

  final String url;
  final ProfileRepository profileRepository;
  final ValueChanged<String> onNavigate;
  final ValueChanged<String>? onOpenNewTab;
  final ExtensionServicePort? extensionService;
  final DownloadPlatformPort? downloadPort;
  final PlatformIntegrationPort? platformPort;
  final bool isIncognito;

  /// The pages open in the profile's tabs, for Settings' "Use current pages".
  final List<String> Function()? currentPages;

  /// Builds the split view's new tab page, which lists the browser's tabs.
  final WidgetBuilder? splitViewNewTab;
  final String appVersion;

  void _runSafe(Future<Object?> future) {
    unawaited(future.then<void>((_) {}, onError: (Object _, StackTrace _) {}));
  }

  @override
  Widget build(BuildContext context) {
    final routeMatch = InternalUrlRouter.parse(url);

    return ListenableBuilder(
      listenable: profileRepository,
      builder: (context, _) {
        final profile = profileRepository.activeProfile;
        final settings = profile.settings;

        switch (routeMatch.kind) {
          case InternalPageKind.newTab:
            return NewTabPage(
              key: ValueKey<String>('newtab_${profile.id}'),
              profileName: profile.name,
              isIncognito: isIncognito,
              settings: settings,
              shortcuts: profileRepository.bookmarksBarFor(profile.id),
              onNavigate: onNavigate,
            );
          case InternalPageKind.settings:
            return SettingsPage(
              key: ValueKey<String>('settings_${profile.id}'),
              settings: settings,
              initialSection: routeMatch.settingsSection,
              downloadPort: downloadPort,
              appVersion: appVersion,
              currentPages: currentPages,
              onUpdateSettings: (updated) {
                _runSafe(
                  profileRepository.updateSettings(
                    updated,
                    profileId: profile.id,
                  ),
                );
              },
              onSectionChanged: (section) => onNavigate(section.route),
              onClearHistory: () {
                _runSafe(profileRepository.clearHistory(profileId: profile.id));
              },
            );
          case InternalPageKind.extensions:
            return ExtensionsPage(
              key: ValueKey<String>('extensions_${profile.id}'),
              profileId: profile.id,
              extensionService: extensionService,
              subpath: routeMatch.subpath,
              detailsId: routeMatch.queryParameters['id'],
              errorsId: routeMatch.queryParameters['errors'],
              onNavigate: onNavigate,
              onOpenNewTab: onOpenNewTab,
            );
          case InternalPageKind.downloads:
            return DownloadsPage(
              key: ValueKey<String>('downloads_${profile.id}'),
              downloads: profileRepository.downloadsFor(profile.id),
              downloadPort: downloadPort,
              onCancelDownload: (downloadId) {
                _runSafe(profileRepository.markDownloadCancelled(downloadId));
              },
              onRemoveDownload: (downloadId) {
                _runSafe(
                  profileRepository.removeDownload(
                    downloadId,
                    profileId: profile.id,
                  ),
                );
              },
              onClearCompleted: () {
                _runSafe(
                  profileRepository.clearCompletedDownloads(
                    profileId: profile.id,
                  ),
                );
              },
            );
          case InternalPageKind.history:
            return HistoryPage(
              key: ValueKey<String>('history_${profile.id}'),
              entries: profileRepository.historyFor(profile.id),
              onOpenUrl: onOpenNewTab ?? onNavigate,
              onDeleteEntry: (entryId) {
                _runSafe(
                  profileRepository.removeHistoryEntry(
                    entryId,
                    profileId: profile.id,
                  ),
                );
              },
              onClearHistory: () {
                _runSafe(profileRepository.clearHistory(profileId: profile.id));
              },
            );
          case InternalPageKind.bookmarks:
            return BookmarksPage(
              key: ValueKey<String>('bookmarks_${profile.id}'),
              bookmarks: profileRepository.bookmarksFor(profile.id),
              onOpenUrl: onOpenNewTab ?? onNavigate,
              onAddBookmark: ({
                required String title,
                required String url,
                required bool showOnBar,
              }) {
                _runSafe(
                  profileRepository.addBookmark(
                    title: title,
                    url: url,
                    showOnBar: showOnBar,
                    profileId: profile.id,
                  ),
                );
              },
              onUpdateBookmark: (bookmark) {
                _runSafe(profileRepository.updateBookmark(bookmark));
              },
              onDeleteBookmark: (bookmarkId) {
                _runSafe(
                  profileRepository.removeBookmark(
                    bookmarkId,
                    profileId: profile.id,
                  ),
                );
              },
            );
          case InternalPageKind.apps:
            return AppsPage(
              key: ValueKey<String>('apps_${profile.id}'),
              apps: profileRepository.pwaAppsFor(profile.id),
              platformPort: platformPort,
              onUninstallApp: (appId) {
                _runSafe(
                  profileRepository.uninstallPwaApp(
                    appId,
                    profileId: profile.id,
                  ),
                );
              },
            );
          case InternalPageKind.splitViewNewTab:
            final build = splitViewNewTab;
            if (build != null) return build(context);
            return NewTabPage(
              key: ValueKey<String>('newtab_${profile.id}'),
              profileName: profile.name,
              isIncognito: isIncognito,
              settings: settings,
              shortcuts: profileRepository.bookmarksBarFor(profile.id),
              onNavigate: onNavigate,
            );
          case InternalPageKind.unknown:
            return Scaffold(
              body: SafeArea(
                child: Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        const Icon(Icons.error_outline, size: 48),
                        const SizedBox(height: 12),
                        Text(
                          'Page not found: ${routeMatch.canonicalUrl}',
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 16),
                        FilledButton(
                          onPressed: () => onNavigate(RbRoutes.newTab),
                          child: const Text('Open New Tab'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
        }
      },
    );
  }
}
