// Finds torrent sources and title details on the phone. A port of the PC
// backend's logic (web/backend/api.py) so both behave the same.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

const _trackers = [
  'udp://tracker.opentrackr.org:1337/announce',
  'udp://open.stealth.si:80/announce',
  'udp://tracker.torrent.eu.org:451/announce',
  'udp://explodie.org:6969/announce',
  'udp://tracker.openbittorrent.com:6969/announce',
  'udp://opentracker.i2p.rocks:6969/announce',
  'udp://tracker.cyberia.is:6969/announce',
];

class Sources {
  final HttpClient _http = HttpClient()
    ..connectionTimeout = const Duration(seconds: 15)
    ..userAgent = 'Mozilla/5.0 (Linux; Android 14) NightFlix';

  final Map<String, (DateTime, Object)> _cache = {};
  static const _torrentTtl = Duration(minutes: 15);
  static const _metaTtl = Duration(hours: 6);

  // Torrentio rate-limits bursts (HTTP 429): at most 4 at once, with back-off
  int _torrentioActive = 0;
  final List<Completer<void>> _torrentioWaiters = [];
  DateTime _backoffUntil = DateTime.fromMillisecondsSinceEpoch(0);

  Future<dynamic> getJson(String url, {Duration timeout = const Duration(seconds: 20)}) async {
    final deadline = DateTime.now().add(timeout);
    Duration remaining() {
      final left = deadline.difference(DateTime.now());
      if (left <= Duration.zero) throw TimeoutException('Request timed out');
      return left;
    }
    final req = await _http.getUrl(Uri.parse(url)).timeout(remaining());
    final res = await req.close().timeout(remaining());
    final body = await res.transform(utf8.decoder).join().timeout(remaining());
    if (res.statusCode == 429) throw const HttpException('429');
    if (res.statusCode >= 400) throw HttpException('HTTP ${res.statusCode}');
    return jsonDecode(body);
  }

  Future<String> getText(String url, {Duration timeout = const Duration(seconds: 20)}) async {
    final deadline = DateTime.now().add(timeout);
    Duration remaining() {
      final left = deadline.difference(DateTime.now());
      if (left <= Duration.zero) throw TimeoutException('Request timed out');
      return left;
    }
    final req = await _http.getUrl(Uri.parse(url)).timeout(remaining());
    final res = await req.close().timeout(remaining());
    return res.transform(utf8.decoder).join().timeout(remaining());
  }

  Future<T> _cached<T extends Object>(String key, Duration ttl, Future<T> Function() fetch, {bool Function(T)? keep}) async {
    final hit = _cache[key];
    if (hit != null && DateTime.now().difference(hit.$1) < ttl) return hit.$2 as T;
    final value = await fetch();
    if (keep == null || keep(value)) _cache[key] = (DateTime.now(), value);
    return value;
  }

  bool hasCached(String key) => _cache.containsKey(key);

  Future<dynamic> _torrentio(String path) async {
    while (_torrentioActive >= 4) {
      final c = Completer<void>();
      _torrentioWaiters.add(c);
      await c.future;
    }
    _torrentioActive++;
    try {
      // Source discovery is on the critical path to playback. Keep retries
      // bounded so a rate-limited provider cannot hold the Watch action open
      // for several minutes.
      for (var attempt = 0; attempt < 2; attempt++) {
        final wait = _backoffUntil.difference(DateTime.now());
        if (wait > Duration.zero) {
          await Future.delayed(wait > const Duration(seconds: 2) ? const Duration(seconds: 2) : wait);
        }
        try {
          return await getJson(
            'https://torrentio.strem.fun/$path',
            timeout: const Duration(seconds: 12),
          );
        } on HttpException catch (e) {
          if (e.message != '429') rethrow;
          _backoffUntil = DateTime.now().add(const Duration(milliseconds: 900));
        }
      }
      throw const HttpException('Torrentio rate limit; try again shortly');
    } finally {
      _torrentioActive--;
      if (_torrentioWaiters.isNotEmpty) _torrentioWaiters.removeAt(0).complete();
    }
  }

  // ── Native Android catalogue ──
  Future<List<Map<String, dynamic>>> catalog(String kind, {String? query, int skip = 0, String? genre}) async {
    final safeKind = kind == 'series' ? 'series' : 'movie';
    final cleanQuery = (query ?? '').trim();

    // Use TMDB for title search when configured. Search results use the same
    // tmdb:<kind>:<id> format as trending, so the existing detail screen can
    // load full metadata without a second lookup provider.
    if (cleanQuery.isNotEmpty && await refreshTmdbStatus()) {
      try {
        final endpoint = safeKind == 'series' ? 'tv' : 'movie';
        final page = (skip ~/ 20) + 1;
        final data = await _tmdbJson('search/$endpoint', {
          'query': cleanQuery,
          'include_adult': 'false',
          'language': 'en-US',
          'page': '$page',
        });
        final results = (data['results'] as List? ?? []).whereType<Map>().where((item) => item['adult'] != true);
        final metas = results.map((raw) {
          final item = Map<String, dynamic>.from(raw);
          final id = item['id'];
          final date = item['release_date'] ?? item['first_air_date'] ?? '';
          final score = item['vote_average'];
          return <String, dynamic>{
            'id': 'tmdb:$safeKind:$id',
            'tmdbId': id,
            'type': safeKind,
            'name': item['title'] ?? item['name'] ?? 'Untitled',
            'poster': _tmdbImage(item['poster_path']),
            'background': _tmdbImage(item['backdrop_path'], 'w1280'),
            'description': item['overview'] ?? '',
            'year': date.toString().length >= 4 ? date.toString().substring(0, 4) : '',
            'releaseInfo': date,
            'imdbRating': score is num ? score.toStringAsFixed(1) : null,
            'source': 'TMDB',
          }..removeWhere((key, value) => value == null || value == '');
        }).toList();
        if (metas.isNotEmpty) return metas;
      } catch (_) {
        // Keep the existing catalogue available if TMDB is temporarily down.
      }
    }

    final search = cleanQuery.isEmpty ? '' : '/search=${Uri.encodeComponent(cleanQuery)}';
    // Cinemeta remains the fallback and supplies genre browsing when no search is active.
    final genreExtra = search.isEmpty && genre != null && genre.trim().isNotEmpty
        ? '/genre=${Uri.encodeComponent(genre.trim())}'
        : '';
    try {
      final data = await getJson('https://v3-cinemeta.strem.io/catalog/$safeKind/top$search$genreExtra.json?skip=${skip.clamp(0, 5000)}');
      return ((data['metas'] as List?) ?? [])
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList();
    } catch (_) {
      return <Map<String, dynamic>>[];
    }
  }


  // Supplied at build time from the GitHub Actions TMDB_API_KEY secret.
  // The key is embedded in the APK and can be extracted by a determined user.
  static const String _tmdbApiKey = String.fromEnvironment('TMDB_API_KEY');
  bool _tmdbConfigured = _tmdbApiKey.isNotEmpty;
  bool get tmdbConfigured => _tmdbConfigured;

  Future<bool> refreshTmdbStatus({bool force = false}) async {
    _tmdbConfigured = _tmdbApiKey.isNotEmpty;
    return _tmdbConfigured;
  }

  Future<dynamic> _tmdbJson(String path, [Map<String, String> query = const {}]) async {
    if (!await refreshTmdbStatus()) {
      throw StateError('TMDB_API_KEY was not supplied when this app was built.');
    }
    final uri = Uri.https(
      'api.themoviedb.org',
      '/3/$path',
      {'api_key': _tmdbApiKey, ...query},
    );
    return getJson(uri.toString(), timeout: const Duration(seconds: 12));
  }

  static const String _tmdbImageBase = 'https://image.tmdb.org/t/p/';

  String _tmdbImage(Object? path, [String size = 'w500']) {
    final value = path?.toString() ?? '';
    return value.isEmpty ? '' : '$_tmdbImageBase$size$value';
  }

  Future<Map<String, dynamic>> tmdbTrending({String kind = 'movie', String window = 'week', int page = 1}) async {
    if (!await refreshTmdbStatus()) return {'configured': false, 'metas': <Map<String, dynamic>>[]};
    final safeKind = const {'movie', 'tv', 'all'}.contains(kind) ? kind : 'movie';
    final safeWindow = window == 'day' ? 'day' : 'week';
    try {
      final data = await _tmdbJson('trending/$safeKind/$safeWindow', {'page': '${page.clamp(1, 500)}'});
      final results = (data['results'] as List? ?? []).whereType<Map>().where((item) => item['adult'] != true);
      final metas = results.map((raw) {
        final item = Map<String, dynamic>.from(raw);
        final type = (item['media_type'] ?? safeKind) == 'tv' ? 'series' : 'movie';
        final id = item['id'];
        final name = item['title'] ?? item['name'] ?? 'Untitled';
        final date = item['release_date'] ?? item['first_air_date'] ?? '';
        final score = item['vote_average'];
        return <String, dynamic>{
          'id': 'tmdb:$type:$id', 'tmdbId': id, 'type': type, 'name': name,
          'poster': _tmdbImage(item['poster_path']),
          'background': _tmdbImage(item['backdrop_path'], 'w1280'),
          'description': item['overview'] ?? '',
          'year': date.toString().length >= 4 ? date.toString().substring(0, 4) : '',
          'releaseInfo': date,
          'imdbRating': score is num ? score.toStringAsFixed(1) : null,
          'source': 'TMDB',
        }..removeWhere((k, v) => v == null || v == '');
      }).toList();
      return {'configured': true, 'page': data['page'] ?? page, 'totalPages': data['total_pages'] ?? 1, 'metas': metas};
    } catch (_) {
      return {'configured': true, 'metas': <Map<String, dynamic>>[]};
    }
  }

  Future<Map<String, dynamic>> tmdbMeta(String kind, int id) async {
    if (!await refreshTmdbStatus() || id < 1) return {};
    final isSeries = kind == 'series' || kind == 'tv';
    final type = isSeries ? 'tv' : 'movie';
    try {
      final data = Map<String, dynamic>.from(await _tmdbJson('$type/$id', {
        'append_to_response': 'credits,videos,recommendations,external_ids',
      }) as Map);
      if (data['adult'] == true) return {};
      final credits = data['credits'] as Map? ?? {};
      final crew = (credits['crew'] as List? ?? []).whereType<Map>();
      final directors = crew.where((x) => x['job'] == 'Director').map((x) => x['name'].toString()).toList();
      final cast = (credits['cast'] as List? ?? []).whereType<Map>()
          .take(12).map((x) => x['name'].toString()).toList();
      final videos = (data['videos'] as Map? ?? {})['results'] as List? ?? [];
      // Keep every YouTube trailer/teaser (official first). Many studio
      // uploads block embedding, so the player falls back to the next one.
      final trailerVideos = videos.whereType<Map>()
          .where((v) => v['site'] == 'YouTube' && (v['type'] == 'Trailer' || v['type'] == 'Teaser') && v['key'] != null)
          .toList()
        ..sort((a, b) {
          int rank(Map v) => (v['type'] == 'Trailer' ? 0 : 2) + (v['official'] == true ? 0 : 1);
          return rank(a).compareTo(rank(b));
        });
      final trailer = trailerVideos.isEmpty ? null : trailerVideos.first;
      final trailerKeys = trailerVideos.map((v) => v['key'].toString()).toList();
      final recs = ((data['recommendations'] as Map? ?? {})['results'] as List? ?? [])
          .whereType<Map>().take(10).map((x) {
            final date = x['release_date'] ?? x['first_air_date'] ?? '';
            final recType = isSeries ? 'series' : 'movie';
            return {
              'id': 'tmdb:$recType:${x['id']}', 'tmdbId': x['id'], 'type': recType,
              'name': x['title'] ?? x['name'] ?? 'Title',
              'poster': _tmdbImage(x['poster_path']),
              'imdbRating': x['vote_average'] is num ? (x['vote_average'] as num).toStringAsFixed(1) : null,
              'year': date.toString().length >= 4 ? date.toString().substring(0, 4) : '',
            }..removeWhere((k, v) => v == null || v == '');
          }).toList();
      final date = data['release_date'] ?? data['first_air_date'] ?? '';
      final seasons = isSeries ? ((data['seasons'] as List? ?? []).whereType<Map>().map((s) => {
        'season': s['season_number'], 'name': s['name'], 'episodeCount': s['episode_count'],
        'overview': s['overview'], 'thumbnail': _tmdbImage(s['poster_path']),
      }).where((s) => (s['season'] as num? ?? 0) > 0).toList()) : <Map<String, dynamic>>[];
      final genres = (data['genres'] as List? ?? []).whereType<Map>().map((g) => g['name'].toString()).toList();
      return <String, dynamic>{
        'id': 'tmdb:$kind:$id', 'tmdbId': id, 'type': isSeries ? 'series' : 'movie',
        'name': data['title'] ?? data['name'] ?? 'Untitled',
        'description': data['overview'] ?? '',
        'year': date.toString().length >= 4 ? date.toString().substring(0, 4) : '',
        'releaseInfo': date, 'runtime': isSeries ? null : data['runtime'] == null ? null : '${data['runtime']} min',
        'genres': genres, 'cast': cast, 'director': directors.isEmpty ? null : directors.join(', '),
        'imdbRating': data['vote_average'] is num ? (data['vote_average'] as num).toStringAsFixed(1) : null,
        'poster': _tmdbImage(data['poster_path']),
        'background': _tmdbImage(data['backdrop_path'], 'w1280'),
        'logo': null, 'trailer': trailer == null ? null : {'site': 'YouTube', 'id': trailer['key']},
        'trailers': trailerKeys,
        'seasons': seasons, 'recommendations': recs,
        'episodes': isSeries ? (data['number_of_episodes'] ?? 0) : null,
        'externalIds': data['external_ids'], 'source': 'TMDB',
      }..removeWhere((k, v) => v == null || v == '' || (v is List && v.isEmpty));
    } catch (_) {
      return {};
    }
  }

  Future<Map<String, dynamic>> tmdbSeason(int id, int seasonNumber) async {
    if (!await refreshTmdbStatus() || id < 1 || seasonNumber < 0) return {};
    try {
      final data = Map<String, dynamic>.from(await _tmdbJson('tv/$id/season/$seasonNumber') as Map);
      final episodes = (data['episodes'] as List? ?? []).whereType<Map>().map((e) => {
        'season': seasonNumber, 'episode': e['episode_number'],
        'name': e['name'] ?? 'Episode ${e['episode_number']}',
        'overview': e['overview'] ?? '', 'thumbnail': _tmdbImage(e['still_path'], 'w500'),
        'released': e['air_date'] ?? '',
      }).toList();
      return {'season': seasonNumber, 'name': data['name'], 'episodes': episodes};
    } catch (_) {
      return {};
    }
  }

  // AniList metadata catalogue for anime discovery (never resolves video sources).
  Future<Map<String, dynamic>> animeCatalog({
    int page = 1, int perPage = 24, String? search, String? season,
    int? seasonYear, String sort = 'TRENDING_DESC', String? genre, String? format, String? status,
  }) async {
    const gql = r'''
query ($page: Int, $perPage: Int, $search: String, $season: MediaSeason,
       $seasonYear: Int, $sort: [MediaSort], $genre: String, $format: MediaFormat, $status: MediaStatus) {
  Page(page: $page, perPage: $perPage) {
    pageInfo { currentPage hasNextPage total }
    media(type: ANIME, search: $search, season: $season, seasonYear: $seasonYear,
          sort: $sort, genre: $genre, format: $format, status: $status) {
      id title { romaji english native } description(asHtml: false)
      episodes status averageScore popularity genres countryOfOrigin
      format season seasonYear startDate { year }
      coverImage { large extraLarge } bannerImage
      relations { edges { relationType node {
        id type format episodes title { romaji english native }
        coverImage { large extraLarge }
      } } }
    }
  }
}''';
    try {
      final variables = <String, dynamic>{
        'page': page.clamp(1, 100), 'perPage': perPage.clamp(1, 50), 'sort': [sort],
      };
      if (search != null && search.trim().isNotEmpty) variables['search'] = search.trim();
      if (season != null && season.isNotEmpty) variables['season'] = season;
      if (seasonYear != null) variables['seasonYear'] = seasonYear;
      if (genre != null && genre.isNotEmpty) variables['genre'] = genre;
      if (format != null && format.isNotEmpty) variables['format'] = format;
      if (status != null && status.isNotEmpty) variables['status'] = status;
      final req = await _http.postUrl(Uri.parse('https://graphql.anilist.co')).timeout(const Duration(seconds: 15));
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode({'query': gql, 'variables': variables}));
      final res = await req.close().timeout(const Duration(seconds: 25));
      final raw = await res.transform(utf8.decoder).join();
      if (res.statusCode >= 400) throw HttpException('AniList HTTP ${res.statusCode}');
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final pageData = decoded['data']?['Page'] as Map<String, dynamic>? ?? {};
      final media = (pageData['media'] as List?) ?? [];
      final metas = media.whereType<Map>().map((m) {
        final title = m['title'] as Map? ?? {};
        final date = m['startDate'] as Map? ?? {};
        final score = m['averageScore'];
        final relationEdges = ((m['relations'] as Map?)?['edges'] as List? ?? []).whereType<Map>().toList();
        final prequelEdge = relationEdges.where((e) => e['relationType'] == 'PREQUEL' &&
            (e['node'] as Map?)?['type'] == 'ANIME' &&
            (e['node'] as Map?)?['format'] != 'MOVIE').cast<Map?>().firstWhere((e) => e != null, orElse: () => null);
        final prequel = prequelEdge?['node'] as Map?;
        final cardTitle = (prequel?['title'] as Map?) ?? title;
        final cardCover = (prequel?['coverImage'] as Map?) ?? (m['coverImage'] as Map? ?? {});
        final cardId = prequel?['id'] ?? m['id'];
        return <String, dynamic>{
          'id': 'anilist:$cardId', 'anilistId': cardId, 'type': 'anime',
          'name': cardTitle['english'] ?? cardTitle['romaji'] ?? cardTitle['native'] ?? 'Untitled anime',
          'poster': cardCover['extraLarge'] ?? cardCover['large'],
          'background': m['bannerImage'], 'description': m['description'] ?? '',
          'year': m['seasonYear'] ?? date['year'],
          'releaseInfo': m['seasonYear']?.toString() ?? date['year']?.toString() ?? '',
          'imdbRating': score == null ? null : (score / 10).toStringAsFixed(1),
          'genres': m['genres'] ?? [], 'country': m['countryOfOrigin'] ?? 'JP',
          'format': m['format'], 'episodes': m['episodes'], 'status': m['status'],
          'season': m['season'], 'popularity': m['popularity'],
        }..removeWhere((k, v) => v == null || v == '');
      }).toList();
      return {'pageInfo': pageData['pageInfo'] ?? {}, 'metas': metas};
    } catch (_) {
      return {'pageInfo': {'currentPage': page, 'hasNextPage': false}, 'metas': <Map<String, dynamic>>[]};
    }
  }

  // Full AniList metadata for the title detail screen. Metadata only.
  Future<Map<String, dynamic>> animeMeta(int id) async {
    const gql = r'''
query ($id: Int) {
  Media(id: $id, type: ANIME) {
    id title { romaji english native } description(asHtml: false)
    episodes duration status format season seasonYear countryOfOrigin
    averageScore popularity favourites genres
    coverImage { large extraLarge } bannerImage
    studios(isMain: true) { nodes { name } }
    staff(perPage: 8, sort: [RELEVANCE, ID]) { edges { role node { name { full } } } }
    tags { name rank }
    trailer { id site }
    relations { edges { relationType node {
      id type format episodes title { romaji english native }
    } } }
    recommendations(perPage: 8, sort: [RATING_DESC]) { nodes { mediaRecommendation {
      id title { romaji english } coverImage { large } averageScore
    } } }
  }
}''';
    try {
      final req = await _http.postUrl(Uri.parse('https://graphql.anilist.co'))
          .timeout(const Duration(seconds: 15));
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode({'query': gql, 'variables': {'id': id}}));
      final res = await req.close().timeout(const Duration(seconds: 25));
      final raw = await res.transform(utf8.decoder).join();
      if (res.statusCode >= 400) throw HttpException('AniList HTTP ${res.statusCode}');
      final media = (jsonDecode(raw) as Map<String, dynamic>)['data']?['Media'] as Map<String, dynamic>?;
      if (media == null) return {};
      final title = media['title'] as Map? ?? {};
      final date = media['seasonYear'] ?? media['startDate']?['year'];
      final cover = media['coverImage'] as Map? ?? {};
      final studios = ((media['studios'] as Map?)?['nodes'] as List? ?? [])
          .whereType<Map>().map((x) => x['name'].toString()).toList();
      final staff = ((media['staff'] as Map?)?['edges'] as List? ?? [])
          .whereType<Map>().map((x) {
            final node = x['node'] as Map? ?? {};
            final name = (node['name'] as Map?)?['full'] ?? '';
            return {'name': name, 'role': x['role'] ?? ''};
          }).toList();
      final recs = ((media['recommendations'] as Map?)?['nodes'] as List? ?? [])
          .whereType<Map>().map((x) => x['mediaRecommendation']).whereType<Map>().map((x) {
            final t = x['title'] as Map? ?? {};
            final image = x['coverImage'] as Map? ?? {};
            return {
              'id': 'anilist:${x['id']}', 'type': 'anime',
              'name': t['english'] ?? t['romaji'] ?? 'Anime',
              'poster': image['large'], 'imdbRating': x['averageScore'] == null ? null : ((x['averageScore'] as num) / 10).toStringAsFixed(1),
            }..removeWhere((k,v) => v == null || v == '');
          }).toList();
      final trailer = media['trailer'] as Map?;
      final relationEdges = ((media['relations'] as Map?)?['edges'] as List? ?? []).whereType<Map>().toList();
      final sequelNodes = relationEdges
          .where((e) => e['relationType'] == 'SEQUEL' && (e['node'] as Map?)?['type'] == 'ANIME')
          .map((e) => e['node'] as Map)
          .where((node) => node['format'] != 'MOVIE')
          .toList();
      final animeSeasons = <Map<String, dynamic>>[
        {'season': 1, 'animeId': id, 'name': title['english'] ?? title['romaji'] ?? 'Season 1',
          'episodeCount': media['episodes'] ?? 0},
        for (var i = 0; i < sequelNodes.length; i++)
          {'season': i + 2, 'animeId': sequelNodes[i]['id'],
            'name': ((sequelNodes[i]['title'] as Map?)?['english'] ??
                (sequelNodes[i]['title'] as Map?)?['romaji'] ?? 'Season ${i + 2}'),
            'episodeCount': sequelNodes[i]['episodes'] ?? 0},
      ];
      final out = <String, dynamic>{
        'id': 'anilist:$id', 'anilistId': id, 'type': 'anime',
        'name': title['english'] ?? title['romaji'] ?? title['native'] ?? 'Anime',
        'description': media['description'] ?? '',
        'year': date, 'releaseInfo': date?.toString(),
        'runtime': media['duration'] == null ? null : '${media['duration']} min/ep',
        'genres': media['genres'] ?? [], 'country': media['countryOfOrigin'],
        'imdbRating': media['averageScore'] == null ? null : ((media['averageScore'] as num) / 10).toStringAsFixed(1),
        'popularity': media['popularity'], 'favourites': media['favourites'],
        'episodes': media['episodes'], 'status': media['status'], 'format': media['format'],
        'season': media['season'], 'seasonYear': media['seasonYear'],
        'seasons': animeSeasons,
        'poster': cover['extraLarge'] ?? cover['large'], 'background': media['bannerImage'],
        'studios': studios, 'staff': staff, 'tags': media['tags'] ?? [],
        'trailer': trailer == null ? null : {'id': trailer['id'], 'site': trailer['site']},
        'recommendations': recs,
      }..removeWhere((k,v) => v == null || v == '' || (v is List && v.isEmpty));
      return out;
    } catch (_) {
      return {};
    }
  }

  // ── Details (Cinemeta) ──
  Future<Map<String, dynamic>> cinemetaMeta(String kind, String id) => _cached('meta:$kind:$id', _metaTtl, () async {
        try {
          final d = await getJson('https://v3-cinemeta.strem.io/meta/$kind/$id.json');
          return Map<String, dynamic>.from((d['meta'] as Map?) ?? {});
        } catch (_) {
          return <String, dynamic>{};
        }
      }, keep: (m) => m.isNotEmpty);

  Future<String> imdbKind(String id) async {
    final m = await cinemetaMeta('series', id);
    return (m['videos'] is List && (m['videos'] as List).isNotEmpty) ? 'series' : 'movie';
  }

  Future<Map<String, dynamic>> meta(String kind, String id) async {
    final m = await cinemetaMeta(kind, id);
    final trailers = ((m['trailers'] as List?) ?? []).map((t) => t['source']).whereType<String>().toList();
    final out = <String, dynamic>{
      'id': id,
      'type': kind,
      'name': m['name'],
      'description': m['description'],
      'year': m['year'] ?? m['releaseInfo'],
      'releaseInfo': m['releaseInfo'],
      'runtime': m['runtime'],
      'genres': m['genres'] ?? m['genre'],
      'cast': ((m['cast'] as List?) ?? []).take(10).toList(),
      'director': m['director'],
      'writer': m['writer'],
      'imdbRating': m['imdbRating'],
      'poster': m['poster'],
      'background': m['background'],
      'logo': m['logo'],
      'trailer': trailers.isEmpty ? null : trailers.first,
      'trailers': trailers,
      'episodes': ((m['videos'] as List?) ?? [])
          .where((v) => v['season'] != null)
          .map((v) => {
                'season': v['season'],
                'episode': v['episode'],
                'name': v['name'] ?? v['title'],
                'released': v['released'],
                'overview': v['overview'] ?? v['description'],
                'thumbnail': v['thumbnail'],
              })
          .toList(),
    };
    out.removeWhere((k, v) => v == null || (v is List && v.isEmpty) || v == '');
    return out;
  }

  // ── Torrents ──
  static String _magnet(String hash, String title) {
    final tr = _trackers.map((t) => 'tr=${Uri.encodeComponent(t)}').join('&');
    return 'magnet:?xt=urn:btih:$hash&dn=${Uri.encodeComponent(title.split('\n').first)}&$tr';
  }

  static Map<String, dynamic>? parseTorrentio(Map stream, {int? season, int? episode}) {
    final hash = stream['infoHash'] as String?;
    if (hash == null && stream['url'] == null) return null;
    final title = (stream['title'] as String?) ?? '';
    final lines = title.split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty).toList();
    var release = lines.isNotEmpty ? lines.first : (stream['name'] ?? 'Video').toString();
    final filename = (stream['behaviorHints'] as Map?)?['filename'] as String?;
    if (filename != null && filename.isNotEmpty) release = filename;
    final low = '$release $title'.toLowerCase();
    var quality = 'Unknown';
    if (low.contains('2160p') || low.contains('4k')) {
      quality = '4K';
    } else if (low.contains('1080p')) {
      quality = '1080p';
    } else if (low.contains('720p')) {
      quality = '720p';
    } else if (low.contains('420p')) {
      quality = '420p';
    } else if (low.contains('320p')) {
      quality = '320p';
    }
    final se = RegExp(r'S(\d+)E(\d+)', caseSensitive: false).firstMatch(release);
    if (se != null && season != null && episode != null &&
        (int.parse(se.group(1)!) != season || int.parse(se.group(2)!) != episode)) {
      return null; // Torrentio occasionally maps a neighbouring episode's file
    }
    final size = RegExp(r'([0-9.]+)\s*(GB|MB)', caseSensitive: false).firstMatch(title)?.group(0) ?? 'Unknown';
    final seeds = RegExp(r'👤\s*(\d+)').firstMatch(title)?.group(1);
    final magnet = (stream['url'] as String?) ?? _magnet(hash!, title.isEmpty ? release : title);
    return {
      'name': release,
      'title': release,
      'quality': quality,
      'size': size,
      'seeds': seeds != null ? int.parse(seeds) : '?',
      'peers': '?',
      'url': magnet,
      'magnet': magnet,
      'fileIdx': stream['fileIdx'],
      'season': season ?? (se != null ? int.parse(se.group(1)!) : null),
      'episode': episode ?? (se != null ? int.parse(se.group(2)!) : null),
      ...audioInfo(release, title),
    };
  }

  static const _flagLangs = {
    '🇬🇧': 'English', '🇺🇸': 'English', '🇯🇵': 'Japanese', '🇫🇷': 'French', '🇪🇸': 'Spanish',
    '🇲🇽': 'Latino', '🇮🇹': 'Italian', '🇩🇪': 'German', '🇷🇺': 'Russian', '🇮🇳': 'Hindi',
    '🇵🇹': 'Portuguese', '🇧🇷': 'Portuguese', '🇰🇷': 'Korean', '🇨🇳': 'Chinese', '🇵🇱': 'Polish',
    '🇹🇷': 'Turkish', '🇺🇦': 'Ukrainian', '🇸🇦': 'Arabic', '🇳🇱': 'Dutch',
  };
  static const _langWords = {
    'Hindi': r'\bhindi\b', 'Tamil': r'\btamil\b', 'Telugu': r'\btelugu\b',
    'French': r'\b(french|vff|truefrench)\b', 'Spanish': r'\b(spanish|castellano)\b',
    'Latino': r'\blatino\b', 'Italian': r'\b(italian|ita)\b', 'German': r'\bgerman\b',
    'Russian': r'\b(russian|rus)\b', 'Japanese': r'\b(japanese|jpn)\b', 'Korean': r'\b(korean|kor)\b',
  };

  /// Dub/sub/language and audio codec, same rules as the PC backend's _audio_info.
  static Map<String, dynamic> audioInfo(String release, [String title = '']) {
    final low = release.toLowerCase();
    bool has(String rx) => RegExp(rx).hasMatch(low);
    final langs = <String>[];
    _flagLangs.forEach((flag, lang) {
      if (title.contains(flag) && !langs.contains(lang)) langs.add(lang);
    });
    _langWords.forEach((lang, rx) {
      if (has(rx) && !langs.contains(lang)) langs.add(lang);
    });
    final audio = has(r'dual[\s._-]*audio|\bdual\b')
        ? 'Dual Audio'
        : has(r'\bmulti\b(?![\s._-]*subs?)')
            ? 'Multi Audio'
            : has(r'\b(dub|dubbed|eng[\s._-]?dub|english[\s._-]?dub)\b')
                ? 'Dubbed'
                : has(r'\b(sub|subbed|eng[\s._-]?sub|english[\s._-]?sub|softsub|multi[\s._-]?subs)\b|subsplease')
                    ? 'Subbed'
                    : 'Original';
    String? codec;
    for (final (name, rx) in [
      ('TrueHD', r'truehd'), ('DTS', r'\bdts'), ('EAC3', r'\b(ddp|dd\+|e-?ac-?3)'),
      ('AC3', r'\b(dd|ac-?3|dolby[\s._]?digital)[\s._]?[257]\.?[01]|\bac-?3\b'),
      ('Opus', r'\bopus\b'), ('FLAC', r'\bflac\b'), ('AAC', r'\baac'),
    ]) {
      if (has(rx)) {
        codec = name;
        break;
      }
    }
    // Unlabelled scene WEB-DLs nearly always carry E-AC3
    codec ??= has(r'web[\s._-]?dl|\bweb\b') && !has(r'\b(yts|yify|rarbg|psa)\b') ? 'EAC3?' : 'AAC';
    return {
      'audio': audio,
      'isDub': audio == 'Dubbed' || audio == 'Dual Audio' || audio == 'Multi Audio',
      'langs': langs,
      'audioCodec': codec,
      'audioOk': const {'AAC', 'Opus', 'FLAC'}.contains(codec),
    };
  }

  static double _sizeGb(Object? size) {
    final m = RegExp(r'([0-9.]+)\s*(TB|GB|MB|KB)', caseSensitive: false).firstMatch('$size');
    if (m == null) return 0;
    final mult = {'KB': 1e-6, 'MB': 1e-3, 'GB': 1.0, 'TB': 1e3}[m.group(2)!.toUpperCase()]!;
    return double.parse(m.group(1)!) * mult;
  }

  /// Drop duplicates (same hash + file) and put fast-starting sources first.
  static List<Map<String, dynamic>> rank(List<Map<String, dynamic>> list) {
    final seen = <String>{};
    final out = <Map<String, dynamic>>[];
    for (final t in list) {
      final h = RegExp(r'btih:([a-fA-F0-9]{40}|[a-zA-Z2-7]{32})').firstMatch('${t['magnet']}')?.group(1)?.toLowerCase();
      final key = '${h ?? t['url']}:${t['fileIdx']}';
      if (seen.add(key)) out.add(t);
    }
    double score(Map t) {
      final quality = '${t['quality'] ?? ''}'.toLowerCase();
      final qualityBonus = switch (quality) {
        '1080p' => 500.0,
        '720p' => 400.0,
        '420p' => 300.0,
        '320p' => 200.0,
        _ => -500.0,
      };
      final sizeGb = _sizeGb(t['size']);
      final sizePenalty = sizeGb <= 0 ? 0.0 : min(sizeGb, 25.0) * 18.0;
      final seedCount = t['seeds'] is int ? t['seeds'] as int : 0;
      final seedScore = seedCount.clamp(0, 1000).toDouble() * 0.8;
      final audioBonus = t['audioOk'] == true ? 20.0 : 0.0;
      return qualityBonus + seedScore + audioBonus - sizePenalty;
    }
    out.sort((a, b) => score(b).compareTo(score(a)));
    return out;
  }

  Future<List<Map<String, dynamic>>> movieTorrents(String id) => _cached('movie:$id', _torrentTtl, () async {
        try {
          final d = await _torrentio('stream/movie/$id.json');
          return rank(((d['streams'] as List?) ?? []).map((s) => parseTorrentio(s as Map)).whereType<Map<String, dynamic>>().toList());
        } catch (_) {
          return <Map<String, dynamic>>[];
        }
      }, keep: (l) => l.isNotEmpty);

  Future<List<Map<String, dynamic>>> seriesTorrents(String id) async {
    final key = 'series:$id';
    final hit = _cache[key];
    if (hit != null && DateTime.now().difference(hit.$1) < _torrentTtl) return hit.$2 as List<Map<String, dynamic>>;
    final m = await cinemetaMeta('series', id);
    final now = DateTime.now().toUtc().toIso8601String();
    final eps = <(int, int)>{
      for (final v in (m['videos'] as List?) ?? [])
        if (v['season'] != null && v['episode'] != null && (v['season'] as num) > 0 && '${v['released'] ?? ''}'.compareTo(now) <= 0)
          ((v['season'] as num).toInt(), (v['episode'] as num).toInt())
    }.toList()
      ..sort((a, b) => a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2));
    final recent = eps.length > 40 ? eps.sublist(eps.length - 40) : eps;
    var failed = 0;
    Future<List<Map<String, dynamic>>> one((int, int) se) async {
      try {
        final d = await _torrentio('stream/series/$id:${se.$1}:${se.$2}.json');
        final parsed = ((d['streams'] as List?) ?? [])
            .map((s) => parseTorrentio(s as Map, season: se.$1, episode: se.$2))
            .whereType<Map<String, dynamic>>()
            .toList();
        return rank(parsed).take(15).toList();
      } catch (_) {
        failed++;
        return <Map<String, dynamic>>[];
      }
    }
    final results = await Future.wait(recent.map(one));
    final all = results.expand((l) => l).toList();
    // Don't cache a result with holes in it; the next open retries the missing episodes
    if (all.isNotEmpty && failed == 0) _cache[key] = (DateTime.now(), all);
    return all;
  }

  /// One episode on demand (the series search only covers recent episodes).
  /// Torrentio includes season packs here, pointing at this episode's file.
  Future<List<Map<String, dynamic>>> episodeTorrents(String id, int s, int e) =>
      _cached('ep:$id:$s:$e', _torrentTtl, () async {
        try {
          final d = await _torrentio('stream/series/$id:$s:$e.json');
          return rank(((d['streams'] as List?) ?? [])
                  .map((x) => parseTorrentio(x as Map, season: s, episode: e))
                  .whereType<Map<String, dynamic>>()
                  .toList())
              .take(30)
              .toList();
        } catch (_) {
          return <Map<String, dynamic>>[];
        }
      }, keep: (l) => l.isNotEmpty);

  // ── Site downloads (MovieBox CDN: H.264 + AAC MP4, every audio version) ──
  static const _omniBase = 'https://h5-api.aoneroom.com/wefeed-h5api-bff';
  static const omniHeaders = {
    'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36',
    'X-Source': 'downloader',
    'Origin': 'https://videodownloader.site',
    'Referer': 'https://videodownloader.site/',
  };
  String? _omniToken;
  DateTime _omniTokenAt = DateTime.fromMillisecondsSinceEpoch(0);

  Future<dynamic> _omni(String path, {Object? body, bool auth = true}) async {
    final uri = Uri.parse('$_omniBase/$path');
    final req = await (body != null ? _http.postUrl(uri) : _http.getUrl(uri)).timeout(const Duration(seconds: 20));
    omniHeaders.forEach(req.headers.set);
    if (auth && _omniToken != null) {
      req.headers.set('auth_token', _omniToken!);
      req.headers.set('Cookie', 'token=$_omniToken');
      req.headers.set('Authorization', 'Bearer $_omniToken');
    }
    if (body != null) {
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode(body));
    }
    final res = await req.close().timeout(const Duration(seconds: 20));
    final text = await res.transform(utf8.decoder).join().timeout(const Duration(seconds: 20));
    if (path == 'country-code') return res.headers.value('x-user');
    if (res.statusCode >= 400) throw HttpException('HTTP ${res.statusCode}');
    return (jsonDecode(text) as Map?)?['data'] ?? {};
  }

  static String _norm(String? s) => (s ?? '')
      .replaceAll(RegExp(r'\[[^\]]*\]|\([^)]*\)|\bS\d+(-S?\d+)?\b|\bseason\s*\d+', caseSensitive: false), ' ')
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
      .trim();

  final Map<String, (DateTime, Map<String, dynamic>)> _omniCache = {};

  /// Cached 10 min (CDN links are signed and expire); one retry with a fresh guest token.
  Future<Map<String, dynamic>?> omniOptions(String title,
      {int season = 1, int episode = 1, String? year, String? kind, String? subject, String? detailPath}) async {
    final key = '$title:$season:$episode:$year:$kind:$subject';
    final hit = _omniCache[key];
    if (hit != null && DateTime.now().difference(hit.$1) < const Duration(minutes: 10)) return hit.$2;
    for (var attempt = 0; attempt < 2; attempt++) {
      final r = await _omniOptionsOnce(title,
          season: season, episode: episode, year: year, kind: kind, subject: subject, detailPath: detailPath);
      if (r != null) {
        if (_omniCache.length > 300) _omniCache.clear();
        _omniCache[key] = (DateTime.now(), r);
        return r;
      }
      _omniToken = null;
    }
    return null;
  }

  Future<Map<String, dynamic>?> _omniOptionsOnce(String title,
      {int season = 1, int episode = 1, String? year, String? kind, String? subject, String? detailPath}) async {
    try {
      if (_omniToken == null || DateTime.now().difference(_omniTokenAt) > const Duration(hours: 1)) {
        final xUser = await _omni('country-code', auth: false);
        if (xUser is String) {
          _omniToken = (jsonDecode(xUser) as Map)['token'] as String?;
          _omniTokenAt = DateTime.now();
        }
      }
      if (_omniToken == null) return null;
      final clean = title.replaceAll(RegExp(r'\(?\b(19\d\d|20\d\d)\b\)?'), '').trim();
      Map best;
      if (subject != null && detailPath != null) {
        best = {'subjectId': subject, 'detailPath': detailPath, 'title': title};
      } else {
        final items = (((await _omni('subject/search', body: {'keyword': clean.isEmpty ? title : clean, 'page': 1, 'perPage': 10}))
                    as Map)['items'] as List?) ??
            [];
        final wantType = {'movie': 1, 'series': 2}[kind];
        final target = _norm(clean);
        int score(Map it) {
          var s = 0;
          final t = _norm(it['title'] as String?);
          if (t == target) {
            s += 50;
          } else if (t.startsWith(target) || target.startsWith(t)) {
            s += 25;
          } else if (t.contains(target)) {
            s += 10;
          }
          if (wantType != null && it['subjectType'] == wantType) {
            s += 30;
          } else if (it['subjectType'] != 1 && it['subjectType'] != 2) {
            s -= 100;
          }
          if (year != null && year.length >= 4 && '${it['releaseDate'] ?? ''}'.startsWith(year.substring(0, 4))) s += 20;
          return s;
        }
        final ok = items.whereType<Map>().where((it) => score(it) > 0).toList();
        if (ok.isEmpty) return null;
        ok.sort((a, b) => score(b).compareTo(score(a)));
        best = ok.first;
      }
      final subId = '${best['subjectId']}';
      final path = '${best['detailPath'] ?? ''}';
      final seasons = <Map<String, dynamic>>[];
      final dubs = <Map<String, dynamic>>[];
      try {
        final d = await _omni('detail?detailPath=${Uri.encodeQueryComponent(path)}') as Map;
        for (final s in ((d['resource'] as Map?)?['seasons'] as List?) ?? []) {
          final maxEp = (s['maxEp'] as num?)?.toInt() ?? 1;
          seasons.add({'season': s['se'] ?? 1, 'maxEpisode': maxEp, 'episodes': [for (var i = 1; i <= maxEp; i++) i]});
        }
        for (final x in ((d['subject'] as Map?)?['dubs'] as List?) ?? []) {
          final name = '${x['lanName'] ?? x['lanCode'] ?? '?'}';
          dubs.add({
            'subjectId': '${x['subjectId']}',
            'detailPath': x['detailPath'],
            'name': name,
            'lang': x['lanCode'],
            'kind': x['original'] == true ? 'original' : (x['type'] == 1 || name.toLowerCase().endsWith(' sub') ? 'sub' : 'dub'),
            'active': '${x['subjectId']}' == subId,
          });
        }
      } catch (_) {}
      final q = Uri(queryParameters: {'id': subId, 'se': '$season', 'ep': '$episode', 'detailPath': path, 'supportCodecs[h264]': '1'}).query;
      final dl = await _omni('subject/download?$q') as Map;
      final active = dubs.where((d) => d['active'] == true).firstOrNull;
      final langTag = active == null || active['kind'] == 'original'
          ? ''
          : '_${'${active['name']}'.replaceAll(RegExp(r'\s*\b(dub|sub)$', caseSensitive: false), '').replaceAll(RegExp(r'[^A-Za-z]+'), '')}${active['kind'] == 'dub' ? 'Dub' : 'Sub'}';
      final safe = _norm('${best['title'] ?? title}').replaceAll(' ', '_');
      final epTag = kind == 'movie' || seasons.isEmpty ? '' : '_S${'$season'.padLeft(2, '0')}E${'$episode'.padLeft(2, '0')}';
      final seen = <String>{};
      final downloads = <Map<String, dynamic>>[];
      final raw = List<Map>.from((dl['downloads'] as List?) ?? [])
        ..sort((a, b) => ((b['resolution'] as num?) ?? 0).compareTo((a['resolution'] as num?) ?? 0));
      for (final d in raw) {
        final url = '${d['url'] ?? ''}';
        if (url.isNotEmpty && !seen.add(url.split('?').first)) continue; // 480p and 720p can be one file
        final bytes = int.tryParse('${d['size'] ?? 0}') ?? 0;
        final mb = bytes / (1024 * 1024);
        final res = d['resolution'];
        final filename = '${safe.isEmpty ? 'video' : safe}$epTag${langTag}_${res}P.mp4';
        downloads.add({
          'resolution': res,
          'label': '${res}P',
          'format': d['format'] ?? 'MP4',
          'size': mb < 1000 ? '${mb.toStringAsFixed(2)} MB' : '${(mb / 1024).toStringAsFixed(2)} GB',
          'rawSize': bytes,
          'url': url.isEmpty ? '' : '/api/omnisave/download?url=${Uri.encodeComponent(url)}&filename=${Uri.encodeComponent(filename)}',
          'rawUrl': url,
          'vipLocked': d['vipLocked'] ?? false,
          'filename': filename,
          'star': res == 1080,
          'audioOk': true,
        });
      }
      return {
        'status': 'success',
        'title': best['title'],
        'subjectId': subId,
        'detailPath': path,
        'season': season,
        'episode': episode,
        'seasons': seasons,
        'dubs': dubs,
        'audio': active?['name'] ?? 'Original Audio',
        'downloads': downloads,
        'captions': dl['captions'] ?? [],
      };
    } catch (_) {
      return null;
    }
  }

  /// Anime by title: Nyaa's RSS feed (English-translated releases).
  Future<List<Map<String, dynamic>>> animeTorrents(String query) => _cached('anime:${query.toLowerCase()}', _torrentTtl, () async {
        try {
          final xml = await getText('https://nyaa.si/?page=rss&c=1_2&f=0&q=${Uri.encodeQueryComponent(query)}');
          final items = RegExp(r'<item>([\s\S]*?)</item>').allMatches(xml);
          String tag(String body, String name) =>
              RegExp('<$name>([\\s\\S]*?)</$name>').firstMatch(body)?.group(1)?.replaceAll(RegExp(r'<!\[CDATA\[|\]\]>'), '').trim() ?? '';
          final out = <Map<String, dynamic>>[];
          for (final it in items.take(60)) {
            final b = it.group(1)!;
            final title = _unescape(tag(b, 'title'));
            final hash = tag(b, 'nyaa:infoHash');
            if (hash.isEmpty) continue;
            final low = title.toLowerCase();
            final seasonEpisode = RegExp(r'\bS(\d{1,2})E(\d{1,3})\b', caseSensitive: false).firstMatch(title);
            final ep = seasonEpisode?.group(2) ??
                RegExp(r'(?:\s-\s|\bE|\bEP)(\d{1,4})\b', caseSensitive: false).firstMatch(title)?.group(1);
            final magnet = _magnet(hash, title);
            out.add({
              'name': title,
              'title': title,
              'quality': low.contains('1080') ? '1080p'
                  : low.contains('720') ? '720p'
                  : RegExp(r'\b420p?\b').hasMatch(low) ? '420p'
                  : RegExp(r'\b320p?\b').hasMatch(low) ? '320p'
                  : low.contains('2160') || low.contains('4k') ? '4K' : 'Unknown',
              'size': tag(b, 'nyaa:size'),
              'seeds': int.tryParse(tag(b, 'nyaa:seeders')) ?? 0,
              'peers': int.tryParse(tag(b, 'nyaa:leechers')) ?? 0,
              'url': magnet,
              'magnet': magnet,
              'season': seasonEpisode != null ? int.parse(seasonEpisode.group(1)!) : 1,
              'episode': ep != null ? int.parse(ep) : null,
              'isDub': RegExp(r'dub|dual', caseSensitive: false).hasMatch(title),
              'audio': RegExp(r'dual[ -]?audio', caseSensitive: false).hasMatch(title)
                  ? 'Dual Audio'
                  : RegExp(r'dub', caseSensitive: false).hasMatch(title) ? 'Dubbed' : 'Subbed',
            });
          }
          return rank(out);
        } catch (_) {
          return <Map<String, dynamic>>[];
        }
      }, keep: (l) => l.isNotEmpty);

  static String _unescape(String s) =>
      s.replaceAll('&amp;', '&').replaceAll('&lt;', '<').replaceAll('&gt;', '>').replaceAll('&quot;', '"').replaceAll('&#39;', "'");
}
