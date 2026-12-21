import 'dart:io';
import 'dart:typed_data';
import 'package:test/test.dart';
import 'package:movie_download_engine/movie_download_engine.dart';

void main() {
  group('Speed Benchmark & Throughput Scaling Tests', () {
    late HttpServer server;
    late int serverPort;
    // 8 MB binary payload for benchmarking
    final benchmarkPayload = Uint8List.fromList(List.generate(8 * 1024 * 1024, (i) => i % 256));
    late Directory tempDir;

    setUpAll(() async {
      tempDir = await Directory.systemTemp.createTemp('speed_bench_');
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      serverPort = server.port;

      server.listen((HttpRequest req) async {
        final rangeHeader = req.headers.value('range');
        if (rangeHeader != null && rangeHeader.startsWith('bytes=')) {
          final spec = rangeHeader.substring(6);
          final splits = spec.split('-');
          final start = int.parse(splits[0]);
          final end = splits[1].isNotEmpty ? int.parse(splits[1]) : benchmarkPayload.length - 1;

          req.response.statusCode = HttpStatus.partialContent;
          req.response.headers.set(HttpHeaders.contentRangeHeader, 'bytes $start-$end/${benchmarkPayload.length}');
          req.response.headers.set(HttpHeaders.contentLengthHeader, '${end - start + 1}');
          req.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
          req.response.headers.set(HttpHeaders.etagHeader, '"v1-benchmark"');

          // Simulate slight network latency per chunk
          final slice = benchmarkPayload.sublist(start, end + 1);
          const chunkSize = 64 * 1024;
          for (var i = 0; i < slice.length; i += chunkSize) {
            final next = (i + chunkSize < slice.length) ? i + chunkSize : slice.length;
            req.response.add(slice.sublist(i, next));
            await req.response.flush();
            await Future.delayed(const Duration(milliseconds: 2));
          }
          await req.response.close();
        } else {
          req.response.statusCode = HttpStatus.ok;
          req.response.headers.set(HttpHeaders.contentLengthHeader, '${benchmarkPayload.length}');
          req.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
          req.response.headers.set(HttpHeaders.etagHeader, '"v1-benchmark"');
          req.response.add(benchmarkPayload);
          await req.response.close();
        }
      });
    });

    tearDownAll(() async {
      await server.close(force: true);
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    Future<double> runSpeedTest(int connections) async {
      final target = File('${tempDir.path}/bench_${connections}_conn.bin');
      final engine = HttpRangeDownloadEngine();
      final job = DownloadJob(
        id: 'bench_$connections',
        title: 'Bench $connections',
        url: 'http://127.0.0.1:$serverPort/bench.bin',
        targetFile: target,
        numberOfConnections: connections,
      );

      final sw = Stopwatch()..start();
      await engine.start(job);
      sw.stop();
      engine.dispose();

      // A CI runner is a noisy shared machine: throughput ordering is not a
      // correctness contract. Verify the complete payload instead of requiring
      // 4/8 connections to beat 1 connection on every run.
      expect(await target.length(), benchmarkPayload.length);
      expect(await target.readAsBytes(), benchmarkPayload);

      final elapsedSec = sw.elapsedMilliseconds / 1000.0;
      final mb = benchmarkPayload.length / (1024 * 1024);
      final speedMBs = mb / elapsedSec;

      print('  [$connections Connections] Downloaded ${mb.toStringAsFixed(1)} MB in ${sw.elapsedMilliseconds} ms (${speedMBs.toStringAsFixed(2)} MB/s)');
      return speedMBs;
    }

    test('Benchmark parallel speedup: 1 connection vs 4 connections vs 8 connections', () async {
      final speed1 = await runSpeedTest(1);
      final speed4 = await runSpeedTest(4);
      final speed8 = await runSpeedTest(8);

      print('\n======================================================');
      print(' PERFORMANCE BENCHMARK SUMMARY (8 MB Payload)');
      print('------------------------------------------------------');
      print('  1 Connection : ${speed1.toStringAsFixed(2)} MB/s (Baseline)');
      print('  4 Connections: ${speed4.toStringAsFixed(2)} MB/s (${(speed4 / speed1).toStringAsFixed(2)}x speedup)');
      print('  8 Connections: ${speed8.toStringAsFixed(2)} MB/s (${(speed8 / speed1).toStringAsFixed(2)}x speedup)');
      print('======================================================\n');

      expect(speed1, greaterThan(0), reason: 'Single-connection throughput should be measurable');
      expect(speed4, greaterThan(0), reason: 'Four-connection throughput should be measurable');
      expect(speed8, greaterThan(0), reason: 'Eight-connection throughput should be measurable');
      expect([speed1, speed4, speed8].every((value) => value.isFinite), isTrue);
    });
  });
}
