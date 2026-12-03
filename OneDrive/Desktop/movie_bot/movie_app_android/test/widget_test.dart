import 'package:flutter_test/flutter_test.dart';
import 'package:movie_app_android/main.dart';

void main() {
  testWidgets('NightFlix renders the native five-tab discovery navigation', (tester) async {
    await tester.pumpWidget(const MyApp());
    await tester.pump();
    expect(find.text('NIGHTFLIX'), findsOneWidget);
    expect(find.text('Home'), findsOneWidget);
    expect(find.text('Explore'), findsOneWidget);
    expect(find.text('Anime'), findsOneWidget);
    expect(find.text('My List'), findsOneWidget);
    expect(find.text('Downloads'), findsOneWidget);
  });
}
