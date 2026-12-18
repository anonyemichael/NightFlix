import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'provider_media_integration.dart';

/// Narrow transport contract for documented HiAnime API operations.
abstract interface class HiAnimeApi {
  Future<List<Map<String, dynamic>>> searchCatalogue(String query);

  Future<HiAnimeResolvedSource> resolveAuthorizedSource(
    Map<String, dynamic> item,
  );
}

@immutable
class HiAnimeResolvedSource {
  final String title;
  final Uri uri;
  final String? mimeType;
  final Map<String, String> headers;

  const HiAnimeResolvedSource({
    required this.title,
    required this.uri,
    this.mimeType,
    this.headers = const {},
  });
}

/// HTTP implementation of the transport contract.
///
/// Endpoint URIs and JSON field names must come from the provider's
/// documentation. No undocumented website routes or player-page scraping
/// are used. The resolution endpoint must explicitly authorize the source.
class HttpHiAnimeApi implements HiAnimeApi {
  HttpHiAnimeApi({
    required this.searchEndpoint,
    required this.resolveEndpoint,
    required Set<String> allowedMediaHosts,
    this.client,
    this.timeout = const Duration(seconds: 15),
    this.searchQueryParameter = 'query',
    this.itemIdField = 'id',
    this.resultsField = 'results',
    this.sourceUrlField = 'url',
    this.titleField = 'title',
    this.descriptionField = 'description',
    this.posterField = 'poster',
    this.mimeTypeField = 'mimeType',
    this.authorizedField = 'authorized',
  }) : allowedMediaHosts = Set.unmodifiable(
          allowedMediaHosts.map((host) => host.trim().toLowerCase()),
        ) {
    _validateHttpsEndpoint(searchEndpoint, 'search');
    _validateHttpsEndpoint(resolveEndpoint, 'resolve');
    if (this.allowedMediaHosts.isEmpty ||
        this.allowedMediaHosts.any((host) => host.isEmpty || host.contains('*'))) {
      throw ArgumentError('Provide exact documented media hostnames.');
    }
    if (timeout <= Duration.zero) {
      throw ArgumentError.value(timeout, 'timeout', 'Must be positive.');
    }
  }

  final Uri searchEndpoint;
  final Uri resolveEndpoint;
  final Set<String> allowedMediaHosts;
  final http.Client? client;
  final Duration timeout;
  final String searchQueryParameter;
  final String itemIdField;
  final String resultsField;
  final String sourceUrlField;
  final String titleField;
  final String descriptionField;
  final String posterField;
  final String mimeTypeField;
  final String authorizedField;

  http.Client get _client => client ?? _sharedClient;

  static final http.Client _sharedClient = http.Client();

  static void _validateHttpsEndpoint(Uri endpoint, String label) {
    if (endpoint.scheme != 'https' ||
        endpoint.host.isEmpty ||
        endpoint.userInfo.isNotEmpty) {
      throw ArgumentError('$label endpoint must be a credential-free HTTPS URI.');
    }
  }

  @override
  Future<List<Map<String, dynamic>>> searchCatalogue(String query) async {
    final normalized = query.trim();
    if (normalized.isEmpty) return const [];

    final uri = searchEndpoint.replace(
      queryParameters: {
        ...searchEndpoint.queryParameters,
        searchQueryParameter: normalized,
      },
    );

    final response = await _send(
      () => _client.get(uri, headers: const {'Accept': 'application/json'}),
      'search',
    );
    final payload = _decodeObject(response.body, 'search');
    final rawItems = payload[resultsField] ??
        payload['data'] ??
        payload['items'];

    if (rawItems is! List) {
      throw const ProviderMediaIntegrationException(
        'malformed_response',
        'HiAnime returned an unexpected catalogue response.',
      );
    }

    final items = <Map<String, dynamic>>[];
    for (final value in rawItems) {
      if (value is! Map) continue;
      final item = Map<String, dynamic>.from(value);
      final id = item['id'] ?? item['animeId'] ?? item['slug'];
      final title = item[titleField] ?? item['name'];
      if (id == null || title is! String || title.trim().isEmpty) continue;

      items.add({
        'id': id.toString(),
        'title': title.trim(),
        'description': _nullableString(
          item[descriptionField] ?? item['synopsis'],
        ),
        'poster': _nullableString(
          item[posterField] ?? item['posterUrl'] ?? item['image'],
        ),
        'providerId': 'hianime',
      });
    }
    return List.unmodifiable(items);
  }

  @override
  Future<HiAnimeResolvedSource> resolveAuthorizedSource(
    Map<String, dynamic> item,
  ) async {
    final id = item['id'];
    if (id == null || id.toString().trim().isEmpty) {
      throw const ProviderMediaIntegrationException(
        'malformed_response',
        'A valid HiAnime catalogue item ID is required.',
      );
    }

    final response = await _send(
      () => _client.post(
        resolveEndpoint,
        headers: const {
          'Accept': 'application/json',
          'Content-Type': 'application/json',
        },
        body: jsonEncode({itemIdField: id.toString()}),
      ),
      'resolve',
    );

    final payload = _decodeObject(response.body, 'resolve');
    if (payload[authorizedField] != true) {
      throw const ProviderMediaIntegrationException(
        'unauthorized',
        'HiAnime did not explicitly authorize this media source.',
      );
    }

    final rawUrl = payload[sourceUrlField] ??
        payload['sourceUrl'] ??
        payload['mediaUrl'];
    final rawTitle = payload[titleField] ?? item['title'];
    if (rawUrl is! String ||
        rawTitle is! String ||
        rawTitle.trim().isEmpty) {
      throw const ProviderMediaIntegrationException(
        'malformed_response',
        'HiAnime returned an incomplete authorized-source response.',
      );
    }

    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        !allowedMediaHosts.contains(uri.host.toLowerCase())) {
      throw const ProviderMediaIntegrationException(
        'unauthorized',
        'The resolved source is not on the documented HTTPS host allowlist.',
      );
    }

    final rawHeaders = payload['headers'];
    final headers = <String, String>{};
    if (rawHeaders is Map) {
      for (final entry in rawHeaders.entries) {
        if (entry.key is String && entry.value is String) {
          headers[entry.key as String] = entry.value as String;
        }
      }
    }

    return HiAnimeResolvedSource(
      title: rawTitle.trim(),
      uri: uri,
      mimeType: _nullableString(payload[mimeTypeField] ?? payload['mime_type']),
      headers: Map.unmodifiable(headers),
    );
  }

  Future<http.Response> _send(
    Future<http.Response> Function() request,
    String operation,
  ) async {
    try {
      final response = await request().timeout(timeout);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw ProviderMediaIntegrationException(
          'http_error',
          'HiAnime $operation request failed (HTTP ${response.statusCode}).',
        );
      }
      return response;
    } on TimeoutException {
      throw ProviderMediaIntegrationException(
        'timeout',
        'HiAnime $operation request timed out.',
      );
    } on ProviderMediaIntegrationException {
      rethrow;
    } on http.ClientException {
      throw ProviderMediaIntegrationException(
        'unavailable',
        'HiAnime $operation service is unavailable.',
      );
    } catch (_) {
      throw ProviderMediaIntegrationException(
        'unavailable',
        'HiAnime $operation request could not be completed.',
      );
    }
  }

  Map<String, dynamic> _decodeObject(String body, String operation) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map<String, dynamic>) return decoded;
      throw const FormatException('Expected a JSON object.');
    } on FormatException {
      throw ProviderMediaIntegrationException(
        'malformed_response',
        'HiAnime returned invalid JSON for $operation.',
      );
    }
  }

  String? _nullableString(Object? value) {
    if (value is! String || value.trim().isEmpty) return null;
    return value.trim();
  }
}

/// NightFlix adapter for documented HiAnime catalogue and authorized-source
/// APIs. Configure [api] from the provider's actual API documentation.
class HiAnimeAdapter implements ProviderMediaAdapter {
  HiAnimeAdapter({
    required this.api,
    required this.documentationUrl,
    required Set<String> allowedMediaHosts,
  }) : allowedMediaHosts = Set.unmodifiable(
          allowedMediaHosts.map((host) => host.trim().toLowerCase()),
        );

  final HiAnimeApi api;

  @override
  final String documentationUrl;

  @override
  final Set<String> allowedMediaHosts;

  @override
  String get providerId => 'hianime';

  @override
  Future<List<Map<String, dynamic>>> search(String query) async {
    final normalized = query.trim();
    if (normalized.isEmpty) return const [];

    try {
      final results = await api
          .searchCatalogue(normalized)
          .timeout(const Duration(seconds: 20));
      return List.unmodifiable(results.where((item) {
        final id = item['id'];
        final title = item['title'];
        return id != null && title is String && title.trim().isNotEmpty;
      }).map((item) => Map<String, dynamic>.unmodifiable({
            ...item,
            'providerId': providerId,
          })));
    } on TimeoutException {
      throw const ProviderMediaIntegrationException(
        'timeout',
        'HiAnime search timed out.',
      );
    } on ProviderMediaIntegrationException {
      rethrow;
    } catch (_) {
      throw const ProviderMediaIntegrationException(
        'unavailable',
        'HiAnime search is temporarily unavailable.',
      );
    }
  }

  @override
  Future<ProviderMediaSource> resolve(Map<String, dynamic> item) async {
    if (item['providerId'] != providerId ||
        item['id'] == null ||
        item['id'].toString().trim().isEmpty) {
      throw const ProviderMediaIntegrationException(
        'malformed_response',
        'The selected item is not a valid HiAnime catalogue result.',
      );
    }

    try {
      final resolved = await api
          .resolveAuthorizedSource(item)
          .timeout(const Duration(seconds: 20));

      final host = resolved.uri.host.toLowerCase();
      if (resolved.title.trim().isEmpty ||
          resolved.uri.scheme != 'https' ||
          host.isEmpty ||
          resolved.uri.userInfo.isNotEmpty ||
          !allowedMediaHosts.contains(host)) {
        throw const ProviderMediaIntegrationException(
          'unauthorized',
          'HiAnime returned a source outside the documented HTTPS allowlist.',
        );
      }

      return ProviderMediaSource(
        providerId: providerId,
        title: resolved.title.trim(),
        uri: resolved.uri,
        mimeType: resolved.mimeType,
        headers: Map.unmodifiable(resolved.headers),
      );
    } on TimeoutException {
      throw const ProviderMediaIntegrationException(
        'timeout',
        'HiAnime source resolution timed out.',
      );
    } on ProviderMediaIntegrationException {
      rethrow;
    } catch (_) {
      throw const ProviderMediaIntegrationException(
        'unavailable',
        'HiAnime could not resolve this catalogue item.',
      );
    }
  }
}
