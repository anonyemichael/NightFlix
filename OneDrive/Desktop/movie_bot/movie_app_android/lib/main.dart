import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';\nimport 'package:webview_flutter/webview_flutter.dart';

import 'backend/server.dart';
import 'native_home.dart';
import 'player/native_player.dart';
import 'theme.dart' show buildNightFlixTheme;

final navigatorKey = GlobalKey<NavigatorState>();
final backend = LocalBackend(onPlayNative: (url, title) {
  final context = navigatorKey.currentContext;
  if (context != null) NativePlayerPage.open(context, url: url, title: title);
});

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
    systemNavigationBarColor: Color(0xFF13161E),
    systemNavigationBarIconBrightness: Brightness.light,
  ));
  runApp(const MyApp());
}

class MyApp extends StatefulWidget {
  final bool testMode;
  const MyApp({super.key, this.testMode = false});
  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  String? startupError;
  bool ready = false;
  int attempt = 0;

  void retryStartup() => setState(() { startupError = null; ready = false; attempt++; });

  void finishStartup(String? error) {
    if (!mounted) return;
    setState(() { startupError = error; ready = true; });
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'NightFlix',
      navigatorKey: navigatorKey,
      debugShowCheckedModeBanner: false,
      theme: buildNightFlixTheme(),
      home: widget.testMode
          ? NightFlixHome(testMode: true, onPlay: (url, title) {
              final context = navigatorKey.currentContext;
              if (context != null) NativePlayerPage.open(context, url: url, title: title);
            })
          : !ready
          ? CinematicSplash(key: ValueKey(attempt), onComplete: finishStartup)
          : startupError == null
              ? NightFlixHome(onPlay: (url, title) {
                  final context = navigatorKey.currentContext;
                  if (context != null) NativePlayerPage.open(context, url: url, title: title);
                })
              : StartupErrorPage(message: startupError!, onRetry: retryStartup),
    );
  }
}

class CinematicSplash extends StatefulWidget {
  final ValueChanged<String?> onComplete;
  const CinematicSplash({super.key, required this.onComplete});
  @override
  State<CinematicSplash> createState() => _CinematicSplashState();
}

class _CinematicSplashState extends State<CinematicSplash> with SingleTickerProviderStateMixin {
  late final AnimationController _fade = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 650),
    value: 1,
  );
  WebViewController? _webController;
  bool _webReady = false;
  String status = 'PREPARING YOUR SCREENING ROOM';

  @override
  void initState() {
    super.initState();
    _configureWebView();
    _start();
  }

  Future<void> _configureWebView() async {
    try {
      final controller = WebViewController();
      await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
      await controller.setBackgroundColor(const Color(0xFF090A10));
      await controller.setNavigationDelegate(NavigationDelegate(
        onPageFinished: (_) {
          if (mounted) setState(() => _webReady = true);
        },
      ));
      await controller.loadFlutterAsset('assets/branding/nightflix_splash.html');
      if (!mounted) return;
      setState(() {
        _webController = controller;
        _webReady = true;
      });
    } catch (_) {
      if (mounted) setState(() => _webReady = false);
    }
  }

  Future<void> _start() async {
    String? error;
    final minimumShow = Future<void>.delayed(const Duration(milliseconds: 2900));
    try {
      await backend.start();
      status = 'CURATING YOUR NIGHT';
      try {
        await _webController?.runJavaScript(
          "window.nightflixSetStatus && window.nightflixSetStatus('CURATING YOUR NIGHT');",
        );
      } catch (_) {}
    } catch (e) {
      error = e.toString();
    }
    await minimumShow;
    if (!mounted) return;
    await _fade.reverse();
    if (mounted) widget.onComplete(error);
  }

  @override
  void dispose() {
    _fade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF090A10),
      body: FadeTransition(
        opacity: _fade,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (_webController != null && _webReady)
              WebViewWidget(controller: _webController!)
            else
              _NativeSplashFallback(status: status),
          ],
        ),
      ),
    );
  }
}

class _NativeSplashFallback extends StatelessWidget {
  final String status;
  const _NativeSplashFallback({required this.status});

  @override
  Widget build(BuildContext context) {
    return const ColoredBox(
      color: Color(0xFF090A10),
      child: SafeArea(
        child: Center(
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: 34),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _NightFlixMonogram(size: 94, color: Color(0xFFF4F1EB)),
                SizedBox(height: 30),
                Text('NightFlix', style: TextStyle(
                  color: Color(0xFFF4F1EB),
                  fontSize: 39,
                  fontWeight: FontWeight.w900,
                  letterSpacing: -1.8,
                  height: 1,
                )),
                SizedBox(height: 11),
                Text('STORIES AFTER DARK.', style: TextStyle(
                  color: Color(0xFFFFB56B),
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 2.2,
                )),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _NightFlixMonogram extends StatelessWidget {
  final double size;
  final Color color;
  const _NightFlixMonogram({required this.size, required this.color});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: _NightFlixMonogramPainter(color)),
    );
  }
}

class _NightFlixMonogramPainter extends CustomPainter {
  final Color color;
  const _NightFlixMonogramPainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final sx = size.width / 96;
    final sy = size.height / 96;
    canvas.save();
    canvas.scale(sx, sy);
    final paint = Paint()..color = color..style = PaintingStyle.fill;
    final n = Path()
      ..moveTo(12, 80)..lineTo(12, 16)..lineTo(27, 16)
      ..lineTo(62, 56)..lineTo(62, 16)..lineTo(83, 16)
      ..lineTo(83, 29)..lineTo(75, 29)..lineTo(75, 80)
      ..lineTo(60, 80)..lineTo(27, 42)..lineTo(27, 80)..close();
    canvas.drawPath(n, paint);
    final f = Path()
      ..moveTo(61, 16)..lineTo(84, 16)..lineTo(84, 29)
      ..lineTo(61, 29)..close()
      ..moveTo(61, 42)..lineTo(80, 42)..lineTo(80, 55)
      ..lineTo(61, 55)..close();
    canvas.drawPath(f, Paint()..color = const Color(0xFF8B6CFF));
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _NightFlixMonogramPainter oldDelegate) =>
      oldDelegate.color != color;
}

class StartupErrorPage extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;
  const StartupErrorPage({super.key, required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF07080D),
      body: SafeArea(child: Center(child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.error_outline_rounded, color: Color(0xFFFF5A62), size: 56),
          const SizedBox(height: 18),
          const Text('NightFlix could not start',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w900)),
          const SizedBox(height: 10),
          const Text('Its local services did not come up. Closing other apps and trying again usually fixes it.',
            textAlign: TextAlign.center, style: TextStyle(color: Color(0xFFA9B1BF), fontSize: 15, height: 1.4)),
          const SizedBox(height: 14),
          Text(message, maxLines: 4, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white38, fontSize: 12)),
          const SizedBox(height: 24),
          FilledButton.icon(
            onPressed: onRetry,
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('Try again'),
          ),
        ]),
      ))),
    );
  }
}
