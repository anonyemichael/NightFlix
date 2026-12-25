/// Coalesces progress writes while storage is busy.
///
/// The most recently observed position wins, including backward seeks.
class PlaybackProgressQueue {
  Duration? _latest;

  void record(Duration position) {
    _latest = position;
  }

  Duration? takeLatest() {
    final value = _latest;
    _latest = null;
    return value;
  }

  void clear() {
    _latest = null;
  }
}
