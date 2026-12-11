import 'package:flutter/foundation.dart';

import '../contracts/app_keys.dart';

enum InternalPageKind {
  newTab,
  settings,
  extensions,
  downloads,
  history,
  bookmarks,
  apps,
  splitViewNewTab,
  unknown,
}

enum SettingsSection {
  downloads(route: RbRoutes.settingsDownloads, label: 'Downloads'),
  appearance(route: RbRoutes.settingsAppearance, label: 'Appearance'),
  search(route: RbRoutes.settingsSearch, label: 'Search'),
  startup(route: RbRoutes.settingsStartup, label: 'On startup'),
  privacy(route: RbRoutes.settingsPrivacy, label: 'Privacy'),
  about(route: RbRoutes.settingsAbout, label: 'About');

  const SettingsSection({
    required this.route,
    required this.label,
  });

  final String route;
  final String label;
}

@immutable
class InternalRouteMatch {
  const InternalRouteMatch({
    required this.kind,
    required this.originalUrl,
    required this.canonicalUrl,
    required this.wasRedirectedFromChrome,
    this.settingsSection = SettingsSection.downloads,
    this.subpath = '',
    this.queryParameters = const <String, String>{},
    this.fragment = '',
  });

  final InternalPageKind kind;
  final String originalUrl;
  final String canonicalUrl;
  final bool wasRedirectedFromChrome;
  final SettingsSection settingsSection;
  final String subpath;
  final Map<String, String> queryParameters;
  final String fragment;

  bool get isKnown => kind != InternalPageKind.unknown;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is InternalRouteMatch &&
        other.kind == kind &&
        other.originalUrl == originalUrl &&
        other.canonicalUrl == canonicalUrl &&
        other.wasRedirectedFromChrome == wasRedirectedFromChrome &&
        other.settingsSection == settingsSection &&
        other.subpath == subpath &&
        mapEquals(other.queryParameters, queryParameters) &&
        other.fragment == fragment;
  }

  @override
  int get hashCode {
    final sortedKeys = queryParameters.keys.toList()..sort();
    return Object.hash(
      kind,
      originalUrl,
      canonicalUrl,
      wasRedirectedFromChrome,
      settingsSection,
      subpath,
      Object.hashAll(
        sortedKeys.map((k) => Object.hash(k, queryParameters[k])),
      ),
      fragment,
    );
  }
}

abstract final class InternalUrlRouter {
  static final RegExp _chromePrefixRegex = RegExp(
    r'^chrome://',
    caseSensitive: false,
  );
  static final RegExp _rbPrefixRegex = RegExp(
    r'^rb://',
    caseSensitive: false,
  );

  static bool isChromeUrl(String rawUrl) {
    return _chromePrefixRegex.hasMatch(rawUrl.trimLeft());
  }

  static bool isRbUrl(String rawUrl) {
    return _rbPrefixRegex.hasMatch(rawUrl.trimLeft());
  }

  static bool isInternalUrl(String rawUrl) {
    final trimmed = rawUrl.trimLeft();
    return isRbUrl(trimmed) || isChromeUrl(trimmed);
  }

  static String redirectChromeToRb(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (!isChromeUrl(trimmed)) {
      return trimmed;
    }
    final parsed = Uri.tryParse(trimmed);
    if (parsed != null && parsed.scheme.toLowerCase() == RbRoutes.chromeScheme) {
      return parsed
          .replace(
            scheme: RbRoutes.scheme,
            host: parsed.host.toLowerCase(),
            // `chrome://extensions/` -> canonical `rb://extensions`; deeper
            // subpaths (e.g. `/downloads/`) are preserved as-is.
            path: parsed.path == '/' ? '' : parsed.path,
          )
          .toString();
    }
    return trimmed.replaceFirst(_chromePrefixRegex, '${RbRoutes.scheme}://');
  }

  static InternalRouteMatch parse(String rawUrl) {
    final trimmed = rawUrl.trim();
    final redirectedFromChrome = isChromeUrl(trimmed);
    final normalizedInput = redirectChromeToRb(trimmed);

    if (!isRbUrl(normalizedInput)) {
      return InternalRouteMatch(
        kind: InternalPageKind.unknown,
        originalUrl: trimmed,
        canonicalUrl: normalizedInput,
        wasRedirectedFromChrome: redirectedFromChrome,
      );
    }

    final parsed = Uri.tryParse(normalizedInput);
    if (parsed == null || parsed.host.isEmpty) {
      return InternalRouteMatch(
        kind: InternalPageKind.unknown,
        originalUrl: trimmed,
        canonicalUrl: normalizedInput,
        wasRedirectedFromChrome: redirectedFromChrome,
      );
    }

    final host = parsed.host.toLowerCase();
    final normalizedPath = _normalizePath(parsed.path);
    final queryParams = Map<String, String>.unmodifiable(parsed.queryParameters);
    final fragment = parsed.fragment;

    final InternalPageKind kind;
    var settingsSection = SettingsSection.downloads;
    String baseCanonical;

    switch (host) {
      case 'newtab':
        kind = InternalPageKind.newTab;
        baseCanonical = RbRoutes.newTab;
      case 'settings':
        kind = InternalPageKind.settings;
        switch (normalizedPath) {
          case '':
            settingsSection = SettingsSection.downloads;
            baseCanonical = RbRoutes.settings;
          case '/downloads':
            settingsSection = SettingsSection.downloads;
            baseCanonical = RbRoutes.settingsDownloads;
          case '/appearance':
            settingsSection = SettingsSection.appearance;
            baseCanonical = RbRoutes.settingsAppearance;
          case '/search':
            settingsSection = SettingsSection.search;
            baseCanonical = RbRoutes.settingsSearch;
          case '/onstartup':
            settingsSection = SettingsSection.startup;
            baseCanonical = RbRoutes.settingsStartup;
          case '/privacy':
            settingsSection = SettingsSection.privacy;
            baseCanonical = RbRoutes.settingsPrivacy;
          case '/about':
            settingsSection = SettingsSection.about;
            baseCanonical = RbRoutes.settingsAbout;
          default:
            settingsSection = SettingsSection.downloads;
            baseCanonical = '${RbRoutes.settings}$normalizedPath';
        }
      case 'extensions':
        kind = InternalPageKind.extensions;
        baseCanonical = RbRoutes.extensions;
      case 'downloads':
        kind = InternalPageKind.downloads;
        baseCanonical = RbRoutes.downloads;
      case 'history':
        kind = InternalPageKind.history;
        baseCanonical = RbRoutes.history;
      case 'bookmarks':
        kind = InternalPageKind.bookmarks;
        baseCanonical = RbRoutes.bookmarks;
      case 'apps':
        kind = InternalPageKind.apps;
        baseCanonical = RbRoutes.apps;
      case 'split-view-new-tab':
        kind = InternalPageKind.splitViewNewTab;
        baseCanonical = RbRoutes.splitViewNewTab;
      default:
        kind = InternalPageKind.unknown;
        baseCanonical = '${RbRoutes.scheme}://$host$normalizedPath';
    }

    if (kind != InternalPageKind.settings &&
        kind != InternalPageKind.unknown &&
        normalizedPath.isNotEmpty) {
      baseCanonical = '$baseCanonical$normalizedPath';
    }

    final canonicalUri = Uri.parse(baseCanonical).replace(
      query: parsed.hasQuery ? parsed.query : null,
      fragment: parsed.hasFragment ? parsed.fragment : null,
    );

    return InternalRouteMatch(
      kind: kind,
      originalUrl: trimmed,
      canonicalUrl: canonicalUri.toString(),
      wasRedirectedFromChrome: redirectedFromChrome,
      settingsSection: settingsSection,
      subpath: normalizedPath,
      queryParameters: queryParams,
      fragment: fragment,
    );
  }

  static String settingsUrlFor(SettingsSection section) => section.route;

  static String titleFor(InternalRouteMatch match) {
    switch (match.kind) {
      case InternalPageKind.newTab:
        return 'New Tab';
      case InternalPageKind.settings:
        if (match.subpath.isEmpty) {
          return 'Settings';
        }
        return 'Settings — ${match.settingsSection.label}';
      case InternalPageKind.extensions:
        return 'Extensions';
      case InternalPageKind.downloads:
        return 'Downloads';
      case InternalPageKind.history:
        return 'History';
      case InternalPageKind.bookmarks:
        return 'Bookmarks';
      case InternalPageKind.apps:
        return 'Apps';
      case InternalPageKind.splitViewNewTab:
        return 'Choose a tab';
      case InternalPageKind.unknown:
        return 'Page Not Found';
    }
  }

  static String _normalizePath(String path) {
    var trimmed = path;
    while (trimmed.endsWith('/')) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    if (trimmed.isEmpty) {
      return '';
    }
    if (!trimmed.startsWith('/')) {
      trimmed = '/$trimmed';
    }
    return trimmed.toLowerCase();
  }
}
