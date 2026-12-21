import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../backend/api.dart';

/// Identifies this app to YouTube as the embedder (Android package name),
/// instead of pretending to be youtube.com.
const _embedOrigin = 'https://com.nightflix.app';

Future<bool> _openOnYouTube(String id) async {
  final uri = Uri.https('www.youtube.com', '/watch', {'v': id});
  if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return true;
  return launchUrl(uri, mode: LaunchMode.platformDefault);
}

class TrailerPreview extends StatelessWidget {
  final dynamic trailer;

  /// Extra trailer/teaser ids (or urls) to try if the first can't be embedded.
  final dynamic alternates;
  const TrailerPreview({super.key, required this.trailer, this.alternates});

  static String? _parseId(dynamic trailer) {
    String value;
    if (trailer is Map) {
      final item = Map<String, dynamic>.from(trailer);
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

  List<String> get _videoIds {
    final ids = <String>[];
    void add(dynamic t) {
      final id = _parseId(t);
      if (id != null && !ids.contains(id)) ids.add(id);
    }

    add(trailer);
    if (alternates is List) {
      for (final t in alternates as List) {
        add(t);
      }
    }
    return ids;
  }

  @override
  Widget build(BuildContext context) {
    final ids = _videoIds;
    if (ids.isEmpty) return const SizedBox.shrink();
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
            builder: (_) => _InAppTrailerDialog(videoIds: ids),
          ),
          child: Row(children: [
            SizedBox(
              width: 132,
              height: 76,
              child: Stack(fit: StackFit.expand, children: [
                Image.network(
                  'https://img.youtube.com/vi/${ids.first}/hqdefault.jpg',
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
  final List<String> videoIds;
  const _InAppTrailerDialog({required this.videoIds});

  @override
  State<_InAppTrailerDialog> createState() => _InAppTrailerDialogState();
}

class _InAppTrailerDialogState extends State<_InAppTrailerDialog> {
  late final WebViewController _controller;
  int _index = 0;
  bool _loading = true;
  String? _error;
  bool _failureHandled = false;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.black)
      // The page reports YouTube player errors (150/152/153 = embedding
      // blocked, 100 = removed, ...) so we can move on to the next trailer.
      ..addJavaScriptChannel('TrailerBridge', onMessageReceived: (msg) {
        if (msg.message == 'playing') {
          if (mounted) setState(() { _loading = false; _error = null; });
        } else if (msg.message.startsWith('error')) {
          _tryNext();
        }
      })
      ..setNavigationDelegate(NavigationDelegate(
        onWebResourceError: (error) {
          if (error.isForMainFrame == true && mounted) {
            _tryNext();
          }
        },
        onNavigationRequest: (request) {
          final uri = Uri.tryParse(request.url);
          if (uri == null) return NavigationDecision.prevent;
          final host = uri.host.toLowerCase();
          if (host == 'youtube.com' || host == 'youtube-nocookie.com' ||
              host.endsWith('.youtube.com') || host.endsWith('.youtube-nocookie.com') ||
              host.endsWith('.ytimg.com') || host.endsWith('.googlevideo.com') ||
              host.endsWith('.google.com') || host.endsWith('.gstatic.com') ||
              host == 'com.nightflix.app') {
            return NavigationDecision.navigate;
          }
          return NavigationDecision.prevent;
        },
      ));
    _load();
  }

  void _load() {
    setState(() { _loading = true; _error = null; _failureHandled = false; });
    final id = widget.videoIds[_index];
    // Use the IFrame Player API so we get onError callbacks. The base URL is
    // the app's own https origin, which YouTube accepts as the embedder.
    _controller.loadHtmlString(
      '''
<!doctype html>
<html>
<head>
  <meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1">
  <meta name="referrer" content="strict-origin-when-cross-origin">
  <style>
    html, body { margin: 0; padding: 0; width: 100%; height: 100%; background: #000; overflow: hidden; }
    #player { position: fixed; inset: 0; width: 100%; height: 100%; border: 0; }
  </style>
</head>
<body>
  <div id="player"></div>
  <script>
    var tag = document.createElement('script');
    tag.src = 'https://www.youtube.com/iframe_api';
    tag.onerror = function () { TrailerBridge.postMessage('error:script'); };
    document.head.appendChild(tag);
    function onYouTubeIframeAPIReady() {
      new YT.Player('player', {
        videoId: '$id',
        width: '100%', height: '100%',
        host: 'https://www.youtube-nocookie.com',
        playerVars: { autoplay: 1, playsinline: 1, rel: 0, modestbranding: 1,
                      origin: '$_embedOrigin' },
        events: {
          onReady: function (e) { e.target.playVideo(); },
          onStateChange: function (e) {
            if (e.data === 1 || e.data === 3) TrailerBridge.postMessage('playing');
          },
          onError: function (e) { TrailerBridge.postMessage('error:' + e.data); }
        }
      });
    }
  </script>
</body>
</html>
      ''',
      baseUrl: '$_embedOrigin/',
    );
  }

  /// Current trailer can't be embedded: try the next one, and when none are
  /// left hand over to the YouTube app so the trailer always plays.
  Future<void> _tryNext() async {
    if (!mounted || _failureHandled) return;
    _failureHandled = true;
    if (_index + 1 < widget.videoIds.length) {
      _index++;
      _load();
      return;
    }

    // All supplied trailers failed to embed. Hand off the last attempted
    // video to the official YouTube app, then the browser if needed.
    final failedId = widget.videoIds[_index];
    try {
      final opened = await _openOnYouTube(failedId);
      if (!mounted) return;
      if (opened) {
        Navigator.of(context).pop();
      } else {
        setState(() {
          _loading = false;
          _error = 'This trailer cannot play inside NightFlix or open in YouTube right now.';
          _failureHandled = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'This trailer could not be opened. Please try again.';
          _failureHandled = false;
        });
      }
    }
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
                  FilledButton(onPressed: _load, child: const Text('Retry')),
                  TextButton(
                    onPressed: () => _openOnYouTube(widget.videoIds[_index]),
                    child: const Text('Watch on YouTube'),
                  ),
                ]),
              ),
            ),
        ]),
      ),
    );
  }
}
