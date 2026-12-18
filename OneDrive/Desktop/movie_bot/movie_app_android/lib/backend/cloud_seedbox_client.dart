import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Optional client for the existing NightFlix cloud-seedbox HTTP contract.
/// The endpoint is supplied at build time; an unset or unreachable endpoint
/// always falls back to the local torrent engine.
class CloudSeedboxClient {
  static const _buildUrl = String.fromEnvironment('CLOUD_SEEDBOX_URL');

  final HttpClient _http;
  final Uri? _baseUri;
  final bool _allowLocalForTests;
  DateTime? _downUntil;

  CloudSeedboxClient({
    String? baseUrl,
    HttpClient? httpClient,
    bool allowLocalForTests = false,
  })  : _http = httpClient ?? HttpClient(),
        _allowLocalForTests = allowLocalForTests,
        _baseUri = _parseBase(baseUrl ?? _buildUrl, allowLocalForTests);

  static Uri? _parseBase(String value, bool allowLocalForTests) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return null;
    final uri = Uri.tryParse(trimmed);
    if (uri == null || uri.host.isEmpty || uri.userInfo.isNotEmpty ||
        uri.query.isNotEmpty || uri.fragment.isNotEmpty) return null;
    if (uri.scheme != 'https' && !(allowLocalForTests && uri.scheme == 'http')) return null;
    final host = uri.host.toLowerCase();
    final localName = host == 'localhost' || host.endsWith('.localhost') ||
        host.endsWith('.local') || host.endsWith('.internal');
    final address = InternetAddress.tryParse(host);
    final localAddress = address != null &&
        (address.isLoopback || address.isLinkLocal || address.isMulticast ||
            address.rawAddress.every((value) => value == 0) ||
            (address.type == InternetAddressType.IPv4 &&
                (address.rawAddress[0] == 10 ||
                 (address.rawAddress[0] == 172 && address.rawAddress[1] >= 16 && address.rawAddress[1] <= 31) ||
                 (address.rawAddress[0] == 192 && address.rawAddress[1] == 168) ||
                 (address.rawAddress[0] == 100 && address.rawAddress[1] >= 64 && address.rawAddress[1] <= 127)) ||
            (address.type == InternetAddressType.IPv6 &&
                (address.rawAddress[0] == 0xfc || address.rawAddress[0] == 0xfd)));
    if (!allowLocalForTests && (localName || localAddress)) return null;
    return uri.replace(path: uri.path.replaceFirst(RegExp(r'/+$'), ''));
  }

  bool _isPrivateAddress(InternetAddress address) {
    final b = address.rawAddress;
    if (address.type == InternetAddressType.IPv4) {
      return b[0] == 0 || b[0] == 10 || b[0] == 127 || b[0] >= 224 ||
          (b[0] == 169 && b[1] == 254) ||
          (b[0] == 172 && b[1] >= 16 && b[1] <= 31) ||
          (b[0] == 192 && b[1] == 168) ||
          (b[0] == 100 && b[1] >= 64 && b[1] <= 127);
    }
    final mappedV4 = b.take(10).every((value) => value == 0) && b[10] == 0xff && b[11] == 0xff;
    if (mappedV4) {
      final v = b.sublist(12);
      return v[0] == 0 || v[0] == 10 || v[0] == 127 || v[0] >= 224 ||
          (v[0] == 169 && v[1] == 254) ||
          (v[0] == 172 && v[1] >= 16 && v[1] <= 31) ||
          (v[0] == 192 && v[1] == 168) ||
          (v[0] == 100 && v[1] >= 64 && v[1] <= 127);
    }
    return b.every((value) => value == 0) || b[0] == 0xfc || b[0] == 0xfd ||
        (b[0] == 0xfe && (b[1] & 0xc0) == 0x80) || b[0] == 0xff ||
        (b[0] & 0xe0) != 0x20;
  }

  Future<bool> _hostIsPublic() async {
    final base = _baseUri;
    if (base == null) return false;
    if (_allowLocalForTests) return true;
    final literal = InternetAddress.tryParse(base.host);
    if (literal != null) return !_isPrivateAddress(literal);
    try {
      final addresses = await InternetAddress.lookup(base.host).timeout(const Duration(seconds: 3));
      return addresses.isNotEmpty && addresses.every((address) => !_isPrivateAddress(address));
    } catch (_) {
      return false;
    }
  }

  bool get configured => _baseUri != null;

  Uri? _endpoint(String path, [Map<String, String>? query]) {
    final base = _baseUri;
    if (base == null) return null;
    final resolved = base.resolve(path);
    if (resolved.scheme != base.scheme || resolved.host != base.host || resolved.port != base.port) return null;
    return query == null ? resolved : resolved.replace(queryParameters: query);
  }

  Uri? _mediaUrl(dynamic raw) {
    if (raw is! String || raw.trim().isEmpty) return null;
    final base = _baseUri;
    if (base == null) return null;
    final resolved = base.resolve(raw.trim());
    if (resolved.scheme != base.scheme || resolved.host != base.host || resolved.port != base.port) return null;
    return resolved;
  }

  Future<Map<String, dynamic>?> _get(Uri uri, {Duration timeout = const Duration(seconds: 4)}) async {
    final request = await _http.getUrl(uri).timeout(timeout);
    request.followRedirects = false;
    request.headers.set(HttpHeaders.userAgentHeader, 'NightFlix-Android/1.0');
    final response = await request.close().timeout(timeout);
    final body = await utf8.decoder.bind(response).join().timeout(timeout);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      return {'_httpStatus': response.statusCode};
    }
    final decoded = jsonDecode(body);
    return decoded is Map ? Map<String, dynamic>.from(decoded) : null;
  }

  Future<Map<String, dynamic>?> _post(Uri uri, Map<String, dynamic> payload) async {
    final request = await _http.postUrl(uri).timeout(const Duration(seconds: 4));
    request.followRedirects = false;
    request.headers
      ..set(HttpHeaders.userAgentHeader, 'NightFlix-Android/1.0')
      ..contentType = ContentType.json;
    request.write(jsonEncode(payload));
    final response = await request.close().timeout(const Duration(seconds: 4));
    final body = await utf8.decoder.bind(response).join().timeout(const Duration(seconds: 4));
    if (response.statusCode < 200 || response.statusCode >= 300) return null;
    final decoded = jsonDecode(body);
    return decoded is Map ? Map<String, dynamic>.from(decoded) : null;
  }

  Future<Map<String, dynamic>> health() async {
    if (!configured) return {'status': 'not_configured', 'configured': false};
    if (!await _hostIsPublic()) {
      _downUntil = DateTime.now().add(const Duration(minutes: 1));
      return {'status': 'offline', 'configured': true};
    }
    if (_downUntil != null && DateTime.now().isBefore(_downUntil!)) {
      return {'status': 'offline', 'configured': true};
    }
    try {
      final uri = _endpoint('/');
      if (uri == null) return {'status': 'not_configured', 'configured': false};
      final response = await _get(uri, timeout: const Duration(seconds: 3));
      if (response == null || (response['_httpStatus'] as int? ?? 200) >= 400) {
        _downUntil = DateTime.now().add(const Duration(minutes: 1));
        return {'status': 'offline', 'configured': true};
      }
      _downUntil = null;
      return {'status': 'connected', 'configured': true};
    } catch (_) {
      _downUntil = DateTime.now().add(const Duration(minutes: 1));
      return {'status': 'offline', 'configured': true};
    }
  }

  Future<Map<String, dynamic>?> prepare({
    required String magnet,
    required String title,
    String action = 'watch',
  }) async {
    if (!configured || (_downUntil != null && DateTime.now().isBefore(_downUntil!))) return null;
    if (!await _hostIsPublic()) {
      _downUntil = DateTime.now().add(const Duration(minutes: 1));
      return null;
    }
    final hash = RegExp(r'btih:([a-fA-F0-9]{40}|[a-zA-Z2-7]{32})')
        .firstMatch(magnet)?.group(1)?.toLowerCase();
    try {
      final statusUri = _endpoint('/api/cloud/status', {
        'name': title,
        if (hash != null) 'id': hash,
      });
      if (statusUri == null) return null;
      final current = await _get(statusUri);
      if (current == null || ((current['_httpStatus'] as int? ?? 0) >= 500)) {
        _downUntil = DateTime.now().add(const Duration(minutes: 1));
        return null;
      }
      final state = current['status']?.toString();
      if (state == 'ready' || state == 'downloading') {
        final streamable = current['streamable'] == true;
        final ready = state == 'ready' || (action == 'watch' && streamable);
        final streamUrl = _mediaUrl(current['stream_url']);
        final downloadUrl = _mediaUrl(current['download_url']);
        return {
          'status': ready ? 'ready' : 'buffering',
          'progress': current['progress'] ?? 0,
          'bufferedBytes': current['completed_bytes'] ?? 0,
          'totalBytes': current['total_bytes'] ?? 0,
          'speed': 'Cloud seedbox',
          'seeds': 100,
          'fileName': current['filename'] ?? title,
          if (streamUrl != null) 'streamUrl': streamUrl.toString(),
          if (downloadUrl != null) 'downloadUrl': downloadUrl.toString(),
          'source': 'cloud_seedbox',
        };
      }

      final enqueueUri = _endpoint('/api/cloud/enqueue');
      if (enqueueUri == null) return null;
      final queued = await _post(enqueueUri, {'magnet': magnet, 'title': title});
      if (queued == null) {
        _downUntil = DateTime.now().add(const Duration(minutes: 1));
        return null;
      }
      final streamUrl = _mediaUrl(queued['stream_url']);
      final downloadUrl = _mediaUrl(queued['download_url']);
      if (queued['status'] == 'ready' && streamUrl != null) {
        _downUntil = null;
        return {
          'status': 'ready',
          'progress': 100,
          'bufferedBytes': queued['file_size'] ?? 0,
          'totalBytes': queued['file_size'] ?? 0,
          'speed': 'Cloud seedbox',
          'seeds': 100,
          'fileName': queued['filename'] ?? title,
          'streamUrl': streamUrl.toString(),
          if (downloadUrl != null) 'downloadUrl': downloadUrl.toString(),
          'source': 'cloud_seedbox',
        };
      }
      _downUntil = null;
      return {
        'status': 'buffering',
        'progress': 0,
        'bufferedBytes': 0,
        'totalBytes': 0,
        'speed': 'Cloud seedbox queue',
        'seeds': 100,
        'fileName': title,
        'source': 'cloud_seedbox',
      };
    } catch (_) {
      _downUntil = DateTime.now().add(const Duration(minutes: 1));
      return null;
    }
  }

  void dispose() => _http.close(force: true);
}
