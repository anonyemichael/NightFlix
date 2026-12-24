import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:movie_app_android/backend/parallel_stream_cache.dart';

void main() {
  test('ParallelStreamCache fetches range chunks in parallel and supports seek', () async {
    final payloadSize = (2 * 1024 * 1024) + 12345; // > 2 chunks (1 MB each)
    final payload = Uint8List(payloadSize);
    for (var i = 0; i < payload.length; i++) {
      payload[i] = i % 251;
    }

    final remote = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    remote.listen((req) async {
      final range = req.headers.value('range');
      if (range != null) {
        final m = RegExp(r'bytes=(\d+)-(\d*)').firstMatch(range)!;
        final start = int.parse(m.group(1)!);
        final end = m.group(2)!.isNotEmpty ? int.parse(m.group(2)!) : payload.length - 1;
        req.response.statusCode = HttpStatus.partialContent;
        req.response.headers
          ..set('Accept-Ranges', 'bytes')
          ..set('Content-Range', 'bytes $start-$end/${payload.length}')
          ..contentLength = end - start + 1;
        req.response.add(Uint8List.sublistView(payload, start, end + 1));
      } else {
        req.response.statusCode = HttpStatus.ok;
        req.response.headers.contentLength = payload.length;
        req.response.add(payload);
      }
      await req.response.close();
    });

    final tmpDir = await Directory.systemTemp.createTemp('nf_psc_test_');
    final cache = ParallelStreamCache(cacheDir: tmpDir);
    final local = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    local.listen((req) => cache.serve(req, req.uri.pathSegments.last));

    try {
      final reg = await cache.register(
        url: 'http://127.0.0.1:${remote.port}/movie.mp4',
        workers: 3,
      );
      expect(reg.supportsRange, isTrue);
      expect(reg.totalBytes, payloadSize);

      // Seek to middle/tail region and verify exact byte-for-byte integrity.
      final client = HttpClient();
      final seekStart = 1024 * 1024 + 500;
      final seekEnd = payloadSize - 1;
      final req = await client.getUrl(Uri.parse('http://127.0.0.1:${local.port}/${reg.id}'));
      req.headers.set('Range', 'bytes=$seekStart-$seekEnd');
      final res = await req.close();
      expect(res.statusCode, HttpStatus.partialContent);
      final chunks = <int>[];
      await for (final part in res) {
        chunks.addAll(part);
      }
      client.close(force: true);
      expect(chunks, equals(payload.sublist(seekStart, seekEnd + 1)));

      // Removal deletes temp cache file.
      await cache.remove(reg.id);
      expect(await File('${tmpDir.path}${Platform.pathSeparator}${reg.id}.bin').exists(), isFalse);
    } finally {
      await cache.dispose();
      await local.close(force: true);
      await remote.close(force: true);
      if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
    }
  });

  test('ParallelStreamCache reports supportsRange=false when remote ignores Range', () async {
    final remote = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    remote.listen((req) async {
      req.response.statusCode = HttpStatus.ok;
      req.response.headers.contentLength = 100;
      req.response.add(Uint8List(100));
      await req.response.close();
    });
    final tmpDir = await Directory.systemTemp.createTemp('nf_psc_norange_');
    final cache = ParallelStreamCache(cacheDir: tmpDir);
    try {
      final reg = await cache.register(url: 'http://127.0.0.1:${remote.port}/stream.mp4');
      expect(reg.supportsRange, isFalse);
    } finally {
      await cache.dispose();
      await remote.close(force: true);
      if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
    }
  });
}
