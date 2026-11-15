import 'package:dio/dio.dart';

enum StreamType { hls, progressiveMp4, unknown }

class ExtractedVideoStream {
  final String url;
  final StreamType type;
  final String label;

  const ExtractedVideoStream({
    required this.url,
    required this.type,
    required this.label,
  });

  @override
  String toString() => '[$type] $label ($url)';
}

class WebStreamExtractor {
  final Dio _dio;

  WebStreamExtractor({Dio? dio})
      : _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 15),
                receiveTimeout: const Duration(seconds: 20),
                headers: {
                  'User-Agent':
                      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/128.0.0.0 Safari/537.36',
                  'Accept': 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
                },
              ),
            );

  static final RegExp _m3u8Regex =
      RegExp(r'''https?://[^\s"'<>]+\.m3u8(?:\?[^\s"'<>]*)?''', caseSensitive: false);
  static final RegExp _videoRegex =
      RegExp(r'''https?://[^\s"'<>]+\.(?:mp4|mkv|webm)(?:\?[^\s"'<>]*)?''', caseSensitive: false);
  static final RegExp _videoSrcRegex =
      RegExp(r'''<video[^>]+src=["']([^"']+)["']''', caseSensitive: false);
  static final RegExp _sourceSrcRegex =
      RegExp(r'''<source[^>]+src=["']([^"']+)["']''', caseSensitive: false);

  Future<List<ExtractedVideoStream>> extractStreamsFromPage(String pageUrl) async {
    final results = <ExtractedVideoStream>[];
    final seenUrls = <String>{};

    void addResult(String url, StreamType type, String label) {
      if (!seenUrls.contains(url)) {
        seenUrls.add(url);
        results.add(ExtractedVideoStream(url: url, type: type, label: label));
      }
    }

    // Direct check if URL is already an m3u8 or video file
    final lower = pageUrl.toLowerCase();
    if (lower.contains('.m3u8')) {
      addResult(pageUrl, StreamType.hls, 'Direct HLS Stream');
      return results;
    } else if (lower.contains('.mp4') || lower.contains('.mkv') || lower.contains('.webm')) {
      addResult(pageUrl, StreamType.progressiveMp4, 'Direct Video Stream');
      return results;
    }

    try {
      final res = await _dio.get<String>(pageUrl);
      final html = res.data ?? '';

      // 1. Check HTML5 Video tags
      for (final match in _videoSrcRegex.allMatches(html)) {
        final src = match.group(1);
        if (src != null) {
          final resolved = _resolveUrl(pageUrl, src);
          final isHls = resolved.toLowerCase().contains('.m3u8');
          addResult(
            resolved,
            isHls ? StreamType.hls : StreamType.progressiveMp4,
            isHls ? 'HTML5 Video HLS' : 'HTML5 Video Stream',
          );
        }
      }

      // 2. Check HTML5 Source tags
      for (final match in _sourceSrcRegex.allMatches(html)) {
        final src = match.group(1);
        if (src != null) {
          final resolved = _resolveUrl(pageUrl, src);
          final isHls = resolved.toLowerCase().contains('.m3u8');
          addResult(
            resolved,
            isHls ? StreamType.hls : StreamType.progressiveMp4,
            isHls ? 'HTML5 Source HLS' : 'HTML5 Source Stream',
          );
        }
      }

      // 3. Regex match for embedded .m3u8 player manifests
      for (final match in _m3u8Regex.allMatches(html)) {
        final url = match.group(0);
        if (url != null) {
          addResult(url, StreamType.hls, 'Embedded HLS Stream');
        }
      }

      // 4. Regex match for embedded video direct links (.mp4, .mkv, .webm)
      for (final match in _videoRegex.allMatches(html)) {
        final url = match.group(0);
        if (url != null) {
          addResult(url, StreamType.progressiveMp4, 'Embedded Video Stream');
        }
      }
    } catch (_) {}

    return results;
  }

  String _resolveUrl(String baseUrl, String relativeOrAbsolute) {
    if (relativeOrAbsolute.startsWith('http://') || relativeOrAbsolute.startsWith('https://')) {
      return relativeOrAbsolute;
    }
    final baseUri = Uri.parse(baseUrl);
    return baseUri.resolve(relativeOrAbsolute).toString();
  }
}
