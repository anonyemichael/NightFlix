// Dart side of the torrent sandbox (Kotlin + libtorrent, see TorrentSandbox.kt).
import 'package:flutter/services.dart';

class Sandbox {
  static const _ch = MethodChannel('nightflix/sandbox');

  static Map<String, dynamic> _map(Object? v) => v == null ? {} : Map<String, dynamic>.from(v as Map);

  static Future<Map<String, dynamic>> add(String magnet, {required String mode, int? fileIdx, String? name}) async =>
      _map(await _ch.invokeMethod('add', {'magnet': magnet, 'mode': mode, 'fileIdx': fileIdx, 'name': name}));

  static Future<Map<String, dynamic>> status(String hash) async => _map(await _ch.invokeMethod('status', {'hash': hash}));

  static Future<List<Map<String, dynamic>>> list() async =>
      ((await _ch.invokeMethod<List>('list')) ?? []).map(_map).toList();

  static Future<bool> ensureRange(String hash, int start, int end) async =>
      (await _ch.invokeMethod<bool>('ensureRange', {'hash': hash, 'start': start, 'end': end})) ?? false;

  static Future<void> pause(String hash) => _ch.invokeMethod('pause', {'hash': hash});
  static Future<void> resume(String hash) => _ch.invokeMethod('resume', {'hash': hash});
  static Future<void> pauseAll() => _ch.invokeMethod('pauseAll');
  static Future<void> resumeAll() => _ch.invokeMethod('resumeAll');
  static Future<void> remove(String hash, {bool deleteFiles = false}) =>
      _ch.invokeMethod('remove', {'hash': hash, 'deleteFiles': deleteFiles});
  static Future<void> dropIdleStreams(Set<String> keep) => _ch.invokeMethod('dropIdleStreams', {'keep': keep.toList()});

  static Future<Map<String, dynamic>> settings() async => _map(await _ch.invokeMethod('settings'));
  static Future<Map<String, dynamic>> applySettings({
    int? maxConcurrent,
    int? speedLimitKBps,
    bool? wifiOnly,
    bool? autoExport,
  }) async =>
      _map(await _ch.invokeMethod('applySettings', {
        'maxConcurrent': maxConcurrent,
        'speedLimitKBps': speedLimitKBps,
        'wifiOnly': wifiOnly,
        'autoExport': autoExport,
      }));

  static Future<int> httpDownload(String url, String name, Map<String, String> headers) async =>
      (await _ch.invokeMethod<int>('httpDownload', {'url': url, 'name': name, 'headers': headers})) ?? -1;
  static Future<List<Map<String, dynamic>>> httpList() async =>
      ((await _ch.invokeMethod<List>('httpList')) ?? []).map(_map).toList();
  static Future<void> httpRemove(int id) => _ch.invokeMethod('httpRemove', {'id': id});
  static Future<void> openDownloads() => _ch.invokeMethod('openDownloads');
  static Future<Map<String, dynamic>> chooseExportFolder() async =>
      _map(await _ch.invokeMethod('chooseExportFolder'));
  static Future<Map<String, dynamic>> exportFile(String path, String name) async =>
      _map(await _ch.invokeMethod('exportFile', {'path': path, 'name': name}));
}
