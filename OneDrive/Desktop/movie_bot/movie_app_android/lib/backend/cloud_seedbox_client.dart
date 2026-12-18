import 'dart:math';

import 'package:supabase_flutter/supabase_flutter.dart';

/// Authenticated client for the NightFlix Cloud Seedbox Edge Function.
///
/// Only the Supabase publishable key and the signed-in user's session are used
/// by this client. Seedbox credentials and source locators never leave the
/// server-side Edge Function in responses.
class CloudSeedboxClient {
  final SupabaseClient client;

  const CloudSeedboxClient(this.client);

  bool get isSignedIn => client.auth.currentUser != null;

  Future<List<CloudSeedboxJob>> listJobs() async {
    final data = await _invoke({'action': 'list'});
    final rows = data['jobs'];
    if (rows is! List) return const [];
    return rows
        .whereType<Map>()
        .map((row) => CloudSeedboxJob.fromJson(Map<String, dynamic>.from(row)))
        .toList(growable: false);
  }

  Future<CloudSeedboxJob> getJob(String jobId) async {
    final data = await _invoke({'action': 'get', 'job_id': jobId});
    return CloudSeedboxJob.fromJson(_jobMap(data));
  }

  /// Submits a source locator to the authenticated server-side adapter.
  ///
  /// The current Oracle endpoint must be configured to validate the
  /// X-NightFlix-Token header before this request can be enabled in production.
  Future<CloudSeedboxJob> createJob({
    required String sourceRef,
    required String title,
    String? clientRequestId,
  }) async {
    if (!sourceRef.startsWith('magnet:?')) {
      throw ArgumentError.value(sourceRef, 'sourceRef', 'Expected a supported magnet URI.');
    }
    final data = await _invoke({
      'action': 'create',
      'source_ref': sourceRef,
      'title': title,
      'client_request_id': clientRequestId ?? _newUuid(),
    });
    return CloudSeedboxJob.fromJson(_jobMap(data));
  }

  Future<CloudSeedboxJob> refreshJob(String jobId) async {
    final data = await _invoke({'action': 'refresh', 'job_id': jobId});
    return CloudSeedboxJob.fromJson(_jobMap(data));
  }

  /// The current remote API has no documented cancellation endpoint.
  /// The Edge Function returns a clear 501 rather than falsely marking a
  /// still-running remote transfer as cancelled.
  Future<void> cancelJob(String jobId) async {
    await _invoke({'action': 'cancel', 'job_id': jobId});
  }

  Future<Map<String, dynamic>> _invoke(Map<String, dynamic> body) async {
    if (!isSignedIn) {
      throw StateError('Sign in to NightFlix before using Cloud Seedbox.');
    }
    final response = await client.functions.invoke(
      'cloud-seedbox',
      body: body,
    );
    if (response.data is! Map) {
      throw StateError('Cloud Seedbox returned an invalid response.');
    }
    final data = Map<String, dynamic>.from(response.data as Map);
    if (response.status >= 400 || data.containsKey('error')) {
      throw CloudSeedboxException(
        data['error']?.toString() ?? 'cloud_seedbox_request_failed',
        data['message']?.toString(),
        response.status,
      );
    }
    return data;
  }

  Map<String, dynamic> _jobMap(Map<String, dynamic> response) {
    final job = response['job'];
    if (job is! Map) throw StateError('Cloud Seedbox did not return a job.');
    return Map<String, dynamic>.from(job);
  }

  String _newUuid() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }
}

class CloudSeedboxJob {
  final String id;
  final String clientRequestId;
  final String title;
  final String status;
  final double progress;
  final int completedBytes;
  final int totalBytes;
  final String? remoteJobId;
  final String? errorCode;
  final String? errorMessage;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final DateTime? lastPolledAt;

  const CloudSeedboxJob({
    required this.id,
    required this.clientRequestId,
    required this.title,
    required this.status,
    required this.progress,
    required this.completedBytes,
    required this.totalBytes,
    this.remoteJobId,
    this.errorCode,
    this.errorMessage,
    this.createdAt,
    this.updatedAt,
    this.lastPolledAt,
  });

  factory CloudSeedboxJob.fromJson(Map<String, dynamic> json) {
    int asInt(dynamic value) => value is num ? value.toInt() : int.tryParse('$value') ?? 0;
    double asDouble(dynamic value) => value is num ? value.toDouble() : double.tryParse('$value') ?? 0;
    DateTime? asDate(dynamic value) =>
        value is String ? DateTime.tryParse(value) : null;

    return CloudSeedboxJob(
      id: json['id']?.toString() ?? '',
      clientRequestId: json['client_request_id']?.toString() ?? '',
      title: json['display_title']?.toString() ?? '',
      status: json['status']?.toString() ?? 'unknown',
      progress: asDouble(json['progress']).clamp(0, 100).toDouble(),
      completedBytes: asInt(json['completed_bytes']),
      totalBytes: asInt(json['total_bytes']),
      remoteJobId: json['remote_job_id']?.toString(),
      errorCode: json['error_code']?.toString(),
      errorMessage: json['error_message']?.toString(),
      createdAt: asDate(json['created_at']),
      updatedAt: asDate(json['updated_at']),
      lastPolledAt: asDate(json['last_polled_at']),
    );
  }
}

class CloudSeedboxException implements Exception {
  final String code;
  final String? message;
  final int statusCode;

  const CloudSeedboxException(this.code, this.message, this.statusCode);

  @override
  String toString() => message == null ? code : '$code: $message';
}
