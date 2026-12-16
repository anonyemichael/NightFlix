import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:movie_app_android/main.dart';

void main() {
  testWidgets('NightFlix renders the five-tab navigation', (tester) async {
    await tester.pumpWidget(const MyApp(testMode: true));
    await tester.pump();
    final bar = find.byType(NavigationBar);
    expect(bar, findsOneWidget);
    for (final label in ['Home', 'Explore', 'Anime', 'My List', 'Downloads']) {
      expect(find.descendant(of: bar, matching: find.text(label)), findsOneWidget);
    }
  });

  testWidgets('Switching tabs shows each page header', (tester) async {
    await tester.pumpWidget(const MyApp(testMode: true));
    await tester.pump();
    final bar = find.byType(NavigationBar);
    for (final entry in {
      'My List': 'Your personal watchlist',
      'Downloads': 'Your offline library',
    }.entries) {
      await tester.tap(find.descendant(of: bar, matching: find.text(entry.key)));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text(entry.value), findsOneWidget);
    }
  });
}
