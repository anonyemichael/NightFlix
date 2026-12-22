// NightFlix native player: libmpv/FFmpeg playback with language tracks and modern controls.
import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'playback_progress_queue.dart';

class NativePlayerPage extends StatefulWidget {
  final String url;
  final String title;
  final String? subtitle;
  final String? progressId;
  final Map<String, String> httpHeaders;

  const NativePlayerPage({super.key, required this.url, required this.title, this.subtitle, this.progressId, this.httpHeaders = const {}});

  static Future<void> open(BuildContext context, {required String url, required String title, String? subtitle, String? progressId, Map<String, String> httpHeaders = const {}}) {
    return Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => NativePlayerPage(url: url, title: title, subtitle: subtitle, progressId: progressId, httpHeaders: httpHeaders),
    ));
  }

  @override
  State<NativePlayerPage> createState() => _NativePlayerPageState();
}

class _NativePlayerPageState extends State<NativePlayerPage> with WidgetsBindingObserver {
  static const accent = Color(0xFF8B6CFF);
  late final Player _player = Player(configuration: const PlayerConfiguration(
    bufferSize: 8 * 1024 * 1024,
    title: 'NightFlix',
  ));
  late VideoController _video = VideoController(_player);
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
  double _screenBrightness = 0.5;
  double _deviceVolume = 0.5;
  double _gestureStartValue = 0.5;
  double _gestureStartGlobalY = 0.0;
  double _gestureStartGlobalX = 0.0;
  String? _gestureLabel;
  bool _controlsVisible = true;
  bool _autoRotate = true;
  bool _controlsLocked = false;
  Timer? _controlsTimer;
  double? _dragValue;
  bool _gestureActive = false;
  double _gestureLevel = 0.5;
  bool _gestureControlsBrightness = true;
  Timer? _gestureHintTimer;
  static const MethodChannel _playerChannel = MethodChannel('nightflix/player');
  Completer<void>? _progressSaveDone;
  bool _playbackCompleted = false;
  bool _isDisposing = false;
  bool _disposeStarted = false;
  AppLifecycleState? _lastLifecycleState;
  final PlaybackProgressQueue _pendingSavePosition = PlaybackProgressQueue();

  bool get _canSeek => _player.state.duration > Duration.zero;

  String _formatPlayerError(String raw) {
    // Native player errors can contain signed URLs, query tokens, or request
    // headers. Never surface raw transport errors in the UI.
    final lower = raw.toLowerCase();
    if (lower.contains('codec') || lower.contains('decoder')) {
      return 'This source uses a format the player could not decode. Try another quality or source.';
    }
    if (lower.contains('http') || lower.contains('network') || lower.contains('connection') ||
        lower.contains('timeout') || lower.contains('socket')) {
      return 'The stream connection failed. Check the network or try another source.';
    }
    return 'The player could not open this media. Try another source.';
  }
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_loadScreenBrightness());
    unawaited(_loadDeviceVolume());
    // Keep both portrait and landscape available; gestures adapt to the current viewport.
    _playerChannel.invokeMethod<void>('playerOrientation', {'mode': 'sensor'});
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _subs.add(_player.stream.buffering.listen((b) {
      if (_isDisposing) return;
      if (!b) _startupTimer?.cancel();
      if (mounted) setState(() => _buffering = b);
    }));
    // Playback is authoritative: clear startup state even if a source misses
    // its buffering-end event.
    _subs.add(_player.stream.playing.listen((playing) {
      if (_isDisposing) return;
      if (!playing) {
        if (mounted) setState(() => _controlsVisible = true);
        _controlsTimer?.cancel();
        return;
      }
      _showControls();
      // A native decoder may emit a warning just before the first frame flips
      // the playing state. Playback becoming active is authoritative: remove
      // any stale fatal overlay so it cannot cover a video that is working.
      _startupTimer?.cancel();
      if (mounted && (_buffering || _error != null)) {
        setState(() {
          _buffering = false;
          _error = null;
        });
      }
    }));
    _subs.add(_player.stream.error.listen((e) {
      if (_isDisposing) return;
      // Some providers emit a late/benign codec warning even though mpv has
      // already started decoding and playback is progressing. Never cover a
      // working picture with a fatal-looking error banner.
      if (_player.state.playing) {
        _startupTimer?.cancel();
        if (mounted && (_buffering || _error != null)) {
          setState(() { _buffering = false; _error = null; });
        }
        return;
      }
      if (_isCodecFailure(e) && !_softwareFallbackAttempted) {
        _retryWithSoftwareDecoder();
        return;
      }
      _startupTimer?.cancel();
      if (mounted) setState(() { _buffering = false; _error = _formatPlayerError(e); });
    }));
    _subs.add(_player.stream.position.listen((position) {
      if (_isDisposing) return;
      final delta = position.inSeconds - _lastSavedPosition.inSeconds;
      if (delta >= 10 || delta <= -10) {
        _lastSavedPosition = position;
        _saveProgress(position);
      }
    }));
    _subs.add(_player.stream.completed.listen((completed) {
      if (_isDisposing) return;
      if (completed) _clearProgress(completed: true);
    }));
    _subs.add(_player.stream.tracks.listen((_) {
      if (_isDisposing) return;
      if (mounted) setState(() {});
    }));
    _subs.add(_player.stream.track.listen((_) {
      if (_isDisposing) return;
      if (mounted) setState(() {});
    }));
    _open();
  }

  bool _isCodecFailure(String raw) {
    final value = raw.toLowerCase();
    // Providers and demuxers do not always label decode failures as
    // "codec" or "decoder". Include common FFmpeg/libmpv demux, stream,
    // audio/video output and corrupt-container diagnostics so the player
    // can try its bundled software decoding path before giving up.
    const decodeFailureHints = [
      'codec',
      'decoder',
      'no decodable',
      'no decoder',
      'unsupported format',
      'unsupported codec',
      'failed to open codec',
      'could not find codec',
      'error while decoding',
      'invalid data found',
      'could not find codec parameters',
      'moov atom not found',
      'failed to initialize video output',
      'failed to initialize audio output',
      'video output',
      'audio output',
      'demux',
      'could not open codec',
    ];
    return decodeFailureHints.any(value.contains);
  }

  Future<void> _retryWithSoftwareDecoder() async {
    if (!mounted || _isDisposing || _softwareFallbackAttempted) return;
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
      // Recreate the video output with media_kit's supported configuration
      // API. Player itself does not expose mpv's setProperty method.
      try {
        final oldOutput = await _video.platform.future;
        oldOutput.dispose();
      } catch (_) {
        // The first video output may not have finished initializing.
      }
      _video = VideoController(
        _player,
        configuration: const VideoControllerConfiguration(
          hwdec: 'no',
          enableHardwareAcceleration: false,
        ),
      );
      if (mounted) setState(() {});
      await _video.platform.future;
      await _player.stop();
      await _player.open(Media(widget.url, httpHeaders: widget.httpHeaders.isEmpty ? null : widget.httpHeaders)).timeout(const Duration(seconds: 35));
      if (!mounted || attempt != _openAttempt) return;
      _startupTimer?.cancel();
      await _offerResume();
    } catch (e) {
      _startupTimer?.cancel();
      if (!mounted || attempt != _openAttempt) return;
      setState(() {
        _buffering = false;
        _error = 'Automatic decoding failed. Software decoding was also attempted. Try another quality or source.';
      });
    }
  }

  Future<void> _open() async {
    if (_isDisposing) return;
    _softwareFallbackAttempted = false;
    _playbackCompleted = false;
    _pendingSavePosition.clear();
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
      await _player.open(Media(widget.url, httpHeaders: widget.httpHeaders.isEmpty ? null : widget.httpHeaders)).timeout(const Duration(seconds: 35));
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
      // A stream may report a non-fatal warning after it has begun playing.
      // Playback state wins over that warning.
      if (_player.state.playing) {
        setState(() { _buffering = false; _error = null; });
        return;
      }
      final detail = e.toString().replaceFirst(RegExp(r'^Exception: '), '').trim();
      if (_isCodecFailure(detail) && !_softwareFallbackAttempted) {
        await _retryWithSoftwareDecoder();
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

  String get _legacyProgressKey {
    final safeTitle = widget.title.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_');
    return 'nightflix_progress_${safeTitle}_${_stableUrlHash(widget.url).toRadixString(36)}';
  }

  String get _progressKey {
    final explicit = widget.progressId?.trim();
    final normalizedTitle = widget.title.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
    final identity = explicit?.isNotEmpty == true
        ? explicit!
        : normalizedTitle.isNotEmpty
            ? normalizedTitle
            : widget.url;
    return 'nightflix_progress_v2_${_stableUrlHash(identity).toRadixString(36)}';
  }

  Future<void> _saveProgress(Duration position) async {
    if (_isDisposing && !_disposeStarted) return;
    if (_playbackCompleted || position < const Duration(seconds: 15)) return;
    if (_savingProgress) {
      _pendingSavePosition.record(position);
      return;
    }
    _savingProgress = true;
    final saveDone = Completer<void>();
    _progressSaveDone = saveDone;
    var nextPosition = position;
    try {
      final prefs = await SharedPreferences.getInstance();
      while (!_playbackCompleted) {
        await prefs.setInt(_progressKey, nextPosition.inSeconds);
        final pending = _pendingSavePosition.takeLatest();
        if (pending == null || pending == nextPosition) break;
        // The newest playback position wins, including backward seeks.
        nextPosition = pending;
      }
    } catch (_) {
      // Playback must continue even if progress storage is unavailable.
    } finally {
      _savingProgress = false;
      if (identical(_progressSaveDone, saveDone)) _progressSaveDone = null;
      if (!saveDone.isCompleted) saveDone.complete();
    }
  }

  Future<void> _clearProgress({bool completed = false}) async {
    // Block new writes and wait for any in-flight preference write before
    // deleting the resume point. Otherwise a late save could resurrect it.
    _playbackCompleted = true;
    _pendingSavePosition.clear();
    try {
      await _progressSaveDone?.future;
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_progressKey);
      await prefs.remove(_legacyProgressKey);
      _lastSavedPosition = Duration.zero;
    } catch (_) {
      // Resume-state cleanup must never interrupt playback.
    } finally {
      if (!completed) _playbackCompleted = false;
    }
  }

  Future<void> _offerResume() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      var seconds = prefs.getInt(_progressKey);
      if (seconds == null) {
        seconds = prefs.getInt(_legacyProgressKey);
        if (seconds != null) {
          await prefs.setInt(_progressKey, seconds);
          await prefs.remove(_legacyProgressKey);
        }
      }
      seconds ??= 0;
      if (!mounted || seconds < 30) return;
      final saved = Duration(seconds: seconds);
      final duration = _player.state.duration;
      if (duration > Duration.zero && saved >= duration - const Duration(seconds: 30)) {
        // Discard a stale near-complete resume point, but keep saving progress
        // for the fresh playback session.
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

  Future<void> _loadScreenBrightness() async {
    try {
      final value = await _playerChannel.invokeMethod<double>('getBrightness');
      if (value != null && mounted) _screenBrightness = value.clamp(0.02, 1.0).toDouble();
    } catch (_) {}
  }

  Future<void> _loadDeviceVolume() async {
    try {
      final value = await _playerChannel.invokeMethod<double>('getVolume');
      if (value != null && mounted && !_gestureActive) _deviceVolume = value.clamp(0.0, 1.0).toDouble();
    } catch (_) {}
  }

  void _startVerticalGesture(DragStartDetails details) {
    // Use the actual fullscreen viewport dimensions. In landscape, width is
    // the long edge and height is the short edge, so the left/right zones
    // remain correct after the player rotates.
    if (_controlsLocked) return;
    _gestureActive = true;
    _controlsTimer?.cancel();
    final size = MediaQuery.sizeOf(context);
    _gestureControlsBrightness = details.globalPosition.dx < size.width / 2;
    _gestureStartGlobalY = details.globalPosition.dy;
    _gestureStartGlobalX = details.globalPosition.dx;
    _gestureStartValue = _gestureControlsBrightness
        ? _screenBrightness
        : _deviceVolume;
    _gestureHintTimer?.cancel();
  }

  void _updateVerticalGesture(DragUpdateDetails details) {
    if (!_gestureActive) return;
    final height = MediaQuery.sizeOf(context).height;
    final verticalDistance = details.globalPosition.dy - _gestureStartGlobalY;
    final horizontalDistance = details.globalPosition.dx - _gestureStartGlobalX;
    // Only vertical movement controls brightness/volume. Horizontal movement
    // is deliberately ignored so it cannot change either setting.
    if (verticalDistance.abs() <= horizontalDistance.abs()) return;
    // Use total vertical travel so the adjustment remains smooth and stable.
    final delta = -verticalDistance / (height * 0.72);
    final value = (_gestureStartValue + delta).clamp(_gestureControlsBrightness ? 0.02 : 0.0, 1.0).toDouble();
    if (_gestureControlsBrightness) {
      _screenBrightness = value;
      _playerChannel.invokeMethod<void>('setBrightness', {'value': value});
    } else {
      _deviceVolume = value;
      _playerChannel.invokeMethod<void>('setVolume', {'value': value}).catchError((Object _) {});
    }
    if (mounted) setState(() {
      _gestureLevel = value;
      _gestureLabel = _gestureControlsBrightness
          ? 'Brightness ${(value * 100).round()}%'
          : 'Volume ${(value * 100).round()}%';
    });
  }

  void _endVerticalGesture(DragEndDetails details) {
    _gestureActive = false;
    _showControls();
    _gestureHintTimer?.cancel();
    _gestureHintTimer = Timer(const Duration(milliseconds: 850), () {
      if (mounted) setState(() => _gestureLabel = null);
    });
  }

  void _skip(int seconds) {
    if (!_canSeek || _error != null || _buffering) return;
    final target = _player.state.position + Duration(seconds: seconds);
    final total = _player.state.duration;
    final clamped = target < Duration.zero ? Duration.zero : (target > total ? total : target);
    _player.seek(clamped);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_isDisposing || state == _lastLifecycleState) return;
    _lastLifecycleState = state;
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _saveProgress(_player.state.position);
    }
    // Do not pause playback when the app moves to the background.
    // The native player remains alive so audio can continue while the user
    // switches apps or locks the screen. Explicit pause remains user-controlled.
  }

  Future<void> _disposePlayerSafely() async {
    if (_disposeStarted) return;
    _disposeStarted = true;
    try {
      // Finish the final position write before disposing the native player.
      // _saveProgress sets its completer synchronously when a write begins.
      await _saveProgress(_player.state.position);
      await _progressSaveDone?.future;
    } catch (_) {
      // Native player cleanup must continue even if local storage fails.
    }
    for (final subscription in _subs) {
      try {
        await subscription.cancel();
      } catch (_) {}
    }
    try {
      await _player.dispose();
    } catch (_) {}
    try {
      await _playerChannel.invokeMethod<void>('restoreBrightness');
    } catch (_) {}
    try {
      await _playerChannel.invokeMethod<void>('playerOrientation', {'mode': 'restore'});
      await SystemChrome.setPreferredOrientations(DeviceOrientation.values);
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    } catch (_) {}
  }

  @override
  void dispose() {
    _isDisposing = true;
    WidgetsBinding.instance.removeObserver(this);
    _startupTimer?.cancel();
    _sleepTimer?.cancel();
    _gestureHintTimer?.cancel();
    _openAttempt++; // Ignore any pending open/retry completion callbacks.
    _disposePlayerSafely();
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
    await _glassSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF211B35),
      showDragHandle: true,
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .75),
      builder: (sheetContext) => SafeArea(
        child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(18, 14, 18, 24), children: [
          const Text('VIDEO TRACK', style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w900, letterSpacing: 1)),
          const SizedBox(height: 10),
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
    await _glassSheet<void>(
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
    await _glassSheet<void>(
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
              subtitle: const Text('Load an external subtitle file from a URL', style: TextStyle(color: Colors.white54, fontSize: 11)),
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
    await _glassSheet<void>(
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
    final minutes = await _glassSheet<int?>(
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

  // Translucent, blurred player sheets. Keep controls in the sheet's
  // own hit-test region so swipes never reach the video underneath.
  Future<T?> _glassSheet<T>({
    required BuildContext context,
    required Color backgroundColor,
    required Widget Function(BuildContext) builder,
    bool showDragHandle = false,
    bool isScrollControlled = false,
    BoxConstraints? constraints,
  }) => showModalBottomSheet<T>(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black45,
    isScrollControlled: isScrollControlled,
    constraints: constraints,
    builder: (sheetContext) => ClipRRect(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 22, sigmaY: 22),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: const Color(0xD92B263C),
            border: Border.all(color: Colors.white24),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          ),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (showDragHandle) Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Container(width: 38, height: 4,
                decoration: BoxDecoration(color: Colors.white54,
                  borderRadius: BorderRadius.circular(4))),
            ),
            Flexible(child: builder(sheetContext)),
          ]),
        ),
      ),
    ),
  );

  void _showControls() {
    _controlsTimer?.cancel();
    if (mounted) setState(() => _controlsVisible = true);
    _controlsTimer = Timer(const Duration(seconds: 5), () {
      if (mounted && _player.state.playing) setState(() => _controlsVisible = false);
    });
  }

  Future<void> _toggleRotation() async {
    final next = !_autoRotate;
    try {
      await _playerChannel.invokeMethod<void>('playerOrientation', {'mode': next ? 'sensor' : 'landscape'});
      if (mounted) setState(() => _autoRotate = next);
    } catch (_) {}
    _showControls();
  }

  Widget _control(IconData icon, String label, VoidCallback action) => IconButton(
    tooltip: label, onPressed: () { action(); _showControls(); },
    icon: Icon(icon, color: Colors.white, size: 26),
    style: IconButton.styleFrom(backgroundColor: const Color(0xB335294F),
      foregroundColor: Colors.white, side: const BorderSide(color: Colors.white24),
      minimumSize: const Size(44, 44), shape: const CircleBorder()),
  );

  Widget _playerOverlay() => Positioned.fill(child: SafeArea(child: Column(children: [
    Row(children: [
      _control(Icons.arrow_back_rounded, 'Back', () => Navigator.of(context).maybePop()),
      const SizedBox(width: 8),
      Expanded(child: Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis,
        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 16))),
      _control(_autoRotate ? Icons.screen_rotation : Icons.screen_lock_landscape, 'Toggle auto rotate / landscape lock', _toggleRotation),
      _control(Icons.tune_rounded, 'Player settings', _playerSettings),
    ]),
    const Spacer(),
    Row(mainAxisAlignment: MainAxisAlignment.center, children: [
      _control(Icons.replay_10_rounded, 'Back 10 seconds', () => _skip(-10)),
      const SizedBox(width: 20),
      StreamBuilder<bool>(stream: _player.stream.playing, initialData: _player.state.playing,
        builder: (context, snap) => _control(snap.data == true ? Icons.pause_rounded : Icons.play_arrow_rounded,
          'Play or pause', () => _player.playOrPause())),
      const SizedBox(width: 20),
      _control(Icons.forward_10_rounded, 'Forward 10 seconds', () => _skip(10)),
    ]),
    const Spacer(),
    Row(children: [
      _control(Icons.lock_outline, 'Lock controls', () {
        setState(() { _controlsLocked = true; _controlsVisible = false; });
      }),
      Expanded(child: StreamBuilder<Duration>(stream: _player.stream.position, initialData: _player.state.position,
        builder: (context, snap) {
          final duration = _player.state.duration;
          final pos = snap.data ?? Duration.zero;
          final max = duration.inMilliseconds.toDouble();
          final value = (_dragValue ?? pos.inMilliseconds.toDouble()).clamp(0.0, max > 0 ? max : 1.0).toDouble();
          return Row(children: [
            Text(_formatTime(pos), style: const TextStyle(color: Colors.white, fontSize: 11)),
            Expanded(child: Slider(value: value, max: max > 0 ? max : 1, activeColor: accent,
              onChanged: max <= 0 ? null : (v) { _controlsTimer?.cancel(); setState(() => _dragValue = v); },
              onChangeEnd: max <= 0 ? null : (v) {
                _player.seek(Duration(milliseconds: v.round()));
                setState(() => _dragValue = null); _showControls();
              })),
            Text(_formatTime(duration), style: const TextStyle(color: Colors.white, fontSize: 11)),
          ]);
        })),
      _control(Icons.subtitles_rounded, 'Subtitles', _chooseSubtitles),
    ]),
  ])));

  void _playerSettings() {
    _glassSheet<void>(context: context, backgroundColor: const Color(0xFF13161E),
      showDragHandle: true, isScrollControlled: true,
      builder: (ctx) => SafeArea(child: ListView(shrinkWrap: true, children: [
        ListTile(leading: const Icon(Icons.video_settings_rounded), title: const Text('Video track'),
          onTap: () { Navigator.pop(ctx); _chooseVideoTrack(); }),
        ListTile(leading: const Icon(Icons.fit_screen), title: Text(_videoFit == BoxFit.contain ? 'Fill screen' : 'Fit video'),
          onTap: () { Navigator.pop(ctx); setState(() => _videoFit = _videoFit == BoxFit.contain ? BoxFit.cover : BoxFit.contain); }),
        ListTile(leading: const Icon(Icons.audiotrack), title: const Text('Audio & language'),
          onTap: () { Navigator.pop(ctx); _chooseAudio(); }),
        ListTile(leading: const Icon(Icons.subtitles), title: const Text('Subtitles'),
          onTap: () { Navigator.pop(ctx); _chooseSubtitles(); }),
        ListTile(leading: const Icon(Icons.speed), title: const Text('Playback speed'),
          onTap: () { Navigator.pop(ctx); _chooseSpeed(); }),
        ListTile(leading: const Icon(Icons.bedtime), title: const Text('Sleep timer'),
          onTap: () { Navigator.pop(ctx); _chooseSleepTimer(); }),
      ])));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(children: [
        Positioned.fill(child: Video(controller: _video, fit: _videoFit, controls: NoVideoControls,
          subtitleViewConfiguration: const SubtitleViewConfiguration(
            style: TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w600,
              backgroundColor: Color(0xAA000000), height: 1.35),
            textAlign: TextAlign.center, padding: EdgeInsets.fromLTRB(28, 0, 28, 56)))),
        Positioned.fill(child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            if (_controlsLocked) { setState(() => _controlsVisible = true); return; }
            if (_controlsVisible) { _controlsTimer?.cancel(); setState(() => _controlsVisible = false); }
            else { _showControls(); }
          },
          onDoubleTapDown: (d) {
            if (_controlsLocked) return;
            final width = MediaQuery.sizeOf(context).width;
            if (d.localPosition.dx < width * .35) _skip(-10);
            else if (d.localPosition.dx > width * .65) _skip(10);
            else _player.playOrPause();
            _showControls();
          },
          onDoubleTap: () {},
          onVerticalDragStart: _startVerticalGesture,
          onVerticalDragUpdate: _updateVerticalGesture,
          onVerticalDragEnd: _endVerticalGesture,
          onVerticalDragCancel: () { _gestureActive = false; if (mounted) setState(() => _gestureLabel = null); },
        )),
        if (_controlsVisible && !_controlsLocked) ...[
          const Positioned.fill(child: IgnorePointer(child: DecoratedBox(decoration: BoxDecoration(
            gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter,
              colors: [Color(0xAA000000), Colors.transparent, Colors.transparent, Color(0xCC000000)]))))),
          _playerOverlay(),
        ],
        if (_controlsVisible && _controlsLocked)
          Positioned(left: 16, top: 24, child: _control(Icons.lock_open, 'Unlock controls', () {
            setState(() { _controlsLocked = false; _controlsVisible = true; });
          })),
            if (_gestureLabel != null)
              Positioned(
                top: 0, bottom: 0,
                left: _gestureControlsBrightness ? 16 : null,
                right: _gestureControlsBrightness ? null : 16,
                child: IgnorePointer(child: Center(
                  child: Container(
                    width: 90, padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
                    decoration: BoxDecoration(color: const Color(0xDD171A23), borderRadius: BorderRadius.circular(18)),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Icon(_gestureControlsBrightness ? Icons.brightness_6 : Icons.volume_up,
                        color: Colors.white, size: 25),
                      const SizedBox(height: 8),
                      Text('${(_gestureLevel * 100).round()}%', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 8),
                      ClipRRect(borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(value: _gestureLevel, minHeight: 5,
                          color: accent, backgroundColor: Colors.white24)),
                    ]),
                  ),
                )),
              ),
            if (_buffering && _error == null)
              const Positioned.fill(child: IgnorePointer(child: Center(
                child: CircularProgressIndicator(color: accent)))),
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
    );
  }
}