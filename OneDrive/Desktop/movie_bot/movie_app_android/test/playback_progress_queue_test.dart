import 'package:flutter_test/flutter_test.dart';
import 'package:movie_app_android/player/playback_progress_queue.dart';

void main() {
  group('PlaybackProgressQueue', () {
    test('keeps the latest position when a backward seek happens during a save', () {
      final queue = PlaybackProgressQueue();
      queue.record(const Duration(minutes: 42));
      queue.record(const Duration(minutes: 12));
      expect(queue.takeLatest(), const Duration(minutes: 12));
      expect(queue.takeLatest(), isNull);
    });

    test('keeps only the newest update when several positions arrive', () {
      final queue = PlaybackProgressQueue();
      queue.record(const Duration(minutes: 10));
      queue.record(const Duration(minutes: 20));
      queue.record(const Duration(minutes: 5));
      expect(queue.takeLatest(), const Duration(minutes: 5));
    });

    test('clear removes a pending position', () {
      final queue = PlaybackProgressQueue();
      queue.record(const Duration(minutes: 7));
      queue.clear();
      expect(queue.takeLatest(), isNull);
    });
  });
}
