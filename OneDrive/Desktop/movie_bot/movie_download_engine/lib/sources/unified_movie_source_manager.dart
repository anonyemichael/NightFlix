import 'movie_source_resolver.dart';
import 'omnisave_resolver.dart';

/// One entry point for every movie/series source in NightFlix.
///
/// Providers implement the same MovieSourceResolver contract. The app calls
/// this manager rather than choosing a provider-specific resolver itself.
class UnifiedMovieSourceManager {
  final Map<String, MovieSourceResolver> _resolvers;

  UnifiedMovieSourceManager({
    required Map<String, MovieSourceResolver> resolvers,
  }) : _resolvers = Map.unmodifiable(resolvers) {
    if (_resolvers.isEmpty) {
      throw ArgumentError('At least one source adapter must be registered.');
    }
    for (final id in _resolvers.keys) {
      if (id.trim().isEmpty) {
        throw ArgumentError('Source IDs must not be empty.');
      }
    }
  }

  /// Default manager. Additional adapters (including Torrentio) are injected
  /// through the same registry when their app-level adapter is available.
  factory UnifiedMovieSourceManager.standard({
    OmniSaveMovieResolver? omniSave,
    Map<String, MovieSourceResolver> additionalResolvers = const {},
  }) {
    return UnifiedMovieSourceManager(
      resolvers: {
        'omnisave': omniSave ?? OmniSaveMovieResolver(),
        ...additionalResolvers,
      },
    );
  }

  List<String> get registeredSourceIds => _resolvers.keys.toList(growable: false);

  bool supports(String sourceId) => _resolvers.containsKey(sourceId);

  /// Searches every registered source through one call. A failed provider
  /// does not prevent results from other providers being returned.
  Future<List<MovieCandidate>> search(String query) async {
    final cleanQuery = query.trim();
    if (cleanQuery.isEmpty) return const [];

    final results = await Future.wait(
      _resolvers.entries.map((entry) async {
        try {
          return await entry.value.search(cleanQuery);
        } catch (_) {
          return const <MovieCandidate>[];
        }
      }),
    );

    final merged = <MovieCandidate>[];
    final seen = <String>{};
    for (final group in results) {
      for (final candidate in group) {
        final sourceId = candidate.source;
        if (!_resolvers.containsKey(sourceId)) continue;
        final key = '${sourceId}|${_normalise(candidate.title)}|${candidate.releaseDate ?? ''}';
        // Deduplicate within a provider, but preserve the same title from other providers.
        if (seen.add(key)) merged.add(candidate);
      }
    }
    return merged;
  }

  /// Routes a selected result back to the adapter that produced it.
  Future<MovieResolutionResult> resolve(
    MovieCandidate candidate, {
    int preferredResolution = 720,
  }) {
    final resolver = _resolvers[candidate.source];
    if (resolver == null) {
      throw UnsupportedError('No registered adapter for source: ${candidate.source}');
    }
    return resolver.resolve(
      candidate,
      preferredResolution: preferredResolution,
    );
  }

  static String _normalise(String value) => value
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
      .trim();
}
