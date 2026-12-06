import 'package:flutter_test/flutter_test.dart';
import 'package:golden_player/features/video_player/subtitles.dart';

void main() {
  test('parses SRT cues and applies sync offset', () {
    const srt = '1\n00:00:01,000 --> 00:00:03,500\nHello <i>world</i>\n\n2\n00:00:05,000 --> 00:00:06,000\nBye\n';
    final t = parseSubtitles('a.srt', srt)!;
    expect(t.cues.length, 2);
    expect(t.textAt(2000, 0), 'Hello world');
    expect(t.textAt(4000, 0), isNull);
    expect(t.textAt(3000, 1000), 'Hello world'); // shifted by +1s => cue active at 2s..4.5s
    expect(t.textAt(5500, 0), 'Bye');
  });

  test('parses WebVTT', () {
    const vtt = 'WEBVTT\n\n00:01.000 --> 00:02.000\nLine one\n';
    final t = parseSubtitles('a.vtt', vtt)!;
    expect(t.textAt(1500, 0), 'Line one');
  });

  test('parses ASS dialogue lines', () {
    const ass = '[Script Info]\n[Events]\nFormat: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text\n'
        'Dialogue: 0,0:00:01.00,0:00:02.50,Default,,0,0,0,,{\\an8}Hello\\Nthere, friend\n';
    final t = parseSubtitles('a.ass', ass)!;
    expect(t.cues.single.text, 'Hello\nthere, friend');
    expect(t.cues.single.end, 2500);
  });

  test('returns null for garbage', () {
    expect(parseSubtitles('x.srt', 'not a subtitle'), isNull);
  });
}
