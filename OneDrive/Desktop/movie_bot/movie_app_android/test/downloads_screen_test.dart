import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:movie_app_android/backend/api.dart';
import 'package:movie_app_android/screens/downloads_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('download polling starts and stops when enabled state changes', (tester) async {
    var requests = 0;
    Future<Map<String, dynamic>> request(String path, {Map<String, dynamic>? body}) async {
      expect(path, '/downloads');
      requests++;
      return {'downloads': <dynamic>[], 'stats': <String, dynamic>{}};
    }

    Widget screen({required bool enabled}) => MaterialApp(
          home: DownloadsScreen(
            key: const ValueKey('downloads'),
            request: request,
            enabled: enabled,
            active: true,
            onBrowse: () {},
          ),
        );

    await tester.pumpWidget(screen(enabled: false));
    expect(requests, 0);

    await tester.pumpWidget(screen(enabled: true));
    await tester.pump();
    expect(requests, 1);

    await tester.pumpWidget(screen(enabled: false));
    await tester.pump(const Duration(seconds: 6));
    expect(requests, 1);
  });

  testWidgets('slow download refreshes do not overlap polling ticks', (tester) async {
    var requests = 0;
    var releaseFirst = Completer<Map<String, dynamic>>();
    Future<Map<String, dynamic>> request(String path, {Map<String, dynamic>? body}) {
      requests++;
      if (requests == 1) return releaseFirst.future;
      return Future.value({'downloads': <dynamic>[], 'stats': <String, dynamic>{}});
    }

    await tester.pumpWidget(MaterialApp(
      home: DownloadsScreen(
        request: request,
        enabled: true,
        active: true,
        onBrowse: () {},
      ),
    ));
    expect(requests, 1);

    await tester.pump(const Duration(seconds: 6));
    expect(requests, 1);

    releaseFirst.complete({'downloads': <dynamic>[], 'stats': <String, dynamic>{}});
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    expect(requests, 2);
  });
}
