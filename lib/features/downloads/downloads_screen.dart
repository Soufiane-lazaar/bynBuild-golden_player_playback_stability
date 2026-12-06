import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../core/widgets.dart';
import '../../data/settings.dart';
import '../../domain/models.dart';
import '../../localization/l10n.dart';
import '../../services/native_bridge.dart';
import '../../services/admob_service.dart';
import '../../theme/app_theme.dart';
import '../music_player/music_controller.dart';
import '../video_player/video_player_screen.dart';
import 'download_service.dart';

String errorText(BuildContext c, String? key) {
  if (key == null) return '';
  final parts = key.split('|');
  return c.t(parts.first, parts.length > 1 ? {'code': parts[1]} : null);
}

Future<void> _ensureNotificationPermission(BuildContext context, WidgetRef ref) async {
  final prefs = ref.read(prefsProvider);
  if (prefs.getBool('notifAsked') == true) return;
  final sdk = await NativeBridge.instance.sdkInt();
  await prefs.setBool('notifAsked', true);
  if (sdk < 33 || await Permission.notification.isGranted) return;
  if (!context.mounted) return;
  final ok = await confirm(context, title: context.t('perm_notif_title'), message: context.t('perm_notif_body'), yes: context.t('continue_'));
  if (ok) await Permission.notification.request();
}

/// Validates, warns and queues a download. Used by the Downloads screen and the browser.
Future<bool> startDownload(
  BuildContext context,
  WidgetRef ref, {
  required String url,
  String? fileName,
  String? mime,
  int size = -1,
  bool acceptRanges = false,
}) async {
  final u = parseWebUrl(url);
  if (u == null) {
    toast(context, context.t('dl_err_invalid_url'));
    return false;
  }
  if (isRestrictedHost(u.host)) {
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.block_rounded),
        title: Text(ctx.t('dl_unsupported_title')),
        content: Text(ctx.t('dl_restricted')),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(ctx.t('ok')))],
      ),
    );
    return false;
  }
  final name = sanitizeFileName(fileName ?? fileNameFromUrl(u));
  final svc = ref.read(downloadsProvider.notifier);
  if (svc.findDuplicate(url) != null) {
    toast(context, context.t('dl_duplicate'));
    return false;
  }
  final warnings = <String>[];
  if (kRiskyExt.contains(extensionOf(name))) warnings.add(context.t('dl_warn_risky', {'ext': extensionOf(name)}));
  if (u.scheme == 'http') warnings.add(context.t('dl_warn_http'));
  if (warnings.isNotEmpty) {
    final ok = await confirm(context, title: context.t('dl_warning'), message: warnings.join('\n\n'), yes: context.t('download_anyway'));
    if (!ok) return false;
  }
  if (!context.mounted) return false;
  await _ensureNotificationPermission(context, ref);
  svc.add(url, fileName: name, mime: mime, total: size, acceptRanges: acceptRanges);
  if (context.mounted) toast(context, context.t('dl_added'));
  return true;
}

class DownloadsScreen extends ConsumerStatefulWidget {
  const DownloadsScreen({super.key});
  @override
  ConsumerState<DownloadsScreen> createState() => _DownloadsScreenState();
}

class _DownloadsScreenState extends ConsumerState<DownloadsScreen> {
  ({int total, int free})? _storage;

  @override
  void initState() {
    super.initState();
    _loadStorage();
  }

  Future<void> _loadStorage() async {
    final s = await NativeBridge.instance.storageInfo();
    if (mounted) setState(() => _storage = s);
  }

  Future<void> _addDialog() async {
    final c = TextEditingController();
    final data = await Clipboard.getData('text/plain');
    final clip = data?.text?.trim();
    if (clip != null && (clip.startsWith('http://') || clip.startsWith('https://'))) c.text = clip;
    if (!mounted) return;
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
        child: _AddLinkSheet(controller: c, parentRef: ref, parentContext: context),
      ),
    );
    _loadStorage();
  }

  @override
  Widget build(BuildContext context) {
    final tasks = ref.watch(downloadsProvider);
    final l = context.l10n;
    final active = tasks.where((t) => t.status == DownloadStatus.running).length;
    return Scaffold(
      appBar: AppBar(
        title: Text(context.t('downloads')),
        actions: [
          if (tasks.any((t) => t.status == DownloadStatus.completed || t.status == DownloadStatus.failed || t.status == DownloadStatus.canceled))
            IconButton(tooltip: context.t('clear_finished'), icon: const Icon(Icons.cleaning_services_outlined), onPressed: ref.read(downloadsProvider.notifier).clearFinished),
          PopupMenuButton<int>(
            tooltip: context.t('max_concurrent'),
            icon: const Icon(Icons.tune_rounded),
            onSelected: (v) async {
              await ref.read(settingsProvider.notifier).set('maxConcurrent', v);
              ref.read(downloadsProvider.notifier).concurrencyChanged();
            },
            itemBuilder: (c) => [for (final n in [1, 2, 3, 4, 5]) CheckedPopupMenuItem(value: n, checked: ref.read(settingsProvider).integer('maxConcurrent') == n, child: Text(c.t('max_concurrent_n', {'n': n})))],
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(onPressed: _addDialog, icon: const Icon(Icons.add_link_rounded), label: Text(context.t('add_link'))),
      body: Column(children: [
        if (_storage != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Row(children: [
              Icon(Icons.sd_storage_outlined, size: 16, color: Brand.of(context).accentText),
              const SizedBox(width: 8),
              Text(context.t('free_space', {'free': l.bytes(_storage!.free)}), style: const TextStyle(fontSize: 12.5)),
              const Spacer(),
              if (active > 0) Text(context.t('active_n', {'n': active}), style: TextStyle(fontSize: 12.5, color: Brand.of(context).accentText, fontWeight: FontWeight.w700)),
            ]),
          ),
        if (active == 0)
          const AdBannerPlacement(margin: EdgeInsets.fromLTRB(12, 4, 12, 8)),
        Expanded(
          child: tasks.isEmpty
              ? EmptyState(
                  icon: Icons.download_for_offline_outlined,
                  title: context.t('no_downloads'),
                  message: context.t('no_downloads_hint'),
                  actions: [FilledButton.icon(onPressed: _addDialog, icon: const Icon(Icons.add_link_rounded), label: Text(context.t('add_link')))],
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 100),
                  itemCount: tasks.length + 1,
                  itemBuilder: (c, i) {
                    if (i == tasks.length) return Padding(padding: const EdgeInsets.all(16), child: Text(context.t('dl_legal'), style: TextStyle(fontSize: 11.5, color: Theme.of(c).colorScheme.onSurfaceVariant)));
                    return _TaskCard(task: tasks[i]);
                  },
                ),
        ),
      ]),
    );
  }
}

class _AddLinkSheet extends StatefulWidget {
  const _AddLinkSheet({required this.controller, required this.parentRef, required this.parentContext});
  final TextEditingController controller;
  final WidgetRef parentRef;
  final BuildContext parentContext;
  @override
  State<_AddLinkSheet> createState() => _AddLinkSheetState();
}

class _AddLinkSheetState extends State<_AddLinkSheet> {
  bool _busy = false;
  LinkInfo? _info;

  Future<void> _analyze() async {
    setState(() {
      _busy = true;
      _info = null;
    });
    final info = await analyzeLink(widget.controller.text);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _info = info;
    });
    if (info.options.isNotEmpty) {
      // Fetch sizes for the first few options (HEAD-like range requests).
      for (final o in info.options.take(8)) {
        final r = await analyzeLink(o.url);
        if (!mounted) return;
        if (r.error == null && !r.isPage) setState(() => o.size = r.size);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final info = _info;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(context.t('add_link'), style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          Text(context.t('add_link_hint'), style: TextStyle(fontSize: 12.5, color: Theme.of(context).colorScheme.onSurfaceVariant)),
          const SizedBox(height: 14),
          TextField(
            controller: widget.controller,
            keyboardType: TextInputType.url,
            autofocus: true,
            decoration: InputDecoration(hintText: 'https://…', prefixIcon: const Icon(Icons.link_rounded), suffixIcon: IconButton(icon: const Icon(Icons.paste_rounded), onPressed: () async {
              final d = await Clipboard.getData('text/plain');
              if (d?.text != null) widget.controller.text = d!.text!.trim();
            })),
            onSubmitted: (_) => _analyze(),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(onPressed: _busy ? null : _analyze, icon: _busy ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.search_rounded), label: Text(context.t('analyze'))),
          if (info != null) ...[
            const SizedBox(height: 16),
            if (info.error != null)
              AppCard(padding: const EdgeInsets.all(14), child: Row(children: [
                Icon(info.restricted ? Icons.block_rounded : Icons.error_outline_rounded, color: Theme.of(context).colorScheme.error),
                const SizedBox(width: 10),
                Expanded(child: Text(errorText(context, info.error))),
              ]))
            else if (info.options.isNotEmpty) ...[
              Text(context.t('dl_choose_quality'), style: const TextStyle(fontWeight: FontWeight.w800)),
              const SizedBox(height: 6),
              for (final o in info.options)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(kAudioExt.contains(extensionOf(Uri.parse(o.url).path)) ? Icons.audiotrack_rounded : Icons.movie_rounded),
                  title: Text(o.label, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text(Uri.parse(o.url).host + (o.size > 0 ? '  ·  ${l.bytes(o.size)}' : '')),
                  trailing: const Icon(Icons.download_rounded),
                  onTap: () async {
                    final ok = await startDownload(widget.parentContext, widget.parentRef, url: o.url, size: o.size);
                    if (ok && context.mounted) Navigator.pop(context);
                  },
                ),
            ] else
              AppCard(
                padding: const EdgeInsets.all(14),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(info.name ?? '', style: const TextStyle(fontWeight: FontWeight.w800)),
                  const SizedBox(height: 6),
                  Text('${info.mime ?? ''}  ·  ${info.size > 0 ? l.bytes(info.size) : context.t('unknown_size')}  ·  ${info.acceptRanges ? context.t('resumable') : context.t('not_resumable')}', style: const TextStyle(fontSize: 12.5)),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    icon: const Icon(Icons.download_rounded),
                    label: Text(context.t('download')),
                    onPressed: () async {
                      final ok = await startDownload(widget.parentContext, widget.parentRef,
                          url: widget.controller.text.contains('://') ? widget.controller.text.trim() : 'https://${widget.controller.text.trim()}',
                          fileName: info.name, mime: info.mime, size: info.size, acceptRanges: info.acceptRanges);
                      if (ok && context.mounted) Navigator.pop(context);
                    },
                  ),
                ]),
              ),
          ],
        ]),
      ),
    );
  }
}

class _TaskCard extends ConsumerWidget {
  const _TaskCard({required this.task});
  final DownloadTask task;

  Color _statusColor(BuildContext c) {
    switch (task.status) {
      case DownloadStatus.completed:
        return const Color(0xFF4CD964);
      case DownloadStatus.failed:
      case DownloadStatus.canceled:
        return Theme.of(c).colorScheme.error;
      case DownloadStatus.paused:
        return Colors.orangeAccent;
      default:
        return Brand.of(c).accentText;
    }
  }

  void _open(BuildContext context, WidgetRef ref) {
    final uri = task.savedUri;
    if (uri == null) return;
    final ext = extensionOf(task.fileName);
    final isAudio = kAudioExt.contains(ext) || (task.mime ?? '').startsWith('audio/');
    final isVideo = kVideoExt.contains(ext) || (task.mime ?? '').startsWith('video/');
    if (!isAudio && !isVideo) {
      toast(context, context.t('dl_not_playable'));
      return;
    }
    final item = MediaItem.fromUri(uri, name: task.fileName, mime: task.mime, size: task.received, kind: isAudio ? MediaKind.audio : MediaKind.video);
    if (isAudio) {
      ref.read(musicProvider).playQueue([item], 0);
    } else {
      openVideo(context, [item], 0);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final svc = ref.read(downloadsProvider.notifier);
    final sc = _statusColor(context);
    final ext = extensionOf(task.fileName);
    final icon = kAudioExt.contains(ext) ? Icons.audiotrack_rounded : kVideoExt.contains(ext) ? Icons.movie_rounded : Icons.insert_drive_file_rounded;
    final running = task.status == DownloadStatus.running;
    final detail = [
      if (task.total > 0) '${l.bytes(task.received)} / ${l.bytes(task.total)}' else if (task.received > 0) l.bytes(task.received),
      if (running && task.speed > 0) l.speed(task.speed),
    ].join('  ·  ');
    return AppCard(
      margin: const EdgeInsets.symmetric(vertical: 5),
      padding: const EdgeInsets.fromLTRB(14, 12, 6, 10),
      radius: 18,
      onTap: task.status == DownloadStatus.completed ? () => _open(context, ref) : null,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(icon, color: Brand.of(context).accentText),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(task.fileName, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 2),
              Text(Uri.tryParse(task.url)?.host ?? '', style: TextStyle(fontSize: 11.5, color: Theme.of(context).colorScheme.onSurfaceVariant)),
            ]),
          ),
          PopupMenuButton<String>(
            onSelected: (v) async {
              switch (v) {
                case 'rename':
                  final n = await promptText(context, title: context.t('rename'), initial: task.fileName);
                  if (n != null && n.trim().isNotEmpty) {
                    final ok = await svc.rename(task.id, n.trim());
                    if (!ok && context.mounted) toast(context, context.t('action_failed'));
                  }
                  break;
                case 'copy':
                  Clipboard.setData(ClipboardData(text: task.url));
                  toast(context, context.t('copied'));
                  break;
                case 'remove':
                  svc.remove(task.id);
                  break;
                case 'delete':
                  if (await confirm(context, title: context.t('delete'), message: context.t('delete_file_confirm', {'name': task.fileName}), yes: context.t('delete'))) {
                    final ok = await svc.remove(task.id, deleteFile: true);
                    if (!ok && context.mounted) toast(context, context.t('action_failed'));
                  }
                  break;
              }
            },
            itemBuilder: (c) => [
              PopupMenuItem(value: 'rename', child: Text(c.t('rename'))),
              PopupMenuItem(value: 'copy', child: Text(c.t('copy_link'))),
              if (task.status != DownloadStatus.running) PopupMenuItem(value: 'remove', child: Text(c.t('remove_from_list'))),
              if (task.status == DownloadStatus.completed) PopupMenuItem(value: 'delete', child: Text(c.t('delete_file'))),
            ],
          ),
        ]),
        if (running || task.status == DownloadStatus.paused || task.status == DownloadStatus.queued)
          Padding(
            padding: const EdgeInsets.only(top: 8, right: 8),
            child: LinearProgressIndicator(value: task.status == DownloadStatus.queued ? null : task.progress, minHeight: 5, borderRadius: BorderRadius.circular(3)),
          ),
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Row(children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(color: sc.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(8)),
              child: Text(context.t('dls_${task.status.name}'), style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: sc)),
            ),
            const SizedBox(width: 8),
            Expanded(child: Text(task.error != null && task.status != DownloadStatus.running ? errorText(context, task.error) : detail, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: task.status == DownloadStatus.failed ? Theme.of(context).colorScheme.error : null))),
            if (running) IconButton(visualDensity: VisualDensity.compact, icon: const Icon(Icons.pause_rounded), tooltip: context.t('pause'), onPressed: () => svc.pause(task.id)),
            if (task.status == DownloadStatus.paused || task.status == DownloadStatus.failed || task.status == DownloadStatus.canceled)
              IconButton(visualDensity: VisualDensity.compact, icon: Icon(task.status == DownloadStatus.paused ? Icons.play_arrow_rounded : Icons.refresh_rounded), tooltip: task.status == DownloadStatus.paused ? context.t('resume') : context.t('retry'), onPressed: () => svc.resume(task.id)),
            if (running || task.status == DownloadStatus.queued || task.status == DownloadStatus.paused)
              IconButton(visualDensity: VisualDensity.compact, icon: const Icon(Icons.close_rounded), tooltip: context.t('cancel'), onPressed: () => svc.cancel(task.id)),
            if (task.status == DownloadStatus.completed) IconButton(visualDensity: VisualDensity.compact, icon: const Icon(Icons.play_circle_outline_rounded), onPressed: () => _open(context, ref)),
          ]),
        ),
      ]),
    );
  }
}
