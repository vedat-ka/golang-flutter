import 'package:flutter/material.dart';

import '../../models/models.dart';
import '../../services/api_service.dart';
import '../../services/auth_controller.dart';

class ProjectsView extends StatefulWidget {
  final AuthController authController;

  const ProjectsView({super.key, required this.authController});

  @override
  State<ProjectsView> createState() => _ProjectsViewState();
}

class _ProjectsViewState extends State<ProjectsView> {
  String _selectedFilter = 'Alle';
  String _searchQuery = '';
  List<ProjectItem> _projects = [];
  bool _loading = true;
  String? _error;
  String? _loadedTenantKey;
  late int _lastProjectsSyncVersion;
  DateTime? _lastLocalMutationAt;

  static const _statuses = ['Aktiv', 'Geplant', 'Abgeschlossen'];

  @override
  void initState() {
    super.initState();
    _loadedTenantKey = widget.authController.tenantKey;
    _lastProjectsSyncVersion = widget.authController.projectsSyncVersion;
    widget.authController.addListener(_onAuthChanged);
    _loadProjects();
    widget.authController.refreshUser();
  }

  @override
  void dispose() {
    widget.authController.removeListener(_onAuthChanged);
    super.dispose();
  }

  void _onAuthChanged() {
    if (!mounted) return;
    final currentVersion = widget.authController.projectsSyncVersion;
    if (currentVersion == _lastProjectsSyncVersion) return;

    _lastProjectsSyncVersion = currentVersion;
    final isOwnRecentMutation = _lastLocalMutationAt != null &&
        DateTime.now().difference(_lastLocalMutationAt!) <
            const Duration(seconds: 2);

    _loadProjects();
    if (!isOwnRecentMutation) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Projekte wurden live synchronisiert'),
        ),
      );
    }
  }

  @override
  void didUpdateWidget(covariant ProjectsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final currentTenant = widget.authController.tenantKey;
    if (currentTenant != _loadedTenantKey) {
      _loadedTenantKey = currentTenant;
      _projects = [];
      _error = null;
      _loadProjects();
    }
  }

  Future<void> _loadProjects() async {
    if (!widget.authController.isAuthenticated) return;
    final requestTenantKey = widget.authController.tenantKey;

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final items = await widget.authController.api.fetchProjects(
        token: widget.authController.token,
      );
      if (!mounted || widget.authController.tenantKey != requestTenantKey) {
        return;
      }
      setState(() {
        _projects = items;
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

  Future<void> _openProjectDialog({ProjectItem? existing}) async {
    final result = await showDialog<_ProjectFormResult>(
      context: context,
      builder: (_) => _ProjectEditorDialog(
        existing: existing,
        statuses: _statuses,
      ),
    );

    if (result == null || !mounted) return;

    try {
      _lastLocalMutationAt = DateTime.now();
      if (existing == null) {
        await widget.authController.api.createProject(
          token: widget.authController.token,
          name: result.name,
          description: result.description,
          status: result.status,
          progress: result.progress,
          platform: result.platform,
          openTasks: result.openTasks,
        );
      } else {
        await widget.authController.api.updateProject(
          token: widget.authController.token,
          id: existing.id,
          name: result.name,
          description: result.description,
          status: result.status,
          progress: result.progress,
          platform: result.platform,
          openTasks: result.openTasks,
        );
      }
      if (!mounted) return;
      await _loadProjects();
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.statusCode == 401) {
        await widget.authController.logout();
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message)),
      );
    }
  }

  Future<void> _deleteProject(ProjectItem project) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Projekt löschen'),
        content: Text('Möchtest du „${project.name}“ wirklich löschen?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Abbrechen'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Löschen'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    try {
      _lastLocalMutationAt = DateTime.now();
      await widget.authController.api.deleteProject(
        token: widget.authController.token,
        id: project.id,
      );
      if (!mounted) return;
      await _loadProjects();
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.statusCode == 401) {
        await widget.authController.logout();
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message)),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final userEmail = widget.authController.user?.email ?? '';

    if (_loading && _projects.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_error != null && _projects.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.cloud_off_rounded, size: 48, color: cs.error),
              const SizedBox(height: 12),
              Text(_error!, textAlign: TextAlign.center),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _loadProjects,
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Erneut versuchen'),
              ),
            ],
          ),
        ),
      );
    }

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

    final isCompact = MediaQuery.sizeOf(context).width < 600;

    return RefreshIndicator(
      onRefresh: _loadProjects,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: isCompact
            ? const EdgeInsets.symmetric(horizontal: 5, vertical: 12)
            : const EdgeInsets.all(24),
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 12,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: isCompact ? double.infinity : 280,
                    child: TextField(
                      decoration: InputDecoration(
                        hintText: 'Eigene Projekte durchsuchen...',
                        prefixIcon: const Icon(Icons.search_rounded),
                        isDense: true,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onChanged: (value) =>
                          setState(() => _searchQuery = value),
                    ),
                  ),
                  for (final filter in [
                    'Alle',
                    'Aktiv',
                    'Abgeschlossen',
                    'Geplant',
                  ])
                    ChoiceChip(
                      label: Text(filter),
                      selected: _selectedFilter == filter,
                      onSelected: (_) =>
                          setState(() => _selectedFilter = filter),
                    ),
                ],
              ),
              FilledButton.icon(
                onPressed: () => _openProjectDialog(),
                icon: const Icon(Icons.add_rounded),
                label: const Text('Neues Projekt'),
              ),
            ],
          ),
          SizedBox(height: isCompact ? 14 : 20),
          if (_projects.isEmpty)
            Card(
              margin: EdgeInsets.zero,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(
                  color: cs.outlineVariant.withValues(alpha: 0.6),
                ),
              ),
              child: Padding(
                padding: EdgeInsets.all(isCompact ? 20 : 36),
                child: Column(
                  children: [
                    Icon(
                      Icons.folder_open_rounded,
                      size: 48,
                      color: cs.primary,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Noch keine Projekte in deinem Workspace',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Alle Projekte hier sind strikt auf dein Konto ($userEmail) isoliert.',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 20),
                    FilledButton.icon(
                      onPressed: () => _openProjectDialog(),
                      icon: const Icon(Icons.add_rounded),
                      label: const Text('Erstes Projekt anlegen'),
                    ),
                  ],
                ),
              ),
            )
          else if (filtered.isEmpty)
            Card(
              margin: EdgeInsets.zero,
              elevation: 0,
              child: Padding(
                padding: EdgeInsets.all(isCompact ? 20 : 32),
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
                margin: EdgeInsets.zero,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                  side: BorderSide(
                    color: cs.outlineVariant.withValues(alpha: 0.6),
                  ),
                ),
                child: Padding(
                  padding: EdgeInsets.all(isCompact ? 16 : 20),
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
                          const SizedBox(width: 4),
                          IconButton(
                            tooltip: 'Bearbeiten',
                            onPressed: () =>
                                _openProjectDialog(existing: project),
                            icon: const Icon(Icons.edit_outlined, size: 20),
                          ),
                          IconButton(
                            tooltip: 'Löschen',
                            onPressed: () => _deleteProject(project),
                            icon: Icon(
                              Icons.delete_outline_rounded,
                              size: 20,
                              color: cs.error,
                            ),
                          ),
                        ],
                      ),
                      if (project.description.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(
                          project.description,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ],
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
                          const SizedBox(width: 14),
                          Icon(
                            Icons.task_alt_rounded,
                            size: 16,
                            color: cs.onSurfaceVariant,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            '${project.openTasks} offen',
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: cs.onSurfaceVariant,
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
      ),
    );
  }
}

class _ProjectFormResult {
  final String name;
  final String description;
  final String status;
  final double progress;
  final String platform;
  final int openTasks;

  const _ProjectFormResult({
    required this.name,
    required this.description,
    required this.status,
    required this.progress,
    required this.platform,
    required this.openTasks,
  });
}

class _ProjectEditorDialog extends StatefulWidget {
  final ProjectItem? existing;
  final List<String> statuses;

  const _ProjectEditorDialog({
    required this.existing,
    required this.statuses,
  });

  @override
  State<_ProjectEditorDialog> createState() => _ProjectEditorDialogState();
}

class _ProjectEditorDialogState extends State<_ProjectEditorDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameCtrl;
  late final TextEditingController _descCtrl;
  late final TextEditingController _platformCtrl;
  late final TextEditingController _tasksCtrl;
  late String _status;
  late double _progress;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _nameCtrl = TextEditingController(text: existing?.name ?? '');
    _descCtrl = TextEditingController(text: existing?.description ?? '');
    _platformCtrl =
        TextEditingController(text: existing?.platform ?? 'Web & Android');
    _tasksCtrl = TextEditingController(text: '${existing?.openTasks ?? 0}');
    _status = existing?.status ?? 'Aktiv';
    _progress = existing?.progress ?? 0.0;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _descCtrl.dispose();
    _platformCtrl.dispose();
    _tasksCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) return;
    Navigator.of(context).pop(
      _ProjectFormResult(
        name: _nameCtrl.text.trim(),
        description: _descCtrl.text.trim(),
        status: _status,
        progress: _progress,
        platform: _platformCtrl.text.trim(),
        openTasks: int.tryParse(_tasksCtrl.text.trim()) ?? 0,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isNew = widget.existing == null;

    return AlertDialog(
      title: Text(isNew ? 'Neues Projekt anlegen' : 'Projekt bearbeiten'),
      content: SingleChildScrollView(
        child: SizedBox(
          width: 420,
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextFormField(
                  controller: _nameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Projektname *',
                    prefixIcon: Icon(Icons.folder_outlined),
                  ),
                  validator: (v) {
                    if (v == null || v.trim().length < 2) {
                      return 'Mindestens 2 Zeichen erforderlich';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _descCtrl,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'Beschreibung',
                    prefixIcon: Icon(Icons.notes_rounded),
                  ),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: _status,
                  decoration: const InputDecoration(
                    labelText: 'Status',
                    prefixIcon: Icon(Icons.flag_outlined),
                  ),
                  items: [
                    for (final s in widget.statuses)
                      DropdownMenuItem(value: s, child: Text(s)),
                  ],
                  onChanged: (val) {
                    if (val == null) return;
                    setState(() {
                      _status = val;
                      if (_status == 'Abgeschlossen') {
                        _progress = 1.0;
                        _tasksCtrl.text = '0';
                      }
                    });
                  },
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _platformCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Plattform / Bereich',
                    hintText: 'z. B. Backend · Go',
                    prefixIcon: Icon(Icons.layers_outlined),
                  ),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _tasksCtrl,
                  keyboardType: TextInputType.number,
                  enabled: _status != 'Abgeschlossen',
                  decoration: const InputDecoration(
                    labelText: 'Offene Aufgaben',
                    prefixIcon: Icon(Icons.task_alt_rounded),
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('Fortschritt'),
                    Text(
                      '${(_progress * 100).round()}%',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
                Slider(
                  value: _progress,
                  divisions: 20,
                  onChanged: _status == 'Abgeschlossen'
                      ? null
                      : (val) => setState(() => _progress = val),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Abbrechen'),
        ),
        FilledButton(
          onPressed: _submit,
          child: Text(isNew ? 'Erstellen' : 'Speichern'),
        ),
      ],
    );
  }
}
