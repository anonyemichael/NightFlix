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
    if (uri == null || uri.host.isEmpty) {
      throw const ProviderMetadataException(
        'malformed_response',
        'A valid provider URL is required.',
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

  static Future<Map<String, dynamic>> fetch(String input) async {
    final uri = validateTarget(input);
    final provider = ProviderRegistry.identifyHost(uri.host);
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 8);
    try {
      final request = await client.getUrl(uri);
      request.headers.set(HttpHeaders.userAgentHeader, userAgent);
      request.headers.set(HttpHeaders.acceptHeader, 'text/html');
      final response =
          await request.close().timeout(const Duration(seconds: 8));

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
