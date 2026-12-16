import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

/// Opens the configured external source as a normal in-app web page.
/// Playback remains controlled by the website; this page does not extract
/// media URLs or bypass the site's own player and access controls.
class OnlineSourceScreen extends StatefulWidget {
  const OnlineSourceScreen({super.key});

  @override
  State<OnlineSourceScreen> createState() => _OnlineSourceScreenState();
}

class _OnlineSourceScreenState extends State<OnlineSourceScreen> {
  static final Uri _source = Uri.parse(
    'https://netnaijafilm.run/play/black-clover-cE1aW4X3H14'
    '?id=3380137095141441488&se=1&ep=1&utm_source=lookr&gl=en',
  );

  late final WebViewController _controller;
  int _progress = 0;
  bool _canGoBack = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(NavigationDelegate(
        onProgress: (value) {
          if (mounted) setState(() => _progress = value);
        },
        onPageFinished: (_) => _refreshNavigation(),
        onWebResourceError: (error) {
          if (error.isForMainFrame == true && mounted) {
            setState(() => _failed = true);
          }
        },
      ))
      ..loadRequest(_source);
  }

  Future<void> _refreshNavigation() async {
    final canBack = await _controller.canGoBack();
    if (mounted) setState(() {
      _canGoBack = canBack;
      _failed = false;
    });
  }

  Future<void> _goBack() async {
    if (await _controller.canGoBack()) {
      await _controller.goBack();
      await _refreshNavigation();
    }
  }

  @override
  Widget build(BuildContext context) {
    const accent = Color(0xFF9A7BFF);
    return Scaffold(
      backgroundColor: const Color(0xFF080910),
      appBar: AppBar(
        backgroundColor: const Color(0xFF13111D),
        foregroundColor: Colors.white,
        title: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Online source', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
            Text('Opens inside NightFlix', style: TextStyle(fontSize: 10, color: Colors.white54)),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Back',
            onPressed: _canGoBack ? _goBack : null,
            icon: const Icon(Icons.arrow_back_rounded),
          ),
          IconButton(
            tooltip: 'Reload',
            onPressed: () {
              setState(() { _failed = false; _progress = 0; });
              _controller.reload();
            },
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
        bottom: _progress < 100
            ? PreferredSize(
                preferredSize: const Size.fromHeight(2),
                child: LinearProgressIndicator(
                  value: _progress / 100,
                  minHeight: 2,
                  backgroundColor: Colors.white10,
                  valueColor: const AlwaysStoppedAnimation<Color>(accent),
                ),
              )
            : null,
      ),
      body: Stack(
        children: [
          WebViewWidget(controller: _controller),
          if (_failed)
            Positioned.fill(
              child: ColoredBox(
                color: const Color(0xFF080910),
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(28),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.wifi_off_rounded, color: Colors.white54, size: 42),
                        const SizedBox(height: 14),
                        const Text(
                          'This page could not be loaded',
                          style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w800),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          'The source may be unavailable or may not allow in-app browsing.',
                          style: TextStyle(color: Colors.white60, height: 1.4),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 18),
                        FilledButton.icon(
                          onPressed: () {
                            setState(() { _failed = false; _progress = 0; });
                            _controller.reload();
                          },
                          icon: const Icon(Icons.refresh_rounded),
                          label: const Text('Try again'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
