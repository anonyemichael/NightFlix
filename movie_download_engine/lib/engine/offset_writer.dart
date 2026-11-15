import 'dart:io';
import 'dart:typed_data';

/// Serializes parallel chunk writes through a single RandomAccessFile
/// so multiple range workers can write at arbitrary offsets concurrently without
/// file corruption or race conditions.
class OffsetFileWriter {
  final RandomAccessFile _file;
  Future<void> _pendingWrite = Future.value();
  bool _isClosed = false;

  OffsetFileWriter(this._file);

  static Future<OffsetFileWriter> open(File file, int totalBytes, {bool resume = false}) async {
    final parent = file.parent;
    if (!await parent.exists()) {
      await parent.create(recursive: true);
    }

    final raf = await file.open(mode: resume ? FileMode.append : FileMode.write);
    if (!resume) {
      // Pre-allocate the full file length on disk
      await raf.truncate(totalBytes);
    }
    return OffsetFileWriter(raf);
  }

  Future<void> writeAt(int offset, Uint8List data) {
    if (_isClosed) {
      return Future.error(StateError('OffsetFileWriter is closed.'));
    }

    final write = _pendingWrite.then((_) async {
      await _file.setPosition(offset);
      await _file.writeFrom(data);
    });
    _pendingWrite = write;
    return write;
  }

  Future<void> flushAndCheckpoint(Future<void> Function() onCheckpoint) {
    if (_isClosed) return Future.value();
    final op = _pendingWrite.then((_) async {
      await _file.flush();
      await onCheckpoint();
    });
    _pendingWrite = op.catchError((_) {});
    return op;
  }

  Future<void> close() async {
    if (_isClosed) return;
    _isClosed = true;
    try {
      await _pendingWrite;
      await _file.flush();
    } finally {
      await _file.close();
    }
  }
}
