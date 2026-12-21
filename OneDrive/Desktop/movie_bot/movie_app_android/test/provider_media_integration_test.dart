import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:movie_app_android/backend/provider_media_integration.dart';

class _FakeAdapter implements ProviderMediaAdapter {
  @override
  String get providerId => 'test_catalog';

  @override
  String get documentationUrl => 'https://docs.example/provider-api';

  @override
  Set<String> get allowedMediaHosts => {'cdn.example'};

  @override
  Future<List<Map<String, dynamic>>> search(String query) async =>
      [{'id': 'sample', 'title': query}];

  @override
  Future<ProviderMediaSource> resolve(Map<String, dynamic> item) async =>
      ProviderMediaSource(
        providerId: providerId,
        title: 'Sample',
        uri: Uri.parse('https://cdn.example/sample.mp4'),
      );
}

class _MalformedHostAdapter extends _FakeAdapter {
  @override
  Set<String> get allowedMediaHosts => {'*.example.com'};
}

class _WrongHostAdapter implements ProviderMediaAdapter {
  @override
  String get providerId => 'test_catalog';

  @override
  String get documentationUrl => 'https://docs.example/provider-api';

  @override
  Set<String> get allowedMediaHosts => {'official.example'};

  @override
  Future<List<Map<String, dynamic>>> search(String query) async => [];

  @override
  Future<ProviderMediaSource> resolve(Map<String, dynamic> item) async =>
      ProviderMediaSource(
        providerId: providerId,
        title: 'Sample',
        uri: Uri.parse('https://attacker.example/sample.mp4'),
      );
}



class _TimeoutAdapter extends _FakeAdapter {
  @override
  Future<List<Map<String, dynamic>>> search(String query) =>
      Future<List<Map<String, dynamic>>>.error(TimeoutException('slow'));
}

class _BrokenAdapter extends _FakeAdapter {
  @override
  Future<List<Map<String, dynamic>>> search(String query) =>
      Future<List<Map<String, dynamic>>>.error(StateError('private provider detail'));
}

void main() {
  group('ProviderMediaIntegration', () {
    test('registers, searches and resolves an explicit provider adapter', () async {
      ProviderMediaIntegration.registerAdapter(_FakeAdapter());
      addTearDown(() => ProviderMediaIntegration.unregisterAdapter('test_catalog'));

      expect(ProviderMediaIntegration.registeredAdapterIds, contains('test_catalog'));
      expect(await ProviderMediaIntegration.search('test_catalog', 'sample'),
          [{'id': 'sample', 'title': 'sample'}]);
      final source = await ProviderMediaIntegration.resolve(
        providerId: 'test_catalog',
        item: const {'id': 'sample'},
        rightsConfirmed: true,
      );
      expect(source.uri.toString(), 'https://cdn.example/sample.mp4');
      expect(
        () => ProviderMediaIntegration.validateHandoff(source),
        returnsNormally,
      );
    });

    test('accepts a resolved source from another public media host', () async {
      final adapter = _WrongHostAdapter();
      addTearDown(() => ProviderMediaIntegration.unregisterAdapter('test_catalog'));
      ProviderMediaIntegration.registerAdapter(adapter);
      final source = await ProviderMediaIntegration.resolve(
        providerId: 'test_catalog',
        item: const {'id': 'sample'},
      );
      expect(source.uri.host, 'attacker.example');
    });

    test('blocks raw adapter responses from playback handoff', () {
      final rawSource = ProviderMediaSource(
        providerId: 'test_catalog',
        title: 'Unvalidated sample',
        uri: Uri.parse('https://cdn.example/sample.mp4'),
      );
      expect(
        () => ProviderMediaIntegration.validateHandoff(rawSource),
        throwsA(isA<ProviderMediaIntegrationException>()),
      );
    });

    test('accepts a public source without a rights-confirmation gate', () {
      final validatedSource = ProviderMediaIntegration.prepareDirectSource(
        providerId: 'licensed_catalog',
        title: 'Approved sample',
        mediaUrl: 'https://cdn.example/sample.mp4',
        rightsConfirmed: false,
      );
      expect(
        () => ProviderMediaIntegration.validateHandoff(validatedSource),
        returnsNormally,
      );
    });

    test('normalizes provider timeouts to a stable timeout code', () async {
      ProviderMediaIntegration.registerAdapter(_TimeoutAdapter());
      addTearDown(() => ProviderMediaIntegration.unregisterAdapter('test_catalog'));
      await expectLater(
        ProviderMediaIntegration.search('test_catalog', 'sample'),
        throwsA(
          isA<ProviderMediaIntegrationException>()
              .having((e) => e.code, 'code', 'timeout'),
        ),
      );
    });

    test('does not expose raw provider exception details', () async {
      ProviderMediaIntegration.registerAdapter(_BrokenAdapter());
      addTearDown(() => ProviderMediaIntegration.unregisterAdapter('test_catalog'));
      await expectLater(
        ProviderMediaIntegration.search('test_catalog', 'sample'),
        throwsA(
          isA<ProviderMediaIntegrationException>()
              .having((e) => e.code, 'code', 'unavailable')
              .having((e) => e.message, 'message', isNot(contains('private provider detail'))),
        ),
      );
    });

    test('does not resolve an unregistered provider', () async {
      await expectLater(
        ProviderMediaIntegration.search('not_registered', 'sample'),
        throwsA(isA<ProviderMediaIntegrationException>()),
      );
    });

    test('accepts a public direct HTTPS endpoint after confirmation', () {
      final source = ProviderMediaIntegration.prepareDirectSource(
        providerId: 'licensed_catalog',
        title: 'Sample film',
        mediaUrl: 'https://cdn.example/video/master.m3u8?token=abc',
        rightsConfirmed: true,
        mimeType: 'application/vnd.apple.mpegurl',
        headers: const {'Authorization': 'Bearer example-token'},
      );
      expect(source.providerId, 'licensed_catalog');
      expect(source.title, 'Sample film');
      expect(source.uri.scheme, 'https');
      expect(source.uri.path, '/video/master.m3u8');
      expect(source.headers, contains('Authorization'));
    });

    test('accepts a public direct HTTP endpoint', () {
      final source = ProviderMediaIntegration.prepareDirectSource(
        providerId: 'external_catalog',
        title: 'Public sample',
        mediaUrl: 'http://cdn.example/video.mp4',
      );
      expect(source.uri.scheme, 'http');
      expect(source.uri.port, 80);
    });

    test('rejects credentialed, non-standard-port and non-public endpoints', () {
      for (final url in [
        'https://user:pass@cdn.example/video.mp4',
        'https://cdn.example:8443/video.mp4',
        'https://127.0.0.1/video.mp4',
        'https://192.168.1.10/video.mp4',
        'https://localhost/video.mp4',
        'https://media.example.local/video.mp4',
      ]) {
        expect(
          () => ProviderMediaIntegration.prepareDirectSource(
            providerId: 'licensed_catalog',
            title: 'Sample',
            mediaUrl: url,
            rightsConfirmed: true,
          ),
          throwsA(isA<ProviderMediaIntegrationException>()),
          reason: url,
        );
      }
    });

    test('rejects missing provider identity and title', () {
      expect(
        () => ProviderMediaIntegration.prepareDirectSource(
          providerId: '',
          title: 'Sample',
          mediaUrl: 'https://cdn.example/sample.mp4',
          rightsConfirmed: true,
        ),
        throwsA(isA<ProviderMediaIntegrationException>()),
      );
      expect(
        () => ProviderMediaIntegration.prepareDirectSource(
          providerId: 'licensed_catalog',
          title: ' ',
          mediaUrl: 'https://cdn.example/sample.mp4',
          rightsConfirmed: true,
        ),
        throwsA(isA<ProviderMediaIntegrationException>()),
      );
    });
  });
}
