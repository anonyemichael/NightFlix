/// Provider capability contract mirrored by the desktop backend.
/// Only saved-link, external-open and metadata capabilities are active.
class ProviderRegistry {
  static const List<Map<String, dynamic>> _items = [
    {
      'providerId': 'hianime',
      'displayName': 'HiAnime',
      'hosts': ['hianime123.me'],
      'homepageUrl': 'https://hianime123.me/',
      'documentationUrl': null,
      'capabilities': ['save_link', 'open_external', 'page_metadata', 'catalogue_browse'],
      'plannedCapabilities': ['catalog_search', 'source_selection', 'playback_handoff', 'authorized_download'],
      'integrationStatus': 'catalogue_metadata',
      'extendedCapabilitiesRequireAuthorization': true,
      'healthCheckEnabled': false,
    },
    {
      'providerId': 'netnaija',
      'displayName': 'NetNaija',
      'hosts': ['netnaijafilm.run'],
      'homepageUrl': 'https://netnaijafilm.run/',
      'documentationUrl': null,
      'capabilities': ['save_link', 'open_external', 'page_metadata', 'catalogue_browse'],
      'plannedCapabilities': ['catalog_search', 'source_selection', 'playback_handoff', 'authorized_download'],
      'integrationStatus': 'catalogue_metadata',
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
    'malformed_response',
    'rate_limited',
    'timeout',
    'unauthorized',
    'unavailable',
    'unsupported',
  ];

  static Map<String, dynamic> _copy(Map<String, dynamic> item) => {
        ...item,
        'hosts': List<String>.from(item['hosts'] as List),
        'capabilities': List<String>.from(item['capabilities'] as List),
        if (item['plannedCapabilities'] is List)
          'plannedCapabilities': List<String>.from(item['plannedCapabilities'] as List),
      };

  static List<Map<String, dynamic>> list() =>
      _items.map(_copy).toList(growable: false);

  static Map<String, dynamic>? get(String providerId) {
    for (final item in _items) {
      if (item['providerId'] == providerId) return _copy(item);
    }
    return null;
  }

  static Map<String, dynamic> identifyHost(String? host) {
    final normalized =
        (host ?? '').toLowerCase().replaceFirst(RegExp(r'\.+$'), '');
    for (final item in _items) {
      if (item['providerId'] == 'external') continue;
      final hosts = item['hosts'] as List;
      if (hosts.any(
        (domain) => normalized == domain || normalized.endsWith('.$domain'),
      )) {
        return get(item['providerId'] as String)!;
      }
    }
    return get('external')!;
  }

  static bool capabilityEnabled(String providerId, String capability) {
    final item = get(providerId);
    return item != null && (item['capabilities'] as List).contains(capability);
  }

  static Map<String, dynamic> response() => {
        'status': 'success',
        'providers': list(),
        'errorCodes': errorCodes,
      };
}
