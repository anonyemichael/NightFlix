import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'checkpoint_manager.dart';
import 'download_models.dart';
import 'offset_writer.dart';

class HttpRangeDownloadEngine {
  final Dio _dio;
  final StreamController<DownloadProgress> _progressController =
      StreamController<DownloadProgress>.broadcast();

  bool _isPaused = false;
  bool _isCancelled = false;
  Timer? _progressTimer;

  int _totalDownloadedBytes = 0;
  int _lastSpeedSampleBytes = 0;
  DateTime _lastSpeedSampleTime = DateTime.now();
  double _currentSpeed = 0.0;

  Stream<DownloadProgress> get progressStream => _progressController.stream;

  HttpRangeDownloadEngine({Dio? dio}) : _dio = dio ?? _createFastDio();

  static Dio _createFastDio() {
    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 15),
        receiveTimeout: const Duration(seconds: 30),
        headers: {
          'User-Agent':
              'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/128.0.0.0 Safari/537.36',
          'Accept-Encoding': 'identity',
        },
      ),
    );

    dio.httpClientAdapter = IOHttpClientAdapter(
      createHttpClient: () {
        final client = HttpClient();
        client.maxConnectionsPerHost = 32;
        client.idleTimeout = const Duration(seconds: 30);
        return client;
      },
    );

    return dio;
  }

  static List<PartRange> computePartRanges({
    required int totalBytes,
    required int numberOfParts,
  }) {
    final minimumBytesPerPart = totalBytes ~/ numberOfParts;
    final extraBytes = totalBytes % numberOfParts;
    var currentOffset = 0;
    final parts = <PartRange>[];

    for (var i = 0; i < numberOfParts; i++) {
      final partLength = minimumBytesPerPart + (i < extraBytes ? 1 : 0);
      if (partLength <= 0) continue;

      parts.add(
        PartRange(
          partIndex: i,
          startOffset: currentOffset,
          endOffset: currentOffset + partLength - 1,
        ),
      );
      currentOffset += partLength;
    }
    return parts;
  }

  Future<({int totalBytes, bool supportsRange, String? etag})> probe(
    String url, {
    Map<String, dynamic> headers = const {},
  }) async {
    final res = await _dio.get<ResponseBody>(
      url,
      options: Options(
        headers: {
          ...headers,
          'Range': 'bytes=0-1',
          'Accept-Encoding': 'identity',
        },
        responseType: ResponseType.stream,
        validateStatus: (status) => status == 200 || status == 206,
      ),
    );

    try {
      final statusCode = res.statusCode;
      final supportsRange = statusCode == 206;
      final contentRange = res.headers.value('content-range');
      final contentLength = res.headers.value(Headers.contentLengthHeader);
      final etag = res.headers.value('etag');

      int? size;
      if (supportsRange && contentRange != null) {
        final match = RegExp(r'/(\d+)$').firstMatch(contentRange);
        if (match != null) {
          size = int.tryParse(match.group(1)!);
        }
      }
      size ??= int.tryParse(contentLength ?? '');

      if (size == null || size <= 0) {
        throw StateError('Could not determine remote content length.');
      }

      return (totalBytes: size, supportsRange: supportsRange, etag: etag);
    } finally {
      await res.data?.stream.listen(null).cancel();
    }
  }

  Future<void> start(DownloadJob job) async {
    _isPaused = false;
    _isCancelled = false;
    job.status = DownloadStatus.probing;
    _emitProgress(job, DownloadStatus.probing);

    // 1. Probe remote server
    final probeResult = await probe(job.url, headers: job.headers);
    job.totalBytes = probeResult.totalBytes;
    final supportsRange = probeResult.supportsRange;
    final etag = probeResult.etag;

    final checkpointManager = CheckpointManager(
      checkpointFile: job.checkpointFile,
      partialFile: job.partialFile,
    );

    // 2. Setup or restore partitions
    List<PartRange> parts;
    final canResume = supportsRange &&
        await checkpointManager.canResume(
          expectedTotalBytes: job.totalBytes,
          etag: etag,
        );

    OffsetFileWriter writer;
    if (canResume) {
      final savedParts = await checkpointManager.loadParts();
      parts = savedParts ??
          computePartRanges(
            totalBytes: job.totalBytes,
            numberOfParts: job.numberOfConnections,
          );
      _totalDownloadedBytes =
          parts.fold(0, (acc, p) => acc + p.downloaded);
      writer = await OffsetFileWriter.open(job.partialFile, job.totalBytes, resume: true);
    } else {
      final count = supportsRange ? job.numberOfConnections.clamp(1, 32) : 1;
      parts = computePartRanges(
        totalBytes: job.totalBytes,
        numberOfParts: count,
      );
      _totalDownloadedBytes = 0;
      writer = await OffsetFileWriter.open(job.partialFile, job.totalBytes, resume: false);
      await checkpointManager.save(
        totalBytes: job.totalBytes,
        url: job.url,
        etag: etag,
        parts: parts,
      );
    }

    job.status = DownloadStatus.downloading;
    _startSpeedSampler(job);

    try {
      // 3. Launch parallel range workers with dynamic work-stealing
      if (supportsRange) {
        final initialParts = List<PartRange>.from(parts);
        await Future.wait(
          initialParts.map(
            (part) => _runWorker(
              job: job,
              initialPart: part,
              writer: writer,
              checkpointManager: checkpointManager,
              etag: etag,
              parts: parts,
            ),
          ),
        );
      } else {
        await _downloadSingleStream(
          job: job,
          writer: writer,
        );
      }

      if (_isPaused) {
        await writer.flushAndCheckpoint(() => checkpointManager.save(
              totalBytes: job.totalBytes,
              url: job.url,
              etag: etag,
              parts: parts,
            ));
        job.status = DownloadStatus.paused;
        _emitProgress(job, DownloadStatus.paused);
        await writer.close();
        return;
      }

      if (_isCancelled) {
        job.status = DownloadStatus.failed;
        _emitProgress(job, DownloadStatus.failed, errorMessage: 'Cancelled by user');
        await writer.close();
        await checkpointManager.cleanup();
        if (await job.partialFile.exists()) await job.partialFile.delete();
        return;
      }

      // 4. Download complete - flush and atomic rename
      await writer.close();
      await checkpointManager.cleanup();

      if (await job.targetFile.exists()) {
        await job.targetFile.delete();
      }
      await job.partialFile.rename(job.targetFile.path);

      job.status = DownloadStatus.completed;
      _emitProgress(job, DownloadStatus.completed);
    } catch (e) {
      job.status = DownloadStatus.failed;
      _emitProgress(job, DownloadStatus.failed, errorMessage: e.toString());
      await writer.close();
      rethrow;
    } finally {
      _progressTimer?.cancel();
    }
  }

  Future<void> _runWorker({
    required DownloadJob job,
    required PartRange initialPart,
    required OffsetFileWriter writer,
    required CheckpointManager checkpointManager,
    required String? etag,
    required List<PartRange> parts,
  }) async {
    var currentPart = initialPart;

    while (!_isPaused && !_isCancelled) {
      await _downloadPartRange(
        job: job,
        part: currentPart,
        writer: writer,
        checkpointManager: checkpointManager,
        etag: etag,
        parts: parts,
      );

      // Work-Stealing: When this part finishes, check if any other part has >= 2MB remaining
      PartRange? stolen;
      PartRange? largest;
      for (final p in parts) {
        if (!p.isComplete && p.remaining > (largest?.remaining ?? 0)) {
          largest = p;
        }
      }

      if (largest != null && largest.remaining >= 2 * 1024 * 1024) {
        stolen = largest.stealWork(minBytesToSplit: 2 * 1024 * 1024);
        if (stolen != null) {
          parts.add(stolen);
          currentPart = stolen;
          continue;
        }
      }

      // No more work to steal
      break;
    }
  }

  Future<void> _downloadPartRange({
    required DownloadJob job,
    required PartRange part,
    required OffsetFileWriter writer,
    required CheckpointManager checkpointManager,
    required String? etag,
    required List<PartRange> parts,
  }) async {
    if (part.isComplete) return;

    // Use a 256KB in-memory buffer to minimize disk I/O lock contention
    const bufferThreshold = 256 * 1024;
    final buffer = BytesBuilder(copy: false);
    var bufferStartOffset = part.currentOffset;

    while (part.remaining > 0 && !_isPaused && !_isCancelled) {
      final currentStart = part.currentOffset;
      final rangeEnd = part.endOffset;

      final res = await _dio.get<ResponseBody>(
        job.url,
        options: Options(
          headers: {
            ...job.headers,
            'Range': 'bytes=$currentStart-$rangeEnd',
            'Accept-Encoding': 'identity',
          },
          responseType: ResponseType.stream,
          validateStatus: (status) => status == 200 || status == 206,
        ),
      );

      // A server may advertise byte ranges during the probe and then ignore
      // Range on a later request (for example after a CDN edge switch). Writing
      // a 200 full-body response at a non-zero offset silently corrupts output.
      if (res.statusCode != HttpStatus.partialContent) {
        throw StateError('The server stopped honoring byte-range requests. Retry the download.');
      }
      final contentRange = res.headers.value(HttpHeaders.contentRangeHeader);
      final rangeMatch = contentRange == null
          ? null
          : RegExp(r'^bytes (\\d+)-(\\d+)/(\\d+)

      await for (final chunk in stream) {
        if (_isPaused || _isCancelled) {
          break;
        }

        final bytesToWrite = chunk.length > part.remaining ? part.remaining : chunk.length;
        if (bytesToWrite > 0) {
          final slice = chunk.length == bytesToWrite ? chunk : chunk.sublist(0, bytesToWrite);
          buffer.add(slice);
          part.downloaded += bytesToWrite;
          _totalDownloadedBytes += bytesToWrite;
        }

        // Flush buffer to disk when threshold is reached or part is completed
        if (buffer.length >= bufferThreshold || part.isComplete) {
          final data = buffer.takeBytes();
          if (data.isNotEmpty) {
            await writer.writeAt(bufferStartOffset, data);
            bufferStartOffset += data.length;
          }
        }

        checkpointCounter += bytesToWrite;
        // Checkpoint every ~2MB per part
        if (checkpointCounter >= 2 * 1024 * 1024) {
          checkpointCounter = 0;
          await writer.flushAndCheckpoint(() => checkpointManager.save(
                totalBytes: job.totalBytes,
                url: job.url,
                etag: etag,
                parts: parts,
              ));
        }

        if (part.isComplete) {
          break;
        }
      }

      // Flush any residual bytes remaining in the buffer
      if (buffer.length > 0) {
        final data = buffer.takeBytes();
        await writer.writeAt(bufferStartOffset, data);
        bufferStartOffset += data.length;
      }

      await writer.flushAndCheckpoint(() => checkpointManager.save(
            totalBytes: job.totalBytes,
            url: job.url,
            etag: etag,
            parts: parts,
          ));
    }
  }

  Future<void> _downloadSingleStream({
    required DownloadJob job,
    required OffsetFileWriter writer,
  }) async {
    final res = await _dio.get<ResponseBody>(
      job.url,
      options: Options(
        headers: job.headers,
        responseType: ResponseType.stream,
      ),
    );

    final stream = res.data?.stream;
    if (stream == null) throw StateError('Empty response stream');

    const bufferThreshold = 256 * 1024;
    final buffer = BytesBuilder(copy: false);
    var bufferStartOffset = 0;

    await for (final chunk in stream) {
      if (_isPaused || _isCancelled) break;

      buffer.add(chunk);
      _totalDownloadedBytes += chunk.length;

      if (buffer.length >= bufferThreshold) {
        final data = buffer.takeBytes();
        await writer.writeAt(bufferStartOffset, data);
        bufferStartOffset += data.length;
      }
    }

    if (buffer.length > 0) {
      final data = buffer.takeBytes();
      await writer.writeAt(bufferStartOffset, data);
      bufferStartOffset += data.length;
    }
  }

  void _startSpeedSampler(DownloadJob job) {
    _lastSpeedSampleTime = DateTime.now();
    _lastSpeedSampleBytes = _totalDownloadedBytes;

    _progressTimer = Timer.periodic(const Duration(milliseconds: 250), (_) {
      final now = DateTime.now();
      final elapsedMs = now.difference(_lastSpeedSampleTime).inMilliseconds;
      if (elapsedMs > 0) {
        final bytesDelta = _totalDownloadedBytes - _lastSpeedSampleBytes;
        _currentSpeed = (bytesDelta / elapsedMs) * 1000.0;
        _lastSpeedSampleTime = now;
        _lastSpeedSampleBytes = _totalDownloadedBytes;
      }
      _emitProgress(job, job.status);
    });
  }

  void _emitProgress(DownloadJob job, DownloadStatus status, {String? errorMessage}) {
    if (_progressController.isClosed) return;

    final total = job.totalBytes > 0 ? job.totalBytes : 1;
    final pct = (_totalDownloadedBytes / total) * 100.0;

    Duration? eta;
    if (_currentSpeed > 0 && job.totalBytes > _totalDownloadedBytes) {
      final remainingBytes = job.totalBytes - _totalDownloadedBytes;
      eta = Duration(seconds: (remainingBytes / _currentSpeed).ceil());
    }

    _progressController.add(
      DownloadProgress(
        downloadedBytes: _totalDownloadedBytes,
        totalBytes: job.totalBytes,
        speedBytesPerSec: _currentSpeed,
        percentage: pct.clamp(0.0, 100.0),
        status: status,
        eta: eta,
        errorMessage: errorMessage,
      ),
    );
  }

  void pause() {
    _isPaused = true;
  }

  void cancel() {
    _isCancelled = true;
  }

  void dispose() {
    _progressTimer?.cancel();
    _dio.close(force: true);
    _progressController.close();
  }
}
).firstMatch(contentRange.trim());
      if (rangeMatch == null) {
        throw StateError('The server returned an invalid Content-Range header.');
      }
      final responseStart = int.parse(rangeMatch.group(1)!);
      final responseEnd = int.parse(rangeMatch.group(2)!);
      final responseTotal = int.parse(rangeMatch.group(3)!);
      if (responseStart != currentStart ||
          responseEnd < responseStart ||
          responseEnd > rangeEnd ||
          responseTotal != job.totalBytes) {
        throw StateError('The server returned a mismatched byte range; refusing to write corrupt data.');
      }

      final stream = res.data?.stream;
      if (stream == null) {
        throw StateError('Empty response stream for part ${part.partIndex}');
      }

      var checkpointCounter = 0;

      await for (final chunk in stream) {
        if (_isPaused || _isCancelled) {
          break;
        }

        final bytesToWrite = chunk.length > part.remaining ? part.remaining : chunk.length;
        if (bytesToWrite > 0) {
          final slice = chunk.length == bytesToWrite ? chunk : chunk.sublist(0, bytesToWrite);
          buffer.add(slice);
          part.downloaded += bytesToWrite;
          _totalDownloadedBytes += bytesToWrite;
        }

        // Flush buffer to disk when threshold is reached or part is completed
        if (buffer.length >= bufferThreshold || part.isComplete) {
          final data = buffer.takeBytes();
          if (data.isNotEmpty) {
            await writer.writeAt(bufferStartOffset, data);
            bufferStartOffset += data.length;
          }
        }

        checkpointCounter += bytesToWrite;
        // Checkpoint every ~2MB per part
        if (checkpointCounter >= 2 * 1024 * 1024) {
          checkpointCounter = 0;
          await writer.flushAndCheckpoint(() => checkpointManager.save(
                totalBytes: job.totalBytes,
                url: job.url,
                etag: etag,
                parts: parts,
              ));
        }

        if (part.isComplete) {
          break;
        }
      }

      // Flush any residual bytes remaining in the buffer
      if (buffer.length > 0) {
        final data = buffer.takeBytes();
        await writer.writeAt(bufferStartOffset, data);
        bufferStartOffset += data.length;
      }

      await writer.flushAndCheckpoint(() => checkpointManager.save(
            totalBytes: job.totalBytes,
            url: job.url,
            etag: etag,
            parts: parts,
          ));
    }
  }

  Future<void> _downloadSingleStream({
    required DownloadJob job,
    required OffsetFileWriter writer,
  }) async {
    final res = await _dio.get<ResponseBody>(
      job.url,
      options: Options(
        headers: job.headers,
        responseType: ResponseType.stream,
      ),
    );

    final stream = res.data?.stream;
    if (stream == null) throw StateError('Empty response stream');

    const bufferThreshold = 256 * 1024;
    final buffer = BytesBuilder(copy: false);
    var bufferStartOffset = 0;

    await for (final chunk in stream) {
      if (_isPaused || _isCancelled) break;

      buffer.add(chunk);
      _totalDownloadedBytes += chunk.length;

      if (buffer.length >= bufferThreshold) {
        final data = buffer.takeBytes();
        await writer.writeAt(bufferStartOffset, data);
        bufferStartOffset += data.length;
      }
    }

    if (buffer.length > 0) {
      final data = buffer.takeBytes();
      await writer.writeAt(bufferStartOffset, data);
      bufferStartOffset += data.length;
    }
  }

  void _startSpeedSampler(DownloadJob job) {
    _lastSpeedSampleTime = DateTime.now();
    _lastSpeedSampleBytes = _totalDownloadedBytes;

    _progressTimer = Timer.periodic(const Duration(milliseconds: 250), (_) {
      final now = DateTime.now();
      final elapsedMs = now.difference(_lastSpeedSampleTime).inMilliseconds;
      if (elapsedMs > 0) {
        final bytesDelta = _totalDownloadedBytes - _lastSpeedSampleBytes;
        _currentSpeed = (bytesDelta / elapsedMs) * 1000.0;
        _lastSpeedSampleTime = now;
        _lastSpeedSampleBytes = _totalDownloadedBytes;
      }
      _emitProgress(job, job.status);
    });
  }

  void _emitProgress(DownloadJob job, DownloadStatus status, {String? errorMessage}) {
    if (_progressController.isClosed) return;

    final total = job.totalBytes > 0 ? job.totalBytes : 1;
    final pct = (_totalDownloadedBytes / total) * 100.0;

    Duration? eta;
    if (_currentSpeed > 0 && job.totalBytes > _totalDownloadedBytes) {
      final remainingBytes = job.totalBytes - _totalDownloadedBytes;
      eta = Duration(seconds: (remainingBytes / _currentSpeed).ceil());
    }

    _progressController.add(
      DownloadProgress(
        downloadedBytes: _totalDownloadedBytes,
        totalBytes: job.totalBytes,
        speedBytesPerSec: _currentSpeed,
        percentage: pct.clamp(0.0, 100.0),
        status: status,
        eta: eta,
        errorMessage: errorMessage,
      ),
    );
  }

  void pause() {
    _isPaused = true;
  }

  void cancel() {
    _isCancelled = true;
  }

  void dispose() {
    _progressTimer?.cancel();
    _dio.close(force: true);
    _progressController.close();
  }
}
