import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:test/test.dart';
import 'package:movie_app_android/backend/direct_transfer_manager.dart';

void main() {
  late HttpServer server;
  late Directory tempDir;
  var segmentRequests = 0;
  var activeSegmentRequests = 0;
  var maxActiveSegmentRequests = 0;
  var failFirstThreeSegments = true;
  var retryHttpRequests = 0;
  final segment = Uint8List.fromList(List<int>.generate(4096, (i) => i % 251));

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('nightflix_direct_retry_');
    segmentRequests = 0;
    activeSegmentRequests = 0;
    maxActiveSegmentRequests = 0;
    failFirstThreeSegments = true;
    retryHttpRequests = 0;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      if (request.uri.path == '/retry.mp4') {
        retryHttpRequests++;
        if (retryHttpRequests == 1) {
          request.response.statusCode = HttpStatus.serviceUnavailable;
        } else {
          final range = request.headers.value(HttpHeaders.rangeHeader);
          final match = range == null
              ? null
              : RegExp(r'^bytes=(\d+)-(\d+)$').firstMatch(range);
          if (match == null) {
            request.response.statusCode = HttpStatus.badRequest;
          } else {
            final start = int.parse(match.group(1)!);
            final end = int.parse(match.group(2)!);
            request.response.statusCode = HttpStatus.partialContent;
            request.response.headers.set(
              HttpHeaders.contentRangeHeader,
              'bytes $start-$end/1024',
            );
            request.response.add(
              List<int>.generate(end - start + 1, (i) => (start + i) % 251),
            );
          }
        }
      } else if (request.uri.path.endsWith('.m3u8')) {
        request.response.headers.contentType = ContentType.text;
        request.response.write('#EXTM3U\n#EXTINF:4.0,\nsegment.ts\n#EXT-X-ENDLIST\n');
      } else if (request.uri.path.endsWith('/segment.ts') || request.uri.path == '/segment.ts') {
        segmentRequests++;
        activeSegmentRequests++;
        if (activeSegmentRequests > maxActiveSegmentRequests) {
          maxActiveSegmentRequests = activeSegmentRequests;
        }
        await Future<void>.delayed(const Duration(milliseconds: 120));
        if (failFirstThreeSegments && segmentRequests <= 3) {
          request.response.statusCode = HttpStatus.serviceUnavailable;
        } else {
          request.response.add(segment);
        }
        activeSegmentRequests--;
      } else {
        request.response.statusCode = HttpStatus.notFound;
      }
      await request.response.close();
    });;
  });

  tearDown(() async {
    await server.close(force: true);
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  Future<Map<String, dynamic>> waitForStatus(
    DirectTransferManager manager,
    String gid,
    Set<String> expected,
  ) async {
    final deadline = DateTime.now().add(const Duration(seconds: 12));
    while (DateTime.now().isBefore(deadline)) {
      final item = manager.item(gid);
      if (item != null && expected.contains(item['status'])) return item;
      await Future<void>.delayed(const Duration(milliseconds: 30));
    }
    fail('Timed out waiting for ${expected.join(', ')}; last item: ${manager.item(gid)}');
  }

  test('HTTP transfer retries a transient server failure with backoff', () async {
    SharedPreferences.setMockInitialValues({});
    final manager = DirectTransferManager(
      allowLocalHostsForTests: true,
      maxConcurrentTransfers: 1,
      maxRetries: 2,
      retryBaseDelay: const Duration(milliseconds: 10),
    );
    final started = await manager.start(
      url: 'http://127.0.0.1:${server.port}/retry.mp4',
      name: 'Retry',
      downloadDirectory: tempDir.path,
    );
    expect(started['status'], 'success');
    final complete = await waitForStatus(manager, started['gid'] as String, {'complete'});
    expect(retryHttpRequests, greaterThan(1));
    final output = File(complete['file_path'] as String);
    expect(await output.length(), 1024);
    await manager.cancel(started['gid'] as String, deleteFile: true);
  });

  test('duplicate URL submissions reuse the existing queue item', () async {
    SharedPreferences.setMockInitialValues({});
    final manager = DirectTransferManager(allowLocalHostsForTests: true);
    final url = 'http://127.0.0.1:${server.port}/movie.m3u8';
    final first = await manager.start(
      url: url,
      name: 'Duplicate',
      downloadDirectory: tempDir.path,
    );
    final second = await manager.start(
      url: url,
      name: 'Duplicate copy',
      downloadDirectory: tempDir.path,
    );

    expect(first['status'], 'success');
    expect(second['status'], 'success');
    expect(second['existing'], isTrue);
    expect(second['gid'], first['gid']);
    expect(manager.list(), hasLength(1));
    await manager.cancel(first['gid'] as String, deleteFile: true);
  });

  test('direct transfer queue enforces configured concurrency', () async {
    SharedPreferences.setMockInitialValues({});
    failFirstThreeSegments = false;
    final manager = DirectTransferManager(
      allowLocalHostsForTests: true,
      maxConcurrentTransfers: 1,
    );
    final first = await manager.start(
      url: 'http://127.0.0.1:${server.port}/first.m3u8',
      name: 'First',
      downloadDirectory: tempDir.path,
    );
    final second = await manager.start(
      url: 'http://127.0.0.1:${server.port}/second.m3u8',
      name: 'Second',
      downloadDirectory: tempDir.path,
    );

    expect(first['status'], 'success');
    expect(second['status'], 'success');
    expect(manager.item(second['gid'] as String)?['status'], 'queued');

    await waitForStatus(manager, first['gid'] as String, {'complete'});
    await waitForStatus(manager, second['gid'] as String, {'complete'});
    expect(maxActiveSegmentRequests, 1);
    await manager.cancel(first['gid'] as String, deleteFile: true);
    await manager.cancel(second['gid'] as String, deleteFile: true);
  });

  test('restores queued direct jobs after app restart', () async {
    SharedPreferences.setMockInitialValues({
      'nightflix_direct_transfers_v1': jsonEncode([
        {
          'id': 'hx_abcd1234',
          'name': 'Queued.ts',
          'url': 'http://127.0.0.1:${server.port}/queued.m3u8',
          'path': '${tempDir.path}/Queued.ts',
          'engine': 'HLS segment engine',
          'status': 'idle',
          'addedAt': DateTime.now().millisecondsSinceEpoch,
        }
      ]),
    });
    failFirstThreeSegments = false;
    final manager = DirectTransferManager(
      allowLocalHostsForTests: true,
      maxConcurrentTransfers: 1,
    );
    await manager.restore(downloadDirectory: tempDir.path);
    final restored = await waitForStatus(manager, 'hx_abcd1234', {'complete'});
    expect(restored['name'], 'Queued.ts');
    expect(await File(restored['file_path'] as String).exists(), isTrue);
    await manager.cancel('hx_abcd1234', deleteFile: true);
  });

  test('restores a completed direct transfer from app-private preferences', () async {
    final file = File('${tempDir.path}/Restored.mp4');
    await file.writeAsBytes(List<int>.generate(2048, (i) => i % 255));
    SharedPreferences.setMockInitialValues({
      'nightflix_direct_transfers_v1': jsonEncode([
        {
          'id': 'hx_abc123',
          'name': 'Restored.mp4',
          'url': 'https://media.example.com/Restored.mp4',
          'path': file.path,
          'engine': 'HTTP range engine',
          'status': 'downloading', // Process stopped after rename but before final state persistence.
          'addedAt': DateTime.now().millisecondsSinceEpoch,
        }
      ]),
    });

    final manager = DirectTransferManager();
    await manager.restore(downloadDirectory: tempDir.path);
    final restored = manager.item('hx_abc123');

    expect(restored?['status'], 'complete');
    expect(restored?['name'], 'Restored.mp4');
    expect(restored?['totalBytes'], 2048);
    expect(restored?['completedBytes'], 2048);
    await manager.cancel('hx_abc123', deleteFile: false);
  });

  test('production direct transfers reject loopback and credentialed URLs', () async {
    final manager = DirectTransferManager();
    final loopback = await manager.start(
      url: 'http://127.0.0.1:${server.port}/movie.m3u8',
      name: 'Blocked',
      downloadDirectory: tempDir.path,
    );
    final privateLan = await manager.start(
      url: 'http://192.168.1.20/video.mp4',
      name: 'Blocked',
      downloadDirectory: tempDir.path,
    );
    final ipv6Loopback = await manager.start(
      url: 'http://[::1]/video.mp4',
      name: 'Blocked',
      downloadDirectory: tempDir.path,
    );
    final credentialed = await manager.start(
      url: 'https://user:secret@example.com/video.mp4',
      name: 'Blocked',
      downloadDirectory: tempDir.path,
    );
    expect(loopback['status'], 'error');
    expect(privateLan['status'], 'error');
    expect(ipv6Loopback['status'], 'error');
    expect(credentialed['status'], 'error');
    expect(manager.list(), isEmpty);
  });

  test('failed HLS transfer restores after restart and retries cleanly', () async {
    SharedPreferences.setMockInitialValues({});
    final manager = DirectTransferManager(allowLocalHostsForTests: true);
    final existing = File('${tempDir.path}/Example.ts');
    await existing.writeAsString('keep existing file');
    final started = await manager.start(
      url: 'http://127.0.0.1:${server.port}/movie.m3u8',
      name: 'Example',
      downloadDirectory: tempDir.path,
    );
    expect(started['status'], 'success');
    final gid = started['gid'] as String;

    final failed = await waitForStatus(manager, gid, {'error'});
    expect(failed['error'], isNotEmpty);
    expect(segmentRequests, 3);

    await manager.persist();
    final recovered = DirectTransferManager(allowLocalHostsForTests: true);
    await recovered.restore(downloadDirectory: tempDir.path);
    expect(recovered.item(gid)?['status'], 'error');
    await manager.cancel(gid, deleteFile: false);

    await recovered.resume(gid);
    final complete = await waitForStatus(recovered, gid, {'complete'});
    final output = File(complete['file_path'] as String);
    expect(output.path, endsWith('Example (2).ts'));
    expect(await output.readAsBytes(), segment);
    expect(await existing.readAsString(), 'keep existing file');

    await recovered.cancel(gid, deleteFile: true);
  });
}
).firstMatch(range);
          if (match == null) {
            request.response.statusCode = HttpStatus.badRequest;
          } else {
            final start = int.parse(match.group(1)!);
            final end = int.parse(match.group(2)!);
            request.response.statusCode = HttpStatus.partialContent;
            request.response.headers.set(HttpHeaders.contentRangeHeader, 'bytes $start-$end/1024');
            request.response.add(List<int>.generate(end - start + 1, (i) => (start + i) % 251));
          }
        }
      } else if (request.uri.path.endsWith('.m3u8')) {
        request.response.headers.contentType = ContentType.text;
        request.response.write('#EXTM3U\n#EXTINF:4.0,\nsegment.ts\n#EXT-X-ENDLIST\n');
      } else if (request.uri.path.endsWith('/segment.ts') || request.uri.path == '/segment.ts') {
        segmentRequests++;
        activeSegmentRequests++;
        if (activeSegmentRequests > maxActiveSegmentRequests) {
          maxActiveSegmentRequests = activeSegmentRequests;
        }
        await Future<void>.delayed(const Duration(milliseconds: 120));
        if (failFirstThreeSegments && segmentRequests <= 3) {
          request.response.statusCode = HttpStatus.serviceUnavailable;
        } else {
          request.response.add(segment);
        }
        activeSegmentRequests--;
      } else {
        request.response.statusCode = HttpStatus.notFound;
      }
      await request.response.close();
    });
  });

  tearDown(() async {
    await server.close(force: true);
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  Future<Map<String, dynamic>> waitForStatus(
    DirectTransferManager manager,
    String gid,
    Set<String> expected,
  ) async {
    final deadline = DateTime.now().add(const Duration(seconds: 12));
    while (DateTime.now().isBefore(deadline)) {
      final item = manager.item(gid);
      if (item != null && expected.contains(item['status'])) return item;
      await Future<void>.delayed(const Duration(milliseconds: 30));
    }
    fail('Timed out waiting for ${expected.join(', ')}; last item: ${manager.item(gid)}');
  }

  test('duplicate URL submissions reuse the existing queue item', () async {
    SharedPreferences.setMockInitialValues({});
    final manager = DirectTransferManager(allowLocalHostsForTests: true);
    final url = 'http://127.0.0.1:${server.port}/movie.m3u8';
    final first = await manager.start(
      url: url,
      name: 'Duplicate',
      downloadDirectory: tempDir.path,
    );
    final second = await manager.start(
      url: url,
      name: 'Duplicate copy',
      downloadDirectory: tempDir.path,
    );

    expect(first['status'], 'success');
    expect(second['status'], 'success');
    expect(second['existing'], isTrue);
    expect(second['gid'], first['gid']);
    expect(manager.list(), hasLength(1));
    await manager.cancel(first['gid'] as String, deleteFile: true);
  });

  test('direct transfer queue enforces configured concurrency', () async {
    SharedPreferences.setMockInitialValues({});
    failFirstThreeSegments = false;
    final manager = DirectTransferManager(
      allowLocalHostsForTests: true,
      maxConcurrentTransfers: 1,
    );
    final first = await manager.start(
      url: 'http://127.0.0.1:${server.port}/first.m3u8',
      name: 'First',
      downloadDirectory: tempDir.path,
    );
    final second = await manager.start(
      url: 'http://127.0.0.1:${server.port}/second.m3u8',
      name: 'Second',
      downloadDirectory: tempDir.path,
    );

    expect(first['status'], 'success');
    expect(second['status'], 'success');
    expect(manager.item(second['gid'] as String)?['status'], 'queued');

    await waitForStatus(manager, first['gid'] as String, {'complete'});
    await waitForStatus(manager, second['gid'] as String, {'complete'});
    expect(maxActiveSegmentRequests, 1);
    await manager.cancel(first['gid'] as String, deleteFile: true);
    await manager.cancel(second['gid'] as String, deleteFile: true);
  });

  test('restores a completed direct transfer from app-private preferences', () async {
    final file = File('${tempDir.path}/Restored.mp4');
    await file.writeAsBytes(List<int>.generate(2048, (i) => i % 255));
    SharedPreferences.setMockInitialValues({
      'nightflix_direct_transfers_v1': jsonEncode([
        {
          'id': 'hx_abc123',
          'name': 'Restored.mp4',
          'url': 'https://media.example.com/Restored.mp4',
          'path': file.path,
          'engine': 'HTTP range engine',
          'status': 'downloading', // Process stopped after rename but before final state persistence.
          'addedAt': DateTime.now().millisecondsSinceEpoch,
        }
      ]),
    });

    final manager = DirectTransferManager();
    await manager.restore(downloadDirectory: tempDir.path);
    final restored = manager.item('hx_abc123');

    expect(restored?['status'], 'complete');
    expect(restored?['name'], 'Restored.mp4');
    expect(restored?['totalBytes'], 2048);
    expect(restored?['completedBytes'], 2048);
    await manager.cancel('hx_abc123', deleteFile: false);
  });

  test('production direct transfers reject loopback and credentialed URLs', () async {
    final manager = DirectTransferManager();
    final loopback = await manager.start(
      url: 'http://127.0.0.1:${server.port}/movie.m3u8',
      name: 'Blocked',
      downloadDirectory: tempDir.path,
    );
    final privateLan = await manager.start(
      url: 'http://192.168.1.20/video.mp4',
      name: 'Blocked',
      downloadDirectory: tempDir.path,
    );
    final ipv6Loopback = await manager.start(
      url: 'http://[::1]/video.mp4',
      name: 'Blocked',
      downloadDirectory: tempDir.path,
    );
    final credentialed = await manager.start(
      url: 'https://user:secret@example.com/video.mp4',
      name: 'Blocked',
      downloadDirectory: tempDir.path,
    );
    expect(loopback['status'], 'error');
    expect(privateLan['status'], 'error');
    expect(ipv6Loopback['status'], 'error');
    expect(credentialed['status'], 'error');
    expect(manager.list(), isEmpty);
  });

  test('failed HLS transfer restores after restart and retries cleanly', () async {
    SharedPreferences.setMockInitialValues({});
    final manager = DirectTransferManager(allowLocalHostsForTests: true);
    final existing = File('${tempDir.path}/Example.ts');
    await existing.writeAsString('keep existing file');
    final started = await manager.start(
      url: 'http://127.0.0.1:${server.port}/movie.m3u8',
      name: 'Example',
      downloadDirectory: tempDir.path,
    );
    expect(started['status'], 'success');
    final gid = started['gid'] as String;

    final failed = await waitForStatus(manager, gid, {'error'});
    expect(failed['error'], isNotEmpty);
    expect(segmentRequests, 3);

    await manager.persist();
    final recovered = DirectTransferManager(allowLocalHostsForTests: true);
    await recovered.restore(downloadDirectory: tempDir.path);
    expect(recovered.item(gid)?['status'], 'error');
    await manager.cancel(gid, deleteFile: false);

    await recovered.resume(gid);
    final complete = await waitForStatus(recovered, gid, {'complete'});
    final output = File(complete['file_path'] as String);
    expect(output.path, endsWith('Example (2).ts'));
    expect(await output.readAsBytes(), segment);
    expect(await existing.readAsString(), 'keep existing file');

    await recovered.cancel(gid, deleteFile: true);
  });
}
