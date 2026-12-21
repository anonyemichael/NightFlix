import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:movie_app_android/backend/provider_catalog_scraper.dart';
import 'package:movie_app_android/backend/provider_metadata.dart';

void main() {
  providerMetadataTests();
  group('ProviderCatalogScraper', () {
    test('recognizes configured provider hosts and subdomains', () {
      expect(ProviderCatalogScraper.providerForHost('hianime123.me'), 'hianime');
      expect(ProviderCatalogScraper.providerForHost('www.hianime123.me'), 'hianime');
      expect(ProviderCatalogScraper.providerForHost('netnaijafilm.run'), 'netnaija');
      expect(ProviderCatalogScraper.providerForHost('cdn.netnaijafilm.run'), 'netnaija');
    });

    test('accepts public HTTP and HTTPS pages on any provider host', () {
      expect(
        ProviderCatalogScraper.validatePage('https://hianime123.me/').host,
        'hianime123.me',
      );
      expect(
        ProviderCatalogScraper.validatePage('https://netnaijafilm.run/browse').path,
        '/browse',
      );
      expect(
        ProviderCatalogScraper.validatePage('http://unknown.example/catalog').host,
        'unknown.example',
      );
      expect(ProviderCatalogScraper.providerForHost('unknown.example'), 'external');
      expect(
        ProviderCatalogScraper.providerForHost('hianime123.me.attacker.example'),
        'external',
      );
      for (final value in [
        'https://user@hianime123.me/',
        'https://hianime123.me:444/',
      ]) {
        expect(
          () => ProviderCatalogScraper.validatePage(value),
          throwsA(isA<HttpException>()),
          reason: 'Should reject $value',
        );
      }
    });

    test('rejects local and private provider pages', () {
      for (final value in [
        'http://localhost/',
        'https://127.0.0.1/',
        'https://192.168.1.20/',
      ]) {
        expect(
          () => ProviderCatalogScraper.validatePage(value),
          throwsA(isA<HttpException>()),
          reason: value,
        );
      }
    });
  });
}

void providerMetadataTests() {
  group('ProviderMetadataService', () {
    test('accepts public external HTTP and HTTPS provider pages', () {
      expect(
        ProviderMetadataService.validateTarget('https://media.example/catalog').host,
        'media.example',
      );
      expect(
        ProviderMetadataService.validateTarget('http://media.example/catalog').scheme,
        'http',
      );
    });

    test('rejects credentialed, unsupported, private and custom-port URLs', () {
      for (final value in [
        'https://user:pass@media.example/',
        'file:///etc/passwd',
        'http://localhost/',
        'https://127.0.0.1/',
        'https://192.168.1.20/',
        'https://media.example:8443/',
      ]) {
        expect(
          () => ProviderMetadataService.validateTarget(value),
          throwsA(isA<ProviderMetadataException>()),
          reason: value,
        );
      }
    });

    test('extracts title, description and poster metadata', () {
      final result = ProviderMetadataService.parseMetadata(
        '<title>Example Film</title>'
        '<meta property="og:description" content="A sample description">'
        '<meta property="og:image" content="/poster.jpg">',
        Uri.parse('https://media.example/watch/1'),
      );
      expect(result['title'], 'Example Film');
      expect(result['description'], 'A sample description');
      expect(result['image'], 'https://media.example/poster.jpg');
    });
  });
}

