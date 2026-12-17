class OmniSaveProvider {
  static const hianimeHomepage = 'https://hianime123.me/';
  static const netnaijaHomepage = 'https://netnaijafilm.run/';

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
      port: uri.hasPort ? uri.port : null,
      path: uri.path.isEmpty ? '/' : uri.path,
      query: uri.hasQuery ? uri.query : null,
    ).toString();
    if (host == 'hianime123.me' || host.endsWith('.hianime123.me')) {
      return {
        'providerId': 'hianime',
        'providerName': 'HiAnime',
        'providerHomepage': hianimeHomepage,
        'host': host,
        'url': uri.toString(),
        'status': 'saved',
        'normalizedUrl': normalized,
      };
    }
    if (host == 'netnaijafilm.run' || host.endsWith('.netnaijafilm.run')) {
      return {
        'providerId': 'netnaija',
        'providerName': 'NetNaija',
        'providerHomepage': netnaijaHomepage,
        'host': host,
        'url': uri.toString(),
        'status': 'saved',
        'normalizedUrl': normalized,
      };
    }
    return {
      'providerId': 'external',
      'providerName': 'External link',
      'providerHomepage': '',
      'host': host,
      'url': uri.toString(),
      'status': 'saved',
      'normalizedUrl': normalized,
    };
  }
}
