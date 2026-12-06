import 'dart:collection';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../domain/models.dart';
import '../localization/l10n.dart';
import '../services/native_bridge.dart';
import '../theme/app_theme.dart';

/// Small LRU cache for thumbnails / artwork bytes (memory conscious).
class ThumbCache {
  static final LinkedHashMap<String, Uint8List?> _cache = LinkedHashMap();
  static final Map<String, Future<Uint8List?>> _pending = {};
  static const int _max = 160;

  static Future<Uint8List?> get(MediaItem item, int size) {
    final key = '${item.uri}@$size';
    if (_cache.containsKey(key)) {
      final v = _cache.remove(key);
      _cache[key] = v;
      return Future.value(v);
    }
    return _pending.putIfAbsent(key, () async {
      final bytes = await NativeBridge.instance.thumbnail(item.uri, item.id, item.kind.name, size: size);
      _cache[key] = bytes;
      if (_cache.length > _max) _cache.remove(_cache.keys.first);
      _pending.remove(key);
      return bytes;
    });
  }

  static void clear() => _cache.clear();
}

class MediaThumb extends StatefulWidget {
  const MediaThumb({super.key, required this.item, this.size = 256, this.radius = 14, this.fit = BoxFit.cover});
  final MediaItem item;
  final int size;
  final double radius;
  final BoxFit fit;

  @override
  State<MediaThumb> createState() => _ThumbState();
}

class _ThumbState extends State<MediaThumb> {
  late Future<Uint8List?> _f;

  @override
  void initState() {
    super.initState();
    _f = ThumbCache.get(widget.item, widget.size);
  }

  @override
  void didUpdateWidget(MediaThumb old) {
    super.didUpdateWidget(old);
    if (old.item.uri != widget.item.uri) _f = ThumbCache.get(widget.item, widget.size);
  }

  @override
  Widget build(BuildContext context) {
    final brand = Brand.of(context);
    final cs = Theme.of(context).colorScheme;
    final placeholder = Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [cs.surfaceContainerHigh, Color.lerp(cs.surfaceContainerHigh, brand.accent, 0.18)!],
        ),
      ),
      child: Center(
        child: Icon(widget.item.isVideo ? Icons.movie_creation_outlined : Icons.music_note_rounded,
            color: brand.accentText.withValues(alpha: 0.8), size: 28),
      ),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(widget.radius),
      child: FutureBuilder<Uint8List?>(
        future: _f,
        builder: (c, snap) {
          final data = snap.data;
          if (data == null) return placeholder;
          return Image.memory(data, fit: widget.fit, gaplessPlayback: true, width: double.infinity, height: double.infinity,
              cacheWidth: widget.size, errorBuilder: (_, __, ___) => placeholder);
        },
      ),
    );
  }
}

/// Section header used on Home and library screens.
class SectionHeader extends StatelessWidget {
  const SectionHeader(this.title, {super.key, this.action, this.onAction});
  final String title;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 22, 20, 10),
      child: Row(children: [
        Container(width: 4, height: 18, decoration: BoxDecoration(color: Brand.of(context).accent, borderRadius: BorderRadius.circular(2))),
        const SizedBox(width: 10),
        Expanded(child: Text(title, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800))),
        if (action != null) TextButton(onPressed: onAction, child: Text(action!)),
      ]),
    );
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.title, this.message, this.actions = const []});
  final IconData icon;
  final String title;
  final String? message;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final brand = Brand.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: 84,
            height: 84,
            decoration: BoxDecoration(shape: BoxShape.circle, color: brand.accent.withValues(alpha: 0.14), border: Border.all(color: brand.accent.withValues(alpha: 0.4))),
            child: Icon(icon, size: 38, color: brand.accentText),
          ),
          const SizedBox(height: 18),
          Text(title, textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          if (message != null) ...[
            const SizedBox(height: 8),
            Text(message!, textAlign: TextAlign.center, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, height: 1.4)),
          ],
          if (actions.isNotEmpty) ...[
            const SizedBox(height: 20),
            Wrap(spacing: 10, runSpacing: 10, alignment: WrapAlignment.center, children: actions),
          ],
        ]),
      ),
    );
  }
}

void toast(BuildContext context, String msg) {
  final m = ScaffoldMessenger.maybeOf(context);
  m?.hideCurrentSnackBar();
  m?.showSnackBar(SnackBar(content: Text(msg)));
}

Future<String?> promptText(BuildContext context, {required String title, String initial = '', String? hint}) {
  final c = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: TextField(controller: c, autofocus: true, decoration: InputDecoration(hintText: hint), onSubmitted: (v) => Navigator.pop(ctx, v)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: Text(ctx.t('cancel'))),
        FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: Text(ctx.t('ok'))),
      ],
    ),
  );
}

Future<bool> confirm(BuildContext context, {required String title, required String message, String? yes}) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(ctx.t('cancel'))),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(yes ?? ctx.t('ok'))),
      ],
    ),
  );
  return r == true;
}

/// Tile for a local media item.
class MediaTile extends StatelessWidget {
  const MediaTile({
    super.key,
    required this.item,
    this.onTap,
    this.onLongPress,
    this.selected = false,
    this.selecting = false,
    this.trailing,
    this.progress,
    this.subtitle,
  });
  final MediaItem item;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool selected;
  final bool selecting;
  final Widget? trailing;
  final double? progress;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final brand = Brand.of(context);
    final l = context.l10n;
    final sub = subtitle ??
        [
          if (!item.isVideo && item.artistOrUnknown.isNotEmpty) item.artistOrUnknown,
          if (item.duration > 0) l.duration(item.duration),
          if (item.isVideo && item.height > 0) '${item.height}p',
          if (item.size > 0) l.bytes(item.size),
        ].join('  ·  ');
    final w = item.isVideo ? 104.0 : 56.0;
    final h = item.isVideo ? 62.0 : 56.0;
    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      child: Container(
        color: selected ? brand.accent.withValues(alpha: 0.14) : null,
        padding: EdgeInsets.symmetric(horizontal: 16, vertical: brand.compact ? 6 : 9),
        child: Row(children: [
          SizedBox(
            width: w,
            height: h,
            child: Stack(fit: StackFit.expand, children: [
              MediaThumb(item: item, size: 192, radius: 12),
              if (selecting)
                Positioned(
                  top: 4,
                  left: 4,
                  child: Icon(selected ? Icons.check_circle : Icons.circle_outlined, color: selected ? brand.accent : Colors.white70, size: 22),
                ),
              if (progress != null && progress! > 0)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: ClipRRect(
                    borderRadius: const BorderRadius.vertical(bottom: Radius.circular(12)),
                    child: LinearProgressIndicator(value: progress, minHeight: 3, backgroundColor: Colors.black45),
                  ),
                ),
            ]),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(item.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
              const SizedBox(height: 4),
              Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: Theme.of(context).colorScheme.onSurfaceVariant)),
            ]),
          ),
          if (trailing != null) trailing!,
        ]),
      ),
    );
  }
}

/// Poster-like card used in horizontal carousels.
class MediaCard extends StatelessWidget {
  const MediaCard({super.key, required this.item, required this.onTap, this.progress, this.width = 150});
  final MediaItem item;
  final VoidCallback onTap;
  final double? progress;
  final double width;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SizedBox(
      width: width,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          AspectRatio(
            aspectRatio: item.isVideo ? 16 / 10 : 1,
            child: Stack(fit: StackFit.expand, children: [
              MediaThumb(item: item, size: 320, radius: 16),
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(16),
                    gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.transparent, Colors.black.withValues(alpha: 0.35)]),
                  ),
                ),
              ),
              Positioned(
                right: 8,
                bottom: 8,
                child: Container(
                  padding: const EdgeInsets.all(5),
                  decoration: BoxDecoration(color: Brand.of(context).accent, shape: BoxShape.circle),
                  child: Icon(Icons.play_arrow_rounded, size: 16, color: onColor(Brand.of(context).accent)),
                ),
              ),
              if (progress != null && progress! > 0)
                Positioned(
                  left: 8,
                  right: 40,
                  bottom: 14,
                  child: ClipRRect(borderRadius: BorderRadius.circular(2), child: LinearProgressIndicator(value: progress, minHeight: 3, backgroundColor: Colors.white24)),
                ),
            ]),
          ),
          const SizedBox(height: 8),
          Text(item.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
          Text(item.isVideo ? context.l10n.duration(item.duration) : item.artistOrUnknown,
              maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
        ]),
      ),
    );
  }
}
