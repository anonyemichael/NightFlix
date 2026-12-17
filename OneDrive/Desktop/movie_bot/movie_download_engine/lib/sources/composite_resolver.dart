import '../anime/anilist_client.dart';
import '../anime/nyaa_resolver.dart';
import 'archive_resolver.dart';
import 'movie_source_resolver.dart';
import 'nasa_resolver.dart';
import 'omnisave_resolver.dart';
import 'tvmaze_resolver.dart';
import 'wikimedia_resolver.dart';

/// NightFlix's single source registry and orchestration point.
///
/// Every catalogue/resolver is registered once here. Search runs providers in
/// parallel, isolates provider failures, and retains the source identity so a
/// selected result is resolved by the same adapter that discovered it.
class CompositeMovieResolver implements MovieSourceResolver {
  final Map<String, MovieSourceResolver> sourceMap;

  CompositeMovieResolver({
    OmniSaveMovieResolver? omnisave,
    InternetArchiveMovieResolver? archive,
    TVMazeMovieResolver? tvmaze,
    WikimediaMovieResolver? wikimedia,
    NasaVideoResolver? nasa,
    AniListAnimeResolver? anilist,
    NyaaAnimeResolver? nyaa,
    Map<String, MovieSourceResolver> additionalSources = const {},
  }) : sourceMap = Map.unmodifiable({
          'omnisave': omnisave ?? OmniSaveMovieResolver(),
          'archive': archive ?? InternetArchiveMovieResolver(),
          'tvmaze': tvmaze ?? TVMazeMovieResolver(),
          'wikimedia': wikimedia ?? WikimediaMovieResolver(),
          'nasa': nasa ?? NasaVideoResolver(),
          'anilist': anilist ?? AniListAnimeResolver(),
          'nyaa': nyaa ?? NyaaAnimeResolver(),
          ...additionalSources,
        }) {
    for (final entry in sourceMap.entries) {
      if (entry.key.trim().isEmpty) {
        throw ArgumentError('Source IDs must not be empty.');
      }
    }
  }

  List<String> get registeredSourceIds =>
      sourceMap.keys.toList(growable: false);

  bool supports(String sourceId) => sourceMap.containsKey(sourceId);

  @override
  Future<List<MovieCandidate>> search(String query) async {
    final cleanQuery = query.trim();
    if (cleanQuery.isEmpty) return const [];

    final entries = sourceMap.entries.toList(growable: false);
    final nested = await Future.wait(entries.map((entry) async {
      try {
        return await entry.value.search(cleanQuery);
      } catch (_) {
        return const <MovieCandidate>[];
      }
    }));

    final combined = <MovieCandidate>[];
    final seen = <String>{};
    for (var i = 0; i < nested.length; i++) {
      for (final item in nested[i]) {
        // Do not accept a result whose source cannot be resolved by this
        // registry; preserve same-title results from different providers.
        if (!sourceMap.containsKey(item.source)) continue;
        final key = '${item.source}:${item.id}';
        if (seen.add(key)) combined.add(item);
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
    if (resolver == null) {
      throw UnsupportedError(
        'No registered source adapter for "${candidate.source}".',
      );
    }
    return resolver.resolve(
      candidate,
      preferredResolution: preferredResolution,
    );
  }
}
