class MovieCandidate {
  final String id;
  final String title;
  final String? releaseDate;
  final String? posterUrl;
  final String? detailPath;
  final double? rating;
  final List<String> genres;
  final String? description;
  final String source;

  const MovieCandidate({
    required this.id,
    required this.title,
    this.releaseDate,
    this.posterUrl,
    this.detailPath,
    this.rating,
    this.genres = const [],
    this.description,
    this.source = 'omnisave',
  });

  @override
  String toString() => '$title (${releaseDate?.split('-').first ?? 'N/A'}) [$source ID: $id]';
}

class ResolvedVideoStream {
  final String url;
  final int resolution;
  final int? sizeBytes;
  final String format;
  final bool isVip;
  final String? codecName;

  const ResolvedVideoStream({
    required this.url,
    required this.resolution,
    this.sizeBytes,
    this.format = 'mp4',
    this.isVip = false,
    this.codecName,
  });

  String get qualityLabel => '${resolution}p';
}

class SubtitleTrack {
  final String language;
  final String url;

  const SubtitleTrack({
    required this.language,
    required this.url,
  });
}

class MovieResolutionResult {
  final MovieCandidate movie;
  final List<ResolvedVideoStream> streams;
  final List<SubtitleTrack> subtitles;
  final ResolvedVideoStream? selectedStream;
  final String? torrentUrl;

  const MovieResolutionResult({
    required this.movie,
    required this.streams,
    this.subtitles = const [],
    this.selectedStream,
    this.torrentUrl,
  });
}

abstract class MovieSourceResolver {
  Future<List<MovieCandidate>> search(String query);
  Future<MovieResolutionResult> resolve(
    MovieCandidate candidate, {
    int preferredResolution = 720,
  });
}
