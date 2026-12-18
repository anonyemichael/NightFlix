import 'dart:io';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:test/test.dart';
import 'package:movie_download_engine/movie_download_engine.dart';

void main() {
  group('Engine Crash-Recovery & Resume Cryptographic Integrity Tests', () {
    late HttpServer server;
    late int serverPort;
    var unstableRangeRequests = 0;
    var shortRangeRequests = 0;
    // 4 MB deterministic binary test payload
    final testPayload = Uint8List.fromList(List.generate(4 * 1024 * 1024, (i) => (i * 31 + 17) % 256));
    late String expectedSha256;
    late Directory tempDir;

    setUpAll(() async {
      expectedSha256 = sha256.convert(testPayload).toString();
      tempDir = await Directory.systemTemp.createTemp('download_engine_test_');

      // Embedded HTTP Server with full Range / 206 Partial Content support
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      serverPort = server.port;

      server.listen((HttpRequest req) async {
        final rangeHeader = req.headers.value('range');
        if (req.uri.path == '/short-range.bin') {
          shortRangeRequests++;
          if (rangeHeader == 'bytes=0-1') {
            req.response.statusCode = HttpStatus.partialContent;
            req.response.headers.set(HttpHeaders.contentRangeHeader, 'bytes 0-1/${testPayload.length}');
            req.response.headers.set(HttpHeaders.contentLengthHeader, '2');
            req.response.add(testPayload.sublist(0, 2));
          } else if (rangeHeader != null && rangeHeader.startsWith('bytes=')) {
            final spec = rangeHeader.substring(6).split('-');
            final start = int.parse(spec[0]);
            final end = int.parse(spec[1]);
            final shortLength = (end - start + 1).clamp(1, 64);
            req.response.statusCode = HttpStatus.partialContent;
            // Deliberately declare the full requested range but send only a short body.
            req.response.headers.set(HttpHeaders.contentRangeHeader, 'bytes $start-$end/${testPayload.length}');
            req.response.headers.set(HttpHeaders.contentLengthHeader, '$shortLength');
            req.response.add(testPayload.sublist(start, start + shortLength));
          } else {
            req.response.statusCode = HttpStatus.ok;
            req.response.headers.set(HttpHeaders.contentLengthHeader, '${testPayload.length}');
            req.response.add(testPayload);
          }
          await req.response.close();
        } else if (req.uri.path == '/unstable-range.bin') {
          unstableRangeRequests++;
          if (unstableRangeRequests == 1 && rangeHeader != null) {
            req.response.statusCode = HttpStatus.partialContent;
            req.response.headers.set(HttpHeaders.contentRangeHeader, 'bytes 0-1/${testPayload.length}');
            req.response.headers.set(HttpHeaders.contentLengthHeader, '2');
            req.response.add(testPayload.sublist(0, 2));
          } else {
            // Probe succeeds, but the CDN edge ignores the worker's Range header.
            req.response.statusCode = HttpStatus.ok;
            req.response.headers.set(HttpHeaders.contentLengthHeader, '${testPayload.length}');
            req.response.add(testPayload);
          }
        } else if (rangeHeader != null && rangeHeader.startsWith('bytes=')) {
          final spec = rangeHeader.substring(6);
          final splits = spec.split('-');
          final start = int.parse(splits[0]);
          final end = splits[1].isNotEmpty ? int.parse(splits[1]) : testPayload.length - 1;

          req.response.statusCode = HttpStatus.partialContent;
          req.response.headers.set(HttpHeaders.contentRangeHeader, 'bytes $start-$end/${testPayload.length}');
          req.response.headers.set(HttpHeaders.contentLengthHeader, '${end - start + 1}');
          req.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
          req.response.headers.set(HttpHeaders.etagHeader, '"v1-deterministic"');
          
          // Stream chunks with small artificial delay to simulate realistic internet bandwidth
          final slice = testPayload.sublist(start, end + 1);
          const chunkSize = 32 * 1024;
          for (var i = 0; i < slice.length; i += chunkSize) {
            final next = (i + chunkSize < slice.length) ? i + chunkSize : slice.length;
            req.response.add(slice.sublist(i, next));
            await req.response.flush();
            await Future.delayed(const Duration(milliseconds: 10));
          }
          await req.response.close();
        } else {
          req.response.statusCode = HttpStatus.ok;
          req.response.headers.set(HttpHeaders.contentLengthHeader, '${testPayload.length}');
          req.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
          req.response.headers.set(HttpHeaders.etagHeader, '"v1-deterministic"');
          req.response.add(testPayload);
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

    test('1. Full parallel download with 4 connections verifies hash match', () async {
      final targetFile = File('${tempDir.path}/full_download.bin');
      final engine = HttpRangeDownloadEngine();
      final job = DownloadJob(
        id: 'full_job',
        title: 'Full Test',
        url: 'http://127.0.0.1:$serverPort/payload.bin',
        targetFile: targetFile,
        numberOfConnections: 4,
      );

      await engine.start(job);
      engine.dispose();

      expect(await targetFile.exists(), isTrue);
      final downloadedBytes = await targetFile.readAsBytes();
      final actualHash = sha256.convert(downloadedBytes).toString();

      expect(downloadedBytes.length, equals(testPayload.length));
      expect(actualHash, equals(expectedSha256));
    });

    
    test('rejects a response body shorter than its declared Content-Range', () async {
      shortRangeRequests = 0;
      final targetFile = File('${tempDir.path}/short_range.bin');
      final engine = HttpRangeDownloadEngine();
      final job = DownloadJob(
        id: 'short_range_job',
        title: 'Short Range Test',
        url: 'http://127.0.0.1:$serverPort/short-range.bin',
        targetFile: targetFile,
        numberOfConnections: 4,
      );

      await expectLater(engine.start(job), throwsA(isA<StateError>()));
      engine.dispose();

      expect(shortRangeRequests, greaterThan(1));
      expect(job.status, DownloadStatus.failed);
      expect(await targetFile.exists(), isFalse,
          reason: 'A short body must not be accepted as a complete declared byte range');
    });

    test('rejects a server that stops honoring byte ranges after probing', () async {
      unstableRangeRequests = 0;
      final targetFile = File('${tempDir.path}/unstable_range.bin');
      final engine = HttpRangeDownloadEngine();
      final job = DownloadJob(
        id: 'unstable_range_job',
        title: 'Unstable Range Test',
        url: 'http://127.0.0.1:$serverPort/unstable-range.bin',
        targetFile: targetFile,
        numberOfConnections: 4,
      );

      await expectLater(engine.start(job), throwsA(isA<StateError>()));
      engine.dispose();

      expect(job.status, DownloadStatus.failed);
      expect(await targetFile.exists(), isFalse,
          reason: 'A response without a valid partial range must never be published as complete');
    });

    test('2. Mid-stream interruption, checkpoint verification, and seamless resume', () async {
      final targetFile = File('${tempDir.path}/resumed_download.bin');
      final engine1 = HttpRangeDownloadEngine();
      final job = DownloadJob(
        id: 'interrupted_job',
        title: 'Resumed Test',
        url: 'http://127.0.0.1:$serverPort/payload.bin',
        targetFile: targetFile,
        numberOfConnections: 4,
      );

      // Listen for progress and trigger pause once ~500KB is downloaded
      var paused = false;
      final sub = engine1.progressStream.listen((p) {
        if (!paused && p.downloadedBytes >= 400 * 1024) {
          paused = true;
          engine1.pause();
        }
      });

      await engine1.start(job);
      await sub.cancel();
      engine1.dispose();

      // Ensure partial files exist and checkpoint indicates incomplete status
      expect(await job.partialFile.exists(), isTrue, reason: 'Partial file must be retained on pause');
      expect(await job.checkpointFile.exists(), isTrue, reason: 'Checkpoint metadata must exist on pause');

      final checkpoint = CheckpointManager(
        checkpointFile: job.checkpointFile,
        partialFile: job.partialFile,
      );
      final canResume = await checkpoint.canResume(expectedTotalBytes: testPayload.length);
      expect(canResume, isTrue, reason: 'Checkpoint must be valid for resume');

      final savedParts = await checkpoint.loadParts();
      expect(savedParts, isNotNull);
      final bytesDownloadedBeforeResume = savedParts!.fold<int>(0, (acc, p) => acc + p.downloaded);
      expect(bytesDownloadedBeforeResume, greaterThan(0));
      expect(bytesDownloadedBeforeResume, lessThan(testPayload.length));

      // Resume using a second engine instance
      final engine2 = HttpRangeDownloadEngine();
      await engine2.start(job);
      engine2.dispose();

      // Verify completion
      expect(await targetFile.exists(), isTrue);
      expect(await job.partialFile.exists(), isFalse);
      expect(await job.checkpointFile.exists(), isFalse);

      final finalBytes = await targetFile.readAsBytes();
      final finalHash = sha256.convert(finalBytes).toString();

      expect(finalBytes.length, equals(testPayload.length));
      expect(finalHash, equals(expectedSha256), reason: 'Resumed file SHA-256 must identically match expected original');
    });
  });
}
