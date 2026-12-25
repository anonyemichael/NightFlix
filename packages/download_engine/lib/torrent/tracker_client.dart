import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'bencode.dart';
import 'torrent_metainfo.dart';

class PeerAddress {
  final String ip;
  final int port;

  const PeerAddress(this.ip, this.port);

  @override
  String toString() => '$ip:$port';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PeerAddress && runtimeType == other.runtimeType && ip == other.ip && port == other.port;

  @override
  int get hashCode => ip.hashCode ^ port.hashCode;
}

class TrackerAnnounceResult {
  final List<PeerAddress> peers;
  final int interval;
  final int? seeders;
  final int? leechers;

  const TrackerAnnounceResult({
    required this.peers,
    this.interval = 1800,
    this.seeders,
    this.leechers,
  });
}

class TrackerClient {
  final Dio _dio = Dio(BaseOptions(
    responseType: ResponseType.bytes,
    connectTimeout: const Duration(seconds: 6),
    receiveTimeout: const Duration(seconds: 8),
  ));

  static String generatePeerId() {
    final rand = Random();
    const chars = '0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ';
    final randomSuffix = List.generate(12, (_) => chars[rand.nextInt(chars.length)]).join();
    return '-AG2026-$randomSuffix';
  }

  Future<List<PeerAddress>> announce({
    required TorrentMetaInfo meta,
    required String peerId,
    required int port,
    int downloaded = 0,
    int? left,
  }) async {
    final allPeers = <PeerAddress>{};
    final bytesLeft = left ?? meta.totalLength - downloaded;

    // Concurrently announce across the first 4 available trackers
    final trackerTasks = meta.trackers.take(4).map((trackerUrl) async {
      try {
        final uri = Uri.parse(trackerUrl);
        if (uri.scheme == 'http' || uri.scheme == 'https') {
          final res = await _announceHttp(
            trackerUri: uri,
            meta: meta,
            peerId: peerId,
            port: port,
            downloaded: downloaded,
            left: bytesLeft,
          );
          return res.peers;
        } else if (uri.scheme == 'udp') {
          final res = await _announceUdp(
            trackerUri: uri,
            meta: meta,
            peerId: peerId,
            port: port,
            downloaded: downloaded,
            left: bytesLeft,
          );
          return res.peers;
        }
      } catch (_) {}
      return <PeerAddress>[];
    });

    final results = await Future.wait(trackerTasks);
    for (final list in results) {
      allPeers.addAll(list);
    }

    return allPeers.toList();
  }

  Future<TrackerAnnounceResult> _announceHttp({
    required Uri trackerUri,
    required TorrentMetaInfo meta,
    required String peerId,
    required int port,
    required int downloaded,
    required int left,
  }) async {
    // Construct raw query to preserve exact raw binary percent-encoding of info_hash
    final base = trackerUri.toString().split('?').first;
    final query =
        'info_hash=${meta.urlEncodedInfoHash}&peer_id=$peerId&port=$port&uploaded=0&downloaded=$downloaded&left=$left&compact=1&event=started';
    final fullUrl = '$base?$query';

    final res = await _dio.get(fullUrl);
    final bytes = Uint8List.fromList(res.data as List<int>);
    final decoded = BencodeDecoder.decode(bytes);

    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Tracker response is not a valid dictionary');
    }

    final peersRaw = decoded['peers'];
    final peersList = <PeerAddress>[];

    if (peersRaw is Uint8List) {
      // Compact peer format: 6 bytes per peer (4 bytes IPv4 + 2 bytes port)
      for (var i = 0; i + 6 <= peersRaw.length; i += 6) {
        final ip = '${peersRaw[i]}.${peersRaw[i + 1]}.${peersRaw[i + 2]}.${peersRaw[i + 3]}';
        final p = (peersRaw[i + 4] << 8) | peersRaw[i + 5];
        if (p > 0) peersList.add(PeerAddress(ip, p));
      }
    } else if (peersRaw is List) {
      // Standard dictionary peer format
      for (final p in peersRaw) {
        if (p is Map<String, dynamic>) {
          final ip = p['ip']?.toString();
          final portVal = p['port'] as int?;
          if (ip != null && portVal != null) {
            peersList.add(PeerAddress(ip, portVal));
          }
        }
      }
    }

    final interval = decoded['interval'] as int? ?? 1800;
    return TrackerAnnounceResult(peers: peersList, interval: interval);
  }

  Future<TrackerAnnounceResult> _announceUdp({
    required Uri trackerUri,
    required TorrentMetaInfo meta,
    required String peerId,
    required int port,
    required int downloaded,
    required int left,
  }) async {
    final host = trackerUri.host;
    final trackerPort = trackerUri.port;
    if (trackerPort == 0) throw const FormatException('Invalid UDP tracker port');

    final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    final completer = Completer<TrackerAnnounceResult>();
    final transactionId = Random().nextInt(0x7FFFFFFF);

    try {
      final addresses = await InternetAddress.lookup(host);
      if (addresses.isEmpty) throw StateError('Could not resolve tracker host: $host');
      final targetAddr = addresses.first;

      // 1. Send UDP Connect Request (BEP 0015)
      // Protocol ID (0x41727101980), Action (0 = connect), Transaction ID
      final connectBuf = ByteData(16);
      connectBuf.setUint32(0, 0x00000417);
      connectBuf.setUint32(4, 0x27101980);
      connectBuf.setUint32(8, 0); // action: connect
      connectBuf.setUint32(12, transactionId);

      socket.send(connectBuf.buffer.asUint8List(), targetAddr, trackerPort);

      Timer(const Duration(seconds: 4), () {
        if (!completer.isCompleted) {
          completer.complete(const TrackerAnnounceResult(peers: []));
        }
      });

      socket.listen((RawSocketEvent event) {
        if (event == RawSocketEvent.read) {
          final datagram = socket.receive();
          if (datagram == null || datagram.data.length < 16) return;

          final data = ByteData.sublistView(Uint8List.fromList(datagram.data));
          final action = data.getUint32(0);
          final resTransId = data.getUint32(4);

          if (resTransId != transactionId) return;

          if (action == 0 && datagram.data.length >= 16) {
            // Connect Response -> Extract connection_id (64-bit)
            final connIdPart1 = data.getUint32(8);
            final connIdPart2 = data.getUint32(12);

            // 2. Send UDP Announce Request
            final announceBuf = ByteData(98);
            announceBuf.setUint32(0, connIdPart1);
            announceBuf.setUint32(4, connIdPart2);
            announceBuf.setUint32(8, 1); // action: announce
            announceBuf.setUint32(12, transactionId);

            // info_hash (20 bytes)
            for (var i = 0; i < 20; i++) {
              announceBuf.setUint8(16 + i, meta.infoHash[i]);
            }

            // peer_id (20 bytes)
            final peerIdBytes = Uint8List.fromList(peerId.codeUnits);
            for (var i = 0; i < 20; i++) {
              announceBuf.setUint8(36 + i, i < peerIdBytes.length ? peerIdBytes[i] : 0);
            }

            // downloaded (64-bit 0)
            announceBuf.setUint32(56, 0);
            announceBuf.setUint32(60, downloaded);

            // left (64-bit)
            announceBuf.setUint32(64, 0);
            announceBuf.setUint32(68, left);

            // uploaded (64-bit 0)
            announceBuf.setUint32(72, 0);
            announceBuf.setUint32(76, 0);

            // event: 2 = started, 0 = none
            announceBuf.setUint32(80, 2);
            // IP address: 0 (default)
            announceBuf.setUint32(84, 0);
            // Key
            announceBuf.setUint32(88, transactionId);
            // num_want: -1 (default)
            announceBuf.setInt32(92, -1);
            // port
            announceBuf.setUint16(96, port);

            socket.send(announceBuf.buffer.asUint8List(), targetAddr, trackerPort);
          } else if (action == 1 && datagram.data.length >= 20) {
            // Announce Response
            final interval = data.getUint32(8);
            final leechers = data.getUint32(12);
            final seeders = data.getUint32(16);

            final peersList = <PeerAddress>[];
            final rawBytes = datagram.data;
            for (var i = 20; i + 6 <= rawBytes.length; i += 6) {
              final ip = '${rawBytes[i]}.${rawBytes[i + 1]}.${rawBytes[i + 2]}.${rawBytes[i + 3]}';
              final p = (rawBytes[i + 4] << 8) | rawBytes[i + 5];
              if (p > 0) peersList.add(PeerAddress(ip, p));
            }

            if (!completer.isCompleted) {
              completer.complete(TrackerAnnounceResult(
                peers: peersList,
                interval: interval,
                seeders: seeders,
                leechers: leechers,
              ));
            }
          }
        }
      });

      return await completer.future;
    } finally {
      socket.close();
    }
  }
}
