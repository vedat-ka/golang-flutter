import 'package:flutter/material.dart';

import 'router/app_router.dart';
import 'services/auth_controller.dart';
import 'services/theme_controller.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const GoFlutterApp());
}

class GoFlutterApp extends StatefulWidget {
  const GoFlutterApp({super.key});

  @override
  State<GoFlutterApp> createState() => _GoFlutterAppState();
}

class _GoFlutterAppState extends State<GoFlutterApp> {
  final _authController = AuthController();
  final _themeController = ThemeController();
  late final GuardedRouteInformationProvider _routeInformationProvider;
  late final AppRouterDelegate _routerDelegate;
  final _routeInformationParser = const AppRouteInformationParser();

  @override
  void initState() {
    super.initState();
    _routeInformationProvider = GuardedRouteInformationProvider();
    _routerDelegate = AppRouterDelegate(
      authController: _authController,
      themeController: _themeController,
      routeInformationProvider: _routeInformationProvider,
    );
    _authController.initialize();
    _themeController.load();
  }

  @override
  void dispose() {
    _routerDelegate.dispose();
    _routeInformationProvider.dispose();
    _authController.dispose();
    _themeController.dispose();
    super.dispose();
  }

  ThemeData _buildTheme(Brightness brightness) {
    final colorScheme = ColorScheme.fromSeed(
      seedColor: const Color(0xFF2563EB),
      brightness: brightness,
    );
    return ThemeData(
      useMaterial3: true,
      colorScheme: colorScheme,
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: colorScheme.surfaceContainerHighest.withValues(alpha: 0.35),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _themeController,
      builder: (context, _) {
        return MaterialApp.router(
          title: 'Go + Flutter Dashboard',
          debugShowCheckedModeBanner: false,
          themeMode: _themeController.themeMode,
          theme: _buildTheme(Brightness.light),
          darkTheme: _buildTheme(Brightness.dark),
          routeInformationParser: _routeInformationParser,
          routeInformationProvider: _routeInformationProvider,
          routerDelegate: _routerDelegate,
        );
      },
    );
  }
}
