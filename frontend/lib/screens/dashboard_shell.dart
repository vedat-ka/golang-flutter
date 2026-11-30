import 'dart:typed_data';
import 'package:flutter/material.dart';

import '../services/auth_controller.dart';
import '../services/theme_controller.dart';
import '../widgets/user_avatar.dart';
import 'views/overview_view.dart';
import 'views/profile_view.dart';
import 'views/projects_view.dart';
import 'views/settings_view.dart';

class _NavDestination {
  final String label;
  final IconData icon;
  final IconData selectedIcon;

  const _NavDestination({
    required this.label,
    required this.icon,
    required this.selectedIcon,
  });
}

class DashboardShell extends StatefulWidget {
  final AuthController authController;
  final ThemeController themeController;
  final int selectedIndex;
  final ValueChanged<int> onSelectIndex;

  const DashboardShell({
    super.key,
    required this.authController,
    required this.themeController,
    required this.selectedIndex,
    required this.onSelectIndex,
  });

  @override
  State<DashboardShell> createState() => _DashboardShellState();
}

class _DashboardShellState extends State<DashboardShell> {
  bool _sidebarExpanded = true;
  int _viewEpoch = 0;

  int get _selectedIndex => widget.selectedIndex;

  @override
  void didUpdateWidget(covariant DashboardShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selectedIndex != oldWidget.selectedIndex) {
      _viewEpoch++;
    }
  }

  static const _destinations = [
    _NavDestination(
      label: 'Übersicht',
      icon: Icons.dashboard_outlined,
      selectedIcon: Icons.dashboard_rounded,
    ),
    _NavDestination(
      label: 'Projekte',
      icon: Icons.folder_outlined,
      selectedIcon: Icons.folder_rounded,
    ),
    _NavDestination(
      label: 'Benutzerdaten',
      icon: Icons.account_box_outlined,
      selectedIcon: Icons.account_box_rounded,
    ),
    _NavDestination(
      label: 'Einstellungen',
      icon: Icons.settings_outlined,
      selectedIcon: Icons.settings_rounded,
    ),
  ];

  void _selectIndex(int index, {bool closeDrawer = false}) {
    if (index == _selectedIndex) {
      setState(() => _viewEpoch++);
    } else {
      widget.onSelectIndex(index);
    }
    if (closeDrawer) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _confirmLogoutCurrentDevice() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Von diesem Gerät abmelden'),
        content: const Text(
          'Möchtest du dich nur auf diesem Gerät abmelden? Andere angemeldete Geräte bleiben aktiv.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Abbrechen'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Abmelden'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await widget.authController.logout();
    }
  }

  Future<void> _confirmLogoutAllDevices() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Von allen Geräten abmelden'),
        content: const Text(
          'Möchtest du dich wirklich sofort auf allen angemeldeten Geräten (Web & Android) abmelden?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Abbrechen'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Alle abmelden'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await widget.authController.logoutAll();
    }
  }

  Widget _buildActiveView() {
    final tenantKey = widget.authController.tenantKey ?? 'anonymous';
    final viewKey = '$tenantKey-$_viewEpoch';
    switch (_selectedIndex) {
      case 0:
        return OverviewView(
          key: ValueKey('overview-$viewKey'),
          authController: widget.authController,
          onNavigate: widget.onSelectIndex,
        );
      case 1:
        return ProjectsView(
          key: ValueKey('projects-$viewKey'),
          authController: widget.authController,
        );
      case 2:
        return ProfileView(
          key: ValueKey('profile-$viewKey'),
          authController: widget.authController,
        );
      case 3:
        return SettingsView(
          key: ValueKey('settings-$viewKey'),
          authController: widget.authController,
          themeController: widget.themeController,
          onLogout: _confirmLogoutCurrentDevice,
        );
      default:
        return OverviewView(
          key: ValueKey('overview-$viewKey'),
          authController: widget.authController,
          onNavigate: widget.onSelectIndex,
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDesktop = MediaQuery.sizeOf(context).width >= 900;
    final theme = Theme.of(context);
    final currentTitle = _destinations[_selectedIndex].label;

    return ListenableBuilder(
      listenable: widget.authController,
      builder: (context, _) {
        final user = widget.authController.user;
        final avatarBytes = user?.avatarBytes;

        if (isDesktop) {
          return Scaffold(
            body: Row(
              children: [
                _DesktopSidebar(
                  expanded: _sidebarExpanded,
                  selectedIndex: _selectedIndex,
                  destinations: _destinations,
                  userName: user?.name ?? '',
                  userEmail: user?.email ?? '',
                  userInitials: user?.initials ?? '?',
                  avatarBytes: avatarBytes,
                  onToggleExpanded: () =>
                      setState(() => _sidebarExpanded = !_sidebarExpanded),
                  onSelect: _selectIndex,
                  onProfileTap: () => _selectIndex(2),
                  onLogout: _confirmLogoutAllDevices,
                ),
                VerticalDivider(
                  width: 1,
                  thickness: 1,
                  color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
                ),
                Expanded(
                  child: Column(
                    children: [
                      _DesktopTopBar(
                        title: currentTitle,
                        userName: user?.name ?? '',
                        userRole: user?.role ?? '',
                        userInitials: user?.initials ?? '?',
                        avatarBytes: avatarBytes,
                        onProfileTap: () => _selectIndex(2),
                      ),
                      Expanded(child: _buildActiveView()),
                    ],
                  ),
                ),
              ],
            ),
          );
        }

        return Scaffold(
          appBar: AppBar(
            title: Text(currentTitle),
            actions: [
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: InkWell(
                  borderRadius: BorderRadius.circular(20),
                  onTap: () => _selectIndex(2),
                  child: UserAvatar(
                    imageBytes: avatarBytes,
                    initials: user?.initials ?? '?',
                    radius: 17,
                    backgroundColor: theme.colorScheme.primaryContainer,
                    foregroundColor: theme.colorScheme.onPrimaryContainer,
                  ),
                ),
              ),
            ],
          ),
          drawer: NavigationDrawer(
            selectedIndex: _selectedIndex,
            onDestinationSelected: (index) =>
                _selectIndex(index, closeDrawer: true),
            children: [
              InkWell(
                onTap: () => _selectIndex(2, closeDrawer: true),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
                  child: Row(
                    children: [
                      UserAvatar(
                        imageBytes: avatarBytes,
                        initials: user?.initials ?? '?',
                        radius: 24,
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              user?.name ?? 'Benutzer',
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                            Text(
                              user?.email ?? '',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const Divider(indent: 16, endIndent: 16),
              const SizedBox(height: 8),
              for (final dest in _destinations)
                NavigationDrawerDestination(
                  icon: Icon(dest.icon),
                  selectedIcon: Icon(dest.selectedIcon),
                  label: Text(dest.label),
                ),
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Divider(indent: 16, endIndent: 16),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: ListTile(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(28),
                  ),
                  leading: Icon(
                    Icons.logout_rounded,
                    color: theme.colorScheme.error,
                  ),
                  title: Text(
                    'Von allen Geräten abmelden',
                    style: TextStyle(
                      color: theme.colorScheme.error,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  onTap: () {
                    Navigator.of(context).pop();
                    _confirmLogoutAllDevices();
                  },
                ),
              ),
            ],
          ),
          body: _buildActiveView(),
        );
      },
    );
  }
}

class _DesktopSidebar extends StatelessWidget {
  final bool expanded;
  final int selectedIndex;
  final List<_NavDestination> destinations;
  final String userName;
  final String userEmail;
  final String userInitials;
  final Uint8List? avatarBytes;
  final VoidCallback onToggleExpanded;
  final ValueChanged<int> onSelect;
  final VoidCallback onProfileTap;
  final VoidCallback onLogout;

  const _DesktopSidebar({
    required this.expanded,
    required this.selectedIndex,
    required this.destinations,
    required this.userName,
    required this.userEmail,
    required this.userInitials,
    required this.avatarBytes,
    required this.onToggleExpanded,
    required this.onSelect,
    required this.onProfileTap,
    required this.onLogout,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      width: expanded ? 260 : 80,
      color: cs.surfaceContainerLow,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 18, 12, 14),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: cs.primary,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    Icons.dashboard_customize_rounded,
                    color: cs.onPrimary,
                    size: 22,
                  ),
                ),
                if (expanded) ...[
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'GoFlutter',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Seitenleiste einklappen',
                    onPressed: onToggleExpanded,
                    icon: const Icon(Icons.chevron_left_rounded),
                  ),
                ],
              ],
            ),
          ),
          if (!expanded)
            IconButton(
              tooltip: 'Seitenleiste ausklappen',
              onPressed: onToggleExpanded,
              icon: const Icon(Icons.chevron_right_rounded),
            ),
          const Divider(height: 1),
          const SizedBox(height: 12),
          Expanded(
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              itemCount: destinations.length,
              separatorBuilder: (_, __) => const SizedBox(height: 4),
              itemBuilder: (context, index) {
                final dest = destinations[index];
                final selected = index == selectedIndex;

                return Tooltip(
                  message: expanded ? '' : dest.label,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => onSelect(index),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 160),
                      padding: EdgeInsets.symmetric(
                        horizontal: expanded ? 14 : 0,
                        vertical: 12,
                      ),
                      decoration: BoxDecoration(
                        color: selected
                            ? cs.secondaryContainer
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        mainAxisAlignment: expanded
                            ? MainAxisAlignment.start
                            : MainAxisAlignment.center,
                        children: [
                          Icon(
                            selected ? dest.selectedIcon : dest.icon,
                            color: selected
                                ? cs.onSecondaryContainer
                                : cs.onSurfaceVariant,
                          ),
                          if (expanded) ...[
                            const SizedBox(width: 14),
                            Expanded(
                              child: Text(
                                dest.label,
                                style: TextStyle(
                                  fontWeight: selected
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  color: selected
                                      ? cs.onSecondaryContainer
                                      : cs.onSurfaceVariant,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              children: [
                if (expanded)
                  InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: onProfileTap,
                    child: Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: cs.surfaceContainerHighest.withValues(alpha: 0.5),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: [
                          UserAvatar(
                            imageBytes: avatarBytes,
                            initials: userInitials,
                            radius: 18,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  userName,
                                  style: theme.textTheme.labelLarge?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                                Text(
                                  userEmail,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: cs.onSurfaceVariant,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                else
                  Tooltip(
                    message: 'Benutzerdaten',
                    child: InkWell(
                      borderRadius: BorderRadius.circular(20),
                      onTap: onProfileTap,
                      child: UserAvatar(
                        imageBytes: avatarBytes,
                        initials: userInitials,
                        radius: 18,
                      ),
                    ),
                  ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: expanded
                      ? TextButton.icon(
                          onPressed: onLogout,
                          icon: Icon(Icons.logout_rounded, color: cs.error),
                          label: Text(
                            'Von allen Geräten abmelden',
                            style: TextStyle(color: cs.error),
                          ),
                          style: TextButton.styleFrom(
                            alignment: Alignment.centerLeft,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 12,
                            ),
                          ),
                        )
                      : IconButton(
                          tooltip: 'Von allen Geräten abmelden',
                          onPressed: onLogout,
                          icon: Icon(Icons.logout_rounded, color: cs.error),
                        ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DesktopTopBar extends StatelessWidget {
  final String title;
  final String userName;
  final String userRole;
  final String userInitials;
  final Uint8List? avatarBytes;
  final VoidCallback onProfileTap;

  const _DesktopTopBar({
    required this.title,
    required this.userName,
    required this.userRole,
    required this.userInitials,
    required this.avatarBytes,
    required this.onProfileTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      height: 68,
      padding: const EdgeInsets.symmetric(horizontal: 28),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        border: Border(
          bottom: BorderSide(
            color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
          ),
        ),
      ),
      child: Row(
        children: [
          Text(
            title,
            style: theme.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const Spacer(),
          InkWell(
            borderRadius: BorderRadius.circular(24),
            onTap: onProfileTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Row(
                children: [
                  Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        userName,
                        style: theme.textTheme.labelLarge?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        userRole,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(width: 10),
                  UserAvatar(
                    imageBytes: avatarBytes,
                    initials: userInitials,
                    radius: 18,
                    backgroundColor: theme.colorScheme.primaryContainer,
                    foregroundColor: theme.colorScheme.onPrimaryContainer,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
