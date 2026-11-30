import 'dart:convert';
import 'dart:typed_data';

class User {
  final int id;
  final String name;
  final String email;
  final String role;
  final String avatarData;
  final String phone;
  final String birthDate;
  final String company;
  final String address;
  final String postalCode;
  final String city;
  final String bio;
  final DateTime createdAt;
  final DateTime? lastLoginAt;

  const User({
    required this.id,
    required this.name,
    required this.email,
    required this.role,
    this.avatarData = '',
    this.phone = '',
    this.birthDate = '',
    this.company = '',
    this.address = '',
    this.postalCode = '',
    this.city = '',
    this.bio = '',
    required this.createdAt,
    this.lastLoginAt,
  });

  factory User.fromJson(Map<String, dynamic> json) {
    final lastLoginRaw = json['last_login_at'] as String?;
    return User(
      id: (json['id'] as num).toInt(),
      name: json['name'] as String? ?? '',
      email: json['email'] as String? ?? '',
      role: json['role'] as String? ?? 'Mitglied',
      avatarData: json['avatar_data'] as String? ?? '',
      phone: json['phone'] as String? ?? '',
      birthDate: json['birth_date'] as String? ?? '',
      company: json['company'] as String? ?? '',
      address: json['address'] as String? ?? '',
      postalCode: json['postal_code'] as String? ?? '',
      city: json['city'] as String? ?? '',
      bio: json['bio'] as String? ?? '',
      createdAt: DateTime.tryParse(json['created_at'] as String? ?? '') ??
          DateTime.now(),
      lastLoginAt:
          lastLoginRaw != null ? DateTime.tryParse(lastLoginRaw) : null,
    );
  }

  Uint8List? get avatarBytes {
    if (avatarData.isEmpty) return null;
    try {
      final commaIndex = avatarData.indexOf(',');
      final raw = commaIndex >= 0
          ? avatarData.substring(commaIndex + 1)
          : avatarData;
      return base64Decode(raw);
    } catch (_) {
      return null;
    }
  }

  double get profileCompletion {
    final fields = [
      name,
      avatarData,
      phone,
      birthDate,
      company,
      address,
      postalCode,
      city,
      bio,
    ];
    final filled = fields.where((f) => f.trim().isNotEmpty).length;
    return filled / fields.length;
  }

  String get initials {
    final parts = name.trim().split(RegExp(r'\s+'));
    if (parts.isEmpty || parts.first.isEmpty) return '?';
    if (parts.length == 1) return parts.first[0].toUpperCase();
    return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
  }
}

class AuthResponse {
  final String? token;
  final User user;

  const AuthResponse({
    this.token,
    required this.user,
  });

  factory AuthResponse.fromJson(Map<String, dynamic> json) {
    return AuthResponse(
      token: json['token'] as String?,
      user: User.fromJson(json['user'] as Map<String, dynamic>),
    );
  }
}

class DashboardStat {
  final String label;
  final String value;
  final String change;
  final String icon;

  const DashboardStat({
    required this.label,
    required this.value,
    required this.change,
    required this.icon,
  });

  factory DashboardStat.fromJson(Map<String, dynamic> json) {
    return DashboardStat(
      label: json['label'] as String? ?? '',
      value: json['value'] as String? ?? '',
      change: json['change'] as String? ?? '',
      icon: json['icon'] as String? ?? 'info',
    );
  }
}

class ActivityItem {
  final String id;
  final String title;
  final String subtitle;
  final String timestamp;
  final String status;

  const ActivityItem({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.timestamp,
    required this.status,
  });

  factory ActivityItem.fromJson(Map<String, dynamic> json) {
    return ActivityItem(
      id: json['id'] as String? ?? '',
      title: json['title'] as String? ?? '',
      subtitle: json['subtitle'] as String? ?? '',
      timestamp: json['timestamp'] as String? ?? '',
      status: json['status'] as String? ?? 'info',
    );
  }
}

class ProjectItem {
  final int id;
  final String name;
  final String description;
  final String status;
  final double progress;
  final String platform;
  final int openTasks;
  final DateTime createdAt;
  final DateTime updatedAt;

  const ProjectItem({
    required this.id,
    required this.name,
    required this.description,
    required this.status,
    required this.progress,
    required this.platform,
    required this.openTasks,
    required this.createdAt,
    required this.updatedAt,
  });

  factory ProjectItem.fromJson(Map<String, dynamic> json) {
    return ProjectItem(
      id: (json['id'] as num).toInt(),
      name: json['name'] as String? ?? '',
      description: json['description'] as String? ?? '',
      status: json['status'] as String? ?? 'Aktiv',
      progress: ((json['progress'] as num?)?.toDouble() ?? 0.0).clamp(0.0, 1.0),
      platform: json['platform'] as String? ?? 'Web & Android',
      openTasks: (json['open_tasks'] as num?)?.toInt() ?? 0,
      createdAt: DateTime.tryParse(json['created_at'] as String? ?? '') ??
          DateTime.now(),
      updatedAt: DateTime.tryParse(json['updated_at'] as String? ?? '') ??
          DateTime.now(),
    );
  }
}

class DashboardData {
  final String tenantEmail;
  final User user;
  final List<DashboardStat> stats;
  final List<ActivityItem> activities;

  const DashboardData({
    required this.tenantEmail,
    required this.user,
    required this.stats,
    required this.activities,
  });

  factory DashboardData.fromJson(Map<String, dynamic> json) {
    final user = User.fromJson(json['user'] as Map<String, dynamic>);
    final statsList = (json['stats'] as List<dynamic>? ?? [])
        .map((e) => DashboardStat.fromJson(e as Map<String, dynamic>))
        .toList();
    final activitiesList = (json['activities'] as List<dynamic>? ?? [])
        .map((e) => ActivityItem.fromJson(e as Map<String, dynamic>))
        .toList();

    return DashboardData(
      tenantEmail: json['tenant_email'] as String? ?? user.email,
      user: user,
      stats: statsList,
      activities: activitiesList,
    );
  }
}
