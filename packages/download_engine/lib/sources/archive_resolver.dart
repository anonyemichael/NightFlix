import 'dart:convert';
import 'package:dio/dio.dart';
import 'movie_source_resolver.dart';

class InternetArchiveMovieResolver implements MovieSourceResolver {
  final Dio _dio;

  InternetArchiveMovieResolver({Dio? dio})
      : _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 15),
                receiveTimeout: const Duration(seconds: 20),
                headers: {
                  'User-Agent':
                      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/128.0.0.0 Safari/537.36',
                },
              ),
            );

  @override
  Future<List<MovieCandidate>> search(String query) async {
    final cleanQuery = query.trim().replaceAll(RegExp(r'[^a-zA-Z0-9\s]'), ' ');
    final url =
        'https://archive.org/advancedsearch.php?q=mediatype:movies AND title:($cleanQuery)&fl[]=identifier,title,description,year,downloads&sort[]=downloads desc&output=json&rows=10';

    try {
      final res = await _dio.get(url);
      final data = res.data;
      final Map<String, dynamic> jsonMap = data is String ? jsonDecode(data) : data as Map<String, dynamic>;
      final docs = jsonMap['response']?['docs'] as List<dynamic>? ?? [];

      return docs.map((doc) {
        final map = doc as Map<String, dynamic>;
        final id = map['identifier']?.toString() ?? '';
        final title = map['title']?.toString() ?? id;
        final year = map['year']?.toString();
        final desc = map['description']?.toString();

        return MovieCandidate(
          id: id,
          title: title,
          releaseDate: year != null ? '$year-01-01' : null,
          posterUrl: 'https://archive.org/services/img/$id',
          detailPath: id,
          description: desc,
          source: 'archive',
        );
      }).toList();
    } catch (_) {
      return [];
    }
  }

  @override
  Future<MovieResolutionResult> resolve(
    MovieCandidate candidate, {
    int preferredResolution = 720,
  }) async {
    final metaUrl = 'https://archive.org/metadata/${candidate.id}/files';
    final res = await _dio.get(metaUrl);
    final data = res.data;
    final Map<String, dynamic> jsonMap = data is String ? jsonDecode(data) : data as Map<String, dynamic>;
    final files = jsonMap['result'] as List<dynamic>? ?? [];

    final streams = <ResolvedVideoStream>[];
    String? torrentUrl;

    for (final f in files) {
      final map = f as Map<String, dynamic>;
      final name = map['name']?.toString() ?? '';
      final lowerName = name.toLowerCase();

      if (lowerName.endsWith('.torrent') && torrentUrl == null) {
        torrentUrl = 'https://archive.org/download/${candidate.id}/${Uri.encodeComponent(name)}';
      }

      // Look for video media
      if (lowerName.endsWith('.mp4') || lowerName.endsWith('.mkv') || lowerName.endsWith('.ogv')) {
        // Exclude thumbnails and small sample previews
        if (lowerName.contains('.thumbs') || lowerName.contains('_512kb')) continue;

        final sizeStr = map['size']?.toString();
        final size = sizeStr != null ? int.tryParse(sizeStr) : null;
        final heightStr = map['height']?.toString();
        var resolution = heightStr != null ? int.tryParse(heightStr) ?? 720 : 720;

        if (lowerName.contains('1080p') || lowerName.contains('1080')) {
          resolution = 1080;
        } else if (lowerName.contains('720p') || lowerName.contains('720')) {
          resolution = 720;
        } else if (lowerName.contains('480p') || lowerName.contains('480')) {
          resolution = 480;
        } else if (lowerName.contains('360p') || lowerName.contains('360')) {
          resolution = 360;
        }

        final downloadUrl = 'https://archive.org/download/${candidate.id}/${Uri.encodeComponent(name)}';
        final format = lowerName.split('.').last;

        streams.add(
          ResolvedVideoStream(
            url: downloadUrl,
            resolution: resolution,
            sizeBytes: size,
            format: format,
            isVip: false,
            codecName: map['format']?.toString(),
          ),
        );
      }
    }

    streams.sort((a, b) => b.resolution.compareTo(a.resolution));

    ResolvedVideoStream? chosen;
    if (streams.isNotEmpty) {
      chosen = streams.firstWhere(
        (s) => s.resolution == preferredResolution,
        orElse: () => streams.firstWhere(
          (s) => s.resolution <= preferredResolution,
          orElse: () => streams.first,
        ),
      );
    }

    return MovieResolutionResult(
      movie: candidate,
      streams: streams,
      selectedStream: chosen,
      torrentUrl: torrentUrl,
    );
  }
}
