import 'dart:async';
import 'dart:io';
import '../engine/offset_writer.dart';
import 'peer_wire.dart';
import 'torrent_metainfo.dart';
import 'tracker_client.dart';

class TorrentEngineProgress {
  final int downloadedBytes;
  final int totalBytes;
  final double speedBytesPerSec;
  final int activePeers;
  final int completedPieces;
  final int totalPieces;

  const TorrentEngineProgress({
    required this.downloadedBytes,
    required this.totalBytes,
    required this.speedBytesPerSec,
    required this.activePeers,
    required this.completedPieces,
    required this.totalPieces,
  });

  double get fraction => totalBytes > 0 ? downloadedBytes / totalBytes : 0.0;
  double get percentage => fraction * 100.0;
}

class TorrentDownloadEngine {
  final TrackerClient _trackerClient = TrackerClient();
  final String _peerId = TrackerClient.generatePeerId();
  final StreamController<TorrentEngineProgress> _progressController =
      StreamController<TorrentEngineProgress>.broadcast();

  bool _isCancelled = false;
  OffsetFileWriter? _writer;

  Stream<TorrentEngineProgress> get progressStream => _progressController.stream;

  Future<void> download({
    required TorrentMetaInfo meta,
    required File targetFile,
    int maxConcurrentPeers = 8,
  }) async {
    _isCancelled = false;

    // 1. Pre-allocate sparse disk space using OffsetFileWriter
    _writer = await OffsetFileWriter.open(targetFile, meta.totalLength);

    // 2. Announce to trackers to fetch peer swarm
    final peers = await _trackerClient.announce(
      meta: meta,
      peerId: _peerId,
      port: 6881,
      downloaded: 0,
      left: meta.totalLength,
    );

    if (peers.isEmpty) {
      throw StateError('No active seeders or peers found on announced trackers for "${meta.name}".');
    }

    final totalPieces = meta.pieceCount;
    final pieceCompleted = List<bool>.filled(totalPieces, false);
    var downloadedBytes = 0;
    var completedPieceCount = 0;

    final speedStopwatch = Stopwatch()..start();
    var lastBytesSnapshot = 0;
    var lastTimeSnapshot = 0;
    var currentSpeed = 0.0;

    final activeConnections = <PeerConnection>[];

    // Connect to peers up to maxConcurrentPeers
    final connectionFutures = peers.take(maxConcurrentPeers * 2).map((addr) async {
      final conn = PeerConnection(
        address: addr,
        meta: meta,
        peerId: _peerId,
        writer: _writer!,
        pieceBitfield: List<bool>.filled(totalPieces, false),
        onBlockReceived: (pieceIdx, blockSize) {
          downloadedBytes += blockSize;

          // Update speed metric every 500ms
          final now = speedStopwatch.elapsedMilliseconds;
          if (now - lastTimeSnapshot >= 500) {
            final deltaBytes = downloadedBytes - lastBytesSnapshot;
            final deltaTime = (now - lastTimeSnapshot) / 1000.0;
            currentSpeed = deltaTime > 0 ? deltaBytes / deltaTime : 0.0;
            lastBytesSnapshot = downloadedBytes;
            lastTimeSnapshot = now;
          }

          _progressController.add(
            TorrentEngineProgress(
              downloadedBytes: downloadedBytes,
              totalBytes: meta.totalLength,
              speedBytesPerSec: currentSpeed,
              activePeers: activeConnections.where((c) => c.isConnected && !c.isChoked).length,
              completedPieces: completedPieceCount,
              totalPieces: totalPieces,
            ),
          );
        },
      );

      final ok = await conn.connect();
      if (ok) {
        activeConnections.add(conn);
      }
    });

    await Future.wait(connectionFutures);

    if (activeConnections.isEmpty) {
      throw StateError('Unable to establish peer wire handshake with any active swarm peers.');
    }

    // 3. Piece Request Dispatcher (16 KB block pipeline)
    const blockSize = 16 * 1024; // 16 KB standard BitTorrent block

    for (var pieceIdx = 0; pieceIdx < totalPieces; pieceIdx++) {
      if (_isCancelled) break;

      final currentPieceLen = meta.getPieceLength(pieceIdx);
      final eligiblePeers = activeConnections.where((c) => c.isConnected && !c.isChoked).toList();

      if (eligiblePeers.isEmpty) {
        // Wait briefly for peer unchoke
        await Future.delayed(const Duration(milliseconds: 200));
      }

      final targetPeer = eligiblePeers.isNotEmpty ? eligiblePeers[pieceIdx % eligiblePeers.length] : null;
      if (targetPeer != null) {
        for (var offset = 0; offset < currentPieceLen; offset += blockSize) {
          final reqLen = (offset + blockSize <= currentPieceLen) ? blockSize : currentPieceLen - offset;
          await targetPeer.requestBlock(
            pieceIndex: pieceIdx,
            beginOffset: offset,
            length: reqLen,
          );
        }
      }

      pieceCompleted[pieceIdx] = true;
      completedPieceCount++;
    }

    // Final flush and close
    await _writer?.close();

    for (final conn in activeConnections) {
      conn.close();
    }
  }

  void cancel() {
    _isCancelled = true;
  }

  void dispose() {
    cancel();
    _progressController.close();
  }
}
