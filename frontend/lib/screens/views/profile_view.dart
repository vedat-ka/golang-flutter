import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../services/auth_controller.dart';
import '../../widgets/user_avatar.dart';

class ProfileView extends StatefulWidget {
  final AuthController authController;

  const ProfileView({super.key, required this.authController});

  @override
  State<ProfileView> createState() => _ProfileViewState();
}

class _ProfileViewState extends State<ProfileView> {
  final _formKey = GlobalKey<FormState>();
  final _picker = ImagePicker();

  late final TextEditingController _nameController;
  late final TextEditingController _phoneController;
  late final TextEditingController _birthDateController;
  late final TextEditingController _companyController;
  late final TextEditingController _addressController;
  late final TextEditingController _postalCodeController;
  late final TextEditingController _cityController;
  late final TextEditingController _bioController;

  Uint8List? _pendingAvatarBytes;
  String? _pendingAvatarDataUrl;
  bool _avatarChanged = false;
  bool _pickingImage = false;
  bool _refreshing = false;
  late int _lastProfileSyncVersion;
  DateTime? _lastLocalSaveAt;

  @override
  void initState() {
    super.initState();
    final user = widget.authController.user;
    _lastProfileSyncVersion = widget.authController.profileSyncVersion;
    _nameController = TextEditingController(text: user?.name ?? '');
    _phoneController = TextEditingController(text: user?.phone ?? '');
    _birthDateController = TextEditingController(text: user?.birthDate ?? '');
    _companyController = TextEditingController(text: user?.company ?? '');
    _addressController = TextEditingController(text: user?.address ?? '');
    _postalCodeController = TextEditingController(text: user?.postalCode ?? '');
    _cityController = TextEditingController(text: user?.city ?? '');
    _bioController = TextEditingController(text: user?.bio ?? '');

    widget.authController.addListener(_onAuthChanged);

    // Bei jedem View-Wechsel frische Benutzerdaten aus dem Backend laden
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _refreshProfile(silent: true);
      }
    });
  }

  @override
  void dispose() {
    widget.authController.removeListener(_onAuthChanged);
    _nameController.dispose();
    _phoneController.dispose();
    _birthDateController.dispose();
    _companyController.dispose();
    _addressController.dispose();
    _postalCodeController.dispose();
    _cityController.dispose();
    _bioController.dispose();
    super.dispose();
  }

  void _onAuthChanged() {
    if (!mounted) return;
    final currentSyncVersion = widget.authController.profileSyncVersion;
    if (currentSyncVersion == _lastProfileSyncVersion) return;

    _lastProfileSyncVersion = currentSyncVersion;
    final isOwnRecentSave = _lastLocalSaveAt != null &&
        DateTime.now().difference(_lastLocalSaveAt!) <
            const Duration(seconds: 2);

    setState(() {
      _syncControllersFromUser();
      _avatarChanged = false;
      _pendingAvatarBytes = null;
      _pendingAvatarDataUrl = null;
    });

    if (!isOwnRecentSave) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Benutzerdaten wurden live von einem anderen Gerät synchronisiert',
          ),
        ),
      );
    }
  }

  void _syncControllersFromUser() {
    final user = widget.authController.user;
    _nameController.text = user?.name ?? '';
    _phoneController.text = user?.phone ?? '';
    _birthDateController.text = user?.birthDate ?? '';
    _companyController.text = user?.company ?? '';
    _addressController.text = user?.address ?? '';
    _postalCodeController.text = user?.postalCode ?? '';
    _cityController.text = user?.city ?? '';
    _bioController.text = user?.bio ?? '';
  }

  Future<void> _refreshProfile({bool silent = false}) async {
    if (mounted) {
      setState(() => _refreshing = true);
    }
    final success = await widget.authController.refreshUser();
    if (!mounted) return;

    if (success) {
      setState(() {
        _syncControllersFromUser();
        _avatarChanged = false;
        _pendingAvatarBytes = null;
        _pendingAvatarDataUrl = null;
        _refreshing = false;
      });
    } else {
      setState(() => _refreshing = false);
      if (!silent && widget.authController.isAuthenticated) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              widget.authController.error ??
                  'Benutzerdaten konnten nicht aktualisiert werden',
            ),
          ),
        );
      }
    }
  }

  Future<void> _pickImage(ImageSource source) async {
    setState(() => _pickingImage = true);
    try {
      final picked = await _picker.pickImage(
        source: source,
        maxWidth: 512,
        maxHeight: 512,
        imageQuality: 85,
      );
      if (picked == null) return;

      final bytes = await picked.readAsBytes();
      if (bytes.length > 2 * 1024 * 1024) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Das ausgewählte Bild ist zu groß (maximal 2 MB).'),
          ),
        );
        return;
      }

      final mime = _detectMimeType(picked.name, picked.mimeType);
      final dataUrl = 'data:$mime;base64,${base64Encode(bytes)}';

      if (!mounted) return;
      setState(() {
        _pendingAvatarBytes = bytes;
        _pendingAvatarDataUrl = dataUrl;
        _avatarChanged = true;
      });
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Bild konnte nicht geladen werden.'),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _pickingImage = false);
      }
    }
  }

  String _detectMimeType(String filename, String? mimeType) {
    final normalized = (mimeType ?? '').toLowerCase();
    if (normalized == 'image/png' ||
        normalized == 'image/jpeg' ||
        normalized == 'image/webp') {
      return normalized;
    }
    final lower = filename.toLowerCase();
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.webp')) return 'image/webp';
    return 'image/jpeg';
  }

  void _removeAvatar() {
    setState(() {
      _pendingAvatarBytes = null;
      _pendingAvatarDataUrl = '';
      _avatarChanged = true;
    });
  }

  Future<void> _pickBirthDate() async {
    final initial =
        DateTime.tryParse(_birthDateController.text) ?? DateTime(1995, 1, 1);
    final selected = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(1920),
      lastDate: DateTime.now(),
      helpText: 'Geburtsdatum auswählen',
    );
    if (selected != null) {
      final y = selected.year.toString().padLeft(4, '0');
      final m = selected.month.toString().padLeft(2, '0');
      final d = selected.day.toString().padLeft(2, '0');
      setState(() {
        _birthDateController.text = '$y-$m-$d';
      });
    }
  }

  Future<void> _saveProfile() async {
    if (!_formKey.currentState!.validate()) return;

    _lastLocalSaveAt = DateTime.now();
    final success = await widget.authController.updateProfile(
      name: _nameController.text.trim(),
      phone: _phoneController.text.trim(),
      birthDate: _birthDateController.text.trim(),
      company: _companyController.text.trim(),
      address: _addressController.text.trim(),
      postalCode: _postalCodeController.text.trim(),
      city: _cityController.text.trim(),
      bio: _bioController.text.trim(),
      avatarData: _avatarChanged ? (_pendingAvatarDataUrl ?? '') : null,
    );
    if (!mounted) return;

    if (success) {
      setState(() {
        _avatarChanged = false;
        _pendingAvatarBytes = null;
        _pendingAvatarDataUrl = null;
      });
    }

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          success
              ? 'Benutzerbild & Daten wurden in PostgreSQL gespeichert'
              : (widget.authController.error ?? 'Speichern fehlgeschlagen'),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    return ListenableBuilder(
      listenable: widget.authController,
      builder: (context, _) {
        final user = widget.authController.user;
        final busy = widget.authController.isBusy;
        final displayedBytes =
            _avatarChanged ? _pendingAvatarBytes : user?.avatarBytes;
        final hasAvatar = displayedBytes != null && displayedBytes.isNotEmpty;
        final completion = user?.profileCompletion ?? 0.0;

        final isCompact = MediaQuery.sizeOf(context).width < 600;
        final cardPadding = isCompact ? 16.0 : 24.0;

        return RefreshIndicator(
          onRefresh: () => _refreshProfile(silent: false),
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: isCompact
                ? const EdgeInsets.symmetric(horizontal: 5, vertical: 12)
                : const EdgeInsets.all(24),
            children: [
              if (_refreshing) ...[
                const LinearProgressIndicator(minHeight: 3),
                const SizedBox(height: 12),
              ],
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 780),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Karte 1: Profilbild & Fortschritt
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
                            Wrap(
                              spacing: 24,
                              runSpacing: 16,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Stack(
                                  alignment: Alignment.bottomRight,
                                  children: [
                                    UserAvatar(
                                      imageBytes: displayedBytes,
                                      initials: user?.initials ?? '?',
                                      radius: 48,
                                    ),
                                    Material(
                                      color: cs.primaryContainer,
                                      shape: const CircleBorder(),
                                      child: IconButton(
                                        tooltip: 'Bild auswählen',
                                        onPressed: busy || _pickingImage
                                            ? null
                                            : () => _pickImage(
                                                ImageSource.gallery),
                                        icon: _pickingImage
                                            ? const SizedBox(
                                                width: 16,
                                                height: 16,
                                                child:
                                                    CircularProgressIndicator(
                                                  strokeWidth: 2,
                                                ),
                                              )
                                            : Icon(
                                                Icons.camera_alt_rounded,
                                                size: 18,
                                                color: cs.onPrimaryContainer,
                                              ),
                                      ),
                                    ),
                                  ],
                                ),
                                ConstrainedBox(
                                  constraints:
                                      const BoxConstraints(maxWidth: 460),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Flexible(
                                            child: Text(
                                              user?.name ?? 'Benutzer',
                                              style: theme
                                                  .textTheme.headlineSmall
                                                  ?.copyWith(
                                                fontWeight: FontWeight.w700,
                                              ),
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                          const SizedBox(width: 10),
                                          Chip(
                                            label:
                                                Text(user?.role ?? 'Mitglied'),
                                            visualDensity:
                                                VisualDensity.compact,
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        user?.email ?? '',
                                        style: theme.textTheme.bodyMedium
                                            ?.copyWith(
                                          color: cs.onSurfaceVariant,
                                        ),
                                      ),
                                      const SizedBox(height: 14),
                                      Wrap(
                                        spacing: 10,
                                        runSpacing: 8,
                                        children: [
                                          FilledButton.tonalIcon(
                                            onPressed: busy || _pickingImage
                                                ? null
                                                : () => _pickImage(
                                                    ImageSource.gallery),
                                            icon: const Icon(
                                              Icons.photo_library_outlined,
                                              size: 18,
                                            ),
                                            label: Text(
                                              kIsWeb ||
                                                      (defaultTargetPlatform !=
                                                              TargetPlatform
                                                                  .android &&
                                                          defaultTargetPlatform !=
                                                              TargetPlatform.iOS)
                                                  ? 'Bild hochladen'
                                                  : 'Aus Galerie wählen',
                                            ),
                                          ),
                                          if (!kIsWeb &&
                                              (defaultTargetPlatform ==
                                                      TargetPlatform.android ||
                                                  defaultTargetPlatform ==
                                                      TargetPlatform.iOS))
                                            OutlinedButton.icon(
                                              onPressed: busy || _pickingImage
                                                  ? null
                                                  : () => _pickImage(
                                                      ImageSource.camera),
                                              icon: const Icon(
                                                Icons.photo_camera_outlined,
                                                size: 18,
                                              ),
                                              label: const Text('Kamera'),
                                            ),
                                          if (hasAvatar)
                                            TextButton.icon(
                                              onPressed:
                                                  busy ? null : _removeAvatar,
                                              icon: Icon(
                                                Icons.delete_outline_rounded,
                                                size: 18,
                                                color: cs.error,
                                              ),
                                              label: Text(
                                                'Entfernen',
                                                style:
                                                    TextStyle(color: cs.error),
                                              ),
                                            ),
                                        ],
                                      ),
                                      if (_avatarChanged) ...[
                                        const SizedBox(height: 8),
                                        Text(
                                          'Neues Bild ausgewählt – bitte unten auf „Benutzerdaten speichern“ klicken.',
                                          style: theme.textTheme.labelMedium
                                              ?.copyWith(
                                            color: cs.primary,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 20),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  'Profilvollständigkeit',
                                  style: theme.textTheme.labelMedium?.copyWith(
                                    color: cs.onSurfaceVariant,
                                  ),
                                ),
                                Text(
                                  '${(completion * 100).round()}%',
                                  style: theme.textTheme.labelMedium?.copyWith(
                                    fontWeight: FontWeight.w700,
                                    color: cs.primary,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(6),
                              child: LinearProgressIndicator(
                                value: completion,
                                minHeight: 7,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),

                    // Karte 2: Persönliche Daten zum Ausfüllen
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
                        child: Form(
                          key: _formKey,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text(
                                'Benutzerdaten ausfüllen',
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'Alle Angaben und dein Profilbild werden direkt in PostgreSQL gespeichert.',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                              const SizedBox(height: 20),
                              LayoutBuilder(
                                builder: (context, constraints) {
                                  final twoColumns =
                                      constraints.maxWidth >= 560;
                                  return Column(
                                    children: [
                                      _ResponsiveRow(
                                        twoColumns: twoColumns,
                                        first: TextFormField(
                                          controller: _nameController,
                                          enabled: !busy,
                                          decoration: const InputDecoration(
                                            labelText: 'Vollständiger Name *',
                                            prefixIcon:
                                                Icon(Icons.person_outline),
                                          ),
                                          validator: (value) {
                                            if (value == null ||
                                                value.trim().length < 2) {
                                              return 'Mindestens 2 Zeichen erforderlich';
                                            }
                                            return null;
                                          },
                                        ),
                                        second: TextFormField(
                                          key: ValueKey('email-${user?.email}'),
                                          initialValue: user?.email ?? '',
                                          enabled: false,
                                          decoration: const InputDecoration(
                                            labelText: 'E-Mail-Adresse',
                                            prefixIcon:
                                                Icon(Icons.mail_outline),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(height: 14),
                                      _ResponsiveRow(
                                        twoColumns: twoColumns,
                                        first: TextFormField(
                                          controller: _phoneController,
                                          enabled: !busy,
                                          keyboardType: TextInputType.phone,
                                          decoration: const InputDecoration(
                                            labelText: 'Telefonnummer',
                                            hintText: '+49 170 1234567',
                                            prefixIcon:
                                                Icon(Icons.phone_outlined),
                                          ),
                                        ),
                                        second: TextFormField(
                                          controller: _birthDateController,
                                          enabled: !busy,
                                          readOnly: true,
                                          onTap: _pickBirthDate,
                                          decoration: InputDecoration(
                                            labelText: 'Geburtsdatum',
                                            hintText: 'JJJJ-MM-TT',
                                            prefixIcon: const Icon(
                                              Icons.cake_outlined,
                                            ),
                                            suffixIcon: IconButton(
                                              tooltip: 'Datum auswählen',
                                              onPressed:
                                                  busy ? null : _pickBirthDate,
                                              icon: const Icon(
                                                Icons.calendar_today_rounded,
                                                size: 18,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(height: 14),
                                      TextFormField(
                                        controller: _companyController,
                                        enabled: !busy,
                                        decoration: const InputDecoration(
                                          labelText:
                                              'Unternehmen / Organisation',
                                          prefixIcon:
                                              Icon(Icons.business_outlined),
                                        ),
                                      ),
                                      const SizedBox(height: 14),
                                      TextFormField(
                                        controller: _addressController,
                                        enabled: !busy,
                                        decoration: const InputDecoration(
                                          labelText: 'Straße & Hausnummer',
                                          prefixIcon: Icon(Icons.home_outlined),
                                        ),
                                      ),
                                      const SizedBox(height: 14),
                                      _ResponsiveRow(
                                        twoColumns: twoColumns,
                                        firstFlex: 2,
                                        secondFlex: 3,
                                        first: TextFormField(
                                          controller: _postalCodeController,
                                          enabled: !busy,
                                          keyboardType: TextInputType.number,
                                          decoration: const InputDecoration(
                                            labelText: 'PLZ',
                                            prefixIcon: Icon(
                                              Icons.markunread_mailbox_outlined,
                                            ),
                                          ),
                                        ),
                                        second: TextFormField(
                                          controller: _cityController,
                                          enabled: !busy,
                                          decoration: const InputDecoration(
                                            labelText: 'Ort / Stadt',
                                            prefixIcon: Icon(
                                              Icons.location_city_outlined,
                                            ),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(height: 14),
                                      TextFormField(
                                        controller: _bioController,
                                        enabled: !busy,
                                        maxLines: 3,
                                        decoration: const InputDecoration(
                                          labelText: 'Über mich / Notizen',
                                          hintText:
                                              'Kurze Beschreibung oder Hinweise...',
                                          alignLabelWithHint: true,
                                          prefixIcon: Padding(
                                            padding:
                                                EdgeInsets.only(bottom: 42),
                                            child: Icon(Icons.notes_rounded),
                                          ),
                                        ),
                                      ),
                                    ],
                                  );
                                },
                              ),
                              const SizedBox(height: 22),
                              Align(
                                alignment: Alignment.centerRight,
                                child: FilledButton.icon(
                                  onPressed: busy ? null : _saveProfile,
                                  style: FilledButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 24,
                                      vertical: 15,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                  ),
                                  icon: busy
                                      ? const SizedBox(
                                          width: 18,
                                          height: 18,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        )
                                      : const Icon(Icons.save_rounded),
                                  label: const Text('Benutzerdaten speichern'),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),

                    // Karte 3: Kontoinformationen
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
                        padding: EdgeInsets.all(isCompact ? 16 : 20),
                        child: Column(
                          children: [
                            _InfoRow(
                              label: 'Benutzer-ID',
                              value: '#${user?.id ?? '-'}',
                            ),
                            const SizedBox(height: 8),
                            _InfoRow(
                              label: 'Registriert seit',
                              value: user != null
                                  ? '${user.createdAt.day.toString().padLeft(2, '0')}.${user.createdAt.month.toString().padLeft(2, '0')}.${user.createdAt.year}'
                                  : '-',
                            ),
                            const SizedBox(height: 8),
                            _InfoRow(
                              label: 'Letzte Anmeldung',
                              value: user?.lastLoginAt != null
                                  ? _formatDateTime(
                                      user!.lastLoginAt!.toLocal(),
                                    )
                                  : 'Gerade eben',
                            ),
                          ],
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

  String _formatDateTime(DateTime dt) {
    final d = dt.day.toString().padLeft(2, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final h = dt.hour.toString().padLeft(2, '0');
    final min = dt.minute.toString().padLeft(2, '0');
    return '$d.$m.${dt.year}, $h:$min Uhr';
  }
}

class _ResponsiveRow extends StatelessWidget {
  final bool twoColumns;
  final Widget first;
  final Widget second;
  final int firstFlex;
  final int secondFlex;

  const _ResponsiveRow({
    required this.twoColumns,
    required this.first,
    required this.second,
    this.firstFlex = 1,
    this.secondFlex = 1,
  });

  @override
  Widget build(BuildContext context) {
    if (!twoColumns) {
      return Column(
        children: [
          first,
          const SizedBox(height: 14),
          second,
        ],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(flex: firstFlex, child: first),
        const SizedBox(width: 14),
        Expanded(flex: secondFlex, child: second),
      ],
    );
  }
}

class _InfoRow extends StatelessWidget {
  final String label;
  final String value;

  const _InfoRow({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        Text(
          value,
          style: theme.textTheme.bodyMedium?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}
