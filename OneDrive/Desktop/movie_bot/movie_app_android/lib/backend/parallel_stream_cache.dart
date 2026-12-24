import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

/// Parallel HTTP byte-range prefetch cache for direct MP4 streams.
///
/// Splits a remote range-capable file into fixed chunks, fetches multiple
/// chunks concurrently (head + tail for MP4 `moov` atom + sliding read-ahead
/// window), writes them to a temporary sparse file, and serves loopback HTTP
/// range requests straight to libmpv. Seeks immediately re-prioritize workers
/// around the new offset and cancel stale waits.
class ParallelStreamCache {
  static const int chunkBytes = 1024 * 1024; // 1 MB per chunk
  static const int defaultParallelWorkers = 4;
  static const int readAheadChunks = 24; // 24 MB rolling prefetch ahead of playhead

  final HttpClient _http = HttpClient()
    ..connectionTimeout = const Duration(seconds: 12)
    ..idleTimeout = const Duration(seconds: 25)
    ..maxConnectionsPerHost = 12;

  final Map<String, _CachedDirectStream> _streams = {};
  final Directory _cacheDir;

  ParallelStreamCache({Directory? cacheDir})
      : _cacheDir = cacheDir ?? Directory('${Directory.systemTemp.path}${Platform.pathSeparator}nightflix_direct_streams');

  /// Register a direct HTTP URL and probe range support.
  /// Returns `(id, supportsRange, totalBytes)`.
  Future<({String id, bool supportsRange, int totalBytes})> register({
    required String url,
    Map<String, String> headers = const {},
    int workers = defaultParallelWorkers,
  }) async {
    await _cacheDir.create(recursive: true);
    final id = _makeId(url);
    final existing = _streams[id];
    if (existing != null && !existing.disposed) {
      existing.touch();
      return (id: id, supportsRange: true, totalBytes: existing.totalBytes);
    }

    final probe = await _probe(url, headers);
    if (!probe.supportsRange || probe.totalBytes <= 0) {
      return (id: id, supportsRange: false, totalBytes: probe.totalBytes);
    }

    final file = File('${_cacheDir.path}${Platform.pathSeparator}$id.bin');
    final session = _CachedDirectStream(
      id: id,
      url: url,
      headers: headers,
      totalBytes: probe.totalBytes,
      file: file,
      http: _http,
      maxWorkers: workers.clamp(1, 6),
    );
    await session.init();
    _streams[id] = session;
    // Immediately start parallel fetching: chunk 0, chunk 1, last chunk (moov), and next window.
    session.prioritize(0, includeTail: true);
    return (id: id, supportsRange: true, totalBytes: probe.totalBytes);
  }

  /// Serve a loopback HTTP Range request for a registered parallel stream.
  Future<void> serve(HttpRequest req, String id) async {
    final s = _streams[id];
    if (s == null || s.disposed) {
      req.response.statusCode = HttpStatus.notFound;
      await req.response.close();
      return;
    }
    s.touch();

    final length = s.totalBytes;
    var start = 0;
    var end = length - 1;
    var status = HttpStatus.ok;
    final range = req.headers.value('range');
    final m = range == null ? null : RegExp(r'bytes=(\d*)-(\d*)').firstMatch(range);
    if (m != null) {
      if (m.group(1)!.isNotEmpty) {
        start = int.tryParse(m.group(1)!) ?? 0;
        if (m.group(2)!.isNotEmpty) {
          end = (int.tryParse(m.group(2)!) ?? (length - 1)).clamp(0, length - 1);
        }
      } else if (m.group(2)!.isNotEmpty) {
        start = (length - (int.tryParse(m.group(2)!) ?? 0)).clamp(0, length - 1);
      }
      if (start < 0 || start >= length || start > end) {
        req.response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        req.response.headers.set('Content-Range', 'bytes */$length');
        await req.response.close();
        return;
      }
      status = HttpStatus.partialContent;
      req.response.headers.set('Content-Range', 'bytes $start-$end/$length');
    }

    req.response.statusCode = status;
    req.response.headers
      ..set('Accept-Ranges', 'bytes')
      ..set('Content-Type', _contentTypeFor(s.url))
      ..contentLength = end - start + 1;
    if (req.method == 'HEAD') {
      await req.response.close();
      return;
    }

    var clientClosed = false;
    req.response.done.then((_) => clientClosed = true, onError: (_) => clientClosed = true);

    var pos = start;
    // Prioritise this seek offset immediately across parallel workers.
    s.prioritize(start, includeTail: start == 0);
    try {
      while (pos <= end && !clientClosed && !s.disposed) {
        final chunkIdx = pos ~/ chunkBytes;
        final ready = await s.waitForChunk(chunkIdx, isCancelled: () => clientClosed || s.disposed);
        if (!ready || clientClosed || s.disposed) break;
        // Keep parallel workers sliding ahead of the active playhead.
        s.prioritize(pos);
        final chunkEnd = ((chunkIdx + 1) * chunkBytes - 1).clamp(0, end);
        final toRead = chunkEnd - pos + 1;
        final bytes = await s.read(pos, toRead);
        if (bytes.isEmpty) break;
        req.response.add(bytes);
        await req.response.flush();
        pos += bytes.length;
      }
    } catch (_) {
      // Client disconnected or seeked away — stop immediately.
    } finally {
      try {
        await req.response.close();
      } catch (_) {}
    }
  }

  Future<void> remove(String id) async {
    final s = _streams.remove(id);
    if (s != null) await s.dispose();
  }

  Future<void> pruneIdle(Duration maxIdle) async {
    final cutoff = DateTime.now().subtract(maxIdle);
    final toDrop = _streams.entries.where((e) => e.value.lastUsed.isBefore(cutoff)).map((e) => e.key).toList();
    for (final id in toDrop) {
      await remove(id);
    }
  }

  Future<void> dispose() async {
    final ids = _streams.keys.toList();
    for (final id in ids) {
      await remove(id);
    }
    _http.close(force: true);
  }

  Future<({bool supportsRange, int totalBytes})> _probe(String url, Map<String, String> headers) async {
    try {
      final req = await _http.getUrl(Uri.parse(url)).timeout(const Duration(seconds: 10));
      headers.forEach(req.headers.set);
      req.headers.set('Range', 'bytes=0-1');
      req.headers.set('Accept-Encoding', 'identity');
      final res = await req.close().timeout(const Duration(seconds: 10));
      final supportsRange = res.statusCode == HttpStatus.partialContent;
      var total = 0;
      if (supportsRange) {
        final cr = res.headers.value('content-range') ?? '';
        final match = RegExp(r'/(\d+)$').firstMatch(cr);
        if (match != null) total = int.tryParse(match.group(1)!) ?? 0;
      }
      if (total <= 0) total = res.contentLength > 0 ? res.contentLength : 0;
      // Drain promptly without pulling the full file
      await res.drain<void>().timeout(const Duration(seconds: 5), onTimeout: () {});
      return (supportsRange: supportsRange && total > 0, totalBytes: total);
    } catch (_) {
      return (supportsRange: false, totalBytes: 0);
    }
  }

  static String _contentTypeFor(String url) {
    final path = Uri.tryParse(url)?.path.toLowerCase() ?? '';
    if (path.endsWith('.mkv')) return 'video/x-matroska';
    if (path.endsWith('.webm')) return 'video/webm';
    if (path.endsWith('.ts')) return 'video/mp2t';
    if (path.endsWith('.avi')) return 'video/x-msvideo';
    return 'video/mp4';
  }

  static String _makeId(String url) {
    var h = 0x811c9dc5;
    for (final b in url.codeUnits) {
      h ^= b;
      h = (h * 0x01000193) & 0xffffffff;
    }
    return 'ds_${h.toRadixString(16)}';
  }
}

class _CachedDirectStream {
  final String id;
  final String url;
  final Map<String, String> headers;
  final int totalBytes;
  final File file;
  final HttpClient http;
  final int maxWorkers;

  late final int totalChunks = (totalBytes + ParallelStreamCache.chunkBytes - 1) ~/ ParallelStreamCache.chunkBytes;
  late final Set<int> _completed = {};
  final Set<int> _inFlight = {};
  final Map<int, Completer<bool>> _waiters = {};
  final Map<int, int> _failures = {};
  final List<int> _queue = [];
  RandomAccessFile? _raf;
  Future<void> _ioChain = Future<void>.value();
  bool disposed = false;
  DateTime lastUsed = DateTime.now();

  _CachedDirectStream({
    required this.id,
    required this.url,
    required this.headers,
    required this.totalBytes,
    required this.file,
    required this.http,
    required this.maxWorkers,
  });

  void touch() => lastUsed = DateTime.now();

  Future<void> init() async {
    _raf = await file.open(mode: FileMode.write);
    // Do not preallocate multi-GB files synchronously on phone storage;
    // writing at offsets creates a sparse file on POSIX/Android filesystems.
  }

  void prioritize(int offset, {bool includeTail = false}) {
    if (disposed) return;
    touch();
    final startChunk = (offset ~/ ParallelStreamCache.chunkBytes).clamp(0, totalChunks - 1);
    final endChunk = (startChunk + ParallelStreamCache.readAheadChunks).clamp(0, totalChunks - 1);

    final nextQueue = <int>[];
    // Urgent: current chunk + next chunk + optional tail chunk (MP4 moov atom)
    for (final c in [
      startChunk,
      if (startChunk + 1 < totalChunks) startChunk + 1,
      if (includeTail && totalChunks > 1) totalChunks - 1,
    ]) {
      if (!_completed.contains(c) && !nextQueue.contains(c)) nextQueue.add(c);
    }
    for (var c = startChunk; c <= endChunk; c++) {
      if (!_completed.contains(c) && !nextQueue.contains(c)) nextQueue.add(c);
    }
    _queue
      ..clear()
      ..addAll(nextQueue);
    _pump();
  }

  void _pump() {
    while (!disposed && _inFlight.length < maxWorkers && _queue.isNotEmpty) {
      final idx = _queue.removeAt(0);
      if (_completed.contains(idx) || _inFlight.contains(idx)) continue;
      if ((_failures[idx] ?? 0) >= 3) {
        _completeWaiter(idx, false);
        continue;
      }
      _inFlight.add(idx);
      unawaited(_fetchChunk(idx));
    }
  }

  Future<void> _fetchChunk(int idx) async {
    final start = idx * ParallelStreamCache.chunkBytes;
    final end = ((idx + 1) * ParallelStreamCache.chunkBytes - 1).clamp(0, totalBytes - 1);
    try {
      final req = await http.getUrl(Uri.parse(url)).timeout(const Duration(seconds: 12));
      headers.forEach(req.headers.set);
      req.headers.set('Range', 'bytes=$start-$end');
      req.headers.set('Accept-Encoding', 'identity');
      final res = await req.close().timeout(const Duration(seconds: 15));
      if (res.statusCode != HttpStatus.partialContent && res.statusCode != HttpStatus.ok) {
        throw HttpException('HTTP ${res.statusCode}');
      }
      final builder = BytesBuilder(copy: false);
      await for (final part in res.timeout(const Duration(seconds: 20))) {
        if (disposed) return;
        builder.add(part);
      }
      final bytes = builder.takeBytes();
      final expected = end - start + 1;
      if (bytes.length < expected) {
        throw const HttpException('Incomplete range chunk');
      }
      final slice = bytes.length > expected ? Uint8List.sublistView(bytes, 0, expected) : bytes;
      await _writeAt(start, slice);
      if (disposed) return;
      _completed.add(idx);
      _completeWaiter(idx, true);
    } catch (_) {
      final count = (_failures[idx] ?? 0) + 1;
      _failures[idx] = count;
      if (!disposed) {
        if (count < 3) {
          _queue.insert(0, idx);
        } else {
          _completeWaiter(idx, false);
        }
      }
    } finally {
      _inFlight.remove(idx);
      if (!disposed) _pump();
    }
  }

  Future<void> _writeAt(int offset, Uint8List data) {
    _ioChain = _ioChain.then((_) async {
      final raf = _raf;
      if (raf == null || disposed) return;
      await raf.setPosition(offset);
      await raf.writeFrom(data);
    });
    return _ioChain;
  }

  Future<Uint8List> read(int offset, int length) {
    final c = Completer<Uint8List>();
    _ioChain = _ioChain.then((_) async {
      try {
        final raf = _raf;
        if (raf == null || disposed) {
          c.complete(Uint8List(0));
          return;
        }
        await raf.setPosition(offset);
        final data = await raf.read(length);
        c.complete(data);
      } catch (_) {
        c.complete(Uint8List(0));
      }
    });
    return c.future;
  }

  Future<bool> waitForChunk(int idx, {required bool Function() isCancelled}) async {
    if (_completed.contains(idx)) return true;
    if (disposed || isCancelled()) return false;
    if ((_failures[idx] ?? 0) >= 3) return false;
    final c = _waiters.putIfAbsent(idx, () => Completer<bool>());
    if (!_inFlight.contains(idx) && !_queue.contains(idx)) {
      _queue.insert(0, idx);
      _pump();
    }
    final deadline = DateTime.now().add(const Duration(seconds: 25));
    while (!c.isCompleted && !disposed && !isCancelled() && DateTime.now().isBefore(deadline)) {
      await Future.any([
        c.future,
        Future<void>.delayed(const Duration(milliseconds: 200)),
      ]);
    }
    if (c.isCompleted) return c.future;
    return false;
  }

  void _completeWaiter(int idx, bool ok) {
    final w = _waiters.remove(idx);
    if (w != null && !w.isCompleted) w.complete(ok);
  }

  Future<void> dispose() async {
    if (disposed) return;
    disposed = true;
    for (final w in _waiters.values) {
      if (!w.isCompleted) w.complete(false);
    }
    _waiters.clear();
    _queue.clear();
    await _ioChain;
    try {
      await _raf?.close();
    } catch (_) {}
    _raf = null;
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }
}
