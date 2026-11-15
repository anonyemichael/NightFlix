import 'dart:io';
import 'package:test/test.dart';
import 'package:movie_download_engine/movie_download_engine.dart';

void main() {
  group('HLS M3U8 Stream Downloader & Web Extractor Tests', () {
    late HttpServer mockServer;
    late int port;
    late Directory tempDir;

    setUpAll(() async {
      tempDir = await Directory.systemTemp.createTemp('hls_test_');
      mockServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      port = mockServer.port;

      mockServer.listen((HttpRequest req) {
        final path = req.uri.path;
        if (path == '/master.m3u8') {
          req.response
            ..headers.contentType = ContentType('application', 'vnd.apple.mpegurl')
            ..write('''#EXTM3U
#EXT-X-VERSION:3
#EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=640x360
media_360.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=1400000,RESOLUTION=1280x720
media_720.m3u8
''')
            ..close();
        } else if (path == '/media_720.m3u8') {
          req.response
            ..headers.contentType = ContentType('application', 'vnd.apple.mpegurl')
            ..write('''#EXTM3U
#EXT-X-TARGETDURATION:10
#EXTINF:9.009,
segment0.ts
#EXTINF:9.009,
segment1.ts
#EXT-X-ENDLIST
''')
            ..close();
        } else if (path.startsWith('/segment')) {
          req.response
            ..headers.contentType = ContentType('video', 'MP2T')
            ..add(List.generate(64 * 1024, (i) => i % 256))
            ..close();
        } else if (path == '/streaming_page.html') {
          req.response
            ..headers.contentType = ContentType.html
            ..write('''<!DOCTYPE html>
<html>
<body>
  <video controls src="http://127.0.0.1:$port/master.m3u8"></video>
  <source src="http://127.0.0.1:$port/sample.mp4" type="video/mp4">
</body>
</html>
''')
            ..close();
        } else {
          req.response
            ..statusCode = HttpStatus.notFound
            ..close();
        }
      });
    });

    tearDownAll(() async {
      await mockServer.close(force: true);
      await tempDir.delete(recursive: true);
    });

    test('Extracts HLS and MP4 streams from streaming HTML page', () async {
      final extractor = WebStreamExtractor();
      final streams = await extractor.extractStreamsFromPage('http://127.0.0.1:$port/streaming_page.html');

      expect(streams, isNotEmpty);
      expect(streams.any((s) => s.type == StreamType.hls), isTrue);
      expect(streams.any((s) => s.type == StreamType.progressiveMp4), isTrue);
    });

    test('Downloads HLS master playlist, resolves 720p variant and merges segments', () async {
      final engine = HlsStreamDownloadEngine();
      final targetFile = File('${tempDir.path}/merged_video.mp4');

      var completed = false;
      final sub = engine.progressStream.listen((p) {
        if (p.status == DownloadStatus.completed) {
          completed = true;
        }
      });

      await engine.download(
        m3u8Url: 'http://127.0.0.1:$port/master.m3u8',
        targetFile: targetFile,
        preferredResolution: 720,
        concurrentWorkers: 2,
      );

      await Future.delayed(const Duration(milliseconds: 50));
      await sub.cancel();
      engine.dispose();

      expect(await targetFile.exists(), isTrue);
      // 2 segments of 64KB each = 128KB
      expect(await targetFile.length(), 128 * 1024);
      expect(completed, isTrue);
    });
  });
}
