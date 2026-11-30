import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../config/api_config.dart';
import '../../services/auth_controller.dart';
import '../../services/theme_controller.dart';

class SettingsView extends StatefulWidget {
  final AuthController authController;
  final ThemeController themeController;
  final VoidCallback onLogout;

  const SettingsView({
    super.key,
    required this.authController,
    required this.themeController,
    required this.onLogout,
  });

  @override
  State<SettingsView> createState() => _SettingsViewState();
}

class _SettingsViewState extends State<SettingsView> {
  bool? _backendOnline;
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    _refreshSettings();
  }

  Future<void> _refreshSettings() async {
    await Future.wait([
      _testConnection(),
      widget.authController.refreshUser(),
    ]);
  }

  Future<void> _testConnection() async {
    setState(() => _checking = true);
    final ok = await widget.authController.api.checkHealth();
    if (!mounted) return;
    setState(() {
      _backendOnline = ok;
      _checking = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    return ListenableBuilder(
      listenable: widget.themeController,
      builder: (context, _) {
        final isCompact = MediaQuery.sizeOf(context).width < 600;
        final cardPadding = isCompact ? 16.0 : 24.0;

        return RefreshIndicator(
          onRefresh: _refreshSettings,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: isCompact
                ? const EdgeInsets.symmetric(horizontal: 5, vertical: 12)
                : const EdgeInsets.all(24),
            children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Card(
                      margin: EdgeInsets.zero,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(20),
                        side: BorderSide(
                          color: cs.outlineVariant.withValues(alpha: 0.6),
                        ),
                      ),
                      child: Padding(
                        padding: EdgeInsets.all(cardPadding),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Erscheinungsbild',
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 12),
                            SizedBox(
                              width: double.infinity,
                              child: SegmentedButton<ThemeMode>(
                                segments: const [
                                  ButtonSegment(
                                    value: ThemeMode.system,
                                    label: Text('System'),
                                    icon: Icon(Icons.brightness_auto_rounded),
                                  ),
                                  ButtonSegment(
                                    value: ThemeMode.light,
                                    label: Text('Hell'),
                                    icon: Icon(Icons.light_mode_rounded),
                                  ),
                                  ButtonSegment(
                                    value: ThemeMode.dark,
                                    label: Text('Dunkel'),
                                    icon: Icon(Icons.dark_mode_rounded),
                                  ),
                                ],
                                selected: {widget.themeController.themeMode},
                                onSelectionChanged: (selection) {
                                  widget.themeController
                                      .setThemeMode(selection.first);
                                },
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Card(
                      margin: EdgeInsets.zero,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(20),
                        side: BorderSide(
                          color: cs.outlineVariant.withValues(alpha: 0.6),
                        ),
                      ),
                      child: Padding(
                        padding: EdgeInsets.all(cardPadding),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Backend-Verbindung',
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 12),
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: const Icon(Icons.api_rounded),
                              title: const Text('BFF-Endpunkt'),
                              subtitle: Text(ApiConfig.baseUrl),
                            ),
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: const Icon(Icons.shield_outlined),
                              title: const Text('Authentifizierung (BFF)'),
                              subtitle: Text(ApiConfig.bffModeLabel),
                            ),
                            const ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: Icon(Icons.devices_rounded),
                              title: Text('Plattform'),
                              subtitle: Text(kIsWeb ? 'Flutter Web' : 'Android'),
                            ),
                            const SizedBox(height: 12),
                            Wrap(
                              spacing: 12,
                              runSpacing: 10,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                FilledButton.tonalIcon(
                                  onPressed: _checking ? null : _testConnection,
                                  icon: _checking
                                      ? const SizedBox(
                                          width: 16,
                                          height: 16,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        )
                                      : const Icon(Icons.network_check_rounded),
                                  label: const Text('Verbindung testen'),
                                ),
                                if (_backendOnline != null)
                                  Chip(
                                    avatar: Icon(
                                      _backendOnline!
                                          ? Icons.check_circle_rounded
                                          : Icons.error_rounded,
                                      size: 18,
                                      color: _backendOnline!
                                          ? Colors.green
                                          : cs.error,
                                    ),
                                    label: Text(
                                      _backendOnline!
                                          ? 'Backend erreichbar'
                                          : 'Nicht erreichbar',
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: widget.onLogout,
                        icon: Icon(Icons.logout_rounded, color: cs.error),
                        label: Text(
                          'Von diesem Gerät abmelden',
                          style: TextStyle(color: cs.error),
                        ),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          side: BorderSide(color: cs.error),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        );
      },
    );
  }
}
