import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'download_models.dart';

class HlsQualityVariant {
  final int bandwidth;
  final int? resolutionHeight;
  final String url;

  const HlsQualityVariant({
    required this.bandwidth,
    this.resolutionHeight,
    required this.url,
  });
}

class HlsStreamProgress {
  final int downloadedSegments;
  final int totalSegments;
  final int downloadedBytes;
  final double speedBytesPerSec;
  final DownloadStatus status;

  const HlsStreamProgress({
    required this.downloadedSegments,
    required this.totalSegments,
    required this.downloadedBytes,
    required this.speedBytesPerSec,
    required this.status,
  });

  double get fraction => totalSegments > 0 ? downloadedSegments / totalSegments : 0.0;
  double get percentage => fraction * 100.0;
}

class HlsStreamDownloadEngine {
  final Dio _dio;
  final StreamController<HlsStreamProgress> _progressController =
      StreamController<HlsStreamProgress>.broadcast();

  bool _isCancelled = false;

  HlsStreamDownloadEngine({Dio? dio})
      : _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 15),
                receiveTimeout: const Duration(seconds: 20),
                headers: {
                  'User-Agent':
                      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/128.0.0.0 Safari/537.36',
                  'Accept': '*/*',
                },
              ),
            );

  Stream<HlsStreamProgress> get progressStream => _progressController.stream;

  Future<void> download({
    required String m3u8Url,
    required File targetFile,
    int preferredResolution = 720,
    int concurrentWorkers = 8,
  }) async {
    _isCancelled = false;

    // 1. Fetch Master or Media Playlist
    final mediaPlaylistUrl = await _resolveMediaPlaylist(m3u8Url, preferredResolution);

    // 2. Parse Segment URLs
    final segments = await _extractSegments(mediaPlaylistUrl);
    if (segments.isEmpty) {
      throw StateError('No playable video segments found in HLS playlist: $mediaPlaylistUrl');
    }

    // Ensure target output folder exists
    final parent = targetFile.parent;
    if (!await parent.exists()) {
      await parent.create(recursive: true);
    }

    final totalSegments = segments.length;
    var downloadedSegments = 0;
    var totalDownloadedBytes = 0;

    final segmentDataMap = <int, Uint8List>{};
    var nextSegmentToWrite = 0;

    final fileSink = targetFile.openWrite();
    final speedStopwatch = Stopwatch()..start();
    var lastBytes = 0;
    var lastTime = 0;
    var currentSpeed = 0.0;

    var segmentIndex = 0;

    Object? segmentFailure;

    Future<void> worker() async {
      while (true) {
        if (_isCancelled) break;
        if (segmentIndex >= totalSegments) break;
        final currentIdx = segmentIndex++;
        final segUrl = segments[currentIdx];
        Object? lastError;

        // Retry each segment twice after the initial request. A failed segment
        // must fail the playlist instead of being silently treated as complete.
        for (var attempt = 0; attempt < 3; attempt++) {
          if (_isCancelled) break;
          try {
            final res = await _dio.get<List<int>>(
              segUrl,
              options: Options(responseType: ResponseType.bytes),
            );
            if (res.data == null || res.data!.isEmpty) {
              throw StateError('The HLS segment response was empty.');
            }

            final bytes = Uint8List.fromList(res.data!);
            segmentDataMap[currentIdx] = bytes;
            totalDownloadedBytes += bytes.length;
            downloadedSegments++;

            // Stream contiguous segments to disk
            while (segmentDataMap.containsKey(nextSegmentToWrite)) {
              final readyBytes = segmentDataMap.remove(nextSegmentToWrite)!;
              fileSink.add(readyBytes);
              nextSegmentToWrite++;
            }

            final now = speedStopwatch.elapsedMilliseconds;
            if (now - lastTime >= 500) {
              final deltaB = totalDownloadedBytes - lastBytes;
              final deltaT = (now - lastTime) / 1000.0;
              currentSpeed = deltaT > 0 ? deltaB / deltaT : 0.0;
              lastBytes = totalDownloadedBytes;
              lastTime = now;
            }

            _progressController.add(
              HlsStreamProgress(
                downloadedSegments: downloadedSegments,
                totalSegments: totalSegments,
                downloadedBytes: totalDownloadedBytes,
                speedBytesPerSec: currentSpeed,
                status: DownloadStatus.downloading,
              ),
            );
            lastError = null;
            break;
          } catch (error) {
            lastError = error;
            if (attempt < 2 && !_isCancelled) {
              await Future<void>.delayed(
                Duration(milliseconds: 250 * (1 << attempt)),
              );
            }
          }
        }

        if (lastError != null && !_isCancelled) {
          segmentFailure ??= StateError(
            'HLS segment failed after 3 attempts: $lastError',
          );
        }
      }
    }

    final workers = List.generate(concurrentWorkers, (_) => worker());
    await Future.wait(workers);

    // Flush any remaining contiguous segments before reporting a failure.
    while (segmentDataMap.containsKey(nextSegmentToWrite)) {
      final readyBytes = segmentDataMap.remove(nextSegmentToWrite)!;
      fileSink.add(readyBytes);
      nextSegmentToWrite++;
    }

    await fileSink.flush();
    await fileSink.close();

    if (segmentFailure != null && !_isCancelled) {
      throw segmentFailure!;
    }

    _progressController.add(
      HlsStreamProgress(
        downloadedSegments: downloadedSegments,
        totalSegments: totalSegments,
        downloadedBytes: totalDownloadedBytes,
        speedBytesPerSec: 0.0,
        status: DownloadStatus.completed,
      ),
    );
  }

  Future<String> _resolveMediaPlaylist(String m3u8Url, int preferredResolution) async {
    final res = await _dio.get<String>(m3u8Url);
    final content = res.data ?? '';

    if (!content.contains('#EXT-X-STREAM-INF')) {
      // Direct media playlist
      return m3u8Url;
    }

    final lines = content.split('\n');
    final variants = <HlsQualityVariant>[];

    for (var i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      if (line.startsWith('#EXT-X-STREAM-INF:')) {
        final bwMatch = RegExp(r'BANDWIDTH=(\d+)').firstMatch(line);
        final resMatch = RegExp(r'RESOLUTION=\d+x(\d+)').firstMatch(line);

        final bw = bwMatch != null ? int.parse(bwMatch.group(1)!) : 0;
        final resH = resMatch != null ? int.parse(resMatch.group(1)!) : null;

        if (i + 1 < lines.length) {
          final uriLine = lines[i + 1].trim();
          if (uriLine.isNotEmpty && !uriLine.startsWith('#')) {
            final resolvedUrl = _resolveUrl(m3u8Url, uriLine);
            variants.add(HlsQualityVariant(
              bandwidth: bw,
              resolutionHeight: resH,
              url: resolvedUrl,
            ));
          }
        }
      }
    }

    if (variants.isEmpty) return m3u8Url;

    variants.sort((a, b) => (b.resolutionHeight ?? 0).compareTo(a.resolutionHeight ?? 0));

    HlsQualityVariant? chosen;
    for (final v in variants) {
      if (v.resolutionHeight != null && v.resolutionHeight! <= preferredResolution) {
        chosen = v;
        break;
      }
    }
    chosen ??= variants.first;
    return chosen.url;
  }

  Future<List<String>> _extractSegments(String mediaPlaylistUrl) async {
    final res = await _dio.get<String>(mediaPlaylistUrl);
    final content = res.data ?? '';
    final lines = content.split('\n');
    final segments = <String>[];

    for (final line in lines) {
      final trimmed = line.trim();
      if (trimmed.isNotEmpty && !trimmed.startsWith('#')) {
        segments.add(_resolveUrl(mediaPlaylistUrl, trimmed));
      }
    }

    return segments;
  }

  String _resolveUrl(String baseUrl, String relativeOrAbsolute) {
    if (relativeOrAbsolute.startsWith('http://') || relativeOrAbsolute.startsWith('https://')) {
      return relativeOrAbsolute;
    }
    final baseUri = Uri.parse(baseUrl);
    return baseUri.resolve(relativeOrAbsolute).toString();
  }

  void cancel() {
    _isCancelled = true;
  }

  void dispose() {
    cancel();
    _progressController.close();
  }
}
