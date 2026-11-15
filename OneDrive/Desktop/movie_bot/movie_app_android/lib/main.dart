import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:media_kit/media_kit.dart';
import 'dart:io';
import 'dart:async';

import 'backend/server.dart';
import 'player/native_player.dart';

final InAppLocalhostServer localhostServer = InAppLocalhostServer(
  documentRoot: 'assets/dist',
);

final navigatorKey = GlobalKey<NavigatorState>();

void playNative(String url, String title, [String? subtitle]) {
  final ctx = navigatorKey.currentContext;
  if (ctx != null) NativePlayerPage.open(ctx, url: url, title: title, subtitle: subtitle);
}

// The phone's own backend (same API as the PC one) on 127.0.0.1:8000
final backend = LocalBackend(onPlayNative: (url, title) => playNative(url, title));

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  
  // Set system UI to immersive cinematic dark style
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
    systemNavigationBarColor: Color(0xFF07080C),
    systemNavigationBarIconBrightness: Brightness.light,
  ));

  if (Platform.isAndroid) {
    await InAppWebViewController.setWebContentsDebuggingEnabled(true);
  }

  await localhostServer.start();
  await backend.start();

  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'NightFlix',
      navigatorKey: navigatorKey,
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF07080C),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFFE50914),
          surface: Color(0xFF07080C),
        ),
      ),
      home: const NightFlixWebView(),
    );
  }
}

class NightFlixWebView extends StatefulWidget {
  const NightFlixWebView({super.key});

  @override
  State<NightFlixWebView> createState() => _NightFlixWebViewState();
}

class _NightFlixWebViewState extends State<NightFlixWebView>
    with SingleTickerProviderStateMixin {
  final GlobalKey webViewKey = GlobalKey();
  InAppWebViewController? webViewController;
  bool _isLoading = true;
  double _opacity = 1.0;
  Timer? _fallbackTimer;

  @override
  void initState() {
    super.initState();
    // Maximum splash display safety timeout of 2.5s
    _fallbackTimer = Timer(const Duration(milliseconds: 2500), _hideSplash);
  }

  @override
  void dispose() {
    _fallbackTimer?.cancel();
    super.dispose();
  }

  void _hideSplash() {
    if (!_isLoading) return;
    setState(() {
      _opacity = 0.0;
    });
    Future.delayed(const Duration(milliseconds: 600), () {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        if (await webViewController?.canGoBack() ?? false) {
          await webViewController?.goBack();
        } else {
          SystemNavigator.pop();
        }
      },
      child: Scaffold(
        backgroundColor: const Color(0xFF07080C),
        body: SafeArea(
          child: Stack(
            children: [
              // 1. Core Web App
              InAppWebView(
                key: webViewKey,
                initialUrlRequest:
                    URLRequest(url: WebUri("http://localhost:8080/index.html")),
                initialSettings: InAppWebViewSettings(
                  isInspectable: true,
                  javaScriptEnabled: true,
                  transparentBackground: true,
                  allowFileAccessFromFileURLs: true,
                  allowUniversalAccessFromFileURLs: true,
                  useWideViewPort: true,
                  supportZoom: false,
                ),
                onWebViewCreated: (controller) {
                  webViewController = controller;
                  // The web UI hands videos to the native player, which decodes
                  // every codec (the WebView can't play Dolby/DTS audio)
                  controller.addJavaScriptHandler(
                    handlerName: 'playNative',
                    callback: (args) {
                      final a = args.isNotEmpty && args.first is Map ? Map<String, dynamic>.from(args.first as Map) : {};
                      final url = '${a['url'] ?? ''}';
                      if (url.isEmpty) return false;
                      playNative(url, '${a['title'] ?? 'NightFlix'}', a['subtitle'] as String?);
                      return true;
                    },
                  );
                },
                onLoadStop: (controller, url) {
                  _hideSplash();
                },
              ),

              // 2. Cinematic Splash Screen Overlay (fades out smoothly)
              if (_isLoading)
                AnimatedOpacity(
                  opacity: _opacity,
                  duration: const Duration(milliseconds: 500),
                  curve: Curves.easeOutCubic,
                  child: Container(
                    color: const Color(0xFF07080C),
                    width: double.infinity,
                    height: double.infinity,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        // High-res splash graphic
                        Image.asset(
                          'assets/branding/splash_screen.png',
                          width: double.infinity,
                          height: double.infinity,
                          fit: BoxFit.cover,
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
