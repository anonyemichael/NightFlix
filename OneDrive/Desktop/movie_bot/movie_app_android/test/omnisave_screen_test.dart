import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/screens/omnisave_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('saves provider links and restores them after reopening', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: OmniSaveScreen()));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).at(0), 'https://hianime123.me/');
    await tester.enterText(find.byType(TextField).at(1), 'Saved homepage');
    await tester.tap(find.text('Save link'));
    await tester.pumpAndSettle();

    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getStringList('nightflix_omnisave_links_v1') ?? const [];
    expect(saved.length, 1);
    expect((jsonDecode(saved.single) as Map)['providerId'], 'hianime');
    expect((jsonDecode(saved.single) as Map)['providerHomepage'], 'https://hianime123.me/');

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(const MaterialApp(home: OmniSaveScreen()));
    await tester.pumpAndSettle();
    await tester.pumpAndSettle();
    final listScrollable = find.descendant(
      of: find.byType(ListView).last,
      matching: find.byType(Scrollable),
    ).first;
    await tester.scrollUntilVisible(
      find.text('Saved homepage'), 300,
      scrollable: listScrollable,
    );
    await tester.pumpAndSettle();
    expect(find.text('Saved homepage'), findsWidgets);
  });

  testWidgets('prevents duplicate normalized URLs', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: OmniSaveScreen()));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).at(0), 'https://netnaijafilm.run/watch?id=3#one');
    await tester.tap(find.text('Save link'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).at(0), 'https://netnaijafilm.run/watch?id=3#two');
    await tester.tap(find.text('Save link'));
    await tester.pumpAndSettle();

    expect(find.text('This link is already in OmniSave.'), findsOneWidget);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList('nightflix_omnisave_links_v1')?.length, 1);
  });
  testWidgets('keeps a deletion tombstone for future cloud sync', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: OmniSaveScreen()));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).at(0), 'https://hianime123.me/watch/episode');
    await tester.tap(find.text('Save link'));
    await tester.pumpAndSettle();

    final listScrollable = find.descendant(
      of: find.byType(ListView).last,
      matching: find.byType(Scrollable),
    ).first;
    await tester.scrollUntilVisible(
      find.byTooltip('Delete'), 300,
      scrollable: listScrollable,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Delete')); 
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete').last);
    await tester.pumpAndSettle();

    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getStringList('nightflix_omnisave_links_v1') ?? const [];
    expect(saved, hasLength(1));
    final row = jsonDecode(saved.single) as Map;
    expect(row['deletedAt'], isNotNull);
    expect(row['updatedAt'], isNotNull);
    expect(find.text('https://hianime123.me/watch/episode'), findsNothing);
  });

}
