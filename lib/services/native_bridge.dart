import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/services.dart';

/// Thin wrapper over the Android MethodChannel implemented in MainActivity.kt.
class NativeBridge {
  NativeBridge._() {
    _ch.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'pip':
          pipChanged.add(call.arguments == true);
          break;
        case 'openUri':
          openUri.add(Map<String, dynamic>.from(call.arguments as Map));
          break;
      }
      return null;
    });
  }
  static final NativeBridge instance = NativeBridge._();

  static const _ch = MethodChannel('golden/native');

  final StreamController<bool> pipChanged = StreamController<bool>.broadcast();
  final StreamController<Map<String, dynamic>> openUri = StreamController<Map<String, dynamic>>.broadcast();

  Future<T?> _call<T>(String m, [Map<String, dynamic>? args]) async {
    try {
      return await _ch.invokeMethod<T>(m, args);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  Future<int> sdkInt() async => await _call<int>('sdkInt') ?? 0;

  Future<Map<String, dynamic>?> initialUri() async {
    final r = await _call<Map<dynamic, dynamic>>('initialUri');
    return r == null ? null : Map<String, dynamic>.from(r);
  }

  /// Throws if the query itself fails so the UI can show an error state.
  Future<List<Map<dynamic, dynamic>>> queryMedia(String kind) async {
    final r = await _ch.invokeMethod<List<dynamic>>('queryMedia', {'kind': kind});
    return (r ?? []).map((e) => e as Map<dynamic, dynamic>).toList();
  }

  Future<Uint8List?> thumbnail(String uri, int id, String kind, {int size = 256}) =>
      _call<Uint8List>('thumbnail', {'uri': uri, 'id': id, 'kind': kind, 'size': size});

  Future<Uint8List?> frame(String uri, int ms, {int width = 320}) =>
      _call<Uint8List>('frame', {'uri': uri, 'ms': ms, 'width': width});

  Future<Map<String, dynamic>?> probe(String uri, String kind) async {
    final r = await _call<Map<dynamic, dynamic>>('probe', {'uri': uri, 'kind': kind});
    return r == null ? null : Map<String, dynamic>.from(r);
  }

  Future<Map<String, dynamic>?> capabilities() async {
    final r = await _call<Map<dynamic, dynamic>>('capabilities');
    return r == null ? null : Map<String, dynamic>.from(r);
  }

  Future<({int total, int free})?> storageInfo() async {
    final r = await _call<Map<dynamic, dynamic>>('storageInfo');
    if (r == null) return null;
    return (total: (r['total'] as num).toInt(), free: (r['free'] as num).toInt());
  }

  Future<String?> publish({
    required String path,
    required String mime,
    required String name,
    required String collection,
    required String dir,
  }) =>
      _call<String>('publish', {'path': path, 'mime': mime, 'name': name, 'collection': collection, 'dir': dir});

  Future<bool> saveImage(Uint8List bytes, String name) async =>
      await _call<bool>('saveImage', {'bytes': bytes, 'name': name}) ?? false;

  Future<List<Map<String, dynamic>>?> pickMedia() async {
    final r = await _call<List<dynamic>>('pickMedia');
    return r?.map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  Future<String?> pickTree() => _call<String>('pickTree');

  Future<List<Map<String, dynamic>>> listTree(String uri) async {
    final r = await _call<List<dynamic>>('listTree', {'uri': uri});
    return (r ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  Future<bool> delete(List<String> uris) async => await _call<bool>('delete', {'uris': uris}) ?? false;
  Future<bool> rename(String uri, String name) async => await _call<bool>('rename', {'uri': uri, 'name': name}) ?? false;

  Future<void> setBrightness(double v) => _call('setBrightness', {'value': v});
  Future<double> getBrightness() async => await _call<double>('getBrightness') ?? 0.5;
  Future<void> setVolume(double v) => _call('setVolume', {'value': v});
  Future<double> getVolume() async => await _call<double>('getVolume') ?? 0.5;
  Future<void> keepScreenOn(bool on) => _call('keepScreenOn', {'on': on});
  Future<void> armPip(bool armed, int w, int h) => _call('armPip', {'armed': armed, 'w': w, 'h': h});
  Future<bool> enterPip(int w, int h) async => await _call<bool>('enterPip', {'w': w, 'h': h}) ?? false;

  Future<void> notify(int id, String title, String text, {int progress = -1, bool ongoing = false}) =>
      _call('notify', {'id': id, 'title': title, 'text': text, 'progress': progress, 'ongoing': ongoing});
  Future<void> cancelNotification(int id) => _call('cancelNotification', {'id': id});
  Future<void> share(String text) => _call('share', {'text': text});
}
