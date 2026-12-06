import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../data/library.dart';
import '../../data/settings.dart';
import '../../domain/models.dart';
import '../../services/native_bridge.dart';

const Set<String> kVideoExt = {'mp4', 'mkv', 'avi', 'mov', 'webm', 'flv', 'ts', 'mts', 'm2ts', 'mpg', 'mpeg', '3gp', 'wmv', 'vob', 'ogv', 'asf', 'm4v'};
const Set<String> kAudioExt = {'mp3', 'flac', 'wav', 'aac', 'm4a', 'ogg', 'opus', 'wma', 'alac', 'oga', 'amr', 'mka'};
const Set<String> kRiskyExt = {
  'apk', 'apks', 'xapk', 'aab', 'exe', 'msi', 'bat', 'cmd', 'com', 'scr', 'sh', 'jar', 'js', 'vbs', 'ps1', 'dex', 'so', 'dll', 'lnk', 'hta', 'pif',
};

/// Streaming services that do not expose downloadable files. They are never offered as sources.
const List<String> kRestrictedHosts = [
  'youtube.com', 'youtu.be', 'netflix.com', 'primevideo.com', 'disneyplus.com', 'hulu.com', 'spotify.com', 'music.apple.com',
  'tv.apple.com', 'max.com', 'hbomax.com', 'deezer.com', 'tidal.com', 'twitch.tv', 'tiktok.com', 'instagram.com', 'facebook.com',
  'shahid.net', 'crunchyroll.com', 'paramountplus.com', 'peacocktv.com',
];

String extensionOf(String name) {
  final i = name.lastIndexOf('.');
  return i < 0 || i == name.length - 1 ? '' : name.substring(i + 1).toLowerCase();
}

String guessMime(String name, [String? fallback]) {
  switch (extensionOf(name)) {
    case 'mp4':
    case 'm4v':
      return 'video/mp4';
    case 'mkv':
      return 'video/x-matroska';
    case 'webm':
      return 'video/webm';
    case 'avi':
      return 'video/x-msvideo';
    case 'mov':
      return 'video/quicktime';
    case 'flv':
      return 'video/x-flv';
    case '3gp':
      return 'video/3gpp';
    case 'mpg':
    case 'mpeg':
      return 'video/mpeg';
    case 'ts':
    case 'mts':
    case 'm2ts':
      return 'video/mp2t';
    case 'wmv':
      return 'video/x-ms-wmv';
    case 'mp3':
      return 'audio/mpeg';
    case 'flac':
      return 'audio/flac';
    case 'wav':
      return 'audio/wav';
    case 'aac':
      return 'audio/aac';
    case 'm4a':
      return 'audio/mp4';
    case 'ogg':
    case 'oga':
      return 'audio/ogg';
    case 'opus':
      return 'audio/opus';
    case 'wma':
      return 'audio/x-ms-wma';
    default:
      return (fallback != null && fallback.isNotEmpty) ? fallback : 'application/octet-stream';
  }
}

String sanitizeFileName(String n) {
  var s = n.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_').trim();
  if (s.isEmpty || s == '.' || s == '..') s = 'download';
  if (s.length > 120) {
    final ext = extensionOf(s);
    s = s.substring(0, 100) + (ext.isEmpty ? '' : '.$ext');
  }
  return s;
}

String fileNameFromUrl(Uri u) {
  final seg = u.pathSegments.where((e) => e.isNotEmpty).toList();
  if (seg.isEmpty) return 'download';
  try {
    return sanitizeFileName(Uri.decodeComponent(seg.last));
  } catch (_) {
    return sanitizeFileName(seg.last);
  }
}

bool isRestrictedHost(String host) {
  final h = host.toLowerCase();
  return kRestrictedHosts.any((r) => h == r || h.endsWith('.$r'));
}

/// Result of inspecting a user-supplied link (HEAD request / public page scan).
class LinkOption {
  LinkOption(this.url, this.label, {this.size = -1, this.mime});
  final String url;
  final String label;
  int size;
  String? mime;
}

class LinkInfo {
  LinkInfo({this.error, this.name, this.size = -1, this.mime, this.acceptRanges = false, this.options = const [], this.isPage = false, this.restricted = false});
  final String? error; // translation key
  final String? name;
  final int size;
  final String? mime;
  final bool acceptRanges;
  final List<LinkOption> options;
  final bool isPage;
  final bool restricted;
}

Uri? parseWebUrl(String raw) {
  var s = raw.trim();
  if (s.isEmpty) return null;
  if (!s.contains('://')) s = 'https://$s';
  final u = Uri.tryParse(s);
  if (u == null || !(u.scheme == 'https' || u.scheme == 'http') || u.host.isEmpty || !u.host.contains('.') && u.host != 'localhost') return null;
  return u;
}

HttpClient _client() => HttpClient()
  ..connectionTimeout = const Duration(seconds: 15)
  ..userAgent = 'GOLDEN-PLAYER/1.0 (Android)';

String? _dispositionName(String? h) {
  if (h == null) return null;
  final m = RegExp('filename\\*?=(?:UTF-8\'\')?"?([^";]+)"?', caseSensitive: false).firstMatch(h);
  if (m == null) return null;
  try {
    return sanitizeFileName(Uri.decodeComponent(m.group(1)!));
  } catch (_) {
    return sanitizeFileName(m.group(1)!);
  }
}

Future<LinkInfo> analyzeLink(String raw) async {
  final u = parseWebUrl(raw);
  if (u == null) return LinkInfo(error: 'dl_err_invalid_url');
  if (isRestrictedHost(u.host)) return LinkInfo(error: 'dl_restricted', restricted: true);
  final client = _client();
  try {
    final req = await client.getUrl(u);
    req.headers.set(HttpHeaders.rangeHeader, 'bytes=0-0');
    req.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
    final res = await req.close().timeout(const Duration(seconds: 20));
    final status = res.statusCode;
    if (status == 401 || status == 403) {
      await res.drain<void>();
      return LinkInfo(error: 'dl_err_auth');
    }
    if (status >= 400) {
      await res.drain<void>();
      return LinkInfo(error: 'dl_err_http|$status');
    }
    final mime = res.headers.contentType?.mimeType ?? '';
    int size = -1;
    final cr = res.headers.value(HttpHeaders.contentRangeHeader);
    if (cr != null && cr.contains('/')) size = int.tryParse(cr.split('/').last) ?? -1;
    if (size < 0 && res.contentLength > 1) size = res.contentLength;
    final ranges = status == 206 || (res.headers.value(HttpHeaders.acceptRangesHeader) ?? '').toLowerCase().contains('bytes');
    final name = _dispositionName(res.headers.value('content-disposition')) ?? fileNameFromUrl(u);
    if (mime.contains('html')) {
      // A web page: only list media files the page itself links to publicly.
      final bytes = <int>[];
      final get = await client.getUrl(u);
      final r2 = await get.close().timeout(const Duration(seconds: 20));
      await for (final c in r2.timeout(const Duration(seconds: 20))) {
        bytes.addAll(c);
        if (bytes.length > 1500000) break;
      }
      final html = utf8.decode(bytes, allowMalformed: true);
      final opts = _extractMedia(html, u);
      await res.drain<void>().catchError((_) {});
      if (opts.isEmpty) return LinkInfo(error: 'dl_err_no_media', isPage: true);
      return LinkInfo(isPage: true, options: opts);
    }
    await res.drain<void>().catchError((_) {});
    return LinkInfo(name: name, size: size, mime: mime, acceptRanges: ranges);
  } on TimeoutException {
    return LinkInfo(error: 'dl_err_timeout');
  } on HandshakeException {
    return LinkInfo(error: 'dl_err_tls');
  } on SocketException {
    return LinkInfo(error: 'dl_err_network');
  } on HttpException {
    return LinkInfo(error: 'dl_err_network');
  } catch (_) {
    return LinkInfo(error: 'dl_err_unknown');
  } finally {
    client.close(force: true);
  }
}

List<LinkOption> _extractMedia(String html, Uri base) {
  final out = <LinkOption>[];
  final seen = <String>{};
  void add(String? href, String label) {
    if (href == null || href.isEmpty || href.startsWith('blob:') || href.startsWith('data:')) return;
    final u = base.resolve(href.replaceAll('&amp;', '&'));
    if (u.scheme != 'https' && u.scheme != 'http') return;
    final ext = extensionOf(u.path);
    if (!kVideoExt.contains(ext) && !kAudioExt.contains(ext)) return;
    if (!seen.add(u.toString())) return;
    out.add(LinkOption(u.toString(), label.isEmpty ? fileNameFromUrl(u) : label));
  }

  String? attr(String tag, String name) {
    final m = RegExp('$name\\s*=\\s*["\']([^"\']+)["\']', caseSensitive: false).firstMatch(tag);
    return m?.group(1);
  }

  for (final m in RegExp(r'<(source|video|audio|a)\b[^>]*>', caseSensitive: false).allMatches(html)) {
    final tag = m.group(0)!;
    final src = m.group(1)!.toLowerCase() == 'a' ? attr(tag, 'href') : attr(tag, 'src');
    final label = attr(tag, 'label') ?? attr(tag, 'title') ?? attr(tag, 'size') ?? attr(tag, 'res') ?? '';
    add(src, label.isNotEmpty && RegExp(r'^\d+$').hasMatch(label) ? '${label}p' : label);
    if (out.length >= 30) break;
  }
  return out;
}

class _Job {
  _Job(this.client);
  final HttpClient client;
  String? stopped; // 'paused' | 'canceled'
}

class _Fail implements Exception {
  _Fail(this.key);
  final String key;
}

class DownloadService extends Notifier<List<DownloadTask>> {
  final _native = NativeBridge.instance;
  final Map<String, _Job> _jobs = {};
  final Map<String, int> _retries = {};
  DateTime _lastPersist = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  List<DownloadTask> build() {
    final s = ref.read(prefsProvider).getString('downloads');
    if (s == null) return [];
    try {
      return DownloadTask.decodeList(s);
    } catch (_) {
      return [];
    }
  }

  void _emit({bool persist = false}) {
    state = [...state];
    final now = DateTime.now();
    if (persist || now.difference(_lastPersist).inSeconds >= 3) {
      _lastPersist = now;
      ref.read(prefsProvider).setString('downloads', DownloadTask.encodeList(state));
    }
  }

  int _nid(DownloadTask t) => t.id.hashCode & 0x7fffffff;

  /// Adds a download. Returns the existing task when a duplicate is detected.
  DownloadTask? findDuplicate(String url) {
    for (final t in state) {
      if (t.url == url && t.status != DownloadStatus.failed && t.status != DownloadStatus.canceled) return t;
    }
    return null;
  }

  DownloadTask add(String url, {String? fileName, String? mime, int total = -1, bool acceptRanges = false}) {
    final dup = findDuplicate(url);
    if (dup != null) return dup;
    final u = Uri.parse(url);
    var name = sanitizeFileName(fileName ?? fileNameFromUrl(u));
    // keep names unique inside the queue/history
    final names = state.map((e) => e.fileName).toSet();
    if (names.contains(name)) {
      final ext = extensionOf(name);
      final base = ext.isEmpty ? name : name.substring(0, name.length - ext.length - 1);
      var n = 1;
      while (names.contains(ext.isEmpty ? '$base ($n)' : '$base ($n).$ext')) {
        n++;
      }
      name = ext.isEmpty ? '$base ($n)' : '$base ($n).$ext';
    }
    final t = DownloadTask(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      url: url,
      fileName: name,
      mime: mime ?? guessMime(name),
      total: total,
      acceptRanges: acceptRanges,
      createdAt: DateTime.now().millisecondsSinceEpoch,
    );
    state = [t, ...state];
    _emit(persist: true);
    _pump();
    return t;
  }

  void _pump() {
    final max = ref.read(settingsProvider).integer('maxConcurrent');
    var running = state.where((t) => t.status == DownloadStatus.running).length;
    for (final t in state.reversed.toList()) {
      if (running >= max) break;
      if (t.status == DownloadStatus.queued && !_jobs.containsKey(t.id)) {
        running++;
        _run(t);
      }
    }
  }

  Future<Directory> _dir() async {
    Directory base;
    try {
      base = (await getExternalStorageDirectory()) ?? await getApplicationSupportDirectory();
    } catch (_) {
      base = await getApplicationSupportDirectory();
    }
    final d = Directory('${base.path}/downloads');
    if (!await d.exists()) await d.create(recursive: true);
    return d;
  }

  Future<void> _run(DownloadTask t) async {
    t.status = DownloadStatus.running;
    t.error = null;
    t.speed = 0;
    _emit(persist: true);
    final client = _client();
    final job = _Job(client);
    _jobs[t.id] = job;
    File? file;
    try {
      final dir = await _dir();
      file = File('${dir.path}/${t.id}.part');
      t.tempPath = file.path;
      var resumeFrom = 0;
      if (await file.exists()) {
        if (t.acceptRanges && t.received > 0) {
          resumeFrom = await file.length();
        } else {
          await file.delete();
        }
      }
      final info = await _native.storageInfo();
      if (info != null) {
        final need = t.total > 0 ? t.total - resumeFrom : 0;
        if (info.free < need + 50 * 1024 * 1024) throw _Fail('dl_err_storage');
      }
      final uri = Uri.parse(t.url);
      final req = await client.getUrl(uri);
      req.followRedirects = true;
      req.maxRedirects = 6;
      req.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
      if (resumeFrom > 0) req.headers.set(HttpHeaders.rangeHeader, 'bytes=$resumeFrom-');
      final res = await req.close().timeout(const Duration(seconds: 30));
      if (job.stopped != null) throw _Fail('stopped');

      if (uri.scheme == 'https') {
        for (final r in res.redirects) {
          if (r.location.hasScheme && r.location.scheme == 'http') {
            await res.drain<void>().catchError((_) {});
            throw _Fail('dl_err_downgrade');
          }
        }
      }
      final code = res.statusCode;
      if (code == 401 || code == 403) {
        await res.drain<void>().catchError((_) {});
        throw _Fail('dl_err_auth');
      }
      if (code == 416 && resumeFrom > 0) {
        await file.delete();
        t.received = 0;
        t.acceptRanges = false;
        await res.drain<void>().catchError((_) {});
        throw _Fail('dl_err_restart');
      }
      if (code != 200 && code != 206) {
        await res.drain<void>().catchError((_) {});
        throw _Fail('dl_err_http|$code');
      }
      final ctype = res.headers.contentType?.mimeType ?? '';
      if (ctype.contains('html') && (kVideoExt.contains(extensionOf(t.fileName)) || kAudioExt.contains(extensionOf(t.fileName)))) {
        await res.drain<void>().catchError((_) {});
        throw _Fail('dl_err_not_file');
      }
      final partial = code == 206 && resumeFrom > 0;
      if (!partial && resumeFrom > 0) {
        await file.delete();
        resumeFrom = 0;
      }
      var received = partial ? resumeFrom : 0;
      int total = -1;
      final cr = res.headers.value(HttpHeaders.contentRangeHeader);
      if (cr != null && cr.contains('/')) total = int.tryParse(cr.split('/').last) ?? -1;
      if (total < 0 && res.contentLength >= 0) total = received + res.contentLength;
      t.total = total;
      t.acceptRanges = code == 206 || (res.headers.value(HttpHeaders.acceptRangesHeader) ?? '').toLowerCase().contains('bytes');
      final cd = _dispositionName(res.headers.value('content-disposition'));
      if (cd != null && extensionOf(t.fileName).isEmpty) t.fileName = cd;
      if (ctype.isNotEmpty && ctype != 'application/octet-stream' && t.mime == 'application/octet-stream') t.mime = ctype;
      if (info != null && total > 0 && info.free < (total - received) + 50 * 1024 * 1024) {
        await res.drain<void>().catchError((_) {});
        throw _Fail('dl_err_storage');
      }

      final sink = file.openWrite(mode: partial ? FileMode.append : FileMode.write);
      var lastEmit = DateTime.now();
      var lastBytes = received;
      var sinceFlush = 0;
      try {
        await for (final chunk in res.timeout(const Duration(seconds: 30))) {
          if (job.stopped != null) break;
          sink.add(chunk);
          received += chunk.length;
          sinceFlush += chunk.length;
          if (sinceFlush > 512 * 1024) {
            await sink.flush();
            sinceFlush = 0;
          }
          t.received = received;
          final now = DateTime.now();
          final ms = now.difference(lastEmit).inMilliseconds;
          if (ms >= 500) {
            t.speed = (received - lastBytes) * 1000 / ms;
            lastBytes = received;
            lastEmit = now;
            _emit();
            _progressNotification(t);
          }
        }
      } finally {
        await sink.flush().catchError((_) {});
        await sink.close().catchError((_) {});
      }
      t.received = received;
      if (job.stopped != null) throw _Fail('stopped');
      if (total > 0 && received != total) throw _Fail('dl_err_incomplete');
      await _finish(t, file);
    } on _Fail catch (f) {
      if (f.key == 'stopped' || job.stopped != null) {
        await _handleStopped(t, job, file);
      } else {
        _fail(t, f.key);
      }
    } on TimeoutException {
      if (job.stopped != null) {
        await _handleStopped(t, job, file);
      } else {
        _networkFail(t, 'dl_err_timeout');
      }
    } on HandshakeException {
      _fail(t, 'dl_err_tls');
    } on SocketException {
      if (job.stopped != null) {
        await _handleStopped(t, job, file);
      } else {
        _networkFail(t, 'dl_err_network');
      }
    } on HttpException {
      if (job.stopped != null) {
        await _handleStopped(t, job, file);
      } else {
        _networkFail(t, 'dl_err_network');
      }
    } on FileSystemException {
      _fail(t, 'dl_err_disk');
    } catch (_) {
      if (job.stopped != null) {
        await _handleStopped(t, job, file);
      } else {
        _fail(t, 'dl_err_unknown');
      }
    } finally {
      client.close(force: true);
      _jobs.remove(t.id);
      t.speed = 0;
      _emit(persist: true);
      _pump();
    }
  }

  Future<void> _handleStopped(DownloadTask t, _Job job, File? file) async {
    if (job.stopped == 'canceled') {
      t.status = DownloadStatus.canceled;
      t.received = 0;
      try {
        if (file != null && await file.exists()) await file.delete();
      } catch (_) {}
      _native.cancelNotification(_nid(t));
    } else {
      t.status = DownloadStatus.paused;
      _native.cancelNotification(_nid(t));
    }
  }

  void _networkFail(DownloadTask t, String key) {
    final n = (_retries[t.id] ?? 0) + 1;
    _retries[t.id] = n;
    if (ref.read(settingsProvider).flag('autoRetry') && n <= 3) {
      t.status = DownloadStatus.queued;
      t.error = key;
      _emit();
      Future.delayed(Duration(seconds: 3 * n), () {
        if (t.status == DownloadStatus.queued) _pump();
      });
    } else {
      _fail(t, key);
    }
  }

  void _fail(DownloadTask t, String key) {
    t.status = DownloadStatus.failed;
    t.error = key;
    _native.cancelNotification(_nid(t));
    if (ref.read(settingsProvider).flag('downloadNotifications')) {
      _native.notify(_nid(t), t.fileName, 'Download failed', ongoing: false);
    }
  }

  void _progressNotification(DownloadTask t) {
    if (!ref.read(settingsProvider).flag('downloadNotifications')) return;
    final p = t.progress;
    _native.notify(_nid(t), t.fileName, p == null ? '…' : '${(p * 100).round()}%', progress: p == null ? -2 : (p * 100).round(), ongoing: true);
  }

  Future<bool> _looksLikeHtml(File f) async {
    try {
      final raf = await f.open();
      final b = await raf.read(256);
      await raf.close();
      final s = utf8.decode(b, allowMalformed: true).trimLeft().toLowerCase();
      return s.startsWith('<!doctype html') || s.startsWith('<html') || s.startsWith('<head') || s.startsWith('<?xml') && s.contains('<html');
    } catch (_) {
      return false;
    }
  }

  Future<void> _finish(DownloadTask t, File file) async {
    final ext = extensionOf(t.fileName);
    final isVideo = kVideoExt.contains(ext) || (t.mime ?? '').startsWith('video/');
    final isAudio = kAudioExt.contains(ext) || (t.mime ?? '').startsWith('audio/');
    if ((isVideo || isAudio) && await _looksLikeHtml(file)) {
      await file.delete();
      t.received = 0;
      throw _Fail('dl_err_not_file');
    }
    final pref = ref.read(settingsProvider).str('publicFolder');
    String collection;
    String dir;
    if (pref == 'Download') {
      collection = 'download';
      dir = 'Download';
    } else if (isVideo) {
      collection = 'video';
      dir = 'Movies';
    } else if (isAudio) {
      collection = 'audio';
      dir = 'Music';
    } else {
      collection = 'download';
      dir = 'Download';
    }
    String? uri;
    try {
      uri = await _native.publish(path: file.path, mime: t.mime ?? guessMime(t.fileName), name: t.fileName, collection: collection, dir: dir);
    } catch (_) {
      uri = null;
    }
    if (uri != null) {
      try {
        await file.delete();
      } catch (_) {}
      t.savedUri = uri;
      t.tempPath = null;
    } else {
      // Could not publish to shared storage: keep the file in the app folder.
      final dest = File('${file.parent.path}/${t.fileName}');
      final moved = await file.rename(dest.path);
      t.savedUri = Uri.file(moved.path).toString();
      t.tempPath = null;
    }
    t.status = DownloadStatus.completed;
    t.error = null;
    _native.cancelNotification(_nid(t));
    if (ref.read(settingsProvider).flag('downloadNotifications')) {
      _native.notify(_nid(t), t.fileName, 'Download complete', ongoing: false);
    }
    if (isVideo || isAudio) ref.read(libraryProvider.notifier).refresh();
  }

  // ---- user actions ----
  void pause(String id) {
    final t = state.firstWhere((e) => e.id == id);
    final job = _jobs[id];
    if (job != null) {
      job.stopped = 'paused';
      job.client.close(force: true);
    } else if (t.status == DownloadStatus.queued) {
      t.status = DownloadStatus.paused;
      _emit(persist: true);
    }
  }

  void resume(String id) {
    final t = state.firstWhere((e) => e.id == id);
    if (t.status == DownloadStatus.paused || t.status == DownloadStatus.failed || t.status == DownloadStatus.canceled) {
      if (!t.acceptRanges) t.received = 0;
      _retries.remove(id);
      t.status = DownloadStatus.queued;
      t.error = null;
      _emit(persist: true);
      _pump();
    }
  }

  void cancel(String id) {
    final t = state.firstWhere((e) => e.id == id);
    final job = _jobs[id];
    if (job != null) {
      job.stopped = 'canceled';
      job.client.close(force: true);
    } else {
      t.status = DownloadStatus.canceled;
      t.received = 0;
      final p = t.tempPath;
      if (p != null) File(p).delete().catchError((_) => File(p));
      _emit(persist: true);
    }
  }

  /// Removes from history. When [deleteFile] is true the downloaded file is deleted too.
  Future<bool> remove(String id, {bool deleteFile = false}) async {
    final t = state.firstWhere((e) => e.id == id);
    if (_jobs.containsKey(id)) cancel(id);
    if (deleteFile && t.savedUri != null) {
      if (t.savedUri!.startsWith('file://')) {
        try {
          await File(Uri.parse(t.savedUri!).toFilePath()).delete();
        } catch (_) {}
      } else {
        final ok = await _native.delete([t.savedUri!]);
        if (!ok) return false;
      }
      ref.read(libraryProvider.notifier).refresh();
    }
    final p = t.tempPath;
    if (p != null) {
      try {
        await File(p).delete();
      } catch (_) {}
    }
    state = state.where((e) => e.id != id).toList();
    _emit(persist: true);
    return true;
  }

  Future<bool> rename(String id, String newName) async {
    final t = state.firstWhere((e) => e.id == id);
    final name = sanitizeFileName(newName);
    if (t.status == DownloadStatus.completed && t.savedUri != null) {
      if (t.savedUri!.startsWith('file://')) {
        final f = File(Uri.parse(t.savedUri!).toFilePath());
        final dest = '${f.parent.path}/$name';
        await f.rename(dest);
        t.savedUri = Uri.file(dest).toString();
      } else {
        final ok = await _native.rename(t.savedUri!, name);
        if (!ok) return false;
        ref.read(libraryProvider.notifier).refresh();
      }
    }
    t.fileName = name;
    _emit(persist: true);
    return true;
  }

  void clearFinished() {
    state = state.where((t) => t.status == DownloadStatus.running || t.status == DownloadStatus.queued || t.status == DownloadStatus.paused).toList();
    _emit(persist: true);
  }

  /// Called when the user changes the concurrency limit.
  void concurrencyChanged() => _pump();
}

final downloadsProvider = NotifierProvider<DownloadService, List<DownloadTask>>(DownloadService.new);
