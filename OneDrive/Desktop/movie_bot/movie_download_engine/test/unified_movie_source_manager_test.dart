import 'package:test/test.dart';
import 'package:movie_download_engine/sources/movie_source_resolver.dart';
import 'package:movie_download_engine/sources/unified_movie_source_manager.dart';

class FakeResolver implements MovieSourceResolver {
  FakeResolver(this.source, this.items);
  final String source;
  final List<MovieCandidate> items;
  MovieCandidate? resolved;

  @override
  Future<List<MovieCandidate>> search(String query) async => items;

  @override
  Future<MovieResolutionResult> resolve(
    MovieCandidate candidate, {
    int preferredResolution = 720,
  }) async {
    resolved = candidate;
    return MovieResolutionResult(movie: candidate, streams: const []);
  }
}

void main() {
  group('UnifiedMovieSourceManager', () {
    test('searches registered providers and preserves provider choices', () async {
      final first = FakeResolver('first', [
        const MovieCandidate(id: '1', title: 'Example Film', source: 'first'),
      ]);
      final second = FakeResolver('second', [
        const MovieCandidate(id: '2', title: 'Example Film', source: 'second'),
        const MovieCandidate(id: '3', title: 'Another Film', source: 'second'),
      ]);
      final manager = UnifiedMovieSourceManager(
        resolvers: {'first': first, 'second': second},
      );

      final results = await manager.search(' example ');

      expect(results.map((item) => item.title),
          ['Example Film', 'Example Film', 'Another Film']);
      expect(manager.registeredSourceIds, ['first', 'second']);
    });

    test('routes resolution to the adapter named by the result', () async {
      final first = FakeResolver('first', const []);
      final second = FakeResolver('second', const []);
      final manager = UnifiedMovieSourceManager(
        resolvers: {'first': first, 'second': second},
      );
      const candidate =
          MovieCandidate(id: '2', title: 'Example Film', source: 'second');

      final result = await manager.resolve(candidate);

      expect(result.movie, candidate);
      expect(first.resolved, isNull);
      expect(second.resolved, candidate);
    });

    test('returns an empty list for blank search text', () async {
      final manager = UnifiedMovieSourceManager(
        resolvers: {'first': FakeResolver('first', const [])},
      );

      expect(await manager.search('   '), isEmpty);
    });

    test('rejects resolution for an unregistered provider', () async {
      final manager = UnifiedMovieSourceManager(
        resolvers: {'first': FakeResolver('first', const [])},
      );
      const candidate =
          MovieCandidate(id: 'x', title: 'Example Film', source: 'missing');

      expect(() => manager.resolve(candidate), throwsUnsupportedError);
    });
  });
}
