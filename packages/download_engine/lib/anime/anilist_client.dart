import 'package:dio/dio.dart';
import '../sources/movie_source_resolver.dart';

class AniListAnimeResolver implements MovieSourceResolver {
  final Dio _dio;

  AniListAnimeResolver({Dio? dio})
      : _dio = dio ??
            Dio(
              BaseOptions(
                baseUrl: 'https://graphql.anilist.co',
                connectTimeout: const Duration(seconds: 10),
                receiveTimeout: const Duration(seconds: 12),
                headers: {
                  'Content-Type': 'application/json',
                  'Accept': 'application/json',
                  'User-Agent': 'SenpwaiMovieEngine/2.0',
                },
              ),
            );

  static const String _query = r'''
query ($search: String) {
  Page(perPage: 10) {
    media(search: $search, type: ANIME, sort: [SEARCH_MATCH, POPULARITY_DESC]) {
      id
      title {
        romaji
        english
        native
      }
      episodes
      status
      averageScore
      coverImage {
        large
      }
      genres
      description
      startDate {
        year
        month
        day
      }
    }
  }
}
''';

  @override
  Future<List<MovieCandidate>> search(String query) async {
    try {
      final res = await _dio.post(
        '',
        data: {
          'query': _query,
          'variables': {'search': query.trim()},
        },
      );

      final data = res.data as Map<String, dynamic>?;
      final mediaList = data?['data']?['Page']?['media'] as List<dynamic>? ?? [];

      final candidates = mediaList.map((item) {
        final map = item as Map<String, dynamic>;
        final id = map['id']?.toString() ?? '';
        final titleMap = map['title'] as Map<String, dynamic>?;
        final english = titleMap?['english']?.toString();
        final romaji = titleMap?['romaji']?.toString();
        final title = (english != null && english.isNotEmpty) ? english : (romaji ?? 'Untitled Anime');

        final scoreVal = map['averageScore'];
        final rating = scoreVal != null ? (double.tryParse(scoreVal.toString()) ?? 0.0) / 10.0 : null;

        final coverMap = map['coverImage'] as Map<String, dynamic>?;
        final posterUrl = coverMap?['large']?.toString();

        final genresList = (map['genres'] as List<dynamic>?)?.map((g) => g.toString()).toList() ?? [];

        final startDate = map['startDate'] as Map<String, dynamic>?;
        final year = startDate?['year']?.toString();

        final rawDesc = map['description']?.toString() ?? '';
        final cleanDesc = rawDesc.replaceAll(RegExp(r'<[^>]*>'), '');
        final episodes = map['episodes']?.toString();
        final status = map['status']?.toString();

        return MovieCandidate(
          id: id,
          title: title,
          releaseDate: year != null ? '$year-01-01' : null,
          posterUrl: posterUrl,
          detailPath: 'anilist:$id',
          rating: rating,
          genres: genresList,
          description: '[$status | $episodes eps] $cleanDesc',
          source: 'anilist',
        );
      }).toList();

      // Re-rank results: push titles that actually match search query words to the top
      final queryTokens = query
          .toLowerCase()
          .split(RegExp(r'\s+'))
          .where((t) => t.length >= 3)
          .toList();

      candidates.sort((a, b) {
        final aTitle = a.title.toLowerCase();
        final bTitle = b.title.toLowerCase();
        final aScore = queryTokens.where((t) => aTitle.contains(t)).length;
        final bScore = queryTokens.where((t) => bTitle.contains(t)).length;
        return bScore.compareTo(aScore);
      });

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
    return MovieResolutionResult(
      movie: candidate,
      streams: [],
    );
  }
}
