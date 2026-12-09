import 'package:material_ui/material_ui.dart';

import '../contracts/app_keys.dart';
import '../contracts/models.dart';
import '../contracts/platform_port.dart';

class AppsPage extends StatelessWidget {
  const AppsPage({
    super.key,
    required this.apps,
    this.platformPort,
    this.onLaunchApp,
    required this.onUninstallApp,
  });

  final List<PwaApp> apps;
  final PlatformIntegrationPort? platformPort;
  final ValueChanged<PwaApp>? onLaunchApp;
  final ValueChanged<String> onUninstallApp;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      key: AppKeys.appsPage,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: <Widget>[
            Wrap(
              spacing: 12,
              runSpacing: 8,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                Text('Apps', style: theme.textTheme.headlineSmall),
                Text(
                  '${apps.length} installed',
                  style: theme.textTheme.bodyMedium,
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (apps.isEmpty)
              const Card.outlined(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Column(
                    children: <Widget>[
                      Icon(Icons.apps, size: 40),
                      SizedBox(height: 12),
                      Text(
                        'No apps installed. Use "Install page as app" from the browser menu.',
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ),
                ),
              )
            else
              for (final app in apps)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Card.outlined(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          Row(
                            children: <Widget>[
                              Builder(
                                builder: (context) {
                                  final avatarBg = app.themeColorValue != null
                                      ? Color(app.themeColorValue!)
                                      : theme.colorScheme.primaryContainer;
                                  final avatarFg = app.themeColorValue != null
                                      ? (ThemeData.estimateBrightnessForColor(
                                                avatarBg,
                                              ) ==
                                              Brightness.dark
                                          ? Colors.white
                                          : Colors.black)
                                      : theme.colorScheme.onPrimaryContainer;
                                  return CircleAvatar(
                                    backgroundColor: avatarBg,
                                    foregroundColor: avatarFg,
                                    child: const Icon(Icons.apps),
                                  );
                                },
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: <Widget>[
                                    Text(
                                      app.name,
                                      style: theme.textTheme.titleMedium,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    Text(
                                      app.startUrl,
                                      style: theme.textTheme.bodySmall,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: <Widget>[
                              FilledButton.icon(
                                icon: const Icon(Icons.launch, size: 18),
                                label: const Text('Launch'),
                                onPressed:
                                    (onLaunchApp == null &&
                                            platformPort == null)
                                        ? null
                                        : () async {
                                            if (onLaunchApp != null) {
                                              onLaunchApp!(app);
                                              return;
                                            }
                                            try {
                                              await platformPort!
                                                  .launchPwaWindow(app);
                                            } catch (_) {
                                              // Ignore native launch errors cleanly.
                                            }
                                          },
                              ),
                              OutlinedButton.icon(
                                icon: const Icon(Icons.delete_outline, size: 18),
                                label: const Text('Uninstall'),
                                onPressed: () => onUninstallApp(app.id),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
          ],
        ),
      ),
    );
  }
}
