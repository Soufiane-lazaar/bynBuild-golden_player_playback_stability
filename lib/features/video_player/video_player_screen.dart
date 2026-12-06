import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_player/video_player.dart';

import '../../core/media_actions.dart';
import '../../core/widgets.dart';
import '../../data/settings.dart';
import '../../data/user_data.dart';
import '../../domain/models.dart';
import '../../localization/l10n.dart';
import '../../services/media_info.dart';
import '../../services/native_bridge.dart';
import '../../theme/app_theme.dart';
import 'subtitles.dart';

Future<void> openVideo(BuildContext context, List<MediaItem> queue, int index) {
  return Navigator.of(context, rootNavigator: true).push(
    MaterialPageRoute(builder: (_) => VideoPlayerScreen(queue: queue, index: index), fullscreenDialog: true),
  );
}

class VideoPlayerScreen extends ConsumerStatefulWidget {
  const VideoPlayerScreen({super.key, required this.queue, required this.index});
  final List<MediaItem> queue;
  final int index;

  @override
  ConsumerState<VideoPlayerScreen> createState() => _VideoPlayerScreenState();
}

/// Shared playback guard used by the navigation ad policy (including PiP).
final ValueNotifier<bool> videoPlaybackActive = ValueNotifier<bool>(false);

enum _Orient { auto, landscape, portrait }

class _VideoPlayerScreenState extends ConsumerState<VideoPlayerScreen> with WidgetsBindingObserver {
  final _native = NativeBridge.instance;
  late int _index = widget.index;
  VideoPlayerController? _c;
  String? _error;
  bool _loading = true;
  Map<String, dynamic>? _probe;

  bool _controls = true;
  bool _locked = false;
  bool _inPip = false;
  bool _closing = false;
  bool _allowPop = false;
  int _loadGeneration = 0;
  Future<void> _loadTask = Future<void>.value();
  Timer? _hideTimer;
  Timer? _saveTimer;
  Timer? _subTimer;
  Timer? _sleepTimer;
  DateTime? _sleepAt;
  StreamSubscription<bool>? _pipSub;

  int _aspect = 0; // 0 fit, 1 fill, 2 stretch, 3 16:9, 4 4:3
  double _speed = 1.0;
  _Orient _orient = _Orient.auto;
  int? _abA, _abB;

  // subtitles
  final List<SubtitleTrack> _subs = [];
  int _subIdx = -1;
  int _subOffset = 0;
  String? _subText;
  int _lastPosMs = 0;
  DateTime _lastPosAt = DateTime.now();

  List<VideoAudioTrack> _audioTracks = [];

  // gestures
  double _brightness = 0.5;
  double _volume = 0.5;
  String? _gesture;
  IconData _hudIcon = Icons.brightness_6_rounded;
  double? _hudValue;
  String? _hudText;
  Timer? _hudTimer;
  Duration? _seekTarget;
  Duration _seekStart = Duration.zero;
  Uint8List? _preview;
  DateTime _lastPreview = DateTime.fromMillisecondsSinceEpoch(0);
  int _doubleTapSide = 1;

  MediaItem get item => widget.queue[_index];
  Settings get st => ref.read(settingsProvider);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _speed = st.number('defaultSpeed');
    _native.getBrightness().then((v) => _brightness = v);
    _native.getVolume().then((v) => _volume = v);
    _pipSub = _native.pipChanged.stream.listen((v) {
      if (mounted) setState(() => _inPip = v);
    });
    _load();
  }

  Future<void> _load() {
    final task = _performLoad();
    _loadTask = task;
    return task;
  }

  Future<void> _performLoad() async {
    if (!mounted || _closing) return;
    final generation = ++_loadGeneration;
    videoPlaybackActive.value = false;
    setState(() {
      _loading = true;
      _error = null;
    });
    await _releaseCurrentController();
    if (!mounted || _closing || generation != _loadGeneration) return;
    _subs.clear();
    _subIdx = -1;
    _subText = null;
    _abA = _abB = null;
    _preview = null;
    try {
      _probe = await _native.probe(item.uri, 'video');
      if (!mounted || _closing || generation != _loadGeneration) return;
      final hdr = probeIsHdr(_probe);
      final ok = await _create(hdr ? VideoViewType.platformView : VideoViewType.textureView, generation);
      if (!ok || !mounted || _closing || generation != _loadGeneration) return;
      final c = _c!;
      // resume
      final h = ref.read(userDataProvider).historyFor(item.uri);
      if (st.flag('resume') && h != null && h.position > 5000 &&
          (c.value.duration.inMilliseconds == 0 || h.position < c.value.duration.inMilliseconds - 5000)) {
        final resume = await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (dialogContext) => AlertDialog(
            title: Text(dialogContext.t('continue_watching')),
            content: Text(dialogContext.t('resume_playback')),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: Text(dialogContext.t('start_from_beginning')),
              ),
              FilledButton(
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: Text(dialogContext.t('continue_')),
              ),
            ],
          ),
        );
        if (!mounted) return;
        if (resume == true) {
          await c.seekTo(Duration(milliseconds: h.position));
        } else {
          ref.read(userDataProvider.notifier).recordPlayback(item, 0);
        }
      }
      if (!mounted || _closing || generation != _loadGeneration) return;
      await c.setPlaybackSpeed(_speed);
      if (!mounted || _closing || generation != _loadGeneration) return;
      await c.play();
      if (!mounted || _closing || generation != _loadGeneration) {
        try { await c.pause(); } catch (_) {}
        return;
      }
      videoPlaybackActive.value = true;
      await _native.keepScreenOn(st.flag('keepScreenOn'));
      _applyOrientation(auto: true);
      _loadAudioTracks();
      _autoLoadSubtitle();
      _startTimers();
      _armPip();
      ref.read(userDataProvider.notifier).recordPlayback(item, c.value.position.inMilliseconds);
      if (mounted) setState(() => _loading = false);
      _scheduleHide();
    } catch (e) {
      if (mounted && !_closing) {
        setState(() {
          _loading = false;
          _error = e.toString();
        });
      }
    }
  }

  Future<bool> _create(VideoViewType type, int generation) async {
    final uri = item.uri;
    final opts = VideoPlayerOptions(allowBackgroundPlayback: st.flag('backgroundVideoAudio'));
    VideoPlayerController c;
    if (uri.startsWith('file://')) {
      c = VideoPlayerController.file(File(Uri.parse(uri).toFilePath()), viewType: type, videoPlayerOptions: opts);
    } else {
      c = VideoPlayerController.contentUri(Uri.parse(uri), viewType: type, videoPlayerOptions: opts);
    }
    try {
      await c.initialize();
      if (!mounted || _closing || generation != _loadGeneration) {
        await c.dispose();
        return false;
      }
    } catch (e) {
      try { await c.dispose(); } catch (_) {}
      if (type == VideoViewType.platformView && mounted && !_closing && generation == _loadGeneration) {
        // Fallback: texture rendering (HDR is tone-mapped by the platform).
        return _create(VideoViewType.textureView, generation);
      }
      if (mounted && !_closing) {
        setState(() {
          _loading = false;
          _error = e.toString();
        });
      }
      return false;
    }
    c.addListener(_tick);
    _c = c;
    return true;
  }

  void _tick() {
    final c = _c;
    if (c == null || !mounted) return;
    final v = c.value;
    if (videoPlaybackActive.value != v.isPlaying) videoPlaybackActive.value = v.isPlaying;
    _lastPosMs = v.position.inMilliseconds;
    _lastPosAt = DateTime.now();
    if (v.hasError && _error == null) {
      setState(() => _error = v.errorDescription ?? 'playback error');
      return;
    }
    if (_abA != null && _abB != null && _lastPosMs >= _abB!) {
      c.seekTo(Duration(milliseconds: _abA!));
    }
    if (v.isCompleted && !(_abA != null && _abB != null)) {
      if (_index < widget.queue.length - 1) {
        _next();
        return;
      } else {
        videoPlaybackActive.value = false;
        ref.read(userDataProvider.notifier).recordPlayback(item, 0);
        setState(() => _controls = true);
      }
    }
    if (_seekTarget == null) setState(() {});
  }

  int get _estimatedPos {
    final c = _c;
    if (c == null) return 0;
    if (!c.value.isPlaying) return _lastPosMs;
    return _lastPosMs + (DateTime.now().difference(_lastPosAt).inMilliseconds * _speed).round();
  }

  void _startTimers() {
    _saveTimer?.cancel();
    _saveTimer = Timer.periodic(const Duration(seconds: 5), (_) => _saveProgress());
    _subTimer?.cancel();
    _subTimer = Timer.periodic(const Duration(milliseconds: 120), (_) {
      if (!mounted || _subIdx < 0) return;
      final t = _subs[_subIdx].textAt(_estimatedPos, _subOffset);
      if (t != _subText) setState(() => _subText = t);
    });
  }

  void _saveProgress() {
    final c = _c;
    if (c == null || !c.value.isInitialized) return;
    final pos = c.value.position.inMilliseconds;
    final dur = c.value.duration.inMilliseconds;
    final finished = dur > 0 && pos > dur - 5000;
    final m = MediaItem(
      id: item.id, uri: item.uri, kind: item.kind, title: item.title, name: item.name, path: item.path, folder: item.folder,
      size: item.size, added: item.added, mime: item.mime, width: c.value.size.width.toInt(), height: c.value.size.height.toInt(),
      duration: dur,
    );
    ref.read(userDataProvider.notifier).recordPlayback(m, finished ? 0 : pos);
  }

  void _armPip() {
    final s = _c?.value.size ?? const Size(16, 9);
    _native.armPip(st.flag('autoPip'), s.width.round().clamp(1, 10000), s.height.round().clamp(1, 10000));
  }

  Future<void> _loadAudioTracks() async {
    try {
      final c = _c;
      if (c == null || !c.isAudioTrackSupportAvailable()) return;
      final t = await c.getAudioTracks();
      if (mounted) setState(() => _audioTracks = t);
    } catch (_) {}
  }

  Future<void> _autoLoadSubtitle() async {
    if (!st.flag('subAutoLoad')) return;
    final p = item.path;
    if (p == null) return;
    final dot = p.lastIndexOf('.');
    if (dot < 0) return;
    final base = p.substring(0, dot);
    for (final ext in ['srt', 'vtt', 'ass', 'ssa']) {
      try {
        final f = File('$base.$ext');
        if (await f.exists()) {
          final text = utf8.decode(await f.readAsBytes(), allowMalformed: true);
          final tr = parseSubtitles(f.path.split('/').last, text);
          if (tr != null && mounted) {
            setState(() {
              _subs.add(tr);
              _subIdx = _subs.length - 1;
            });
            return;
          }
        }
      } catch (_) {}
    }
  }

  Future<void> _pickSubtitle() async {
    try {
      final r = await FilePicker.platform.pickFiles(type: FileType.any, withData: true);
      final f = r?.files.single;
      if (f == null || f.bytes == null) return;
      final tr = parseSubtitles(f.name, utf8.decode(f.bytes!, allowMalformed: true));
      if (tr == null) {
        if (mounted) toast(context, context.t('sub_invalid'));
        return;
      }
      setState(() {
        _subs.add(tr);
        _subIdx = _subs.length - 1;
        _subOffset = 0;
      });
    } catch (_) {
      if (mounted) toast(context, context.t('action_failed'));
    }
  }

  // ---- controls ----
  void _scheduleHide() {
    _hideTimer?.cancel();
    if (_c?.value.isPlaying == true) {
      _hideTimer = Timer(const Duration(seconds: 3, milliseconds: 500), () {
        if (mounted && _seekTarget == null) setState(() => _controls = false);
      });
    }
  }

  void _toggleControls() {
    setState(() => _controls = !_controls);
    if (_controls) _scheduleHide();
  }

  void _togglePlay() {
    final c = _c;
    if (c == null) return;
    if (c.value.isPlaying) {
      c.pause();
      _hideTimer?.cancel();
    } else {
      if (c.value.isCompleted) c.seekTo(Duration.zero);
      c.play();
      _scheduleHide();
    }
    setState(() {});
  }

  Future<void> _seekRel(int ms) async {
    final c = _c;
    if (c == null) return;
    final dur = c.value.duration.inMilliseconds;
    final t = (c.value.position.inMilliseconds + ms).clamp(0, dur > 0 ? dur : 1 << 31);
    await c.seekTo(Duration(milliseconds: t));
    _showHud(ms > 0 ? Icons.fast_forward_rounded : Icons.fast_rewind_rounded, null, '${ms > 0 ? '+' : '−'}${(ms.abs() / 1000).round()}s');
  }

  void _showHud(IconData icon, double? value, [String? text]) {
    _hudTimer?.cancel();
    setState(() {
      _hudIcon = icon;
      _hudValue = value;
      _hudText = text;
    });
    _hudTimer = Timer(const Duration(milliseconds: 900), () {
      if (mounted) setState(() => _hudIcon = Icons.circle);
    });
  }

  bool get _hudVisible => _hudTimer?.isActive == true;

  Future<void> _next() async {
    if (_closing) return;
    if (_index < widget.queue.length - 1) {
      _saveProgress();
      setState(() => _index++);
      await _load();
    }
  }

  Future<void> _prev() async {
    if (_closing) return;
    if (_index > 0) {
      _saveProgress();
      setState(() => _index--);
      await _load();
    }
  }

  void _applyOrientation({bool auto = false}) {
    final s = _c?.value.size ?? Size.zero;
    switch (_orient) {
      case _Orient.landscape:
        SystemChrome.setPreferredOrientations([DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
        break;
      case _Orient.portrait:
        SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
        break;
      case _Orient.auto:
        if (auto && s.width > s.height) {
          SystemChrome.setPreferredOrientations([DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight, DeviceOrientation.portraitUp]);
        } else {
          SystemChrome.setPreferredOrientations(DeviceOrientation.values);
        }
    }
  }

  void _cycleOrientation() {
    setState(() => _orient = _Orient.values[(_orient.index + 1) % 3]);
    _applyOrientation();
    final names = {_Orient.auto: context.t('orient_auto'), _Orient.landscape: context.t('orient_landscape'), _Orient.portrait: context.t('orient_portrait')};
    toast(context, names[_orient]!);
  }

  Future<void> _enterPip() async {
    final s = _c?.value.size ?? const Size(16, 9);
    final ok = await _native.enterPip(s.width.round().clamp(1, 10000), s.height.round().clamp(1, 10000));
    if (!ok && mounted) toast(context, context.t('pip_unsupported'));
  }

  void _setSleep(int? minutes) {
    _sleepTimer?.cancel();
    _sleepAt = null;
    if (minutes != null) {
      _sleepAt = DateTime.now().add(Duration(minutes: minutes));
      _sleepTimer = Timer(Duration(minutes: minutes), () {
        _c?.pause();
        if (mounted) {
          setState(() => _sleepAt = null);
          toast(context, context.t('sleep_done'));
        }
      });
      toast(context, context.t('sleep_set', {'n': minutes}));
    }
    setState(() {});
  }

  Future<void> _screenshot() async {
    final c = _c;
    if (c == null) return;
    final bytes = await _native.frame(item.uri, c.value.position.inMilliseconds, width: 0);
    var ok = false;
    if (bytes != null) ok = await _native.saveImage(bytes, 'GP_${DateTime.now().millisecondsSinceEpoch}.jpg');
    if (mounted) toast(context, ok ? context.t('screenshot_saved') : context.t('screenshot_failed'));
  }

  // ---- gestures ----
  void _vStart(DragStartDetails d, double w) {
    if (!st.flag('gestures') || _locked) return;
    _gesture = d.localPosition.dx < w / 2 ? 'b' : 'v';
  }

  void _vUpdate(DragUpdateDetails d, double h) {
    if (_gesture == null) return;
    final delta = -d.delta.dy / (h * 0.7);
    if (_gesture == 'b') {
      _brightness = (_brightness + delta).clamp(0.02, 1.0);
      _native.setBrightness(_brightness);
      _showHud(Icons.brightness_6_rounded, _brightness);
    } else {
      _volume = (_volume + delta).clamp(0.0, 1.0);
      _native.setVolume(_volume);
      _showHud(_volume == 0 ? Icons.volume_off_rounded : Icons.volume_up_rounded, _volume);
    }
  }

  void _hStart(DragStartDetails d) {
    if (!st.flag('gestures') || _locked || _c == null) return;
    _seekStart = _c!.value.position;
    _seekTarget = _seekStart;
  }

  void _hUpdate(DragUpdateDetails d, double w) {
    final c = _c;
    if (_seekTarget == null || c == null) return;
    final dur = c.value.duration.inMilliseconds;
    final span = dur.clamp(1000, 300000);
    final ms = (_seekTarget!.inMilliseconds + d.delta.dx / w * span).clamp(0, dur).round();
    setState(() => _seekTarget = Duration(milliseconds: ms));
    _requestPreview(ms);
  }

  void _hEnd() {
    final t = _seekTarget;
    _seekTarget = null;
    if (t != null) _c?.seekTo(t);
    setState(() => _preview = null);
  }

  Future<void> _requestPreview(int ms) async {
    final now = DateTime.now();
    if (now.difference(_lastPreview).inMilliseconds < 220) return;
    _lastPreview = now;
    final b = await _native.frame(item.uri, ms, width: 320);
    if (mounted && _seekTarget != null) setState(() => _preview = b);
  }

  // ---- lifecycle ----
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive || state == AppLifecycleState.paused || state == AppLifecycleState.detached) {
      _saveProgress();
    }
    if (state == AppLifecycleState.paused && !_inPip && !st.flag('backgroundVideoAudio')) {
      _c?.pause();
      videoPlaybackActive.value = false;
    }
  }

  Future<void> _releaseCurrentController() async {
    final controller = _c;
    _c = null;
    if (controller == null) return;
    controller.removeListener(_tick);
    // Pause is awaited before dispose so the native ExoPlayer cannot outlive
    // this route or overlap the next controller's audio output.
    try {
      if (controller.value.isInitialized) {
        await controller.pause();
      }
    } catch (e) {
      debugPrint('GOLDEN PLAYER video pause during release failed: $e');
    }
    try {
      await controller.dispose();
    } catch (e) {
      debugPrint('GOLDEN PLAYER video dispose failed: $e');
    }
  }

  Future<void> _closeAndPop() async {
    if (_closing) return;
    _closing = true;
    ++_loadGeneration; // invalidate any initialization still in flight
    _saveProgress();
    videoPlaybackActive.value = false;
    try { await _loadTask; } catch (_) {}
    _saveProgress();
    await _releaseCurrentController();
    if (!mounted) return;
    _allowPop = true;
    setState(() {});
    Navigator.of(context).pop();
  }

  @override
  void dispose() {
    _closing = true;
    ++_loadGeneration;
    videoPlaybackActive.value = false;
    WidgetsBinding.instance.removeObserver(this);
    _saveProgress();
    _hideTimer?.cancel();
    _saveTimer?.cancel();
    _subTimer?.cancel();
    _sleepTimer?.cancel();
    _hudTimer?.cancel();
    _pipSub?.cancel();
    // Fallback for routes removed by an external navigator operation. Normal
    // back/button exits are intercepted by PopScope and await this release.
    unawaited(() async {
      try { await _loadTask; } catch (_) {}
      await _releaseCurrentController();
    }());
    _native.armPip(false, 16, 9);
    _native.setBrightness(-1);
    _native.keepScreenOn(false);
    SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  // ---- build ----
  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;
    final c = _c;
    final brand = Brand.of(context);
    final settings = ref.watch(settingsProvider);
    return PopScope<void>(
      canPop: _allowPop,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) unawaited(_closeAndPop());
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(fit: StackFit.expand, children: [
          if (c != null && c.value.isInitialized) _videoSurface(c, size),
          if (_loading) Center(child: CircularProgressIndicator(color: brand.accent)),
          if (_error != null) _errorView(),
          if (_error == null && c != null)
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _locked ? () => setState(() => _controls = !_controls) : _toggleControls,
                onDoubleTapDown: (d) => _doubleTapSide = (d.localPosition.dx < size.width / 3) ? 0 : (d.localPosition.dx > size.width * 2 / 3 ? 2 : 1),
                onDoubleTap: () {
                  if (_locked) return;
                  final step = st.integer('seekStep') * 1000;
                  if (_doubleTapSide == 0) {
                    _seekRel(-step);
                  } else if (_doubleTapSide == 2) {
                    _seekRel(step);
                  } else {
                    _togglePlay();
                  }
                },
                onVerticalDragStart: (d) => _vStart(d, size.width),
                onVerticalDragUpdate: (d) => _vUpdate(d, size.height),
                onVerticalDragEnd: (_) => _gesture = null,
                onHorizontalDragStart: _hStart,
                onHorizontalDragUpdate: (d) => _hUpdate(d, size.width),
                onHorizontalDragEnd: (_) => _hEnd(),
              ),
            ),
          if (_subText != null && _subIdx >= 0 && !_inPip) _subtitleWidget(settings, size),
          if (_hudVisible && _hudIcon != Icons.circle) _hud(),
          if (_seekTarget != null) _seekOverlay(),
          if (_controls && !_inPip && c != null && _error == null && !_loading) _overlay(c, settings),
        ]),
      ),
    );
  }

  Widget _videoSurface(VideoPlayerController c, Size screen) {
    final v = c.value;
    final video = VideoPlayer(c);
    switch (_aspect) {
      case 1:
        return SizedBox.expand(
          child: FittedBox(fit: BoxFit.cover, clipBehavior: Clip.hardEdge, child: SizedBox(width: v.size.width, height: v.size.height, child: video)),
        );
      case 2:
        return SizedBox.expand(child: video);
      case 3:
        return Center(child: AspectRatio(aspectRatio: 16 / 9, child: video));
      case 4:
        return Center(child: AspectRatio(aspectRatio: 4 / 3, child: video));
      default:
        return Center(child: AspectRatio(aspectRatio: v.aspectRatio == 0 ? 16 / 9 : v.aspectRatio, child: video));
    }
  }

  Widget _subtitleWidget(Settings s, Size size) {
    final fs = s.number('subSize');
    return Positioned(
      left: 24,
      right: 24,
      bottom: _controls ? 110 : 36,
      child: IgnorePointer(
        child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(color: s.flag('subBg') ? Colors.black.withValues(alpha: 0.6) : null, borderRadius: BorderRadius.circular(8)),
            child: Text(
              _subText!,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: fs,
                height: 1.25,
                color: Color(s.integer('subColor')),
                fontWeight: FontWeight.w600,
                shadows: s.flag('subBg') ? null : const [Shadow(blurRadius: 4, color: Colors.black), Shadow(blurRadius: 8, color: Colors.black)],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _hud() {
    final accent = Brand.of(context).accent;
    return Center(
      child: IgnorePointer(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
          decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.65), borderRadius: BorderRadius.circular(18), border: Border.all(color: accent.withValues(alpha: 0.5))),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(_hudIcon, color: accent, size: 30),
            if (_hudValue != null) ...[
              const SizedBox(height: 10),
              SizedBox(width: 110, child: LinearProgressIndicator(value: _hudValue, minHeight: 4, borderRadius: BorderRadius.circular(2))),
            ],
            if (_hudText != null) ...[
              const SizedBox(height: 6),
              Text(_hudText!, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
            ],
          ]),
        ),
      ),
    );
  }

  Widget _seekOverlay() {
    final l = context.l10n;
    final t = _seekTarget!;
    final delta = t.inMilliseconds - _seekStart.inMilliseconds;
    return Center(
      child: IgnorePointer(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (_preview != null)
            Container(
              width: 200,
              margin: const EdgeInsets.only(bottom: 10),
              decoration: BoxDecoration(borderRadius: BorderRadius.circular(12), border: Border.all(color: Brand.of(context).accent, width: 2)),
              child: ClipRRect(borderRadius: BorderRadius.circular(10), child: Image.memory(_preview!, gaplessPlayback: true, fit: BoxFit.cover)),
            ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
            decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.7), borderRadius: BorderRadius.circular(14)),
            child: Text('${l.duration(t.inMilliseconds)}  (${delta >= 0 ? '+' : '−'}${l.duration(delta.abs())})',
                style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700)),
          ),
        ]),
      ),
    );
  }

  Widget _errorView() {
    final msg = _error ?? '';
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.error_outline_rounded, color: Colors.orangeAccent, size: 56),
          const SizedBox(height: 14),
          Text(context.t('video_error'), textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Text(context.t('video_error_hint'), textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70)),
          const SizedBox(height: 8),
          Text(msg.length > 160 ? '${msg.substring(0, 160)}…' : msg, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white38, fontSize: 11)),
          const SizedBox(height: 18),
          Wrap(spacing: 10, runSpacing: 10, alignment: WrapAlignment.center, children: [
            FilledButton.icon(onPressed: _load, icon: const Icon(Icons.refresh_rounded), label: Text(context.t('retry'))),
            if (_index < widget.queue.length - 1) OutlinedButton(onPressed: _next, child: Text(context.t('next'), style: const TextStyle(color: Colors.white))),
            OutlinedButton(onPressed: () => showMediaInfo(context, ref, item), child: Text(context.t('media_info'), style: const TextStyle(color: Colors.white))),
            TextButton(onPressed: () => Navigator.pop(context), child: Text(context.t('close'))),
          ]),
        ]),
      ),
    );
  }

  Widget _overlay(VideoPlayerController c, Settings settings) {
    final brand = Brand.of(context);
    final l = context.l10n;
    final v = c.value;
    final dur = v.duration.inMilliseconds;
    final pos = (_seekTarget ?? v.position).inMilliseconds.clamp(0, dur > 0 ? dur : 1);
    if (_locked) {
      return SafeArea(
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: IconButton.filled(onPressed: () => setState(() => _locked = false), icon: const Icon(Icons.lock_open_rounded), tooltip: context.t('unlock')),
          ),
        ),
      );
    }
    final fav = ref.watch(userDataProvider).isFavorite(item);
    final bar = Colors.black.withValues(alpha: 0.65);
    return Stack(children: [
      Positioned(
        top: 0,
        left: 0,
        right: 0,
        child: Container(
          decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [bar, Colors.transparent])),
          child: SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(4, 4, 8, 12),
              child: Row(children: [
                IconButton(icon: const Icon(Icons.arrow_back_rounded, color: Colors.white), onPressed: () => Navigator.pop(context)),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(item.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 16)),
                    if (v.size.width > 0)
                      Text('${v.size.width.toInt()}×${v.size.height.toInt()}${_sleepAt != null ? '  ·  ⏾' : ''}${_abA != null ? '  ·  A-B' : ''}',
                          style: const TextStyle(color: Colors.white60, fontSize: 12)),
                  ]),
                ),
                IconButton(
                    tooltip: context.t('favorite'),
                    icon: Icon(fav ? Icons.favorite_rounded : Icons.favorite_border_rounded, color: fav ? brand.accent : Colors.white),
                    onPressed: () => ref.read(userDataProvider.notifier).toggleFavorite(item)),
                IconButton(tooltip: context.t('pip'), icon: const Icon(Icons.picture_in_picture_alt_rounded, color: Colors.white), onPressed: _enterPip),
                IconButton(tooltip: context.t('more'), icon: const Icon(Icons.more_vert_rounded, color: Colors.white), onPressed: _moreSheet),
              ]),
            ),
          ),
        ),
      ),
      Center(
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          _roundBtn(Icons.skip_previous_rounded, _index > 0 ? _prev : null, 34),
          const SizedBox(width: 18),
          _roundBtn(Icons.replay_10_rounded, () => _seekRel(-st.integer('seekStep') * 1000), 34),
          const SizedBox(width: 18),
          Container(
            decoration: BoxDecoration(shape: BoxShape.circle, color: brand.accent, boxShadow: [BoxShadow(color: brand.accent.withValues(alpha: 0.4), blurRadius: 24)]),
            child: IconButton(
              iconSize: 46,
              padding: const EdgeInsets.all(12),
              icon: Icon(v.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded, color: onColor(brand.accent)),
              onPressed: _togglePlay,
            ),
          ),
          const SizedBox(width: 18),
          _roundBtn(Icons.forward_10_rounded, () => _seekRel(st.integer('seekStep') * 1000), 34),
          const SizedBox(width: 18),
          _roundBtn(Icons.skip_next_rounded, _index < widget.queue.length - 1 ? _next : null, 34),
        ]),
      ),
      Positioned(
        left: 0,
        right: 0,
        bottom: 0,
        child: Container(
          decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.bottomCenter, end: Alignment.topCenter, colors: [bar, Colors.transparent])),
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 18, 16, 6),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Row(children: [
                  Text(l.duration(pos), style: const TextStyle(color: Colors.white, fontSize: 12)),
                  Expanded(
                    child: SliderTheme(
                      data: SliderTheme.of(context).copyWith(thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7), inactiveTrackColor: Colors.white24),
                      child: Slider(
                        value: pos.toDouble().clamp(0, (dur > 0 ? dur : 1).toDouble()),
                        max: (dur > 0 ? dur : 1).toDouble(),
                        onChangeStart: (_) {
                          _hideTimer?.cancel();
                          _seekStart = c.value.position;
                          _seekTarget = _seekStart;
                        },
                        onChanged: (x) {
                          setState(() => _seekTarget = Duration(milliseconds: x.round()));
                          _requestPreview(x.round());
                        },
                        onChangeEnd: (x) {
                          c.seekTo(Duration(milliseconds: x.round()));
                          setState(() {
                            _seekTarget = null;
                            _preview = null;
                          });
                          _scheduleHide();
                        },
                      ),
                    ),
                  ),
                  Text(l.duration(dur), style: const TextStyle(color: Colors.white, fontSize: 12)),
                ]),
                Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                  IconButton(tooltip: context.t('lock'), icon: const Icon(Icons.lock_outline_rounded, color: Colors.white), onPressed: () => setState(() => _locked = true)),
                  IconButton(tooltip: context.t('subtitles'), icon: Icon(Icons.subtitles_rounded, color: _subIdx >= 0 ? brand.accent : Colors.white), onPressed: _subtitleSheet),
                  IconButton(tooltip: context.t('audio_tracks'), icon: const Icon(Icons.audiotrack_rounded, color: Colors.white), onPressed: _audioSheet),
                  TextButton(onPressed: _speedSheet, child: Text('${_speed == _speed.roundToDouble() ? _speed.toInt() : _speed}×', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800))),
                  IconButton(tooltip: context.t('aspect_ratio'), icon: const Icon(Icons.aspect_ratio_rounded, color: Colors.white), onPressed: _aspectSheet),
                  IconButton(tooltip: context.t('rotation'), icon: const Icon(Icons.screen_rotation_rounded, color: Colors.white), onPressed: _cycleOrientation),
                ]),
              ]),
            ),
          ),
        ),
      ),
    ]);
  }

  Widget _roundBtn(IconData i, VoidCallback? f, double size) => IconButton(
      iconSize: size, icon: Icon(i, color: f == null ? Colors.white30 : Colors.white), onPressed: f == null ? null : () {
        f();
        _scheduleHide();
      });

  // ---- sheets ----
  Future<void> _sheet(Widget Function(BuildContext, StateSetter) builder) async {
    _hideTimer?.cancel();
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.85),
          child: StatefulBuilder(builder: builder),
        ),
      ),
    );
    _scheduleHide();
  }

  void _speedSheet() {
    const speeds = [0.25, 0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0, 3.0, 4.0];
    _sheet((ctx, set) => ListView(shrinkWrap: true, children: [
          ListTile(title: Text(ctx.t('playback_speed'), style: const TextStyle(fontWeight: FontWeight.w800))),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final s in speeds)
              Padding(
                padding: const EdgeInsets.only(left: 16),
                child: ChoiceChip(
                  label: Text('$s×'),
                  selected: _speed == s,
                  onSelected: (_) async {
                    await _c?.setPlaybackSpeed(s);
                    setState(() => _speed = s);
                    set(() {});
                  },
                ),
              ),
          ]),
          const SizedBox(height: 16),
        ]));
  }

  void _aspectSheet() {
    final names = [ctx0('aspect_fit'), ctx0('aspect_fill'), ctx0('aspect_stretch'), '16:9', '4:3'];
    _sheet((ctx, set) => ListView(shrinkWrap: true, children: [
          for (var i = 0; i < names.length; i++)
            ListTile(
              title: Text(names[i]),
              trailing: _aspect == i ? Icon(Icons.check_rounded, color: Brand.of(ctx).accent) : null,
              onTap: () {
                setState(() => _aspect = i);
                Navigator.pop(ctx);
              },
            ),
        ]));
  }

  String ctx0(String k) => context.t(k);

  void _audioSheet() {
    _loadAudioTracks();
    _sheet((ctx, set) {
      final c = _c;
      final supported = c != null && c.isAudioTrackSupportAvailable();
      return ListView(shrinkWrap: true, children: [
        ListTile(title: Text(ctx.t('audio_tracks'), style: const TextStyle(fontWeight: FontWeight.w800))),
        if (!supported || _audioTracks.isEmpty)
          Padding(padding: const EdgeInsets.all(20), child: Text(ctx.t('no_audio_tracks')))
        else
          for (final t in _audioTracks)
            ListTile(
              leading: const Icon(Icons.audiotrack_rounded),
              title: Text(t.label ?? t.language ?? 'Track ${t.id}'),
              subtitle: Text([
                if (t.language != null && t.language != 'und') t.language!,
                if (t.codec != null) t.codec!,
                if (t.channelCount != null) channelLayout(t.channelCount!),
                if (t.sampleRate != null) '${(t.sampleRate! / 1000).toStringAsFixed(1)} kHz',
                if (t.bitrate != null) '${(t.bitrate! / 1000).round()} kbps',
              ].join(' · ')),
              trailing: t.isSelected ? Icon(Icons.check_circle_rounded, color: Brand.of(ctx).accent) : null,
              onTap: () async {
                await c.selectAudioTrack(t.id);
                final nt = await c.getAudioTracks();
                if (mounted) setState(() => _audioTracks = nt);
                set(() {});
              },
            ),
      ]);
    });
  }

  void _subtitleSheet() {
    _sheet((ctx, set) {
      final s = ref.read(settingsProvider);
      final n = ref.read(settingsProvider.notifier);
      return ListView(shrinkWrap: true, children: [
        ListTile(title: Text(ctx.t('subtitles'), style: const TextStyle(fontWeight: FontWeight.w800))),
        RadioListTile<int>(value: -1, groupValue: _subIdx, title: Text(ctx.t('off')), onChanged: (_) {
          setState(() {
            _subIdx = -1;
            _subText = null;
          });
          set(() {});
        }),
        for (var i = 0; i < _subs.length; i++)
          RadioListTile<int>(value: i, groupValue: _subIdx, title: Text(_subs[i].name), onChanged: (_) {
            setState(() => _subIdx = i);
            set(() {});
          }),
        ListTile(
          leading: const Icon(Icons.upload_file_rounded),
          title: Text(ctx.t('load_subtitle')),
          subtitle: const Text('SRT · VTT · ASS · SSA'),
          onTap: () async {
            await _pickSubtitle();
            set(() {});
          },
        ),
        if (_subIdx >= 0) ...[
          const Divider(),
          ListTile(
            title: Text(ctx.t('sub_sync')),
            subtitle: Text('${_subOffset >= 0 ? '+' : ''}${(_subOffset / 1000).toStringAsFixed(1)} s'),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              IconButton(icon: const Icon(Icons.remove_circle_outline), onPressed: () { setState(() => _subOffset -= 100); set(() {}); }),
              IconButton(icon: const Icon(Icons.add_circle_outline), onPressed: () { setState(() => _subOffset += 100); set(() {}); }),
            ]),
          ),
          ListTile(
            title: Text(ctx.t('sub_size')),
            subtitle: Slider(
              min: 12,
              max: 40,
              value: s.number('subSize'),
              onChanged: (v) {
                n.set('subSize', v);
                set(() {});
              },
            ),
          ),
          SwitchListTile(
            title: Text(ctx.t('sub_background')),
            value: s.flag('subBg'),
            onChanged: (v) {
              n.set('subBg', v);
              set(() {});
            },
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Wrap(spacing: 10, children: [
              for (final col in [0xFFFFFFFF, 0xFFFFD700, 0xFF7CFC00, 0xFF00E5FF, 0xFFFF80AB])
                GestureDetector(
                  onTap: () {
                    n.set('subColor', col);
                    set(() {});
                  },
                  child: Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(color: Color(col), shape: BoxShape.circle, border: Border.all(color: s.integer('subColor') == col ? Brand.of(ctx).accent : Colors.white24, width: 3)),
                  ),
                ),
            ]),
          ),
        ],
      ]);
    });
  }

  void _moreSheet() {
    _sheet((ctx, set) => ListView(shrinkWrap: true, children: [
          ListTile(
            leading: const Icon(Icons.info_outline_rounded),
            title: Text(ctx.t('media_info')),
            onTap: () {
              Navigator.pop(ctx);
              final codec = _audioTracks.where((t) => t.isSelected).map((t) => t.codec).whereType<String>().firstOrNull;
              showMediaInfo(context, ref, item, audioCodec: codec);
            },
          ),
          ListTile(
            leading: const Icon(Icons.repeat_rounded),
            title: Text(_abA == null ? ctx.t('ab_set_a') : (_abB == null ? ctx.t('ab_set_b') : ctx.t('ab_clear'))),
            subtitle: _abA != null ? Text('A ${context.l10n.duration(_abA!)}${_abB != null ? '  →  B ${context.l10n.duration(_abB!)}' : ''}') : null,
            onTap: () {
              final p = _c!.value.position.inMilliseconds;
              setState(() {
                if (_abA == null) {
                  _abA = p;
                } else if (_abB == null) {
                  if (p > _abA!) {
                    _abB = p;
                  }
                } else {
                  _abA = _abB = null;
                }
              });
              Navigator.pop(ctx);
            },
          ),
          ListTile(
            leading: const Icon(Icons.bedtime_outlined),
            title: Text(ctx.t('sleep_timer')),
            subtitle: _sleepAt != null ? Text(ctx.t('sleep_set', {'n': _sleepAt!.difference(DateTime.now()).inMinutes + 1})) : null,
            onTap: () {
              Navigator.pop(ctx);
              _sleepSheet();
            },
          ),
          ListTile(leading: const Icon(Icons.photo_camera_outlined), title: Text(ctx.t('screenshot')), onTap: () {
            Navigator.pop(ctx);
            _screenshot();
          }),
          ListTile(leading: const Icon(Icons.playlist_add_rounded), title: Text(ctx.t('add_to_playlist')), onTap: () {
            Navigator.pop(ctx);
            addToPlaylist(context, ref, [item]);
          }),
          ListTile(leading: const Icon(Icons.share_outlined), title: Text(ctx.t('details')), onTap: () {
            Navigator.pop(ctx);
            showDetails(context, item);
          }),
        ]));
  }

  void _sleepSheet() {
    _sheet((ctx, set) => ListView(shrinkWrap: true, children: [
          ListTile(title: Text(ctx.t('sleep_timer'), style: const TextStyle(fontWeight: FontWeight.w800))),
          for (final m in [15, 30, 45, 60, 90])
            ListTile(title: Text(ctx.t('minutes', {'n': m})), onTap: () {
              _setSleep(m);
              Navigator.pop(ctx);
            }),
          ListTile(title: Text(ctx.t('off')), onTap: () {
            _setSleep(null);
            Navigator.pop(ctx);
          }),
        ]));
  }
}
