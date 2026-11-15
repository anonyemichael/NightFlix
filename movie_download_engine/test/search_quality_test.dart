import 'package:test/test.dart';
import 'package:movie_download_engine/movie_download_engine.dart';

void main() {
  group('OmniSave (videodownloader.site) Quality & Accuracy Tests', () {
    late OmniSaveMovieResolver resolver;

    setUp(() {
      resolver = OmniSaveMovieResolver();
    });

    final testCases = [
      {'query': 'Inception', 'expectedWord': 'Inception'},
      {'query': 'The Dark Knight', 'expectedWord': 'Dark Knight'},
      {'query': 'Gladiator', 'expectedWord': 'Gladiator'},
      {'query': 'Spider-Man', 'expectedWord': 'Spider-Man'},
      {'query': 'Avatar', 'expectedWord': 'Avatar'},
      {'query': 'Titanic', 'expectedWord': 'Titanic'},
      {'query': 'Pulp Fiction', 'expectedWord': 'Pulp Fiction'},
      {'query': 'The Matrix', 'expectedWord': 'Matrix'},
      {'query': 'Fight Club', 'expectedWord': 'Fight Club'},
    ];

    for (final tc in testCases) {
      test('Search quality for "${tc['query']}"', () async {
        final stopwatch = Stopwatch()..start();
        final results = await resolver.search(tc['query']!);
        stopwatch.stop();

        print('  [OmniSave Search] "${tc['query']}" -> ${results.length} results in ${stopwatch.elapsedMilliseconds}ms');

        expect(results, isNotEmpty, reason: 'Expected results for "${tc['query']}"');
        expect(stopwatch.elapsedMilliseconds, lessThan(10000), reason: 'Search should be under 10 seconds');

        final first = results.first;
        expect(first.id, isNotEmpty);
        expect(first.title.toLowerCase(), contains(tc['expectedWord']!.toLowerCase()));

        // Verify metadata fields
        if (first.rating != null) {
          expect(first.rating, inInclusiveRange(0.0, 10.0));
        }
      });
    }

    test('Graceful fallback behavior when query has no exact match', () async {
      final results = await resolver.search('xyznonexistent_query_99999');
      // videodownloader.site returns trending recommendation items instead of crashing
      expect(results, isA<List<MovieCandidate>>());
    });
  });

  group('Archive.org Movie API Quality Tests', () {
    late InternetArchiveMovieResolver archive;

    setUp(() {
      archive = InternetArchiveMovieResolver();
    });

    test('Search & resolve public domain movie', () async {
      final results = await archive.search('Night of the Living Dead');
      expect(results, isNotEmpty);

      final first = results.firstWhere((r) => r.id.contains('Night'));
      print('  [Archive Search] Found: ${first.title} (${first.id})');

      final resolved = await archive.resolve(first, preferredResolution: 720);
      expect(resolved.streams, isNotEmpty);
      print('  [Archive Streams] Available video files: ${resolved.streams.length}');
      for (final s in resolved.streams.take(3)) {
        print('    - ${s.qualityLabel} (${s.format}) URL: ${s.url.substring(0, 50)}...');
        expect(s.url, startsWith('https://archive.org/download/'));
      }
    });
  });
}
