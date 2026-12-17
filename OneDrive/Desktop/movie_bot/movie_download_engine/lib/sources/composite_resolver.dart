import '../anime/anilist_client.dart';
import '../anime/nyaa_resolver.dart';
import 'archive_resolver.dart';
import 'movie_source_resolver.dart';
import 'nasa_resolver.dart';
import 'omnisave_resolver.dart';
import 'tvmaze_resolver.dart';
import 'wikimedia_resolver.dart';

class CompositeMovieResolver implements MovieSourceResolver {
  final Map<String, MovieSourceResolver> sourceMap;
  final List<MovieSourceResolver> resolvers;

  CompositeMovieResolver({
    OmniSaveMovieResolver? omnisave,
    InternetArchiveMovieResolver? archive,
    TVMazeMovieResolver? tvmaze,
    WikimediaMovieResolver? wikimedia,
    NasaVideoResolver? nasa,
    AniListAnimeResolver? anilist,
    NyaaAnimeResolver? nyaa,
  })  : sourceMap = {
          'omnisave': omnisave ?? OmniSaveMovieResolver(),
          'archive': archive ?? InternetArchiveMovieResolver(),
          'tvmaze': tvmaze ?? TVMazeMovieResolver(),
          'wikimedia': wikimedia ?? WikimediaMovieResolver(),
          'nasa': nasa ?? NasaVideoResolver(),
          'anilist': anilist ?? AniListAnimeResolver(),
          'nyaa': nyaa ?? NyaaAnimeResolver(),
        },
        resolvers = [
          omnisave ?? OmniSaveMovieResolver(),
          archive ?? InternetArchiveMovieResolver(),
          tvmaze ?? TVMazeMovieResolver(),
          wikimedia ?? WikimediaMovieResolver(),
          nasa ?? NasaVideoResolver(),
          anilist ?? AniListAnimeResolver(),
          nyaa ?? NyaaAnimeResolver(),
        ];

  @override
  Future<List<MovieCandidate>> search(String query) async {
    final futures = resolvers.map((r) => r.search(query).catchError((_) => <MovieCandidate>[]));
    final nested = await Future.wait(futures);

    final combined = <MovieCandidate>[];
    final seenIds = <String>{};

    for (final list in nested) {
      for (final item in list) {
        final key = '${item.source}:${item.id}';
        if (!seenIds.contains(key)) {
          seenIds.add(key);
          combined.add(item);
        }
      }
    }
    return combined;
  }

  @override
  Future<MovieResolutionResult> resolve(
    MovieCandidate candidate, {
    int preferredResolution = 720,
  }) async {
    final resolver = sourceMap[candidate.source];
    if (resolver != null) {
      return resolver.resolve(candidate, preferredResolution: preferredResolution);
    }
    return MovieResolutionResult(movie: candidate, streams: []);
  }
}
