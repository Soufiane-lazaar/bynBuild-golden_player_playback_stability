import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';

import '../domain/models.dart';
import '../services/native_bridge.dart';
import 'settings.dart';
import 'user_data.dart';

enum AccessState { unknown, granted, denied, permanentlyDenied }

class LibraryState {
  const LibraryState({
    this.videos = const [],
    this.audios = const [],
    this.access = AccessState.unknown,
    this.loading = false,
    this.error,
    this.loaded = false,
    this.trees = const [],
  });
  final List<MediaItem> videos;
  final List<MediaItem> audios;
  final AccessState access;
  final bool loading;
  final String? error;
  final bool loaded;
  final List<String> trees; // SAF tree URIs the user attached

  List<MediaItem> get all => [...videos, ...audios];

  LibraryState copyWith({
    List<MediaItem>? videos,
    List<MediaItem>? audios,
    AccessState? access,
    bool? loading,
    String? error,
    bool clearError = false,
    bool? loaded,
    List<String>? trees,
  }) =>
      LibraryState(
        videos: videos ?? this.videos,
        audios: audios ?? this.audios,
        access: access ?? this.access,
        loading: loading ?? this.loading,
        error: clearError ? null : (error ?? this.error),
        loaded: loaded ?? this.loaded,
        trees: trees ?? this.trees,
      );
}

class LibraryNotifier extends Notifier<LibraryState> {
  final _native = NativeBridge.instance;
  bool _started = false;

  @override
  LibraryState build() {
    final p = ref.read(prefsProvider);
    return LibraryState(trees: p.getStringList('safTrees') ?? []);
  }

  List<MediaItem> _imported() {
    try {
      final s = ref.read(prefsProvider).getString('imported');
      if (s == null) return [];
      return (jsonDecode(s) as List).map((e) => MediaItem.fromJson(Map<String, dynamic>.from(e as Map))).toList();
    } catch (_) {
      return [];
    }
  }

  Future<List<Permission>> _permissions() async {
    final sdk = await _native.sdkInt();
    return sdk >= 33 ? [Permission.videos, Permission.audio] : [Permission.storage];
  }

  /// Called by library screens: loads silently when permission was already granted.
  Future<void> start() async {
    if (_started) return;
    _started = true;
    final perms = await _permissions();
    var granted = false;
    for (final p in perms) {
      if (await p.isGranted) granted = true;
    }
    state = state.copyWith(access: granted ? AccessState.granted : AccessState.denied);
    await refresh();
  }

  Future<void> requestAccess() async {
    final perms = await _permissions();
    final res = await perms.request();
    final granted = res.values.any((s) => s.isGranted || s.isLimited);
    final permanent = res.values.any((s) => s.isPermanentlyDenied);
    state = state.copyWith(access: granted ? AccessState.granted : (permanent ? AccessState.permanentlyDenied : AccessState.denied));
    if (granted) await refresh();
  }

  Future<void> openSystemSettings() => openAppSettings();

  Future<void> refresh() async {
    state = state.copyWith(loading: true, clearError: true);
    try {
      final videos = <MediaItem>[];
      final audios = <MediaItem>[];
      if (state.access == AccessState.granted) {
        final v = await _native.queryMedia('video');
        videos.addAll(v.map((m) => MediaItem.fromNative(m, MediaKind.video)));
        final a = await _native.queryMedia('audio');
        audios.addAll(a.map((m) => MediaItem.fromNative(m, MediaKind.audio)));
      }
      final seen = <String>{...videos.map((e) => e.uri), ...audios.map((e) => e.uri)};
      void add(MediaItem i) {
        if (!seen.add(i.uri)) return;
        (i.isVideo ? videos : audios).add(i);
      }

      for (final i in _imported()) {
        add(i);
      }
      for (final t in state.trees) {
        final files = await _native.listTree(t);
        for (final f in files) {
          add(_fromDoc(f, folder: 'SAF/${f['folder'] ?? ''}'));
        }
      }
      state = state.copyWith(videos: videos, audios: audios, loading: false, loaded: true);
    } catch (e) {
      state = state.copyWith(loading: false, loaded: true, error: e.toString());
    }
  }

  MediaItem _fromDoc(Map<String, dynamic> f, {String? folder}) {
    final mime = f['mime'] as String?;
    final name = (f['name'] as String?) ?? '';
    final dot = name.lastIndexOf('.');
    return MediaItem(
      id: (f['uri'] as String).hashCode,
      uri: f['uri'] as String,
      kind: (mime ?? '').startsWith('audio') ? MediaKind.audio : MediaKind.video,
      title: dot > 0 ? name.substring(0, dot) : name,
      name: name,
      folder: folder,
      size: (f['size'] as num?)?.toInt() ?? 0,
      added: (f['added'] as num?)?.toInt() ?? 0,
      mime: mime,
    );
  }

  /// Import individual files with the system picker (no storage permission needed).
  Future<int> importFiles() async {
    final picked = await _native.pickMedia();
    if (picked == null || picked.isEmpty) return 0;
    final list = _imported();
    var n = 0;
    for (final f in picked) {
      final it = _fromDoc(f, folder: 'Imported');
      if (!list.any((e) => e.uri == it.uri)) {
        list.add(it);
        n++;
      }
    }
    await ref.read(prefsProvider).setString('imported', jsonEncode(list.map((e) => e.toJson()).toList()));
    await refresh();
    return n;
  }

  /// Attach a folder with the Storage Access Framework.
  Future<bool> addFolder() async {
    final uri = await _native.pickTree();
    if (uri == null) return false;
    final trees = {...state.trees, uri}.toList();
    await ref.read(prefsProvider).setStringList('safTrees', trees);
    state = state.copyWith(trees: trees);
    await refresh();
    return true;
  }

  Future<void> removeFolder(String uri) async {
    final trees = state.trees.where((e) => e != uri).toList();
    await ref.read(prefsProvider).setStringList('safTrees', trees);
    state = state.copyWith(trees: trees);
    await refresh();
  }

  /// Removes entries from the library (imported items only affect the list, not the file).
  Future<bool> delete(List<MediaItem> items) async {
    final ok = await _native.delete(items.map((e) => e.uri).toList());
    if (ok) {
      final uris = items.map((e) => e.uri).toSet();
      ref.read(userDataProvider.notifier).forgetMedia(uris);
      final imp = _imported().where((e) => !uris.contains(e.uri)).toList();
      await ref.read(prefsProvider).setString('imported', jsonEncode(imp.map((e) => e.toJson()).toList()));
      await refresh();
    }
    return ok;
  }

  Future<bool> rename(MediaItem item, String newName) async {
    final ok = await _native.rename(item.uri, newName);
    if (ok) {
      ref.read(userDataProvider.notifier).forgetMedia({item.uri});
      await refresh();
    }
    return ok;
  }

  /// Remove an imported file from the library without deleting it.
  Future<void> unimport(MediaItem item) async {
    final imp = _imported().where((e) => e.uri != item.uri).toList();
    await ref.read(prefsProvider).setString('imported', jsonEncode(imp.map((e) => e.toJson()).toList()));
    await refresh();
  }
}

final libraryProvider = NotifierProvider<LibraryNotifier, LibraryState>(LibraryNotifier.new);

/// Library with hidden folders filtered out.
final visibleLibraryProvider = Provider<LibraryState>((ref) {
  final lib = ref.watch(libraryProvider);
  final hidden = ref.watch(settingsProvider.select((s) => s.list('hiddenFolders', '|'))).toSet();
  if (hidden.isEmpty) return lib;
  bool ok(MediaItem i) => i.folder == null || !hidden.contains(i.folder);
  return lib.copyWith(videos: lib.videos.where(ok).toList(), audios: lib.audios.where(ok).toList());
});
