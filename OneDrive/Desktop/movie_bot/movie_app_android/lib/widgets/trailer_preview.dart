import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../backend/api.dart';

class TrailerPreview extends StatelessWidget {
  final dynamic trailer;
  const TrailerPreview({super.key, required this.trailer});

  String? get _videoId {
    String value;
    if (trailer is Map) {
      final item = Map<String, dynamic>.from(trailer as Map);
      final site = str(item['site']).toLowerCase();
      if (site.isNotEmpty && site != 'youtube') return null;
      value = str(item['id'] ?? item['key'] ?? item['source']).trim();
    } else {
      value = str(trailer).trim();
    }
    if (value.isEmpty) return null;
    final uri = Uri.tryParse(value);
    if (uri != null && uri.hasAuthority) {
      if (uri.host == 'youtu.be' || uri.host.endsWith('.youtu.be')) {
        return uri.pathSegments.isEmpty ? null : uri.pathSegments.first;
      }
      if (uri.host.contains('youtube.com')) {
        final id = uri.queryParameters['v'];
        if (id != null && id.isNotEmpty) return id;
        final index = uri.pathSegments.indexOf('embed');
        if (index >= 0 && index + 1 < uri.pathSegments.length) return uri.pathSegments[index + 1];
      }
      return null;
    }
    return RegExp(r'^[A-Za-z0-9_-]{6,}$').hasMatch(value) ? value : null;
  }

  @override
  Widget build(BuildContext context) {
    final id = _videoId;
    if (id == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 18),
      child: Material(
        color: const Color(0xFF171A23),
        borderRadius: BorderRadius.circular(18),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => showDialog<void>(
            context: context,
            barrierColor: Colors.black,
            builder: (_) => _InAppTrailerDialog(videoId: id),
          ),
          child: Row(children: [
            SizedBox(
              width: 132,
              height: 76,
              child: Stack(fit: StackFit.expand, children: [
                Image.network(
                  'https://img.youtube.com/vi/$id/hqdefault.jpg',
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => const ColoredBox(color: Color(0xFF242838)),
                ),
                const Center(child: Icon(Icons.play_circle_fill_rounded, color: Colors.white, size: 42)),
              ]),
            ),
            const SizedBox(width: 14),
            const Expanded(child: Text('Watch trailer',
              style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 15))),
            const Padding(
              padding: EdgeInsets.only(right: 14),
              child: Icon(Icons.play_arrow_rounded, color: Color(0xFF9B7BFF), size: 28),
            ),
          ]),
        ),
      ),
    );
  }
}

class _InAppTrailerDialog extends StatefulWidget {
  final String videoId;
  const _InAppTrailerDialog({required this.videoId});

  @override
  State<_InAppTrailerDialog> createState() => _InAppTrailerDialogState();
}

class _InAppTrailerDialogState extends State<_InAppTrailerDialog> {
  late final WebViewController _controller;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.black)
      ..setNavigationDelegate(NavigationDelegate(
        onPageStarted: (_) {
          if (mounted) setState(() { _loading = true; _error = null; });
        },
        onPageFinished: (_) {
          if (mounted) setState(() => _loading = false);
        },
        onWebResourceError: (error) {
          if (error.isForMainFrame == true && mounted) {
            setState(() { _loading = false; _error = 'The trailer could not be loaded. Check your connection and try again.'; });
          }
        },
        onNavigationRequest: (request) {
          final uri = Uri.tryParse(request.url);
          if (uri == null) return NavigationDecision.prevent;
          final host = uri.host.toLowerCase();
          if (host == 'www.youtube.com' || host == 'youtube.com' ||
              host == 'www.youtube-nocookie.com' || host == 'youtube-nocookie.com' ||
              host.endsWith('.ytimg.com') || host.endsWith('.googlevideo.com') ||
              host.endsWith('.youtube.com') || host.endsWith('.youtube-nocookie.com')) {
            return NavigationDecision.navigate;
          }
          return NavigationDecision.prevent;
        },
      ))
      // YouTube now validates the embedder identity for in-app WebViews.
      // Loading the player document with a real YouTube base URL gives the
      // iframe a stable origin/referrer; a Referer header on loadRequest alone
      // does not reliably propagate to the nested player requests.
      ..loadHtmlString(
        '''
<!doctype html>
<html>
<head>
  <meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1">
  <meta name="referrer" content="strict-origin-when-cross-origin">
  <style>
    html, body { margin: 0; padding: 0; width: 100%; height: 100%; background: #000; overflow: hidden; }
    iframe { position: fixed; inset: 0; width: 100%; height: 100%; border: 0; }
  </style>
</head>
<body>
  <iframe
    src="https://www.youtube.com/embed/${widget.videoId}?autoplay=1&playsinline=1&rel=0&enablejsapi=1&origin=https%3A%2F%2Fwww.youtube.com"
    title="NightFlix trailer"
    referrerpolicy="strict-origin-when-cross-origin"
    allow="accelerometer; autoplay; encrypted-media; gyroscope; picture-in-picture; web-share"
    allowfullscreen>
  </iframe>
</body>
</html>
        ''',
        baseUrl: 'https://www.youtube.com/',
      );
  }

  @override
  Widget build(BuildContext context) {
    return Dialog.fullscreen(
      backgroundColor: Colors.black,
      child: SafeArea(
        child: Stack(children: [
          Positioned.fill(child: WebViewWidget(controller: _controller)),
          Positioned(
            top: 8, left: 8,
            child: IconButton.filledTonal(
              onPressed: () => Navigator.of(context).pop(),
              icon: const Icon(Icons.close_rounded),
              tooltip: 'Close trailer',
            ),
          ),
          if (_loading && _error == null)
            const Center(child: CircularProgressIndicator(color: Color(0xFF9B7BFF))),
          if (_error != null)
            Center(
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.wifi_off_rounded, color: Colors.white70, size: 36),
                  const SizedBox(height: 12),
                  Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70)),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: () {
                      setState(() { _loading = true; _error = null; });
                      _controller.reload();
                    },
                    child: const Text('Retry'),
                  ),
                ]),
              ),
            ),
        ]),
      ),
    );
  }
}
