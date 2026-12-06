import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/media_actions.dart';
import '../../core/widgets.dart';
import '../../localization/l10n.dart';
import '../../services/media_info.dart';
import '../../theme/app_theme.dart';

/// Honest report of what THIS device can decode and display. Nothing here is simulated.
class CapabilitiesScreen extends ConsumerWidget {
  const CapabilitiesScreen({super.key});

  InfoRow _dec(BuildContext c, Caps caps, String label, String mime) {
    final names = caps.decoders.where((d) => d['mime'] == mime).toList();
    if (names.isEmpty) return InfoRow(label, c.t('info_no'), InfoStatus.notSupported);
    final hw = names.any((d) => d['hw'] == true);
    return InfoRow(label, '${hw ? c.t('info_hw') : c.t('info_sw')} · ${names.first['name']}', InfoStatus.supported);
  }

  InfoRow _yn(BuildContext c, String label, bool v) => InfoRow(label, v ? c.t('info_yes') : c.t('info_no'), v ? InfoStatus.supported : InfoStatus.notSupported);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(capsProvider);
    return Scaffold(
      appBar: AppBar(title: Text(context.t('capabilities'))),
      body: async.when(
        loading: () => Center(child: CircularProgressIndicator(color: Brand.of(context).accent)),
        error: (e, _) => EmptyState(icon: Icons.error_outline_rounded, title: context.t('action_failed'), message: e.toString()),
        data: (caps) {
          if (caps == null) return EmptyState(icon: Icons.memory_rounded, title: context.t('caps_unavailable'));
          final pt = caps.passthrough;
          final sections = <(String, List<InfoRow>)>[
            ('cap_device', [InfoRow('cap_model', caps.device), InfoRow('cap_android', 'API ${caps.sdk}')]),
            ('cap_video_decoders', [
              _dec(context, caps, 'H.264 / AVC', 'video/avc'),
              _dec(context, caps, 'H.265 / HEVC', 'video/hevc'),
              _dec(context, caps, 'AV1', 'video/av01'),
              _dec(context, caps, 'VP9', 'video/x-vnd.on2.vp9'),
              _dec(context, caps, 'VP8', 'video/x-vnd.on2.vp8'),
              _dec(context, caps, 'MPEG-2', 'video/mpeg2'),
            ]),
            ('cap_hdr', [
              InfoRow('cap_display', [
                if (caps.displayDolbyVision) 'Dolby Vision',
                if (caps.displayHdr10) 'HDR10',
                if (caps.displayHlg) 'HLG',
                if (caps.displayHdr10Plus) 'HDR10+',
              ].isEmpty ? 'SDR' : [
                if (caps.displayDolbyVision) 'Dolby Vision',
                if (caps.displayHdr10) 'HDR10',
                if (caps.displayHlg) 'HLG',
                if (caps.displayHdr10Plus) 'HDR10+',
              ].join(' · '), InfoStatus.supported),
              _yn(context, 'HEVC HDR10 decoder', caps.hevcHdr10),
              _yn(context, 'HEVC HDR10+ decoder', caps.hevcHdr10Plus),
              _yn(context, 'VP9 HDR decoder', caps.vp9Hdr),
              _yn(context, 'AV1 HDR10 decoder', caps.av1Hdr),
              InfoRow('Dolby Vision decoder', caps.dvProfiles.isEmpty ? context.t('info_no') : caps.dvProfiles.map((p) => 'P$p').join(', '), caps.dvProfiles.isEmpty ? InfoStatus.notSupported : InfoStatus.supported),
            ]),
            ('cap_audio_decoders', [
              _dec(context, caps, 'Dolby Digital (AC-3)', 'audio/ac3'),
              _dec(context, caps, 'Dolby Digital Plus (E-AC-3)', 'audio/eac3'),
              _dec(context, caps, 'E-AC-3 JOC', 'audio/eac3-joc'),
              _dec(context, caps, 'Dolby AC-4', 'audio/ac4'),
              _dec(context, caps, 'FLAC', 'audio/flac'),
              _dec(context, caps, 'Opus', 'audio/opus'),
              _dec(context, caps, 'ALAC', 'audio/alac'),
            ]),
            ('cap_passthrough', [
              _yn(context, 'Dolby Digital (AC-3)', pt['ac3'] == true),
              _yn(context, 'Dolby Digital Plus (E-AC-3)', pt['eac3'] == true),
              _yn(context, 'E-AC-3 JOC (Atmos)', pt['eac3joc'] == true),
              _yn(context, 'Dolby AC-4', pt['ac4'] == true),
              _yn(context, 'Dolby TrueHD', pt['truehd'] == true),
              _yn(context, 'DTS', pt['dts'] == true),
              InfoRow('info_route', caps.activeRoute.isEmpty ? '—' : caps.activeRoute),
            ]),
            ('cap_outputs', [
              for (final o in caps.outputs) InfoRow(o['type'] as String, '${(o['name'] as String).isEmpty ? '—' : o['name']}  ·  ${(o['channelCounts'] as List).isEmpty ? '' : 'ch ${(o['channelCounts'] as List).join('/')}'}'),
            ]),
          ];
          return ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 40), children: [
            Padding(padding: const EdgeInsets.only(bottom: 4), child: Text(context.t('caps_note'), style: TextStyle(fontSize: 12.5, height: 1.4, color: Theme.of(context).colorScheme.onSurfaceVariant))),
            for (final s in sections) ...[
              SectionTitle(context.t(s.$1)),
              AppCard(radius: 16, padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6), child: Column(children: [for (final r in s.$2) _Line(row: r)])),
            ],
          ]);
        },
      ),
    );
  }
}

/// Like InfoLine but labels may be literal text (decoder names) instead of translation keys.
class _Line extends StatelessWidget {
  const _Line({required this.row});
  final InfoRow row;
  @override
  Widget build(BuildContext context) {
    final label = row.labelKey.startsWith('cap_') || row.labelKey.startsWith('info_') ? context.t(row.labelKey) : row.labelKey;
    final sc = statusColor(context, row.status);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(flex: 4, child: Text(label, style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.onSurfaceVariant))),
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
