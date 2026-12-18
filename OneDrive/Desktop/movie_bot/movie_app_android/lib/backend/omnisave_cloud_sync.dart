import 'package:supabase_flutter/supabase_flutter.dart';

/// Cloud synchronization for OmniSave.
///
/// The caller owns local persistence and passes a complete local snapshot.
/// This service never initializes Supabase and never embeds project credentials.
/// It requires an authenticated Supabase session and relies on RLS for ownership.
class OmniSaveCloudSync {
  final SupabaseClient client;

  const OmniSaveCloudSync(this.client);

  bool get isSignedIn => client.auth.currentUser != null;

  /// Merges a local snapshot with the signed-in user's cloud snapshot.
  ///
  /// The newest updatedAt value wins for a matching id. Deleted rows are kept
  /// as tombstones (deletedAt) so a deletion can propagate to other devices.
  /// The returned list includes tombstones; the UI should hide rows with a
  /// non-null deletedAt while retaining them in local persistence.
  Future<List<Map<String, dynamic>>> sync(
    List<Map<String, dynamic>> localSnapshot,
  ) async {
    final user = client.auth.currentUser;
    if (user == null) {
      throw StateError('Sign in to NightFlix before syncing OmniSave.');
    }

    final remoteRows = await client
        .from('omnisave_links')
        .select()
        .eq('user_id', user.id);

    final merged = <String, Map<String, dynamic>>{};
    for (final row in remoteRows) {
      final item = _fromCloud(row);
      merged[item['id'] as String] = item;
    }

    for (final local in localSnapshot) {
      final id = local['id']?.toString();
      if (id == null || id.isEmpty) continue;
      final normalized = _normalizeLocal(local);
      final cloud = merged[id];
      if (cloud == null || _updatedAt(normalized).isAfter(_updatedAt(cloud))) {
        merged[id] = normalized;
      }
    }

    // De-duplicate the same normalized URL saved on different devices.
    final byUrl = <String, Map<String, dynamic>>{};
    for (final item in merged.values) {
      final key = item['normalizedUrl']?.toString() ?? item['id'].toString();
      final existing = byUrl[key];
      if (existing == null || _updatedAt(item).isAfter(_updatedAt(existing))) {
        byUrl[key] = item;
      }
    }
    final result = byUrl.values.toList()
      ..sort((a, b) => _updatedAt(b).compareTo(_updatedAt(a)));

    if (result.isNotEmpty) {
      await client.from('omnisave_links').upsert(
        result.map(_toCloud).toList(),
        onConflict: 'user_id,id',
      );
    }
    return result;
  }

  Map<String, dynamic> _normalizeLocal(Map<String, dynamic> row) {
    final now = DateTime.now().toUtc().toIso8601String();
    return {
      ...row,
      'id': row['id'].toString(),
      'createdAt': row['createdAt']?.toString() ?? now,
      'updatedAt': row['updatedAt']?.toString() ??
          row['createdAt']?.toString() ?? now,
      'deletedAt': row['deletedAt']?.toString(),
    };
  }

  Map<String, dynamic> _fromCloud(Map<String, dynamic> row) => {
    'id': row['id'].toString(),
    'providerId': row['provider_id'],
    'providerName': row['provider_name'],
    'providerHomepage': row['provider_homepage'] ?? '',
    'host': row['host'],
    'url': row['url'],
    'normalizedUrl': row['normalized_url'],
    'title': row['title'] ?? '',
    'notes': row['notes'] ?? '',
    'status': row['status'] ?? 'saved',
    'createdAt': row['created_at'],
    'updatedAt': row['updated_at'],
    'deletedAt': row['deleted_at'],
  };

  Map<String, dynamic> _toCloud(Map<String, dynamic> row) => {
    'user_id': client.auth.currentUser!.id,
    'id': row['id'],
    'provider_id': row['providerId'] ?? 'external',
    'provider_name': row['providerName'] ?? 'External link',
    'provider_homepage': row['providerHomepage'] ?? '',
    'host': row['host'] ?? '',
    'url': row['url'],
    'normalized_url': row['normalizedUrl'],
    'title': row['title'] ?? '',
    'notes': row['notes'] ?? '',
    'status': row['status'] ?? 'saved',
    'created_at': row['createdAt'],
    'updated_at': row['updatedAt'],
    'deleted_at': row['deletedAt'],
  };

  DateTime _updatedAt(Map<String, dynamic> row) =>
      DateTime.tryParse(row['updatedAt']?.toString() ?? '') ??
      DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
}
