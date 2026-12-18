import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:movie_app_android/backend/provider_catalog_scraper.dart';

void main() {
  group('ProviderCatalogScraper', () {
    test('recognizes configured provider hosts and subdomains', () {
      expect(ProviderCatalogScraper.providerForHost('hianime123.me'), 'hianime');
      expect(ProviderCatalogScraper.providerForHost('www.hianime123.me'), 'hianime');
      expect(ProviderCatalogScraper.providerForHost('netnaijafilm.run'), 'netnaija');
      expect(ProviderCatalogScraper.providerForHost('cdn.netnaijafilm.run'), 'netnaija');
    });

    test('accepts only credential-free HTTPS pages on configured hosts', () {
      expect(
        ProviderCatalogScraper.validatePage('https://hianime123.me/').host,
        'hianime123.me',
      );
      expect(
        ProviderCatalogScraper.validatePage('https://netnaijafilm.run/browse').path,
        '/browse',
      );
      for (final value in [
        'http://hianime123.me/',
        'https://user@hianime123.me/',
        'https://hianime123.me:444/',
        'https://hianime123.me.attacker.example/',
        'https://unknown.example/',
      ]) {
        expect(
          () => ProviderCatalogScraper.validatePage(value),
          throwsA(isA<HttpException>()),
          reason: 'Should reject $value',
        );
      }
    });

    test('rejects unconfigured hosts directly', () {
      expect(
        () => ProviderCatalogScraper.providerForHost('notnetnaijafilm.run'),
        throwsA(isA<HttpException>()),
      );
    });
  });
}
