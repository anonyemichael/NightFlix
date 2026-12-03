import 'package:flutter_test/flutter_test.dart';
import 'package:movie_app_android/main.dart';

void main() {
  testWidgets('NightFlix renders native navigation instead of a blank WebView', (tester) async {
    await tester.pumpWidget(const MyApp());
    await tester.pump();
    expect(find.text('NIGHTFLIX'), findsNWidgets(3));
    expect(find.text('Home'), findsOneWidget);
    expect(find.text('Search'), findsOneWidget);
    expect(find.text('Downloads'), findsOneWidget);
  });
}
