import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:firebase_core/firebase_core.dart'; // [ADD]
import 'chat_screen.dart';
import 'auth_service.dart'; // [ADD]
import 'auth_wrapper.dart'; // [ADD]

import 'dart:async';
import 'dart:ui';

/// Global theme notifier — listened by MaterialApp and ChatScreen drawer
final themeNotifier = ValueNotifier<ThemeMode>(ThemeMode.light);

Future<void> main() async {
  runZonedGuarded(() async {
    WidgetsFlutterBinding.ensureInitialized();
    await Firebase.initializeApp(); // [ADD]
    await AuthService().initialize(); // [ADD]

    // ── Global Error Handling (Prints to Terminal) ──
    FlutterError.onError = (FlutterErrorDetails details) {
      FlutterError.presentError(details);
      print('━━━━━━━━ FLUTTER ERROR ━━━━━━━━');
      print(details.exceptionAsString());
      print(details.stack);
      print('━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━');
    };

    PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
      print('━━━━━━━━ ASYNC ERROR ━━━━━━━━');
      print(error);
      print(stack);
      print('━━━━━━━━━━━━━━━━━━━━━━━━━━━━');
      return true;
    };

    // Load saved theme preference
    final prefs = await SharedPreferences.getInstance();
    final isDark = prefs.getBool('isDarkMode') ?? false;
    themeNotifier.value = isDark ? ThemeMode.dark : ThemeMode.light;

    runApp(const MyApp());
  }, (error, stack) {
    print('━━━━━━━━ ZONE ERROR ━━━━━━━━');
    print(error);
    print(stack);
    print('━━━━━━━━━━━━━━━━━━━━━━━━━━');
  });
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: themeNotifier,
      builder: (_, mode, child) {
        // Sync system UI overlay with current theme
        final isDark = mode == ThemeMode.dark;
        SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
          systemNavigationBarColor: isDark ? const Color(0xFF0D0D0D) : Colors.white,
          systemNavigationBarIconBrightness:
              isDark ? Brightness.light : Brightness.dark,
        ));

        return MaterialApp(
          title: 'RAG AI',
          debugShowCheckedModeBanner: false,
          themeMode: mode,

          // ── Light Theme ────────────────────────────────────────────────
          theme: ThemeData(
            brightness: Brightness.light,
            useMaterial3: true,
            scaffoldBackgroundColor: Colors.white,
            fontFamily: 'Roboto',
            colorScheme: const ColorScheme.light(
              primary: Color(0xFF1A1A1A),
              surface: Colors.white,
            ),
            appBarTheme: const AppBarTheme(
              backgroundColor: Colors.white,
              surfaceTintColor: Colors.transparent,
              foregroundColor: Color(0xFF1A1A1A),
              elevation: 0,
              systemOverlayStyle: SystemUiOverlayStyle(
                statusBarColor: Colors.transparent,
                statusBarIconBrightness: Brightness.dark,
              ),
            ),
            drawerTheme: const DrawerThemeData(backgroundColor: Colors.white),
            snackBarTheme: const SnackBarThemeData(
              backgroundColor: Color(0xFF1A1A1A),
              contentTextStyle: TextStyle(color: Colors.white),
              behavior: SnackBarBehavior.floating,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.all(Radius.circular(10))),
            ),
          ),

          // ── Dark Theme ─────────────────────────────────────────────────
          darkTheme: ThemeData(
            brightness: Brightness.dark,
            useMaterial3: true,
            scaffoldBackgroundColor: const Color(0xFF0D0D0D),
            fontFamily: 'Roboto',
            colorScheme: const ColorScheme.dark(
              primary: Color(0xFF10A37F),
              surface: Color(0xFF1A1A1A),
            ),
            appBarTheme: const AppBarTheme(
              backgroundColor: Color(0xFF0D0D0D),
              surfaceTintColor: Colors.transparent,
              foregroundColor: Color(0xFFECECEC),
              elevation: 0,
              systemOverlayStyle: SystemUiOverlayStyle(
                statusBarColor: Colors.transparent,
                statusBarIconBrightness: Brightness.light,
              ),
            ),
            drawerTheme: const DrawerThemeData(backgroundColor: Color(0xFF1A1A1A)),
            snackBarTheme: const SnackBarThemeData(
              backgroundColor: Color(0xFF2A2A2A),
              contentTextStyle: TextStyle(color: Colors.white),
              behavior: SnackBarBehavior.floating,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.all(Radius.circular(10))),
            ),
          ),

          home: const AuthWrapper(),
        );
      },
    );
  }
}
