import 'dart:convert';
import 'dart:io';
import 'download_models.dart';

class CheckpointManager {
  final File checkpointFile;
  final File partialFile;

  CheckpointManager({
    required this.checkpointFile,
    required this.partialFile,
  });

  Future<bool> canResume({required int expectedTotalBytes, String? etag}) async {
    if (!await checkpointFile.exists() || !await partialFile.exists()) {
      return false;
    }

    try {
      final jsonStr = await checkpointFile.readAsString();
      final data = jsonDecode(jsonStr) as Map<String, dynamic>;
      final savedTotal = data['totalBytes'] as int?;
      final savedEtag = data['etag'] as String?;

      if (savedTotal != expectedTotalBytes) return false;
      if (etag != null && savedEtag != null && etag != savedEtag) return false;

      final stat = await partialFile.stat();
      if (stat.size < expectedTotalBytes) return false;

      return true;
    } catch (_) {
      return false;
    }
  }

  Future<List<PartRange>?> loadParts() async {
    try {
      final jsonStr = await checkpointFile.readAsString();
      final data = jsonDecode(jsonStr) as Map<String, dynamic>;
      final list = data['parts'] as List<dynamic>;
      return list.map((item) => PartRange.fromJson(item as Map<String, dynamic>)).toList();
    } catch (_) {
      return null;
    }
  }

  Future<void> save({
    required int totalBytes,
    required String url,
    String? etag,
    required List<PartRange> parts,
  }) async {
    final data = {
      'totalBytes': totalBytes,
      'url': url,
      'etag': etag,
      'parts': parts.map((p) => p.toJson()).toList(),
      'updatedAt': DateTime.now().toIso8601String(),
    };
    final tmp = File('${checkpointFile.path}.tmp');
    await tmp.writeAsString(jsonEncode(data));
    await tmp.rename(checkpointFile.path);
  }

  Future<void> cleanup() async {
    if (await checkpointFile.exists()) {
      await checkpointFile.delete();
    }
  }
}
