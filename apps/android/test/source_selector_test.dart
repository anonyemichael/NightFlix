import 'package:flutter_test/flutter_test.dart';
import 'package:movie_app_android/backend/source_selector.dart';
import 'package:movie_app_android/backend/sources.dart';

void main() {
  group('SourceSelector ranking', () {
    test('prefers healthy compact 1080p over huge 24 GB remux', () {
      final ranked = SourceSelector.rankAll(
        isEpisode: false,
        raw: const [
          StreamCandidate(
            id: 'remux',
            title: 'Movie.2024.1080p.BluRay.REMUX.TrueHD',
            url: 'magnet:?xt=urn:btih:1111111111111111111111111111111111111111',
            sourceKind: 'torrent',
            quality: '1080p',
            sizeBytes: 24 * 1024 * 1024 * 1024,
            sizeLabel: '24 GB',
            seeds: 400,
            audioBucket: 'Original',
            audioLabel: 'Original audio',
            audioOk: false,
          ),
          StreamCandidate(
            id: 'compact',
            title: 'Movie.2024.1080p.WEBRip.x264.AAC',
            url: 'magnet:?xt=urn:btih:2222222222222222222222222222222222222222',
            sourceKind: 'torrent',
            quality: '1080p',
            sizeBytes: 1400 * 1024 * 1024,
            sizeLabel: '1.4 GB',
            seeds: 65,
            audioBucket: 'Original',
            audioLabel: 'Original audio',
            audioOk: true,
          ),
        ],
      );

      expect(ranked.first.id, 'compact');
      expect(ranked.last.id, 'remux');
    });

    test('skips 0-seed torrent in favor of healthy 720p', () {
      final ranked = SourceSelector.rankAll(
        isEpisode: false,
        raw: const [
          StreamCandidate(
            id: 'dead1080',
            title: 'Movie.1080p.x264.AAC',
            url: 'magnet:?xt=urn:btih:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
            sourceKind: 'torrent',
            quality: '1080p',
            sizeBytes: 1200 * 1024 * 1024,
            sizeLabel: '1.2 GB',
            seeds: 0,
            audioBucket: 'Original',
            audioLabel: 'Original audio',
          ),
          StreamCandidate(
            id: 'live720',
            title: 'Movie.720p.x264.AAC',
            url: 'magnet:?xt=urn:btih:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
            sourceKind: 'torrent',
            quality: '720p',
            sizeBytes: 800 * 1024 * 1024,
            sizeLabel: '800 MB',
            seeds: 32,
            audioBucket: 'Original',
            audioLabel: 'Original audio',
          ),
        ],
      );

      expect(ranked.first.id, 'live720');
    });

    test('prefers local file, then direct HTTP MP4, then torrent', () {
      final ranked = SourceSelector.rankAll(
        isEpisode: false,
        raw: const [
          StreamCandidate(
            id: 'bt',
            title: 'Movie.1080p.x264.AAC',
            url: 'magnet:?xt=urn:btih:cccccccccccccccccccccccccccccccccccccccc',
            sourceKind: 'torrent',
            quality: '1080p',
            sizeBytes: 1200 * 1024 * 1024,
            sizeLabel: '1.2 GB',
            seeds: 150,
            audioBucket: 'Original',
            audioLabel: 'Original audio',
          ),
          StreamCandidate(
            id: 'direct',
            title: 'Movie • 720p',
            url: 'https://cdn.example.com/movie.mp4',
            sourceKind: 'direct',
            quality: '720p',
            sizeBytes: 700 * 1024 * 1024,
            sizeLabel: '700 MB',
            seeds: 0,
            audioBucket: 'Original',
            audioLabel: 'Original audio',
          ),
          StreamCandidate(
            id: 'local',
            title: 'Movie.mp4',
            url: 'file:///storage/emulated/0/Download/NightFlix/Movie.mp4',
            sourceKind: 'local',
            quality: '720p',
            sizeBytes: 700 * 1024 * 1024,
            sizeLabel: '700 MB',
            seeds: 0,
            audioBucket: 'Original',
            audioLabel: 'On device',
          ),
        ],
      );

      expect(ranked.map((c) => c.id).toList(), ['local', 'direct', 'bt']);
    });

    test('does not auto-pick foreign dub over Original/English audio', () {
      final ranked = SourceSelector.rankAll(
        isEpisode: false,
        preferredAudio: 'Original',
        raw: const [
          StreamCandidate(
            id: 'fr_direct',
            title: 'Inception • 480p • French dub',
            url: 'https://cdn.example.com/fr.mp4',
            sourceKind: 'direct',
            quality: '480p',
            sizeBytes: 580 * 1024 * 1024,
            sizeLabel: '580 MB',
            seeds: 0,
            audioBucket: 'Dub',
            audioLabel: 'French dub',
          ),
          StreamCandidate(
            id: 'orig_720',
            title: 'Inception.2010.720p.x264.mkv',
            url: 'magnet:?xt=urn:btih:dddddddddddddddddddddddddddddddddddddddd',
            sourceKind: 'torrent',
            quality: '720p',
            sizeBytes: 1000 * 1024 * 1024,
            sizeLabel: '1.0 GB',
            seeds: 104,
            audioBucket: 'Original',
            audioLabel: 'Original audio',
          ),
        ],
      );
      expect(ranked.first.id, 'orig_720');
      expect(ranked.last.id, 'fr_direct');
    });

    test('recognizes 4K quality and exposes Sub/Dub & quality options', () {
      expect(SourceSelector.normalizeQuality('', 'Movie.2160p.4K.WEB-DL'), '2160p');
      final resolved = ResolvedSources(
        candidates: SourceSelector.rankAll(
          isEpisode: true,
          raw: const [
            StreamCandidate(
              id: 'sub1080',
              title: '[Group] Anime - 05 (1080p)',
              url: 'magnet:?xt=urn:btih:1000000000000000000000000000000000000001',
              sourceKind: 'torrent',
              quality: '1080p',
              sizeBytes: 350 * 1024 * 1024,
              sizeLabel: '350 MB',
              seeds: 50,
              audioBucket: 'Sub',
              audioLabel: 'Subbed',
            ),
            StreamCandidate(
              id: 'dub720',
              title: '[Group] Anime - 05 DUB (720p)',
              url: 'magnet:?xt=urn:btih:1000000000000000000000000000000000000002',
              sourceKind: 'torrent',
              quality: '720p',
              sizeBytes: 220 * 1024 * 1024,
              sizeLabel: '220 MB',
              seeds: 40,
              audioBucket: 'Dub',
              audioLabel: 'Dubbed',
            ),
            StreamCandidate(
              id: 'uhd',
              title: '[Group] Anime - 05 (2160p)',
              url: 'magnet:?xt=urn:btih:1000000000000000000000000000000000000003',
              sourceKind: 'torrent',
              quality: '2160p',
              sizeBytes: 900 * 1024 * 1024,
              sizeLabel: '900 MB',
              seeds: 20,
              audioBucket: 'Sub',
              audioLabel: 'Subbed',
            ),
          ],
        ),
      );

      expect(resolved.best?.id, 'dub720');
      expect(resolved.qualityOptions().map((c) => c.displayQuality).toList(), ['1080p', '720p', '4K']);
      expect(resolved.audioOptions().map((c) => c.audioBucket).toSet(), {'Sub', 'Dub'});
    });
  });

  group('animeEpisodeMatches', () {
    test('matches Nyaa absolute, SxxExx, 1x05 and EP formats accurately', () {
      expect(SourceSelector.animeEpisodeMatches('[SubsPlease] Frieren - 05 (1080p) [ABC123].mkv', season: 1, episode: 5), isTrue);
      expect(SourceSelector.animeEpisodeMatches('Frieren.S01E05.1080p.WEB.x264.mkv', season: 1, episode: 5), isTrue);
      expect(SourceSelector.animeEpisodeMatches('Frieren 1x05 720p.mkv', season: 1, episode: 5), isTrue);
      expect(SourceSelector.animeEpisodeMatches('Frieren EP05 1080p.mkv', season: 1, episode: 5), isTrue);
      expect(SourceSelector.animeEpisodeMatches('[SubsPlease] Frieren - 06 (1080p).mkv', season: 1, episode: 5), isFalse);
      expect(SourceSelector.animeEpisodeMatches('Frieren.S02E05.1080p.mkv', season: 1, episode: 5), isFalse);
    });
  });

  group('normalizeTitleBase', () {
    test('matches title with or without file extension and punctuation', () {
      expect(
        SourceSelector.normalizeTitleBase('Spider-Man: Into the Spider-Verse.mkv'),
        SourceSelector.normalizeTitleBase('Spider-Man Into the Spider-Verse'),
      );
    });
  });

  group('Sources.omniTitleMatches', () {
    test('rejects unrelated MovieBox fallback titles like Hexed', () {
      expect(Sources.omniTitleMatches('Avengers: Doomsday', 'Hexed'), isFalse);
      expect(Sources.omniTitleMatches('Avengers: Doomsday', 'Doomsday Avengers'), isFalse);
      expect(Sources.omniTitleMatches('Spider-Man: Brand New Day', 'Spider-Man: Brand New Day[Hindi] [Full movie]'), isFalse);
      expect(Sources.omniTitleMatches('Digger', 'Digger', year: '2026', candidateYear: '2021-06-17'), isFalse);
      expect(Sources.omniTitleMatches('Dune: Part Three', 'Hexed'), isFalse);
      expect(Sources.omniTitleMatches('Dune: Part Three', 'Dune: Part Two'), isFalse);
      expect(Sources.omniTitleMatches('Dune: Part Three', 'Dune'), isFalse);
      expect(Sources.omniTitleMatches('Inception', ''), isFalse);
    });

    test('accepts genuine exact or minor-punctuation title matches', () {
      expect(Sources.omniTitleMatches('Digger', 'Digger', year: '2026', candidateYear: '2026-10-02'), isTrue);
      expect(Sources.omniTitleMatches('Inception', 'Inception (2010)', year: '2010', candidateYear: '2010-07-16'), isTrue);
      expect(Sources.omniTitleMatches('Spider-Man: Brand New Day', 'Spider Man Brand New Day'), isTrue);
      expect(Sources.omniTitleMatches('Breaking Bad', 'Breaking Bad'), isTrue);
    });
  });

  group('SourceSelector.filterForDownload', () {
    test('hides fake readme.mkv, multi-audio bloat, and oversized files by default', () {
      final result = SourceSelector.filterForDownload(
        isEpisode: false,
        isAnime: false,
        const [
          StreamCandidate(
            id: 'fake',
            title: 'readme.mkv',
            url: 'magnet:?xt=urn:btih:1111111111111111111111111111111111111111',
            sourceKind: 'torrent',
            quality: '1080p',
            sizeBytes: 1350 * 1024 * 1024,
            sizeLabel: '1.35 GB',
            seeds: 40,
            audioBucket: 'Original',
            audioLabel: 'Original audio',
          ),
          StreamCandidate(
            id: 'multi',
            title: 'Dune.Part.Three.2026.MULTI.1080p.H264.AC3',
            url: 'magnet:?xt=urn:btih:2222222222222222222222222222222222222222',
            sourceKind: 'torrent',
            quality: '1080p',
            sizeBytes: 5560 * 1024 * 1024,
            sizeLabel: '5.56 GB',
            seeds: 60,
            audioBucket: 'Dub',
            audioLabel: 'Multi Audio',
          ),
          StreamCandidate(
            id: 'huge',
            title: 'Dune.Part.Three.2026.1080p.WEB-DL.x264',
            url: 'magnet:?xt=urn:btih:3333333333333333333333333333333333333333',
            sourceKind: 'torrent',
            quality: '1080p',
            sizeBytes: 7200 * 1024 * 1024,
            sizeLabel: '7.2 GB',
            seeds: 32,
            audioBucket: 'Original',
            audioLabel: 'Original audio',
          ),
          StreamCandidate(
            id: 'clean720',
            title: 'Dune.Part.Three.2026.720p.WEBRip.x264.AAC',
            url: 'magnet:?xt=urn:btih:4444444444444444444444444444444444444444',
            sourceKind: 'torrent',
            quality: '720p',
            sizeBytes: 900 * 1024 * 1024,
            sizeLabel: '900 MB',
            seeds: 85,
            audioBucket: 'Original',
            audioLabel: 'Original audio',
            audioCodec: 'AAC',
          ),
        ],
      );

      expect(result.items.map((c) => c.id).toList(), ['clean720']);
      expect(result.hiddenCount, 2); // multi + huge (fake readme.mkv dropped completely)
      expect(SourceSelector.friendlyAudioLabel(result.items.first), 'English');
      expect(SourceSelector.friendlyMetaLine(result.items.first), 'x264 • Single audio • AAC');
    });
  });
}
