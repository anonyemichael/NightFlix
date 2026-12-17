import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/backend/omnisave_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('creates, lists, updates and deletes an external saved link', () async {
    final store = OmniSaveStore();

    final created = await store.create({
      'url': 'https://www.netnaijafilm.run/watch/one#episode',
      'title': 'Example show',
      'notes': 'Season 1, episode 1',
    });

    expect(created['status'], 'success');
    final link = Map<String, dynamic>.from(created['link'] as Map);
    expect(link['providerId'], 'netnaija');
    expect(link['status'], 'external_only');
    expect(link['normalizedUrl'], 'https://www.netnaijafilm.run/watch/one');

    final listed = await store.list();
    expect(listed, hasLength(1));
    expect(listed.first['id'], link['id']);

    final duplicate = await store.create({'url': 'https://www.netnaijafilm.run/watch/one'});
    expect(duplicate['code'], 409);

    final updated = await store.update(link['id'] as String, {'title': 'Updated'});
    expect((updated['link'] as Map)['title'], 'Updated');
    expect((updated['link'] as Map)['notes'], 'Season 1, episode 1');

    final deleted = await store.delete(link['id'] as String);
    expect(deleted['status'], 'success');
    expect(await store.list(), isEmpty);
  });

  test('rejects malformed, credentialed and local URLs', () async {
    final store = OmniSaveStore();
    for (final url in [
      'javascript:alert(1)',
      'file:///etc/passwd',
      'https://user:pass@example.com/video',
      'http://localhost/private',
      'http://127.0.0.1/private',
      'http://192.168.1.20/private',
    ]) {
      final result = await store.create({'url': url});
      expect(result['status'], 'error', reason: url);
      expect(result['code'], 400, reason: url);
    }
  });
}
