import 'dart:async';
import 'dart:io';
import 'package:movie_download_engine/sources/composite_resolver.dart';
import 'package:movie_download_engine/sources/movie_source_resolver.dart';

// 50 Highly Anticipated & Announced 2026 Movies
const List<String> testMovies2026 = [
  'Avengers Doomsday',
  'Spider-Man 4',
  'The Batman Part II',
  'The Mandalorian and Grogu',
  'Toy Story 5',
  'Shrek 5',
  'Supergirl Woman of Tomorrow',
  'Michael Jackson Biopic',
  'Moana Live Action',
  'Project Hail Mary',
  'The Lord of the Rings The Hunt for Gollum',
  'Dune Messiah',
  'Fast XI',
  'Scream 7',
  'Weapons',
  'SOULM8TE',
  'The Cat in the Hat',
  'Hoppers',
  'Street Fighter',
  'TMNT The Last Ronin',
  'Aang The Last Airbender',
  'Blade',
  'Five Nights at Freddys 2',
  'The Hunger Games Sunrise on the Reaping',
  'Star Wars New Jedi Order',
  'Mortal Kombat 2',
  'Tron Ares',
  '28 Years Later Part II',
  'Fantastic Four First Steps',
  'Jurassic World Rebirth',
  'Superman Man of Tomorrow',
  'Captain America Brave New World',
  'Thunderbolts',
  'Avatar Fire and Ash',
  'Zootopia 2',
  'Wicked Part Two',
  'Mission Impossible The Final Reckoning',
  'Saw XI',
  'Karate Kid Legends',
  'A Minecraft Movie',
  'How to Train Your Dragon Live Action',
  'Now You See Me 3',
  'Final Destination Bloodlines',
  'The Conjuring Last Rites',
  'Insidious 6',
  'M3GAN 2',
  'Black Phone 2',
  'The Running Man',
  'Predator Badlands',
  'John Wick Ballerina',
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
  final String? note;

  MovieTestResult({
    required this.index,
    required this.query,
    required this.passed,
    this.matchedTitle,
    this.source,
    required this.candidatesCount,
    required this.latencyMs,
    required this.streamResolvable,
    this.note,
  });
}

Future<void> main(List<String> args) async {
  stdout.writeln('===============================================================');
  stdout.writeln('          2026 MOVIES REAL-WORLD STRESS BENCHMARK              ');
  stdout.writeln('===============================================================');
  stdout.writeln('Testing 50 Top 2026 Upcoming Releases across OmniSave & Archive');
  stdout.writeln('Using Optimal Concurrency: 4 concurrent queries at a time\n');

  final resolver = CompositeMovieResolver();
  const concurrency = 4;
  final results = <MovieTestResult>[];

  var queryIndex = 0;
  var completedCount = 0;
  final stopwatch = Stopwatch()..start();

  Future<void> worker() async {
    while (true) {
      if (queryIndex >= testMovies2026.length) break;
      final idx = queryIndex++;
      final query = testMovies2026[idx];
      final sw = Stopwatch()..start();

      MovieTestResult res;
      try {
        final candidates = await resolver.search(query);
        sw.stop();

        if (candidates.isEmpty) {
          res = MovieTestResult(
            index: idx + 1,
            query: query,
            passed: false,
            candidatesCount: 0,
            latencyMs: sw.elapsedMilliseconds,
            streamResolvable: false,
            note: 'No search candidates found',
          );
        } else {
          final top = candidates.first;
          final queryKeywords = query
              .toLowerCase()
              .replaceAll(RegExp(r'[^a-z0-9\s]'), '')
              .split(RegExp(r'\s+'))
              .where((w) => w.length >= 3)
              .toSet();

          final topTitle = top.title.toLowerCase();
          final matches = queryKeywords.any((kw) => topTitle.contains(kw));

          bool resolvable = false;
          try {
            final streamRes = await resolver.resolve(top).timeout(
                  const Duration(seconds: 5),
                  onTimeout: () => MovieResolutionResult(movie: top, streams: []),
                );
            resolvable = streamRes.streams.isNotEmpty;
          } catch (_) {
            resolvable = false;
          }

          res = MovieTestResult(
            index: idx + 1,
            query: query,
            passed: matches,
            matchedTitle: top.title,
            source: top.source,
            candidatesCount: candidates.length,
            latencyMs: sw.elapsedMilliseconds,
            streamResolvable: resolvable,
            note: matches
                ? (resolvable ? 'Stream Ready' : 'Database Match (No Stream/Unreleased)')
                : 'No exact record (Fallback recommendation: "${top.title}")',
          );
        }
      } catch (e) {
        sw.stop();
        res = MovieTestResult(
          index: idx + 1,
          query: query,
          passed: false,
          candidatesCount: 0,
          latencyMs: sw.elapsedMilliseconds,
          streamResolvable: false,
          note: 'Error: $e',
        );
      }

      results.add(res);
      completedCount++;
      final tag = res.passed ? '[PASS]' : '[FAIL]';
      final streamTag = res.streamResolvable ? '[STREAM OK]' : '[NO STREAM]';
      stdout.writeln(
        '  [$completedCount/${testMovies2026.length}] $tag ${query.padRight(35)} '
        '-> ${res.matchedTitle ?? "None"} (${res.latencyMs}ms) $streamTag',
      );
    }
  }

  await Future.wait(List.generate(concurrency, (_) => worker()));
  stopwatch.stop();

  results.sort((a, b) => a.index.compareTo(b.index));

  final passedList = results.where((r) => r.passed).toList();
  final failedList = results.where((r) => !r.passed).toList();
  final streamReadyList = results.where((r) => r.streamResolvable).toList();

  final totalDuration = stopwatch.elapsedMilliseconds / 1000.0;
  final avgLatency = results.map((r) => r.latencyMs).reduce((a, b) => a + b) / results.length;

  stdout.writeln('\n===============================================================');
  stdout.writeln('               2026 MOVIES BENCHMARK SUMMARY                   ');
  stdout.writeln('===============================================================');
  stdout.writeln('Total 2026 Movies Tested : ${results.length}');
  stdout.writeln('Matched in Database      : ${passedList.length} / ${results.length} (${(passedList.length / results.length * 100).toStringAsFixed(1)}%)');
  stdout.writeln('Not Found / Fallback     : ${failedList.length} / ${results.length} (${(failedList.length / results.length * 100).toStringAsFixed(1)}%)');
  stdout.writeln('Direct Streams Ready     : ${streamReadyList.length} / ${results.length} (${(streamReadyList.length / results.length * 100).toStringAsFixed(1)}%)');
  stdout.writeln('Total Execution Time     : ${totalDuration.toStringAsFixed(2)} seconds');
  stdout.writeln('Throughput               : ${(results.length / totalDuration).toStringAsFixed(2)} movies/sec');
  stdout.writeln('Average Latency          : ${avgLatency.toStringAsFixed(0)} ms');
  stdout.writeln('Optimal Concurrency Used : $concurrency workers');
  stdout.writeln('===============================================================\n');

  stdout.writeln('Breakdown of Matches for 2026 Titles:');
  for (final r in results) {
    stdout.writeln('  #${r.index.toString().padLeft(2)} ${r.query.padRight(35)}: ${r.passed ? "MATCH" : "FAIL"} -> ${r.matchedTitle ?? "None"} [${r.note}]');
  }

  exit(0);
}
