import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_background/just_audio_background.dart' as bg;

import '../../data/settings.dart';
import '../../data/user_data.dart';
import '../../domain/models.dart';

/// Relative EQ curves (5 control points low → high, in −1..1 of the device gain range).
const Map<String, List<double>> kEqPresets = {
  'Flat': [0, 0, 0, 0, 0],
  'Bass Boost': [0.8, 0.5, 0, 0, 0],
  'Treble Boost': [0, 0, 0, 0.5, 0.8],
  'Vocal': [-0.3, 0, 0.5, 0.4, -0.1],
  'Rock': [0.5, 0.2, -0.3, 0.3, 0.6],
  'Pop': [-0.2, 0.3, 0.5, 0.2, -0.2],
  'Jazz': [0.3, 0.2, -0.2, 0.2, 0.4],
  'Classical': [0.4, 0.2, -0.1, 0.2, 0.4],
  'Electronic': [0.6, 0.3, -0.2, 0.3, 0.6],
  'Hip-Hop': [0.7, 0.4, 0, 0.2, 0.3],
};

class MusicController extends ChangeNotifier with WidgetsBindingObserver {
  MusicController(this.ref) {
    WidgetsBinding.instance.addObserver(this);
    _initialization = _init();
  }
  final Ref ref;

  final AndroidEqualizer equalizer = AndroidEqualizer();
  late final AudioPlayer player = AudioPlayer(handleInterruptions: false, audioPipeline: AudioPipeline(androidAudioEffects: [equalizer]));

  List<MediaItem> queue = [];
  int index = 0;
  bool shuffle = false;
  LoopMode loop = LoopMode.off;
  String? error;
  DateTime? sleepAt;
  bool sleepAfterTrack = false;
  Timer? _sleepTimer;
  AndroidEqualizerParameters? eqParams;
  List<double> eqGains = [];
  final List<StreamSubscription> _subs = [];
  int _lastRecorded = -1;
  Timer? _saveTimer;
  Future<void> _operation = Future<void>.value();
  late final Future<void> _initialization;
  bool _disposed = false;
  bool _resumeAfterInterruption = false;
  bool _eqInitialized = false;
  bool _eqInitializing = false;

  Future<T> _serialize<T>(Future<T> Function() action) {
    final result = _operation.then((_) async {
      await _initialization;
      if (_disposed) throw StateError('Music controller is disposed');
      return action();
    });
    _operation = result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }

  void _startPlayback() {
    if (_disposed || queue.isEmpty) return;
    unawaited(player.play().catchError((Object e, StackTrace st) {
      if (_disposed) return;
      error = 'Unable to start playback: $e';
      debugPrint('GOLDEN PLAYER audio play failed: $e');
      debugPrintStack(label: 'GOLDEN PLAYER audio play stack', stackTrace: st);
      notifyListeners();
    }));
  }

  MediaItem? get current => (queue.isNotEmpty && index >= 0 && index < queue.length) ? queue[index] : null;
  bool get hasQueue => queue.isNotEmpty;
  bool get playing => player.playing;

  void clearError() {
    error = null;
    notifyListeners();
  }

  Future<void> _init() async {
    _subs.add(player.currentIndexStream.listen((i) {
      if (i == null) return;
      final changed = i != index;
      index = i;
      if (changed && sleepAfterTrack) {
        player.pause();
        sleepAfterTrack = false;
      }
      _record();
      if (changed) unawaited(_persistQueue());
      notifyListeners();
    }));
    _subs.add(player.playerStateStream.listen((state) {
      if (state.processingState == ProcessingState.completed) {
        final item = current;
        if (item != null) ref.read(userDataProvider.notifier).recordPlayback(item, 0);
      }
      notifyListeners();
    }));
    try {
      final session = await AudioSession.instance;
      // Configure Android's audio focus/attributes explicitly before the first
      // ExoPlayer source is loaded. This avoids relying on device defaults.
      await session.configure(const AudioSessionConfiguration.music());
      _subs.add(session.interruptionEventStream.listen((event) async {
        if (event.begin) {
          _resumeAfterInterruption = player.playing;
          if (_resumeAfterInterruption) {
            try { await player.pause(); } catch (e) { debugPrint('GOLDEN PLAYER interruption pause failed: $e'); }
            _record(force: true);
          }
        } else if (_resumeAfterInterruption && event.type != AudioInterruptionType.unknown) {
          _resumeAfterInterruption = false;
          if (queue.isNotEmpty) {
            _startPlayback();
          }
        } else {
          _resumeAfterInterruption = false;
        }
      }));
      _subs.add(session.becomingNoisyEventStream.listen((_) async {
        if (player.playing) {
          try { await player.pause(); } catch (e) { debugPrint('GOLDEN PLAYER headphone disconnect pause failed: $e'); }
          _record(force: true);
          notifyListeners();
        }
      }));
    } catch (e) {
      debugPrint('GOLDEN PLAYER audio session listener unavailable: $e');
    }
    _subs.add(player.errorStream.listen((e) {
      if (_disposed) return;
      error = 'Audio playback error (${e.code}): ${e.message}';
      debugPrint('GOLDEN PLAYER just_audio error: ${e.code} ${e.message}');
      notifyListeners();
    }));
    _saveTimer = Timer.periodic(const Duration(seconds: 10), (_) => _record(force: true));
    // Restore the last queue when available; fall back to the most recently
    // played audio item for older installations that have no queue snapshot.
    try {
      if (ref.read(settingsProvider).flag('audioResume')) {
        final prefs = ref.read(prefsProvider);
        List<MediaItem> restored = [];
        var restoredIndex = 0;
        var restoredShuffle = false;
        var restoredLoop = LoopMode.off;
        final rawQueue = prefs.getString('audioQueue');
        if (rawQueue != null && rawQueue.isNotEmpty) {
          try {
            final decoded = jsonDecode(rawQueue) as Map<String, dynamic>;
            restored = (decoded['items'] as List)
                .map((e) => MediaItem.fromJson(Map<String, dynamic>.from(e as Map)))
                .toList();
            restoredIndex = ((decoded['index'] as num?)?.toInt() ?? 0)
                .clamp(0, restored.isEmpty ? 0 : restored.length - 1).toInt();
            restoredShuffle = decoded['shuffle'] == true;
            final loopName = decoded['loop'] as String?;
            restoredLoop = LoopMode.values.firstWhere(
              (v) => v.name == loopName,
              orElse: () => LoopMode.off,
            );
          } catch (e) {
            debugPrint('GOLDEN PLAYER saved queue is invalid: $e');
            restored = [];
          }
        }
        // Drop stale local file paths before asking the audio backend to open
        // the source list. Content URIs are left to Android's permission layer.
        final available = <MediaItem>[];
        for (final item in restored) {
          if (item.uri.startsWith('file://')) {
            try {
              if (!await File.fromUri(Uri.parse(item.uri)).exists()) continue;
            } catch (_) {
              continue;
            }
          }
          available.add(item);
        }
        restored = available;
        if (restored.isEmpty) {
          final history = ref.read(userDataProvider).history;
          final last = history.where((h) => h.item.kind == MediaKind.audio).firstOrNull;
          if (last != null) restored = [last.item];
          restoredIndex = 0;
        } else {
          restoredIndex = restoredIndex.clamp(0, restored.length - 1).toInt();
        }
        if (restored.isNotEmpty) {
          queue = restored;
          index = restoredIndex;
          shuffle = restoredShuffle;
          loop = restoredLoop;
          await player.setAudioSources(queue.map(_source).toList(), initialIndex: index, preload: true);
          unawaited(_initEq());
          await player.setShuffleModeEnabled(shuffle);
          await player.setLoopMode(loop);
          final saved = ref.read(userDataProvider).historyFor(current!.uri);
          if (saved != null && saved.position > 0) {
            await player.seek(Duration(milliseconds: saved.position));
          }
          await _persistQueue();
          notifyListeners();
        }
      }
    } catch (e) {
      debugPrint('GOLDEN PLAYER saved audio queue could not be restored: $e');
      // A stale URI in a saved queue must not prevent recovery of the last
      // independently recorded audio item.
      try {
        final last = ref.read(userDataProvider).history
            .where((h) => h.item.kind == MediaKind.audio)
            .firstOrNull;
        if (last != null) {
          queue = [last.item];
          index = 0;
          await player.setAudioSources([_source(last.item)], initialIndex: 0, preload: true);
          unawaited(_initEq());
          if (last.position > 0) await player.seek(Duration(milliseconds: last.position));
          await _persistQueue();
          error = null;
        } else {
          error = 'Unable to restore previous audio: $e';
        }
      } catch (fallbackError) {
        error = 'Unable to restore previous audio: $fallbackError';
        debugPrint('GOLDEN PLAYER audio recovery failed: $fallbackError');
      }
      notifyListeners();
    }
  }

  Future<void> _persistQueue() async {
    try {
      await ref.read(prefsProvider).setString('audioQueue', jsonEncode({
        'items': queue.map((e) => e.toJson()).toList(),
        'index': index,
        'shuffle': shuffle,
        'loop': loop.name,
      }));
    } catch (e) {
      debugPrint('GOLDEN PLAYER queue persistence failed: $e');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _record(force: true);
      unawaited(_persistQueue());
    }
  }

  void _record({bool force = false}) {
    final c = current;
    if (c == null) return;
    if (!force && _lastRecorded == index) return;
    _lastRecorded = index;
    ref.read(userDataProvider.notifier).recordPlayback(c, player.position.inMilliseconds);
  }

  // ---------------- queue ----------------
  AudioSource _source(MediaItem m) {
    Uri? art;
    if (m.albumId > 0 && m.uri.startsWith('content://media')) {
      art = Uri.parse('content://media/external/audio/albumart/${m.albumId}');
    }
    return AudioSource.uri(
      Uri.parse(m.uri),
      tag: bg.MediaItem(
        id: m.uri,
        title: m.title,
        artist: m.artistOrUnknown.isEmpty ? null : m.artistOrUnknown,
        album: m.albumOrUnknown.isEmpty ? null : m.albumOrUnknown,
        duration: m.duration > 0 ? Duration(milliseconds: m.duration) : null,
        artUri: art,
      ),
    );
  }

  Future<void> playQueue(List<MediaItem> items, int start, {bool shuffled = false}) => _serialize(() async {
    if (items.isEmpty) return;
    error = null;
    _record(force: true);
    queue = [...items];
    index = start.clamp(0, queue.length - 1).toInt();
    _lastRecorded = -1;
    notifyListeners();
    try {
      await player.stop();
      await player.setAudioSources(queue.map(_source).toList(), initialIndex: index, preload: true);
      unawaited(_initEq());
      if (shuffled) await player.shuffle();
      shuffle = shuffled;
      await player.setShuffleModeEnabled(shuffle);
      await _persistQueue();
      _startPlayback();
    } catch (e) {
      error = e.toString();
      debugPrint('GOLDEN PLAYER audio start failed: $e');
      debugPrintStack(label: 'GOLDEN PLAYER audio start stack');
    }
    notifyListeners();
  });

  Future<void> toggle() => _serialize(() async {
    try {
      if (player.playing) {
        _resumeAfterInterruption = false;
        await player.pause();
        _record(force: true);
      } else if (queue.isNotEmpty) {
        _resumeAfterInterruption = false;
        _startPlayback();
      }
    } catch (e) {
      error = e.toString();
      debugPrint('GOLDEN PLAYER audio toggle failed: $e');
      debugPrintStack(label: 'GOLDEN PLAYER audio toggle stack');
    }
    notifyListeners();
  });

  Future<void> next() => _serialize(() async {
    try {
      _record(force: true);
      await player.seekToNext();
      await _persistQueue();
    } catch (e) {
      error = 'Unable to play the next track: $e';
      debugPrint('GOLDEN PLAYER next failed: $e');
    }
    notifyListeners();
  });

  Future<void> previous() => _serialize(() async {
    try {
      if (player.position > const Duration(seconds: 3)) {
        await player.seek(Duration.zero);
      } else {
        _record(force: true);
        await player.seekToPrevious();
      }
      await _persistQueue();
    } catch (e) {
      error = 'Unable to play the previous track: $e';
      debugPrint('GOLDEN PLAYER previous failed: $e');
    }
    notifyListeners();
  });

  Future<void> playAt(int i) => _serialize(() async {
    try {
      _record(force: true);
      await player.seek(Duration.zero, index: i);
      index = i;
      await _persistQueue();
      _startPlayback();
    } catch (e) { error = e.toString(); debugPrint('GOLDEN PLAYER track switch failed: $e'); }
    notifyListeners();
  });

  Future<void> setShuffle(bool on) => _serialize(() async {
    try {
      if (on) await player.shuffle();
      await player.setShuffleModeEnabled(on);
      shuffle = on;
      await _persistQueue();
    } catch (e) {
      error = 'Unable to change shuffle: $e';
    }
    notifyListeners();
  });

  Future<void> cycleLoop() => _serialize(() async {
    try {
      loop = loop == LoopMode.off ? LoopMode.all : (loop == LoopMode.all ? LoopMode.one : LoopMode.off);
      await player.setLoopMode(loop);
      await _persistQueue();
    } catch (e) { error = 'Unable to change repeat mode: $e'; }
    notifyListeners();
  });

  Future<void> enqueue(MediaItem m, {bool next = false}) => _serialize(() async {
    try {
      if (queue.isEmpty) {
        queue = [m];
        index = 0;
        await player.setAudioSources([_source(m)], initialIndex: 0, preload: true);
        unawaited(_initEq());
        _startPlayback();
      } else {
        final at = next ? (index + 1).clamp(0, queue.length).toInt() : queue.length;
        queue.insert(at, m);
        await player.insertAudioSource(at, _source(m));
      }
      await _persistQueue();
    } catch (e) { error = 'Unable to add track to queue: $e'; }
    notifyListeners();
  });

  Future<void> removeAt(int i) => _serialize(() async {
    try {
      if (i < 0 || i >= queue.length) return;
      if (queue.length <= 1) {
        _record(force: true);
        await player.stop();
        queue = [];
        index = 0;
      } else {
        queue.removeAt(i);
        await player.removeAudioSourceAt(i);
        if (i < index) index--;
        if (index >= queue.length) index = queue.length - 1;
      }
      await _persistQueue();
    } catch (e) { error = 'Unable to remove queued track: $e'; }
    notifyListeners();
  });

  Future<void> move(int from, int to) => _serialize(() async {
    try {
      if (from < 0 || from >= queue.length || to < 0 || to > queue.length) return;
      if (to > from) to -= 1;
      if (from == to) return;
      final m = queue.removeAt(from);
      queue.insert(to, m);
      await player.moveAudioSource(from, to);
      if (index == from) {
        index = to;
      } else if (from < index && to >= index) {
        index--;
      } else if (from > index && to <= index) {
        index++;
      }
      await _persistQueue();
    } catch (e) { error = 'Unable to reorder queue: $e'; }
    notifyListeners();
  });

  Future<void> stop() => _serialize(() async {
    _resumeAfterInterruption = false;
    _record(force: true);
    await player.stop();
    queue = [];
    index = 0;
    await _persistQueue();
    notifyListeners();
  });

  // ---------------- sleep timer ----------------
  void setSleep(int? minutes, {bool afterTrack = false}) {
    _sleepTimer?.cancel();
    sleepAt = null;
    sleepAfterTrack = afterTrack;
    if (minutes != null) {
      sleepAt = DateTime.now().add(Duration(minutes: minutes));
      _sleepTimer = Timer(Duration(minutes: minutes), () {
        player.pause();
        sleepAt = null;
        notifyListeners();
      });
    }
    notifyListeners();
  }

  // ---------------- equalizer ----------------
  Future<void> _initEq() async {
    if (_eqInitialized || _eqInitializing || _disposed) return;
    _eqInitializing = true;
    try {
      // Android creates the audio session only after a source is prepared.
      // Do not query AudioEffect parameters against a null/stale session ID.
      final sessionId = player.androidAudioSessionId ?? await player.androidAudioSessionIdStream
          .firstWhere((id) => id != null)
          .timeout(const Duration(seconds: 3), onTimeout: () => null);
      if (sessionId == null || _disposed) return;
      eqParams = await equalizer.parameters;
      final s = ref.read(settingsProvider);
      final saved = s.str('eqGains');
      final n = eqParams!.bands.length;
      eqGains = List<double>.filled(n, 0);
      if (saved.isNotEmpty) {
        final parts = saved.split(',').map((e) => double.tryParse(e) ?? 0).toList();
        for (var i = 0; i < n && i < parts.length; i++) {
          eqGains[i] = parts[i];
        }
      }
      await equalizer.setEnabled(s.flag('eqEnabled'));
      await _applyEq();
      _eqInitialized = true;
      if (!_disposed) notifyListeners();
    } catch (e) {
      eqParams = null; // Keep core playback available if native EQ is unavailable.
      debugPrint('GOLDEN PLAYER equalizer unavailable; continuing without EQ: $e');
    } finally {
      _eqInitializing = false;
    }
  }

  bool get eqAvailable => eqParams != null;

  Future<void> _applyEq() async {
    final p = eqParams;
    if (p == null) return;
    final bass = ref.read(settingsProvider).number('bassBoost');
    for (var i = 0; i < p.bands.length; i++) {
      var g = eqGains[i];
      if (p.bands[i].centerFrequency < 300) g += bass * p.maxDecibels * (i == 0 ? 1 : 0.6);
      await p.bands[i].setGain(g.clamp(p.minDecibels, p.maxDecibels));
    }
  }

  Future<void> setEqEnabled(bool v) async {
    await equalizer.setEnabled(v);
    await ref.read(settingsProvider.notifier).set('eqEnabled', v);
    notifyListeners();
  }

  Future<void> setBand(int i, double g) async {
    eqGains[i] = g;
    await ref.read(settingsProvider.notifier).set('eqPreset', 'Custom');
    await _persistEq();
    await _applyEq();
    notifyListeners();
  }

  Future<void> setBass(double v) async {
    await ref.read(settingsProvider.notifier).set('bassBoost', v);
    await _applyEq();
    notifyListeners();
  }

  List<double> curveFor(List<double> curve) {
    final p = eqParams!;
    final n = p.bands.length;
    final range = p.maxDecibels;
    return List.generate(n, (i) {
      final x = n == 1 ? 0.0 : i / (n - 1) * (curve.length - 1);
      final lo = x.floor();
      final hi = x.ceil().clamp(0, curve.length - 1);
      final v = curve[lo] + (curve[hi] - curve[lo]) * (x - lo);
      return v * range;
    });
  }

  Future<void> applyPreset(String name) async {
    if (eqParams == null) return;
    final custom = customPresets();
    if (kEqPresets.containsKey(name)) {
      eqGains = curveFor(kEqPresets[name]!);
    } else if (custom.containsKey(name)) {
      final g = custom[name]!;
      for (var i = 0; i < eqGains.length && i < g.length; i++) {
        eqGains[i] = g[i];
      }
    }
    await ref.read(settingsProvider.notifier).set('eqPreset', name);
    await _persistEq();
    await _applyEq();
    notifyListeners();
  }

  Future<void> _persistEq() => ref.read(settingsProvider.notifier).set('eqGains', eqGains.map((e) => e.toStringAsFixed(2)).join(','));

  Map<String, List<double>> customPresets() {
    try {
      final raw = ref.read(settingsProvider).str('eqCustom');
      if (raw.isEmpty) return {};
      return (jsonDecode(raw) as Map).map((k, v) => MapEntry(k as String, (v as List).map((e) => (e as num).toDouble()).toList()));
    } catch (_) {
      return {};
    }
  }

  Future<void> saveCustomPreset(String name) async {
    final m = customPresets();
    m[name] = [...eqGains];
    await ref.read(settingsProvider.notifier).set('eqCustom', jsonEncode(m));
    await ref.read(settingsProvider.notifier).set('eqPreset', name);
    notifyListeners();
  }

  Future<void> deleteCustomPreset(String name) async {
    final m = customPresets()..remove(name);
    await ref.read(settingsProvider.notifier).set('eqCustom', jsonEncode(m));
    notifyListeners();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    _record(force: true);
    unawaited(_persistQueue());
    for (final s in _subs) {
      s.cancel();
    }
    _sleepTimer?.cancel();
    _saveTimer?.cancel();
    final pendingOperations = _operation;
    unawaited(() async {
      try {
        await _initialization;
      } catch (_) {}
      try {
        await pendingOperations;
        await player.stop();
      } catch (e) {
        debugPrint('GOLDEN PLAYER audio stop during dispose failed: $e');
      }
      try {
        await player.dispose();
      } catch (e) {
        debugPrint('GOLDEN PLAYER audio dispose failed: $e');
      }
    }());
    super.dispose();
  }
}

final musicProvider = ChangeNotifierProvider<MusicController>((ref) {
  final c = MusicController(ref);
  ref.onDispose(c.dispose);
  return c;
});
