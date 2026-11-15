import 'dart:convert';
import 'package:dio/dio.dart';
import 'movie_source_resolver.dart';

class OmniSaveMovieResolver implements MovieSourceResolver {
  static const String _apiBase = 'https://h5-api.aoneroom.com';
  final Dio _dio;
  String? _guestToken;

  OmniSaveMovieResolver({Dio? dio})
      : _dio = dio ??
            Dio(
              BaseOptions(
                baseUrl: _apiBase,
                headers: {
                  'X-Source': 'downloader',
                  'X-Site-Domain': 'videodownloader.site',
                  'x-request-lang': 'en',
                  'Content-Type': 'application/json',
                },
                connectTimeout: const Duration(seconds: 15),
                receiveTimeout: const Duration(seconds: 20),
              ),
            );

  Future<String>? _tokenFuture;

  Future<String> _ensureToken() async {
    if (_guestToken != null) return _guestToken!;
    if (_tokenFuture != null) return _tokenFuture!;

    _tokenFuture = _fetchGuestToken();
    try {
      final token = await _tokenFuture!;
      _guestToken = token;
      return token;
    } finally {
      _tokenFuture = null;
    }
  }

  Future<String> _fetchGuestToken() async {
    final res = await _dio.get('/wefeed-h5api-bff/country-code');
    final userHeader = res.headers.value('x-user');
    String? token;
    if (userHeader != null) {
      try {
        final decoded = jsonDecode(userHeader) as Map<String, dynamic>;
        token = decoded['token'] as String?;
      } catch (_) {}
    }

    if (token == null) {
      final cookies = res.headers['set-cookie'] ?? [];
      for (final cookie in cookies) {
        final match = RegExp(r'token=([^;]+)').firstMatch(cookie);
        if (match != null) {
          token = match.group(1);
          break;
        }
      }
    }

    if (token == null) {
      throw StateError('Failed to negotiate guest session with videodownloader.site engine.');
    }

    return token;
  }

  @override
  Future<List<MovieCandidate>> search(String query) async {
    final token = await _ensureToken();

    final res = await _dio.post(
      '/wefeed-h5api-bff/subject/search',
      data: {
        'keyword': query.trim(),
        'page': 1,
        'perPage': 10,
        'subjectType': 1, // 1 = Movie, 2 = TV, 3 = Anime
      },
      options: Options(
        headers: {
          'Authorization': 'Bearer $token',
        },
      ),
    );

    final data = res.data;
    if (data is! Map<String, dynamic> || data['code'] != 0) {
      return [];
    }

    final payload = data['data'] as Map<String, dynamic>?;
    final items = payload?['items'] as List<dynamic>? ?? [];

    final candidates = items.map((item) {
      final map = item as Map<String, dynamic>;
      final cover = map['cover'] as Map<String, dynamic>?;
      final ratingStr = map['imdbRatingValue']?.toString();
      final genresStr = map['genre']?.toString();

      return MovieCandidate(
        id: map['subjectId']?.toString() ?? '',
        title: map['title']?.toString() ?? 'Untitled',
        releaseDate: map['releaseDate']?.toString(),
        posterUrl: cover?['url']?.toString(),
        detailPath: map['detailPath']?.toString(),
        rating: ratingStr != null ? double.tryParse(ratingStr) : null,
        genres: genresStr != null
            ? genresStr.split(',').map((g) => g.trim()).toList()
            : [],
        description: map['description']?.toString(),
        source: 'omnisave',
      );
    }).toList();

    // Re-rank results: push titles that actually match search query words to the top
    final queryTokens = query
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((t) => t.length >= 3)
        .toList();

    if (queryTokens.isNotEmpty) {
      candidates.sort((a, b) {
        final aTitle = a.title.toLowerCase();
        final bTitle = b.title.toLowerCase();
        final aScore = queryTokens.where(aTitle.contains).length;
        final bScore = queryTokens.where(bTitle.contains).length;
        return bScore.compareTo(aScore);
      });
    }

    return candidates;
  }

  @override
  Future<MovieResolutionResult> resolve(
    MovieCandidate candidate, {
    int preferredResolution = 720,
  }) async {
    final token = await _ensureToken();
    final detailPath = candidate.detailPath ?? '';

    // 1. Fetch Movie Detail to inspect seasons and available episodes
    var seasonNum = 0;
    var episodeNum = 1;

    if (detailPath.isNotEmpty) {
      try {
        final detailRes = await _dio.get(
          '/wefeed-h5api-bff/detail',
          queryParameters: {'detailPath': detailPath},
          options: Options(headers: {'Authorization': 'Bearer $token'}),
        );
        final detailData = detailRes.data['data'] as Map<String, dynamic>?;
        final seasons = detailData?['resource']?['seasons'] as List<dynamic>?;
        if (seasons != null && seasons.isNotEmpty) {
          final firstSeason = seasons.first as Map<String, dynamic>;
          seasonNum = firstSeason['se'] as int? ?? 0;
          final resolutions = firstSeason['resolutions'] as List<dynamic>?;
          if (resolutions != null && resolutions.isNotEmpty) {
            episodeNum = resolutions.first['epNum'] as int? ?? 1;
          }
        }
      } catch (_) {}
    }

    // 2. Fetch direct download links
    final dlRes = await _dio.get(
      '/wefeed-h5api-bff/subject/download',
      queryParameters: {
        'subjectId': candidate.id,
        'se': seasonNum,
        'ep': episodeNum,
        'detailPath': detailPath,
        'supportCodecs[h264]': 1,
      },
      options: Options(headers: {'Authorization': 'Bearer $token'}),
    );

    final dlData = dlRes.data['data'] as Map<String, dynamic>?;
    final downloads = dlData?['downloads'] as List<dynamic>? ?? [];
    final captions = dlData?['captions'] as List<dynamic>? ?? [];

    final streams = <ResolvedVideoStream>[];
    for (final d in downloads) {
      final map = d as Map<String, dynamic>;
      final url = map['url']?.toString();
      final res = map['resolution'] as int? ?? 720;
      final size = map['size'] as int?;
      final format = map['format']?.toString() ?? 'mp4';
      final isVip = map['vipLocked'] == true || map['vip_locked'] == true;
      final codec = map['codecName']?.toString();

      if (url != null && url.isNotEmpty) {
        streams.add(
          ResolvedVideoStream(
            url: url,
            resolution: res,
            sizeBytes: size,
            format: format,
            isVip: isVip,
            codecName: codec,
          ),
        );
      }
    }

    // Sort by resolution descending (1080p -> 720p -> 480p)
    streams.sort((a, b) => b.resolution.compareTo(a.resolution));

    ResolvedVideoStream? chosen;
    if (streams.isNotEmpty) {
      final nonVip = streams.where((s) => !s.isVip).toList();
      final pool = nonVip.isNotEmpty ? nonVip : streams;
      chosen = pool.firstWhere(
        (s) => s.resolution == preferredResolution,
        orElse: () => pool.firstWhere(
          (s) => s.resolution <= preferredResolution,
          orElse: () => pool.first,
        ),
      );
    }

    final subtitles = captions.map((c) {
      final map = c as Map<String, dynamic>;
      return SubtitleTrack(
        language: map['lanName']?.toString() ?? 'Unknown',
        url: map['url']?.toString() ?? '',
      );
    }).toList();

    return MovieResolutionResult(
      movie: candidate,
      streams: streams,
      subtitles: subtitles,
      selectedStream: chosen,
    );
  }
}
