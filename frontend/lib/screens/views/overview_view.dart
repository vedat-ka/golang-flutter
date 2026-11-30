import 'package:flutter/material.dart';

import '../../models/models.dart';
import '../../services/api_service.dart';
import '../../services/auth_controller.dart';

class OverviewView extends StatefulWidget {
  final AuthController authController;
  final ValueChanged<int> onNavigate;

  const OverviewView({
    super.key,
    required this.authController,
    required this.onNavigate,
  });

  @override
  State<OverviewView> createState() => _OverviewViewState();
}

class _OverviewViewState extends State<OverviewView> {
  DashboardData? _data;
  bool _loading = true;
  String? _error;
  String? _loadedTenantKey;
  late int _lastSyncSignature;

  int get _currentSyncSignature =>
      widget.authController.profileSyncVersion +
      widget.authController.projectsSyncVersion;

  @override
  void initState() {
    super.initState();
    _loadedTenantKey = widget.authController.tenantKey;
    _lastSyncSignature = _currentSyncSignature;
    widget.authController.addListener(_onAuthChanged);
    _loadDashboard();
  }

  @override
  void dispose() {
    widget.authController.removeListener(_onAuthChanged);
    super.dispose();
  }

  void _onAuthChanged() {
    if (!mounted) return;
    final signature = _currentSyncSignature;
    if (signature == _lastSyncSignature) return;
    _lastSyncSignature = signature;
    _loadDashboard();
  }

  @override
  void didUpdateWidget(covariant OverviewView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final currentTenant = widget.authController.tenantKey;
    if (currentTenant != _loadedTenantKey) {
      _loadedTenantKey = currentTenant;
      _data = null;
      _error = null;
      _loadDashboard();
    }
  }

  Future<void> _loadDashboard() async {
    if (!widget.authController.isAuthenticated) return;
    final requestTenantKey = widget.authController.tenantKey;
    final expectedUserId = widget.authController.user?.id;

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final data = await widget.authController.api.fetchDashboard(
        token: widget.authController.token,
      );
      if (!mounted) return;
      // Verhindert, dass eine verspätete Antwort eines vorherigen Mandanten angezeigt wird
      if (widget.authController.tenantKey != requestTenantKey ||
          (expectedUserId != null && data.user.id != expectedUserId)) {
        return;
      }
      widget.authController.syncUser(data.user);
      setState(() {
        _data = data;
        _loading = false;
      });
    } on ApiException catch (e) {
      if (widget.authController.tenantKey != requestTenantKey) return;
      if (e.statusCode == 401) {
        await widget.authController.logout();
        return;
      }
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    }
  }

  IconData _mapIcon(String iconName) {
    switch (iconName) {
      case 'people':
        return Icons.people_alt_rounded;
      case 'folder':
        return Icons.folder_copy_rounded;
      case 'task':
        return Icons.task_alt_rounded;
      case 'check':
        return Icons.verified_rounded;
      default:
        return Icons.analytics_rounded;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final user = widget.authController.user;

    if (_loading && _data == null) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_error != null && _data == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.cloud_off_rounded,
                size: 48,
                color: theme.colorScheme.error,
              ),
              const SizedBox(height: 12),
              Text(
                _error!,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyLarge,
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _loadDashboard,
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Erneut versuchen'),
              ),
            ],
          ),
        ),
      );
    }

    final stats = _data?.stats ?? [];
    final activities = _data?.activities ?? [];
    final isCompact = MediaQuery.sizeOf(context).width < 600;

    return RefreshIndicator(
      onRefresh: _loadDashboard,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: isCompact
            ? const EdgeInsets.symmetric(horizontal: 5, vertical: 12)
            : const EdgeInsets.all(24),
        children: [
          _WelcomeBanner(
            name: user?.name ?? 'Benutzer',
            email: user?.email ?? '',
            role: user?.role ?? 'Mitglied',
            onRefresh: _loadDashboard,
            loading: _loading,
          ),
          SizedBox(height: isCompact ? 12 : 24),
          LayoutBuilder(
            builder: (context, constraints) {
              final crossAxisCount = constraints.maxWidth >= 1000
                  ? 4
                  : constraints.maxWidth >= 600
                      ? 2
                      : 1;
              final spacing = isCompact ? 10.0 : 16.0;
              final cardWidth =
                  (constraints.maxWidth - (crossAxisCount - 1) * spacing) /
                      crossAxisCount;

              return Wrap(
                spacing: spacing,
                runSpacing: spacing,
                children: [
                  for (final stat in stats)
                    SizedBox(
                      width: cardWidth,
                      child: _StatCard(
                        stat: stat,
                        icon: _mapIcon(stat.icon),
                      ),
                    ),
                ],
              );
            },
          ),
          SizedBox(height: isCompact ? 12 : 24),
          LayoutBuilder(
            builder: (context, constraints) {
              final sideBySide = constraints.maxWidth >= 860;
              final activityCard = _ActivitiesCard(activities: activities);
              final quickActionsCard = _QuickActionsCard(
                onOpenProjects: () => widget.onNavigate(1),
                onOpenProfile: () => widget.onNavigate(2),
                onOpenSettings: () => widget.onNavigate(3),
              );

              if (sideBySide) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 3, child: activityCard),
                    const SizedBox(width: 16),
                    Expanded(flex: 2, child: quickActionsCard),
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  activityCard,
                  SizedBox(height: isCompact ? 12 : 16),
                  quickActionsCard,
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _WelcomeBanner extends StatelessWidget {
  final String name;
  final String email;
  final String role;
  final VoidCallback onRefresh;
  final bool loading;

  const _WelcomeBanner({
    required this.name,
    required this.email,
    required this.role,
    required this.onRefresh,
    required this.loading,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [cs.primaryContainer, cs.secondaryContainer],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Hallo, $name!',
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: cs.onPrimaryContainer,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Workspace: $email · Rolle: $role · Mandantenisolierte Live-Daten.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: cs.onPrimaryContainer.withValues(alpha: 0.85),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          IconButton.filledTonal(
            tooltip: 'Daten aktualisieren',
            onPressed: loading ? null : onRefresh,
            icon: loading
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
    );
  }
}

class _StatCard extends StatelessWidget {
  final DashboardStat stat;
  final IconData icon;

  const _StatCard({required this.stat, required this.icon});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: cs.outlineVariant.withValues(alpha: 0.6),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: cs.primaryContainer.withValues(alpha: 0.7),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(icon, color: cs.primary, size: 22),
                ),
                const Spacer(),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: cs.secondaryContainer.withValues(alpha: 0.7),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    stat.change,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: cs.onSecondaryContainer,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            Text(
              stat.value,
              style: theme.textTheme.headlineMedium?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              stat.label,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: cs.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ActivitiesCard extends StatelessWidget {
  final List<ActivityItem> activities;

  const _ActivitiesCard({required this.activities});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.6)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Letzte Aktivitäten',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 12),
            if (activities.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 20),
                child: Text('Keine Aktivitäten vorhanden.'),
              )
            else
              for (int i = 0; i < activities.length; i++) ...[
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: CircleAvatar(
                    backgroundColor: activities[i].status == 'success'
                        ? Colors.green.withValues(alpha: 0.15)
                        : cs.primaryContainer,
                    child: Icon(
                      activities[i].status == 'success'
                          ? Icons.check_circle_outline_rounded
                          : Icons.info_outline_rounded,
                      color: activities[i].status == 'success'
                          ? Colors.green.shade700
                          : cs.primary,
                    ),
                  ),
                  title: Text(
                    activities[i].title,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(activities[i].subtitle),
                  trailing: Text(
                    activities[i].timestamp,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ),
                if (i < activities.length - 1) const Divider(height: 1),
              ],
          ],
        ),
      ),
    );
  }
}

class _QuickActionsCard extends StatelessWidget {
  final VoidCallback onOpenProjects;
  final VoidCallback onOpenProfile;
  final VoidCallback onOpenSettings;

  const _QuickActionsCard({
    required this.onOpenProjects,
    required this.onOpenProfile,
    required this.onOpenSettings,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.6)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Schnellzugriff',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 12),
            _ActionTile(
              icon: Icons.folder_open_rounded,
              title: 'Projekte verwalten',
              subtitle: 'Status ansehen und filtern',
              onTap: onOpenProjects,
            ),
            const SizedBox(height: 8),
            _ActionTile(
              icon: Icons.account_box_rounded,
              title: 'Benutzerbild & Daten',
              subtitle: 'Profilfoto hochladen & persönliche Daten ausfüllen',
              onTap: onOpenProfile,
            ),
            const SizedBox(height: 8),
            _ActionTile(
              icon: Icons.tune_rounded,
              title: 'Einstellungen & API',
              subtitle: 'Design-Modus und Backend-Status',
              onTap: onOpenSettings,
            ),
          ],
        ),
      ),
    );
  }
}

class _ActionTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _ActionTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ListTile(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      tileColor: cs.surfaceContainerHighest.withValues(alpha: 0.4),
      leading: Icon(icon, color: cs.primary),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Text(subtitle),
      trailing: const Icon(Icons.arrow_forward_ios_rounded, size: 16),
      onTap: onTap,
    );
  }
}
