import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Public catalogue scraper for provider listing/detail pages.
///
/// It collects titles, descriptions, posters and same-provider page links only.
/// It deliberately does not inspect player embeds, video tags, manifests,
/// media URLs, download buttons, cookies, or authenticated endpoints.
class ProviderCatalogScraper {
  static const _hosts = <String, String>{
    'hianime123.me': 'hianime',
    'netnaijafilm.run': 'netnaija',
  };
  static const _agent = 'NightFlixCatalogueBot/1.0';
  static const _maxBytes = 2 * 1024 * 1024;

  static String providerForHost(String host) {
    final normalized = host.toLowerCase().replaceFirst(RegExp(r'\.+$'), '');
    for (final entry in _hosts.entries) {
      if (normalized == entry.key || normalized.endsWith('.${entry.key}')) {
        return entry.value;
      }
    }
    throw const HttpException('Unsupported catalogue host');
  }

  static Uri validatePage(String value) {
    final uri = Uri.tryParse(value.trim());
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        (uri.hasPort && uri.port != 443)) {
      throw const HttpException('A public HTTPS provider page is required');
    }
    providerForHost(uri.host);
    return uri;
  }

  static bool _sameProviderHttps(Uri target, Uri page) =>
      target.scheme == 'https' &&
      target.host == page.host &&
      target.port == 443 &&
      target.userInfo.isEmpty;

  static Map<String, String> _attrs(String tag) {
    final result = <String, String>{};
    final pattern = RegExp(
      r'''([a-zA-Z_:][-a-zA-Z0-9_:.]*)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))''',
    );
    for (final m in pattern.allMatches(tag)) {
      result[m.group(1)!.toLowerCase()] =
          _decode(m.group(2) ?? m.group(3) ?? m.group(4) ?? '');
    }
    return result;
  }

  static String _decode(String value) => value
      .replaceAll('&amp;', '&')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>');

  static String _plain(String value) => _decode(
        value.replaceAll(RegExp(r'<script\b[^>]*>.*?</script>', caseSensitive: false, dotAll: true), ' ')
            .replaceAll(RegExp(r'<style\b[^>]*>.*?</style>', caseSensitive: false, dotAll: true), ' ')
            .replaceAll(RegExp(r'<[^>]+>'), ' '),
      ).replaceAll(RegExp(r'\s+'), ' ').trim();

  static bool _robotsAllows(String robots, Uri page) {
    var applies = false;
    final rules = <({String path, bool allow})>[];
    for (final raw in robots.split(RegExp(r'\r?\n'))) {
      final line = raw.split('#').first.trim();
      final colon = line.indexOf(':');
      if (colon < 0) continue;
      final key = line.substring(0, colon).trim().toLowerCase();
      final value = line.substring(colon + 1).trim();
      if (key == 'user-agent') {
        applies = value == '*' || value.toLowerCase() == _agent.toLowerCase();
      } else if (applies && (key == 'allow' || key == 'disallow') && value.isNotEmpty) {
        rules.add((path: value, allow: key == 'allow'));
      }
    }
    final path = page.path + (page.hasQuery ? '?${page.query}' : '');
    rules.sort((a, b) {
      final byLength = b.path.length.compareTo(a.path.length);
      return byLength != 0 ? byLength : (b.allow ? 1 : 0).compareTo(a.allow ? 1 : 0);
    });
    for (final rule in rules) {
      final dollar = String.fromCharCode(36);
      final anchored = rule.path.endsWith(dollar);
      final raw = anchored ? rule.path.substring(0, rule.path.length - 1) : rule.path;
      final regex = RegExp('^' + RegExp.escape(raw).replaceAll(r'\*', '.*') + (anchored ? dollar : ''));
      if (regex.hasMatch(path)) return rule.allow;
    }
    return true;
  }

  static Future<List<int>> _read(HttpClientResponse response, int limit) async {
    final out = BytesBuilder(copy: false);
    await for (final chunk in response) {
      if (out.length + chunk.length > limit) throw const HttpException('Provider page exceeds size limit');
      out.add(chunk);
    }
    return out.takeBytes();
  }

  static Future<String> _getText(HttpClient client, Uri uri, {required String accept}) async {
    final req = await client.getUrl(uri).timeout(const Duration(seconds: 10));
    req.followRedirects = false;
    req.headers
      ..set(HttpHeaders.userAgentHeader, _agent)
      ..set(HttpHeaders.acceptHeader, accept);
    final res = await req.close().timeout(const Duration(seconds: 10));
    if (res.isRedirect) {
      await res.drain<void>();
      throw const HttpException('Provider redirect is not followed');
    }
    if (res.statusCode != 200) {
      final status = res.statusCode;
      await res.drain<void>();
      throw HttpException('Provider returned HTTP $status');
    }
    final mime = res.headers.contentType?.mimeType.toLowerCase();
    if (mime != 'text/html' && mime != 'application/xhtml+xml') {
      await res.drain<void>();
      throw const HttpException('Provider response is not an HTML page');
    }
    final bytes = await _read(res, _maxBytes);
    return utf8.decode(bytes, allowMalformed: true);
  }

  /// Scrapes a public listing or detail page into normalized catalogue cards.
  static Future<Map<String, dynamic>> scrape(String input, {int limit = 40}) async {
    final page = validatePage(input);
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final robotsUri = page.replace(path: '/robots.txt', query: null, fragment: null);
      final robotsReq = await client.getUrl(robotsUri).timeout(const Duration(seconds: 8));
      robotsReq.followRedirects = false;
      robotsReq.headers.set(HttpHeaders.userAgentHeader, _agent);
      final robotsRes = await robotsReq.close().timeout(const Duration(seconds: 8));
      if (robotsRes.statusCode == 404) {
        await robotsRes.drain<void>();
      } else if (robotsRes.statusCode == 200) {
        final robots = utf8.decode(await _read(robotsRes, 64 * 1024), allowMalformed: true);
        if (!_robotsAllows(robots, page)) throw const HttpException('Robots policy disallows this page');
      } else {
        await robotsRes.drain<void>();
        throw const HttpException('Could not verify provider robots policy');
      }

      final html = await _getText(client, page, accept: 'text/html,application/xhtml+xml');
      final cards = <Map<String, dynamic>>[];
      final seen = <String>{};
      final anchors = RegExp(r'<a\b[^>]*>[\s\S]*?</a\s*>', caseSensitive: false);
      for (final match in anchors.allMatches(html)) {
        if (cards.length >= limit.clamp(1, 100)) break;
        final tag = match.group(0)!;
        final open = RegExp(r'^<a\b[^>]*>', caseSensitive: false).firstMatch(tag)?.group(0);
        if (open == null) continue;
        final attrs = _attrs(open);
        final href = attrs['href'];
        if (href == null || href.isEmpty) continue;
        final target = page.resolve(href);
        if (!_sameProviderHttps(target, page) ||
            target.path == page.path ||
            !seen.add(target.toString())) continue;

        final title = (attrs['title'] ?? _plain(tag)).trim();
        if (title.length < 2 || title.length > 180) continue;
        final imgTag = RegExp(r'<img\b[^>]*>', caseSensitive: false).firstMatch(tag)?.group(0);
        final imageRaw = imgTag == null ? null : _attrs(imgTag)['data-src'] ?? _attrs(imgTag)['src'];
        String? imageUrl;
        if (imageRaw != null && imageRaw.isNotEmpty) {
          final image = page.resolve(imageRaw);
          if (_sameProviderHttps(image, page)) imageUrl = image.toString();
        }
        cards.add({
          'providerId': providerForHost(page.host),
          'title': title,
          'pageUrl': target.toString(),
          if (imageUrl != null) 'image': imageUrl,
        });
      }
      final titleMatch = RegExp(r'<title\b[^>]*>(.*?)</title\s*>', caseSensitive: false, dotAll: true).firstMatch(html);
      return {
        'status': 'success',
        'providerId': providerForHost(page.host),
        'sourceUrl': page.toString(),
        'pageTitle': titleMatch == null ? '' : _plain(titleMatch.group(1) ?? ''),
        'items': cards,
        'count': cards.length,
        'catalogueOnly': true,
      };
    } on TimeoutException {
      throw const HttpException('Provider catalogue request timed out');
    } finally {
      client.close(force: true);
    }
  }
}
