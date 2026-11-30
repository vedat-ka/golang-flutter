import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;

import '../config/api_config.dart';
import '../models/models.dart';
import 'http_client_factory.dart';

class ApiException implements Exception {
  final String message;
  final int? statusCode;

  const ApiException(this.message, {this.statusCode});

  @override
  String toString() => message;
}

class ApiService {
  final http.Client _client;
  final String baseUrl;

  ApiService({http.Client? client, String? baseUrl})
      : _client = client ?? createHttpClient(),
        baseUrl = baseUrl ?? ApiConfig.baseUrl;

  Uri _uri(String path) => Uri.parse('$baseUrl$path');

  Map<String, String> _headers({String? token}) {
    final headers = <String, String>{
      'Content-Type': 'application/json; charset=utf-8',
      'Accept': 'application/json',
      'Cache-Control': 'no-cache',
    };
    if (!ApiConfig.usesCookieAuth && token != null && token.isNotEmpty) {
      headers['Authorization'] = 'Bearer $token';
    }
    return headers;
  }

  Future<AuthResponse> login({
    required String email,
    required String password,
  }) async {
    final response = await _send(
      () => _client.post(
        _uri('/auth/login'),
        headers: _headers(),
        body: jsonEncode({'email': email, 'password': password}),
      ),
    );
    return AuthResponse.fromJson(_decodeMap(response));
  }

  Future<AuthResponse> register({
    required String name,
    required String email,
    required String password,
  }) async {
    final response = await _send(
      () => _client.post(
        _uri('/auth/register'),
        headers: _headers(),
        body: jsonEncode({
          'name': name,
          'email': email,
          'password': password,
        }),
      ),
    );
    return AuthResponse.fromJson(_decodeMap(response));
  }

  Future<void> logout({String? token}) async {
    try {
      await _client
          .post(
            _uri('/auth/logout'),
            headers: _headers(token: token),
          )
          .timeout(const Duration(seconds: 6));
    } catch (_) {
      // Lokale Sitzung wird auch dann beendet, wenn der Server offline ist
    }
  }

  Future<void> logoutAll({String? token}) async {
    try {
      await _client
          .post(
            _uri('/auth/logout-all'),
            headers: _headers(token: token),
          )
          .timeout(const Duration(seconds: 8));
    } catch (_) {
      // Lokale Sitzung wird auch dann beendet, wenn der Server offline ist
    }
  }

  Future<User> fetchMe({String? token}) async {
    final response = await _send(
      () => _client.get(
        _uri('/auth/me'),
        headers: _headers(token: token),
      ),
    );
    return User.fromJson(_decodeMap(response));
  }

  Future<User> updateProfile({
    String? token,
    required String name,
    String phone = '',
    String birthDate = '',
    String company = '',
    String address = '',
    String postalCode = '',
    String city = '',
    String bio = '',
    String? avatarData,
  }) async {
    final payload = <String, dynamic>{
      'name': name,
      'phone': phone,
      'birth_date': birthDate,
      'company': company,
      'address': address,
      'postal_code': postalCode,
      'city': city,
      'bio': bio,
    };
    if (avatarData != null) {
      payload['avatar_data'] = avatarData;
    }

    final response = await _send(
      () => _client.put(
        _uri('/auth/me'),
        headers: _headers(token: token),
        body: jsonEncode(payload),
      ),
    );
    return User.fromJson(_decodeMap(response));
  }

  Future<DashboardData> fetchDashboard({String? token}) async {
    final response = await _send(
      () => _client.get(
        _uri('/dashboard'),
        headers: _headers(token: token),
      ),
    );
    return DashboardData.fromJson(_decodeMap(response));
  }

  Future<List<ProjectItem>> fetchProjects({String? token}) async {
    final response = await _send(
      () => _client.get(
        _uri('/projects'),
        headers: _headers(token: token),
      ),
    );
    final map = _decodeMap(response);
    final rawList = map['projects'] as List<dynamic>? ?? [];
    return rawList
        .map((e) => ProjectItem.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<ProjectItem> createProject({
    String? token,
    required String name,
    String description = '',
    String status = 'Aktiv',
    double progress = 0.0,
    String platform = 'Web & Android',
    int openTasks = 0,
  }) async {
    final response = await _send(
      () => _client.post(
        _uri('/projects'),
        headers: _headers(token: token),
        body: jsonEncode({
          'name': name,
          'description': description,
          'status': status,
          'progress': progress,
          'platform': platform,
          'open_tasks': openTasks,
        }),
      ),
    );
    return ProjectItem.fromJson(_decodeMap(response));
  }

  Future<ProjectItem> updateProject({
    String? token,
    required int id,
    required String name,
    String description = '',
    String status = 'Aktiv',
    double progress = 0.0,
    String platform = 'Web & Android',
    int openTasks = 0,
  }) async {
    final response = await _send(
      () => _client.put(
        _uri('/projects/$id'),
        headers: _headers(token: token),
        body: jsonEncode({
          'name': name,
          'description': description,
          'status': status,
          'progress': progress,
          'platform': platform,
          'open_tasks': openTasks,
        }),
      ),
    );
    return ProjectItem.fromJson(_decodeMap(response));
  }

  Future<void> deleteProject({
    String? token,
    required int id,
  }) async {
    await _send(
      () => _client.delete(
        _uri('/projects/$id'),
        headers: _headers(token: token),
      ),
    );
  }

  Future<bool> checkHealth() async {
    try {
      final response = await _client
          .get(_uri('/health'), headers: _headers())
          .timeout(const Duration(seconds: 6));
      return response.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  Future<http.Response> _send(Future<http.Response> Function() request) async {
    try {
      final response = await request().timeout(const Duration(seconds: 12));
      if (response.statusCode >= 200 && response.statusCode < 300) {
        return response;
      }

      String message = 'Anfrage fehlgeschlagen (Status ${response.statusCode})';
      try {
        final body = jsonDecode(utf8.decode(response.bodyBytes));
        if (body is Map<String, dynamic> && body['error'] is String) {
          message = body['error'] as String;
        }
      } catch (_) {}

      throw ApiException(message, statusCode: response.statusCode);
    } on ApiException {
      rethrow;
    } on TimeoutException {
      throw const ApiException(
        'Zeitüberschreitung: Der Server antwortet nicht rechtzeitig.',
      );
    } catch (_) {
      throw ApiException(
        'Verbindung zum BFF ($baseUrl) fehlgeschlagen. Läuft der Docker-Stack?',
      );
    }
  }

  Map<String, dynamic> _decodeMap(http.Response response) {
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is Map<String, dynamic>) {
      return decoded;
    }
    throw const ApiException('Unerwartete Antwort vom Server.');
  }
}
