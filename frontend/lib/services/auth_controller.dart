import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/api_config.dart';
import '../models/models.dart';
import 'api_service.dart';

class AuthController extends ChangeNotifier {
  static const _tokenKey = 'auth_jwt_token';

  final ApiService api;

  String? _token;
  User? _user;
  bool _initializing = true;
  bool _busy = false;
  String? _error;

  AuthController({ApiService? api}) : api = api ?? ApiService();

  String? get token => _token;
  User? get user => _user;
  String? get tenantKey =>
      _user != null ? '${_user!.id}:${_user!.email.toLowerCase()}' : null;
  bool get isInitializing => _initializing;
  bool get isBusy => _busy;
  bool get isAuthenticated => _user != null;
  String? get error => _error;

  Future<void> initialize() async {
    _initializing = true;
    notifyListeners();

    try {
      final prefs = await SharedPreferences.getInstance();

      if (ApiConfig.usesCookieAuth) {
        // Im Web-BFF-Modus darf kein JWT mehr im localStorage liegen
        await prefs.remove(_tokenKey);
        final loadedUser = await api.fetchMe();
        _token = null;
        _user = loadedUser;
      } else {
        final savedToken = prefs.getString(_tokenKey);
        if (savedToken != null && savedToken.isNotEmpty) {
          final loadedUser = await api.fetchMe(token: savedToken);
          _token = savedToken;
          _user = loadedUser;
        }
      }
    } catch (_) {
      await _clearSession();
    } finally {
      _initializing = false;
      notifyListeners();
    }
  }

  Future<bool> login({
    required String email,
    required String password,
  }) async {
    _setBusy(true);
    try {
      await _clearSession();
      final auth = await api.login(email: email, password: password);
      await _saveSession(auth.token, auth.user);
      return true;
    } on ApiException catch (e) {
      _error = e.message;
      return false;
    } finally {
      _setBusy(false);
    }
  }

  Future<bool> register({
    required String name,
    required String email,
    required String password,
  }) async {
    _setBusy(true);
    try {
      await _clearSession();
      final auth = await api.register(
        name: name,
        email: email,
        password: password,
      );
      await _saveSession(auth.token, auth.user);
      return true;
    } on ApiException catch (e) {
      _error = e.message;
      return false;
    } finally {
      _setBusy(false);
    }
  }

  Future<bool> refreshUser() async {
    if (!isAuthenticated) return false;
    final expectedTenantKey = tenantKey;
    final currentToken = _token;

    try {
      final loadedUser = await api.fetchMe(token: currentToken);
      if (tenantKey != expectedTenantKey) return false;
      _user = loadedUser;
      _error = null;
      notifyListeners();
      return true;
    } on ApiException catch (e) {
      if (tenantKey != expectedTenantKey) return false;
      if (e.statusCode == 401) {
        await logout();
        return false;
      }
      _error = e.message;
      notifyListeners();
      return false;
    }
  }

  Future<bool> updateProfile({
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
    if (!isAuthenticated) return false;

    _setBusy(true);
    try {
      final updatedUser = await api.updateProfile(
        token: _token,
        name: name,
        phone: phone,
        birthDate: birthDate,
        company: company,
        address: address,
        postalCode: postalCode,
        city: city,
        bio: bio,
        avatarData: avatarData,
      );
      _user = updatedUser;
      _error = null;
      return true;
    } on ApiException catch (e) {
      if (e.statusCode == 401) {
        await logout();
      }
      _error = e.message;
      return false;
    } finally {
      _setBusy(false);
    }
  }

  Future<void> logout() async {
    if (isAuthenticated || _token != null) {
      await api.logout(token: _token);
    }
    await _clearSession();
    _error = null;
    notifyListeners();
  }

  void clearError() {
    if (_error != null) {
      _error = null;
      notifyListeners();
    }
  }

  Future<void> _saveSession(String? token, User user) async {
    if (!ApiConfig.usesCookieAuth && token != null && token.isNotEmpty) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_tokenKey, token);
      _token = token;
    } else {
      _token = null;
    }
    _user = user;
    _error = null;
  }

  Future<void> _clearSession() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_tokenKey);
    _token = null;
    _user = null;
  }

  void _setBusy(bool value) {
    _busy = value;
    if (value) _error = null;
    notifyListeners();
  }
}
