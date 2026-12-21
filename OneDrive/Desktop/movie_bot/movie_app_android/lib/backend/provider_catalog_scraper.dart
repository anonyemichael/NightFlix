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
    return 'external';
  }

  static bool _isPrivateAddress(InternetAddress address) {
    final b = address.rawAddress;
    if (address.type == InternetAddressType.IPv4) {
      return b[0] == 0 || b[0] == 10 || b[0] == 127 || b[0] >= 224 ||
          (b[0] == 169 && b[1] == 254) ||
          (b[0] == 172 && b[1] >= 16 && b[1] <= 31) ||
          (b[0] == 192 && b[1] == 168) ||
          (b[0] == 100 && b[1] >= 64 && b[1] <= 127);
    }
    final allZero = b.every((v) => v == 0);
    return allZero || (allZero && b.last == 1) || b[0] == 0xfc ||
        b[0] == 0xfd || (b[0] == 0xfe && (b[1] & 0xc0) == 0x80) ||
        b[0] == 0xff || (b[0] & 0xe0) != 0x20;
  }

  static bool _isLocalHost(String host) {
    final value = host.toLowerCase().replaceFirst(RegExp(r'\.$'), '');
    if (value == 'localhost' || value.endsWith('.localhost') ||
        value.endsWith('.local') || value.endsWith('.internal')) return true;
    final address = InternetAddress.tryParse(value);
    return address != null && _isPrivateAddress(address);
  }

  static Future<bool> _hostIsPublic(String host) async {
    if (_isLocalHost(host)) return false;
    final literal = InternetAddress.tryParse(host);
    if (literal != null) return !_isPrivateAddress(literal);
    try {
      final addresses = await InternetAddress.lookup(host)
          .timeout(const Duration(seconds: 4));
      return addresses.isNotEmpty && addresses.every((a) => !_isPrivateAddress(a));
    } catch (_) {
      return false;
    }
  }

  static Uri validatePage(String value) {
    final uri = Uri.tryParse(value.trim());
    if (uri == null ||
        !{'http', 'https'}.contains(uri.scheme.toLowerCase()) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        (uri.hasPort &&
            ((uri.scheme == 'https' && uri.port != 443) ||
                (uri.scheme == 'http' && uri.port != 80))) ||
        _isLocalHost(uri.host)) {
      throw const HttpException('A public HTTP or HTTPS provider page is required');
    }
    return uri;
  }

  static bool _sameProvider(Uri target, Uri page) =>
      target.scheme == page.scheme &&
      target.host.toLowerCase() == page.host.toLowerCase() &&
      target.port == page.port &&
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
      if (!await _hostIsPublic(page.host)) {
        throw const HttpException('Private or unreachable catalogue hosts are not allowed');
      }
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
        if (!_sameProvider(target, page) ||
            target.path == page.path ||
            !seen.add(target.toString())) continue;

        final title = (attrs['title'] ?? _plain(tag)).trim();
        if (title.length < 2 || title.length > 180) continue;
        final imgTag = RegExp(r'<img\b[^>]*>', caseSensitive: false).firstMatch(tag)?.group(0);
        final imageRaw = imgTag == null ? null : _attrs(imgTag)['data-src'] ?? _attrs(imgTag)['src'];
        String? imageUrl;
        if (imageRaw != null && imageRaw.isNotEmpty) {
          final image = page.resolve(imageRaw);
          if (_sameProvider(image, page)) imageUrl = image.toString();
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
), '');
    if (value == 'localhost' || value.endsWith('.localhost') ||
        value.endsWith('.local') || value.endsWith('.internal')) return true;
    final address = InternetAddress.tryParse(value);
    return address != null && _isPrivateAddress(address);
  }

  static Future<bool> _hostIsPublic(String host) async {
    if (_isLocalHost(host)) return false;
    final literal = InternetAddress.tryParse(host);
    if (literal != null) return !_isPrivateAddress(literal);
    try {
      final addresses = await InternetAddress.lookup(host)
          .timeout(const Duration(seconds: 4));
      return addresses.isNotEmpty && addresses.every((a) => !_isPrivateAddress(a));
    } catch (_) {
      return false;
    }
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
