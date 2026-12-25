import 'package:flutter_test/flutter_test.dart';
import 'package:movie_app_android/backend/omnisave_provider.dart';

void main() {
  test('recognizes HiAnime using its canonical homepage and preserves submitted link', () {
    final result = OmniSaveProvider.recognize('https://hianime123.me/watch/example?id=12#player');
    expect(result?['providerId'], 'hianime');
    expect(result?['providerHomepage'], 'https://hianime123.me/');
    expect(result?['host'], 'hianime123.me');
    expect(result?['status'], 'saved');
    expect(result?['url'], 'https://hianime123.me/watch/example?id=12#player');
    expect(result?['normalizedUrl'], 'https://hianime123.me/watch/example?id=12');
  });

  test('recognizes NetNaija using its canonical homepage', () {
    final result = OmniSaveProvider.recognize('https://netnaijafilm.run/');
    expect(result?['providerId'], 'netnaija');
    expect(result?['providerHomepage'], 'https://netnaijafilm.run/');
  });

  test('normalizes empty paths consistently with the desktop contract', () {
    final result = OmniSaveProvider.recognize('HTTPS://EXAMPLE.COM');
    expect(result?['normalizedUrl'], 'https://example.com/');
    expect(result?['host'], 'example.com');
  });

  test('rejects URLs with whitespace or excessive length', () {
    expect(OmniSaveProvider.recognize('https://exa mple.com'), isNull);
    expect(OmniSaveProvider.recognize('https://example.com/' + List.filled(4100, 'x').join()), isNull);
  });

  test('recognizes provider subdomains and normalizes trailing dots', () {
    final result = OmniSaveProvider.recognize('https://WWW.HIANIME123.ME./');
    expect(result?['providerId'], 'hianime');
    expect(result?['host'], 'www.hianime123.me');
    expect(result?['status'], 'saved');
  });

  test('canonicalizes default ports while preserving the submitted URL', () {
    final https = OmniSaveProvider.recognize('HTTPS://EXAMPLE.COM:443/item?q=1#section');
    expect(https?['url'], 'HTTPS://EXAMPLE.COM:443/item?q=1#section');
    expect(https?['normalizedUrl'], 'https://example.com/item?q=1');
    final http = OmniSaveProvider.recognize('http://example.com:80/item?q=1#other');
    expect(http?['normalizedUrl'], 'http://example.com/item?q=1');
  });

  test('recognizes ordinary HTTPS links without mislabelling them', () {
    final result = OmniSaveProvider.recognize('https://example.com/item');
    expect(result?['providerId'], 'external');
  });

  test('does not misclassify a lookalike provider suffix as a trusted provider', () {
    final result = OmniSaveProvider.recognize('https://hianime123.me.attacker.example/item');
    expect(result?['providerId'], 'external');
    expect(result?['providerHomepage'], '');
  });

  test('rejects unsafe or malformed URL schemes and credentialed URLs', () {
    expect(OmniSaveProvider.recognize('javascript:alert(1)'), isNull);
    expect(OmniSaveProvider.recognize('file:///etc/passwd'), isNull);
    expect(OmniSaveProvider.recognize('https://user:pass@example.com/item'), isNull);
    expect(OmniSaveProvider.recognize('not a url'), isNull);
  });
}
