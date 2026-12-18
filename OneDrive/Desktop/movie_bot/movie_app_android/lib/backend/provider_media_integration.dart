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
