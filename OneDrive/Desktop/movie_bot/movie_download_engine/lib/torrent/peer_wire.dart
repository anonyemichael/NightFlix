import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import '../engine/offset_writer.dart';
import 'torrent_metainfo.dart';
import 'tracker_client.dart';

class PeerMessage {
  static const int idChoke = 0;
  static const int idUnchoke = 1;
  static const int idInterested = 2;
  static const int idNotInterested = 3;
  static const int idHave = 4;
  static const int idBitfield = 5;
  static const int idRequest = 6;
  static const int idPiece = 7;
  static const int idCancel = 8;
}

class PeerConnection {
  final PeerAddress address;
  final TorrentMetaInfo meta;
  final String peerId;
  final OffsetFileWriter writer;
  final List<bool> pieceBitfield;
  final void Function(int pieceIndex, int bytes)? onBlockReceived;

  Socket? _socket;
  bool _choked = true;
  bool _handshakeComplete = false;
  final BytesBuilder _incomingBuffer = BytesBuilder(copy: false);

  PeerConnection({
    required this.address,
    required this.meta,
    required this.peerId,
    required this.writer,
    required this.pieceBitfield,
    this.onBlockReceived,
  });

  bool get isChoked => _choked;
  bool get isConnected => _socket != null && _handshakeComplete;

  Future<bool> connect({Duration timeout = const Duration(seconds: 5)}) async {
    try {
      _socket = await Socket.connect(address.ip, address.port, timeout: timeout);
      _sendHandshake();

      final completer = Completer<bool>();
      Timer(timeout, () {
        if (!completer.isCompleted) {
          close();
          completer.complete(false);
        }
      });

      _socket!.listen(
        (data) => _onData(data, completer),
        onError: (_) => close(),
        onDone: () => close(),
        cancelOnError: true,
      );

      return await completer.future;
    } catch (_) {
      close();
      return false;
    }
  }

  void _sendHandshake() {
    if (_socket == null) return;
    final buf = BytesBuilder(copy: false);
    // Protocol string length
    buf.add(const [19]);
    // Protocol identifier
    buf.add('BitTorrent protocol'.codeUnits);
    // 8 reserved bytes
    buf.add(List.filled(8, 0));
    // 20-byte info_hash
    buf.add(meta.infoHash);
    // 20-byte peer_id
    final pid = Uint8List(20);
    final pidChars = peerId.codeUnits;
    for (var i = 0; i < 20; i++) {
      pid[i] = i < pidChars.length ? pidChars[i] : 0;
    }
    buf.add(pid);

    _socket!.add(buf.toBytes());
  }

  void _sendInterested() {
    if (_socket == null) return;
    // Length: 1, ID: 2
    final data = ByteData(5);
    data.setUint32(0, 1);
    data.setUint8(4, PeerMessage.idInterested);
    _socket!.add(data.buffer.asUint8List());
  }

  Future<void> requestBlock({
    required int pieceIndex,
    required int beginOffset,
    required int length,
  }) async {
    if (_socket == null || _choked) return;
    final data = ByteData(17);
    data.setUint32(0, 13); // Length prefix
    data.setUint8(4, PeerMessage.idRequest);
    data.setUint32(5, pieceIndex);
    data.setUint32(9, beginOffset);
    data.setUint32(13, length);
    _socket!.add(data.buffer.asUint8List());
  }

  void _onData(Uint8List chunk, Completer<bool> handshakeCompleter) {
    _incomingBuffer.add(chunk);
    var bytes = _incomingBuffer.takeBytes();

    // 1. Check Handshake response (68 bytes minimum)
    if (!_handshakeComplete) {
      if (bytes.length < 68) {
        _incomingBuffer.add(bytes);
        return;
      }

      // Verify protocol header
      final pstrlen = bytes[0];
      if (pstrlen != 19) {
        close();
        if (!handshakeCompleter.isCompleted) handshakeCompleter.complete(false);
        return;
      }

      // Verify info_hash
      final receivedInfoHash = bytes.sublist(28, 48);
      for (var i = 0; i < 20; i++) {
        if (receivedInfoHash[i] != meta.infoHash[i]) {
          close();
          if (!handshakeCompleter.isCompleted) handshakeCompleter.complete(false);
          return;
        }
      }

      _handshakeComplete = true;
      if (!handshakeCompleter.isCompleted) handshakeCompleter.complete(true);

      _sendInterested();

      // Remaining bytes after 68-byte handshake are standard BitTorrent messages
      bytes = bytes.sublist(68);
    }

    // 2. Parse Standard Peer Messages: [4-byte length][1-byte id][payload]
    var offset = 0;
    while (offset + 4 <= bytes.length) {
      final msgLen = ByteData.sublistView(bytes, offset, offset + 4).getUint32(0);

      if (msgLen == 0) {
        // Keep-alive packet
        offset += 4;
        continue;
      }

      if (offset + 4 + msgLen > bytes.length) {
        // Message payload is partially received, wait for next socket read
        break;
      }

      final msgId = bytes[offset + 4];
      final payload = bytes.sublist(offset + 5, offset + 4 + msgLen);

      _handleMessage(msgId, payload);
      offset += 4 + msgLen;
    }

    if (offset < bytes.length) {
      _incomingBuffer.add(bytes.sublist(offset));
    }
  }

  void _handleMessage(int id, Uint8List payload) {
    switch (id) {
      case PeerMessage.idChoke:
        _choked = true;
        break;

      case PeerMessage.idUnchoke:
        _choked = false;
        break;

      case PeerMessage.idInterested:
        break;

      case PeerMessage.idHave:
        if (payload.length >= 4) {
          final pieceIdx = ByteData.sublistView(payload, 0, 4).getUint32(0);
          if (pieceIdx < pieceBitfield.length) {
            pieceBitfield[pieceIdx] = true;
          }
        }
        break;

      case PeerMessage.idBitfield:
        for (var i = 0; i < payload.length; i++) {
          final b = payload[i];
          for (var bit = 0; bit < 8; bit++) {
            final pieceIdx = i * 8 + bit;
            if (pieceIdx < pieceBitfield.length) {
              pieceBitfield[pieceIdx] = ((b >> (7 - bit)) & 1) == 1;
            }
          }
        }
        break;

      case PeerMessage.idPiece:
        if (payload.length >= 8) {
          final view = ByteData.sublistView(payload, 0, 8);
          final pieceIdx = view.getUint32(0);
          final begin = view.getUint32(4);
          final blockData = payload.sublist(8);

          // Calculate file byte offset and write directly to pre-allocated disk
          final fileOffset = (pieceIdx * meta.pieceLength) + begin;
          writer.writeAt(fileOffset, blockData);

          if (onBlockReceived != null) {
            onBlockReceived!(pieceIdx, blockData.length);
          }
        }
        break;
    }
  }

  void close() {
    try {
      _socket?.destroy();
    } catch (_) {}
    _socket = null;
    _handshakeComplete = false;
  }
}
