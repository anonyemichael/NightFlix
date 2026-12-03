// NightFlix native player: libmpv/FFmpeg playback with language tracks and modern controls.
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
  static const accent = Color(0xFFE50914);
  late final Player _player = Player(configuration: const PlayerConfiguration(
    bufferSize: 64 * 1024 * 1024,
    title: 'NightFlix',
  ));
  late final VideoController _video = VideoController(_player);
  final List<StreamSubscription> _subs = [];
  bool _buffering = true;
  bool _controlsVisible = true;
  String? _error;
  double _speed = 1.0;

  @override
  void initState() {
    super.initState();
    SystemChrome.setPreferredOrientations([DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _subs.add(_player.stream.buffering.listen((b) {
      if (mounted) setState(() => _buffering = b);
    }));
    _subs.add(_player.stream.error.listen((e) {
      if (mounted) setState(() => _error = e);
    }));
    _subs.add(_player.stream.tracks.listen((_) {
      if (mounted) setState(() {});
    }));
    _subs.add(_player.stream.track.listen((_) {
      if (mounted) setState(() {});
    }));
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

  String _trackName(dynamic track, int index, String kind) {
    final title = (track.title ?? '').toString().trim();
    final language = (track.language ?? '').toString().trim();
    final codec = (track.codec ?? '').toString().trim();
    final label = title.isNotEmpty ? title : language.isNotEmpty ? language.toUpperCase() : '$kind ${index + 1}';
    return codec.isNotEmpty ? '$label • $codec' : label;
  }

  Future<void> _chooseAudio() async {
    final tracks = _player.state.tracks.audio;
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF151821),
      isScrollControlled: true,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 24),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('AUDIO & LANGUAGE', style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w900, letterSpacing: 1)),
            const SizedBox(height: 12),
            if (tracks.isEmpty) const Text('No audio track information is available yet.', style: TextStyle(color: Colors.white70)),
            for (var i = 0; i < tracks.length; i++)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(_player.state.track.audio.id == tracks[i].id ? Icons.radio_button_checked : Icons.radio_button_off,
                  color: _player.state.track.audio.id == tracks[i].id ? accent : Colors.white54),
                title: Text(_trackName(tracks[i], i, 'Audio'), style: const TextStyle(color: Colors.white)),
                subtitle: tracks[i].language == null ? null : Text('Language: ${tracks[i].language}', style: const TextStyle(color: Colors.white54, fontSize: 11)),
                onTap: () async {
                  await _player.setAudioTrack(tracks[i]);
                  if (sheetContext.mounted) Navigator.pop(sheetContext);
                },
              ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.settings_backup_restore, color: Colors.white70),
              title: const Text('Automatic selection', style: TextStyle(color: Colors.white)),
              onTap: () async {
                await _player.setAudioTrack(AudioTrack.auto());
                if (sheetContext.mounted) Navigator.pop(sheetContext);
              },
            ),
          ]),
        ),
      ),
    );
  }

  Future<void> _chooseSubtitles() async {
    final tracks = _player.state.tracks.subtitle;
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF151821),
      isScrollControlled: true,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 24),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('SUBTITLES', style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w900, letterSpacing: 1)),
            const SizedBox(height: 12),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.closed_caption_disabled, color: Colors.white70),
              title: const Text('Off', style: TextStyle(color: Colors.white)),
              onTap: () async {
                await _player.setSubtitleTrack(SubtitleTrack.no());
                if (sheetContext.mounted) Navigator.pop(sheetContext);
              },
            ),
            for (var i = 0; i < tracks.length; i++)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(_player.state.track.subtitle.id == tracks[i].id ? Icons.radio_button_checked : Icons.radio_button_off,
                  color: _player.state.track.subtitle.id == tracks[i].id ? accent : Colors.white54),
                title: Text(_trackName(tracks[i], i, 'Subtitle'), style: const TextStyle(color: Colors.white)),
                subtitle: tracks[i].language == null ? null : Text('Language: ${tracks[i].language}', style: const TextStyle(color: Colors.white54, fontSize: 11)),
                onTap: () async {
                  await _player.setSubtitleTrack(tracks[i]);
                  if (sheetContext.mounted) Navigator.pop(sheetContext);
                },
              ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.auto_awesome, color: Colors.white70),
              title: const Text('Automatic selection', style: TextStyle(color: Colors.white)),
              onTap: () async {
                await _player.setSubtitleTrack(SubtitleTrack.auto());
                if (sheetContext.mounted) Navigator.pop(sheetContext);
              },
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.link, color: Colors.white70),
              title: const Text('Load subtitle from URL', style: TextStyle(color: Colors.white)),
              subtitle: const Text('For a subtitle file you are authorised to use', style: TextStyle(color: Colors.white54, fontSize: 11)),
              onTap: () {
                Navigator.pop(sheetContext);
                _loadExternalSubtitle();
              },
            ),
          ]),
        ),
      ),
    );
  }

  Future<void> _loadExternalSubtitle() async {
    final controller = TextEditingController();
    final url = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF171A23),
        title: const Text('Subtitle URL'),
        content: TextField(
          controller: controller,
          keyboardType: TextInputType.url,
          style: const TextStyle(color: Colors.white),
          decoration: const InputDecoration(hintText: 'https://example.com/subtitles.vtt'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, controller.text.trim()), child: const Text('Load')),
        ],
      ),
    );
    final uri = Uri.tryParse(url ?? '');
    if (uri == null || !{'http', 'https'}.contains(uri.scheme) || uri.host.isEmpty) return;
    try {
      await _player.setSubtitleTrack(SubtitleTrack.uri(uri.toString(), title: 'External subtitle'));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not load subtitle: $e')));
    }
  }

  Future<void> _chooseSpeed() async {
    const speeds = [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0];
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF151821),
      builder: (sheetContext) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Padding(padding: EdgeInsets.all(16), child: Text('PLAYBACK SPEED', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900))),
          for (final speed in speeds)
            ListTile(
              title: Text('${speed}x', style: const TextStyle(color: Colors.white)),
              trailing: _speed == speed ? const Icon(Icons.check, color: accent) : null,
              onTap: () async {
                await _player.setRate(speed);
                if (mounted) setState(() => _speed = speed);
                if (sheetContext.mounted) Navigator.pop(sheetContext);
              },
            ),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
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
            Positioned.fill(
              child: Video(
                controller: _video,
                controls: MaterialVideoControls,
                subtitleViewConfiguration: const SubtitleViewConfiguration(
                  style: TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w600,
                    backgroundColor: Color(0xAA000000), height: 1.35),
                  textAlign: TextAlign.center,
                  padding: EdgeInsets.fromLTRB(28, 0, 28, 36),
                ),
              ),
            ),
            Positioned(
              top: 0, left: 0, right: 0,
              child: SafeArea(
                child: Container(
                  padding: const EdgeInsets.fromLTRB(4, 4, 10, 16),
                  decoration: const BoxDecoration(gradient: LinearGradient(
                    begin: Alignment.topCenter, end: Alignment.bottomCenter,
                    colors: [Color(0xCC000000), Colors.transparent],
                  )),
                  child: Row(children: [
                    IconButton(icon: const Icon(Icons.arrow_back, color: Colors.white),
                      onPressed: () => Navigator.of(context).maybePop()),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                      Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w700)),
                      if (widget.subtitle != null) Text(widget.subtitle!, maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white70, fontSize: 11)),
                    ])),
                    IconButton(tooltip: 'Audio and language', onPressed: _chooseAudio,
                      icon: const Icon(Icons.audiotrack, color: Colors.white)),
                    IconButton(tooltip: 'Subtitles', onPressed: _chooseSubtitles,
                      icon: const Icon(Icons.subtitles, color: Colors.white)),
                    IconButton(tooltip: 'Playback speed', onPressed: _chooseSpeed,
                      icon: Text('${_speed}x', style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w800))),
                  ]),
                ),
              ),
            ),
            if (_buffering && _error == null)
              const Center(child: SizedBox(width: 46, height: 46,
                child: CircularProgressIndicator(color: accent, strokeWidth: 3.5))),
            if (_error != null)
              Center(
                child: Container(
                  margin: const EdgeInsets.all(24), padding: const EdgeInsets.all(20),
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
