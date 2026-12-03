import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';

import 'backend/server.dart';
import 'native_home.dart';
import 'player/native_player.dart';

final navigatorKey = GlobalKey<NavigatorState>();
final backend = LocalBackend(onPlayNative: (url, title) {
  final context = navigatorKey.currentContext;
  if (context != null) {
    NativePlayerPage.open(context, url: url, title: title);
  }
});

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();

  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
    systemNavigationBarColor: Color(0xFF090B10),
    systemNavigationBarIconBrightness: Brightness.light,
  ));

  String? startupError;
  try {
    await backend.start();
  } catch (error) {
    startupError = error.toString();
  }
  runApp(MyApp(startupError: startupError));
}

class MyApp extends StatelessWidget {
  final String? startupError;
  const MyApp({super.key, this.startupError});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'NightFlix',
      navigatorKey: navigatorKey,
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF090B10),
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFFE50914),
          brightness: Brightness.dark,
          surface: const Color(0xFF090B10),
        ),
        useMaterial3: true,
      ),
      home: startupError == null
          ? NightFlixHome(onPlay: (url, title) {
              final context = navigatorKey.currentContext;
              if (context != null) {
                NativePlayerPage.open(context, url: url, title: title);
              }
            })
          : StartupErrorPage(message: startupError!),
    );
  }
}

class StartupErrorPage extends StatelessWidget {
  final String message;
  const StartupErrorPage({super.key, required this.message});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF090B10),
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.error_outline, color: Color(0xFFE50914), size: 48),
                const SizedBox(height: 16),
                const Text('NightFlix could not start its local services',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.bold)),
                const SizedBox(height: 10),
                Text(message, textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white70)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
