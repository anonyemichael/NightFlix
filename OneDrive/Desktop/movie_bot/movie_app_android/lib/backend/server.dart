// The phone's NightFlix backend. Serves the same /api the PC backend does, on
// 127.0.0.1:8000, so the web UI inside the app works unchanged.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'direct_transfer_manager.dart';
import 'sandbox.dart';
import 'sources.dart';
import 'provider_registry.dart';
import 'provider_metadata.dart';
import 'provider_catalog_scraper.dart';
import 'cloud_seedbox_client.dart';
import 'omnisave_cloud_config.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

typedef PlayCallback = void Function(String url, String title);

const _videoExts = {'.mkv', '.mp4', '.webm', '.avi', '.m4v', '.mov', '.ts'};
// Only the bundled UI may drive the API (it is served from localhost:8080)
final _allowedOrigin = RegExp(r'^https?://(localhost|127\.0\.0\.1)(:\d+)?$');

class LocalBackend {
  static const port = 8000;
  static const origin = 'http://127.0.0.1:$port';

  final Sources sources = Sources();
  late final DirectTransferManager directTransfers;
  final Map<String, String> _cloudJobIds = {};
  static const _cloudJobIdsStorageKey = 'nightflix_cloud_job_ids_v1';
  Future<void> _cloudJobIdsWrite = Future<void>.value();

  Future<void> _restoreCloudJobIds() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_cloudJobIdsStorageKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        for (final entry in decoded.entries) {
          final localId = entry.key.toString();
          final cloudId = entry.value?.toString() ?? '';
          if (RegExp(r'^hx_[0-9a-f]+  final Set<String> _cloudSyncInFlight = {};
  final Set<String> _cloudSyncRejected = {};
  final PlayCallback onPlayNative;
  HttpServer? _server;
  Timer? _janitor;
  final Map<String, DateTime> _streamLastUsed = {}; // torrent streams being watched
  final Map<String, DateTime> _streamStartedAt = {}; // first request for startup timeout
  List<File>? _libraryCache;
  DateTime? _libraryCacheAt;
  Future<List<File>>? _libraryScan;

  LocalBackend({required this.onPlayNative}) {
    directTransfers = DirectTransferManager(onTaskChanged: _syncDirectTransfer);
  }

  Future<void> _syncDirectTransfer(Map<String, dynamic> event) async {
    final activeDirectTransfers = directTransfers.list().any((item) =>
      const {'downloading', 'connecting', 'retrying'}.contains(item['status']));
    try {
      await const MethodChannel('nightflix/sandbox').invokeMethod(
        activeDirectTransfers ? 'startDirectDownloadService' : 'stopDirectDownloadService');
    } catch (_) {
      // The foreground notification is best-effort; local transfer state remains authoritative.
    }
    if (!OmniSaveCloudConfig.isReady || Supabase.instance.client.auth.currentUser == null) return;
    final localId = event['localId']?.toString() ?? '';
    if (localId.isEmpty || _cloudSyncRejected.contains(localId) || !_cloudSyncInFlight.add(localId)) return;
    try {
      final client = CloudSeedboxClient(Supabase.instance.client);
      var cloudId = _cloudJobIds[localId];
      final rawStatus = event['status']?.toString() ?? 'queued';
      final status = switch (rawStatus) {
        'complete' => 'completed',
        'error' => 'failed',
        'paused' => 'paused',
        'cancelled' => 'cancelled',
        'downloading' || 'connecting' || 'retrying' => 'downloading',
        _ => 'queued',
      };
      if (cloudId == null && status != 'cancelled') {
        final sourceUrl = event['sourceUrl']?.toString() ?? '';
        if (sourceUrl.isEmpty) return;
        final created = await client.createJob(
          sourceUrl: sourceUrl,
          title: event['title']?.toString() ?? 'NightFlix download',
        );
        cloudId = created.id;
        _cloudJobIds[localId] = cloudId;
        await _persistCloudJobIds();
      }
      if (cloudId == null) return;
      if (status == 'cancelled') {
        await client.cancelJob(cloudId);
        _cloudJobIds.remove(localId);
        await _persistCloudJobIds();
        return;
      }
      if (status == 'queued') return;
      await client.updateProgress(
        id: cloudId,
        status: status,
        completedBytes: (event['completedBytes'] as num?)?.toInt() ?? 0,
        totalBytes: (event['totalBytes'] as num?)?.toInt() ?? 0,
        errorCode: status == 'failed' ? 'device_transfer_failed' : null,
        errorMessage: status == 'failed' ? event['error']?.toString() : null,
      );
    } on CloudSeedboxException catch (error) {
      if (error.code == 'invalid_source_url' || error.code == 'source_not_authorized') _cloudSyncRejected.add(localId);
      // A host must be explicitly allowlisted before it can sync to Supabase.
    } catch (_) {
      // Supabase sync is best-effort; local downloads continue offline.
    } finally {
      _cloudSyncInFlight.remove(localId);
    }
  }

  Future<void> start() async {
    await _restoreCloudJobIds();
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, port, shared: true);
    unawaited(() async {
      try {
        final settings = await Sandbox.settings();
        await directTransfers.restore(downloadDirectory: '${settings['downloadDir']}');
        final restoredActive = directTransfers.list().any((item) =>
          const {'downloading', 'connecting', 'retrying'}.contains(item['status']));
        if (restoredActive) {
          await const MethodChannel('nightflix/sandbox').invokeMethod('startDirectDownloadService');
        }
      } catch (_) {
        // The local API must still run if optional transfer restoration fails.
      }
    }());
    _server!.listen((req) => _handle(req).catchError((Object e) => _safeError(req, e)));
    // Streams nobody has read from in 10 minutes are dropped from the sandbox
    _janitor = Timer.periodic(const Duration(minutes: 1), (_) {
      final cutoff = DateTime.now().subtract(const Duration(minutes: 10));
      _streamLastUsed.removeWhere((_, t) => t.isBefore(cutoff));
      _streamStartedAt.removeWhere((hash, _) => !_streamLastUsed.containsKey(hash));
      Sandbox.dropIdleStreams(_streamLastUsed.keys.toSet()).catchError((_) {});
    });
  }

  Future<void> stop() async {
    _janitor?.cancel();
    await directTransfers.persist();
    await _server?.close(force: true);
  }

  // ── plumbing ──
  void _cors(HttpRequest req) {
    final o = req.headers.value('origin');
    if (o != null && _allowedOrigin.hasMatch(o)) {
      req.response.headers
        ..set('Access-Control-Allow-Origin', o)
        ..set('Access-Control-Allow-Methods', 'GET, POST, HEAD, OPTIONS')
        ..set('Access-Control-Allow-Headers', 'Content-Type, Range')
        ..set('Access-Control-Expose-Headers', 'Content-Range, Content-Length, Accept-Ranges');
    }
  }

  Future<void> _json(HttpRequest req, Object body, {int status = 200}) async {
    req.response.statusCode = status;
    req.response.headers.contentType = ContentType.json;
    req.response.write(jsonEncode(body));
    await req.response.close();
  }

  Future<void> _safeError(HttpRequest req, Object e) async {
    try {
      await _json(req, {'status': 'error', 'message': '$e'}, status: 500);
    } catch (_) {}
  }

  Future<Map<String, dynamic>> _body(HttpRequest req) async {
    final q = Map<String, dynamic>.from(req.uri.queryParameters);
    if (req.method == 'POST') {
      try {
        final raw = await utf8.decoder.bind(req).join();
        if (raw.isNotEmpty) {
          final b = jsonDecode(raw);
          if (b is Map) b.forEach((k, v) => q.putIfAbsent('$k', () => v));
        }
      } catch (_) {}
    }
    return q;
  }

  Future<void> _handle(HttpRequest req) async {
    _cors(req);
    final o = req.headers.value('origin');
    if (req.method == 'OPTIONS') {
      req.response.statusCode = (o != null && _allowedOrigin.hasMatch(o)) ? 204 : 403;
      return req.response.close();
    }
    // Writes from any other web page are refused (CORS alone doesn't stop form posts)
    if (req.method == 'POST' && o != null && o != 'null' && !_allowedOrigin.hasMatch(o)) {
      return _json(req, {'status': 'error', 'message': 'Forbidden origin'}, status: 403);
    }
    final path = req.uri.path;
    final p = await _body(req);

    if (path.startsWith('/api/stream_file/')) return _streamFile(req, Uri.decodeComponent(path.substring('/api/stream_file/'.length)));
    if (path == '/api/providers' && req.method == 'GET') {
      return _json(req, ProviderRegistry.response());
    }
    if ((path == '/api/providers/scrape' || path == '/api/providers/catalogue') && req.method == 'GET') {
      try {
        final result = await ProviderCatalogScraper.scrape(
          p['url']?.toString() ?? '',
          limit: int.tryParse('${p['limit']}') ?? 40,
        );
        return await _json(req, result);
      } on HttpException catch (error) {
        return await _json(req, {
          'status': 'error',
          'detail': {'code': 'catalogue_unavailable', 'message': error.message},
        }, status: 502);
      }
    }
    if (path == '/api/providers/metadata' && req.method == 'GET') {
      try {
        final result = await ProviderMetadataService.fetch(p['url']?.toString() ?? '');
        return await _json(req, result);
      } on ProviderMetadataException catch (error) {
        return await _json(req, {
          'status': 'error',
          'detail': {'code': error.code, 'message': error.message},
        }, status: error.statusCode);
      }
    }
    if (path == '/api/trending') {
      return _json(req, await sources.tmdbTrending(
        kind: p['kind']?.toString() ?? 'movie',
        window: p['window']?.toString() ?? 'week',
        page: int.tryParse('${p['page']}') ?? 1,
      ));
    }
    if (path.startsWith('/api/tmdb/meta/')) {
      final parts = path.split('/');
      if (parts.length >= 6) {
        final id = int.tryParse(parts[5]);
        if (id != null) return _json(req, await sources.tmdbMeta(parts[4], id));
      }
      return _json(req, {'detail': 'bad TMDB id'}, status: 400);
    }
    if (path.startsWith('/api/tmdb/season/')) {
      final parts = path.split('/');
      if (parts.length >= 6) {
        final id = int.tryParse(parts[4]), season = int.tryParse(parts[5]);
        if (id != null && season != null) return _json(req, await sources.tmdbSeason(id, season));
      }
      return _json(req, {'detail': 'bad TMDB season'}, status: 400);
    }
    if (path.startsWith('/api/anime/meta/')) {
      final rawId = path.substring('/api/anime/meta/'.length);
      final id = int.tryParse(rawId);
      if (id == null || id < 1) return _json(req, {'detail': 'bad anime id'}, status: 400);
      return _json(req, await sources.animeMeta(id));
    }
    if (path.startsWith('/api/meta/')) {
      final parts = path.split('/');
      if (parts.length >= 5 && RegExp(r'^tt\d+$').hasMatch(parts[4])) {
        return _json(req, await sources.meta(parts[3] == 'series' ? 'series' : 'movie', parts[4]));
      }
      return _json(req, {'detail': 'bad id'}, status: 400);
    }

    switch ('${req.method} $path') {
      case 'GET /api/catalog':
        final kind = p['kind'] == 'series' ? 'series' : 'movie';
        final skip = int.tryParse('${p['skip']}') ?? 0;
        final page = await sources.catalog(kind, query: p['query']?.toString(), skip: skip, genre: p['genre']?.toString());
        final metas = page.take(24).toList();
        return _json(req, {
          'metas': metas,
          'skip': skip,
          'nextSkip': skip + metas.length,
          'hasMore': metas.length == 24 && skip + metas.length < 5000,
        });
      case 'GET /api/anime/catalog':
        return _json(req, await sources.animeCatalog(
          page: int.tryParse('${p['page']}') ?? 1,
          perPage: int.tryParse('${p['perPage']}') ?? 24,
          search: p['query']?.toString(),
          season: p['season']?.toString(),
          seasonYear: int.tryParse('${p['seasonYear']}'),
          sort: p['sort']?.toString() ?? 'TRENDING_DESC',
          genre: p['genre']?.toString(),
          format: p['format']?.toString(),
          status: p['status']?.toString(),
        ));
      case 'GET /api/health':
        return _json(req, {'status': 'ok', 'platform': 'android', 'tmdbConfigured': sources.tmdbConfigured});
      case 'GET /api/searchMovie':
        return _json(req, await _searchMovie(p));
      case 'GET /api/searchAnime':
        return _json(req, {'torrents': await sources.animeTorrents('${p['query'] ?? ''}'), 'source': 'live'});
      case 'GET /api/downloads':
        return _json(req, await _downloads());
      case 'POST /api/download':
        return _json(req, await _download(p));
      case 'POST /api/cancel':
        return _json(req, await _cancel('${p['gid'] ?? ''}', p['delete_files'] != false));
      case 'POST /api/downloads/pause':
        final gid = '${p['gid']}';
        if (gid.startsWith('hx_')) { await directTransfers.pause(gid); }
        else { await Sandbox.pause(gid); }
        return _json(req, {'status': 'success'});
      case 'POST /api/downloads/resume':
      case 'POST /api/downloads/retry':
        final gid = '${p['gid']}';
        if (gid.startsWith('hx_')) { await directTransfers.resume(gid); }
        else { await Sandbox.resume(gid); }
        return _json(req, {'status': 'success'});
      case 'POST /api/downloads/pause_all':
        await Sandbox.pauseAll();
        await directTransfers.pauseAll();
        return _json(req, {'status': 'success'});
      case 'POST /api/downloads/resume_all':
        await Sandbox.resumeAll();
        await directTransfers.resumeAll();
        return _json(req, {'status': 'success'});
      case 'POST /api/downloads/clear':
        return _json(req, await _clearFinished());
      case 'POST /api/downloads/open_folder':
        await Sandbox.openDownloads();
        return _json(req, {'status': 'success'});
      case 'POST /api/open_player':
        return _json(req, await _openPlayer(p));
      case 'GET /api/settings':
        return _json(req, await Sandbox.settings());
      case 'POST /api/settings':
        final s = await Sandbox.applySettings(
          maxConcurrent: (p['maxConcurrent'] as num?)?.toInt(),
          speedLimitKBps: (p['speedLimitKBps'] as num?)?.toInt(),
          wifiOnly: p['wifiOnly'] as bool?,
        );
        return _json(req, {'status': 'success', ...s});
      case 'POST /api/settings/choose_folder':
        return _json(req, await Sandbox.chooseExportFolder());
      case 'POST /api/downloads/export':
        final gid = '${p['gid'] ?? ''}';
        File? selected;
        if (gid.startsWith('file_')) {
          for (final file in await _library()) {
            if (_fileId(file.path) == gid) { selected = file; break; }
          }
        } else if (gid.startsWith('hx_')) {
          final direct = directTransfers.item(gid);
          if (direct?['status'] == 'complete' && direct?['file_path'] != null) {
            selected = File('${direct!['file_path']}');
          }
        } else {
          final torrent = await Sandbox.status(gid);
          if (torrent['finished'] == true && torrent['path'] != null) {
            selected = File('${torrent['path']}');
          }
        }
        if (selected == null || !await selected.exists()) {
          return _json(req, {'status': 'error', 'message': 'A completed local video was not found'}, status: 404);
        }
        try {
          final requestedName = p['name']?.toString() ?? '';
          final exported = await Sandbox.exportFile(selected.path, requestedName.isEmpty ? selected.uri.pathSegments.last : requestedName);
          await _json(req, exported);
          return;
        } on PlatformException catch (e) {
          await _json(req, {'status': 'error', 'message': e.message ?? 'Export failed'}, status: 400);
          return;
        } on Exception catch (e) {
          await _json(req, {'status': 'error', 'message': e.toString()}, status: 400);
          return;
        }
      case 'POST /api/cancel_stream':
        return _json(req, await _cancelStream('${p['streamId'] ?? ''}'));
      case 'POST /api/prepare_stream':
      case 'GET /api/prepare_stream':
        return _json(req, await _prepareStream(p));
      case 'GET /api/probe':
        // The app plays through its native player, which decodes every codec
        return _json(req, {'available': false, 'native': true});
      case 'GET /api/omnisave/options':
        String? opt(String k) => (p[k] == null || '${p[k]}'.isEmpty) ? null : '${p[k]}';
        final o = await sources.omniOptions('${p['title'] ?? ''}',
            season: int.tryParse('${p['season']}') ?? 1,
            episode: int.tryParse('${p['episode']}') ?? 1,
            year: opt('year'),
            kind: opt('kind'),
            subject: opt('subject'),
            detailPath: opt('detailPath'));
        return _json(req, o ?? {'status': 'not_found', 'downloads': [], 'captions': [], 'seasons': [], 'dubs': []});
      case 'GET /api/episodeSources':
        final id = '${p['imdb_id'] ?? ''}';
        final s = int.tryParse('${p['season']}'), e = int.tryParse('${p['episode']}');
        if (!RegExp(r'^tt\d+$').hasMatch(id) || s == null || e == null) {
          return _json(req, {'detail': 'bad request'}, status: 400);
        }
        return _json(req, {'torrents': await sources.episodeTorrents(id, s, e), 'season': s, 'episode': e});
      case 'GET /api/cloud_seedbox/status':
        return _json(req, {'status': 'not_configured', 'configured': false, 'reason': 'authenticated_backend_required'});
    }
    return _json(req, {'detail': 'Not Found'}, status: 404);
  }

  // ── sources ──
  Future<Map<String, dynamic>> _searchMovie(Map<String, dynamic> p) async {
    final id = '${p['imdb_id'] ?? ''}';
    if (!RegExp(r'^tt\d+$').hasMatch(id)) return {'torrents': []};
    final kind = p['type'] == 'series' || p['type'] == 'movie' ? p['type'] as String : await sources.imdbKind(id);
    if (p['background'] == 'true' && kind == 'series') {
      // A series costs one request per episode; only fetch when the user opens it
      return {'torrents': sources.hasCached('series:$id') ? await sources.seriesTorrents(id) : [], 'source': 'skipped'};
    }
    final list = kind == 'series' ? await sources.seriesTorrents(id) : await sources.movieTorrents(id);
    return {'torrents': list, 'source': 'live'};
  }

  // ── downloads ──
  static String _fileId(String path) => 'file_${path.hashCode.toUnsigned(32).toRadixString(16)}';

  Future<List<File>> _library() async {
    final cached = _libraryCache;
    final cachedAt = _libraryCacheAt;
    if (cached != null && cachedAt != null &&
        DateTime.now().difference(cachedAt) < const Duration(seconds: 10)) {
      return cached;
    }
    final inFlight = _libraryScan;
    if (inFlight != null) return inFlight;
    final scan = _scanLibrary();
    _libraryScan = scan;
    try {
      final files = await scan;
      _libraryCache = files;
      _libraryCacheAt = DateTime.now();
      return files;
    } finally {
      _libraryScan = null;
    }
  }

  Future<List<File>> _scanLibrary() async {
    final s = await Sandbox.settings();
    final dir = Directory('${s['downloadDir']}');
    if (!await dir.exists()) return [];
    final out = <File>[];
    await for (final e in dir.list(recursive: true, followLinks: false)) {
      if (e is! File) continue;
      final lower = e.path.toLowerCase();
      if (!_videoExts.any(lower.endsWith)) continue;
      try {
        if (await e.length() < 10 * 1024 * 1024) continue;
      } catch (_) {
        continue;
      }
      out.add(e);
    }
    return out;
  }

  void _invalidateLibraryCache() {
    _libraryCache = null;
    _libraryCacheAt = null;
  }

  Map<String, dynamic> _torrentItem(Map<String, dynamic> j, int i) {
    final state = j['state'];
    final finished = j['finished'] == true;
    final speed = (j['speed'] as num?)?.toInt() ?? 0;
    final err = j['error'] as String?;
    final waitingWifi = j['sessionPaused'] == true;
    final status = err != null
        ? 'error'
        : finished
            ? 'complete'
            : (j['paused'] == true || waitingWifi)
                ? 'paused'
                : state != 'ready'
                    ? 'connecting'
                    : speed > 0
                        ? 'downloading'
                        : 'connecting';
    final total = (j['wanted'] as num?)?.toInt() ?? (j['length'] as num?)?.toInt() ?? 0;
    final done = (j['wantedDone'] as num?)?.toInt() ?? 0;
    final name = '${j['name'] ?? 'Fetching torrent info'}';
    return {
      'id': 'bt_${j['hash']}',
      'gid': j['hash'],
      'kind': 'torrent',
      'name': name,
      'folder': (j['fileCount'] as num? ?? 1) > 1 ? j['torrentName'] : null,
      'status': status,
      'pct': total > 0 ? done / total * 100 : 0,
      'totalBytes': total,
      'completedBytes': done,
      'downloadSpeed': speed,
      'uploadSpeed': j['upSpeed'] ?? 0,
      'etaSeconds': (j['eta'] as num?)?.toInt() ?? -1,
      'seeds': j['seeds'] ?? 0,
      'connections': j['peers'] ?? 0,
      'fileCount': j['fileCount'] ?? 1,
      'error': err ?? (waitingWifi ? 'Waiting for Wi-Fi (Wi-Fi only is on)' : null),
      'addedAt': ((j['addedAt'] as num?) ?? 0) / 1000,
      'file_path': j['path'],
      'stream_url': state == 'ready' ? '$origin/api/stream_file/@${j['hash']}' : null,
      'index': i,
    };
  }

  Future<Map<String, dynamic>> _downloads() async {
    final jobs = (await Sandbox.list()).where((j) => j['mode'] == 'download').toList();
    final items = <Map<String, dynamic>>[];
    final claimed = <String>{};
    for (final j in jobs) {
      items.add(_torrentItem(j, items.length));
      if (j['path'] != null) claimed.add('${j['path']}');
    }
    for (final h in await Sandbox.httpList()) {
      final st = h['status'] as int? ?? 0;
      final total = (h['total'] as num?)?.toInt() ?? 0;
      final done = (h['done'] as num?)?.toInt() ?? 0;
      // DownloadManager statuses: 1 pending, 2 running, 4 paused, 8 success, 16 failed
      if (st == 8) continue; // finished files show up in the library scan below
      items.add({
        'id': 'dm_${h['id']}', 'gid': 'dm_${h['id']}', 'kind': 'http', 'name': h['name'],
        'status': st == 16 ? 'error' : st == 4 ? 'paused' : st == 2 ? 'downloading' : 'queued',
        'pct': total > 0 ? done / total * 100 : 0, 'totalBytes': total, 'completedBytes': done,
        'downloadSpeed': 0, 'error': st == 16 ? 'Download failed (code ${h['reason']})' : null, 'index': items.length,
      });
    }
    for (final direct in directTransfers.list()) {
      items.add(direct);
      if (direct['file_path'] != null) claimed.add('${direct['file_path']}');
    }
    final lib = await _library();
    final settings = await Sandbox.settings();
    final root = '${settings['downloadDir']}';
    for (final f in lib) {
      if (claimed.contains(f.path)) continue;
      FileStat stat;
      try {
        stat = await f.stat();
      } catch (_) {
        _invalidateLibraryCache();
        continue;
      }
      final parent = f.parent.path;
      items.add({
        'id': _fileId(f.path), 'gid': _fileId(f.path), 'kind': 'file',
        'name': f.uri.pathSegments.last, 'folder': parent == root ? null : parent.split('/').last,
        'status': 'complete', 'pct': 100, 'totalBytes': stat.size, 'completedBytes': stat.size,
        'downloadSpeed': 0, 'addedAt': stat.modified.millisecondsSinceEpoch / 1000,
        'file_path': f.path, 'stream_url': '$origin/api/stream_file/${Uri.encodeComponent(f.uri.pathSegments.last)}',
        'index': items.length,
      });
    }
    final speed = items.fold<int>(0, (s, d) => s + ((d['downloadSpeed'] as num?)?.toInt() ?? 0));
    return {
      'downloads': items,
      'stats': {
        'downloadSpeed': speed,
        'active': items.where((d) => d['status'] == 'downloading' || d['status'] == 'connecting').length,
        'engineOnline': true,
        'downloadDir': root,
      },
    };
  }

  Future<Map<String, dynamic>> _download(Map<String, dynamic> p) async {
    final magnet = p['magnet'] as String?;
    if (magnet != null && magnet.startsWith('magnet:')) {
      final r = await Sandbox.add(magnet, mode: 'download', fileIdx: (p['fileIdx'] as num?)?.toInt(), name: p['name'] as String?);
      return {'status': 'success', 'gid': r['hash'], 'existing': r['existing'] == true};
    }
    final url = '${p['url'] ?? magnet ?? ''}';
    final name = p['name'] as String?;
    final target = Uri.tryParse(url);
    if (target == null || !(target.scheme == 'http' || target.scheme == 'https') || target.host.isEmpty ||
        target.host == 'localhost' || target.host == '127.0.0.1') {
      return {'status': 'error', 'message': 'A direct HTTP or HTTPS media URL is required'};
    }
    var out = (name ?? (target.pathSegments.isNotEmpty ? target.pathSegments.last : 'video.mp4'))
        .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]+'), ' ')
        .trim();
    if (!out.contains('.')) out += '.mp4';
    final settings = await Sandbox.settings();
    final result = await directTransfers.start(
      url: url, name: out, downloadDirectory: '${settings['downloadDir']}',
    );
    if (result['status'] == 'success' && p['playWhileDownloading'] == true) {
      onPlayNative(url, out);
    }
    return result;
  }

  Future<Map<String, dynamic>> _cancel(String gid, bool deleteFiles) async {
    if (gid.startsWith('hx_')) {
      await directTransfers.cancel(gid, deleteFile: deleteFiles);
    } else if (gid.startsWith('dm_')) {
      await Sandbox.httpRemove(int.parse(gid.substring(3)));
    } else if (gid.startsWith('file_')) {
      for (final f in await _library()) {
        if (_fileId(f.path) == gid) await f.delete();
      }
    } else if (gid.isNotEmpty) {
      await Sandbox.remove(gid, deleteFiles: deleteFiles);
    }
    _invalidateLibraryCache();
    return {'status': 'success', 'message': 'Deleted'};
  }

  Future<Map<String, dynamic>> _clearFinished() async {
    await directTransfers.clearFinished();
    for (final j in await Sandbox.list()) {
      if (j['mode'] == 'download' && (j['finished'] == true || j['error'] != null)) {
        await Sandbox.remove('${j['hash']}'); // files stay in the library
      }
    }
    _invalidateLibraryCache();
    return {'status': 'success'};
  }

  Future<Map<String, dynamic>> _openPlayer(Map<String, dynamic> p) async {
    final gid = '${p['gid'] ?? ''}';
    final name = '${p['name'] ?? ''}';
    String? url;
    if (gid.startsWith('hx_')) {
      final direct = directTransfers.item(gid);
      if (direct == null) return {'status': 'error', 'message': 'Download task not found'};
      if (direct['status'] == 'complete') {
        final file = File('${direct['file_path']}');
        url = file.uri.toString();
      } else {
        url = directTransfers.sourceUrl(gid);
      }
    } else if (gid.startsWith('file_')) {
      for (final f in await _library()) {
        if (_fileId(f.path) == gid) url = '$origin/api/stream_file/${Uri.encodeComponent(f.uri.pathSegments.last)}';
      }
    } else if (RegExp(r'^[a-f0-9]{40}$').hasMatch(gid)) {
      url = '$origin/api/stream_file/@$gid';
    } else if (name.isNotEmpty) {
      url = '$origin/api/stream_file/${Uri.encodeComponent(name)}';
    }
    if (url == null) return {'status': 'error', 'message': 'Video not found'};
    onPlayNative(url, name);
    return {'status': 'success'};
  }

  // ── streaming ──
  Future<Map<String, dynamic>> _prepareStream(Map<String, dynamic> p) async {
    final url = p['url'] as String?;
    final name = p['name'] as String?;
    if (url != null && (url.startsWith('http://') || url.startsWith('https://'))) {
      return {'status': 'ready', 'progress': 100, 'streamUrl': url, 'fileName': name ?? 'stream.mp4'};
    }
    // Already downloaded? Play it from disk
    if (name != null && name.isNotEmpty) {
      for (final f in await _library()) {
        if (f.uri.pathSegments.last == name) {
          final size = await f.length();
          return {
            'status': 'ready', 'progress': 100, 'bufferedBytes': size, 'totalBytes': size, 'speed': 'On device',
            'seeds': 0, 'fileName': name, 'streamUrl': '$origin/api/stream_file/${Uri.encodeComponent(name)}',
          };
        }
      }
    }
    final magnet = p['magnet'] as String?;
    if (magnet == null || !magnet.startsWith('magnet:')) return {'status': 'error', 'message': 'Missing magnet or stream URL'};
    Map<String, dynamic> add;
    try {
      add = await Sandbox.add(magnet, mode: 'stream', fileIdx: int.tryParse((p['fileIdx'] ?? '').toString()), name: name)
          .timeout(const Duration(seconds: 15));
    } on TimeoutException {
      return {'status': 'error', 'message': 'The torrent engine did not accept the source in time. Try another source.'};
    } catch (e) {
      return {'status': 'error', 'message': 'Could not add this torrent: ' + e.toString()};
    }
    final addError = add['error']?.toString();
    if (addError != null && addError.isNotEmpty) {
      return {'status': 'error', 'message': 'Torrent error: ' + addError};
    }
    final hash = (add['hash'] ?? '').toString();
    final suffix = hash.length > 41 ? hash.substring(41) : '';
    final hashPart = hash.length >= 40 ? hash.substring(0, 40) : '';
    final validHex = hashPart.length == 40 && hashPart.codeUnits.every((c) =>
        (c >= 48 && c <= 57) || (c >= 97 && c <= 102));
    final validSuffix = suffix == 'a' || int.tryParse(suffix) != null;
    if (hash.length < 42 || hash[40] != '-' || !validHex || !validSuffix) {
      return {'status': 'error', 'message': 'The torrent engine returned an invalid stream identifier.'};
    }
    _streamStartedAt.putIfAbsent(hash, () => DateTime.now());
    _streamLastUsed[hash] = DateTime.now();
    Map<String, dynamic> st;
    try {
      st = await Sandbox.status(hash).timeout(const Duration(seconds: 8));
    } on TimeoutException {
      return {'status': 'buffering', 'progress': 0, 'bufferedBytes': 0, 'totalBytes': 0,
        'speed': 'Connecting...', 'seeds': 0, 'streamId': hash, 'message': 'Connecting to torrent peers...'};
    } catch (e) {
      return {'status': 'error', 'message': 'Could not read torrent status: ' + e.toString()};
    }
    final peers = (st['peers'] as num?)?.toInt() ?? 0;
    final speed = (st['speed'] as num?)?.toInt() ?? 0;
    final speedStr = speed > 0 ? _fmt(speed) + '/s' : 'Connecting...';
    final torrentError = st['error']?.toString();
    if (torrentError != null && torrentError.isNotEmpty) {
      return {'status': 'error', 'streamId': hash, 'message': 'Torrent failed: ' + torrentError};
    }
    if (st['state'] == 'unknown') {
      return {'status': 'error', 'message': 'The torrent session lost this stream. Select the source again.'};
    }
    final startedAt = _streamStartedAt[hash] ?? DateTime.now();
    if (DateTime.now().difference(startedAt) > const Duration(seconds: 90)) {
      return {'status': 'error', 'streamId': hash, 'message': 'The torrent did not become playable within 90 seconds. Try another source.'};
    }
    if (st['state'] != 'ready') {
      final metadata = st['state'] == 'metadata';
      final message = metadata ? 'Reading torrent metadata' : 'Connecting to torrent peers';
      return {'status': 'buffering', 'progress': 0, 'bufferedBytes': 0, 'totalBytes': 0, 'speed': speedStr, 'seeds': peers,
        'streamId': hash, 'message': message + ' - ' + peers.toString() + ' peers'};
    }
    final total = (st['length'] as num?)?.toInt() ?? 0;
    final done = (st['downloaded'] as num?)?.toInt() ?? 0;
    final base = {'bufferedBytes': done, 'totalBytes': total, 'speed': speedStr, 'seeds': peers, 'fileName': st['name']};
    if (st['headReady'] == true) {
      return {...base, 'status': 'ready', 'progress': total > 0 ? done / total * 100 : 0,
        'streamUrl': '$origin/api/stream_file/@$hash', 'downloadUrl': null};
    }
    if (DateTime.now().difference(startedAt) > const Duration(seconds: 90)) {
      return {'status': 'error', 'streamId': hash, 'message': 'The source did not deliver enough initial video data within 90 seconds. Try another source.'};
    }
    final headPct = (done / (1 * 1024 * 1024) * 100).clamp(0, 99).round();
    return {...base, 'status': 'buffering', 'progress': headPct, 'streamId': hash, 'message': 'Buffering stream: ${_fmt(done)} • $peers peers'};
  }

  Future<Map<String, dynamic>> _cancelStream(String id) async {
    if (id.length < 42 || id[40] != '-') {
      return {'status': 'error', 'message': 'Invalid stream identifier'};
    }
    try {
      await Sandbox.remove(id, deleteFiles: false);
      _streamLastUsed.remove(id);
      _streamStartedAt.remove(id);
      return {'status': 'success'};
    } catch (e) {
      return {'status': 'error', 'message': 'Could not cancel stream: ' + e.toString()};
    }
  }

  Future<void> _streamFile(HttpRequest req, String name) async {
    String? path;
    int? length;
    String? hash;
    if (name.startsWith('@')) {
      hash = name.substring(1).split('/').first;
      final st = await Sandbox.status(hash);
      if (st['state'] != 'ready') {
        req.response.statusCode = st['error'] != null ? HttpStatus.badGateway : HttpStatus.serviceUnavailable;
        req.response.headers.set(HttpHeaders.retryAfterHeader, '2');
        return req.response.close();
      }
      path = st['path'] as String?;
      length = (st['length'] as num?)?.toInt();
      if (st['mode'] == 'stream') _streamLastUsed[hash] = DateTime.now();
      if (st['finished'] == true) hash = null; // complete: plain file serving
    } else {
      final base = name.split('/').last; // no paths: library files are matched by name only
      for (final f in await _library()) {
        if (f.uri.pathSegments.last == base) {
          path = f.path;
          length = await f.length();
          break;
        }
      }
    }
    if (path == null || length == null) {
      req.response.statusCode = 404;
      return req.response.close();
    }

    var start = 0, end = length - 1, status = 200;
    final range = req.headers.value('range');
    final m = range == null ? null : RegExp(r'bytes=(\d*)-(\d*)').firstMatch(range);
    if (m != null) {
      if (m.group(1)!.isNotEmpty) {
        start = int.parse(m.group(1)!);
        if (m.group(2)!.isNotEmpty) end = int.parse(m.group(2)!).clamp(0, length - 1);
      } else if (m.group(2)!.isNotEmpty) {
        start = (length - int.parse(m.group(2)!)).clamp(0, length - 1);
      }
      if (start >= length || start > end) {
        req.response.statusCode = 416;
        req.response.headers.set('Content-Range', 'bytes */$length');
        return req.response.close();
      }
      status = 206;
      req.response.headers.set('Content-Range', 'bytes $start-$end/$length');
    }
    final ext = path.toLowerCase().split('.').last;
    req.response.statusCode = status;
    req.response.headers
      ..set('Accept-Ranges', 'bytes')
      ..set('Content-Type', {'mkv': 'video/x-matroska', 'webm': 'video/webm', 'avi': 'video/x-msvideo', 'ts': 'video/mp2t'}[ext] ?? 'video/mp4')
      ..contentLength = end - start + 1;
    if (req.method == 'HEAD') return req.response.close();

    final raf = await File(path).open();
    try {
      var pos = start;
      const chunk = 512 * 1024;
      while (pos <= end) {
        final n = (end - pos + 1) < chunk ? end - pos + 1 : chunk;
        if (hash != null) {
          // Torrent still downloading: wait for these pieces (they're bumped to the front)
          var waited = 0;
          while (!await Sandbox.ensureRange(hash, pos, pos + n - 1)) {
            if (waited > 120000) throw TimeoutException('pieces did not arrive');
            await Future.delayed(const Duration(milliseconds: 300));
            waited += 300;
            _streamLastUsed[hash] = DateTime.now();
          }
        }
        await raf.setPosition(pos);
        final data = await raf.read(n);
        if (data.isEmpty) break;
        req.response.add(data);
        await req.response.flush();
        pos += data.length;
      }
    } catch (_) {
      // Player closed or seeked away; nothing to report
    } finally {
      await raf.close();
      try {
        await req.response.close();
      } catch (_) {}
    }
  }

  static String _fmt(int b) {
    if (b >= 1 << 30) return '${(b / (1 << 30)).toStringAsFixed(2)} GB';
    if (b >= 1 << 20) return '${(b / (1 << 20)).toStringAsFixed(1)} MB';
    if (b >= 1 << 10) return '${(b / (1 << 10)).toStringAsFixed(0)} KB';
    return '$b B';
  }
}
).hasMatch(localId) &&
              RegExp(r'^[0-9a-fA-F-]{36}  final Set<String> _cloudSyncInFlight = {};
  final Set<String> _cloudSyncRejected = {};
  final PlayCallback onPlayNative;
  HttpServer? _server;
  Timer? _janitor;
  final Map<String, DateTime> _streamLastUsed = {}; // torrent streams being watched
  final Map<String, DateTime> _streamStartedAt = {}; // first request for startup timeout
  List<File>? _libraryCache;
  DateTime? _libraryCacheAt;
  Future<List<File>>? _libraryScan;

  LocalBackend({required this.onPlayNative}) {
    directTransfers = DirectTransferManager(onTaskChanged: _syncDirectTransfer);
  }

  Future<void> _syncDirectTransfer(Map<String, dynamic> event) async {
    if (!OmniSaveCloudConfig.isReady || Supabase.instance.client.auth.currentUser == null) return;
    final localId = event['localId']?.toString() ?? '';
    if (localId.isEmpty || _cloudSyncRejected.contains(localId) || !_cloudSyncInFlight.add(localId)) return;
    try {
      final client = CloudSeedboxClient(Supabase.instance.client);
      var cloudId = _cloudJobIds[localId];
      final rawStatus = event['status']?.toString() ?? 'queued';
      final status = switch (rawStatus) {
        'complete' => 'completed',
        'error' => 'failed',
        'paused' => 'paused',
        'cancelled' => 'cancelled',
        'downloading' || 'connecting' || 'retrying' => 'downloading',
        _ => 'queued',
      };
      if (cloudId == null && status != 'cancelled') {
        final sourceUrl = event['sourceUrl']?.toString() ?? '';
        if (sourceUrl.isEmpty) return;
        final created = await client.createJob(
          sourceUrl: sourceUrl,
          title: event['title']?.toString() ?? 'NightFlix download',
        );
        cloudId = created.id;
        _cloudJobIds[localId] = cloudId;
      }
      if (cloudId == null) return;
      if (status == 'cancelled') {
        await client.cancelJob(cloudId);
        _cloudJobIds.remove(localId);
        return;
      }
      if (status == 'queued') return;
      await client.updateProgress(
        id: cloudId,
        status: status,
        completedBytes: (event['completedBytes'] as num?)?.toInt() ?? 0,
        totalBytes: (event['totalBytes'] as num?)?.toInt() ?? 0,
        errorCode: status == 'failed' ? 'device_transfer_failed' : null,
        errorMessage: status == 'failed' ? event['error']?.toString() : null,
      );
    } on CloudSeedboxException catch (error) {
      if (error.code == 'source_not_authorized') _cloudSyncRejected.add(localId);
      // A host must be explicitly allowlisted before it can sync to Supabase.
    } catch (_) {
      // Supabase sync is best-effort; local downloads continue offline.
    } finally {
      _cloudSyncInFlight.remove(localId);
    }
  }

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, port, shared: true);
    unawaited(() async {
      try {
        final settings = await Sandbox.settings();
        await directTransfers.restore(downloadDirectory: '${settings['downloadDir']}');
      } catch (_) {
        // The local API must still run if optional transfer restoration fails.
      }
    }());
    _server!.listen((req) => _handle(req).catchError((Object e) => _safeError(req, e)));
    // Streams nobody has read from in 10 minutes are dropped from the sandbox
    _janitor = Timer.periodic(const Duration(minutes: 1), (_) {
      final cutoff = DateTime.now().subtract(const Duration(minutes: 10));
      _streamLastUsed.removeWhere((_, t) => t.isBefore(cutoff));
      _streamStartedAt.removeWhere((hash, _) => !_streamLastUsed.containsKey(hash));
      Sandbox.dropIdleStreams(_streamLastUsed.keys.toSet()).catchError((_) {});
    });
  }

  Future<void> stop() async {
    _janitor?.cancel();
    await directTransfers.persist();
    await _server?.close(force: true);
  }

  // ── plumbing ──
  void _cors(HttpRequest req) {
    final o = req.headers.value('origin');
    if (o != null && _allowedOrigin.hasMatch(o)) {
      req.response.headers
        ..set('Access-Control-Allow-Origin', o)
        ..set('Access-Control-Allow-Methods', 'GET, POST, HEAD, OPTIONS')
        ..set('Access-Control-Allow-Headers', 'Content-Type, Range')
        ..set('Access-Control-Expose-Headers', 'Content-Range, Content-Length, Accept-Ranges');
    }
  }

  Future<void> _json(HttpRequest req, Object body, {int status = 200}) async {
    req.response.statusCode = status;
    req.response.headers.contentType = ContentType.json;
    req.response.write(jsonEncode(body));
    await req.response.close();
  }

  Future<void> _safeError(HttpRequest req, Object e) async {
    try {
      await _json(req, {'status': 'error', 'message': '$e'}, status: 500);
    } catch (_) {}
  }

  Future<Map<String, dynamic>> _body(HttpRequest req) async {
    final q = Map<String, dynamic>.from(req.uri.queryParameters);
    if (req.method == 'POST') {
      try {
        final raw = await utf8.decoder.bind(req).join();
        if (raw.isNotEmpty) {
          final b = jsonDecode(raw);
          if (b is Map) b.forEach((k, v) => q.putIfAbsent('$k', () => v));
        }
      } catch (_) {}
    }
    return q;
  }

  Future<void> _handle(HttpRequest req) async {
    _cors(req);
    final o = req.headers.value('origin');
    if (req.method == 'OPTIONS') {
      req.response.statusCode = (o != null && _allowedOrigin.hasMatch(o)) ? 204 : 403;
      return req.response.close();
    }
    // Writes from any other web page are refused (CORS alone doesn't stop form posts)
    if (req.method == 'POST' && o != null && o != 'null' && !_allowedOrigin.hasMatch(o)) {
      return _json(req, {'status': 'error', 'message': 'Forbidden origin'}, status: 403);
    }
    final path = req.uri.path;
    final p = await _body(req);

    if (path.startsWith('/api/stream_file/')) return _streamFile(req, Uri.decodeComponent(path.substring('/api/stream_file/'.length)));
    if (path == '/api/providers' && req.method == 'GET') {
      return _json(req, ProviderRegistry.response());
    }
    if ((path == '/api/providers/scrape' || path == '/api/providers/catalogue') && req.method == 'GET') {
      try {
        final result = await ProviderCatalogScraper.scrape(
          p['url']?.toString() ?? '',
          limit: int.tryParse('${p['limit']}') ?? 40,
        );
        return await _json(req, result);
      } on HttpException catch (error) {
        return await _json(req, {
          'status': 'error',
          'detail': {'code': 'catalogue_unavailable', 'message': error.message},
        }, status: 502);
      }
    }
    if (path == '/api/providers/metadata' && req.method == 'GET') {
      try {
        final result = await ProviderMetadataService.fetch(p['url']?.toString() ?? '');
        return await _json(req, result);
      } on ProviderMetadataException catch (error) {
        return await _json(req, {
          'status': 'error',
          'detail': {'code': error.code, 'message': error.message},
        }, status: error.statusCode);
      }
    }
    if (path == '/api/trending') {
      return _json(req, await sources.tmdbTrending(
        kind: p['kind']?.toString() ?? 'movie',
        window: p['window']?.toString() ?? 'week',
        page: int.tryParse('${p['page']}') ?? 1,
      ));
    }
    if (path.startsWith('/api/tmdb/meta/')) {
      final parts = path.split('/');
      if (parts.length >= 6) {
        final id = int.tryParse(parts[5]);
        if (id != null) return _json(req, await sources.tmdbMeta(parts[4], id));
      }
      return _json(req, {'detail': 'bad TMDB id'}, status: 400);
    }
    if (path.startsWith('/api/tmdb/season/')) {
      final parts = path.split('/');
      if (parts.length >= 6) {
        final id = int.tryParse(parts[4]), season = int.tryParse(parts[5]);
        if (id != null && season != null) return _json(req, await sources.tmdbSeason(id, season));
      }
      return _json(req, {'detail': 'bad TMDB season'}, status: 400);
    }
    if (path.startsWith('/api/anime/meta/')) {
      final rawId = path.substring('/api/anime/meta/'.length);
      final id = int.tryParse(rawId);
      if (id == null || id < 1) return _json(req, {'detail': 'bad anime id'}, status: 400);
      return _json(req, await sources.animeMeta(id));
    }
    if (path.startsWith('/api/meta/')) {
      final parts = path.split('/');
      if (parts.length >= 5 && RegExp(r'^tt\d+$').hasMatch(parts[4])) {
        return _json(req, await sources.meta(parts[3] == 'series' ? 'series' : 'movie', parts[4]));
      }
      return _json(req, {'detail': 'bad id'}, status: 400);
    }

    switch ('${req.method} $path') {
      case 'GET /api/catalog':
        final kind = p['kind'] == 'series' ? 'series' : 'movie';
        final skip = int.tryParse('${p['skip']}') ?? 0;
        final page = await sources.catalog(kind, query: p['query']?.toString(), skip: skip, genre: p['genre']?.toString());
        final metas = page.take(24).toList();
        return _json(req, {
          'metas': metas,
          'skip': skip,
          'nextSkip': skip + metas.length,
          'hasMore': metas.length == 24 && skip + metas.length < 5000,
        });
      case 'GET /api/anime/catalog':
        return _json(req, await sources.animeCatalog(
          page: int.tryParse('${p['page']}') ?? 1,
          perPage: int.tryParse('${p['perPage']}') ?? 24,
          search: p['query']?.toString(),
          season: p['season']?.toString(),
          seasonYear: int.tryParse('${p['seasonYear']}'),
          sort: p['sort']?.toString() ?? 'TRENDING_DESC',
          genre: p['genre']?.toString(),
          format: p['format']?.toString(),
          status: p['status']?.toString(),
        ));
      case 'GET /api/health':
        return _json(req, {'status': 'ok', 'platform': 'android', 'tmdbConfigured': sources.tmdbConfigured});
      case 'GET /api/searchMovie':
        return _json(req, await _searchMovie(p));
      case 'GET /api/searchAnime':
        return _json(req, {'torrents': await sources.animeTorrents('${p['query'] ?? ''}'), 'source': 'live'});
      case 'GET /api/downloads':
        return _json(req, await _downloads());
      case 'POST /api/download':
        return _json(req, await _download(p));
      case 'POST /api/cancel':
        return _json(req, await _cancel('${p['gid'] ?? ''}', p['delete_files'] != false));
      case 'POST /api/downloads/pause':
        final gid = '${p['gid']}';
        if (gid.startsWith('hx_')) { await directTransfers.pause(gid); }
        else { await Sandbox.pause(gid); }
        return _json(req, {'status': 'success'});
      case 'POST /api/downloads/resume':
      case 'POST /api/downloads/retry':
        final gid = '${p['gid']}';
        if (gid.startsWith('hx_')) { await directTransfers.resume(gid); }
        else { await Sandbox.resume(gid); }
        return _json(req, {'status': 'success'});
      case 'POST /api/downloads/pause_all':
        await Sandbox.pauseAll();
        await directTransfers.pauseAll();
        return _json(req, {'status': 'success'});
      case 'POST /api/downloads/resume_all':
        await Sandbox.resumeAll();
        await directTransfers.resumeAll();
        return _json(req, {'status': 'success'});
      case 'POST /api/downloads/clear':
        return _json(req, await _clearFinished());
      case 'POST /api/downloads/open_folder':
        await Sandbox.openDownloads();
        return _json(req, {'status': 'success'});
      case 'POST /api/open_player':
        return _json(req, await _openPlayer(p));
      case 'GET /api/settings':
        return _json(req, await Sandbox.settings());
      case 'POST /api/settings':
        final s = await Sandbox.applySettings(
          maxConcurrent: (p['maxConcurrent'] as num?)?.toInt(),
          speedLimitKBps: (p['speedLimitKBps'] as num?)?.toInt(),
          wifiOnly: p['wifiOnly'] as bool?,
        );
        return _json(req, {'status': 'success', ...s});
      case 'POST /api/settings/choose_folder':
        return _json(req, await Sandbox.chooseExportFolder());
      case 'POST /api/downloads/export':
        final gid = '${p['gid'] ?? ''}';
        File? selected;
        if (gid.startsWith('file_')) {
          for (final file in await _library()) {
            if (_fileId(file.path) == gid) { selected = file; break; }
          }
        } else if (gid.startsWith('hx_')) {
          final direct = directTransfers.item(gid);
          if (direct?['status'] == 'complete' && direct?['file_path'] != null) {
            selected = File('${direct!['file_path']}');
          }
        } else {
          final torrent = await Sandbox.status(gid);
          if (torrent['finished'] == true && torrent['path'] != null) {
            selected = File('${torrent['path']}');
          }
        }
        if (selected == null || !await selected.exists()) {
          return _json(req, {'status': 'error', 'message': 'A completed local video was not found'}, status: 404);
        }
        try {
          final requestedName = p['name']?.toString() ?? '';
          final exported = await Sandbox.exportFile(selected.path, requestedName.isEmpty ? selected.uri.pathSegments.last : requestedName);
          await _json(req, exported);
          return;
        } on PlatformException catch (e) {
          await _json(req, {'status': 'error', 'message': e.message ?? 'Export failed'}, status: 400);
          return;
        } on Exception catch (e) {
          await _json(req, {'status': 'error', 'message': e.toString()}, status: 400);
          return;
        }
      case 'POST /api/cancel_stream':
        return _json(req, await _cancelStream('${p['streamId'] ?? ''}'));
      case 'POST /api/prepare_stream':
      case 'GET /api/prepare_stream':
        return _json(req, await _prepareStream(p));
      case 'GET /api/probe':
        // The app plays through its native player, which decodes every codec
        return _json(req, {'available': false, 'native': true});
      case 'GET /api/omnisave/options':
        String? opt(String k) => (p[k] == null || '${p[k]}'.isEmpty) ? null : '${p[k]}';
        final o = await sources.omniOptions('${p['title'] ?? ''}',
            season: int.tryParse('${p['season']}') ?? 1,
            episode: int.tryParse('${p['episode']}') ?? 1,
            year: opt('year'),
            kind: opt('kind'),
            subject: opt('subject'),
            detailPath: opt('detailPath'));
        return _json(req, o ?? {'status': 'not_found', 'downloads': [], 'captions': [], 'seasons': [], 'dubs': []});
      case 'GET /api/episodeSources':
        final id = '${p['imdb_id'] ?? ''}';
        final s = int.tryParse('${p['season']}'), e = int.tryParse('${p['episode']}');
        if (!RegExp(r'^tt\d+$').hasMatch(id) || s == null || e == null) {
          return _json(req, {'detail': 'bad request'}, status: 400);
        }
        return _json(req, {'torrents': await sources.episodeTorrents(id, s, e), 'season': s, 'episode': e});
      case 'GET /api/cloud_seedbox/status':
        return _json(req, {'status': 'not_configured', 'configured': false, 'reason': 'authenticated_backend_required'});
    }
    return _json(req, {'detail': 'Not Found'}, status: 404);
  }

  // ── sources ──
  Future<Map<String, dynamic>> _searchMovie(Map<String, dynamic> p) async {
    final id = '${p['imdb_id'] ?? ''}';
    if (!RegExp(r'^tt\d+$').hasMatch(id)) return {'torrents': []};
    final kind = p['type'] == 'series' || p['type'] == 'movie' ? p['type'] as String : await sources.imdbKind(id);
    if (p['background'] == 'true' && kind == 'series') {
      // A series costs one request per episode; only fetch when the user opens it
      return {'torrents': sources.hasCached('series:$id') ? await sources.seriesTorrents(id) : [], 'source': 'skipped'};
    }
    final list = kind == 'series' ? await sources.seriesTorrents(id) : await sources.movieTorrents(id);
    return {'torrents': list, 'source': 'live'};
  }

  // ── downloads ──
  static String _fileId(String path) => 'file_${path.hashCode.toUnsigned(32).toRadixString(16)}';

  Future<List<File>> _library() async {
    final cached = _libraryCache;
    final cachedAt = _libraryCacheAt;
    if (cached != null && cachedAt != null &&
        DateTime.now().difference(cachedAt) < const Duration(seconds: 10)) {
      return cached;
    }
    final inFlight = _libraryScan;
    if (inFlight != null) return inFlight;
    final scan = _scanLibrary();
    _libraryScan = scan;
    try {
      final files = await scan;
      _libraryCache = files;
      _libraryCacheAt = DateTime.now();
      return files;
    } finally {
      _libraryScan = null;
    }
  }

  Future<List<File>> _scanLibrary() async {
    final s = await Sandbox.settings();
    final dir = Directory('${s['downloadDir']}');
    if (!await dir.exists()) return [];
    final out = <File>[];
    await for (final e in dir.list(recursive: true, followLinks: false)) {
      if (e is! File) continue;
      final lower = e.path.toLowerCase();
      if (!_videoExts.any(lower.endsWith)) continue;
      try {
        if (await e.length() < 10 * 1024 * 1024) continue;
      } catch (_) {
        continue;
      }
      out.add(e);
    }
    return out;
  }

  void _invalidateLibraryCache() {
    _libraryCache = null;
    _libraryCacheAt = null;
  }

  Map<String, dynamic> _torrentItem(Map<String, dynamic> j, int i) {
    final state = j['state'];
    final finished = j['finished'] == true;
    final speed = (j['speed'] as num?)?.toInt() ?? 0;
    final err = j['error'] as String?;
    final waitingWifi = j['sessionPaused'] == true;
    final status = err != null
        ? 'error'
        : finished
            ? 'complete'
            : (j['paused'] == true || waitingWifi)
                ? 'paused'
                : state != 'ready'
                    ? 'connecting'
                    : speed > 0
                        ? 'downloading'
                        : 'connecting';
    final total = (j['wanted'] as num?)?.toInt() ?? (j['length'] as num?)?.toInt() ?? 0;
    final done = (j['wantedDone'] as num?)?.toInt() ?? 0;
    final name = '${j['name'] ?? 'Fetching torrent info'}';
    return {
      'id': 'bt_${j['hash']}',
      'gid': j['hash'],
      'kind': 'torrent',
      'name': name,
      'folder': (j['fileCount'] as num? ?? 1) > 1 ? j['torrentName'] : null,
      'status': status,
      'pct': total > 0 ? done / total * 100 : 0,
      'totalBytes': total,
      'completedBytes': done,
      'downloadSpeed': speed,
      'uploadSpeed': j['upSpeed'] ?? 0,
      'etaSeconds': (j['eta'] as num?)?.toInt() ?? -1,
      'seeds': j['seeds'] ?? 0,
      'connections': j['peers'] ?? 0,
      'fileCount': j['fileCount'] ?? 1,
      'error': err ?? (waitingWifi ? 'Waiting for Wi-Fi (Wi-Fi only is on)' : null),
      'addedAt': ((j['addedAt'] as num?) ?? 0) / 1000,
      'file_path': j['path'],
      'stream_url': state == 'ready' ? '$origin/api/stream_file/@${j['hash']}' : null,
      'index': i,
    };
  }

  Future<Map<String, dynamic>> _downloads() async {
    final jobs = (await Sandbox.list()).where((j) => j['mode'] == 'download').toList();
    final items = <Map<String, dynamic>>[];
    final claimed = <String>{};
    for (final j in jobs) {
      items.add(_torrentItem(j, items.length));
      if (j['path'] != null) claimed.add('${j['path']}');
    }
    for (final h in await Sandbox.httpList()) {
      final st = h['status'] as int? ?? 0;
      final total = (h['total'] as num?)?.toInt() ?? 0;
      final done = (h['done'] as num?)?.toInt() ?? 0;
      // DownloadManager statuses: 1 pending, 2 running, 4 paused, 8 success, 16 failed
      if (st == 8) continue; // finished files show up in the library scan below
      items.add({
        'id': 'dm_${h['id']}', 'gid': 'dm_${h['id']}', 'kind': 'http', 'name': h['name'],
        'status': st == 16 ? 'error' : st == 4 ? 'paused' : st == 2 ? 'downloading' : 'queued',
        'pct': total > 0 ? done / total * 100 : 0, 'totalBytes': total, 'completedBytes': done,
        'downloadSpeed': 0, 'error': st == 16 ? 'Download failed (code ${h['reason']})' : null, 'index': items.length,
      });
    }
    for (final direct in directTransfers.list()) {
      items.add(direct);
      if (direct['file_path'] != null) claimed.add('${direct['file_path']}');
    }
    final lib = await _library();
    final settings = await Sandbox.settings();
    final root = '${settings['downloadDir']}';
    for (final f in lib) {
      if (claimed.contains(f.path)) continue;
      FileStat stat;
      try {
        stat = await f.stat();
      } catch (_) {
        _invalidateLibraryCache();
        continue;
      }
      final parent = f.parent.path;
      items.add({
        'id': _fileId(f.path), 'gid': _fileId(f.path), 'kind': 'file',
        'name': f.uri.pathSegments.last, 'folder': parent == root ? null : parent.split('/').last,
        'status': 'complete', 'pct': 100, 'totalBytes': stat.size, 'completedBytes': stat.size,
        'downloadSpeed': 0, 'addedAt': stat.modified.millisecondsSinceEpoch / 1000,
        'file_path': f.path, 'stream_url': '$origin/api/stream_file/${Uri.encodeComponent(f.uri.pathSegments.last)}',
        'index': items.length,
      });
    }
    final speed = items.fold<int>(0, (s, d) => s + ((d['downloadSpeed'] as num?)?.toInt() ?? 0));
    return {
      'downloads': items,
      'stats': {
        'downloadSpeed': speed,
        'active': items.where((d) => d['status'] == 'downloading' || d['status'] == 'connecting').length,
        'engineOnline': true,
        'downloadDir': root,
      },
    };
  }

  Future<Map<String, dynamic>> _download(Map<String, dynamic> p) async {
    final magnet = p['magnet'] as String?;
    if (magnet != null && magnet.startsWith('magnet:')) {
      final r = await Sandbox.add(magnet, mode: 'download', fileIdx: (p['fileIdx'] as num?)?.toInt(), name: p['name'] as String?);
      return {'status': 'success', 'gid': r['hash'], 'existing': r['existing'] == true};
    }
    final url = '${p['url'] ?? magnet ?? ''}';
    final name = p['name'] as String?;
    final target = Uri.tryParse(url);
    if (target == null || !(target.scheme == 'http' || target.scheme == 'https') || target.host.isEmpty ||
        target.host == 'localhost' || target.host == '127.0.0.1') {
      return {'status': 'error', 'message': 'A direct HTTP or HTTPS media URL is required'};
    }
    var out = (name ?? (target.pathSegments.isNotEmpty ? target.pathSegments.last : 'video.mp4'))
        .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]+'), ' ')
        .trim();
    if (!out.contains('.')) out += '.mp4';
    final settings = await Sandbox.settings();
    final result = await directTransfers.start(
      url: url, name: out, downloadDirectory: '${settings['downloadDir']}',
    );
    if (result['status'] == 'success' && p['playWhileDownloading'] == true) {
      onPlayNative(url, out);
    }
    return result;
  }

  Future<Map<String, dynamic>> _cancel(String gid, bool deleteFiles) async {
    if (gid.startsWith('hx_')) {
      await directTransfers.cancel(gid, deleteFile: deleteFiles);
    } else if (gid.startsWith('dm_')) {
      await Sandbox.httpRemove(int.parse(gid.substring(3)));
    } else if (gid.startsWith('file_')) {
      for (final f in await _library()) {
        if (_fileId(f.path) == gid) await f.delete();
      }
    } else if (gid.isNotEmpty) {
      await Sandbox.remove(gid, deleteFiles: deleteFiles);
    }
    _invalidateLibraryCache();
    return {'status': 'success', 'message': 'Deleted'};
  }

  Future<Map<String, dynamic>> _clearFinished() async {
    await directTransfers.clearFinished();
    for (final j in await Sandbox.list()) {
      if (j['mode'] == 'download' && (j['finished'] == true || j['error'] != null)) {
        await Sandbox.remove('${j['hash']}'); // files stay in the library
      }
    }
    _invalidateLibraryCache();
    return {'status': 'success'};
  }

  Future<Map<String, dynamic>> _openPlayer(Map<String, dynamic> p) async {
    final gid = '${p['gid'] ?? ''}';
    final name = '${p['name'] ?? ''}';
    String? url;
    if (gid.startsWith('hx_')) {
      final direct = directTransfers.item(gid);
      if (direct == null) return {'status': 'error', 'message': 'Download task not found'};
      if (direct['status'] == 'complete') {
        final file = File('${direct['file_path']}');
        url = file.uri.toString();
      } else {
        url = directTransfers.sourceUrl(gid);
      }
    } else if (gid.startsWith('file_')) {
      for (final f in await _library()) {
        if (_fileId(f.path) == gid) url = '$origin/api/stream_file/${Uri.encodeComponent(f.uri.pathSegments.last)}';
      }
    } else if (RegExp(r'^[a-f0-9]{40}$').hasMatch(gid)) {
      url = '$origin/api/stream_file/@$gid';
    } else if (name.isNotEmpty) {
      url = '$origin/api/stream_file/${Uri.encodeComponent(name)}';
    }
    if (url == null) return {'status': 'error', 'message': 'Video not found'};
    onPlayNative(url, name);
    return {'status': 'success'};
  }

  // ── streaming ──
  Future<Map<String, dynamic>> _prepareStream(Map<String, dynamic> p) async {
    final url = p['url'] as String?;
    final name = p['name'] as String?;
    if (url != null && (url.startsWith('http://') || url.startsWith('https://'))) {
      return {'status': 'ready', 'progress': 100, 'streamUrl': url, 'fileName': name ?? 'stream.mp4'};
    }
    // Already downloaded? Play it from disk
    if (name != null && name.isNotEmpty) {
      for (final f in await _library()) {
        if (f.uri.pathSegments.last == name) {
          final size = await f.length();
          return {
            'status': 'ready', 'progress': 100, 'bufferedBytes': size, 'totalBytes': size, 'speed': 'On device',
            'seeds': 0, 'fileName': name, 'streamUrl': '$origin/api/stream_file/${Uri.encodeComponent(name)}',
          };
        }
      }
    }
    final magnet = p['magnet'] as String?;
    if (magnet == null || !magnet.startsWith('magnet:')) return {'status': 'error', 'message': 'Missing magnet or stream URL'};
    Map<String, dynamic> add;
    try {
      add = await Sandbox.add(magnet, mode: 'stream', fileIdx: int.tryParse((p['fileIdx'] ?? '').toString()), name: name)
          .timeout(const Duration(seconds: 15));
    } on TimeoutException {
      return {'status': 'error', 'message': 'The torrent engine did not accept the source in time. Try another source.'};
    } catch (e) {
      return {'status': 'error', 'message': 'Could not add this torrent: ' + e.toString()};
    }
    final addError = add['error']?.toString();
    if (addError != null && addError.isNotEmpty) {
      return {'status': 'error', 'message': 'Torrent error: ' + addError};
    }
    final hash = (add['hash'] ?? '').toString();
    final suffix = hash.length > 41 ? hash.substring(41) : '';
    final hashPart = hash.length >= 40 ? hash.substring(0, 40) : '';
    final validHex = hashPart.length == 40 && hashPart.codeUnits.every((c) =>
        (c >= 48 && c <= 57) || (c >= 97 && c <= 102));
    final validSuffix = suffix == 'a' || int.tryParse(suffix) != null;
    if (hash.length < 42 || hash[40] != '-' || !validHex || !validSuffix) {
      return {'status': 'error', 'message': 'The torrent engine returned an invalid stream identifier.'};
    }
    _streamStartedAt.putIfAbsent(hash, () => DateTime.now());
    _streamLastUsed[hash] = DateTime.now();
    Map<String, dynamic> st;
    try {
      st = await Sandbox.status(hash).timeout(const Duration(seconds: 8));
    } on TimeoutException {
      return {'status': 'buffering', 'progress': 0, 'bufferedBytes': 0, 'totalBytes': 0,
        'speed': 'Connecting...', 'seeds': 0, 'streamId': hash, 'message': 'Connecting to torrent peers...'};
    } catch (e) {
      return {'status': 'error', 'message': 'Could not read torrent status: ' + e.toString()};
    }
    final peers = (st['peers'] as num?)?.toInt() ?? 0;
    final speed = (st['speed'] as num?)?.toInt() ?? 0;
    final speedStr = speed > 0 ? _fmt(speed) + '/s' : 'Connecting...';
    final torrentError = st['error']?.toString();
    if (torrentError != null && torrentError.isNotEmpty) {
      return {'status': 'error', 'streamId': hash, 'message': 'Torrent failed: ' + torrentError};
    }
    if (st['state'] == 'unknown') {
      return {'status': 'error', 'message': 'The torrent session lost this stream. Select the source again.'};
    }
    final startedAt = _streamStartedAt[hash] ?? DateTime.now();
    if (DateTime.now().difference(startedAt) > const Duration(seconds: 90)) {
      return {'status': 'error', 'streamId': hash, 'message': 'The torrent did not become playable within 90 seconds. Try another source.'};
    }
    if (st['state'] != 'ready') {
      final metadata = st['state'] == 'metadata';
      final message = metadata ? 'Reading torrent metadata' : 'Connecting to torrent peers';
      return {'status': 'buffering', 'progress': 0, 'bufferedBytes': 0, 'totalBytes': 0, 'speed': speedStr, 'seeds': peers,
        'streamId': hash, 'message': message + ' - ' + peers.toString() + ' peers'};
    }
    final total = (st['length'] as num?)?.toInt() ?? 0;
    final done = (st['downloaded'] as num?)?.toInt() ?? 0;
    final base = {'bufferedBytes': done, 'totalBytes': total, 'speed': speedStr, 'seeds': peers, 'fileName': st['name']};
    if (st['headReady'] == true) {
      return {...base, 'status': 'ready', 'progress': total > 0 ? done / total * 100 : 0,
        'streamUrl': '$origin/api/stream_file/@$hash', 'downloadUrl': null};
    }
    if (DateTime.now().difference(startedAt) > const Duration(seconds: 90)) {
      return {'status': 'error', 'streamId': hash, 'message': 'The source did not deliver enough initial video data within 90 seconds. Try another source.'};
    }
    final headPct = (done / (1 * 1024 * 1024) * 100).clamp(0, 99).round();
    return {...base, 'status': 'buffering', 'progress': headPct, 'streamId': hash, 'message': 'Buffering stream: ${_fmt(done)} • $peers peers'};
  }

  Future<Map<String, dynamic>> _cancelStream(String id) async {
    if (id.length < 42 || id[40] != '-') {
      return {'status': 'error', 'message': 'Invalid stream identifier'};
    }
    try {
      await Sandbox.remove(id, deleteFiles: false);
      _streamLastUsed.remove(id);
      _streamStartedAt.remove(id);
      return {'status': 'success'};
    } catch (e) {
      return {'status': 'error', 'message': 'Could not cancel stream: ' + e.toString()};
    }
  }

  Future<void> _streamFile(HttpRequest req, String name) async {
    String? path;
    int? length;
    String? hash;
    if (name.startsWith('@')) {
      hash = name.substring(1).split('/').first;
      final st = await Sandbox.status(hash);
      if (st['state'] != 'ready') {
        req.response.statusCode = st['error'] != null ? HttpStatus.badGateway : HttpStatus.serviceUnavailable;
        req.response.headers.set(HttpHeaders.retryAfterHeader, '2');
        return req.response.close();
      }
      path = st['path'] as String?;
      length = (st['length'] as num?)?.toInt();
      if (st['mode'] == 'stream') _streamLastUsed[hash] = DateTime.now();
      if (st['finished'] == true) hash = null; // complete: plain file serving
    } else {
      final base = name.split('/').last; // no paths: library files are matched by name only
      for (final f in await _library()) {
        if (f.uri.pathSegments.last == base) {
          path = f.path;
          length = await f.length();
          break;
        }
      }
    }
    if (path == null || length == null) {
      req.response.statusCode = 404;
      return req.response.close();
    }

    var start = 0, end = length - 1, status = 200;
    final range = req.headers.value('range');
    final m = range == null ? null : RegExp(r'bytes=(\d*)-(\d*)').firstMatch(range);
    if (m != null) {
      if (m.group(1)!.isNotEmpty) {
        start = int.parse(m.group(1)!);
        if (m.group(2)!.isNotEmpty) end = int.parse(m.group(2)!).clamp(0, length - 1);
      } else if (m.group(2)!.isNotEmpty) {
        start = (length - int.parse(m.group(2)!)).clamp(0, length - 1);
      }
      if (start >= length || start > end) {
        req.response.statusCode = 416;
        req.response.headers.set('Content-Range', 'bytes */$length');
        return req.response.close();
      }
      status = 206;
      req.response.headers.set('Content-Range', 'bytes $start-$end/$length');
    }
    final ext = path.toLowerCase().split('.').last;
    req.response.statusCode = status;
    req.response.headers
      ..set('Accept-Ranges', 'bytes')
      ..set('Content-Type', {'mkv': 'video/x-matroska', 'webm': 'video/webm', 'avi': 'video/x-msvideo', 'ts': 'video/mp2t'}[ext] ?? 'video/mp4')
      ..contentLength = end - start + 1;
    if (req.method == 'HEAD') return req.response.close();

    final raf = await File(path).open();
    try {
      var pos = start;
      const chunk = 512 * 1024;
      while (pos <= end) {
        final n = (end - pos + 1) < chunk ? end - pos + 1 : chunk;
        if (hash != null) {
          // Torrent still downloading: wait for these pieces (they're bumped to the front)
          var waited = 0;
          while (!await Sandbox.ensureRange(hash, pos, pos + n - 1)) {
            if (waited > 120000) throw TimeoutException('pieces did not arrive');
            await Future.delayed(const Duration(milliseconds: 300));
            waited += 300;
            _streamLastUsed[hash] = DateTime.now();
          }
        }
        await raf.setPosition(pos);
        final data = await raf.read(n);
        if (data.isEmpty) break;
        req.response.add(data);
        await req.response.flush();
        pos += data.length;
      }
    } catch (_) {
      // Player closed or seeked away; nothing to report
    } finally {
      await raf.close();
      try {
        await req.response.close();
      } catch (_) {}
    }
  }

  static String _fmt(int b) {
    if (b >= 1 << 30) return '${(b / (1 << 30)).toStringAsFixed(2)} GB';
    if (b >= 1 << 20) return '${(b / (1 << 20)).toStringAsFixed(1)} MB';
    if (b >= 1 << 10) return '${(b / (1 << 10)).toStringAsFixed(0)} KB';
    return '$b B';
  }
}
).hasMatch(cloudId)) {
            _cloudJobIds[localId] = cloudId;
          }
        }
      }
    } catch (_) {
      // A corrupt optional cloud index must not prevent local downloads.
    }
  }

  Future<void> _persistCloudJobIds() {
    _cloudJobIdsWrite = _cloudJobIdsWrite.then((_) async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_cloudJobIdsStorageKey, jsonEncode(_cloudJobIds));
      } catch (_) {
        // Cloud history persistence is best-effort and never blocks transfers.
      }
    });
    return _cloudJobIdsWrite;
  }
  final Set<String> _cloudSyncInFlight = {};
  final Set<String> _cloudSyncRejected = {};
  final PlayCallback onPlayNative;
  HttpServer? _server;
  Timer? _janitor;
  final Map<String, DateTime> _streamLastUsed = {}; // torrent streams being watched
  final Map<String, DateTime> _streamStartedAt = {}; // first request for startup timeout
  List<File>? _libraryCache;
  DateTime? _libraryCacheAt;
  Future<List<File>>? _libraryScan;

  LocalBackend({required this.onPlayNative}) {
    directTransfers = DirectTransferManager(onTaskChanged: _syncDirectTransfer);
  }

  Future<void> _syncDirectTransfer(Map<String, dynamic> event) async {
    if (!OmniSaveCloudConfig.isReady || Supabase.instance.client.auth.currentUser == null) return;
    final localId = event['localId']?.toString() ?? '';
    if (localId.isEmpty || _cloudSyncRejected.contains(localId) || !_cloudSyncInFlight.add(localId)) return;
    try {
      final client = CloudSeedboxClient(Supabase.instance.client);
      var cloudId = _cloudJobIds[localId];
      final rawStatus = event['status']?.toString() ?? 'queued';
      final status = switch (rawStatus) {
        'complete' => 'completed',
        'error' => 'failed',
        'paused' => 'paused',
        'cancelled' => 'cancelled',
        'downloading' || 'connecting' || 'retrying' => 'downloading',
        _ => 'queued',
      };
      if (cloudId == null && status != 'cancelled') {
        final sourceUrl = event['sourceUrl']?.toString() ?? '';
        if (sourceUrl.isEmpty) return;
        final created = await client.createJob(
          sourceUrl: sourceUrl,
          title: event['title']?.toString() ?? 'NightFlix download',
        );
        cloudId = created.id;
        _cloudJobIds[localId] = cloudId;
      }
      if (cloudId == null) return;
      if (status == 'cancelled') {
        await client.cancelJob(cloudId);
        _cloudJobIds.remove(localId);
        return;
      }
      if (status == 'queued') return;
      await client.updateProgress(
        id: cloudId,
        status: status,
        completedBytes: (event['completedBytes'] as num?)?.toInt() ?? 0,
        totalBytes: (event['totalBytes'] as num?)?.toInt() ?? 0,
        errorCode: status == 'failed' ? 'device_transfer_failed' : null,
        errorMessage: status == 'failed' ? event['error']?.toString() : null,
      );
    } on CloudSeedboxException catch (error) {
      if (error.code == 'source_not_authorized') _cloudSyncRejected.add(localId);
      // A host must be explicitly allowlisted before it can sync to Supabase.
    } catch (_) {
      // Supabase sync is best-effort; local downloads continue offline.
    } finally {
      _cloudSyncInFlight.remove(localId);
    }
  }

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, port, shared: true);
    unawaited(() async {
      try {
        final settings = await Sandbox.settings();
        await directTransfers.restore(downloadDirectory: '${settings['downloadDir']}');
      } catch (_) {
        // The local API must still run if optional transfer restoration fails.
      }
    }());
    _server!.listen((req) => _handle(req).catchError((Object e) => _safeError(req, e)));
    // Streams nobody has read from in 10 minutes are dropped from the sandbox
    _janitor = Timer.periodic(const Duration(minutes: 1), (_) {
      final cutoff = DateTime.now().subtract(const Duration(minutes: 10));
      _streamLastUsed.removeWhere((_, t) => t.isBefore(cutoff));
      _streamStartedAt.removeWhere((hash, _) => !_streamLastUsed.containsKey(hash));
      Sandbox.dropIdleStreams(_streamLastUsed.keys.toSet()).catchError((_) {});
    });
  }

  Future<void> stop() async {
    _janitor?.cancel();
    await directTransfers.persist();
    await _server?.close(force: true);
  }

  // ── plumbing ──
  void _cors(HttpRequest req) {
    final o = req.headers.value('origin');
    if (o != null && _allowedOrigin.hasMatch(o)) {
      req.response.headers
        ..set('Access-Control-Allow-Origin', o)
        ..set('Access-Control-Allow-Methods', 'GET, POST, HEAD, OPTIONS')
        ..set('Access-Control-Allow-Headers', 'Content-Type, Range')
        ..set('Access-Control-Expose-Headers', 'Content-Range, Content-Length, Accept-Ranges');
    }
  }

  Future<void> _json(HttpRequest req, Object body, {int status = 200}) async {
    req.response.statusCode = status;
    req.response.headers.contentType = ContentType.json;
    req.response.write(jsonEncode(body));
    await req.response.close();
  }

  Future<void> _safeError(HttpRequest req, Object e) async {
    try {
      await _json(req, {'status': 'error', 'message': '$e'}, status: 500);
    } catch (_) {}
  }

  Future<Map<String, dynamic>> _body(HttpRequest req) async {
    final q = Map<String, dynamic>.from(req.uri.queryParameters);
    if (req.method == 'POST') {
      try {
        final raw = await utf8.decoder.bind(req).join();
        if (raw.isNotEmpty) {
          final b = jsonDecode(raw);
          if (b is Map) b.forEach((k, v) => q.putIfAbsent('$k', () => v));
        }
      } catch (_) {}
    }
    return q;
  }

  Future<void> _handle(HttpRequest req) async {
    _cors(req);
    final o = req.headers.value('origin');
    if (req.method == 'OPTIONS') {
      req.response.statusCode = (o != null && _allowedOrigin.hasMatch(o)) ? 204 : 403;
      return req.response.close();
    }
    // Writes from any other web page are refused (CORS alone doesn't stop form posts)
    if (req.method == 'POST' && o != null && o != 'null' && !_allowedOrigin.hasMatch(o)) {
      return _json(req, {'status': 'error', 'message': 'Forbidden origin'}, status: 403);
    }
    final path = req.uri.path;
    final p = await _body(req);

    if (path.startsWith('/api/stream_file/')) return _streamFile(req, Uri.decodeComponent(path.substring('/api/stream_file/'.length)));
    if (path == '/api/providers' && req.method == 'GET') {
      return _json(req, ProviderRegistry.response());
    }
    if ((path == '/api/providers/scrape' || path == '/api/providers/catalogue') && req.method == 'GET') {
      try {
        final result = await ProviderCatalogScraper.scrape(
          p['url']?.toString() ?? '',
          limit: int.tryParse('${p['limit']}') ?? 40,
        );
        return await _json(req, result);
      } on HttpException catch (error) {
        return await _json(req, {
          'status': 'error',
          'detail': {'code': 'catalogue_unavailable', 'message': error.message},
        }, status: 502);
      }
    }
    if (path == '/api/providers/metadata' && req.method == 'GET') {
      try {
        final result = await ProviderMetadataService.fetch(p['url']?.toString() ?? '');
        return await _json(req, result);
      } on ProviderMetadataException catch (error) {
        return await _json(req, {
          'status': 'error',
          'detail': {'code': error.code, 'message': error.message},
        }, status: error.statusCode);
      }
    }
    if (path == '/api/trending') {
      return _json(req, await sources.tmdbTrending(
        kind: p['kind']?.toString() ?? 'movie',
        window: p['window']?.toString() ?? 'week',
        page: int.tryParse('${p['page']}') ?? 1,
      ));
    }
    if (path.startsWith('/api/tmdb/meta/')) {
      final parts = path.split('/');
      if (parts.length >= 6) {
        final id = int.tryParse(parts[5]);
        if (id != null) return _json(req, await sources.tmdbMeta(parts[4], id));
      }
      return _json(req, {'detail': 'bad TMDB id'}, status: 400);
    }
    if (path.startsWith('/api/tmdb/season/')) {
      final parts = path.split('/');
      if (parts.length >= 6) {
        final id = int.tryParse(parts[4]), season = int.tryParse(parts[5]);
        if (id != null && season != null) return _json(req, await sources.tmdbSeason(id, season));
      }
      return _json(req, {'detail': 'bad TMDB season'}, status: 400);
    }
    if (path.startsWith('/api/anime/meta/')) {
      final rawId = path.substring('/api/anime/meta/'.length);
      final id = int.tryParse(rawId);
      if (id == null || id < 1) return _json(req, {'detail': 'bad anime id'}, status: 400);
      return _json(req, await sources.animeMeta(id));
    }
    if (path.startsWith('/api/meta/')) {
      final parts = path.split('/');
      if (parts.length >= 5 && RegExp(r'^tt\d+$').hasMatch(parts[4])) {
        return _json(req, await sources.meta(parts[3] == 'series' ? 'series' : 'movie', parts[4]));
      }
      return _json(req, {'detail': 'bad id'}, status: 400);
    }

    switch ('${req.method} $path') {
      case 'GET /api/catalog':
        final kind = p['kind'] == 'series' ? 'series' : 'movie';
        final skip = int.tryParse('${p['skip']}') ?? 0;
        final page = await sources.catalog(kind, query: p['query']?.toString(), skip: skip, genre: p['genre']?.toString());
        final metas = page.take(24).toList();
        return _json(req, {
          'metas': metas,
          'skip': skip,
          'nextSkip': skip + metas.length,
          'hasMore': metas.length == 24 && skip + metas.length < 5000,
        });
      case 'GET /api/anime/catalog':
        return _json(req, await sources.animeCatalog(
          page: int.tryParse('${p['page']}') ?? 1,
          perPage: int.tryParse('${p['perPage']}') ?? 24,
          search: p['query']?.toString(),
          season: p['season']?.toString(),
          seasonYear: int.tryParse('${p['seasonYear']}'),
          sort: p['sort']?.toString() ?? 'TRENDING_DESC',
          genre: p['genre']?.toString(),
          format: p['format']?.toString(),
          status: p['status']?.toString(),
        ));
      case 'GET /api/health':
        return _json(req, {'status': 'ok', 'platform': 'android', 'tmdbConfigured': sources.tmdbConfigured});
      case 'GET /api/searchMovie':
        return _json(req, await _searchMovie(p));
      case 'GET /api/searchAnime':
        return _json(req, {'torrents': await sources.animeTorrents('${p['query'] ?? ''}'), 'source': 'live'});
      case 'GET /api/downloads':
        return _json(req, await _downloads());
      case 'POST /api/download':
        return _json(req, await _download(p));
      case 'POST /api/cancel':
        return _json(req, await _cancel('${p['gid'] ?? ''}', p['delete_files'] != false));
      case 'POST /api/downloads/pause':
        final gid = '${p['gid']}';
        if (gid.startsWith('hx_')) { await directTransfers.pause(gid); }
        else { await Sandbox.pause(gid); }
        return _json(req, {'status': 'success'});
      case 'POST /api/downloads/resume':
      case 'POST /api/downloads/retry':
        final gid = '${p['gid']}';
        if (gid.startsWith('hx_')) { await directTransfers.resume(gid); }
        else { await Sandbox.resume(gid); }
        return _json(req, {'status': 'success'});
      case 'POST /api/downloads/pause_all':
        await Sandbox.pauseAll();
        await directTransfers.pauseAll();
        return _json(req, {'status': 'success'});
      case 'POST /api/downloads/resume_all':
        await Sandbox.resumeAll();
        await directTransfers.resumeAll();
        return _json(req, {'status': 'success'});
      case 'POST /api/downloads/clear':
        return _json(req, await _clearFinished());
      case 'POST /api/downloads/open_folder':
        await Sandbox.openDownloads();
        return _json(req, {'status': 'success'});
      case 'POST /api/open_player':
        return _json(req, await _openPlayer(p));
      case 'GET /api/settings':
        return _json(req, await Sandbox.settings());
      case 'POST /api/settings':
        final s = await Sandbox.applySettings(
          maxConcurrent: (p['maxConcurrent'] as num?)?.toInt(),
          speedLimitKBps: (p['speedLimitKBps'] as num?)?.toInt(),
          wifiOnly: p['wifiOnly'] as bool?,
        );
        return _json(req, {'status': 'success', ...s});
      case 'POST /api/settings/choose_folder':
        return _json(req, await Sandbox.chooseExportFolder());
      case 'POST /api/downloads/export':
        final gid = '${p['gid'] ?? ''}';
        File? selected;
        if (gid.startsWith('file_')) {
          for (final file in await _library()) {
            if (_fileId(file.path) == gid) { selected = file; break; }
          }
        } else if (gid.startsWith('hx_')) {
          final direct = directTransfers.item(gid);
          if (direct?['status'] == 'complete' && direct?['file_path'] != null) {
            selected = File('${direct!['file_path']}');
          }
        } else {
          final torrent = await Sandbox.status(gid);
          if (torrent['finished'] == true && torrent['path'] != null) {
            selected = File('${torrent['path']}');
          }
        }
        if (selected == null || !await selected.exists()) {
          return _json(req, {'status': 'error', 'message': 'A completed local video was not found'}, status: 404);
        }
        try {
          final requestedName = p['name']?.toString() ?? '';
          final exported = await Sandbox.exportFile(selected.path, requestedName.isEmpty ? selected.uri.pathSegments.last : requestedName);
          await _json(req, exported);
          return;
        } on PlatformException catch (e) {
          await _json(req, {'status': 'error', 'message': e.message ?? 'Export failed'}, status: 400);
          return;
        } on Exception catch (e) {
          await _json(req, {'status': 'error', 'message': e.toString()}, status: 400);
          return;
        }
      case 'POST /api/cancel_stream':
        return _json(req, await _cancelStream('${p['streamId'] ?? ''}'));
      case 'POST /api/prepare_stream':
      case 'GET /api/prepare_stream':
        return _json(req, await _prepareStream(p));
      case 'GET /api/probe':
        // The app plays through its native player, which decodes every codec
        return _json(req, {'available': false, 'native': true});
      case 'GET /api/omnisave/options':
        String? opt(String k) => (p[k] == null || '${p[k]}'.isEmpty) ? null : '${p[k]}';
        final o = await sources.omniOptions('${p['title'] ?? ''}',
            season: int.tryParse('${p['season']}') ?? 1,
            episode: int.tryParse('${p['episode']}') ?? 1,
            year: opt('year'),
            kind: opt('kind'),
            subject: opt('subject'),
            detailPath: opt('detailPath'));
        return _json(req, o ?? {'status': 'not_found', 'downloads': [], 'captions': [], 'seasons': [], 'dubs': []});
      case 'GET /api/episodeSources':
        final id = '${p['imdb_id'] ?? ''}';
        final s = int.tryParse('${p['season']}'), e = int.tryParse('${p['episode']}');
        if (!RegExp(r'^tt\d+$').hasMatch(id) || s == null || e == null) {
          return _json(req, {'detail': 'bad request'}, status: 400);
        }
        return _json(req, {'torrents': await sources.episodeTorrents(id, s, e), 'season': s, 'episode': e});
      case 'GET /api/cloud_seedbox/status':
        return _json(req, {'status': 'not_configured', 'configured': false, 'reason': 'authenticated_backend_required'});
    }
    return _json(req, {'detail': 'Not Found'}, status: 404);
  }

  // ── sources ──
  Future<Map<String, dynamic>> _searchMovie(Map<String, dynamic> p) async {
    final id = '${p['imdb_id'] ?? ''}';
    if (!RegExp(r'^tt\d+$').hasMatch(id)) return {'torrents': []};
    final kind = p['type'] == 'series' || p['type'] == 'movie' ? p['type'] as String : await sources.imdbKind(id);
    if (p['background'] == 'true' && kind == 'series') {
      // A series costs one request per episode; only fetch when the user opens it
      return {'torrents': sources.hasCached('series:$id') ? await sources.seriesTorrents(id) : [], 'source': 'skipped'};
    }
    final list = kind == 'series' ? await sources.seriesTorrents(id) : await sources.movieTorrents(id);
    return {'torrents': list, 'source': 'live'};
  }

  // ── downloads ──
  static String _fileId(String path) => 'file_${path.hashCode.toUnsigned(32).toRadixString(16)}';

  Future<List<File>> _library() async {
    final cached = _libraryCache;
    final cachedAt = _libraryCacheAt;
    if (cached != null && cachedAt != null &&
        DateTime.now().difference(cachedAt) < const Duration(seconds: 10)) {
      return cached;
    }
    final inFlight = _libraryScan;
    if (inFlight != null) return inFlight;
    final scan = _scanLibrary();
    _libraryScan = scan;
    try {
      final files = await scan;
      _libraryCache = files;
      _libraryCacheAt = DateTime.now();
      return files;
    } finally {
      _libraryScan = null;
    }
  }

  Future<List<File>> _scanLibrary() async {
    final s = await Sandbox.settings();
    final dir = Directory('${s['downloadDir']}');
    if (!await dir.exists()) return [];
    final out = <File>[];
    await for (final e in dir.list(recursive: true, followLinks: false)) {
      if (e is! File) continue;
      final lower = e.path.toLowerCase();
      if (!_videoExts.any(lower.endsWith)) continue;
      try {
        if (await e.length() < 10 * 1024 * 1024) continue;
      } catch (_) {
        continue;
      }
      out.add(e);
    }
    return out;
  }

  void _invalidateLibraryCache() {
    _libraryCache = null;
    _libraryCacheAt = null;
  }

  Map<String, dynamic> _torrentItem(Map<String, dynamic> j, int i) {
    final state = j['state'];
    final finished = j['finished'] == true;
    final speed = (j['speed'] as num?)?.toInt() ?? 0;
    final err = j['error'] as String?;
    final waitingWifi = j['sessionPaused'] == true;
    final status = err != null
        ? 'error'
        : finished
            ? 'complete'
            : (j['paused'] == true || waitingWifi)
                ? 'paused'
                : state != 'ready'
                    ? 'connecting'
                    : speed > 0
                        ? 'downloading'
                        : 'connecting';
    final total = (j['wanted'] as num?)?.toInt() ?? (j['length'] as num?)?.toInt() ?? 0;
    final done = (j['wantedDone'] as num?)?.toInt() ?? 0;
    final name = '${j['name'] ?? 'Fetching torrent info'}';
    return {
      'id': 'bt_${j['hash']}',
      'gid': j['hash'],
      'kind': 'torrent',
      'name': name,
      'folder': (j['fileCount'] as num? ?? 1) > 1 ? j['torrentName'] : null,
      'status': status,
      'pct': total > 0 ? done / total * 100 : 0,
      'totalBytes': total,
      'completedBytes': done,
      'downloadSpeed': speed,
      'uploadSpeed': j['upSpeed'] ?? 0,
      'etaSeconds': (j['eta'] as num?)?.toInt() ?? -1,
      'seeds': j['seeds'] ?? 0,
      'connections': j['peers'] ?? 0,
      'fileCount': j['fileCount'] ?? 1,
      'error': err ?? (waitingWifi ? 'Waiting for Wi-Fi (Wi-Fi only is on)' : null),
      'addedAt': ((j['addedAt'] as num?) ?? 0) / 1000,
      'file_path': j['path'],
      'stream_url': state == 'ready' ? '$origin/api/stream_file/@${j['hash']}' : null,
      'index': i,
    };
  }

  Future<Map<String, dynamic>> _downloads() async {
    final jobs = (await Sandbox.list()).where((j) => j['mode'] == 'download').toList();
    final items = <Map<String, dynamic>>[];
    final claimed = <String>{};
    for (final j in jobs) {
      items.add(_torrentItem(j, items.length));
      if (j['path'] != null) claimed.add('${j['path']}');
    }
    for (final h in await Sandbox.httpList()) {
      final st = h['status'] as int? ?? 0;
      final total = (h['total'] as num?)?.toInt() ?? 0;
      final done = (h['done'] as num?)?.toInt() ?? 0;
      // DownloadManager statuses: 1 pending, 2 running, 4 paused, 8 success, 16 failed
      if (st == 8) continue; // finished files show up in the library scan below
      items.add({
        'id': 'dm_${h['id']}', 'gid': 'dm_${h['id']}', 'kind': 'http', 'name': h['name'],
        'status': st == 16 ? 'error' : st == 4 ? 'paused' : st == 2 ? 'downloading' : 'queued',
        'pct': total > 0 ? done / total * 100 : 0, 'totalBytes': total, 'completedBytes': done,
        'downloadSpeed': 0, 'error': st == 16 ? 'Download failed (code ${h['reason']})' : null, 'index': items.length,
      });
    }
    for (final direct in directTransfers.list()) {
      items.add(direct);
      if (direct['file_path'] != null) claimed.add('${direct['file_path']}');
    }
    final lib = await _library();
    final settings = await Sandbox.settings();
    final root = '${settings['downloadDir']}';
    for (final f in lib) {
      if (claimed.contains(f.path)) continue;
      FileStat stat;
      try {
        stat = await f.stat();
      } catch (_) {
        _invalidateLibraryCache();
        continue;
      }
      final parent = f.parent.path;
      items.add({
        'id': _fileId(f.path), 'gid': _fileId(f.path), 'kind': 'file',
        'name': f.uri.pathSegments.last, 'folder': parent == root ? null : parent.split('/').last,
        'status': 'complete', 'pct': 100, 'totalBytes': stat.size, 'completedBytes': stat.size,
        'downloadSpeed': 0, 'addedAt': stat.modified.millisecondsSinceEpoch / 1000,
        'file_path': f.path, 'stream_url': '$origin/api/stream_file/${Uri.encodeComponent(f.uri.pathSegments.last)}',
        'index': items.length,
      });
    }
    final speed = items.fold<int>(0, (s, d) => s + ((d['downloadSpeed'] as num?)?.toInt() ?? 0));
    return {
      'downloads': items,
      'stats': {
        'downloadSpeed': speed,
        'active': items.where((d) => d['status'] == 'downloading' || d['status'] == 'connecting').length,
        'engineOnline': true,
        'downloadDir': root,
      },
    };
  }

  Future<Map<String, dynamic>> _download(Map<String, dynamic> p) async {
    final magnet = p['magnet'] as String?;
    if (magnet != null && magnet.startsWith('magnet:')) {
      final r = await Sandbox.add(magnet, mode: 'download', fileIdx: (p['fileIdx'] as num?)?.toInt(), name: p['name'] as String?);
      return {'status': 'success', 'gid': r['hash'], 'existing': r['existing'] == true};
    }
    final url = '${p['url'] ?? magnet ?? ''}';
    final name = p['name'] as String?;
    final target = Uri.tryParse(url);
    if (target == null || !(target.scheme == 'http' || target.scheme == 'https') || target.host.isEmpty ||
        target.host == 'localhost' || target.host == '127.0.0.1') {
      return {'status': 'error', 'message': 'A direct HTTP or HTTPS media URL is required'};
    }
    var out = (name ?? (target.pathSegments.isNotEmpty ? target.pathSegments.last : 'video.mp4'))
        .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]+'), ' ')
        .trim();
    if (!out.contains('.')) out += '.mp4';
    final settings = await Sandbox.settings();
    final result = await directTransfers.start(
      url: url, name: out, downloadDirectory: '${settings['downloadDir']}',
    );
    if (result['status'] == 'success' && p['playWhileDownloading'] == true) {
      onPlayNative(url, out);
    }
    return result;
  }

  Future<Map<String, dynamic>> _cancel(String gid, bool deleteFiles) async {
    if (gid.startsWith('hx_')) {
      await directTransfers.cancel(gid, deleteFile: deleteFiles);
    } else if (gid.startsWith('dm_')) {
      await Sandbox.httpRemove(int.parse(gid.substring(3)));
    } else if (gid.startsWith('file_')) {
      for (final f in await _library()) {
        if (_fileId(f.path) == gid) await f.delete();
      }
    } else if (gid.isNotEmpty) {
      await Sandbox.remove(gid, deleteFiles: deleteFiles);
    }
    _invalidateLibraryCache();
    return {'status': 'success', 'message': 'Deleted'};
  }

  Future<Map<String, dynamic>> _clearFinished() async {
    await directTransfers.clearFinished();
    for (final j in await Sandbox.list()) {
      if (j['mode'] == 'download' && (j['finished'] == true || j['error'] != null)) {
        await Sandbox.remove('${j['hash']}'); // files stay in the library
      }
    }
    _invalidateLibraryCache();
    return {'status': 'success'};
  }

  Future<Map<String, dynamic>> _openPlayer(Map<String, dynamic> p) async {
    final gid = '${p['gid'] ?? ''}';
    final name = '${p['name'] ?? ''}';
    String? url;
    if (gid.startsWith('hx_')) {
      final direct = directTransfers.item(gid);
      if (direct == null) return {'status': 'error', 'message': 'Download task not found'};
      if (direct['status'] == 'complete') {
        final file = File('${direct['file_path']}');
        url = file.uri.toString();
      } else {
        url = directTransfers.sourceUrl(gid);
      }
    } else if (gid.startsWith('file_')) {
      for (final f in await _library()) {
        if (_fileId(f.path) == gid) url = '$origin/api/stream_file/${Uri.encodeComponent(f.uri.pathSegments.last)}';
      }
    } else if (RegExp(r'^[a-f0-9]{40}$').hasMatch(gid)) {
      url = '$origin/api/stream_file/@$gid';
    } else if (name.isNotEmpty) {
      url = '$origin/api/stream_file/${Uri.encodeComponent(name)}';
    }
    if (url == null) return {'status': 'error', 'message': 'Video not found'};
    onPlayNative(url, name);
    return {'status': 'success'};
  }

  // ── streaming ──
  Future<Map<String, dynamic>> _prepareStream(Map<String, dynamic> p) async {
    final url = p['url'] as String?;
    final name = p['name'] as String?;
    if (url != null && (url.startsWith('http://') || url.startsWith('https://'))) {
      return {'status': 'ready', 'progress': 100, 'streamUrl': url, 'fileName': name ?? 'stream.mp4'};
    }
    // Already downloaded? Play it from disk
    if (name != null && name.isNotEmpty) {
      for (final f in await _library()) {
        if (f.uri.pathSegments.last == name) {
          final size = await f.length();
          return {
            'status': 'ready', 'progress': 100, 'bufferedBytes': size, 'totalBytes': size, 'speed': 'On device',
            'seeds': 0, 'fileName': name, 'streamUrl': '$origin/api/stream_file/${Uri.encodeComponent(name)}',
          };
        }
      }
    }
    final magnet = p['magnet'] as String?;
    if (magnet == null || !magnet.startsWith('magnet:')) return {'status': 'error', 'message': 'Missing magnet or stream URL'};
    Map<String, dynamic> add;
    try {
      add = await Sandbox.add(magnet, mode: 'stream', fileIdx: int.tryParse((p['fileIdx'] ?? '').toString()), name: name)
          .timeout(const Duration(seconds: 15));
    } on TimeoutException {
      return {'status': 'error', 'message': 'The torrent engine did not accept the source in time. Try another source.'};
    } catch (e) {
      return {'status': 'error', 'message': 'Could not add this torrent: ' + e.toString()};
    }
    final addError = add['error']?.toString();
    if (addError != null && addError.isNotEmpty) {
      return {'status': 'error', 'message': 'Torrent error: ' + addError};
    }
    final hash = (add['hash'] ?? '').toString();
    final suffix = hash.length > 41 ? hash.substring(41) : '';
    final hashPart = hash.length >= 40 ? hash.substring(0, 40) : '';
    final validHex = hashPart.length == 40 && hashPart.codeUnits.every((c) =>
        (c >= 48 && c <= 57) || (c >= 97 && c <= 102));
    final validSuffix = suffix == 'a' || int.tryParse(suffix) != null;
    if (hash.length < 42 || hash[40] != '-' || !validHex || !validSuffix) {
      return {'status': 'error', 'message': 'The torrent engine returned an invalid stream identifier.'};
    }
    _streamStartedAt.putIfAbsent(hash, () => DateTime.now());
    _streamLastUsed[hash] = DateTime.now();
    Map<String, dynamic> st;
    try {
      st = await Sandbox.status(hash).timeout(const Duration(seconds: 8));
    } on TimeoutException {
      return {'status': 'buffering', 'progress': 0, 'bufferedBytes': 0, 'totalBytes': 0,
        'speed': 'Connecting...', 'seeds': 0, 'streamId': hash, 'message': 'Connecting to torrent peers...'};
    } catch (e) {
      return {'status': 'error', 'message': 'Could not read torrent status: ' + e.toString()};
    }
    final peers = (st['peers'] as num?)?.toInt() ?? 0;
    final speed = (st['speed'] as num?)?.toInt() ?? 0;
    final speedStr = speed > 0 ? _fmt(speed) + '/s' : 'Connecting...';
    final torrentError = st['error']?.toString();
    if (torrentError != null && torrentError.isNotEmpty) {
      return {'status': 'error', 'streamId': hash, 'message': 'Torrent failed: ' + torrentError};
    }
    if (st['state'] == 'unknown') {
      return {'status': 'error', 'message': 'The torrent session lost this stream. Select the source again.'};
    }
    final startedAt = _streamStartedAt[hash] ?? DateTime.now();
    if (DateTime.now().difference(startedAt) > const Duration(seconds: 90)) {
      return {'status': 'error', 'streamId': hash, 'message': 'The torrent did not become playable within 90 seconds. Try another source.'};
    }
    if (st['state'] != 'ready') {
      final metadata = st['state'] == 'metadata';
      final message = metadata ? 'Reading torrent metadata' : 'Connecting to torrent peers';
      return {'status': 'buffering', 'progress': 0, 'bufferedBytes': 0, 'totalBytes': 0, 'speed': speedStr, 'seeds': peers,
        'streamId': hash, 'message': message + ' - ' + peers.toString() + ' peers'};
    }
    final total = (st['length'] as num?)?.toInt() ?? 0;
    final done = (st['downloaded'] as num?)?.toInt() ?? 0;
    final base = {'bufferedBytes': done, 'totalBytes': total, 'speed': speedStr, 'seeds': peers, 'fileName': st['name']};
    if (st['headReady'] == true) {
      return {...base, 'status': 'ready', 'progress': total > 0 ? done / total * 100 : 0,
        'streamUrl': '$origin/api/stream_file/@$hash', 'downloadUrl': null};
    }
    if (DateTime.now().difference(startedAt) > const Duration(seconds: 90)) {
      return {'status': 'error', 'streamId': hash, 'message': 'The source did not deliver enough initial video data within 90 seconds. Try another source.'};
    }
    final headPct = (done / (1 * 1024 * 1024) * 100).clamp(0, 99).round();
    return {...base, 'status': 'buffering', 'progress': headPct, 'streamId': hash, 'message': 'Buffering stream: ${_fmt(done)} • $peers peers'};
  }

  Future<Map<String, dynamic>> _cancelStream(String id) async {
    if (id.length < 42 || id[40] != '-') {
      return {'status': 'error', 'message': 'Invalid stream identifier'};
    }
    try {
      await Sandbox.remove(id, deleteFiles: false);
      _streamLastUsed.remove(id);
      _streamStartedAt.remove(id);
      return {'status': 'success'};
    } catch (e) {
      return {'status': 'error', 'message': 'Could not cancel stream: ' + e.toString()};
    }
  }

  Future<void> _streamFile(HttpRequest req, String name) async {
    String? path;
    int? length;
    String? hash;
    if (name.startsWith('@')) {
      hash = name.substring(1).split('/').first;
      final st = await Sandbox.status(hash);
      if (st['state'] != 'ready') {
        req.response.statusCode = st['error'] != null ? HttpStatus.badGateway : HttpStatus.serviceUnavailable;
        req.response.headers.set(HttpHeaders.retryAfterHeader, '2');
        return req.response.close();
      }
      path = st['path'] as String?;
      length = (st['length'] as num?)?.toInt();
      if (st['mode'] == 'stream') _streamLastUsed[hash] = DateTime.now();
      if (st['finished'] == true) hash = null; // complete: plain file serving
    } else {
      final base = name.split('/').last; // no paths: library files are matched by name only
      for (final f in await _library()) {
        if (f.uri.pathSegments.last == base) {
          path = f.path;
          length = await f.length();
          break;
        }
      }
    }
    if (path == null || length == null) {
      req.response.statusCode = 404;
      return req.response.close();
    }

    var start = 0, end = length - 1, status = 200;
    final range = req.headers.value('range');
    final m = range == null ? null : RegExp(r'bytes=(\d*)-(\d*)').firstMatch(range);
    if (m != null) {
      if (m.group(1)!.isNotEmpty) {
        start = int.parse(m.group(1)!);
        if (m.group(2)!.isNotEmpty) end = int.parse(m.group(2)!).clamp(0, length - 1);
      } else if (m.group(2)!.isNotEmpty) {
        start = (length - int.parse(m.group(2)!)).clamp(0, length - 1);
      }
      if (start >= length || start > end) {
        req.response.statusCode = 416;
        req.response.headers.set('Content-Range', 'bytes */$length');
        return req.response.close();
      }
      status = 206;
      req.response.headers.set('Content-Range', 'bytes $start-$end/$length');
    }
    final ext = path.toLowerCase().split('.').last;
    req.response.statusCode = status;
    req.response.headers
      ..set('Accept-Ranges', 'bytes')
      ..set('Content-Type', {'mkv': 'video/x-matroska', 'webm': 'video/webm', 'avi': 'video/x-msvideo', 'ts': 'video/mp2t'}[ext] ?? 'video/mp4')
      ..contentLength = end - start + 1;
    if (req.method == 'HEAD') return req.response.close();

    final raf = await File(path).open();
    try {
      var pos = start;
      const chunk = 512 * 1024;
      while (pos <= end) {
        final n = (end - pos + 1) < chunk ? end - pos + 1 : chunk;
        if (hash != null) {
          // Torrent still downloading: wait for these pieces (they're bumped to the front)
          var waited = 0;
          while (!await Sandbox.ensureRange(hash, pos, pos + n - 1)) {
            if (waited > 120000) throw TimeoutException('pieces did not arrive');
            await Future.delayed(const Duration(milliseconds: 300));
            waited += 300;
            _streamLastUsed[hash] = DateTime.now();
          }
        }
        await raf.setPosition(pos);
        final data = await raf.read(n);
        if (data.isEmpty) break;
        req.response.add(data);
        await req.response.flush();
        pos += data.length;
      }
    } catch (_) {
      // Player closed or seeked away; nothing to report
    } finally {
      await raf.close();
      try {
        await req.response.close();
      } catch (_) {}
    }
  }

  static String _fmt(int b) {
    if (b >= 1 << 30) return '${(b / (1 << 30)).toStringAsFixed(2)} GB';
    if (b >= 1 << 20) return '${(b / (1 << 20)).toStringAsFixed(1)} MB';
    if (b >= 1 << 10) return '${(b / (1 << 10)).toStringAsFixed(0)} KB';
    return '$b B';
  }
}
