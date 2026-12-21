import 'package:flutter_test/flutter_test.dart';
import 'package:movie_app_android/backend/cloud_seedbox_client.dart';

void main() {
  group('CloudSeedboxJob', () {
    test('parses a complete job without exposing source locator fields', () {
      final job = CloudSeedboxJob.fromJson({
        'id': 'job-1',
        'client_request_id': 'request-1',
        'display_title': 'Sample video',
        'status': 'running',
        'progress': 42.5,
        'completed_bytes': 425,
        'total_bytes': 1000,
        'source_host': 'media.example',
        'error_code': null,
        'error_message': null,
      });

      expect(job.id, 'job-1');
      expect(job.title, 'Sample video');
      expect(job.status, 'running');
      expect(job.progress, 42.5);
      expect(job.completedBytes, 425);
      expect(job.totalBytes, 1000);
      expect(job.sourceHost, 'media.example');
    });

    test('applies safe defaults and clamps progress', () {
      final job = CloudSeedboxJob.fromJson({
        'id': 'job-2',
        'progress': 150,
        'completed_bytes': '12',
      });

      expect(job.id, 'job-2');
      expect(job.clientRequestId, '');
      expect(job.title, '');
      expect(job.status, 'unknown');
      expect(job.progress, 100);
      expect(job.completedBytes, 12);
      expect(job.totalBytes, 0);
      expect(job.sourceHost, isNull);
    });
  });

  test('CloudSeedboxException keeps a stable error code', () {
    const error = CloudSeedboxException(
      'seedbox_not_configured',
      'The Seedbox is not configured.',
      503,
    );

    expect(error.code, 'seedbox_not_configured');
    expect(error.statusCode, 503);
    expect(error.toString(), contains('seedbox_not_configured'));
  });
}
