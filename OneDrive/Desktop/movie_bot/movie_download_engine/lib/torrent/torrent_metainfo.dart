import 'dart:convert';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'bencode.dart';

class TorrentFileInfo {
  final String path;
  final int length;

  const TorrentFileInfo({required this.path, required this.length});
}

class TorrentMetaInfo {
  final Uint8List infoHash;
  final String name;
  final int pieceLength;
  final List<Uint8List> pieceHashes;
  final int totalLength;
  final List<TorrentFileInfo> files;
  final List<String> trackers;
  final String? comment;
  final String? createdBy;

  TorrentMetaInfo({
    required this.infoHash,
    required this.name,
    required this.pieceLength,
    required this.pieceHashes,
    required this.totalLength,
    required this.files,
    required this.trackers,
    this.comment,
    this.createdBy,
  });

  String get infoHashHex => infoHash.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

  String get urlEncodedInfoHash => infoHash.map((b) => '%${b.toRadixString(16).padLeft(2, '0')}').join();

  int get pieceCount => pieceHashes.length;

  int getPieceLength(int pieceIndex) {
    if (pieceIndex < pieceCount - 1) {
      return pieceLength;
    }
    final remainder = totalLength % pieceLength;
    return remainder == 0 ? pieceLength : remainder;
  }

  static TorrentMetaInfo parse(Uint8List torrentBytes) {
    final decoded = BencodeDecoder.decode(torrentBytes);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Root torrent element must be a dictionary');
    }

    final infoMap = decoded['info'];
    if (infoMap is! Map<String, dynamic>) {
      throw const FormatException('Missing or invalid "info" dictionary in torrent');
    }

    // Compute canonical info_hash (SHA-1 of the bencoded info dictionary)
    final bencodedInfo = BencodeEncoder.encode(infoMap);
    final hashDigest = sha1.convert(bencodedInfo);
    final infoHash = Uint8List.fromList(hashDigest.bytes);

    final pieceLength = infoMap['piece length'] as int? ?? (infoMap['piecelength'] as int? ?? 0);
    final rawPieces = infoMap['pieces'];
    if (rawPieces is! Uint8List) {
      throw const FormatException('Invalid or missing "pieces" byte array in torrent info');
    }
    if (rawPieces.length % 20 != 0) {
      throw const FormatException('Pieces length must be a multiple of 20 bytes (SHA-1)');
    }

    final pieceHashes = <Uint8List>[];
    for (var i = 0; i < rawPieces.length; i += 20) {
      pieceHashes.add(rawPieces.sublist(i, i + 20));
    }

    final rawName = infoMap['name'];
    final name = rawName is Uint8List ? utf8.decode(rawName, allowMalformed: true) : rawName?.toString() ?? 'Unnamed';

    int totalLength = 0;
    final files = <TorrentFileInfo>[];

    if (infoMap.containsKey('files')) {
      // Multi-file torrent
      final fileList = infoMap['files'] as List<dynamic>? ?? [];
      for (final f in fileList) {
        final fMap = f as Map<String, dynamic>;
        final fLen = fMap['length'] as int? ?? 0;
        final pathList = fMap['path'] as List<dynamic>? ?? [];
        final pathStr = pathList.map((p) {
          return p is Uint8List ? utf8.decode(p, allowMalformed: true) : p.toString();
        }).join('/');

        totalLength += fLen;
        files.add(TorrentFileInfo(path: pathStr, length: fLen));
      }
    } else {
      // Single-file torrent
      totalLength = infoMap['length'] as int? ?? 0;
      files.add(TorrentFileInfo(path: name, length: totalLength));
    }

    // Extract trackers
    final trackerSet = <String>{};
    final mainAnnounce = decoded['announce'];
    if (mainAnnounce != null) {
      final announceStr = mainAnnounce is Uint8List
          ? utf8.decode(mainAnnounce, allowMalformed: true)
          : mainAnnounce.toString();
      if (announceStr.isNotEmpty) trackerSet.add(announceStr);
    }

    final announceList = decoded['announce-list'] as List<dynamic>?;
    if (announceList != null) {
      for (final tier in announceList) {
        if (tier is List) {
          for (final tr in tier) {
            final trStr = tr is Uint8List ? utf8.decode(tr, allowMalformed: true) : tr.toString();
            if (trStr.isNotEmpty) trackerSet.add(trStr);
          }
        }
      }
    }

    // Default open community trackers if none present
    if (trackerSet.isEmpty) {
      trackerSet.addAll([
        'udp://tracker.opentrackr.org:1337/announce',
        'udp://open.stealth.si:80/announce',
        'http://tracker.openbittorrent.com:80/announce',
      ]);
    }

    final rawComment = decoded['comment'];
    final comment = rawComment is Uint8List ? utf8.decode(rawComment, allowMalformed: true) : rawComment?.toString();

    final rawCreatedBy = decoded['created by'];
    final createdBy = rawCreatedBy is Uint8List ? utf8.decode(rawCreatedBy, allowMalformed: true) : rawCreatedBy?.toString();

    return TorrentMetaInfo(
      infoHash: infoHash,
      name: name,
      pieceLength: pieceLength,
      pieceHashes: pieceHashes,
      totalLength: totalLength,
      files: files,
      trackers: trackerSet.toList(),
      comment: comment,
      createdBy: createdBy,
    );
  }
}
