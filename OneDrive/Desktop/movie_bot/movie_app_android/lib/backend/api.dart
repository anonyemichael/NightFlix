import 'dart:convert';
import 'dart:io';

/// Loopback address of the in-app backend started in lib/backend/server.dart.
const apiBase = 'http://127.0.0.1:8000/api';

typedef ApiRequest = Future<Map<String, dynamic>> Function(String path, {Map<String, dynamic>? body});

final HttpClient _sharedApiClient = HttpClient()
  ..connectionTimeout = const Duration(seconds: 15)
  ..idleTimeout = const Duration(seconds: 30)
  ..maxConnectionsPerHost = 12;

Future<Map<String, dynamic>> apiRequest(String path, {Map<String, dynamic>? body}) async {
  final uri = Uri.parse(apiBase + path);
  final req = body == null
      ? await _sharedApiClient.getUrl(uri)
      : await _sharedApiClient.postUrl(uri);
  if (body != null) {
    req.headers.contentType = ContentType.json;
    req.write(jsonEncode(body));
  }
  final res = await req.close().timeout(const Duration(seconds: 30));
  final raw = await utf8.decoder.bind(res).join();
  if (res.statusCode < 200 || res.statusCode >= 300) {
    throw HttpException('HTTP ${res.statusCode}');
  }
  return Map<String, dynamic>.from(jsonDecode(raw) as Map);
}

/// Safely turns a decoded JSON value into a list of maps.
List<Map<String, dynamic>> asMaps(dynamic value) {
  if (value is! List) return <Map<String, dynamic>>[];
  return value.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
}

String str(dynamic value) => value == null ? '' : value.toString();

class Paged {
  final List<Map<String, dynamic>> items;
  final bool more;
  const Paged(this.items, this.more);
}

/// Movies or series. Uses the TMDB weekly chart when it is configured and falls
/// back to the Cinemeta catalogue otherwise (also used for text search).
Future<Paged> fetchKind(ApiRequest request, String kind, {int skip = 0, String? search, String? genre}) async {
  final query = (search ?? '').trim();
  final genreName = (genre ?? '').trim();
  if (query.isEmpty && genreName.isEmpty) {
    try {
      final trending = await request(
        '/trending?kind=${kind == 'series' ? 'tv' : 'movie'}&window=week&page=${(skip ~/ 20) + 1}',
      );
      final items = asMaps(trending['metas']);
      if (trending['configured'] == true && items.isNotEmpty) {
        final page = (trending['page'] as num?)?.toInt() ?? 1;
        final total = (trending['totalPages'] as num?)?.toInt() ?? 1;
        return Paged(items, page < total);
      }
    } catch (_) {
      // Fall through to the catalogue.
    }
  }
  final result = await request(
    '/catalog?kind=$kind&skip=$skip'
    '${query.isEmpty ? '' : '&query=${Uri.encodeQueryComponent(query)}'}'
    '${genreName.isEmpty ? '' : '&genre=${Uri.encodeQueryComponent(genreName)}'}',
  );
  final items = asMaps(result['metas']);
  return Paged(items, result['hasMore'] == true || items.length >= 20);
}

/// AniList backed anime discovery.
Future<Paged> fetchAnime(
  ApiRequest request, {
  int page = 1,
  int perPage = 24,
  String sort = 'TRENDING_DESC',
  String? query,
  String? season,
  int? seasonYear,
  String? status,
  String? genre,
  String? format,
}) async {
  final params = <String>[
    'page=$page',
    'perPage=$perPage',
    'sort=$sort',
    if ((query ?? '').trim().isNotEmpty) 'query=${Uri.encodeQueryComponent(query!.trim())}',
    if (season != null) 'season=$season',
    if (seasonYear != null) 'seasonYear=$seasonYear',
    if (status != null) 'status=$status',
    if (genre != null) 'genre=${Uri.encodeQueryComponent(genre)}',
    if (format != null) 'format=$format',
  ];
  final result = await request('/anime/catalog?${params.join('&')}');
  final items = asMaps(result['metas']);
  final info = result['pageInfo'] is Map ? Map<String, dynamic>.from(result['pageInfo'] as Map) : <String, dynamic>{};
  return Paged(items, info['hasNextPage'] == true && items.isNotEmpty);
}

String formatBytes(int bytes) {
  if (bytes >= 1024 * 1024 * 1024) return '${(bytes / 1024 / 1024 / 1024).toStringAsFixed(1)} GB';
  if (bytes >= 1024 * 1024) return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  if (bytes >= 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
  return '$bytes B';
}

String formatSpeed(int bytesPerSecond) => '${formatBytes(bytesPerSecond)}/s';

String formatEta(int seconds) {
  if (seconds >= 3600) return '${seconds ~/ 3600}h ${(seconds % 3600) ~/ 60}m';
  if (seconds >= 60) return '${seconds ~/ 60}m ${seconds % 60}s';
  return '${seconds}s';
}
