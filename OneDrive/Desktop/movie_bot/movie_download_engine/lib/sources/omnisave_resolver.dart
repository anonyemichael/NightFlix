import 'movie_source_resolver.dart';

/// OmniSave remains an external-link-only source.
///
/// No undocumented guest-token, search, detail, or download endpoints are
/// called. This adapter returns no candidates until an authorized provider
/// integration is documented and explicitly configured.
class OmniSaveMovieResolver implements MovieSourceResolver {
  OmniSaveMovieResolver({Object? dio});

  @override
  Future<List<MovieCandidate>> search(String query) async => const [];

  @override
  Future<MovieResolutionResult> resolve(
    MovieCandidate candidate, {
    int preferredResolution = 720,
  }) async {
    return MovieResolutionResult(
      movie: candidate,
      streams: const [],
      subtitles: const [],
      selectedStream: null,
    );
  }
}
