import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/widgets.dart';
import '../../data/library.dart';
import '../../data/user_data.dart';
import '../../domain/models.dart';
import '../../localization/l10n.dart';
import '../../navigation/nav_providers.dart';
import '../downloads/download_service.dart';
import '../library/library_screens.dart';
import '../library/media_list.dart';

enum _Filter { all, videos, music, artists, albums, playlists, downloads, bookmarks, history }

class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key});
  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  final _c = TextEditingController();
  String _q = '';
  _Filter _filter = _Filter.all;
  String _sort = 'relevance';

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  bool _m(String? s) => s != null && s.toLowerCase().contains(_q);

  @override
  Widget build(BuildContext context) {
    final lib = ref.watch(visibleLibraryProvider);
    final data = ref.watch(userDataProvider);
    final dls = ref.watch(downloadsProvider);
    final hasQ = _q.isNotEmpty;
    final sections = <Widget>[];
    bool show(_Filter f) => _filter == _Filter.all || _filter == f;

    int sortCmp(String a, String b) => _sort == 'name' ? a.toLowerCase().compareTo(b.toLowerCase()) : 0;

    if (hasQ) {
      if (show(_Filter.videos)) {
        final r = lib.videos.where((e) => _m(e.title) || _m(e.name)).toList();
        if (_sort == 'name') r.sort((a, b) => sortCmp(a.title, b.title));
        if (_sort == 'date') r.sort((a, b) => b.added.compareTo(a.added));
        if (r.isNotEmpty) {
          sections.add(SectionHeader(context.t('videos')));
          for (var i = 0; i < r.length && i < (_filter == _Filter.all ? 5 : 200); i++) {
            sections.add(MediaTile(item: r[i], onTap: () {
              ref.read(userDataProvider.notifier).addSearch(_q);
              openMedia(context, ref, r, i);
            }));
          }
        }
      }
      if (show(_Filter.music)) {
        final r = lib.audios.where((e) => _m(e.title) || _m(e.artist) || _m(e.album) || _m(e.name)).toList();
        if (_sort == 'name') r.sort((a, b) => sortCmp(a.title, b.title));
        if (_sort == 'date') r.sort((a, b) => b.added.compareTo(a.added));
        if (r.isNotEmpty) {
          sections.add(SectionHeader(context.t('songs')));
          for (var i = 0; i < r.length && i < (_filter == _Filter.all ? 5 : 200); i++) {
            sections.add(MediaTile(item: r[i], onTap: () {
              ref.read(userDataProvider.notifier).addSearch(_q);
              openMedia(context, ref, r, i);
            }));
          }
        }
      }
      if (show(_Filter.artists)) {
        final m = <String, List<MediaItem>>{};
        for (final s in lib.audios) {
          if (s.artistOrUnknown.isNotEmpty && _m(s.artist)) m.putIfAbsent(s.artist!, () => []).add(s);
        }
        if (m.isNotEmpty) {
          sections.add(SectionHeader(context.t('artists')));
          for (final e in m.entries) {
            sections.add(ListTile(
              leading: const CircleAvatar(child: Icon(Icons.person_rounded)),
              title: Text(e.key),
              subtitle: Text(context.t('items_count', {'n': e.value.length})),
              onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ItemsScreen(title: e.key, items: e.value))),
            ));
          }
        }
      }
      if (show(_Filter.albums)) {
        final m = <String, List<MediaItem>>{};
        for (final s in lib.audios) {
          if (s.albumOrUnknown.isNotEmpty && _m(s.album)) m.putIfAbsent(s.album!, () => []).add(s);
        }
        if (m.isNotEmpty) {
          sections.add(SectionHeader(context.t('albums')));
          for (final e in m.entries) {
            sections.add(ListTile(
              leading: SizedBox(width: 48, height: 48, child: MediaThumb(item: e.value.first, size: 96, radius: 10)),
              title: Text(e.key),
              subtitle: Text(context.t('items_count', {'n': e.value.length})),
              onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ItemsScreen(title: e.key, items: e.value))),
            ));
          }
        }
      }
      if (show(_Filter.playlists)) {
        final r = data.playlists.where((p) => _m(p.name)).toList();
        if (r.isNotEmpty) {
          sections.add(SectionHeader(context.t('playlists')));
          for (final p in r) {
            sections.add(ListTile(
              leading: const CircleAvatar(child: Icon(Icons.queue_music_rounded)),
              title: Text(p.name),
              subtitle: Text(context.t('items_count', {'n': p.items.length})),
              onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ItemsScreen(title: p.name, items: p.items))),
            ));
          }
        }
      }
      if (show(_Filter.downloads)) {
        final r = dls.where((t) => _m(t.fileName) || _m(t.url)).toList();
        if (r.isNotEmpty) {
          sections.add(SectionHeader(context.t('downloads')));
          for (final t in r) {
            sections.add(ListTile(
              leading: const Icon(Icons.download_done_rounded),
              title: Text(t.fileName, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(context.t('dls_${t.status.name}')),
              onTap: () => ref.read(tabIndexProvider.notifier).state = 4,
            ));
          }
        }
      }
      if (show(_Filter.bookmarks)) {
        final r = data.bookmarks.where((b) => _m(b.title) || _m(b.url)).toList();
        if (r.isNotEmpty) {
          sections.add(SectionHeader(context.t('bookmarks')));
          for (final b in r) {
            sections.add(ListTile(
              leading: const Icon(Icons.star_rounded),
              title: Text(b.title, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(b.url, maxLines: 1, overflow: TextOverflow.ellipsis),
              onTap: () {
                Navigator.of(context).popUntil((r) => r.isFirst);
                openInBrowser(ref, b.url);
              },
            ));
          }
        }
      }
      if (show(_Filter.history)) {
        final r = data.webHistory.where((b) => _m(b.title) || _m(b.url)).take(_filter == _Filter.all ? 5 : 100).toList();
        if (r.isNotEmpty) {
          sections.add(SectionHeader(context.t('browsing_history')));
          for (final b in r) {
            sections.add(ListTile(
              leading: const Icon(Icons.history_rounded),
              title: Text(b.title, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(b.url, maxLines: 1, overflow: TextOverflow.ellipsis),
              onTap: () {
                Navigator.of(context).popUntil((r) => r.isFirst);
                openInBrowser(ref, b.url);
              },
            ));
          }
        }
      }
    }

    return Scaffold(
      appBar: AppBar(
        title: TextField(
          controller: _c,
          autofocus: true,
          textInputAction: TextInputAction.search,
          onChanged: (v) => setState(() => _q = v.trim().toLowerCase()),
          onSubmitted: (v) => ref.read(userDataProvider.notifier).addSearch(v),
          decoration: InputDecoration(hintText: context.t('search_everything'), border: InputBorder.none, filled: false, focusedBorder: InputBorder.none),
        ),
        actions: [
          if (hasQ) IconButton(icon: const Icon(Icons.close_rounded), onPressed: () => setState(() { _c.clear(); _q = ''; })),
          PopupMenuButton<String>(
            icon: const Icon(Icons.sort_rounded),
            onSelected: (v) => setState(() => _sort = v),
            itemBuilder: (c) => [
              for (final s in ['relevance', 'name', 'date']) CheckedPopupMenuItem(value: s, checked: _sort == s, child: Text(c.t('sort_$s'))),
            ],
          ),
        ],
      ),
      body: Column(children: [
        SizedBox(
          height: 48,
          child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12), children: [
            for (final f in _Filter.values)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                child: ChoiceChip(label: Text(context.t('filter_${f.name}')), selected: _filter == f, onSelected: (_) => setState(() => _filter = f)),
              ),
          ]),
        ),
        Expanded(
          child: !hasQ
              ? ListView(children: [
                  Padding(padding: const EdgeInsets.all(16), child: Text(context.t('search_local_note'), style: TextStyle(fontSize: 12.5, color: Theme.of(context).colorScheme.onSurfaceVariant))),
                  if (data.recentSearches.isNotEmpty) ...[
                    SectionHeader(context.t('recent_searches'), action: context.t('clear'), onAction: ref.read(userDataProvider.notifier).clearSearches),
                    for (final s in data.recentSearches)
                      ListTile(leading: const Icon(Icons.history_rounded), title: Text(s), onTap: () => setState(() { _c.text = s; _q = s.toLowerCase(); })),
                  ] else
                    Padding(padding: const EdgeInsets.only(top: 60), child: EmptyState(icon: Icons.search_rounded, title: context.t('search_empty_title'), message: context.t('search_empty_hint'))),
                ])
              : sections.isEmpty
                  ? EmptyState(icon: Icons.search_off_rounded, title: context.t('no_results'), message: context.t('no_results_hint'))
                  : ListView(padding: const EdgeInsets.only(bottom: 40), children: sections),
        ),
      ]),
    );
  }
}
