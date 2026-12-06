import 'package:flutter_test/flutter_test.dart';
import 'package:golden_player/domain/models.dart';
import 'package:golden_player/features/browser/browser_screen.dart';
import 'package:golden_player/data/settings.dart';
import 'package:golden_player/features/downloads/download_service.dart';
import 'package:golden_player/services/media_info.dart';

void main() {
  test('MediaItem JSON round trip keeps data', () {
    const m = MediaItem(id: 1, uri: 'content://x/1', kind: MediaKind.audio, title: 'T', artist: 'A', album: 'B', duration: 1000, size: 5);
    final r = MediaItem.fromJson(m.toJson());
    expect(r.uri, m.uri);
    expect(r.artistOrUnknown, 'A');
    expect(r.isVideo, isFalse);
  });

  test('address bar resolves URLs and all five configured search engines', () {
    expect(resolveInput('example.com', 'duckduckgo'), 'https://example.com');
    expect(resolveInput('https://a.b/c', 'google'), 'https://a.b/c');
    expect(resolveInput('hello world', 'google'), 'https://www.google.com/search?q=hello+world');
    expect(resolveInput('hello world', 'bing'), 'https://www.bing.com/search?q=hello+world');
    expect(resolveInput('hello world', 'yahoo'), 'https://search.yahoo.com/search?p=hello+world');
    expect(resolveInput('hello world', 'duckduckgo'), 'https://duckduckgo.com/?q=hello+world');
    expect(resolveInput('hello world', 'brave'), 'https://search.brave.com/search?q=hello+world');
    expect(kSettingDefaults['searchEngine'], 'google');
    expect(resolveInput('two words & more', 'google'), contains('two+words+%26+more'));
  });

  test('download URL validation and safety', () {
    expect(parseWebUrl('ftp://x.com/a'), isNull);
    expect(parseWebUrl('example.com/a.mp4')!.scheme, 'https');
    expect(isRestrictedHost('www.youtube.com'), isTrue);
    expect(isRestrictedHost('example.org'), isFalse);
    expect(sanitizeFileName('../a/b:c.mp4'), isNot(contains('/')));
    expect(kRiskyExt.contains('apk'), isTrue);
    expect(guessMime('x.mkv'), 'video/x-matroska');
  });

  test('video verdict never reports Dolby Vision without support', () {
    final caps = Caps({'displayHdrTypes': [2], 'hevcHdr10': true, 'dolbyVisionProfiles': <int>[]});
    final v = videoVerdict({'mime': 'video/dolby-vision', 'profile': 256}, caps);
    expect(v.format, isNot('Dolby Vision'));
    expect(v.format, 'HDR10');
    expect(videoVerdict({'mime': 'video/avc'}, caps).format, 'SDR');
    final none = Caps({'displayHdrTypes': <int>[], 'dolbyVisionProfiles': <int>[]});
    expect(videoVerdict({'mime': 'video/hevc', 'colorTransfer': 6}, none).format, 'SDR');
  });

  test('Dolby profiles are decoded from MediaCodec bit flags', () {
    final caps = Caps({'dolbyVisionProfiles': [256, 32]});
    expect(caps.dvProfiles, {8, 5});
  });
}
