import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:test/test.dart';
import 'package:movie_download_engine/torrent/bencode.dart';
import 'package:movie_download_engine/torrent/torrent_metainfo.dart';

void main() {
  group('Torrent MetaInfo & Hash Validation Tests', () {
    test('Parses single-file torrent and computes canonical SHA-1 info_hash', () {
      final fakePiece1 = sha1.convert([1, 2, 3]).bytes;
      final fakePiece2 = sha1.convert([4, 5, 6]).bytes;
      final concatenatedPieces = Uint8List.fromList([...fakePiece1, ...fakePiece2]);

      final infoDict = {
        'length': 1024 * 1024 * 2, // 2 MB
        'name': 'sample_movie.mp4',
        'piece length': 1024 * 1024, // 1 MB
        'pieces': concatenatedPieces,
      };

      final torrentDict = {
        'announce': 'http://tracker.example.com/announce',
        'announce-list': [
          ['http://tracker.example.com/announce'],
          ['udp://tracker.opentrackr.org:1337/announce'],
        ],
        'comment': 'Test Torrent Creation',
        'created by': 'Antigravity Test Engine',
        'info': infoDict,
      };

      final torrentBytes = BencodeEncoder.encode(torrentDict);
      final meta = TorrentMetaInfo.parse(torrentBytes);

      // Verify canonical info_hash matches SHA-1 of bencoded info
      final expectedHash = sha1.convert(BencodeEncoder.encode(infoDict)).toString();
      expect(meta.infoHashHex, expectedHash);
      expect(meta.name, 'sample_movie.mp4');
      expect(meta.pieceLength, 1024 * 1024);
      expect(meta.pieceCount, 2);
      expect(meta.totalLength, 2 * 1024 * 1024);
      expect(meta.trackers, contains('http://tracker.example.com/announce'));
      expect(meta.trackers, contains('udp://tracker.opentrackr.org:1337/announce'));
      expect(meta.urlEncodedInfoHash.length, 60); // 20 bytes * 3 chars ('%xx')
    });
  });
}
