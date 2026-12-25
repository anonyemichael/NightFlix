import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:movie_download_engine/movie_download_engine.dart';

void main(List<String> args) async {
  if (args.isEmpty) {
    _printHelp();
    exit(0);
  }

  final command = args[0].toLowerCase();

  switch (command) {
    case 'search':
      if (args.length < 2) {
        print('Usage: dart run bin/movie_downloader.dart search <movie title>');
        exit(1);
      }
      final query = args.sublist(1).join(' ');
      await _handleSearch(query);
      break;

    case 'download':
      if (args.length < 2) {
        print('Usage: dart run bin/movie_downloader.dart download <movie title> [--res 720] [--conns 8] [--source <source>]');
        exit(1);
      }
      final queryWords = <String>[];
      for (int i = 1; i < args.length; i++) {
        if (args[i].startsWith('--')) {
          i++; // skip flag value
          continue;
        }
        queryWords.add(args[i]);
      }
      final query = queryWords.join(' ');
      final res = _parseArg(args, '--res', 720);
      final conns = _parseArg(args, '--conns', 8);
      final source = _parseArgString(args, '--source', '');
      await _handleMovieDownload(query, preferredRes: res, connections: conns, filterSource: source);
      break;

    case 'direct':
      if (args.length < 2) {
        print('Usage: dart run bin/movie_downloader.dart direct <url> [--out video.mp4] [--conns 8]');
        exit(1);
      }
      final url = args[1];
      final out = _parseArgString(args, '--out', 'movie.mp4');
      final conns = _parseArg(args, '--conns', 8);
      await _handleDirectDownload(url, out, connections: conns);
      break;

    case 'torrent':
      if (args.length < 2) {
        print('Usage: dart run bin/movie_downloader.dart torrent <torrent_file_or_url> [--conns 8]');
        exit(1);
      }
      final torrentPath = args[1];
      final conns = _parseArg(args, '--conns', 8);
      await _executeTorrentDownload(torrentSource: torrentPath, connections: conns);
      break;

    case 'stream':
      if (args.length < 2) {
        print('Usage: dart run bin/movie_downloader.dart stream <stream_or_page_url> [--out video.mp4] [--res 720] [--conns 8]');
        exit(1);
      }
      final streamUrl = args[1];
      final out = _parseArgString(args, '--out', 'stream_video.mp4');
      final res = _parseArg(args, '--res', 720);
      final conns = _parseArg(args, '--conns', 8);
      await _handleStreamDownload(streamUrl, out, connections: conns, preferredRes: res);
      break;

    case 'json-search':
      if (args.length < 2) {
        print('[]');
        exit(0);
      }
      final q = args.sublist(1).join(' ');
      await _handleJsonSearch(q);
      break;

    case 'json-resolve':
      if (args.length < 2) {
        print('{}');
        exit(0);
      }
      final title = args.sublist(1).join(' ');
      await _handleJsonResolve(title);
      break;

    default:
      _printHelp();
      exit(1);
  }
}

void _printHelp() {
  print('''
==============================================================
 Movie Download Engine (Automated videodownloader.site Core)
==============================================================
Commands:
  search <query>                 Search for movies/shows
  download <title> [options]     Resolve & download movie via automated engine
  direct <url> [options]         Download any video URL via parallel range engine

Options:
  --res <480|720|1080>          Preferred quality resolution (default: 720)
  --conns <number>              Parallel chunk connections (default: 8)
  --out <filename>              Target output file path

Examples:
  dart run bin/movie_downloader.dart search "Inception"
  dart run bin/movie_downloader.dart download "Dune" --res 1080 --conns 8
  dart run bin/movie_downloader.dart direct "https://example.com/video.mp4" --out test.mp4
''');
}

int _parseArg(List<String> args, String flag, int defaultValue) {
  final idx = args.indexOf(flag);
  if (idx != -1 && idx + 1 < args.length) {
    return int.tryParse(args[idx + 1]) ?? defaultValue;
  }
  return defaultValue;
}

String _parseArgString(List<String> args, String flag, String defaultValue) {
  final idx = args.indexOf(flag);
  if (idx != -1 && idx + 1 < args.length) {
    return args[idx + 1];
  }
  return defaultValue;
}

Future<void> _handleSearch(String query) async {
  print('[*] Connecting to multi-source movie engines...');
  final resolver = CompositeMovieResolver();
  print('[*] Searching for "$query"...');

  final results = await resolver.search(query);
  if (results.isEmpty) {
    print('[-] No movies found matching "$query".');
    return;
  }

  print('\n[+] Found ${results.length} result(s):');
  print('--------------------------------------------------------------');
  for (var i = 0; i < results.length; i++) {
    final m = results[i];
    final year = m.releaseDate?.split('-').first ?? 'N/A';
    final rating = m.rating != null ? '${m.rating}/10' : 'Unrated';
    final src = '[${m.source.toUpperCase()}]';
    print('${i + 1}. $src ${m.title} ($year) - Rating: $rating');
    if (m.genres.isNotEmpty) {
      print('   Genres: ${m.genres.join(', ')}');
    }
  }
  print('--------------------------------------------------------------');
  print('To download, run:');
  print('dart run bin/movie_downloader.dart download "${results.first.title}"\n');
}

Future<void> _handleMovieDownload(
  String query, {
  required int preferredRes,
  required int connections,
  String filterSource = '',
}) async {
  print('[*] Initializing multi-source movie engines...');
  final resolver = CompositeMovieResolver();

  print('[*] Searching for "$query"...');
  var results = await resolver.search(query);
  if (filterSource.isNotEmpty) {
    results = results.where((r) => r.source.toLowerCase() == filterSource.toLowerCase()).toList();
  }

  if (results.isEmpty) {
    print('[-] No titles found matching "$query"${filterSource.isNotEmpty ? " on $filterSource" : ""}.');
    return;
  }

  MovieCandidate? selected;
  MovieResolutionResult? resolved;

  // Find candidate that has streams available
  for (final cand in results.take(10)) {
    final res = await resolver.resolve(cand, preferredResolution: preferredRes);
    if (res.streams.isNotEmpty) {
      selected = cand;
      resolved = res;
      break;
    }
  }

  if (selected == null || resolved == null || resolved.streams.isEmpty) {
    // Check if any candidate has an active torrent swarm available
    for (final cand in results.take(10)) {
      final res = await resolver.resolve(cand, preferredResolution: preferredRes);
      if (res.torrentUrl != null) {
        print('[+] Direct HTTP stream unavailable. Automatically switching to P2P BitTorrent swarm for "${cand.title}"...');
        await _executeTorrentDownload(
          torrentSource: res.torrentUrl!,
          connections: connections,
        );
        return;
      }
    }

    final first = results.first;
    print('[+] Top match: [${first.source.toUpperCase()}] ${first.title} (${first.releaseDate ?? "N/A"})');
    print('[-] "${query}" is unreleased or unavailable. No digital master, stream, or torrent exists yet.');
    return;
  }

  print('[+] Selected: [${selected.source.toUpperCase()}] ${selected.title} (${selected.releaseDate ?? 'N/A'})');
  print('\n[+] Available Streams:');
  for (final s in resolved.streams) {
    final vipTag = s.isVip ? '[VIP Locked]' : '[FREE]';
    final sizeStr = s.sizeBytes != null ? ' (${(s.sizeBytes! / (1024 * 1024)).toStringAsFixed(1)} MB)' : '';
    print('    - ${s.qualityLabel} (${s.format.toUpperCase()})$sizeStr $vipTag');
  }

  final targetStream = resolved.selectedStream ?? resolved.streams.first;
  print('\n[*] Downloading ${selected.title} [${targetStream.qualityLabel}] with $connections parallel connections...');

  final safeTitle = selected.title.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
  final targetFile = File('./downloads/${safeTitle}_${targetStream.qualityLabel}.${targetStream.format}');

  await _executeDownload(
    url: targetStream.url,
    title: selected.title,
    targetFile: targetFile,
    connections: connections,
  );
}

Future<void> _handleDirectDownload(
  String url,
  String outPath, {
  required int connections,
}) async {
  final targetFile = File(outPath);
  await _executeDownload(
    url: url,
    title: targetFile.uri.pathSegments.last,
    targetFile: targetFile,
    connections: connections,
  );
}

Future<void> _executeDownload({
  required String url,
  required String title,
  required File targetFile,
  required int connections,
}) async {
  final engine = HttpRangeDownloadEngine();
  final job = DownloadJob(
    id: DateTime.now().millisecondsSinceEpoch.toString(),
    title: title,
    url: url,
    targetFile: targetFile,
    numberOfConnections: connections,
  );

  StreamSubscription<DownloadProgress>? sub;

  // Setup graceful interrupt on supported platforms
  if (!Platform.isWindows) {
    try {
      ProcessSignal.sigint.watch().listen((_) async {
        print('\n[!] Interrupt caught. Pausing and saving checkpoint...');
        engine.pause();
        await Future.delayed(const Duration(milliseconds: 500));
        exit(0);
      });
    } catch (_) {}
  }

  sub = engine.progressStream.listen((p) {
    if (p.status == DownloadStatus.probing) {
      print('[*] Probing server for Range support & file size...');
    } else if (p.status == DownloadStatus.downloading) {
      final barWidth = 25;
      final filled = ((p.percentage / 100) * barWidth).round();
      final bar = '=' * filled + '-' * (barWidth - filled);
      final etaStr = p.eta != null ? '${p.eta!.inSeconds}s' : '--';

      stdout.write(
        '\r[${p.percentage.toStringAsFixed(1)}%] [$bar] ${p.humanDownloaded} / ${p.humanTotal} @ ${p.humanSpeed} (ETA: $etaStr)   ',
      );
    } else if (p.status == DownloadStatus.completed) {
      print('\n\n[✓] Download Completed Successfully!\nSaved to: ${targetFile.path}');
    } else if (p.status == DownloadStatus.failed) {
      print('\n\n[✗] Download Failed: ${p.errorMessage}');
    }
  });

  try {
    await engine.start(job);
  } finally {
    await sub.cancel();
    engine.dispose();
  }
  exit(0);
}

Future<void> _executeTorrentDownload({
  required String torrentSource,
  required int connections,
}) async {
  print('[*] Loading torrent metadata from: $torrentSource');
  Uint8List torrentBytes;

  try {
    if (torrentSource.startsWith('http://') || torrentSource.startsWith('https://')) {
      final dio = Dio(BaseOptions(responseType: ResponseType.bytes));
      final res = await dio.get<List<int>>(torrentSource);
      torrentBytes = Uint8List.fromList(res.data!);
    } else {
      torrentBytes = await File(torrentSource).readAsBytes();
    }
  } catch (e) {
    print('[-] Failed to load torrent file: $e');
    return;
  }

  TorrentMetaInfo meta;
  try {
    meta = TorrentMetaInfo.parse(torrentBytes);
  } catch (e) {
    print('[-] Failed to parse torrent metainfo: $e');
    return;
  }

  print('[+] Torrent: "${meta.name}"');
  print('    - Size: ${(meta.totalLength / (1024 * 1024)).toStringAsFixed(1)} MB (${meta.pieceCount} pieces x ${(meta.pieceLength / 1024).toStringAsFixed(0)} KB)');
  print('    - Trackers: ${meta.trackers.length} configured');

  final safeName = meta.name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
  final targetFile = File('./downloads/$safeName');

  print('\n[*] Connecting to tracker swarm with $connections peer pipelines...');
  final engine = TorrentDownloadEngine();

  final sub = engine.progressStream.listen((p) {
    final barWidth = 25;
    final filled = ((p.percentage / 100) * barWidth).round();
    final bar = '=' * filled + '-' * (barWidth - filled);
    stdout.write(
      '\r[${p.percentage.toStringAsFixed(1)}%] [$bar] ${(p.downloadedBytes / (1024 * 1024)).toStringAsFixed(1)} MB / ${(p.totalBytes / (1024 * 1024)).toStringAsFixed(1)} MB @ ${(p.speedBytesPerSec / (1024 * 1024)).toStringAsFixed(2)} MB/s (${p.activePeers} peers)   ',
    );
  });

  try {
    await engine.download(
      meta: meta,
      targetFile: targetFile,
      maxConcurrentPeers: connections,
    );
    stdout.writeln('\n\n[✓] BitTorrent Download Complete!\nSaved to: ${targetFile.path}');
  } catch (e) {
    stdout.writeln('\n\n[-] BitTorrent transfer status: $e');
  } finally {
    await sub.cancel();
    engine.dispose();
  }
}

Future<void> _handleStreamDownload(
  String pageOrStreamUrl,
  String outPath, {
  required int connections,
  required int preferredRes,
}) async {
  print('[*] Analyzing streaming video source: $pageOrStreamUrl');
  final extractor = WebStreamExtractor();
  final streams = await extractor.extractStreamsFromPage(pageOrStreamUrl);

  if (streams.isEmpty) {
    print('[-] No playable video streams or HLS manifests found on page.');
    return;
  }

  print('\n[+] Found ${streams.length} stream source(s):');
  for (var i = 0; i < streams.length; i++) {
    final s = streams[i];
    print('    ${i + 1}. [${s.type.name.toUpperCase()}] ${s.label}: ${s.url}');
  }

  final selected = streams.first;
  final targetFile = File(outPath);

  if (selected.type == StreamType.hls) {
    print('\n[*] Downloading HLS stream with $connections concurrent segment workers...');
    final hlsEngine = HlsStreamDownloadEngine();
    final sub = hlsEngine.progressStream.listen((p) {
      final barWidth = 25;
      final filled = ((p.percentage / 100) * barWidth).round();
      final bar = '=' * filled + '-' * (barWidth - filled);
      stdout.write(
        '\r[${p.percentage.toStringAsFixed(1)}%] [$bar] Segments: ${p.downloadedSegments}/${p.totalSegments} (${(p.downloadedBytes / (1024 * 1024)).toStringAsFixed(1)} MB @ ${(p.speedBytesPerSec / (1024 * 1024)).toStringAsFixed(2)} MB/s)   ',
      );
    });

    try {
      await hlsEngine.download(
        m3u8Url: selected.url,
        targetFile: targetFile,
        preferredResolution: preferredRes,
        concurrentWorkers: connections,
      );
      stdout.writeln('\n\n[✓] HLS Stream Download Complete!\nSaved to: ${targetFile.path}');
    } catch (e) {
      stdout.writeln('\n[-] HLS Download failed: $e');
    } finally {
      await sub.cancel();
      hlsEngine.dispose();
    }
  } else {
    print('\n[*] Downloading progressive stream via Parallel Range Engine...');
    await _handleDirectDownload(selected.url, outPath, connections: connections);
  }
}

Future<void> _handleJsonSearch(String query) async {
  final resolver = CompositeMovieResolver();
  final results = await resolver.search(query);
  final jsonList = results.map((r) => {
    'id': r.id,
    'title': r.title,
    'source': r.source,
    'releaseDate': r.releaseDate,
    'posterUrl': r.posterUrl,
    'rating': r.rating,
    'genres': r.genres,
    'description': r.description,
    'detailPath': r.detailPath,
  }).toList();
  print(jsonEncode(jsonList));
  exit(0);
}

Future<void> _handleJsonResolve(String query) async {
  final resolver = CompositeMovieResolver();
  final results = await resolver.search(query);
  if (results.isEmpty) {
    print(jsonEncode({'error': 'No matching title found'}));
    exit(0);
  }
  final selected = results.first;
  final res = await resolver.resolve(selected);
  final map = {
    'title': selected.title,
    'source': selected.source,
    'posterUrl': selected.posterUrl,
    'torrentUrl': res.torrentUrl,
    'streams': res.streams.map((s) => {
      'url': s.url,
      'resolution': s.resolution,
      'format': s.format,
      'sizeBytes': s.sizeBytes,
      'isVip': s.isVip,
    }).toList(),
  };
  print(jsonEncode(map));
  exit(0);
}
