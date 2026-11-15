import 'dart:convert';
import 'package:dio/dio.dart';
import 'movie_source_resolver.dart';

class NasaVideoResolver implements MovieSourceResolver {
  final Dio _dio;

  NasaVideoResolver({Dio? dio})
      : _dio = dio ??
            Dio(
              BaseOptions(
                baseUrl: 'https://images-api.nasa.gov',
                connectTimeout: const Duration(seconds: 15),
                receiveTimeout: const Duration(seconds: 20),
              ),
            );

  @override
  Future<List<MovieCandidate>> search(String query) async {
    final cleanQuery = query.replaceAll(RegExp(r'[^a-zA-Z0-9\s]'), ' ').trim();
    try {
      final res = await _dio.get(
        '/search',
        queryParameters: {
          'q': cleanQuery,
          'media_type': 'video',
        },
      );

      final data = res.data;
      final Map<String, dynamic> jsonMap = data is String ? jsonDecode(data) : data as Map<String, dynamic>;
      final items = jsonMap['collection']?['items'] as List<dynamic>? ?? [];

      final candidates = <MovieCandidate>[];
      for (final item in items.take(10)) {
        final itemMap = item as Map<String, dynamic>;
        final dataList = itemMap['data'] as List<dynamic>?;
        if (dataList == null || dataList.isEmpty) continue;
        final info = dataList.first as Map<String, dynamic>;

        final nasaId = info['nasa_id']?.toString() ?? '';
        final title = info['title']?.toString() ?? nasaId;
        final dateCreated = info['date_created']?.toString();
        final desc = info['description']?.toString();
        final links = itemMap['links'] as List<dynamic>?;
        final posterUrl = links?.isNotEmpty == true ? links!.first['href']?.toString() : null;
        final manifestHref = itemMap['href']?.toString();

        candidates.add(
          MovieCandidate(
            id: nasaId,
            title: title,
            releaseDate: dateCreated?.split('T').first,
            posterUrl: posterUrl,
            detailPath: manifestHref,
            description: desc,
            source: 'nasa',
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
    final manifestHref = candidate.detailPath;
    if (manifestHref == null || manifestHref.isEmpty) {
      return MovieResolutionResult(movie: candidate, streams: []);
    }

    try {
      final res = await _dio.get(manifestHref);
      final List<dynamic> urls = res.data is String ? jsonDecode(res.data) : res.data as List<dynamic>;

      final streams = <ResolvedVideoStream>[];
      for (final u in urls) {
        final urlStr = u.toString();
        if (!urlStr.endsWith('.mp4')) continue;

        int res = 480;
        if (urlStr.contains('~orig.mp4')) {
          res = 1080;
        } else if (urlStr.contains('~large.mp4')) {
          res = 720;
        } else if (urlStr.contains('~medium.mp4')) {
          res = 480;
        } else if (urlStr.contains('~small.mp4') || urlStr.contains('~mobile.mp4')) {
          res = 360;
        }

        // Convert http to https if necessary
        final secureUrl = urlStr.replaceFirst('http://', 'https://');
        streams.add(ResolvedVideoStream(
          url: secureUrl,
          resolution: res,
          format: 'mp4',
          isVip: false,
        ));
      }

      // Sort descending by resolution
      streams.sort((a, b) => b.resolution.compareTo(a.resolution));

      ResolvedVideoStream? best;
      for (final s in streams) {
        if (s.resolution <= preferredResolution) {
          best = s;
          break;
        }
      }
      best ??= streams.isNotEmpty ? streams.first : null;

      return MovieResolutionResult(
        movie: candidate,
        streams: streams,
        selectedStream: best,
      );
    } catch (_) {
      return MovieResolutionResult(movie: candidate, streams: []);
    }
  }
}
