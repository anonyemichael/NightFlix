import 'dart:async';
import 'dart:io';

import 'package:movie_download_engine/movie_download_engine.dart';

class _DirectTask {
  final String id;
  final String name;
  final String url;
  final File target;
  final String engineName;
  final DateTime addedAt = DateTime.now();
  HttpRangeDownloadEngine? httpEngine;
  HlsStreamDownloadEngine? hlsEngine;
  DownloadJob? job;
  DownloadProgress? httpProgress;
  HlsStreamProgress? hlsProgress;
  DownloadStatus status = DownloadStatus.probing;
  String? error;
  Future<void>? running;

  _DirectTask({required this.id, required this.name, required this.url, required this.target, required this.engineName});
}

/// Coordinates the existing HTTP range and HLS download engines for direct,
/// user/provider-supplied URLs. It deliberately does not discover media sources.
class DirectTransferManager {
  final Map<String, _DirectTask> _tasks = {};
  final bool allowLocalHostsForTests;

  DirectTransferManager({this.allowLocalHostsForTests = false});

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

  String _safeName(String input) {
    var name = input.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]+'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim()
        .replaceAll(RegExp(r'\.+$'), '');
    if (name.isEmpty) name = 'NightFlix download';
    return name.length > 180 ? name.substring(0, 180) : name;
  }

  Future<Map<String, dynamic>> start({
    required String url,
    required String name,
    required String downloadDirectory,
    Map<String, dynamic> headers = const {},
  }) async {
    final uri = Uri.tryParse(url);
    if (uri == null || !{'http', 'https'}.contains(uri.scheme.toLowerCase()) ||
        uri.host.isEmpty || uri.userInfo.isNotEmpty ||
        (!allowLocalHostsForTests && _isLocalHost(uri.host))) {
      return {'status': 'error', 'message': 'A public HTTP or HTTPS media URL is required.'};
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
    final target = File('${directory.path}/$safeName');
    final id = 'hx_${DateTime.now().microsecondsSinceEpoch.toRadixString(16)}';
    final task = _DirectTask(
      id: id, name: safeName, url: uri.toString(), target: target,
      engineName: isHls ? 'HLS segment engine' : 'HTTP range engine',
    );
    _tasks[id] = task;

    if (isHls) {
      _startHls(task);
    } else {
      final job = DownloadJob(
        id: id, title: safeName, url: uri.toString(), targetFile: target,
        headers: headers, numberOfConnections: 8,
      );
      final engine = HttpRangeDownloadEngine();
      task.job = job;
      task.httpEngine = engine;
      engine.progressStream.listen((progress) {
        task.httpProgress = progress;
        task.status = progress.status;
        task.error = progress.errorMessage;
      });
      task.running = engine.start(job)
          .then((_) { task.status = job.status; })
          .catchError((Object e) { task.error = e.toString(); task.status = DownloadStatus.failed; });
    }
    return {'status': 'success', 'gid': id, 'engine': task.engineName, 'play_url': uri.toString()};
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
    });
    task.running = engine.download(m3u8Url: task.url, targetFile: task.target)
        .then((_) { task.status = DownloadStatus.completed; })
        .catchError((Object e) { task.error = e.toString(); task.status = DownloadStatus.failed; });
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
    if (task?.httpEngine == null) return;
    task!.httpEngine!.pause();
  }

  Future<void> resume(String id) async {
    final task = _tasks[id];
    if (task == null) return;
    if (task.hlsEngine != null) {
      // HLS currently has no resumable segment checkpoint. A retry safely
      // restarts the playlist from the beginning rather than pretending to resume.
      task.hlsEngine!.cancel();
      try { await task.running; } catch (_) {}
      task.hlsEngine!.dispose();
      if (await task.target.exists()) await task.target.delete();
      _startHls(task);
      return;
    }
    if (task.httpEngine == null || task.job == null) return;
    task.running = task.httpEngine!.start(task.job!)
        .then((_) { task.status = task.job!.status; })
        .catchError((Object e) { task.error = e.toString(); task.status = DownloadStatus.failed; });
  }

  Future<void> cancel(String id, {bool deleteFile = false}) async {
    final task = _tasks.remove(id);
    if (task == null) return;
    task.httpEngine?.cancel();
    task.hlsEngine?.cancel();
    if (deleteFile) {
      for (final f in [task.target, File('${task.target.path}.download-part'), File('${task.target.path}.checkpoint.json')]) {
        if (await f.exists()) await f.delete();
      }
    }
    task.httpEngine?.dispose();
    task.hlsEngine?.dispose();
  }

  Future<void> pauseAll() async {
    for (final task in _tasks.values) {
      if (task.httpEngine != null) task.httpEngine!.pause();
    }
  }

  Future<void> resumeAll() async {
    for (final task in _tasks.values) {
      if (task.httpEngine != null && task.job != null && task.status == DownloadStatus.paused) {
        await resume(task.id);
      }
    }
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
    final done = http?.downloadedBytes ?? hls?.downloadedBytes ?? 0;
    final total = http?.totalBytes ?? 0;
    final pct = http?.percentage ?? hls?.percentage ?? 0.0;
    final speed = http?.speedBytesPerSec ?? hls?.speedBytesPerSec ?? 0.0;
    final eta = http?.eta?.inSeconds ?? -1;
    final status = switch (task.status) {
      DownloadStatus.completed => 'complete',
      DownloadStatus.failed => 'error',
      DownloadStatus.paused => 'paused',
      DownloadStatus.probing => 'connecting',
      DownloadStatus.downloading => 'downloading',
      DownloadStatus.idle => 'queued',
    };
    return <String, dynamic>{
      'id': task.id, 'gid': task.id, 'kind': 'direct',
      'name': task.name, 'status': status,
      'pct': pct.clamp(0, 100), 'totalBytes': total, 'completedBytes': done,
      'downloadSpeed': speed.round(), 'etaSeconds': eta,
      'error': task.error, 'addedAt': task.addedAt.millisecondsSinceEpoch / 1000,
      'file_path': task.target.path, 'source_url': task.url,
      'canPlayWhileDownloading': status == 'downloading' || status == 'connecting',
      'canPause': task.httpEngine != null, 'engine': task.engineName,
    }..removeWhere((k, v) => v == null);
  }).toList();
}
), '');
    if (value == 'localhost' || value.endsWith('.localhost') ||
        value.endsWith('.local') || value.endsWith('.internal') ||
        value == 'metadata.google.internal') return true;
    final address = InternetAddress.tryParse(value);
    return address != null && _isPrivateAddress(address);
  }

  String _safeName(String input) {
    var name = input.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]+'), ' ')
        .replaceAll(RegExp(r'\\s+'), ' ')
        .trim()
        .replaceAll(RegExp(r'\\.+

  Future<Map<String, dynamic>> start({
    required String url,
    required String name,
    required String downloadDirectory,
    Map<String, dynamic> headers = const {},
  }) async {
    final uri = Uri.tryParse(url);
    if (uri == null || !{'http', 'https'}.contains(uri.scheme) || uri.host.isEmpty) {
      return {'status': 'error', 'message': 'A direct HTTP or HTTPS media URL is required.'};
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
    final target = File('${directory.path}/$safeName');
    final id = 'hx_${DateTime.now().microsecondsSinceEpoch.toRadixString(16)}';
    final task = _DirectTask(
      id: id, name: safeName, url: uri.toString(), target: target,
      engineName: isHls ? 'HLS segment engine' : 'HTTP range engine',
    );
    _tasks[id] = task;

    if (isHls) {
      _startHls(task);
    } else {
      final job = DownloadJob(
        id: id, title: safeName, url: uri.toString(), targetFile: target,
        headers: headers, numberOfConnections: 8,
      );
      final engine = HttpRangeDownloadEngine();
      task.job = job;
      task.httpEngine = engine;
      engine.progressStream.listen((progress) {
        task.httpProgress = progress;
        task.status = progress.status;
        task.error = progress.errorMessage;
      });
      task.running = engine.start(job)
          .then((_) { task.status = job.status; })
          .catchError((Object e) { task.error = e.toString(); task.status = DownloadStatus.failed; });
    }
    return {'status': 'success', 'gid': id, 'engine': task.engineName, 'play_url': uri.toString()};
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
    });
    task.running = engine.download(m3u8Url: task.url, targetFile: task.target)
        .then((_) { task.status = DownloadStatus.completed; })
        .catchError((Object e) { task.error = e.toString(); task.status = DownloadStatus.failed; });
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
    if (task?.httpEngine == null) return;
    task!.httpEngine!.pause();
  }

  Future<void> resume(String id) async {
    final task = _tasks[id];
    if (task == null) return;
    if (task.hlsEngine != null) {
      // HLS currently has no resumable segment checkpoint. A retry safely
      // restarts the playlist from the beginning rather than pretending to resume.
      task.hlsEngine!.cancel();
      try { await task.running; } catch (_) {}
      task.hlsEngine!.dispose();
      if (await task.target.exists()) await task.target.delete();
      _startHls(task);
      return;
    }
    if (task.httpEngine == null || task.job == null) return;
    task.running = task.httpEngine!.start(task.job!)
        .then((_) { task.status = task.job!.status; })
        .catchError((Object e) { task.error = e.toString(); task.status = DownloadStatus.failed; });
  }

  Future<void> cancel(String id, {bool deleteFile = false}) async {
    final task = _tasks.remove(id);
    if (task == null) return;
    task.httpEngine?.cancel();
    task.hlsEngine?.cancel();
    if (deleteFile) {
      for (final f in [task.target, File('${task.target.path}.download-part'), File('${task.target.path}.checkpoint.json')]) {
        if (await f.exists()) await f.delete();
      }
    }
    task.httpEngine?.dispose();
    task.hlsEngine?.dispose();
  }

  Future<void> pauseAll() async {
    for (final task in _tasks.values) {
      if (task.httpEngine != null) task.httpEngine!.pause();
    }
  }

  Future<void> resumeAll() async {
    for (final task in _tasks.values) {
      if (task.httpEngine != null && task.job != null && task.status == DownloadStatus.paused) {
        await resume(task.id);
      }
    }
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
    final done = http?.downloadedBytes ?? hls?.downloadedBytes ?? 0;
    final total = http?.totalBytes ?? 0;
    final pct = http?.percentage ?? hls?.percentage ?? 0.0;
    final speed = http?.speedBytesPerSec ?? hls?.speedBytesPerSec ?? 0.0;
    final eta = http?.eta?.inSeconds ?? -1;
    final status = switch (task.status) {
      DownloadStatus.completed => 'complete',
      DownloadStatus.failed => 'error',
      DownloadStatus.paused => 'paused',
      DownloadStatus.probing => 'connecting',
      DownloadStatus.downloading => 'downloading',
      DownloadStatus.idle => 'queued',
    };
    return <String, dynamic>{
      'id': task.id, 'gid': task.id, 'kind': 'direct',
      'name': task.name, 'status': status,
      'pct': pct.clamp(0, 100), 'totalBytes': total, 'completedBytes': done,
      'downloadSpeed': speed.round(), 'etaSeconds': eta,
      'error': task.error, 'addedAt': task.addedAt.millisecondsSinceEpoch / 1000,
      'file_path': task.target.path, 'source_url': task.url,
      'canPlayWhileDownloading': status == 'downloading' || status == 'connecting',
      'canPause': task.httpEngine != null, 'engine': task.engineName,
    }..removeWhere((k, v) => v == null);
  }).toList();
}
), '');
    if (name.isEmpty) name = 'NightFlix download';
    return name.length > 180 ? name.substring(0, 180) : name;
  }

  Future<Map<String, dynamic>> start({
    required String url,
    required String name,
    required String downloadDirectory,
    Map<String, dynamic> headers = const {},
  }) async {
    final uri = Uri.tryParse(url);
    if (uri == null || !{'http', 'https'}.contains(uri.scheme) || uri.host.isEmpty) {
      return {'status': 'error', 'message': 'A direct HTTP or HTTPS media URL is required.'};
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
    final target = File('${directory.path}/$safeName');
    final id = 'hx_${DateTime.now().microsecondsSinceEpoch.toRadixString(16)}';
    final task = _DirectTask(
      id: id, name: safeName, url: uri.toString(), target: target,
      engineName: isHls ? 'HLS segment engine' : 'HTTP range engine',
    );
    _tasks[id] = task;

    if (isHls) {
      _startHls(task);
    } else {
      final job = DownloadJob(
        id: id, title: safeName, url: uri.toString(), targetFile: target,
        headers: headers, numberOfConnections: 8,
      );
      final engine = HttpRangeDownloadEngine();
      task.job = job;
      task.httpEngine = engine;
      engine.progressStream.listen((progress) {
        task.httpProgress = progress;
        task.status = progress.status;
        task.error = progress.errorMessage;
      });
      task.running = engine.start(job)
          .then((_) { task.status = job.status; })
          .catchError((Object e) { task.error = e.toString(); task.status = DownloadStatus.failed; });
    }
    return {'status': 'success', 'gid': id, 'engine': task.engineName, 'play_url': uri.toString()};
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
    });
    task.running = engine.download(m3u8Url: task.url, targetFile: task.target)
        .then((_) { task.status = DownloadStatus.completed; })
        .catchError((Object e) { task.error = e.toString(); task.status = DownloadStatus.failed; });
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
    if (task?.httpEngine == null) return;
    task!.httpEngine!.pause();
  }

  Future<void> resume(String id) async {
    final task = _tasks[id];
    if (task == null) return;
    if (task.hlsEngine != null) {
      // HLS currently has no resumable segment checkpoint. A retry safely
      // restarts the playlist from the beginning rather than pretending to resume.
      task.hlsEngine!.cancel();
      try { await task.running; } catch (_) {}
      task.hlsEngine!.dispose();
      if (await task.target.exists()) await task.target.delete();
      _startHls(task);
      return;
    }
    if (task.httpEngine == null || task.job == null) return;
    task.running = task.httpEngine!.start(task.job!)
        .then((_) { task.status = task.job!.status; })
        .catchError((Object e) { task.error = e.toString(); task.status = DownloadStatus.failed; });
  }

  Future<void> cancel(String id, {bool deleteFile = false}) async {
    final task = _tasks.remove(id);
    if (task == null) return;
    task.httpEngine?.cancel();
    task.hlsEngine?.cancel();
    if (deleteFile) {
      for (final f in [task.target, File('${task.target.path}.download-part'), File('${task.target.path}.checkpoint.json')]) {
        if (await f.exists()) await f.delete();
      }
    }
    task.httpEngine?.dispose();
    task.hlsEngine?.dispose();
  }

  Future<void> pauseAll() async {
    for (final task in _tasks.values) {
      if (task.httpEngine != null) task.httpEngine!.pause();
    }
  }

  Future<void> resumeAll() async {
    for (final task in _tasks.values) {
      if (task.httpEngine != null && task.job != null && task.status == DownloadStatus.paused) {
        await resume(task.id);
      }
    }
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
    final done = http?.downloadedBytes ?? hls?.downloadedBytes ?? 0;
    final total = http?.totalBytes ?? 0;
    final pct = http?.percentage ?? hls?.percentage ?? 0.0;
    final speed = http?.speedBytesPerSec ?? hls?.speedBytesPerSec ?? 0.0;
    final eta = http?.eta?.inSeconds ?? -1;
    final status = switch (task.status) {
      DownloadStatus.completed => 'complete',
      DownloadStatus.failed => 'error',
      DownloadStatus.paused => 'paused',
      DownloadStatus.probing => 'connecting',
      DownloadStatus.downloading => 'downloading',
      DownloadStatus.idle => 'queued',
    };
    return <String, dynamic>{
      'id': task.id, 'gid': task.id, 'kind': 'direct',
      'name': task.name, 'status': status,
      'pct': pct.clamp(0, 100), 'totalBytes': total, 'completedBytes': done,
      'downloadSpeed': speed.round(), 'etaSeconds': eta,
      'error': task.error, 'addedAt': task.addedAt.millisecondsSinceEpoch / 1000,
      'file_path': task.target.path, 'source_url': task.url,
      'canPlayWhileDownloading': status == 'downloading' || status == 'connecting',
      'canPause': task.httpEngine != null, 'engine': task.engineName,
    }..removeWhere((k, v) => v == null);
  }).toList();
}
