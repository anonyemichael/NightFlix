import 'dart:math';
import 'package:supabase_flutter/supabase_flutter.dart';

class CloudSeedboxClient {
  final SupabaseClient client;
  const CloudSeedboxClient(this.client);
  bool get isSignedIn => client.auth.currentUser != null;

  Future<List<CloudSeedboxJob>> listJobs() async {
    final data = await _invoke({'action': 'list'});
    final rows = data['jobs'];
    if (rows is! List) return const [];
    return rows.whereType<Map>().map((row) =>
      CloudSeedboxJob.fromJson(Map<String, dynamic>.from(row))).toList(growable: false);
  }

  Future<CloudSeedboxJob> createJob({required String sourceUrl, required String title}) async {
    final data = await _invoke({
      'action': 'create',
      'source_url': sourceUrl.trim(),
      'title': title.trim(),
      'client_request_id': _uuidV4(),
    });
    return CloudSeedboxJob.fromJson(_jobMap(data));
  }

  Future<CloudSeedboxJob> refreshJob(String id) async =>
    CloudSeedboxJob.fromJson(_jobMap(await _invoke({'action': 'get', 'job_id': id})));

  Future<CloudSeedboxJob> cancelJob(String id) async =>
    CloudSeedboxJob.fromJson(_jobMap(await _invoke({'action': 'cancel', 'job_id': id})));

  Future<String> getDownloadUrl(String id) async {
    final data = await _invoke({'action': 'download', 'job_id': id});
    final url = data['signed_url'];
    if (url is! String || url.isEmpty) throw StateError('Download link is unavailable.');
    return url;
  }

  Future<Map<String, dynamic>> _invoke(Map<String, dynamic> body) async {
    if (!isSignedIn) throw StateError('Sign in before using cloud downloads.');
    final response = await client.functions.invoke('cloud-seedbox', body: body);
    if (response.data is! Map) throw StateError('Cloud service returned an invalid response.');
    final data = Map<String, dynamic>.from(response.data as Map);
    if (response.status >= 400 || data.containsKey('error')) {
      throw CloudSeedboxException(data['error']?.toString() ?? 'cloud_job_request_failed',
        data['message']?.toString(), response.status);
    }
    return data;
  }

  Map<String, dynamic> _jobMap(Map<String, dynamic> data) {
    final job = data['job'];
    if (job is! Map) throw StateError('Cloud service did not return a job.');
    return Map<String, dynamic>.from(job);
  }

  String _uuidV4() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }
}

class CloudSeedboxJob {
  final String id, clientRequestId, title, status;
  final double progress;
  final int completedBytes, totalBytes;
  final String? storagePath, errorCode, errorMessage;
  const CloudSeedboxJob({required this.id, required this.clientRequestId, required this.title,
    required this.status, required this.progress, required this.completedBytes, required this.totalBytes,
    this.storagePath, this.errorCode, this.errorMessage});

  bool get isActive => const {'pending_dispatch','queued','preparing','running','cancel_requested'}.contains(status);
  bool get isCompleted => status == 'completed' && storagePath != null;

  factory CloudSeedboxJob.fromJson(Map<String, dynamic> j) {
    int asInt(dynamic v) => v is num ? v.toInt() : int.tryParse('$v') ?? 0;
    double asDouble(dynamic v) => v is num ? v.toDouble() : double.tryParse('$v') ?? 0;
    return CloudSeedboxJob(
      id: j['id']?.toString() ?? '',
      clientRequestId: j['client_request_id']?.toString() ?? '',
      title: j['display_title']?.toString() ?? '',
      status: j['status']?.toString() ?? 'unknown',
      progress: asDouble(j['progress']).clamp(0, 100).toDouble(),
      completedBytes: asInt(j['completed_bytes']),
      totalBytes: asInt(j['total_bytes']),
      storagePath: j['storage_path']?.toString(),
      errorCode: j['error_code']?.toString(),
      errorMessage: j['error_message']?.toString(),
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
