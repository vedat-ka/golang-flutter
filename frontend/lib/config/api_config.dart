import 'package:flutter/foundation.dart';

class ApiConfig {
  static const String _envBaseUrl = String.fromEnvironment('API_BASE_URL');

  static bool get usesCookieAuth => kIsWeb;

  static String get bffModeLabel {
    if (kIsWeb) {
      return 'Web-BFF (HttpOnly Session-Cookie, kein JWT im Browser)';
    }
    return 'Mobile-BFF (Bearer Token)';
  }

  static String get platformLabel {
    if (kIsWeb) return 'Flutter Web';
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return 'Android';
      case TargetPlatform.iOS:
        return 'iOS';
      case TargetPlatform.windows:
        return 'Windows Desktop';
      case TargetPlatform.macOS:
        return 'macOS Desktop';
      case TargetPlatform.linux:
        return 'Linux Desktop';
      case TargetPlatform.fuchsia:
        return 'Fuchsia';
    }
  }

  static String get baseUrl {
    if (_envBaseUrl.isNotEmpty) {
      return _normalize(_envBaseUrl);
    }

    if (kIsWeb) {
      final port = Uri.base.port;
      // Im Docker-Nginx-Setup wird /api direkt an das Web-BFF weitergeleitet
      if (port == 3000 || port == 80 || port == 443) {
        return _normalize('/api');
      }
      return 'http://localhost:8081/api';
    }

    // Android Emulator nutzt 10.0.2.2 für den Host-PC; Desktop (Windows/macOS/Linux) nutzt localhost
    if (defaultTargetPlatform == TargetPlatform.android) {
      return 'http://10.0.2.2:8082/api';
    }
    return 'http://localhost:8082/api';
  }

  static String get wsUrl {
    final uri = Uri.parse('$baseUrl/ws');
    final scheme = uri.scheme == 'https' ? 'wss' : 'ws';
    return uri.replace(scheme: scheme).toString();
  }

  static String _normalize(String url) {
    final cleaned = url.endsWith('/') ? url.substring(0, url.length - 1) : url;
    if (kIsWeb && cleaned.startsWith('/')) {
      return Uri.base.resolve(cleaned).toString();
    }
    return cleaned;
  }
}
