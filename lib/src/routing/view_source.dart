/// Chrome's `view-source:` addresses: `view-source:` and a web page's URL.
library;

const String kViewSourcePrefix = 'view-source:';

/// The page [url] shows the source of, or null if it isn't a `view-source:`
/// address of a web page.
String? viewSourceTarget(String url) {
  final trimmed = url.trim();
  if (!trimmed.toLowerCase().startsWith(kViewSourcePrefix)) return null;
  final target = trimmed.substring(kViewSourcePrefix.length);
  final uri = Uri.tryParse(target);
  if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
    return null;
  }
  return uri.host.isEmpty ? null : target;
}

/// The `view-source:` address of [pageUrl].
String viewSourceUrlFor(String pageUrl) => '$kViewSourcePrefix$pageUrl';
