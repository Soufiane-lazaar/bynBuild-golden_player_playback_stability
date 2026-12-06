import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/models.dart';
import '../localization/l10n.dart';
import 'native_bridge.dart';

/// Device capabilities reported by MediaCodecList / Display / AudioManager (never guessed).
class Caps {
  Caps(this.raw);
  final Map<String, dynamic> raw;

  List<Map<String, dynamic>> get decoders =>
      (raw['decoders'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();

  bool hasDecoder(String mime) => decoders.any((d) => d['mime'] == mime);
  bool hasHwDecoder(String mime) => decoders.any((d) => d['mime'] == mime && d['hw'] == true);

  Set<int> get dvProfiles => ((raw['dolbyVisionProfiles'] as List?) ?? []).map((e) => _profileNumber((e as num).toInt())).toSet();
  Set<int> get displayHdr => ((raw['displayHdrTypes'] as List?) ?? []).map((e) => (e as num).toInt()).toSet();
  bool get displayDolbyVision => displayHdr.contains(1);
  bool get displayHdr10 => displayHdr.contains(2);
  bool get displayHlg => displayHdr.contains(3);
  bool get displayHdr10Plus => displayHdr.contains(4);
  bool get hevcHdr10 => raw['hevcHdr10'] == true;
  bool get hevcHdr10Plus => raw['hevcHdr10Plus'] == true;
  bool get vp9Hdr => raw['vp9Hdr'] == true;
  bool get av1Hdr => raw['av1Hdr'] == true;
  String get activeRoute => (raw['activeRoute'] as String?) ?? '';
  String get device => (raw['device'] as String?) ?? '';
  int get sdk => (raw['sdk'] as num?)?.toInt() ?? 0;
  Map<String, bool> get passthrough =>
      Map<String, bool>.from(((raw['passthrough'] as Map?) ?? {}).map((k, v) => MapEntry(k as String, v == true)));
  List<Map<String, dynamic>> get outputs =>
      (raw['outputs'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();

  bool get dolbyAudioDecoder =>
      hasDecoder('audio/ac3') || hasDecoder('audio/eac3') || hasDecoder('audio/eac3-joc') || hasDecoder('audio/ac4');

  static int _profileNumber(int bit) {
    var n = 0;
    var b = bit;
    while (b > 1) {
      b >>= 1;
      n++;
    }
    return n;
  }
}

final capsProvider = FutureProvider<Caps?>((ref) async {
  final r = await NativeBridge.instance.capabilities();
  return r == null ? null : Caps(r);
});

enum InfoStatus { detected, supported, active, notSupported, unknown, info }

class InfoRow {
  const InfoRow(this.labelKey, this.value, [this.status = InfoStatus.info]);
  final String labelKey;
  final String value;
  final InfoStatus status;
}

class InfoSection {
  const InfoSection(this.titleKey, this.rows);
  final String titleKey;
  final List<InfoRow> rows;
}

String codecName(String mime) {
  switch (mime) {
    case 'video/avc':
      return 'H.264 / AVC';
    case 'video/hevc':
      return 'H.265 / HEVC';
    case 'video/av01':
      return 'AV1';
    case 'video/x-vnd.on2.vp9':
      return 'VP9';
    case 'video/x-vnd.on2.vp8':
      return 'VP8';
    case 'video/mpeg2':
      return 'MPEG-2';
    case 'video/mp4v-es':
      return 'MPEG-4 Part 2';
    case 'video/3gpp':
      return 'H.263';
    case 'video/dolby-vision':
      return 'Dolby Vision';
    case 'audio/ac3':
      return 'Dolby Digital (AC-3)';
    case 'audio/eac3':
      return 'Dolby Digital Plus (E-AC-3)';
    case 'audio/eac3-joc':
      return 'E-AC-3 JOC (Dolby Atmos stream)';
    case 'audio/ac4':
      return 'Dolby AC-4';
    case 'audio/true-hd':
      return 'Dolby TrueHD';
    case 'audio/flac':
      return 'FLAC';
    case 'audio/opus':
      return 'Opus';
    case 'audio/vorbis':
      return 'Vorbis';
    case 'audio/mp4a-latm':
      return 'AAC';
    case 'audio/mpeg':
      return 'MP3';
    case 'audio/alac':
      return 'ALAC';
    case 'audio/raw':
      return 'PCM';
    case 'audio/vnd.dts':
      return 'DTS';
    case 'audio/vnd.dts.hd':
      return 'DTS-HD';
    case 'audio/3gpp':
    case 'audio/amr-wb':
      return 'AMR';
    default:
      return mime.contains('/') ? mime.split('/').last.toUpperCase() : mime;
  }
}

bool isDolbyAudioMime(String mime) =>
    mime == 'audio/ac3' || mime == 'audio/eac3' || mime == 'audio/eac3-joc' || mime == 'audio/ac4' || mime == 'audio/true-hd';

String channelLayout(int ch) {
  switch (ch) {
    case 1:
      return 'Mono (1.0)';
    case 2:
      return 'Stereo (2.0)';
    case 6:
      return '5.1';
    case 8:
      return '7.1';
    default:
      return '$ch ch';
  }
}

class VideoVerdict {
  const VideoVerdict(this.format, this.messageKey, this.status);
  final String format; // SDR | HDR10 | HLG | Dolby Vision
  final String messageKey;
  final InfoStatus status;
}

/// Decides, from capabilities, what the output will honestly be.
VideoVerdict videoVerdict(Map<String, dynamic>? track, Caps? caps) {
  if (track == null) return const VideoVerdict('—', 'v_unknown', InfoStatus.unknown);
  final mime = track['mime'] as String;
  final transfer = track['colorTransfer'] as int?;
  final profile = track['profile'] as int?;
  final dvDetected = mime == 'video/dolby-vision';
  if (dvDetected) {
    final p = profile == null ? null : Caps._profileNumber(profile);
    final dvOk = caps != null && caps.displayDolbyVision && (p == null || caps.dvProfiles.contains(p));
    if (dvOk) return const VideoVerdict('Dolby Vision', 'v_dv_expected', InfoStatus.supported);
    final hdrOk = caps != null && caps.displayHdr10 && (caps.hevcHdr10);
    if (hdrOk && p != 5) return const VideoVerdict('HDR10', 'v_dv_fallback_hdr10', InfoStatus.supported);
    return const VideoVerdict('SDR', 'v_dv_fallback_sdr', InfoStatus.notSupported);
  }
  if (transfer == 6) {
    final decoderOk = caps != null && (caps.hevcHdr10 || caps.vp9Hdr || caps.av1Hdr);
    if (caps != null && decoderOk && caps.displayHdr10) return const VideoVerdict('HDR10', 'v_hdr10_expected', InfoStatus.supported);
    return const VideoVerdict('SDR', 'v_hdr_tonemap', InfoStatus.notSupported);
  }
  if (transfer == 7) {
    if (caps != null && caps.displayHlg) return const VideoVerdict('HLG', 'v_hlg_expected', InfoStatus.supported);
    return const VideoVerdict('SDR', 'v_hdr_tonemap', InfoStatus.notSupported);
  }
  return const VideoVerdict('SDR', 'v_sdr', InfoStatus.info);
}

bool probeIsHdr(Map<String, dynamic>? probe) {
  final tracks = (probe?['tracks'] as List?) ?? [];
  for (final t in tracks) {
    final m = Map<String, dynamic>.from(t as Map);
    if (m['mime'] == 'video/dolby-vision' || m['colorTransfer'] == 6 || m['colorTransfer'] == 7) return true;
  }
  return false;
}

/// Builds the technical information sections for the info overlay.
List<InfoSection> buildInfo({
  required L10n l,
  required MediaItem item,
  required Map<String, dynamic>? probe,
  required Caps? caps,
  String? selectedAudioCodec,
  String? decoderOverrideNote,
}) {
  final sections = <InfoSection>[];
  final tracks = ((probe?['tracks'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
  final vt = tracks.where((t) => (t['mime'] as String).startsWith('video/')).toList();
  final at = tracks.where((t) => (t['mime'] as String).startsWith('audio/')).toList();
  final overallBitrate = probe?['bitrate'] as int?;

  sections.add(InfoSection('info_file', [
    InfoRow('info_name', item.displayName),
    InfoRow('info_container', '${(probe?['container'] as String?) ?? '—'}  ·  .${item.extension}'),
    InfoRow('info_size', l.bytes(item.size)),
    if (item.duration > 0) InfoRow('info_duration', l.duration(item.duration)),
    if (overallBitrate != null) InfoRow('info_bitrate', '${l.number((overallBitrate / 1000).round())} kbps'),
    if (item.path != null) InfoRow('info_path', item.path!),
  ]));

  if (item.isVideo) {
    final v = vt.isEmpty ? null : vt.first;
    final verdict = videoVerdict(v, caps);
    final rows = <InfoRow>[];
    if (v != null) {
      final mime = v['mime'] as String;
      rows.add(InfoRow('info_resolution', '${v['width']}×${v['height']}'));
      rows.add(InfoRow('info_codec', codecName(mime), InfoStatus.detected));
      final fps = (v['fps'] as int?)?.toDouble() ?? (probe?['captureFps'] as double?);
      if (fps != null && fps > 0) rows.add(InfoRow('info_fps', fps.toStringAsFixed(fps % 1 == 0 ? 0 : 2)));
      if (v['bitrate'] != null) rows.add(InfoRow('info_bitrate', '${l.number(((v['bitrate'] as int) / 1000).round())} kbps'));
      final transfer = v['colorTransfer'] as int?;
      final fileHdr = mime == 'video/dolby-vision'
          ? 'Dolby Vision'
          : transfer == 6
              ? 'HDR10 / PQ (ST 2084)'
              : transfer == 7
                  ? 'HLG'
                  : 'SDR';
      rows.add(InfoRow('info_hdr_file', fileHdr, fileHdr == 'SDR' ? InfoStatus.info : InfoStatus.detected));
      if (mime == 'video/dolby-vision') {
        final p = v['profile'] as int?;
        rows.add(InfoRow('info_dv_profile', p == null ? '—' : 'Profile ${Caps._profileNumber(p)}', InfoStatus.detected));
      }
      rows.add(InfoRow('info_decoder', (v['decoder'] as String?) ?? l.t('info_none'), v['decoder'] == null ? InfoStatus.notSupported : InfoStatus.supported));
      if (v['decoder'] != null) {
        rows.add(InfoRow('info_decoding_mode', v['decoderHw'] == true ? l.t('info_hw') : l.t('info_sw'), InfoStatus.supported));
      }
    }
    if (caps != null) {
      final disp = <String>[
        if (caps.displayDolbyVision) 'Dolby Vision',
        if (caps.displayHdr10) 'HDR10',
        if (caps.displayHlg) 'HLG',
        if (caps.displayHdr10Plus) 'HDR10+',
      ];
      rows.add(InfoRow('info_display_hdr', disp.isEmpty ? 'SDR' : disp.join(' · '), disp.isEmpty ? InfoStatus.info : InfoStatus.supported));
    }
    rows.add(InfoRow('info_output_format', '${verdict.format} — ${l.t(verdict.messageKey)}', verdict.status));
    rows.add(InfoRow('info_hdr_active', l.t('info_not_verifiable'), InfoStatus.unknown));
    sections.add(InfoSection('info_video', rows));
  }

  if (at.isNotEmpty || !item.isVideo) {
    final a = at.isEmpty ? null : at.first;
    final rows = <InfoRow>[];
    if (a != null) {
      var mime = a['mime'] as String;
      final jocByPlayer = selectedAudioCodec != null &&
          (selectedAudioCodec.toLowerCase().contains('joc') || selectedAudioCodec.toLowerCase().contains('ec+3'));
      if (jocByPlayer) mime = 'audio/eac3-joc';
      rows.add(InfoRow('info_codec', codecName(mime), InfoStatus.detected));
      if ((a['sampleRate'] as int?) != null && a['sampleRate'] != 0) {
        rows.add(InfoRow('info_sample_rate', '${l.number((a['sampleRate'] as int) / 1000)} kHz'));
      } else if (probe?['sampleRateHeader'] != null) {
        rows.add(InfoRow('info_sample_rate', '${l.number((probe!['sampleRateHeader'] as int) / 1000)} kHz'));
      }
      if (probe?['bitDepth'] != null) {
        rows.add(InfoRow('info_bit_depth', '${probe!['bitDepth']} bit (${probe['headerFormat']})', InfoStatus.detected));
      } else {
        rows.add(InfoRow('info_bit_depth', l.t('info_unavailable')));
      }
      final ch = a['channels'] as int? ?? 0;
      if (ch > 0) rows.add(InfoRow('info_channels', channelLayout(ch)));
      if (a['bitrate'] != null) rows.add(InfoRow('info_bitrate', '${l.number(((a['bitrate'] as int) / 1000).round())} kbps'));
      if (a['decoder'] != null) {
        rows.add(InfoRow('info_decoder', a['decoder'] as String, InfoStatus.supported));
        rows.add(InfoRow('info_decoding_mode', a['decoderHw'] == true ? l.t('info_hw') : l.t('info_sw')));
      }
      final lossless = mime == 'audio/flac' || mime == 'audio/alac' || mime == 'audio/raw' || probe?['headerFormat'] != null;
      rows.add(InfoRow('info_source_quality', lossless ? l.t('info_lossless_source') : l.t('info_lossy_source'), InfoStatus.detected));

      if (isDolbyAudioMime(mime)) {
        rows.add(InfoRow('info_dolby_format', codecName(mime), InfoStatus.detected));
        final decoderOk = caps != null && caps.hasDecoder(mime == 'audio/eac3-joc' ? 'audio/eac3-joc' : mime);
        final joc = mime == 'audio/eac3-joc';
        // E-AC-3 decoders also decode JOC streams (as 5.1 core) so fall back to eac3 for support.
        final decoderAny = decoderOk || (joc && caps != null && caps.hasDecoder('audio/eac3'));
        rows.add(InfoRow('info_dolby_decoder', decoderAny ? l.t('info_yes') : l.t('info_no'), decoderAny ? InfoStatus.supported : InfoStatus.notSupported));
        final pt = caps?.passthrough ?? {};
        final key = mime == 'audio/ac3'
            ? 'ac3'
            : mime == 'audio/eac3'
                ? 'eac3'
                : mime == 'audio/eac3-joc'
                    ? 'eac3joc'
                    : mime == 'audio/ac4'
                        ? 'ac4'
                        : 'truehd';
        final ptOk = pt[key] == true;
        rows.add(InfoRow('info_passthrough', ptOk ? l.t('info_yes') : l.t('info_no'), ptOk ? InfoStatus.supported : InfoStatus.notSupported));
        if (joc) {
          final possible = ptOk || decoderOk;
          rows.add(InfoRow('info_atmos', possible ? l.t('a_atmos_possible') : l.t('a_atmos_unavailable'), possible ? InfoStatus.supported : InfoStatus.notSupported));
          rows.add(InfoRow('info_atmos_active', l.t('info_not_verifiable'), InfoStatus.unknown));
        } else if (mime == 'audio/eac3') {
          rows.add(InfoRow('info_atmos', l.t('a_eac3_note'), InfoStatus.unknown));
        }
        if (!ptOk && !decoderAny) {
          rows.add(InfoRow('info_fallback', l.t('a_fallback'), InfoStatus.info));
        }
      }
    } else {
      rows.add(InfoRow('info_codec', '—'));
    }
    if (caps != null) {
      rows.add(InfoRow('info_route', caps.activeRoute.isEmpty ? '—' : caps.activeRoute));
      rows.add(InfoRow('info_bitperfect', l.t('info_not_verified')));
    }
    sections.add(InfoSection('info_audio', rows));
  }
  return sections;
}
