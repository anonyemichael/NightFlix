import 'dart:math';

/// Parameters describing what the user tapped Watch on.
class StreamRequest {
  final String title;
  final String imdbId;
  final String mediaType; // 'movie' | 'series' | 'anime'
  final int? season;
  final int? episode;
  final String? animeQuery;
  final String? year;
  final String? progressId;
  final String? poster;

  const StreamRequest({
    required this.title,
    this.imdbId = '',
    this.mediaType = 'movie',
    this.season,
    this.episode,
    this.animeQuery,
    this.year,
    this.progressId,
    this.poster,
  });

  bool get isAnime => (animeQuery ?? '').trim().isNotEmpty || mediaType == 'anime';
  bool get isEpisode => episode != null && episode! > 0;
  bool get isMovie => !isEpisode && mediaType == 'movie';

  String get effectiveProgressId {
    final explicit = (progressId ?? '').trim();
    if (explicit.isNotEmpty) return explicit;
    if (isEpisode && imdbId.isNotEmpty) {
      return '$imdbId:s${season ?? 1}e$episode';
    }
    if (imdbId.isNotEmpty) return imdbId;
    final normTitle = title.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
    if (isEpisode) return '$normTitle:s${season ?? 1}e$episode';
    return normTitle;
  }

  Map<String, dynamic> toQueryParams() => {
        'title': title,
        if (imdbId.isNotEmpty) 'imdb_id': imdbId,
        'type': mediaType,
        if (season != null) 'season': '$season',
        if (episode != null) 'episode': '$episode',
        if ((animeQuery ?? '').trim().isNotEmpty) 'animeQuery': animeQuery!.trim(),
        if ((year ?? '').trim().isNotEmpty) 'year': year!.trim(),
      };
}

class SubtitleOption {
  final String label;
  final String url;
  final String lang;
  final bool isExternal;

  const SubtitleOption({
    required this.label,
    required this.url,
    this.lang = '',
    this.isExternal = true,
  });

  Map<String, dynamic> toJson() => {
        'label': label,
        'url': url,
        'lang': lang,
        'isExternal': isExternal,
      };

  factory SubtitleOption.fromJson(Map<String, dynamic> json) => SubtitleOption(
        label: (json['label'] ?? json['lanName'] ?? json['name'] ?? 'Subtitles').toString(),
        url: (json['url'] ?? '').toString(),
        lang: (json['lang'] ?? json['lan'] ?? '').toString(),
        isExternal: json['isExternal'] != false,
      );
}

class StreamCandidate {
  final String id;
  final String title;
  final String url; // http(s)/file URL for direct/local, magnet: for torrent
  final String sourceKind; // 'local' | 'direct' | 'torrent'
  final String quality; // '2160p' | '1080p' | '720p' | '480p' | '420p' | '360p' | '320p' | 'Other'
  final int sizeBytes;
  final String sizeLabel;
  final int seeds;
  final String audioBucket; // 'Sub' | 'Dub' | 'Dual' | 'Original'
  final String audioLabel;
  final String lang;
  final String audioCodec;
  final bool audioOk;
  final int? fileIdx;
  final Map<String, String> headers;
  final List<SubtitleOption> captions;
  final double score;
  final String? subjectId;
  final String? detailPath;

  const StreamCandidate({
    required this.id,
    required this.title,
    required this.url,
    required this.sourceKind,
    required this.quality,
    required this.sizeBytes,
    required this.sizeLabel,
    required this.seeds,
    required this.audioBucket,
    required this.audioLabel,
    this.lang = '',
    this.audioCodec = '',
    this.audioOk = true,
    this.fileIdx,
    this.headers = const {},
    this.captions = const [],
    this.score = 0,
    this.subjectId,
    this.detailPath,
  });

  bool get isLocal => sourceKind == 'local';
  bool get isDirect => sourceKind == 'direct';
  bool get isTorrent => sourceKind == 'torrent';

  String get displayQuality => quality == '2160p' ? '4K' : quality;

  String get sourceTag => isLocal
      ? 'On device'
      : isDirect
          ? 'Direct'
          : 'P2P';

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'url': url,
        'magnet': isTorrent ? url : null,
        'sourceKind': sourceKind,
        'quality': quality,
        'sizeBytes': sizeBytes,
        'size': sizeLabel,
        'seeds': seeds,
        'audioBucket': audioBucket,
        'audio': audioLabel,
        'lang': lang,
        'audioCodec': audioCodec,
        'audioOk': audioOk,
        'fileIdx': fileIdx,
        'headers': headers,
        'captions': captions.map((c) => c.toJson()).toList(),
        'score': score,
        'subjectId': subjectId,
        'detailPath': detailPath,
      };

  factory StreamCandidate.fromJson(Map<String, dynamic> json) {
    final rawHeaders = json['headers'];
    final headers = <String, String>{};
    if (rawHeaders is Map) {
      rawHeaders.forEach((k, v) {
        if (k != null && v != null) headers['$k'] = '$v';
      });
    }
    final rawCaptions = json['captions'];
    final captions = <SubtitleOption>[
      if (rawCaptions is List)
        for (final c in rawCaptions.whereType<Map>())
          SubtitleOption.fromJson(Map<String, dynamic>.from(c)),
    ];
    final kind = (json['sourceKind'] ??
            ((json['url'] ?? '').toString().startsWith('file://')
                ? 'local'
                : (json['url'] ?? '').toString().startsWith('magnet:')
                    ? 'torrent'
                    : 'direct'))
        .toString();
    return StreamCandidate(
      id: (json['id'] ?? '${json['url']}:${json['fileIdx']}').toString(),
      title: (json['title'] ?? json['name'] ?? 'Stream').toString(),
      url: (json['url'] ?? json['magnet'] ?? '').toString(),
      sourceKind: kind,
      quality: (json['quality'] ?? 'Other').toString(),
      sizeBytes: (json['sizeBytes'] as num?)?.toInt() ?? 0,
      sizeLabel: (json['size'] ?? '').toString(),
      seeds: (json['seeds'] as num?)?.toInt() ?? 0,
      audioBucket: (json['audioBucket'] ?? 'Original').toString(),
      audioLabel: (json['audio'] ?? 'Original audio').toString(),
      lang: (json['lang'] ?? '').toString(),
      audioCodec: (json['audioCodec'] ?? '').toString(),
      audioOk: json['audioOk'] != false,
      fileIdx: (json['fileIdx'] as num?)?.toInt(),
      headers: headers,
      captions: captions,
      score: (json['score'] as num?)?.toDouble() ?? 0,
      subjectId: json['subjectId']?.toString(),
      detailPath: json['detailPath']?.toString(),
    );
  }
}

class ResolvedSources {
  final List<StreamCandidate> candidates;
  final List<SubtitleOption> captions;

  const ResolvedSources({
    required this.candidates,
    this.captions = const [],
  });

  bool get isEmpty => candidates.isEmpty;
  StreamCandidate? get best => candidates.isEmpty ? null : candidates.first;

  /// One best representative candidate per available quality (preferring current audio bucket).
  List<StreamCandidate> qualityOptions({String? preferredAudio}) {
    final byQuality = <String, StreamCandidate>{};
    for (final c in candidates) {
      final existing = byQuality[c.quality];
      if (existing == null) {
        byQuality[c.quality] = c;
        continue;
      }
      final cMatchesAudio = preferredAudio == null ||
          preferredAudio == 'All' ||
          c.audioBucket == preferredAudio ||
          c.audioBucket == 'Dual';
      final eMatchesAudio = preferredAudio == null ||
          preferredAudio == 'All' ||
          existing.audioBucket == preferredAudio ||
          existing.audioBucket == 'Dual';
      if (cMatchesAudio && !eMatchesAudio) {
        byQuality[c.quality] = c;
      } else if (cMatchesAudio == eMatchesAudio && c.score > existing.score) {
        byQuality[c.quality] = c;
      }
    }
    const order = ['1080p', '720p', '480p', '420p', '360p', '320p', '2160p', 'Other'];
    final out = byQuality.values.toList()
      ..sort((a, b) {
        final ai = order.indexOf(a.quality);
        final bi = order.indexOf(b.quality);
        return (ai < 0 ? 99 : ai).compareTo(bi < 0 ? 99 : bi);
      });
    return out;
  }

  /// One best representative candidate per distinct audio mode (Sub / Dub / Dual / Original + lang).
  List<StreamCandidate> audioOptions({String? preferredQuality}) {
    final byKey = <String, StreamCandidate>{};
    for (final c in candidates) {
      final key = c.lang.isNotEmpty ? '${c.audioBucket}:${c.lang}' : c.audioBucket;
      final existing = byKey[key];
      if (existing == null) {
        byKey[key] = c;
        continue;
      }
      final cMatchesQ = preferredQuality == null || c.quality == preferredQuality;
      final eMatchesQ = preferredQuality == null || existing.quality == preferredQuality;
      if (cMatchesQ && !eMatchesQ) {
        byKey[key] = c;
      } else if (cMatchesQ == eMatchesQ && c.score > existing.score) {
        byKey[key] = c;
      }
    }
    final out = byKey.values.toList()
      ..sort((a, b) => b.score.compareTo(a.score));
    return out;
  }
}

/// Pure ranking, filtering, and matching logic for NightFlix auto-streaming.
class SourceSelector {
  static const _camPattern = r'\b(cam|camrip|hdcam|ts|hdts|telesync|tc|telecine|screener|scr|workprint)\b';
  static const _junkPattern = r'^(readme|sample|trailer|teaser|password|pass|info|install|setup|bonus|extras?|featurette)\b|\b(sample|readme|password[\s._-]?protected)\.(mkv|mp4|avi|mov|wmv)$';

  /// True for obvious fake/spam torrent filenames (e.g. `readme.mkv`, `sample.mkv`).
  static bool isJunkRelease(String title) {
    final trimmed = title.trim().toLowerCase();
    if (trimmed.isEmpty) return true;
    return RegExp(_junkPattern, caseSensitive: false).hasMatch(trimmed);
  }

  /// True when a release bundles many audio tracks (e.g. MULTI-audio), which
  /// inflates file size heavily compared to a clean single English track.
  static bool isMultiAudio(String title, [String audioLabel = '']) {
    final lower = '$title $audioLabel'.toLowerCase();
    if (RegExp(r'\bmulti[\s._-]?subs?\b').hasMatch(lower) &&
        !RegExp(r'\bmulti[\s._-]?audio\b|\bmulti\b').hasMatch(title.toLowerCase().replaceAll(RegExp(r'\bmulti[\s._-]?subs?\b'), ''))) {
      return false;
    }
    return RegExp(r'\b(multi[\s._-]?audio|multi)\b').hasMatch(lower);
  }

  /// True for foreign-only dub/sub releases (e.g. "French dub", "Hindi dubbed").
  static bool isForeignDubOnly(String title, [String audioLabel = '']) {
    final lower = '$title $audioLabel'.toLowerCase();
    if (RegExp(r'\b(dual[\s._-]*audio|multi[\s._-]*audio|english[\s._-]*dub|eng[\s._-]*dub)\b').hasMatch(lower)) {
      return false;
    }
    return RegExp(
      r'\b(french|arabic|hindi|tamil|telugu|russian|spanish|german|italian|portuguese|ptbr|esla|kurdish|indonesian|urdu|turkish|persian|tagalog|vietnamese|thai|polish|korean|chinese|mandarin|japanese)\b.*\b(dub|dubbed|sub|subbed)\b|\b(dub|dubbed)\b.*\b(french|arabic|hindi|tamil|telugu|russian|spanish|german|italian|portuguese|ptbr|esla|kurdish|indonesian|urdu|turkish|persian|tagalog|vietnamese|thai|polish)\b',
    ).hasMatch(lower);
  }

  /// Clean, human-readable label for Download cards (no raw spam filenames).
  static String friendlyAudioLabel(StreamCandidate c) {
    if (c.isLocal) return 'On device';
    final label = c.audioLabel.trim();
    if (c.audioBucket == 'Sub') return c.lang.isNotEmpty ? '${c.lang} Sub' : 'Subbed';
    if (c.audioBucket == 'Dub') {
      if (label.isNotEmpty && label.toLowerCase() != 'dubbed') return label;
      return 'Dubbed';
    }
    if (c.audioBucket == 'Dual') return 'Dual audio';
    if (isMultiAudio(c.title, c.audioLabel)) return 'Multi-audio';
    if (c.lang.isNotEmpty && c.lang.toLowerCase() != 'english') return c.lang;
    return 'English';
  }

  /// Clean compact technical summary line for Download cards.
  static String friendlyMetaLine(StreamCandidate c) {
    final tags = <String>[];
    if (c.isDirect) {
      tags.add('Direct MP4');
      tags.add('Fast download');
      return tags.join(' • ');
    }
    final lower = c.title.toLowerCase();
    if (RegExp(r'\b(x265|hevc|h\.?265)\b').hasMatch(lower)) {
      tags.add('x265');
    } else if (RegExp(r'\b(x264|h\.?264|avc)\b').hasMatch(lower)) {
      tags.add('x264');
    }
    if (isMultiAudio(c.title, c.audioLabel)) {
      tags.add('Multi-audio (larger)');
    } else if (c.audioBucket == 'Dual') {
      tags.add('2 audio tracks');
    } else {
      tags.add('Single audio');
    }
    if (c.audioCodec.isNotEmpty && c.audioCodec != 'Unknown') {
      tags.add(c.audioCodec.replaceAll('?', ''));
    }
    if (tags.isEmpty) tags.add('Compact');
    return tags.take(3).join(' • ');
  }

  /// Build clean, compact, English-first download options from ranked candidates.
  /// Filters out fake files (`readme.mkv`), dead torrents, and (unless
  /// [includeLargerOrMulti] is true) bloated multi-audio / giant files.
  static ({List<StreamCandidate> items, int hiddenCount}) filterForDownload(
    List<StreamCandidate> candidates, {
    required bool isEpisode,
    required bool isAnime,
    bool includeLargerOrMulti = false,
  }) {
    final maxCleanBytes = isEpisode
        ? (1.2 * 1024 * 1024 * 1024).round()
        : (3.2 * 1024 * 1024 * 1024).round();
    final clean = <StreamCandidate>[];
    final hidden = <StreamCandidate>[];

    for (final c in candidates) {
      if (c.isLocal) continue;
      if (!c.isDirect && isJunkRelease(c.title)) continue;
      if (c.isTorrent && c.seeds <= 0) continue;
      final tooBig = c.sizeBytes > maxCleanBytes;
      final multi = isMultiAudio(c.title, c.audioLabel);
      final foreignOnly = !isAnime && isForeignDubOnly(c.title, c.audioLabel);
      if (tooBig || multi || foreignOnly) {
        hidden.add(c);
      } else {
        clean.add(c);
      }
    }

    // Never leave the user with an empty list if only larger/multi-audio options exist.
    final pool = (includeLargerOrMulti || clean.isEmpty) ? [...clean, ...hidden] : clean;
    final hiddenCount = (includeLargerOrMulti || clean.isEmpty) ? 0 : hidden.length;

    // Sort: Direct MP4 first, then compact single-audio English, then balanced quality & size.
    pool.sort((a, b) {
      if (a.isDirect != b.isDirect) return a.isDirect ? -1 : 1;
      final aMulti = isMultiAudio(a.title, a.audioLabel);
      final bMulti = isMultiAudio(b.title, b.audioLabel);
      if (aMulti != bMulti) return aMulti ? 1 : -1;
      final aSize = a.sizeBytes > 0 ? a.sizeBytes : (1 << 50);
      final bSize = b.sizeBytes > 0 ? b.sizeBytes : (1 << 50);
      if (a.quality == b.quality && a.audioBucket == b.audioBucket) {
        // Same resolution: prefer healthy smaller file
        final aGood = a.seeds >= 10 || a.isDirect;
        final bGood = b.seeds >= 10 || b.isDirect;
        if (aGood != bGood) return aGood ? -1 : 1;
        return aSize.compareTo(bSize);
      }
      return b.score.compareTo(a.score);
    });

    // Keep up to 2 crisp options per quality (+ audio bucket for anime) so the list stays scannable.
    final grouped = <String, int>{};
    final out = <StreamCandidate>[];
    for (final c in pool) {
      if (c.quality == 'Other' && !includeLargerOrMulti && clean.length >= 2) continue;
      final key = isAnime ? '${c.quality}:${c.audioBucket}' : c.quality;
      final count = grouped[key] ?? 0;
      if (count >= 2) continue;
      grouped[key] = count + 1;
      out.add(c);
    }

    const order = ['480p', '720p', '1080p', '360p', '420p', '320p', '2160p', 'Other'];
    out.sort((a, b) {
      if (a.isDirect != b.isDirect) return a.isDirect ? -1 : 1;
      final q = order.indexOf(a.quality).compareTo(order.indexOf(b.quality));
      if (q != 0) return q;
      final aSize = a.sizeBytes > 0 ? a.sizeBytes : (1 << 50);
      final bSize = b.sizeBytes > 0 ? b.sizeBytes : (1 << 50);
      return aSize.compareTo(bSize);
    });

    return (items: out, hiddenCount: hiddenCount);
  }

  static String normalizeQuality(String rawQuality, [String title = '']) {
    final raw = '$rawQuality $title'
        .toLowerCase()
        .replaceAll(RegExp(r'[_.\-]+'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (RegExp(r'\b(2160p?|4k|uhd)\b').hasMatch(raw)) return '2160p';
    for (final r in const ['1080', '720', '480', '420', '360', '320']) {
      if (RegExp(r'\b' + r + r'p?\b').hasMatch(raw)) return '${r}p';
    }
    return 'Other';
  }

  static int parseSizeBytes(Object? rawSize, [Object? rawBytes]) {
    if (rawBytes is num && rawBytes > 0) return rawBytes.toInt();
    final text = '${rawSize ?? ''}'.trim();
    if (text.isEmpty || text.toLowerCase() == 'unknown') return 0;
    final m = RegExp(r'([0-9]+(?:\.[0-9]+)?)\s*(TB|GB|MB|KB|B)?', caseSensitive: false).firstMatch(text);
    if (m == null) return 0;
    final amount = double.tryParse(m.group(1) ?? '');
    if (amount == null || amount <= 0) return 0;
    final unit = (m.group(2) ?? 'MB').toUpperCase();
    const mult = {
      'TB': 1024 * 1024 * 1024 * 1024,
      'GB': 1024 * 1024 * 1024,
      'MB': 1024 * 1024,
      'KB': 1024,
      'B': 1,
    };
    return (amount * (mult[unit] ?? (1024 * 1024))).round();
  }

  static String formatBytes(int bytes) {
    if (bytes <= 0) return '';
    if (bytes >= 1 << 30) return '${(bytes / (1 << 30)).toStringAsFixed(2)} GB';
    if (bytes >= 1 << 20) return '${(bytes / (1 << 20)).toStringAsFixed(0)} MB';
    return '${(bytes / (1 << 10)).toStringAsFixed(0)} KB';
  }

  static String normalizeTitleBase(String value) => value
      .toLowerCase()
      .replaceAll(RegExp(r'\.(mkv|mp4|webm|avi|m4v|mov|ts)$', caseSensitive: false), '')
      .replaceAll(RegExp(r'[^a-z0-9]+'), '')
      .trim();

  static String audioBucketOf(Map<String, dynamic> source) {
    final name = '${source['name'] ?? source['title'] ?? ''}'.toLowerCase();
    final raw = '${source['audio'] ?? ''}'.toLowerCase();
    if (raw.contains('dual') || name.contains('dual audio') || name.contains('dual-audio')) return 'Dual';
    if (raw.contains('dub') ||
        source['isDub'] == true ||
        RegExp(r'\b(dub|dubbed|eng[\s._-]?dub)\b').hasMatch(name)) {
      return 'Dub';
    }
    if (raw.contains('sub') ||
        RegExp(r'\b(sub|subbed|eng[\s._-]?sub|softsub|subsplease)\b').hasMatch(name)) {
      return 'Sub';
    }
    return 'Original';
  }

  static String audioLabelFor(String bucket, {String lang = ''}) {
    final base = switch (bucket) {
      'Sub' => 'Subbed',
      'Dub' => 'Dubbed',
      'Dual' => 'Dual audio',
      _ => 'Original audio',
    };
    if (lang.isNotEmpty && !base.toLowerCase().contains(lang.toLowerCase())) {
      return '$lang ($base)';
    }
    return base;
  }

  /// True when a Nyaa/anime release title matches the requested episode number
  /// (supporting S01E05, 1x05, " - 05 ", "E05", "EP05").
  static bool animeEpisodeMatches(String releaseTitle, {int? season, int? episode}) {
    if (episode == null || episode < 1) return true;
    final clean = releaseTitle
        .replaceAll(RegExp(r'\[[^\]]*\]'), ' ')
        .replaceAll(RegExp(r'\([^\)]*\)'), ' ')
        .replaceAll(RegExp(r'\b(2160|1080|720|480|420|360|320)p?\b', caseSensitive: false), ' ')
        .replaceAll(RegExp(r'\bx26[45]\b|\bh\.?26[45]\b|\b10bit\b|\b8bit\b', caseSensitive: false), ' ');

    // Reject obvious season-batch ranges when seeking a single episode
    final se = RegExp(r'\bS(\d{1,2})\s*E(\d{1,4})(?:\s*[-~]\s*E?(\d{1,4}))?\b', caseSensitive: false).firstMatch(clean);
    if (se != null) {
      final s = int.tryParse(se.group(1)!) ?? 1;
      final eStart = int.tryParse(se.group(2)!) ?? -1;
      final eEnd = int.tryParse(se.group(3) ?? '') ?? eStart;
      if (season != null && season > 0 && s != season) return false;
      return episode >= eStart && episode <= eEnd;
    }

    final xForm = RegExp(r'\b(\d{1,2})x(\d{1,4})\b', caseSensitive: false).firstMatch(clean);
    if (xForm != null) {
      final s = int.tryParse(xForm.group(1)!) ?? 1;
      final e = int.tryParse(xForm.group(2)!) ?? -1;
      if (season != null && season > 0 && s != season) return false;
      return e == episode;
    }

    final dashEp = RegExp(r'(?:^|\s)[-–—]\s*(\d{1,4})(?:v\d)?(?:\s|$|\.)').firstMatch(clean);
    if (dashEp != null) {
      return int.tryParse(dashEp.group(1)!) == episode;
    }

    final epToken = RegExp(r'\b(?:EP?|Episode)\s*(\d{1,4})(?:v\d)?\b', caseSensitive: false).firstMatch(clean);
    if (epToken != null) {
      return int.tryParse(epToken.group(1)!) == episode;
    }

    // Batch packs without single-episode marker are allowed only if no ep marker matched
    return false;
  }

  /// Score a single candidate for instant, compact, reliable streaming.
  static double scoreCandidate({
    required String sourceKind,
    required String quality,
    required int sizeBytes,
    required int seeds,
    required bool audioOk,
    required String audioBucket,
    required String title,
    required bool isEpisode,
    String preferredAudio = 'Original',
  }) {
    if (sourceKind == 'local') return 100000.0;

    var score = 0.0;

    // Direct HTTP MP4 streams start immediately with no peer discovery latency.
    if (sourceKind == 'direct') {
      score += 1200.0;
    }

    // Resolution priority for INSTANT startup:
    // Start fast with lightweight, crisp mobile qualities (480p / 720p / 360p)
    // so playback begins in seconds. Higher qualities (1080p / 4K) stay right
    // there in the in-player Quality menu for one-tap upgrade.
    score += switch (quality) {
      '480p' || '420p' => 460.0,
      '720p' => 440.0,
      '360p' || '320p' => 400.0,
      '1080p' => 300.0,
      '2160p' => 80.0,
      _ => -100.0,
    };

    // Prefer smaller, faster-buffering files for initial start.
    // Aggressively push giant files (e.g. 10-24 GB remuxes) out of auto-pick.
    if (sizeBytes > 0) {
      final gb = sizeBytes / (1024 * 1024 * 1024);
      if (isEpisode) {
        if (gb >= 0.05 && gb <= 0.35) {
          score += 200.0;
        } else if (gb > 0.35 && gb <= 0.65) {
          score += 120.0;
        } else if (gb > 0.65 && gb <= 1.2) {
          score -= 20.0;
        } else if (gb > 1.2 && gb <= 2.0) {
          score -= 200.0;
        } else if (gb > 2.0) {
          score -= 480.0 + (gb - 2.0) * 60.0;
        }
      } else {
        if (gb >= 0.15 && gb <= 0.90) {
          score += 200.0;
        } else if (gb > 0.90 && gb <= 1.6) {
          score += 110.0;
        } else if (gb > 1.6 && gb <= 2.8) {
          score -= 40.0;
        } else if (gb > 2.8 && gb <= 4.0) {
          score -= 180.0;
        } else if (gb > 4.0) {
          score -= 460.0 + (gb - 4.0) * 40.0;
        }
      }
    } else if (sourceKind == 'torrent') {
      score -= 40.0;
    }

    // Peer health for torrents (capped so a 24 GB remux with 500 seeds cannot beat a 1.3 GB 1080p with 60 seeds).
    if (sourceKind == 'torrent') {
      if (seeds <= 0) {
        score -= 1000.0;
      } else {
        score += min(seeds, 150) * 1.4;
        if (seeds >= 10) score += 100.0;
        if (seeds >= 30) score += 60.0;
      }
    }

    if (audioOk) score += 55.0;

    if (preferredAudio.isNotEmpty && preferredAudio != 'All') {
      if (audioBucket == preferredAudio || audioBucket == 'Dual') {
        score += 45.0;
      }
    }

    // Never auto-pick a non-English foreign dub/sub over Original/English audio
    // (all dubs remain cleanly selectable inside the in-player Audio sheet).
    final lower = title.toLowerCase();
    if (isJunkRelease(title)) score -= 2000.0;
    if (isMultiAudio(title)) score -= 260.0;
    if (preferredAudio == 'Original' && isForeignDubOnly(title)) {
      score -= 1500.0;
    }

    if (RegExp(_camPattern).hasMatch(lower) || RegExp(r'\b(hdtc|dvdscr)\b').hasMatch(lower)) {
      score -= 800.0;
    }
    if (RegExp(r'\b(remux|bluray[\s._-]?remux)\b').hasMatch(lower)) score -= 350.0;
    if (sourceKind == 'torrent') {
      // Midrange/budget Android GPUs (e.g. MediaTek mt6768) struggle with AV1 & 10-bit HEVC.
      // Strongly prefer H.264/x264 for fast, smooth hardware decoding with zero black frames.
      if (RegExp(r'\bav1\b').hasMatch(lower)) {
        score -= 220.0;
      } else if (RegExp(r'\b(hevc|x265|h\.?265)\b').hasMatch(lower)) {
        score -= RegExp(r'\b10[\s._-]?bit\b').hasMatch(lower) ? 140.0 : 50.0;
      }
      if (RegExp(r'\b(x264|h\.?264|avc)\b').hasMatch(lower)) score += 60.0;
    }

    return score;
  }

  /// Build, score, deduplicate, and sort candidates from local, OmniSave direct, and torrent sources.
  static List<StreamCandidate> rankAll({
    required List<StreamCandidate> raw,
    required bool isEpisode,
    String preferredAudio = 'Original',
  }) {
    final seen = <String>{};
    final scored = <StreamCandidate>[];
    for (final c in raw) {
      if (c.url.isEmpty) continue;
      final hashMatch = RegExp(r'btih:([a-fA-F0-9]{40}|[a-zA-Z2-7]{32})').firstMatch(c.url)?.group(1)?.toLowerCase();
      final key = c.isTorrent
          ? 'bt:${hashMatch ?? c.url}:${c.fileIdx ?? 'a'}'
          : 'url:${c.url.split('?').first}';
      if (!seen.add(key)) continue;
      final score = scoreCandidate(
        sourceKind: c.sourceKind,
        quality: c.quality,
        sizeBytes: c.sizeBytes,
        seeds: c.seeds,
        audioOk: c.audioOk,
        audioBucket: c.audioBucket,
        title: c.title,
        isEpisode: isEpisode,
        preferredAudio: preferredAudio,
      );
      scored.add(StreamCandidate(
        id: c.id,
        title: c.title,
        url: c.url,
        sourceKind: c.sourceKind,
        quality: c.quality,
        sizeBytes: c.sizeBytes,
        sizeLabel: c.sizeLabel.isNotEmpty ? c.sizeLabel : formatBytes(c.sizeBytes),
        seeds: c.seeds,
        audioBucket: c.audioBucket,
        audioLabel: c.audioLabel,
        lang: c.lang,
        audioCodec: c.audioCodec,
        audioOk: c.audioOk,
        fileIdx: c.fileIdx,
        headers: c.headers,
        captions: c.captions,
        score: score,
        subjectId: c.subjectId,
        detailPath: c.detailPath,
      ));
    }
    scored.sort((a, b) => b.score.compareTo(a.score));
    return scored;
  }

  /// Convert a Torrentio / Nyaa torrent map into a StreamCandidate.
  static StreamCandidate? fromTorrentMap(Map<String, dynamic> t) {
    final magnet = '${t['magnet'] ?? t['url'] ?? ''}'.trim();
    if (magnet.isEmpty) return null;
    final title = '${t['name'] ?? t['title'] ?? 'Video'}'.trim();
    final quality = normalizeQuality('${t['quality'] ?? ''}', title);
    final sizeBytes = parseSizeBytes(t['size'], t['rawSize']);
    final seeds = t['seeds'] is int ? t['seeds'] as int : (int.tryParse('${t['seeds']}') ?? 0);
    final audioBucket = audioBucketOf(t);
    final langs = t['langs'] is List ? (t['langs'] as List).map((e) => '$e').toList() : const <String>[];
    final lang = langs.isNotEmpty ? langs.first : '';
    final fileIdx = t['fileIdx'] is num ? (t['fileIdx'] as num).toInt() : int.tryParse('${t['fileIdx']}');
    final codec = '${t['audioCodec'] ?? ''}'.trim();
    final audioOk = t['audioOk'] == null ? true : t['audioOk'] == true;
    final hash = RegExp(r'btih:([a-fA-F0-9]{40}|[a-zA-Z2-7]{32})').firstMatch(magnet)?.group(1)?.toLowerCase();
    return StreamCandidate(
      id: hash != null ? 'bt_${hash}_${fileIdx ?? 'a'}' : 'bt_${magnet.hashCode.toUnsigned(32).toRadixString(16)}',
      title: title,
      url: magnet,
      sourceKind: magnet.startsWith('http') ? 'direct' : 'torrent',
      quality: quality,
      sizeBytes: sizeBytes,
      sizeLabel: '${t['size'] ?? ''}'.trim().isNotEmpty ? '${t['size']}'.trim() : formatBytes(sizeBytes),
      seeds: seeds,
      audioBucket: audioBucket,
      audioLabel: audioLabelFor(audioBucket, lang: lang),
      lang: lang,
      audioCodec: codec,
      audioOk: audioOk,
      fileIdx: fileIdx,
    );
  }
}
