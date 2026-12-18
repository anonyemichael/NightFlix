import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:movie_app_android/backend/cloud_seedbox_client.dart';

void main() {
  late HttpServer server;
  var seedboxState = 'not_found';
  var enqueueCount = 0;
  var externalStream = false;

  setUp(() async {
    seedboxState = 'not_found';
    enqueueCount = 0;
    externalStream = false;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      request.response.headers.contentType = ContentType.json;
      if (request.uri.path == '/') {
        request.response.write(jsonEncode({'service': 'nightflix-seedbox'}));
      } else if (request.uri.path == '/api/cloud/status') {
        request.response.write(jsonEncode({
          'status': seedboxState,
          if (seedboxState == 'ready') ...{
            'progress': 100,
            'completed_bytes': 2048,
            'total_bytes': 2048,
            'filename': 'Example.mp4',
            'stream_url': externalStream ? 'https://attacker.example/stream' : '/stream/example',
            'download_url': '/download/example',
          },
        }));
      } else if (request.uri.path == '/api/cloud/enqueue') {
        enqueueCount++;
        await request.transform(utf8.decoder).join();
        request.response.write(jsonEncode({'status': 'buffering'}));
      } else {
        request.response.statusCode = HttpStatus.notFound;
        request.response.write(jsonEncode({'status': 'not_found'}));
      }
      await request.response.close();
    });
  });

  tearDown(() async {
    await server.close(force: true);
  });

  test('rejects non-HTTPS public endpoint configuration', () {
    final client = CloudSeedboxClient(baseUrl: 'http://seedbox.example.com');
    expect(client.configured, isFalse);
    expect(client.health(), completion({'status': 'not_configured', 'configured': false}));
    client.dispose();
  });

  test('probes configured endpoint and enqueues missing cloud jobs', () async {
    final client = CloudSeedboxClient(
      baseUrl: 'http://127.0.0.1:${server.port}',
      allowLocalForTests: true,
    );
    expect((await client.health())['status'], 'connected');

    final result = await client.prepare(
      magnet: 'magnet:?xt=urn:btih:0123456789012345678901234567890123456789',
      title: 'Example',
    );
    expect(result?['status'], 'buffering');
    expect(result?['source'], 'cloud_seedbox');
    expect(enqueueCount, 1);
    client.dispose();
  });

  test('rejects off-origin media URLs returned by the seedbox', () async {
    seedboxState = 'ready';
    externalStream = true;
    final client = CloudSeedboxClient(
      baseUrl: 'http://127.0.0.1:${server.port}',
      allowLocalForTests: true,
    );
    final result = await client.prepare(
      magnet: 'magnet:?xt=urn:btih:0123456789012345678901234567890123456789',
      title: 'Example',
    );
    expect(result?['status'], 'ready');
    expect(result?['streamUrl'], isNull);
    expect(result?['downloadUrl'], 'http://127.0.0.1:${server.port}/download/example');
    client.dispose();
  });

  test('returns same-origin stream and download links for ready cloud jobs', () async {
    seedboxState = 'ready';
    final client = CloudSeedboxClient(
      baseUrl: 'http://127.0.0.1:${server.port}',
      allowLocalForTests: true,
    );
    final result = await client.prepare(
      magnet: 'magnet:?xt=urn:btih:0123456789012345678901234567890123456789',
      title: 'Example',
    );
    expect(result?['status'], 'ready');
    expect(result?['streamUrl'], 'http://127.0.0.1:${server.port}/stream/example');
    expect(result?['downloadUrl'], 'http://127.0.0.1:${server.port}/download/example');
    expect(enqueueCount, 0);
    client.dispose();
  });
}
