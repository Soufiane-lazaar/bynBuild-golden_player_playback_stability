import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/widgets.dart';
import '../../data/library.dart';
import '../../data/settings.dart';
import '../../data/user_data.dart';
import '../../domain/models.dart';
import '../../localization/l10n.dart';
import '../../theme/app_theme.dart';
import '../music_player/music_controller.dart';
import '../search/search_screen.dart';
import 'media_list.dart';

/// Explains why access is needed, offers permission-free alternatives (SAF).
class LibraryEmpty extends ConsumerWidget {
  const LibraryEmpty({super.key, required this.kind});
  final MediaKind kind;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lib = ref.watch(libraryProvider);
    final n = ref.read(libraryProvider.notifier);
    if (lib.loading && !lib.loaded) return Center(child: CircularProgressIndicator(color: Brand.of(context).accent));
    final isVideo = kind == MediaKind.video;
    final actions = <Widget>[
      if (lib.access != AccessState.granted && lib.access != AccessState.permanentlyDenied)
        FilledButton.icon(onPressed: n.requestAccess, icon: const Icon(Icons.lock_open_rounded), label: Text(context.t('grant_access'))),
      if (lib.access == AccessState.permanentlyDenied)
        FilledButton.icon(onPressed: n.openSystemSettings, icon: const Icon(Icons.settings_rounded), label: Text(context.t('open_settings'))),
      OutlinedButton.icon(onPressed: () => _import(context, n), icon: const Icon(Icons.file_open_rounded), label: Text(context.t('import_files'))),
      OutlinedButton.icon(onPressed: n.addFolder, icon: const Icon(Icons.create_new_folder_outlined), label: Text(context.t('add_folder'))),
      if (lib.access == AccessState.granted)
        OutlinedButton.icon(onPressed: n.refresh, icon: const Icon(Icons.refresh_rounded), label: Text(context.t('refresh'))),
    ];
    if (lib.error != null) {
      return EmptyState(icon: Icons.error_outline_rounded, title: context.t('library_error'), message: lib.error, actions: actions);
    }
    return EmptyState(
      icon: isVideo ? Icons.movie_outlined : Icons.library_music_outlined,
      title: context.t(isVideo ? 'no_videos' : 'no_music'),
      message: lib.access == AccessState.granted ? context.t('empty_library_hint') : context.t('access_explain'),
      actions: actions,
    );
  }
}

Future<void> _import(BuildContext context, LibraryNotifier n) async {
  final c = await n.importFiles();
  if (context.mounted && c > 0) toast(context, context.t('imported_n', {'n': c}));
}

class AccessBanner extends ConsumerWidget {
  const AccessBanner({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lib = ref.watch(libraryProvider);
    if (lib.access == AccessState.granted || lib.access == AccessState.unknown) return const SizedBox.shrink();
    final n = ref.read(libraryProvider.notifier);
    return AppCard(
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      padding: const EdgeInsets.all(12),
      radius: 16,
      child: Row(children: [
        Icon(Icons.shield_outlined, color: Brand.of(context).accentText),
        const SizedBox(width: 12),
        Expanded(child: Text(context.t('access_banner'), style: const TextStyle(fontSize: 13))),
        TextButton(onPressed: lib.access == AccessState.permanentlyDenied ? n.openSystemSettings : n.requestAccess, child: Text(context.t(lib.access == AccessState.permanentlyDenied ? 'open_settings' : 'grant_access'))),
      ]),
    );
  }
}

List<Widget> libraryActions(BuildContext context, WidgetRef ref) {
  final n = ref.read(libraryProvider.notifier);
  return [
    IconButton(tooltip: context.t('search'), icon: const Icon(Icons.search_rounded), onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SearchScreen()))),
    PopupMenuButton<String>(
      onSelected: (v) {
        switch (v) {
          case 'refresh':
            n.refresh();
            break;
          case 'import':
            _import(context, n);
            break;
          case 'folder':
            n.addFolder();
            break;
          case 'hidden':
            showHiddenFolders(context, ref);
            break;
        }
      },
      itemBuilder: (c) => [
        PopupMenuItem(value: 'refresh', child: Text(c.t('refresh'))),
        PopupMenuItem(value: 'import', child: Text(c.t('import_files'))),
        PopupMenuItem(value: 'folder', child: Text(c.t('add_folder'))),
        PopupMenuItem(value: 'hidden', child: Text(c.t('hidden_folders'))),
      ],
    ),
  ];
}

void showHiddenFolders(BuildContext context, WidgetRef ref) {
  showModalBottomSheet(
    context: context,
    builder: (ctx) => Consumer(builder: (ctx, ref, _) {
      final hidden = ref.watch(settingsProvider).list('hiddenFolders', '|');
      final lib = ref.watch(libraryProvider);
      return SafeArea(
        child: ListView(shrinkWrap: true, children: [
          ListTile(title: Text(ctx.t('hidden_folders'), style: const TextStyle(fontWeight: FontWeight.w800)), subtitle: Text(ctx.t('hidden_folders_hint'))),
          if (hidden.isEmpty) Padding(padding: const EdgeInsets.all(20), child: Text(ctx.t('none'))),
          for (final h in hidden)
            ListTile(
              leading: const Icon(Icons.visibility_off_outlined),
              title: Text(h),
              trailing: IconButton(
                icon: const Icon(Icons.visibility_outlined),
                onPressed: () => ref.read(settingsProvider.notifier).set('hiddenFolders', hidden.where((e) => e != h).join('|')),
              ),
            ),
          const Divider(),
          ListTile(title: Text(ctx.t('saf_folders'), style: const TextStyle(fontWeight: FontWeight.w800))),
          for (final t in lib.trees)
            ListTile(
              leading: const Icon(Icons.folder_special_outlined),
              title: Text(Uri.decodeComponent(t).split(':').last, maxLines: 1, overflow: TextOverflow.ellipsis),
              trailing: IconButton(icon: const Icon(Icons.delete_outline), onPressed: () => ref.read(libraryProvider.notifier).removeFolder(t)),
            ),
          if (lib.trees.isEmpty) Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 20), child: Text(ctx.t('none'))),
        ]),
      );
    }),
  );
}

// ---------------------------------------------------------------- Videos

class VideosScreen extends ConsumerWidget {
  const VideosScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lib = ref.watch(visibleLibraryProvider);
    final data = ref.watch(userDataProvider);
    return DefaultTabController(
      length: 5,
      child: Scaffold(
        appBar: AppBar(
          title: Text(context.t('videos')),
          actions: libraryActions(context, ref),
          bottom: TabBar(isScrollable: true, tabAlignment: TabAlignment.start, tabs: [
            Tab(text: context.t('all')),
            Tab(text: context.t('folders')),
            Tab(text: context.t('favorites')),
            Tab(text: context.t('history')),
            Tab(text: context.t('playlists')),
          ]),
        ),
        body: TabBarView(children: [
          lib.videos.isEmpty ? const LibraryEmpty(kind: MediaKind.video) : MediaListView(items: lib.videos, header: const AccessBanner()),
          FoldersView(items: lib.videos, kind: MediaKind.video),
          MediaListView(
            items: data.favorites.where((e) => e.isVideo).toList(),
            empty: EmptyState(icon: Icons.favorite_border_rounded, title: context.t('no_favorites'), message: context.t('no_favorites_hint')),
          ),
          MediaListView(
            items: data.history.where((e) => e.item.isVideo).map((e) => e.item).toList(),
            onRemove: (i) => ref.read(userDataProvider.notifier).removeHistory(i.uri),
            empty: EmptyState(icon: Icons.history_rounded, title: context.t('no_history')),
          ),
          PlaylistsView(kind: MediaKind.video),
        ]),
      ),
    );
  }
}

// ---------------------------------------------------------------- Music

class MusicScreen extends ConsumerWidget {
  const MusicScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lib = ref.watch(visibleLibraryProvider);
    final data = ref.watch(userDataProvider);
    final songs = lib.audios;
    Map<String, List<MediaItem>> group(String Function(MediaItem) f) {
      final m = <String, List<MediaItem>>{};
      for (final s in songs) {
        m.putIfAbsent(f(s), () => []).add(s);
      }
      return m;
    }

    final unknown = context.t('unknown');
    return DefaultTabController(
      length: 7,
      child: Scaffold(
        appBar: AppBar(
          title: Text(context.t('music')),
          actions: libraryActions(context, ref),
          bottom: TabBar(isScrollable: true, tabAlignment: TabAlignment.start, tabs: [
            Tab(text: context.t('songs')),
            Tab(text: context.t('artists')),
            Tab(text: context.t('albums')),
            Tab(text: context.t('genres')),
            Tab(text: context.t('folders')),
            Tab(text: context.t('playlists')),
            Tab(text: context.t('favorites')),
          ]),
        ),
        body: songs.isEmpty && data.favorites.every((e) => e.isVideo)
            ? const LibraryEmpty(kind: MediaKind.audio)
            : TabBarView(children: [
                MediaListView(
                  items: songs,
                  header: Column(children: [
                    const AccessBanner(),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Row(children: [
                        Expanded(child: FilledButton.icon(onPressed: () => ref.read(musicProvider).playQueue(songs, 0), icon: const Icon(Icons.play_arrow_rounded), label: Text(context.t('play_all')))),
                        const SizedBox(width: 10),
                        Expanded(child: OutlinedButton.icon(onPressed: () {
                          final l = [...songs]..shuffle();
                          ref.read(musicProvider).playQueue(l, 0, shuffled: true);
                        }, icon: const Icon(Icons.shuffle_rounded), label: Text(context.t('shuffle')))),
                      ]),
                    ),
                    const SizedBox(height: 6),
                  ]),
                ),
                GroupedView(groups: group((s) => s.artistOrUnknown.isEmpty ? unknown : s.artistOrUnknown), icon: Icons.person_rounded),
                GroupedView(groups: group((s) => s.albumOrUnknown.isEmpty ? unknown : s.albumOrUnknown), icon: Icons.album_rounded, art: true),
                GroupedView(groups: group((s) => (s.genre == null || s.genre!.isEmpty) ? unknown : s.genre!), icon: Icons.category_rounded),
                FoldersView(items: songs, kind: MediaKind.audio),
                PlaylistsView(kind: MediaKind.audio),
                MediaListView(
                  items: data.favorites.where((e) => !e.isVideo).toList(),
                  empty: EmptyState(icon: Icons.favorite_border_rounded, title: context.t('no_favorites'), message: context.t('no_favorites_hint')),
                ),
              ]),
      ),
    );
  }
}

// ---------------------------------------------------------------- grouped / folders / playlists

class ItemsScreen extends ConsumerWidget {
  const ItemsScreen({super.key, required this.title, required this.items, this.subtitle, this.onRemove, this.actions});
  final String title;
  final String? subtitle;
  final List<MediaItem> items;
  final void Function(MediaItem)? onRemove;
  final List<Widget>? actions;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final audio = items.isNotEmpty && !items.first.isVideo;
    return Scaffold(
      appBar: AppBar(title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis), actions: actions),
      body: MediaListView(
        items: items,
        onRemove: onRemove,
        header: items.isEmpty
            ? null
            : Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: Row(children: [
                  Expanded(child: FilledButton.icon(onPressed: () => openMedia(context, ref, items, 0), icon: const Icon(Icons.play_arrow_rounded), label: Text(context.t('play_all')))),
                  if (audio) ...[
                    const SizedBox(width: 10),
                    Expanded(child: OutlinedButton.icon(onPressed: () {
                      final l = [...items]..shuffle();
                      ref.read(musicProvider).playQueue(l, 0, shuffled: true);
                    }, icon: const Icon(Icons.shuffle_rounded), label: Text(context.t('shuffle')))),
                  ],
                ]),
              ),
        empty: EmptyState(icon: Icons.folder_open_rounded, title: context.t('empty_list')),
      ),
    );
  }
}

class GroupedView extends StatelessWidget {
  const GroupedView({super.key, required this.groups, required this.icon, this.art = false});
  final Map<String, List<MediaItem>> groups;
  final IconData icon;
  final bool art;

  @override
  Widget build(BuildContext context) {
    final keys = groups.keys.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    if (keys.isEmpty) return EmptyState(icon: icon, title: context.t('empty_list'));
    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 96, top: 6),
      itemCount: keys.length,
      itemExtent: 72,
      itemBuilder: (c, i) {
        final k = keys[i];
        final items = groups[k]!;
        return ListTile(
          leading: SizedBox(
            width: 52,
            height: 52,
            child: art ? MediaThumb(item: items.first, size: 128, radius: 12) : CircleAvatar(backgroundColor: Brand.of(c).accent.withValues(alpha: 0.18), child: Icon(icon, color: Brand.of(c).accentText)),
          ),
          title: Text(k, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
          subtitle: Text(c.t('items_count', {'n': items.length})),
          onTap: () => Navigator.of(c).push(MaterialPageRoute(builder: (_) => ItemsScreen(title: k, items: items))),
        );
      },
    );
  }
}

class FoldersView extends ConsumerWidget {
  const FoldersView({super.key, required this.items, required this.kind});
  final List<MediaItem> items;
  final MediaKind kind;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final m = <String, List<MediaItem>>{};
    for (final i in items) {
      m.putIfAbsent(i.folder ?? '—', () => []).add(i);
    }
    final keys = m.keys.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    if (keys.isEmpty) return LibraryEmpty(kind: kind);
    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 96, top: 6),
      itemCount: keys.length,
      itemBuilder: (c, i) {
        final k = keys[i];
        final l = m[k]!;
        final name = l.first.folderName;
        return ListTile(
          leading: CircleAvatar(backgroundColor: Brand.of(c).accent.withValues(alpha: 0.18), child: Icon(Icons.folder_rounded, color: Brand.of(c).accentText)),
          title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
          subtitle: Text('${c.t('items_count', {'n': l.length})}  ·  $k', maxLines: 1, overflow: TextOverflow.ellipsis),
          onTap: () {
            ref.read(userDataProvider.notifier).addRecentFolder(k);
            Navigator.of(c).push(MaterialPageRoute(builder: (_) => ItemsScreen(title: name, items: l)));
          },
        );
      },
    );
  }
}

class PlaylistsView extends ConsumerWidget {
  const PlaylistsView({super.key, required this.kind});
  final MediaKind kind;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pls = ref.watch(userDataProvider).playlists;
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: OutlinedButton.icon(
            icon: const Icon(Icons.add_rounded),
            label: Text(context.t('new_playlist')),
            onPressed: () async {
              final n = await promptText(context, title: context.t('new_playlist'));
              if (n != null && n.trim().isNotEmpty) ref.read(userDataProvider.notifier).createPlaylist(n.trim());
            },
          ),
        ),
      ),
      Expanded(
        child: pls.isEmpty
            ? EmptyState(icon: Icons.queue_music_rounded, title: context.t('no_playlists'), message: context.t('no_playlists_hint'))
            : ListView.builder(
                padding: const EdgeInsets.only(bottom: 96),
                itemCount: pls.length,
                itemBuilder: (c, i) {
                  final p = pls[i];
                  final items = p.items.where((e) => e.kind == kind).toList();
                  return ListTile(
                    leading: CircleAvatar(backgroundColor: Brand.of(c).accent.withValues(alpha: 0.18), child: Icon(Icons.queue_music_rounded, color: Brand.of(c).accentText)),
                    title: Text(p.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text(c.t('items_count', {'n': items.length})),
                    onTap: () => Navigator.of(c).push(MaterialPageRoute(builder: (_) => PlaylistScreen(id: p.id, kind: kind))),
                  );
                },
              ),
      ),
    ]);
  }
}

class PlaylistScreen extends ConsumerWidget {
  const PlaylistScreen({super.key, required this.id, required this.kind});
  final String id;
  final MediaKind kind;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(userDataProvider).playlists.where((e) => e.id == id).firstOrNull;
    if (p == null) return Scaffold(appBar: AppBar(), body: EmptyState(icon: Icons.queue_music_rounded, title: context.t('empty_list')));
    final items = p.items.where((e) => e.kind == kind).toList();
    return ItemsScreen(
      title: p.name,
      items: items,
      onRemove: (i) => ref.read(userDataProvider.notifier).removeFromPlaylist(id, i),
      actions: [
        IconButton(
          icon: const Icon(Icons.edit_outlined),
          onPressed: () async {
            final n = await promptText(context, title: context.t('rename'), initial: p.name);
            if (n != null && n.trim().isNotEmpty) ref.read(userDataProvider.notifier).renamePlaylist(id, n.trim());
          },
        ),
        IconButton(
          icon: const Icon(Icons.delete_outline_rounded),
          onPressed: () async {
            if (await confirm(context, title: context.t('delete'), message: p.name)) {
              ref.read(userDataProvider.notifier).deletePlaylist(id);
              if (context.mounted) Navigator.pop(context);
            }
          },
        ),
      ],
    );
  }
}
