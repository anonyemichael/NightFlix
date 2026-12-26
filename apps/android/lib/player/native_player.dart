// NightFlix native player: libmpv/FFmpeg playback with instant Watch startup,
// automatic small-size source selection & failover, parallel chunk streaming,
// and in-player Quality, Audio (Sub/Dub) and Subtitle switching.
import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../backend/api.dart';
import '../backend/source_selector.dart';
import 'playback_progress_queue.dart';

class NativePlayerPage extends StatefulWidget {
  final String? url;
  final String title;
  final String? subtitle;
  final String? progressId;
  final Map<String, String> httpHeaders;
  final String? streamId;
  final String? directStreamId;
  final String? backdropUrl;
  final List<SubtitleOption> externalSubtitles;
  final StreamRequest? streamRequest;
  final ApiRequest? apiRequest;

  const NativePlayerPage({
    super.key,
    required String this.url,
    required this.title,
    this.subtitle,
    this.progressId,
    this.httpHeaders = const {},
    this.streamId,
    this.directStreamId,
    this.backdropUrl,
    this.externalSubtitles = const [],
  })  : streamRequest = null,
        apiRequest = null;

  const NativePlayerPage.stream({
    super.key,
    required StreamRequest this.streamRequest,
    required ApiRequest this.apiRequest,
    this.subtitle,
    this.backdropUrl,
  })  : url = null,
        title = '',
        progressId = null,
        httpHeaders = const {},
        streamId = null,
        directStreamId = null,
        externalSubtitles = const [];

  static Future<void> open(
    BuildContext context, {
    required String url,
    required String title,
    String? subtitle,
    String? progressId,
    Map<String, String> httpHeaders = const {},
    String? streamId,
    String? directStreamId,
    String? backdropUrl,
    List<SubtitleOption> externalSubtitles = const [],
  }) {
    return Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => NativePlayerPage(
        url: url,
        title: title,
        subtitle: subtitle,
        progressId: progressId,
        httpHeaders: httpHeaders,
        streamId: streamId,
        directStreamId: directStreamId,
        backdropUrl: backdropUrl,
        externalSubtitles: externalSubtitles,
      ),
    ));
  }

  static Future<void> openStream(
    BuildContext context, {
    required StreamRequest streamRequest,
    required ApiRequest request,
    String? subtitle,
    String? backdropUrl,
  }) {
    return Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => NativePlayerPage.stream(
        streamRequest: streamRequest,
        apiRequest: request,
        subtitle: subtitle,
        backdropUrl: backdropUrl ?? streamRequest.poster,
      ),
    ));
  }

  @override
  State<NativePlayerPage> createState() => _NativePlayerPageState();
}

class _NativePlayerPageState extends State<NativePlayerPage> with WidgetsBindingObserver {
  static const accent = Color(0xFF8B6CFF);
  static const MethodChannel _playerChannel = MethodChannel('nightflix/player');
  static const int _maxAutoFailovers = 6;

  late final Player _player = Player(
    configuration: const PlayerConfiguration(
      bufferSize: 32 * 1024 * 1024, // 32 MB forward buffer to eliminate play-stop-play stalls
      title: 'NightFlix',
    ),
  );
  late VideoController _video = VideoController(_player);
  final List<StreamSubscription> _subs = [];

  // Active stream state
  bool get _isSmartStream => widget.streamRequest != null && widget.apiRequest != null;
  String get _displayTitle =>
      widget.streamRequest != null ? widget.streamRequest!.title : widget.title;

  String? _activeUrl;
  Map<String, String> _activeHeaders = const {};
  String? _activeStreamId;
  String? _activeDirectStreamId;
  StreamCandidate? _activeCandidate;
  ResolvedSources _resolved = const ResolvedSources(candidates: []);
  List<SubtitleOption> _externalSubtitles = [];
  String? _selectedExternalSubUrl;
  final Set<String> _failedCandidateIds = {};
  bool _manualSwitchInProgress = false;
  int _autoFailoverCount = 0;
  Duration? _pendingSeekAfterOpen;

  // Status / loading UI
  bool _buffering = true;
  bool _preparing = false;
  double? _statusProgress;
  String? _error;

  // Playback settings & timers
  double _speed = 1.0;
  BoxFit _videoFit = BoxFit.contain;
  int _openAttempt = 0;
  bool _softwareFallbackAttempted = false;
  bool _blackFrameFallbackTriggered = false;
  Timer? _startupTimer;
  Timer? _blackFrameTimer;
  Timer? _heartbeatTimer;
  Timer? _sleepTimer;
  int? _sleepMinutes;
  Duration _lastSavedPosition = Duration.zero;
  bool _savingProgress = false;
  Duration? _resumeOffer;

  // Gestures & chrome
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

  Completer<void>? _progressSaveDone;
  bool _playbackCompleted = false;
  bool _isDisposing = false;
  bool _disposeStarted = false;
  AppLifecycleState? _lastLifecycleState;
  final PlaybackProgressQueue _pendingSavePosition = PlaybackProgressQueue();

  bool get _canSeek => _player.state.duration > Duration.zero;

  String _formatPlayerError(String raw) {
    final lower = raw.toLowerCase();
    if (lower.contains('codec') || lower.contains('decoder')) {
      return 'This source uses a format the player could not decode.';
    }
    if (lower.contains('http') ||
        lower.contains('network') ||
        lower.contains('connection') ||
        lower.contains('timeout') ||
        lower.contains('socket')) {
      return 'The stream connection failed.';
    }
    return 'Could not open this media source.';
  }

  @override
  void initState() {
    super.initState();
    // Loading libmpv can block the first Flutter frame on Android. Initialize
    // it only when the user opens the player so the cinematic launch screen
    // can render and animate immediately.
    MediaKit.ensureInitialized();
    WidgetsBinding.instance.addObserver(this);
    _activeUrl = widget.url;
    _activeHeaders = Map<String, String>.from(widget.httpHeaders);
    _activeStreamId = widget.streamId;
    _activeDirectStreamId = widget.directStreamId;
    _externalSubtitles = List<SubtitleOption>.from(widget.externalSubtitles);

    if (Platform.isAndroid || Platform.isIOS) {
      unawaited(_loadScreenBrightness());
      unawaited(_loadDeviceVolume());
      _playerChannel.invokeMethod<void>('playerOrientation', {'mode': 'sensor'});
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    } else {
      // Desktop has no mobile brightness/orientation channel. Keep the same
      // mpv playback and smart source pipeline without invoking Android APIs.
      _deviceVolume = 1;
    }

    _wireStreams();
    _startHeartbeat();

    // Wait for first frame & VideoController texture readiness BEFORE opening media
    // so libmpv never decodes frames into an unmounted surface (black screen fix).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _isDisposing) return;
      if (_isSmartStream) {
        unawaited(_resolveAndPlay());
      } else if ((_activeUrl ?? '').isNotEmpty) {
        unawaited(_openMedia(_activeUrl!, headers: _activeHeaders));
      }
    });
  }

  void _wireStreams() {
    _subs.add(_player.stream.buffering.listen((b) {
      if (_isDisposing || _preparing) return;
      if (!b) _startupTimer?.cancel();
      if (mounted) setState(() => _buffering = b);
    }));

    _subs.add(_player.stream.playing.listen((playing) {
      if (_isDisposing) return;
      if (!playing) {
        _blackFrameTimer?.cancel();
        if (mounted && !_preparing) setState(() => _controlsVisible = true);
        _controlsTimer?.cancel();
        return;
      }
      _showControls();
      _startupTimer?.cancel();
      if (mounted && (_buffering || _error != null || _preparing)) {
        setState(() {
          _buffering = false;
          _preparing = false;
          _error = null;
        });
      }
      _scheduleBlackFrameWatchdog();
      _maybeApplyPendingSeek();
      _maybeOfferResume();
    }));

    _subs.add(_player.stream.duration.listen((duration) {
      if (_isDisposing || duration <= Duration.zero) return;
      _maybeApplyPendingSeek();
      _maybeOfferResume();
    }));

    _subs.add(_player.stream.width.listen((w) {
      if (_isDisposing || w == null || w <= 0) return;
      _blackFrameTimer?.cancel();
      _blackFrameFallbackTriggered = false;
    }));

    _subs.add(_player.stream.error.listen((e) {
      if (_isDisposing) return;
      // Ignore benign late warnings while frames are already playing.
      if (_player.state.playing && (_player.state.width ?? 0) > 0) {
        _startupTimer?.cancel();
        if (mounted && (_buffering || _error != null)) {
          setState(() {
            _buffering = false;
            _error = null;
          });
        }
        return;
      }
      if (_isRealCodecFailure(e) && !_softwareFallbackAttempted) {
        unawaited(_retryWithSoftwareDecoder());
        return;
      }
      _startupTimer?.cancel();
      if (_canAutoFailover) {
        unawaited(_tryFailover('Source failed — trying another…'));
        return;
      }
      if (mounted) {
        setState(() {
          _buffering = false;
          _preparing = false;
          _error = _formatPlayerError(e);
        });
      }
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
  }

  /// True ONLY for genuine hardware-decoder / video-output failures.
  /// Demux/buffer/network messages (e.g. "moov atom not found") must NOT
  /// tear down hardware decoding on a slow torrent.
  bool _isRealCodecFailure(String raw) {
    final value = raw.toLowerCase();
    const hints = [
      'failed to open codec',
      'could not find codec',
      'unsupported codec',
      'no decoder',
      'no decodable',
      'hwdec',
      'mediacodec',
      'error while decoding',
      'failed to initialize video output',
      'could not open codec',
    ];
    return hints.any(value.contains);
  }

  bool get _canAutoFailover =>
      _isSmartStream &&
      !_manualSwitchInProgress &&
      _autoFailoverCount < _maxAutoFailovers &&
      _nextCandidate() != null;

  StreamCandidate? _nextCandidate({bool requireNew = true}) {
    for (final c in _resolved.candidates) {
      if (requireNew && _failedCandidateIds.contains(c.id)) continue;
      if (_activeCandidate?.id == c.id) continue;
      return c;
    }
    return null;
  }

  void _scheduleBlackFrameWatchdog() {
    _blackFrameTimer?.cancel();
    _blackFrameTimer = Timer(const Duration(seconds: 6), () {
      if (!mounted || _isDisposing || !_player.state.playing) return;
      final w = _player.state.width ?? 0;
      final hasVideoTrack = _player.state.tracks.video.any((t) => t.id != 'no' && t.id != 'auto');
      if (w > 0 || !hasVideoTrack) return;
      if (!_softwareFallbackAttempted && !_blackFrameFallbackTriggered) {
        _blackFrameFallbackTriggered = true;
        unawaited(_retryWithSoftwareDecoder());
      } else if (_canAutoFailover) {
        unawaited(_tryFailover('Video failed to render — switching source…'));
      }
    });
  }

  Future<void> _retryWithSoftwareDecoder() async {
    if (!mounted || _isDisposing || _softwareFallbackAttempted) return;
    final url = _activeUrl;
    if (url == null || url.isEmpty) return;
    _softwareFallbackAttempted = true;
    final attempt = ++_openAttempt;
    _startupTimer?.cancel();
    _blackFrameTimer?.cancel();
    final resumeAt = _player.state.position;
    if (resumeAt > const Duration(seconds: 2)) {
      _pendingSeekAfterOpen = resumeAt;
    }
    setState(() {
      _error = null;
      _buffering = true;
    });
    _startupTimer = Timer(const Duration(seconds: 35), () {
      if (!mounted || attempt != _openAttempt || (!_buffering && !_preparing)) return;
      if (_canAutoFailover) {
        unawaited(_tryFailover('Decoder timed out — trying another source…'));
        return;
      }
      setState(() {
        _buffering = false;
        _preparing = false;
        _error = 'This source could not be decoded. Try another quality or source.';
      });
    });

    final previousVideo = _video;
    try {
      final replacement = VideoController(
        _player,
        configuration: const VideoControllerConfiguration(
          hwdec: 'no',
          enableHardwareAcceleration: false,
        ),
      );
      _video = replacement;
      if (mounted) setState(() {});
      // Dispose the previous platform output AFTER the widget rebuilds with ObjectKey(_video).
      WidgetsBinding.instance.addPostFrameCallback((_) {
        previousVideo.platform.future.then((output) {
          try {
            output.dispose();
          } catch (_) {}
        }).catchError((_) {});
      });
      await replacement.platform.future.timeout(const Duration(seconds: 12));
      if (!mounted || attempt != _openAttempt || _isDisposing) return;
      await _player.stop();
      await _player
          .open(Media(url, httpHeaders: _activeHeaders.isEmpty ? null : _activeHeaders))
          .timeout(const Duration(seconds: 35));
      if (!mounted || attempt != _openAttempt) return;
      _startupTimer?.cancel();
    } catch (_) {
      _startupTimer?.cancel();
      if (!mounted || attempt != _openAttempt) return;
      if (_canAutoFailover) {
        await _tryFailover('Decoding failed — trying another source…');
        return;
      }
      setState(() {
        _buffering = false;
        _preparing = false;
        _error = 'Could not decode this source even with software decoding.';
      });
    }
  }

  // ── Smart auto-selection & failover ──
  Future<void> _resolveAndPlay() async {
    final req = widget.streamRequest!;
    final api = widget.apiRequest!;
    if (!mounted || _isDisposing) return;
    setState(() {
      _error = null;
      _preparing = true;
      _buffering = true;
      _statusProgress = null;
    });
    try {
      final q = req.toQueryParams();
      final query = q.entries
          .map((e) => '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent('${e.value}')}')
          .join('&');
      final res = await api('/resolve_sources?$query').timeout(const Duration(seconds: 22));
      if (!mounted || _isDisposing) return;
      final candidates = asMaps(res['candidates']).map(StreamCandidate.fromJson).toList();
      final captions = asMaps(res['captions']).map(SubtitleOption.fromJson).toList();
      _resolved = ResolvedSources(candidates: candidates, captions: captions);
      _externalSubtitles = captions;
      if (candidates.isEmpty) {
        setState(() {
          _preparing = false;
          _buffering = false;
          _error = 'No playable sources were found for this title right now.';
        });
        return;
      }
      _failedCandidateIds.clear();
      _autoFailoverCount = 0;
      await _activateCandidate(candidates.first);
    } catch (_) {
      if (!mounted || _isDisposing) return;
      setState(() {
        _preparing = false;
        _buffering = false;
        _error = 'Could not find sources right now. Check your connection and retry.';
      });
    }
  }

  Future<void> _activateCandidate(StreamCandidate candidate, {Duration? seekTo}) async {
    if (!mounted || _isDisposing) return;
    final attempt = ++_openAttempt;
    _startupTimer?.cancel();
    _blackFrameTimer?.cancel();
    _softwareFallbackAttempted = false;
    _blackFrameFallbackTriggered = false;
    if (seekTo != null && seekTo > const Duration(seconds: 2)) {
      _pendingSeekAfterOpen = seekTo;
    }

    // Tear down any previous stream session before activating the new one.
    await _cancelActiveStreams();
    if (!mounted || _isDisposing || attempt != _openAttempt) return;

    _activeCandidate = candidate;
    // Merge external captions from candidate + resolved list.
    final mergedCaps = <SubtitleOption>[];
    final seenUrls = <String>{};
    for (final c in [...candidate.captions, ..._resolved.captions]) {
      if (c.url.isNotEmpty && seenUrls.add(c.url)) mergedCaps.add(c);
    }
    _externalSubtitles = mergedCaps;

    setState(() {
      _error = null;
      _preparing = true;
      _buffering = true;
      _statusProgress = null;
    });

    final api = widget.apiRequest!;

    if (candidate.isLocal) {
      await _openMedia(candidate.url, headers: const {}, attempt: attempt);
      return;
    }

    if (candidate.isDirect) {
      try {
        final prep = await api('/prepare_direct_stream', body: {
          'url': candidate.url,
          'headers': candidate.headers,
        }).timeout(const Duration(seconds: 15));
        if (!mounted || _isDisposing || attempt != _openAttempt) {
          final droppedId = str(prep['directStreamId']);
          if (droppedId.isNotEmpty) unawaited(_cancelDirectStreamId(droppedId));
          return;
        }
        final playUrl = str(prep['streamUrl']).isNotEmpty ? str(prep['streamUrl']) : candidate.url;
        final directId = str(prep['directStreamId']);
        _activeDirectStreamId = directId.isNotEmpty ? directId : null;
        final headers = prep['parallel'] == true
            ? const <String, String>{}
            : candidate.headers;
        setState(() {
          _buffering = true;
        });
        await _openMedia(playUrl, headers: headers, attempt: attempt);
        _autoSelectCaptionIfNeeded(candidate);
      } catch (_) {
        if (!mounted || _isDisposing || attempt != _openAttempt) return;
        await _tryFailover('Direct source unavailable — trying backup…');
      }
      return;
    }

    // Torrent candidate: call /prepare_stream ONCE, then poll lightweight /stream_status.
    try {
      var res = await api('/prepare_stream', body: {
        'magnet': candidate.url,
        'fileIdx': candidate.fileIdx,
        'name': widget.streamRequest?.title ?? widget.title,
      }).timeout(const Duration(seconds: 18));
      if (!mounted || _isDisposing || attempt != _openAttempt) {
        final sid = str(res['streamId']);
        if (sid.isNotEmpty) unawaited(_cancelTorrentStreamId(sid));
        return;
      }
      var sid = str(res['streamId']);
      if (sid.isNotEmpty) _activeStreamId = sid;

      final deadline = DateTime.now().add(const Duration(seconds: 65));
      var polls = 0;
      while (mounted && !_isDisposing && attempt == _openAttempt && res['status'] == 'buffering' && DateTime.now().isBefore(deadline)) {
        final pct = (res['progress'] as num?)?.toDouble();
        setState(() {
          _statusProgress = pct != null && pct > 0 ? (pct / 100.0).clamp(0.0, 0.99) : null;
        });
        await Future<void>.delayed(Duration(milliseconds: polls < 8 ? 550 : 900));
        if (!mounted || _isDisposing || attempt != _openAttempt) return;
        if (_activeStreamId != null && _activeStreamId!.isNotEmpty) {
          res = await api('/stream_status?streamId=${Uri.encodeQueryComponent(_activeStreamId!)}')
              .timeout(const Duration(seconds: 10));
        } else {
          res = await api('/prepare_stream', body: {
            'magnet': candidate.url,
            'fileIdx': candidate.fileIdx,
            'name': widget.streamRequest?.title ?? widget.title,
          }).timeout(const Duration(seconds: 12));
        }
        final updatedSid = str(res['streamId']);
        if (updatedSid.isNotEmpty) _activeStreamId = updatedSid;
        polls++;
      }

      if (!mounted || _isDisposing || attempt != _openAttempt) return;
      if (res['status'] == 'ready' && str(res['streamUrl']).isNotEmpty) {
        setState(() {
          _statusProgress = 1.0;
        });
        await _openMedia(str(res['streamUrl']), headers: const {}, attempt: attempt);
      } else {
        final reason = str(res['message']).isNotEmpty ? str(res['message']) : 'Source stalled';
        if (_canAutoFailover) {
          await _tryFailover('$reason — trying next source…');
        } else {
          setState(() {
            _preparing = false;
            _buffering = false;
            _error = reason;
          });
        }
      }
    } catch (_) {
      if (!mounted || _isDisposing || attempt != _openAttempt) return;
      if (_canAutoFailover) {
        await _tryFailover('Source timed out — trying another…');
      } else {
        setState(() {
          _preparing = false;
          _buffering = false;
          _error = 'Could not start playback. Try another source.';
        });
      }
    }
  }

  Future<void> _tryFailover(String reason) async {
    if (_manualSwitchInProgress || _isDisposing || !mounted) return;
    final current = _activeCandidate;
    if (current != null) _failedCandidateIds.add(current.id);
    final next = _nextCandidate();
    if (next == null || _autoFailoverCount >= _maxAutoFailovers) {
      setState(() {
        _preparing = false;
        _buffering = false;
        _error = 'Tried all available sources and none started cleanly.';
      });
      return;
    }
    _autoFailoverCount++;
    setState(() {
      _error = null;
      _preparing = true;
      _buffering = true;
      _statusProgress = null;
    });
    await _activateCandidate(next, seekTo: _player.state.position);
  }

  Future<void> _switchToCandidate(StreamCandidate candidate) async {
    if (_isDisposing || !mounted) return;
    _manualSwitchInProgress = true;
    final keepPos = _player.state.position;
    try {
      await _activateCandidate(candidate, seekTo: keepPos);
    } finally {
      _manualSwitchInProgress = false;
    }
  }

  void _autoSelectCaptionIfNeeded(StreamCandidate candidate) {
    if (_selectedExternalSubUrl != null || _externalSubtitles.isEmpty) return;
    if (candidate.audioBucket != 'Sub' && candidate.audioBucket != 'Original') return;
    final eng = _externalSubtitles.where((s) {
      final l = '${s.lang} ${s.label}'.toLowerCase();
      return l.contains('en') || l.contains('english');
    }).firstOrNull;
    if (eng != null) {
      _selectedExternalSubUrl = eng.url;
      unawaited(
        _player
            .setSubtitleTrack(SubtitleTrack.uri(eng.url, title: eng.label, language: eng.lang))
            .catchError((_) {}),
      );
    }
  }

  Future<void> _openMedia(String url, {Map<String, String> headers = const {}, int? attempt}) async {
    if (_isDisposing) return;
    final currentAttempt = attempt ?? ++_openAttempt;
    _activeUrl = url;
    _activeHeaders = Map<String, String>.from(headers);
    _playbackCompleted = false;
    _pendingSavePosition.clear();
    _startupTimer?.cancel();

    setState(() {
      _error = null;
      _buffering = true;
    });

    _startupTimer = Timer(const Duration(seconds: 35), () {
      if (!mounted || currentAttempt != _openAttempt || (!_buffering && !_preparing)) return;
      if (_canAutoFailover) {
        unawaited(_tryFailover('Stream took too long — trying another source…'));
        return;
      }
      setState(() {
        _buffering = false;
        _preparing = false;
        _error = 'The player did not begin playback within 35 seconds.';
      });
    });

    try {
      // Wait for VideoController's native platform surface to finish attaching
      // before opening media (prevents black screen on Android).
      await _video.platform.future.timeout(const Duration(seconds: 12));
      if (!mounted || _isDisposing || currentAttempt != _openAttempt) return;
      await _player.open(Media(url, httpHeaders: headers.isEmpty ? null : headers)).timeout(const Duration(seconds: 35));
      if (!mounted || _isDisposing || currentAttempt != _openAttempt) return;
      _startupTimer?.cancel();
      if (mounted) {
        setState(() => _preparing = false);
      }
      _maybeApplyPendingSeek();
      _maybeOfferResume();
    } on TimeoutException {
      _startupTimer?.cancel();
      if (!mounted || currentAttempt != _openAttempt) return;
      if (_canAutoFailover) {
        await _tryFailover('Timed out — trying another source…');
        return;
      }
      setState(() {
        _buffering = false;
        _preparing = false;
        _error = 'Playback took too long to initialise.';
      });
    } catch (e) {
      _startupTimer?.cancel();
      if (!mounted || currentAttempt != _openAttempt) return;
      if (_player.state.playing && (_player.state.width ?? 0) > 0) {
        setState(() {
          _buffering = false;
          _preparing = false;
          _error = null;
        });
        return;
      }
      final detail = e.toString().replaceFirst(RegExp(r'^Exception: '), '').trim();
      if (_isRealCodecFailure(detail) && !_softwareFallbackAttempted) {
        await _retryWithSoftwareDecoder();
        return;
      }
      if (_canAutoFailover) {
        await _tryFailover('Could not open source — trying backup…');
        return;
      }
      setState(() {
        _buffering = false;
        _preparing = false;
        _error = _formatPlayerError(detail);
      });
    }
  }

  void _maybeApplyPendingSeek() {
    final target = _pendingSeekAfterOpen;
    final duration = _player.state.duration;
    if (target == null || duration <= Duration.zero) return;
    _pendingSeekAfterOpen = null;
    final clamped = target > duration ? duration - const Duration(seconds: 2) : target;
    if (clamped > Duration.zero) {
      unawaited(_player.seek(clamped));
      _lastSavedPosition = clamped;
    }
  }

  void _startHeartbeat() {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = Timer.periodic(const Duration(minutes: 2), (_) {
      final sid = _activeStreamId;
      final api = widget.apiRequest;
      if (_isDisposing || sid == null || sid.isEmpty || api == null) return;
      unawaited(api('/stream_heartbeat', body: {'streamId': sid}).catchError((_) => <String, dynamic>{}));
    });
  }

  Future<void> _cancelTorrentStreamId(String id) async {
    final api = widget.apiRequest;
    if (api == null || id.isEmpty) return;
    try {
      await api('/cancel_stream', body: {'streamId': id}).timeout(const Duration(seconds: 5));
    } catch (_) {}
  }

  Future<void> _cancelDirectStreamId(String id) async {
    final api = widget.apiRequest;
    if (api == null || id.isEmpty) return;
    try {
      await api('/cancel_direct_stream', body: {'directStreamId': id}).timeout(const Duration(seconds: 5));
    } catch (_) {}
  }

  Future<void> _cancelActiveStreams() async {
    final sid = _activeStreamId;
    final did = _activeDirectStreamId;
    _activeStreamId = null;
    _activeDirectStreamId = null;
    await Future.wait([
      if (sid != null && sid.isNotEmpty) _cancelTorrentStreamId(sid),
      if (did != null && did.isNotEmpty) _cancelDirectStreamId(did),
    ]);
  }

  // ── Progress persistence ──
  int _stableUrlHash(String value) {
    var hash = 0x811c9dc5;
    for (final byte in utf8.encode(value)) {
      hash ^= byte;
      hash = (hash * 0x01000193) & 0xffffffff;
    }
    return hash;
  }

  String get _legacyProgressKey {
    final safeTitle = _displayTitle.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_');
    return 'nightflix_progress_${safeTitle}_${_stableUrlHash(_activeUrl ?? _displayTitle).toRadixString(36)}';
  }

  String get _progressKey {
    final explicit = widget.streamRequest?.effectiveProgressId ?? widget.progressId?.trim();
    final normalizedTitle = _displayTitle.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
    final identity = explicit?.isNotEmpty == true
        ? explicit!
        : normalizedTitle.isNotEmpty
            ? normalizedTitle
            : (_activeUrl ?? '');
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
        nextPosition = pending;
      }
    } catch (_) {
    } finally {
      _savingProgress = false;
      if (identical(_progressSaveDone, saveDone)) _progressSaveDone = null;
      if (!saveDone.isCompleted) saveDone.complete();
    }
  }

  Future<void> _clearProgress({bool completed = false}) async {
    _playbackCompleted = true;
    _pendingSavePosition.clear();
    try {
      await _progressSaveDone?.future;
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_progressKey);
      await prefs.remove(_legacyProgressKey);
      _lastSavedPosition = Duration.zero;
    } catch (_) {
    } finally {
      if (!completed) _playbackCompleted = false;
    }
  }

  bool _resumeChecked = false;
  Future<void> _maybeOfferResume() async {
    if (_resumeChecked || _pendingSeekAfterOpen != null) return;
    final duration = _player.state.duration;
    if (duration <= Duration.zero) return;
    _resumeChecked = true;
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
      if (saved >= duration - const Duration(seconds: 30)) {
        await _clearProgress();
        return;
      }
      // Non-blocking floating pill instead of a modal dialog over the player.
      setState(() => _resumeOffer = saved);
    } catch (_) {}
  }

  String _formatTime(Duration value) {
    String two(int n) => n.toString().padLeft(2, '0');
    final hours = value.inHours;
    final minutes = value.inMinutes.remainder(60);
    final seconds = value.inSeconds.remainder(60);
    return hours > 0 ? '${two(hours)}:${two(minutes)}:${two(seconds)}' : '${two(minutes)}:${two(seconds)}';
  }

  // ── Gestures ──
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
    if (_controlsLocked) return;
    _gestureActive = true;
    _controlsTimer?.cancel();
    final size = MediaQuery.sizeOf(context);
    _gestureControlsBrightness = details.globalPosition.dx < size.width / 2;
    _gestureStartGlobalY = details.globalPosition.dy;
    _gestureStartGlobalX = details.globalPosition.dx;
    _gestureStartValue = _gestureControlsBrightness ? _screenBrightness : _deviceVolume;
    _gestureHintTimer?.cancel();
  }

  void _updateVerticalGesture(DragUpdateDetails details) {
    if (!_gestureActive) return;
    final height = MediaQuery.sizeOf(context).height;
    final verticalDistance = details.globalPosition.dy - _gestureStartGlobalY;
    final horizontalDistance = details.globalPosition.dx - _gestureStartGlobalX;
    if (verticalDistance.abs() <= horizontalDistance.abs()) return;
    final delta = -verticalDistance / (height * 0.72);
    final value = (_gestureStartValue + delta).clamp(_gestureControlsBrightness ? 0.02 : 0.0, 1.0).toDouble();
    if (_gestureControlsBrightness) {
      _screenBrightness = value;
      if (Platform.isAndroid || Platform.isIOS) {
        _playerChannel.invokeMethod<void>('setBrightness', {'value': value});
      }
    } else {
      _deviceVolume = value;
      if (Platform.isAndroid || Platform.isIOS) {
        _playerChannel.invokeMethod<void>('setVolume', {'value': value}).catchError((Object _) {});
      } else {
        _player.setVolume(value * 100);
      }
    }
    if (mounted) {
      setState(() {
        _gestureLevel = value;
        _gestureLabel = _gestureControlsBrightness
            ? 'Brightness ${(value * 100).round()}%'
            : 'Volume ${(value * 100).round()}%';
      });
    }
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

  // ── Lifecycle ──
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
  }

  Future<void> _disposePlayerSafely() async {
    if (_disposeStarted) return;
    _disposeStarted = true;
    try {
      await _saveProgress(_player.state.position);
      await _progressSaveDone?.future;
    } catch (_) {}
    for (final subscription in _subs) {
      try {
        await subscription.cancel();
      } catch (_) {}
    }
    // Always stop the active stream backend job when the player closes.
    try {
      await _cancelActiveStreams();
    } catch (_) {}
    try {
      await _player.dispose();
    } catch (_) {}
    if (Platform.isAndroid || Platform.isIOS) try {
      await _playerChannel.invokeMethod<void>('restoreBrightness');
    } catch (_) {}
    if (Platform.isAndroid || Platform.isIOS) try {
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
    _blackFrameTimer?.cancel();
    _heartbeatTimer?.cancel();
    _sleepTimer?.cancel();
    _controlsTimer?.cancel();
    _gestureHintTimer?.cancel();
    _openAttempt++;
    _disposePlayerSafely();
    super.dispose();
  }

  // ── Track & source sheets ──
  String _trackName(dynamic track, int index, String kind) {
    final title = (track.title ?? '').toString().trim();
    final language = (track.language ?? '').toString().trim();
    final codec = (track.codec ?? '').toString().trim();
    final label = title.isNotEmpty ? title : language.isNotEmpty ? language.toUpperCase() : '$kind ${index + 1}';
    return codec.isNotEmpty ? '$label • $codec' : label;
  }

  Future<void> _chooseQuality() async {
    final options = _resolved.qualityOptions(preferredAudio: _activeCandidate?.audioBucket);
    final videoTracks = _player.state.tracks.video;
    if (!mounted) return;
    await _glassSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .8),
      builder: (sheetContext) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 24),
          children: [
            const Text('QUALITY',
                style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w900, letterSpacing: 1)),
            const SizedBox(height: 10),
            if (options.isNotEmpty)
              for (final opt in options)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    _activeCandidate?.quality == opt.quality
                        ? Icons.radio_button_checked
                        : Icons.radio_button_off,
                    color: _activeCandidate?.quality == opt.quality ? accent : Colors.white54,
                  ),
                  title: Text(
                    opt.displayQuality,
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
                  ),
                  subtitle: Text(
                    [
                      opt.sourceTag,
                      if (opt.sizeLabel.isNotEmpty) opt.sizeLabel,
                      if (opt.isTorrent && opt.seeds > 0) '${opt.seeds} seeds',
                    ].join(' • '),
                    style: const TextStyle(color: Colors.white54, fontSize: 12),
                  ),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    if (_activeCandidate?.id != opt.id) {
                      unawaited(_switchToCandidate(opt));
                    }
                  },
                ),
            if (options.isEmpty && videoTracks.isNotEmpty) ...[
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.auto_awesome, color: Colors.white70),
                title: const Text('Automatic selection', style: TextStyle(color: Colors.white)),
                onTap: () async {
                  await _player.setVideoTrack(VideoTrack.auto());
                  if (sheetContext.mounted) Navigator.pop(sheetContext);
                },
              ),
              for (var i = 0; i < videoTracks.length; i++)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    _player.state.track.video.id == videoTracks[i].id
                        ? Icons.radio_button_checked
                        : Icons.radio_button_off,
                    color: _player.state.track.video.id == videoTracks[i].id ? accent : Colors.white54,
                  ),
                  title: Text(_trackName(videoTracks[i], i, 'Video'), style: const TextStyle(color: Colors.white)),
                  onTap: () async {
                    await _player.setVideoTrack(videoTracks[i]);
                    if (sheetContext.mounted) Navigator.pop(sheetContext);
                  },
                ),
            ],
            if (options.isEmpty && videoTracks.isEmpty)
              const Text('No alternate quality options available for this media.',
                  style: TextStyle(color: Colors.white70)),
          ],
        ),
      ),
    );
  }

  Future<void> _chooseAudio() async {
    final tracks = _player.state.tracks.audio;
    final audioSources = _resolved.audioOptions(preferredQuality: _activeCandidate?.quality);
    if (!mounted) return;
    await _glassSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .85),
      builder: (sheetContext) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 24),
          children: [
            const Text('AUDIO & SUB / DUB',
                style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w900, letterSpacing: 1)),
            const SizedBox(height: 12),
            if (audioSources.length > 1) ...[
              const Text('SOURCE AUDIO',
                  style: TextStyle(color: Colors.white54, fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 1)),
              const SizedBox(height: 4),
              for (final opt in audioSources)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    _activeCandidate?.id == opt.id ||
                            (_activeCandidate?.audioBucket == opt.audioBucket &&
                                _activeCandidate?.lang == opt.lang)
                        ? Icons.radio_button_checked
                        : Icons.radio_button_off,
                    color: _activeCandidate?.audioBucket == opt.audioBucket &&
                            _activeCandidate?.lang == opt.lang
                        ? accent
                        : Colors.white54,
                  ),
                  title: Text(opt.audioLabel, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                  subtitle: Text(
                    '${opt.displayQuality} • ${opt.sourceTag}${opt.sizeLabel.isNotEmpty ? ' • ${opt.sizeLabel}' : ''}',
                    style: const TextStyle(color: Colors.white54, fontSize: 12),
                  ),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    if (_activeCandidate?.id != opt.id) {
                      unawaited(_switchToCandidate(opt));
                    }
                  },
                ),
              const Divider(color: Colors.white12, height: 22),
            ],
            const Text('FILE TRACKS',
                style: TextStyle(color: Colors.white54, fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 1)),
            const SizedBox(height: 4),
            if (tracks.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Text('No embedded audio track info yet.', style: TextStyle(color: Colors.white70)),
              ),
            for (var i = 0; i < tracks.length; i++)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  _player.state.track.audio.id == tracks[i].id
                      ? Icons.radio_button_checked
                      : Icons.radio_button_off,
                  color: _player.state.track.audio.id == tracks[i].id ? accent : Colors.white54,
                ),
                title: Text(_trackName(tracks[i], i, 'Audio'), style: const TextStyle(color: Colors.white)),
                subtitle: tracks[i].language == null
                    ? null
                    : Text('Language: ${tracks[i].language}',
                        style: const TextStyle(color: Colors.white54, fontSize: 11)),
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
          ],
        ),
      ),
    );
  }

  Future<void> _chooseSubtitles() async {
    final tracks = _player.state.tracks.subtitle;
    if (!mounted) return;
    await _glassSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .85),
      builder: (sheetContext) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 24),
          children: [
            const Text('SUBTITLES',
                style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w900, letterSpacing: 1)),
            const SizedBox(height: 12),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                _player.state.track.subtitle.id == 'no' && _selectedExternalSubUrl == null
                    ? Icons.radio_button_checked
                    : Icons.closed_caption_disabled,
                color: _player.state.track.subtitle.id == 'no' && _selectedExternalSubUrl == null
                    ? accent
                    : Colors.white70,
              ),
              title: const Text('Off', style: TextStyle(color: Colors.white)),
              onTap: () async {
                _selectedExternalSubUrl = null;
                await _player.setSubtitleTrack(SubtitleTrack.no());
                if (sheetContext.mounted) Navigator.pop(sheetContext);
              },
            ),
            if (_externalSubtitles.isNotEmpty) ...[
              const SizedBox(height: 6),
              const Text('CAPTIONS',
                  style: TextStyle(color: Colors.white54, fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 1)),
              for (final cap in _externalSubtitles)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    _selectedExternalSubUrl == cap.url ? Icons.radio_button_checked : Icons.subtitles_outlined,
                    color: _selectedExternalSubUrl == cap.url ? accent : Colors.white54,
                  ),
                  title: Text(cap.label, style: const TextStyle(color: Colors.white)),
                  subtitle: cap.lang.isEmpty
                      ? null
                      : Text(cap.lang.toUpperCase(), style: const TextStyle(color: Colors.white54, fontSize: 11)),
                  onTap: () async {
                    _selectedExternalSubUrl = cap.url;
                    try {
                      await _player.setSubtitleTrack(
                        SubtitleTrack.uri(cap.url, title: cap.label, language: cap.lang),
                      );
                    } catch (_) {}
                    if (sheetContext.mounted) Navigator.pop(sheetContext);
                  },
                ),
            ],
            if (tracks.isNotEmpty) ...[
              const SizedBox(height: 6),
              const Text('EMBEDDED',
                  style: TextStyle(color: Colors.white54, fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 1)),
              for (var i = 0; i < tracks.length; i++)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    _selectedExternalSubUrl == null && _player.state.track.subtitle.id == tracks[i].id
                        ? Icons.radio_button_checked
                        : Icons.radio_button_off,
                    color: _selectedExternalSubUrl == null && _player.state.track.subtitle.id == tracks[i].id
                        ? accent
                        : Colors.white54,
                  ),
                  title: Text(_trackName(tracks[i], i, 'Subtitle'), style: const TextStyle(color: Colors.white)),
                  subtitle: tracks[i].language == null
                      ? null
                      : Text('Language: ${tracks[i].language}',
                          style: const TextStyle(color: Colors.white54, fontSize: 11)),
                  onTap: () async {
                    _selectedExternalSubUrl = null;
                    await _player.setSubtitleTrack(tracks[i]);
                    if (sheetContext.mounted) Navigator.pop(sheetContext);
                  },
                ),
            ],
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.auto_awesome, color: Colors.white70),
              title: const Text('Automatic selection', style: TextStyle(color: Colors.white)),
              onTap: () async {
                _selectedExternalSubUrl = null;
                await _player.setSubtitleTrack(SubtitleTrack.auto());
                if (sheetContext.mounted) Navigator.pop(sheetContext);
              },
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.link, color: Colors.white70),
              title: const Text('Load subtitle from URL', style: TextStyle(color: Colors.white)),
              onTap: () {
                Navigator.pop(sheetContext);
                _loadExternalSubtitle();
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _chooseManualSource() async {
    if (_resolved.isEmpty || !mounted) return;
    await _glassSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .82),
      builder: (sheetContext) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 24),
          children: [
            const Text('ALL SOURCES',
                style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w900, letterSpacing: 1)),
            const SizedBox(height: 10),
            for (final c in _resolved.candidates.take(25))
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  _activeCandidate?.id == c.id ? Icons.radio_button_checked : Icons.play_circle_outline_rounded,
                  color: _activeCandidate?.id == c.id ? accent : Colors.white54,
                ),
                title: Text(
                  '${c.displayQuality} • ${c.audioLabel} • ${c.sourceTag}',
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
                ),
                subtitle: Text(
                  [
                    if (c.sizeLabel.isNotEmpty) c.sizeLabel,
                    if (c.isTorrent) '${c.seeds} seeds',
                    c.title,
                  ].join(' • '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white54, fontSize: 11),
                ),
                onTap: () {
                  Navigator.pop(sheetContext);
                  unawaited(_switchToCandidate(c));
                },
              ),
          ],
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
      _selectedExternalSubUrl = uri.toString();
      await _player.setSubtitleTrack(SubtitleTrack.uri(uri.toString(), title: 'External subtitle'));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not load subtitle: $e')));
    }
  }

  Future<void> _chooseSpeed() async {
    const speeds = [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0];
    await _glassSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .85),
      builder: (sheetContext) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text('PLAYBACK SPEED', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900)),
          ),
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
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(18, 12, 18, 22), children: [
          const Text('SLEEP TIMER',
              style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w900, letterSpacing: 1)),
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

  Future<T?> _glassSheet<T>({
    required BuildContext context,
    required Widget Function(BuildContext) builder,
    bool showDragHandle = false,
    bool isScrollControlled = false,
    BoxConstraints? constraints,
  }) =>
      showModalBottomSheet<T>(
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
                if (showDragHandle)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Container(
                      width: 38,
                      height: 4,
                      decoration: BoxDecoration(color: Colors.white54, borderRadius: BorderRadius.circular(4)),
                    ),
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
      if (mounted && _player.state.playing && !_preparing) {
        setState(() => _controlsVisible = false);
      }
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

  // Clean borderless icon button with subtle contrast shadow (no clunky bubbles).
  Widget _iconBtn(IconData icon, String label, VoidCallback action, {double size = 24}) => IconButton(
        tooltip: label,
        onPressed: () {
          action();
          _showControls();
        },
        icon: Icon(
          icon,
          color: Colors.white,
          size: size,
          shadows: const [Shadow(color: Colors.black54, blurRadius: 8)],
        ),
        style: IconButton.styleFrom(
          foregroundColor: Colors.white,
          highlightColor: Colors.white.withValues(alpha: .14),
          minimumSize: const Size(44, 44),
        ),
      );

  Widget _quickAction(IconData icon, String label, VoidCallback action, {bool active = false}) => InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () {
          action();
          _showControls();
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                color: active ? accent : Colors.white.withValues(alpha: .92),
                size: 21,
                shadows: const [Shadow(color: Colors.black54, blurRadius: 6)],
              ),
              const SizedBox(height: 3),
              Text(
                label,
                style: TextStyle(
                  color: active ? Colors.white : Colors.white70,
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                  letterSpacing: .2,
                  shadows: const [Shadow(color: Colors.black54, blurRadius: 4)],
                ),
              ),
            ],
          ),
        ),
      );

  Widget _control(IconData icon, String label, VoidCallback action) => _iconBtn(icon, label, action);

  Widget _qualityBadge(String label, VoidCallback onTap) => Material(
        color: Colors.white.withValues(alpha: .14),
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () {
            onTap();
            _showControls();
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Text(
                label,
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                  fontSize: 12,
                  letterSpacing: .2,
                ),
              ),
              const SizedBox(width: 2),
              const Icon(Icons.keyboard_arrow_down_rounded, color: Colors.white70, size: 15),
            ]),
          ),
        ),
      );

  Widget _playerOverlay() {
    final activeQuality = _activeCandidate?.displayQuality ?? 'Auto';
    final subId = _player.state.track.subtitle.id.trim().toLowerCase();
    final hasSubs = !_preparing &&
        (_selectedExternalSubUrl != null || (subId.isNotEmpty && subId != 'no' && subId != 'auto'));
    final isLandscape = MediaQuery.sizeOf(context).width > MediaQuery.sizeOf(context).height;
    return Positioned.fill(
      child: SafeArea(
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: isLandscape ? 20 : 12, vertical: 8),
          child: Column(children: [
            // ── Top bar ──
            Row(children: [
              _iconBtn(Icons.arrow_back_ios_new_rounded, 'Back', () => Navigator.of(context).maybePop(), size: 20),
              const SizedBox(width: 4),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(
                    _displayTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                      fontSize: 16.5,
                      letterSpacing: -.15,
                      shadows: [Shadow(color: Colors.black54, blurRadius: 8)],
                    ),
                  ),
                  if (widget.subtitle != null && widget.subtitle!.isNotEmpty)
                    Text(
                      widget.subtitle!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white70, fontSize: 11.5, fontWeight: FontWeight.w500),
                    ),
                ]),
              ),
              if (!_preparing) ...[
                _qualityBadge(activeQuality, _chooseQuality),
                const SizedBox(width: 2),
                _iconBtn(
                  _autoRotate ? Icons.screen_rotation_rounded : Icons.screen_lock_landscape_rounded,
                  _autoRotate ? 'Lock landscape' : 'Auto rotate',
                  _toggleRotation,
                  size: 21,
                ),
                _iconBtn(
                  _videoFit == BoxFit.contain ? Icons.fullscreen_rounded : Icons.fit_screen_rounded,
                  'Aspect ratio',
                  () => setState(() => _videoFit = _videoFit == BoxFit.contain ? BoxFit.cover : BoxFit.contain),
                  size: 24,
                ),
              ],
            ]),

            const Spacer(),

            // ── Center transport (only when media is ready) ──
            if (!_preparing)
              Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                Material(
                  color: Colors.black.withValues(alpha: .28),
                  shape: const CircleBorder(),
                  child: _iconBtn(Icons.replay_10_rounded, 'Back 10 seconds', () => _skip(-10), size: 32),
                ),
                const SizedBox(width: 30),
                StreamBuilder<bool>(
                  stream: _player.stream.playing,
                  initialData: _player.state.playing,
                  builder: (context, snap) {
                    final playing = snap.data == true;
                    return Material(
                      color: Colors.white.withValues(alpha: .18),
                      shape: CircleBorder(
                        side: BorderSide(color: Colors.white.withValues(alpha: .38), width: 1.3),
                      ),
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: () {
                          _player.playOrPause();
                          _showControls();
                        },
                        child: SizedBox(
                          width: 68,
                          height: 68,
                          child: Icon(
                            playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                            color: Colors.white,
                            size: 40,
                          ),
                        ),
                      ),
                    );
                  },
                ),
                const SizedBox(width: 30),
                Material(
                  color: Colors.black.withValues(alpha: .28),
                  shape: const CircleBorder(),
                  child: _iconBtn(Icons.forward_10_rounded, 'Forward 10 seconds', () => _skip(10), size: 32),
                ),
              ]),

            const Spacer(),

            // ── Hide dead scrubber & buttons while preparing ──
            if (!_preparing) ...[
              // ── Scrubber with buffered progress bar + tabular timestamps ──
              StreamBuilder<Duration>(
                stream: _player.stream.position,
                initialData: _player.state.position,
                builder: (context, snap) {
                  final duration = _player.state.duration;
                  final buffered = _player.state.buffer;
                  final pos = _dragValue != null
                      ? Duration(milliseconds: _dragValue!.round())
                      : (snap.data ?? Duration.zero);
                  final max = duration.inMilliseconds.toDouble();
                  final value = (_dragValue ?? pos.inMilliseconds.toDouble()).clamp(0.0, max > 0 ? max : 1.0).toDouble();
                  final bufFrac = max > 0 ? (buffered.inMilliseconds / max).clamp(0.0, 1.0) : 0.0;
                  return Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Column(children: [
                      SizedBox(
                        height: 28,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            // Buffered track underlay
                            Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 14),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(2),
                                child: SizedBox(
                                  height: 3.2,
                                  width: double.infinity,
                                  child: Stack(children: [
                                    const ColoredBox(color: Color(0x36FFFFFF)),
                                    FractionallySizedBox(
                                      widthFactor: bufFrac,
                                      child: const ColoredBox(color: Color(0x66FFFFFF)),
                                    ),
                                  ]),
                                ),
                              ),
                            ),
                            SliderTheme(
                              data: SliderTheme.of(context).copyWith(
                                trackHeight: 3.2,
                                activeTrackColor: accent,
                                inactiveTrackColor: Colors.transparent,
                                thumbColor: Colors.white,
                                overlayColor: accent.withValues(alpha: .22),
                                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6.5),
                                overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
                              ),
                              child: Slider(
                                value: value,
                                max: max > 0 ? max : 1,
                                onChanged: max <= 0
                                    ? null
                                    : (v) {
                                        _controlsTimer?.cancel();
                                        setState(() => _dragValue = v);
                                      },
                                onChangeEnd: max <= 0
                                    ? null
                                    : (v) {
                                        _player.seek(Duration(milliseconds: v.round()));
                                        setState(() => _dragValue = null);
                                        _showControls();
                                      },
                              ),
                            ),
                          ],
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              _formatTime(pos),
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                            Text(
                              _formatTime(duration),
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ]),
                  );
                },
              ),

              const SizedBox(height: 8),

              // ── Clean 5-item quick-action strip ──
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  _quickAction(Icons.audiotrack_rounded, 'Audio', _chooseAudio),
                  _quickAction(Icons.subtitles_outlined, 'Subtitles', _chooseSubtitles, active: hasSubs),
                  _quickAction(Icons.speed_rounded, _speed == 1.0 ? 'Speed' : '${_speed}x', _chooseSpeed,
                      active: _speed != 1.0),
                  _quickAction(Icons.lock_outline_rounded, 'Lock', () {
                    setState(() {
                      _controlsLocked = true;
                      _controlsVisible = false;
                    });
                  }),
                  _quickAction(Icons.tune_rounded, 'More', _playerSettings),
                ],
              ),
            ],
          ]),
        ),
      ),
    );
  }

  void _playerSettings() {
    _glassSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          ListTile(
            leading: const Icon(Icons.high_quality_rounded),
            title: const Text('Quality'),
            subtitle: Text(_activeCandidate?.displayQuality ?? 'Auto'),
            onTap: () {
              Navigator.pop(ctx);
              _chooseQuality();
            },
          ),
          ListTile(
            leading: const Icon(Icons.audiotrack),
            title: const Text('Audio & Sub / Dub'),
            onTap: () {
              Navigator.pop(ctx);
              _chooseAudio();
            },
          ),
          ListTile(
            leading: const Icon(Icons.subtitles),
            title: const Text('Subtitles'),
            onTap: () {
              Navigator.pop(ctx);
              _chooseSubtitles();
            },
          ),
          if (_resolved.candidates.length > 1)
            ListTile(
              leading: const Icon(Icons.swap_horiz_rounded),
              title: const Text('Switch source'),
              onTap: () {
                Navigator.pop(ctx);
                _chooseManualSource();
              },
            ),
          ListTile(
            leading: const Icon(Icons.fit_screen),
            title: Text(_videoFit == BoxFit.contain ? 'Fill screen' : 'Fit video'),
            onTap: () {
              Navigator.pop(ctx);
              setState(() => _videoFit = _videoFit == BoxFit.contain ? BoxFit.cover : BoxFit.contain);
            },
          ),
          ListTile(
            leading: const Icon(Icons.speed),
            title: const Text('Playback speed'),
            subtitle: Text('${_speed}x'),
            onTap: () {
              Navigator.pop(ctx);
              _chooseSpeed();
            },
          ),
          ListTile(
            leading: const Icon(Icons.bedtime),
            title: const Text('Sleep timer'),
            onTap: () {
              Navigator.pop(ctx);
              _chooseSleepTimer();
            },
          ),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final showLoading = (_preparing || _buffering) && _error == null;
    final desktop = MediaQuery.sizeOf(context).width >= 900;
    return Scaffold(
      backgroundColor: const Color(0xFF090A0F),
      body: desktop ? Row(children: [
        Expanded(child: _buildPlayerStage(showLoading)),
        Container(width: 300, color: const Color(0xFF11131B),
          padding: const EdgeInsets.fromLTRB(22, 28, 22, 20),
          child: SafeArea(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('NIGHTFLIX  /  NOW PLAYING', style: TextStyle(color: accent, fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 1.8)),
            const SizedBox(height: 22),
            Text(_displayTitle, maxLines: 3, overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white, fontSize: 23, height: 1.2, fontWeight: FontWeight.w800)),
            if ((widget.subtitle ?? '').isNotEmpty) ...[const SizedBox(height: 8), Text(widget.subtitle!, style: const TextStyle(color: Colors.white60,fontSize:13))],
            const SizedBox(height: 24),
            _desktopInfo('SOURCE', _activeCandidate?.sourceTag ?? (_activeUrl == null ? 'Finding best source…' : 'Direct stream')),
            const SizedBox(height: 18), _desktopInfo('QUALITY', _activeCandidate?.displayQuality ?? 'Auto'),
            const SizedBox(height: 18), _desktopInfo('PLAYBACK', _buffering ? 'Buffering' : _preparing ? 'Connecting' : 'Ready'),
            const Spacer(),
            SizedBox(width: double.infinity, child: OutlinedButton.icon(onPressed: _chooseManualSource,
              icon: const Icon(Icons.swap_horiz_rounded), label: const Text('Change source'))),
            const SizedBox(height: 10),
            SizedBox(width: double.infinity, child: TextButton.icon(onPressed: () => Navigator.of(context).maybePop(),
              icon: const Icon(Icons.arrow_back_rounded), label: const Text('Back to NightFlix'))),
          ]))),
      ]) : _buildPlayerStage(showLoading),
    );
  }

  Widget _desktopInfo(String label, String value) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Text(label, style: const TextStyle(color: Colors.white38,fontSize:10,fontWeight:FontWeight.w800,letterSpacing:1.4)),
    const SizedBox(height:5), Text(value, maxLines:2, overflow:TextOverflow.ellipsis,
      style: const TextStyle(color:Colors.white,fontSize:14,fontWeight:FontWeight.w600)),
  ]);

  Widget _buildPlayerStage(bool showLoading) {
    return Stack(children: [
        Positioned.fill(
          child: Video(
            key: ObjectKey(_video),
            controller: _video,
            fit: _videoFit,
            controls: NoVideoControls,
            subtitleViewConfiguration: const SubtitleViewConfiguration(
              style: TextStyle(
                color: Colors.white,
                fontSize: 19,
                fontWeight: FontWeight.w600,
                backgroundColor: Color(0x99000000),
                height: 1.32,
              ),
              textAlign: TextAlign.center,
              padding: EdgeInsets.fromLTRB(24, 0, 24, 48),
            ),
          ),
        ),
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              if (_controlsLocked) {
                setState(() => _controlsVisible = true);
                return;
              }
              if (_controlsVisible) {
                _controlsTimer?.cancel();
                setState(() => _controlsVisible = false);
              } else {
                _showControls();
              }
            },
            onDoubleTapDown: (d) {
              if (_controlsLocked) return;
              final width = MediaQuery.sizeOf(context).width;
              if (d.localPosition.dx < width * .35) {
                _skip(-10);
              } else if (d.localPosition.dx > width * .65) {
                _skip(10);
              } else {
                _player.playOrPause();
              }
              _showControls();
            },
            onDoubleTap: () {},
            onVerticalDragStart: _startVerticalGesture,
            onVerticalDragUpdate: _updateVerticalGesture,
            onVerticalDragEnd: _endVerticalGesture,
            onVerticalDragCancel: () {
              _gestureActive = false;
              if (mounted) setState(() => _gestureLabel = null);
            },
          ),
        ),
        Positioned.fill(
          child: IgnorePointer(
            ignoring: !(_controlsVisible && !_controlsLocked),
            child: AnimatedOpacity(
              opacity: _controlsVisible && !_controlsLocked ? 1.0 : 0.0,
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              child: Stack(children: [
                const Positioned.fill(
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Color(0xB8000000), Colors.transparent, Colors.transparent, Color(0xD8000000)],
                          stops: [0.0, 0.24, 0.62, 1.0],
                        ),
                      ),
                    ),
                  ),
                ),
                _playerOverlay(),
              ]),
            ),
          ),
        ),
        if (_controlsVisible && _controlsLocked)
          Positioned(
            left: 16,
            top: 24,
            child: _control(Icons.lock_open, 'Unlock controls', () {
              setState(() {
                _controlsLocked = false;
                _controlsVisible = true;
              });
            }),
          ),
        if (_gestureLabel != null)
          Positioned(
            top: 0,
            bottom: 0,
            left: _gestureControlsBrightness ? 16 : null,
            right: _gestureControlsBrightness ? null : 16,
            child: IgnorePointer(
              child: Center(
                child: Container(
                  width: 90,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
                  decoration: BoxDecoration(color: const Color(0xDD171A23), borderRadius: BorderRadius.circular(18)),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Icon(_gestureControlsBrightness ? Icons.brightness_6 : Icons.volume_up,
                        color: Colors.white, size: 25),
                    const SizedBox(height: 8),
                    Text('${(_gestureLevel * 100).round()}%',
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: _gestureLevel,
                        minHeight: 5,
                        color: accent,
                        backgroundColor: Colors.white24,
                      ),
                    ),
                  ]),
                ),
              ),
            ),
          ),
        if (showLoading && _preparing && (widget.backdropUrl ?? widget.streamRequest?.poster ?? '').isNotEmpty)
          Positioned.fill(
            child: IgnorePointer(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ImageFiltered(
                    imageFilter: ui.ImageFilter.blur(sigmaX: 28, sigmaY: 28),
                    child: Image.network(
                      widget.backdropUrl ?? widget.streamRequest!.poster!,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => const SizedBox.shrink(),
                    ),
                  ),
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Color(0xA607080D), Color(0x8807080D), Color(0xCC07080D)],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        if (showLoading)
          Positioned.fill(
            child: IgnorePointer(
              child: Center(
                child: Container(
                  width: 64,
                  height: 64,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: _preparing ? const Color(0x9912121C) : Colors.transparent,
                    shape: BoxShape.circle,
                    border: _preparing ? Border.all(color: Colors.white.withValues(alpha: .14)) : null,
                  ),
                  child: CircularProgressIndicator(
                    value: _preparing ? _statusProgress : null,
                    color: accent,
                    strokeWidth: 3.2,
                    strokeCap: StrokeCap.round,
                    backgroundColor: Colors.white.withValues(alpha: .18),
                  ),
                ),
              ),
            ),
          ),
        if (_resumeOffer != null && !_preparing && _error == null)
          Positioned(
            bottom: 72,
            left: 0,
            right: 0,
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  color: const Color(0xE6211B35),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: Colors.white24),
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Text(
                    'Resume from ${_formatTime(_resumeOffer!)}?',
                    style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: accent,
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 0),
                      minimumSize: const Size(0, 32),
                    ),
                    onPressed: () {
                      final target = _resumeOffer!;
                      setState(() => _resumeOffer = null);
                      _lastSavedPosition = target;
                      unawaited(_player.seek(target));
                    },
                    child: const Text('Resume'),
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.close_rounded, color: Colors.white70, size: 18),
                    onPressed: () {
                      setState(() => _resumeOffer = null);
                      unawaited(_clearProgress());
                    },
                  ),
                ]),
              ),
            ),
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
                    Text(
                      _error!,
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white70, height: 1.4),
                    ),
                    const SizedBox(height: 20),
                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        if (_resolved.candidates.length > 1)
                          OutlinedButton(
                            onPressed: _chooseManualSource,
                            child: const Text('Pick source'),
                          ),
                        OutlinedButton(
                          onPressed: () => Navigator.of(context).maybePop(),
                          child: const Text('Close'),
                        ),
                        FilledButton.icon(
                          onPressed: () {
                            if (_isSmartStream) {
                              unawaited(_resolveAndPlay());
                            } else if ((_activeUrl ?? '').isNotEmpty) {
                              unawaited(_openMedia(_activeUrl!, headers: _activeHeaders));
                            }
                          },
                          icon: const Icon(Icons.refresh_rounded),
                          label: const Text('Retry'),
                        ),
                      ],
                    ),
                  ]),
                ),
              ),
            ),
          ),
      ]),
    );
  }
}
