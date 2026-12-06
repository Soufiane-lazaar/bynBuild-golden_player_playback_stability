import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';

import '../../core/media_actions.dart';
import '../../core/widgets.dart';
import '../../data/settings.dart';
import '../../data/user_data.dart';
import '../../domain/models.dart';
import '../../localization/l10n.dart';
import '../../theme/app_theme.dart';
import 'music_controller.dart';

void openNowPlaying(BuildContext context) {
  Navigator.of(context, rootNavigator: true).push(PageRouteBuilder(
    opaque: true,
    transitionDuration: Brand.of(context).dur(320),
    reverseTransitionDuration: Brand.of(context).dur(260),
    pageBuilder: (_, __, ___) => const NowPlayingScreen(),
    transitionsBuilder: (_, a, __, child) => SlideTransition(
      position: Tween(begin: const Offset(0, 1), end: Offset.zero).animate(CurvedAnimation(parent: a, curve: Curves.easeOutCubic)),
      child: child,
    ),
  ));
}

class MiniPlayer extends ConsumerWidget {
  const MiniPlayer({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final m = ref.watch(musicProvider);
    final cur = m.current;
    if (cur == null) return const SizedBox.shrink();
    final brand = Brand.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 0, 10, 6),
      child: AppCard(
        radius: 18,
        blur: true,
        onTap: () => openNowPlaying(context),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 4, 4),
            child: Row(children: [
              SizedBox(width: 44, height: 44, child: MediaThumb(item: cur, size: 128, radius: 10)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(cur.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
                  Text(cur.artistOrUnknown.isEmpty ? cur.folderName : cur.artistOrUnknown, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant)),
                ]),
              ),
              IconButton(icon: Icon(m.playing ? Icons.pause_rounded : Icons.play_arrow_rounded, color: brand.accentText, size: 30), onPressed: m.toggle),
              IconButton(icon: const Icon(Icons.skip_next_rounded), onPressed: m.next),
            ]),
          ),
          StreamBuilder<Duration>(
            stream: m.player.positionStream,
            builder: (c, s) {
              final d = m.player.duration?.inMilliseconds ?? cur.duration;
              final v = d > 0 ? ((s.data?.inMilliseconds ?? 0) / d).clamp(0.0, 1.0) : 0.0;
              return Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 6),
                child: LinearProgressIndicator(value: v, minHeight: 2.5, borderRadius: BorderRadius.circular(2)),
              );
            },
          ),
        ]),
      ),
    );
  }
}

class NowPlayingScreen extends ConsumerStatefulWidget {
  const NowPlayingScreen({super.key});
  @override
  ConsumerState<NowPlayingScreen> createState() => _NowPlayingScreenState();
}

class _NowPlayingScreenState extends ConsumerState<NowPlayingScreen> {
  bool _lyrics = false;
  double? _drag;

  @override
  Widget build(BuildContext context) {
    final m = ref.watch(musicProvider);
    final cur = m.current;
    final brand = Brand.of(context);
    if (cur == null) {
      return Scaffold(
        appBar: AppBar(),
        body: Column(children: [
          Expanded(child: EmptyState(icon: Icons.music_off_rounded, title: context.t('nothing_playing'))),
          if (m.error != null)
            Padding(
              padding: const EdgeInsets.all(16),
              child: AppCard(child: Row(children: [
                const Icon(Icons.error_outline_rounded, color: Colors.redAccent),
                const SizedBox(width: 10),
                Expanded(child: Text(m.error!, style: const TextStyle(fontSize: 12))),
                IconButton(icon: const Icon(Icons.close_rounded), onPressed: m.clearError),
              ])),
            ),
        ]),
      );
    }
    final fav = ref.watch(userDataProvider).isFavorite(cur);
    final cs = Theme.of(context).colorScheme;
    final l = context.l10n;
    return Scaffold(
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color.lerp(cs.surface, brand.accent, brand.isDark ? 0.28 : 0.35)!, cs.surface, cs.surface],
          ),
        ),
        child: SafeArea(
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
              child: Row(children: [
                IconButton(icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 32), onPressed: () => Navigator.pop(context)),
                Expanded(child: Text(context.t('now_playing'), textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w800, letterSpacing: 0.5))),
                IconButton(icon: const Icon(Icons.info_outline_rounded), tooltip: context.t('media_info'), onPressed: () => showMediaInfo(context, ref, cur)),
              ]),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 28),
                child: AnimatedSwitcher(
                  duration: brand.dur(250),
                  child: _lyrics
                      ? LyricsView(key: const ValueKey('lyrics'), item: cur)
                      : Center(
                          key: const ValueKey('art'),
                          child: AspectRatio(
                            aspectRatio: 1,
                            child: Container(
                              decoration: BoxDecoration(borderRadius: BorderRadius.circular(28), boxShadow: [BoxShadow(color: brand.accent.withValues(alpha: 0.28), blurRadius: 40, offset: const Offset(0, 16))]),
                              child: MediaThumb(item: cur, size: 640, radius: 28),
                            ),
                          ),
                        ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(28, 12, 20, 0),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(cur.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
                    const SizedBox(height: 2),
                    Text([cur.artistOrUnknown, cur.albumOrUnknown].where((e) => e.isNotEmpty).join(' · '), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: cs.onSurfaceVariant)),
                  ]),
                ),
                IconButton(
                  icon: Icon(fav ? Icons.favorite_rounded : Icons.favorite_border_rounded, color: fav ? brand.accentText : null),
                  onPressed: () => ref.read(userDataProvider.notifier).toggleFavorite(cur),
                ),
              ]),
            ),
            if (m.error != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 10, 18, 0),
                child: AppCard(
                  radius: 14,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  child: Row(children: [
                    const Icon(Icons.error_outline_rounded, color: Colors.redAccent, size: 19),
                    const SizedBox(width: 8),
                    Expanded(child: Text(m.error!, maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12))),
                    IconButton(visualDensity: VisualDensity.compact, icon: const Icon(Icons.close_rounded, size: 18), onPressed: m.clearError),
                  ]),
                ),
              ),
            StreamBuilder<Duration>(
              stream: m.player.positionStream,
              builder: (c, s) {
                final dur = (m.player.duration ?? Duration(milliseconds: cur.duration)).inMilliseconds;
                final pos = (_drag ?? (s.data?.inMilliseconds ?? 0).toDouble()).clamp(0, dur > 0 ? dur.toDouble() : 1);
                return Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                  child: Column(children: [
                    Slider(
                      value: pos.toDouble(),
                      max: dur > 0 ? dur.toDouble() : 1,
                      onChanged: (v) => setState(() => _drag = v),
                      onChangeEnd: (v) {
                        m.player.seek(Duration(milliseconds: v.round()));
                        setState(() => _drag = null);
                      },
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                        Text(l.duration(pos.round()), style: const TextStyle(fontSize: 12)),
                        Text(l.duration(dur), style: const TextStyle(fontSize: 12)),
                      ]),
                    ),
                  ]),
                );
              },
            ),
            Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
              IconButton(icon: Icon(Icons.shuffle_rounded, color: m.shuffle ? brand.accentText : null), onPressed: () => m.setShuffle(!m.shuffle)),
              IconButton(iconSize: 40, icon: const Icon(Icons.skip_previous_rounded), onPressed: m.previous),
              Container(
                decoration: BoxDecoration(shape: BoxShape.circle, color: brand.accent, boxShadow: [BoxShadow(color: brand.accent.withValues(alpha: 0.45), blurRadius: 22)]),
                child: IconButton(iconSize: 44, padding: const EdgeInsets.all(14), icon: Icon(m.playing ? Icons.pause_rounded : Icons.play_arrow_rounded, color: onColor(brand.accent)), onPressed: m.toggle),
              ),
              IconButton(iconSize: 40, icon: const Icon(Icons.skip_next_rounded), onPressed: m.next),
              IconButton(
                icon: Icon(m.loop == LoopMode.one ? Icons.repeat_one_rounded : Icons.repeat_rounded, color: m.loop == LoopMode.off ? null : brand.accentText),
                onPressed: m.cycleLoop,
              ),
            ]),
            const SizedBox(height: 6),
            Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
              IconButton(tooltip: context.t('lyrics'), icon: Icon(Icons.lyrics_outlined, color: _lyrics ? brand.accentText : null), onPressed: () => setState(() => _lyrics = !_lyrics)),
              IconButton(tooltip: context.t('equalizer'), icon: const Icon(Icons.equalizer_rounded), onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const EqualizerScreen()))),
              IconButton(tooltip: context.t('sleep_timer'), icon: Icon(Icons.bedtime_outlined, color: (m.sleepAt != null || m.sleepAfterTrack) ? brand.accentText : null), onPressed: () => _sleepSheet(m)),
              IconButton(tooltip: context.t('queue'), icon: const Icon(Icons.queue_music_rounded), onPressed: () => _queueSheet()),
              IconButton(tooltip: context.t('add_to_playlist'), icon: const Icon(Icons.playlist_add_rounded), onPressed: () => addToPlaylist(context, ref, [cur])),
            ]),
            const SizedBox(height: 8),
          ]),
        ),
      ),
    );
  }

  void _sleepSheet(MusicController m) {
    showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(title: Text(ctx.t('sleep_timer'), style: const TextStyle(fontWeight: FontWeight.w800))),
          for (final min in [15, 30, 45, 60, 90])
            ListTile(title: Text(ctx.t('minutes', {'n': min})), onTap: () {
              m.setSleep(min);
              Navigator.pop(ctx);
              toast(context, ctx.t('sleep_set', {'n': min}));
            }),
          ListTile(title: Text(ctx.t('end_of_track')), onTap: () {
            m.setSleep(null, afterTrack: true);
            Navigator.pop(ctx);
          }),
          ListTile(title: Text(ctx.t('off')), onTap: () {
            m.setSleep(null);
            Navigator.pop(ctx);
          }),
        ]),
      ),
    );
  }

  void _queueSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => Consumer(builder: (ctx, ref, _) {
        final m = ref.watch(musicProvider);
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.7,
          maxChildSize: 0.95,
          builder: (ctx, sc) => Column(children: [
            ListTile(title: Text(ctx.t('queue'), style: const TextStyle(fontWeight: FontWeight.w800)), subtitle: Text(ctx.t('items_count', {'n': m.queue.length}))),
            Expanded(
              child: ReorderableListView.builder(
                scrollController: sc,
                itemCount: m.queue.length,
                onReorder: m.move,
                itemBuilder: (c, i) {
                  final it = m.queue[i];
                  final playing = i == m.index;
                  return ListTile(
                    key: ValueKey('${it.uri}#$i'),
                    leading: SizedBox(width: 44, height: 44, child: MediaThumb(item: it, size: 96, radius: 8)),
                    title: Text(it.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w700, color: playing ? Brand.of(c).accentText : null)),
                    subtitle: Text(it.artistOrUnknown, maxLines: 1, overflow: TextOverflow.ellipsis),
                    onTap: () => m.playAt(i),
                    trailing: IconButton(icon: const Icon(Icons.close_rounded), onPressed: () => m.removeAt(i)),
                  );
                },
              ),
            ),
          ]),
        );
      }),
    );
  }
}

class _LrcLine {
  _LrcLine(this.ms, this.text);
  final int ms;
  final String text;
}

List<_LrcLine> _parseLrc(String s) {
  final out = <_LrcLine>[];
  final re = RegExp(r'\[(\d{1,2}):(\d{2})(?:[.:](\d{1,3}))?\]');
  for (final line in s.split('\n')) {
    final ms = re.allMatches(line).toList();
    if (ms.isEmpty) continue;
    final text = line.replaceAll(re, '').trim();
    for (final m in ms) {
      final frac = (m.group(3) ?? '0').padRight(3, '0').substring(0, 3);
      out.add(_LrcLine((int.parse(m.group(1)!) * 60 + int.parse(m.group(2)!)) * 1000 + int.parse(frac), text));
    }
  }
  out.sort((a, b) => a.ms.compareTo(b.ms));
  return out;
}

class LyricsView extends ConsumerStatefulWidget {
  const LyricsView({super.key, required this.item});
  final MediaItem item;
  @override
  ConsumerState<LyricsView> createState() => _LyricsViewState();
}

class _LyricsViewState extends ConsumerState<LyricsView> {
  final _sc = ScrollController();
  int _active = -1;

  Future<void> _load() async {
    try {
      final r = await FilePicker.platform.pickFiles(type: FileType.any, withData: true);
      final f = r?.files.single;
      if (f?.bytes == null) return;
      ref.read(userDataProvider.notifier).setLyrics(widget.item.uri, utf8.decode(f!.bytes!, allowMalformed: true));
    } catch (_) {
      if (mounted) toast(context, context.t('action_failed'));
    }
  }

  @override
  void dispose() {
    _sc.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = ref.watch(userDataProvider.select((d) => d.lyrics[widget.item.uri]));
    if (text == null || text.trim().isEmpty) {
      return EmptyState(
        icon: Icons.lyrics_outlined,
        title: context.t('no_lyrics'),
        message: context.t('no_lyrics_hint'),
        actions: [FilledButton.icon(onPressed: _load, icon: const Icon(Icons.upload_file_rounded), label: Text(context.t('load_lyrics')))],
      );
    }
    final lines = _parseLrc(text);
    final accent = Brand.of(context).accentText;
    if (lines.isEmpty) {
      return Stack(children: [
        SingleChildScrollView(padding: const EdgeInsets.symmetric(vertical: 12), child: Text(text, textAlign: TextAlign.center, style: const TextStyle(fontSize: 17, height: 1.7))),
        Align(alignment: AlignmentDirectional.topEnd, child: IconButton(icon: const Icon(Icons.delete_outline_rounded), onPressed: () => ref.read(userDataProvider.notifier).setLyrics(widget.item.uri, null))),
      ]);
    }
    final player = ref.read(musicProvider).player;
    return StreamBuilder<Duration>(
      stream: player.positionStream,
      builder: (c, s) {
        final p = s.data?.inMilliseconds ?? 0;
        var idx = -1;
        for (var i = 0; i < lines.length; i++) {
          if (lines[i].ms <= p) idx = i;
        }
        if (idx != _active) {
          _active = idx;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (_sc.hasClients && idx >= 0) {
              _sc.animateTo((idx * 52.0 - 120).clamp(0, _sc.position.maxScrollExtent), duration: Brand.of(context).dur(300), curve: Curves.easeOut);
            }
          });
        }
        return ListView.builder(
          controller: _sc,
          itemCount: lines.length,
          itemExtent: 52,
          itemBuilder: (c, i) => Center(
            child: Text(
              lines[i].text,
              textAlign: TextAlign.center,
              maxLines: 2,
              style: TextStyle(fontSize: i == idx ? 20 : 16, fontWeight: i == idx ? FontWeight.w800 : FontWeight.w500, color: i == idx ? accent : Theme.of(c).colorScheme.onSurfaceVariant),
            ),
          ),
        );
      },
    );
  }
}

class EqualizerScreen extends ConsumerWidget {
  const EqualizerScreen({super.key});

  String _freq(double hz) => hz >= 1000 ? '${(hz / 1000).toStringAsFixed(hz % 1000 == 0 ? 0 : 1)}k' : hz.round().toString();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final m = ref.watch(musicProvider);
    final s = ref.watch(settingsProvider);
    final p = m.eqParams;
    final custom = m.customPresets();
    return Scaffold(
      appBar: AppBar(title: Text(context.t('equalizer'))),
      body: p == null
          ? EmptyState(icon: Icons.equalizer_rounded, title: context.t('eq_unavailable'), message: context.t('eq_unavailable_hint'))
          : ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 40), children: [
              SwitchListTile(title: Text(context.t('eq_enable')), value: s.flag('eqEnabled'), onChanged: m.setEqEnabled),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final k in [...kEqPresets.keys, ...custom.keys])
                  GestureDetector(
                    onLongPress: custom.containsKey(k) ? () => m.deleteCustomPreset(k) : null,
                    child: ChoiceChip(label: Text(k), selected: s.str('eqPreset') == k, onSelected: (_) => m.applyPreset(k)),
                  ),
              ]),
              if (custom.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text(context.t('eq_delete_hint'), style: const TextStyle(fontSize: 11))),
              const SizedBox(height: 16),
              AppCard(
                padding: const EdgeInsets.fromLTRB(8, 16, 8, 12),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  for (var i = 0; i < p.bands.length; i++)
                    Expanded(
                      child: Column(children: [
                        Text('${m.eqGains[i].toStringAsFixed(1)}', style: const TextStyle(fontSize: 11)),
                        SizedBox(
                          height: 190,
                          child: RotatedBox(
                            quarterTurns: 3,
                            child: Slider(value: m.eqGains[i].clamp(p.minDecibels, p.maxDecibels), min: p.minDecibels, max: p.maxDecibels, onChanged: s.flag('eqEnabled') ? (v) => m.setBand(i, v) : null),
                          ),
                        ),
                        Text('${_freq(p.bands[i].centerFrequency)} Hz', style: const TextStyle(fontSize: 11)),
                      ]),
                    ),
                ]),
              ),
              const SizedBox(height: 8),
              ListTile(
                title: Text(context.t('bass_enhance')),
                subtitle: Slider(value: s.number('bassBoost'), onChanged: s.flag('eqEnabled') ? m.setBass : null),
              ),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.save_outlined),
                  label: Text(context.t('eq_save_preset')),
                  onPressed: () async {
                    final n = await promptText(context, title: context.t('eq_save_preset'));
                    if (n != null && n.trim().isNotEmpty) m.saveCustomPreset(n.trim());
                  },
                ),
              ),
              const SizedBox(height: 16),
              AppCard(
                padding: const EdgeInsets.all(14),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Icon(Icons.info_outline_rounded, color: Brand.of(context).accentText),
                  const SizedBox(width: 10),
                  Expanded(child: Text(context.t('eq_note'), style: const TextStyle(fontSize: 12.5, height: 1.4))),
                ]),
              ),
            ]),
    );
  }
}
