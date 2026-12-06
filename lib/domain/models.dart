import 'dart:convert';

enum MediaKind { video, audio }

/// A local media file indexed by Android MediaStore (or opened from an external intent).
class MediaItem {
  const MediaItem({
    required this.id,
    required this.uri,
    required this.kind,
    required this.title,
    this.name = '',
    this.path,
    this.folder,
    this.artist,
    this.album,
    this.albumId = 0,
    this.genre,
    this.duration = 0,
    this.size = 0,
    this.added = 0,
    this.mime,
    this.width = 0,
    this.height = 0,
  });

  final int id;
  final String uri;
  final MediaKind kind;
  final String title;
  final String name;
  final String? path;
  final String? folder;
  final String? artist;
  final String? album;
  final int albumId;
  final String? genre;
  final int duration; // ms
  final int size; // bytes
  final int added; // seconds since epoch
  final String? mime;
  final int width;
  final int height;

  bool get isVideo => kind == MediaKind.video;
  String get displayName => name.isNotEmpty ? name : title;
  String get extension {
    final n = displayName;
    final i = n.lastIndexOf('.');
    return i < 0 ? '' : n.substring(i + 1).toLowerCase();
  }

  String get folderName {
    final f = folder;
    if (f == null || f.isEmpty) return '—';
    final parts = f.split('/').where((e) => e.isNotEmpty).toList();
    return parts.isEmpty ? '/' : parts.last;
  }

  String get artistOrUnknown => (artist == null || artist!.isEmpty || artist == '<unknown>') ? '' : artist!;
  String get albumOrUnknown => (album == null || album!.isEmpty || album == '<unknown>') ? '' : album!;

  factory MediaItem.fromNative(Map<dynamic, dynamic> m, MediaKind kind) {
    final name = (m['name'] as String?) ?? '';
    var title = (m['title'] as String?) ?? '';
    if (title.isEmpty) title = name;
    return MediaItem(
      id: (m['id'] as num).toInt(),
      uri: m['uri'] as String,
      kind: kind,
      title: title,
      name: name,
      path: m['path'] as String?,
      folder: m['folder'] as String?,
      artist: m['artist'] as String?,
      album: m['album'] as String?,
      albumId: (m['albumId'] as num?)?.toInt() ?? 0,
      genre: m['genre'] as String?,
      duration: (m['duration'] as num?)?.toInt() ?? 0,
      size: (m['size'] as num?)?.toInt() ?? 0,
      added: (m['added'] as num?)?.toInt() ?? 0,
      mime: m['mime'] as String?,
      width: (m['width'] as num?)?.toInt() ?? 0,
      height: (m['height'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'uri': uri,
        'kind': kind.name,
        'title': title,
        'name': name,
        'path': path,
        'folder': folder,
        'artist': artist,
        'album': album,
        'albumId': albumId,
        'genre': genre,
        'duration': duration,
        'size': size,
        'added': added,
        'mime': mime,
        'width': width,
        'height': height,
      };

  factory MediaItem.fromJson(Map<String, dynamic> j) => MediaItem(
        id: (j['id'] as num?)?.toInt() ?? 0,
        uri: j['uri'] as String,
        kind: j['kind'] == 'audio' ? MediaKind.audio : MediaKind.video,
        title: (j['title'] as String?) ?? '',
        name: (j['name'] as String?) ?? '',
        path: j['path'] as String?,
        folder: j['folder'] as String?,
        artist: j['artist'] as String?,
        album: j['album'] as String?,
        albumId: (j['albumId'] as num?)?.toInt() ?? 0,
        genre: j['genre'] as String?,
        duration: (j['duration'] as num?)?.toInt() ?? 0,
        size: (j['size'] as num?)?.toInt() ?? 0,
        added: (j['added'] as num?)?.toInt() ?? 0,
        mime: j['mime'] as String?,
        width: (j['width'] as num?)?.toInt() ?? 0,
        height: (j['height'] as num?)?.toInt() ?? 0,
      );

  /// Item built from an arbitrary content/file URI (external "Open with" or picker).
  factory MediaItem.fromUri(String uri, {String? name, String? mime, int size = 0, MediaKind? kind}) {
    final n = name ?? Uri.decodeComponent(uri.split('/').last);
    final k = kind ?? ((mime ?? '').startsWith('audio') ? MediaKind.audio : MediaKind.video);
    return MediaItem(id: uri.hashCode, uri: uri, kind: k, title: n, name: n, mime: mime, size: size);
  }

  @override
  bool operator ==(Object other) => other is MediaItem && other.uri == uri;
  @override
  int get hashCode => uri.hashCode;
}

class HistoryEntry {
  HistoryEntry({required this.item, required this.position, required this.time});
  final MediaItem item;
  final int position; // ms
  final int time; // epoch ms

  double get progress => item.duration <= 0 ? 0 : (position / item.duration).clamp(0.0, 1.0);

  Map<String, dynamic> toJson() => {'item': item.toJson(), 'position': position, 'time': time};
  factory HistoryEntry.fromJson(Map<String, dynamic> j) => HistoryEntry(
        item: MediaItem.fromJson(Map<String, dynamic>.from(j['item'] as Map)),
        position: (j['position'] as num).toInt(),
        time: (j['time'] as num).toInt(),
      );
}

class Playlist {
  Playlist({required this.id, required this.name, List<MediaItem>? items}) : items = items ?? [];
  final String id;
  String name;
  final List<MediaItem> items;

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'items': items.map((e) => e.toJson()).toList()};
  factory Playlist.fromJson(Map<String, dynamic> j) => Playlist(
        id: j['id'] as String,
        name: j['name'] as String,
        items: (j['items'] as List).map((e) => MediaItem.fromJson(Map<String, dynamic>.from(e as Map))).toList(),
      );
}

class Bookmark {
  Bookmark(this.title, this.url);
  final String title;
  final String url;
  Map<String, dynamic> toJson() => {'t': title, 'u': url};
  factory Bookmark.fromJson(Map<String, dynamic> j) => Bookmark(j['t'] as String, j['u'] as String);
}

class WebHistoryEntry {
  WebHistoryEntry(this.title, this.url, this.time);
  final String title;
  final String url;
  final int time;
  Map<String, dynamic> toJson() => {'t': title, 'u': url, 'ts': time};
  factory WebHistoryEntry.fromJson(Map<String, dynamic> j) =>
      WebHistoryEntry(j['t'] as String, j['u'] as String, (j['ts'] as num).toInt());
}

enum DownloadStatus { queued, running, paused, completed, failed, canceled }

class DownloadTask {
  DownloadTask({
    required this.id,
    required this.url,
    required this.fileName,
    this.status = DownloadStatus.queued,
    this.total = -1,
    this.received = 0,
    this.speed = 0,
    this.error,
    this.tempPath,
    this.savedUri,
    this.mime,
    this.acceptRanges = false,
    required this.createdAt,
  });

  final String id;
  final String url;
  String fileName;
  DownloadStatus status;
  int total;
  int received;
  double speed; // bytes/s (not persisted)
  String? error;
  String? tempPath;
  String? savedUri;
  String? mime;
  bool acceptRanges;
  final int createdAt;

  double? get progress => total > 0 ? (received / total).clamp(0.0, 1.0) : null;

  DownloadTask copy() => DownloadTask(
        id: id,
        url: url,
        fileName: fileName,
        status: status,
        total: total,
        received: received,
        speed: speed,
        error: error,
        tempPath: tempPath,
        savedUri: savedUri,
        mime: mime,
        acceptRanges: acceptRanges,
        createdAt: createdAt,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'url': url,
        'fileName': fileName,
        'status': status.name,
        'total': total,
        'received': received,
        'error': error,
        'tempPath': tempPath,
        'savedUri': savedUri,
        'mime': mime,
        'acceptRanges': acceptRanges,
        'createdAt': createdAt,
      };

  factory DownloadTask.fromJson(Map<String, dynamic> j) {
    var st = DownloadStatus.values.firstWhere((e) => e.name == j['status'], orElse: () => DownloadStatus.failed);
    // Tasks that were running when the app died become paused (resumable).
    if (st == DownloadStatus.running || st == DownloadStatus.queued) st = DownloadStatus.paused;
    return DownloadTask(
      id: j['id'] as String,
      url: j['url'] as String,
      fileName: j['fileName'] as String,
      status: st,
      total: (j['total'] as num?)?.toInt() ?? -1,
      received: (j['received'] as num?)?.toInt() ?? 0,
      error: j['error'] as String?,
      tempPath: j['tempPath'] as String?,
      savedUri: j['savedUri'] as String?,
      mime: j['mime'] as String?,
      acceptRanges: j['acceptRanges'] == true,
      createdAt: (j['createdAt'] as num?)?.toInt() ?? 0,
    );
  }

  static String encodeList(List<DownloadTask> l) => jsonEncode(l.map((e) => e.toJson()).toList());
  static List<DownloadTask> decodeList(String s) =>
      (jsonDecode(s) as List).map((e) => DownloadTask.fromJson(Map<String, dynamic>.from(e as Map))).toList();
}
