import 'package:flutter_test/flutter_test.dart';
import 'package:movie_app_android/backend/provider_registry.dart';

void main() {
  group('ProviderRegistry', () {
    test('recognizes canonical and subdomain hosts only', () {
      expect(ProviderRegistry.identifyHost('hianime123.me')['providerId'], 'hianime');
      expect(ProviderRegistry.identifyHost('www.hianime123.me')['providerId'], 'hianime');
      expect(ProviderRegistry.identifyHost('HiaNime123.Me.')['providerId'], 'hianime');
      expect(ProviderRegistry.identifyHost('netnaijafilm.run')['providerId'], 'netnaija');
      expect(ProviderRegistry.identifyHost('www.netnaijafilm.run.')['providerId'], 'netnaija');
      expect(ProviderRegistry.identifyHost('notnetnaijafilm.run')['providerId'], 'external');
      expect(ProviderRegistry.identifyHost('hianime123.me.attacker.example')['providerId'], 'external');
      expect(ProviderRegistry.identifyHost(null)['providerId'], 'external');
    });

    test('keeps unverified provider playback and downloads disabled', () {
      for (final id in ['hianime', 'netnaija']) {
        expect(ProviderRegistry.capabilityEnabled(id, 'save_link'), isTrue);
        expect(ProviderRegistry.capabilityEnabled(id, 'open_external'), isTrue);
        expect(ProviderRegistry.capabilityEnabled(id, 'page_metadata'), isTrue);
        expect(ProviderRegistry.capabilityEnabled(id, 'catalogue_browse'), isTrue);
        expect(ProviderRegistry.capabilityEnabled(id, 'playback_handoff'), isFalse);
        expect(ProviderRegistry.capabilityEnabled(id, 'authorized_download'), isFalse);
      }
    });

    test('enables public metadata and catalogue browsing for external links', () {
      expect(ProviderRegistry.capabilityEnabled('external', 'page_metadata'), isTrue);
      expect(ProviderRegistry.capabilityEnabled('external', 'catalogue_browse'), isTrue);
      expect(ProviderRegistry.capabilityEnabled('external', 'playback_handoff'), isFalse);
      expect(ProviderRegistry.capabilityEnabled('external', 'authorized_download'), isFalse);
    });

    test('returns isolated registry values and stable API response', () {
      final first = ProviderRegistry.list();
      first.first['homepageUrl'] = 'https://changed.example/';
      (first.first['hosts'] as List).add('changed.example');
      (first.first['capabilities'] as List).clear();
      (first.first['plannedCapabilities'] as List).clear();
      expect(ProviderRegistry.get('hianime')!['homepageUrl'], 'https://hianime123.me/');
      expect(ProviderRegistry.get('hianime')!['hosts'], ['hianime123.me']);
      expect(ProviderRegistry.get('hianime')!['capabilities'], contains('page_metadata'));
      expect(ProviderRegistry.get('hianime')!['plannedCapabilities'], isNotEmpty);
      expect(ProviderRegistry.response()['status'], 'success');
      expect(ProviderRegistry.response()['providers'], hasLength(3));
    });
  });
}
