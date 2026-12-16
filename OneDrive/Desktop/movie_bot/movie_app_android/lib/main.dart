import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';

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

class _CinematicSplashState extends State<CinematicSplash> with TickerProviderStateMixin {
  late final AnimationController _entrance = AnimationController(
    vsync: this, duration: const Duration(milliseconds: 1500),
  )..forward();
  late final AnimationController _pulse = AnimationController(
    vsync: this, duration: const Duration(milliseconds: 1900),
  )..repeat(reverse: true);
  late final AnimationController _beam = AnimationController(
    vsync: this, duration: const Duration(milliseconds: 2300),
  )..repeat();
  String status = 'PREPARING YOUR SCREENING ROOM';

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    String? error;
    final minimumShow = Future<void>.delayed(const Duration(milliseconds: 3400));
    try {
      await backend.start();
      if (mounted) setState(() => status = 'CURATING YOUR NIGHT');
    } catch (e) {
      error = e.toString();
    }
    await minimumShow;
    if (!mounted) return;
    await _entrance.reverse();
    if (mounted) widget.onComplete(error);
  }

  @override
  void dispose() {
    _entrance.dispose(); _pulse.dispose(); _beam.dispose(); super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF07080D),
      body: AnimatedBuilder(
        animation: Listenable.merge([_entrance, _pulse, _beam]),
        builder: (context, _) => Stack(
          fit: StackFit.expand,
          children: [
            const DecoratedBox(decoration: BoxDecoration(
              gradient: RadialGradient(center: Alignment(0, -.15), radius: 1.12,
                colors: [Color(0xFF29202A), Color(0xFF10121B), Color(0xFF06070B)],
                stops: [0, .48, 1]),
            )),
            Positioned.fill(child: CustomPaint(painter: _CinemaGlowPainter(_pulse.value))),
            Center(child: FadeTransition(
              opacity: CurvedAnimation(parent: _entrance, curve: const Interval(.08, 1, curve: Curves.easeOut)),
              child: Transform.scale(
                scale: CurvedAnimation(parent: _entrance, curve: Curves.easeOutBack).value *
                    (.97 + _pulse.value * .035),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  SizedBox(
                    width: 154, height: 154,
                    child: Stack(alignment: Alignment.center, children: [
                      Container(width: 150, height: 150, decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        boxShadow: [BoxShadow(color: const Color(0xFFE50914).withValues(alpha: .22 + _pulse.value * .18),
                          blurRadius: 42 + _pulse.value * 20, spreadRadius: 3)],
                      )),
                      Container(width: 132, height: 132,
                        decoration: BoxDecoration(shape: BoxShape.circle,
                          border: Border.all(color: Colors.white.withValues(alpha: .10), width: 1.2),
                          gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight,
                            colors: [Color(0xFF272A34), Color(0xFF0B0C12)])),
                        padding: const EdgeInsets.all(12),
                        child: ClipRRect(borderRadius: BorderRadius.circular(28),
                          child: Image.asset('assets/branding/app_icon.png', fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) => const Icon(Icons.play_arrow_rounded, color: Color(0xFFE50914), size: 76))),
                      ),
                      Transform.rotate(angle: _beam.value * math.pi * 2,
                        child: CustomPaint(size: const Size(154,154), painter: _OrbitPainter())),
                    ]),
                  ),
                  const SizedBox(height: 34),
                  ShaderMask(shaderCallback: (bounds) => const LinearGradient(
                    colors: [Colors.white, Color(0xFFFFC7C9), Color(0xFFE50914)],
                    stops: [0, .58, 1],
                  ).createShader(bounds),
                    child: const Text('NIGHTFLIX', style: TextStyle(
                      color: Colors.white, fontSize: 34, fontWeight: FontWeight.w900,
                      letterSpacing: 5.2, height: 1,
                    )),
                  ),
                  const SizedBox(height: 12),
                  const Text('YOUR NEXT STORY STARTS HERE',
                    style: TextStyle(color: Color(0xFFB6B6C2), fontSize: 9,
                      fontWeight: FontWeight.w700, letterSpacing: 2.6)),
                  const SizedBox(height: 48),
                  SizedBox(width: 176, child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Stack(children: [
                      Container(height: 3, color: Colors.white.withValues(alpha: .12)),
                      FractionallySizedBox(widthFactor: Curves.easeInOut.transform(_beam.value),
                        child: Container(height: 3, decoration: const BoxDecoration(
                          gradient: LinearGradient(colors: [Color(0xFF7D0710), Color(0xFFFF3540), Color(0xFFFFB0B4)]),
                        )),
                      ),
                    ]),
                  )),
                  const SizedBox(height: 15),
                  Text(status, style: const TextStyle(color: Color(0xFF888B98),
                    fontSize: 8, fontWeight: FontWeight.w700, letterSpacing: 1.8)),
                ]),
              ),
            )),
            Positioned(bottom: 34, left: 0, right: 0,
              child: Text('A WORLD OF STORIES. ONE DESTINATION.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white.withValues(alpha: .28),
                  fontSize: 8, letterSpacing: 2.1, fontWeight: FontWeight.w600))),
          ],
        ),
      ),
    );
  }
}

class _OrbitPainter extends CustomPainter {
  _OrbitPainter();
  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final paint = Paint()..color = const Color(0xFFFF5B63).withValues(alpha: .8)
      ..style = PaintingStyle.stroke..strokeWidth = 1.4;
    canvas.drawArc(rect.deflate(3), -.72, 1.1, false, paint);
    final dot = Paint()..color = const Color(0xFFFFB4B7);
    canvas.drawCircle(Offset(size.width * .5, 3.5), 2.1, dot);
  }
  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _CinemaGlowPainter extends CustomPainter {
  final double phase;
  _CinemaGlowPainter(this.phase);
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = const Color(0xFFE50914).withValues(alpha: .035 + phase * .035)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 65);
    canvas.drawCircle(Offset(size.width * .5, size.height * .48), size.width * (.25 + phase * .025), paint);
    final vignette = Paint()..shader = const RadialGradient(
      colors: [Colors.transparent, Color(0xCC000000)],
      stops: [.42, 1],
    ).createShader(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, vignette);
  }
  @override
  bool shouldRepaint(covariant _CinemaGlowPainter oldDelegate) => oldDelegate.phase != phase;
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
