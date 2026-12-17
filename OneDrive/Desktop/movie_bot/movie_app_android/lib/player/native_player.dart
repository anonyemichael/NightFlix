// NightFlix native player: libmpv/FFmpeg playback with language tracks and modern controls.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
  static const accent = Color(0xFF8B6CFF);
  late final Player _player = Player(configuration: const PlayerConfiguration(
    bufferSize: 64 * 1024 * 1024,
    title: 'NightFlix',
  ));
  late final VideoController _video = VideoController(_player);
  final List<StreamSubscription> _subs = [];
  bool _buffering = true;
  String? _error;
  double _speed = 1.0;
  BoxFit _videoFit = BoxFit.contain;
  int _openAttempt = 0;
  bool _softwareFallbackAttempted = false;
  Timer? _startupTimer;
  Timer? _sleepTimer;
  int? _sleepMinutes;
  Duration _lastSavedPosition = Duration.zero;
  bool _savingProgress = false;

  bool get _canSeek => _player.state.duration > Duration.zero;

  String _formatPlayerError(String raw) {
    final message = raw.trim();
    final lower = message.toLowerCase();
    if (lower.contains('codec') || lower.contains('decoder')) {
      return 'This source uses an audio or video format the player could not decode. Try another source or quality. Details: ' + message;
    }
    if (lower.contains('http') || lower.contains('network') || lower.contains('connection')) {
      return 'The stream connection failed. Check the network or try another source. Details: ' + message;
    }
    return message.isEmpty ? 'The player could not open this media. Try another source.' : message;
  }
  @override
  void initState() {
    super.initState();
    SystemChrome.setPreferredOrientations([DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _subs.add(_player.stream.buffering.listen((b) {
      if (!b) _startupTimer?.cancel();
      if (mounted) setState(() => _buffering = b);
    }));
    _subs.add(_player.stream.error.listen((e) {
      if (_isCodecFailure(e) && !_softwareFallbackAttempted) {
        _retryWithSoftwareDecoder(e);
        return;
      }
      _startupTimer?.cancel();
      if (mounted) setState(() { _buffering = false; _error = _formatPlayerError(e); });
    }));
    _subs.add(_player.stream.position.listen((position) {
      if (position.inSeconds - _lastSavedPosition.inSeconds >= 10) {
        _lastSavedPosition = position;
        _saveProgress(position);
      }
    }));
    _subs.add(_player.stream.completed.listen((completed) {
      if (completed) _clearProgress();
    }));
    _subs.add(_player.stream.tracks.listen((_) {
      if (mounted) setState(() {});
    }));
    _subs.add(_player.stream.track.listen((_) {
      if (mounted) setState(() {});
    }));
    _open();
  }

  bool _isCodecFailure(String raw) {
    final value = raw.toLowerCase();
    return value.contains('codec') || value.contains('decoder');
  }

  Future<void> _retryWithSoftwareDecoder(String originalError) async {
    if (!mounted || _softwareFallbackAttempted) return;
    _softwareFallbackAttempted = true;
    final attempt = ++_openAttempt;
    _startupTimer?.cancel();
    setState(() {
      _error = null;
      _buffering = true;
    });
    _startupTimer = Timer(const Duration(seconds: 35), () {
      if (!mounted || attempt != _openAttempt || !_buffering) return;
      setState(() {
        _buffering = false;
        _error = 'This source could not be decoded, even after switching to software decoding. Try another quality or source.';
      });
    });
    try {
      // Retry with FFmpeg software decoding only when Android's hardware
      // decoder cannot initialise this stream. Hardware decoding stays default.
      await _player.setProperty('hwdec', 'no');
      await _player.stop();
      await _player.open(Media(widget.url)).timeout(const Duration(seconds: 35));
      if (!mounted || attempt != _openAttempt) return;
      _startupTimer?.cancel();
      await _offerResume();
    } catch (e) {
      _startupTimer?.cancel();
      if (!mounted || attempt != _openAttempt) return;
      final detail = e.toString().replaceFirst(RegExp(r'^Exception: '), '').trim();
      setState(() {
        _buffering = false;
        _error = 'Automatic decoding failed. Software decoding was also attempted. ${detail.isEmpty ? originalError : detail}';
      });
    }
  }

  Future<void> _open() async {
    _softwareFallbackAttempted = false;
    final attempt = ++_openAttempt;
    if (!mounted) return;
    _startupTimer?.cancel();
    setState(() {
      _error = null;
      _buffering = true;
    });
    _startupTimer = Timer(const Duration(seconds: 35), () {
      if (!mounted || attempt != _openAttempt || !_buffering) return;
      setState(() {
        _buffering = false;
        _error = 'The player did not begin playback within 35 seconds. Check the source or try another one.';
      });
    });
    try {
      await _player.open(Media(widget.url)).timeout(const Duration(seconds: 35));
      if (attempt == _openAttempt && mounted) await _offerResume();
    } on TimeoutException {
      _startupTimer?.cancel();
      if (!mounted || attempt != _openAttempt) return;
      setState(() {
        _buffering = false;
        _error = 'Playback took too long to initialise. Check your connection or try another source.';
      });
    } catch (e) {
      _startupTimer?.cancel();
      if (!mounted || attempt != _openAttempt) return;
      final detail = e.toString().replaceFirst(RegExp(r'^Exception: '), '').trim();
      if (_isCodecFailure(detail) && !_softwareFallbackAttempted) {
        await _retryWithSoftwareDecoder(detail);
        return;
      }
      setState(() {
        _buffering = false;
        _error = _formatPlayerError(detail);
      });
    }
  }

  int _stableUrlHash(String value) {
    var hash = 0x811c9dc5;
    for (final byte in utf8.encode(value)) {
      hash ^= byte;
      hash = (hash * 0x01000193) & 0xffffffff;
    }
    return hash;
  }

  String get _progressKey {
    final safeTitle = widget.title.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_');
    return 'nightflix_progress_${safeTitle}_${_stableUrlHash(widget.url).toRadixString(36)}';
  }

  Future<void> _saveProgress(Duration position) async {
    if (_savingProgress || position < const Duration(seconds: 15)) return;
    _savingProgress = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_progressKey, position.inSeconds);
    } catch (_) {
      // Playback must continue even if progress storage is unavailable.
    } finally {
      _savingProgress = false;
    }
  }

  Future<void> _clearProgress() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_progressKey);
      _lastSavedPosition = Duration.zero;
    } catch (_) {}
  }

  Future<void> _offerResume() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final seconds = prefs.getInt(_progressKey) ?? 0;
      if (!mounted || seconds < 30) return;
      final saved = Duration(seconds: seconds);
      final duration = _player.state.duration;
      if (duration > Duration.zero && saved >= duration - const Duration(seconds: 30)) {
        await _clearProgress();
        return;
      }
      final resume = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => AlertDialog(
          backgroundColor: const Color(0xFF211B35),
          title: const Text('Continue watching?', style: TextStyle(color: Colors.white)),
          content: Text('Resume from ${_formatTime(saved)}?', style: const TextStyle(color: Colors.white70)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Start over')),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Resume')),
          ],
        ),
      );
      if (!mounted) return;
      if (resume == true) {
        await _player.seek(saved);
        _lastSavedPosition = saved;
      } else {
        await _clearProgress();
      }
    } catch (_) {}
  }

  String _formatTime(Duration value) {
    String two(int n) => n.toString().padLeft(2, '0');
    final hours = value.inHours;
    final minutes = value.inMinutes.remainder(60);
    final seconds = value.inSeconds.remainder(60);
    return hours > 0 ? '${two(hours)}:${two(minutes)}:${two(seconds)}' : '${two(minutes)}:${two(seconds)}';
  }

  void _skip(int seconds) {
    if (!_canSeek || _error != null || _buffering) return;
    final target = _player.state.position + Duration(seconds: seconds);
    final total = _player.state.duration;
    final clamped = target < Duration.zero ? Duration.zero : (target > total ? total : target);
    _player.seek(clamped);
  }

  @override
  void dispose() {
    _startupTimer?.cancel();
    _sleepTimer?.cancel();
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

  Future<void> _chooseVideoTrack() async {
    final tracks = _player.state.tracks.video;
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF211B35),
      showDragHandle: true,
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .75),
      builder: (sheetContext) => SafeArea(
        child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(18, 14, 18, 24), children: [
          const Text('VIDEO TRACK', style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w900, letterSpacing: 1)),
          const SizedBox(height: 10),
          if (tracks.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 18),
              child: Text('No selectable video tracks were reported by this source.',
                style: TextStyle(color: Colors.white70)),
            ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.auto_awesome, color: Colors.white70),
            title: const Text('Automatic selection', style: TextStyle(color: Colors.white)),
            onTap: () async {
              await _player.setVideoTrack(VideoTrack.auto());
              if (sheetContext.mounted) Navigator.pop(sheetContext);
            },
          ),
          for (var i = 0; i < tracks.length; i++)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                _player.state.track.video.id == tracks[i].id ? Icons.radio_button_checked : Icons.radio_button_off,
                color: _player.state.track.video.id == tracks[i].id ? accent : Colors.white54,
              ),
              title: Text(_trackName(tracks[i], i, 'Video'), style: const TextStyle(color: Colors.white)),
              onTap: () async {
                await _player.setVideoTrack(tracks[i]);
                if (sheetContext.mounted) Navigator.pop(sheetContext);
              },
            ),
        ]),
      ),
    );
  }

  Future<void> _chooseAudio() async {
    final tracks = _player.state.tracks.audio;
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF211B35),
      isScrollControlled: true,
      showDragHandle: true,
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .9),
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 24),
          child: ListView(shrinkWrap: true, children: [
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
      backgroundColor: const Color(0xFF13161E),
      isScrollControlled: true,
      showDragHandle: true,
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .9),
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 24),
          child: ListView(shrinkWrap: true, children: [
            const Text('SUBTITLES', style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w900, letterSpacing: 1)),
            const SizedBox(height: 12),
            if (tracks.isEmpty)
              const Padding(
                padding: EdgeInsets.only(bottom: 12),
                child: Text('No embedded subtitles found. You can still load an authorized subtitle file by URL.',
                  style: TextStyle(color: Colors.white70, height: 1.4)),
              ),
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
      backgroundColor: const Color(0xFF13161E),
      showDragHandle: true,
      isScrollControlled: true,
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .9),
      builder: (sheetContext) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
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

  Future<void> _chooseSleepTimer() async {
    const choices = [15, 30, 45, 60, 90];
    final minutes = await showModalBottomSheet<int?>(
      context: context,
      backgroundColor: const Color(0xFF13161E),
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(18, 12, 18, 22), children: [
          const Text('SLEEP TIMER', style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w900, letterSpacing: 1)),
          const SizedBox(height: 8),
          for (final value in choices)
            ListTile(
              leading: const Icon(Icons.bedtime_rounded, color: Colors.white70),
              title: Text('$value minutes', style: const TextStyle(color: Colors.white)),
              trailing: _sleepMinutes == value ? const Icon(Icons.check_circle, color: accent) : null,
              onTap: () => Navigator.pop(sheetContext, value),
            ),
          ListTile(
            leading: const Icon(Icons.timer_off_rounded, color: Colors.white70),
            title: const Text('Turn off timer', style: TextStyle(color: Colors.white)),
            onTap: () => Navigator.pop(sheetContext, 0),
          ),
        ]),
      ),
    );
    if (!mounted || minutes == null) return;
    _sleepTimer?.cancel();
    if (minutes == 0) {
      setState(() => _sleepMinutes = null);
      return;
    }
    setState(() => _sleepMinutes = minutes);
    _sleepTimer = Timer(Duration(minutes: minutes), () {
      if (!mounted) return;
      _player.pause();
      setState(() => _sleepMinutes = null);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Sleep timer paused playback.')),
      );
    });
  }

  MaterialVideoControlsThemeData get _controls => MaterialVideoControlsThemeData(
        seekBarPositionColor: accent,
        seekBarThumbColor: accent,
        seekBarBufferColor: const Color(0x66FFFFFF),
        seekBarMargin: const EdgeInsets.fromLTRB(20, 0, 20, 26),
        seekOnDoubleTap: true,
        seekGesture: true,
        volumeGesture: true,
        brightnessGesture: true,
        topButtonBarMargin: const EdgeInsets.fromLTRB(8, 8, 8, 0),
        bottomButtonBarMargin: const EdgeInsets.fromLTRB(16, 0, 16, 18),
        topButtonBar: [
          IconButton(
            tooltip: 'Back',
            icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
            onPressed: () => Navigator.of(context).maybePop(),
          ),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(widget.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w800)),
              if (widget.subtitle != null)
                Text(widget.subtitle!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white70, fontSize: 12)),
            ]),
          ),
          PopupMenuButton<String>(
            tooltip: 'Player settings',
            color: const Color(0xFF191C28),
            elevation: 18,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
              side: const BorderSide(color: Color(0x2A9B7BFF)),
            ),
            icon: const Icon(Icons.tune_rounded, color: Color(0xFFB9A5FF), size: 25),
            onSelected: (value) {
              switch (value) {
                case 'video':
                  _chooseVideoTrack();
                  break;
                case 'fit':
                  setState(() => _videoFit = _videoFit == BoxFit.contain ? BoxFit.cover : BoxFit.contain);
                  break;
                case 'audio':
                  _chooseAudio();
                  break;
                case 'subtitles':
                  _chooseSubtitles();
                  break;
                case 'speed':
                  _chooseSpeed();
                  break;
                case 'sleep':
                  _chooseSleepTimer();
                  break;
              }
            },
            itemBuilder: (context) => [
              const PopupMenuItem(value: 'video', child: ListTile(
                dense: true, leading: Icon(Icons.video_settings_rounded), title: Text('Video track'), contentPadding: EdgeInsets.zero)),
              PopupMenuItem(value: 'fit', child: ListTile(
                dense: true,
                leading: Icon(_videoFit == BoxFit.contain ? Icons.fit_screen_rounded : Icons.crop_free_rounded),
                title: Text(_videoFit == BoxFit.contain ? 'Fill screen' : 'Fit video'),
                contentPadding: EdgeInsets.zero,
              )),
              const PopupMenuItem(value: 'audio', child: ListTile(
                dense: true, leading: Icon(Icons.audiotrack_rounded), title: Text('Audio & language'), contentPadding: EdgeInsets.zero)),
              const PopupMenuItem(value: 'subtitles', child: ListTile(
                dense: true, leading: Icon(Icons.subtitles_rounded), title: Text('Subtitles'), contentPadding: EdgeInsets.zero)),
              PopupMenuItem(value: 'speed', child: ListTile(
                dense: true, leading: const Icon(Icons.speed_rounded), title: Text('Playback speed (${_speed}x)'), contentPadding: EdgeInsets.zero)),
              PopupMenuItem(value: 'sleep', child: ListTile(
                dense: true,
                leading: const Icon(Icons.bedtime_rounded),
                title: Text(_sleepMinutes == null ? 'Sleep timer' : 'Sleep timer ($_sleepMinutes min)'),
                contentPadding: EdgeInsets.zero,
              )),
            ],
          ),
        ],
        primaryButtonBar: [
          const Spacer(flex: 2),
          IconButton(
            tooltip: 'Back 10 seconds',
            iconSize: 38,
            onPressed: _canSeek && !_buffering && _error == null ? () => _skip(-10) : null,
            icon: const Icon(Icons.replay_10_rounded, color: Colors.white),
          ),
          const Spacer(),
          MaterialPlayOrPauseButton(iconSize: 62),
          const Spacer(),
          IconButton(
            tooltip: 'Forward 10 seconds',
            iconSize: 38,
            onPressed: _canSeek && !_buffering && _error == null ? () => _skip(10) : null,
            icon: const Icon(Icons.forward_10_rounded, color: Colors.white),
          ),
          const Spacer(flex: 2),
        ],
        bottomButtonBar: [
          MaterialPositionIndicator(),
          const Spacer(),
          IconButton(
            tooltip: 'Audio tracks',
            onPressed: _chooseAudio,
            icon: const Icon(Icons.audio_file_rounded, color: Colors.white),
          ),
          const SizedBox(width: 4),
          IconButton(
            tooltip: 'Subtitles',
            onPressed: _chooseSubtitles,
            icon: const Icon(Icons.subtitles_rounded, color: Colors.white),
          ),
        ],
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: MaterialVideoControlsTheme(
        normal: _controls,
        fullscreen: _controls,
        child: Stack(
          children: [
            Positioned.fill(
              child: Theme(
                data: ThemeData.dark().copyWith(
                  scaffoldBackgroundColor: const Color(0xFF08090D),
                  colorScheme: const ColorScheme.dark(
                    primary: Color(0xFF9B7BFF),
                    secondary: Color(0xFFB9A5FF),
                    surface: Color(0xFF171A23),
                  ),
                  dialogTheme: DialogThemeData(
                    backgroundColor: const Color(0xFF171A23),
                    surfaceTintColor: Colors.transparent,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(22),
                      side: const BorderSide(color: Color(0x2A9B7BFF)),
                    ),
                    titleTextStyle: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800),
                    contentTextStyle: const TextStyle(color: Color(0xFFD2D0DC), fontSize: 14),
                  ),
                  bottomSheetTheme: const BottomSheetThemeData(
                    backgroundColor: Color(0xFF13161E),
                    modalBackgroundColor: Color(0xFF13161E),
                    surfaceTintColor: Colors.transparent,
                    showDragHandle: true,
                    dragHandleColor: Color(0xFF9B7BFF),
                    modalElevation: 20,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
                      side: BorderSide(color: Color(0x229B7BFF)),
                    ),
                  ),
                  snackBarTheme: SnackBarThemeData(
                    backgroundColor: const Color(0xFF202331),
                    contentTextStyle: const TextStyle(color: Colors.white),
                    behavior: SnackBarBehavior.floating,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                  listTileTheme: const ListTileThemeData(
                    iconColor: Color(0xFFB9A5FF),
                    textColor: Colors.white,
                    minVerticalPadding: 10,
                  ),
                  inputDecorationTheme: InputDecorationTheme(
                    filled: true,
                    fillColor: const Color(0xFF0E1017),
                    hintStyle: const TextStyle(color: Color(0xFF85899A)),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: const BorderSide(color: Color(0x333B3F50)),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: const BorderSide(color: Color(0xFF9B7BFF), width: 1.5),
                    ),
                  ),
                  iconTheme: const IconThemeData(color: Colors.white, size: 25),
                  iconButtonTheme: IconButtonThemeData(
                    style: IconButton.styleFrom(
                      foregroundColor: Colors.white,
                      backgroundColor: const Color(0xDD171A23),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(15),
                        side: const BorderSide(color: Color(0x24FFFFFF)),
                      ),
                      padding: const EdgeInsets.all(10),
                      minimumSize: const Size(46, 46),
                    ),
                  ),
                ),
                child: Video(                child: Video(
                  controller: _video,
                  fit: _videoFit,
                  controls: MaterialVideoControls,
                subtitleViewConfiguration: const SubtitleViewConfiguration(
                  style: TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w600,
                    backgroundColor: Color(0xAA000000), height: 1.35),
                  textAlign: TextAlign.center,
                  padding: EdgeInsets.fromLTRB(28, 0, 28, 56),
                  ),
                ),
              ),
            ),
            if (_buffering && _error == null)
              const IgnorePointer(
                child: Center(child: SizedBox(width: 52, height: 52,
                  child: CircularProgressIndicator(color: accent, strokeWidth: 4))),
              ),
            if (_error != null)
              Positioned.fill(
                child: ColoredBox(
                  color: const Color(0xCC000000),
                  child: Center(
                    child: Container(
                      constraints: const BoxConstraints(maxWidth: 440),
                      margin: const EdgeInsets.all(24),
                      padding: const EdgeInsets.all(24),
                      decoration: BoxDecoration(
                        color: const Color(0xFF13161E),
                        borderRadius: BorderRadius.circular(22),
                        border: Border.all(color: const Color(0x1AFFFFFF)),
                      ),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        const Icon(Icons.error_outline_rounded, color: Color(0xFFFF5A62), size: 44),
                        const SizedBox(height: 12),
                        const Text("Can't play this video",
                            style: TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w800)),
                        const SizedBox(height: 8),
                        Text(_error!,
                            maxLines: 4,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: Colors.white70, height: 1.4)),
                        const SizedBox(height: 20),
                        Wrap(
                          alignment: WrapAlignment.center,
                          spacing: 12,
                          runSpacing: 10,
                          children: [
                            OutlinedButton(
                              onPressed: () => Navigator.of(context).maybePop(),
                              child: const Text('Choose another source'),
                            ),
                            FilledButton.icon(
                              onPressed: _open,
                              icon: const Icon(Icons.refresh_rounded),
                              label: const Text('Retry same source'),
                            ),
                          ],
                        ),
                      ]),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
