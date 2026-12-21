import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

import 'package:movie_download_engine/movie_download_engine.dart';

class _DirectTask {
  final String id;
  final String name;
  final String url;
  final File target;
  final String engineName;
  final Map<String, String> headers;
  final DateTime addedAt;
  HttpRangeDownloadEngine? httpEngine;
  HlsStreamDownloadEngine? hlsEngine;
  DownloadJob? job;
  DownloadProgress? httpProgress;
  HlsStreamProgress? hlsProgress;
  DownloadStatus status = DownloadStatus.idle;
  String? error;
  Future<void>? running;

  _DirectTask({required this.id, required this.name, required this.url, required this.target, required this.engineName, this.headers = const {}, DateTime? addedAt}) : addedAt = addedAt ?? DateTime.now();
}

/// Coordinates the existing HTTP range and HLS download engines for direct,
/// user/provider-supplied URLs. It deliberately does not discover media sources.
class DirectTransferManager {
  final Map<String, _DirectTask> _tasks = {};
  final Future<void> Function(Map<String, dynamic> event)? onTaskChanged;

  Future<void> _notify(_DirectTask task) async {
    final callback = onTaskChanged;
    if (callback == null) return;
    Map<String, dynamic>? item;
    for (final entry in list()) {
      if (entry['gid'] == task.id) { item = entry; break; }
    }
    if (item == null) return;
    try {
      await callback({
        ...item,
        'sourceUrl': task.url,
        'title': task.name,
        'localId': task.id,
      });
    } catch (_) {
      // Cloud history is best-effort; it must never interrupt a local transfer.
    }
  }
  final bool allowLocalHostsForTests;
  final int maxConcurrentTransfers;
  final int maxRetries;
  final Duration retryBaseDelay;
  int _activeTransfers = 0;
  bool _pumpingQueue = false;

  DirectTransferManager({
    this.onTaskChanged,
    this.allowLocalHostsForTests = false,
    int maxConcurrentTransfers = 2,
    this.maxRetries = 2,
    this.retryBaseDelay = const Duration(milliseconds: 700),
  }) : maxConcurrentTransfers = maxConcurrentTransfers.clamp(1, 4).toInt() {
    if (maxRetries < 0 || maxRetries > 5) {
      throw ArgumentError.value(maxRetries, 'maxRetries', 'Must be between 0 and 5.');
    }
    if (retryBaseDelay <= Duration.zero) {
      throw ArgumentError.value(retryBaseDelay, 'retryBaseDelay', 'Must be positive.');
    }
  }

  static const _storageKey = 'nightflix_direct_transfers_v1';

  Future<void> _persist() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final records = _tasks.values.where((task) => task.headers.isEmpty).map((task) => {
        'id': task.id,
        'name': task.name,
        'url': task.url,
        'path': task.target.path,
        'engine': task.engineName,
        'status': task.status.name,
        'error': task.error,
        'addedAt': task.addedAt.millisecondsSinceEpoch,
      }).toList();
      await prefs.setString(_storageKey, jsonEncode(records));
    } catch (_) {
      // Persistence failure must not interrupt an active transfer.
    }
  }

  Future<void> restore({required String downloadDirectory}) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_storageKey);
    if (raw == null || raw.isEmpty) return;
    final root = Directory(downloadDirectory).absolute;
    final records = <dynamic>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) records.addAll(decoded);
    } catch (_) {
      await prefs.remove(_storageKey);
      return;
    }

    for (final record in records) {
      if (record is! Map) continue;
      final id = record['id']?.toString() ?? '';
      final url = record['url']?.toString() ?? '';
      final name = record['name']?.toString() ?? '';
      final path = record['path']?.toString() ?? '';
      if (!RegExp(r'^hx_[0-9a-f]+$').hasMatch(id) || name.isEmpty || path.isEmpty) continue;
      final target = File(path).absolute;
      final rootPath = root.path.endsWith(Platform.pathSeparator)
          ? root.path
          : '${root.path}${Platform.pathSeparator}';
      if (!target.path.startsWith(rootPath)) continue;
      final uri = Uri.tryParse(url);
      if (uri == null || !{'http', 'https'}.contains(uri.scheme) ||
          uri.host.isEmpty || uri.userInfo.isNotEmpty) continue;

      final isHls = uri.path.toLowerCase().endsWith('.m3u8');
      final task = _DirectTask(
        id: id,
        name: name,
        url: uri.toString(),
        target: target,
        engineName: isHls ? 'HLS segment engine' : 'HTTP range engine',
        addedAt: DateTime.fromMillisecondsSinceEpoch(
          (record['addedAt'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch,
        ),
      );
      _tasks[id] = task;
      final savedStatus = record['status']?.toString();
      final partialFile = File('${target.path}.download-part');
      final checkpointFile = File('${target.path}.checkpoint.json');
      final completedOnDisk = !isHls && await target.exists() &&
          !await partialFile.exists() && !await checkpointFile.exists();
      if ((savedStatus == DownloadStatus.completed.name || completedOnDisk) &&
          await target.exists()) {
        task.status = DownloadStatus.completed;
      } else if (savedStatus == DownloadStatus.failed.name) {
        task.status = DownloadStatus.failed;
        task.error = record['error']?.toString() ?? 'Download failed before the app closed';
      } else if (savedStatus == DownloadStatus.paused.name) {
        if (!isHls && await _hostIsPublic(uri.host)) {
          task.status = DownloadStatus.paused;
          _prepareHttp(task);
        } else {
          task.status = DownloadStatus.failed;
          task.error = 'This HLS transfer cannot resume from a paused state; retry it to restart.';
        }
      } else if (await _hostIsPublic(uri.host)) {
        // Recovered work returns to the persisted queue. The scheduler below
        // enforces the same concurrency limit after process restart.
        task.status = DownloadStatus.idle;
      } else {
        task.status = DownloadStatus.failed;
        task.error = 'The source host is no longer publicly reachable';
      }
    }
    _pumpQueue();
    await _persist();
  }

  Future<void> persist() => _persist();

  bool _isPrivateAddress(InternetAddress address) {
    final b = address.rawAddress;
    if (address.type == InternetAddressType.IPv4) {
      return b[0] == 0 || b[0] == 10 || b[0] == 127 || b[0] >= 224 ||
          (b[0] == 169 && b[1] == 254) ||
          (b[0] == 172 && b[1] >= 16 && b[1] <= 31) ||
          (b[0] == 192 && b[1] == 168) ||
          (b[0] == 100 && b[1] >= 64 && b[1] <= 127);
    }
    final mappedV4 = b.take(10).every((value) => value == 0) && b[10] == 0xff && b[11] == 0xff;
    if (mappedV4) {
      final v = b.sublist(12);
      return v[0] == 0 || v[0] == 10 || v[0] == 127 || v[0] >= 224 ||
          (v[0] == 169 && v[1] == 254) ||
          (v[0] == 172 && v[1] >= 16 && v[1] <= 31) ||
          (v[0] == 192 && v[1] == 168) ||
          (v[0] == 100 && v[1] >= 64 && v[1] <= 127);
    }
    final allZero = b.every((value) => value == 0);
    final loopback = allZero && b.last == 1;
    final uniqueLocal = b[0] == 0xfc || b[0] == 0xfd;
    final linkLocal = b[0] == 0xfe && (b[1] & 0xc0) == 0x80;
    final multicast = b[0] == 0xff;
    final nonGlobal = (b[0] & 0xe0) != 0x20;
    return loopback || uniqueLocal || linkLocal || multicast || allZero || nonGlobal;
  }

  bool _isLocalHost(String host) {
    final value = host.toLowerCase().replaceFirst(RegExp(r'\.$'), '');
    if (value == 'localhost' || value.endsWith('.localhost') ||
        value.endsWith('.local') || value.endsWith('.internal')) return true;
    final address = InternetAddress.tryParse(value);
    return address != null && _isPrivateAddress(address);
  }

  Future<bool> _hostIsPublic(String host) async {
    if (allowLocalHostsForTests) return true;
    if (_isLocalHost(host)) return false;
    final literal = InternetAddress.tryParse(host);
    if (literal != null) return !_isPrivateAddress(literal);
    try {
      final addresses = await InternetAddress.lookup(host).timeout(const Duration(seconds: 3));
      return addresses.isNotEmpty && addresses.every((address) => !_isPrivateAddress(address));
    } catch (_) {
      return false;
    }
  }

  String _safeName(String input) {
    var name = input.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]+'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim()
        .replaceAll(RegExp(r'\.+$'), '');
    if (name.isEmpty) name = 'NightFlix download';
    return name.length > 180 ? name.substring(0, 180) : name;
  }

  String _uniqueName(Directory directory, String requested) {
    final dot = requested.lastIndexOf('.');
    final hasExtension = dot > 0;
    final base = hasExtension ? requested.substring(0, dot) : requested;
    final extension = hasExtension ? requested.substring(dot) : '';
    var candidate = requested;
    var suffix = 2;
    while (File('${directory.path}/$candidate').existsSync() ||
        _tasks.values.any((task) => task.target.path == '${directory.path}/$candidate')) {
      candidate = '$base ($suffix)$extension';
      suffix++;
    }
    return candidate;
  }

  Future<Map<String, dynamic>> start({
    required String url,
    required String name,
    required String downloadDirectory,
    Map<String, String> headers = const {},
  }) async {
    final uri = Uri.tryParse(url);
    if (uri == null || !{'http', 'https'}.contains(uri.scheme.toLowerCase()) || uri.host.isEmpty || uri.userInfo.isNotEmpty) {
      return {'status': 'error', 'message': 'A public HTTP or HTTPS media URL is required.'};
    }
    if (!await _hostIsPublic(uri.host)) {
      return {'status': 'error', 'message': 'Private or unreachable download hosts are not allowed.'};
    }
    for (final existing in _tasks.values) {
      if (existing.url == uri.toString() &&
          existing.status != DownloadStatus.failed) {
        return {
          'status': 'success',
          'gid': existing.id,
          'engine': existing.engineName,
          'play_url': existing.url,
          'existing': true,
        };
      }
    }
    final directory = Directory(downloadDirectory);
    await directory.create(recursive: true);
    var safeName = _safeName(name);
    final isHls = uri.path.toLowerCase().endsWith('.m3u8');
    if (isHls) {
      safeName = safeName.replaceFirst(RegExp(r'\.[^.]+$'), '');
      safeName = '$safeName.ts';
    } else if (!safeName.contains('.')) {
      safeName = '$safeName.mp4';
    }
    safeName = _uniqueName(directory, safeName);
    final target = File('${directory.path}/$safeName');
    final id = 'hx_${DateTime.now().microsecondsSinceEpoch.toRadixString(16)}';
    final task = _DirectTask(
      id: id, name: safeName, url: uri.toString(), target: target,
      engineName: isHls ? 'HLS segment engine' : 'HTTP range engine',
      headers: headers,
    );
    _tasks[id] = task;
    await _persist();
    unawaited(_notify(task));

    _pumpQueue();
    return {
      'status': 'success',
      'gid': id,
      'engine': task.engineName,
      'play_url': uri.toString(),
      'queued': true,
    };
  }

  void _prepareHttp(_DirectTask task) {
    if (task.httpEngine != null && task.job != null) return;
    final job = DownloadJob(
      id: task.id, title: task.name, url: task.url, targetFile: task.target,
      headers: task.headers, numberOfConnections: 8,
    );
    final engine = HttpRangeDownloadEngine();
    task.job = job;
    task.httpEngine = engine;
    engine.progressStream.listen((progress) {
      task.httpProgress = progress;
      task.status = progress.status;
      task.error = progress.errorMessage;
      unawaited(_notify(task));
    });
  }

  /// Starts at most [maxConcurrentTransfers] direct transfers at once.
  /// Torrent jobs remain governed by the existing aria2 sandbox queue.
  void _pumpQueue() {
    if (_pumpingQueue) return;
    _pumpingQueue = true;
    try {
      while (_activeTransfers < maxConcurrentTransfers) {
        _DirectTask? next;
        for (final candidate in _tasks.values) {
          if (candidate.status == DownloadStatus.idle) {
            next = candidate;
            break;
          }
        }
        if (next == null) break;

        _activeTransfers++;
        if (next.url.toLowerCase().split('?').first.endsWith('.m3u8')) {
          _startHls(next);
        } else {
          _startHttp(next);
        }
        final running = next.running;
        if (running == null) {
          _activeTransfers = (_activeTransfers - 1).clamp(0, maxConcurrentTransfers).toInt();
          next.status = DownloadStatus.failed;
          next.error = 'The transfer could not be started.';
          continue;
        }
        next.running = running.whenComplete(() {
          _activeTransfers = (_activeTransfers - 1).clamp(0, maxConcurrentTransfers);
          _pumpQueue();
        });
      }
    } finally {
      _pumpingQueue = false;
    }
  }

  Future<void> _runHttpWithRetry(_DirectTask task, int attempt) async {
    final job = task.job!;
    try {
      await task.httpEngine!.start(job);
      task.status = job.status;
      await _notify(task);
      if (task.status == DownloadStatus.completed) {
        final exists = await task.target.exists();
        final size = exists ? await task.target.length() : 0;
        if (!exists || size <= 0 || (job.totalBytes > 0 && size != job.totalBytes)) {
          task.status = DownloadStatus.failed;
          task.error = 'The completed file failed its size validation.';
        }
        await _notify(task);
      }
    } catch (error) {
      if (!_tasks.containsKey(task.id)) return;
      if (job.status == DownloadStatus.paused || task.status == DownloadStatus.paused) {
        task.status = DownloadStatus.paused;
        return;
      }
      if (attempt < maxRetries) {
        task.status = DownloadStatus.retrying;
        task.error = 'Connection interrupted. Retrying (${attempt + 1}/${maxRetries}).';
        await _persist();
        await Future<void>.delayed(retryBaseDelay * (1 << attempt));
        if (!_tasks.containsKey(task.id) || task.status == DownloadStatus.paused) return;
        await _runHttpWithRetry(task, attempt + 1);
      } else {
        task.error = error.toString();
        task.status = DownloadStatus.failed;
        await _notify(task);
      }
    }
  }

  void _startHttp(_DirectTask task) {
    _prepareHttp(task);
    task.status = DownloadStatus.probing;
    task.running = _runHttpWithRetry(task, 0).whenComplete(_persist);
  }

  void _startHls(_DirectTask task) {
    final engine = HlsStreamDownloadEngine();
    task.hlsEngine = engine;
    task.hlsProgress = null;
    task.error = null;
    task.status = DownloadStatus.probing;
    engine.progressStream.listen((progress) {
      task.hlsProgress = progress;
      task.status = progress.status;
      unawaited(_notify(task));
    });
    task.running = engine.download(m3u8Url: task.url, targetFile: task.target)
        .then((_) async {
          final exists = await task.target.exists();
          final size = exists ? await task.target.length() : 0;
          if (!exists || size <= 0) {
            task.status = DownloadStatus.failed;
            task.error = 'The completed HLS file is missing or empty.';
          } else {
            task.status = DownloadStatus.completed;
          }
          await _notify(task);
        })
        .catchError((Object e) {
          task.error = e.toString();
          task.status = DownloadStatus.failed;
          unawaited(_notify(task));
        })
        .whenComplete(_persist);
  }

  Map<String, dynamic>? item(String id) {
    for (final value in list()) {
      if (value['gid'] == id) return value;
    }
    return null;
  }

  String? sourceUrl(String id) => _tasks[id]?.url;


  Future<void> pause(String id) async {
    final task = _tasks[id];
    if (task == null) return;
    if (task.status == DownloadStatus.idle) {
      task.status = DownloadStatus.paused;
      await _persist();
      await _notify(task);
      return;
    }
    if (task.httpEngine == null) return; // HLS is restart-only, not pausable.
    task.httpEngine!.pause();
    task.status = DownloadStatus.paused;
    await _persist();
    await _notify(task);
  }

  Future<void> resume(String id) async {
    final task = _tasks[id];
    if (task == null) return;
    final uri = Uri.tryParse(task.url);
    if (uri == null || !await _hostIsPublic(uri.host)) {
      task.status = DownloadStatus.failed;
      task.error = 'The source host is no longer publicly reachable';
      await _persist();
      return;
    }
    if (task.status == DownloadStatus.paused && task.httpEngine == null) {
      // A queued task was paused before a worker was assigned.
      task.status = DownloadStatus.idle;
      _pumpQueue();
      await _persist();
      await _notify(task);
      return;
    }
    if (uri.path.toLowerCase().endsWith('.m3u8')) {
      // HLS currently has no resumable segment checkpoint. A retry safely
      // restarts the playlist from the beginning rather than pretending to resume.
      task.hlsEngine?.cancel();
      task.hlsEngine?.dispose();
      task.hlsEngine = null;
      try { await task.running; } catch (_) {}
      if (await task.target.exists()) await task.target.delete();
      task.status = DownloadStatus.idle;
      _pumpQueue();
      return;
    }
    if (task.httpEngine == null || task.job == null) _prepareHttp(task);
    task.status = DownloadStatus.idle;
    _pumpQueue();
    await _notify(task);
  }

  Future<void> cancel(String id, {bool deleteFile = false}) async {
    final task = _tasks.remove(id);
    if (task == null) return;
    await _persist();
    try { await onTaskChanged?.call({'localId': id, 'status': 'cancelled', 'title': task.name, 'sourceUrl': task.url, 'completedBytes': 0, 'totalBytes': 0}); } catch (_) {}
    task.httpEngine?.cancel();
    task.hlsEngine?.cancel();
    task.hlsEngine?.dispose();
    task.hlsEngine = null;
    try { await task.running; } catch (_) {}
    if (deleteFile) {
      for (final f in [task.target, File('${task.target.path}.partial'), File('${task.target.path}.download-part'), File('${task.target.path}.checkpoint.json')]) {
        if (await f.exists()) await f.delete();
      }
    } else if (Uri.parse(task.url).path.toLowerCase().endsWith('.m3u8') && task.status != DownloadStatus.completed &&
        await task.target.exists()) {
      // Keep interrupted HLS output out of the completed library scan.
      final partial = File('${task.target.path}.partial');
      if (await partial.exists()) await partial.delete();
      await task.target.rename(partial.path);
    }
    task.httpEngine?.dispose();
  }

  Future<void> pauseAll() async {
    for (final task in _tasks.values) {
      if (task.status == DownloadStatus.idle) {
        task.status = DownloadStatus.paused;
      } else if (task.httpEngine != null) {
        task.httpEngine!.pause();
        task.status = DownloadStatus.paused;
      }
    }
    await _persist();
  }

  Future<void> resumeAll() async {
    final pausedIds = _tasks.values
        .where((task) => task.status == DownloadStatus.paused)
        .map((task) => task.id)
        .toList();
    for (final id in pausedIds) {
      await resume(id);
    }
    await _persist();
  }

  Future<void> clearFinished() async {
    final ids = _tasks.values
        .where((t) => t.status == DownloadStatus.completed || t.status == DownloadStatus.failed)
        .map((t) => t.id).toList();
    for (final id in ids) {
      await cancel(id, deleteFile: false);
    }
  }

  List<Map<String, dynamic>> list() => _tasks.values.map((task) {
    final http = task.httpProgress;
    final hls = task.hlsProgress;
    final completedSize = task.status == DownloadStatus.completed && task.target.existsSync()
        ? task.target.lengthSync()
        : 0;
    final done = http?.downloadedBytes ?? hls?.downloadedBytes ?? completedSize;
    final total = http?.totalBytes ?? completedSize;
    final pct = http?.percentage ?? hls?.percentage ?? (completedSize > 0 ? 100.0 : 0.0);
    final speed = http?.speedBytesPerSec ?? hls?.speedBytesPerSec ?? 0.0;
    final eta = http?.eta?.inSeconds ?? -1;
    final status = switch (task.status) {
      DownloadStatus.completed => 'complete',
      DownloadStatus.failed => 'error',
      DownloadStatus.paused => 'paused',
      DownloadStatus.retrying => 'retrying',
      DownloadStatus.probing => 'connecting',
      DownloadStatus.downloading => 'downloading',
      DownloadStatus.idle => 'queued',
    };
    return <String, dynamic>{
      'id': task.id, 'gid': task.id, 'kind': 'direct',
      'name': task.name, 'status': status,
      'pct': pct.clamp(0, 100), 'totalBytes': total, 'completedBytes': done,
      'downloadSpeed': speed.round(), 'etaSeconds': eta,
      'error': task.error,
      'addedAt': task.addedAt.millisecondsSinceEpoch / 1000,
      'elapsedSeconds': DateTime.now().difference(task.addedAt).inSeconds,
      'file_path': task.target.path, 'source_url': task.url,
      'canPlayWhileDownloading': status == 'downloading' || status == 'connecting',
      'canPause': task.httpEngine != null, 'engine': task.engineName,
    }..removeWhere((k, v) => v == null);
  }).toList();
}
