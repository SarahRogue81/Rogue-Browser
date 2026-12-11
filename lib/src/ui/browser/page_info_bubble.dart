import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../contracts/app_keys.dart';
import '../../contracts/models.dart';
import '../../routing/view_source.dart';

/// Chrome's "Learn more" link on the page info Security page
/// (chrome::kPageInfoHelpCenterURL).
const String kPageInfoHelpCenterUrl =
    'https://support.google.com/chrome?p=ui_security_indicator';

/// Where "Site settings" and the cookies page's "Settings" link go. Chrome
/// opens `chrome://settings/content/siteDetails?site=<origin>` and
/// `chrome://settings/cookies`; Rogue's privacy settings hold what it has of
/// both.
const String kPageInfoSettingsRoute = RbRoutes.settingsPrivacy;

/// Chrome's page info bubble width (PageInfoBubbleView).
const double kPageInfoBubbleWidth = 320;

/// The one line Chrome's page info shows, with nothing else, for a page that
/// isn't a website (PageInfoBubbleView's internal-page bubble); null for a
/// website.
String? pageInfoInternalMessage(SiteInfo info) {
  final url = info.url.trim().toLowerCase();
  if (info.isFile) return "You're viewing a local or shared file";
  if (url.startsWith(kViewSourcePrefix)) {
    return "You're viewing the source of a web page";
  }
  if (url.startsWith('chrome-extension:')) {
    return "You're viewing an extension page";
  }
  if (info.isInternal || url.startsWith('about:')) {
    return "You're viewing a secure Rogue Browser page";
  }
  return null;
}

/// Shows Chrome's page info bubble for [info] under [anchor] (the address
/// bar's site information button). [onOpenLink] opens a link from it (Learn
/// more, Site settings, Settings) in a tab.
Future<void> showPageInfoBubble({
  required BuildContext context,
  required Rect anchor,
  required SiteInfo info,
  required ValueChanged<String> onOpenLink,
}) {
  return showDialog<void>(
    context: context,
    barrierColor: Colors.transparent,
    useSafeArea: false,
    builder: (dialogContext) {
      final screen = MediaQuery.sizeOf(dialogContext);
      final width = kPageInfoBubbleWidth.clamp(0.0, screen.width - 16);
      final left = anchor.left.clamp(8.0, screen.width - width - 8);
      // The one-line bubble is as wide as its line, as in Chrome; it may
      // reach the window's right edge.
      final oneLine = pageInfoInternalMessage(info) != null;
      return Stack(
        children: <Widget>[
          Positioned(
            left: left,
            top: anchor.bottom + 6,
            width: oneLine ? null : width,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: oneLine ? screen.width - left - 8 : width,
              ),
              child: PageInfoBubble(
                info: info,
                onClose: () => Navigator.of(dialogContext).pop(),
                onOpenLink: (url) {
                  Navigator.of(dialogContext).pop();
                  onOpenLink(url);
                },
              ),
            ),
          ),
        ],
      );
    },
  );
}

enum _PageInfoView { main, security, cookies }

/// The bubble's content: Chrome's main page info view and its Security and
/// Cookies and site data subpages, or the one line for a page that isn't a
/// website.
class PageInfoBubble extends StatefulWidget {
  const PageInfoBubble({
    super.key,
    required this.info,
    required this.onClose,
    required this.onOpenLink,
  });

  final SiteInfo info;
  final VoidCallback onClose;
  final ValueChanged<String> onOpenLink;

  @override
  State<PageInfoBubble> createState() => _PageInfoBubbleState();
}

class _PageInfoBubbleState extends State<PageInfoBubble> {
  _PageInfoView _view = _PageInfoView.main;

  /// The links' tap handlers, one per link: made once, disposed with this.
  final Map<String, TapGestureRecognizer> _linkTaps =
      <String, TapGestureRecognizer>{};

  @override
  void dispose() {
    for (final tap in _linkTaps.values) {
      tap.dispose();
    }
    super.dispose();
  }

  SiteInfo get _info => widget.info;

  String get _host => _info.host.isEmpty ? _info.url : _info.host;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final internal = pageInfoInternalMessage(_info);
    final Widget content;
    if (internal != null) {
      content = _messageOnly(theme, internal);
    } else {
      content = switch (_view) {
        _PageInfoView.main => _main(theme),
        _PageInfoView.security => _security(theme),
        _PageInfoView.cookies => _cookies(theme),
      };
    }
    return Material(
      key: AppKeys.siteInfoPopover,
      color: theme.colorScheme.surfaceContainer,
      elevation: 6,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      clipBehavior: Clip.antiAlias,
      child: content,
    );
  }

  /// The bubble's titles (the site, a subpage's name): sized so Chrome's
  /// longest, "Cookies and site data", fits on one line.
  TextStyle? _titleStyle(ThemeData theme) =>
      theme.textTheme.titleLarge?.copyWith(fontSize: 19);

  Widget _closeButton() => IconButton(
    tooltip: 'Close',
    icon: const Icon(Icons.close, size: 20),
    onPressed: widget.onClose,
  );

  Widget _messageOnly(ThemeData theme, String message) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 10, 8, 10),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Flexible(child: Text(message, style: theme.textTheme.bodyLarge)),
          const SizedBox(width: 16),
          _closeButton(),
        ],
      ),
    );
  }

  Widget _main(ThemeData theme) {
    final secure = _info.isSecure;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 8, 4),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  _host,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: _titleStyle(theme),
                ),
              ),
              _closeButton(),
            ],
          ),
        ),
        _row(
          theme,
          icon: secure ? Icons.lock_outline : Icons.warning_amber_rounded,
          iconColor: secure ? null : theme.colorScheme.error,
          label: secure ? 'Connection is secure' : 'Connection is not secure',
          trailing: Icons.chevron_right,
          onTap: () => setState(() => _view = _PageInfoView.security),
        ),
        _row(
          theme,
          icon: Icons.cookie_outlined,
          label: 'Cookies and site data',
          trailing: Icons.chevron_right,
          onTap: () => setState(() => _view = _PageInfoView.cookies),
        ),
        _row(
          theme,
          icon: Icons.settings_outlined,
          label: 'Site settings',
          tooltip: 'Go to site settings',
          trailing: Icons.open_in_new,
          onTap: () => widget.onOpenLink(kPageInfoSettingsRoute),
        ),
        const SizedBox(height: 8),
      ],
    );
  }

  Widget _row(
    ThemeData theme, {
    required IconData icon,
    Color? iconColor,
    required String label,
    String? tooltip,
    required IconData trailing,
    required VoidCallback onTap,
  }) {
    final color = theme.colorScheme.onSurfaceVariant;
    final row = InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        child: Row(
          children: <Widget>[
            Icon(icon, size: 20, color: iconColor ?? color),
            const SizedBox(width: 16),
            Expanded(child: Text(label, style: theme.textTheme.bodyLarge)),
            Icon(trailing, size: 20, color: color),
          ],
        ),
      ),
    );
    return tooltip == null ? row : Tooltip(message: tooltip, child: row);
  }

  Widget _subpageHeader(ThemeData theme, String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
      child: Row(
        children: <Widget>[
          IconButton(
            tooltip: 'Back',
            icon: const Icon(Icons.arrow_back, size: 20),
            onPressed: () => setState(() => _view = _PageInfoView.main),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(title, style: _titleStyle(theme)),
                Text(
                  _host,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          _closeButton(),
        ],
      ),
    );
  }

  TextSpan _link(ThemeData theme, String text, String url) {
    return TextSpan(
      text: text,
      style: TextStyle(
        color: theme.colorScheme.primary,
        decoration: TextDecoration.underline,
        decorationColor: theme.colorScheme.primary,
      ),
      recognizer: _linkTaps.putIfAbsent(
        url,
        () => TapGestureRecognizer()..onTap = () => widget.onOpenLink(url),
      ),
    );
  }

  Widget _security(ThemeData theme) {
    final secure = _info.isSecure;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _subpageHeader(theme, 'Security'),
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Icon(
                secure ? Icons.lock_outline : Icons.warning_amber_rounded,
                size: 20,
                color: secure
                    ? theme.colorScheme.onSurfaceVariant
                    : theme.colorScheme.error,
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      secure
                          ? 'Connection is secure'
                          : 'Connection is not secure',
                      style: theme.textTheme.bodyLarge,
                    ),
                    const SizedBox(height: 2),
                    Text.rich(
                      TextSpan(
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                        children: <InlineSpan>[
                          TextSpan(
                            text: secure
                                ? 'Your information (for example, passwords '
                                      'or credit card numbers) is private '
                                      'when it is sent to this site.'
                                : 'You should not enter any sensitive '
                                      'information on this site (for '
                                      'example, passwords or credit cards), '
                                      'because it could be stolen by '
                                      'attackers.',
                          ),
                          const TextSpan(text: '\n'),
                          _link(theme, 'Learn more', kPageInfoHelpCenterUrl),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _cookies(ThemeData theme) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _subpageHeader(theme, 'Cookies and site data'),
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: Text.rich(
            TextSpan(
              style: theme.textTheme.bodyLarge,
              children: <InlineSpan>[
                const TextSpan(
                  text:
                      'Cookies and other site data are used to remember '
                      'you, for example to sign you in or to personalise '
                      'ads. To manage cookies for all sites, see ',
                ),
                _link(theme, 'Settings', kPageInfoSettingsRoute),
                const TextSpan(text: '.'),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
