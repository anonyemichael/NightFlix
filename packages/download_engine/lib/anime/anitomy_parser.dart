class ParsedAnimeRelease {
  final String rawTitle;
  final String? releaseGroup;
  final String animeTitle;
  final String? episode;
  final int? resolution;
  final String? videoCodec;

  const ParsedAnimeRelease({
    required this.rawTitle,
    this.releaseGroup,
    required this.animeTitle,
    this.episode,
    this.resolution,
    this.videoCodec,
  });

  @override
  String toString() =>
      '[$releaseGroup] $animeTitle - Ep: $episode (${resolution ?? "Unknown"}p)';
}

class AnitomyParser {
  static final RegExp _groupRegex = RegExp(r'^\[([^\]]+)\]');
  static final RegExp _resRegex = RegExp(r'\b(480|720|1080|2160)p?\b', caseSensitive: false);
  static final RegExp _epRegex = RegExp(r'(?:[-_ ](?:E|EP|Episode)?\s*(\d{1,4}))\b', caseSensitive: false);
  static final RegExp _codecRegex = RegExp(r'\b(x264|x265|HEVC|AVC|AV1|AAC)\b', caseSensitive: false);

  static ParsedAnimeRelease parse(String rawTitle) {
    String working = rawTitle.trim();
    String? group;

    // 1. Release Group [SubsPlease], [Erai-raws], etc.
    final groupMatch = _groupRegex.firstMatch(working);
    if (groupMatch != null) {
      group = groupMatch.group(1);
      working = working.substring(groupMatch.end).trim();
    }

    // 2. Resolution (1080p, 720p, etc.)
    int? resolution;
    final resMatch = _resRegex.firstMatch(working);
    if (resMatch != null) {
      resolution = int.tryParse(resMatch.group(1)!);
    }

    // 3. Video Codec
    String? codec;
    final codecMatch = _codecRegex.firstMatch(working);
    if (codecMatch != null) {
      codec = codecMatch.group(1);
    }

    // 4. Episode Number
    String? episode;
    final epMatch = _epRegex.firstMatch(working);
    if (epMatch != null) {
      episode = epMatch.group(1);
    }

    // Clean title by stripping square brackets and parentheses
    var cleanTitle = working
        .replaceAll(RegExp(r'\[[^\]]*\]'), '')
        .replaceAll(RegExp(r'\([^)]*\)'), '')
        .replaceAll(RegExp(r'\.(mkv|mp4|avi)$', caseSensitive: false), '')
        .trim();

    // Strip trailing episode numbers or hyphens
    cleanTitle = cleanTitle.replaceAll(RegExp(r'\s*-\s*\d{1,4}\s*$'), '').trim();

    return ParsedAnimeRelease(
      rawTitle: rawTitle,
      releaseGroup: group,
      animeTitle: cleanTitle.isNotEmpty ? cleanTitle : rawTitle,
      episode: episode,
      resolution: resolution,
      videoCodec: codec,
    );
  }
}
