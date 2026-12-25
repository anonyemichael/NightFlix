import 'package:dio/dio.dart';
import '../sources/movie_source_resolver.dart';
import 'anitomy_parser.dart';

class NyaaAnimeResolver implements MovieSourceResolver {
  final Dio _dio;

  NyaaAnimeResolver({Dio? dio})
      : _dio = dio ??
            Dio(
              BaseOptions(
                baseUrl: 'https://nyaa.si',
                connectTimeout: const Duration(seconds: 12),
                receiveTimeout: const Duration(seconds: 15),
                headers: {
                  'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/128.0.0.0 Safari/537.36',
                },
              ),
            );

  @override
  Future<List<MovieCandidate>> search(String query) async {
    final cleanQuery = query.replaceAll(RegExp(r'[^a-zA-Z0-9\s]'), ' ').trim();
    try {
      final res = await _dio.get(
        '/',
        queryParameters: {
          'page': 'rss',
          'q': cleanQuery,
          'c': '1_2', // Anime - English-translated
          'f': '0',
          's': 'seeders',
          'o': 'desc',
        },
      );

      final xml = res.data.toString();
      final itemMatches = RegExp(r'<item>([\s\S]*?)<\/item>').allMatches(xml);

      final candidates = <MovieCandidate>[];

      for (final match in itemMatches.take(15)) {
        final itemXml = match.group(1) ?? '';

        final titleMatch = RegExp(r'<title><!\[CDATA\[(.*?)\]\]><\/title>').firstMatch(itemXml) ??
            RegExp(r'<title>(.*?)<\/title>').firstMatch(itemXml);
        final linkMatch = RegExp(r'<link>(.*?)<\/link>').firstMatch(itemXml);
        final sizeMatch = RegExp(r'<nyaa:size>(.*?)<\/nyaa:size>').firstMatch(itemXml);
        final seedersMatch = RegExp(r'<nyaa:seeders>(.*?)<\/nyaa:seeders>').firstMatch(itemXml);
        final infoHashMatch = RegExp(r'<nyaa:infoHash>(.*?)<\/nyaa:infoHash>').firstMatch(itemXml);

        final rawTitle = titleMatch?.group(1) ?? '';
        final torrentLink = linkMatch?.group(1) ?? '';
        final size = sizeMatch?.group(1) ?? '';
        final seeders = int.tryParse(seedersMatch?.group(1) ?? '0') ?? 0;
        final infoHash = infoHashMatch?.group(1) ?? '';

        if (rawTitle.isEmpty || torrentLink.isEmpty) continue;

        final parsed = AnitomyParser.parse(rawTitle);

        candidates.add(
          MovieCandidate(
            id: infoHash.isNotEmpty ? infoHash : torrentLink,
            title: rawTitle,
            releaseDate: null,
            detailPath: torrentLink,
            rating: seeders > 0 ? (seeders > 100 ? 9.5 : 8.0) : 5.0,
            genres: [
              'Anime',
              if (parsed.resolution != null) '${parsed.resolution}p',
              if (parsed.releaseGroup != null) parsed.releaseGroup!,
            ],
            description: 'Seeds: $seeders | Size: $size | InfoHash: ${infoHash.substring(0, infoHash.length > 8 ? 8 : infoHash.length)}...',
            source: 'nyaa',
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
    final torrentUrl = candidate.detailPath;
    final parsed = AnitomyParser.parse(candidate.title);

    return MovieResolutionResult(
      movie: candidate,
      streams: [],
      torrentUrl: torrentUrl,
      selectedStream: ResolvedVideoStream(
        url: torrentUrl ?? '',
        resolution: parsed.resolution ?? preferredResolution,
        format: 'mkv',
        isVip: false,
      ),
    );
  }
}
