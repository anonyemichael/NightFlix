import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:movie_app_android/backend/sandbox.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('nightflix/sandbox');
  final calls = <MethodCall>[];

  setUp(() {
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'chooseExportFolder') {
        return {'status': 'success', 'configured': true};
      }
      if (call.method == 'exportFile') {
        return {'status': 'success', 'name': 'Example.mp4', 'bytes': 1234};
      }
      return null;
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('folder selection uses the Android SAF method channel', () async {
    final result = await Sandbox.chooseExportFolder();

    expect(result['status'], 'success');
    expect(result['configured'], isTrue);
    expect(calls, hasLength(1));
    expect(calls.single.method, 'chooseExportFolder');
  });

  test('completed file export passes its source path and display name', () async {
    final result = await Sandbox.exportFile('/downloads/Example.mp4', 'Example.mp4');

    expect(result['status'], 'success');
    expect(result['bytes'], 1234);
    expect(calls, hasLength(1));
    expect(calls.single.method, 'exportFile');
    expect(calls.single.arguments, {
      'path': '/downloads/Example.mp4',
      'name': 'Example.mp4',
    });
  });
}
