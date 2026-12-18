import 'package:flutter_test/flutter_test.dart';
import 'package:movie_app_android/backend/provider_metadata.dart';

void main() {
  group('ProviderMetadataService', () {
    test('parses descriptive metadata without extracting media URLs', () {
      final result = ProviderMetadataService.parseMetadata(
        '<title>Fallback</title><meta property="og:title" content="Demo film">'
        '<meta property="og:description" content="Short description">'
        '<meta property="og:image" content="/poster.jpg">'
        '<video src="https://cdn.example/video.mp4"></video>',
        Uri.parse('https://hianime123.me/watch/demo'),
      );
      expect(result['title'], 'Demo film');
      expect(result['description'], 'Short description');
      expect(result['image'], 'https://hianime123.me/poster.jpg');
      expect(result.containsKey('streamUrl'), isFalse);
      expect(result.containsKey('downloadUrl'), isFalse);
    });

    test('rejects external hosts, insecure URLs and credentialed URLs', () {
      for (final value in [
        'https://example.com/item',
        'http://hianime123.me/item',
        'https://user:pass@hianime123.me/item',
        'https://hianime123.me:8443/item',
      ]) {
        expect(() => ProviderMetadataService.validateTarget(value), throwsA(isA<ProviderMetadataException>()));
      }
    });

    test('honors wildcard and exact-end robots rules', () {
      const robots = 'User-agent: *\nDisallow: /*.json\
      expect(
        ProviderMetadataService.robotsAllowsForTest('User-agent: *\nDisallow: /private', Uri.parse('https://hianime123.me/private/item')),
        isFalse,
      );
      expect(
        ProviderMetadataService.robotsAllowsForTest('User-agent: *\nDisallow: /private', Uri.parse('https://hianime123.me/public')),
        isTrue,
      );
    });
  });
}
;
      expect(
        ProviderMetadataService.robotsAllowsForTest(robots, Uri.parse('https://hianime123.me/data.json')),
        isFalse,
      );
      expect(
        ProviderMetadataService.robotsAllowsForTest(robots, Uri.parse('https://hianime123.me/data.json/extra')),
        isTrue,
      );
    });

    test('honors robots disallow rules', () {
      expect(
        ProviderMetadataService.robotsAllowsForTest('User-agent: *\nDisallow: /private', Uri.parse('https://hianime123.me/private/item')),
        isFalse,
      );
      expect(
        ProviderMetadataService.robotsAllowsForTest('User-agent: *\nDisallow: /private', Uri.parse('https://hianime123.me/public')),
        isTrue,
      );
    });
  });
}
