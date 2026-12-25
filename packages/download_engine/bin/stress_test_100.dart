import 'dart:async';
import 'dart:io';
import 'package:movie_download_engine/sources/composite_resolver.dart';
import 'package:movie_download_engine/sources/movie_source_resolver.dart';

// 100 New / Recent Movies (2020 - 2024)
const List<String> testMovies100 = [
  // 2024 Releases
  'Dune Part Two',
  'Deadpool and Wolverine',
  'Inside Out 2',
  'Furiosa A Mad Max Saga',
  'Twisters',
  'Kingdom of the Planet of the Apes',
  'Bad Boys Ride or Die',
  'Civil War',
  'Challengers',
  'The Fall Guy',
  'Godzilla x Kong The New Empire',
  'Kung Fu Panda 4',
  'Beetlejuice Beetlejuice',
  'Joker Folie a Deux',
  'Alien Romulus',
  'Gladiator II',
  'Wicked',
  'Moana 2',
  'A Quiet Place Day One',
  'Monkey Man',
  'Abigail',
  'Trap',
  'Speak No Evil',
  'It Ends with Us',
  'Longlegs',

  // 2023 Releases
  'Oppenheimer',
  'Barbie',
  'Spider-Man Across the Spider-Verse',
  'Guardians of the Galaxy Vol 3',
  'John Wick Chapter 4',
  'Mission Impossible Dead Reckoning',
  'Fast X',
  'The Super Mario Bros Movie',
  'Wonka',
  'Poor Things',
  'Killers of the Flower Moon',
  'The Boy and the Heron',
  'Past Lives',
  'Anatomy of a Fall',
  'The Zone of Interest',
  'Society of the Snow',
  'Creed III',
  'Elemental',
  'The Creator',
  'The Hunger Games The Ballad of Songbirds and Snakes',
  'Napoleon',
  'Sound of Freedom',
  'Transformers Rise of the Beasts',
  'Indiana Jones and the Dial of Destiny',
  'Five Nights at Freddys',

  // 2022 Releases
  'Top Gun Maverick',
  'Avatar The Way of Water',
  'The Batman',
  'Everything Everywhere All at Once',
  'Black Panther Wakanda Forever',
  'Doctor Strange in the Multiverse of Madness',
  'Thor Love and Thunder',
  'Jurassic World Dominion',
  'Minions The Rise of Gru',
  'Puss in Boots The Last Wish',
  'The Banshees of Inisherin',
  'Babylon',
  'Elvis',
  'The Whale',
  'Triangle of Sadness',
  'Nope',
  'Glass Onion',
  'Bullet Train',
  'Smile',
  'The Menu',
  'Prey',
  'All Quiet on the Western Front',
  'The Northman',
  'Guillermo del Toros Pinocchio',
  'Barbarian',

  // 2020 - 2021 Releases
  'Dune',
  'Spider-Man No Way Home',
  'No Time to Die',
  'The Suicide Squad',
  'Shang-Chi and the Legend of the Ten Rings',
  'Black Widow',
  'Eternals',
  'Free Guy',
  'Ghostbusters Afterlife',
  'Encanto',
  'Dont Look Up',
  'CODA',
  'Drive My Car',
  'Licorice Pizza',
  'West Side Story',
  'Tenet',
  'Soul',
  'Sound of Metal',
  'Another Round',
  'Promising Young Woman',
  'The Father',
  'Nomadland',
  'Mank',
  'Minari',
  'Judas and the Black Messiah',
];

class MovieTestResult {
  final int index;
  final String query;
  final bool passed;
  final String? matchedTitle;
  final String? source;
  final int candidatesCount;
  final int latencyMs;
  final bool streamResolvable;
  final String? error;

  MovieTestResult({
    required this.index,
    required this.query,
    required this.passed,
    this.matchedTitle,
    this.source,
    required this.candidatesCount,
    required this.latencyMs,
    required this.streamResolvable,
    this.error,
  });
}

/// Worker pool to test queries with controlled concurrency
Future<List<MovieTestResult>> runConcurrentStressTest({
  required List<String> queries,
  required int concurrency,
  required CompositeMovieResolver resolver,
  void Function(MovieTestResult result, int completed, int total)? onProgress,
}) async {
  final results = <MovieTestResult>[];
  var queryIndex = 0;
  var completedCount = 0;

  Future<void> worker() async {
    while (true) {
      int currentIndex;
      String currentQuery;
      if (queryIndex >= queries.length) break;
      currentIndex = queryIndex++;
      currentQuery = queries[currentIndex];

      final stopwatch = Stopwatch()..start();
      MovieTestResult testResult;

      try {
        final candidates = await resolver.search(currentQuery);
        stopwatch.stop();

        if (candidates.isEmpty) {
          testResult = MovieTestResult(
            index: currentIndex + 1,
            query: currentQuery,
            passed: false,
            candidatesCount: 0,
            latencyMs: stopwatch.elapsedMilliseconds,
            streamResolvable: false,
            error: 'No candidates returned',
          );
        } else {
          // Check if top candidate matches the query tokens
          final top = candidates.first;
          final queryKeywords = currentQuery
              .toLowerCase()
              .replaceAll(RegExp(r'[^a-z0-9\s]'), '')
              .split(RegExp(r'\s+'))
              .where((w) => w.length >= 3)
              .toSet();

          final topTitle = top.title.toLowerCase();
          final matchesKeyword = queryKeywords.any((kw) => topTitle.contains(kw));

          // Also attempt stream resolution on top candidate
          bool resolvable = false;
          try {
            final streamRes = await resolver.resolve(top).timeout(
                  const Duration(seconds: 6),
                  onTimeout: () => MovieResolutionResult(
                    movie: top,
                    streams: [],
                  ),
                );
            resolvable = streamRes.streams.isNotEmpty;
          } catch (_) {
            resolvable = false;
          }

          testResult = MovieTestResult(
            index: currentIndex + 1,
            query: currentQuery,
            passed: matchesKeyword,
            matchedTitle: top.title,
            source: top.source,
            candidatesCount: candidates.length,
            latencyMs: stopwatch.elapsedMilliseconds,
            streamResolvable: resolvable,
            error: matchesKeyword ? null : 'Fallback/unrelated match: "${top.title}"',
          );
        }
      } catch (e) {
        stopwatch.stop();
        testResult = MovieTestResult(
          index: currentIndex + 1,
          query: currentQuery,
          passed: false,
          candidatesCount: 0,
          latencyMs: stopwatch.elapsedMilliseconds,
          streamResolvable: false,
          error: e.toString(),
        );
      }

      results.add(testResult);
      completedCount++;
      if (onProgress != null) {
        onProgress(testResult, completedCount, queries.length);
      }
    }
  }

  final workers = List.generate(concurrency, (_) => worker());
  await Future.wait(workers);

  results.sort((a, b) => a.index.compareTo(b.index));
  return results;
}

Future<void> main(List<String> args) async {
  stdout.writeln('===============================================================');
  stdout.writeln('   100-MOVIE REAL-WORLD STRESS & CONCURRENCY BENCHMARK SUITE   ');
  stdout.writeln('===============================================================');
  stdout.writeln('Target dataset: 100 Modern & Recent Releases (2020 - 2024)\n');

  final resolver = CompositeMovieResolver();

  // 1. Concurrency Sweep: Test 1 vs 3 vs 5 vs 10 concurrent requests
  stdout.writeln('>>> STAGE 1: CONCURRENCY SWEEP & OPTIMAL BATCH SIZE TEST');
  stdout.writeln('Testing how many queries at a time deliver maximum throughput without throttling...\n');

  final sweepMovies = [
    'Dune Part Two',
    'Oppenheimer',
    'Barbie',
    'Avatar The Way of Water',
    'Top Gun Maverick',
    'The Batman',
    'Spider-Man No Way Home',
    'Inside Out 2',
    'Deadpool and Wolverine',
    'Everything Everywhere All at Once',
  ];

  final concurrencyLevels = [1, 2, 4, 8];
  final sweepResults = <int, double>{};

  for (final c in concurrencyLevels) {
    stdout.write('  Evaluating Concurrency = $c worker(s)... ');
    final sw = Stopwatch()..start();
    await runConcurrentStressTest(
      queries: sweepMovies,
      concurrency: c,
      resolver: resolver,
    );
    sw.stop();
    final elapsedSec = sw.elapsedMilliseconds / 1000.0;
    final qps = sweepMovies.length / elapsedSec;
    sweepResults[c] = qps;
    stdout.writeln('${sw.elapsedMilliseconds} ms (${qps.toStringAsFixed(2)} queries/sec)');
  }

  // Find best concurrency
  var optimalConcurrency = 4;
  var maxQps = 0.0;
  sweepResults.forEach((c, qps) {
    if (qps > maxQps) {
      maxQps = qps;
      optimalConcurrency = c;
    }
  });

  stdout.writeln('\nOptimal Concurrency for API Stability: $optimalConcurrency concurrent workers ($maxQps queries/sec peak).');
  stdout.writeln('---------------------------------------------------------------\n');

  // 2. Full 100-Movie Stress Test
  stdout.writeln('>>> STAGE 2: 100-MOVIE STRESS TEST (Running with concurrency = $optimalConcurrency)');
  stdout.writeln('Testing 100 movies across OmniSave (videodownloader.site) & Internet Archive...\n');

  final testStopwatch = Stopwatch()..start();

  final allResults = await runConcurrentStressTest(
    queries: testMovies100,
    concurrency: optimalConcurrency,
    resolver: resolver,
    onProgress: (res, done, total) {
      final statusTag = res.passed ? '[PASS]' : '[FAIL]';
      final streamTag = res.streamResolvable ? '[STREAM OK]' : '[NO STREAM]';
      stdout.writeln(
        '  [$done/$total] $statusTag ${res.query.padRight(35)} '
        '-> ${res.matchedTitle ?? "None"} (${res.latencyMs}ms) $streamTag',
      );
    },
  );

  testStopwatch.stop();

  // Summary Metrics
  final passedList = allResults.where((r) => r.passed).toList();
  final failedList = allResults.where((r) => !r.passed).toList();
  final streamAvailableList = allResults.where((r) => r.streamResolvable).toList();

  final totalDurationSec = testStopwatch.elapsedMilliseconds / 1000.0;
  final avgLatency = allResults.map((r) => r.latencyMs).reduce((a, b) => a + b) / allResults.length;
  final maxLatency = allResults.map((r) => r.latencyMs).reduce((a, b) => a > b ? a : b);
  final minLatency = allResults.map((r) => r.latencyMs).reduce((a, b) => a < b ? a : b);

  stdout.writeln('\n===============================================================');
  stdout.writeln('                STRESS TEST FINAL RESULTS                      ');
  stdout.writeln('===============================================================');
  stdout.writeln('Total Movies Tested   : ${allResults.length}');
  stdout.writeln('Passed (Relevant Match): ${passedList.length} / ${allResults.length} (${(passedList.length / allResults.length * 100).toStringAsFixed(1)}%)');
  stdout.writeln('Failed (No/Bad Match) : ${failedList.length} / ${allResults.length} (${(failedList.length / allResults.length * 100).toStringAsFixed(1)}%)');
  stdout.writeln('Direct Stream Ready   : ${streamAvailableList.length} / ${allResults.length} (${(streamAvailableList.length / allResults.length * 100).toStringAsFixed(1)}%)');
  stdout.writeln('Total Time Elapsed    : ${totalDurationSec.toStringAsFixed(2)} seconds');
  stdout.writeln('Overall Throughput    : ${(allResults.length / totalDurationSec).toStringAsFixed(2)} movies/sec');
  stdout.writeln('Avg Query Latency     : ${avgLatency.toStringAsFixed(0)} ms');
  stdout.writeln('Min / Max Latency     : ${minLatency} ms / ${maxLatency} ms');
  stdout.writeln('Optimal Concurrency   : $optimalConcurrency queries at a time');
  stdout.writeln('===============================================================\n');

  if (failedList.isNotEmpty) {
    stdout.writeln('Failed Movies List:');
    for (final f in failedList) {
      stdout.writeln('  #${f.index}: ${f.query} -> Reason: ${f.error ?? "No match"}');
    }
  }

  exit(0);
}
