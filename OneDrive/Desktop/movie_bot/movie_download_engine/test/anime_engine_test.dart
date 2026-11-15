import 'package:test/test.dart';
import 'package:movie_download_engine/movie_download_engine.dart';

void main() {
  group('Anime Engine & Anitomy Title Parser Tests', () {
    test('Parses standard anime release titles correctly', () {
      const raw1 = '[SubsPlease] Jujutsu Kaisen - 24 (1080p) [7E14C1A8].mkv';
      final p1 = AnitomyParser.parse(raw1);

      expect(p1.releaseGroup, 'SubsPlease');
      expect(p1.animeTitle, 'Jujutsu Kaisen');
      expect(p1.episode, '24');
      expect(p1.resolution, 1080);

      const raw2 = '[Erai-raws] Shingeki no Kyojin The Final Season - 16 [720p][HEVC].mkv';
      final p2 = AnitomyParser.parse(raw2);

      expect(p2.releaseGroup, 'Erai-raws');
      expect(p2.animeTitle, 'Shingeki no Kyojin The Final Season');
      expect(p2.episode, '16');
      expect(p2.resolution, 720);
      expect(p2.videoCodec, 'HEVC');
    });

    test('Queries AniList GraphQL client for metadata', () async {
      final anilist = AniListAnimeResolver();
      final results = await anilist.search('Demon Slayer');

      expect(results, isNotEmpty);
      print('AniList Search Results for Demon Slayer: ${results.map((r) => r.title).toList()}');
      final hasDemonSlayer = results.any((r) => r.title.toLowerCase().contains('demon slayer') || r.title.toLowerCase().contains('kimetsu'));
      expect(hasDemonSlayer, isTrue);
    });

    test('Queries Nyaa Anime RSS engine for releases', () async {
      final nyaa = NyaaAnimeResolver();
      final results = await nyaa.search('Attack on Titan 1080p');

      expect(results, isNotEmpty);
      final top = results.first;
      expect(top.source, 'nyaa');
      expect(top.detailPath, isNotNull);
      expect(top.detailPath, contains('.torrent'));

      final resolved = await nyaa.resolve(top);
      expect(resolved.torrentUrl, isNotNull);
      expect(resolved.torrentUrl, startsWith('http'));
    });
  });
}
