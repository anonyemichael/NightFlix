import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import 'backend/server.dart';
import 'backend/omnisave_cloud_config.dart';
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
  final imageCache = PaintingBinding.instance.imageCache;
  imageCache
    ..maximumSize = 160
    ..maximumSizeBytes = 64 * 1024 * 1024;
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
    systemNavigationBarColor: Color(0xFF13161E),
    systemNavigationBarIconBrightness: Brightness.light,
  ));
  runApp(const MyApp());
  // Let the launch animation paint before optional cloud setup touches plugin
  // channels or storage on a cold start.
  WidgetsBinding.instance.addPostFrameCallback((_) {
    unawaited(OmniSaveCloudConfig.initialize().catchError((_) {}));
  });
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
  late final AnimationController _timeline = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2800),
  );
  late final AnimationController _fade = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
    value: 1,
  );

  late final Animation<double> _leftCurtain = CurvedAnimation(
    parent: _timeline,
    curve: const Interval(.04, .42, curve: Curves.easeInOutCubic),
  );
  late final Animation<double> _rightCurtain = CurvedAnimation(
    parent: _timeline,
    curve: const Interval(.04, .42, curve: Curves.easeInOutCubic),
  );
  late final Animation<double> _markReveal = CurvedAnimation(
    parent: _timeline,
    curve: const Interval(.30, .62, curve: Curves.easeOutCubic),
  );
  late final Animation<double> _wordReveal = CurvedAnimation(
    parent: _timeline,
    curve: const Interval(.48, .76, curve: Curves.easeOutCubic),
  );
  late final Animation<double> _footerReveal = CurvedAnimation(
    parent: _timeline,
    curve: const Interval(.68, .90, curve: Curves.easeOut),
  );

  String status = 'PREPARING YOUR SCREENING ROOM';

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    String? error;
    final backendStart = () async {
      try {
        await backend.start().timeout(
          const Duration(seconds: 25),
          onTimeout: () => throw TimeoutException('NightFlix startup timed out.'),
        );
        if (mounted) setState(() => status = 'CURATING YOUR NIGHT');
      } catch (e) {
        error = e.toString();
      }
    }();

    // The complete native animation always gets its full runtime, even if the
    // local backend starts quickly. No WebView load race or blank transition.
    await _timeline.forward();
    await backendStart;
    if (!mounted) return;
    await _fade.reverse();
    if (mounted) widget.onComplete(error);
  }

  @override
  void dispose() {
    _timeline.dispose();
    _fade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF080910),
      body: FadeTransition(
        opacity: _fade,
        child: AnimatedBuilder(
          animation: _timeline,
          builder: (context, _) {
            final size = MediaQuery.sizeOf(context);
            final shift = size.width * 1.08;
            return Stack(
              fit: StackFit.expand,
              children: [
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      center: Alignment(0, -.12),
                      radius: 1.05,
                      colors: [Color(0xFF1A1A2B), Color(0xFF0C0D15), Color(0xFF080910)],
                      stops: [0, .52, 1],
                    ),
                  ),
                ),
                Positioned(
                  top: MediaQuery.paddingOf(context).top + 24,
                  left: 25,
                  child: Opacity(
                    opacity: _footerReveal.value,
                    child: const Text('NIGHTFLIX  /  ORIGINALS',
                      style: TextStyle(color: Color(0xFF858494), fontSize: 9,
                        fontWeight: FontWeight.w800, letterSpacing: 2.1)),
                  ),
                ),
                Transform.translate(
                  offset: Offset(-_leftCurtain.value * shift, 0),
                  child: Transform(
                    alignment: Alignment.centerLeft,
                    transform: Matrix4.identity()..setEntry(3, 2, .001)..rotateY(-.12 * _leftCurtain.value),
                    child: const _CurtainPanel(left: true),
                  ),
                ),
                Transform.translate(
                  offset: Offset(_rightCurtain.value * shift, 0),
                  child: Transform(
                    alignment: Alignment.centerRight,
                    transform: Matrix4.identity()..setEntry(3, 2, .001)..rotateY(.12 * _rightCurtain.value),
                    child: const _CurtainPanel(left: false),
                  ),
                ),
                Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Opacity(
                        opacity: _markReveal.value,
                        child: Transform.translate(
                          offset: Offset(0, 22 * (1 - _markReveal.value)),
                          child: Transform.scale(
                            scale: .88 + .12 * _markReveal.value,
                            child: const _NightFlixMonogram(size: 112, color: Color(0xFFF4F1EB)),
                          ),
                        ),
                      ),
                      const SizedBox(height: 26),
                      Opacity(
                        opacity: _wordReveal.value,
                        child: Transform.translate(
                          offset: Offset(0, 16 * (1 - _wordReveal.value)),
                          child: Column(children: const [
                            Text('NightFlix', style: TextStyle(
                              color: Color(0xFFF4F1EB), fontSize: 43, fontWeight: FontWeight.w900,
                              letterSpacing: -2.2, height: 1)),
                            SizedBox(height: 12),
                            Text('STORIES AFTER DARK.', style: TextStyle(
                              color: Color(0xFFFFB56B), fontSize: 10,
                              fontWeight: FontWeight.w800, letterSpacing: 2.6)),
                          ]),
                        ),
                      ),
                    ],
                  ),
                ),
                Positioned(
                  left: 0, right: 0, bottom: MediaQuery.paddingOf(context).bottom + 30,
                  child: Opacity(
                    opacity: _footerReveal.value,
                    child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                      Container(width: 6, height: 6, decoration: const BoxDecoration(
                        color: Color(0xFF9A7BFF), shape: BoxShape.circle)),
                      const SizedBox(width: 10),
                      Text(status, style: const TextStyle(color: Color(0xFF9A99A8),
                        fontSize: 8, fontWeight: FontWeight.w800, letterSpacing: 1.8)),
                    ]),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _CurtainPanel extends StatelessWidget {
  final bool left;
  const _CurtainPanel({required this.left});

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: left ? Alignment.centerLeft : Alignment.centerRight,
      child: FractionallySizedBox(
        widthFactor: .51,
        heightFactor: 1,
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: left ? Alignment.centerLeft : Alignment.centerRight,
              end: left ? Alignment.centerRight : Alignment.centerLeft,
              colors: const [Color(0xFFF4F1EB), Color(0xFFD9D4CA), Color(0xFFAAA49C)],
            ),
            boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 34, spreadRadius: 4)],
          ),
          child: Align(
            alignment: left ? const Alignment(-.82, -.72) : const Alignment(.82, -.72),
            child: RotatedBox(
              quarterTurns: left ? 1 : 3,
              child: const Text('NIGHTFLIX ORIGINALS', style: TextStyle(
                color: Color(0xFF6D6872), fontSize: 8, fontWeight: FontWeight.w900, letterSpacing: 2.8)),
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
    final mark = Path()
      ..moveTo(13, 78)..lineTo(13, 18)..lineTo(29, 18)
      ..lineTo(67, 61)..lineTo(67, 18)..lineTo(83, 18)
      ..lineTo(83, 78)..lineTo(67, 78)..lineTo(29, 35)
      ..lineTo(29, 78)..close();
    canvas.drawPath(mark, paint);
    final accent = Path()
      ..moveTo(48, 18)..lineTo(83, 18)..lineTo(83, 33)
      ..lineTo(63, 33)..close();
    canvas.drawPath(accent, Paint()..color = const Color(0xFF8B6CFF));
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
