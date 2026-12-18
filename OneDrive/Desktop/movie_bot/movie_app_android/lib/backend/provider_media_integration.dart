import 'dart:io';

import 'package:flutter/widgets.dart';

import '../player/native_player.dart';
import 'direct_transfer_manager.dart';

/// A resolved media endpoint supplied by an official provider API or by the
/// user. This model intentionally contains no page-scraping/resolver logic.
class ProviderMediaSource {
  final String providerId;
  final String title;
  final Uri uri;
  final String? mimeType;
  final Map<String, String> headers;

  const ProviderMediaSource({
    required this.providerId,
    required this.title,
    required this.uri,
    this.mimeType,
    this.headers = const {},
  });
}

/// Contract implemented by providers with a documented, authorised API.
/// Implementations must return direct media endpoints and must not scrape
/// player pages, defeat access controls, or infer hidden stream URLs.
abstract interface class ProviderMediaAdapter {
  String get providerId;

  /// Exact provider-owned HTTPS hostnames documented by the provider.
  /// Wildcards are intentionally unsupported; subdomains must be listed.
  Set<String> get allowedMediaHosts;

  Future<List<Map<String, dynamic>>> search(String query);

  Future<ProviderMediaSource> resolve(Map<String, dynamic> item);
}

class ProviderMediaIntegrationException implements Exception {
  final String code;
  final String message;

  const ProviderMediaIntegrationException(this.code, this.message);

  @override
  String toString() => message;
}

class ProviderMediaIntegration {
  ProviderMediaIntegration._();

  static final Map<String, ProviderMediaAdapter> _adapters = {};

  /// Registers an adapter backed by an official/documented provider API.
  /// Registration is explicit; no provider is silently treated as authorised.
  static void registerAdapter(ProviderMediaAdapter adapter) {
    final id = adapter.providerId.trim();
    if (id.isEmpty) {
      throw const ProviderMediaIntegrationException(
        'malformed_response',
        'Provider adapters must have a non-empty ID.',
      );
    }
    _adapters[id] = adapter;
  }

  static void unregisterAdapter(String providerId) {
    _adapters.remove(providerId);
  }

  static List<String> get registeredAdapterIds =>
      List.unmodifiable(_adapters.keys);

  static Future<List<Map<String, dynamic>>> search(
    String providerId,
    String query,
  ) async {
    final adapter = _adapters[providerId];
    if (adapter == null) {
      throw const ProviderMediaIntegrationException(
        'unsupported',
        'No authorised adapter is registered for this provider.',
      );
    }
    if (query.trim().isEmpty) return const [];
    return adapter.search(query.trim());
  }

  static Future<ProviderMediaSource> resolve({
    required String providerId,
    required Map<String, dynamic> item,
    required bool rightsConfirmed,
  }) async {
    final adapter = _adapters[providerId];
    if (adapter == null) {
      throw const ProviderMediaIntegrationException(
        'unsupported',
        'No authorised adapter is registered for this provider.',
      );
    }
    final resolved = await adapter.resolve(item);
    if (resolved.providerId != providerId) {
      throw const ProviderMediaIntegrationException(
        'malformed_response',
        'The provider returned a source for a different provider.',
      );
    }
    final allowedHosts = adapter.allowedMediaHosts
        .map((host) => host.toLowerCase().replaceFirst(RegExp(r'\\.
      providerId: resolved.providerId,
      title: resolved.title,
      mediaUrl: resolved.uri.toString(),
      rightsConfirmed: rightsConfirmed,
      mimeType: resolved.mimeType,
      headers: resolved.headers,
    );
  }

  /// Converts an explicitly supplied direct endpoint into a NightFlix source.
  /// The confirmation is an explicit user assertion of rights; it is not a
  /// substitute for provider API terms or a licence.
  static ProviderMediaSource prepareDirectSource({
    required String providerId,
    required String title,
    required String mediaUrl,
    required bool rightsConfirmed,
    String? mimeType,
    Map<String, String> headers = const {},
  }) {
    if (!rightsConfirmed) {
      throw const ProviderMediaIntegrationException(
        'unauthorized',
        'Confirm that you have permission to stream this media first.',
      );
    }
    if (providerId.trim().isEmpty || title.trim().isEmpty) {
      throw const ProviderMediaIntegrationException(
        'malformed_response',
        'A provider ID and media title are required.',
      );
    }

    final uri = Uri.tryParse(mediaUrl.trim());
    if (uri == null ||
        !uri.isAbsolute ||
        uri.scheme.toLowerCase() != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        (uri.hasPort && uri.port != 443) ||
        _isLocalOrPrivateHost(uri.host)) {
      throw const ProviderMediaIntegrationException(
        'unsupported',
        'Use a public, credential-free HTTPS media endpoint.',
      );
    }

    return ProviderMediaSource(
      providerId: providerId.trim(),
      title: title.trim(),
      uri: uri,
      mimeType: mimeType,
      headers: Map.unmodifiable(headers),
    );
  }

  static bool _isLocalOrPrivateHost(String host) {
    final value = host.toLowerCase().replaceFirst(RegExp(r'\.$'), '');
    if (value == 'localhost' ||
        value.endsWith('.localhost') ||
        value.endsWith('.local') ||
        value.endsWith('.internal')) {
      return true;
    }
    final address = InternetAddress.tryParse(value);
    if (address == null) return false;
    final bytes = address.rawAddress;
    if (address.type == InternetAddressType.IPv4) {
      return bytes[0] == 0 ||
          bytes[0] == 10 ||
          bytes[0] == 127 ||
          bytes[0] >= 224 ||
          (bytes[0] == 169 && bytes[1] == 254) ||
          (bytes[0] == 172 && bytes[1] >= 16 && bytes[1] <= 31) ||
          (bytes[0] == 192 && bytes[1] == 168) ||
          (bytes[0] == 100 && bytes[1] >= 64 && bytes[1] <= 127);
    }
    final allZero = bytes.every((byte) => byte == 0);
    final loopback = allZero && bytes.last == 1;
    return loopback ||
        bytes[0] == 0xfc ||
        bytes[0] == 0xfd ||
        (bytes[0] == 0xfe && (bytes[1] & 0xc0) == 0x80) ||
        bytes[0] == 0xff ||
        (bytes[0] & 0xe0) != 0x20;
  }

  /// Hands the already-resolved direct URL to the existing media_kit player.
  static Future<void> play(
    BuildContext context,
    ProviderMediaSource source,
  ) {
    return NativePlayerPage.open(
      context,
      url: source.uri.toString(),
      title: source.title,
    );
  }

  /// Uses NightFlix's existing HTTP-range/HLS transfer manager. The manager
  /// performs its own public-host check and download-directory confinement.
  static Future<Map<String, dynamic>> download({
    required DirectTransferManager transfers,
    required ProviderMediaSource source,
    required String downloadDirectory,
  }) {
    return transfers.start(
      url: source.uri.toString(),
      name: source.title,
      downloadDirectory: downloadDirectory,
      headers: source.headers,
    );
  }
}
), ''))
        .where((host) => host.isNotEmpty)
        .toSet();
    final sourceHost = resolved.uri.host.toLowerCase().replaceFirst(RegExp(r'\\.
      providerId: resolved.providerId,
      title: resolved.title,
      mediaUrl: resolved.uri.toString(),
      rightsConfirmed: rightsConfirmed,
      mimeType: resolved.mimeType,
      headers: resolved.headers,
    );
  }

  /// Converts an explicitly supplied direct endpoint into a NightFlix source.
  /// The confirmation is an explicit user assertion of rights; it is not a
  /// substitute for provider API terms or a licence.
  static ProviderMediaSource prepareDirectSource({
    required String providerId,
    required String title,
    required String mediaUrl,
    required bool rightsConfirmed,
    String? mimeType,
    Map<String, String> headers = const {},
  }) {
    if (!rightsConfirmed) {
      throw const ProviderMediaIntegrationException(
        'unauthorized',
        'Confirm that you have permission to stream this media first.',
      );
    }
    if (providerId.trim().isEmpty || title.trim().isEmpty) {
      throw const ProviderMediaIntegrationException(
        'malformed_response',
        'A provider ID and media title are required.',
      );
    }

    final uri = Uri.tryParse(mediaUrl.trim());
    if (uri == null ||
        !uri.isAbsolute ||
        uri.scheme.toLowerCase() != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        (uri.hasPort && uri.port != 443) ||
        _isLocalOrPrivateHost(uri.host)) {
      throw const ProviderMediaIntegrationException(
        'unsupported',
        'Use a public, credential-free HTTPS media endpoint.',
      );
    }

    return ProviderMediaSource(
      providerId: providerId.trim(),
      title: title.trim(),
      uri: uri,
      mimeType: mimeType,
      headers: Map.unmodifiable(headers),
    );
  }

  static bool _isLocalOrPrivateHost(String host) {
    final value = host.toLowerCase().replaceFirst(RegExp(r'\.$'), '');
    if (value == 'localhost' ||
        value.endsWith('.localhost') ||
        value.endsWith('.local') ||
        value.endsWith('.internal')) {
      return true;
    }
    final address = InternetAddress.tryParse(value);
    if (address == null) return false;
    final bytes = address.rawAddress;
    if (address.type == InternetAddressType.IPv4) {
      return bytes[0] == 0 ||
          bytes[0] == 10 ||
          bytes[0] == 127 ||
          bytes[0] >= 224 ||
          (bytes[0] == 169 && bytes[1] == 254) ||
          (bytes[0] == 172 && bytes[1] >= 16 && bytes[1] <= 31) ||
          (bytes[0] == 192 && bytes[1] == 168) ||
          (bytes[0] == 100 && bytes[1] >= 64 && bytes[1] <= 127);
    }
    final allZero = bytes.every((byte) => byte == 0);
    final loopback = allZero && bytes.last == 1;
    return loopback ||
        bytes[0] == 0xfc ||
        bytes[0] == 0xfd ||
        (bytes[0] == 0xfe && (bytes[1] & 0xc0) == 0x80) ||
        bytes[0] == 0xff ||
        (bytes[0] & 0xe0) != 0x20;
  }

  /// Hands the already-resolved direct URL to the existing media_kit player.
  static Future<void> play(
    BuildContext context,
    ProviderMediaSource source,
  ) {
    return NativePlayerPage.open(
      context,
      url: source.uri.toString(),
      title: source.title,
    );
  }

  /// Uses NightFlix's existing HTTP-range/HLS transfer manager. The manager
  /// performs its own public-host check and download-directory confinement.
  static Future<Map<String, dynamic>> download({
    required DirectTransferManager transfers,
    required ProviderMediaSource source,
    required String downloadDirectory,
  }) {
    return transfers.start(
      url: source.uri.toString(),
      name: source.title,
      downloadDirectory: downloadDirectory,
      headers: source.headers,
    );
  }
}
), '');
    if (allowedHosts.isEmpty || !allowedHosts.contains(sourceHost)) {
      throw const ProviderMediaIntegrationException(
        'unauthorized',
        'The returned media host is not in this provider adapter’s documented allowlist.',
      );
    }
    return prepareDirectSource(
      providerId: resolved.providerId,
      title: resolved.title,
      mediaUrl: resolved.uri.toString(),
      rightsConfirmed: rightsConfirmed,
      mimeType: resolved.mimeType,
      headers: resolved.headers,
    );
  }

  /// Converts an explicitly supplied direct endpoint into a NightFlix source.
  /// The confirmation is an explicit user assertion of rights; it is not a
  /// substitute for provider API terms or a licence.
  static ProviderMediaSource prepareDirectSource({
    required String providerId,
    required String title,
    required String mediaUrl,
    required bool rightsConfirmed,
    String? mimeType,
    Map<String, String> headers = const {},
  }) {
    if (!rightsConfirmed) {
      throw const ProviderMediaIntegrationException(
        'unauthorized',
        'Confirm that you have permission to stream this media first.',
      );
    }
    if (providerId.trim().isEmpty || title.trim().isEmpty) {
      throw const ProviderMediaIntegrationException(
        'malformed_response',
        'A provider ID and media title are required.',
      );
    }

    final uri = Uri.tryParse(mediaUrl.trim());
    if (uri == null ||
        !uri.isAbsolute ||
        uri.scheme.toLowerCase() != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        (uri.hasPort && uri.port != 443) ||
        _isLocalOrPrivateHost(uri.host)) {
      throw const ProviderMediaIntegrationException(
        'unsupported',
        'Use a public, credential-free HTTPS media endpoint.',
      );
    }

    return ProviderMediaSource(
      providerId: providerId.trim(),
      title: title.trim(),
      uri: uri,
      mimeType: mimeType,
      headers: Map.unmodifiable(headers),
    );
  }

  static bool _isLocalOrPrivateHost(String host) {
    final value = host.toLowerCase().replaceFirst(RegExp(r'\.$'), '');
    if (value == 'localhost' ||
        value.endsWith('.localhost') ||
        value.endsWith('.local') ||
        value.endsWith('.internal')) {
      return true;
    }
    final address = InternetAddress.tryParse(value);
    if (address == null) return false;
    final bytes = address.rawAddress;
    if (address.type == InternetAddressType.IPv4) {
      return bytes[0] == 0 ||
          bytes[0] == 10 ||
          bytes[0] == 127 ||
          bytes[0] >= 224 ||
          (bytes[0] == 169 && bytes[1] == 254) ||
          (bytes[0] == 172 && bytes[1] >= 16 && bytes[1] <= 31) ||
          (bytes[0] == 192 && bytes[1] == 168) ||
          (bytes[0] == 100 && bytes[1] >= 64 && bytes[1] <= 127);
    }
    final allZero = bytes.every((byte) => byte == 0);
    final loopback = allZero && bytes.last == 1;
    return loopback ||
        bytes[0] == 0xfc ||
        bytes[0] == 0xfd ||
        (bytes[0] == 0xfe && (bytes[1] & 0xc0) == 0x80) ||
        bytes[0] == 0xff ||
        (bytes[0] & 0xe0) != 0x20;
  }

  /// Hands the already-resolved direct URL to the existing media_kit player.
  static Future<void> play(
    BuildContext context,
    ProviderMediaSource source,
  ) {
    return NativePlayerPage.open(
      context,
      url: source.uri.toString(),
      title: source.title,
    );
  }

  /// Uses NightFlix's existing HTTP-range/HLS transfer manager. The manager
  /// performs its own public-host check and download-directory confinement.
  static Future<Map<String, dynamic>> download({
    required DirectTransferManager transfers,
    required ProviderMediaSource source,
    required String downloadDirectory,
  }) {
    return transfers.start(
      url: source.uri.toString(),
      name: source.title,
      downloadDirectory: downloadDirectory,
      headers: source.headers,
    );
  }
}
