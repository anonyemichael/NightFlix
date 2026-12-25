import 'package:dio/dio.dart';
import 'movie_source_resolver.dart';

class TVMazeMovieResolver implements MovieSourceResolver {
  final Dio _dio;

  TVMazeMovieResolver({Dio? dio})
      : _dio = dio ??
            Dio(
              BaseOptions(
                baseUrl: 'https://api.tvmaze.com',
                connectTimeout: const Duration(seconds: 10),
                receiveTimeout: const Duration(seconds: 15),
              ),
            );

  @override
  Future<List<MovieCandidate>> search(String query) async {
    try {
      final res = await _dio.get('/search/shows', queryParameters: {'q': query.trim()});
      final data = res.data;
      if (data is! List) return [];

      return data.map((item) {
        final show = item['show'] as Map<String, dynamic>? ?? {};
        final id = show['id']?.toString() ?? '';
        final name = show['name']?.toString() ?? 'Untitled';
        final premiered = show['premiered']?.toString();
        final ratingMap = show['rating'] as Map<String, dynamic>?;
        final ratingVal = ratingMap?['average'];
        final imageMap = show['image'] as Map<String, dynamic>?;
        final posterUrl = imageMap?['medium']?.toString() ?? imageMap?['original']?.toString();
        final genresList = (show['genres'] as List<dynamic>?)?.map((g) => g.toString()).toList() ?? [];
        final rawSummary = show['summary']?.toString() ?? '';
        final cleanSummary = rawSummary.replaceAll(RegExp(r'<[^>]*>'), '');
        final externals = show['externals'] as Map<String, dynamic>?;
        final imdbId = externals?['imdb']?.toString();

        return MovieCandidate(
          id: id,
          title: name,
          releaseDate: premiered,
          posterUrl: posterUrl,
          detailPath: imdbId != null ? 'imdb:$imdbId' : 'tvmaze:$id',
          rating: ratingVal != null ? double.tryParse(ratingVal.toString()) : null,
          genres: genresList,
          description: cleanSummary,
          source: 'tvmaze',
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
    // TVMaze is a comprehensive metadata resolver; official streaming endpoints are referenced
    return MovieResolutionResult(
      movie: candidate,
      streams: [],
    );
  }
}
