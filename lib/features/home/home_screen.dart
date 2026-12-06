import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/widgets.dart';
import '../../data/library.dart';
import '../../data/settings.dart';
import '../../data/user_data.dart';
import '../../domain/models.dart';
import '../../localization/l10n.dart';
import '../../navigation/nav_providers.dart';
import '../../services/native_bridge.dart';
import '../../services/admob_service.dart';
import '../../theme/app_theme.dart';
import '../downloads/download_service.dart';
import '../library/library_screens.dart';
import '../library/media_list.dart';
import '../search/search_screen.dart';
import '../settings/settings_screen.dart';

const List<String> kHomeSections = ['continue', 'recent', 'added', 'favVideo', 'favMusic', 'downloaded', 'folders', 'storage'];

final _storageProvider = FutureProvider.autoDispose<({int total, int free})?>((ref) => NativeBridge.instance.storageInfo());

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lib = ref.watch(visibleLibraryProvider);
    final data = ref.watch(userDataProvider);
    final dls = ref.watch(downloadsProvider);
    final hidden = ref.watch(settingsProvider.select((s) => s.list('hiddenSections'))).toSet();
    final brand = Brand.of(context);

    final continueItems = data.history.where((h) => h.item.isVideo && h.position > 3000 && h.progress < 0.95).toList();
    final recentItems = data.history.take(15).map((e) => e.item).toList();
    final added = ([...lib.videos, ...lib.audios]..sort((a, b) => b.added.compareTo(a.added))).take(15).toList();
    final favVideos = data.favorites.where((e) => e.isVideo).toList();
    final favMusic = data.favorites.where((e) => !e.isVideo).toList();
    final downloaded = dls
        .where((t) => t.status == DownloadStatus.completed && t.savedUri != null && (kVideoExt.contains(extensionOf(t.fileName)) || kAudioExt.contains(extensionOf(t.fileName))))
        .map((t) => MediaItem.fromUri(t.savedUri!, name: t.fileName, mime: t.mime, size: t.total, kind: kAudioExt.contains(extensionOf(t.fileName)) ? MediaKind.audio : MediaKind.video))
        .toList();

    Widget carousel(List<MediaItem> items, {Map<String, double>? progress}) => SizedBox(
          height: 150,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 20),
            itemCount: items.length,
            separatorBuilder: (_, __) => const SizedBox(width: 14),
            itemBuilder: (c, i) => MediaCard(
              item: items[i],
              width: items[i].isVideo ? 200 : 118,
              progress: progress?[items[i].uri],
              onTap: () => openMedia(context, ref, items, i),
            ),
          ),
        );

    final sections = <Widget>[];
    for (final id in kHomeSections) {
      if (hidden.contains(id)) continue;
      switch (id) {
        case 'continue':
          if (continueItems.isNotEmpty) {
            sections.add(SectionHeader(context.t('continue_watching')));
            sections.add(carousel(continueItems.map((e) => e.item).toList(), progress: {for (final h in continueItems) h.item.uri: h.progress}));
          }
          break;
        case 'recent':
          if (recentItems.isNotEmpty) {
            sections.add(SectionHeader(context.t('recently_played'), action: context.t('clear'), onAction: () => ref.read(userDataProvider.notifier).clearHistory()));
            sections.add(carousel(recentItems));
          }
          break;
        case 'added':
          if (added.isNotEmpty) {
            sections.add(SectionHeader(context.t('recently_added')));
            sections.add(carousel(added));
          }
          break;
        case 'favVideo':
          if (favVideos.isNotEmpty) {
            sections.add(SectionHeader(context.t('favorite_videos')));
            sections.add(carousel(favVideos));
          }
          break;
        case 'favMusic':
          if (favMusic.isNotEmpty) {
            sections.add(SectionHeader(context.t('favorite_music')));
            sections.add(carousel(favMusic));
          }
          break;
        case 'downloaded':
          if (downloaded.isNotEmpty) {
            sections.add(SectionHeader(context.t('downloaded_media'), action: context.t('see_all'), onAction: () => ref.read(tabIndexProvider.notifier).state = 4));
            sections.add(carousel(downloaded));
          }
          break;
        case 'folders':
          if (data.recentFolders.isNotEmpty) {
            sections.add(SectionHeader(context.t('recent_folders')));
            sections.add(SizedBox(
              height: 52,
              child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 20), children: [
                for (final f in data.recentFolders)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(end: 10),
                    child: ActionChip(
                      avatar: Icon(Icons.folder_rounded, size: 18, color: brand.accentText),
                      label: Text(f.split('/').where((e) => e.isNotEmpty).lastOrNull ?? f),
                      onPressed: () {
                        final items = lib.all.where((e) => e.folder == f).toList();
                        Navigator.of(context).push(MaterialPageRoute(builder: (_) => ItemsScreen(title: f.split('/').where((e) => e.isNotEmpty).lastOrNull ?? f, items: items)));
                      },
                    ),
                  ),
              ]),
            ));
          }
          break;
        case 'storage':
          sections.add(SectionHeader(context.t('storage_overview')));
          sections.add(_StorageCard(videoBytes: lib.videos.fold(0, (a, b) => a + b.size), audioBytes: lib.audios.fold(0, (a, b) => a + b.size), videoCount: lib.videos.length, audioCount: lib.audios.length));
          break;
      }
    }

    final empty = lib.all.isEmpty && data.history.isEmpty && downloaded.isEmpty;

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          onRefresh: () => ref.read(libraryProvider.notifier).refresh(),
          child: ListView(
            padding: const EdgeInsets.only(bottom: 110),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 8, 0),
                child: Row(children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(shape: BoxShape.circle, gradient: goldGradient(brand.accent)),
                    child: Icon(Icons.play_arrow_rounded, color: onColor(brand.accent), size: 26),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ShaderMask(
                      shaderCallback: (r) => goldGradient(brand.accent).createShader(r),
                      child: const Text('GOLDEN PLAYER', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, letterSpacing: 1.6, color: Colors.white)),
                    ),
                  ),
                  IconButton(tooltip: context.t('search'), icon: const Icon(Icons.search_rounded), onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SearchScreen()))),
                  IconButton(tooltip: context.t('customize_home'), icon: const Icon(Icons.dashboard_customize_outlined), onPressed: () => _customize(context, ref)),
                  IconButton(tooltip: context.t('settings'), icon: const Icon(Icons.settings_rounded), onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SettingsScreen()))),
                ]),
              ),
              const SizedBox(height: 16),
              // quick access
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: GridView.count(
                  crossAxisCount: 2,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  mainAxisSpacing: 12,
                  crossAxisSpacing: 12,
                  childAspectRatio: 2.1,
                  children: [
                    _Quick(icon: Icons.movie_filter_rounded, label: context.t('video_player'), onTap: () => ref.read(tabIndexProvider.notifier).state = 1),
                    _Quick(icon: Icons.headphones_rounded, label: context.t('music_player'), onTap: () => ref.read(tabIndexProvider.notifier).state = 2),
                    _Quick(icon: Icons.language_rounded, label: context.t('browser'), onTap: () => ref.read(tabIndexProvider.notifier).state = 3),
                    _Quick(icon: Icons.download_for_offline_rounded, label: context.t('downloads'), onTap: () => ref.read(tabIndexProvider.notifier).state = 4),
                  ],
                ),
              ),
              const AdBannerPlacement(margin: EdgeInsets.symmetric(horizontal: 16, vertical: 10)),
              if (empty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
                  child: AppCard(
                    padding: const EdgeInsets.all(20),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(context.t('home_empty_title'), style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
                      const SizedBox(height: 8),
                      Text(context.t('home_empty_body'), style: const TextStyle(height: 1.45)),
                      const SizedBox(height: 14),
                      Wrap(spacing: 10, runSpacing: 10, children: [
                        FilledButton.icon(onPressed: ref.read(libraryProvider.notifier).requestAccess, icon: const Icon(Icons.lock_open_rounded), label: Text(context.t('grant_access'))),
                        OutlinedButton.icon(onPressed: ref.read(libraryProvider.notifier).importFiles, icon: const Icon(Icons.file_open_rounded), label: Text(context.t('import_files'))),
                        OutlinedButton.icon(onPressed: ref.read(libraryProvider.notifier).addFolder, icon: const Icon(Icons.create_new_folder_outlined), label: Text(context.t('add_folder'))),
                      ]),
                    ]),
                  ),
                ),
              ...sections,
              const NativeAdPlacement(margin: EdgeInsets.symmetric(horizontal: 16, vertical: 12)),
            ],
          ),
        ),
      ),
    );
  }

  void _customize(BuildContext context, WidgetRef ref) {
    showModalBottomSheet(
      context: context,
      builder: (ctx) => Consumer(builder: (ctx, ref, _) {
        final hidden = ref.watch(settingsProvider).list('hiddenSections').toSet();
        return SafeArea(
          child: ListView(shrinkWrap: true, children: [
            ListTile(title: Text(ctx.t('customize_home'), style: const TextStyle(fontWeight: FontWeight.w800)), subtitle: Text(ctx.t('customize_home_hint'))),
            for (final id in kHomeSections)
              SwitchListTile(
                title: Text(ctx.t('sec_$id')),
                value: !hidden.contains(id),
                onChanged: (v) {
                  final h = {...hidden};
                  v ? h.remove(id) : h.add(id);
                  ref.read(settingsProvider.notifier).set('hiddenSections', h.join(','));
                },
              ),
          ]),
        );
      }),
    );
  }
}

class _Quick extends StatelessWidget {
  const _Quick({required this.icon, required this.label, required this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final brand = Brand.of(context);
    return AppCard(
      onTap: onTap,
      radius: 20,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: Row(children: [
        Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(14), color: brand.accent.withValues(alpha: 0.18)),
          child: Icon(icon, color: brand.accentText),
        ),
        const SizedBox(width: 12),
        Expanded(child: Text(label, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14))),
      ]),
    );
  }
}

class _StorageCard extends ConsumerWidget {
  const _StorageCard({required this.videoBytes, required this.audioBytes, required this.videoCount, required this.audioCount});
  final int videoBytes;
  final int audioBytes;
  final int videoCount;
  final int audioCount;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final st = ref.watch(_storageProvider).valueOrNull;
    final l = context.l10n;
    final brand = Brand.of(context);
    final used = st == null ? 0 : st.total - st.free;
    return AppCard(
      margin: const EdgeInsets.symmetric(horizontal: 20),
      padding: const EdgeInsets.all(18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (st != null) ...[
          Row(children: [
            Text(l.bytes(used), style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
            Text('  /  ${l.bytes(st.total)}', style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
            const Spacer(),
            Text(context.t('free_space', {'free': l.bytes(st.free)}), style: const TextStyle(fontSize: 12.5)),
          ]),
          const SizedBox(height: 10),
          ClipRRect(borderRadius: BorderRadius.circular(6), child: LinearProgressIndicator(value: st.total > 0 ? used / st.total : 0, minHeight: 8)),
          const SizedBox(height: 14),
        ],
        Row(children: [
          Expanded(child: _stat(context, Icons.movie_rounded, context.t('videos'), '${l.number(videoCount)} · ${l.bytes(videoBytes)}', brand)),
          Expanded(child: _stat(context, Icons.music_note_rounded, context.t('music'), '${l.number(audioCount)} · ${l.bytes(audioBytes)}', brand)),
        ]),
      ]),
    );
  }

  Widget _stat(BuildContext c, IconData i, String t, String v, Brand b) => Row(children: [
        Icon(i, color: b.accentText, size: 20),
        const SizedBox(width: 8),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(t, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
          Text(v, style: TextStyle(fontSize: 12, color: Theme.of(c).colorScheme.onSurfaceVariant)),
        ])),
      ]);
}
