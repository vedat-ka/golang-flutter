import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/api_config.dart';
import '../models/models.dart';
import 'api_service.dart';
import 'realtime_socket.dart';

class AuthController extends ChangeNotifier {
  static const _tokenKey = 'auth_jwt_token';

  final ApiService api;

  String? _token;
  User? _user;
  bool _initializing = true;
  bool _busy = false;
  String? _error;

  RealtimeConnection? _realtimeConn;
  StreamSubscription<String>? _realtimeSub;
  Timer? _reconnectTimer;
  int _realtimeGeneration = 0;
  int _profileSyncVersion = 0;
  int _projectsSyncVersion = 0;

  AuthController({ApiService? api}) : api = api ?? ApiService();

  String? get token => _token;
  User? get user => _user;
  String? get tenantKey =>
      _user != null ? '${_user!.id}:${_user!.email.toLowerCase()}' : null;
  int get profileSyncVersion => _profileSyncVersion;
  int get projectsSyncVersion => _projectsSyncVersion;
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
        _startRealtime();
      } else {
        final savedToken = prefs.getString(_tokenKey);
        if (savedToken != null && savedToken.isNotEmpty) {
          final loadedUser = await api.fetchMe(token: savedToken);
          _token = savedToken;
          _user = loadedUser;
          _startRealtime();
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

  void syncUser(User updatedUser) {
    if (_user == null || _user!.id != updatedUser.id) return;
    _user = updatedUser;
    notifyListeners();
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

  /// Meldet nur das aktuelle Gerät ab (Einstellungen).
  Future<void> logout() async {
    await _stopRealtime();
    if (isAuthenticated || _token != null) {
      await api.logout(token: _token);
    }
    await _clearSession();
    _error = null;
    notifyListeners();
  }

  /// Meldet alle Geräte dieses Kontos sofort ab (Nav Drawer / Sidebar + Realtime-Socket).
  Future<void> logoutAll() async {
    await _stopRealtime();
    if (isAuthenticated || _token != null) {
      await api.logoutAll(token: _token);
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

  @override
  void dispose() {
    _realtimeGeneration++;
    _reconnectTimer?.cancel();
    _realtimeSub?.cancel();
    _realtimeConn?.close();
    super.dispose();
  }

  void _startRealtime() {
    if (!isAuthenticated) return;
    final gen = ++_realtimeGeneration;
    _reconnectTimer?.cancel();
    _connectRealtime(gen);
  }

  Future<void> _stopRealtime() async {
    _realtimeGeneration++;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    final sub = _realtimeSub;
    _realtimeSub = null;
    final conn = _realtimeConn;
    _realtimeConn = null;
    await sub?.cancel();
    await conn?.close();
  }

  Future<void> _connectRealtime(int generation) async {
    if (generation != _realtimeGeneration || !isAuthenticated) return;

    final previousSub = _realtimeSub;
    final previousConn = _realtimeConn;
    _realtimeSub = null;
    _realtimeConn = null;
    await previousSub?.cancel();
    await previousConn?.close();

    try {
      final conn = await connectRealtimeSocket(
        url: ApiConfig.wsUrl,
        token: _token,
      );
      if (generation != _realtimeGeneration || !isAuthenticated) {
        await conn.close();
        return;
      }

      _realtimeConn = conn;
      _realtimeSub = conn.messages.listen(
        (raw) => _handleRealtimeMessage(generation, raw),
        onError: (_) => _scheduleRealtimeReconnect(generation),
        onDone: () => _scheduleRealtimeReconnect(generation),
        cancelOnError: true,
      );
    } catch (_) {
      _scheduleRealtimeReconnect(generation);
    }
  }

  Future<void> _handleRealtimeMessage(int generation, String raw) async {
    if (generation != _realtimeGeneration || !isAuthenticated) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return;
      final type = decoded['type'];
      if (type == 'logout_all') {
        final reason = decoded['reason'] as String? ??
            'Du wurdest auf allen Geräten abgemeldet.';
        await _forceLocalLogout(reason);
      } else if (type == 'profile_updated') {
        final ok = await refreshUser();
        if (ok && generation == _realtimeGeneration && isAuthenticated) {
          _profileSyncVersion++;
          notifyListeners();
        }
      } else if (type == 'projects_updated') {
        _projectsSyncVersion++;
        notifyListeners();
      }
    } catch (_) {
      // Unbekannte Nachricht ignorieren
    }
  }

  void _scheduleRealtimeReconnect(int generation) {
    if (generation != _realtimeGeneration || !isAuthenticated) return;
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(const Duration(seconds: 3), () async {
      if (generation != _realtimeGeneration || !isAuthenticated) return;
      try {
        await api.fetchMe(token: _token);
      } on ApiException catch (e) {
        if (generation != _realtimeGeneration) return;
        if (e.statusCode == 401) {
          await _forceLocalLogout('Deine Sitzung wurde auf einem anderen Gerät beendet.');
          return;
        }
      } catch (_) {
        // Server kurzzeitig nicht erreichbar -> Reconnect erneut versuchen
      }
      if (generation == _realtimeGeneration && isAuthenticated) {
        await _connectRealtime(generation);
      }
    });
  }

  Future<void> _forceLocalLogout(String reason) async {
    await _stopRealtime();
    await _clearSession();
    _error = reason;
    notifyListeners();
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
    _startRealtime();
  }

  Future<void> _clearSession() async {
    await _stopRealtime();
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
