import 'package:flutter/foundation.dart';

import 'provider_media_integration.dart';

/// Transport contract implemented only from HiAnime's documented API/SDK.
/// This keeps provider-specific HTTP details out of NightFlix's player layer.
abstract interface class HiAnimeApi {
  /// Search the provider's documented catalogue API.
  Future<List<Map<String, dynamic>>> searchCatalogue(String query);

  /// Resolve an item through a documented, provider-authorized media API.
  /// Must return a public HTTPS source and must not inspect player pages,
  /// hidden embeds, manifests, cookies, or authenticated browser sessions.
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

/// HiAnime adapter for NightFlix.
///
/// The API transport is injected so no undocumented endpoint is guessed.
/// Registration is intentionally impossible until the official API
/// documentation URL and exact documented media hosts are supplied.
class HiAnimeAdapter implements ProviderMediaAdapter {
  final HiAnimeApi api;
  @override
  final String documentationUrl;
  @override
  final Set<String> allowedMediaHosts;

  HiAnimeAdapter({
    required this.api,
    required this.documentationUrl,
    required Set<String> allowedMediaHosts,
  }) : allowedMediaHosts = Set.unmodifiable(allowedMediaHosts);

  @override
  String get providerId => 'hianime';

  @override
  Future<List<Map<String, dynamic>>> search(String query) async {
    final normalized = query.trim();
    if (normalized.isEmpty) return const [];

    final results = await api.searchCatalogue(normalized);
    return results
        .where((item) => item['id'] != null && item['title'] is String)
        .map((item) => Map<String, dynamic>.unmodifiable({
              ...item,
              'providerId': providerId,
            }))
        .toList(growable: false);
  }

  @override
  Future<ProviderMediaSource> resolve(Map<String, dynamic> item) async {
    if (item['providerId'] != providerId || item['id'] == null) {
      throw const ProviderMediaIntegrationException(
        'malformed_response',
        'The selected item is not a valid HiAnime catalogue result.',
      );
    }

    final resolved = await api.resolveAuthorizedSource(item);
    if (resolved.title.trim().isEmpty ||
        resolved.uri.scheme != 'https' ||
        resolved.uri.host.isEmpty ||
        resolved.uri.userInfo.isNotEmpty) {
      throw const ProviderMediaIntegrationException(
        'malformed_response',
        'HiAnime returned an invalid authorized source.',
      );
    }

    final normalizedHosts =
        allowedMediaHosts.map((host) => host.toLowerCase()).toSet();
    if (!normalizedHosts.contains(resolved.uri.host.toLowerCase())) {
      throw const ProviderMediaIntegrationException(
        'unauthorized',
        'HiAnime returned a host outside the documented allowlist.',
      );
    }

    return ProviderMediaSource(
      providerId: providerId,
      title: resolved.title.trim(),
      uri: resolved.uri,
      mimeType: resolved.mimeType,
      headers: Map.unmodifiable(resolved.headers),
    );
  }
}
