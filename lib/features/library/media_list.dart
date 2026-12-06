import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/media_actions.dart';
import '../../core/widgets.dart';
import '../../data/library.dart';
import '../../data/settings.dart';
import '../../data/user_data.dart';
import '../../domain/models.dart';
import '../../localization/l10n.dart';
import '../../theme/app_theme.dart';
import '../music_player/music_controller.dart';
import '../video_player/video_player_screen.dart';

enum SortKey { name, date, size, duration, type }

int Function(MediaItem, MediaItem) comparator(SortKey k) {
  switch (k) {
    case SortKey.name:
      return (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase());
    case SortKey.date:
      return (a, b) => a.added.compareTo(b.added);
    case SortKey.size:
      return (a, b) => a.size.compareTo(b.size);
    case SortKey.duration:
      return (a, b) => a.duration.compareTo(b.duration);
    case SortKey.type:
      return (a, b) {
        final c = a.extension.compareTo(b.extension);
        return c != 0 ? c : a.title.toLowerCase().compareTo(b.title.toLowerCase());
      };
  }
}

/// Opens [list] at [index] with the right player.
void openMedia(BuildContext context, WidgetRef ref, List<MediaItem> list, int index) {
  final item = list[index];
  if (item.isVideo) {
    final videos = list.where((e) => e.isVideo).toList();
    openVideo(context, videos, videos.indexOf(item));
  } else {
    final audios = list.where((e) => !e.isVideo).toList();
    ref.read(musicProvider).playQueue(audios, audios.indexOf(item));
  }
}

class MediaListView extends ConsumerStatefulWidget {
  const MediaListView({super.key, required this.items, this.header, this.empty, this.onRemove, this.removeLabel, this.progressFor = false});
  final List<MediaItem> items;
  final Widget? header;
  final Widget? empty;
  final void Function(MediaItem)? onRemove; // e.g. remove from playlist / history
  final String? removeLabel;
  final bool progressFor;

  @override
  ConsumerState<MediaListView> createState() => _MediaListViewState();
}

class _MediaListViewState extends ConsumerState<MediaListView> {
  final _search = TextEditingController();
  String _q = '';
  SortKey _sort = SortKey.date;
  bool _asc = false;
  final Set<String> _sel = {};

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<MediaItem> get _view {
    var l = widget.items.where((e) => _q.isEmpty || e.title.toLowerCase().contains(_q) || e.artistOrUnknown.toLowerCase().contains(_q)).toList();
    l.sort(comparator(_sort));
    if (!_asc) l = l.reversed.toList();
    return l;
  }

  void _sortSheet() {
    showModalBottomSheet(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            for (final k in SortKey.values)
              ListTile(
                title: Text(ctx.t('sort_${k.name}')),
                trailing: _sort == k ? Icon(_asc ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded, color: Brand.of(ctx).accent) : null,
                onTap: () {
                  setState(() {
                    if (_sort == k) {
                      _asc = !_asc;
                    } else {
                      _sort = k;
                      _asc = k == SortKey.name || k == SortKey.type;
                    }
                  });
                  set(() {});
                },
              ),
            const SizedBox(height: 12),
          ]),
        ),
      ),
    );
  }

  void _menu(MediaItem it) {
    final data = ref.read(userDataProvider);
    final fav = data.isFavorite(it);
    showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ListTile(title: Text(it.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800)), subtitle: Text(it.folderName)),
            if (!it.isVideo) ...[
              ListTile(leading: const Icon(Icons.playlist_play_rounded), title: Text(ctx.t('play_next')), onTap: () {
                Navigator.pop(ctx);
                ref.read(musicProvider).enqueue(it, next: true);
                toast(context, ctx.t('added_to_queue'));
              }),
              ListTile(leading: const Icon(Icons.queue_music_rounded), title: Text(ctx.t('add_to_queue')), onTap: () {
                Navigator.pop(ctx);
                ref.read(musicProvider).enqueue(it);
                toast(context, ctx.t('added_to_queue'));
              }),
            ],
            ListTile(
              leading: Icon(fav ? Icons.favorite_rounded : Icons.favorite_border_rounded),
              title: Text(fav ? ctx.t('remove_favorite') : ctx.t('favorite')),
              onTap: () {
                Navigator.pop(ctx);
                ref.read(userDataProvider.notifier).toggleFavorite(it);
              },
            ),
            ListTile(leading: const Icon(Icons.playlist_add_rounded), title: Text(ctx.t('add_to_playlist')), onTap: () {
              Navigator.pop(ctx);
              addToPlaylist(context, ref, [it]);
            }),
            if (widget.onRemove != null)
              ListTile(leading: const Icon(Icons.remove_circle_outline), title: Text(widget.removeLabel ?? ctx.t('remove')), onTap: () {
                Navigator.pop(ctx);
                widget.onRemove!(it);
              }),
            ListTile(leading: const Icon(Icons.drive_file_rename_outline_rounded), title: Text(ctx.t('rename')), onTap: () {
              Navigator.pop(ctx);
              renameMedia(context, ref, it);
            }),
            ListTile(leading: const Icon(Icons.info_outline_rounded), title: Text(ctx.t('details')), onTap: () {
              Navigator.pop(ctx);
              showDetails(context, it);
            }),
            if (it.folder != null && !it.folder!.startsWith('SAF') && it.folder != 'Imported')
              ListTile(leading: const Icon(Icons.visibility_off_outlined), title: Text(ctx.t('hide_folder')), onTap: () {
                Navigator.pop(ctx);
                final cur = ref.read(settingsProvider).list('hiddenFolders', '|');
                if (!cur.contains(it.folder)) ref.read(settingsProvider.notifier).set('hiddenFolders', [...cur, it.folder!].join('|'));
                toast(context, context.t('folder_hidden'));
              }),
            ListTile(leading: Icon(Icons.delete_outline_rounded, color: Theme.of(ctx).colorScheme.error), title: Text(ctx.t('delete')), onTap: () {
              Navigator.pop(ctx);
              deleteMedia(context, ref, [it]);
            }),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final view = _view;
    final selecting = _sel.isNotEmpty;
    final history = ref.watch(userDataProvider.select((d) => d.history));
    final histMap = {for (final h in history) h.item.uri: h};
    final selected = view.where((e) => _sel.contains(e.uri)).toList();
    return Column(children: [
      if (selecting)
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
          child: Row(children: [
            IconButton(icon: const Icon(Icons.close_rounded), onPressed: () => setState(_sel.clear)),
            Text('${_sel.length}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
            const Spacer(),
            IconButton(tooltip: context.t('select_all'), icon: const Icon(Icons.select_all_rounded), onPressed: () => setState(() => _sel.addAll(view.map((e) => e.uri)))),
            IconButton(tooltip: context.t('add_to_playlist'), icon: const Icon(Icons.playlist_add_rounded), onPressed: () async {
              await addToPlaylist(context, ref, selected);
              setState(_sel.clear);
            }),
            IconButton(tooltip: context.t('favorite'), icon: const Icon(Icons.favorite_border_rounded), onPressed: () {
              final n = ref.read(userDataProvider.notifier);
              for (final i in selected) {
                if (!ref.read(userDataProvider).isFavorite(i)) n.toggleFavorite(i);
              }
              setState(_sel.clear);
            }),
            if (selected.length == 1) IconButton(tooltip: context.t('rename'), icon: const Icon(Icons.drive_file_rename_outline_rounded), onPressed: () async {
              await renameMedia(context, ref, selected.first);
              setState(_sel.clear);
            }),
            if (selected.length == 1) IconButton(tooltip: context.t('details'), icon: const Icon(Icons.info_outline_rounded), onPressed: () => showDetails(context, selected.first)),
            IconButton(tooltip: context.t('delete'), icon: Icon(Icons.delete_outline_rounded, color: Theme.of(context).colorScheme.error), onPressed: () async {
              final ok = await deleteMedia(context, ref, selected);
              if (ok) setState(_sel.clear);
            }),
          ]),
        )
      else
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
          child: Row(children: [
            Expanded(
              child: TextField(
                controller: _search,
                onChanged: (v) => setState(() => _q = v.trim().toLowerCase()),
                decoration: InputDecoration(
                  hintText: context.t('search_hint'),
                  prefixIcon: const Icon(Icons.search_rounded),
                  suffixIcon: _q.isEmpty ? null : IconButton(icon: const Icon(Icons.close_rounded), onPressed: () => setState(() { _search.clear(); _q = ''; })),
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(vertical: 12),
                ),
              ),
            ),
            IconButton(tooltip: context.t('sort'), icon: const Icon(Icons.sort_rounded), onPressed: _sortSheet),
          ]),
        ),
      if (widget.header != null) widget.header!,
      Expanded(
        child: view.isEmpty
            ? (widget.empty ?? EmptyState(icon: Icons.search_off_rounded, title: context.t('no_results')))
            : RefreshIndicator(
                onRefresh: () => ref.read(libraryProvider.notifier).refresh(),
                child: ListView.builder(
                  physics: const AlwaysScrollableScrollPhysics(),
                  itemCount: view.length,
                  itemExtent: Brand.of(context).compact ? 74 : 82,
                  padding: const EdgeInsets.only(bottom: 96),
                  itemBuilder: (c, i) {
                    final it = view[i];
                    final h = histMap[it.uri];
                    return MediaTile(
                      item: it,
                      selecting: selecting,
                      selected: _sel.contains(it.uri),
                      progress: it.isVideo ? h?.progress : null,
                      trailing: selecting ? null : IconButton(icon: const Icon(Icons.more_vert_rounded), onPressed: () => _menu(it)),
                      onLongPress: () => setState(() => _sel.add(it.uri)),
                      onTap: () {
                        if (selecting) {
                          setState(() => _sel.contains(it.uri) ? _sel.remove(it.uri) : _sel.add(it.uri));
                        } else {
                          if (it.folder != null) ref.read(userDataProvider.notifier).addRecentFolder(it.folder!);
                          openMedia(context, ref, view, i);
                        }
                      },
                    );
                  },
                ),
              ),
      ),
    ]);
  }
}
