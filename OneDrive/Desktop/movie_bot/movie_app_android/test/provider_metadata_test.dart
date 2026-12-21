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

    test('rejects external hosts', () {
      for (final value in [
        'https://example.com/item',
      ]) {
        expect(
          () => ProviderMetadataService.validateTarget(value),
          throwsA(isA<ProviderMetadataException>()),
        );
      }
    });
  });
}
