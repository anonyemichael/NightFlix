import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';

import '../player/native_player.dart';
import 'direct_transfer_manager.dart';

/// A resolved media endpoint supplied by a provider adapter.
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
  }) : _validatedForHandoff = false;

  const ProviderMediaSource._validated({
    required this.providerId,
    required this.title,
    required this.uri,
    this.mimeType,
    this.headers = const {},
  }) : _validatedForHandoff = true;

  final bool _validatedForHandoff;
}

/// Generic provider adapter contract.
/// Providers may expose their own public catalogue/search and media endpoints.
/// The legacy documentationUrl and allowedMediaHosts getters remain for
/// source compatibility but are not used as registration or playback gates.
abstract interface class ProviderMediaAdapter {
  String get providerId;

  /// Legacy metadata retained for compatibility with existing adapters.
  String get documentationUrl;

  /// Legacy metadata retained for compatibility; public hosts are accepted.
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

  static void registerAdapter(ProviderMediaAdapter adapter) {
    final id = adapter.providerId.trim();
    if (id.isEmpty) {
      throw const ProviderMediaIntegrationException(
        'malformed_response',
        'A provider ID is required.',
      );
    }
    _adapters[id] = adapter;
  }

  static String _normalizeHost(String host) =>
      host.trim().toLowerCase().replaceFirst(RegExp(r'\.$'), '');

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
        'No adapter is registered for this provider.',
      );
    }
    if (query.trim().isEmpty) return const [];
    try {
      return await adapter.search(query.trim()).timeout(const Duration(seconds: 20));
    } on TimeoutException {
      throw const ProviderMediaIntegrationException(
        'timeout',
        'The provider did not respond in time.',
      );
    } on ProviderMediaIntegrationException {
      rethrow;
    } catch (_) {
      throw const ProviderMediaIntegrationException(
        'unavailable',
        'The provider search is temporarily unavailable.',
      );
    }
  }

  static Future<ProviderMediaSource> resolve({
    required String providerId,
    required Map<String, dynamic> item,
    bool rightsConfirmed = true, // Retained for compatibility; no longer gates playback.
  }) async {
    final adapter = _adapters[providerId];
    if (adapter == null) {
      throw const ProviderMediaIntegrationException(
        'unsupported',
        'No adapter is registered for this provider.',
      );
    }
    late final ProviderMediaSource resolved;
    try {
      resolved = await adapter.resolve(item).timeout(const Duration(seconds: 20));
    } on TimeoutException {
      throw const ProviderMediaIntegrationException(
        'timeout',
        'The provider did not resolve the requested item in time.',
      );
    } on ProviderMediaIntegrationException {
      rethrow;
    } catch (_) {
      throw const ProviderMediaIntegrationException(
        'unavailable',
        'The provider could not resolve this item.',
      );
    }
    if (resolved.providerId != providerId) {
      throw const ProviderMediaIntegrationException(
        'malformed_response',
        'The provider returned a source for a different provider.',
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

  static ProviderMediaSource prepareDirectSource({
    required String providerId,
    required String title,
    required String mediaUrl,
    bool rightsConfirmed = true, // Retained for compatibility; no longer gates playback.
    String? mimeType,
    Map<String, String> headers = const {},
  }) {
    if (providerId.trim().isEmpty || title.trim().isEmpty) {
      throw const ProviderMediaIntegrationException(
        'malformed_response',
        'A provider ID and media title are required.',
      );
    }

    final uri = Uri.tryParse(mediaUrl.trim());
    if (uri == null ||
        !uri.isAbsolute ||
        !{'http', 'https'}.contains(uri.scheme.toLowerCase()) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        (uri.hasPort &&
            ((uri.scheme.toLowerCase() == 'https' && uri.port != 443) ||
                (uri.scheme.toLowerCase() == 'http' && uri.port != 80))) ||
        _isLocalOrPrivateHost(uri.host)) {
      throw const ProviderMediaIntegrationException(
        'unsupported',
        'Use a public, credential-free HTTP or HTTPS media endpoint.',
      );
    }

    return ProviderMediaSource._validated(
      providerId: providerId.trim(),
      title: title.trim(),
      uri: uri,
      mimeType: mimeType,
      headers: Map.unmodifiable(headers),
    );
  }

  static bool _isLocalOrPrivateHost(String host) {
    final value = _normalizeHost(host);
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

  /// Ensures the source was constructed through this integration layer.
  /// Raw adapter responses are never playable.
  static void validateHandoff(ProviderMediaSource source) {
    if (!source._validatedForHandoff) {
      throw const ProviderMediaIntegrationException(
        'unauthorized',
        'This media source has not passed endpoint validation.',
      );
    }
  }

  static Future<void> play(
    BuildContext context,
    ProviderMediaSource source,
  ) {
    validateHandoff(source);
    return NativePlayerPage.open(
      context,
      url: source.uri.toString(),
      title: source.title,
      httpHeaders: source.headers,
    );
  }

  static Future<Map<String, dynamic>> download({
    required DirectTransferManager transfers,
    required ProviderMediaSource source,
    required String downloadDirectory,
  }) {
    validateHandoff(source);
    return transfers.start(
      url: source.uri.toString(),
      name: source.title,
      downloadDirectory: downloadDirectory,
      headers: source.headers,
    );
  }
}
