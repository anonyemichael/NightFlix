// Native player (media_kit = libmpv + ffmpeg). Plays every codec, including the
// Dolby (E-AC3/AC3/TrueHD) and DTS audio that Android's WebView can't decode,
// with hardware video decoding, gestures and landscape fullscreen.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

class NativePlayerPage extends StatefulWidget {
  final String url;
  final String title;
  final String? subtitle;

  const NativePlayerPage({super.key, required this.url, required this.title, this.subtitle});

  static Future<void> open(BuildContext context, {required String url, required String title, String? subtitle}) {
    return Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => NativePlayerPage(url: url, title: title, subtitle: subtitle),
    ));
  }

  @override
  State<NativePlayerPage> createState() => _NativePlayerPageState();
}

class _NativePlayerPageState extends State<NativePlayerPage> {
  late final Player _player = Player(configuration: const PlayerConfiguration(
    // Torrent streams arrive in bursts; a deeper cache smooths playback
    bufferSize: 64 * 1024 * 1024,
    title: 'NightFlix',
  ));
  late final VideoController _video = VideoController(_player);
  final List<StreamSubscription> _subs = [];
  bool _buffering = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    SystemChrome.setPreferredOrientations([DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _subs.add(_player.stream.buffering.listen((b) => mounted ? setState(() => _buffering = b) : null));
    _subs.add(_player.stream.error.listen((e) => mounted ? setState(() => _error = e) : null));
    _player.open(Media(widget.url));
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _player.dispose();
    SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const accent = Color(0xFFE50914);
    return Scaffold(
      backgroundColor: Colors.black,
      body: MaterialVideoControlsTheme(
        normal: const MaterialVideoControlsThemeData(
          seekBarPositionColor: accent,
          seekBarThumbColor: accent,
          seekBarBufferColor: Color(0x66FFFFFF),
          seekOnDoubleTap: true,
          volumeGesture: true,
          brightnessGesture: true,
          bottomButtonBarMargin: EdgeInsets.fromLTRB(16, 0, 16, 12),
        ),
        fullscreen: const MaterialVideoControlsThemeData(seekBarPositionColor: accent, seekBarThumbColor: accent),
        child: Stack(
          children: [
            Positioned.fill(child: Video(controller: _video, controls: MaterialVideoControls)),
            // Title bar
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: SafeArea(
                child: Container(
                  padding: const EdgeInsets.fromLTRB(4, 4, 16, 16),
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter,
                        colors: [Color(0xCC000000), Colors.transparent]),
                  ),
                  child: Row(children: [
                    IconButton(
                      icon: const Icon(Icons.arrow_back, color: Colors.white),
                      onPressed: () => Navigator.of(context).maybePop(),
                    ),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                        Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700)),
                        if (widget.subtitle != null)
                          Text(widget.subtitle!, maxLines: 1, overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Colors.white70, fontSize: 12)),
                      ]),
                    ),
                  ]),
                ),
              ),
            ),
            if (_buffering && _error == null)
              const Center(child: SizedBox(width: 48, height: 48, child: CircularProgressIndicator(color: accent, strokeWidth: 4))),
            if (_error != null)
              Center(
                child: Container(
                  margin: const EdgeInsets.all(24),
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(color: const Color(0xF0121212), borderRadius: BorderRadius.circular(14)),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    const Text("Can't play this video", style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 8),
                    Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70)),
                    const SizedBox(height: 14),
                    FilledButton(
                      style: FilledButton.styleFrom(backgroundColor: accent),
                      onPressed: () => Navigator.of(context).maybePop(),
                      child: const Text('Back'),
                    ),
                  ]),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
