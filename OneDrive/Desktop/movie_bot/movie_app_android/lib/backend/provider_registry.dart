/// Provider capability contract mirrored by the desktop backend.
/// Unverified provider playback/download features intentionally remain disabled.
class ProviderRegistry {
  static const List<Map<String, dynamic>> _items = [
    {
      'providerId': 'hianime',
      'displayName': 'HiAnime',
      'hosts': ['hianime123.me'],
      'homepageUrl': 'https://hianime123.me/',
      'documentationUrl': null,
      'capabilities': ['save_link', 'open_external'],
      'plannedCapabilities': ['catalog_search', 'source_selection', 'playback_handoff', 'authorized_download'],
      'integrationStatus': 'external_link',
      'extendedCapabilitiesRequireAuthorization': true,
      'healthCheckEnabled': false,
    },
    {
      'providerId': 'netnaija',
      'displayName': 'NetNaija',
      'hosts': ['netnaijafilm.run'],
      'homepageUrl': 'https://netnaijafilm.run/',
      'documentationUrl': null,
      'capabilities': ['save_link', 'open_external'],
      'plannedCapabilities': ['catalog_search', 'source_selection', 'playback_handoff', 'authorized_download'],
      'integrationStatus': 'external_link',
      'extendedCapabilitiesRequireAuthorization': true,
      'healthCheckEnabled': false,
    },
    {
      'providerId': 'external',
      'displayName': 'External link',
      'hosts': <String>[],
      'documentationUrl': null,
      'capabilities': ['save_link', 'open_external'],
      'integrationStatus': 'external_only',
      'requiresAuthorization': false,
      'healthCheckEnabled': false,
    },
  ];

  static const List<String> errorCodes = [
    'malformed_response', 'rate_limited', 'timeout', 'unauthorized', 'unavailable', 'unsupported',
  ];

  static List<Map<String, dynamic>> list() => _items
      .map((item) => Map<String, dynamic>.from(item)..['hosts'] = List<String>.from(item['hosts'] as List))
      .toList(growable: false);

  static Map<String, dynamic>? get(String providerId) {
    for (final item in _items) {
      if (item['providerId'] == providerId) {
        return Map<String, dynamic>.from(item)..['hosts'] = List<String>.from(item['hosts'] as List);
      }
    }
    return null;
  }

  static Map<String, dynamic> identifyHost(String? host) {
    final normalized = (host ?? '').toLowerCase().replaceFirst(RegExp(r'\.+$'), '');
    for (final item in _items) {
      if (item['providerId'] == 'external') continue;
      final hosts = item['hosts'] as List;
      if (hosts.any((domain) => normalized == domain || normalized.endsWith('.$domain'))) {
        return get(item['providerId'] as String)!;
      }
    }
    return get('external')!;
  }

  static bool capabilityEnabled(String providerId, String capability) {
    final item = get(providerId);
    return item != null && item['integrationStatus'] == 'integrated' &&
        (item['capabilities'] as List).contains(capability);
  }

  static Map<String, dynamic> response() => {
    'status': 'success',
    'providers': list(),
    'errorCodes': errorCodes,
  };
}
), '');
    for (final item in _items) {
      if (item['providerId'] == 'external') continue;
      final hosts = item['hosts'] as List;
      if (hosts.any((domain) => normalized == domain || normalized.endsWith('.$domain'))) {
        return get(item['providerId'] as String)!;
      }
    }
    return get('external')!;
  }

  static bool capabilityEnabled(String providerId, String capability) {
    final item = get(providerId);
    return item != null && item['integrationStatus'] == 'integrated' &&
        (item['capabilities'] as List).contains(capability);
  }

  static Map<String, dynamic> response() => {
    'status': 'success',
    'providers': list(),
    'errorCodes': errorCodes,
  };
}
