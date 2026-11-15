import 'dart:convert';
import 'package:dio/dio.dart';
import 'movie_source_resolver.dart';

class WikimediaMovieResolver implements MovieSourceResolver {
  final Dio _dio;

  WikimediaMovieResolver({Dio? dio})
      : _dio = dio ??
            Dio(
              BaseOptions(
                baseUrl: 'https://commons.wikimedia.org',
                connectTimeout: const Duration(seconds: 15),
                receiveTimeout: const Duration(seconds: 20),
                headers: {
                  'User-Agent': 'MovieDownloadEngine/1.0 (Open Source Research)',
                },
              ),
            );

  @override
  Future<List<MovieCandidate>> search(String query) async {
    final cleanQuery = query.replaceAll(RegExp(r'[^a-zA-Z0-9\s]'), ' ').trim();
    try {
      final res = await _dio.get(
        '/w/api.php',
        queryParameters: {
          'action': 'query',
          'generator': 'search',
          'gsrsearch': 'filetype:video $cleanQuery',
          'gsrnamespace': '6', // File namespace
          'prop': 'imageinfo',
          'iiprop': 'url|size|mime|extmetadata',
          'format': 'json',
        },
      );

      final data = res.data;
      final Map<String, dynamic> jsonMap = data is String ? jsonDecode(data) : data as Map<String, dynamic>;
      final queryObj = jsonMap['query'] as Map<String, dynamic>?;
      final pages = queryObj?['pages'] as Map<String, dynamic>?;
      if (pages == null) return [];

      final candidates = <MovieCandidate>[];
      for (final entry in pages.entries) {
        final page = entry.value as Map<String, dynamic>;
        final title = (page['title'] as String? ?? '').replaceFirst('File:', '').trim();
        final imgInfoList = page['imageinfo'] as List<dynamic>?;
        if (imgInfoList == null || imgInfoList.isEmpty) continue;
        final info = imgInfoList.first as Map<String, dynamic>;
        final url = info['url']?.toString();
        final mime = info['mime']?.toString() ?? '';
        final sizeBytes = info['size'] as int?;

        if (url == null || !mime.startsWith('video/')) continue;

        candidates.add(
          MovieCandidate(
            id: entry.key,
            title: title,
            releaseDate: null,
            posterUrl: info['descriptionurl']?.toString(),
            detailPath: url,
            description: 'Wikimedia Video: $mime, ${((sizeBytes ?? 0) / (1024 * 1024)).toStringAsFixed(1)} MB',
            source: 'wikimedia',
          ),
        );
      }

      return candidates;
    } catch (_) {
      return [];
    }
  }

  @override
  Future<MovieResolutionResult> resolve(
    MovieCandidate candidate, {
    int preferredResolution = 720,
  }) async {
    final directUrl = candidate.detailPath;
    if (directUrl == null || directUrl.isEmpty) {
      return MovieResolutionResult(movie: candidate, streams: []);
    }

    final ext = directUrl.split('.').last.split('?').first.toLowerCase();
    final stream = ResolvedVideoStream(
      url: directUrl,
      resolution: preferredResolution,
      format: ext.isEmpty ? 'mp4' : ext,
      isVip: false,
    );

    return MovieResolutionResult(
      movie: candidate,
      streams: [stream],
      selectedStream: stream,
    );
  }
}
