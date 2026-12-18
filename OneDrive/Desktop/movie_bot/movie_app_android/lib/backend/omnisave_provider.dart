import 'provider_registry.dart';

class OmniSaveProvider {
  static Map<String, dynamic>? recognize(String input) {
    final raw = input.trim();
    if (raw.isEmpty || raw.length > 4096 || raw.contains(RegExp(r'\s'))) return null;
    final uri = Uri.tryParse(raw);
    if (uri == null || !uri.hasAuthority || uri.host.isEmpty) return null;
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') return null;
    if (uri.userInfo.isNotEmpty) return null;

    final host = uri.host.toLowerCase().replaceFirst(RegExp(r'\.$'), '');
    final normalized = Uri(
      scheme: scheme,
      host: host,
      port: uri.hasPort &&
              !((scheme == 'http' && uri.port == 80) ||
                (scheme == 'https' && uri.port == 443))
          ? uri.port
          : null,
      path: uri.path.isEmpty ? '/' : uri.path,
      query: uri.hasQuery ? uri.query : null,
    ).toString();
    final provider = ProviderRegistry.identifyHost(host);

    return {
      'providerId': provider['providerId'],
      'providerName': provider['displayName'],
      'providerHomepage': provider['homepageUrl'] ?? '',
      'host': host,
      'url': uri.toString(),
      'status': 'saved',
      'normalizedUrl': normalized,
    };
  }
}
