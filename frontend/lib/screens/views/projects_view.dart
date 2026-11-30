import 'package:flutter/material.dart';

class _ProjectItem {
  final String name;
  final String description;
  final String status;
  final double progress;
  final String platform;

  const _ProjectItem({
    required this.name,
    required this.description,
    required this.status,
    required this.progress,
    required this.platform,
  });
}

class ProjectsView extends StatefulWidget {
  const ProjectsView({super.key});

  @override
  State<ProjectsView> createState() => _ProjectsViewState();
}

class _ProjectsViewState extends State<ProjectsView> {
  String _selectedFilter = 'Alle';
  String _searchQuery = '';

  final List<_ProjectItem> _projects = const [
    _ProjectItem(
      name: 'Golang Auth API',
      description: 'REST-Endpunkte für Registrierung, Login, JWT & PostgreSQL.',
      status: 'Aktiv',
      progress: 0.92,
      platform: 'Backend · Go',
    ),
    _ProjectItem(
      name: 'Flutter Web Portal',
      description: 'Responsive Dashboard mit einklappbarer Seitennavigation.',
      status: 'Aktiv',
      progress: 0.85,
      platform: 'Web · Nginx',
    ),
    _ProjectItem(
      name: 'Flutter Android App',
      description: 'Mobile App mit Navigation Drawer & nativer Darstellung.',
      status: 'Aktiv',
      progress: 0.80,
      platform: 'Android · APK',
    ),
    _ProjectItem(
      name: 'Docker Orchestrierung',
      description: 'Multi-Stage Container für Postgres, Go API & Flutter Web.',
      status: 'Abgeschlossen',
      progress: 1.0,
      platform: 'DevOps · Docker',
    ),
    _ProjectItem(
      name: 'Push-Benachrichtigungen',
      description: 'Geplante Echtzeit-Benachrichtigungen für Mobilgeräte.',
      status: 'Geplant',
      progress: 0.20,
      platform: 'Android & Web',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    final filtered = _projects.where((p) {
      final matchesFilter =
          _selectedFilter == 'Alle' || p.status == _selectedFilter;
      final q = _searchQuery.trim().toLowerCase();
      final matchesSearch = q.isEmpty ||
          p.name.toLowerCase().contains(q) ||
          p.description.toLowerCase().contains(q) ||
          p.platform.toLowerCase().contains(q);
      return matchesFilter && matchesSearch;
    }).toList();

    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SizedBox(
              width: 300,
              child: TextField(
                decoration: InputDecoration(
                  hintText: 'Projekte durchsuchen...',
                  prefixIcon: const Icon(Icons.search_rounded),
                  isDense: true,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                onChanged: (value) => setState(() => _searchQuery = value),
              ),
            ),
            for (final filter in ['Alle', 'Aktiv', 'Abgeschlossen', 'Geplant'])
              ChoiceChip(
                label: Text(filter),
                selected: _selectedFilter == filter,
                onSelected: (_) => setState(() => _selectedFilter = filter),
              ),
          ],
        ),
        const SizedBox(height: 20),
        if (filtered.isEmpty)
          Card(
            elevation: 0,
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Center(
                child: Text(
                  'Keine Projekte für diese Auswahl gefunden.',
                  style: theme.textTheme.bodyLarge?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          )
        else
          for (final project in filtered) ...[
            Card(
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
                        Expanded(
                          child: Text(
                            project.name,
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        Chip(
                          label: Text(project.status),
                          visualDensity: VisualDensity.compact,
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      project.description,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Icon(
                          Icons.layers_outlined,
                          size: 16,
                          color: cs.primary,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          project.platform,
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: cs.primary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const Spacer(),
                        Text(
                          '${(project.progress * 100).round()}%',
                          style: theme.textTheme.labelMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: LinearProgressIndicator(
                        value: project.progress,
                        minHeight: 7,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
          ],
      ],
    );
  }
}
