import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/library.dart';
import '../data/user_data.dart';
import '../domain/models.dart';
import '../localization/l10n.dart';
import '../services/media_info.dart';
import '../services/native_bridge.dart';
import '../theme/app_theme.dart';
import 'widgets.dart';

String _stripExt(String n) {
  final i = n.lastIndexOf('.');
  return i > 0 ? n.substring(0, i) : n;
}

Future<void> renameMedia(BuildContext context, WidgetRef ref, MediaItem item) async {
  final name = await promptText(context, title: context.t('rename'), initial: item.displayName);
  if (name == null || name.trim().isEmpty || name.trim() == item.displayName) return;
  var n = name.trim().replaceAll('/', '_');
  if (item.extension.isNotEmpty && !n.toLowerCase().endsWith('.${item.extension}')) {
    // keep original extension when the user typed only a base name
    if (!n.contains('.')) n = '$n.${item.extension}';
  }
  final ok = await ref.read(libraryProvider.notifier).rename(item, n);
  if (context.mounted) toast(context, ok ? context.t('renamed') : context.t('action_failed'));
}

Future<bool> deleteMedia(BuildContext context, WidgetRef ref, List<MediaItem> items) async {
  final ok = await confirm(context,
      title: context.t('delete'), message: context.t('delete_confirm', {'n': items.length}), yes: context.t('delete'));
  if (!ok) return false;
  final done = await ref.read(libraryProvider.notifier).delete(items);
  if (context.mounted) toast(context, done ? context.t('deleted') : context.t('action_failed'));
  return done;
}

Future<void> addToPlaylist(BuildContext context, WidgetRef ref, List<MediaItem> items) async {
  final data = ref.read(userDataProvider);
  await showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.7),
        child: ListView(shrinkWrap: true, children: [
          ListTile(
            leading: const Icon(Icons.add_circle_outline),
            title: Text(ctx.t('new_playlist')),
            onTap: () async {
              final name = await promptText(ctx, title: ctx.t('new_playlist'));
              if (name != null && name.trim().isNotEmpty) {
                ref.read(userDataProvider.notifier).createPlaylist(name.trim(), items);
                if (ctx.mounted) Navigator.pop(ctx);
                if (context.mounted) toast(context, context.t('added_to_playlist'));
              }
            },
          ),
          for (final p in data.playlists)
            ListTile(
              leading: const Icon(Icons.queue_music_rounded),
              title: Text(p.name),
              subtitle: Text(ctx.t('items_count', {'n': p.items.length})),
              onTap: () {
                ref.read(userDataProvider.notifier).addToPlaylist(p.id, items);
                Navigator.pop(ctx);
                toast(context, context.t('added_to_playlist'));
              },
            ),
        ]),
      ),
    ),
  );
}

Future<void> showDetails(BuildContext context, MediaItem item) async {
  final l = context.l10n;
  final rows = <(String, String)>[
    (context.t('info_name'), item.displayName),
    (context.t('info_size'), l.bytes(item.size)),
    if (item.duration > 0) (context.t('info_duration'), l.duration(item.duration)),
    if (item.mime != null) (context.t('info_mime'), item.mime!),
    if (item.added > 0) (context.t('info_added'), l.dateTime(DateTime.fromMillisecondsSinceEpoch(item.added * 1000))),
    if (item.path != null) (context.t('info_path'), item.path!),
    if (item.isVideo && item.width > 0) (context.t('info_resolution'), '${item.width}×${item.height}'),
    if (!item.isVideo && item.artistOrUnknown.isNotEmpty) (context.t('artist'), item.artistOrUnknown),
    if (!item.isVideo && item.albumOrUnknown.isNotEmpty) (context.t('album'), item.albumOrUnknown),
  ];
  await showDialog(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(ctx.t('details')),
      content: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final r in rows)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(r.$1, style: TextStyle(fontSize: 12, color: Theme.of(ctx).colorScheme.onSurfaceVariant)),
                  SelectableText(r.$2),
                ]),
              ),
          ],
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(ctx.t('close')))],
    ),
  );
}

Color statusColor(BuildContext c, InfoStatus s) {
  final b = Brand.of(c);
  switch (s) {
    case InfoStatus.detected:
      return const Color(0xFF3DA9FC);
    case InfoStatus.supported:
      return b.isDark ? const Color(0xFF4CD964) : const Color(0xFF1B8A3A);
    case InfoStatus.active:
      return b.accentText;
    case InfoStatus.notSupported:
      return b.isDark ? const Color(0xFFFF6B6B) : const Color(0xFFB3261E);
    case InfoStatus.unknown:
      return Colors.orangeAccent.shade700;
    case InfoStatus.info:
      return Colors.transparent;
  }
}

String statusLabel(BuildContext c, InfoStatus s) {
  switch (s) {
    case InfoStatus.detected:
      return c.t('st_detected');
    case InfoStatus.supported:
      return c.t('st_supported');
    case InfoStatus.active:
      return c.t('st_active');
    case InfoStatus.notSupported:
      return c.t('st_not_supported');
    case InfoStatus.unknown:
      return c.t('st_unverified');
    case InfoStatus.info:
      return '';
  }
}

/// Technical overlay for audio and video: separates file metadata (Detected) from device capability (Supported).
Future<void> showMediaInfo(BuildContext context, WidgetRef ref, MediaItem item, {String? audioCodec}) async {
  final caps = await ref.read(capsProvider.future);
  final probe = await NativeBridge.instance.probe(item.uri, item.kind.name);
  if (!context.mounted) return;
  final sections = buildInfo(l: context.l10n, item: item, probe: probe, caps: caps, selectedAudioCodec: audioCodec);
  await showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.8,
      minChildSize: 0.4,
      maxChildSize: 0.95,
      builder: (ctx, sc) => ListView(
        controller: sc,
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 30),
        children: [
          Text(ctx.t('media_info'), style: Theme.of(ctx).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text(ctx.t('info_legend'), style: TextStyle(fontSize: 12, color: Theme.of(ctx).colorScheme.onSurfaceVariant)),
          for (final s in sections) ...[
            SectionTitle(ctx.t(s.titleKey)),
            AppCard(
              radius: 16,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              child: Column(children: [for (final r in s.rows) InfoLine(row: r)]),
            ),
          ],
        ],
      ),
    ),
  );
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 18, bottom: 8),
        child: Text(text.toUpperCase(), style: TextStyle(fontSize: 12, letterSpacing: 1.2, fontWeight: FontWeight.w800, color: Brand.of(context).accentText)),
      );
}

class InfoLine extends StatelessWidget {
  const InfoLine({super.key, required this.row});
  final InfoRow row;
  @override
  Widget build(BuildContext context) {
    final sc = statusColor(context, row.status);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(flex: 4, child: Text(context.t(row.labelKey), style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.onSurfaceVariant))),
        const SizedBox(width: 8),
        Expanded(
          flex: 6,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(row.value, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
            if (row.status != InfoStatus.info)
              Container(
                margin: const EdgeInsets.only(top: 4),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(color: sc.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(8), border: Border.all(color: sc.withValues(alpha: 0.5))),
                child: Text(statusLabel(context, row.status), style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: sc)),
              ),
          ]),
        ),
      ]),
    );
  }
}

String fileNameNoExt(String n) => _stripExt(n);
