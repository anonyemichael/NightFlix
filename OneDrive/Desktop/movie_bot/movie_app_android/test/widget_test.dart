import 'package:flutter_test/flutter_test.dart';
import 'package:movie_app_android/main.dart';

void main() {
  testWidgets('NightFlix renders the native five-tab discovery navigation', (tester) async {
    await tester.pumpWidget(const MyApp());
    // The cinematic splash waits for local backend startup and its minimum
    // presentation time before revealing the main navigation.
    await tester.pump(const Duration(seconds: 6));
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('Home'), findsOneWidget);
    expect(find.text('Explore'), findsOneWidget);
    expect(find.text('Anime'), findsOneWidget);
    expect(find.text('My List'), findsOneWidget);
    expect(find.text('Downloads'), findsOneWidget);
  });
}
