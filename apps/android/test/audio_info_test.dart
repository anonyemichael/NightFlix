import 'package:flutter_test/flutter_test.dart';
import 'package:movie_app_android/backend/sources.dart';

void main() {
  test('dub/sub and audio codec labels match the PC backend', () {
    final web = Sources.audioInfo('Show.S01E02.1080p.WEB-DL.DDP5.1.H.264-NTb', '🇬🇧');
    expect(web['audio'], 'Original');
    expect(web['audioCodec'], 'EAC3');
    expect(web['audioOk'], false);
    expect(web['langs'], ['English']);

    final anime = Sources.audioInfo('[SubsPlease] Frieren - 05 (1080p) Dual Audio');
    expect(anime['isDub'], true);
    expect(anime['audioOk'], true);

    final yts = Sources.audioInfo('Movie.2020.1080p.BluRay.x264.AAC-YTS');
    expect(yts['audioCodec'], 'AAC');
    expect(yts['isDub'], false);

    final unlabeled = Sources.audioInfo('wednesday.s01e03.1080p.web.h264-ggez');
    expect(unlabeled['audioCodec'], 'EAC3?');
  });
}
