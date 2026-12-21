import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'provider_registry.dart';

class ProviderMetadataException implements Exception {
  final String code;
  final String message;
  final int statusCode;

  const ProviderMetadataException(this.code, this.message, this.statusCode);

  @override
  String toString() => message;
}

/// Retrieves descriptive page metadata only. It never inspects media players,
/// manifests, stream URLs, or download links.
class ProviderMetadataService {
  static const userAgent = 'NightFlixMetadataBot';
  static const maxPageBytes = 1024 * 1024;
  static const maxRobotsBytes = 64 * 1024;

  static bool _isPrivateAddress(InternetAddress address) {
    final b = address.rawAddress;
    if (address.type == InternetAddressType.IPv4) {
      return b[0] == 0 || b[0] == 10 || b[0] == 127 || b[0] >= 224 ||
          (b[0] == 169 && b[1] == 254) ||
          (b[0] == 172 && b[1] >= 16 && b[1] <= 31) ||
          (b[0] == 192 && b[1] == 168) ||
          (b[0] == 100 && b[1] >= 64 && b[1] <= 127);
    }
    final mappedV4 = b.take(10).every((v) => v == 0) && b[10] == 0xff && b[11] == 0xff;
    if (mappedV4) {
      final v = b.sublist(12);
      return v[0] == 0 || v[0] == 10 || v[0] == 127 || v[0] >= 224 ||
          (v[0] == 169 && v[1] == 254) ||
          (v[0] == 172 && v[1] >= 16 && v[1] <= 31) ||
          (v[0] == 192 && v[1] == 168) ||
          (v[0] == 100 && v[1] >= 64 && v[1] <= 127);
    }
    final allZero = b.every((v) => v == 0);
    final loopback = allZero && b.last == 1;
    return allZero || loopback || b[0] == 0xfc || b[0] == 0xfd ||
        (b[0] == 0xfe && (b[1] & 0xc0) == 0x80) || b[0] == 0xff ||
        (b[0] & 0xe0) != 0x20;
  }

  static bool _isLocalOrPrivateHost(String host) {
    final value = host.toLowerCase().replaceFirst(RegExp(r'\.$'), '');
    if (value == 'localhost' || value.endsWith('.localhost') ||
        value.endsWith('.local') || value.endsWith('.internal')) return true;
    final address = InternetAddress.tryParse(value);
    return address != null && _isPrivateAddress(address);
  }

  static Future<bool> _hostIsPublic(String host) async {
    if (_isLocalOrPrivateHost(host)) return false;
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

  static Uri validateTarget(String input) {
    final raw = input.trim();
    if (raw.isEmpty || raw.length > 4096 || raw.contains(RegExp(r'\s'))) {
      throw const ProviderMetadataException(
        'malformed_response',
        'A valid provider URL is required.',
        400,
      );
    }
    final uri = Uri.tryParse(raw);
    if (uri == null ||
        !uri.hasAuthority ||
        uri.host.isEmpty ||
        !{'http', 'https'}.contains(uri.scheme.toLowerCase()) ||
        uri.userInfo.isNotEmpty ||
        (uri.hasPort &&
            ((uri.scheme.toLowerCase() == 'https' && uri.port != 443) ||
                (uri.scheme.toLowerCase() == 'http' && uri.port != 80))) ||
        _isLocalOrPrivateHost(uri.host)) {
      throw const ProviderMetadataException(
        'unsupported',
        'A public, credential-free HTTP or HTTPS page is required.',
        400,
      );
    }
    return uri;
  }

  static Map<String, String> _attributes(String tag) {
    final attrs = <String, String>{};
    final expression = RegExp(
      r'''([a-zA-Z_:][-a-zA-Z0-9_:.]*)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))''',
    );
    for (final match in expression.allMatches(tag)) {
      attrs[match.group(1)!.toLowerCase()] =
          (match.group(2) ?? match.group(3) ?? match.group(4) ?? '').trim();
    }
    return attrs;
  }

  static String _decodeEntities(String value) => value
      .replaceAll('&amp;', '&')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>');

  static String? _safeImage(String? raw, Uri page) {
    if (raw == null || raw.trim().isEmpty) return null;
    final image = page.resolve(raw.trim());
    if (image.scheme != 'https' ||
        image.host.isEmpty ||
        image.userInfo.isNotEmpty ||
        (image.hasPort && image.port != 443)) {
      return null;
    }
    final value = image.toString();
    return value.substring(0, value.length.clamp(0, 2048).toInt());
  }

  static Map<String, dynamic> parseMetadata(String html, Uri page) {
    final meta = <String, String>{};
    final metaTags = RegExp(r'<meta\b[^>]*>', caseSensitive: false);
    for (final match in metaTags.allMatches(html)) {
      final attrs = _attributes(match.group(0)!);
      final key = (attrs['property'] ?? attrs['name'] ?? '').toLowerCase();
      final value = attrs['content'] ?? '';
      if (key.isNotEmpty && value.isNotEmpty) {
        meta.putIfAbsent(key, () => _decodeEntities(value));
      }
    }

    final titlePattern = RegExp(
      r'<title\b[^>]*>(.*?)</title\s*>',
      caseSensitive: false,
      dotAll: true,
    );
    final titleTag = titlePattern.firstMatch(html)?.group(1) ?? '';
    final title = (meta['og:title'] ??
            meta['twitter:title'] ??
            _decodeEntities(titleTag.replaceAll(RegExp(r'<[^>]+>'), ' ')))
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    final description =
        (meta['og:description'] ??
                meta['description'] ??
                meta['twitter:description'] ??
                '')
            .replaceAll(RegExp(r'\s+'), ' ')
            .trim();

    return {
      'title': title.substring(0, title.length.clamp(0, 180).toInt()),
      'description':
          description.substring(0, description.length.clamp(0, 1000).toInt()),
      'image': _safeImage(meta['og:image'] ?? meta['twitter:image'], page),
    };
  }

  static bool _robotsAllows(String robots, Uri page) {
    final lines = robots.split(RegExp(r'\r?\n'));
    final rules = <({String path, bool allow})>[];
    var applies = false;
    var hasRules = false;

    for (final raw in lines) {
      final line = raw.split('#').first.trim();
      final colon = line.indexOf(':');
      if (colon < 0) continue;
      final key = line.substring(0, colon).trim().toLowerCase();
      final value = line.substring(colon + 1).trim();

      if (key == 'user-agent') {
        if (hasRules) {
          applies = false;
          hasRules = false;
        }
        if (value == '*' || value.toLowerCase() == userAgent.toLowerCase()) {
          applies = true;
        }
      } else if (applies && (key == 'allow' || key == 'disallow')) {
        hasRules = true;
        if (value.isNotEmpty) {
          rules.add((path: value, allow: key == 'allow'));
        }
      }
    }

    final requestPath = page.path + (page.hasQuery ? '?' + page.query : '');
    rules.sort((a, b) {
      final lengthOrder = b.path.length.compareTo(a.path.length);
      if (lengthOrder != 0) return lengthOrder;
      return (b.allow ? 1 : 0).compareTo(a.allow ? 1 : 0);
    });

    for (final rule in rules) {
      final dollar = String.fromCharCode(36);
      final anchored = rule.path.endsWith(dollar);
      final rawPattern = anchored
          ? rule.path.substring(0, rule.path.length - 1)
          : rule.path;
      final pattern = RegExp.escape(rawPattern).replaceAll(r'\*', '.*');
      final expression = RegExp('^' + pattern + (anchored ? dollar : ''));
      if (expression.hasMatch(requestPath)) return rule.allow;
    }
    return true;
  }

  static bool robotsAllowsForTest(String robots, Uri page) =>
      _robotsAllows(robots, page);

  static Future<Map<String, dynamic>> fetch(String input) async {
    final uri = validateTarget(input);
    final provider = ProviderRegistry.identifyHost(uri.host);
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 8);

    try {
      if (!await _hostIsPublic(uri.host)) {
        throw const ProviderMetadataException(
          'unsupported',
          'Private or unreachable provider hosts are not allowed.',
          400,
        );
      }
      final robotsUri =
          uri.replace(path: '/robots.txt', query: null, fragment: null);
      final robotsRequest = await client.getUrl(robotsUri);
      robotsRequest.followRedirects = false;
      robotsRequest.headers.set(HttpHeaders.userAgentHeader, userAgent);
      final robotsResponse =
          await robotsRequest.close().timeout(const Duration(seconds: 8));

      if (robotsResponse.statusCode == 404) {
        await robotsResponse.drain<void>();
      } else if (robotsResponse.statusCode != 200) {
        await robotsResponse.drain<void>();
        throw const ProviderMetadataException(
          'unauthorized',
          'The provider robots policy could not be verified.',
          403,
        );
      } else {
        final robotsBytes = await _readBounded(
          robotsResponse,
          maxRobotsBytes,
        );
        final robots = utf8.decode(robotsBytes, allowMalformed: true);
        if (!_robotsAllows(robots, uri)) {
          throw const ProviderMetadataException(
            'unauthorized',
            'The provider robots policy does not permit this metadata request.',
            403,
          );
        }
      }

      final request = await client.getUrl(uri);
      request.followRedirects = false;
      request.headers.set(HttpHeaders.userAgentHeader, userAgent);
      request.headers.set(HttpHeaders.acceptHeader, 'text/html');
      final response =
          await request.close().timeout(const Duration(seconds: 8));

      if (response.isRedirect) {
        await response.drain<void>();
        throw const ProviderMetadataException(
          'unsupported',
          'Provider redirects are not followed by metadata lookup.',
          400,
        );
      }
      if (response.statusCode != 200) {
        final status = response.statusCode;
        await response.drain<void>();
        throw ProviderMetadataException(
          'unavailable',
          'Provider returned HTTP ' + status.toString() + '.',
          502,
        );
      }

      final contentType = response.headers.contentType?.mimeType.toLowerCase();
      if (contentType != 'text/html' &&
          contentType != 'application/xhtml+xml') {
        await response.drain<void>();
        throw const ProviderMetadataException(
          'unsupported',
          'The provider response is not an HTML page.',
          415,
        );
      }

      final bytes = await _readBounded(response, maxPageBytes);
      final charset = response.headers.contentType?.charset?.toLowerCase();
      final html = _decode(bytes, charset);
      return {
        'status': 'success',
        'providerId': provider['providerId'],
        'providerName': provider['displayName'],
        'sourceUrl': uri.toString(),
        ...parseMetadata(html, uri),
        'metadataOnly': true,
        'capabilities': ['page_metadata'],
      };
    } on ProviderMetadataException {
      rethrow;
    } on TimeoutException {
      throw const ProviderMetadataException(
        'timeout',
        'The provider metadata request timed out.',
        504,
      );
    } catch (_) {
      throw const ProviderMetadataException(
        'unavailable',
        'The provider metadata request failed.',
        502,
      );
    } finally {
      client.close(force: true);
    }
  }

  static Future<List<int>> _readBounded(
    HttpClientResponse response,
    int limit,
  ) async {
    final builder = BytesBuilder(copy: false);
    await for (final chunk in response) {
      if (builder.length + chunk.length > limit) {
        throw const ProviderMetadataException(
          'malformed_response',
          'The provider page is too large to inspect.',
          413,
        );
      }
      builder.add(chunk);
    }
    return builder.takeBytes();
  }

  static String _decode(List<int> bytes, String? charset) {
    if (charset == 'iso-8859-1' || charset == 'latin1') {
      return latin1.decode(bytes);
    }
    return utf8.decode(bytes, allowMalformed: true);
  }
}
), '');
    if (value == 'localhost' || value.endsWith('.localhost') ||
        value.endsWith('.local') || value.endsWith('.internal')) return true;
    final address = InternetAddress.tryParse(value);
    return address != null && _isPrivateAddress(address);
  }

  static Future<bool> _hostIsPublic(String host) async {
    if (_isLocalOrPrivateHost(host)) return false;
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

  static Uri validateTarget(String input) {
    final raw = input.trim();
    if (raw.isEmpty || raw.length > 4096 || raw.contains(RegExp(r'\s'))) {
      throw const ProviderMetadataException(
        'malformed_response',
        'A valid provider URL is required.',
        400,
      );
    }
    final uri = Uri.tryParse(raw);
    if (uri == null ||
        !uri.hasAuthority ||
        uri.host.isEmpty ||
        uri.scheme.toLowerCase() != 'https' ||
        uri.userInfo.isNotEmpty ||
        (uri.hasPort && uri.port != 443)) {
      throw const ProviderMetadataException(
        'unsupported',
        'Only credential-free HTTPS provider pages are supported.',
        400,
      );
    }
    final provider = ProviderRegistry.identifyHost(uri.host);
    if (provider['providerId'] == 'external') {
      throw const ProviderMetadataException(
        'unsupported',
        'Metadata lookup is limited to configured providers.',
        404,
      );
    }
    return uri;
  }

  static Map<String, String> _attributes(String tag) {
    final attrs = <String, String>{};
    final expression = RegExp(
      r'''([a-zA-Z_:][-a-zA-Z0-9_:.]*)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))''',
    );
    for (final match in expression.allMatches(tag)) {
      attrs[match.group(1)!.toLowerCase()] =
          (match.group(2) ?? match.group(3) ?? match.group(4) ?? '').trim();
    }
    return attrs;
  }

  static String _decodeEntities(String value) => value
      .replaceAll('&amp;', '&')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>');

  static String? _safeImage(String? raw, Uri page) {
    if (raw == null || raw.trim().isEmpty) return null;
    final image = page.resolve(raw.trim());
    if (image.scheme != 'https' ||
        image.host.isEmpty ||
        image.userInfo.isNotEmpty ||
        (image.hasPort && image.port != 443)) {
      return null;
    }
    final value = image.toString();
    return value.substring(0, value.length.clamp(0, 2048).toInt());
  }

  static Map<String, dynamic> parseMetadata(String html, Uri page) {
    final meta = <String, String>{};
    final metaTags = RegExp(r'<meta\b[^>]*>', caseSensitive: false);
    for (final match in metaTags.allMatches(html)) {
      final attrs = _attributes(match.group(0)!);
      final key = (attrs['property'] ?? attrs['name'] ?? '').toLowerCase();
      final value = attrs['content'] ?? '';
      if (key.isNotEmpty && value.isNotEmpty) {
        meta.putIfAbsent(key, () => _decodeEntities(value));
      }
    }

    final titlePattern = RegExp(
      r'<title\b[^>]*>(.*?)</title\s*>',
      caseSensitive: false,
      dotAll: true,
    );
    final titleTag = titlePattern.firstMatch(html)?.group(1) ?? '';
    final title = (meta['og:title'] ??
            meta['twitter:title'] ??
            _decodeEntities(titleTag.replaceAll(RegExp(r'<[^>]+>'), ' ')))
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    final description =
        (meta['og:description'] ??
                meta['description'] ??
                meta['twitter:description'] ??
                '')
            .replaceAll(RegExp(r'\s+'), ' ')
            .trim();

    return {
      'title': title.substring(0, title.length.clamp(0, 180).toInt()),
      'description':
          description.substring(0, description.length.clamp(0, 1000).toInt()),
      'image': _safeImage(meta['og:image'] ?? meta['twitter:image'], page),
    };
  }

  static bool _robotsAllows(String robots, Uri page) {
    final lines = robots.split(RegExp(r'\r?\n'));
    final rules = <({String path, bool allow})>[];
    var applies = false;
    var hasRules = false;

    for (final raw in lines) {
      final line = raw.split('#').first.trim();
      final colon = line.indexOf(':');
      if (colon < 0) continue;
      final key = line.substring(0, colon).trim().toLowerCase();
      final value = line.substring(colon + 1).trim();

      if (key == 'user-agent') {
        if (hasRules) {
          applies = false;
          hasRules = false;
        }
        if (value == '*' || value.toLowerCase() == userAgent.toLowerCase()) {
          applies = true;
        }
      } else if (applies && (key == 'allow' || key == 'disallow')) {
        hasRules = true;
        if (value.isNotEmpty) {
          rules.add((path: value, allow: key == 'allow'));
        }
      }
    }

    final requestPath = page.path + (page.hasQuery ? '?' + page.query : '');
    rules.sort((a, b) {
      final lengthOrder = b.path.length.compareTo(a.path.length);
      if (lengthOrder != 0) return lengthOrder;
      return (b.allow ? 1 : 0).compareTo(a.allow ? 1 : 0);
    });

    for (final rule in rules) {
      final dollar = String.fromCharCode(36);
      final anchored = rule.path.endsWith(dollar);
      final rawPattern = anchored
          ? rule.path.substring(0, rule.path.length - 1)
          : rule.path;
      final pattern = RegExp.escape(rawPattern).replaceAll(r'\*', '.*');
      final expression = RegExp('^' + pattern + (anchored ? dollar : ''));
      if (expression.hasMatch(requestPath)) return rule.allow;
    }
    return true;
  }

  static bool robotsAllowsForTest(String robots, Uri page) =>
      _robotsAllows(robots, page);

  static Future<Map<String, dynamic>> fetch(String input) async {
    final uri = validateTarget(input);
    final provider = ProviderRegistry.identifyHost(uri.host);
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 8);

    try {
      final robotsUri =
          uri.replace(path: '/robots.txt', query: null, fragment: null);
      final robotsRequest = await client.getUrl(robotsUri);
      robotsRequest.followRedirects = false;
      robotsRequest.headers.set(HttpHeaders.userAgentHeader, userAgent);
      final robotsResponse =
          await robotsRequest.close().timeout(const Duration(seconds: 8));

      if (robotsResponse.statusCode == 404) {
        await robotsResponse.drain<void>();
      } else if (robotsResponse.statusCode != 200) {
        await robotsResponse.drain<void>();
        throw const ProviderMetadataException(
          'unauthorized',
          'The provider robots policy could not be verified.',
          403,
        );
      } else {
        final robotsBytes = await _readBounded(
          robotsResponse,
          maxRobotsBytes,
        );
        final robots = utf8.decode(robotsBytes, allowMalformed: true);
        if (!_robotsAllows(robots, uri)) {
          throw const ProviderMetadataException(
            'unauthorized',
            'The provider robots policy does not permit this metadata request.',
            403,
          );
        }
      }

      final request = await client.getUrl(uri);
      request.followRedirects = false;
      request.headers.set(HttpHeaders.userAgentHeader, userAgent);
      request.headers.set(HttpHeaders.acceptHeader, 'text/html');
      final response =
          await request.close().timeout(const Duration(seconds: 8));

      if (response.isRedirect) {
        await response.drain<void>();
        throw const ProviderMetadataException(
          'unsupported',
          'Provider redirects are not followed by metadata lookup.',
          400,
        );
      }
      if (response.statusCode != 200) {
        final status = response.statusCode;
        await response.drain<void>();
        throw ProviderMetadataException(
          'unavailable',
          'Provider returned HTTP ' + status.toString() + '.',
          502,
        );
      }

      final contentType = response.headers.contentType?.mimeType.toLowerCase();
      if (contentType != 'text/html' &&
          contentType != 'application/xhtml+xml') {
        await response.drain<void>();
        throw const ProviderMetadataException(
          'unsupported',
          'The provider response is not an HTML page.',
          415,
        );
      }

      final bytes = await _readBounded(response, maxPageBytes);
      final charset = response.headers.contentType?.charset?.toLowerCase();
      final html = _decode(bytes, charset);
      return {
        'status': 'success',
        'providerId': provider['providerId'],
        'providerName': provider['displayName'],
        'sourceUrl': uri.toString(),
        ...parseMetadata(html, uri),
        'metadataOnly': true,
        'capabilities': ['page_metadata'],
      };
    } on ProviderMetadataException {
      rethrow;
    } on TimeoutException {
      throw const ProviderMetadataException(
        'timeout',
        'The provider metadata request timed out.',
        504,
      );
    } catch (_) {
      throw const ProviderMetadataException(
        'unavailable',
        'The provider metadata request failed.',
        502,
      );
    } finally {
      client.close(force: true);
    }
  }

  static Future<List<int>> _readBounded(
    HttpClientResponse response,
    int limit,
  ) async {
    final builder = BytesBuilder(copy: false);
    await for (final chunk in response) {
      if (builder.length + chunk.length > limit) {
        throw const ProviderMetadataException(
          'malformed_response',
          'The provider page is too large to inspect.',
          413,
        );
      }
      builder.add(chunk);
    }
    return builder.takeBytes();
  }

  static String _decode(List<int> bytes, String? charset) {
    if (charset == 'iso-8859-1' || charset == 'latin1') {
      return latin1.decode(bytes);
    }
    return utf8.decode(bytes, allowMalformed: true);
  }
}
