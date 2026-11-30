import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../screens/auth_screen.dart';
import '../screens/dashboard_shell.dart';
import '../services/auth_controller.dart';
import '../services/theme_controller.dart';

class AppRoutePath {
  final bool isLogin;
  final int tabIndex;

  const AppRoutePath.login()
      : isLogin = true,
        tabIndex = 0;

  const AppRoutePath.dashboard(this.tabIndex) : isLogin = false;

  String get location {
    if (isLogin) return '/login';
    switch (tabIndex) {
      case 1:
        return '/projects';
      case 2:
        return '/profile';
      case 3:
        return '/settings';
      default:
        return '/dashboard';
    }
  }

  static AppRoutePath fromUri(Uri uri) {
    final path = uri.path.toLowerCase();
    switch (path) {
      case '/login':
        return const AppRoutePath.login();
      case '/projects':
        return const AppRoutePath.dashboard(1);
      case '/profile':
        return const AppRoutePath.dashboard(2);
      case '/settings':
        return const AppRoutePath.dashboard(3);
      case '/dashboard':
        return const AppRoutePath.dashboard(0);
      default:
        return const AppRoutePath.dashboard(0);
    }
  }
}

class AppRouteInformationParser extends RouteInformationParser<AppRoutePath> {
  const AppRouteInformationParser();

  @override
  Future<AppRoutePath> parseRouteInformation(
    RouteInformation routeInformation,
  ) {
    return SynchronousFuture<AppRoutePath>(
      AppRoutePath.fromUri(routeInformation.uri),
    );
  }

  @override
  RouteInformation restoreRouteInformation(AppRoutePath configuration) {
    return RouteInformation(uri: Uri.parse(configuration.location));
  }
}

/// Ersetzt Browser-History-Einträge (replaceState) beim Login, Logout und bei
/// Guard-Redirects, sodass /login nach der Anmeldung nicht mehr in der
/// Browser-Historie liegt.
class GuardedRouteInformationProvider extends PlatformRouteInformationProvider {
  bool _replaceNext = true;
  String? _lastPath;

  GuardedRouteInformationProvider()
      : super(
          initialRouteInformation: RouteInformation(
            uri: Uri.parse(
              WidgetsBinding.instance.platformDispatcher.defaultRouteName,
            ),
          ),
        );

  void markReplaceNext() {
    _replaceNext = true;
  }

  @override
  void routerReportsNewRouteInformation(
    RouteInformation routeInformation, {
    RouteInformationReportingType type = RouteInformationReportingType.none,
  }) {
    final newPath = routeInformation.uri.path;
    final isAuthTransition =
        _lastPath == '/login' || _lastPath == '/' || newPath == '/login';

    final effectiveType = (_replaceNext || isAuthTransition)
        ? RouteInformationReportingType.neglect
        : type;

    _replaceNext = false;
    _lastPath = newPath;

    super.routerReportsNewRouteInformation(
      routeInformation,
      type: effectiveType,
    );
  }
}

class AppRouterDelegate extends RouterDelegate<AppRoutePath>
    with ChangeNotifier, PopNavigatorRouterDelegateMixin<AppRoutePath> {
  @override
  final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

  final AuthController authController;
  final ThemeController themeController;
  final GuardedRouteInformationProvider routeInformationProvider;

  int _selectedIndex = 0;
  bool _wasInitializing = true;
  bool _wasAuthenticated = false;
  String? _lastTenantKey;

  AppRouterDelegate({
    required this.authController,
    required this.themeController,
    required this.routeInformationProvider,
  }) {
    _wasInitializing = authController.isInitializing;
    _wasAuthenticated = authController.isAuthenticated;
    _lastTenantKey = authController.tenantKey;
    authController.addListener(_handleAuthChanged);
  }

  @override
  void dispose() {
    authController.removeListener(_handleAuthChanged);
    super.dispose();
  }

  void _handleAuthChanged() {
    final nowInitializing = authController.isInitializing;
    final nowAuthenticated = authController.isAuthenticated;
    final currentTenantKey = authController.tenantKey;

    final authChanged = nowAuthenticated != _wasAuthenticated ||
        currentTenantKey != _lastTenantKey;
    final initChanged = nowInitializing != _wasInitializing;

    if (!authChanged && !initChanged) {
      // Profil-/Projekt-Syncs oder Busy-Updates dürfen den Root-Navigator nicht
      // unnötig neu bauen (verhindert Konflikte mit offenen/schließenden Dialogen).
      return;
    }

    _wasInitializing = nowInitializing;
    if (authChanged) {
      _wasAuthenticated = nowAuthenticated;
      _lastTenantKey = currentTenantKey;
      _selectedIndex = 0;
      // Login <-> Dashboard immer per replaceState, nie auf /login stapeln
      routeInformationProvider.markReplaceNext();
    }
    notifyListeners();
  }

  void selectTab(int index) {
    if (_selectedIndex == index) return;
    _selectedIndex = index;
    notifyListeners();
  }

  @override
  AppRoutePath? get currentConfiguration {
    if (authController.isInitializing) {
      return null;
    }
    if (!authController.isAuthenticated) {
      return const AppRoutePath.login();
    }
    return AppRoutePath.dashboard(_selectedIndex);
  }

  @override
  Future<void> setNewRoutePath(AppRoutePath configuration) async {
    if (authController.isInitializing) {
      if (!configuration.isLogin) {
        _selectedIndex = configuration.tabIndex;
      }
      return;
    }

    if (authController.isAuthenticated) {
      // Guard: Angemeldete Benutzer dürfen per Browser-Zurück nie auf /login landen
      if (configuration.isLogin) {
        routeInformationProvider.markReplaceNext();
        notifyListeners();
        return;
      }
      _selectedIndex = configuration.tabIndex;
      notifyListeners();
      return;
    }

    // Nicht angemeldet: immer auf /login umleiten (History ersetzen)
    if (!configuration.isLogin) {
      _selectedIndex = configuration.tabIndex;
      routeInformationProvider.markReplaceNext();
    }
    notifyListeners();
  }

  @override
  Future<bool> popRoute() async {
    // Zuerst offene Dialoge, DatePicker oder Drawer schließen
    final nav = navigatorKey.currentState;
    if (nav != null && await nav.maybePop()) {
      return true;
    }

    // Auf Unterseiten im Dashboard zuerst zurück zur Übersicht
    if (authController.isAuthenticated && _selectedIndex != 0) {
      _selectedIndex = 0;
      notifyListeners();
      return true;
    }

    // Auf der Übersicht im Dashboard nicht zum Login zurückkehren
    return false;
  }

  @override
  Widget build(BuildContext context) {
    return Navigator(
      key: navigatorKey,
      pages: [
        if (authController.isInitializing)
          const MaterialPage<void>(
            key: ValueKey('splash'),
            child: _SplashScreen(),
          )
        else if (!authController.isAuthenticated)
          MaterialPage<void>(
            key: const ValueKey('login'),
            child: AuthScreen(authController: authController),
          )
        else
          MaterialPage<void>(
            key: ValueKey('dashboard-${authController.tenantKey}'),
            child: DashboardShell(
              key: ValueKey('shell-${authController.tenantKey}'),
              authController: authController,
              themeController: themeController,
              selectedIndex: _selectedIndex,
              onSelectIndex: selectTab,
            ),
          ),
      ],
      onDidRemovePage: (_) {},
    );
  }
}

class _SplashScreen extends StatelessWidget {
  const _SplashScreen();

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: 16),
            Text('Sitzung wird geladen...'),
          ],
        ),
      ),
    );
  }
}
