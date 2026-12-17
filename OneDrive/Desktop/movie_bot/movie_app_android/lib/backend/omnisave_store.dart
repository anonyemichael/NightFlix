import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Device-local OmniSave bookmarks. This store never fetches submitted URLs.
class OmniSaveStore {
  static const _storageKey = 'nightflix.omnisave.saved_links.v1';
  static const _maxUrl = 4096;
  static const _maxTitle = 200;
  static const _maxNotes = 2000;

  Future<List<Map<String, dynamic>>> list() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_storageKey);
    if (raw == null || raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      return decoded.whereType<Map>().map((item) =>
          Map<String, dynamic>.from(item)).toList()
        ..sort((a, b) => '${b['createdAt'] ?? ''}'.compareTo('${a['createdAt'] ?? ''}'));
    } catch (_) {
      return [];
    }
  }

  Future<void> _write(List<Map<String, dynamic>> links) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_storageKey, jsonEncode(links));
  }

  Map<String, String>? _parseUrl(Object? input) {
    if (input is! String || input.trim().isEmpty || input.length > _maxUrl) return null;
    try {
      final uri = Uri.parse(input.trim());
      final scheme = uri.scheme.toLowerCase();
      final host = uri.host.toLowerCase().replaceFirst(RegExp(r'\\.$'), '');
      if (!{'http', 'https'}.contains(scheme) || host.isEmpty || uri.userInfo.isNotEmpty) return null;
      if (host == 'localhost' || host.endsWith('.localhost') || host.endsWith('.local')) return null;
      if (RegExp(r'^(127\\.|10\\.|192\\.168\\.|169\\.254\\.)').hasMatch(host) ||
          RegExp(r'^172\\.(1[6-9]|2[0-9]|3[01])\\.').hasMatch(host) ||
          host == '::1' || host.startsWith('fc') || host.startsWith('fd') || host.startsWith('fe80:')) return null;
      final port = uri.hasPort ? uri.port : null;
      final defaultPort = scheme == 'https' ? 443 : 80;
      var authority = host.contains(':') ? '[$host]' : host;
      if (port != null && port != defaultPort) authority += ':$port';
      final path = uri.path.isEmpty ? '/' : uri.path;
      final normalized = Uri.parse('$scheme://$authority$path${uri.hasQuery ? '?${uri.query}' : ''}').toString();
      return {'url': input.trim(), 'host': host, 'normalizedUrl': normalized};
    } catch (_) {
      return null;
    }
  }

  Map<String, String> _provider(String host) {
    if (host == 'hianime123.me' || host.endsWith('.hianime123.me')) {
      return {'providerId': 'hianime', 'providerName': 'HiAnime'};
    }
    if (host == 'netnaijafilm.run' || host.endsWith('.netnaijafilm.run')) {
      return {'providerId': 'netnaija', 'providerName': 'NetNaija'};
    }
    return {'providerId': 'external', 'providerName': 'External link'};
  }

  Future<Map<String, dynamic>> create(Map<String, dynamic> payload) async {
    final parsed = _parseUrl(payload['url']);
    if (parsed == null) return {'status': 'error', 'code': 400, 'message': 'Enter a valid public HTTP or HTTPS URL without embedded credentials.'};
    final links = await list();
    if (links.any((item) => (item['normalizedUrl'] ?? item['url']) == parsed['normalizedUrl'])) {
      return {'status': 'error', 'code': 409, 'message': 'This URL is already saved.'};
    }
    final provider = _provider(parsed['host']!);
    final now = DateTime.now().toUtc().toIso8601String();
    final rawTitle = '${payload['title'] ?? ''}'.trim();
    final rawNotes = '${payload['notes'] ?? ''}'.trim();
    final item = <String, dynamic>{
      'id': DateTime.now().microsecondsSinceEpoch.toString(),
      ...parsed,
      ...provider,
      'title': rawTitle.length > _maxTitle ? rawTitle.substring(0, _maxTitle) : rawTitle,
      'notes': rawNotes.length > _maxNotes ? rawNotes.substring(0, _maxNotes) : rawNotes,
      'status': 'external_only',
      'createdAt': now,
      'updatedAt': now,
    };
    links.add(item);
    await _write(links);
    return {'status': 'success', 'link': item};
  }

  Future<Map<String, dynamic>> update(String id, Map<String, dynamic> payload) async {
    final links = await list();
    final index = links.indexWhere((item) => item['id'] == id);
    if (index < 0) return {'status': 'error', 'code': 404, 'message': 'Saved link not found.'};
    final item = links[index];
    if (payload.containsKey('title')) {
      final value = '${payload['title'] ?? ''}'.trim();
      item['title'] = value.length > _maxTitle ? value.substring(0, _maxTitle) : value;
    }
    if (payload.containsKey('notes')) {
      final value = '${payload['notes'] ?? ''}'.trim();
      item['notes'] = value.length > _maxNotes ? value.substring(0, _maxNotes) : value;
    }
    item['updatedAt'] = DateTime.now().toUtc().toIso8601String();
    await _write(links);
    return {'status': 'success', 'link': item};
  }

  Future<Map<String, dynamic>> delete(String id) async {
    final links = await list();
    final remaining = links.where((item) => item['id'] != id).toList();
    if (remaining.length == links.length) {
      return {'status': 'error', 'code': 404, 'message': 'Saved link not found.'};
    }
    await _write(remaining);
    return {'status': 'success', 'id': id};
  }
}
