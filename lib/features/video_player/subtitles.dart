class Cue {
  const Cue(this.start, this.end, this.text);
  final int start; // ms
  final int end; // ms
  final String text;
}

class SubtitleTrack {
  SubtitleTrack(this.name, this.cues);
  final String name;
  final List<Cue> cues;

  /// Returns the cue active at [positionMs] (after applying [offsetMs] sync shift).
  String? textAt(int positionMs, int offsetMs) {
    final p = positionMs - offsetMs;
    // binary search on start time
    var lo = 0, hi = cues.length - 1, idx = -1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      if (cues[mid].start <= p) {
        idx = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    // overlapping cues are rare; check a few before idx
    final texts = <String>[];
    for (var i = idx; i >= 0 && i > idx - 4; i--) {
      if (cues[i].end >= p && cues[i].start <= p) texts.add(cues[i].text);
    }
    if (texts.isEmpty) return null;
    return texts.reversed.join('\n');
  }
}

String _clean(String s) => s
    .replaceAll(RegExp(r'<[^>]+>'), '')
    .replaceAll(RegExp(r'\{[^}]*\}'), '')
    .replaceAll('&nbsp;', ' ')
    .replaceAll('&amp;', '&')
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .trim();

int? _parseTime(String t) {
  // 00:01:02,345 | 00:01:02.345 | 01:02.345 | 0:01:02.34 (ASS centiseconds)
  final m = RegExp(r'^(?:(\d+):)?(\d{1,2}):(\d{1,2})[.,](\d{1,3})$').firstMatch(t.trim());
  if (m == null) return null;
  final h = int.tryParse(m.group(1) ?? '0') ?? 0;
  final mi = int.parse(m.group(2)!);
  final s = int.parse(m.group(3)!);
  var fracStr = m.group(4)!;
  final frac = int.parse(fracStr.padRight(3, '0'));
  return ((h * 60 + mi) * 60 + s) * 1000 + frac;
}

List<Cue> _parseTimed(String content) {
  final cues = <Cue>[];
  final lines = content.replaceAll('\r\n', '\n').replaceAll('\r', '\n').split('\n');
  var i = 0;
  while (i < lines.length) {
    final line = lines[i];
    if (line.contains('-->')) {
      final parts = line.split('-->');
      final start = _parseTime(parts[0].trim().split(' ').first);
      final end = _parseTime(parts[1].trim().split(' ').first);
      final buf = <String>[];
      i++;
      while (i < lines.length && lines[i].trim().isNotEmpty) {
        buf.add(lines[i]);
        i++;
      }
      if (start != null && end != null) {
        final text = _clean(buf.join('\n'));
        if (text.isNotEmpty) cues.add(Cue(start, end, text));
      }
    } else {
      i++;
    }
  }
  return cues;
}

List<Cue> _parseAss(String content) {
  final cues = <Cue>[];
  var startIdx = 1, endIdx = 2, textIdx = 9, fields = 10;
  for (final raw in content.replaceAll('\r\n', '\n').split('\n')) {
    final line = raw.trim();
    if (line.startsWith('Format:') && line.contains('Text')) {
      final f = line.substring(7).split(',').map((e) => e.trim().toLowerCase()).toList();
      if (f.contains('start') && f.contains('end') && f.contains('text')) {
        startIdx = f.indexOf('start');
        endIdx = f.indexOf('end');
        textIdx = f.indexOf('text');
        fields = f.length;
      }
    } else if (line.startsWith('Dialogue:')) {
      final parts = line.substring(9).split(',');
      if (parts.length < fields) continue;
      final start = _parseTime(parts[startIdx]);
      final end = _parseTime(parts[endIdx]);
      final text = _clean(parts.sublist(textIdx).join(',').replaceAll(r'\N', '\n').replaceAll(r'\n', '\n'));
      if (start != null && end != null && text.isNotEmpty) cues.add(Cue(start, end, text));
    }
  }
  cues.sort((a, b) => a.start.compareTo(b.start));
  return cues;
}

/// Parses SRT, WebVTT, ASS and SSA subtitle text. Returns null if nothing could be read.
SubtitleTrack? parseSubtitles(String name, String content) {
  final lower = name.toLowerCase();
  List<Cue> cues;
  if (lower.endsWith('.ass') || lower.endsWith('.ssa') || content.contains('[Script Info]')) {
    cues = _parseAss(content);
  } else {
    cues = _parseTimed(content);
    cues.sort((a, b) => a.start.compareTo(b.start));
  }
  if (cues.isEmpty) return null;
  return SubtitleTrack(name, cues);
}
